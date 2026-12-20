#pragma once

#include "pg_mesh_internal.hpp"

namespace pg {

// Both callers start with pg_mesh_clone(source) and write only positions and
// masks. Element IDs, layers, face cycles, incidence and the shared topology
// retain the source's validation. Never use this for a topology edit.
inline bool validSculptClone(const PGMeshOpaque& source, const PGMeshOpaque& mesh) {
    if (!source.validated.load() || source.sharedTopo != mesh.sharedTopo ||
        source.vertices.size() != mesh.vertices.size()) return false;

    AABB3d before, after;
    std::vector<uint8_t> moved(mesh.vertices.size());
    for (size_t i = 0; i < moved.size(); ++i) {
        const auto& v = mesh.vertices[i];
        const auto& p = source.vertices[i].position;
        if (!isFinite(v.position) || !isFinite(v.mask)) return false;
        before.expand(p);
        after.expand(v.position);
        moved[i] = p.x != v.position.x || p.y != v.position.y || p.z != v.position.z;
    }
    // pg_mesh_validate derives tolerance from the whole surface. Moving one
    // extreme point can invalidate a previously untouched remote edge or face.
    auto tolerance = [](const AABB3d& box) {
        return box.valid() ? std::max(1e-9, length(sub(box.max, box.min)) * 1e-10) : 1e-9;
    };
    const double tol = tolerance(after), areaTol = tol * tol;
    const bool all = tol != tolerance(before);
    for (const auto& edge : mesh.edges) {
        const auto a = mesh.vertIndex.at(edge.v0), b = mesh.vertIndex.at(edge.v1);
        if ((all || moved[a] || moved[b]) &&
            dist(mesh.vertices[a].position, mesh.vertices[b].position) < tol) return false;
    }

    std::vector<PGVec3d> points;
    std::vector<std::array<uint32_t, 3>> triangles;
    for (const auto& face : mesh.faces) {
        if (face.cornerCount != 3 && face.cornerCount != 4) return false;
        const uint32_t* indices = mesh.cornerVert.data() + face.cornerStart;
        if (!all && !moved[indices[0]] && !moved[indices[1]] && !moved[indices[2]] &&
            (face.cornerCount == 3 || !moved[indices[3]])) continue;
        points.clear();
        for (uint32_t j = 0; j < face.cornerCount; ++j) {
            points.push_back(mesh.vertices[indices[j]].position);
        }
        const auto normal = computeNewellNormal(points);
        if (lengthSq(normal) < 0.5 || computePolygonArea(points, normal) < areaTol ||
            isPolygonSelfCrossing2D(points, normal, tol) ||
            !triangulateFaceLocal(points, normal, triangles)) return false;
        for (const auto& t : triangles) {
            auto x = sub(points[t[1]], points[t[0]]);
            auto y = sub(points[t[2]], points[t[0]]);
            if (0.5 * length(cross(x, y)) < areaTol) return false;
        }
    }
    return true;
}

inline PGStatus publishSculptClone(const PGMeshOpaque& source, std::unique_ptr<PGMeshOpaque> candidate,
                                   PGMeshRef* out, PGDiagnosticList* diagnostics) {
    // The general validator remains authoritative for failures and diagnostics.
    if (!candidate || !validSculptClone(source, *candidate)) {
        return validateAndPublish(candidate.release(), out, diagnostics);
    }
    candidate->validated.store(true);
    if (diagnostics) *diagnostics = {};
    *out = candidate.release();
    return PG_OK;
}

} // namespace pg
