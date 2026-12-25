#include "pg_synth_kinds.hpp"

// Wood, bark, cork, paper and leaves.
namespace pg::synth {

namespace {

struct Wood {
    Color light, dark, pore;
    float ring;            // meters between growth rings
    float late;            // how strongly the dark part of a ring shows
    float pores;           // how strongly open pores show
    float fleck = 0;       // pale rays across the grain
    float knots = 0;       // chance of a knot in a board
    int boards = 5;
    float gap = 0;         // meters; 0 is glued edge to edge
    float gloss = 0.45f;   // roughness of the finish
    float worn = 0;        // gray, dry and split by weather
    float tint = 0.18f;    // difference between boards
    float ripple = 0;      // silky bands across the grain
    int joints = 0;        // boards end somewhere along the length
};

Result wood(int n, float size, const Wood& w, uint32_t seed) {
    Field fibers = strokes(n, {int(26000 * size * size), 0.05f / size, 0.00035f / size, 1.5708f, 0.012f, 0.02f, 0.7f}, seed + 1);
    Field pores = strokes(n, {int(60000 * size * size), 0.007f / size, 0.0004f / size, 1.5708f, 0.02f, 0, 0.7f}, seed + 2);
    Field rays = w.fleck > 0 ? strokes(n, {int(9000 * size * size), 0.006f / size, 0.0007f / size, 1.45f, 0.25f, 0, 0.7f}, seed + 3) : Field(1);
    // Fine lines along the grain, darker and lighter than the wood around them.
    Field lines = strokes(n, {int(42000 * size * size), 0.028f / size, 0.0005f / size, 1.5708f, 0.015f, 0.03f, 0.8f}, seed + 21);
    Field cracks = w.worn > 0 ? strokes(n, {int(420 * size * size), 0.16f / size, 0.0011f / size, 1.5708f, 0.03f, 0.05f, 0.8f}, seed + 4) : Field(1);
    float board = size / w.boards;
    return paint(n, [=, &fibers, &pores, &rays, &lines, &cracks](float u, float v, int px, int py) {
        int k = std::min(w.boards - 1, int(u * w.boards));
        auto r = [&](int i) { return rnd(uint32_t(k), uint32_t(i), seed); };
        float across = (u * w.boards - k - 0.5f) * board, edge = board * 0.5f - std::fabs(across);
        float end = 1;
        uint32_t piece = 0;
        if (w.joints > 0) {
            float p = fract(v + r(9)) * w.joints;
            piece = uint32_t(p);
            float f = p - std::floor(p);
            end = std::min(f, 1 - f) * size / w.joints;
        }
        auto q = [&](int i) { return rnd(uint32_t(k) + piece * 64, uint32_t(i), seed + 40); };
        int own = int(hash(uint32_t(k) + piece * 64, seed) & 0xffff);
        // A board is a slice of a trunk: rings around a line that runs a little askew.
        float slow = hills(u, v, 1, 2, seed + 11 + own) * 0.5f + 0.35f * std::sin(6.2832f * (v + q(1)));
        float x = across + (q(2) - 0.5f) * board * 1.6f + 0.007f * slow + 0.0025f * hills(u, v, std::max(1, int(8 * size)), std::max(1, int(5 * size)), seed + 12 + own);
        float depth = 0.012f + 0.06f * q(3) * q(3) + 0.02f * (1 + std::sin(6.2832f * (v + q(4)))) + 0.005f * hills(u, v, 1, 5, seed + 13 + own);
        float knot = 0, swirl = 0;
        if (q(5) < w.knots) {
            float ky = (fract(v - q(6) + 0.5f) - 0.5f) * size, kx = across - (q(7) - 0.5f) * board * 0.5f, core = 0.006f + 0.011f * q(8);
            float d = std::sqrt(kx * kx + ky * ky * 0.45f) * (1 + 0.12f * hills(u, v, int(30 * size) + 1, int(30 * size) + 1, seed + 14));
            swirl = 0.045f * std::exp(-d * d / (9 * core * core));
            knot = step(core * 1.25f, core * 0.85f, d);
        }
        float radius = std::sqrt(x * x + depth * depth) + swirl + 0.00035f * hills(u, v, int(90 * size), int(14 * size), seed + 15);
        float ring = radius / w.ring;
        ring += 0.55f * hills(ring * 0.13f, q(1), 64, 8, seed + 16);
        int year = int(std::floor(ring));
        float f = ring - year, strong = 0.55f + 0.45f * rnd(uint32_t(year), uint32_t(own));
        float late = std::pow(f, 2.2f) * step(1, 0.93f, f) * strong;
        float early = step(0.45f, 0.05f, f);
        float fiber = fibers.at(px, py), pore = pores.at(px, py) * (0.35f + 0.65f * early) * w.pores;
        float streak = clouds(u, v, int(170 * size), std::max(1, int(3 * size)), 3, seed + 17 + own, 0.65f);
        float patch = clouds(u, v, int(5 * size) + 1, std::max(1, int(2 * size)), 3, seed + 18 + own);
        float line = lines.at(px, py), grain = clouds(u, v, int(620 * size), std::max(1, int(9 * size)), 2, seed + 22 + own, 0.6f);
        float t = clamp01(0.14f + w.late * late + 0.26f * streak + 0.16f * patch + 0.14f * fiber + 0.2f * line + 0.16f * grain);
        Color c = mix(w.light, w.dark, t);
        // Dry fibers scatter white light. Without them wood is one saturated color, like plastic.
        float gray = (c.r + c.g + c.b) / 3, dry = clamp01(0.2f + 0.22f * grain - 0.18f * late + 0.1f * patch);
        c = mix(c, Color{gray * 1.1f, gray * 1.03f, gray * 0.94f}, dry);
        c = c * (1 + w.tint * 2 * (q(10) - 0.5f));
        c = mix(c, c * Color{1.08f, 0.98f, 0.86f}, q(11) * 0.6f);
        if (w.ripple > 0) c = c * (1 + w.ripple * hills(u, v, int(7 * size) + 1, int(75 * size), seed + 19 + own));
        c = mix(c, w.pore, 0.85f * pore);
        float ray = w.fleck > 0 ? w.fleck * rays.at(px, py) : 0;
        c = mix(c, w.light * 1.12f, 0.45f * ray);
        if (knot > 0) {
            float rings = 0.5f + 0.5f * std::sin(radius * 5200);
            c = mix(c, mix(w.dark * 0.55f, w.dark * 0.28f, rings), knot * 0.9f);
        }
        float height = 0.00005f * late - 0.00026f * pore + 0.00004f * streak + 0.00003f * grain - 0.00003f * line + 0.00002f * fiber;
        float rough = w.gloss + 0.1f * streak + 0.24f * pore - 0.1f * late + 0.07f * patch + 0.09f * grain + 0.08f * line;
        if (w.worn > 0) {
            float gray = w.worn * clamp01(0.75f + 0.4f * patch + 0.25f * streak), split = cracks.at(px, py);
            float light = 0.6f + 0.55f * (1 - late) + 0.25f * streak;
            c = mix(c, Color{0.235f, 0.222f, 0.2f} * light, gray * (1 - 0.35f * knot));
            c = c * (1 - 0.88f * split * w.worn);
            height += w.worn * (0.00065f * late + 0.00022f * streak - 0.0032f * split);
            rough = mix(rough, 0.88f, w.worn);
        }
        if (w.gap > 0) {
            float side = std::min(edge, end), wobble = 0.25f * w.gap * hills(u, v, int(20 * size) + 1, int(20 * size) + 1, seed + 20);
            float g = step(w.gap * 0.5f + 0.0003f, w.gap * 0.5f - 0.0003f, side + wobble), rim = step(w.gap * 0.5f + 0.0022f, w.gap * 0.5f, side + wobble);
            c = mix(c, c * 0.62f, rim * 0.7f);
            c = mix(c, Color{0.012f, 0.009f, 0.007f}, g * 0.95f);
            height += -0.0011f * rim * rim - 0.004f * g + 0.0006f * (q(12) - 0.5f);
            rough = mix(rough, 0.95f, g);
        }
        return Point{c, clamp01(rough), 0, height};
    });
}

Result bark(int n, float size, Color ridge, Color face, Color crack, float plates, float deep, float moss, uint32_t seed) {
    int px = std::max(3, int(size * plates)), py = std::max(2, int(size * plates * 0.3f));
    return paint(n, [=](float u, float v, int, int) {
        float wu = u + 0.035f * clouds(u, v, 3, 2, 4, seed + 1) / (size * 2), wv = v + 0.05f * clouds(u, v, 4, 2, 3, seed + 2) / (size * 2);
        Cell a = cells(wu, wv, px, py, seed + 3), b = cells(wu + 0.013f * clouds(u, v, 9, 5, 3, seed + 7), wv, px * 2, py * 3, seed + 4);
        float plate = step(0.02f, 0.3f, a.edge), small = step(0.0f, 0.22f, b.edge);
        float layers = clouds(u, v, int(14 * size) + 2, int(60 * size), 4, seed + 5, 0.6f), grit = clouds(u, v, int(120 * size), int(90 * size), 3, seed + 6, 0.65f);
        float h = plate * (0.62f + 0.2f * unit(a.id)) + 0.28f * plate * small + 0.16f * plate * layers + 0.05f * grit;
        Color c = mix(crack, mix(face, ridge, clamp01(0.45f + 0.5f * layers + 0.35f * grit)), clamp01(h * 1.25f));
        c = c * (0.82f + 0.36f * unit(b.id));
        float green = moss * step(0.1f, 0.6f, clouds(u, v, 3, 3, 5, seed + 8) + 0.4f * grit);
        c = mix(c, Color{0.095f, 0.115f, 0.035f} * (0.8f + 0.5f * grit), green * 0.75f);
        return Point{c, clamp01(0.88f + 0.08f * grit), 0, deep * h};
    });
}

Result birch(int n, float size, uint32_t seed) {
    Field marks = strokes(n, {int(520 * size * size), 0.035f / size, 0.0022f / size, 0, 0.04f, 0.05f, 0.75f}, seed + 1);
    Field peel = strokes(n, {int(150 * size * size), 0.12f / size, 0.0012f / size, 0, 0.1f, 0.3f, 0.7f}, seed + 2);
    return paint(n, [=, &marks, &peel](float u, float v, int px, int py) {
        float bands = clouds(u, v, 2, int(70 * size), 4, seed + 3, 0.6f), patch = clouds(u, v, 4, 5, 5, seed + 4), fine = clouds(u, v, int(60 * size), int(300 * size), 3, seed + 5);
        float scar = step(0.3f, 0.5f, clouds(u, v, 3, 4, 5, seed + 6, 0.55f) + 0.08f * fine);
        Color c = mix(rgb(0xe9e3d8), rgb(0xcdbba6), clamp01(0.4f + 0.6f * patch + 0.3f * bands));
        c = mix(c, rgb(0xb98d6b), 0.4f * step(0.3f, 0.8f, patch));
        float m = marks.at(px, py), p = peel.at(px, py);
        c = mix(c, rgb(0x3a2c24), clamp01(1.1f * m));
        c = mix(c, mix(rgb(0x2b241f), rgb(0x5b4a3d), clamp01(0.5f + fine)), scar * 0.92f);
        c = mix(c, rgb(0x9c6c4a), 0.6f * p * (1 - scar));
        return Point{c, clamp01(0.58f + 0.12f * fine + 0.25f * scar), 0, 0.00012f * bands + 0.0007f * m + 0.0005f * p + scar * (0.0012f + 0.0012f * clouds(u, v, int(40 * size), int(60 * size), 4, seed + 7))};
    });
}

Result cork(int n, float size, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float w = 0.004f * clouds(u, v, 40, 40, 2, seed) / size;
        Cell a = cells(u + w, v - w, int(150 * size), int(150 * size), seed + 1), b = cells(u, v, int(420 * size), int(420 * size), seed + 2);
        float tone = unit(a.id), dark = tone > 0.86f ? 1.f : 0.f, seam = step(0.12f, 0.0f, a.edge);
        Color c = mix(rgb(0xc99a63), rgb(0xa8743f), tone);
        c = mix(c, rgb(0x5a3a20), dark * 0.75f);
        c = c * (0.86f + 0.28f * unit(b.id)) * (1 - 0.35f * seam);
        float pit = step(0.93f, 1, unit(hash(a.id))) * step(0.5f, 0.2f, a.near);
        c = c * (1 - 0.6f * pit);
        return Point{c, clamp01(0.82f + 0.1f * unit(b.id)), 0, 0.00025f * tone - 0.0003f * seam - 0.0012f * pit + 0.0001f * unit(b.id)};
    });
}

