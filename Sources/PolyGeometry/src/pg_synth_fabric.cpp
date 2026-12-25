#include "pg_synth_kinds.hpp"

// Cloth, leather, skin, glass, water, ice and honey.
namespace pg::synth {

namespace {

struct Cloth {
    float thread;                 // meters from one thread to the next
    int over, shift;              // a warp thread lies over `over` of every `shift + over`... see below
    int repeat;                   // threads until the weave starts again
    Color warp, weft; float vary; // color difference between threads
    float fuzz;                   // loose fibers
    float twist = 1, slub = 0.3f; // visible twist, thick spots
    float rough = 0.85f, depth = 1;
    bool satin = false;
};
Result cloth(int n, float size, const Cloth& c, uint32_t seed) {
    int p = std::max(c.repeat, int(std::round(size / c.thread / c.repeat)) * c.repeat);
    Field fuzz = strokes(n, {int(c.fuzz * 60000 * size * size) + 1, 0.006f / size, 0.00012f / size, 0, 3.1416f, 2.2f, 0.7f}, seed + 1);
    return paint(n, [=, &fuzz](float u, float v, int px, int py) {
        float wu = u + 0.12f / p * hills(u, v, 30, 20, seed + 2), wv = v + 0.12f / p * hills(u, v, 20, 30, seed + 3);
        float x = wu * p, y = wv * p;
        int i = int(std::floor(x)), j = int(std::floor(y));
        float fx = x - i, fy = y - j;
        bool up = wrap(i * c.shift + j, c.repeat) < c.over;
        uint32_t wi = uint32_t(wrap(i, p)), we = uint32_t(wrap(j, p));
        float thickA = 0.86f + c.slub * 0.35f * hills(rnd(wi, 1, seed), v, 64, int(18 * size) + 2, seed + 4), thickB = 0.86f + c.slub * 0.35f * hills(u, rnd(we, 2, seed), int(18 * size) + 2, 64, seed + 5);
        // Each thread is round and dips where the other one crosses over it.
        auto body = [](float f, float thick) { float d = (2 * f - 1) / thick; return d * d < 1 ? std::sqrt(1 - d * d) : 0.f; };
        auto same = [&](int di, int dj) { return (wrap((i + di) * c.shift + j + dj, c.repeat) < c.over) == up; };
        float along = up ? fy : fx;
        float rise = 1;
        if (along < 0.5f && !same(up ? 0 : -1, up ? -1 : 0)) rise = step(-0.25f, 0.5f, along);
        if (along >= 0.5f && !same(up ? 0 : 1, up ? 1 : 0)) rise = step(1.25f, 0.5f, along);
        float ha = body(fx, thickA) * (up ? 0.55f + 0.45f * rise : 0.28f), hb = body(fy, thickB) * (up ? 0.28f : 0.55f + 0.45f * rise);
        bool top = ha > hb;
        float h = std::max(ha, hb), f = top ? fx : fy, l = top ? y : x;
        float ply = c.twist * std::sin(6.2832f * (l * 1.7f + (f - 0.5f) * 1.6f));
        Color k = top ? c.warp : c.weft;
        k = k * (1 + c.vary * (rnd(top ? wi : we, top ? 3 : 4, seed) - 0.5f) * 2 + c.vary * 0.5f * hills(u, v, top ? p : int(20 * size) + 1, top ? int(20 * size) + 1 : p, seed + 6));
        float hair = fuzz.at(px, py), slow = clouds(u, v, 4, 4, 4, seed + 7);
        k = k * (c.satin ? 0.8f + 0.22f * h : 0.42f + 0.62f * h) * (1 + 0.07f * ply + 0.05f * slow);
        k = mix(k, (top ? c.warp : c.weft) * 1.25f, 0.28f * hair);
        float unitHeight = c.thread * 0.42f * c.depth;
        return Point{k, clamp01(c.rough + 0.06f * ply - (c.satin ? 0.1f * h : 0)), 0, unitHeight * (h + 0.05f * ply) + 0.12f * unitHeight * hair + 0.0004f * slow};
    });
}

/// Rows of loops, each a pair of leaning strands.
Result knit(int n, float size, float loop, Color a, Color b, uint32_t seed) {
    int px = int(std::round(size / loop)), py = int(std::round(size / (loop * 0.78f)));
    Field fuzz = strokes(n, {int(52000 * size * size), 0.012f / size, 0.00022f / size, 0, 3.1416f, 2.4f, 0.7f}, seed + 1);
    return paint(n, [=, &fuzz](float u, float v, int ix, int iy) {
        float wu = u + 0.1f / px * hills(u, v, 14, 14, seed + 2), wv = v + 0.1f / py * hills(u, v, 14, 14, seed + 3);
        float x = wu * px, best = 0, shade = 0, along = 0, across = 0;
        int i = int(std::floor(x));
        float fx = x - i, side = fx < 0.5f ? -1.f : 1.f, sx = fx < 0.5f ? fx * 2 : (1 - fx) * 2;  // 0 at the outer edge, 1 in the middle
        for (int k = -1; k <= 1; k++) {
            float y = wv * py + 0.95f * (1 - sx) - 0.5f;     // strands lean toward the middle
            int j = int(std::floor(y)) + k;
            float dy = (y - j - 0.5f) / 0.62f, dx = (sx - 0.5f) / 0.56f, r2 = dy * dy + 0.75f * dx * dx * dx * dx;
            if (r2 >= 1) continue;
            float h = std::sqrt(1 - r2) * (1 - 0.18f * std::fabs(dx));
            if (h > best) { best = h; shade = rnd(uint32_t(wrap(j, py)), uint32_t(wrap(i, px)), seed); along = sx; across = dy; }
        }
        float ply = std::sin(6.2832f * (along * 1.5f * side + across * 0.9f)), hair = fuzz.at(ix, iy), slow = clouds(u, v, 5, 5, 4, seed + 4);
        Color c = mix(a, b, clamp01(shade * 0.6f + 0.25f * slow + 0.2f));
        c = c * (0.24f + 0.8f * best) * (1 + 0.1f * ply);
        c = mix(c, b * 1.2f, 0.3f * hair);
        return Point{c, 0.92f, 0, loop * 0.42f * best + loop * 0.03f * ply + loop * 0.05f * hair};
    });
}

/// Pile that has been stroked in different directions.
Result pileCloth(int n, float size, Color dark, Color light, float nap, uint32_t seed) {
    Field f = strokes(n, {int(160000 * size * size), 0.0035f / size, 0.00022f / size, 1.4f, 0.5f, 0.5f, 0.7f}, seed + 1);
    return paint(n, [=, &f](float u, float v, int x, int y) {
        float wide = clouds(u + 0.06f * hills(u, v, 3, 3, seed), v, 3, 2, 4, seed + 2, 0.5f), mark = step(-0.55f, 0.55f, clouds(u + 0.05f * hills(u, v, 4, 3, seed + 8), v, 5, 2, 3, seed + 3)), k = f.at(x, y), fine = clouds(u, v, int(300 * size), int(300 * size), 2, seed + 4);
        Color c = mix(dark, light, clamp01(0.22f + 0.12f * wide + 0.24f * nap * mark + 0.28f * k + 0.1f * fine));
        return Point{c, clamp01(0.86f + 0.06f * fine), 0, 0.00022f * k + 0.0001f * fine + 0.0004f * nap * mark};
    });
}

/// Short dense pile. Where a hand has passed, the fibers lean another way and catch the light.
Result velvet(int n, float size, Color dark, Color light, uint32_t seed) {
    Field f = strokes(n, {int(420000 * size * size), 0.0016f / size, 0.00016f / size, 1.5f, 0.35f, 0.4f, 0.8f}, seed + 1);
    return paint(n, [=, &f](float u, float v, int x, int y) {
        float du = 0.07f * clouds(u, v, 3, 3, 3, seed + 2), dv = 0.07f * clouds(u, v, 3, 3, 3, seed + 3);
        float lean = clouds(u + du, v + dv, 6, 3, 3, seed + 4), crush = step(-0.30f, 0.30f, lean), rim = std::exp(-lean * lean * 140);
        float k = f.at(x, y), fine = clouds(u, v, int(420 * size), int(420 * size), 2, seed + 5), row = clouds(u, v, int(60 * size), int(14 * size), 3, seed + 6);
        Color c = mix(dark, light, clamp01(0.14f + 0.30f * crush + 0.34f * k + 0.12f * fine + 0.12f * row + 0.08f * rim));
        return Point{c, clamp01(0.88f + 0.05f * fine), 0, 0.00020f * k + 0.00009f * fine + 0.0011f * lean + 0.00035f * crush + 0.00012f * row};
    });
}

struct Hide { Color high, low; float grain, depth, creases, worn, rough; };
Result leather(int n, float size, const Hide& h, uint32_t seed) {
    Field scars = strokes(n, {int(130 * size * size), 0.035f / size, 0.0006f / size, 0, 3.1416f, 0.6f, 0.8f}, seed + 1);
    return paint(n, [=, &scars](float u, float v, int x, int y) {
        int p = int(size / h.grain);
        float w = 0.35f / p, wu = u + w * clouds(u, v, p, p, 2, seed + 2), wv = v + w * clouds(u, v, p, p, 2, seed + 3);
        float place = clouds(u, v, 5, 5, 3, seed + 4);
        Cell a = cells(wu, wv, p, p, seed + 5), b = cells(wu, wv, p * 2, p * 2, seed + 6);
        float bump = mix(step(0, 0.32f, a.edge), step(0, 0.3f, b.edge) * (0.55f + 0.45f * step(0, 0.3f, a.edge)), clamp01(0.5f + place));
        float cu = u + 0.03f * clouds(u, v, 4, 4, 5, seed + 7), cv = v + 0.03f * clouds(u, v, 4, 4, 5, seed + 8);
        float crease = std::pow(clamp01(1 - 7 * std::fabs(clouds(cu, cv, 3, 5, 3, seed + 9))), 2) * h.creases * step(0.35f, 0.75f, clouds01(u, v, 3, 3, 3, seed + 14));
        float fine = clouds(u, v, int(400 * size), int(400 * size), 2, seed + 10), wide = clouds(u, v, 3, 3, 5, seed + 11, 0.6f), s = scars.at(x, y);
        float pore = unit(hash(b.id)) < 0.35f ? step(0.22f, 0.06f, b.near) : 0;
        Color c = mix(h.low, h.high, clamp01(0.2f + 0.72f * bump + 0.22f * wide + 0.06f * fine - 0.2f * crease));
        c = c * (0.92f + 0.16f * unit(a.id)) * (1 - 0.3f * pore);
        float rub = h.worn * step(0.05f, 0.7f, wide + 0.25f * bump - 0.15f + 0.3f * crease);
        c = mix(c, mix(h.high * 1.7f, rgb(0xc9a077), 0.35f), 0.5f * rub * (0.4f + 0.6f * bump));
        c = mix(c, h.high * 1.5f, 0.35f * s);
        return Point{c, clamp01(h.rough - 0.13f * bump + 0.16f * rub + 0.12f * crease + 0.05f * wide + 0.03f * fine), 0,
                     h.depth * (bump * (0.8f + 0.3f * unit(a.id)) - 0.5f * pore + 0.05f * fine) - 0.0005f * crease - 0.0001f * s};
    });
}

Result skin(int n, float size, Color base, Color red, Color mole, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        int p = int(size / 0.0011f);
        float w = 0.4f / p, wu = u + w * clouds(u, v, p, p, 2, seed), wv = v + w * clouds(u, v, p, p, 2, seed + 1);
        Cell a = cells(wu, wv, p, p, seed + 2), b = cells(wu, wv, int(p * 1.9f), int(p * 2.3f), seed + 3), q = cells(wu, wv, p * 3 / 4, p * 3 / 4, seed + 4);
        float bump = 0.65f * step(0, 0.35f, a.edge) + 0.35f * step(0, 0.35f, b.edge), pore = unit(hash(q.id)) < 0.6f ? step(0.05f + 0.11f * unit(q.id), 0.02f, q.near) * (0.3f + 0.7f * unit(q.id)) : 0;
        float blotch = clouds(u, v, 5, 5, 6, seed + 5, 0.62f), fine = clouds(u, v, 70, 70, 4, seed + 6);
        Color c = mix(base, red, clamp01(0.36f + 0.46f * blotch + 0.14f * fine));
        c = c * (0.95f + 0.06f * bump) * (1 - 0.27f * pore);
        Cell m = cells(u, v, 9, 9, seed + 7);
        float spot = unit(m.id) < 0.16f ? step(0.05f + 0.05f * unit(hash(m.id)), 0.02f, m.near + 0.01f * fine) : 0;
        c = mix(c, mole, 0.6f * spot);
        return Point{c, clamp01(0.46f - 0.07f * bump + 0.12f * pore + 0.05f * blotch), 0, 0.00004f * bump - 0.00008f * pore + 0.00015f * blotch * 0.4f};
    });
}

