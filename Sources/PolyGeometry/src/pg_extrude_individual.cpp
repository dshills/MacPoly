#include "pg_mesh_internal.hpp"
#include <numeric>

using namespace pg;

PGStatus pg_mesh_extrude_individual(
    PGMeshRef mesh, const uint64_t* faceIDs, size_t faceCount, double distance,
    PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics
) {
    PGTraceSpan trace("Mesh.extrudeIndividual");
    if (outMesh) *outMesh = nullptr;
    if (outRemap) *outRemap = {};
    try {
        auto reject = [&](PGStatus status, const char* message, uint64_t face = 0) {
            DiagBuilder db;
            db.add(status, PG_DOMAIN_FACE, face, message);
            db.flush(outDiagnostics);
            return status;
        };
        if (!mesh || !outMesh || !faceIDs || !faceCount || faceCount > mesh->faces.size())
            return reject(PG_ERR_INVALID_ARGUMENT, "Select at least one face to extrude.");
        if (mesh->readOnlyPreview)
            return reject(PG_ERR_UNSUPPORTED_OPERATION, "This shape can only be looked at. Repair it first, then edit it.");
        if (!isFinite(distance) || std::abs(distance) < 1e-12)
            return reject(PG_ERR_INVALID_ARGUMENT, "Use a distance other than 0.");

        std::vector<bool> selected(mesh->faces.size());
        size_t sides = 0;
        for (size_t i = 0; i < faceCount; ++i) {
            auto found = mesh->faceIndex.find(faceIDs[i]);
            if (found == mesh->faceIndex.end() || selected[found->second])
                return reject(PG_ERR_INVALID_ARGUMENT, "The selected face is not there any more. Select it again.", faceIDs[i]);
            selected[found->second] = true;
            sides += mesh->faces[found->second].cornerCount;
        }
        // Each source corner adds a vertex, two edges, a wall and four loops.
        const size_t corners = mesh->corners.size() + 4 * sides;
        if (corners - 2 * (mesh->faces.size() + sides) > 5'000'000 ||
            (mesh->layers && !mesh->layers->withinBudget(corners)))
            return reject(PG_ERR_LIMIT_EXCEEDED, "This makes too many triangles. Select fewer faces.");
        if (sides > (UINT64_MAX - mesh->nextID) / 8)
            return reject(PG_ERR_OVERFLOW, "Insufficient stable IDs for individual faces.");

        auto dst = std::make_unique<PGMeshOpaque>();
        std::memcpy(dst->uuid, mesh->uuid, sizeof(dst->uuid));
        dst->nextID = mesh->nextID;
        dst->vertices.reserve(mesh->vertices.size()+sides);
        dst->edges.reserve(mesh->edges.size()+2*sides);
        dst->faces.reserve(mesh->faces.size()+sides);
        dst->corners.reserve(corners);
        dst->vertices = mesh->vertices;
        dst->edges = mesh->edges;
        dst->faces = mesh->faces;
        dst->corners = mesh->corners;
        std::vector<uint32_t> source;
        if (mesh->layers) {
            source.reserve(corners);
            source.resize(mesh->corners.size());
            std::iota(source.begin(), source.end(), 0);
        }
        RemapBuilder remap;
        remap.createdVertices.reserve(sides);
        remap.createdEdges.reserve(2*sides);
        remap.createdFaces.reserve(sides);
        remap.selectedResult.reserve(faceCount);
        auto edge = [&](uint64_t a, uint64_t b, uint32_t flags) {
            const uint64_t id = dst->allocID();
            dst->edges.push_back({id, std::min(a,b), std::max(a,b), flags});
            remap.createdEdges.push_back(id);
            return id;
        };

        // Storage order makes new IDs independent of input selection order.
        // A selected face and its original loop IDs stay on the cap. Base
        // vertices/edges remain live even if every incident face was selected.
        std::vector<uint64_t> rails;
        for (size_t i = 0; i < selected.size(); ++i) {
            if (!selected[i]) continue;
            const PGFaceRecord& face = mesh->faces[i];
            const auto normal = pg_mesh_face_normal(mesh, face.id);
            if (!isFinite(normal) || lengthSq(normal) < 0.5)
                return reject(PG_ERR_DEGENERATE_GEOMETRY, "This face is too thin to have a direction to extrude in. Leave it out of the selection.", face.id);
            const auto delta = mul(normal, distance);
            remap.selectedResult.push_back(face.id);
            rails.clear();
            for (uint32_t k = 0; k < face.cornerCount; ++k) {
                const uint32_t c = face.cornerStart+k;
                auto v = mesh->vertices[mesh->cornerVert[c]];
                v.position = add(v.position, delta);
                if (!isFinite(v.position))
                    return reject(PG_ERR_NONFINITE, "This moves a face too far away. Use a smaller distance.", face.id);
                v.id = dst->allocID();
                dst->vertices.push_back(v);
                dst->corners[c].vertexID = v.id;
                remap.createdVertices.push_back(v.id);
                rails.push_back(edge(mesh->corners[c].vertexID, v.id, PG_EDGE_NONE));
            }
            for (uint32_t k = 0; k < face.cornerCount; ++k) {
                const uint32_t n = (k+1)%face.cornerCount;
                const uint32_t a = face.cornerStart+k, b = face.cornerStart+n;
                const auto& bottom = mesh->corners[a];
                const auto flags = mesh->edges[mesh->edgeIndex.at(bottom.edgeID)].flags;
                const uint64_t va = dst->corners[a].vertexID, vb = dst->corners[b].vertexID;
                const uint64_t top = edge(va,vb,flags);
                dst->corners[a].edgeID = top;
                const uint64_t wall = dst->allocID();
                dst->faces.push_back({wall,static_cast<uint32_t>(dst->corners.size()),4,
                                      face.materialSlot,face.flags});
                remap.createdFaces.push_back(wall);
                // Blender duplicates source-edge loop data along each rail.
                // Wall normals must be computed on the new surface.
                auto corner = [&](uint32_t origin, uint64_t vertex, uint64_t edgeID) {
                    auto loop = mesh->corners[origin];
                    loop.id = dst->allocID();
                    loop.vertexID = vertex;
                    loop.edgeID = edgeID;
                    loop.flags &= ~static_cast<uint32_t>(PG_CORNER_HAS_SPLIT_NORMAL);
                    loop.splitNormal = {};
                    dst->corners.push_back(loop);
                    if (mesh->layers) source.push_back(origin);
                };
                corner(b, mesh->corners[b].vertexID, rails[n]);
                corner(b, vb, top);
                corner(a, va, rails[k]);
                corner(a, bottom.vertexID, bottom.edgeID);
            }
        }
        transferMapLayers(*mesh, *dst, source);
        dst->rebuildTopology();
        const auto status = validateAndPublish(dst.release(), outMesh, outDiagnostics);
        if (status == PG_OK) remap.flush(outRemap);
        return status;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