Result paper(int n, float size, Color c0, float coarse, float flute, uint32_t seed) {
    Field f = strokes(n, {int(90000 * size * size * (0.4f + coarse)), 0.004f / size, 0.00012f * (1 + 2 * coarse) / size, 0, 3.1416f, 1.8f, 0.7f}, seed);
    Field g = strokes(n, {int(12000 * size * size * coarse) + 1, 0.003f / size, 0.0003f / size, 0, 3.1416f, 1.8f, 0.8f}, seed + 1);
    return paint(n, [=, &f, &g](float u, float v, int px, int py) {
        float cloud = clouds(u, v, int(30 * size) + 1, int(30 * size) + 1, 5, seed + 2, 0.65f), a = f.at(px, py), b = g.at(px, py);
        float wave = flute > 0 ? std::sin(6.2832f * std::round(size / 0.0065f) * u) : 0;
        Color c = c0 * (0.94f + 0.05f * cloud + 0.08f * a);
        c = mix(c, c0 * 0.45f, 0.5f * b * coarse);
        c = c * (1 + 0.03f * wave * flute);
        return Point{c, clamp01(0.86f - 0.06f * a + 0.05f * cloud), 0, 0.00002f * cloud + (0.00002f + 0.00003f * coarse) * a + 0.00006f * flute * wave};
    });
}

