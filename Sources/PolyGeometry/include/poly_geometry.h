#ifndef POLY_GEOMETRY_H
#define POLY_GEOMETRY_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// ============================================================================
// Opaque Handles (Immutable Reference-Counted Geometry & Sessions)
// ============================================================================

typedef struct PGMeshOpaque* PGMeshRef;
typedef struct PGDisplayMeshOpaque* PGDisplayMeshRef;
typedef struct PGSculptSessionOpaque* PGSculptSessionRef;

// ============================================================================
// Status & Error Codes
// ============================================================================

typedef enum PGStatus {
    PG_OK = 0,
    PG_ERR_INVALID_ARGUMENT = 1,
    PG_ERR_NON_MANIFOLD = 2,
    PG_ERR_DEGENERATE_GEOMETRY = 3,
    PG_ERR_TOPOLOGY_INVARIANT = 4,
    PG_ERR_UNSUPPORTED_OPERATION = 5,
    PG_ERR_LIMIT_EXCEEDED = 6,
    PG_ERR_COLLISION = 7,
    PG_ERR_SINGULAR_SOLVE = 8,
    PG_ERR_CLOSED_CHART = 9,
    PG_ERR_INSUFFICIENT_UV_ROOM = 10,
    PG_ERR_MALFORMED_BINARY = 11,
    PG_ERR_OVERFLOW = 12,
    PG_ERR_NONFINITE = 13,
    PG_ERR_OUT_OF_MEMORY = 14,
    PG_ERR_UNSUPPORTED_JUNCTION = 15,
    PG_ERR_EMPTY_RESULT = 16,
    PG_ERR_CANCELLED = 17
} PGStatus;

// Eulerian, cubic, cell-centered scalar fields with staggered face velocity.
// Velocity components point out of each cell through its positive-axis faces.
typedef struct PGFluidCell {
    float vx, vy, vz;
    float density, heat, fuel, flame;
} PGFluidCell;

typedef struct PGFluidStep {
    int32_t resolution, iterations;
    bool gas;
    float cellSize, delta, gravity, buoyancy, viscosity, turbulence, phase;
    float sourceRate, drainRate, burnRate;
    // Positions and radius in voxel coordinates, origin at the domain boundary.
    float source[4], drain[4], obstacle[4], motion[3];
} PGFluidStep;

typedef struct PGFluidStats {
    double densitySum, weightedY, maximumDivergence, maximumSpeed;
    int32_t activeCells;
} PGFluidStats;

// Mutates a caller-owned working copy. Discard it on error.
PGStatus pg_fluid_step(PGFluidCell* cells, size_t count,
                       const PGFluidStep* settings, PGFluidStats* stats);

// Refine one slab of gas cells using the previous transported signal.
// A null previous signal initializes the field. All fine grids have
// (resolution * factor)^3 elements. Discard the entire output on error.
typedef struct PGGasDetail {
    int32_t resolution, factor;
    float delta, cellSize, strength, wavelength, renewal;
    float obstacle[4]; // center and radius in fine voxels
    uint64_t seed;
} PGGasDetail;

PGStatus pg_gas_detail_plane(const PGFluidCell* base, size_t count,
                             const float* previous, size_t fineCount,
                             PGFluidCell* fine, float* signal,
                             const PGGasDetail* settings, int32_t plane);

// Frames of baked smoke. A cell is 4 bytes: a half-float density, then an 8-bit temperature and an 8-bit flame.
// Cells run along x first, then y, then z. A frame leaves out bricks of 8 x 8 x 8 cells that are empty.
PGStatus pg_volume_pack(const void* cells, int32_t nx, int32_t ny, int32_t nz, void* out, size_t capacity, size_t* size);
PGStatus pg_volume_check(const void* frame, size_t size, int32_t nx, int32_t ny, int32_t nz);
// Check a frame before unpacking it. A short one is refused, but its cells are not looked at again.
PGStatus pg_volume_unpack(const void* frame, size_t size, int32_t nx, int32_t ny, int32_t nz, void* cells);

// Smoke and fire in a box of nx x ny x nz cells. Velocities sit on cell faces, in metres per second along the axes of the box.
typedef struct PGGas PGGas;

typedef struct PGGasSettings {
    int32_t nx, ny, nz;
    float cell[3];           // size of a cell in metres
    uint32_t openSides;      // bits: -x, +x, -y, +y, -z, +z
    float buoyancy, weight;  // metres per second squared
    float swirl, turbulence, fade, cooling, burn;
    uint32_t seed;
} PGGasSettings;

// A triangle mesh in cell units, where the box runs from 0 to nx, ny and nz.
typedef struct PGGasSource {
    const double* points;       // x, y, z
    const float* velocities;    // x, y, z in metres per second for each point, or NULL when it stands still
    size_t pointCount;
    const int32_t* triangles;   // three point indices each
    size_t triangleCount;
    bool closed;                // fills its inside. Otherwise only the surface counts
    bool obstacle;
    float smoke, heat, fuel;    // added per second
    float speed, inherit;
} PGGasSource;

// Work that can be split by z. The slices of one pass may run at the same time and in any order with the same result.
// Finish a pass before the next one. Each pass covers 0..<nz.
typedef enum PGGasPass {
    PG_GAS_EMIT = 0,
    PG_GAS_CURL = 1,
    PG_GAS_FORCE = 2,
    PG_GAS_ACCELERATE = 3,
    PG_GAS_DIVERGENCE = 4,
    PG_GAS_RED = 5,
    PG_GAS_BLACK = 6,
    PG_GAS_RESIDUAL = 7,       // maximum: the largest divergence left, per second
    PG_GAS_PROJECT = 8,        // maximum: the most cells that any gas crosses per second
    PG_GAS_TRACE_X = 9,
    PG_GAS_ADVECT_X = 10,
    PG_GAS_TRACE_Y = 11,
    PG_GAS_ADVECT_Y = 12,
    PG_GAS_TRACE_Z = 13,
    PG_GAS_ADVECT_Z = 14,
    PG_GAS_TRACE_SMOKE = 15,
    PG_GAS_ADVECT_SMOKE = 16,
    PG_GAS_WRITE = 17          // fills `cells` with 4 bytes for each cell, as pg_volume_pack reads them
} PGGasPass;

PGStatus pg_gas_create(const PGGasSettings* settings, PGGas** out);
void pg_gas_destroy(PGGas* gas);
// Replace all emitters and obstacles: clear, add each one, finish.
PGStatus pg_gas_clear_sources(PGGas* gas);
PGStatus pg_gas_add_source(PGGas* gas, const PGGasSource* source);
PGStatus pg_gas_finish_sources(PGGas* gas);
// `up` points against gravity in the axes of the box.
PGStatus pg_gas_begin_step(PGGas* gas, float seconds, double time, const float up[3]);
PGStatus pg_gas_pass(PGGas* gas, PGGasPass pass, int32_t from, int32_t to, void* cells, double* maximum);
// Between PG_GAS_DIVERGENCE and PG_GAS_RED: sealed pockets get as much gas as they lose.
PGStatus pg_gas_balance(PGGas* gas);
// After PG_GAS_ADVECT_SMOKE: the advected values become the current ones.
PGStatus pg_gas_end_step(PGGas* gas);

typedef enum PGDomain {
    PG_DOMAIN_VERTEX = 0,
    PG_DOMAIN_EDGE = 1,
    PG_DOMAIN_FACE = 2,
    PG_DOMAIN_CORNER = 3
} PGDomain;

typedef enum PGEdgeFlag {
    PG_EDGE_NONE = 0,
    PG_EDGE_SHARP = 1 << 0,
    PG_EDGE_SEAM = 1 << 1,
    PG_EDGE_CREASE = 1 << 2 // full crease. Read weights with pg_edge_crease_weight.
} PGEdgeFlag;

typedef enum PGFaceFlag {
    PG_FACE_NONE = 0,
    PG_FACE_SMOOTH = 1 << 0,
    // Bits 8 to 23 hold the sculpt face set, 0 for none. They live in the face
    // record, so every operation that copies a face keeps its set.
    PG_FACE_SET_SHIFT = 8,
    PG_FACE_SET_BITS = 0x00FFFF00,
    PG_FACE_SCULPT_HIDDEN = 1 << 24
} PGFaceFlag;

typedef enum PGCornerFlag {
    PG_CORNER_NONE = 0,
    PG_CORNER_HAS_SPLIT_NORMAL = 1 << 0,
    PG_CORNER_UNMAPPED_UV = 1 << 1,
    PG_CORNER_UV_PINNED = 1 << 2
} PGCornerFlag;

typedef enum PGAxis {
    PG_AXIS_X = 0,
    PG_AXIS_Y = 1,
    PG_AXIS_Z = 2
} PGAxis;

typedef enum PGSculptBrush {
    PG_BRUSH_DRAW = 0,
    PG_BRUSH_SMOOTH = 1,
    PG_BRUSH_GRAB = 2,
    PG_BRUSH_INFLATE = 3,
    PG_BRUSH_MASK = 4,
    PG_BRUSH_CREASE = 5,
    PG_BRUSH_PINCH = 6,
    PG_BRUSH_CLAY_STRIPS = 7,
    PG_BRUSH_FLATTEN = 8,
    PG_BRUSH_SNAKE_HOOK = 9,
    PG_BRUSH_TWIST = 10,
    PG_BRUSH_ELASTIC_GRAB = 11,
    PG_BRUSH_SCRAPE = 12,
    PG_BRUSH_CLOTH_FOLD = 13,
    PG_BRUSH_LAYER = 14,
    PG_BRUSH_BLOB = 15,
    PG_BRUSH_FILL = 16,
    PG_BRUSH_NUDGE = 17,
    PG_BRUSH_SLIDE_RELAX = 18,
    PG_BRUSH_MULTIPLANE_SCRAPE = 19,
    PG_BRUSH_POSE = 20,
    PG_BRUSH_FACE_SET = 21
} PGSculptBrush;

typedef enum PGBevelFilter {
    PG_BEVEL_FILTER_ALL = 0,
    PG_BEVEL_FILTER_ANGLE = 1,
    PG_BEVEL_FILTER_SHARP = 2,
    PG_BEVEL_FILTER_WEIGHT = 3 // edges with a bevel weight, each at its share of the width
} PGBevelFilter;

typedef enum PGFalloffMode {
    PG_FALLOFF_SMOOTH = 0,
    PG_FALLOFF_LINEAR = 1,
    PG_FALLOFF_SPHERE = 2,
    PG_FALLOFF_SHARP = 3
} PGFalloffMode;

// ============================================================================
// POD Value Types
// ============================================================================

typedef struct PGVec2f {
    float x, y;
} PGVec2f;

typedef struct PGVec3f {
    float x, y, z;
} PGVec3f;

typedef struct PGVec4f {
    float x, y, z, w;
} PGVec4f;

typedef struct PGVec3d {
    double x, y, z;
} PGVec3d;

typedef struct PGBounds3d {
    PGVec3d min;
    PGVec3d max;
    bool valid;
} PGBounds3d;

typedef struct PGMat4d {
    // Column-major 4x4 matrix
    double m[16];
} PGMat4d;

typedef struct PGVertexRecord {
    uint64_t id;
    PGVec3d position;
    float mask;
} PGVertexRecord;

typedef struct PGEdgeRecord {
    uint64_t id;
    uint64_t v0;
    uint64_t v1;
    uint32_t flags;
} PGEdgeRecord;

typedef struct PGFaceRecord {
    uint64_t id;
    uint32_t cornerStart;
    uint32_t cornerCount;
    uint32_t materialSlot;
    uint32_t flags;
} PGFaceRecord;

