#include "pg_corner_blend.hpp"

// The part of a sculpt to look at. Unlike deleting faces it accepts any choice of faces,
// and it can follow the points of a running stroke without building the surface again.

using namespace pg;

namespace {

// The same faces in the same order around the same points, so only the points moved.
PGMeshRef follow(const PGMeshOpaque& mesh, const std::vector<uint8_t>& hidden, PGMeshRef previous) {
    if (!previous || std::memcmp(previous->uuid, mesh.uuid, 16) != 0) return nullptr;
    size_t i = 0;
    for (size_t f = 0; f < mesh.faces.size(); ++f) if (!hidden[f]) {
        if (i == previous->faces.size()) return nullptr;
        const auto &from = mesh.faces[f], &to = previous->faces[i++];
        if (to.id != from.id || to.cornerCount != from.cornerCount || to.materialSlot != from.materialSlot) return nullptr;
        for (uint32_t k = 0; k < from.cornerCount; ++k) {
            const uint64_t was = previous->corners[to.cornerStart + k].vertexID;
            // Points split off for the view have numbers that the sculpt has not given out yet.
            if (was != mesh.corners[from.cornerStart + k].vertexID && was < mesh.nextID) return nullptr;
        }
    }
    if (i != previous->faces.size()) return nullptr;
    std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)> next(pg_mesh_clone(previous), pg_mesh_release);
    if (!next) throw std::bad_alloc();
    PGBounds3d bounds{{INFINITY, INFINITY, INFINITY}, {-INFINITY, -INFINITY, -INFINITY}, true};
    i = 0;
    for (size_t f = 0; f < mesh.faces.size(); ++f) if (!hidden[f]) {
        const auto& from = mesh.faces[f];
        auto& to = next->faces[i++];
        to.flags = from.flags;
        for (uint32_t k = 0; k < from.cornerCount; ++k) {
            const auto& source = mesh.vertices[mesh.cornerVert[from.cornerStart + k]];
            auto& v = next->vertices[next->cornerVert[to.cornerStart + k]];
            const auto id = v.id;
            v = source;
            v.id = id;
            const auto& p = v.position;
            bounds.min = {std::min(bounds.min.x, p.x), std::min(bounds.min.y, p.y), std::min(bounds.min.z, p.z)};
            bounds.max = {std::max(bounds.max.x, p.x), std::max(bounds.max.y, p.y), std::max(bounds.max.z, p.z)};
        }
    }
    next->cachedBounds = bounds;
    next->folded = mesh.folded;
    next->steadyCuts = mesh.steadyCuts;
    return next.release();
}

} // namespace

PGStatus pg_mesh_visible_part(PGMeshRef mesh, const uint32_t* hiddenFaces, size_t hiddenCount, PGMeshRef previous, PGMeshRef* outMesh) {
    if (outMesh) *outMesh = nullptr;
    if (!mesh || !outMesh || (hiddenCount && !hiddenFaces)) return PG_ERR_INVALID_ARGUMENT;
    try {
        std::vector<uint8_t> hidden(mesh->faces.size());
        for (size_t i = 0; i < hidden.size(); ++i) hidden[i] = (mesh->faces[i].flags & PG_FACE_SCULPT_HIDDEN) != 0;
        for (size_t i = 0; i < hiddenCount; ++i) {
            if (hiddenFaces[i] >= hidden.size()) return PG_ERR_INVALID_ARGUMENT;
            hidden[hiddenFaces[i]] = 1;
        }
        if (std::find(hidden.begin(), hidden.end(), 0) == hidden.end()) return PG_ERR_INVALID_ARGUMENT;
        if (PGMeshRef quick = follow(*mesh, hidden, previous)) { *outMesh = quick; return PG_OK; }

        // Visible parts that only touch in a point each get a point of their own.
        std::vector<PGVertexRecord> vertices = mesh->vertices;
        std::vector<uint64_t> cornerVertex(mesh->corners.size());
        for (size_t c = 0; c < cornerVertex.size(); ++c) cornerVertex[c] = mesh->corners[c].vertexID;
        uint64_t next = mesh->nextID;
        std::vector<uint32_t> open, fan;
        for (uint32_t v = 0; v < mesh->vertices.size(); ++v) {
            open.clear();
            for (uint32_t c : mesh->vertexCorners[v]) if (!hidden[mesh->cornerFace[c]]) open.push_back(c);
            if (open.size() == mesh->vertexCorners[v].size()) continue; // as in the source
            for (bool first = true; !open.empty(); first = false) {
                fan.assign(1, open.back());
                open.pop_back();
                for (size_t i = 0; i < fan.size(); ++i) for (uint32_t edgeCorner : {fan[i], mesh->cornerPrev[fan[i]]}) {
                    const uint32_t twin = mesh->cornerTwin[edgeCorner];
                    if (twin == kInvalidIdx) continue;
                    const uint32_t other = mesh->cornerVert[twin] == v ? twin : mesh->cornerNext[twin];
                    const auto it = std::find(open.begin(), open.end(), other);
                    if (it != open.end()) { fan.push_back(other); open.erase(it); }
                }
                if (first) continue;
                auto copy = vertices[v];
                copy.id = next++;
                vertices.push_back(copy);
                for (uint32_t c : fan) cornerVertex[c] = copy.id;
            }
        }
        std::vector<FaceSpec> specs;
        std::vector<Sample> samples;
        std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash> edges;
        edges.reserve(mesh->edges.size());
        for (size_t i = 0; i < hidden.size(); ++i) if (!hidden[i]) {
            const auto& f = mesh->faces[i];
            FaceSpec spec;
            spec.id = f.id;
            spec.materialSlot = f.materialSlot;
            spec.flags = f.flags;
            for (uint32_t c = f.cornerStart; c < f.cornerStart + f.cornerCount; ++c) {
                const auto& corner = mesh->corners[c];
                spec.vertexIDs.push_back(cornerVertex[c]);
                spec.cornerIDs.push_back(corner.id);
                spec.uvs.push_back(corner.uv);
                spec.splitNormals.push_back(corner.splitNormal);
                spec.cornerFlags.push_back(corner.flags);
                samples.push_back({{c, 0, 0}, {1, 0, 0}});
                const auto& edge = mesh->edges[mesh->edgeIndex.at(corner.edgeID)];
                const uint64_t to = cornerVertex[mesh->cornerNext[c]];
                const bool same = EdgeKey(edge.v0, edge.v1) == EdgeKey(cornerVertex[c], to);
                edges.emplace(EdgeKey(cornerVertex[c], to), std::pair{same ? edge.id : uint64_t(0), edge.flags});
            }
            specs.push_back(std::move(spec));
        }
        std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)> result(buildMeshFromSpecs(mesh->uuid, next, vertices, specs, &edges, true), pg_mesh_release);
        carryLayers(*mesh, *result, samples);
        result->tolerance = mesh->tolerance;
        result->folded = mesh->folded;
        result->steadyCuts = mesh->steadyCuts;
        result->readOnlyPreview = mesh->readOnlyPreview;
        *outMesh = result.release();
        return PG_OK;
    } catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}
