#include "pg_mesh_internal.hpp"

using namespace pg;

// Hand-drawn topology: new points, and faces across new or existing points.
// Everything already in the mesh keeps its IDs, attributes and loose elements.
PGStatus pg_mesh_add_polygons(PGMeshRef mesh, const PGVec3d* points, size_t pointCount,
                              const uint32_t* faceSizes, const uint64_t* vertexIDs, size_t faceCount,
                              PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics) {
    if (outMesh) *outMesh = nullptr;
    auto refuse = [&](PGStatus status, const char* message, uint64_t id = 0) {
        DiagBuilder errors;
        errors.add(status, PG_DOMAIN_VERTEX, id, message);
        errors.flush(outDiagnostics);
        return status;
    };
    if (!mesh || !outMesh || (!points && pointCount) || (faceCount && (!faceSizes || !vertexIDs)) || !(pointCount || faceCount))
        return refuse(PG_ERR_INVALID_ARGUMENT, "Add at least one point or face.");
    if (mesh->readOnlyPreview) return refuse(PG_ERR_UNSUPPORTED_OPERATION, "A preview mesh cannot be edited.");
    if (pointCount > 1'000'000 || faceCount > 1'000'000)
        return refuse(PG_ERR_LIMIT_EXCEEDED, "Add at most one million elements at a time.");
    // Each face takes one ID, and up to two for each of its corners.
    uint64_t sides = 0;
    for (size_t f = 0; f < faceCount; ++f) sides += faceSizes[f];
    if (sides > 16'000'000 || mesh->nextID > UINT64_MAX - 64'000'000)
        return refuse(PG_ERR_LIMIT_EXCEEDED, "The mesh has no room for more elements.");
    try {
        std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash> edges;
        edges.reserve(mesh->edges.size());
        for (const auto& e : mesh->edges) edges.emplace(EdgeKey(e.v0, e.v1), std::make_pair(e.id, e.flags));
        auto vertices = mesh->vertices;
        for (size_t i = 0; i < pointCount; ++i) {
            if (!isFinite(points[i])) return refuse(PG_ERR_NONFINITE, "Points need finite coordinates.");
            vertices.push_back({mesh->nextID + i, points[i], 0});
        }
        uint64_t nextID = mesh->nextID + pointCount;

        std::vector<FaceSpec> faces;
        faces.reserve(mesh->faces.size() + faceCount);
        for (const auto& f : mesh->faces) {
            FaceSpec spec;
            spec.id = f.id;
            spec.materialSlot = f.materialSlot;
            spec.flags = f.flags;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                const auto& c = mesh->corners[f.cornerStart + k];
                spec.vertexIDs.push_back(c.vertexID);
                spec.uvs.push_back(c.uv);
                spec.splitNormals.push_back(c.splitNormal);
                spec.cornerFlags.push_back(c.flags);
                spec.cornerIDs.push_back(c.id);
            }
            faces.push_back(std::move(spec));
        }
        const uint64_t* ids = vertexIDs;
        for (size_t i = 0; i < faceCount; ++i) {
            const uint32_t count = faceSizes[i];
            if (count < 3 || count > 1024) return refuse(PG_ERR_INVALID_ARGUMENT, "A face needs at least three points.");
            FaceSpec spec;
            spec.id = nextID++;
            bool adopted = false;
            for (uint32_t k = 0; k < count; ++k) {
                const uint64_t id = ids[k];
                const bool isNew = id >= mesh->nextID && id < mesh->nextID + pointCount;
                if (!isNew && !mesh->vertIndex.count(id))
                    return refuse(PG_ERR_INVALID_ARGUMENT, "A face refers to a point that is not in the mesh.", id);
                spec.vertexIDs.push_back(id);
                spec.uvs.push_back({0, 0});
                spec.cornerFlags.push_back(PG_CORNER_UNMAPPED_UV);
                // Look like the neighbor across the first shared edge.
                auto shared = adopted ? edges.end() : edges.find(EdgeKey(id, ids[(k + 1) % count]));
                if (shared == edges.end()) continue;
                auto found = mesh->edgeIndex.find(shared->second.first);
                if (found == mesh->edgeIndex.end() || mesh->edgeCorners[found->second].empty()) continue;
                const auto& neighbor = mesh->faces[mesh->cornerFace[mesh->edgeCorners[found->second][0]]];
                spec.materialSlot = neighbor.materialSlot;
                spec.flags = neighbor.flags;
                adopted = true;
            }
            faces.push_back(std::move(spec));
            ids += count;
        }

        std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)> result(
            buildMeshFromSpecs(mesh->uuid, nextID, vertices, faces, &edges, false), pg_mesh_release);
        // Wires have no face to carry them through the rebuild.
        bool wires = false;
        for (const auto& e : mesh->edges) {
            if (result->edgeIndex.find(e.id) != result->edgeIndex.end()) continue;
            result->edges.push_back(e);
            wires = true;
        }
        if (wires) result->rebuildTopology();
        if (mesh->layers) {
            std::vector<uint32_t> source(result->corners.size(), kInvalidIdx);
            for (size_t i = 0; i < source.size(); ++i) {
                auto found = mesh->cornerIndex.find(result->corners[i].id);
                if (found != mesh->cornerIndex.end()) source[i] = found->second;
            }
            transferMapLayers(*mesh, *result, source);
            auto layers = std::make_shared<PGMeshLayers>(*result->layers);
            for (auto& map : layers->uv.maps) {
                if (!map.data) continue;
                auto data = std::make_shared<PGMapSample>(*map.data);
                for (size_t i = 0; i < source.size(); ++i) if (source[i] == kInvalidIdx) data->flags[i] = PG_CORNER_UNMAPPED_UV;
                map.data = std::move(data);
            }
            result->layers = std::move(layers);
        }
        return validateAndPublish(result.release(), outMesh, outDiagnostics);
    } catch (const std::bad_alloc&) {
        return refuse(PG_ERR_OUT_OF_MEMORY, "Not enough memory to add faces.");
    } catch (const std::exception& e) {
        return refuse(PG_ERR_TOPOLOGY_INVARIANT, e.what());
    }
}
