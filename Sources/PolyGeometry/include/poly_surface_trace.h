#ifndef POLY_SURFACE_TRACE_H
#define POLY_SURFACE_TRACE_H

#include "poly_geometry.h"

#ifdef __cplusplus
extern "C" {
#endif

// Finds the place on detailed meshes that belongs to a point on a simpler one. It answers with corners and weights,
// so that a caller can read any image, color or normal there. Uses the same rays as pg_bake_udim.
typedef struct PGSurfaceTraceOpaque* PGSurfaceTraceRef;

typedef struct PGTraceHit {
    uint32_t source;     // Index of the detailed mesh, or UINT32_MAX when nothing was found.
    uint32_t corner[3];  // Corner indices in that mesh.
    float weight[3];
} PGTraceHit;

// The meshes may be released after this call. Transforms lead into the space of the points.
PGStatus pg_surface_trace_begin(const PGMeshRef* sources, const PGMat4d* toTarget, size_t count, PGSurfaceTraceRef* outTrace);
void pg_surface_trace_end(PGSurfaceTraceRef trace);
// Looks along each unit normal up to `reach` on both sides, then for the nearest surface within `nearest`.
// Safe to call from several threads at once.
PGStatus pg_surface_trace_find(PGSurfaceTraceRef trace, const PGVec3d* points, const PGVec3d* normals, size_t count,
                               double reach, double nearest, PGTraceHit* outHits);

#ifdef __cplusplus
}
#endif

#endif
