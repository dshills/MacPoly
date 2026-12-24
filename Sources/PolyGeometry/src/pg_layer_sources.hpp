#pragma once

#include "pg_mesh_internal.hpp"
#include <algorithm>
#include <array>

namespace pg {

/// Remembers which old corners every new corner comes from, so that point colors
/// and extra UV maps follow an edit. Costs nothing on a mesh without layers.
class LayerSources {
public:
    /// A corner that no old corner stands for: white, with the UV of the new corner.
    static constexpr uint32_t kNone = kInvalidIdx;

    explicit LayerSources(const PGMeshOpaque& mesh) : src(mesh), first(uint32_t(mesh.corners.size())) {}

    /// A point between two sources. An old corner is a source by its index.
    uint32_t mix(uint32_t a, uint32_t b, double t) {
        if (!src.layers) return kNone;
        mixes.push_back({a, b, t});
        return first + uint32_t(mixes.size() - 1);
    }

    /// The middle of a face.
    uint32_t average(uint32_t start, uint32_t count) {
        if (!src.layers) return kNone;
        mixes.push_back({start, count, -1});
        return first + uint32_t(mixes.size() - 1);
    }

    /// A point inside a triangle of old corners.
    uint32_t inside(const uint32_t (&corner)[3], const std::array<float, 3>& weight) {
        if (!src.layers) return kNone;
        const double a = std::max(0.f, weight[0]), b = std::max(0.f, weight[1]), c = std::max(0.f, weight[2]);
        for (int k = 0; k < 3; ++k) if (weight[k] > 0.999999f) return corner[k];
        const uint32_t side = a + b > 0 ? mix(corner[0], corner[1], b / (a + b)) : corner[2];
        return mix(side, corner[2], c / (a + b + c));
    }

    /// The colors of a source, but the new corner's own UV: a cap has a layout of its own.
    static uint32_t colorOnly(uint32_t source) { return source == kNone ? kNone : source | kColorOnly; }

    /// Names the source of the next corner, in the order of the new faces.
    void add(uint32_t source) { if (src.layers) corners.push_back(source); }

    void carry(PGMeshOpaque& dst) const {
        if (!src.layers) return;
        if (corners.size() != dst.corners.size()) throw std::invalid_argument("Corner sources do not cover all mesh layers");
        if (!src.layers->withinBudget(corners.size())) throw std::length_error("Layer memory budget exceeded");
        auto layers = std::make_shared<PGMeshLayers>(*src.layers);
        for (auto& map : layers->uv.maps) {
            if (!map.data) continue; // The active map lives on the corners.
            auto uv = map.data->uv;
            auto flags = map.data->flags;
            for (const auto& m : mixes) {
                double x = 0, y = 0;
                uint8_t bits = 0;
                blend(m, [&](uint32_t i, double w) { x += w * uv[i].x; y += w * uv[i].y; bits |= flags[i]; });
                uv.push_back({float(x), float(y)});
                flags.push_back(bits & PG_CORNER_UNMAPPED_UV);
            }
            auto out = std::make_shared<PGMapSample>();
            out->uv.reserve(corners.size());
            out->flags.reserve(corners.size());
            for (size_t i = 0; i < corners.size(); ++i) {
                const bool own = corners[i] & kColorOnly;
                out->uv.push_back(own ? dst.corners[i].uv : uv[corners[i]]);
                out->flags.push_back(own ? 0 : flags[corners[i]]);
            }
            map.data = std::move(out);
        }
        for (auto& map : layers->color.maps) {
            auto color = map.data->color;
            for (const auto& m : mixes) {
                double c[4] = {};
                blend(m, [&](uint32_t i, double w) {
                    const auto v = color[i];
                    c[0] += w * v.x; c[1] += w * v.y; c[2] += w * v.z; c[3] += w * v.w;
                });
                color.push_back({float(c[0]), float(c[1]), float(c[2]), float(c[3])});
            }
            auto out = std::make_shared<PGMapSample>();
            out->color.reserve(corners.size());
            for (const auto source : corners)
                out->color.push_back(source == kNone ? PGVec4f{1, 1, 1, 1} : color[source & ~kColorOnly]);
            map.data = std::move(out);
        }
        dst.layers = std::move(layers);
    }

private:
    static constexpr uint32_t kColorOnly = 1u << 31;
    struct Mix { uint32_t a, b; double t; }; // t < 0: the average of b corners from a

    template<typename Add> static void blend(const Mix& m, Add add) {
        if (m.t < 0) for (uint32_t k = 0; k < m.b; ++k) add(m.a + k, 1.0 / m.b);
        else { add(m.a, 1 - m.t); add(m.b, m.t); }
    }

    const PGMeshOpaque& src;
    uint32_t first;
    std::vector<Mix> mixes;
    std::vector<uint32_t> corners;
};

} // namespace pg
