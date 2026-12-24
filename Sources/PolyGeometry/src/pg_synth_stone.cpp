#include "pg_synth_kinds.hpp"

// Stone, brick, tile, plaster, concrete and the ground.
namespace pg::synth {

namespace {

float vein(float u, float v, int p, float sharp, uint32_t seed) {
    float x = std::fabs(clouds(u, v, p, p, 5, seed, 0.55f));
    return std::pow(clamp01(1 - x * sharp), 3);
}

struct Marble { Color base, cloud, vein, fleck; float veins, cloudy, gloss; int scale; };
Result marble(int n, const Marble& m, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float a = clouds(u, v, 2, 3, 5, seed + 1), b = clouds(u, v, 3, 2, 5, seed + 2);
        float wu = u + 0.11f * a, wv = v + 0.11f * b;
        float main = (0.75f * vein(wu, wv, m.scale, 13, seed + 3) + 0.3f * vein(wu, wv, m.scale, 5, seed + 3)) * clamp01(0.25f + 1.1f * clouds01(u, v, 3, 3, 3, seed + 4));
        float thin = vein(wu + 0.05f * b, wv, m.scale * 3, 9, seed + 5) * clouds01(u, v, 4, 4, 3, seed + 6);
        float hair = vein(wu, wv + 0.03f * a, m.scale * 8, 16, seed + 7) * clouds01(u, v, 5, 5, 3, seed + 8);
        float smoke = clouds01(wu, wv, m.scale, m.scale, 7, seed + 9, 0.6f), fine = clouds(u, v, 160, 160, 3, seed + 10, 0.7f);
        Color c = mix(m.base, m.cloud, clamp01(m.cloudy * step(0.35f, 0.85f, smoke) + 0.05f * fine));
        c = mix(c, m.vein, clamp01(m.veins * (0.8f * main + 0.5f * thin + 0.35f * hair)));
        c = mix(c, m.fleck, 0.4f * hair * thin);
        float grain = cells(u, v, 260, 260, seed + 11).edge;
        c = c * (0.985f + 0.03f * clamp01(grain * 2));
        return Point{c, clamp01(m.gloss + 0.05f * main + 0.05f * step(0.2f, 0.8f, clouds(u, v, 6, 6, 5, seed + 12)) + 0.015f * fine), 0, -0.00002f * (main + thin) + 0.000004f * fine};
    });
}

struct Granite { Color a, b, c, dark; float grain, gloss, bumps; float darkShare; };
Result granite(int n, float size, const Granite& g, uint32_t seed) {
    int p = int(size / g.grain);
    return paint(n, [=](float u, float v, int, int) {
        float w = 0.45f / p;
        float wu = u + w * clouds(u, v, p, p, 2, seed + 1), wv = v + w * clouds(u, v, p, p, 2, seed + 2);
        Cell x = cells(wu, wv, p, p, seed + 3), y = cells(wu, wv, p * 2, p * 2, seed + 4), z = cells(wu, wv, p * 4, p * 4, seed + 5);
        float drift = 0.12f * clouds(u, v, 4, 4, 4, seed + 6);
        float t = unit(x.id), s = unit(y.id), q = unit(z.id);
        Color c = t < 0.42f + drift ? g.a : (t < 0.75f ? g.b : g.c);
        c = c * (0.85f + 0.3f * unit(hash(x.id)));
        float d = 0;
        if (s < g.darkShare + drift * 0.5f) d = 1; else if (q < g.darkShare * 0.8f) d = 0.8f;
        c = mix(c, g.dark * (0.6f + 0.9f * unit(hash(y.id))), d);
        float milk = clouds(u, v, p * 3, p * 3, 3, seed + 7);
        c = c * (0.95f + 0.09f * milk);
        float seam = step(0.07f, 0, x.edge);
        c = c * (1 - 0.13f * seam);
        return Point{c, clamp01(g.gloss + 0.05f * d + 0.05f * seam + 0.03f * milk), 0, g.bumps * (0.5f * t + 0.3f * s + 0.25f * milk + 0.5f * clouds(u, v, 9, 9, 6, seed + 8, 0.62f)) - 0.00001f * seam};
    });
}

