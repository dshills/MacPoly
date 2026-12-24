#include "pg_synth.hpp"
#include "poly_geometry.h"
#include <new>

// A picture of a material on a ball in low warm light, for the library. It needs no graphics chip.
using namespace pg::synth;

namespace {

struct V { float x, y, z; };
V operator+(V a, V b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
V operator-(V a, V b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
V operator*(V a, float s) { return {a.x * s, a.y * s, a.z * s}; }
float dot(V a, V b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
V cross(V a, V b) { return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}; }
V unit(V a) { return a * (1 / std::sqrt(std::max(dot(a, a), 1e-12f))); }

const V sun = unit({-0.75f, 0.42f, 0.5f});
const Color sunlight{9.5f, 6.6f, 4.2f}, white{1, 1, 1};

Color sky(V d, float rough) {
    const Color horizon{1.5f, 1.0f, 0.72f}, zenith{0.38f, 0.5f, 0.78f}, ground{0.22f, 0.17f, 0.13f};
    Color c = d.y > 0 ? mix(horizon, zenith, std::pow(clamp01(d.y), 0.6f)) : mix(horizon, ground, step(0, 0.12f + rough * 0.8f, -d.y));
    c = mix(c, mix(ground, mix(horizon, zenith, 0.5f), step(-0.8f, 0.8f, d.y)), rough * 0.8f);
    return c + Color{2.2f, 1.4f, 0.8f} * (std::pow(clamp01(dot(d, sun)), mix(60, 4, rough)) * (1 - 0.7f * rough));
}

// Shine of one layer: sunlight and reflected sky.
Color shine(V m, V view, Color f0, float rough, float lit) {
    const float nl = std::max(0.f, dot(m, sun)) * lit, nv = std::max(0.05f, dot(m, view)), a = std::max(0.03f, rough * rough), a2 = a * a;
    const V h = unit(sun + view);
    const float nh = std::max(0.f, dot(m, h)), d = nh * nh * (a2 - 1) + 1, wide = 1 - a * 0.5f;
    const float spread = a2 / (3.1416f * d * d), edge = std::pow(1 - std::max(0.f, dot(h, view)), 5.f);
    const float see = 1 / (4 * std::max(0.05f, nl * wide + a * 0.5f) * std::max(0.05f, nv * wide + a * 0.5f));
    const V r = unit(m * (2 * dot(m, view)) - view);
    const float grazing = std::pow(1 - nv, 5.f) * (1 - rough * 0.8f);
    return (f0 + white * (edge * 0.9f)) * (spread * see * nl) * sunlight + sky(r, rough) * (f0 + white * (grazing * 0.9f));
}

float film(float x) {
    x *= 0.62f;
    return clamp01((x * (2.51f * x + 0.03f)) / (x * (2.43f * x + 0.59f) + 0.14f));
}

} // namespace

PGStatus pg_synth_ball(const PGSynthBall* s, uint32_t size, uint8_t* out) {
    if (!s || !out || !s->color || !s->packed || !s->normal || s->size < 2 || size < 16 || size > 2048 || !(s->meters > 0)) return PG_ERR_INVALID_ARGUMENT;
    try {
        const int n = int(s->size), side = int(size), tries = 3;
        const Color tint{s->tint[0], s->tint[1], s->tint[2]}, sheen{s->sheen[0], s->sheen[1], s->sheen[2]};
        const float radius = std::min(0.25f, s->meters * 0.3f);
        rows(side, [&](int j) {
            for (int i = 0; i < side; i++) {
                Color sum{0, 0, 0};
                for (int t = 0; t < tries * tries; t++) {
                    const float x = (i + (t % tries + 0.5f) / tries - side * 0.5f) / (side * 0.45f), y = -(j + (t / tries + 0.5f) / tries - side * 0.5f) / (side * 0.45f);
                    const float d = x * x + y * y;
                    Color c;
                    if (d > 1) {
                        c = sky(unit({x * 0.5f, y * 0.5f, -1}), 0.7f) * 0.5f;
                    } else {
                        const V nn{x, y, std::sqrt(1 - d)}, view{0, 0, 1};
                        const float around = std::atan2(nn.x, nn.z), up = std::asin(nn.y);
                        const V right = unit({std::cos(around), 0, -std::sin(around)}), down = cross(right, nn);
                        const int px = wrap(int(std::floor((around * radius / s->meters + 0.5f) * n)), n), py = wrap(int(std::floor((-up * radius / s->meters + 0.5f) * n)), n);
                        const size_t at = (size_t(py) * n + px) * 4;
                        auto linear = [](uint8_t v) { const float f = v / 255.f; return f <= 0.04045f ? f / 12.92f : std::pow((f + 0.055f) / 1.055f, 2.4f); };
                        const Color base = Color{linear(s->color[at]), linear(s->color[at + 1]), linear(s->color[at + 2])} * tint;
                        const float open = s->packed[at] / 255.f, rough = clamp01(s->packed[at + 1] / 255.f), metal = s->packed[at + 2] / 255.f * s->metal;
                        const float tx = s->normal[at] / 127.5f - 1, ty = s->normal[at + 1] / 127.5f - 1, tz = s->normal[at + 2] / 127.5f - 1;
                        const V m = unit(right * tx + down * ty + nn * tz);
                        const float lit = step(0, 0.12f, dot(nn, sun)), nl = std::max(0.f, dot(m, sun)) * lit;
                        const Color f0 = mix(Color{0.04f, 0.04f, 0.04f}, base, metal);
                        const Color body = base * ((1 - metal) * nl * 0.318f) * sunlight + base * sky(m, 1) * ((1 - metal) * 0.9f * open);
                        // Through glass the scene behind it shows upside down.
                        const Color through = sky(unit({-m.x * 1.3f, -m.y * 1.3f, -0.7f}), rough) * base * 0.95f;
                        c = mix(body, through, s->clear) + shine(m, view, f0, rough, lit);
                        const float edge = 1 - std::max(0.f, dot(m, view));
                        c = c + sheen * (edge * edge * 2.2f) * (sky(m, 1) + sunlight * (0.2f * nl));
                        if (s->coat > 0) c = c * (1 - 0.06f * s->coat) + shine(nn, view, {0.04f, 0.04f, 0.04f}, 0.08f, lit) * s->coat;
                    }
                    sum = sum + Color{film(c.r), film(c.g), film(c.b)} * (1.f / (tries * tries));
                }
                uint8_t* o = out + (size_t(j) * side + i) * 4;
                o[0] = uint8_t(std::lround(clamp01(toSRGB(sum.r)) * 255));
                o[1] = uint8_t(std::lround(clamp01(toSRGB(sum.g)) * 255));
                o[2] = uint8_t(std::lround(clamp01(toSRGB(sum.b)) * 255));
                o[3] = 255;
            }
        });
        return PG_OK;
    } catch (const std::bad_alloc&) {
        return PG_ERR_OUT_OF_MEMORY;
    } catch (...) {
        return PG_ERR_LIMIT_EXCEEDED;
    }
}