typedef struct PGCornerRecord {
    uint64_t id;
    uint64_t vertexID;
    uint64_t edgeID;
    PGVec2f uv;
    PGVec3f splitNormal;
    uint32_t flags;
} PGCornerRecord;

typedef struct PGDiagnostic {
    PGStatus code;
    PGDomain domain;
    uint64_t elementID;
    double value;
    double limit;
    char message[256];
} PGDiagnostic;

typedef struct PGDiagnosticList {
    PGDiagnostic* items;
    size_t count;
} PGDiagnosticList;

typedef struct PGIDList {
    uint64_t* ids;
    size_t count;
} PGIDList;

typedef struct PGRemapEntry {
    uint64_t sourceID;
    uint64_t targetID;
} PGRemapEntry;

typedef struct PGRemapTable {
    PGRemapEntry* vertexRemaps;
    size_t vertexRemapCount;
    PGRemapEntry* edgeRemaps;
    size_t edgeRemapCount;
    PGRemapEntry* faceRemaps;
    size_t faceRemapCount;
    PGIDList createdVertices;
    PGIDList createdEdges;
    PGIDList createdFaces;
    PGIDList deletedVertices;
    PGIDList deletedEdges;
    PGIDList deletedFaces;
    PGIDList selectedResult;
    bool discardedSplitNormals;
    double maxFeasibleWidth;
    size_t mergedCount;
} PGRemapTable;

typedef struct PGByteBuffer {
    uint8_t* data;
    size_t size;
} PGByteBuffer;

typedef struct PGDisplayVertex {
    PGVec3f position;
    PGVec3f normal;
    PGVec4f tangent; // xyz + parity sign w in {-1, +1}
    PGVec2f uv;
    uint64_t vertexID;
    uint64_t faceID;
    uint32_t materialSlot;
    float mask;
} PGDisplayVertex;

typedef struct PGDisplaySubmesh {
    uint32_t materialSlot;
    uint32_t indexOffset;
    uint32_t indexCount;
} PGDisplaySubmesh;

typedef struct PGRayHit {
    bool hit;
    double distance;
    PGVec3d point;
    PGVec3d normal;
    uint64_t faceID;
    uint64_t nearestVertexID;
    uint64_t nearestEdgeID;
    uint32_t triangleIndex;
} PGRayHit;

typedef struct PGInspectionReport {
    PGIDList boundaryEdges;
    PGIDList degenerateFaces;
    PGIDList nonManifoldEdges;
    PGIDList intersectingFaces;
    PGIDList unmappedCorners;
    double signedVolume;
    double surfaceArea;
    PGBounds3d bounds;
    bool isWatertight;
    bool isValid;
} PGInspectionReport;

typedef struct PGUVAnalysis {
    PGIDList overlappingFaces;
    PGIDList flippedFaces;
    PGIDList collapsedFaces;
    size_t islandCount;
    double coverage;
} PGUVAnalysis;

typedef struct PGUVIsland {
    uint32_t islandID;
    PGIDList faceIDs;
    PGIDList cornerIDs;
    PGVec2f minUV;
    PGVec2f maxUV;
    bool pinned;
} PGUVIsland;

typedef struct PGUVIslandList {
    PGUVIsland* islands;
    size_t count;
} PGUVIslandList;

typedef struct PGPreflightResult {
    PGStatus status;
    uint64_t estimatedVertices;
    uint64_t estimatedFaces;
    uint64_t estimatedTriangles;
    uint64_t estimatedBytes;
    char message[256];
} PGPreflightResult;

// ============================================================================
// Memory / Buffer Cleanup
// ============================================================================

void pg_mesh_retain(PGMeshRef mesh);
void pg_mesh_release(PGMeshRef mesh);
PGMeshRef pg_mesh_clone(PGMeshRef mesh);

void pg_display_mesh_release(PGDisplayMeshRef displayMesh);
void pg_diagnostic_list_free(PGDiagnosticList* list);
void pg_id_list_free(PGIDList* list);
void pg_remap_table_free(PGRemapTable* table);
void pg_byte_buffer_free(PGByteBuffer* buf);
void pg_inspection_report_free(PGInspectionReport* report);
void pg_uv_analysis_free(PGUVAnalysis* analysis);
void pg_uv_island_list_free(PGUVIslandList* list);

// ============================================================================
// Core Accessors & Queries (GEO-01)
// ============================================================================

void pg_mesh_get_uuid(PGMeshRef mesh, uint8_t outUUID[16]);
void pg_mesh_set_uuid(PGMeshRef mesh, const uint8_t uuid[16]);
uint64_t pg_mesh_get_next_element_id(PGMeshRef mesh);
bool pg_mesh_is_read_only_preview(PGMeshRef mesh);

size_t pg_mesh_vertex_count(PGMeshRef mesh);
size_t pg_mesh_edge_count(PGMeshRef mesh);
size_t pg_mesh_face_count(PGMeshRef mesh);
size_t pg_mesh_corner_count(PGMeshRef mesh);
size_t pg_mesh_estimated_memory_bytes(PGMeshRef mesh);

// Borrowed buffer pointers valid for lifetime of PGMeshRef
const PGVertexRecord* pg_mesh_vertices(PGMeshRef mesh);
const PGEdgeRecord* pg_mesh_edges(PGMeshRef mesh);
const PGFaceRecord* pg_mesh_faces(PGMeshRef mesh);
const PGCornerRecord* pg_mesh_corners(PGMeshRef mesh);

// A map's ID is mesh-local and stable across rename/reorder. The active UV
// map lives in PGCornerRecord, including its unmapped and pinned flags.
// All returned buffers are borrowed from the immutable source mesh.
typedef enum PGLayerAction {
    PG_LAYER_ADD = 0, PG_LAYER_REPLACE, PG_LAYER_RENAME, PG_LAYER_MOVE,
    PG_LAYER_EDIT, PG_LAYER_RENDER, PG_LAYER_DELETE
} PGLayerAction;
typedef struct PGLayerInfo {
    uint32_t id;
    const char* name;
    bool active;
    bool render;
} PGLayerInfo;
bool pg_mesh_has_custom_layers(PGMeshRef mesh);
size_t pg_mesh_layer_count(PGMeshRef mesh, bool color);
bool pg_mesh_layer_info(PGMeshRef mesh, bool color, size_t index, PGLayerInfo* out);
const PGVec2f* pg_mesh_inactive_uv_layer(PGMeshRef mesh, uint32_t id);
const PGVec4f* pg_mesh_color_layer(PGMeshRef mesh, uint32_t id);
PGStatus pg_mesh_edit_layer(PGMeshRef mesh, bool color, PGLayerAction action, uint32_t layerID,
                            size_t destination, const char* name, const PGVec2f* uv, const PGVec4f* rgba,
                            size_t count, PGMeshRef* outMesh);


// Refine an editable triangle mesh inside the object-space brush region.
// Returns a retained input on a no-op. Output never aliases mutable storage.
PGStatus pg_mesh_dynamic_remesh(PGMeshRef mesh, PGVec3d center, double radius, double detailSize,
                                bool symmetryX, uint32_t triangleLimit, PGMeshRef* outMesh,
                                uint32_t* splitCount, uint32_t* collapseCount, PGDiagnosticList* outDiagnostics);

// Dense offset in pg_mesh_vertices, or UINT32_MAX when absent.
uint32_t pg_mesh_vertex_index(PGMeshRef mesh, uint64_t vertexID);
bool pg_mesh_find_vertex(PGMeshRef mesh, uint64_t vertexID, PGVertexRecord* outRec);
bool pg_mesh_find_edge(PGMeshRef mesh, uint64_t edgeID, PGEdgeRecord* outRec);
bool pg_mesh_find_face(PGMeshRef mesh, uint64_t faceID, PGFaceRecord* outRec);

// Always runs the complete diagnostic validator.
PGStatus pg_mesh_validate(PGMeshRef mesh, PGDiagnosticList* outDiagnostics);
// Only meaningful for a published immutable mesh. False means that the caller
// must validate. Never serialize, copy to a mutable clone, or grant via input.
bool pg_mesh_has_validation_certificate(PGMeshRef mesh);
PGBounds3d pg_mesh_bounds(PGMeshRef mesh);
double pg_mesh_signed_volume(PGMeshRef mesh);
double pg_mesh_edge_length(PGMeshRef mesh, uint64_t edgeID);
double pg_mesh_face_area(PGMeshRef mesh, uint64_t faceID);
PGVec3d pg_mesh_face_normal(PGMeshRef mesh, uint64_t faceID);
PGVec3d pg_mesh_face_center(PGMeshRef mesh, uint64_t faceID);
void pg_mesh_compute_hash(PGMeshRef mesh, uint8_t outSHA256[32]);

/// A fingerprint of the same content that big meshes work out on all cores. Its value differs from pg_mesh_compute_hash and may
/// change between versions, so it is for memory only. Returns false for small or unordered meshes, which should use the other one.
bool pg_mesh_compute_live_key(PGMeshRef mesh, uint8_t outSHA256[32]);

PGStatus pg_mesh_inspect(PGMeshRef mesh, PGInspectionReport* outReport);
PGRayHit pg_mesh_raycast(PGMeshRef mesh, PGVec3d origin, PGVec3d direction);

// Reusable surface queries. The index retains an immutable target snapshot.
// Distances, directions and normal offsets are in source-local coordinates.
// A distance bound of zero means unlimited. A miss returns hit=false.
typedef struct PGSurfaceIndexOpaque* PGSurfaceIndexRef;

typedef struct PGSurfaceHit {
    bool hit;
    double distance;
    PGVec3d point;
    PGVec3d normal;
    PGVec3d barycentric;
    uint64_t faceID;
    uint64_t cornerIDs[3];
    uint32_t triangleInFace;
} PGSurfaceHit;

typedef struct PGSurfaceReport {
    size_t matchedCount;
    size_t missedCount;
} PGSurfaceReport;

typedef enum PGTransferChannel {
    PG_TRANSFER_UV = 1 << 0,
    PG_TRANSFER_MASK = 1 << 1,
    PG_TRANSFER_MATERIAL_SLOT = 1 << 2,
    PG_TRANSFER_NORMAL = 1 << 3
} PGTransferChannel;

size_t pg_surface_index_estimated_bytes(PGMeshRef target);
PGStatus pg_surface_index_create(PGMeshRef target, PGMat4d targetToSource,
                                 PGSurfaceIndexRef* outIndex, PGDiagnosticList* outDiagnostics);
void pg_surface_index_release(PGSurfaceIndexRef index);
PGSurfaceHit pg_surface_nearest(PGSurfaceIndexRef index, PGVec3d point, double maxDistance);
PGSurfaceHit pg_surface_raycast(PGSurfaceIndexRef index, PGVec3d origin,
                                PGVec3d direction, double maxDistance);