/// Fine grained stone, plaster and concrete: all are clouds, grains and holes in different amounts.
struct Grainy {
    Color light, dark, stain;
    float relief;        // meters of slow waves
    float grit;          // meters of fine grain
    float holes = 0;     // share of bubbles and pits
    float layers = 0;    // sediment bands
    float trowel = 0;    // sweeping tool marks
    float speck = 0;     // sand grains of other colors
    float cracks = 0;
    float rough = 0.85f;
    float stains = 0.4f;
};
Result grainy(int n, float size, const Grainy& g, uint32_t seed) {
    Field sweep = g.trowel > 0 ? strokes(n, {int(900 * size * size), 0.35f / size, 0.0022f / size, 0.4f, 1.1f, 1.1f, 0.7f}, seed + 1) : Field(1);
    return paint(n, [=, &sweep](float u, float v, int px, int py) {
        // Bent, so that no stain ends along the lattice of the noise.
        float su = u + 0.09f * clouds(u, v, 3, 3, 4, seed + 20), sv = v + 0.09f * clouds(u, v, 3, 3, 4, seed + 21);
        float slow = clouds(su, sv, 3, 3, 6, seed + 2, 0.55f), wide = clouds(sv, su, 3, 3, 5, seed + 3), fine = clouds(u, v, int(140 * size), int(140 * size), 4, seed + 4, 0.75f);
        Cell grain = cells(u, v, int(700 * size), int(700 * size), seed + 5);
        float t = 0.45f + 0.4f * slow + 0.14f * fine;
        float h = g.relief * slow + g.grit * (0.6f * fine + 0.5f * (1 - grain.near));
        if (g.layers > 0) {
            float y = v + 0.05f * clouds(u, v, 2, 1, 4, seed + 6);
            float band = clouds(0.37f + 0.02f * slow, y, 1, int(18 * size), 5, seed + 7, 0.7f), lens = clouds(u, y, 3, int(40 * size), 3, seed + 8);
            t += g.layers * (0.55f * band + 0.2f * lens);
            h += g.relief * g.layers * (0.9f * band + 0.5f * lens);
        }
        if (g.trowel > 0) {
            float s = sweep.at(px, py);
            float plate = clouds(u + 0.05f * slow, v, 4, 6, 3, seed + 9);
            t += 0.10f * g.trowel * plate - 0.05f * s;
            h += g.relief * g.trowel * (0.6f * plate + 0.35f * s);
        }
        Color c = mix(g.dark, g.light, clamp01(t));
        c = mix(c, g.stain, clamp01(g.stains * step(0.05f, 0.75f, wide + 0.35f * slow)));
        if (g.speck > 0) {
            float s = unit(grain.id);
            if (s < g.speck * 0.35f) c = mix(c, g.stain * 0.35f, 0.7f);
            else if (s > 1 - g.speck * 0.35f) c = mix(c, g.light * 1.3f, 0.55f);
        }
        c = c * (0.93f + 0.14f * unit(grain.id));
        float rough = g.rough + 0.05f * fine - 0.06f * slow * g.trowel;
        if (g.holes > 0) {
            Cell a = cells(u, v, int(46 * size), int(46 * size), seed + 10), b = cells(u, v, int(170 * size), int(170 * size), seed + 11);
            float ra = 0.03f + 0.24f * std::pow(unit(hash(a.id)), 2.5f), rb = 0.1f + 0.18f * unit(hash(b.id));
            float share = g.holes * clamp01(0.75f + 1.3f * slow);
            float pa = unit(a.id) < share ? step(ra, ra * 0.55f, a.near + 0.03f * fine) : 0, pb = unit(b.id) < share ? step(rb, rb * 0.5f, b.near + 0.05f * fine) : 0;
            float p = std::max(pa, pb * 0.8f);
            c = c * (1 - 0.55f * p);
            h -= 0.0022f * pa + 0.0009f * pb;
        }
        if (g.cracks > 0) {
            float wu = u + 0.03f * clouds(u, v, 6, 6, 5, seed + 12, 0.6f), wv = v + 0.03f * clouds(u, v, 6, 6, 5, seed + 13, 0.6f);
            Cell k = cells(wu, wv, 3, 3, seed + 14);
            float line = step(0.0035f, 0.0008f, k.edge) * step(0.35f, 0.6f, clouds01(u, v, 3, 3, 3, seed + 15)) * g.cracks;
            c = c * (1 - 0.7f * line);
            h -= 0.0018f * line;
        }
        return Point{c, clamp01(rough), 0, h};
    });
}

Result slate(int n, float size, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float a = clouds(u, v, 3, 2, 6, seed + 1, 0.55f), b = clouds(u, v, 2, 4, 5, seed + 2);
        float level = (a + 0.3f * b) * 2.6f + 0.12f * clouds(u, v, 14, 20, 4, seed + 7, 0.6f), floorLevel = std::floor(level), f = level - floorLevel;
        float cleft = floorLevel + step(0.93f, 1, f), fine = clouds(u, v, int(50 * size), int(190 * size), 4, seed + 3, 0.65f), tone = clouds(u, v, 4, 4, 5, seed + 4);
        float edge = step(0.9f, 0.97f, f) * step(1, 0.985f, f) * clamp01(0.3f + tone);
        Color c = mix(rgb(0x3b4248), rgb(0x5d6467), clamp01(0.45f + 0.35f * tone + 0.18f * fine + 0.12f * (unit(hash(uint32_t(int(floorLevel) + 99), seed)) - 0.5f)));
        c = mix(c, rgb(0x6d5a45), 0.55f * step(0.25f, 0.8f, clouds(u, v, 3, 3, 6, seed + 5)));
        c = mix(c, rgb(0x828a8c), 0.35f * edge);
        return Point{c, clamp01(0.56f + 0.12f * fine + 0.06f * tone), 0, 0.0014f * cleft + 0.00034f * fine + 0.0012f * b + 0.0006f * a};
    });
}

