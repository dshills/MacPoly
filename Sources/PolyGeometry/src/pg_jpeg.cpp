// Writes JPEG files with every channel at full sharpness. The system's encoder halves the color channels, which
// blurs relief, because relief lives in them. The same pixels always give the same file.
#include "poly_geometry.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <dispatch/dispatch.h>
#include <new>
#include <vector>

namespace {

constexpr int zigzag[64] = {0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28,
                            35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63};
constexpr int lumaTable[64] = {16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55, 14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62,
                               18, 22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92, 49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99};
constexpr int chromaTable[64] = {17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99, 24, 26, 56, 99, 99, 99, 99, 99, 47, 66, 99, 99, 99, 99, 99, 99,
                                 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99};

struct Bits {
    std::vector<uint8_t> out;
    uint32_t held = 0;
    int count = 0;
    void put(uint32_t value, int length) {
        while (length > 0) {
            const int take = std::min(length, 8 - count);
            held = held << take | (value >> (length - take) & ((1u << take) - 1));
            count += take;
            length -= take;
            if (count == 8) {
                out.push_back(uint8_t(held));
                if ((held & 255) == 255) out.push_back(0);
                held = 0;
                count = 0;
            }
        }
    }
    void finish() { if (count) put((1u << (8 - count)) - 1, 8 - count); }
};

/// The shortest codes of at most 16 bits for these counts, as in annex K of the standard.
struct Codes {
    uint8_t lengths[17] = {};
    std::vector<uint8_t> symbols;
    uint32_t code[256] = {};
    uint8_t size[256] = {};

    explicit Codes(const std::array<uint64_t, 256>& counts) {
        std::array<uint64_t, 257> freq{};
        std::copy(counts.begin(), counts.end(), freq.begin());
        freq[256] = 1; // Keeps the code of only ones free.
        int length[257] = {}, next[257];
        std::fill(std::begin(next), std::end(next), -1);
        while (true) {
            int a = -1, b = -1;
            for (int i = 0; i < 257; i++) if (freq[i] && (a < 0 || freq[i] <= freq[a])) a = i;
            for (int i = 0; i < 257; i++) if (freq[i] && i != a && (b < 0 || freq[i] <= freq[b])) b = i;
            if (b < 0) break;
            freq[a] += freq[b];
            freq[b] = 0;
            for (length[a]++; next[a] >= 0; length[a]++) a = next[a];
            next[a] = b;
            for (length[b]++; next[b] >= 0; length[b]++) b = next[b];
        }
        int bits[258] = {};
        for (int i : length) if (i) bits[i]++;
        for (int i = 257; i > 16; i--) {
            while (bits[i] > 0) {
                int j = i - 2;
                while (!bits[j]) j--;
                bits[i] -= 2;
                bits[i - 1]++;
                bits[j + 1] += 2;
                bits[j]--;
            }
        }
        int last = 16;
        while (last > 0 && !bits[last]) last--;
        bits[last]--;
        for (int i = 1; i <= 16; i++) lengths[i] = uint8_t(bits[i]);
        for (int l = 1; l <= 257; l++) for (int i = 0; i < 256; i++) if (length[i] == l) symbols.push_back(uint8_t(i));
        uint32_t c = 0;
        size_t k = 0;
        for (int l = 1; l <= 16; l++, c <<= 1) for (int i = 0; i < lengths[l]; i++, k++, c++) { code[symbols[k]] = c; size[symbols[k]] = uint8_t(l); }
    }
};

void transform(float* d, int step) {
    const float a0 = d[0] + d[7 * step], a7 = d[0] - d[7 * step], a1 = d[step] + d[6 * step], a6 = d[step] - d[6 * step];
    const float a2 = d[2 * step] + d[5 * step], a5 = d[2 * step] - d[5 * step], a3 = d[3 * step] + d[4 * step], a4 = d[3 * step] - d[4 * step];
    const float b0 = a0 + a3, b3 = a0 - a3, b1 = a1 + a2, b2 = a1 - a2;
    d[0] = b0 + b1;
    d[4 * step] = b0 - b1;
    const float z1 = (b2 + b3) * 0.707106781f;
    d[2 * step] = b3 + z1;
    d[6 * step] = b3 - z1;
    const float c0 = a4 + a5, c1 = a5 + a6, c2 = a6 + a7;
    const float z5 = (c0 - c2) * 0.382683433f, z2 = 0.541196100f * c0 + z5, z4 = 1.306562965f * c2 + z5, z3 = c1 * 0.707106781f;
    const float z11 = a7 + z3, z13 = a7 - z3;
    d[5 * step] = z13 + z2;
    d[3 * step] = z13 - z2;
    d[step] = z11 + z4;
    d[7 * step] = z11 - z4;
}

int bitsOf(int v) { return v ? 32 - __builtin_clz(unsigned(std::abs(v))) : 0; }

/// Goes through the symbols of a block. `last` is the first value of the block before.
template <class Symbol>
void walk(const int16_t* block, int last, Symbol&& symbol) {
    const int step = block[0] - last;
    symbol(true, bitsOf(step), step);
    int zeros = 0;
    for (int i = 1; i < 64; i++) {
        const int v = block[i];
        if (!v) { zeros++; continue; }
        for (; zeros > 15; zeros -= 16) symbol(false, 0xF0, 0);
        symbol(false, zeros << 4 | bitsOf(v), v);
        zeros = 0;
    }
    if (zeros) symbol(false, 0, 0);
}

} // namespace

