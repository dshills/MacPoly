#include "pg_synth_kinds.hpp"

// Bare, painted and aged metal, and other smooth finishes.
namespace pg::synth {

namespace {

/// Handling leaves fine scratches in every direction, smudges and a little dust.
struct Smooth {
    Color color; float metal, rough;
    float brushed = 0;      // strength of parallel brushing
    float scratches = 0.5f; // fine random scratches
    float smudge = 0.5f;    // uneven shine
    float waves = 0;        // meters of slow waviness, as in rolled sheet
    float orange = 0;       // meters of fine ripples, as in sprayed paint
    float flakes = 0;       // sparkling flakes under the surface
    float grain = 0;        // meters of molded texture
    Color tint = {1, 1, 1}; // where the finish is a little different
};
Result smooth(int n, float size, const Smooth& s, uint32_t seed) {
    Field hair = strokes(n, {int(2600 * size * size * s.scratches), 0.05f / size, 0.00018f / size, 0, 3.1416f, 0.5f, 0.85f}, seed + 1);
    Field deep = strokes(n, {int(60 * size * size * s.scratches), 0.07f / size, 0.0004f / size, 0, 3.1416f, 0.3f, 0.8f}, seed + 2);
    Field brush = s.brushed > 0 ? strokes(n, {int(70000 * size * size), 0.12f / size, 0.0003f / size, 0, 0.004f, 0, 0.8f}, seed + 3) : Field(1);
    return paint(n, [=, &hair, &deep, &brush](float u, float v, int x, int y) {
        float wide = clouds(u, v, 3, 3, 5, seed + 4, 0.6f), mid = clouds(u, v, 9, 9, 5, seed + 5, 0.6f);
        float a = hair.at(x, y), b = deep.at(x, y), line = 0;
        if (s.brushed > 0) line = brush.at(x, y) + 0.6f * clouds(u, v, 3, int(900 * size), 2, seed + 6);
        float smudge = s.smudge * clamp01(0.5f + 0.55f * wide + 0.4f * mid);
        Color c = mix(s.color, s.color * s.tint, clamp01(0.5f + 0.6f * wide));
        c = c * (1 + 0.05f * s.brushed * (line - 0.5f));
        float rough = s.rough + 0.13f * smudge + 0.1f * a + 0.12f * b + 0.10f * s.brushed * (line - 0.4f);
        float h = s.waves * wide - 0.000004f * a - 0.00003f * b + 0.0000045f * s.brushed * line + s.orange * hills(u, v, int(330 * size), int(330 * size), seed + 7);
        if (s.flakes > 0) {
            Cell f = cells(u, v, int(1400 * size), int(1400 * size), seed + 8);
            c = c * (1 + s.flakes * (unit(f.id) - 0.35f));
            h += s.flakes * 0.00003f * ((unit(hash(f.id)) - 0.5f) * f.dx + (unit(hash(f.id, 1)) - 0.5f) * f.dy);
        }
        if (s.grain > 0) {
            Cell g = cells(u, v, int(620 * size), int(620 * size), seed + 9);
            float k = step(0.75f, 0.1f, g.near) * (0.5f + 0.5f * unit(g.id));
            h += s.grain * k;
            rough += 0.06f * (1 - k);
        }
        return Point{c, clamp01(rough), s.metal, h};
    });
}

/// Metal that has turned into something else in places: rust, verdigris, tarnish.
struct Aged {
    Color metal, thin, thick, stain; float rough, cover, relief, runs; bool painted = false; Color paint = {};
};
Result aged(int n, float size, const Aged& g, uint32_t seed) {
    Field hair = strokes(n, {int(1500 * size * size), 0.05f / size, 0.0003f / size, 0, 3.1416f, 0.5f, 0.85f}, seed + 1);
    return paint(n, [=, &hair](float u, float v, int x, int y) {
        float wide = clouds(u, v, 3, 3, 7, seed + 2, 0.62f), run = clouds(u, v, int(40 * size), 2, 3, seed + 3, 0.6f), fine = clouds(u, v, int(80 * size), int(80 * size), 5, seed + 4, 0.75f);
        float amount = wide + 0.16f * fine + g.runs * run + g.cover;
        float a = step(0, 0.16f, amount), b = step(0.22f, 0.55f, amount), crust = clouds(u, v, int(50 * size), int(50 * size), 5, seed + 5, 0.68f);
        Color base = g.painted ? g.paint * (0.96f + 0.05f * wide) : g.metal * (0.95f + 0.07f * fine);
        Color c = mix(base, mix(g.stain, g.thin, clamp01(0.5f + 0.7f * crust)), a);
        c = mix(c, mix(g.thick, g.thin, clamp01(0.35f + 0.6f * crust)) * (0.9f + 0.25f * fine), b);
        c = c * (1 + 0.22f * a * clouds(u, v, 7, 7, 5, seed + 6, 0.6f));
        float metal = (g.painted ? 0.f : 1.f) * (1 - a), rough = mix((g.painted ? 0.38f : g.rough) + 0.1f * hair.at(x, y) + 0.05f * wide, 0.82f + 0.1f * crust, a);
        float rim = g.painted ? step(-0.12f, 0, amount) * (1 - a) : 0;
        float h = (g.painted ? 0.00022f * (1 - a) + 0.0003f * rim : 0) + g.relief * (0.55f * a * (0.6f + 0.5f * crust) + b * (0.5f + 0.7f * crust)) - 0.00001f * hair.at(x, y);
        return Point{c, clamp01(rough), metal, h};
    });
}

Result hammered(int n, float size, Color color, float dent, float depth, uint32_t seed) {
    int p = int(size / dent);
    Field hair = strokes(n, {int(2000 * size * size), 0.03f / size, 0.0002f / size, 0, 3.1416f, 0.5f, 0.85f}, seed + 1);
    return paint(n, [=, &hair](float u, float v, int x, int y) {
        Cell c = cells(u, v, p, p, seed + 2, 0.8f);
        float d = c.near, wide = clouds(u, v, 4, 4, 5, seed + 3), rim = step(0.12f, 0, c.edge), fine = clouds(u, v, 70, 70, 4, seed + 4, 0.7f);
        Color k = color * (0.93f + 0.1f * wide + 0.08f * unit(c.id));
        k = mix(k, k * Color{0.55f, 0.42f, 0.38f}, 0.45f * rim * clamp01(0.5f + wide));
        return Point{k, clamp01(0.24f + 0.12f * clamp01(0.5f + wide) + 0.1f * hair.at(x, y) + 0.12f * rim + 0.03f * fine), 1, depth * std::min(1.f, 1.6f * d * d) + 0.000015f * fine};
    });
}

Result galvanized(int n, float size, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float wu = u + 0.004f * clouds(u, v, 30, 30, 4, seed, 0.7f), wv = v + 0.004f * clouds(u, v, 30, 30, 4, seed + 1, 0.7f);
        Cell a = cells(wu, wv, int(55 * size), int(55 * size), seed + 2), b = cells(wu, wv, int(150 * size), int(150 * size), seed + 3);
        float t = unit(a.id), angle = 6.2832f * unit(hash(a.id)), fern = std::sin((std::cos(angle) * u + std::sin(angle) * v) * 900 * size + 3 * hills(u, v, 40, 40, seed + 4));
        float wide = clouds(u, v, 3, 3, 5, seed + 5);
        Color c = rgb(0xb4b9bc) * (0.72f + 0.42f * t + 0.05f * fern + 0.1f * (unit(b.id) - 0.5f) + 0.08f * wide);
        return Point{c, clamp01(0.3f + 0.26f * t + 0.04f * fern + 0.08f * wide), 1, 0.000006f * fern + 0.00002f * t + 0.0003f * wide};
    });
}