Result travertine(int n, float size, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float y = v + 0.03f * clouds(u, v, 2, 2, 5, seed + 1);
        float band = clouds(0.4f + 0.05f * hills(u, v, 2, 2, seed), y, 1, int(14 * size), 6, seed + 2, 0.72f), cloud = clouds(u, v, 5, 9, 6, seed + 3, 0.6f), fine = clouds(u, v, 90, 160, 3, seed + 4);
        float hole = clouds(u, y, int(26 * size), int(70 * size), 4, seed + 5, 0.6f) + 0.55f * band - 0.75f;
        float h = step(0, 0.09f, hole);
        Color c = mix(rgb(0xb99a72), rgb(0xe6d7bd), clamp01(0.55f + 0.5f * band + 0.22f * cloud));
        c = mix(c, rgb(0x9a7047), 0.45f * step(0.35f, 0.9f, band + 0.4f * cloud));
        c = c * (0.97f + 0.06f * fine);
        c = mix(c, rgb(0x5d452c), 0.75f * h);
        return Point{c, clamp01(0.36f + 0.5f * h + 0.05f * cloud), 0, -0.0028f * h + 0.00002f * fine};
    });
}

Result terrazzo(int n, float size, uint32_t seed) {
    Pile p(n);
    pile(p, {int(9000 * size * size), 0.0012f / size, 0.004f / size, 0.6f, 0.45f, 1, 0.2f}, seed + 1);
    pile(p, {int(2300 * size * size), 0.004f / size, 0.012f / size, 0.6f, 0.45f, 1, 0.4f}, seed + 2);
    static const uint32_t chips[] = {0xe9e2d3, 0xd8c9ae, 0x6f6a62, 0x9c5a3c, 0x3f3e3c, 0xb7a48a, 0xf3efe6, 0x7f8c84};
    return paint(n, [=, &p](float u, float v, int x, int y) {
        uint32_t id = p.id[size_t(y) * n + x];
        float fine = clouds(u, v, 90, 90, 5, seed + 3, 0.7f), slow = clouds(u, v, 3, 3, 5, seed + 4);
        Color c = rgb(0xcfc8ba) * (0.96f + 0.07f * fine);
        float rough = 0.3f;
        if (id) {
            c = rgb(chips[hash(id) & 7]) * (0.85f + 0.25f * unit(hash(id, 5)));
            c = c * (1 + 0.16f * clouds(u, v, 40, 40, 5, seed + (id & 255), 0.65f));
            rough = 0.2f;
        }
        return Point{c, clamp01(rough + 0.05f * slow + 0.02f * fine), 0, id ? 0.000012f : 0.f};
    });
}