Result liquid(int n, float size, float wave, float chop, Color c, int waves, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float wu = u + 0.02f * hills(u, v, 3, 3, seed), wv = v + 0.02f * hills(u, v, 3, 3, seed + 1), h = 0;
        for (int i = 0; i < 26; i++) {
            float a = 0.7f + 1.5f * (rnd(uint32_t(i), 1, seed) - 0.5f), f = waves * std::pow(1.16f, float(i));
            int kx = int(std::lround(f * std::cos(a))), ky = int(std::lround(f * std::sin(a)));
            float l = std::sqrt(float(kx * kx + ky * ky)) + 0.001f, s = std::sin(6.2832f * (kx * wu + ky * wv + rnd(uint32_t(i), 2, seed)));
            h += (1 - 2 * std::sqrt(0.5f + 0.5f * s) * 0.9f) * waves / l * -1;
        }
        return Point{c, 0.02f, 0, wave * h * 0.28f + chop * clouds(wu, wv, waves * 6, waves * 6, 3, seed + 3)};
    });
}

Result glass(int n, float size, Color c, float rough, float waves, float frost, float reeds, uint32_t seed) {
    Field hair = strokes(n, {int(400 * size * size), 0.03f / size, 0.00015f / size, 0, 3.1416f, 0.5f, 0.85f}, seed);
    return paint(n, [=, &hair](float u, float v, int x, int y) {
        float w = clouds(u, v, 3, 4, 3, seed + 1), mid = clouds(u, v, 8, 8, 4, seed + 2, 0.6f), h = waves * w;
        if (frost > 0) h += frost * clouds(u, v, int(500 * size), int(500 * size), 2, seed + 3, 0.8f);
        if (reeds > 0) { float f = fract(u * std::round(size / reeds)); h += reeds * 0.32f * std::sqrt(std::max(0.f, 1 - (2 * f - 1) * (2 * f - 1))); }
        return Point{c, clamp01(rough + 0.03f * clamp01(mid) + 0.08f * hair.at(x, y) + (frost > 0 ? 0.05f * mid : 0)), 0, h};
    });
}

