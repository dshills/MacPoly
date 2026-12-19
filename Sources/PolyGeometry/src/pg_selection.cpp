#include "pg_mesh_internal.hpp"
#include <queue>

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

} // namespace

PGStatus pg_mesh_select_grow(PGMeshRef mesh, PGDomain domain, const uint64_t* inputIDs, size_t count, PGIDList* outIDs) {
    if (!mesh || !outIDs) return PG_ERR_INVALID_ARGUMENT;
    try {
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
        auto sel = collectValidInput(*mesh, domain, inputIDs, count);
        std::vector<uint64_t> res;

        if (domain == PG_DOMAIN_VERTEX) {
            for (uint64_t vid : sel) {
                uint32_t vi = mesh->vertIndex.at(vid);
                bool allNeighborsSelected = !mesh->vertexEdges[vi].empty();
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
        } else if (domain == PG_DOMAIN_EDGE) {
            for (uint64_t eid : sel) {
                const auto& e = mesh->edges[mesh->edgeIndex.at(eid)];
                uint64_t verts[2] = {e.v0, e.v1};
                bool interior = true;
                for (uint64_t vid : verts) {
                    uint32_t vi = mesh->vertIndex.at(vid);
                    for (uint32_t nei : mesh->vertexEdges[vi]) {
                        if (sel.find(mesh->edges[nei].id) == sel.end()) {
                            interior = false;
                            break;
                        }
                    }
                    if (!interior) break;
                }
                if (interior) res.push_back(eid);
            }
        } else if (domain == PG_DOMAIN_FACE) {
            for (uint64_t fid : sel) {
                const auto& f = mesh->faces[mesh->faceIndex.at(fid)];
                bool interior = true;
                for (uint32_t k = 0; k < f.cornerCount && interior; ++k) {
                    uint32_t vi = mesh->vertIndex.at(mesh->corners[f.cornerStart + k].vertexID);
                    for (uint32_t ci : mesh->vertexCorners[vi]) {
                        uint32_t nfi = mesh->cornerFace[ci];
                        if (nfi != kInvalidIdx && sel.find(mesh->faces[nfi].id) == sel.end()) {
                            interior = false;
                            break;
                        }
                    }
                }
                if (interior) res.push_back(fid);
            }
        } else if (domain == PG_DOMAIN_CORNER) {
            for (uint64_t cid : sel) {
                uint32_t ci = mesh->cornerIndex.at(cid);
                uint32_t fi = mesh->cornerFace[ci];
                if (fi == kInvalidIdx) continue;
                const auto& f = mesh->faces[fi];
                bool allInFace = true;
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    if (sel.find(mesh->corners[f.cornerStart + k].id) == sel.end()) {
                        allInFace = false;
                        break;
                    }
                }
                if (allInFace) res.push_back(cid);
            }
        }

        *outIDs = makeSortedUniqueIDList(std::move(res));
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

PGStatus pg_mesh_select_connected(PGMeshRef mesh, PGDomain domain, const uint64_t* inputIDs, size_t count, PGIDList* outIDs) {
    if (!mesh || !outIDs) return PG_ERR_INVALID_ARGUMENT;
    try {
        auto sel = collectValidInput(*mesh, domain, inputIDs, count);
        std::unordered_set<uint32_t> seedVerts;

        if (domain == PG_DOMAIN_VERTEX) {
            for (uint64_t id : sel) seedVerts.insert(mesh->vertIndex.at(id));
        } else if (domain == PG_DOMAIN_EDGE) {
            for (uint64_t id : sel) {
                const auto& e = mesh->edges[mesh->edgeIndex.at(id)];
                seedVerts.insert(mesh->vertIndex.at(e.v0));
                seedVerts.insert(mesh->vertIndex.at(e.v1));
            }
        } else if (domain == PG_DOMAIN_FACE) {
            for (uint64_t id : sel) {
                const auto& f = mesh->faces[mesh->faceIndex.at(id)];
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    seedVerts.insert(mesh->vertIndex.at(mesh->corners[f.cornerStart + k].vertexID));
                }
            }
        } else if (domain == PG_DOMAIN_CORNER) {
            for (uint64_t id : sel) {
                uint32_t ci = mesh->cornerIndex.at(id);
                seedVerts.insert(mesh->vertIndex.at(mesh->corners[ci].vertexID));
            }
        }

        // BFS over vertex-edge graph to find all connected vertices
        std::vector<uint8_t> visV(mesh->vertices.size(), 0);
        std::queue<uint32_t> q;
        for (uint32_t vi : seedVerts) {
            if (!visV[vi]) {
                visV[vi] = 1;
                q.push(vi);
            }
        }
        while (!q.empty()) {
            uint32_t u = q.front(); q.pop();
            for (uint32_t ei : mesh->vertexEdges[u]) {
                const auto& e = mesh->edges[ei];
                uint32_t v0 = mesh->vertIndex.at(e.v0);
                uint32_t v1 = mesh->vertIndex.at(e.v1);
                uint32_t nb = (v0 == u) ? v1 : v0;
                if (!visV[nb]) {
                    visV[nb] = 1;
                    q.push(nb);
                }
            }
        }

        std::vector<uint64_t> res;
        if (domain == PG_DOMAIN_VERTEX) {
            for (uint32_t vi = 0; vi < mesh->vertices.size(); ++vi) {
                if (visV[vi]) res.push_back(mesh->vertices[vi].id);
            }
        } else if (domain == PG_DOMAIN_EDGE) {
            for (const auto& e : mesh->edges) {
                if (visV[mesh->vertIndex.at(e.v0)] && visV[mesh->vertIndex.at(e.v1)]) {
                    res.push_back(e.id);
                }
            }
        } else if (domain == PG_DOMAIN_FACE) {
            for (const auto& f : mesh->faces) {
                if (f.cornerCount > 0 && visV[mesh->vertIndex.at(mesh->corners[f.cornerStart].vertexID)]) {
                    res.push_back(f.id);
                }
            }
        } else if (domain == PG_DOMAIN_CORNER) {
            for (const auto& c : mesh->corners) {
                if (visV[mesh->vertIndex.at(c.vertexID)]) {
                    res.push_back(c.id);
                }
            }
        }

        *outIDs = makeSortedUniqueIDList(std::move(res));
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