Result castIron(int n, float size, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float a = clouds(u, v, int(120 * size), int(120 * size), 5, seed, 0.72f), b = clouds(u, v, int(12 * size) + 1, int(12 * size) + 1, 5, seed + 1), wide = clouds(u, v, 3, 3, 5, seed + 2);
        Cell pit = cells(u, v, int(260 * size), int(260 * size), seed + 3);
        float hole = unit(pit.id) < 0.22f ? step(0.4f, 0.1f, pit.near) : 0;
        Color c = rgb(0x4a4a4c) * (0.9f + 0.12f * a + 0.1f * wide);
        c = mix(c, rgb(0x5a3c2a), 0.3f * step(0.3f, 0.9f, wide + 0.4f * a));
        return Point{c * (1 - 0.35f * hole), clamp01(0.52f + 0.1f * a + 0.06f * b), 0.9f, 0.00028f * a + 0.0004f * b - 0.0003f * hole};
    });
}

Result chipped(int n, float size, Color top, Color primer, Color wood, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float wu = u + 0.02f * clouds(u, v, 8, 8, 5, seed, 0.6f), wv = v + 0.02f * clouds(u, v, 8, 8, 5, seed + 1, 0.6f);
        Cell c = cells(wu, wv, int(38 * size), int(16 * size), seed + 2), s = cells(wu, wv, int(80 * size), int(40 * size), seed + 9);
        float patch = clouds01(u, v, 3, 3, 6, seed + 3, 0.6f), grain = clouds(u, v, int(150 * size), int(4 * size) + 1, 4, seed + 4, 0.65f);
        float gone = unit(c.id) * 0.5f + 0.75f * patch + 0.12f * unit(s.id);
        float paint = step(0.86f, 0.83f, gone), under = step(0.93f, 0.9f, gone), line = step(0.05f, 0.0f, c.edge) * step(0.4f, 0.65f, patch);
        Color w = wood * (0.72f + 0.45f * grain), k = mix(w, primer * (0.95f + 0.08f * grain), under);
        k = mix(k, top * (0.94f + 0.06f * clouds(u, v, 5, 5, 5, seed + 5) + 0.05f * grain), paint);
        k = k * (1 - 0.6f * line);
        float curl = paint * step(0.1f, 0.0f, c.edge) * step(0.5f, 0.8f, patch);
        return Point{k, clamp01(mix(0.9f, 0.46f + 0.1f * patch, paint)), 0, 0.00035f * paint + 0.0002f * under + 0.0005f * curl + 0.00025f * grain - 0.0006f * line};
    });
}