struct Bricks {
    int across, courses; float joint, round, uneven;   // meters
    Color a, b, burnt, mortar; float shade, glaze = 0, chips = 0.5f, white = 0; bool stacked = false; float mortarDepth = 0.007f;
};
Result bricks(int n, float size, const Bricks& b, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float wob = b.uneven / size, wu = u + wob * hills(u, v, 24, 24, seed + 1), wv = v + wob * hills(u, v, 24, 24, seed + 2);
        float y = wv * b.courses;
        int row = int(std::floor(y));
        float x = wu * b.across + ((row & 1) && !b.stacked ? 0.5f : 0.f);
        int col = int(std::floor(x));
        uint32_t id = hash(uint32_t(wrap(col, b.across)), uint32_t(wrap(row, b.courses)), seed);
        float fx = x - col, fy = y - row, w = size / b.across, hgt = size / b.courses;
        float dx = std::min(fx, 1 - fx) * w - b.joint / 2, dy = std::min(fy, 1 - fy) * hgt - b.joint / 2;
        float r = b.round, ix = std::max(0.f, r - dx), iy = std::max(0.f, r - dy);
        float inside = (dx < r && dy < r) ? r - std::sqrt(ix * ix + iy * iy) : std::min(dx, dy);
        float grit = clouds(u, v, int(110 * size), int(110 * size), 5, seed + 3, 0.7f), lump = clouds(u, v, int(16 * size) + 1, int(16 * size) + 1, 4, seed + 4 + (id & 63));
        inside += 0.0012f * b.chips * (grit + lump);
        float body = step(0, std::max(0.0008f, r * 0.8f), inside), t = unit(id);
        Color c = mix(b.a, b.b, clamp01(t + 0.35f * lump));
        if (unit(hash(id, 3)) < 0.14f) c = mix(c, b.burnt, 0.75f);
        c = c * (1 + b.shade * (unit(hash(id, 4)) - 0.5f) + 0.12f * grit * (1 - b.glaze));
        float rough = mix(0.88f + 0.06f * grit, 0.09f + 0.05f * unit(hash(id, 5)), b.glaze);
        float pw = 0.006f / size;
        Cell pit = cells(u + pw * grit, v + pw * lump, int(75 * size), int(75 * size), seed + 5);
        float hole = (1 - b.glaze) * b.chips * (unit(pit.id) < 0.13f ? step(0.08f + 0.32f * unit(hash(pit.id)), 0.03f, pit.near) : 0);
        c = c * (1 - 0.4f * hole);
        float tilt = ((unit(hash(id, 6)) - 0.5f) * (fx - 0.5f) + (unit(hash(id, 7)) - 0.5f) * (fy - 0.5f)) * (b.glaze > 0 ? 0.0009f : 0.002f);
        float top = b.mortarDepth + 0.0016f * (1 - b.glaze) * (unit(hash(id, 8)) - 0.5f) + tilt + (1 - b.glaze) * (0.0004f * grit + 0.0006f * lump - 0.002f * hole) + b.glaze * 0.00005f * lump;
        float sand = clouds(u, v, int(260 * size), int(260 * size), 3, seed + 6, 0.8f), msoft = clouds(u, v, 9, 9, 5, seed + 7);
        Color m = b.mortar * (0.92f + 0.16f * sand + 0.14f * msoft);
        if (b.white > 0) {
            float left = step(0.62f, 0.45f, clouds01(u, v, 5, 5, 6, seed + 8, 0.62f) - 0.1f * body + 0.1f * grit) * b.white;
            c = mix(c, rgb(0xe6e1d6) * (0.95f + 0.08f * grit), left);
            m = mix(m, rgb(0xdcd6c9), left * 0.9f);
        }
        float bottom = 0.0007f * sand + 0.0012f * msoft + 0.0012f * step(0.004f, 0, inside);
        return Point{mix(m, c, body), clamp01(mix(0.93f, rough, body)), 0, mix(bottom, top, body)};
    });
}

struct Heap {
    std::vector<Pieces> pieces; std::vector<Color> colors; Color ground;
    float unitHeight;   // meters for one level of the pile
    float rough = 0.85f, grit = 0.25f, groundGrit = 0.002f, wet = 0; bool leaves = false;
};
Result heap(int n, float size, const Heap& h, uint32_t seed) {
    Pile p(n);
    uint32_t s = seed;
    for (auto& k : h.pieces) { Pieces q = k; q.count = int(k.count * size * size); q.small /= size; q.large /= size; pile(p, q, ++s); }
    return paint(n, [=, &p, &h](float u, float v, int x, int y) {
        uint32_t id = p.id[size_t(y) * n + x];
        float fine = clouds(u, v, int(130 * size), int(130 * size), 5, seed + 21, 0.72f), slow = clouds(u, v, 4, 4, 5, seed + 22);
        float ground = h.groundGrit * (0.6f * fine + slow);
        if (!id) return Point{h.ground * (0.85f + 0.3f * fine + 0.15f * slow), 0.95f, 0, ground - 0.2f * h.unitHeight};
        float own = clouds(u, v, int(45 * size), int(45 * size), 5, seed + (id & 1023), 0.65f);
        Color c = h.colors[hash(id) % h.colors.size()] * (0.78f + 0.44f * unit(hash(id, 2)));
        c = c * (1 + h.grit * own + 0.5f * h.grit * fine);
        float z = p.height.at(x, y);
        if (h.leaves && std::fabs(p.y.at(x, y)) <= 1 && z > 0) {
            float lx = p.x.at(x, y), side = p.y.at(x, y), rib = step(0.07f, 0, std::fabs(side)), f = fract((lx - 0.45f * std::fabs(side)) * 5.5f);
            float veins = std::max(rib, 0.55f * step(0.12f, 0, std::min(f, 1 - f)));
            c = mix(c, c * 1.55f, 0.6f * veins);
            c = mix(c, rgb(0x4a2c17), 0.55f * step(0.5f, 1, std::fabs(side) + 0.35f * own));
            return Point{c, clamp01(0.6f + 0.1f * own), 0, h.unitHeight * (z + 0.05f * veins + 0.06f * own)};
        }
        return Point{c, clamp01(h.rough + 0.08f * own - 0.4f * h.wet), 0, h.unitHeight * z + 0.03f * h.unitHeight * h.grit * (own + fine)};
    });
}

