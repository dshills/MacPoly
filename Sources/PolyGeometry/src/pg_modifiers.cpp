#include "pg_mesh_internal.hpp"
#include <cmath>

using namespace pg;

namespace {

uint64_t countMeshTriangles(const PGMeshOpaque& mesh) {
    uint64_t tris = 0;
    for (const auto& f : mesh.faces) {
        if (f.cornerCount >= 3) tris += (f.cornerCount - 2);
    }
    return tris;
}

uint64_t effectiveLimit(uint64_t maxTriangles) {
    return (maxTriangles == 0) ? kDefaultMaxTriangles : maxTriangles;
}

uint64_t safeMul(uint64_t a, uint64_t b, bool& overflow) {
    if (a == 0 || b == 0) return 0;
    if (a > UINT64_MAX / b) {
        overflow = true;
        return UINT64_MAX;
    }
    return a * b;
}

uint64_t estimateBytes(uint64_t verts, uint64_t faces, uint64_t corners) {
    bool ov = false;
    uint64_t bV = safeMul(verts, sizeof(PGVertexRecord) + 48, ov);
    uint64_t bF = safeMul(faces, sizeof(PGFaceRecord) + 32, ov);
    uint64_t bC = safeMul(corners, sizeof(PGCornerRecord) + 48, ov);
    if (ov || bV > UINT64_MAX - bF || bV + bF > UINT64_MAX - bC) return UINT64_MAX;
    return bV + bF + bC;
}

PGPreflightResult makePreflightError(PGStatus status, const char* msg, uint64_t v = 0, uint64_t f = 0, uint64_t t = 0, uint64_t b = 0) {
    PGPreflightResult r{};
    r.status = status;
    r.estimatedVertices = v;
    r.estimatedFaces = f;
    r.estimatedTriangles = t;
    r.estimatedBytes = b;
    if (msg) std::snprintf(r.message, sizeof(r.message), "%s", msg);
    return r;
}

double axisCoord(const PGVec3d& p, PGAxis axis) {
    switch (axis) {
        case PG_AXIS_X: return p.x;
        case PG_AXIS_Y: return p.y;
        case PG_AXIS_Z: return p.z;
    }
    return p.x;
}

void setAxisCoord(PGVec3d& p, PGAxis axis, double val) {
    switch (axis) {
        case PG_AXIS_X: p.x = val; break;
        case PG_AXIS_Y: p.y = val; break;
        case PG_AXIS_Z: p.z = val; break;
    }
}

PGVec3d mirrorPoint(PGVec3d p, PGAxis axis) {
    switch (axis) {
        case PG_AXIS_X: p.x = -p.x; break;
        case PG_AXIS_Y: p.y = -p.y; break;
        case PG_AXIS_Z: p.z = -p.z; break;
    }
    return p;
}

std::vector<uint64_t> filterBevelEdges(const PGMeshOpaque& mesh, PGBevelFilter filter, double angleRadians) {
    std::vector<uint64_t> out;
    for (uint32_t ei = 0; ei < mesh.edges.size(); ++ei) {
        const auto& ec = mesh.edgeCorners[ei];
        if (ec.size() != 2 || mesh.cornerTwin[ec[0]] == kInvalidIdx) continue;
        const auto& e = mesh.edges[ei];
        if (filter == PG_BEVEL_FILTER_ALL) {
            out.push_back(e.id);
        } else if (filter == PG_BEVEL_FILTER_SHARP) {
            if (e.flags & PG_EDGE_SHARP) out.push_back(e.id);
        } else if (filter == PG_BEVEL_FILTER_ANGLE) {
            uint32_t f0 = mesh.cornerFace[ec[0]];
            uint32_t f1 = mesh.cornerFace[ec[1]];
            PGVec3d n0 = pg_mesh_face_normal(const_cast<PGMeshRef>(&mesh), mesh.faces[f0].id);
            PGVec3d n1 = pg_mesh_face_normal(const_cast<PGMeshRef>(&mesh), mesh.faces[f1].id);
            double d = std::clamp(dot(n0, n1), -1.0, 1.0);
            double ang = std::acos(d);
            if (ang >= angleRadians - 1e-6) {
                out.push_back(e.id);
            }
        }
    }
    return out;
}

} // namespace

// ============================================================================
// Mirror Modifier
// ============================================================================

PGPreflightResult pg_modifier_preflight_mirror(PGMeshRef mesh, PGAxis axis, bool weldCenter, uint64_t maxTriangles) {
    (void)axis; (void)weldCenter;
    if (!mesh) return makePreflightError(PG_ERR_INVALID_ARGUMENT, "Null mesh");
    uint64_t limit = effectiveLimit(maxTriangles);
    uint64_t tris = countMeshTriangles(*mesh);
    bool ov = false;
    uint64_t estV = safeMul(mesh->vertices.size(), 2, ov);
    uint64_t estF = safeMul(mesh->faces.size(), 2, ov);
    uint64_t estT = safeMul(tris, 2, ov);
    uint64_t estC = safeMul(mesh->corners.size(), 2, ov);
    uint64_t estB = estimateBytes(estV, estF, estC);
    if (ov || estT > limit) {
        return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Mirror modifier exceeds triangle limit", estV, estF, estT, estB);
    }
    return makePreflightError(PG_OK, "OK", estV, estF, estT, estB);
}