Result carbon(int n, float size, uint32_t seed) {
    int p = int(std::round(size / 0.0022f / 4)) * 4;
    return paint(n, [=](float u, float v, int, int) {
        float x = u * p, y = v * p;
        int i = int(std::floor(x)), j = int(std::floor(y));
        bool over = wrap(i + j, 4) < 2;
        float fx = x - i, fy = y - j, across = over ? fx : fy;
        float k = std::sqrt(std::max(0.f, 1 - (2 * across - 1) * (2 * across - 1))), fiber = over ? hills(u, v, p * 6, 6, seed) : hills(u, v, 6, p * 6, seed + 1);
        float tone = over ? 0.6f : 1;
        return Point{rgb(0x2a2b2e) * (tone * (0.75f + 0.35f * k) + 0.12f * fiber), clamp01(0.34f + 0.05f * fiber), 0.6f, 0.00005f * k + 0.000006f * fiber};
    });
}

/// Crazing in old glaze, and pooled color.
Result glaze(int n, float size, Color thin, Color deep, Color line, float crackle, float specks, uint32_t seed) {
    return paint(n, [=](float u, float v, int, int) {
        float wu = u + 0.012f * clouds(u, v, 6, 6, 4, seed), wv = v + 0.012f * clouds(u, v, 6, 6, 4, seed + 1);
        Cell a = cells(wu, wv, int(38 * size), int(38 * size), seed + 2), b = cells(wu, wv, int(95 * size), int(95 * size), seed + 3), s = cells(u, v, int(210 * size), int(210 * size), seed + 4);
        float l = std::max(step(0.028f, 0.0f, a.edge), 0.55f * step(0.05f, 0.0f, b.edge) * step(0.35f, 0.7f, unit(a.id)));
        float wide = clouds(u, v, 3, 3, 5, seed + 5), fine = clouds(u, v, 40, 40, 3, seed + 6);
        Color c = mix(thin, deep, clamp01(0.5f + 0.6f * wide + 0.08f * fine));
        c = mix(c, line, 0.7f * crackle * l);
        float dot = unit(s.id) < specks * 0.4f ? step(0.38f, 0.15f, s.near) : 0;
        c = mix(c, rgb(0x4a3322), 0.7f * dot);
        return Point{c, clamp01(0.07f + 0.05f * clamp01(0.5f + wide) + 0.1f * crackle * l), 0, 0.00035f * wide + 0.00002f * fine - 0.000015f * crackle * l};
    });
}

} // namespace

