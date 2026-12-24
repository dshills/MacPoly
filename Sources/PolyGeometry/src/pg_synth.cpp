#include "pg_synth_kinds.hpp"
#include "poly_geometry.h"
#include <new>

using namespace pg::synth;

namespace {

uint8_t byte(float v) { return uint8_t(std::lround(clamp01(v) * 255)); }

} // namespace

uint32_t pg_synth_count(void) { return uint32_t(kinds().size()); }

PGStatus pg_synth_info(uint32_t index, PGSynthInfo* out) {
    if (!out || index >= kinds().size()) return PG_ERR_INVALID_ARGUMENT;
    const Kind& k = kinds()[index];
    out->name = k.id;
    out->size = k.size;
    out->placement = uint32_t(k.placement.way);
    out->count = uint32_t(k.placement.count);
    out->along = uint32_t(k.placement.along);
    return PG_OK;
}

PGStatus pg_synth_make(uint32_t index, uint32_t size, uint8_t* color, uint8_t* packed, uint8_t* normal) {
    if (index >= kinds().size() || size < 64 || size > 8192 || !color || !packed || !normal) return PG_ERR_INVALID_ARGUMENT;
    try {
        const Kind& k = kinds()[index];
        const int n = int(size);
        const Result r = k.make(n);
        const float point = k.size / n;
        Field height(n);
        rows(n, [&](int y) { for (int x = 0; x < n; x++) height.at(x, y) = r.points[size_t(y) * n + x].height; });
        // Low places see less of the sky. Three widths catch pores, joints and hollows.
        const float reach[3] = {2, 8, 32};
        const Field around[3] = {soft(height, reach[0]), soft(height, reach[1]), soft(height, reach[2])};
        rows(n, [&](int y) {
            for (int x = 0; x < n; x++) {
                const size_t i = (size_t(y) * n + x) * 4;
                const Point& p = r.points[size_t(y) * n + x];
                float hidden = 0;
                for (int s = 0; s < 3; s++) hidden += clamp01(0.9f * (around[s].at(x, y) - p.height) / (reach[s] * point));
                const float open = clamp01(1 - 0.75f * std::min(1.f, hidden));
                // A little of it belongs in the color, for light that bounces inside a hollow.
                const float shade = mix(1, open, 0.35f * (1 - p.metal));
                color[i] = byte(toSRGB(clamp01(p.color.r * shade)));
                color[i + 1] = byte(toSRGB(clamp01(p.color.g * shade)));
                color[i + 2] = byte(toSRGB(clamp01(p.color.b * shade)));
                color[i + 3] = 255;
                packed[i] = byte(open);
                packed[i + 1] = byte(p.rough);
                packed[i + 2] = byte(p.metal);
                packed[i + 3] = 255;
                // Green points down the image, as everywhere in MacPoly.
                const float dx = (height.look(x + 1, y) - height.look(x - 1, y)) / (2 * point), dy = (height.look(x, y + 1) - height.look(x, y - 1)) / (2 * point);
                const float l = 1 / std::sqrt(dx * dx + dy * dy + 1);
                normal[i] = byte(0.5f - 0.5f * dx * l);
                normal[i + 1] = byte(0.5f - 0.5f * dy * l);
                normal[i + 2] = byte(0.5f + 0.5f * l);
                normal[i + 3] = 255;
            }
        });
        return PG_OK;
    } catch (const std::bad_alloc&) {
        return PG_ERR_OUT_OF_MEMORY;
    } catch (...) {
        return PG_ERR_LIMIT_EXCEEDED;
    }
}
