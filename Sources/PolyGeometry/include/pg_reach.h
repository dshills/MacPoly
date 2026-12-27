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

// Partial topology preflights include the untouched cage. Use the same weights for the operation.
// Bevel estimates selected strips and junctions. Solidify counts back faces and tapered rims.
// Solidify reports zero bytes for an unchanged surface. Otherwise reserve estimatedBytes
// and use the reserving variant below for any additional storage needed during fold repair.
PGPreflightResult pg_modifier_preflight_bevel_within(PGMeshRef mesh, PGDomain domain, uint32_t segments, PGBevelFilter filter,
                                                     double angleRadians, const float* weights, size_t count, uint64_t maxTriangles);
// As above, accounting for flat point caps. Only segments and corner affect this estimate.
// Width and profile may change the patch built, so check the final triangle count as well.
PGPreflightResult pg_modifier_preflight_bevel_within_options(PGMeshRef mesh, PGDomain domain, PGBevelOptions options,
                                                             PGBevelFilter filter, double angleRadians, const float* weights,
                                                             size_t count, uint64_t maxTriangles);
PGPreflightResult pg_modifier_preflight_solidify_within(PGMeshRef mesh, bool createRim, const float* weights, size_t count, uint64_t maxTriangles);

// Bevels the edges that pass `filter` and have both ends inside the area. The width follows the smaller weight of the
// two ends. Beveled corners (PG_DOMAIN_VERTEX) keep the full width and need half weight.
// `earlierCorners` keeps the corners that bevels in earlier projects have.
PGStatus pg_modifier_bevel_within(PGMeshRef mesh, PGDomain domain, PGBevelOptions options, bool earlierCorners, PGBevelFilter filter, double angleRadians,
                                  const float* weights, size_t count, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);

// Thickness follows the weights. Faces without any weight stay a single surface.
PGStatus pg_modifier_solidify_within(PGMeshRef mesh, double thickness, double offset, bool createRim,
                                     const float* weights, size_t count, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);

// As above, with a synchronous request for additional scratch at most once, before
// building a second surface to repair folded quads. Refusal leaves outMesh null.
PGStatus pg_modifier_solidify_within_reserving(PGMeshRef mesh, double thickness, double offset, bool createRim,
                                               const float* weights, size_t count, bool (*reserve)(void*, uint64_t), void* context,
                                               PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);

// A closed, rounded body around every edge. `detail` is the number of faces around its thinnest part. Weights may be null
// and scale the radius at each vertex, down to a small share of it.
PGStatus pg_mesh_edge_body(PGMeshRef mesh, double radius, uint32_t detail, uint32_t smoothing, const float* weights, size_t count,
                           PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);

// The edges, or the corners between them, that a bevel modifier picks. Release the list with pg_id_list_free.
PGStatus pg_modifier_bevel_ids(PGMeshRef mesh, PGDomain domain, PGBevelFilter filter, double angleRadians, PGIDList* outIDs);

#ifdef __cplusplus
}
#endif

#endif