void addMetal(std::vector<Kind>& all) {
    auto add = [&](const char* id, float size, std::function<Result(int)> make) { all.push_back({id, size, std::move(make), {Placement::blend, 0, 0}}); };
    auto even = [&](const char* id, float size, Smooth s, uint32_t seed) { add(id, size, [=](int n) { return smooth(n, size, s, seed); }); };
    // Metals as measured, in linear light.
    const Color steel{0.56f, 0.57f, 0.58f}, chrome{0.55f, 0.556f, 0.554f}, silver{0.95f, 0.93f, 0.88f}, gold{1.0f, 0.71f, 0.29f}, copper{0.95f, 0.64f, 0.54f}, brass{0.89f, 0.72f, 0.38f}, aluminum{0.91f, 0.92f, 0.92f}, titanium{0.54f, 0.5f, 0.45f};
    even("steel-brushed", 0.6f, {steel, 1, 0.27f, 1, 0.5f, 0.35f}, 301);
    even("chrome", 0.6f, {chrome, 1, 0.035f, 0, 0.45f, 0.35f, 0.00004f}, 302);
    even("aluminum-blasted", 0.4f, {aluminum * 0.86f, 1, 0.42f, 0, 0.25f, 0.3f, 0, 0, 0, 0.000022f}, 303);
    even("titanium", 0.5f, {titanium, 1, 0.33f, 0.45f, 0.5f, 0.6f, 0, 0, 0, 0, {1.05f, 0.95f, 0.85f}}, 304);
    even("gold-polished", 0.5f, {gold, 1, 0.1f, 0, 0.6f, 0.5f, 0.00008f}, 305);
    even("silver-worn", 0.5f, {silver, 1, 0.17f, 0, 1.6f, 0.8f, 0.0001f, 0, 0, 0, {0.72f, 0.66f, 0.55f}}, 306);
    even("brass-satin", 0.5f, {brass, 1, 0.24f, 0.35f, 1, 0.7f, 0.0001f, 0, 0, 0, {0.8f, 0.7f, 0.5f}}, 307);
    even("copper-polished", 0.5f, {copper, 1, 0.14f, 0, 0.9f, 0.6f, 0.0001f, 0, 0, 0, {0.8f, 0.6f, 0.5f}}, 308);
    add("copper-hammered", 0.5f, [=](int n) { return hammered(n, 0.5f, copper * 0.92f, 0.02f, 0.0009f, 309); });
    add("copper-verdigris", 1.0f, [=](int n) { return aged(n, 1.0f, {copper * 0.45f, rgb(0x7fb6a0), rgb(0x3f8a7c), rgb(0x5a3a28), 0.42f, 0.12f, 0.00035f, 0.3f}, 310); });
    add("iron-rusty", 1.0f, [=](int n) { return aged(n, 1.0f, {steel * 0.5f, rgb(0x8f5636), rgb(0x4a2a1e), rgb(0x38241d), 0.45f, 0.35f, 0.0008f, 0.12f}, 311); });
    add("paint-rusted", 1.0f, [=](int n) { return aged(n, 1.0f, {steel, rgb(0x8f5636), rgb(0x472619), rgb(0x643a26), 0.4f, -0.22f, 0.0006f, 0.22f, true, rgb(0x3f7580)}, 312); });
    add("iron-cast", 0.6f, [](int n) { return castIron(n, 0.6f, 313); });
    add("steel-galvanized", 0.8f, [](int n) { return galvanized(n, 0.8f, 314); });
    even("car-paint-red", 0.5f, {rgb(0x9c0f14), 0.35f, 0.3f, 0, 0.25f, 0.2f, 0.00005f, 0.0000012f, 0.5f}, 320);
    even("car-paint-blue", 0.5f, {rgb(0x123a78), 0.45f, 0.3f, 0, 0.25f, 0.2f, 0.00005f, 0.0000012f, 0.6f}, 321);
    even("paint-wall", 1.2f, {rgb(0xe4e0d6), 0, 0.72f, 0, 0.05f, 0.25f, 0.0002f, 0.000028f}, 322);
    even("lacquer-black", 0.6f, {rgb(0x0b0b0d), 0, 0.045f, 0, 0.5f, 0.35f, 0.00006f, 0.0000008f}, 323);
    add("paint-peeling", 1.2f, [](int n) { return chipped(n, 1.2f, rgb(0x7ea7a0), rgb(0xd9d2c2), rgb(0x9a8468), 324); });
    even("plastic-gloss", 0.5f, {rgb(0xc6361f), 0, 0.12f, 0, 0.8f, 0.5f, 0.0001f}, 330);
    even("plastic-textured", 0.3f, {rgb(0x34363a), 0, 0.5f, 0, 0.35f, 0.4f, 0, 0, 0, 0.00004f}, 331);
    even("rubber", 0.4f, {rgb(0x1f1f20), 0, 0.78f, 0, 0.8f, 0.7f, 0.0001f, 0, 0, 0.00002f, {1.5f, 1.45f, 1.4f}}, 332);
    add("carbon-fiber", 0.2112f, [](int n) { return carbon(n, 0.2112f, 333); });
    add("porcelain", 0.6f, [](int n) { return glaze(n, 0.6f, rgb(0xf4f2ec), rgb(0xebe8df), rgb(0xcac3b3), 0, 0, 340); });
    add("celadon", 0.5f, [](int n) { return glaze(n, 0.5f, rgb(0xb9cfb4), rgb(0x7da58c), rgb(0x5d4a35), 1, 0, 341); });
    add("stoneware", 0.5f, [](int n) { return glaze(n, 0.5f, rgb(0xd9ccb4), rgb(0xb49c7a), rgb(0x6e5a42), 0, 0.5f, 342); });
}

} // namespace pg::synth
