#pragma once

#include "pg_mesh_internal.hpp"

namespace pg {

// Up to three source corners. Every attribute of a new corner is their blend.
struct Sample {
    std::array<uint32_t, 3> corner{0, 0, 0};
    std::array<double, 3> weight{1, 0, 0};
};

inline void carryLayers(const PGMeshOpaque& src, PGMeshOpaque& dst, const std::vector<Sample>& samples) {
    if (!src.layers) return;
    if (!src.layers->withinBudget(samples.size())) throw std::length_error("Map layer budget exceeded");
    auto layers = std::make_shared<PGMeshLayers>(*src.layers);
    for (auto* list : {&layers->uv, &layers->color}) for (auto& layer : list->maps) {
        if (!layer.data) continue;
        const auto& data = *layer.data;
        auto out = std::make_shared<PGMapSample>();
        for (const auto& s : samples) {
            const bool whole = s.weight[0] == 1;
            const uint32_t first = s.corner[0];
            if (list == &layers->color) {
                double c[4] = {0, 0, 0, 0};
                for (int k = 0; k < 3; ++k) if (s.weight[k] > 0) {
                    const auto& v = data.color[s.corner[k]];
                    c[0] += s.weight[k] * v.x; c[1] += s.weight[k] * v.y; c[2] += s.weight[k] * v.z; c[3] += s.weight[k] * v.w;
                }
                out->color.push_back(whole ? data.color[first] : PGVec4f{float(c[0]), float(c[1]), float(c[2]), float(c[3])});
            } else {
                double x = 0, y = 0;
                uint8_t flags = 0;
                for (int k = 0; k < 3; ++k) if (s.weight[k] > 0) {
                    x += s.weight[k] * data.uv[s.corner[k]].x;
                    y += s.weight[k] * data.uv[s.corner[k]].y;
                    flags |= data.flags[s.corner[k]];
                }
                out->uv.push_back(whole ? data.uv[first] : PGVec2f{float(x), float(y)});
                out->flags.push_back(whole ? data.flags[first] : uint8_t(flags & PG_CORNER_UNMAPPED_UV));
            }
        }
        layer.data = std::move(out);
    }
    dst.layers = std::move(layers);
}

inline PGCornerRecord blend(const PGMeshOpaque& mesh, const Sample& s) {
    if (s.weight[0] == 1) return mesh.corners[s.corner[0]];
    PGCornerRecord c{};
    double x = 0, y = 0;
    PGVec3d normal{0, 0, 0};
    uint32_t any = 0, all = ~0u;
    for (int k = 0; k < 3; ++k) if (s.weight[k] > 0) {
        const auto& from = mesh.corners[s.corner[k]];
        x += s.weight[k] * from.uv.x;
        y += s.weight[k] * from.uv.y;
        normal = add(normal, mul(toVec3d(from.splitNormal), s.weight[k]));
        any |= from.flags;
        all &= from.flags;
    }
    c.uv = {float(x), float(y)};
    c.flags = any & PG_CORNER_UNMAPPED_UV;
    normal = normalize(normal);
    if ((all & PG_CORNER_HAS_SPLIT_NORMAL) && lengthSq(normal) > 0.5) {
        c.flags |= PG_CORNER_HAS_SPLIT_NORMAL;
        c.splitNormal = toVec3f(normal);
    }
    return c;
}

} // namespace pg