/// Stones laid in rows with a straight line of sand between them, so rows can trade places without cutting a stone.
Result cobbles(int n, float size, int rows, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        const int count = 13;
        float cell = size / rows, y = v * rows;
        int row = std::min(int(y), rows - 1), at = std::min(int(u * count), count - 1);
        auto cut = [&](int k) { return (k + 0.6f * (unit(hash(uint32_t(((k % count) + count) % count), seed + 31 * uint32_t(row))) - 0.5f)) / count; };
        int k = u < cut(at) ? at - 1 : u >= cut(at + 1) ? at + 1 : at;
        uint32_t id = hash(uint32_t(((k % count) + count) % count), seed + 7 + 57 * uint32_t(row));
        // A box with round corners, bent a little so that no two stones are alike.
        float left = cut(k), right = cut(k + 1), wide = (right - left) * size * 0.5f, tall = cell * 0.5f;
        float px = (u - (left + right) * 0.5f) * size + 0.0035f * hills(u, v, 26, 26, seed), py = (y - row - 0.5f) * cell + 0.0035f * hills(u, v, 26, 26, seed + 1);
        float corner = tall * (0.45f + 0.35f * unit(hash(id, 5))), shrink = 0.0065f + 0.004f * unit(hash(id, 6));
        float qx = std::fabs(px) - (wide - shrink - corner), qy = std::fabs(py) - (tall - shrink - corner);
        float e = corner - std::hypot(std::max(qx, 0.0f), std::max(qy, 0.0f)) - std::min(std::max(qx, qy), 0.0f);
        float near = std::hypot(px / wide, py / tall) * 0.75f;
        float grit = clouds(u, v, int(90 * size), int(90 * size), 5, seed + 3, 0.7f), lump = clouds(u, v, int(14 * size), int(14 * size), 4, seed + 4 + (id & 31));
        float body = step(0, 0.004f, e + 0.0012f * grit), side = clamp01(e / (cell * 0.3f)), dome = 0.55f * (1 - std::pow(1 - side, 3)) + 0.45f * clamp01(1 - 1.3f * near * near);
        static const uint32_t tones[] = {0x7b7874, 0x656564, 0x8d8579, 0x5b5a5c, 0x97908a, 0x726a62};
        Color stone = rgb(tones[hash(id) % 6]) * (0.85f + 0.3f * unit(hash(id, 2)));
        stone = stone * (1 + 0.16f * grit + 0.18f * lump);
        Cell crystal = cells(u, v, int(420 * size), int(420 * size), seed + 5);
        stone = stone * (0.88f + 0.24f * unit(crystal.id));
        Color sand = rgb(0x6f6048) * (0.8f + 0.35f * grit);
        // Moss keeps off the middle line, where another row may follow.
        float moss = step(0.05f, 0.5f, clouds(u, v, 5, 5, 5, seed + 6)) * (1 - body) * step(0.001f, 0.005f, tall - std::fabs(y - row - 0.5f) * cell);
        sand = mix(sand, rgb(0x4b5a22) * (0.8f + 0.4f * grit), moss);
        float h = mix(0.0015f * grit, 0.004f + 0.015f * dome + 0.0011f * grit + 0.0034f * lump + 0.004f * unit(id), body);
        return Point{mix(sand, stone, body), clamp01(mix(0.95f, 0.62f + 0.14f * grit - 0.12f * dome, body)), 0, h};
    });
}

Result mud(int n, float size, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float wu = u + 0.018f * clouds(u, v, 7, 7, 5, seed, 0.6f), wv = v + 0.018f * clouds(u, v, 7, 7, 5, seed + 1, 0.6f);
        int p = int(size / 0.085f);
        Cell a = cells(wu, wv, p, p, seed + 2), b = cells(wu, wv, p * 3, p * 3, seed + 3);
        float cell = size / p, e = a.edge * cell, width = 0.0025f + 0.0035f * unit(a.id) ;
        float gap = step(width, width * 0.4f, e), curl = step(0.03f, 0, e), hair = step(0.04f, 0.0f, b.edge) * step(0.4f, 0.7f, unit(hash(a.id)));
        float fine = clouds(u, v, 100, 100, 5, seed + 4, 0.7f), slow = clouds(u, v, 4, 4, 5, seed + 5);
        Color c = mix(rgb(0x9c7f5f), rgb(0xc4aa88), clamp01(0.5f + 0.35f * slow + 0.2f * fine + 0.3f * curl * 0.6f + 0.3f * (unit(a.id) - 0.5f)));
        c = mix(c, rgb(0x2d2118), gap * 0.92f) * (1 - 0.35f * hair);
        return Point{c, clamp01(0.88f + 0.06f * fine), 0, 0.0035f * curl + 0.0005f * fine + 0.0015f * slow + 0.002f * unit(a.id) - 0.017f * gap - 0.0009f * hair};
    });
}

