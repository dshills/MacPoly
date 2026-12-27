#include "pg_mesh_internal.hpp"

using namespace pg;

namespace {

std::unordered_set<uint64_t> collectValidInput(const PGMeshOpaque& mesh, PGDomain domain, const uint64_t* ids, size_t count) {
    std::unordered_set<uint64_t> out;
    if (!ids) return out;
    for (size_t i = 0; i < count; ++i) {
        uint64_t id = ids[i];
        bool ok = false;
        switch (domain) {
            case PG_DOMAIN_VERTEX: ok = mesh.vertIndex.count(id) > 0; break;
            case PG_DOMAIN_EDGE:   ok = mesh.edgeIndex.count(id) > 0; break;
            case PG_DOMAIN_FACE:   ok = mesh.faceIndex.count(id) > 0; break;
            case PG_DOMAIN_CORNER: ok = mesh.cornerIndex.count(id) > 0; break;
        }
        if (ok) out.insert(id);
    }
    return out;
}

// Dense face and edge selections are often contiguous runs in mesh order.
// Check that hint against the actual ID, falling back to the mesh index for
// arbitrary ordering, gaps, duplicate IDs, and deleted elements.
template<class Records>
std::vector<uint8_t> selectionMask(const Records& records, const PGFlatIDMap& index,
                                   const uint64_t* ids, size_t count) {
    std::vector<uint8_t> mask(records.size());
    size_t cursor = 0;
    for (size_t i = 0; i < count; ++i) {
        if (cursor == records.size() || records[cursor].id != ids[i]) {
            const auto it = index.find(ids[i]);
            if (it == index.end()) continue;
            cursor = it->second;
        }
        mask[cursor++] = 1;
    }
    return mask;
}

// Each record is emitted at most once. Mesh order need not be ID order.
template<class Records>
PGIDList selectedIDs(const Records& records, const std::vector<uint8_t>& mask) {
    std::vector<uint64_t> ids;
    ids.reserve(std::count(mask.begin(), mask.end(), uint8_t(1)));
    for (size_t i = 0; i < records.size(); ++i)
        if (mask[i]) ids.push_back(records[i].id);
    if (!std::is_sorted(ids.begin(), ids.end())) std::sort(ids.begin(), ids.end());
    return makeIDList(ids);
}

// Grow and shrink both visit the boundary between selected and unselected
// records. Visit each incident group once, even at a high-valence vertex.
// Read only the original mask so a change cannot spread across two rings.
template<class Records, class Index>
PGIDList adjustGroups(const Records& records, const PGFlatIDMap& index, const PGAdjacency& groups,
                      Index element, const uint64_t* ids, size_t count, bool grow) {
    const auto mask = selectionMask(records, index, ids, count);
    auto result = mask;
    for (size_t v = 0; v < groups.size(); ++v) {
        const auto group = groups[v];
        for (auto member : group) {
            const uint32_t idx = element(member);
            if (idx == kInvalidIdx || mask[idx] != grow) continue;
            for (auto other : group) {
                const uint32_t oidx = element(other);
                if (oidx != kInvalidIdx) result[oidx] = grow;
            }
            break;
        }
    }
    return selectedIDs(records, result);
}

bool dense(size_t count, size_t total) {
    // For small selections the sparse traversal avoids scanning unrelated geometry.
    return count >= 64 && count >= total / 32;
}

bool adjustDense(const PGMeshOpaque& mesh, PGDomain domain, const uint64_t* ids,
                 size_t count, bool grow, PGIDList* out) {
    if (!ids) return false;
    if (domain == PG_DOMAIN_FACE && dense(count, mesh.faces.size())) {
        *out = adjustGroups(mesh.faces, mesh.faceIndex, mesh.vertexCorners,
                            [&](uint32_t c) { return mesh.cornerFace[c]; }, ids, count, grow);
    } else if (domain == PG_DOMAIN_EDGE && dense(count, mesh.edges.size())) {
        *out = adjustGroups(mesh.edges, mesh.edgeIndex, mesh.vertexEdges,
                            [](uint32_t e) { return e; }, ids, count, grow);
    } else if (domain == PG_DOMAIN_VERTEX && dense(count, mesh.vertices.size())) {
        const auto mask = selectionMask(mesh.vertices, mesh.vertIndex, ids, count);
        auto result = mask;
        const uint64_t firstID = mesh.vertices.empty() ? 0 : mesh.vertices.front().id;
        auto vertOf = [&](uint64_t vid) -> uint32_t {
            const uint64_t i = vid - firstID;
            if (i < mesh.vertices.size() && mesh.vertices[i].id == vid) return static_cast<uint32_t>(i);
            auto it = mesh.vertIndex.find(vid);
            return it == mesh.vertIndex.end() ? kInvalidIdx : it->second;
        };
        for (const auto& e : mesh.edges) {
            const uint32_t v0 = vertOf(e.v0), v1 = vertOf(e.v1);
            if (v0 == kInvalidIdx || v1 == kInvalidIdx) continue;
            if (grow) {
                if (mask[v0]) result[v1] = 1;
                if (mask[v1]) result[v0] = 1;
            } else {
                if (!mask[v0]) result[v1] = 0;
                if (!mask[v1]) result[v0] = 0;
            }
        }
        *out = selectedIDs(mesh.vertices, result);
    } else {
        return false;
    }
    return true;
}

} // namespace

