#pragma once
#include "poly_geometry.h"

#ifdef __cplusplus
extern "C" {
#endif

// Reduces a mesh to a number of triangles.
typedef struct PGReduceOptions {
    uint32_t triangles;    // the result has this many or slightly fewer
    bool symmetric;        // a mirrored shape stays mirrored
    const float* keep;     // null, or one weight per vertex. 1 leaves the vertex exactly as it is, less keeps more detail
    const uint16_t* bones; // null, or four bones per vertex and their shares. Detail stays where the shares change
    const float* shares;
    const double* poses;   // null, or for each pose one matrix per bone, by columns, from the mesh at rest to the pose
    uint32_t poseCount, boneCount; // nothing may turn inside out in these poses
    // For levels of detail. All are zero for a plain budget.
    double drift;       // every place of the source stays this close to the new surface, as a share of the size of the mesh
    double volume;      // the share of its volume that each part keeps, if it is not tiny
    double tiny;        // parts smaller than this share of the size of the mesh cannot be seen
    bool settles;       // stops early sooner than break a part; small parts are kept whole or left out
    bool bordersGive;   // open borders need not stay where they are
} PGReduceOptions;

typedef struct PGReduceReport {
    uint32_t before, after;    // triangles
    uint32_t kept;             // triangles that `keep` holds on to
    uint32_t parts;            // separate pieces of the source
    uint32_t partsLeftOut;     // small pieces that did not fit
    uint32_t symmetryAxis;     // 0 none, 1 x, 2 y, 3 z
    bool crossedSeams;         // some UV seams, material borders or sharp edges had to give way
} PGReduceReport;

// `out` gets no mesh when the number cannot be reached. `report->after` is then the smallest count that can.
PGStatus pg_mesh_reduce(PGMeshRef mesh, PGReduceOptions options, PGReduceReport* report, PGToolResult* out);

#ifdef __cplusplus
}
#endif
