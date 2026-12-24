#pragma once

#include "pg_mesh_internal.hpp"

namespace pg {

struct IslandData {
    std::vector<uint32_t> faceIndices;
    std::vector<uint32_t> cornerIndices;
    double minU{1e30}, minV{1e30}, maxU{-1e30}, maxV{-1e30};
    bool pinned{false};
};

// Two corners closer than this on both axes share one UV point.
constexpr float kUVEps = 1e-4f;
inline bool uvClose(const PGVec2f& a, const PGVec2f& b) {
    return std::abs(a.x - b.x) <= kUVEps && std::abs(a.y - b.y) <= kUVEps;
}

// Faces connected across edges without a seam and, optionally, with continuous UVs.
std::vector<IslandData> computeUVIslands(const PGMeshOpaque& mesh, bool useUVContinuity);

} // namespace pg
