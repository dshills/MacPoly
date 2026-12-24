// Modifiers that work on part of a mesh. Every weight array has one value from 0 to 1 for each vertex, in mesh order.
#ifndef PG_REACH_H
#define PG_REACH_H

#include "poly_geometry.h"

#ifdef __cplusplus
extern "C" {
#endif

// A copy whose per-vertex mask is `values`. Every kernel operation carries the mask to the vertices it makes,
// so this also carries any other weight through an operation.
PGStatus pg_mesh_with_mask(PGMeshRef mesh, const float* values, size_t count, PGMeshRef* outMesh);

// Bevels the edges that pass `filter` and have both ends inside the area, from half weight up.
PGStatus pg_modifier_bevel_within(PGMeshRef mesh, double width, uint32_t segments, PGBevelFilter filter, double angleRadians,
                                  const float* weights, size_t count, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);

// Thickness follows the weights. Faces without any weight stay a single surface.
PGStatus pg_modifier_solidify_within(PGMeshRef mesh, double thickness, double offset, bool createRim,
                                     const float* weights, size_t count, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);

// The edges a bevel modifier picks. Release the list with pg_id_list_free.
PGStatus pg_modifier_bevel_edge_ids(PGMeshRef mesh, PGBevelFilter filter, double angleRadians, PGIDList* outIDs);

#ifdef __cplusplus
}
#endif

#endif