/// The skin of one leaf: branching veins around small cells.
Result leaf(int n, float size, Color cell, Color vein, Color spot, float dry, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float wu = u + 0.012f * clouds(u, v, 5, 5, 4, seed), wv = v + 0.012f * clouds(u, v, 5, 5, 4, seed + 1);
        Cell a = cells(wu, wv, int(70 * size) + 2, int(45 * size) + 2, seed + 2), b = cells(wu, wv, int(300 * size), int(300 * size), seed + 3), c = cells(wu, wv, int(1100 * size), int(1100 * size), seed + 4);
        float big = step(0.05f, 0.008f, a.edge), mid = step(0.09f, 0.0f, b.edge), small = step(0.2f, 0, c.edge);
        float cloud = clouds(u, v, int(14 * size) + 2, int(14 * size) + 2, 5, seed + 5, 0.6f);
        Color k = mix(cell, vein, clamp01(0.42f * big + 0.2f * mid + 0.1f * small));
        k = k * (0.92f + 0.24f * cloud + 0.1f * unit(b.id));
        float s = step(0.25f, 0.75f, cloud + 0.4f * unit(a.id) - 0.35f + dry * 0.25f);
        k = mix(k, spot, s * (0.25f + 0.6f * dry));
        float dome = clamp01(b.edge * 2.2f);
        return Point{k, clamp01(0.42f + 0.25f * dry + 0.1f * cloud - 0.05f * dome), 0, 0.00012f * dome - 0.00018f * big + 0.0006f * dry * cloud + 0.00002f * clamp01(c.edge * 2)};
    });
}

} // namespace