Result sand(int n, float size, float ripples, Color light, Color dark, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float w = 0.05f * clouds(u, v, 3, 3, 4, seed), f = fract((v + w) * std::round(size / 0.085f) + 0.6f * hills(u, v, 4, 6, seed + 1));
        float wave = f < 0.7f ? step(0, 0.7f, f) : step(1, 0.7f, f);
        float slow = clouds(u, v, 3, 3, 5, seed + 2), fine = clouds(u, v, int(170 * size), int(170 * size), 3, seed + 3, 0.8f);
        Cell g = cells(u, v, int(1000 * size), int(1000 * size), seed + 4);
        float t = unit(g.id);
        Color c = mix(dark, light, clamp01(0.5f + 0.25f * slow + 0.2f * (wave - 0.5f) * ripples + 0.5f * (t - 0.5f)));
        if (t > 0.965f) c = c * 0.35f;
        return Point{c, clamp01(0.9f - 0.25f * (t > 0.93f && t < 0.965f ? 1.f : 0.f)), 0, 0.0075f * ripples * wave + 0.003f * slow + 0.00035f * fine + 0.00045f * (1 - g.near)};
    });
}

Result snow(int n, float size, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float slow = clouds(u, v, 3, 3, 4, seed), mid = clouds(u, v, int(22 * size), int(22 * size), 4, seed + 1, 0.55f), fine = clouds(u, v, int(260 * size), int(260 * size), 3, seed + 2, 0.8f);
        Cell g = cells(u, v, int(900 * size), int(900 * size), seed + 3);
        bool spark = unit(g.id) > 0.955f;
        Color c = mix(rgb(0xe4ebf4), rgb(0xfbfcfd), clamp01(0.6f + 0.4f * mid + 0.2f * fine));
        return Point{c, spark ? 0.12f : 0.72f + 0.1f * fine, 0, 0.011f * slow + 0.0032f * mid + 0.0007f * fine + 0.0006f * unit(g.id)};
    });
}

/// Moss and short grass: thousands of blades that lie over each other.
Result blades(int n, float size, float length, float width, int count, Color low, Color high, Color dry, float dryShare, float depth, uint32_t seed) {
    std::vector<Field> layers;
    for (int i = 0; i < 4; i++) layers.push_back(strokes(n, {int(count * size * size), length / size, width / size, 0, 3.1416f, 0.9f, 0.6f}, seed + uint32_t(i)));
    return paint(n, [=, &layers](float u, float v, int x, int y) {
        float top = 0, h = 0;
        for (int i = 0; i < 4; i++) { float k = layers[i].at(x, y); if (k > 0.12f) { top = (i + k) / 4; h = i + k; } }
        float slow = clouds(u, v, int(7 * size) + 1, int(7 * size) + 1, 5, seed + 9, 0.6f), fine = clouds(u, v, 60, 60, 4, seed + 10);
        Color c = mix(low, high, clamp01(top * 0.85f + 0.25f * slow + 0.12f * fine));
        c = mix(c, dry, dryShare * step(0.1f, 0.8f, slow + 0.7f * fine + 0.3f * top));
        return Point{c, clamp01(0.8f - 0.12f * top), 0, depth * (h / 4 + 0.9f * slow)};
    });
}

Result asphalt(int n, float size, uint32_t seed) {
    Heap h{{{60000, 0.0012f, 0.003f, 0.7f, 0.4f, 0.6f, 0.3f}, {13000, 0.003f, 0.0065f, 0.7f, 0.45f, 0.75f, 0.3f}},
           {rgb(0x3b3a39), rgb(0x4b4947), rgb(0x55514c), rgb(0x302f30), rgb(0x68625a)}, rgb(0x1b1a1a), 0.0022f, 0.82f, 0.25f, 0.0006f};
    return heap(n, size, h, seed);
}

} // namespace