Result ice(int n, float size, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float wu = u + 0.03f * clouds(u, v, 4, 4, 5, seed, 0.6f), wv = v + 0.03f * clouds(u, v, 4, 4, 5, seed + 1, 0.6f);
        Cell a = cells(wu, wv, 4, 4, seed + 2), b = cells(wu + 0.1f, wv, 11, 11, seed + 3), bub = cells(u, v, int(90 * size), int(90 * size), seed + 4);
        float crack = std::max(step(0.02f, 0, a.edge), 0.6f * step(0.035f, 0, b.edge) * step(0.45f, 0.7f, unit(a.id))), haze = clouds01(u, v, 4, 4, 6, seed + 5, 0.6f);
        float bubble = unit(bub.id) < 0.25f * haze ? step(0.2f, 0.12f, bub.near) : 0;
        Color c = mix(rgb(0x8fb9cc), rgb(0xdcecf2), clamp01(step(0.45f, 0.9f, haze) + 0.75f * crack + 0.6f * bubble));
        return Point{c, clamp01(0.06f + 0.3f * step(0.5f, 0.95f, haze) + 0.25f * crack), 0, 0.0012f * clouds(u, v, 5, 5, 4, seed + 6) - 0.0005f * crack};
    });
}

struct Syrup {
    Color color;
    float rough, sag, bubbles, cream;   // cream: fine sugar crystals and folds from the spoon
};

