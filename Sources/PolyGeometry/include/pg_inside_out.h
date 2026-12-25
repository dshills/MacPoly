#pragma once
#include "poly_geometry.h"

#ifdef __cplusplus
extern "C" {
#endif

// A connected part whose faces all look inward. It is closed, or open only at ends that are small for its size.
typedef struct PGInsideOutPart {
    size_t firstFace;     // where its faces begin in `faces`
    size_t faceCount;     // how many to turn, with those of a cavity that was turned along with it
    double volume;        // what it encloses, above zero
    PGBounds3d bounds;
} PGInsideOutPart;

typedef struct PGInsideOutParts {
    PGInsideOutPart* parts;
    size_t count;
    PGIDList faces;
} PGInsideOutParts;

// Finds the parts that are inside out. Open surfaces such as cloth and leaves are left out, and so are the inner walls of hollow shapes, which look inward rightly.
// Faces that meet at the same place count as connected, also when each has points of its own.
PGStatus pg_mesh_inside_out_parts(PGMeshRef mesh, PGInsideOutParts* out);
void pg_inside_out_parts_free(PGInsideOutParts* parts);

#ifdef __cplusplus
}
#endif