PGStatus pg_jpeg_write(const uint8_t* rgba, uint32_t width, uint32_t height, float quality, PGByteBuffer* out) {
    if (!rgba || !out || width < 1 || height < 1 || width > 16384 || height > 16384 || !(quality >= 1 && quality <= 100)) return PG_ERR_INVALID_ARGUMENT;
    try {
        const float scale = quality < 50 ? 50 / quality : 2 - quality / 50;
        uint8_t tables[2][64];
        float divide[2][64];
        const float aan[8] = {1, 1.387039845f, 1.306562965f, 1.175875602f, 1, 0.785694958f, 0.541196100f, 0.275899379f};
        for (int t = 0; t < 2; t++) for (int i = 0; i < 64; i++) {
            tables[t][i] = uint8_t(std::clamp(int((t ? chromaTable : lumaTable)[i] * scale + 0.5f), 1, 255));
            divide[t][i] = 1 / (float(tables[t][i]) * aan[i / 8] * aan[i % 8] * 8);
        }
        const size_t across = (width + 7) / 8, down = (height + 7) / 8;
        std::vector<int16_t> values(across * down * 3 * 64);
        using Counts = std::array<std::array<uint64_t, 256>, 4>; // First values and the rest, for brightness and for color.
        std::vector<Counts> counted(down);
        int16_t* const all = values.data();
        Counts* const tally = counted.data();
        const auto& steps = divide;
        // Every row of blocks starts anew, so all of them can be written at the same time.
        dispatch_apply(down, DISPATCH_APPLY_AUTO, ^(size_t row) {
            int last[3] = {};
            for (size_t column = 0; column < across; column++) {
                float parts[3][64];
                for (int y = 0; y < 8; y++) for (int x = 0; x < 8; x++) {
                    const uint8_t* p = rgba + (std::min<size_t>(row * 8 + y, height - 1) * width + std::min<size_t>(column * 8 + x, width - 1)) * 4;
                    const float r = p[0], g = p[1], b = p[2];
                    parts[0][y * 8 + x] = 0.299f * r + 0.587f * g + 0.114f * b - 128;
                    parts[1][y * 8 + x] = -0.168735892f * r - 0.331264108f * g + 0.5f * b;
                    parts[2][y * 8 + x] = 0.5f * r - 0.418687589f * g - 0.081312411f * b;
                }
                for (int c = 0; c < 3; c++) {
                    float* const d = parts[c];
                    for (int i = 0; i < 8; i++) transform(d + i * 8, 1);
                    for (int i = 0; i < 8; i++) transform(d + i, 8);
                    int16_t* const block = all + ((row * across + column) * 3 + c) * 64;
                    for (int i = 0; i < 64; i++) block[i] = int16_t(std::lrintf(d[zigzag[i]] * steps[c > 0][zigzag[i]]));
                    walk(block, last[c], [&](bool first, int symbol, int) { tally[row][(c > 0) * 2 + !first][symbol]++; });
                    last[c] = block[0];
                }
            }
        });
        Counts total{};
        for (const Counts& one : counted) for (int k = 0; k < 4; k++) for (int i = 0; i < 256; i++) total[k][i] += one[k][i];
        const Codes codes[4] = {Codes(total[0]), Codes(total[1]), Codes(total[2]), Codes(total[3])};
        const Codes* const table = codes;
        std::vector<Bits> written(down);
        Bits* const streams = written.data();
        dispatch_apply(down, DISPATCH_APPLY_AUTO, ^(size_t row) {
            Bits& bits = streams[row];
            int last[3] = {};
            for (size_t column = 0; column < across; column++) for (int c = 0; c < 3; c++) {
                const int16_t* const block = all + ((row * across + column) * 3 + c) * 64;
                walk(block, last[c], [&](bool first, int symbol, int value) {
                    const Codes& k = table[(c > 0) * 2 + !first];
                    bits.put(k.code[symbol], k.size[symbol]);
                    if (const int n = bitsOf(value)) bits.put(uint32_t(value > 0 ? value : value + (1 << n) - 1), n);
                });
                last[c] = block[0];
            }
            bits.finish();
        });

        std::vector<uint8_t> file = {0xFF, 0xD8, 0xFF, 0xE0, 0, 16, 'J', 'F', 'I', 'F', 0, 1, 1, 0, 0, 1, 0, 1, 0, 0};
        const auto start = [&](uint8_t marker, size_t bytes) { file.insert(file.end(), {0xFF, marker, uint8_t((bytes + 2) >> 8), uint8_t(bytes + 2)}); };
        for (int t = 0; t < 2; t++) {
            start(0xDB, 65);
            file.push_back(uint8_t(t));
            for (int i : zigzag) file.push_back(tables[t][i]);
        }
        start(0xC0, 15);
        file.insert(file.end(), {8, uint8_t(height >> 8), uint8_t(height), uint8_t(width >> 8), uint8_t(width), 3, 1, 0x11, 0, 2, 0x11, 1, 3, 0x11, 1});
        for (int k = 0; k < 4; k++) {
            start(0xC4, 17 + codes[k].symbols.size());
            file.push_back(uint8_t((k & 1) << 4 | k >> 1));
            file.insert(file.end(), codes[k].lengths + 1, codes[k].lengths + 17);
            file.insert(file.end(), codes[k].symbols.begin(), codes[k].symbols.end());
        }
        start(0xDD, 2);
        file.insert(file.end(), {uint8_t(across >> 8), uint8_t(across)});
        start(0xDA, 10);
        file.insert(file.end(), {3, 1, 0x00, 2, 0x11, 3, 0x11, 0, 63, 0});
        for (size_t row = 0; row < down; row++) {
            file.insert(file.end(), written[row].out.begin(), written[row].out.end());
            if (row + 1 < down) file.insert(file.end(), {0xFF, uint8_t(0xD0 + row % 8)});
        }
        file.insert(file.end(), {0xFF, 0xD9});
        auto* const copy = static_cast<uint8_t*>(std::malloc(file.size()));
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        std::memcpy(copy, file.data(), file.size());
        out->data = copy;
        out->size = file.size();
        return PG_OK;
    } catch (const std::bad_alloc&) {
        return PG_ERR_OUT_OF_MEMORY;
    } catch (...) {
        return PG_ERR_LIMIT_EXCEEDED;
    }
}
