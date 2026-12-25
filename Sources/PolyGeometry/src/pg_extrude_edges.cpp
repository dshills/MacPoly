#include "pg_mesh_internal.hpp"
#include <numeric>

using namespace pg;

PGStatus pg_mesh_extrude_boundary_edges(
    PGMeshRef mesh, const uint64_t* edgeIDs, size_t count, PGVec3d delta,
    PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics
) {
    PGTraceSpan trace("Mesh.extrudeEdges");
    if (outMesh) *outMesh = nullptr;
    if (outRemap) *outRemap = {};
    try {
        auto reject = [&](PGStatus status, const char* message, uint64_t edge = 0) {
            DiagBuilder db;
            db.add(status, PG_DOMAIN_EDGE, edge, message);
            db.flush(outDiagnostics);
            return status;
        };
        if (!mesh || !outMesh || !edgeIDs || !count || count > mesh->edges.size())
            return reject(PG_ERR_INVALID_ARGUMENT, "Select at least one edge at an opening.");
        if (mesh->readOnlyPreview)
            return reject(PG_ERR_UNSUPPORTED_OPERATION, "This shape can only be looked at. Repair it first, then edit it.");
        if (!isFinite(delta) || lengthSq(delta) < 1e-24)
            return reject(PG_ERR_INVALID_ARGUMENT, "Move the edges by more than 0.");

        const size_t corners = mesh->corners.size() + 4*count;
        if (corners - 2*(mesh->faces.size()+count) > 5'000'000 ||
            (mesh->layers && !mesh->layers->withinBudget(corners)))
            return reject(PG_ERR_LIMIT_EXCEEDED, "This makes too many triangles. Select fewer edges.");
        if (count > (UINT64_MAX-mesh->nextID)/10)
            return reject(PG_ERR_OVERFLOW, "Insufficient stable IDs for edge extrusion.");

        // Validate the whole selection before allocating geometry. Emitting
        // another face on an interior edge would create non-manifold topology.
        std::vector<bool> selected(mesh->edges.size());
        std::vector<uint8_t> degree(mesh->vertices.size());
        size_t points = 0;
        for (size_t k = 0; k < count; ++k) {
            auto found = mesh->edgeIndex.find(edgeIDs[k]);
            if (found == mesh->edgeIndex.end() || selected[found->second])
                return reject(PG_ERR_INVALID_ARGUMENT, "The selected edge is not there any more. Select it again.", edgeIDs[k]);
            const auto incident = mesh->edgeCorners[found->second];
            if (incident.size() != 1)
                return reject(PG_ERR_UNSUPPORTED_OPERATION, "Only edges at an opening can be pulled out. Leave edges between two faces out of the selection.", edgeIDs[k]);
            const uint32_t a = mesh->cornerVert[incident[0]], b = mesh->cornerVert[mesh->cornerNext[incident[0]]];
            const auto span = sub(mesh->vertices[b].position,mesh->vertices[a].position);
            const auto area = cross(span,delta);
            if (!isFinite(area) || lengthSq(area) <= lengthSq(span)*mesh->tolerance*mesh->tolerance)
                return reject(PG_ERR_DEGENERATE_GEOMETRY, "This moves along the edge itself, so the new face would have no width. Move in another direction.", edgeIDs[k]);
            for (auto v : {a,b}) {
                if (degree[v]++ == 0) ++points;
                if (degree[v] > 2)
                    return reject(PG_ERR_UNSUPPORTED_JUNCTION, "The selected edges fork. Select edges in a single row.", edgeIDs[k]);
            }
            selected[found->second] = true;
        }

        auto out = std::make_unique<PGMeshOpaque>();
        std::memcpy(out->uuid,mesh->uuid,sizeof(out->uuid));
        out->nextID = mesh->nextID;
        out->vertices.reserve(mesh->vertices.size()+points);
        out->edges.reserve(mesh->edges.size()+points+count);
        out->faces.reserve(mesh->faces.size()+count);
        out->corners.reserve(corners);
        out->vertices = mesh->vertices;
        out->edges = mesh->edges;
        out->faces = mesh->faces;
        out->corners = mesh->corners;
        std::vector<uint32_t> source;
        if (mesh->layers) {
            source.reserve(corners);
            source.resize(mesh->corners.size());
            std::iota(source.begin(), source.end(), 0);
        }
        RemapBuilder remap;
        remap.createdVertices.reserve(points);
        remap.createdEdges.reserve(count+points);
        remap.createdFaces.reserve(count);
        remap.selectedResult.reserve(count);
        auto edge = [&](uint64_t a, uint64_t b, uint32_t flags) {
            const auto id = out->allocID();
            out->edges.push_back({id,std::min(a,b),std::max(a,b),flags});
            remap.createdEdges.push_back(id);
            return id;
        };
        // Exactly one vertex and one connector per selected endpoint, including
        // endpoints shared by two selected edges. Allocate in mesh order.
        struct Endpoint { uint64_t vertex, connector; };
        std::unordered_map<uint32_t,Endpoint> ends;
        ends.reserve(points);
        for (uint32_t i = 0; i < degree.size(); ++i) {
            if (!degree[i]) continue;
            auto v = mesh->vertices[i];
            const uint64_t original = v.id;
            v.id = out->allocID();
            v.position = add(v.position,delta);
            if (!isFinite(v.position)) return reject(PG_ERR_NONFINITE, "This moves the edges too far away. Use a smaller value.");
            out->vertices.push_back(v);
            ends.emplace(i,Endpoint{v.id,edge(original,v.id,PG_EDGE_NONE)});
            remap.createdVertices.push_back(v.id);
            remap.vertexRemaps.push_back({original,v.id});
        }
        for (uint32_t i = 0; i < selected.size(); ++i) {
            if (!selected[i]) continue;
            const uint32_t a = mesh->edgeCorners[i][0], b = mesh->cornerNext[a];
            const auto& bottom = mesh->edges[i];
            const auto& face = mesh->faces[mesh->cornerFace[a]];
            const auto u = ends.at(mesh->cornerVert[a]), v = ends.at(mesh->cornerVert[b]);
            const uint64_t top = edge(u.vertex,v.vertex,bottom.flags);
            remap.edgeRemaps.push_back({bottom.id,top});
            remap.selectedResult.push_back(top);
            const uint64_t wall = out->allocID();
            out->faces.push_back({wall,static_cast<uint32_t>(out->corners.size()),4,face.materialSlot,face.flags});
            remap.createdFaces.push_back(wall);
            auto corner = [&](uint32_t origin, uint64_t vertex, uint64_t edgeID) {
                auto loop = mesh->corners[origin];
                loop.id = out->allocID();
                loop.vertexID = vertex;
                loop.edgeID = edgeID;
                loop.flags &= ~static_cast<uint32_t>(PG_CORNER_HAS_SPLIT_NORMAL);
                loop.splitNormal = {};
                out->corners.push_back(loop);
                if (mesh->layers) source.push_back(origin);
            };
            // Opposite the source half-edge. Each wall inherits that face's
            // own corner samples, including discontinuities at shared points.
            corner(b,mesh->corners[b].vertexID,bottom.id);
            corner(a,mesh->corners[a].vertexID,u.connector);
            corner(a,u.vertex,top);
            corner(b,v.vertex,v.connector);
        }
        transferMapLayers(*mesh,*out,source);
        out->rebuildTopology();
        const auto status = validateAndPublish(out.release(),outMesh,outDiagnostics);
        if (status == PG_OK) remap.flush(outRemap);
        return status;
    } catch (const std::exception& e) {
        return handleStdException(e,outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
