#include "pg_mesh_internal.hpp"

using namespace pg;

PGStatus pg_mesh_shatter(PGMeshRef mesh, const PGVec3d* seeds, size_t count, uint32_t insideSlot, bool (*keepGoing)(void* context),
                         void* context, PGMeshRef* outPieces, PGShatterBondList* outBonds, PGDiagnosticList* outDiagnostics) {
    DiagBuilder diagnostics;
    if (outBonds) *outBonds = {nullptr, 0};
    if (!mesh || !seeds || !outPieces || !outBonds || count < 2 || count > 500) return PG_ERR_INVALID_ARGUMENT;
    for (size_t i = 0; i < count; ++i) outPieces[i] = nullptr;
    diagnostics.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "Shattering is not available in this version yet.");
    diagnostics.flush(outDiagnostics);
    return PG_ERR_UNSUPPORTED_OPERATION;
}

void pg_shatter_bonds_free(PGShatterBondList* bonds) {
    if (!bonds) return;
    std::free(bonds->items);
    *bonds = {nullptr, 0};
}