/// Honey and its relatives: a slow, sagging surface with a few small bubbles just under it.
Result syrup(int n, float size, Syrup s, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        const float wu = u + 0.05f * hills(u, v, 2, 2, seed), wv = v + 0.05f * hills(u, v, 2, 2, seed + 1);
        const float slow = clouds(wu, wv, 2, 3, 2, seed + 2, 0.35f), haze = clouds01(u, v, 5, 5, 5, seed + 3, 0.55f);
        float dome = 0, rim = 0;
        for (int k = 0; k < 2; k++) {
            const int p = int(size / (k ? 0.0021f : 0.0052f));
            const Cell c = cells(u, v, p, p, seed + 4 + uint32_t(k));
            const float r = 0.08f + 0.2f * rnd(c.id, 3, seed), much = s.bubbles * (0.35f + 0.9f * haze);
            if (unit(c.id) < much && c.near < r) {
                const float d = c.near / r;
                dome = std::max(dome, std::sqrt(1 - d * d) * r * size / p);
                rim = std::max(rim, step(0.6f, 0.95f, d));
            }
        }
        const float fold = s.cream > 0 ? clouds(wu + 0.08f * slow, wv, 2, 5, 3, seed + 7, 0.4f) : 0, sugar = s.cream > 0 ? clouds(u, v, int(700 * size), int(700 * size), 2, seed + 8, 0.7f) : 0;
        Color c = s.color * (1 + 0.05f * (haze - 0.5f) + s.cream * (0.07f * fold + 0.03f * sugar) - 0.12f * rim);
        return Point{c, clamp01(s.rough + 0.015f * haze + s.cream * (0.05f * fold + 0.05f * sugar)), 0,
                     s.sag * slow + 0.12f * dome + s.cream * (0.00028f * fold + 0.00001f * sugar)};
    });
}

