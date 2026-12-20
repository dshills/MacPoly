#include "pg_mesh_internal.hpp"
#include <numeric>

using namespace pg;

namespace {

bool sameCorner(const PGMeshOpaque& mesh, uint32_t i, uint32_t j, const PGFaceMergeOptions& o) {
    const auto& a = mesh.corners[i];
    const auto& b = mesh.corners[j];
    if (o.compareSharp) {
        if ((a.flags ^ b.flags) & PG_CORNER_HAS_SPLIT_NORMAL) return false;
        if (a.flags & PG_CORNER_HAS_SPLIT_NORMAL) {
            const auto x = a.splitNormal, y = b.splitNormal;
            if (x.x != y.x || x.y != y.y || x.z != y.z) return false;
        }
    }
    if (o.compareUVs) {
        if ((a.flags ^ b.flags) & (PG_CORNER_UNMAPPED_UV | PG_CORNER_UV_PINNED)) return false;
        if (a.uv.x != b.uv.x || a.uv.y != b.uv.y) return false;
        if (mesh.layers) for (const auto& map : mesh.layers->uv.maps) {
            if (!map.data) continue; // The active UV map lives on the corners.
            const auto x = map.data->uv[i], y = map.data->uv[j];
            if (x.x != y.x || x.y != y.y || map.data->flags[i] != map.data->flags[j]) return false;
        }
    }
    if (mesh.layers && o.compareColors) for (const auto& map : mesh.layers->color.maps) {
        const auto x = map.data->color[i], y = map.data->color[j];
        if (x.x != y.x || x.y != y.y || x.z != y.z || x.w != y.w) return false;
    }
    return true;
}

// The proposed quad follows the two boundary half-edges of each source triangle.
// Convex turns in the mean tangent plane rule out folded or self-crossing quads.
double quadDeviation(const PGMeshOpaque& mesh, uint32_t a, uint32_t b, PGVec3d normal) {
    auto pos = [&](uint32_t i) { return mesh.vertices[mesh.cornerVert[i]].position; };
    const PGVec3d p[] = {pos(a), pos(mesh.cornerPrev[b]), pos(b), pos(mesh.cornerPrev[a])};
    double deviation = 0;
    for (int i = 0; i < 4; ++i) {
        auto incoming = normalize(sub(p[i], p[(i + 3) % 4]));
        auto outgoing = normalize(sub(p[(i + 1) % 4], p[i]));
        if (!(dot(cross(incoming, outgoing), normal) > 1e-10)) return INFINITY;
        deviation = std::max(deviation, std::asin(std::min(1.0, std::abs(dot(incoming, outgoing)))));
    }
    return deviation;
}

struct Pair {
    uint32_t edge, a, b;
    double score;
};

struct FaceGroups {
    std::vector<uint32_t> parent;
    explicit FaceGroups(size_t count) : parent(count) { std::iota(parent.begin(), parent.end(), 0); }

    uint32_t root(uint32_t f) {
        while (f != parent[f]) {
            parent[f] = parent[parent[f]];
            f = parent[f];
        }
        return f;
    }
    void join(uint32_t a, uint32_t b) {
        a = root(a);
        b = root(b);
        parent[std::max(a, b)] = std::min(a, b);
    }
};

} // namespace

