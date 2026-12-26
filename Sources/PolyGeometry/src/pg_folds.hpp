#pragma once

#include "pg_mesh_internal.hpp"
#include <set>

// Sculpting can fold the four-sided faces of a detail level over themselves. A level may keep such a face as long
// as it can be split into two sound triangles. Everything outside the sculpt gets the split surface, so the
// ordinary checks of pg_mesh_validate stay as strict as they are.
namespace pg {

inline bool soundTriangle(const PGVec3d& a, const PGVec3d& b, const PGVec3d& c, double areaTol, PGVec3d* normal = nullptr) {
    const std::vector<PGVec3d> points{a, b, c};
    const auto n = computeNewellNormal(points);
    if (normal) *normal = n;
    return lengthSq(n) >= 0.5 && computePolygonArea(points, n) >= areaTol;
}

using FoldEdges = std::set<std::pair<uint32_t, uint32_t>>;

// The corner, 0 or 1, that the better cut across a folded quad starts from, or -1 when no cut is sound.
inline int foldCut(const PGMeshOpaque& mesh, const PGFaceRecord& face, double areaTol, FoldEdges& taken) {
    if (face.cornerCount != 4) return -1;
    const uint32_t* v = mesh.cornerVert.data() + face.cornerStart;
    int best = -1;
    double bestScore = -INFINITY;
    for (int k = 0; k < 2; ++k) {
        const uint32_t a = v[k], b = v[k + 1], c = v[k + 2], d = v[(k + 3) % 4];
        PGVec3d first{}, second{};
        if (!soundTriangle(mesh.vertices[a].position, mesh.vertices[b].position, mesh.vertices[c].position, areaTol, &first) ||
            !soundTriangle(mesh.vertices[a].position, mesh.vertices[c].position, mesh.vertices[d].position, areaTol, &second) ||
            taken.contains(std::minmax(a, c))) continue;
        bool edge = false;
        for (uint32_t e : mesh.vertexEdges[a]) {
            const auto& r = mesh.edges[e];
            edge |= (r.v0 == mesh.vertices[a].id ? r.v1 : r.v0) == mesh.vertices[c].id;
        }
        if (edge) continue;
        // The other cut is only for a quad whose half would have no area at all.
        if (mesh.steadyCuts) { best = k; break; }
        // The cut that leaves the smaller crease.
        if (const double score = dot(first, second); score > bestScore) { bestScore = score; best = k; }
    }
    if (best >= 0) taken.insert(std::minmax(v[best], v[best + 2]));
    return best;
}

// Only for a proven topology with checked vertices and boundary edges.
// A usable diagonal must also be long enough and unique across all cuts.
// Any uncertain case goes through validateLevel and the full split validator.
inline bool certifiableFold(const PGMeshOpaque& mesh, const PGFaceRecord& face, FoldEdges& taken) {
    if (!mesh.steadyCuts || face.cornerCount != 4) return false;
    for (uint32_t i = 0; i < 4; ++i) {
        const auto& c = mesh.corners[face.cornerStart + i];
        if ((c.flags & PG_CORNER_HAS_SPLIT_NORMAL) &&
            (!isFinite(c.splitNormal) || length(toVec3d(c.splitNormal)) < 1e-6)) return false;
    }
    const double tol2 = mesh.tolerance * mesh.tolerance;
    const int k = foldCut(mesh, face, tol2, taken);
    if (k < 0) return false;
    const auto* v = mesh.cornerVert.data() + face.cornerStart;
    return distSq(mesh.vertices[v[k]].position, mesh.vertices[v[k+2]].position) > tol2;
}

inline bool soundFace(const std::vector<PGVec3d>& points, double tol, double areaTol, std::vector<std::array<uint32_t, 3>>& triangles) {
    const auto normal = computeNewellNormal(points);
    if (lengthSq(normal) < 0.5 || computePolygonArea(points, normal) < areaTol || isPolygonSelfCrossing2D(points, normal, tol) ||
        !triangulateFaceLocal(points, normal, triangles)) return false;
    for (const auto& t : triangles) {
        if (0.5 * length(cross(sub(points[t[1]], points[t[0]]), sub(points[t[2]], points[t[0]]))) < areaTol) return false;
    }
    return true;
}

// Triangles of one face for drawing and measuring. A folded quad of a moving surface gets the same line in every frame.
inline void cutFace(const PGMeshOpaque& mesh, const std::vector<PGVec3d>& points, const PGVec3d& normal, std::vector<std::array<uint32_t, 3>>& triangles) {
    if (!(mesh.folded && mesh.steadyCuts && points.size() == 4 && (lengthSq(normal) < 0.5 || isPolygonSelfCrossing2D(points, normal, mesh.tolerance)))) {
        triangulateFaceLocal(points, normal, triangles);
        return;
    }
    const double areaTol = mesh.tolerance * mesh.tolerance;
    if (soundTriangle(points[0], points[1], points[2], areaTol) && soundTriangle(points[0], points[2], points[3], areaTol)) triangles = {{0, 1, 2}, {0, 2, 3}};
    else triangles = {{1, 2, 3}, {1, 3, 0}};
}

// The same surface with every folded quad split in two. Null when nothing is folded.
std::unique_ptr<PGMeshOpaque> splitFolds(const PGMeshOpaque& mesh);

// pg_mesh_validate for a detail level. Marks a level that has folds.
PGStatus validateLevel(PGMeshRef mesh, PGDiagnosticList* diagnostics);

// validateAndPublish for a surface that moves: where a pose folds a quad over itself, the quad is split in two instead of refused.
PGStatus publishSplittingFolds(PGMeshOpaque* candidate, PGMeshRef* outMesh, PGDiagnosticList* diagnostics);

} // namespace pg
