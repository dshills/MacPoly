#pragma once
// Building blocks for surfaces drawn from nothing but arithmetic. Every function here repeats
// seamlessly over the unit square, and lengths are meters on the real surface.
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <functional>
#include <thread>
#include <vector>

namespace pg::synth {

struct Color {
    float r = 0, g = 0, b = 0;
    Color operator+(Color o) const { return {r + o.r, g + o.g, b + o.b}; }
    Color operator*(float s) const { return {r * s, g * s, b * s}; }
    Color operator*(Color o) const { return {r * o.r, g * o.g, b * o.b}; }
};

inline float clamp01(float x) { return x < 0 ? 0 : (x > 1 ? 1 : x); }
inline float mix(float a, float b, float t) { return a + (b - a) * t; }
inline Color mix(Color a, Color b, float t) { return {mix(a.r, b.r, t), mix(a.g, b.g, t), mix(a.b, b.b, t)}; }
/// Rises from 0 at `a` to 1 at `b`. Falls when `a` is the larger one.
inline float step(float a, float b, float x) {
    float t = clamp01((x - a) / (b - a));
    return t * t * (3 - 2 * t);
}
inline float fract(float x) { return x - std::floor(x); }
inline float toLinear(float c) { return c <= 0.04045f ? c / 12.92f : std::pow((c + 0.055f) / 1.055f, 2.4f); }
inline float toSRGB(float c) { return c <= 0.0031308f ? c * 12.92f : 1.055f * std::pow(c, 1 / 2.4f) - 0.055f; }
/// Colors are written the way a person would pick them, and mixed as light.
inline Color rgb(uint32_t hex) {
    return {toLinear(((hex >> 16) & 255) / 255.f), toLinear(((hex >> 8) & 255) / 255.f), toLinear((hex & 255) / 255.f)};
}

inline uint32_t hash(uint32_t x) {
    x ^= x >> 16; x *= 0x7feb352dU; x ^= x >> 15; x *= 0x846ca68bU; x ^= x >> 16;
    return x;
}
inline uint32_t hash(uint32_t a, uint32_t b, uint32_t c = 0) { return hash(a + 0x9e3779b9U * hash(b + 0x85ebca6bU * hash(c + 0x27d4eb2fU))); }
inline float unit(uint32_t h) { return float(h >> 8) * (1.f / 16777216.f); }
inline float rnd(uint32_t a, uint32_t b, uint32_t c = 0) { return unit(hash(a, b, c)); }
inline int wrap(int a, int n) { a %= n; return a < 0 ? a + n : a; }

/// Smooth random hills, about -1 to 1. `px` and `py` hills fit across the square.
inline float hills(float u, float v, int px, int py, uint32_t seed) {
    float x = u * px, y = v * py;
    float fx0 = std::floor(x), fy0 = std::floor(y);
    int xi = int(fx0), yi = int(fy0);
    float fx = x - fx0, fy = y - fy0;
    auto corner = [&](int ox, int oy) {
        uint32_t h = hash(uint32_t(wrap(xi + ox, px)), uint32_t(wrap(yi + oy, py)), seed);
        static const float dir[16][2] = {{1, 0}, {.924f, .383f}, {.707f, .707f}, {.383f, .924f}, {0, 1}, {-.383f, .924f}, {-.707f, .707f}, {-.924f, .383f},
                                         {-1, 0}, {-.924f, -.383f}, {-.707f, -.707f}, {-.383f, -.924f}, {0, -1}, {.383f, -.924f}, {.707f, -.707f}, {.924f, -.383f}};
        const float* g = dir[h & 15];
        return g[0] * (fx - ox) + g[1] * (fy - oy);
    };
    float sx = fx * fx * fx * (fx * (fx * 6 - 15) + 10), sy = fy * fy * fy * (fy * (fy * 6 - 15) + 10);
    return 1.5f * mix(mix(corner(0, 0), corner(1, 0), sx), mix(corner(0, 1), corner(1, 1), sx), sy);
}

/// Hills on hills, each layer half the size.
inline float clouds(float u, float v, int px, int py, int layers, uint32_t seed, float gain = 0.5f) {
    float sum = 0, a = 1, total = 0;
    for (int i = 0; i < layers; i++) {
        sum += a * hills(u, v, px << i, py << i, seed + uint32_t(i) * 101);
        total += a;
        a *= gain;
    }
    return sum / total * 1.35f;
}
/// 0 to 1.
inline float clouds01(float u, float v, int px, int py, int layers, uint32_t seed, float gain = 0.5f) {
    return clamp01(0.5f + 0.5f * clouds(u, v, px, py, layers, seed, gain));
}

struct Cell {
    float near = 9, second = 9;  // distances in cells
    float edge = 9;              // distance to the border with the closest neighbor, in cells
    float dx = 0, dy = 0;        // from the center of the cell
    uint32_t id = 0;
};
/// Irregular cells, `px` by `py` of them. `jitter` 0 is a plain grid.
inline Cell cells(float u, float v, int px, int py, uint32_t seed, float jitter = 1) {
    float x = u * px, y = v * py;
    int xi = int(std::floor(x)), yi = int(std::floor(y));
    Cell c;
    float bx = 0, by = 0;
    float nx[25], ny[25];
    int count = 0;
    for (int j = -2; j <= 2; j++) for (int i = -2; i <= 2; i++) {
        uint32_t h = hash(uint32_t(wrap(xi + i, px)), uint32_t(wrap(yi + j, py)), seed);
        float cx = xi + i + 0.5f + jitter * (unit(h) - 0.5f) - x, cy = yi + j + 0.5f + jitter * (unit(hash(h)) - 0.5f) - y;
        nx[count] = cx; ny[count++] = cy;
        float d = cx * cx + cy * cy;
        if (d < c.near) { c.second = c.near; c.near = d; c.id = h; bx = cx; by = cy; }
        else if (d < c.second) c.second = d;
    }
    for (int k = 0; k < count; k++) {
        float ex = nx[k] - bx, ey = ny[k] - by, l = ex * ex + ey * ey;
        if (l < 1e-8f) continue;
        c.edge = std::min(c.edge, (0.5f * (nx[k] + bx) * ex + 0.5f * (ny[k] + by) * ey) / std::sqrt(l));
    }
    c.near = std::sqrt(c.near); c.second = std::sqrt(c.second);
    c.dx = -bx; c.dy = -by;
    return c;
}

inline void rows(int n, const std::function<void(int)>& work) {
    int count = std::max(1u, std::min(std::thread::hardware_concurrency(), 10u));
    std::atomic<int> next{0};
    std::vector<std::thread> pool;
    for (int t = 0; t < count; t++) pool.emplace_back([&] { for (int y; (y = next.fetch_add(8)) < n;) for (int k = y; k < std::min(n, y + 8); k++) work(k); });
    for (auto& t : pool) t.join();
}

/// One number for every point of the square.
struct Field {
    int n;
    std::vector<float> a;
    explicit Field(int n, float value = 0) : n(n), a(size_t(n) * n, value) {}
    float& at(int x, int y) { return a[size_t(y) * n + x]; }
    float at(int x, int y) const { return a[size_t(y) * n + x]; }
    float look(int x, int y) const { return a[size_t(wrap(y, n)) * n + wrap(x, n)]; }
    float smooth(float u, float v) const {
        float x = u * n - 0.5f, y = v * n - 0.5f, fx = std::floor(x), fy = std::floor(y);
        int i = int(fx), j = int(fy);
        return mix(mix(look(i, j), look(i + 1, j), x - fx), mix(look(i, j + 1), look(i + 1, j + 1), x - fx), y - fy);
    }
};

/// Averages over about `radius` points, across the borders of the square.
inline Field soft(const Field& in, float radius) {
    int n = in.n, r = std::max(1, int(std::lround(radius * 0.6f)));
    if (radius < 0.8f) return in;
    r = std::min(r, n / 2 - 1);
    Field a = in, b(n);
    for (int pass = 0; pass < 2; pass++) {
        rows(n, [&](int y) {
            double sum = 0;
            for (int x = -r; x <= r; x++) sum += a.at(wrap(x, n), y);
            for (int x = 0; x < n; x++) { b.at(x, y) = float(sum / (2 * r + 1)); sum += a.at(wrap(x + r + 1, n), y) - a.at(wrap(x - r, n), y); }
        });
        rows(n, [&](int x) {
            double sum = 0;
            for (int y = -r; y <= r; y++) sum += b.at(x, wrap(y, n));
            for (int y = 0; y < n; y++) { a.at(x, y) = float(sum / (2 * r + 1)); sum += b.at(x, wrap(y + r + 1, n)) - b.at(x, wrap(y - r, n)); }
        });
    }
    return a;
}

/// Scratches, fibers, pores: thin lines, each with its own strength. Lengths and widths are shares of the square.
struct Strokes {
    int count; float length, width, angle, spread;
    float bend = 0;       // turn along the way, in radians
    float vary = 0.6f;    // how much length and strength differ
};
inline Field strokes(int n, const Strokes& s, uint32_t seed) {
    Field f(n);
    for (int i = 0; i < s.count; i++) {
        uint32_t h = hash(uint32_t(i), seed);
        auto next = [&] { h = hash(h + 0x51ed27U); return unit(h); };
        float x = next() * n, y = next() * n, angle = s.angle + s.spread * (2 * next() - 1);
        float length = s.length * n * (1 - s.vary * next()), strength = 1 - s.vary * next(), half = std::max(0.5f, s.width * n * 0.5f * (1 - 0.5f * s.vary * next()));
        float thin = std::min(1.f, s.width * n);  // lines thinner than a point are fainter instead
        float bend = s.bend * (2 * next() - 1);
        int steps = std::max(2, int(length / 1.0f));
        float stepLength = length / steps;
        int reach = int(std::ceil(half + 0.5f));
        for (int k = 0; k <= steps; k++) {
            float t = float(k) / steps, taper = std::min(1.f, 5 * std::min(t, 1 - t) + 0.05f), a = angle + bend * t;
            float value = strength * thin * taper;
            int cx = int(std::floor(x)), cy = int(std::floor(y));
            for (int oy = -reach; oy <= reach; oy++) for (int ox = -reach; ox <= reach; ox++) {
                float dx = cx + ox + 0.5f - x, dy = cy + oy + 0.5f - y;
                float d = std::fabs(-std::sin(a) * dx + std::cos(a) * dy), along = std::fabs(std::cos(a) * dx + std::sin(a) * dy);
                if (along > 1) continue;
                float c = value * clamp01(half + 0.5f - d);
                float& p = f.at(wrap(cx + ox, n), wrap(cy + oy, n));
                p = std::max(p, c);
            }
            x += std::cos(a) * stepLength; y += std::sin(a) * stepLength;
        }
    }
    return f;
}

/// Loose pieces that lie on each other: pebbles, chips, crumbs, fallen leaves.
struct Pile {
    Field height, x, y;                 // x and y run from -1 to 1 across a piece
    std::vector<uint32_t> id;           // 0 where nothing lies
    explicit Pile(int n) : height(n, -1), x(n), y(n), id(size_t(n) * n, 0) {}
};
struct Pieces {
    int count; float small, large;      // radii as shares of the square
    float slim = 1;                     // width over length
    float rough = 0.25f;                // how uneven the outline is
    float flat = 0.5f;                  // 0 is a dome, 1 a plate
    float stack = 1;                    // how far pieces lie above each other
    bool leaf = false;                  // pointed at both ends, thin and curled
};
inline void pile(Pile& p, const Pieces& s, uint32_t seed) {
    int n = p.height.n;
    for (int i = 0; i < s.count; i++) {
        uint32_t base = hash(uint32_t(i), seed) | 1, h = base;
        auto next = [&] { h = hash(h + 0x51ed27U); return unit(h); };
        float cx = next() * n, cy = next() * n, t = next(), r = mix(s.small, s.large, t * t) * n, turn = next() * 6.2832f, slim = mix(s.slim, 1, 0.35f * next());
        float level = s.stack * next(), p1 = next() * 6.28f, p2 = next() * 6.28f, p3 = next() * 6.28f, tiltX = next() - 0.5f, tiltY = next() - 0.5f;
        float ca = std::cos(turn), sa = std::sin(turn);
        int reach = int(r * 1.5f) + 1;
        for (int oy = -reach; oy <= reach; oy++) for (int ox = -reach; ox <= reach; ox++) {
            float dx = int(cx) + ox + 0.5f - cx, dy = int(cy) + oy + 0.5f - cy;
            float lx = (ca * dx + sa * dy) / r, ly = (-sa * dx + ca * dy) / (r * slim);
            float d = std::sqrt(lx * lx + ly * ly);
            if (d > 1.5f) continue;
            float a = std::atan2(ly, lx);
            float outline = 1 + s.rough * (0.5f * std::sin(2 * a + p1) + 0.35f * std::sin(3 * a + p2) + 0.25f * std::sin(5 * a + p3));
            d /= outline;
            if (s.leaf) {
                // The blade is widest near the stalk, with a saw edge.
                float along = 0.5f * (lx + 1), wide = along <= 0 || along >= 1 ? 0 : 2.3f * std::pow(along, 0.62f) * (1 - along) * (1 + 0.07f * std::sin(along * 70 + p1));
                bool stalk = lx > -1.35f && lx < -0.9f && std::fabs(ly) < 0.035f;
                if (!stalk && std::fabs(ly) >= wide) continue;
                float side = wide > 0 ? ly / wide : 0;
                int px = wrap(int(cx) + ox, n), py = wrap(int(cy) + oy, n);
                float z = level + 0.35f * (side * side) * (0.4f + tiltX) + 0.5f * (tiltX * lx + tiltY * ly) + 0.25f * std::sin(3 * lx + p2) + 0.12f;
                if (z <= p.height.at(px, py)) continue;
                p.height.at(px, py) = z; p.x.at(px, py) = lx; p.y.at(px, py) = stalk ? 0 : side;
                p.id[size_t(py) * n + px] = base;
                continue;
            }
            if (d >= 1) continue;
            float dome = std::sqrt(1 - d * d), top = mix(dome, std::min(1.f, 4 * (1 - d)), s.flat);
            float z = (level + top * (0.6f + 0.4f * t) + 0.3f * s.stack * (tiltX * lx + tiltY * ly));
            int px = wrap(int(cx) + ox, n), py = wrap(int(cy) + oy, n);
            if (z <= p.height.at(px, py)) continue;
            p.height.at(px, py) = z; p.x.at(px, py) = lx / outline; p.y.at(px, py) = ly / outline;
            p.id[size_t(py) * n + px] = base;
        }
    }
}

/// One point of a finished surface.
struct Point {
    Color color;
    float rough = 0.5f, metal = 0;
    float height = 0;     // meters
};

} // namespace pg::synth