PGStatus pg_mesh_merge_faces(PGMeshRef mesh, const uint64_t* faceIDs, size_t faceCount,
    PGFaceMergeOptions options, PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics) {
    if (outMesh) *outMesh = nullptr;
    if (outRemap) *outRemap = {};
    try {
        auto fail = [&](PGStatus status, PGDomain domain, uint64_t id, const char* message) {
            DiagBuilder errors;
            errors.add(status, domain, id, message);
            errors.flush(outDiagnostics);
            return status;
        };
        auto valid = [](double angle) { return angle >= 0 && angle <= kPi; };
        if (!mesh || !outMesh || !faceIDs || !faceCount || !valid(options.faceAngle) || !valid(options.shapeAngle))
            return fail(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Select faces and supply valid angle limits");
        if (mesh->readOnlyPreview)
            return fail(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "Cannot merge faces in a preview mesh");
        if (!mesh->validated.load()) {
            auto status = pg_mesh_validate(mesh, outDiagnostics);
            if (status != PG_OK) return status;
        }

        const size_t nf = mesh->faces.size();
        std::vector<uint8_t> selected(nf), removable(mesh->edges.size());
        std::vector<PGVec3d> normals(nf);
        for (size_t i = 0; i < faceCount; ++i) {
            const auto found = mesh->faceIndex.find(faceIDs[i]);
            if (found == mesh->faceIndex.end())
                return fail(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, faceIDs[i], "Face ID not found");
            const auto f = found->second;
            if (!selected[f]) normals[f] = pg_mesh_face_normal(mesh, faceIDs[i]);
            selected[f] = true;
        }

        FaceGroups groups(nf);
        std::vector<Pair> pairs;
        const double limit = std::cos(options.faceAngle);
        for (uint32_t ei = 0; ei < mesh->edges.size(); ++ei) {
            const auto& uses = mesh->edgeCorners[ei];
            if (uses.size() != 2) continue;
            const uint32_t a = uses[0], b = uses[1];
            const uint32_t i = mesh->cornerFace[a], j = mesh->cornerFace[b];
            if (!selected[i] || !selected[j] || i == j || mesh->cornerTwin[a] != b) continue;
            const auto& f = mesh->faces[i];
            const auto& g = mesh->faces[j];
            if (options.trianglesOnly && (f.cornerCount != 3 || g.cornerCount != 3)) continue;
            if (options.compareMaterials && f.materialSlot != g.materialSlot) continue;
            const auto& edge = mesh->edges[ei];
            if (options.compareSeams && (edge.flags & PG_EDGE_SEAM)) continue;
            if (options.compareSharp && ((edge.flags & (PG_EDGE_SHARP | PG_EDGE_CREASE)) || f.flags != g.flags)) continue;
            if (!sameCorner(*mesh, a, mesh->cornerNext[b], options) ||
                !sameCorner(*mesh, b, mesh->cornerNext[a], options)) continue;
            const double cosine = std::clamp(dot(normals[i], normals[j]), -1.0, 1.0);
            if (cosine < limit - 1e-12) continue;
            if (options.trianglesOnly) {
                double shape = quadDeviation(*mesh, a, b, normalize(add(normals[i], normals[j])));
                if (shape <= options.shapeAngle + 1e-12) pairs.push_back({ei, i, j, shape + std::acos(cosine)});
            } else {
                removable[ei] = true;
                groups.join(i, j);
            }
        }
        if (options.trianglesOnly) {
            std::sort(pairs.begin(), pairs.end(), [&](const Pair& a, const Pair& b) {
                if (a.score != b.score) return a.score < b.score;
                return mesh->edges[a.edge].id < mesh->edges[b.edge].id;
            });
            std::vector<uint8_t> used(nf);
            for (auto p : pairs) {
                if (used[p.a] || used[p.b]) continue;
                used[p.a] = used[p.b] = true;
                removable[p.edge] = true;
                groups.join(p.a, p.b);
            }
        }

        std::unordered_map<uint32_t, std::vector<uint32_t>> regions;
        for (uint32_t f = 0; f < nf; ++f) {
            const uint32_t root = groups.root(f);
            if (root == f) continue;
            auto& region = regions[root];
            if (region.empty()) region.push_back(root);
            region.push_back(f);
        }
        RemapBuilder remap;
        if (regions.empty()) {
            for (uint32_t i = 0; i < nf; ++i)
                if (selected[i]) remap.selectedResult.push_back(mesh->faces[i].id);
            pg_mesh_retain(mesh);
            *outMesh = mesh;
            remap.flush(outRemap);
            return PG_OK;
        }

        auto dst = std::make_unique<PGMeshOpaque>();
        std::memcpy(dst->uuid, mesh->uuid, sizeof(dst->uuid));
        dst->nextID = mesh->nextID;
        if (UINT64_MAX - mesh->nextID < regions.size())
            return fail(PG_ERR_OVERFLOW, PG_DOMAIN_FACE, 0, "No face identifiers remaining");
        // Keep wire geometry and pre-existing loose vertices. Remove only vertices
        // whose last incident edge was interior to a dissolved region.
        std::vector<uint8_t> vertexUse(mesh->vertices.size());
        for (uint32_t ei = 0; ei < mesh->edges.size(); ++ei) {
            const auto& edge = mesh->edges[ei];
            const auto& uses = mesh->edgeCorners[ei];
            const bool interior = uses.size() == 2 &&
                groups.root(mesh->cornerFace[uses[0]]) == groups.root(mesh->cornerFace[uses[1]]);
            if (interior && !removable[ei])
                return fail(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_EDGE, edge.id,
                            "Protected edge inside a joined region. Split the selection along the boundary");
            if (interior) remap.deletedEdges.push_back(edge.id);
            else dst->edges.push_back(edge);
            for (auto id : {edge.v0, edge.v1}) vertexUse[mesh->vertIndex.find(id)->second] |= interior ? 1 : 2;
        }
        for (uint32_t vi = 0; vi < mesh->vertices.size(); ++vi) {
            const auto& vertex = mesh->vertices[vi];
            if (vertexUse[vi] == 1) remap.deletedVertices.push_back(vertex.id);
            else dst->vertices.push_back(vertex);
        }

        std::vector<uint32_t> source;
        auto append = [&](uint32_t ci) {
            source.push_back(ci);
            dst->corners.push_back(mesh->corners[ci]);
        };
        for (uint32_t fi = 0; fi < nf; ++fi) {
            if (groups.root(fi) != fi) continue;
            auto face = mesh->faces[fi];
            const uint32_t oldStart = face.cornerStart;
            face.cornerStart = static_cast<uint32_t>(dst->corners.size());
            auto found = regions.find(fi);
            if (found == regions.end()) {
                for (uint32_t k = 0; k < face.cornerCount; ++k) append(oldStart + k);
                dst->faces.push_back(face);
                if (selected[fi]) remap.selectedResult.push_back(face.id);
                continue;
            }

            const auto& region = found->second;
            std::unordered_map<uint64_t, uint32_t> outgoing;
            uint64_t first = UINT64_MAX;
            for (uint32_t f : region) {
                auto& old = mesh->faces[f];
                for (uint32_t k = 0; k < old.cornerCount; ++k) {
                    const uint32_t ci = old.cornerStart + k, twin = mesh->cornerTwin[ci];
                    if (twin != kInvalidIdx && groups.root(mesh->cornerFace[twin]) == fi) continue;
                    const uint64_t vertexID = mesh->corners[ci].vertexID;
                    if (!outgoing.emplace(vertexID, ci).second)
                        return fail(PG_ERR_NON_MANIFOLD, PG_DOMAIN_VERTEX, vertexID, "Region boundary touches itself");
                    first = std::min(first, vertexID);
                }
            }
            if (outgoing.size() < 3 || (options.trianglesOnly && outgoing.size() != 4))
                return fail(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, face.id, "No valid outer face boundary");
            face.cornerCount = static_cast<uint32_t>(outgoing.size());
            uint64_t current = first;
            std::vector<PGVec3d> points;
            do {
                auto entry = outgoing.find(current);
                if (entry == outgoing.end())
                    return fail(PG_ERR_NON_MANIFOLD, PG_DOMAIN_FACE, face.id, "Open region boundary");
                const auto ci = entry->second;
                append(ci);
                points.push_back(mesh->vertices[mesh->cornerVert[ci]].position);
                current = mesh->corners[mesh->cornerNext[ci]].vertexID;
                outgoing.erase(entry);
            } while (current != first);
            if (!outgoing.empty())
                return fail(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, face.id, "Cannot collapse a region containing holes");
            const PGVec3d normal = computeNewellNormal(points);
            for (uint32_t f : region) {
                if (!(dot(normal, normals[f]) > 0))
                    return fail(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, face.id, "Merged face would reverse a source face");
            }

            // Match the reference material choice when a boundary is explicitly
            // ignored. Region dissolve keeps the first face, pairing the second.
            if (options.trianglesOnly) {
                face.materialSlot = mesh->faces[region.back()].materialSlot;
                face.flags = mesh->faces[region.back()].flags;
            }
            face.id = dst->allocID();
            dst->faces.push_back(face);
            for (uint32_t f : region) {
                remap.faceRemaps.push_back({mesh->faces[f].id, face.id});
                remap.deletedFaces.push_back(mesh->faces[f].id);
            }
            remap.mergedCount += region.size() - 1;
            remap.createdFaces.push_back(face.id);
            if (!options.deselectJoined) remap.selectedResult.push_back(face.id);
        }
        transferMapLayers(*mesh, *dst, source);
        dst->rebuildTopology();
        auto status = validateAndPublish(dst.release(), outMesh, outDiagnostics);
        if (status == PG_OK) remap.flush(outRemap);
        return status;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