PGStatus pg_modifier_mirror(
    PGMeshRef mesh,
    PGAxis axis,
    bool weldCenter,
    double weldTolerance,
    bool bisect,
    uint64_t maxTriangles,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!mesh || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    if (mesh->readOnlyPreview) {
        DiagBuilder db;
        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "Cannot apply modifier to read-only preview mesh");
        db.flush(outDiagnostics);
        return PG_ERR_UNSUPPORTED_OPERATION;
    }
    if (!isFinite(weldTolerance) || weldTolerance < 0.0) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_VERTEX, 0, weldTolerance, 0.0, "Invalid weld tolerance");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    auto pre = pg_modifier_preflight_mirror(mesh, axis, weldCenter, maxTriangles);
    if (pre.status != PG_OK) {
        DiagBuilder db;
        db.add(pre.status, PG_DOMAIN_FACE, 0, static_cast<double>(pre.estimatedTriangles), static_cast<double>(effectiveLimit(maxTriangles)), pre.message);
        db.flush(outDiagnostics);
        return pre.status;
    }

    try {
        double wTol = std::max(weldTolerance, 1e-9);
        uint64_t nextID = mesh->nextID;

        // Step 1: Build base half (optionally bisected to coord[axis] >= 0)
        std::vector<PGVertexRecord> baseVerts = mesh->vertices;
        std::unordered_map<uint64_t, PGVec3d> vPos;
        for (const auto& v : baseVerts) vPos[v.id] = v.position;

        std::vector<FaceSpec> baseFaces;
        std::unordered_map<EdgeKey, uint64_t, EdgeKeyHash> clipEdgeVerts;

        if (!bisect) {
            baseFaces.reserve(mesh->faces.size());
            for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
                const auto& f = mesh->faces[fi];
                FaceSpec fs;
                fs.id = f.id;
                fs.materialSlot = f.materialSlot;
                fs.flags = f.flags;
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    const auto& c = mesh->corners[f.cornerStart + k];
                    fs.vertexIDs.push_back(c.vertexID);
                    fs.uvs.push_back(c.uv);
                    fs.cornerFlags.push_back(c.flags & ~static_cast<uint32_t>(PG_CORNER_HAS_SPLIT_NORMAL));
                }
                baseFaces.push_back(std::move(fs));
            }
        } else {
            // Sutherland-Hodgman clip against coord[axis] >= 0
            double clipEps = 1e-9;
            for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
                const auto& f = mesh->faces[fi];
                FaceSpec fs;
                fs.id = f.id;
                fs.materialSlot = f.materialSlot;
                fs.flags = f.flags;

                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    const auto& c0 = mesh->corners[f.cornerStart + k];
                    const auto& c1 = mesh->corners[f.cornerStart + ((k + 1) % f.cornerCount)];
                    const auto& p0 = vPos.at(c0.vertexID);
                    const auto& p1 = vPos.at(c1.vertexID);
                    double d0 = axisCoord(p0, axis);
                    double d1 = axisCoord(p1, axis);
                    bool in0 = d0 >= -clipEps;
                    bool in1 = d1 >= -clipEps;

                    if (in0) {
                        fs.vertexIDs.push_back(c0.vertexID);
                        fs.uvs.push_back(c0.uv);
                        fs.cornerFlags.push_back(c0.flags & ~static_cast<uint32_t>(PG_CORNER_HAS_SPLIT_NORMAL));
                    }
                    if ((in0 && !in1) || (!in0 && in1)) {
                        double denom = d0 - d1;
                        double t = (std::abs(denom) > 1e-15) ? std::clamp(d0 / denom, 0.0, 1.0) : 0.5;
                        EdgeKey ek(c0.vertexID, c1.vertexID);
                        uint64_t clipVID = 0;
                        auto cit = clipEdgeVerts.find(ek);
                        if (cit != clipEdgeVerts.end()) {
                            clipVID = cit->second;
                        } else {
                            PGVec3d cp = lerp(p0, p1, t);
                            setAxisCoord(cp, axis, 0.0);
                            clipVID = nextID++;
                            baseVerts.push_back({clipVID, cp, 0.0f});
                            vPos[clipVID] = cp;
                            clipEdgeVerts[ek] = clipVID;
                        }
                        if (fs.vertexIDs.empty() || fs.vertexIDs.back() != clipVID) {
                            fs.vertexIDs.push_back(clipVID);
                            fs.uvs.push_back(lerpUV(c0.uv, c1.uv, t));
                            fs.cornerFlags.push_back(PG_CORNER_NONE);
                        }
                    }
                }
                if (fs.vertexIDs.size() > 1 && fs.vertexIDs.front() == fs.vertexIDs.back()) {
                    fs.vertexIDs.pop_back();
                    fs.uvs.pop_back();
                    fs.cornerFlags.pop_back();
                }
                if (fs.vertexIDs.size() >= 3) {
                    baseFaces.push_back(std::move(fs));
                }
            }
        }

        // Step 2: Identify centerline vertices for welding
        std::unordered_set<uint64_t> centerVerts;
        if (weldCenter) {
            for (auto& v : baseVerts) {
                if (std::abs(axisCoord(v.position, axis)) <= wTol) {
                    setAxisCoord(v.position, axis, 0.0);
                    vPos[v.id] = v.position;
                    centerVerts.insert(v.id);
                }
            }
        }

        // Step 3: Filter out faces completely ON the mirror plane when weldCenter is true (avoids internal wall / duplicate face)
        std::vector<FaceSpec> activeBaseFaces;
        activeBaseFaces.reserve(baseFaces.size());
        for (auto& fs : baseFaces) {
            if (weldCenter) {
                bool allOnPlane = true;
                for (uint64_t vid : fs.vertexIDs) {
                    if (!centerVerts.count(vid)) { allOnPlane = false; break; }
                }
                if (allOnPlane) continue;
            }
            activeBaseFaces.push_back(std::move(fs));
        }

        // Step 4: Create mirrored vertices & faces
        std::unordered_map<uint64_t, uint64_t> mirrorVertMap;
        std::vector<PGVertexRecord> allVerts = baseVerts;
        for (const auto& v : baseVerts) {
            if (weldCenter && centerVerts.count(v.id)) {
                mirrorVertMap[v.id] = v.id;
            } else {
                uint64_t mid = nextID++;
                PGVertexRecord mv = v;
                mv.id = mid;
                mv.position = mirrorPoint(v.position, axis);
                allVerts.push_back(mv);
                mirrorVertMap[v.id] = mid;
            }
        }

        std::vector<FaceSpec> allFaces;
        allFaces.reserve(activeBaseFaces.size() * 2);
        for (const auto& fs : activeBaseFaces) {
            allFaces.push_back(fs);
        }
        for (const auto& fs : activeBaseFaces) {
            FaceSpec mf;
            mf.id = nextID++;
            mf.materialSlot = fs.materialSlot;
            mf.flags = fs.flags;
            size_t n = fs.vertexIDs.size();
            mf.vertexIDs.reserve(n);
            mf.uvs.reserve(n);
            mf.cornerFlags.reserve(n);
            // Reverse winding for reflection!
            for (size_t k = 0; k < n; ++k) {
                size_t src = n - 1 - k;
                mf.vertexIDs.push_back(mirrorVertMap.at(fs.vertexIDs[src]));
                mf.uvs.push_back(fs.uvs[src]);
                mf.cornerFlags.push_back(fs.cornerFlags[src]);
            }
            allFaces.push_back(std::move(mf));
        }

        auto* candidate = buildMeshFromSpecs(mesh->uuid, nextID, allVerts, allFaces, nullptr, true);
        return validateAndPublish(candidate, outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// Array Modifier
// ============================================================================

PGPreflightResult pg_modifier_preflight_array(PGMeshRef mesh, uint32_t count, uint64_t maxTriangles) {
    if (!mesh || count == 0) return makePreflightError(PG_ERR_INVALID_ARGUMENT, "Invalid mesh or array count == 0");
    if (count > 256) return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Array count exceeds maximum limit of 256", 0, 0, 0, 0);
    uint64_t limit = effectiveLimit(maxTriangles);
    uint64_t tris = countMeshTriangles(*mesh);
    bool ov = false;
    uint64_t estV = safeMul(mesh->vertices.size(), count, ov);
    uint64_t estF = safeMul(mesh->faces.size(), count, ov);
    uint64_t estT = safeMul(tris, count, ov);
    uint64_t estC = safeMul(mesh->corners.size(), count, ov);
    uint64_t estB = estimateBytes(estV, estF, estC);
    if (ov || estT > limit) {
        return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Array modifier exceeds triangle limit", estV, estF, estT, estB);
    }
    return makePreflightError(PG_OK, "OK", estV, estF, estT, estB);
}

PGStatus pg_modifier_array(
    PGMeshRef mesh,
    uint32_t count,
    PGVec3d offset,
    PGVec3d rotationRadians,
    PGVec3d scale,
    uint64_t maxTriangles,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!mesh || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    if (mesh->readOnlyPreview) {
        DiagBuilder db;
        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "Cannot apply modifier to read-only preview mesh");
        db.flush(outDiagnostics);
        return PG_ERR_UNSUPPORTED_OPERATION;
    }
    if (!isFinite(offset) || !isFinite(rotationRadians) || !isFinite(scale)) {
        DiagBuilder db;
        db.add(PG_ERR_NONFINITE, PG_DOMAIN_VERTEX, 0, "Non-finite array modifier parameters");
        db.flush(outDiagnostics);
        return PG_ERR_NONFINITE;
    }
    if (std::abs(scale.x) < 1e-6 || std::abs(scale.y) < 1e-6 || std::abs(scale.z) < 1e-6) {
        DiagBuilder db;
        db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_VERTEX, 0, "Array scale magnitude below 1e-6");
        db.flush(outDiagnostics);
        return PG_ERR_DEGENERATE_GEOMETRY;
    }

    auto pre = pg_modifier_preflight_array(mesh, count, maxTriangles);
    if (pre.status != PG_OK) {
        DiagBuilder db;
        db.add(pre.status, PG_DOMAIN_FACE, 0, static_cast<double>(count), 256.0, pre.message);
        db.flush(outDiagnostics);
        return pre.status;
    }

    try {
        PGMat4d stepMat = mat4Mul(mat4Translate(offset), mat4Mul(mat4RotateEulerXYZ(rotationRadians), mat4Scale(scale)));
        PGMat4d curMat = mat4Identity();

        uint64_t nextID = mesh->nextID;
        std::vector<PGVertexRecord> allVerts;
        allVerts.reserve(mesh->vertices.size() * count);
        std::vector<FaceSpec> allFaces;
        allFaces.reserve(mesh->faces.size() * count);

        for (uint32_t copy = 0; copy < count; ++copy) {
            double det = mat4Det3(curMat);
            if (std::abs(det) < 1e-18 || mat4MinColumnLength(curMat) < 1e-6) {
                DiagBuilder db;
                db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_VERTEX, 0, det, 1e-6, "Cumulative array scale collapsed below tolerance");
                db.flush(outDiagnostics);
                return PG_ERR_DEGENERATE_GEOMETRY;
            }
            bool flip = (det < 0.0);

            std::unordered_map<uint64_t, uint64_t> vMap;
            vMap.reserve(mesh->vertices.size());
            for (const auto& v : mesh->vertices) {
                uint64_t vid = (copy == 0) ? v.id : nextID++;
                PGVertexRecord nv = v;
                nv.id = vid;
                nv.position = (copy == 0) ? v.position : mat4TransformPoint(curMat, v.position);
                allVerts.push_back(nv);
                vMap[v.id] = vid;
            }

            for (const auto& f : mesh->faces) {
                FaceSpec fs;
                fs.id = (copy == 0) ? f.id : nextID++;
                fs.materialSlot = f.materialSlot;
                fs.flags = f.flags;
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    uint32_t src = flip ? (f.cornerCount - 1 - k) : k;
                    const auto& c = mesh->corners[f.cornerStart + src];
                    fs.vertexIDs.push_back(vMap.at(c.vertexID));
                    fs.uvs.push_back(c.uv);
                    fs.cornerFlags.push_back(c.flags & ~static_cast<uint32_t>(PG_CORNER_HAS_SPLIT_NORMAL));
                }
                allFaces.push_back(std::move(fs));
            }
            curMat = mat4Mul(stepMat, curMat);
        }

        auto* candidate = buildMeshFromSpecs(mesh->uuid, nextID, allVerts, allFaces, nullptr, false);
        return validateAndPublish(candidate, outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// Bevel Modifier
// ============================================================================

PGPreflightResult pg_modifier_preflight_bevel(PGMeshRef mesh, uint32_t segments, PGBevelFilter filter, double angleRadians, uint64_t maxTriangles) {
    if (!mesh || segments < 1 || segments > 8) return makePreflightError(PG_ERR_INVALID_ARGUMENT, "Invalid mesh or bevel segments (must be 1..8)");
    uint64_t limit = effectiveLimit(maxTriangles);
    auto edges = filterBevelEdges(*mesh, filter, angleRadians);
    uint64_t baseTris = countMeshTriangles(*mesh);
    bool ov = false;
    uint64_t addQuads = safeMul(edges.size(), segments, ov);
    uint64_t addCornerTris = safeMul(mesh->vertices.size(), static_cast<uint64_t>(segments) * segments, ov);
    uint64_t addTris = safeMul(addQuads, 2, ov);
    if (!ov && addTris <= UINT64_MAX - baseTris) addTris += baseTris; else ov = true;
    if (!ov && addTris <= UINT64_MAX - addCornerTris) addTris += addCornerTris; else ov = true;
    uint64_t estF = mesh->faces.size() + addQuads + addCornerTris;
    uint64_t estV = mesh->vertices.size() + safeMul(edges.size(), segments + 2, ov) * 2;
    uint64_t estB = estimateBytes(estV, estF, estF * 4);
    if (ov || addTris > limit) {
        return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Bevel modifier exceeds triangle limit", estV, estF, addTris, estB);
    }
    return makePreflightError(PG_OK, "OK", estV, estF, addTris, estB);
}

PGStatus pg_modifier_bevel(
    PGMeshRef mesh,
    double width,
    uint32_t segments,
    PGBevelFilter filter,
    double angleRadians,
    uint64_t maxTriangles,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!mesh || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    auto pre = pg_modifier_preflight_bevel(mesh, segments, filter, angleRadians, maxTriangles);
    if (pre.status != PG_OK) {
        DiagBuilder db;
        db.add(pre.status, PG_DOMAIN_EDGE, 0, static_cast<double>(pre.estimatedTriangles), static_cast<double>(effectiveLimit(maxTriangles)), pre.message);
        db.flush(outDiagnostics);
        return pre.status;
    }
    try {
        auto edgeIDs = filterBevelEdges(*mesh, filter, angleRadians);
        if (edgeIDs.empty()) {
            *outMesh = pg_mesh_clone(mesh);
            return PG_OK;
        }
        return pg_mesh_bevel_edges(mesh, edgeIDs.data(), edgeIDs.size(), width, segments, outMesh, nullptr, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// Solidify Modifier
// ============================================================================

PGPreflightResult pg_modifier_preflight_solidify(PGMeshRef mesh, bool createRim, uint64_t maxTriangles) {
    if (!mesh) return makePreflightError(PG_ERR_INVALID_ARGUMENT, "Null mesh");
    uint64_t limit = effectiveLimit(maxTriangles);
    uint64_t bEdges = 0;
    if (createRim) {
        for (uint32_t ei = 0; ei < mesh->edges.size(); ++ei) {
            if (mesh->edgeCorners[ei].size() == 1) bEdges++;
        }
    }
    uint64_t tris = countMeshTriangles(*mesh);
    bool ov = false;
    uint64_t estV = safeMul(mesh->vertices.size(), 2, ov);
    uint64_t estF = safeMul(mesh->faces.size(), 2, ov) + bEdges;
    uint64_t estT = safeMul(tris, 2, ov) + safeMul(bEdges, 2, ov);
    uint64_t estC = safeMul(mesh->corners.size(), 2, ov) + safeMul(bEdges, 4, ov);
    uint64_t estB = estimateBytes(estV, estF, estC);
    if (ov || estT > limit) {
        return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Solidify modifier exceeds triangle limit", estV, estF, estT, estB);
    }
    return makePreflightError(PG_OK, "OK", estV, estF, estT, estB);
}

PGStatus pg_modifier_solidify(
    PGMeshRef mesh,
    double thickness,
    double offset,
    bool createRim,
    uint64_t maxTriangles,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!mesh || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    if (mesh->readOnlyPreview) {
        DiagBuilder db;
        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "Cannot apply modifier to read-only preview mesh");
        db.flush(outDiagnostics);
        return PG_ERR_UNSUPPORTED_OPERATION;
    }
    if (!isFinite(thickness) || !isFinite(offset) || std::abs(thickness) < 1e-9) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, thickness, 1e-9, "Solidify requires non-zero finite thickness");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    auto pre = pg_modifier_preflight_solidify(mesh, createRim, maxTriangles);
    if (pre.status != PG_OK) {
        DiagBuilder db;
        db.add(pre.status, PG_DOMAIN_FACE, 0, static_cast<double>(pre.estimatedTriangles), static_cast<double>(effectiveLimit(maxTriangles)), pre.message);
        db.flush(outDiagnostics);
        return pre.status;
    }

    try {
        auto vNormals = computeVertexNormals(*mesh);
        double outerDist = thickness * 0.5 * (1.0 + offset);
        double innerDist = thickness * 0.5 * (offset - 1.0);
        // Ensure outer is on +normal side and inner is on -normal side if thickness > 0; if thickness < 0 flip shells
        bool swapShells = (thickness < 0.0);
        if (swapShells) std::swap(outerDist, innerDist);

        uint64_t nextID = mesh->nextID;
        std::vector<PGVertexRecord> verts;
        verts.reserve(mesh->vertices.size() * 2);

        std::unordered_map<uint64_t, uint64_t> innerMap;
        innerMap.reserve(mesh->vertices.size());

        for (size_t i = 0; i < mesh->vertices.size(); ++i) {
            PGVertexRecord vOut = mesh->vertices[i];
            vOut.position = add(vOut.position, mul(vNormals[i], outerDist));
            verts.push_back(vOut);

            uint64_t inID = nextID++;
            PGVertexRecord vIn = mesh->vertices[i];
            vIn.id = inID;
            vIn.position = add(vIn.position, mul(vNormals[i], innerDist));
            verts.push_back(vIn);
            innerMap[vOut.id] = inID;
        }

        std::vector<FaceSpec> faces;
        faces.reserve(mesh->faces.size() * 2 + mesh->edges.size());

        // Outer faces (original winding)
        for (const auto& f : mesh->faces) {
            FaceSpec fs;
            fs.id = f.id;
            fs.materialSlot = f.materialSlot;
            fs.flags = f.flags;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                const auto& c = mesh->corners[f.cornerStart + k];
                fs.vertexIDs.push_back(c.vertexID);
                fs.uvs.push_back(c.uv);
                fs.cornerFlags.push_back(c.flags & ~static_cast<uint32_t>(PG_CORNER_HAS_SPLIT_NORMAL));
            }
            faces.push_back(std::move(fs));
        }

        // Inner faces (reversed winding)
        for (const auto& f : mesh->faces) {
            FaceSpec fs;
            fs.id = nextID++;
            fs.materialSlot = f.materialSlot;
            fs.flags = f.flags;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                uint32_t src = f.cornerCount - 1 - k;
                const auto& c = mesh->corners[f.cornerStart + src];
                fs.vertexIDs.push_back(innerMap.at(c.vertexID));
                fs.uvs.push_back(c.uv);
                fs.cornerFlags.push_back(c.flags & ~static_cast<uint32_t>(PG_CORNER_HAS_SPLIT_NORMAL));
            }
            faces.push_back(std::move(fs));
        }

        // Rim quads on open boundary edges
        if (createRim) {
            for (uint32_t ei = 0; ei < mesh->edges.size(); ++ei) {
                const auto& ec = mesh->edgeCorners[ei];
                if (ec.size() != 1) continue;
                uint32_t c0 = ec[0];
                uint32_t c1 = mesh->cornerNext[c0];
                uint32_t fi = mesh->cornerFace[c0];
                uint64_t v0Out = mesh->corners[c0].vertexID;
                uint64_t v1Out = mesh->corners[c1].vertexID;
                uint64_t v0In = innerMap.at(v0Out);
                uint64_t v1In = innerMap.at(v1Out);

                FaceSpec rim;
                rim.id = nextID++;
                rim.materialSlot = mesh->faces[fi].materialSlot;
                rim.flags = mesh->faces[fi].flags;
                // Winding (v1Out, v0Out, v0In, v1In) opposes outer (v0Out->v1Out) and inner (v1In->v0In)!
                rim.vertexIDs = {v1Out, v0Out, v0In, v1In};
                rim.uvs = {mesh->corners[c1].uv, mesh->corners[c0].uv, mesh->corners[c0].uv, mesh->corners[c1].uv};
                rim.cornerFlags = {PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE};
                faces.push_back(std::move(rim));
            }
        }

        auto* candidate = buildMeshFromSpecs(mesh->uuid, nextID, verts, faces, nullptr, false);
        return validateAndPublish(candidate, outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// Catmull-Clark Subdivision Modifier
// ============================================================================

PGPreflightResult pg_modifier_preflight_subdivide(PGMeshRef mesh, uint32_t levels, uint64_t maxTriangles) {
    if (!mesh) return makePreflightError(PG_ERR_INVALID_ARGUMENT, "Null mesh");
    if (levels > 3) return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Subdivision levels capped at 3");
    uint64_t limit = effectiveLimit(maxTriangles);

    if (levels == 0) {
        uint64_t tris = countMeshTriangles(*mesh);
        uint64_t bytes = estimateBytes(mesh->vertices.size(), mesh->faces.size(), mesh->corners.size());
        if (tris > limit) return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Mesh already exceeds triangle limit", mesh->vertices.size(), mesh->faces.size(), tris, bytes);
        return makePreflightError(PG_OK, "OK", mesh->vertices.size(), mesh->faces.size(), tris, bytes);
    }

    // Level 1 turns every face into cornerCount quads -> totalCorners quads!
    // Each subsequent level multiplies quad count by 4.
    bool ov = false;
    uint64_t estFaces = mesh->corners.size();
    uint64_t estVerts = mesh->vertices.size() + mesh->edges.size() + mesh->faces.size();
    uint64_t estEdges = safeMul(mesh->edges.size(), 2, ov) + mesh->corners.size();

    for (uint32_t l = 1; l < levels; ++l) {
        uint64_t nextFaces = safeMul(estFaces, 4, ov);
        uint64_t nextVerts = estVerts + estEdges + estFaces;
        uint64_t nextEdges = safeMul(estEdges, 2, ov) + safeMul(estFaces, 4, ov);
        estFaces = nextFaces;
        estVerts = nextVerts;
        estEdges = nextEdges;
    }

    uint64_t estTris = safeMul(estFaces, 2, ov);
    uint64_t estCorners = safeMul(estFaces, 4, ov);
    uint64_t estBytes = estimateBytes(estVerts, estFaces, estCorners);

    if (ov || estTris > limit) {
        return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Catmull-Clark subdivision exceeds triangle limit", estVerts, estFaces, estTris, estBytes);
    }
    return makePreflightError(PG_OK, "OK", estVerts, estFaces, estTris, estBytes);
}

namespace {

PGMeshOpaque* catmullClarkOnce(const PGMeshOpaque& src, bool preserveBoundaries) {
    size_t nv = src.vertices.size();
    size_t ne = src.edges.size();
    size_t nf = src.faces.size();

    uint64_t nextID = src.nextID;
    std::vector<PGVertexRecord> outVerts;
    outVerts.reserve(nv + ne + nf);

    // 1. Face points
    std::vector<PGVec3d> facePts(nf, {0, 0, 0});
    std::vector<float> faceMasks(nf, 0.0f);
    std::vector<uint64_t> facePtID(nf, 0);
    std::vector<PGVec2f> faceCenterUV(nf, {0.0f, 0.0f});

    for (size_t fi = 0; fi < nf; ++fi) {
        const auto& f = src.faces[fi];
        PGVec3d sumP{0, 0, 0};
        double sumU = 0.0, sumV = 0.0;
        float sumM = 0.0f;
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            const auto& c = src.corners[f.cornerStart + k];
            const auto& v = src.vertices[src.vertIndex.at(c.vertexID)];
            sumP = add(sumP, v.position);
            sumM += v.mask;
            sumU += c.uv.x;
            sumV += c.uv.y;
        }
        double inv = 1.0 / static_cast<double>(f.cornerCount);
        facePts[fi] = mul(sumP, inv);
        faceMasks[fi] = sumM * static_cast<float>(inv);
        faceCenterUV[fi] = {static_cast<float>(sumU * inv), static_cast<float>(sumV * inv)};
    }

    // 2. Edge points and midpoints
    std::vector<PGVec3d> edgeMids(ne);
    std::vector<PGVec3d> edgePts(ne);
    std::vector<float> edgeMasks(ne);
    std::vector<uint8_t> edgeIsBoundary(ne, 0);
    std::vector<uint64_t> edgePtID(ne, 0);

    for (size_t ei = 0; ei < ne; ++ei) {
        const auto& e = src.edges[ei];
        const auto& v0 = src.vertices[src.vertIndex.at(e.v0)];
        const auto& v1 = src.vertices[src.vertIndex.at(e.v1)];
        edgeMids[ei] = lerp(v0.position, v1.position, 0.5);
        edgeMasks[ei] = 0.5f * (v0.mask + v1.mask);

        const auto& ec = src.edgeCorners[ei];
        if (ec.size() == 2) {
            uint32_t f0 = src.cornerFace[ec[0]];
            uint32_t f1 = src.cornerFace[ec[1]];
            edgePts[ei] = mul(add(add(v0.position, v1.position), add(facePts[f0], facePts[f1])), 0.25);
        } else {
            edgeIsBoundary[ei] = 1;
            edgePts[ei] = edgeMids[ei];
        }
    }

    // 3. Updated original vertices
    std::vector<uint64_t> origVertID(nv);
    for (size_t vi = 0; vi < nv; ++vi) {
        const auto& v = src.vertices[vi];
        origVertID[vi] = v.id;

        std::vector<uint32_t> bNeighbors;
        for (uint32_t ei : src.vertexEdges[vi]) {
            if (edgeIsBoundary[ei]) {
                const auto& e = src.edges[ei];
                uint64_t otherID = (e.v0 == v.id) ? e.v1 : e.v0;
                bNeighbors.push_back(src.vertIndex.at(otherID));
            }
        }

        PGVec3d newPos = v.position;
        if (!bNeighbors.empty()) {
            if (preserveBoundaries) {
                if (bNeighbors.size() == 2) {
                    // Cubic B-spline boundary crease: 3/4 * P + 1/8 * (B0 + B1)
                    newPos = add(mul(v.position, 0.75),
                                 mul(add(src.vertices[bNeighbors[0]].position,
                                         src.vertices[bNeighbors[1]].position), 0.125));
                } else {
                    // Corner / dart stays pinned
                    newPos = v.position;
                }
            } else {
                // Non-preserving boundary: midpoint average of boundary neighbors
                PGVec3d avg{0, 0, 0};
                for (uint32_t nb : bNeighbors) avg = add(avg, src.vertices[nb].position);
                avg = mul(avg, 1.0 / static_cast<double>(bNeighbors.size()));
                newPos = lerp(v.position, avg, 0.25);
            }
        } else {
            // Interior vertex
            size_t nFaces = src.vertexCorners[vi].size();
            size_t nEdges = src.vertexEdges[vi].size();
            if (nFaces > 0 && nEdges > 0) {
                PGVec3d F{0, 0, 0};
                for (uint32_t ci : src.vertexCorners[vi]) {
                    F = add(F, facePts[src.cornerFace[ci]]);
                }
                F = mul(F, 1.0 / static_cast<double>(nFaces));

                PGVec3d R{0, 0, 0};
                for (uint32_t ei : src.vertexEdges[vi]) {
                    R = add(R, edgeMids[ei]);
                }
                R = mul(R, 1.0 / static_cast<double>(nEdges));

                double n = static_cast<double>(nFaces);
                newPos = mul(add(add(F, mul(R, 2.0)), mul(v.position, n - 3.0)), 1.0 / n);
            }
        }
        outVerts.push_back({v.id, newPos, v.mask});
    }

    // Add edge point vertices & propagate edge flags to child half-edges
    std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash> preservedEdges;
    preservedEdges.reserve(ne * 2);
    for (size_t ei = 0; ei < ne; ++ei) {
        uint64_t eid = nextID++;
        edgePtID[ei] = eid;
        outVerts.push_back({eid, edgePts[ei], edgeMasks[ei]});
        if (src.edges[ei].flags != PG_EDGE_NONE) {
            preservedEdges[EdgeKey(src.edges[ei].v0, eid)] = {nextID++, src.edges[ei].flags};
            preservedEdges[EdgeKey(src.edges[ei].v1, eid)] = {nextID++, src.edges[ei].flags};
        }
    }

    // Add face point vertices
    for (size_t fi = 0; fi < nf; ++fi) {
        uint64_t fid = nextID++;
        facePtID[fi] = fid;
        outVerts.push_back({fid, facePts[fi], faceMasks[fi]});
    }

    // 4. Emit child quads: one per corner of src
    std::vector<FaceSpec> outFaces;
    outFaces.reserve(src.corners.size());
    for (size_t fi = 0; fi < nf; ++fi) {
        const auto& f = src.faces[fi];
        uint64_t fpID = facePtID[fi];
        PGVec2f fUV = faceCenterUV[fi];

        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            uint32_t cCurr = f.cornerStart + k;
            uint32_t cNext = f.cornerStart + ((k + 1) % f.cornerCount);
            uint32_t cPrev = f.cornerStart + ((k + f.cornerCount - 1) % f.cornerCount);

            uint64_t vID = src.corners[cCurr].vertexID;
            uint32_t eNextIdx = src.edgeIndex.at(src.corners[cCurr].edgeID);
            uint32_t ePrevIdx = src.edgeIndex.at(src.corners[cPrev].edgeID);

            PGVec2f uvCurr = src.corners[cCurr].uv;
            PGVec2f uvNext = lerpUV(uvCurr, src.corners[cNext].uv, 0.5);
            PGVec2f uvPrev = lerpUV(uvCurr, src.corners[cPrev].uv, 0.5);

            FaceSpec qf;
            qf.id = nextID++;
            qf.materialSlot = f.materialSlot;
            qf.flags = f.flags;
            qf.vertexIDs = {vID, edgePtID[eNextIdx], fpID, edgePtID[ePrevIdx]};
            qf.uvs = {uvCurr, uvNext, fUV, uvPrev};
            qf.cornerFlags = {PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE};
            outFaces.push_back(std::move(qf));
        }
    }

    return buildMeshFromSpecs(src.uuid, nextID, outVerts, outFaces, &preservedEdges, false);
}

} // namespace

PGStatus pg_modifier_subdivide(
    PGMeshRef mesh,
    uint32_t levels,
    bool preserveBoundaries,
    uint64_t maxTriangles,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!mesh || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    if (mesh->readOnlyPreview) {
        DiagBuilder db;
        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "Cannot apply modifier to read-only preview mesh");
        db.flush(outDiagnostics);
        return PG_ERR_UNSUPPORTED_OPERATION;
    }

    auto pre = pg_modifier_preflight_subdivide(mesh, levels, maxTriangles);
    if (pre.status != PG_OK) {
        DiagBuilder db;
        db.add(pre.status, PG_DOMAIN_FACE, 0, static_cast<double>(pre.estimatedTriangles), static_cast<double>(effectiveLimit(maxTriangles)), pre.message);
        db.flush(outDiagnostics);
        return pre.status;
    }

    if (levels == 0) {
        *outMesh = pg_mesh_clone(mesh);
        return PG_OK;
    }

    try {
        PGMeshOpaque* cur = pg_mesh_clone(mesh);
        for (uint32_t l = 0; l < levels; ++l) {
            PGMeshOpaque* next = catmullClarkOnce(*cur, preserveBoundaries);
            pg_mesh_release(cur);
            cur = next;
        }
        return validateAndPublish(cur, outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
