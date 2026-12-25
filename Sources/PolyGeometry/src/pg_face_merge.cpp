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
            return fail(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Select faces, and use angles from 0 to 180 degrees.");
        if (mesh->readOnlyPreview)
            return fail(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "This shape can only be looked at. Repair it first, then edit it.");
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
                return fail(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, faceIDs[i], "The selected face is not there any more. Select it again.");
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
            if (options.compareSharp && ((edge.flags & ~uint32_t(PG_EDGE_SEAM)) || ((f.flags ^ g.flags) & PG_FACE_SMOOTH))) continue;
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
                            "A seam, crease or sharp edge runs through these faces. Select the faces on one side of it.");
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
                        return fail(PG_ERR_NON_MANIFOLD, PG_DOMAIN_VERTEX, vertexID, "The joined face would touch itself. Select fewer faces.");
                    first = std::min(first, vertexID);
                }
            }
            if (outgoing.size() < 3 || (options.trianglesOnly && outgoing.size() != 4))
                return fail(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, face.id, "The joined face would have no clear outline. Select fewer faces.");
            face.cornerCount = static_cast<uint32_t>(outgoing.size());
            uint64_t current = first;
            std::vector<PGVec3d> points;
            do {
                auto entry = outgoing.find(current);
                if (entry == outgoing.end())
                    return fail(PG_ERR_NON_MANIFOLD, PG_DOMAIN_FACE, face.id, "The joined face would have no closed outline. Select fewer faces.");
                const auto ci = entry->second;
                append(ci);
                points.push_back(mesh->vertices[mesh->cornerVert[ci]].position);
                current = mesh->corners[mesh->cornerNext[ci]].vertexID;
                outgoing.erase(entry);
            } while (current != first);
            if (!outgoing.empty())
                return fail(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, face.id, "The joined face would have a hole. Select fewer faces.");
            const PGVec3d normal = computeNewellNormal(points);
            for (uint32_t f : region) {
                if (!(dot(normal, normals[f]) > 0))
                    return fail(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, face.id, "These faces bend too much to become one. Select flatter faces.");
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

PGStatus pg_mesh_dissolve_vertices(PGMeshRef mesh, const uint64_t* vertexIDs, size_t vertexCount,
    PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics) {
    if (outMesh) *outMesh = nullptr;
    if (outRemap) *outRemap = {};
    try {
        auto fail = [&](PGStatus status, PGDomain domain, uint64_t id, const char* message) {
            DiagBuilder errors;
            errors.add(status, domain, id, message);
            errors.flush(outDiagnostics);
            return status;
        };
        if (!mesh || !outMesh || !vertexIDs || !vertexCount || vertexCount > mesh->vertices.size())
            return fail(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_VERTEX, 0, "Select vertices to dissolve.");
        if (mesh->readOnlyPreview)
            return fail(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_VERTEX, 0, "This shape can only be looked at. Repair it first, then edit it.");
        if (!mesh->validated.load()) {
            auto status = pg_mesh_validate(mesh, outDiagnostics);
            if (status != PG_OK) return status;
        }

        const auto nf = mesh->faces.size();
        std::vector<uint8_t> selected(mesh->vertices.size()), touched(nf);
        auto pinned = [&](uint32_t ci) {
            if (mesh->corners[ci].flags & PG_CORNER_UV_PINNED) return true;
            if (mesh->layers) for (const auto& layer : mesh->layers->uv.maps)
                if (layer.data && (layer.data->flags[ci] & PG_CORNER_UV_PINNED)) return true;
            return false;
        };
        for (size_t i = 0; i < vertexCount; ++i) {
            auto found = mesh->vertIndex.find(vertexIDs[i]);
            if (found == mesh->vertIndex.end() || selected[found->second])
                return fail(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_VERTEX, vertexIDs[i], "The selected vertex is not there any more. Select it again.");
            const uint32_t v = found->second;
            selected[v] = true;
            for (auto ci : mesh->vertexCorners[v]) {
                if (pinned(ci)) return fail(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_CORNER, mesh->corners[ci].id,
                    "A selected vertex has a pinned UV. Unpin it in every map before dissolving.");
                touched[mesh->cornerFace[ci]] = true;
            }
        }
        if (UINT64_MAX - mesh->nextID < mesh->edges.size() + nf)
            return fail(PG_ERR_OVERFLOW, PG_DOMAIN_FACE, 0, "Not enough mesh identifiers.");

        auto dst = std::make_unique<PGMeshOpaque>();
        std::memcpy(dst->uuid, mesh->uuid, sizeof(dst->uuid));
        dst->nextID = mesh->nextID;
        RemapBuilder remap;
        for (uint32_t i = 0; i < mesh->vertices.size(); ++i) {
            if (selected[i]) remap.deletedVertices.push_back(mesh->vertices[i].id);
            else dst->vertices.push_back(mesh->vertices[i]);
        }

        // A two-edge vertex shortens each incident face independently. Higher
        // valence requires removing the spokes and joining the corresponding fan.
        FaceGroups groups(nf);
        PGFaceMergeOptions protection{};
        protection.compareUVs = protection.compareColors = protection.compareSharp = true;
        for (uint32_t ei = 0; ei < mesh->edges.size(); ++ei) {
            const auto& e = mesh->edges[ei];
            const auto v = mesh->vertIndex.at(e.v0), w = mesh->vertIndex.at(e.v1);
            if (!selected[v] && !selected[w]) {
                dst->edges.push_back(e);
                continue;
            }
            const auto uses = mesh->edgeCorners[ei];
            if (uses.empty()) return fail(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_EDGE, e.id,
                "A loose edge ends at this vertex. Leave it out of the selection.");
            if (e.flags != 0)
                return fail(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_EDGE, e.id,
                    "A seam, sharp edge or crease ends here, and it would be lost. Leave its vertices out of the selection.");
            remap.deletedEdges.push_back(e.id);
            if (uses.size() == 1) continue;
            const uint32_t a = uses[0], b = uses[1], i = mesh->cornerFace[a], j = mesh->cornerFace[b];
            if (!sameCorner(*mesh, a, mesh->cornerNext[b], protection) ||
                !sameCorner(*mesh, b, mesh->cornerNext[a], protection))
                return fail(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_EDGE, e.id,
                    "The UVs, colors or shading change along an edge here. Leave its vertices out of the selection.");
            if ((selected[v] && mesh->vertexEdges[v].size() > 2) ||
                (selected[w] && mesh->vertexEdges[w].size() > 2)) {
                if (mesh->faces[i].materialSlot != mesh->faces[j].materialSlot || ((mesh->faces[i].flags ^ mesh->faces[j].flags) & PG_FACE_SMOOTH))
                    return fail(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_EDGE, e.id,
                        "The faces here have different materials or shading. Leave the vertices between them out of the selection.");
                groups.join(i, j);
            }
        }

        std::unordered_map<uint32_t, std::vector<uint32_t>> regions;
        for (uint32_t fi = 0; fi < nf; ++fi) if (touched[fi]) regions[groups.root(fi)].push_back(fi);

        // The first/last old edges identify a shortened chain on both sides.
        // Keep unrelated chains distinct, even when the endpoints match.
        std::unordered_map<EdgeKey, uint64_t, EdgeKeyHash> shortcuts;
        std::vector<uint32_t> source;
        source.reserve(mesh->corners.size());
        auto append = [&](uint32_t ci) {
            source.push_back(ci);
            dst->corners.push_back(mesh->corners[ci]);
        };
        for (uint32_t fi = 0; fi < nf; ++fi) {
            if (groups.root(fi) != fi) continue;
            auto face = mesh->faces[fi];
            auto oldStart = face.cornerStart;
            face.cornerStart = uint32_t(dst->corners.size());
            if (!touched[fi]) {
                for (uint32_t k = 0; k < face.cornerCount; ++k) append(oldStart + k);
                dst->faces.push_back(face);
                continue;
            }

            const auto& region = regions.at(fi);
            std::unordered_map<uint32_t, uint32_t> outgoing;
            uint32_t start = kInvalidIdx;
            for (auto f : region) {
                const auto& previous = mesh->faces[f];
                for (uint32_t k = 0; k < previous.cornerCount; ++k) {
                    const uint32_t ci = previous.cornerStart + k, twin = mesh->cornerTwin[ci];
                    const uint32_t v = mesh->cornerVert[ci];
                    if (twin != kInvalidIdx && groups.root(mesh->cornerFace[twin]) == fi) {
                        if (!selected[v] && !selected[mesh->cornerVert[twin]])
                            return fail(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_EDGE, mesh->corners[ci].edgeID,
                                "The selected vertices surround an edge that is not selected. Select fewer vertices.");
                        continue;
                    }
                    if (!outgoing.emplace(v, ci).second)
                        return fail(PG_ERR_NON_MANIFOLD, PG_DOMAIN_FACE, face.id, "The joined face would touch itself. Select fewer vertices.");
                    if (!selected[v]) start = std::min(start, v);
                }
            }
            if (start == kInvalidIdx) return fail(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, face.id,
                "A face needs at least three vertices. Select fewer.");
            uint32_t current = start;
            std::vector<PGVec3d> points;
            std::vector<uint64_t> chainEdges;
            do {
                auto next = outgoing.find(current);
                if (next == outgoing.end()) return fail(PG_ERR_NON_MANIFOLD, PG_DOMAIN_FACE, face.id,
                    "The joined face would have no closed outline. Select fewer vertices.");
                const auto ci = next->second;
                outgoing.erase(next);
                if (!selected[current]) {
                    append(ci);
                    points.push_back(mesh->vertices[current].position);
                }
                const uint32_t end = mesh->cornerVert[mesh->cornerNext[ci]];
                if (selected[current] || selected[end]) chainEdges.push_back(mesh->corners[ci].edgeID);
                if (selected[current] && !selected[end]) {
                    auto& previous = dst->corners.back();
                    const EdgeKey chain(previous.edgeID, mesh->corners[ci].edgeID);
                    const auto [it, fresh] = shortcuts.try_emplace(chain, dst->nextID);
                    if (fresh) {
                        dst->edges.push_back({dst->allocID(), previous.vertexID, mesh->vertices[end].id, PG_EDGE_NONE});
                        remap.createdEdges.push_back(it->second);
                        for (auto old : chainEdges) remap.edgeRemaps.push_back({old, it->second});
                    }
                    chainEdges.clear();
                    previous.edgeID = it->second;
                }
                current = end;
            } while (current != start);
            if (!outgoing.empty()) return fail(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, face.id,
                "The joined face would have a hole. Select fewer vertices.");
            if (points.size() < 3) return fail(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, face.id,
                "A face needs at least three vertices. Select fewer.");
            if (points.size() > 8192) return fail(PG_ERR_LIMIT_EXCEEDED, PG_DOMAIN_FACE, face.id,
                "The joined face would have too many corners. Select fewer vertices.");
            const auto normal = computeNewellNormal(points);
            face.id = dst->allocID();
            face.cornerCount = uint32_t(points.size());
            for (auto f : region) {
                const auto old = mesh->faces[f].id;
                if (!(dot(normal, pg_mesh_face_normal(mesh, old)) > 0))
                    return fail(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, old, "This would fold a face over. Select fewer vertices.");
                remap.deletedFaces.push_back(old);
                remap.faceRemaps.push_back({old, face.id});
            }
            remap.createdFaces.push_back(face.id);
            dst->faces.push_back(face);
        }
        transferMapLayers(*mesh, *dst, source);
        dst->rebuildTopology();
        if (outRemap) {
            remap.flush(outRemap);
            if (outRemap->edgeRemapCount != remap.edgeRemaps.size() ||
                outRemap->faceRemapCount != remap.faceRemaps.size() ||
                outRemap->deletedVertices.count != vertexCount ||
                outRemap->deletedEdges.count != remap.deletedEdges.size() ||
                outRemap->deletedFaces.count != remap.deletedFaces.size() ||
                outRemap->createdEdges.count != remap.createdEdges.size() ||
                outRemap->createdFaces.count != remap.createdFaces.size()) {
                pg_remap_table_free(outRemap);
                return PG_ERR_OUT_OF_MEMORY;
            }
        }
        auto status = validateAndPublish(dst.release(), outMesh, outDiagnostics);
        if (status != PG_OK && outRemap) pg_remap_table_free(outRemap);
        return status;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