PGStatus pg_mesh_select_grow(PGMeshRef mesh, PGDomain domain, const uint64_t* inputIDs, size_t count, PGIDList* outIDs) {
    if (!mesh || !outIDs) return PG_ERR_INVALID_ARGUMENT;
    try {
        if (adjustDense(*mesh, domain, inputIDs, count, true, outIDs)) return PG_OK;
        auto sel = collectValidInput(*mesh, domain, inputIDs, count);
        std::unordered_set<uint64_t> res = sel;

        if (domain == PG_DOMAIN_VERTEX) {
            for (uint64_t vid : sel) {
                uint32_t vi = mesh->vertIndex.at(vid);
                for (uint32_t ei : mesh->vertexEdges[vi]) {
                    const auto& e = mesh->edges[ei];
                    res.insert(e.v0);
                    res.insert(e.v1);
                }
            }
        } else if (domain == PG_DOMAIN_EDGE) {
            std::unordered_set<uint64_t> touchedVerts;
            for (uint64_t eid : sel) {
                const auto& e = mesh->edges[mesh->edgeIndex.at(eid)];
                touchedVerts.insert(e.v0);
                touchedVerts.insert(e.v1);
            }
            for (uint64_t vid : touchedVerts) {
                uint32_t vi = mesh->vertIndex.at(vid);
                for (uint32_t ei : mesh->vertexEdges[vi]) {
                    res.insert(mesh->edges[ei].id);
                }
            }
        } else if (domain == PG_DOMAIN_FACE) {
            std::unordered_set<uint64_t> touchedVerts;
            for (uint64_t fid : sel) {
                const auto& f = mesh->faces[mesh->faceIndex.at(fid)];
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    touchedVerts.insert(mesh->corners[f.cornerStart + k].vertexID);
                }
            }
            for (uint64_t vid : touchedVerts) {
                uint32_t vi = mesh->vertIndex.at(vid);
                for (uint32_t ci : mesh->vertexCorners[vi]) {
                    uint32_t fi = mesh->cornerFace[ci];
                    if (fi != kInvalidIdx) res.insert(mesh->faces[fi].id);
                }
            }
        } else if (domain == PG_DOMAIN_CORNER) {
            for (uint64_t cid : sel) {
                uint32_t ci = mesh->cornerIndex.at(cid);
                uint32_t fi = mesh->cornerFace[ci];
                if (fi != kInvalidIdx) {
                    const auto& f = mesh->faces[fi];
                    for (uint32_t k = 0; k < f.cornerCount; ++k) {
                        res.insert(mesh->corners[f.cornerStart + k].id);
                    }
                }
            }
        }

        std::vector<uint64_t> vec(res.begin(), res.end());
        *outIDs = makeSortedUniqueIDList(std::move(vec));
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

PGStatus pg_mesh_select_shrink(PGMeshRef mesh, PGDomain domain, const uint64_t* inputIDs, size_t count, PGIDList* outIDs) {
    if (!mesh || !outIDs) return PG_ERR_INVALID_ARGUMENT;
    try {
        if (adjustDense(*mesh, domain, inputIDs, count, false, outIDs)) return PG_OK;
        auto sel = collectValidInput(*mesh, domain, inputIDs, count);
        std::vector<uint64_t> res;

        if (domain == PG_DOMAIN_VERTEX) {
            for (uint64_t vid : sel) {
                uint32_t vi = mesh->vertIndex.at(vid);
                // A loose vertex has no unselected neighbor, just as in the dense path.
                bool allNeighborsSelected = true;
                for (uint32_t ei : mesh->vertexEdges[vi]) {
                    const auto& e = mesh->edges[ei];
                    uint64_t other = (e.v0 == vid) ? e.v1 : e.v0;
                    if (sel.find(other) == sel.end()) {
                        allNeighborsSelected = false;
                        break;
                    }
                }
                if (allNeighborsSelected) res.push_back(vid);
            }
        } else if (domain == PG_DOMAIN_EDGE || domain == PG_DOMAIN_FACE) {
            // Sparse selections can include an entire fan on a very large mesh.
            // Test each touched vertex once, even if thousands of faces use it.
            std::unordered_map<uint32_t, bool> interior;
            auto surrounded = [&](uint64_t vertexID) {
                const auto v = mesh->vertIndex.at(vertexID);
                auto [it, fresh] = interior.try_emplace(v, true);
                if (!fresh) return it->second;
                if (domain == PG_DOMAIN_EDGE) {
                    for (auto e : mesh->vertexEdges[v]) {
                        if (!sel.count(mesh->edges[e].id)) return it->second = false;
                    }
                } else {
                    for (auto c : mesh->vertexCorners[v]) {
                        const auto f = mesh->cornerFace[c];
                        if (f != kInvalidIdx && !sel.count(mesh->faces[f].id)) return it->second = false;
                    }
                }
                return true;
            };
            for (uint64_t id : sel) {
                if (domain == PG_DOMAIN_EDGE) {
                    const auto& e = mesh->edges[mesh->edgeIndex.at(id)];
                    if (surrounded(e.v0) && surrounded(e.v1)) res.push_back(id);
                } else {
                    const auto& f = mesh->faces[mesh->faceIndex.at(id)];
                    uint32_t k = 0;
                    while (k < f.cornerCount && surrounded(mesh->corners[f.cornerStart + k].vertexID)) ++k;
                    if (k == f.cornerCount) res.push_back(id);
                }
            }
        } else if (domain == PG_DOMAIN_CORNER) {
            // A polygon contributes either its whole loop or no corners.
            std::unordered_set<uint32_t> visited;
            for (uint64_t cid : sel) {
                const auto fi = mesh->cornerFace[mesh->cornerIndex.at(cid)];
                if (fi == kInvalidIdx || !visited.insert(fi).second) continue;
                const auto& f = mesh->faces[fi];
                const size_t before = res.size();
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    const auto id = mesh->corners[f.cornerStart + k].id;
                    if (!sel.count(id)) {
                        res.resize(before);
                        break;
                    }
                    res.push_back(id);
                }
            }
        }

        *outIDs = makeSortedUniqueIDList(std::move(res));
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

PGStatus pg_mesh_select_topology(PGMeshRef mesh, PGDomain domain, PGTopologyQuery query,
                                 double threshold, PGIDList* outIDs) {
    if (!mesh || !outIDs || !std::isfinite(threshold)) return PG_ERR_INVALID_ARGUMENT;
    try {
        std::vector<uint64_t> result;
        switch (query) {
        case PG_QUERY_NON_MANIFOLD:
            if (domain == PG_DOMAIN_EDGE) {
                for (size_t i = 0; i < mesh->edges.size(); ++i) {
                    auto uses = mesh->edgeCorners[i];
                    if (uses.size() != 2 || mesh->cornerTwin[uses[0]] == kInvalidIdx)
                        result.push_back(mesh->edges[i].id);
                }
            } else if (domain == PG_DOMAIN_VERTEX) {
                for (size_t i = 0; i < mesh->vertices.size(); ++i) {
                    const auto fan = mesh->vertexCorners[i];
                    // One closed ring must visit every face exactly once.
                    // Comparing valence also catches loose wires at a closed fan.
                    bool valid = !fan.empty() && fan.size() == mesh->vertexEdges[i].size();
                    if (valid) {
                        uint32_t current = fan[0];
                        size_t visited = 0;
                        do {
                            current = mesh->cornerTwin.at(mesh->cornerPrev.at(current));
                            if (current == kInvalidIdx) break;
                            ++visited;
                        } while (current != fan[0] && visited < fan.size());
                        valid = visited == fan.size() && current == fan[0];
                    }
                    if (!valid) result.push_back(mesh->vertices[i].id);
                }
            } else return PG_ERR_INVALID_ARGUMENT;
            break;
        case PG_QUERY_LOOSE:
            if (domain == PG_DOMAIN_VERTEX) {
                for (size_t i = 0; i < mesh->vertices.size(); ++i)
                    if (mesh->vertexEdges[i].empty()) result.push_back(mesh->vertices[i].id);
            } else if (domain == PG_DOMAIN_EDGE) {
                for (size_t i = 0; i < mesh->edges.size(); ++i)
                    if (mesh->edgeCorners[i].empty()) result.push_back(mesh->edges[i].id);
            } else if (domain == PG_DOMAIN_FACE) {
                for (const auto& f : mesh->faces) {
                    bool isolated = true;
                    for (uint32_t j = 0; j < f.cornerCount; ++j) {
                        const auto e = mesh->edgeIndex.at(mesh->corners[f.cornerStart + j].edgeID);
                        if (mesh->edgeCorners[e].size() != 1) { isolated = false; break; }
                    }
                    if (isolated) result.push_back(f.id);
                }
            } else return PG_ERR_INVALID_ARGUMENT;
            break;
        case PG_QUERY_SHARP: {
            if (domain != PG_DOMAIN_EDGE || threshold < 0 || threshold > std::acos(-1.0))
                return PG_ERR_INVALID_ARGUMENT;
            const double limit = std::cos(threshold);
            std::vector<PGVec3d> normals;
            normals.reserve(mesh->faces.size());
            std::vector<PGVec3d> points;
            for (const auto& f : mesh->faces) {
                points.clear();
                for (uint32_t j = 0; j < f.cornerCount; ++j)
                    points.push_back(mesh->vertices.at(mesh->cornerVert.at(f.cornerStart + j)).position);
                normals.push_back(computeNewellNormal(points));
            }
            for (size_t i = 0; i < mesh->edges.size(); ++i) {
                const auto uses = mesh->edgeCorners[i];
                if (uses.size() != 2) continue;
                const auto a = normals.at(mesh->cornerFace.at(uses[0])), b = normals.at(mesh->cornerFace.at(uses[1]));
                if (dot(a,b) < limit - 1e-14) result.push_back(mesh->edges[i].id);
            }
            break;
        }
        case PG_QUERY_SIDES_EQUAL: case PG_QUERY_SIDES_NOT_EQUAL:
        case PG_QUERY_SIDES_LESS: case PG_QUERY_SIDES_GREATER:
            if (domain != PG_DOMAIN_FACE || threshold < 3 || threshold > UINT32_MAX || std::floor(threshold) != threshold)
                return PG_ERR_INVALID_ARGUMENT;
            for (const auto& f : mesh->faces) {
                const auto n = f.cornerCount;
                if ((query == PG_QUERY_SIDES_EQUAL && n == threshold) ||
                    (query == PG_QUERY_SIDES_NOT_EQUAL && n != threshold) ||
                    (query == PG_QUERY_SIDES_LESS && n < threshold) ||
                    (query == PG_QUERY_SIDES_GREATER && n > threshold)) result.push_back(f.id);
            }
            break;
        default: return PG_ERR_INVALID_ARGUMENT;
        }
        *outIDs = makeSortedUniqueIDList(std::move(result));
        return PG_OK;
    } catch (const std::out_of_range&) {
        return PG_ERR_TOPOLOGY_INVARIANT;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

PGStatus pg_mesh_select_connected(PGMeshRef mesh, PGDomain domain, const uint64_t* inputIDs, size_t count, PGIDList* outIDs) {
    if (!mesh || !outIDs) return PG_ERR_INVALID_ARGUMENT;
    try {
        const size_t nv = mesh->vertices.size();
        std::vector<uint8_t> visited(nv, 0);
        std::vector<uint32_t> pending;
        pending.reserve(nv);
        auto visit = [&](uint32_t v) {
            if (visited[v]) return;
            visited[v] = 1;
            pending.push_back(v);
        };
        // On generated meshes, vertex IDs often follow record order. Check once up front.
        const uint64_t firstID = nv ? mesh->vertices.front().id : 0;
        bool contiguous = nv > 0;
        for (size_t i = 0; i < nv; ++i) {
            if (mesh->vertices[i].id != firstID + i) { contiguous = false; break; }
        }
        auto vertex = [&](uint64_t id) -> uint32_t {
            if (contiguous) return static_cast<uint32_t>(id - firstID);
            const auto i = id - firstID;
            if (i < nv && mesh->vertices[i].id == id) return static_cast<uint32_t>(i);
            return mesh->vertIndex.at(id);
        };
        auto cornerVertex = [&](size_t c) -> uint32_t {
            const uint32_t v = mesh->cornerVert[c];
            return v == kInvalidIdx ? vertex(mesh->corners[c].vertexID) : v;
        };
        const PGFlatIDMap* index = nullptr;
        switch (domain) {
            case PG_DOMAIN_VERTEX: index = &mesh->vertIndex; break;
            case PG_DOMAIN_EDGE: index = &mesh->edgeIndex; break;
            case PG_DOMAIN_FACE: index = &mesh->faceIndex; break;
            case PG_DOMAIN_CORNER: index = &mesh->cornerIndex; break;
        }
        for (size_t i = 0; index && inputIDs && i < count; ++i) {
            const auto it = index->find(inputIDs[i]);
            if (it == index->end()) continue;
            const auto n = it->second;
            if (domain == PG_DOMAIN_VERTEX) visit(n);
            else if (domain == PG_DOMAIN_EDGE) {
                visit(vertex(mesh->edges[n].v0));
                visit(vertex(mesh->edges[n].v1));
            } else if (domain == PG_DOMAIN_FACE) {
                const auto& f = mesh->faces[n];
                for (uint32_t k = 0; k < f.cornerCount; ++k) visit(cornerVertex(f.cornerStart + k));
            } else visit(cornerVertex(n));
        }

        if (pending.empty()) {
            *outIDs = {nullptr, 0};
            return PG_OK;
        }

        // Traverse the vertex graph, including loose edges.
        const auto* edgesData = mesh->edges.data();
        const auto* vertsData = mesh->vertices.data();
        size_t head = 0;
        if (contiguous) {
            while (head < pending.size()) {
                const uint32_t u = pending[head++];
                const uint64_t id = firstID + u;
                for (uint32_t ei : mesh->vertexEdges[u]) {
                    const auto& e = edgesData[ei];
                    const uint32_t nb = static_cast<uint32_t>((e.v0 == id ? e.v1 : e.v0) - firstID);
                    if (!visited[nb]) {
                        visited[nb] = 1;
                        pending.push_back(nb);
                    }
                }
            }
        } else {
            while (head < pending.size()) {
                const uint32_t u = pending[head++];
                const uint64_t id = vertsData[u].id;
                for (uint32_t ei : mesh->vertexEdges[u]) {
                    const auto& e = edgesData[ei];
                    const uint32_t nb = vertex(e.v0 == id ? e.v1 : e.v0);
                    if (!visited[nb]) {
                        visited[nb] = 1;
                        pending.push_back(nb);
                    }
                }
            }
        }

        // Fast path: if every vertex in the mesh was reached, every non-empty face/edge/corner is selected.
        if (pending.size() == nv) {
            if (domain == PG_DOMAIN_VERTEX) {
                *outIDs = selectedIDs(mesh->vertices, visited);
                return PG_OK;
            } else if (domain == PG_DOMAIN_FACE) {
                std::vector<uint64_t> ids;
                ids.reserve(mesh->faces.size());
                for (const auto& f : mesh->faces) if (f.cornerCount) ids.push_back(f.id);
                if (!std::is_sorted(ids.begin(), ids.end())) std::sort(ids.begin(), ids.end());
                *outIDs = makeIDList(ids);
                return PG_OK;
            } else if (domain == PG_DOMAIN_EDGE) {
                std::vector<uint64_t> ids;
                ids.reserve(mesh->edges.size());
                for (const auto& e : mesh->edges) ids.push_back(e.id);
                if (!std::is_sorted(ids.begin(), ids.end())) std::sort(ids.begin(), ids.end());
                *outIDs = makeIDList(ids);
                return PG_OK;
            }
        }

        if (domain == PG_DOMAIN_VERTEX) {
            *outIDs = selectedIDs(mesh->vertices, visited);
        } else if (domain == PG_DOMAIN_EDGE) {
            // A completed traversal reaches either both endpoints or neither.
            std::vector<uint8_t> result(mesh->edges.size());
            for (size_t i = 0; i < result.size(); ++i)
                result[i] = visited[vertex(mesh->edges[i].v0)];
            *outIDs = selectedIDs(mesh->edges, result);
        } else if (domain == PG_DOMAIN_FACE) {
            std::vector<uint8_t> result(mesh->faces.size());
            for (size_t i = 0; i < result.size(); ++i) {
                const auto& f = mesh->faces[i];
                if (f.cornerCount) result[i] = visited[cornerVertex(f.cornerStart)];
            }
            *outIDs = selectedIDs(mesh->faces, result);
        } else if (domain == PG_DOMAIN_CORNER) {
            std::vector<uint8_t> result(mesh->corners.size());
            for (size_t i = 0; i < result.size(); ++i)
                result[i] = visited[cornerVertex(i)];
            *outIDs = selectedIDs(mesh->corners, result);
        } else {
            *outIDs = {nullptr, 0};
        }
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

PGStatus pg_mesh_select_loop(PGMeshRef mesh, uint64_t startEdgeID, PGIDList* outEdgeIDs) {
    if (!mesh || !outEdgeIDs) return PG_ERR_INVALID_ARGUMENT;
    auto eit = mesh->edgeIndex.find(startEdgeID);
    if (eit == mesh->edgeIndex.end()) return PG_ERR_INVALID_ARGUMENT;

    try {
        std::vector<uint64_t> loop;
        std::unordered_set<uint64_t> visited;
        loop.push_back(startEdgeID);
        visited.insert(startEdgeID);

        // Traverse a quad edge loop in one direction starting from edge ei arriving at vertex vid
        auto stepVertex = [&](uint32_t ei, uint64_t vid) -> uint32_t {
            uint32_t vi = mesh->vertIndex.at(vid);
            const auto& ec = mesh->edgeCorners[ei];
            bool isBoundaryEdge = (ec.size() == 1);

            if (isBoundaryEdge) {
                // Walk along boundary if valence == 3 (1 interior edge) or 2 (corner)
                // Stop at non-boundary or pole with valence != 3
                if (mesh->vertexEdges[vi].size() != 3) return kInvalidIdx;
                for (uint32_t nei : mesh->vertexEdges[vi]) {
                    if (nei == ei) continue;
                    if (mesh->edgeCorners[nei].size() == 1) return nei;
                }
                return kInvalidIdx;
            }

            // Interior edge: require valence 4 and all incident faces quads
            if (mesh->vertexEdges[vi].size() != 4) return kInvalidIdx;

            // Find the 2 faces adjacent to edge ei
            std::unordered_set<uint32_t> adjFaces;
            for (uint32_t ci : ec) {
                uint32_t fi = mesh->cornerFace[ci];
                if (fi == kInvalidIdx || mesh->faces[fi].cornerCount != 4) return kInvalidIdx;
                adjFaces.insert(fi);
            }

            // Verify all incident faces around vertex vi are quads
            for (uint32_t ci : mesh->vertexCorners[vi]) {
                uint32_t fi = mesh->cornerFace[ci];
                if (fi == kInvalidIdx || mesh->faces[fi].cornerCount != 4) return kInvalidIdx;
            }

            // Opposite edge at valence-4 vertex is the unique incident edge that does NOT belong to either face in adjFaces
            for (uint32_t nei : mesh->vertexEdges[vi]) {
                if (nei == ei) continue;
                bool touchesAdj = false;
                for (uint32_t ci : mesh->edgeCorners[nei]) {
                    if (adjFaces.count(mesh->cornerFace[ci])) {
                        touchesAdj = true;
                        break;
                    }
                }
                if (!touchesAdj) return nei;
            }
            return kInvalidIdx;
        };

        auto walkDir = [&](uint32_t startEi, uint64_t nextVertID) {
            uint32_t curEi = startEi;
            uint64_t curVid = nextVertID;
            while (true) {
                uint32_t nextEi = stepVertex(curEi, curVid);
                if (nextEi == kInvalidIdx) break;
                uint64_t nextEID = mesh->edges[nextEi].id;
                if (!visited.insert(nextEID).second) break;
                loop.push_back(nextEID);
                const auto& ne = mesh->edges[nextEi];
                curVid = (ne.v0 == curVid) ? ne.v1 : ne.v0;
                curEi = nextEi;
            }
        };

        uint32_t startEi = eit->second;
        const auto& startE = mesh->edges[startEi];
        walkDir(startEi, startE.v1);
        walkDir(startEi, startE.v0);

        *outEdgeIDs = makeIDList(loop);
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

PGStatus pg_mesh_select_ring(PGMeshRef mesh, uint64_t startEdgeID, PGIDList* outEdgeIDs) {
    if (!mesh || !outEdgeIDs) return PG_ERR_INVALID_ARGUMENT;
    auto eit = mesh->edgeIndex.find(startEdgeID);
    if (eit == mesh->edgeIndex.end()) return PG_ERR_INVALID_ARGUMENT;

    try {
        std::vector<uint64_t> ring;
        std::unordered_set<uint64_t> visited;
        ring.push_back(startEdgeID);
        visited.insert(startEdgeID);

        auto walkAcrossCorner = [&](uint32_t startCorner) {
            uint32_t ci = startCorner;
            while (ci != kInvalidIdx) {
                uint32_t fi = mesh->cornerFace[ci];
                if (fi == kInvalidIdx) break;
                const auto& f = mesh->faces[fi];
                if (f.cornerCount != 4) break;
                // Opposite corner in quad is +2
                uint32_t localIdx = ci - f.cornerStart;
                uint32_t oppCorner = f.cornerStart + ((localIdx + 2) % 4);
                uint64_t oppEdgeID = mesh->corners[oppCorner].edgeID;
                if (!visited.insert(oppEdgeID).second) break;
                ring.push_back(oppEdgeID);
                ci = mesh->cornerTwin[oppCorner];
            }
        };

        const auto& ec = mesh->edgeCorners[eit->second];
        for (uint32_t ci : ec) {
            walkAcrossCorner(ci);
        }

        *outEdgeIDs = makeIDList(ring);
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

PGStatus pg_mesh_select_by_material(PGMeshRef mesh, uint32_t materialSlot, PGIDList* outFaceIDs) {
    if (!mesh || !outFaceIDs) return PG_ERR_INVALID_ARGUMENT;
    try {
        std::vector<uint64_t> ids;
        for (const auto& f : mesh->faces) {
            if (f.materialSlot == materialSlot) {
                ids.push_back(f.id);
            }
        }
        *outFaceIDs = makeSortedUniqueIDList(std::move(ids));
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

PGStatus pg_mesh_convert_selection(
    PGMeshRef mesh,
    PGDomain fromDomain,
    const uint64_t* inputIDs,
    size_t count,
    PGDomain toDomain,
    PGIDList* outIDs
) {
    if (!mesh || !outIDs) return PG_ERR_INVALID_ARGUMENT;
    try {
        if (inputIDs && fromDomain != toDomain) {
            auto vertOf = [&](uint64_t vid) -> uint32_t {
                const uint64_t firstID = mesh->vertices.empty() ? 0 : mesh->vertices.front().id;
                const uint64_t i = vid - firstID;
                if (i < mesh->vertices.size() && mesh->vertices[i].id == vid) return static_cast<uint32_t>(i);
                auto it = mesh->vertIndex.find(vid);
                return it == mesh->vertIndex.end() ? kInvalidIdx : it->second;
            };
            if (fromDomain == PG_DOMAIN_FACE && toDomain == PG_DOMAIN_EDGE && dense(count, mesh->faces.size())) {
                const auto mask = selectionMask(mesh->faces, mesh->faceIndex, inputIDs, count);
                std::vector<uint8_t> result(mesh->edges.size(), 0);
                for (size_t i = 0; i < mesh->edges.size(); ++i) {
                    for (auto c : mesh->edgeCorners[i]) {
                        const uint32_t fi = mesh->cornerFace[c];
                        if (fi != kInvalidIdx && mask[fi]) {
                            result[i] = 1;
                            break;
                        }
                    }
                }
                *outIDs = selectedIDs(mesh->edges, result);
                return PG_OK;
            }
            const bool isDense =
                (fromDomain == PG_DOMAIN_VERTEX && dense(count, mesh->vertices.size())) ||
                (fromDomain == PG_DOMAIN_EDGE && dense(count, mesh->edges.size())) ||
                (fromDomain == PG_DOMAIN_FACE && dense(count, mesh->faces.size())) ||
                (fromDomain == PG_DOMAIN_CORNER && dense(count, mesh->corners.size()));
            if (isDense) {
                std::vector<uint8_t> vMask(mesh->vertices.size(), 0);
                std::vector<uint8_t> fMask;
                if (fromDomain == PG_DOMAIN_VERTEX) {
                    vMask = selectionMask(mesh->vertices, mesh->vertIndex, inputIDs, count);
                } else if (fromDomain == PG_DOMAIN_EDGE) {
                    for (size_t i = 0; i < count; ++i) {
                        auto it = mesh->edgeIndex.find(inputIDs[i]);
                        if (it == mesh->edgeIndex.end()) continue;
                        const auto& e = mesh->edges[it->second];
                        const uint32_t v0 = vertOf(e.v0), v1 = vertOf(e.v1);
                        if (v0 != kInvalidIdx) vMask[v0] = 1;
                        if (v1 != kInvalidIdx) vMask[v1] = 1;
                    }
                } else if (fromDomain == PG_DOMAIN_FACE) {
                    const bool hasCV = mesh->cornerVert.size() == mesh->corners.size();
                    for (size_t i = 0; i < count; ++i) {
                        auto it = mesh->faceIndex.find(inputIDs[i]);
                        if (it == mesh->faceIndex.end()) continue;
                        const auto& f = mesh->faces[it->second];
                        for (uint32_t k = 0; k < f.cornerCount; ++k) {
                            const uint32_t ci = f.cornerStart + k;
                            const uint32_t vi = hasCV ? mesh->cornerVert[ci] : vertOf(mesh->corners[ci].vertexID);
                            if (vi != kInvalidIdx) vMask[vi] = 1;
                        }
                    }
                } else if (fromDomain == PG_DOMAIN_CORNER) {
                    const bool hasCV = mesh->cornerVert.size() == mesh->corners.size();
                    if (toDomain == PG_DOMAIN_FACE) fMask.assign(mesh->faces.size(), 0);
                    for (size_t i = 0; i < count; ++i) {
                        auto it = mesh->cornerIndex.find(inputIDs[i]);
                        if (it == mesh->cornerIndex.end()) continue;
                        const uint32_t ci = it->second;
                        const uint32_t vi = hasCV ? mesh->cornerVert[ci] : vertOf(mesh->corners[ci].vertexID);
                        if (vi != kInvalidIdx) vMask[vi] = 1;
                        if (!fMask.empty()) {
                            const uint32_t fi = mesh->cornerFace[ci];
                            if (fi != kInvalidIdx) fMask[fi] = 1;
                        }
                    }
                }
                if (toDomain == PG_DOMAIN_VERTEX) {
                    *outIDs = selectedIDs(mesh->vertices, vMask);
                    return PG_OK;
                } else if (toDomain == PG_DOMAIN_EDGE) {
                    std::vector<uint8_t> eMask(mesh->edges.size(), 0);
                    for (size_t i = 0; i < mesh->edges.size(); ++i) {
                        const auto& e = mesh->edges[i];
                        const uint32_t v0 = vertOf(e.v0), v1 = vertOf(e.v1);
                        if (v0 != kInvalidIdx && v1 != kInvalidIdx && vMask[v0] && vMask[v1]) eMask[i] = 1;
                    }
                    *outIDs = selectedIDs(mesh->edges, eMask);
                    return PG_OK;
                } else if (toDomain == PG_DOMAIN_FACE) {
                    if (fromDomain == PG_DOMAIN_CORNER) {
                        *outIDs = selectedIDs(mesh->faces, fMask);
                        return PG_OK;
                    }
                    const bool hasCV = mesh->cornerVert.size() == mesh->corners.size();
                    std::vector<uint8_t> result(mesh->faces.size(), 0);
                    for (size_t fi = 0; fi < mesh->faces.size(); ++fi) {
                        const auto& f = mesh->faces[fi];
                        if (f.cornerCount == 0) continue;
                        bool allIn = true;
                        for (uint32_t k = 0; k < f.cornerCount; ++k) {
                            const uint32_t ci = f.cornerStart + k;
                            const uint32_t vi = hasCV ? mesh->cornerVert[ci] : vertOf(mesh->corners[ci].vertexID);
                            if (vi == kInvalidIdx || !vMask[vi]) { allIn = false; break; }
                        }
                        if (allIn) result[fi] = 1;
                    }
                    *outIDs = selectedIDs(mesh->faces, result);
                    return PG_OK;
                }
            }
        }
        auto sel = collectValidInput(*mesh, fromDomain, inputIDs, count);
        if (fromDomain == toDomain) {
            std::vector<uint64_t> vec(sel.begin(), sel.end());
            *outIDs = makeSortedUniqueIDList(std::move(vec));
            return PG_OK;
        }

        // Collect selected vertices first (canonical bridge)
        std::unordered_set<uint64_t> verts;
        std::unordered_set<uint64_t> faces;

        if (fromDomain == PG_DOMAIN_VERTEX) {
            verts = sel;
        } else if (fromDomain == PG_DOMAIN_EDGE) {
            for (uint64_t eid : sel) {
                const auto& e = mesh->edges[mesh->edgeIndex.at(eid)];
                verts.insert(e.v0);
                verts.insert(e.v1);
            }
        } else if (fromDomain == PG_DOMAIN_FACE) {
            faces = sel;
            for (uint64_t fid : sel) {
                const auto& f = mesh->faces[mesh->faceIndex.at(fid)];
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    verts.insert(mesh->corners[f.cornerStart + k].vertexID);
                }
            }
        } else if (fromDomain == PG_DOMAIN_CORNER) {
            for (uint64_t cid : sel) {
                uint32_t ci = mesh->cornerIndex.at(cid);
                verts.insert(mesh->corners[ci].vertexID);
                uint32_t fi = mesh->cornerFace[ci];
                if (fi != kInvalidIdx) faces.insert(mesh->faces[fi].id);
            }
        }

        std::vector<uint64_t> res;
        if (toDomain == PG_DOMAIN_VERTEX) {
            res.assign(verts.begin(), verts.end());
        } else if (toDomain == PG_DOMAIN_EDGE) {
            if (fromDomain == PG_DOMAIN_FACE) {
                for (uint64_t fid : faces) {
                    const auto& f = mesh->faces[mesh->faceIndex.at(fid)];
                    for (uint32_t k = 0; k < f.cornerCount; ++k) {
                        res.push_back(mesh->corners[f.cornerStart + k].edgeID);
                    }
                }
            } else {
                // Edges whose both endpoints are in verts
                for (const auto& e : mesh->edges) {
                    if (verts.count(e.v0) && verts.count(e.v1)) {
                        res.push_back(e.id);
                    }
                }
            }
        } else if (toDomain == PG_DOMAIN_FACE) {
            if (fromDomain == PG_DOMAIN_CORNER) {
                res.assign(faces.begin(), faces.end());
            } else {
                // Faces whose vertices are all in verts
                for (const auto& f : mesh->faces) {
                    bool allIn = true;
                    for (uint32_t k = 0; k < f.cornerCount; ++k) {
                        if (!verts.count(mesh->corners[f.cornerStart + k].vertexID)) {
                            allIn = false;
                            break;
                        }
                    }
                    if (allIn) res.push_back(f.id);
                }
            }
        } else if (toDomain == PG_DOMAIN_CORNER) {
            if (fromDomain == PG_DOMAIN_FACE) {
                for (uint64_t fid : faces) {
                    const auto& f = mesh->faces[mesh->faceIndex.at(fid)];
                    for (uint32_t k = 0; k < f.cornerCount; ++k) {
                        res.push_back(mesh->corners[f.cornerStart + k].id);
                    }
                }
            } else {
                for (const auto& c : mesh->corners) {
                    if (verts.count(c.vertexID)) res.push_back(c.id);
                }
            }
        }

        *outIDs = makeSortedUniqueIDList(std::move(res));
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}