void addWood(std::vector<Kind>& all) {
    auto add = [&](const char* id, float size, Wood w, uint32_t seed, float shift = 1) {
        all.push_back({id, size, [=](int n) { return wood(n, size, w, seed); }, {Placement::lanes, w.boards, 0}});
    };
    add("oak-natural", 1.0f, {rgb(0xc9a06c), rgb(0x8f6338), rgb(0x5a3b20), 0.0042f, 0.62f, 0.8f, 0.8f, 0.05f, 6, 0, 0.54f}, 101);
    add("oak-planks-worn", 1.6f, {rgb(0xa67c4d), rgb(0x5d3c20), rgb(0x24160c), 0.0045f, 0.75f, 1, 0.4f, 0.35f, 10, 0.0022f, 0.62f, 0.12f, 0.34f, 0, 1}, 102);
    add("walnut", 1.0f, {rgb(0x7f5638), rgb(0x3d2416), rgb(0x1d100a), 0.0052f, 0.8f, 0.7f, 0, 0.05f, 5, 0, 0.52f, 0, 0.22f, 0.05f}, 103);
    add("pine-knotty", 1.0f, {rgb(0xdcbd8c), rgb(0xae7c48), rgb(0x8f6335), 0.0060f, 0.9f, 0.2f, 0, 0.75f, 7, 0.0006f, 0.6f, 0, 0.14f}, 104);
    add("cherry", 1.0f, {rgb(0xb67a54), rgb(0x7d4a30), rgb(0x4d2a1a), 0.0048f, 0.55f, 0.45f, 0.35f, 0.03f, 5, 0, 0.52f, 0, 0.18f, 0.05f}, 105);
    add("maple", 1.0f, {rgb(0xdfc8a4), rgb(0xb8936a), rgb(0x8d6a48), 0.0050f, 0.42f, 0.3f, 0.25f, 0.03f, 6, 0, 0.54f, 0, 0.12f, 0.05f}, 106);
    add("mahogany", 1.0f, {rgb(0x87492f), rgb(0x4a2418), rgb(0x220e08), 0.0062f, 0.55f, 0.85f, 0.2f, 0, 4, 0, 0.46f, 0, 0.16f, 0.09f}, 107);
    add("ebony", 0.8f, {rgb(0x3a2d26), rgb(0x130e0c), rgb(0x070505), 0.0040f, 0.7f, 0.5f, 0, 0, 5, 0, 0.44f, 0, 0.22f}, 108);
    add("teak-deck", 1.2f, {rgb(0xb27f4a), rgb(0x7a4b25), rgb(0x3f2612), 0.0050f, 0.6f, 0.7f, 0, 0, 12, 0.0052f, 0.55f, 0.18f, 0.2f, 0, 1}, 109);
    add("barn-wood", 1.6f, {rgb(0x95795a), rgb(0x4f3a28), rgb(0x1f1610), 0.0048f, 0.9f, 0.6f, 0, 0.55f, 9, 0.005f, 0.85f, 0.92f, 0.4f}, 110);
    auto plain = [&](const char* id, float size, std::function<Result(int)> make) { all.push_back({id, size, make, {Placement::blend, 0, 0}}); };
    plain("bark-oak", 1.0f, [](int n) { return bark(n, 1.0f, rgb(0x8d8071), rgb(0x5b4c3e), rgb(0x1d1611), 22, 0.017f, 0.45f, 111); });
    plain("bark-pine", 1.0f, [](int n) { return bark(n, 1.0f, rgb(0xa7714c), rgb(0x6b4129), rgb(0x20130c), 13, 0.02f, 0.05f, 112); });
    plain("bark-birch", 0.8f, [](int n) { return birch(n, 0.8f, 113); });
    plain("cork", 0.4f, [](int n) { return cork(n, 0.4f, 114); });
    plain("paper", 0.25f, [](int n) { return paper(n, 0.25f, rgb(0xeee7d8), 0.15f, 0, 115); });
    plain("cardboard", 0.4f, [](int n) { return paper(n, 0.4f, rgb(0xb58c5f), 1, 1, 116); });
    plain("leaf-green", 0.12f, [](int n) { return leaf(n, 0.12f, rgb(0x47702a), rgb(0x9db35a), rgb(0x7d8a35), 0, 117); });
    plain("leaf-autumn", 0.12f, [](int n) { return leaf(n, 0.12f, rgb(0x9c4f27), rgb(0xc99045), rgb(0x5f3320), 0.8f, 118); });
}

} // namespace pg::synth