void addStone(std::vector<Kind>& all) {
    auto add = [&](const char* id, float size, Placement p, std::function<Result(int)> make) { all.push_back({id, size, std::move(make), p}); };
    const Placement blend{Placement::blend, 0, 0}, tile{Placement::tile, 0, 0};
    add("marble-white", 1.5f, blend, [](int n) { return marble(n, {rgb(0xefedea), rgb(0xcfd1d3), rgb(0x73777c), rgb(0xb79f78), 0.75f, 0.75f, 0.12f, 2}, 201); });
    add("marble-black", 1.5f, blend, [](int n) { return marble(n, {rgb(0x17171a), rgb(0x2b2a2c), rgb(0xe3ddd2), rgb(0xc08a45), 0.9f, 0.6f, 0.1f, 2}, 207); });
    add("marble-green", 1.5f, blend, [](int n) { return marble(n, {rgb(0x1d3a2c), rgb(0x3b6048), rgb(0xb8cdb6), rgb(0x0c1a13), 0.8f, 0.95f, 0.12f, 3}, 203); });
    add("granite-gray", 0.8f, blend, [](int n) { return granite(n, 0.8f, {rgb(0xb9b6b1), rgb(0xa09c98), rgb(0xd9d5cf), rgb(0x2b2a2b), 0.0075f, 0.17f, 0.000002f, 0.17f}, 204); });
    add("granite-rough", 1.0f, blend, [](int n) { return granite(n, 1.0f, {rgb(0xb49c8c), rgb(0x9f8d80), rgb(0xcbbfb2), rgb(0x34302e), 0.008f, 0.72f, 0.0042f, 0.13f}, 205); });
    add("limestone", 1.2f, blend, [](int n) { return grainy(n, 1.2f, {rgb(0xdccfb6), rgb(0xb9a688), rgb(0xa8895f), 0.0009f, 0.00018f, 0.12f, 0.25f, 0, 0.25f, 0, 0.78f, 0.35f}, 206); });
    add("sandstone", 1.2f, blend, [](int n) { return grainy(n, 1.2f, {rgb(0xdbb07d), rgb(0xa8713f), rgb(0x8d5030), 0.0016f, 0.0004f, 0.04f, 1, 0, 0.5f, 0, 0.92f, 0.4f}, 208); });
    add("slate", 1.2f, blend, [](int n) { return slate(n, 1.2f, 209); });
    add("travertine", 1.2f, blend, [](int n) { return travertine(n, 1.2f, 210); });
    add("terrazzo", 0.8f, blend, [](int n) { return terrazzo(n, 0.8f, 211); });
    add("cobblestone", 1.6f, {Placement::courses, 14, 13}, [](int n) { return cobbles(n, 1.6f, 14, 212); });
    add("pebbles", 1.0f, blend, [](int n) { return heap(n, 1.0f, {{{9000, 0.004f, 0.009f, 0.7f, 0.12f, 0.1f, 0.6f}, {2600, 0.01f, 0.024f, 0.65f, 0.14f, 0.12f, 1}},
        {rgb(0x8f8b85), rgb(0xb8b0a3), rgb(0x6a6663), rgb(0xa58d74), rgb(0xd3ccbf), rgb(0x57585c), rgb(0x8a6a55)}, rgb(0x3f362c), 0.009f, 0.5f, 0.2f}, 213); });
    add("gravel", 1.0f, blend, [](int n) { return heap(n, 1.0f, {{{30000, 0.002f, 0.005f, 0.7f, 0.26f, 0.35f, 0.6f}, {9000, 0.006f, 0.013f, 0.68f, 0.24f, 0.35f, 1}},
        {rgb(0x827e78), rgb(0x9a948b), rgb(0x69655f), rgb(0xa79f93), rgb(0x57534f)}, rgb(0x3b352e), 0.006f, 0.86f, 0.3f}, 214); });

    add("brick-red", 1.92f, {Placement::courses, 24, 8}, [](int n) { return bricks(n, 1.92f, {8, 24, 0.0105f, 0.003f, 0.0012f, rgb(0xa8523a), rgb(0x86392a), rgb(0x4d2a25), rgb(0xb9b0a2), 0.35f}, 220); });
    add("brick-old", 1.92f, {Placement::courses, 24, 8}, [](int n) { return bricks(n, 1.92f, {8, 24, 0.013f, 0.007f, 0.0035f, rgb(0xb0745a), rgb(0x8f4a35), rgb(0x57423c), rgb(0x9c8f7c), 0.5f, 0, 1.6f}, 221); });
    add("brick-whitewashed", 1.92f, {Placement::courses, 24, 8}, [](int n) { return bricks(n, 1.92f, {8, 24, 0.012f, 0.006f, 0.003f, rgb(0xa9604a), rgb(0x87412f), rgb(0x57423c), rgb(0xa79d8c), 0.4f, 0, 1.3f, 0.95f}, 222); });
    add("tile-subway", 1.2f, {Placement::courses, 16, 8}, [](int n) { return bricks(n, 1.2f, {8, 16, 0.0026f, 0.0016f, 0.0002f, rgb(0xf0eee8), rgb(0xe9e6de), rgb(0xf2f1ec), rgb(0xa8a49c), 0.05f, 1, 0, 0, false, 0.0014f}, 223); });
    add("tile-zellige", 1.0f, {Placement::courses, 10, 10}, [](int n) { return bricks(n, 1.0f, {10, 10, 0.002f, 0.002f, 0.0009f, rgb(0x1f6f6b), rgb(0x2f8f83), rgb(0x174e55), rgb(0xb9b2a4), 0.55f, 1, 0.35f, 0, true, 0.0016f}, 224); });
    add("tile-terracotta", 1.2f, {Placement::courses, 6, 6}, [](int n) { return bricks(n, 1.2f, {6, 6, 0.008f, 0.004f, 0.0012f, rgb(0xc27a52), rgb(0xa45e3b), rgb(0x8c4a30), rgb(0xa99c89), 0.3f, 0.12f, 0.7f, 0, true, 0.003f}, 225); });

    add("plaster-smooth", 1.5f, blend, [](int n) { return grainy(n, 1.5f, {rgb(0xefe9de), rgb(0xdfd6c7), rgb(0xcdbfa9), 0.0007f, 0.00005f, 0.015f, 0, 1, 0, 0, 0.74f, 0.25f}, 230); });
    add("plaster-venetian", 1.5f, blend, [](int n) { return grainy(n, 1.5f, {rgb(0xd9a679), rgb(0xb67b50), rgb(0x9b6340), 0.0003f, 0.000015f, 0, 0, 1.6f, 0, 0, 0.3f, 0.5f}, 231); });
    add("stucco", 1.2f, blend, [](int n) { return grainy(n, 1.2f, {rgb(0xe8dcc6), rgb(0xcfbd9f), rgb(0xb69f7c), 0.0017f, 0.0011f, 0.05f, 0, 0, 0.12f, 0, 0.93f, 0.3f}, 232); });
    add("plaster-old", 1.8f, blend, [](int n) { return grainy(n, 1.8f, {rgb(0xd8c8a9), rgb(0xb49e7b), rgb(0x86694a), 0.0016f, 0.0001f, 0.08f, 0, 0.8f, 0, 1, 0.86f, 0.75f}, 233); });
    add("concrete-smooth", 1.8f, blend, [](int n) { return grainy(n, 1.8f, {rgb(0xb3b0aa), rgb(0x908d87), rgb(0x7c7973), 0.0005f, 0.00004f, 0.25f, 0, 0.35f, 0.05f, 0, 0.62f, 0.5f}, 234); });
    add("concrete-rough", 1.5f, blend, [](int n) { return grainy(n, 1.5f, {rgb(0xa6a199), rgb(0x7d7972), rgb(0x625d56), 0.0014f, 0.0005f, 0.6f, 0, 0, 0.35f, 0, 0.9f, 0.6f}, 235); });
    add("asphalt", 1.0f, blend, [](int n) { return asphalt(n, 1.0f, 236); });

    add("soil", 1.0f, blend, [](int n) { return heap(n, 1.0f, {{{120000, 0.0008f, 0.0022f, 0.85f, 0.3f, 0, 0.6f}, {15000, 0.002f, 0.005f, 0.85f, 0.25f, 0, 0.7f}, {700, 0.005f, 0.013f, 0.8f, 0.2f, 0, 0.7f}},
        {rgb(0x44352a), rgb(0x514034), rgb(0x382b22), rgb(0x5c4a3b), rgb(0x4a3b2f)}, rgb(0x2a201a), 0.0045f, 0.93f, 0.55f, 0.006f}, 240); });
    add("mud-cracked", 1.4f, blend, [](int n) { return mud(n, 1.4f, 241); });
    add("sand-rippled", 1.2f, blend, [](int n) { return sand(n, 1.2f, 1, rgb(0xe2c696), rgb(0xb98f5c), 242); });
    add("sand-beach", 0.8f, blend, [](int n) { return sand(n, 0.8f, 0, rgb(0xe6d6b8), rgb(0xb7a07c), 243); });
    add("snow", 1.5f, blend, [](int n) { return snow(n, 1.5f, 244); });
    add("moss", 0.6f, blend, [](int n) { return blades(n, 0.6f, 0.009f, 0.0011f, 90000, rgb(0x1f2b0d), rgb(0x7d9632), rgb(0x8a7a3a), 0.35f, 0.006f, 245); });
    add("grass-short", 0.8f, blend, [](int n) { return blades(n, 0.8f, 0.045f, 0.0024f, 14000, rgb(0x16230a), rgb(0x6f8f35), rgb(0xa39455), 0.35f, 0.012f, 246); });
    add("fallen-leaves", 1.0f, blend, [](int n) { return heap(n, 1.0f, {{{9000, 0.002f, 0.006f, 0.4f, 0.5f, 0.8f, 0.4f}, {1500, 0.03f, 0.052f, 0.42f, 0, 1, 2.6f, true}},
        {rgb(0x9a5a2b), rgb(0xb5843c), rgb(0x744024), rgb(0x8a6b3f), rgb(0xa04a28), rgb(0x604731), rgb(0x7c6238)}, rgb(0x2b1f14), 0.0028f, 0.7f, 0.4f, 0.004f, 0, true}, 247); });
}

} // namespace pg::synth