// NULL direction selects nearest-surface mode. NULL vertexIDs and zero count
// select all source vertices. Unmatched records remain unchanged. No hits is
// an error. Transfer counts matches per domain record, not per channel.
PGStatus pg_mesh_shrinkwrap(PGMeshRef source, PGSurfaceIndexRef index,
                            const PGVec3d* direction, bool bidirectional, double offset,
                            double maxDistance, double strength, const uint64_t* vertexIDs,
                            size_t vertexCount, PGSurfaceReport* report,
                            PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
PGStatus pg_mesh_transfer_attributes(PGMeshRef source, PGSurfaceIndexRef index,
                                      uint32_t channels, double maxDistance,
                                      PGSurfaceReport* report, PGMeshRef* outMesh,
                                      PGDiagnosticList* outDiagnostics);

// Tensor-product lattice in its own local space. Rest points are centered
// on the origin with unit spacing. Flat index = u + U * (v + V * w).
typedef enum PGLatticeInterpolation {
    PG_LATTICE_LINEAR = 0,
    PG_LATTICE_CARDINAL = 1,
    PG_LATTICE_CATMULL_ROM = 2,
    PG_LATTICE_BSPLINE = 3
} PGLatticeInterpolation;

typedef struct PGLatticeAxis {
    uint32_t count;
    PGLatticeInterpolation interpolation;
} PGLatticeAxis;

PGStatus pg_mesh_apply_lattice(PGMeshRef source, PGLatticeAxis u, PGLatticeAxis v, PGLatticeAxis w,
                               const PGVec3d* offsets, size_t offsetCount, PGMat4d latticeToSource,
                               double strength, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);

// Display triangulation (derived, deterministic)
PGDisplayMeshRef pg_mesh_triangulate_display(PGMeshRef mesh, PGDiagnosticList* outDiagnostics);
size_t pg_display_mesh_vertex_count(PGDisplayMeshRef dm);
size_t pg_display_mesh_index_count(PGDisplayMeshRef dm);
size_t pg_display_mesh_submesh_count(PGDisplayMeshRef dm);
const PGDisplayVertex* pg_display_mesh_vertices(PGDisplayMeshRef dm);
const uint32_t* pg_display_mesh_indices(PGDisplayMeshRef dm);
const PGDisplaySubmesh* pg_display_mesh_submeshes(PGDisplayMeshRef dm);
// Edge wireframe pairs (2 uint32 vertex indices per edge segment)
size_t pg_display_mesh_wire_index_count(PGDisplayMeshRef dm);
const uint32_t* pg_display_mesh_wire_indices(PGDisplayMeshRef dm);

// `split` is a triangulated copy of `original` that stands in for it in one frame. The diagonals it adds
// are left out of the display lines, also after pg_mesh_deform_positions. An edited copy draws every edge.
void pg_mesh_hide_added_edges(PGMeshRef split, PGMeshRef original);

// Commit triangulation into editable mesh (required for sculpting / explicit triangulate)
PGStatus pg_mesh_commit_triangulate(
    PGMeshRef mesh,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

// ============================================================================
// Mesh Construction & Primitives (GEO-02)
// ============================================================================

PGMeshRef pg_mesh_create_empty(const uint8_t uuid[16]);
PGMeshRef pg_mesh_create_plane(const uint8_t uuid[16], double width, double depth, uint32_t segX, uint32_t segZ);
PGMeshRef pg_mesh_create_cube(const uint8_t uuid[16], double sizeX, double sizeY, double sizeZ);
PGMeshRef pg_mesh_create_uv_sphere(const uint8_t uuid[16], double radius, uint32_t segments, uint32_t rings);
PGMeshRef pg_mesh_create_cylinder(const uint8_t uuid[16], double radius, double height, uint32_t segments, bool capEnds);
PGMeshRef pg_mesh_create_cone(const uint8_t uuid[16], double radiusBottom, double radiusTop, double height, uint32_t segments, bool capEnds);
PGMeshRef pg_mesh_create_torus(const uint8_t uuid[16], double majorRadius, double minorRadius, uint32_t majorSegments, uint32_t minorSegments);
PGMeshRef pg_mesh_create_circle(const uint8_t uuid[16], double radius, uint32_t segments, bool fan);
PGMeshRef pg_mesh_create_geo_sphere(const uint8_t uuid[16], double radius, uint32_t divisions);
PGMeshRef pg_mesh_create_sinusoid_grid(const uint8_t uuid[16], uint32_t quadsX, uint32_t quadsZ, double sizeX, double sizeZ, double amplitude, uint32_t seed);

// Build from raw indexed polygon soup (OBJ / GLB import).
// If allowReadOnlyFallback is true and topology fails manifold checks but triangles are readable,
// returns PG_ERR_NON_MANIFOLD while still populating *outMesh with a read-only preview mesh.
PGStatus pg_mesh_build_from_raw(
    const uint8_t uuid[16],
    const PGVec3d* positions,
    size_t vertexCount,
    const uint32_t* faceCornerCounts,
    size_t faceCount,
    const uint32_t* faceVertexIndices,
    size_t totalCornerCount,
    const PGVec2f* cornerUVs,          // nullable
    const PGVec3f* cornerNormals,      // nullable
    const uint32_t* faceMaterialSlots, // nullable
    bool allowReadOnlyFallback,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

// ============================================================================
// Selection Operations (GEO-02)
// ============================================================================

PGStatus pg_mesh_select_grow(PGMeshRef mesh, PGDomain domain, const uint64_t* inputIDs, size_t count, PGIDList* outIDs);
PGStatus pg_mesh_select_shrink(PGMeshRef mesh, PGDomain domain, const uint64_t* inputIDs, size_t count, PGIDList* outIDs);
// Non-manifold selects isolated vertices, non-disk fans and edges without
// exactly two opposite incident corners. Sharpness is a local angle in radians.
typedef enum PGTopologyQuery {
    PG_QUERY_NON_MANIFOLD,
    PG_QUERY_LOOSE,
    PG_QUERY_SHARP,
    PG_QUERY_SIDES_EQUAL,
    PG_QUERY_SIDES_NOT_EQUAL,
    PG_QUERY_SIDES_LESS,
    PG_QUERY_SIDES_GREATER
} PGTopologyQuery;
PGStatus pg_mesh_select_topology(PGMeshRef mesh, PGDomain domain, PGTopologyQuery query,
                                 double threshold, PGIDList* outIDs);
// Returns ordered path IDs, or the sorted topology corridor when fill is true.
// Free with pg_id_list_free. No selected elements are changed on failure.
PGStatus pg_mesh_shortest_path(PGMeshRef mesh, PGDomain domain, uint64_t start, uint64_t end,
                               bool topologyOnly, bool faceStep, bool fill, PGIDList* result);
PGStatus pg_mesh_select_connected(PGMeshRef mesh, PGDomain domain, const uint64_t* inputIDs, size_t count, PGIDList* outIDs);
PGStatus pg_mesh_select_loop(PGMeshRef mesh, uint64_t startEdgeID, PGIDList* outEdgeIDs);
PGStatus pg_mesh_select_ring(PGMeshRef mesh, uint64_t startEdgeID, PGIDList* outEdgeIDs);
PGStatus pg_mesh_select_by_material(PGMeshRef mesh, uint32_t materialSlot, PGIDList* outFaceIDs);
PGStatus pg_mesh_convert_selection(PGMeshRef mesh, PGDomain fromDomain, const uint64_t* inputIDs, size_t count, PGDomain toDomain, PGIDList* outIDs);

// ============================================================================
// Modeling & Topology Operations (GEO-02)
// ============================================================================

PGStatus pg_mesh_transform_vertices(
    PGMeshRef mesh,
    const uint64_t* vertexIDs,
    size_t vertexCount,
    PGMat4d transform,
    PGVec3d pivot,
    bool proportional,
    double proportionalRadius,
    PGFalloffMode falloff,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

PGStatus pg_mesh_apply_transform(
    PGMeshRef mesh,
    PGMat4d transform,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

// Duplicate selected boundary edges and move the connected copies together.
// Only the outer displaced edges are selected in the result.
PGStatus pg_mesh_extrude_boundary_edges(
    PGMeshRef mesh, const uint64_t* edgeIDs, size_t count, PGVec3d delta,
    PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics
);

// Extrude each selected face along its local normal. Returned selection
// contains stable cap IDs. Input face IDs must be distinct and present.
PGStatus pg_mesh_extrude_individual(
    PGMeshRef mesh, const uint64_t* faceIDs, size_t faceCount, double distance,
    PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics
);

PGStatus pg_mesh_extrude_region(
    PGMeshRef mesh,
    const uint64_t* faceIDs,
    size_t faceCount,
    double distance,
    PGVec3d customDirection,
    bool useCustomDirection,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

PGStatus pg_mesh_inset_faces(
    PGMeshRef mesh,
    const uint64_t* faceIDs,
    size_t faceCount,
    double thickness,
    double depth,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

// Inset every selected face on its own in one pass. Faces that touch get a
// border each, need not lie in one plane, and may be slightly bent.
PGStatus pg_mesh_inset_individual(
    PGMeshRef mesh, const uint64_t* faceIDs, size_t faceCount, double thickness, double depth,
    PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics
);

// The largest thickness that fits these faces, rounded down to three digits.
// 0 if they cannot be inset at any thickness.
double pg_mesh_widest_inset(PGMeshRef mesh, const uint64_t* faceIDs, size_t faceCount, bool eachFace);

PGStatus pg_mesh_loop_cut(
    PGMeshRef mesh,
    uint64_t startEdgeID,
    uint32_t cutCount,
    double slide,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

// Certify an immutable triangular cage for position-only deformation.
// False requests the general triangulation or normal reconstruction path.
bool pg_mesh_supports_triangle_deform(PGMeshRef mesh);

// Position-only edit retaining identity, topology and authored attributes.
PGStatus pg_mesh_replace_positions(
    PGMeshRef mesh, const PGVec3d* positions, size_t count,
    PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics
);

// The same edit for one frame of a moving mesh. Accepts exactly the positions
// that pg_mesh_replace_positions accepts, but stops at the first bad face and
// gives no diagnostics.
PGStatus pg_mesh_deform_positions(PGMeshRef mesh, const PGVec3d* positions, size_t count, PGMeshRef* outMesh);

// The same for a frame that goes straight into the subdivide modifier: quads that the pose folds stay quads, so the
// surface is subdivided in the same way in every frame. pg_mesh_has_folds tells whether there are any.
PGStatus pg_mesh_deform_positions_keeping_folds(PGMeshRef mesh, const PGVec3d* positions, size_t count, PGMeshRef* outMesh);

// The same edit for a deformer that also turned the authored split normals.
// One unit normal per corner. Corners without a split normal ignore theirs.
PGStatus pg_mesh_replace_positions_and_normals(
    PGMeshRef mesh, const PGVec3d* positions, size_t count, const PGVec3f* cornerNormals, size_t cornerCount,
    PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics
);

// cuts == 0 pokes faces at their centers. Positive cuts split shared edges
// on all incident faces and refine the selected interiors.
PGStatus pg_mesh_refine_faces(
    PGMeshRef mesh, const uint64_t* faceIDs, size_t count, uint32_t cuts,
    double offset, uint64_t maxTriangles, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics
);

// Connect two non-adjacent vertices, or cut a face between two points on
// separate edges. For edge inputs each fraction runs from edge.v0 to edge.v1.
// Interior edges must be face-disjoint. The new diagonals carry the edge flags.
PGStatus pg_mesh_rotate_edges(PGMeshRef mesh, const uint64_t* edgeIDs, size_t count,
    bool counterClockwise, PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics);

// The input order defines the path. Crossed edges split on both incident faces.
PGStatus pg_mesh_connect_path(PGMeshRef mesh, const uint64_t* vertexIDs, size_t count,
    PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics);

// Free cutting. A cut point is on a vertex, on an edge (fraction runs from
// edge.v0 to edge.v1) or inside a face (position in mesh space).
typedef struct PGCutPoint {
    PGDomain domain;
    uint64_t elementID;
    double fraction;
    PGVec3d position; // set on output for every domain
} PGCutPoint;

// A straight cut across one face, or along one existing edge when faceID is 0.
typedef struct PGCutSegment {
    PGCutPoint from, to;
    uint64_t faceID;
} PGCutSegment;

typedef struct PGCutSegmentList {
    PGCutSegment* items;
    size_t count;
} PGCutSegmentList;

void pg_cut_segment_list_free(PGCutSegmentList* list);

// Find every face that the straight line between two points crosses when seen
// from `eye`: a position in perspective, otherwise the direction of view. The
// cutting plane holds both points and the eye. Only visible parts are returned,
// ordered along the line, or with `through` the hidden ones as well.
PGStatus pg_mesh_trace_cut(PGMeshRef mesh, PGCutPoint from, PGCutPoint to, PGVec3d eye, bool perspective,
    bool through, PGCutSegmentList* outSegments, PGDiagnosticList* outDiagnostics);

// Cut all segments at once. They may cross, meet and form loops. Both sides of a
// split edge get the new vertex. A face stays a set of simple polygons: a cut
// that ends inside a face is joined to the nearest corner it can reach, and a
// loop inside a face is joined to the outline by two edges. selectedResult holds
// the edges along the cut, without those joining edges.
PGStatus pg_mesh_cut_segments(PGMeshRef mesh, const PGCutSegment* segments, size_t count,
    PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics);

PGStatus pg_mesh_cut_face(
    PGMeshRef mesh, PGDomain domain, uint64_t firstID, uint64_t secondID,
    double firstFraction, double secondFraction, PGMeshRef* outMesh,
    PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics
);

// Move an unbranched edge chain along its adjoining quad rails; -1 < factor < 1.
PGStatus pg_mesh_slide_edges(
    PGMeshRef mesh, const uint64_t* edgeIDs, size_t count, double factor,
    PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics
);

PGStatus pg_mesh_bevel_edges(
    PGMeshRef mesh,
    const uint64_t* edgeIDs,
    size_t edgeCount,
    double width,
    uint32_t segments,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

PGStatus pg_mesh_bridge_loops(
    PGMeshRef mesh,
    const uint64_t* loopAEdges,
    size_t countA,
    const uint64_t* loopBEdges,
    size_t countB,
    int32_t twist,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

// Insert up to 64 linearly interpolated rings between matched rims.
PGStatus pg_mesh_bridge_loops_with_cuts(
    PGMeshRef mesh, const uint64_t* loopAEdges, size_t countA, const uint64_t* loopBEdges, size_t countB,
    int32_t twist, uint32_t cuts, PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics);

// Fill one oriented, simple boundary using quads. Span 0 fits the rim.
// Signed offset rotates the anchor. Simple uses weighted linear interpolation.
PGStatus pg_mesh_grid_fill(PGMeshRef mesh, const uint64_t* ids, size_t count, uint32_t span,
                           int32_t offset, bool simple, PGMeshRef* outMesh, PGRemapTable* outRemap,
                           PGDiagnosticList* diagnostics);

PGStatus pg_mesh_fill_loop(
    PGMeshRef mesh,
    const uint64_t* edgeIDs,
    size_t edgeCount,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

PGStatus pg_mesh_merge_vertices(
    PGMeshRef mesh,
    const uint64_t* vertexIDs,
    size_t vertexCount,
    bool toActive,
    uint64_t activeVertexID,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

PGStatus pg_mesh_weld_by_distance(
    PGMeshRef mesh,
    const uint64_t* vertexIDs, // nullable = all vertices
    size_t vertexCount,
    double distance,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

PGStatus pg_mesh_split_edges(
    PGMeshRef mesh,
    const uint64_t* edgeIDs,
    size_t edgeCount,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

PGStatus pg_mesh_delete_elements(
    PGMeshRef mesh,
    PGDomain domain,
    const uint64_t* elementIDs,
    size_t count,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

// Remove only the supplied vertices. Refuse protected boundaries and ambiguous regions.
PGStatus pg_mesh_dissolve_vertices(
    PGMeshRef mesh,
    const uint64_t* vertexIDs,
    size_t vertexCount,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

PGStatus pg_mesh_dissolve_edges(
    PGMeshRef mesh,
    const uint64_t* edgeIDs,
    size_t edgeCount,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

// Angles are in radians. The shape limit is the maximum deviation from 90 degrees.
typedef struct PGFaceMergeOptions {
    double faceAngle;
    double shapeAngle;
    bool trianglesOnly;
    bool compareUVs;
    bool compareColors;
    bool compareSeams;
    bool compareSharp;
    bool compareMaterials;
    bool deselectJoined;
} PGFaceMergeOptions;

PGStatus pg_mesh_merge_faces(
    PGMeshRef mesh,
    const uint64_t* faceIDs,
    size_t faceCount,
    PGFaceMergeOptions options,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

PGStatus pg_mesh_separate_faces(
    PGMeshRef mesh,
    const uint64_t* faceIDs,
    size_t faceCount,
    const uint8_t newMeshUUID[16],
    PGMeshRef* outRemaining,
    PGMeshRef* outSeparated,
    PGDiagnosticList* outDiagnostics
);

PGStatus pg_mesh_join_meshes(
    PGMeshRef primary,
    PGMeshRef secondary,
    PGMat4d secondaryToPrimary,
    uint32_t materialSlotOffset,
    PGMeshRef* outJoined,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
);

PGStatus pg_mesh_flip_normals(
    PGMeshRef mesh,
    const uint64_t* faceIDs, // nullable = all
    size_t faceCount,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

PGStatus pg_mesh_recalculate_normals(
    PGMeshRef mesh,
    bool outward,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

// Bits 0 and 1 remain independent sharp and seam bits. The upper 30 bits
// carry a normalized crease and bevel weight. Set/clear PG_EDGE_CREASE replaces
// the whole crease and keeps the bevel weight.
float pg_edge_crease_weight(uint32_t flags);
float pg_edge_bevel_weight(uint32_t flags);
PGStatus pg_mesh_set_edge_bevel_weights(PGMeshRef mesh, const uint64_t* edgeIDs,
                                        const float* weights, size_t count, PGMeshRef* outMesh);
PGStatus pg_mesh_set_edge_creases(PGMeshRef mesh, const uint64_t* edgeIDs,
                                  const float* weights, size_t count, PGMeshRef* outMesh);

PGStatus pg_mesh_set_edge_flags(
    PGMeshRef mesh,
    const uint64_t* edgeIDs,
    size_t edgeCount,
    uint32_t setFlags,
    uint32_t clearFlags,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

PGStatus pg_mesh_set_face_attributes(
    PGMeshRef mesh,
    const uint64_t* faceIDs,
    size_t faceCount,
    bool updateSmooth,
    bool smoothValue,
    bool updateMaterialSlot,
    uint32_t materialSlot,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

// ============================================================================
// Modifiers (GEO-03)
// ============================================================================

PGPreflightResult pg_modifier_preflight_mirror(PGMeshRef mesh, PGAxis axis, bool weldCenter, uint64_t maxTriangles);
typedef enum PGNormalWeightMode {
    PG_NORMAL_FACE_AREA,
    PG_NORMAL_CORNER_ANGLE,
    PG_NORMAL_FACE_AREA_AND_ANGLE
} PGNormalWeightMode;

PGStatus pg_modifier_weighted_normal(
    PGMeshRef mesh, PGNormalWeightMode mode, double weight, double threshold, bool keepSharp,
    PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics
);

PGStatus pg_modifier_weld(
    PGMeshRef mesh, double distance, bool connectedOnly,
    PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics
);

PGStatus pg_modifier_mirror(
    PGMeshRef mesh,
    PGAxis axis,
    bool weldCenter,
    double weldTolerance,
    bool bisect,
    uint64_t maxTriangles,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

PGPreflightResult pg_modifier_preflight_array(PGMeshRef mesh, uint32_t count, uint64_t maxTriangles);
PGStatus pg_modifier_array(
    PGMeshRef mesh,
    uint32_t count,
    PGVec3d offset,
    PGVec3d rotationRadians,
    PGVec3d scale,
    uint64_t maxTriangles,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

// An array with a free transform for each copy. The first must be the identity,
// because copy 0 keeps the source records and their IDs.
PGStatus pg_modifier_array_placements(
    PGMeshRef mesh, const PGMat4d* placements, uint32_t count, uint64_t maxTriangles,
    PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics
);

PGPreflightResult pg_modifier_preflight_bevel(PGMeshRef mesh, uint32_t segments, PGBevelFilter filter, double angleRadians, uint64_t maxTriangles);
PGStatus pg_modifier_bevel(
    PGMeshRef mesh,
    double width,
    uint32_t segments,
    PGBevelFilter filter,
    double angleRadians,
    uint64_t maxTriangles,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

PGPreflightResult pg_modifier_preflight_solidify(PGMeshRef mesh, bool createRim, uint64_t maxTriangles);
PGStatus pg_modifier_solidify(
    PGMeshRef mesh,
    double thickness,
    double offset,
    bool createRim,
    uint64_t maxTriangles,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

PGPreflightResult pg_modifier_preflight_subdivide(PGMeshRef mesh, uint32_t levels, uint64_t maxTriangles);
// Whole subdivision uses validated transform split history. Use these paired
// entry points for partial influence or a stack prefix that needs explicit faces.
PGPreflightResult pg_modifier_preflight_subdivide_faces(PGMeshRef mesh, uint32_t levels, uint64_t maxTriangles);
PGStatus pg_modifier_subdivide_faces(
    PGMeshRef mesh, uint32_t levels, bool preserveBoundaries, bool pinBoundaryCorners, bool keepsFolds,
    uint64_t maxTriangles, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
PGStatus pg_modifier_subdivide_with_corners(
    PGMeshRef mesh, uint32_t levels, bool preserveBoundaries, bool pinBoundaryCorners,
    uint64_t maxTriangles, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
// The same, but small quads that fold over themselves stay quads instead of being split in two. The faces then depend
// on the mesh alone and never on the pose. pg_mesh_split_folds gives the version for everything that edits it.
PGStatus pg_modifier_subdivide_keeping_folds(
    PGMeshRef mesh, uint32_t levels, bool preserveBoundaries, bool pinBoundaryCorners,
    uint64_t maxTriangles, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);

PGStatus pg_modifier_subdivide(
    PGMeshRef mesh,
    uint32_t levels,
    bool preserveBoundaries,
    uint64_t maxTriangles,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

// ============================================================================
// UV Authoring (SURF-01)
// ============================================================================

PGStatus pg_uv_project_planar(PGMeshRef mesh, const uint64_t* faceIDs, size_t faceCount, PGAxis axis, double scale, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
PGStatus pg_uv_project_box(PGMeshRef mesh, const uint64_t* faceIDs, size_t faceCount, double scale, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
PGStatus pg_uv_project_cylindrical(PGMeshRef mesh, const uint64_t* faceIDs, size_t faceCount, PGAxis axis, double scale, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
PGStatus pg_uv_unwrap_lscm(PGMeshRef mesh, const uint64_t* faceIDs, size_t faceCount, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);

PGStatus pg_uv_get_islands(PGMeshRef mesh, PGUVIslandList* outIslands);
PGStatus pg_uv_set_pins(PGMeshRef mesh, const uint64_t* cornerIDs, size_t count, bool pinned, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
PGStatus pg_uv_transform_corners(PGMeshRef mesh, const uint64_t* cornerIDs, size_t count, PGVec2f translate, float rotationRadians, PGVec2f scale, PGVec2f pivot, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
PGStatus pg_uv_equalize_texel_density(PGMeshRef mesh, double targetTexelsPerMeter, uint32_t textureSize, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
PGStatus pg_uv_pack_islands(PGMeshRef mesh, uint32_t textureSize, uint32_t paddingPixels, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
PGStatus pg_uv_stitch_edges(PGMeshRef mesh, const uint64_t* edgeIDs, size_t count, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
PGStatus pg_uv_analyze(PGMeshRef mesh, PGUVAnalysis* outAnalysis);

typedef struct PGVec2d {
    double x, y;
} PGVec2d;

// Return false to cancel.
typedef bool (*PGUVContinue)(void* context);

typedef enum PGUVRotation {
    PG_UV_ROTATE_NONE = 0,
    PG_UV_ROTATE_QUARTER = 1,
    PG_UV_ROTATE_ANY = 2
} PGUVRotation;

typedef struct PGUVPackOptions {
    PGVec2d min, max;  // Area to fill.
    double gap;        // Distance between pieces and to the edge of the area, in UV units.
    double pixel;      // Used by pg_uv_pack_islands only.
    PGUVRotation rotation;
    bool keepScale;    // Place pieces at their present size, or fail.
    bool equalize;     // Give every piece the same UV area per surface area first.
    bool keepStacks;   // Pieces that lie exactly on top of each other stay together.
} PGUVPackOptions;

// Packs the pieces that own one of the faces, or all without faces. Pinned pieces and all others stay and are avoided.
PGStatus pg_uv_pack(PGMeshRef mesh, const uint64_t* faceIDs, size_t faceCount, const PGUVPackOptions* options,
                    PGUVContinue keepGoing, void* context, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);

// Replaces the active map. Pins, seams and the other maps stay. A corner that changes counts as mapped.
PGStatus pg_uv_set_coordinates(PGMeshRef mesh, const PGVec2f* uv, size_t count, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);

// An immutable description of the active map. A point is every corner that shares a mesh vertex, a piece and a place.
// It may be read from several threads. Arrays live as long as the layout.
typedef struct PGUVLayoutOpaque* PGUVLayoutRef;
typedef struct PGUVSolverOpaque* PGUVSolverRef;
typedef enum PGUVPointFlag {
    PG_UV_POINT_PINNED = 1 << 0,
    PG_UV_POINT_BORDER = 1 << 1
} PGUVPointFlag;

PGStatus pg_uv_layout_create(PGMeshRef mesh, PGUVLayoutRef* outLayout, PGDiagnosticList* outDiagnostics);
void pg_uv_layout_free(PGUVLayoutRef layout);
size_t pg_uv_layout_point_count(PGUVLayoutRef layout);
size_t pg_uv_layout_piece_count(PGUVLayoutRef layout);
const PGVec2f* pg_uv_layout_points(PGUVLayoutRef layout);
const uint8_t* pg_uv_layout_point_flags(PGUVLayoutRef layout);
const uint32_t* pg_uv_layout_corner_points(PGUVLayoutRef layout);
const uint32_t* pg_uv_layout_face_pieces(PGUVLayoutRef layout);
const uint32_t* pg_uv_layout_corner_twins(PGUVLayoutRef layout);  // UINT32_MAX on an open edge
const uint8_t* pg_uv_layout_corner_joined(PGUVLayoutRef layout);  // The edge that leaves the corner continues on its other side.

// Per face stretch for a set of points. Area is log2 of the detail compared with the average, so 0 is even.
// Angle is 0 for a shape kept exactly and 1 for a collapsed or folded one.
PGStatus pg_uv_layout_stretch(PGUVLayoutRef layout, const PGVec2f* points, bool angle, float* faceValues);

// Eases one round area. fixedPoints holds one byte per point and may be null. Changes points in place.
PGStatus pg_uv_layout_relax_brush(PGUVLayoutRef layout, PGVec2f* points, const uint8_t* fixedPoints, PGVec2f center, float radius, float strength);

// As-rigid-as-possible solver for the points marked in movable. All others are anchors.
PGStatus pg_uv_solver_create(PGUVLayoutRef layout, const PGVec2f* points, const uint8_t* movable, bool fitScale, PGUVSolverRef* outSolver, PGDiagnosticList* outDiagnostics);
void pg_uv_solver_free(PGUVSolverRef solver);
// Moves anchors. Free points of the same part follow at once, and the next step settles them.
PGStatus pg_uv_solver_move(PGUVSolverRef solver, const uint32_t* points, const PGVec2f* positions, size_t count);
PGStatus pg_uv_solver_step(PGUVSolverRef solver, uint32_t rounds, uint32_t innerRounds, PGUVContinue keepGoing, void* context, double* outMovement);
// Writes all points. With guard set, a triangle that faced the right way in the starting points never comes out folded.
void pg_uv_solver_read(PGUVSolverRef solver, bool guard, PGVec2f* points);

// Lays pieces with the same faces and proportions on the piece that owns targetFace. outCounts: stacked, different, pinned.
PGStatus pg_uv_stack_pieces(PGMeshRef mesh, uint64_t targetFace, const uint64_t* faceIDs, size_t faceCount, double tolerance,
                            PGUVContinue keepGoing, void* context, PGMeshRef* outMesh, size_t outCounts[3], PGDiagnosticList* outDiagnostics);

// ============================================================================
// Sculpt Engine (GEO-04)
// ============================================================================

// Sparse displacements use a local tangent frame on an immutable subdivision level.
typedef struct PGMultiresPatch {
    uint32_t vertex;
    PGVec3d delta;
    double maskDelta;
} PGMultiresPatch;

PGStatus pg_multires_capture(PGMeshRef rest, PGMeshRef deformed, PGMultiresPatch* patches,
                             size_t capacity, size_t* written);
PGStatus pg_multires_restore(PGMeshRef rest, const PGMultiresPatch* patches, size_t count,
                             PGMeshRef* result, PGDiagnosticList* diagnostics);
// One more level. It takes and gives levels with folded quads.
PGStatus pg_multires_subdivide(PGMeshRef mesh, uint64_t maxTriangles, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
// Strokes can fold the quads of a level over themselves. Ordinary validation refuses that, so give everything
// outside the sculpt the surface with those quads split in two. The points and all other faces stay.
bool pg_mesh_has_folds(PGMeshRef mesh);
PGStatus pg_mesh_split_folds(PGMeshRef mesh, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
PGStatus pg_multires_reproject(PGMeshRef rest, PGMeshRef deformed, PGMeshRef target, double tolerance,
                               PGMeshRef* result, PGDiagnosticList* diagnostics);
PGStatus pg_multires_session_begin(PGMeshRef mesh, const uint32_t* hiddenFaces, size_t hiddenCount,
                                   PGSculptSessionRef* session, PGDiagnosticList* diagnostics);

PGStatus pg_sculpt_session_begin(PGMeshRef mesh, PGSculptSessionRef* outSession, PGDiagnosticList* outDiagnostics);
PGStatus pg_sculpt_session_dab(
    PGSculptSessionRef session,
    PGSculptBrush brush,
    PGVec3d worldPos,
    PGVec3d prevWorldPos,
    PGVec3d surfaceNormal,
    double radius,
    double strength,
    double pressure,
    bool symmetryX,
    bool frontFaceOnly,
    PGVec3d viewDirection,
    bool invert,
    PGDiagnosticList* outDiagnostics
);
PGStatus pg_sculpt_session_stroke(
    PGSculptSessionRef session,
    PGSculptBrush brush,
    const PGVec3d* points,
    const PGVec3d* normals,
    const double* pressures,
    size_t sampleCount,
    double radius,
    double strength,
    bool symmetryX,
    bool frontFaceOnly,
    PGVec3d viewDirection,
    bool invert,
    PGDiagnosticList* outDiagnostics
);
PGMeshRef pg_sculpt_session_snapshot(PGSculptSessionRef session);
PGStatus pg_sculpt_session_finish(PGSculptSessionRef session, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
void pg_sculpt_session_cancel(PGSculptSessionRef session);

// Everything below is optional. A session without options behaves as before.
typedef struct PGSculptStampOpaque* PGSculptStampRef;

// One grayscale picture, 0 to 1, at most 2048 on a side. The pixels are copied.
PGStatus pg_sculpt_stamp_create(const float* pixels, uint32_t width, uint32_t height, PGSculptStampRef* outStamp);
void pg_sculpt_stamp_release(PGSculptStampRef stamp);

typedef enum PGSculptAutoMask {
    PG_AUTOMASK_FACE_SET = 1 << 0,     // the set under the start of the stroke
    PG_AUTOMASK_CONNECTED = 1 << 1,    // the connected part under the start
    PG_AUTOMASK_OPEN_BORDERS = 1 << 2,
    PG_AUTOMASK_CAVITIES = 1 << 3,
    PG_AUTOMASK_EDGES = 1 << 4
} PGSculptAutoMask;

typedef enum PGSculptStampMode {
    PG_STAMP_UPRIGHT = 0, // the same way up for every dab
    PG_STAMP_ALONG = 1,   // turned with the stroke
    PG_STAMP_ROLLED = 2   // printed along the stroke like a paint roller
} PGSculptStampMode;

typedef struct PGSculptOptions {
    uint32_t autoMask;
    double creaseAmount;  // 0 to 1, for cavities and edges
    double planeAngle;    // radians between the two planes of the multi-plane scrape
    double layerHeight;   // object units, 0 follows the brush size
    uint32_t faceSet;     // painted by the face set brush
    PGSculptStampRef stamp;
    PGSculptStampMode stampMode;
    double stampScale;    // size of the picture relative to the brush
    double stampAngle;    // radians
    double stampJitter;   // random turn, 0 none to 1 any angle
    PGVec3d stampUp;      // upward direction in object space
    bool stampWhole;      // keep the picture visible up to the rim
    uint32_t seed;
} PGSculptOptions;

PGStatus pg_sculpt_session_set_options(PGSculptSessionRef session, const PGSculptOptions* options);
// Radial symmetry draws one stroke in several passes. Each keeps its own state.
PGStatus pg_sculpt_session_set_pass(PGSculptSessionRef session, uint32_t pass);
// Take back every change of this session and start the stroke again.
PGStatus pg_sculpt_session_reset(PGSculptSessionRef session);

// What a stroke remembers from its start. Dynamic detail replaces the session
// for every dab and carries this over.
typedef struct PGSculptStrokeState {
    bool started, hasMirror, hasDirection;
    int32_t startSide; // sign of x at the start with symmetry, 0 on the plane
    uint32_t faceSet, mirrorFaceSet;
    uint64_t part, mirrorPart; // lowest vertex ID of the connected part
    double travelled;
    uint32_t dabs;
    PGVec3d direction;
} PGSculptStrokeState;
PGSculptStrokeState pg_sculpt_session_stroke_state(PGSculptSessionRef session);
PGStatus pg_sculpt_session_set_stroke_state(PGSculptSessionRef session, PGSculptStrokeState state);

// One value per face: PG_FACE_SET_BITS and PG_FACE_SCULPT_HIDDEN, nothing else.
PGStatus pg_mesh_set_face_sets(PGMeshRef mesh, const uint32_t* values, size_t count, PGMeshRef* outMesh);
bool pg_mesh_has_face_sets(PGMeshRef mesh);
// The surface without its hidden faces and the listed ones, for display only. Pieces that touch in one point are
// split there. `previous` may be null or an earlier result: when only points moved, it is updated instead of rebuilt.
PGStatus pg_mesh_visible_part(PGMeshRef mesh, const uint32_t* hiddenFaces, size_t hiddenCount, PGMeshRef previous,
                              PGMeshRef* outMesh);
// Add a ring of faces around one set, or give its outermost ring to the sets next to it.
PGStatus pg_mesh_face_set_resize(PGMeshRef mesh, uint32_t faceSet, bool grow, uint32_t steps, PGMeshRef* outMesh);
typedef enum PGFaceSetSource {
    PG_FACE_SETS_FROM_PARTS = 0,
    PG_FACE_SETS_FROM_UV = 1,     // UV pieces and marked seams
    PG_FACE_SETS_FROM_SHARP = 2,  // marked sharp edges and edges above the angle
    PG_FACE_SETS_FROM_MATERIALS = 3
} PGFaceSetSource;
// Writes region numbers from 1 for each face, in face order.
PGStatus pg_mesh_face_regions(PGMeshRef mesh, PGFaceSetSource source, double angle,
                              uint32_t* outRegions, size_t count, uint32_t* outRegionCount);

typedef enum PGMaskEdit {
    PG_MASK_GROW = 0, PG_MASK_SHRINK = 1, PG_MASK_BLUR = 2, PG_MASK_SHARPEN = 3,
    PG_MASK_CAVITIES = 4, // protect hollows
    PG_MASK_EDGES = 5     // protect ridges
} PGMaskEdit;
PGStatus pg_mesh_mask_edit(PGMeshRef mesh, PGMaskEdit edit, uint32_t steps, PGMeshRef* outMesh);

// An outline drawn on the screen. `toClip` takes object space to clip space, and
// the outline is in normalized device coordinates. `eye` is the viewer in object
// space: a point with w 1, or the direction toward the viewer with w 0.
typedef struct PGScreenOutline {
    PGMat4d toClip;
    double eye[4];
    const double* xy; // pairs
    size_t count;
    bool symmetryX;
} PGScreenOutline;
PGStatus pg_mesh_mask_outline(PGMeshRef mesh, PGScreenOutline outline, bool frontOnly, bool erase,
                              PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
// Turn the masked faces into a closed shell. A positive thickness grows outward.
PGStatus pg_mesh_mask_extract(PGMeshRef mesh, double threshold, double thickness, const uint8_t uuid[16],
                              PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
// Cut the outline out of a closed triangle mesh, or fill it from front to back.
// The result is closed. Anything else is refused and leaves no output.
// `keepGoing` may be null. It is asked often on the calling thread. False ends the work with PG_ERR_CANCELLED.
PGStatus pg_mesh_trim_outline(PGMeshRef mesh, PGScreenOutline outline, bool fill, uint32_t faceSet,
                              bool (*keepGoing)(void), PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);

PGStatus pg_mesh_mask_invert(PGMeshRef mesh, PGMeshRef* outMesh);
PGStatus pg_mesh_mask_clear(PGMeshRef mesh, PGMeshRef* outMesh);

// ============================================================================
// Binary Codec (.mpmesh) (DOC-01 / DOC-02)
// ============================================================================

/// Whether encoding this mesh requires the MPMS quad-split history section.
bool pg_mesh_has_quad_splits(PGMeshRef mesh);
PGStatus pg_mesh_encode_mpmesh(PGMeshRef mesh, PGByteBuffer* outBuffer, PGDiagnosticList* outDiagnostics);
PGStatus pg_mesh_decode_mpmesh(
    const uint8_t* data,
    size_t size,
    bool allowReadOnlyFallback,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

// ============================================================================
// V1.3 Advanced Modeling, Curves, Remeshing, Decimation & High-to-Low Baking
// ============================================================================

typedef enum PGBooleanOp {
    PG_BOOL_UNION = 0,
    PG_BOOL_DIFFERENCE = 1,
    PG_BOOL_INTERSECTION = 2
} PGBooleanOp;

typedef enum PGBakeMapType {
    PG_BAKE_TANGENT_NORMAL = 0,
    PG_BAKE_AMBIENT_OCCLUSION = 1,
    PG_BAKE_CURVATURE = 2,
    PG_BAKE_HEIGHT = 3
} PGBakeMapType;

// Exact triangle-splitting CSG Boolean (Union / Difference / Intersection) on closed meshes.
// bToATransform maps mesh B into mesh A's local coordinate frame.
PGStatus pg_mesh_boolean(
    PGMeshRef meshA,
    PGMeshRef meshB,
    PGMat4d bToATransform,
    PGBooleanOp op,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

// Plane Bisect / Knife cut along plane (dot(p - planeOrigin, planeNormal) == 0).
PGStatus pg_mesh_bisect(
    PGMeshRef mesh,
    PGVec3d planeOrigin,
    PGVec3d planeNormal,
    bool clearInner,
    bool clearOuter,
    bool fillCap,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

// Sweep a 2D closed profile along a 3D polyline / Bezier curve (handles, pipes, moldings).
PGMeshRef pg_mesh_create_curve_sweep(
    const uint8_t uuid[16],
    const PGVec3d* pathPoints,
    size_t pathCount,
    bool closedPath,
    const PGVec2f* profilePoints, // nullable -> circular profile of radius
    size_t profileCount,
    double defaultRadius,
    uint32_t defaultProfileSegments,
    bool capEnds
);

// Rotational Lathe around +Y axis from 2D (radius >= 0, height Y) profile points.
PGMeshRef pg_mesh_create_lathe(
    const uint8_t uuid[16],
    const PGVec2f* profileRY,
    size_t profileCount,
    uint32_t radialSegments,
    double sweepRadians, // 2*PI for full closed lathe
    bool capEnds
);

// Extrude a 2D polygon outline (e.g. CoreText 3D text glyph contours) along Z with optional bevel.
PGStatus pg_mesh_extrude_2d_polygons(
    const uint8_t uuid[16],
    const PGVec2f* points,
    size_t totalPoints,
    const uint32_t* polygonCounts,
    size_t polygonCount,
    double depth,
    double bevelSize,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

// The closed surface around the share `keep`, between 0 and 1, of what fills a box of nx x ny x nz values, centred on the origin.
// `detail` is the number of cells along its longest side, from 8 to 256, and `smoothing` softens the values first, up to 20 times.
PGStatus pg_volume_surface(const float* values, int32_t nx, int32_t ny, int32_t nz, PGVec3d size, double keep, uint32_t detail,
                           uint32_t smoothing, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);

// How full of a shape each of nx x ny x nz cells is, from 0 to 1. Points are in cells from the corner of the grid. `softness` says how often
// the result is softened, up to 512 times: n times blurs it by about the root of n / 2 cells.
PGStatus pg_volume_fill(const PGVec3d* points, size_t pointCount, const int32_t* triangles, size_t triangleCount,
                        int32_t nx, int32_t ny, int32_t nz, uint32_t softness, float* values);

// SDF Voxel Remesh (Surface Nets / Dual-Grid SDF remesher producing clean watertight manifold quads/tris).
PGStatus pg_mesh_voxel_remesh(
    PGMeshRef mesh,
    double voxelSize,
    uint32_t maxResolution, // safety cap e.g. 160
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

// Field-aligned quad remesh. The result follows curvature and feature lines, has
// the topology of the input, and is always an editable manifold mesh. Inputs may
// be open, disconnected, inconsistently wound or non-manifold: edges with more
// than two faces are cut into separate borders.
typedef enum PGQuadMode {
    PG_QUAD_PURE = 0,    // quads only
    PG_QUAD_DOMINANT = 1 // fewer irregular vertices, some triangles remain
} PGQuadMode;
typedef struct PGQuadRemeshOptions {
    uint32_t targetFaces;
    PGQuadMode mode;
    uint32_t symmetryAxes;     // bits 0-2 for local X, Y, Z. The positive side is mirrored.
    double sharpAngle;         // radians. Steeper folds become edge lines. 0 turns this off.
    bool keepMarkedEdges;      // authored sharp and crease edges become edge lines
    bool keepMaterialBorders;
    bool transferUVs;          // resample every UV map and keep seams. Off leaves UVs unmapped.
    double curvatureAlignment; // 0 smoothest flow, 1 strongest pull to principal directions
    uint32_t triangleLimit;    // working triangle budget, 0 for the default
} PGQuadRemeshOptions;
typedef struct PGQuadRemeshReport {
    size_t quadCount, triangleCount;
    size_t irregularVertexCount; // interior vertices without exactly four edges
    size_t featureEdgeCount;     // edges on creases, attribute borders and open boundaries
    size_t cutEdgeCount;         // non-manifold source edges that were cut
    size_t workingTriangles;
    double edgeLength;           // intended edge length
} PGQuadRemeshReport;
// Called on the calling thread with a nondecreasing fraction. Return false to cancel.
typedef bool (*PGQuadRemeshProgress)(void* context, double fraction);
PGStatus pg_mesh_quad_remesh(PGMeshRef mesh, const PGQuadRemeshOptions* options,
                             PGQuadRemeshProgress progress, void* context,
                             PGMeshRef* outMesh, PGQuadRemeshReport* outReport,
                             PGDiagnosticList* outDiagnostics);
// Optional artist controls. A mask strength of 1 requests up to four times
// the face density. Flow follows a local-space polyline of 2 to 1025 points.
PGStatus pg_mesh_quad_remesh_guided(PGMeshRef mesh, const PGQuadRemeshOptions* options,
                                    double maskStrength, const PGVec3d* guide, size_t guideCount,
                                    PGQuadRemeshProgress progress, void* context,
                                    PGMeshRef* outMesh, PGQuadRemeshReport* outReport,
                                    PGDiagnosticList* outDiagnostics);

// Add loose points and faces, keeping all existing elements and attributes. New
// point i receives the ID pg_mesh_get_next_element_id(mesh) + i, so faces can use
// it. Faces adopt the material and shading of a neighbor. Their UVs are unmapped.
PGStatus pg_mesh_add_polygons(PGMeshRef mesh, const PGVec3d* points, size_t pointCount,
                              const uint32_t* faceSizes, const uint64_t* vertexIDs, size_t faceCount,
                              PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);

// Garland-Heckbert Quadric Error Metrics (QEM) topology-preserving mesh decimation.
PGStatus pg_mesh_decimate_qem(
    PGMeshRef mesh,
    double targetRatio, // in (0.01, 1.0)
    bool preserveBoundaries,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

// High-to-Low Texture Baking (Tangent-Space Normal, Cosine-Hemisphere AO, Curvature, Height).
// Writes RGBA8 pixels (width * height * 4 bytes) into outRGBA8 (freed via pg_byte_buffer_free).
PGStatus pg_bake_high_to_low(
    PGMeshRef lowPolyMesh,
    PGMeshRef highPolyMesh,
    PGMat4d highToLowTransform,
    PGBakeMapType mapType,
    uint32_t width,
    uint32_t height,
    double cageDistance,
    uint32_t aoSampleCount,
    uint32_t marginPixels,
    PGByteBuffer* outRGBA8,
    PGDiagnosticList* outDiagnostics
);

// Tile 1001 is the origin. A custom cage must share low mesh corner topology
// and vertex IDs, with positions in the same object space.
typedef struct PGBakeCoverage {
    uint32_t coveredPixels;
    uint32_t missedPixels;
    uint32_t fallbackPixels;
    uint32_t overlappingPixels;
    uint32_t marginPixels;
    uint32_t degenerateTriangles;
} PGBakeCoverage;

PGStatus pg_bake_udim(
    PGMeshRef lowPolyMesh,
    PGMeshRef highPolyMesh,
    PGMat4d highToLowTransform,
    PGBakeMapType mapType,
    uint32_t width,
    uint32_t height,
    double cageDistance,
    uint32_t aoSampleCount,
    uint32_t marginPixels,
    uint32_t tile,
    PGMeshRef cage,
    bool closestFallback,
    PGBakeCoverage* coverage,
    PGByteBuffer* outRGBA8,
    PGDiagnosticList* outDiagnostics
);

// Wear and dirt masks from a mesh's own shape, one band of rows at a time so that a caller can
// report progress and stop. Lengths are in object space. Equal input gives equal output.
typedef struct PGWearSettings {
    double edgeWidth;    // Distance from a convex edge at which wear ends. Zero skips the mask.
    double edgeBreakup;  // 0 is an even band, 1 leaves scattered chips.
    double dirtWidth;    // Reach of dirt from an enclosing surface. Zero skips the mask.
    double dirtBreakup;
    uint32_t seed;
    uint32_t dirtSamples; // 4...256 rays per texel.
    // Age and weather, 0...1 each. Zero skips the mask.
    double dust;         // Settles where it can fall from above.
    double drips;        // Runs down from ledges and round tops.
    double prints;       // Finger marks.
    double wetness;      // Puddles first, then everything that rain reaches.
    PGVec3d up;          // Direction of the sky, in object space.
    double size;         // Longest side of the object.
    double fingertip;    // Width of a finger mark.
} PGWearSettings;

typedef struct PGWearTexel {
    PGVec3f position;
    PGVec3f normal;
    uint32_t corner[3]; // Mesh corner indices, or UINT32_MAX where the texel is empty.
    float weight[3];
    float edge;         // 0...1
    float dirt;         // 0...1
    float dust;
    float drips;
    float prints;
    float wetness;
} PGWearTexel;

typedef struct PGWearLayout {
    uint32_t triangles;
    uint32_t collapsedTriangles; // Real area but no area in the map.
    uint32_t outsideTriangles;   // Reach outside the 0...1 square.
    double surfaceArea;
    double collapsedArea;
    double outsideArea;
    double mapArea;              // Sum of triangle areas in the map.
} PGWearLayout;

typedef struct PGWearSessionOpaque* PGWearSessionRef;

// The mesh may be released after this call. Masks use the render UV map.
PGStatus pg_wear_begin(PGMeshRef mesh, const PGWearSettings* settings, PGWearSessionRef* outSession);
void pg_wear_end(PGWearSessionRef session);
// Only triangles with this material slot. UINT32_MAX accepts every slot.
PGStatus pg_wear_layout(PGWearSessionRef session, uint32_t slot, PGWearLayout* outLayout);
// Writes width * rowCount texels. `overlappingPixels` counts interiors that more than one triangle covers.
// With `masks` false only the geometry is filled in.
PGStatus pg_wear_rows(PGWearSessionRef session, uint32_t slot, uint32_t width, uint32_t height,
                      uint32_t firstRow, uint32_t rowCount, bool masks, PGWearTexel* outTexels, PGBakeCoverage* coverage);
// Identifies positions, render UVs and material slots of every triangle. Ignores selection, seams and masks.
PGStatus pg_wear_fingerprint(PGMeshRef mesh, uint64_t outHash[2]);
// Extend covered RGBA8 texels by `steps` rings, 64 at most. `covered` holds one byte per texel and is updated.
void pg_dilate_islands(uint8_t* rgba8, uint8_t* covered, uint32_t width, uint32_t height, uint32_t steps);

// MARK: - Surface painting

// Finds the texels of a UV map that lie near a place on the surface, so that a brush measures distance on the
// object and never in the map. Work is split into square blocks of texels. Positions are in world space.
#define PG_PAINT_BLOCK 128
#define PG_PAINT_BLOCK_TEXELS 16384

typedef struct PGPaintSessionOpaque* PGPaintSessionRef;
typedef struct PGPaintPatchOpaque* PGPaintPatchRef;

typedef struct PGPaintSetup {
    PGMat4d transform;  // Object to world.
    uint32_t width;     // Texels in one tile.
    uint32_t height;
    uint32_t margin;    // Texels painted past the border of a UV piece, 0...7.
    bool tiled;         // UDIM tiles. Otherwise only the 0...1 square counts.
} PGPaintSetup;

typedef struct PGPaintHit {
    bool hit;
    double distance;
    PGVec3d point;
    PGVec3d normal;     // Faces the ray.
    uint64_t faceID;
    uint32_t slot;
    uint32_t triangle;
    uint32_t tile;      // UDIM number, or 0 when the place has no texel.
    uint32_t x;
    uint32_t y;
    double texelSize;   // World length of one texel here. Zero where the map is collapsed.
} PGPaintHit;

typedef struct PGPaintBlock {
    uint32_t tile;
    uint16_t x;
    uint16_t y;
} PGPaintBlock;

typedef struct PGPaintTexel {
    float x, y, z;      // Relative to the origin of the patch.
    float facing;       // Cosine to the normal of the patch, or -2 where the texel is not part of it.
} PGPaintTexel;

// The mesh may be released after this call. Uses the render UV map.
PGStatus pg_paint_begin(PGMeshRef mesh, const PGPaintSetup* setup, PGPaintSessionRef* outSession);
void pg_paint_end(PGPaintSessionRef session);
// Claims texels for the nearest UV piece. Rows are block rows. Every row of a tile has to be prepared once before
// patches of that slot are read. Different rows may be prepared at the same time.
PGStatus pg_paint_tiles(PGPaintSessionRef session, uint32_t slot, uint32_t* outTiles, size_t capacity, size_t* outCount);
PGStatus pg_paint_prepare(PGPaintSessionRef session, uint32_t slot, uint32_t tile, uint32_t blockRow);
PGPaintHit pg_paint_raycast(PGPaintSessionRef session, PGVec3d origin, PGVec3d direction);
// Surface within `radius` of a point that does not face away from `normal`.
PGStatus pg_paint_near(PGPaintSessionRef session, uint32_t slot, PGVec3d center, PGVec3d normal, double radius, PGPaintPatchRef* outPatch);
// Whole faces. NULL takes the whole slot.
PGStatus pg_paint_faces(PGPaintSessionRef session, uint32_t slot, const uint64_t* faceIDs, size_t count, PGPaintPatchRef* outPatch);
// The UV piece that holds a triangle.
PGStatus pg_paint_island(PGPaintSessionRef session, uint32_t triangle, PGPaintPatchRef* outPatch);
void pg_paint_patch_release(PGPaintPatchRef patch);
size_t pg_paint_patch_blocks(PGPaintPatchRef patch, const PGPaintBlock** outBlocks, PGVec3d* outOrigin);
// Fills PG_PAINT_BLOCK_TEXELS entries and returns how many are part of the patch. Safe from several threads.
size_t pg_paint_patch_read(PGPaintPatchRef patch, size_t block, PGPaintTexel* outTexels);
// `marks` holds one byte per texel of each tile in order, 1 where the color is similar. Connected texels become 2.
// Follows the surface across the borders of UV pieces.
PGStatus pg_paint_flood(PGPaintSessionRef session, uint32_t slot, const uint32_t* tiles, size_t tileCount,
                        uint32_t tile, uint32_t x, uint32_t y, uint8_t* marks);

typedef struct PGPaintPicture {
    const uint8_t* pixels; // RGBA8, straight alpha.
    uint32_t width;
    uint32_t height;
} PGPaintPicture;

typedef struct PGPaintDab {
    float center[3];    // Relative to the origin of the patch.
    float across[3];    // Unit vectors in the plane of the brush, already turned.
    float down[3];
    float radius;
    float hardness;     // 0...1
    float flow;         // 0...1
    bool buildUp;       // Passing twice adds up. Otherwise the strongest dab counts.
    PGPaintPicture tip; // Alpha times brightness shapes the brush. NULL is round.
} PGPaintDab;

typedef enum PGPaintPlane {
    PG_PAINT_COLOR = 0,  // sRGB color, coverage
    PG_PAINT_FINISH = 1, // Roughness, its coverage, metalness, its coverage
    PG_PAINT_HEIGHT = 2, // 16-bit height, low byte first, coverage
    PG_PAINT_MASK = 3    // Value in the first byte
} PGPaintPlane;

// Adds one dab to a block of stroke coverage. `added` receives the share of the new coverage that this dab brought.
bool pg_paint_stamp(const PGPaintTexel* texels, const PGPaintDab* dab, float* coverage, float* added);
// Half-open bounds of the changed texels in this block, for an incremental preview.
typedef struct { uint32_t x0, y0, x1, y1; } PGPaintBounds;
bool pg_paint_stamp_bounds(const PGPaintTexel* texels, const PGPaintDab* dab, float* coverage, float* added, PGPaintBounds* bounds);
// Mixes a picture into per-texel paint, four floats each. `projection` holds three rows of four that give u*w, v*w and w.
// NULL lays the picture over the brush. Color planes convert to linear light. Alpha scales the paint.
void pg_paint_tint(const PGPaintTexel* texels, const PGPaintDab* dab, const float* projection, PGPaintPicture picture,
                   PGPaintPlane plane, const float* added, float* paint);
// Lays a stroke over layer pixels. `paint` is per texel, or `value` is used for all. With `fade`, `paint` belongs to
// the color plane and only its alpha scales `value`. Values are premultiplied by their coverage.
void pg_paint_apply(const uint8_t* before, uint8_t* after, PGPaintPlane plane, const float* coverage, const float* paint,
                    const float value[4], const bool channels[2], float strength, bool erase, bool fade);
// Only update these bounds. Pixels outside must already contain the previous result.
void pg_paint_apply_bounds(const uint8_t* before, uint8_t* after, PGPaintPlane plane, const float* coverage, const float* paint,
                           const float value[4], const bool channels[2], float strength, bool erase, bool fade, PGPaintBounds bounds);
// Coverage and paint of a gradient drawn on screen from `line[0,1]` to `line[2,3]`. `projection` as in pg_paint_tint.
void pg_paint_gradient(const PGPaintTexel* texels, const float projection[12], const float line[4], bool radial,
                       const float from[4], const float to[4], float* coverage, float* paint);
// Sets marks to 1 where a pixel is close to `color`. `tolerance` is the largest difference of one channel, 0...255.
void pg_paint_similar(const uint8_t* pixels, const uint8_t color[4], uint32_t tolerance, uint8_t* marks, size_t count);

// A square picture of the surface below the brush, for smear, blur and clone. Cells hold four premultiplied values and a weight.
void pg_paint_gather(const PGPaintTexel* texels, const PGPaintDab* dab, float reach, const uint8_t* pixels, PGPaintPlane plane,
                     float* cells, uint32_t size);
void pg_paint_complete(float* cells, uint32_t size, float blur);
// Pulls layer pixels toward the picture, shifted by `offset` in brush radii.
bool pg_paint_pull(const PGPaintTexel* texels, const PGPaintDab* dab, float reach, const float* cells, uint32_t size,
                   const float offset[2], PGPaintPlane plane, const bool channels[2], uint8_t* pixels);
// Mixes the picture into per-texel paint, like pg_paint_tint.
void pg_paint_tint_cells(const PGPaintTexel* texels, const PGPaintDab* dab, float reach, const float* cells, uint32_t size,
                         const float* added, float* paint);

typedef enum PGPaintBlend {
    PG_PAINT_NORMAL = 0, PG_PAINT_MULTIPLY, PG_PAINT_SCREEN, PG_PAINT_OVERLAY, PG_PAINT_ADD, PG_PAINT_SUBTRACT, PG_PAINT_HUE
} PGPaintBlend;

// Layer compositing over `count` texels. Color works in linear light with 4 floats, finish with roughness and metalness,
// height with 1 float where 0.5 is level. `mask` is a mask plane or NULL.
void pg_paint_read_color(const uint8_t* pixels, const float factor[3], float* out, size_t count);
void pg_paint_blend(float* below, const uint8_t* layer, const uint8_t* mask, PGPaintPlane plane, PGPaintBlend blend,
                    float opacity, size_t count);
void pg_paint_write_color(const float* color, uint8_t* out, size_t count);
// Green is roughness and blue is metalness. Red and alpha come from `pixels`, or are white.
void pg_paint_read_finish(const uint8_t* pixels, const float factor[2], float* out, size_t count);
void pg_paint_write_finish(const float* finish, const uint8_t* pixels, uint8_t* out, size_t count);
// Bends a tangent-space normal map by the slope of a height field that has one more texel on every side.
void pg_paint_write_normal(const float* height, const uint8_t* pixels, float scale, const float slope[2], uint8_t* out,
                           uint32_t width, uint32_t rows);
// Joins one layer onto the one below it, both as layer pixels.
void pg_paint_merge(const uint8_t* lower, float lowerOpacity, const uint8_t* lowerMask, const uint8_t* upper, float upperOpacity,
                    const uint8_t* upperMask, PGPaintPlane plane, PGPaintBlend blend, uint8_t* out, size_t count);

// V1.9 One-Click Mesh Auto-Repair (weld coincident vertices, remove degenerate/duplicate faces,
// cap open boundary holes up to maxHoleEdges, and orient consistent outward normals).
typedef struct PGMeshRepairReport {
    uint32_t weldedVertices;
    uint32_t removedDegenerateFaces;
    uint32_t removedDuplicateFaces;
    uint32_t filledHoles;
    uint32_t flippedFaces;
    uint32_t openBoundaryEdgesAfter;
    bool isManifoldAfter;
    bool isWatertightAfter;
} PGMeshRepairReport;

PGStatus pg_mesh_auto_repair(
    PGMeshRef mesh,
    double weldTolerance,
    bool fillHoles,
    uint32_t maxHoleEdges,
    bool recalculateNormals,
    PGMeshRef* outMesh,
    PGMeshRepairReport* outReport,
    PGDiagnosticList* outDiagnostics
);

typedef struct PGShatterBond {
    uint32_t a, b; // Indices of two pieces.
    double area;   // Of the face their pieces share, in the mesh's units.
} PGShatterBond;

typedef struct PGShatterBondList {
    PGShatterBond* items;
    size_t count;
} PGShatterBondList;

typedef struct PGShatterPieceList {
    PGMeshRef* items;
    size_t count;
} PGShatterPieceList;

// Cuts a closed mesh of up to 200,000 triangles into the Voronoi cells of 2 to 500 seeds. Broken faces get `insideSlot`.
// A cell that misses the mesh gives no piece, and one that cuts off several loose parts gives several, up to 500 in all.
// The pieces carry the UUID of the mesh. Retain those that outlive the list, and free it with pg_shatter_pieces_free.
// `keepGoing` may be null. It is asked often on the calling thread. False ends the work with PG_ERR_CANCELLED.
// On an error there are no pieces and no bonds. Free the bonds with pg_shatter_bonds_free.
PGStatus pg_mesh_shatter(PGMeshRef mesh, const PGVec3d* seeds, size_t count, uint32_t insideSlot, bool (*keepGoing)(void* context),
                         void* context, PGShatterPieceList* outPieces, PGShatterBondList* outBonds, PGDiagnosticList* outDiagnostics);
void pg_shatter_pieces_free(PGShatterPieceList* pieces);
void pg_shatter_bonds_free(PGShatterBondList* bonds);

// Bounded Zstandard decoder. Sizing returns zero for unreadable, unknown,
// empty or excessive expansions. Decode requires exactly that many bytes.
size_t pg_zstd_decoded_size(const uint8_t* input, size_t length);
bool pg_decode_zstd(uint8_t* output, size_t capacity, const uint8_t* input, size_t length);

// Bounded EXT/KHR_meshopt_compression decode. Modes: attributes, triangles,
// indices. Filters: none, octahedral, quaternion, exponential, color.
bool pg_decode_meshopt(uint8_t* output, size_t capacity, const uint8_t* input, size_t length,
                       size_t count, size_t stride, uint32_t mode, uint32_t filter);

// Writes the same characters as printf("%.{precision}g") in the C locale, without
// a terminator. Returns the length, or zero when the text does not fit.
size_t pg_format_general(double value, int precision, char* output, size_t capacity);

// Surfaces drawn from arithmetic alone, seamless over their own square. Equal input gives equal output.
typedef struct PGSynthInfo {
    const char* name;    // Stable name such as "oak-natural". Static storage.
    double size;         // Meters across the square on the real surface.
    uint32_t placement;  // How it goes on without a visible repeat: 0 tile, 1 blend, 2 lanes, 3 courses.
    uint32_t count;      // Boards across, or courses up.
    uint32_t along;      // Pieces in one course.
} PGSynthInfo;

uint32_t pg_synth_count(void);
PGStatus pg_synth_info(uint32_t index, PGSynthInfo* out);
// Three square RGBA8 images: sRGB color; openness, roughness and metal; and a normal map with green down.
PGStatus pg_synth_make(uint32_t index, uint32_t size, uint8_t* color, uint8_t* packed, uint8_t* normal);

typedef struct PGSynthBall {
    const uint8_t* color;    // The three pictures of pg_synth_make.
    const uint8_t* packed;
    const uint8_t* normal;
    uint32_t size;
    float meters;
    float tint[3];           // Multiplies the color picture.
    float metal;             // Multiplies the metal picture.
    float sheen[3];
    float coat;
    float clear;             // 1 for glass and water.
} PGSynthBall;

// Draws the pictures on a ball, for a library picture. RGBA8, size x size.
PGStatus pg_synth_ball(const PGSynthBall* surface, uint32_t size, uint8_t* out);

// Writes RGBA8 pixels as a JPEG file with every channel at full sharpness. Quality goes from 1 to 100.
// Free the result with pg_byte_buffer_free.
PGStatus pg_jpeg_write(const uint8_t* rgba, uint32_t width, uint32_t height, float quality, PGByteBuffer* out);

// ============================================================================
// Edit tools that return everything in one result
// ============================================================================

// A vertex of the result and the share it takes from a vertex of the source, for
// data that is kept by vertex outside the mesh, such as skin weights and shape
// keys. A surviving vertex is listed only where vertices were merged into it.
typedef struct PGVertexSource {
    uint64_t vertexID;
    uint64_t sourceID;
    double weight;
} PGVertexSource;

typedef struct PGVertexSourceList {
    PGVertexSource* items;
    size_t count;
} PGVertexSourceList;

typedef struct PGToolResult {
    PGMeshRef mesh; // null when refused, then the first diagnostic says why
    PGRemapTable remap;
    PGVertexSourceList sources;
    PGDiagnosticList diagnostics;
} PGToolResult;

// Frees the lists. The mesh belongs to the caller.
void pg_tool_result_free(PGToolResult* result);

typedef enum PGBevelCorner {
    PG_BEVEL_CORNER_SMOOTH = 0, // a rounded patch that continues the profile
    PG_BEVEL_CORNER_FLAT = 1,   // each strip ends flat and one face closes the corner
    PG_BEVEL_CORNER_POINT = 2   // the patch rises to the original vertex
} PGBevelCorner;

typedef struct PGBevelOptions {
    double width;
    uint32_t segments; // 1...32
    double profile;    // 0 hollow, 0.25 straight, 0.5 round, 1 square
    PGBevelCorner corner;
} PGBevelOptions;

// Bevel edges, or with PG_DOMAIN_VERTEX cut the vertices themselves. Textures
// stay in place, unlike pg_mesh_bevel_edges, whose results are kept as recorded.
PGStatus pg_mesh_bevel(PGMeshRef mesh, PGDomain domain, const uint64_t* ids, size_t count, PGBevelOptions options, PGToolResult* out);

// The bevel modifier with the choices of pg_mesh_bevel. With PG_DOMAIN_VERTEX the
// filter still names edges, and the corners where those edges meet or turn are cut.
PGPreflightResult pg_modifier_preflight_bevel_shaped(PGMeshRef mesh, PGDomain domain, uint32_t segments, PGBevelFilter filter, double angleRadians, uint64_t maxTriangles);
PGStatus pg_modifier_bevel_shaped(PGMeshRef mesh, PGDomain domain, PGBevelOptions options, PGBevelFilter filter, double angleRadians,
                                  uint64_t maxTriangles, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);

// Tear the surface open along selected edges, or at a vertex along the edges that
// run straightest through it (`choice` takes the next best pair). The sign of the
// distance picks the side that moves. `fill` closes the gap with faces.
PGStatus pg_mesh_rip(PGMeshRef mesh, PGDomain domain, const uint64_t* ids, size_t count, double distance, uint32_t choice, bool fill, PGToolResult* out);

// Shrink every connected group of selected edges or faces to its middle.
PGStatus pg_mesh_collapse(PGMeshRef mesh, PGDomain domain, const uint64_t* ids, size_t count, PGToolResult* out);

// Join faces and straight edge chains that bend less than the angle. With
// `keepBorders`, materials, seams, sharp or creased edges and UV borders stay.
PGStatus pg_mesh_limited_dissolve(PGMeshRef mesh, const uint64_t* faceIDs, size_t count, double angleRadians, bool keepBorders, PGToolResult* out);

// Undo even subdivision, `levels` times.
PGStatus pg_mesh_unsubdivide(PGMeshRef mesh, const uint64_t* faceIDs, size_t count, uint32_t levels, PGToolResult* out);

// Add an edge loop at `width` on both sides of the selected edges.
PGStatus pg_mesh_offset_edge_loops(PGMeshRef mesh, const uint64_t* edgeIDs, size_t count, double width, PGToolResult* out);

// Turn the selected faces into a closed panel. It grows against the face normals,
// or along them with a negative thickness. The panel comes free of faces that are
// not selected, because an edge can have two faces at most.
PGStatus pg_mesh_solidify_faces(PGMeshRef mesh, const uint64_t* faceIDs, size_t count, double thickness, PGToolResult* out);

// Turn the selected faces into bars along their edges, with an opening in every face.
PGStatus pg_mesh_wireframe_faces(PGMeshRef mesh, const uint64_t* faceIDs, size_t count, double width, double thickness, PGToolResult* out);

// Remove edge loops and join the faces on both sides. `whole` first extends every
// edge to the loop that runs through it.
PGStatus pg_mesh_delete_edge_loops(PGMeshRef mesh, const uint64_t* edgeIDs, size_t count, bool whole, PGToolResult* out);

typedef enum PGIntersectKeep {
    PG_INTERSECT_CUT = 0,      // keep everything and only cut edges
    PG_INTERSECT_COMBINE = 1,  // join both parts into one skin
    PG_INTERSECT_SUBTRACT = 2, // take the selected part out of the rest
    PG_INTERSECT_OVERLAP = 3   // keep what lies inside both parts
} PGIntersectKeep;

// Cut edges where the selected faces cross the other faces, or with `within` each
// other. `separate` also opens the surface along them. Every other choice than
// PG_INTERSECT_CUT needs closed parts and leaves a closed surface.
PGStatus pg_mesh_intersect(PGMeshRef mesh, const uint64_t* faceIDs, size_t count, bool within, bool separate, PGIntersectKeep keep, PGToolResult* out);

#ifdef __cplusplus
}
#endif

#endif // POLY_GEOMETRY_H