Result wax(int n, float size, Color c, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float a = clouds(u, v, 4, 3, 5, seed, 0.5f), b = clouds(u, v, 30, 30, 4, seed + 1, 0.6f);
        return Point{c * (0.96f + 0.06f * a + 0.03f * b), clamp01(0.36f + 0.1f * a + 0.06f * b), 0, 0.0009f * a + 0.00004f * b};
    });
}

} // namespace

void addFabric(std::vector<Kind>& all) {
    auto add = [&](const char* id, float size, std::function<Result(int)> make, Placement p = {Placement::blend, 0, 0}) { all.push_back({id, size, std::move(make), p}); };
    auto weave = [&](const char* id, float size, Cloth c, uint32_t seed) { add(id, size, [=](int n) { return cloth(n, size, c, seed); }, {Placement::tile, 0, 0}); };
    weave("linen", 0.2f, {0.0009f, 1, 1, 2, rgb(0xd9cbb0), rgb(0xcbbb9c), 0.16f, 1, 0.8f, 0.9f}, 401);
    weave("cotton", 0.15f, {0.0005f, 1, 1, 2, rgb(0xeeebe4), rgb(0xe8e4db), 0.04f, 0.6f, 0.5f, 0.2f}, 402);
    weave("canvas", 0.25f, {0.0014f, 1, 1, 2, rgb(0xc6b48f), rgb(0xbaa67f), 0.1f, 0.8f, 1, 0.5f}, 403);
    weave("denim", 0.2f, {0.0008f, 3, 1, 4, rgb(0x2f4668), rgb(0xaeb4ba), 0.3f, 1, 0.9f, 0.6f}, 404);
    weave("tweed", 0.25f, {0.0017f, 2, 1, 4, rgb(0x6e5a43), rgb(0x3d3a35), 0.42f, 2.4f, 0.8f, 0.7f, 0.95f}, 405);
    weave("burlap", 0.3f, {0.0026f, 1, 1, 2, rgb(0xb18d5b), rgb(0xa27c4a), 0.22f, 1.6f, 1, 1.1f, 0.95f}, 406);
    weave("silk", 0.12f, {0.0004f, 4, 2, 5, rgb(0xa8223a), rgb(0x8c1830), 0.05f, 0.05f, 0, 0.1f, 0.42f, 0.35f, true}, 407);
    add("wool-knit", 0.3f, [](int n) { return knit(n, 0.3f, 0.0075f, rgb(0xb9ad99), rgb(0xe6dccb), 408); }, {Placement::tile, 0, 0});
    add("velvet", 0.6f, [](int n) { return velvet(n, 0.6f, rgb(0x072414), rgb(0x195735), 409); });
    add("suede", 0.5f, [](int n) { return pileCloth(n, 0.5f, rgb(0x7c5a3a), rgb(0xb88f65), 0.9f, 410); });
    add("leather-brown", 0.4f, [](int n) { return leather(n, 0.4f, {rgb(0x7a4323), rgb(0x351a0c), 0.0022f, 0.00028f, 0.45f, 0.25f, 0.5f}, 411); });
    add("leather-black", 0.4f, [](int n) { return leather(n, 0.4f, {rgb(0x262424), rgb(0x0b0a0a), 0.0017f, 0.00022f, 0.25f, 0.05f, 0.46f}, 412); });
    add("leather-old", 0.5f, [](int n) { return leather(n, 0.5f, {rgb(0x8a5730), rgb(0x3a2010), 0.0028f, 0.0003f, 1, 1, 0.58f}, 413); });
    add("skin-light", 0.12f, [](int n) { return skin(n, 0.12f, rgb(0xe1b099), rgb(0xc9745f), rgb(0x6d4029), 420); });
    add("skin-tan", 0.12f, [](int n) { return skin(n, 0.12f, rgb(0xb67a56), rgb(0x9b5240), rgb(0x4b2a1a), 421); });
    add("skin-dark", 0.12f, [](int n) { return skin(n, 0.12f, rgb(0x6b4331), rgb(0x5a2a21), rgb(0x27140e), 422); });
    add("water-calm", 2.0f, [](int n) { return liquid(n, 2.0f, 0.0022f, 0.0004f, rgb(0xd9ecec), 3, 430); });
    add("water-sea", 6.0f, [](int n) { return liquid(n, 6.0f, 0.055f, 0.006f, rgb(0x2b6470), 3, 431); });
    add("ice", 1.2f, [](int n) { return ice(n, 1.2f, 432); });
    add("glass-clear", 1.0f, [](int n) { return glass(n, 1.0f, rgb(0xfafcfb), 0.01f, 0.00025f, 0, 0, 433); });
    add("glass-frosted", 0.4f, [](int n) { return glass(n, 0.4f, rgb(0xf3f7f6), 0.38f, 0.0001f, 0.00004f, 0, 434); });
    add("glass-reeded", 0.4f, [](int n) { return glass(n, 0.4f, rgb(0xf6faf8), 0.015f, 0.0001f, 0, 0.01f, 435); }, {Placement::tile, 0, 0});
    add("glass-bottle", 0.5f, [](int n) { return glass(n, 0.5f, rgb(0x5d8f5a), 0.02f, 0.0006f, 0, 0, 436); });
    add("honey", 0.12f, [](int n) { return syrup(n, 0.12f, {rgb(0xe89a28), 0.03f, 0.0011f, 0.07f, 0}, 440); });
    add("honey-creamy", 0.12f, [](int n) { return syrup(n, 0.12f, {rgb(0xf3dcb0), 0.22f, 0.0009f, 0.02f, 1}, 441); });
    add("syrup", 0.12f, [](int n) { return syrup(n, 0.12f, {rgb(0xa8481a), 0.02f, 0.0006f, 0.02f, 0}, 442); });
    add("caramel", 0.12f, [](int n) { return syrup(n, 0.12f, {rgb(0xb8691f), 0.12f, 0.0012f, 0.035f, 0.12f}, 443); });
    add("wax", 0.3f, [](int n) { return wax(n, 0.3f, rgb(0xeddcb4), 437); });
}

const std::vector<Kind>& kinds() {
    static const std::vector<Kind> all = [] {
        std::vector<Kind> k;
        addWood(k); addStone(k); addMetal(k); addFabric(k);
        return k;
    }();
    return all;
}

} // namespace pg::synth
