#include "poly_surface_trace.h"
#include "pg_bake_internal.hpp"
#include <algorithm>
#include <memory>

using namespace pg;
using namespace pg::bake;

struct PGSurfaceTraceOpaque {
    std::vector<PGVec3d> points;   // One for each corner of every source, so that a hit names its corners.
    std::vector<uint32_t> firstCorner;
    BakeBVH bvh;
};

PGStatus pg_surface_trace_begin(const PGMeshRef* sources, const PGMat4d* toTarget, size_t count, PGSurfaceTraceRef* outTrace) {
    if (outTrace) *outTrace = nullptr;
    if (!sources || !toTarget || !outTrace || count == 0) return PG_ERR_INVALID_ARGUMENT;
    try {
        auto trace = std::make_unique<PGSurfaceTraceOpaque>();
        std::vector<HighTri> tris;
        for (size_t s = 0; s < count; ++s) {
            if (!sources[s] || !isFinite(toTarget[s])) return PG_ERR_INVALID_ARGUMENT;
            const double determinant = mat4Det3(toTarget[s]);
            if (std::abs(determinant) < 1e-18) return PG_ERR_INVALID_ARGUMENT;
            const size_t first = trace->points.size();
            if (first + sources[s]->corners.size() >= UINT32_MAX) return PG_ERR_INVALID_ARGUMENT;
            trace->firstCorner.push_back(static_cast<uint32_t>(first));
            PGDisplayMeshRef display = pg_mesh_triangulate_display(sources[s], nullptr);
            if (!display) return PG_ERR_DEGENERATE_GEOMETRY;
            struct Guard { PGDisplayMeshRef ref; ~Guard() { pg_display_mesh_release(ref); } } guard{display};
            for (const auto& v : display->vertices) {
                const PGVec3d p = mat4TransformPoint(toTarget[s], toVec3d(v.position));
                if (!isFinite(p)) return PG_ERR_DEGENERATE_GEOMETRY;
                trace->points.push_back(p);
            }
            for (size_t i = 0; i + 2 < display->indices.size(); i += 3) {
                HighTri t{};
                for (int k = 0; k < 3; ++k) {
                    t.v[k] = static_cast<uint32_t>(first) + display->indices[i + k];
                    t.bounds.expand(trace->points[t.v[k]]);
                }
                const auto &a = trace->points[t.v[0]], &b = trace->points[t.v[1]], &c = trace->points[t.v[2]];
                const PGVec3d n = normalize(cross(sub(b, a), sub(c, a)));
                if (lengthSq(n) < 0.5) continue;
                t.faceNormal = determinant < 0 ? neg(n) : n;
                t.centroid = mul(add(add(a, b), c), 1.0 / 3.0);
                tris.push_back(t);
            }
        }
        if (tris.empty()) return PG_ERR_DEGENERATE_GEOMETRY;
        trace->bvh.build(trace->points, std::move(tris));
        *outTrace = trace.release();
        return PG_OK;
    } catch (const std::bad_alloc&) {
        return PG_ERR_OUT_OF_MEMORY;
    } catch (...) {
        return PG_ERR_DEGENERATE_GEOMETRY;
    }
}

void pg_surface_trace_end(PGSurfaceTraceRef trace) { delete trace; }

PGStatus pg_surface_trace_find(PGSurfaceTraceRef trace, const PGVec3d* points, const PGVec3d* normals, size_t count,
                               double reach, double nearest, PGTraceHit* outHits) {
    if (!trace || (count > 0 && (!points || !normals || !outHits)) || !(reach > 0) || !std::isfinite(reach) || !std::isfinite(nearest))
        return PG_ERR_INVALID_ARGUMENT;
    const auto& tris = trace->bvh.triangles();
    for (size_t i = 0; i < count; ++i) {
        outHits[i] = {UINT32_MAX, {0, 0, 0}, {0, 0, 0}};
        BakeHit hit = trace->bvh.raycastCage(points[i], normals[i], reach);
        if (!hit.hit && nearest > 0) hit = trace->bvh.closestPoint(points[i], nearest);
        if (!hit.hit) continue;
        const HighTri& t = tris[hit.triIdx];
        const auto next = std::upper_bound(trace->firstCorner.begin(), trace->firstCorner.end(), t.v[0]);
        const auto source = static_cast<uint32_t>(next - trace->firstCorner.begin()) - 1;
        outHits[i].source = source;
        for (int k = 0; k < 3; ++k) outHits[i].corner[k] = t.v[k] - trace->firstCorner[source];
        outHits[i].weight[0] = static_cast<float>(1.0 - hit.u - hit.v);
        outHits[i].weight[1] = static_cast<float>(hit.u);
        outHits[i].weight[2] = static_cast<float>(hit.v);
    }
    return PG_OK;
}
