#include "pg_uv_internal.hpp"
#include <cmath>
#include <numeric>
#include <queue>

using namespace pg;

// Partition all faces of mesh into UV islands (faces connected across non-seam edges with continuous UVs)
std::vector<IslandData> pg::computeUVIslands(const PGMeshOpaque& mesh, bool useUVContinuity) {
    size_t nf = mesh.faces.size();
    std::vector<uint8_t> visited(nf, 0);
    std::vector<IslandData> islands;
    
    for (uint32_t seed = 0; seed < nf; ++seed) {
        if (visited[seed]) continue;
        IslandData isl;
        std::queue<uint32_t> q;
        visited[seed] = 1;
        q.push(seed);

        while (!q.empty()) {
            uint32_t fi = q.front(); q.pop();
            isl.faceIndices.push_back(fi);
            const auto& f = mesh.faces[fi];
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                uint32_t ci = f.cornerStart + k;
                const auto& c = mesh.corners[ci];
                isl.cornerIndices.push_back(ci);
                isl.minU = std::min(isl.minU, static_cast<double>(c.uv.x));
                isl.minV = std::min(isl.minV, static_cast<double>(c.uv.y));
                isl.maxU = std::max(isl.maxU, static_cast<double>(c.uv.x));
                isl.maxV = std::max(isl.maxV, static_cast<double>(c.uv.y));
                if (c.flags & PG_CORNER_UV_PINNED) isl.pinned = true;

                uint32_t tw = mesh.cornerTwin[ci];
                if (tw == kInvalidIdx) continue;
                uint32_t ei = mesh.edgeIndex.at(c.edgeID);
                if (mesh.edges[ei].flags & PG_EDGE_SEAM) continue;

                uint32_t nbF = mesh.cornerFace[tw];
                if (nbF == kInvalidIdx || visited[nbF]) continue;

                if (useUVContinuity) {
                    uint32_t ciNext = mesh.cornerNext[ci];
                    uint32_t twNext = mesh.cornerNext[tw];
                    // Twin reverses endpoints: c.vertex == twNext.vertex, ciNext.vertex == tw.vertex
                    if (!uvClose(mesh.corners[ci].uv, mesh.corners[twNext].uv) ||
                        !uvClose(mesh.corners[ciNext].uv, mesh.corners[tw].uv)) {
                        continue;
                    }
                }
                visited[nbF] = 1;
                q.push(nbF);
            }
        }
        std::sort(isl.faceIndices.begin(), isl.faceIndices.end());
        std::sort(isl.cornerIndices.begin(), isl.cornerIndices.end());
        islands.push_back(std::move(isl));
    }
    return islands;
}

namespace {

bool checkUVEditable(PGMeshRef mesh, PGDiagnosticList* outDiag) {
    if (!mesh) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_CORNER, 0, "Null mesh");
        db.flush(outDiag);
        return false;
    }
    if (mesh->readOnlyPreview) {
        DiagBuilder db;
        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_CORNER, 0, "Read-only preview mesh cannot be UV-edited");
        db.flush(outDiag);
        return false;
    }
    return true;
}

std::vector<uint32_t> resolveTargetFaces(const PGMeshOpaque& mesh, const uint64_t* faceIDs, size_t faceCount) {
    std::vector<uint32_t> out;
    if (!faceIDs || faceCount == 0) {
        out.resize(mesh.faces.size());
        std::iota(out.begin(), out.end(), 0u);
        return out;
    }
    std::unordered_set<uint32_t> seen;
    for (size_t i = 0; i < faceCount; ++i) {
        auto it = mesh.faceIndex.find(faceIDs[i]);
        if (it != mesh.faceIndex.end() && seen.insert(it->second).second) {
            out.push_back(it->second);
        }
    }
    return out;
}

// Signed UV area under top-left (0,0) convention (+U right, +V down):
// Positive means unflipped upright orientation matching CCW 3D winding!
double signedFaceUVAreaTopLeft(const PGMeshOpaque& mesh, const PGFaceRecord& f) {
    if (f.cornerCount < 3) return 0.0;
    double sum = 0.0;
    for (uint32_t k = 0; k < f.cornerCount; ++k) {
        const auto& a = mesh.corners[f.cornerStart + k].uv;
        const auto& b = mesh.corners[f.cornerStart + ((k + 1) % f.cornerCount)].uv;
        sum += static_cast<double>(a.x) * static_cast<double>(b.y) -
               static_cast<double>(b.x) * static_cast<double>(a.y);
    }
    return -0.5 * sum;
}

// Sparse linear system row for LSCM (at most 6 entries)
struct SparseRow {
    uint32_t cols[6]{};
    double vals[6]{};
    uint8_t len{0};
    double rhs{0.0};

    void add(uint32_t c, double v) {
        for (uint8_t i = 0; i < len; ++i) {
            if (cols[i] == c) { vals[i] += v; return; }
        }
        if (len < 6) {
            cols[len] = c;
            vals[len] = v;
            len++;
        }
    }
};

// Solve least-squares min ||A x - b||^2 via Jacobi-Preconditioned Conjugate Gradient on normal equations (A^T A x = A^T b)
bool solveNormalEquationsPCG(
    const std::vector<SparseRow>& rows,
    size_t numVars,
    std::vector<double>& x
) {
    if (numVars == 0) return true;
    x.assign(numVars, 0.0);

    // Build A^T b and diagonal of A^T A
    std::vector<double> b(numVars, 0.0);
    std::vector<double> diag(numVars, 0.0);
    for (const auto& row : rows) {
        for (uint8_t i = 0; i < row.len; ++i) {
            uint32_t c = row.cols[i];
            double v = row.vals[i];
            b[c] += v * row.rhs;
            diag[c] += v * v;
        }
    }

    // Singularity check: any unconstrained variable with zero diagonal
    std::vector<double> invDiag(numVars, 0.0);
    for (size_t i = 0; i < numVars; ++i) {
        if (!std::isfinite(diag[i]) || diag[i] < 1e-14) return false;
        invDiag[i] = 1.0 / diag[i];
    }

    auto applyAtA = [&](const std::vector<double>& v, std::vector<double>& out) {
        std::fill(out.begin(), out.end(), 0.0);
        for (const auto& row : rows) {
            double dotRv = 0.0;
            for (uint8_t i = 0; i < row.len; ++i) dotRv += row.vals[i] * v[row.cols[i]];
            for (uint8_t i = 0; i < row.len; ++i) out[row.cols[i]] += row.vals[i] * dotRv;
        }
    };

    std::vector<double> r = b; // since x = 0 initially
    std::vector<double> z(numVars), p(numVars), Ap(numVars);
    double rz = 0.0;
    double bNorm = 0.0;
    for (size_t i = 0; i < numVars; ++i) {
        z[i] = invDiag[i] * r[i];
        p[i] = z[i];
        rz += r[i] * z[i];
        bNorm += b[i] * b[i];
    }
    bNorm = std::sqrt(bNorm);
    if (bNorm < 1e-15) return true;

    size_t maxIter = std::max<size_t>(500, numVars * 4);
    for (size_t iter = 0; iter < maxIter; ++iter) {
        applyAtA(p, Ap);
        double pAp = 0.0;
        for (size_t i = 0; i < numVars; ++i) pAp += p[i] * Ap[i];
        if (!std::isfinite(pAp) || pAp <= 1e-30) break;
        double alpha = rz / pAp;

        double rNorm2 = 0.0;
        for (size_t i = 0; i < numVars; ++i) {
            x[i] += alpha * p[i];
            r[i] -= alpha * Ap[i];
            rNorm2 += r[i] * r[i];
        }
        if (!std::isfinite(rNorm2)) return false;
        if (std::sqrt(rNorm2) <= 1e-9 * std::max(1.0, bNorm)) break;

        double rzNew = 0.0;
        for (size_t i = 0; i < numVars; ++i) {
            z[i] = invDiag[i] * r[i];
            rzNew += r[i] * z[i];
        }
        if (rz <= 1e-30) break;
        double beta = rzNew / rz;
        for (size_t i = 0; i < numVars; ++i) {
            p[i] = z[i] + beta * p[i];
        }
        rz = rzNew;
    }

    for (double v : x) {
        if (!std::isfinite(v)) return false;
    }
    return true;
}

// 2D rectangle for MaxRects packing
struct Rect2D {
    double x0, y0, x1, y1;
    double w() const { return x1 - x0; }
    double h() const { return y1 - y0; }
    bool overlaps(const Rect2D& o, double eps = 1e-9) const {
        return (x0 < o.x1 - eps && x1 > o.x0 + eps && y0 < o.y1 - eps && y1 > o.y0 + eps);
    }
    bool contains(const Rect2D& o, double eps = 1e-9) const {
        return o.x0 >= x0 - eps && o.y0 >= y0 - eps && o.x1 <= x1 + eps && o.y1 <= y1 + eps;
    }
};

void subtractObstacle(std::vector<Rect2D>& freeRects, const Rect2D& obs) {
    std::vector<Rect2D> next;
    std::vector<uint8_t> untouched;
    next.reserve(freeRects.size() + 8);
    untouched.reserve(freeRects.size() + 8);
    constexpr double kMinDim = 1e-9;
    for (const auto& r : freeRects) {
        untouched.resize(next.size(), 0);
        if (!r.overlaps(obs)) {
            next.push_back(r);
            untouched.push_back(1);
            continue;
        }
        if (obs.x0 > r.x0 + kMinDim) next.push_back({r.x0, r.y0, obs.x0, r.y1});
        if (obs.x1 < r.x1 - kMinDim) next.push_back({obs.x1, r.y0, r.x1, r.y1});
        if (obs.y0 > r.y0 + kMinDim) next.push_back({r.x0, r.y0, r.x1, obs.y0});
        if (obs.y1 < r.y1 - kMinDim) next.push_back({r.x0, obs.y1, r.x1, r.y1});
    }
    untouched.resize(next.size(), 0);
    // Prune redundant rectangles contained inside another. The list was pruned before, and the new ones are parts of old
    // ones, so nothing can contain a rectangle that did not change.
    std::vector<Rect2D> pruned;
    pruned.reserve(next.size());
    for (size_t i = 0; i < next.size(); ++i) {
        bool contained = false;
        for (size_t j = 0; j < next.size() && !untouched[i]; ++j) {
            if (i == j) continue;
            if (next[j].contains(next[i])) {
                if (next[i].contains(next[j]) && j > i) continue;
                contained = true;
                break;
            }
        }
        if (!contained) pruned.push_back(next[i]);
    }
    freeRects = std::move(pruned);
}

} // namespace

// ============================================================================
// Projections: Planar, Box, Cylindrical
// ============================================================================

PGStatus pg_uv_project_planar(
    PGMeshRef mesh,
    const uint64_t* faceIDs,
    size_t faceCount,
    PGAxis axis,
    double scale,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkUVEditable(mesh, outDiagnostics) || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    if (!isFinite(scale) || scale <= 1e-9) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_CORNER, 0, scale, 1e-9, "Projection scale must be positive");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    try {
        auto targets = resolveTargetFaces(*mesh, faceIDs, faceCount);
        PGMeshRef copy = pg_mesh_clone(mesh);
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        if (targets.empty()) { *outMesh = copy; return PG_OK; }

        double minU = 1e30, maxU = -1e30, minV = 1e30, maxV = -1e30;
        auto mapAxis = [&](const PGVec3d& p) -> Vec2d {
            switch (axis) {
                case PG_AXIS_X: return {p.z, -p.y}; // top-left: +V down (-Y)
                case PG_AXIS_Y: return {p.x, p.z};  // top-left: +U=+X, +V=+Z
                case PG_AXIS_Z: return {p.x, -p.y}; // top-left: +U=+X, +V=-Y
            }
            return {p.x, -p.y};
        };

        for (uint32_t fi : targets) {
            const auto& f = copy->faces[fi];
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                const auto& pos = copy->vertices[copy->vertIndex.at(copy->corners[f.cornerStart + k].vertexID)].position;
                Vec2d uv = mapAxis(pos);
                minU = std::min(minU, uv.x); maxU = std::max(maxU, uv.x);
                minV = std::min(minV, uv.y); maxV = std::max(maxV, uv.y);
            }
        }
        double span = std::max({maxU - minU, maxV - minV, 1e-6});
        for (uint32_t fi : targets) {
            const auto& f = copy->faces[fi];
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                auto& c = copy->corners[f.cornerStart + k];
                const auto& pos = copy->vertices[copy->vertIndex.at(c.vertexID)].position;
                Vec2d uv = mapAxis(pos);
                c.uv = {
                    static_cast<float>(((uv.x - minU) / span) * scale),
                    static_cast<float>(((uv.y - minV) / span) * scale)
                };
                c.flags &= ~static_cast<uint32_t>(PG_CORNER_UNMAPPED_UV);
            }
        }
        *outMesh = copy;
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

PGStatus pg_uv_project_box(
    PGMeshRef mesh,
    const uint64_t* faceIDs,
    size_t faceCount,
    double scale,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkUVEditable(mesh, outDiagnostics) || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    if (!isFinite(scale) || scale <= 1e-9) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_CORNER, 0, scale, 1e-9, "Box projection scale must be positive");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    try {
        auto targets = resolveTargetFaces(*mesh, faceIDs, faceCount);
        PGMeshRef copy = pg_mesh_clone(mesh);
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        if (targets.empty()) { *outMesh = copy; return PG_OK; }

        PGBounds3d b = copy->cachedBounds;
        double span = b.valid ? std::max({b.max.x - b.min.x, b.max.y - b.min.y, b.max.z - b.min.z, 1e-6}) : 1.0;

        for (uint32_t fi : targets) {
            const auto& f = copy->faces[fi];
            PGVec3d fn = pg_mesh_face_normal(copy, f.id);
            double ax = std::abs(fn.x), ay = std::abs(fn.y), az = std::abs(fn.z);

            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                auto& c = copy->corners[f.cornerStart + k];
                const auto& p = copy->vertices[copy->vertIndex.at(c.vertexID)].position;
                double u = 0.0, v = 0.0;
                if (ax >= ay && ax >= az) {
                    // +X face: +U = -Z, +V = -Y; -X face: +U = +Z, +V = -Y
                    u = (fn.x >= 0 ? (b.max.z - p.z) : (p.z - b.min.z)) / span;
                    v = (b.max.y - p.y) / span;
                } else if (ay >= ax && ay >= az) {
                    // +Y face: +U = +X, +V = +Z; -Y face: +U = +X, +V = -Z
                    u = (p.x - b.min.x) / span;
                    v = (fn.y >= 0 ? (p.z - b.min.z) : (b.max.z - p.z)) / span;
                } else {
                    // +Z face: +U = +X, +V = -Y; -Z face: +U = -X, +V = -Y
                    u = (fn.z >= 0 ? (p.x - b.min.x) : (b.max.x - p.x)) / span;
                    v = (b.max.y - p.y) / span;
                }
                c.uv = {static_cast<float>(u * scale), static_cast<float>(v * scale)};
                c.flags &= ~static_cast<uint32_t>(PG_CORNER_UNMAPPED_UV);
            }
        }
        *outMesh = copy;
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

PGStatus pg_uv_project_cylindrical(
    PGMeshRef mesh,
    const uint64_t* faceIDs,
    size_t faceCount,
    PGAxis axis,
    double scale,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkUVEditable(mesh, outDiagnostics) || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    if (!isFinite(scale) || scale <= 1e-9) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_CORNER, 0, scale, 1e-9, "Cylindrical projection scale must be positive");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    try {
        auto targets = resolveTargetFaces(*mesh, faceIDs, faceCount);
        PGMeshRef copy = pg_mesh_clone(mesh);
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        if (targets.empty()) { *outMesh = copy; return PG_OK; }

        PGBounds3d b = copy->cachedBounds;
        PGVec3d center = b.valid ? mul(add(b.min, b.max), 0.5) : PGVec3d{0, 0, 0};
        double minH = 1e30, maxH = -1e30;

        auto getCyl = [&](const PGVec3d& p, double& theta, double& h) {
            PGVec3d d = sub(p, center);
            if (axis == PG_AXIS_Y) { theta = std::atan2(d.x, d.z); h = d.y; }
            else if (axis == PG_AXIS_X) { theta = std::atan2(d.z, d.y); h = d.x; }
            else { theta = std::atan2(d.y, d.x); h = d.z; }
        };

        for (uint32_t fi : targets) {
            const auto& f = copy->faces[fi];
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                double th, h;
                getCyl(copy->vertices[copy->vertIndex.at(copy->corners[f.cornerStart + k].vertexID)].position, th, h);
                minH = std::min(minH, h); maxH = std::max(maxH, h);
            }
        }
        double hSpan = std::max(maxH - minH, 1e-6);

        for (uint32_t fi : targets) {
            const auto& f = copy->faces[fi];
            std::vector<double> us(f.cornerCount), vs(f.cornerCount);
            double minU = 1e30, maxU = -1e30;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                double th, h;
                getCyl(copy->vertices[copy->vertIndex.at(copy->corners[f.cornerStart + k].vertexID)].position, th, h);
                double u = (th + kPi) / kTwoPi; // [0, 1]
                double v = (maxH - h) / hSpan;  // (0,0) top-left
                us[k] = u; vs[k] = v;
                minU = std::min(minU, u); maxU = std::max(maxU, u);
            }
            // Fix seam wrap-around across a face
            if (maxU - minU > 0.5) {
                for (double& u : us) if (u < 0.5) u += 1.0;
            }
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                auto& c = copy->corners[f.cornerStart + k];
                c.uv = {static_cast<float>(us[k] * scale), static_cast<float>(vs[k] * scale)};
                c.flags &= ~static_cast<uint32_t>(PG_CORNER_UNMAPPED_UV);
            }
        }
        *outMesh = copy;
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// Seam-based LSCM Unwrap
// ============================================================================

PGStatus pg_uv_unwrap_lscm(
    PGMeshRef mesh,
    const uint64_t* faceIDs,
    size_t faceCount,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkUVEditable(mesh, outDiagnostics) || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    try {
        DiagBuilder db;
        auto targets = resolveTargetFaces(*mesh, faceIDs, faceCount);
        if (targets.empty()) {
            *outMesh = pg_mesh_clone(mesh);
            return PG_OK;
        }
        std::unordered_set<uint32_t> targetSet(targets.begin(), targets.end());

        // 1. Partition target faces into charts bounded by seam edges and boundary/non-target edges
        std::unordered_set<uint32_t> visitedFaces;
        std::vector<std::vector<uint32_t>> charts;

        for (uint32_t seed : targets) {
            if (visitedFaces.count(seed)) continue;
            std::vector<uint32_t> chart;
            std::queue<uint32_t> q;
            visitedFaces.insert(seed);
            q.push(seed);
            while (!q.empty()) {
                uint32_t fi = q.front(); q.pop();
                chart.push_back(fi);
                const auto& f = mesh->faces[fi];
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    uint32_t ci = f.cornerStart + k;
                    uint32_t ei = mesh->edgeIndex.at(mesh->corners[ci].edgeID);
                    if (mesh->edges[ei].flags & PG_EDGE_SEAM) continue;
                    uint32_t tw = mesh->cornerTwin[ci];
                    if (tw == kInvalidIdx) continue;
                    uint32_t nbF = mesh->cornerFace[tw];
                    if (nbF == kInvalidIdx || !targetSet.count(nbF) || visitedFaces.count(nbF)) continue;
                    visitedFaces.insert(nbF);
                    q.push(nbF);
                }
            }
            charts.push_back(std::move(chart));
        }

        // Work on a cloned candidate; only publish if ALL charts succeed!
        PGMeshRef candidate = pg_mesh_clone(mesh);
        if (!candidate) return PG_ERR_OUT_OF_MEMORY;

        for (size_t chartIdx = 0; chartIdx < charts.size(); ++chartIdx) {
            const auto& chartFaces = charts[chartIdx];
            std::unordered_set<uint32_t> chartFaceSet(chartFaces.begin(), chartFaces.end());

            // Check whether chart has at least one boundary/seam edge!
            bool hasCutOrBoundary = false;
            for (uint32_t fi : chartFaces) {
                const auto& f = mesh->faces[fi];
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    uint32_t ci = f.cornerStart + k;
                    uint32_t ei = mesh->edgeIndex.at(mesh->corners[ci].edgeID);
                    uint32_t tw = mesh->cornerTwin[ci];
                    if (tw == kInvalidIdx || (mesh->edges[ei].flags & PG_EDGE_SEAM) || !chartFaceSet.count(mesh->cornerFace[tw])) {
                        hasCutOrBoundary = true;
                        break;
                    }
                }
                if (hasCutOrBoundary) break;
            }
            if (!hasCutOrBoundary) {
                pg_mesh_release(candidate);
                db.add(PG_ERR_CLOSED_CHART, PG_DOMAIN_FACE, mesh->faces[chartFaces[0]].id,
                       "Closed chart has no seam or boundary edge; mark a seam before unwrapping");
                db.flush(outDiagnostics);
                return PG_ERR_CLOSED_CHART;
            }

            // Build chart-local vertices by uniting corners sharing the same mesh vertex across NON-seam interior chart edges!
            std::vector<uint32_t> chartCorners;
            std::unordered_map<uint32_t, size_t> cornerToLocal;
            for (uint32_t fi : chartFaces) {
                const auto& f = mesh->faces[fi];
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    uint32_t ci = f.cornerStart + k;
                    cornerToLocal[ci] = chartCorners.size();
                    chartCorners.push_back(ci);
                }
            }

            size_t nc = chartCorners.size();
            std::vector<size_t> uf(nc);
            std::iota(uf.begin(), uf.end(), 0);
            auto ufFind = [&](size_t x) {
                while (uf[x] != x) { uf[x] = uf[uf[x]]; x = uf[x]; }
                return x;
            };
            auto ufUnion = [&](size_t a, size_t b) {
                a = ufFind(a); b = ufFind(b);
                if (a != b) uf[b] = a;
            };

            for (size_t idx = 0; idx < nc; ++idx) {
                uint32_t ci = chartCorners[idx];
                uint32_t ei = mesh->edgeIndex.at(mesh->corners[ci].edgeID);
                if (mesh->edges[ei].flags & PG_EDGE_SEAM) continue;
                uint32_t tw = mesh->cornerTwin[ci];
                if (tw == kInvalidIdx || !chartFaceSet.count(mesh->cornerFace[tw])) continue;
                // Twin reverses endpoints: ci shares vertex with next(tw), and next(ci) shares vertex with tw
                uint32_t ciNext = mesh->cornerNext[ci];
                uint32_t twNext = mesh->cornerNext[tw];
                ufUnion(cornerToLocal.at(ci), cornerToLocal.at(twNext));
                ufUnion(cornerToLocal.at(ciNext), cornerToLocal.at(tw));
            }

            // Assign compact chart-local vertex IDs 0 .. numChartVerts-1
            std::unordered_map<size_t, uint32_t> rootToCV;
            std::vector<uint32_t> cornerCV(nc);
            std::vector<PGVec3d> cvPos;
            for (size_t idx = 0; idx < nc; ++idx) {
                size_t r = ufFind(idx);
                auto it = rootToCV.find(r);
                if (it == rootToCV.end()) {
                    uint32_t id = static_cast<uint32_t>(cvPos.size());
                    rootToCV[r] = id;
                    uint64_t vid = mesh->corners[chartCorners[idx]].vertexID;
                    cvPos.push_back(mesh->vertices[mesh->vertIndex.at(vid)].position);
                    cornerCV[idx] = id;
                } else {
                    cornerCV[idx] = it->second;
                }
            }
            size_t numCV = cvPos.size();
            if (numCV < 3) {
                pg_mesh_release(candidate);
                db.add(PG_ERR_SINGULAR_SOLVE, PG_DOMAIN_FACE, mesh->faces[chartFaces[0]].id, "Chart has fewer than 3 unique vertices");
                db.flush(outDiagnostics);
                return PG_ERR_SINGULAR_SOLVE;
            }

            // Collect chart-local boundary vertices
            std::unordered_set<uint32_t> boundaryCVs;
            for (size_t idx = 0; idx < nc; ++idx) {
                uint32_t ci = chartCorners[idx];
                uint32_t ei = mesh->edgeIndex.at(mesh->corners[ci].edgeID);
                uint32_t tw = mesh->cornerTwin[ci];
                bool isB = (tw == kInvalidIdx) || (mesh->edges[ei].flags & PG_EDGE_SEAM) || !chartFaceSet.count(mesh->cornerFace[tw]);
                if (isB) {
                    boundaryCVs.insert(cornerCV[idx]);
                    boundaryCVs.insert(cornerCV[cornerToLocal.at(mesh->cornerNext[ci])]);
                }
            }

            if (boundaryCVs.size() < 2) {
                pg_mesh_release(candidate);
                db.add(PG_ERR_CLOSED_CHART, PG_DOMAIN_FACE, mesh->faces[chartFaces[0]].id, "Chart lacks at least 2 boundary vertices");
                db.flush(outDiagnostics);
                return PG_ERR_CLOSED_CHART;
            }

            // Pick 2 pinned boundary vertices maximizing 3D distance
            std::vector<uint32_t> bList(boundaryCVs.begin(), boundaryCVs.end());
            std::sort(bList.begin(), bList.end());
            uint32_t pinA = bList[0], pinB = bList[1];
            double bestD2 = -1.0;
            for (size_t i = 0; i < bList.size(); ++i) {
                for (size_t j = i + 1; j < bList.size(); ++j) {
                    double d2 = distSq(cvPos[bList[i]], cvPos[bList[j]]);
                    if (d2 > bestD2) {
                        bestD2 = d2;
                        pinA = bList[i];
                        pinB = bList[j];
                    }
                }
            }
            if (bestD2 <= 1e-18) {
                pg_mesh_release(candidate);
                db.add(PG_ERR_SINGULAR_SOLVE, PG_DOMAIN_FACE, mesh->faces[chartFaces[0]].id, "Coincident chart boundary vertices");
                db.flush(outDiagnostics);
                return PG_ERR_SINGULAR_SOLVE;
            }

            // Map free chart-local vertices to variable indices 0 .. 2*numFree-1
            std::vector<int32_t> cvToFree(numCV, -1);
            uint32_t freeCount = 0;
            for (uint32_t cv = 0; cv < numCV; ++cv) {
                if (cv == pinA || cv == pinB) continue;
                cvToFree[cv] = static_cast<int32_t>(freeCount++);
            }
            // Pinned coordinates: pinA = (0, 0), pinB = (1, 0)
            auto getPinnedUV = [&](uint32_t cv) -> Vec2d {
                if (cv == pinA) return {0.0, 0.0};
                return {1.0, 0.0};
            };

            // Build LSCM conformal rows for all triangulated faces in chart
            std::vector<SparseRow> rows;
            std::vector<PGVec3d> fPts;
            std::vector<uint32_t> fCVs;
            std::vector<std::array<uint32_t, 3>> localTris;

            for (uint32_t fi : chartFaces) {
                const auto& f = mesh->faces[fi];
                fPts.resize(f.cornerCount);
                fCVs.resize(f.cornerCount);
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    uint32_t ci = f.cornerStart + k;
                    uint32_t cv = cornerCV[cornerToLocal.at(ci)];
                    fCVs[k] = cv;
                    fPts[k] = cvPos[cv];
                }
                PGVec3d fn = computeNewellNormal(fPts);
                triangulateFaceLocal(fPts, fn, localTris);

                for (const auto& lt : localTris) {
                    uint32_t ids[3] = {fCVs[lt[0]], fCVs[lt[1]], fCVs[lt[2]]};
                    const PGVec3d& p0 = cvPos[ids[0]];
                    const PGVec3d& p1 = cvPos[ids[1]];
                    const PGVec3d& p2 = cvPos[ids[2]];

                    PGVec3d e1 = sub(p1, p0);
                    double d1 = length(e1);
                    if (d1 <= 1e-12) continue;
                    PGVec3d xAx = mul(e1, 1.0 / d1);
                    PGVec3d triN = normalize(cross(e1, sub(p2, p0)));
                    if (lengthSq(triN) < 0.5) continue;
                    PGVec3d yAx = cross(triN, xAx);

                    double x0 = 0.0, y0 = 0.0;
                    double x1 = d1,  y1 = 0.0;
                    double x2 = dot(sub(p2, p0), xAx);
                    double y2 = dot(sub(p2, p0), yAx);
                    double area2 = x1 * y2;
                    if (std::abs(area2) <= 1e-14) continue;
                    double w = 1.0 / std::sqrt(std::abs(area2));

                    double dx[3] = {x2 - x1, x0 - x2, x1 - x0};
                    double dy[3] = {y2 - y1, y0 - y2, y1 - y0};

                    // Eq 1: sum_k (-dy[k]*u_k - dx[k]*v_k) = 0
                    // Eq 2: sum_k ( dx[k]*u_k - dy[k]*v_k) = 0
                    SparseRow r1{}, r2{};
                    for (int k = 0; k < 3; ++k) {
                        double cu1 = -dy[k] * w, cv1 = -dx[k] * w;
                        double cu2 =  dx[k] * w, cv2 = -dy[k] * w;
                        int32_t fiIdx = cvToFree[ids[k]];
                        if (fiIdx >= 0) {
                            uint32_t uCol = static_cast<uint32_t>(fiIdx) * 2;
                            uint32_t vCol = uCol + 1;
                            r1.add(uCol, cu1); r1.add(vCol, cv1);
                            r2.add(uCol, cu2); r2.add(vCol, cv2);
                        } else {
                            Vec2d puv = getPinnedUV(ids[k]);
                            r1.rhs -= (cu1 * puv.x + cv1 * puv.y);
                            r2.rhs -= (cu2 * puv.x + cv2 * puv.y);
                        }
                    }
                    rows.push_back(r1);
                    rows.push_back(r2);
                }
            }

            std::vector<double> sol;
            if (!solveNormalEquationsPCG(rows, static_cast<size_t>(freeCount) * 2, sol)) {
                pg_mesh_release(candidate);
                db.add(PG_ERR_SINGULAR_SOLVE, PG_DOMAIN_FACE, mesh->faces[chartFaces[0]].id, "Singular linear system during LSCM unwrap");
                db.flush(outDiagnostics);
                return PG_ERR_SINGULAR_SOLVE;
            }

            // Reconstruct chart UVs and normalize into [0, 1] x [0, 1] with top-left (0,0) orientation
            std::vector<Vec2d> uvRes(numCV);
            double minU = 1e30, maxU = -1e30, minV = 1e30, maxV = -1e30;
            for (uint32_t cv = 0; cv < numCV; ++cv) {
                if (cvToFree[cv] >= 0) {
                    uint32_t idx = static_cast<uint32_t>(cvToFree[cv]);
                    uvRes[cv] = {sol[idx * 2], sol[idx * 2 + 1]};
                } else {
                    uvRes[cv] = getPinnedUV(cv);
                }
                minU = std::min(minU, uvRes[cv].x); maxU = std::max(maxU, uvRes[cv].x);
                minV = std::min(minV, uvRes[cv].y); maxV = std::max(maxV, uvRes[cv].y);
            }

            double span = std::max(maxU - minU, maxV - minV);
            if (!std::isfinite(span) || span <= 1e-12) {
                pg_mesh_release(candidate);
                db.add(PG_ERR_SINGULAR_SOLVE, PG_DOMAIN_FACE, mesh->faces[chartFaces[0]].id, "LSCM unwrap collapsed to zero extent");
                db.flush(outDiagnostics);
                return PG_ERR_SINGULAR_SOLVE;
            }

            // Flip V to top-left (0,0) convention (maxV -> 0, minV -> (maxV-minV)/span)
            for (size_t idx = 0; idx < nc; ++idx) {
                uint32_t ci = chartCorners[idx];
                uint32_t cv = cornerCV[idx];
                double u = (uvRes[cv].x - minU) / span;
                double v = (maxV - uvRes[cv].y) / span;
                candidate->corners[ci].uv = {static_cast<float>(u), static_cast<float>(v)};
                candidate->corners[ci].flags &= ~static_cast<uint32_t>(PG_CORNER_UNMAPPED_UV);
            }
        }

        // If multiple charts were unwrapped, automatically pack them cleanly with default padding 4px @ 2048 so they don't overlap!
        if (charts.size() > 1) {
            PGMeshRef packed = nullptr;
            PGDiagnosticList tmpDiag{nullptr, 0};
            if (pg_uv_pack_islands(candidate, 2048, 4, &packed, &tmpDiag) == PG_OK && packed) {
                pg_mesh_release(candidate);
                candidate = packed;
            }
            pg_diagnostic_list_free(&tmpDiag);
        }

        *outMesh = candidate;
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// Islands, Pins, Transform, Texel Density, Stitch
// ============================================================================

PGStatus pg_uv_get_islands(PGMeshRef mesh, PGUVIslandList* outIslands) {
    if (!mesh || !outIslands) return PG_ERR_INVALID_ARGUMENT;
    try {
        outIslands->islands = nullptr;
        outIslands->count = 0;
        auto islands = computeUVIslands(*mesh, true);
        if (islands.empty()) return PG_OK;

        outIslands->islands = cAlloc<PGUVIsland>(islands.size());
        outIslands->count = islands.size();
        for (size_t i = 0; i < islands.size(); ++i) {
            auto& dst = outIslands->islands[i];
            const auto& src = islands[i];
            dst.islandID = static_cast<uint32_t>(i + 1);
            std::vector<uint64_t> fIDs, cIDs;
            fIDs.reserve(src.faceIndices.size());
            cIDs.reserve(src.cornerIndices.size());
            for (uint32_t fi : src.faceIndices) fIDs.push_back(mesh->faces[fi].id);
            for (uint32_t ci : src.cornerIndices) cIDs.push_back(mesh->corners[ci].id);
            dst.faceIDs = makeIDList(fIDs);
            dst.cornerIDs = makeIDList(cIDs);
            dst.minUV = {static_cast<float>(src.minU), static_cast<float>(src.minV)};
            dst.maxUV = {static_cast<float>(src.maxU), static_cast<float>(src.maxV)};
            dst.pinned = src.pinned;
        }
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

PGStatus pg_uv_set_pins(
    PGMeshRef mesh,
    const uint64_t* cornerIDs,
    size_t count,
    bool pinned,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkUVEditable(mesh, outDiagnostics) || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    try {
        PGMeshRef copy = pg_mesh_clone(mesh);
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        if (cornerIDs) {
            for (size_t i = 0; i < count; ++i) {
                auto it = copy->cornerIndex.find(cornerIDs[i]);
                if (it != copy->cornerIndex.end()) {
                    if (pinned) copy->corners[it->second].flags |= PG_CORNER_UV_PINNED;
                    else copy->corners[it->second].flags &= ~static_cast<uint32_t>(PG_CORNER_UV_PINNED);
                }
            }
        }
        *outMesh = copy;
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

PGStatus pg_uv_transform_corners(
    PGMeshRef mesh,
    const uint64_t* cornerIDs,
    size_t count,
    PGVec2f translate,
    float rotationRadians,
    PGVec2f scale,
    PGVec2f pivot,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkUVEditable(mesh, outDiagnostics) || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    if (!isFinite(translate) || !isFinite(rotationRadians) || !isFinite(scale) || !isFinite(pivot)) {
        DiagBuilder db;
        db.add(PG_ERR_NONFINITE, PG_DOMAIN_CORNER, 0, "Non-finite UV transform parameters");
        db.flush(outDiagnostics);
        return PG_ERR_NONFINITE;
    }
    try {
        PGMeshRef copy = pg_mesh_clone(mesh);
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        double c = std::cos(static_cast<double>(rotationRadians));
        double s = std::sin(static_cast<double>(rotationRadians));

        auto applyCorner = [&](PGCornerRecord& cr) {
            double x = (static_cast<double>(cr.uv.x) - pivot.x) * scale.x;
            double y = (static_cast<double>(cr.uv.y) - pivot.y) * scale.y;
            double rx = x * c - y * s;
            double ry = x * s + y * c;
            cr.uv.x = static_cast<float>(rx + pivot.x + translate.x);
            cr.uv.y = static_cast<float>(ry + pivot.y + translate.y);
            cr.flags &= ~static_cast<uint32_t>(PG_CORNER_UNMAPPED_UV);
        };

        if (!cornerIDs || count == 0) {
            for (auto& cr : copy->corners) applyCorner(cr);
        } else {
            for (size_t i = 0; i < count; ++i) {
                auto it = copy->cornerIndex.find(cornerIDs[i]);
                if (it != copy->cornerIndex.end()) applyCorner(copy->corners[it->second]);
            }
        }
        *outMesh = copy;
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

PGStatus pg_uv_equalize_texel_density(
    PGMeshRef mesh,
    double targetTexelsPerMeter,
    uint32_t textureSize,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkUVEditable(mesh, outDiagnostics) || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    if (!isFinite(targetTexelsPerMeter) || targetTexelsPerMeter <= 0.0 || textureSize == 0) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_CORNER, 0, targetTexelsPerMeter, 0.0, "Invalid texel density parameters");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    try {
        PGMeshRef copy = pg_mesh_clone(mesh);
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        auto islands = computeUVIslands(*copy, true);

        for (const auto& isl : islands) {
            if (isl.pinned) continue;
            double worldArea = 0.0;
            double uvArea = 0.0;
            for (uint32_t fi : isl.faceIndices) {
                worldArea += pg_mesh_face_area(copy, copy->faces[fi].id);
                uvArea += std::abs(signedFaceUVAreaTopLeft(*copy, copy->faces[fi]));
            }
            if (worldArea <= 1e-12 || uvArea <= 1e-12) continue;
            double currentDensity = (std::sqrt(uvArea) * static_cast<double>(textureSize)) / std::sqrt(worldArea);
            if (currentDensity <= 1e-12) continue;
            double factor = targetTexelsPerMeter / currentDensity;

            double cx = 0.5 * (isl.minU + isl.maxU);
            double cy = 0.5 * (isl.minV + isl.maxV);
            for (uint32_t ci : isl.cornerIndices) {
                auto& uv = copy->corners[ci].uv;
                uv.x = static_cast<float>(cx + (uv.x - cx) * factor);
                uv.y = static_cast<float>(cy + (uv.y - cy) * factor);
            }
        }
        *outMesh = copy;
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

PGStatus pg_uv_stitch_edges(
    PGMeshRef mesh,
    const uint64_t* edgeIDs,
    size_t count,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkUVEditable(mesh, outDiagnostics) || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    try {
        PGMeshRef copy = pg_mesh_clone(mesh);
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        if (!edgeIDs || count == 0) { *outMesh = copy; return PG_OK; }

        for (size_t i = 0; i < count; ++i) {
            auto eit = copy->edgeIndex.find(edgeIDs[i]);
            if (eit == copy->edgeIndex.end()) continue;
            uint32_t ei = eit->second;
            copy->edges[ei].flags &= ~static_cast<uint32_t>(PG_EDGE_SEAM);
            const auto& ec = copy->edgeCorners[ei];
            if (ec.size() != 2) continue;
            uint32_t c0 = ec[0];
            uint32_t tw = copy->cornerTwin[c0];
            if (tw == kInvalidIdx) continue;
            uint32_t c0Next = copy->cornerNext[c0];
            uint32_t twNext = copy->cornerNext[tw];

            auto weldPair = [&](uint32_t a, uint32_t b) {
                bool pinA = (copy->corners[a].flags & PG_CORNER_UV_PINNED) != 0;
                bool pinB = (copy->corners[b].flags & PG_CORNER_UV_PINNED) != 0;
                if (pinA && pinB) return;
                PGVec2f target;
                if (pinA) target = copy->corners[a].uv;
                else if (pinB) target = copy->corners[b].uv;
                else target = lerpUV(copy->corners[a].uv, copy->corners[b].uv, 0.5);
                copy->corners[a].uv = target;
                copy->corners[b].uv = target;
            };
            weldPair(c0, twNext);
            weldPair(c0Next, tw);
        }
        *outMesh = copy;
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// Pinned Island Packing
// ============================================================================

namespace {

// The pieces that move, in one frame of reference. A group is one piece, or several stacked ones.
struct PackGroup {
    std::vector<uint32_t> corners;
    double minU{1e30}, minV{1e30}, maxU{-1e30}, maxV{-1e30};
    double density{1.0}; // Factor that gives all groups the same detail.
    size_t order{0};
};

// One way to lay the pieces out. The best way wins.
struct PackTrial {
    bool turned; // Each piece starts from its smallest upright box instead of its present angle.
    int order;   // 0 longest side, 1 box area, 2 width plus height
};

// Angle that gives the convex outline its smallest upright box.
double smallestBoxAngle(const PGMeshOpaque& mesh, const std::vector<uint32_t>& corners) {
    std::vector<Vec2d> pts;
    pts.reserve(corners.size());
    for (uint32_t c : corners) pts.push_back({static_cast<double>(mesh.corners[c].uv.x), static_cast<double>(mesh.corners[c].uv.y)});
    std::sort(pts.begin(), pts.end(), [](const Vec2d& a, const Vec2d& b) { return a.x != b.x ? a.x < b.x : a.y < b.y; });
    pts.erase(std::unique(pts.begin(), pts.end(), [](const Vec2d& a, const Vec2d& b) { return a.x == b.x && a.y == b.y; }), pts.end());
    if (pts.size() < 3) return 0.0;
    std::vector<Vec2d> hull(2 * pts.size());
    size_t n = 0;
    for (const auto& p : pts) {
        while (n >= 2 && (hull[n-1] - hull[n-2]).cross(p - hull[n-2]) <= 0) --n;
        hull[n++] = p;
    }
    for (size_t i = pts.size() - 1, base = n + 1; i-- > 0;) {
        while (n >= base && (hull[n-1] - hull[n-2]).cross(pts[i] - hull[n-2]) <= 0) --n;
        hull[n++] = pts[i];
    }
    if (n < 4) return 0.0;
    hull.resize(n - 1);
    if (hull.size() > 256) { // An outline this fine changes its box very little.
        std::vector<Vec2d> fewer;
        for (size_t i = 0; i < 256; ++i) fewer.push_back(hull[i * hull.size() / 256]);
        hull = std::move(fewer);
    }
    auto box = [&](double angle) {
        const double c = std::cos(angle), s = std::sin(angle);
        double x0 = 1e30, x1 = -1e30, y0 = 1e30, y1 = -1e30;
        for (const auto& p : hull) {
            const double x = p.x * c - p.y * s, y = p.x * s + p.y * c;
            x0 = std::min(x0, x); x1 = std::max(x1, x); y0 = std::min(y0, y); y1 = std::max(y1, y);
        }
        return (x1 - x0) * (y1 - y0);
    };
    double best = box(0.0), angle = 0.0;
    for (size_t i = 0; i < hull.size(); ++i) {
        const Vec2d d = hull[(i + 1) % hull.size()] - hull[i];
        if (d.x == 0.0 && d.y == 0.0) continue;
        double a = -std::atan2(d.y, d.x);
        a -= std::round(a / (0.5 * kPi)) * (0.5 * kPi);
        const double area = box(a);
        if (area < best * (1.0 - 1e-6)) { best = area; angle = a; }
    }
    return angle;
}

PGStatus packGroups(PGMeshRef mesh, std::vector<PackGroup> groups, const std::vector<Rect2D>& obstacles,
                    const PGUVPackOptions& options, const std::vector<PackTrial>& trials, bool legacyFloor,
                    PGUVContinue keepGoing, void* context,
                    PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics) {
    DiagBuilder db;
    const Rect2D target{options.min.x, options.min.y, options.max.x, options.max.y};
    double gutter = options.gap;
    if (gutter >= 0.5 * std::min(target.w(), target.h())) {
        db.add(PG_ERR_INSUFFICIENT_UV_ROOM, PG_DOMAIN_CORNER, 0, gutter, 0.5, "Padding exceeds tile dimensions");
        db.flush(outDiagnostics);
        return PG_ERR_INSUFFICIENT_UV_ROOM;
    }
    // Build base free rectangles inside the target after subtracting pinned island obstacles (+ gutter!)
    // Reserve a full pixel margin at tile edges and between charts.
    // Float32 roundoff at the upper bound must not erode that margin.
    const double reach = std::max({1.0, std::abs(target.x0), std::abs(target.y0), std::abs(target.x1), std::abs(target.y1)});
    if (gutter > 0) gutter += 2.0 * std::numeric_limits<float>::epsilon() * reach;
    std::vector<Rect2D> baseFree = {{target.x0 + gutter, target.y0 + gutter, target.x1 - gutter, target.y1 - gutter}};
    for (const auto& o : obstacles) subtractObstacle(baseFree, {o.x0 - gutter, o.y0 - gutter, o.x1 + gutter, o.y1 + gutter});

    struct Placement { double x0, y0; bool rotate; };
    struct Shape { double minU, minV, w, h, angle; };
    const size_t count = groups.size();
    double bestScale = 0.0;
    std::vector<Placement> bestPlaces;
    std::vector<Shape> bestShapes;
    std::vector<size_t> bestOrder;
    double floorScale = 0.0, ceilingScale = 0.0;
    bool cancelled = false;

    std::vector<double> boxAngles;
    for (const auto& trial : trials) {
        std::vector<Shape> shapes(count);
        if (trial.turned && boxAngles.empty()) {
            boxAngles.resize(count);
            for (size_t i = 0; i < count; ++i) boxAngles[i] = smallestBoxAngle(*mesh, groups[i].corners);
            if (std::all_of(boxAngles.begin(), boxAngles.end(), [](double a) { return a == 0.0; })) continue;
        }
        double maxNatural = 0.0, minNonZeroDim = 1e30;
        for (size_t i = 0; i < count; ++i) {
            const auto& g = groups[i];
            Shape shape{g.minU, g.minV, 0, 0, trial.turned ? boxAngles[i] : 0.0};
            double maxU = g.maxU, maxV = g.maxV;
            if (shape.angle != 0.0) {
                const double c = std::cos(shape.angle), s = std::sin(shape.angle);
                shape.minU = shape.minV = 1e30; maxU = maxV = -1e30;
                for (uint32_t ci : g.corners) {
                    const auto& uv = mesh->corners[ci].uv;
                    const double x = uv.x * c - uv.y * s, y = uv.x * s + uv.y * c;
                    shape.minU = std::min(shape.minU, x); maxU = std::max(maxU, x);
                    shape.minV = std::min(shape.minV, y); maxV = std::max(maxV, y);
                }
            }
            shape.w = std::max(maxU - shape.minU, 1e-6) * g.density;
            shape.h = std::max(maxV - shape.minV, 1e-6) * g.density;
            maxNatural = std::max({maxNatural, shape.w, shape.h});
            minNonZeroDim = std::min({minNonZeroDim, shape.w, shape.h});
            shapes[i] = shape;
        }
        std::vector<size_t> order(count);
        std::iota(order.begin(), order.end(), size_t(0));
        auto weight = [&](size_t i) {
            const auto& s = shapes[i];
            return trial.order == 0 ? std::max(s.w, s.h) : trial.order == 1 ? s.w * s.h : s.w + s.h;
        };
        std::sort(order.begin(), order.end(), [&](size_t a, size_t b) {
            const double ha = weight(a), hb = weight(b);
            return ha != hb ? ha > hb : groups[a].order < groups[b].order;
        });
        // Rounding must not decide between pieces of equal size, so runs of nearly equal ones keep their own order.
        for (size_t from = 0, i = 1; i <= count; ++i) {
            if (i < count && weight(order[i - 1]) - weight(order[i]) <= 1e-9) continue;
            std::sort(order.begin() + from, order.begin() + i, [&](size_t a, size_t b) { return groups[a].order < groups[b].order; });
            from = i;
        }

        auto tryPackAtScale = [&](double s, std::vector<Placement>& outPlaces) -> bool {
            outPlaces.resize(count);
            std::vector<Rect2D> freeRects = baseFree;
            for (size_t i : order) {
                if (cancelled || (keepGoing && !keepGoing(context))) { cancelled = true; return false; }
                double w = shapes[i].w * s;
                double h = shapes[i].h * s;
                // Best-short-side-fit placement
                size_t bestRect = freeRects.size();
                double bestShortSide = 1e30;
                double bestY = 1e30;
                bool rotate = false;
                for (size_t r = 0; r < freeRects.size(); ++r) {
                    for (int turn = 0; turn <= (options.rotation == PG_UV_ROTATE_NONE ? 0 : 1); ++turn) {
                        const double rw = turn ? h : w, rh = turn ? w : h;
                        if (freeRects[r].w() + 1e-12 < rw || freeRects[r].h() + 1e-12 < rh) continue;
                        const double shortSide = std::min(freeRects[r].w() - rw, freeRects[r].h() - rh);
                        if (shortSide < bestShortSide - 1e-12 ||
                            (std::abs(shortSide - bestShortSide) <= 1e-12 && freeRects[r].y0 < bestY)) {
                            bestShortSide = shortSide;
                            bestY = freeRects[r].y0;
                            bestRect = r;
                            rotate = turn != 0;
                        }
                    }
                }
                if (bestRect == freeRects.size()) return false;
                double px = freeRects[bestRect].x0;
                double py = freeRects[bestRect].y0;
                if (rotate) std::swap(w, h);
                outPlaces[i] = {px, py, rotate};
                // Subtract placed island + full gutter so next island maintains >= gutter separation!
                Rect2D obs{px - gutter, py - gutter, px + w + gutter, py + h + gutter};
                subtractObstacle(freeRects, obs);
            }
            return true;
        };

        std::vector<Placement> places;
        double scale = 0.0;
        if (options.keepScale) {
            floorScale = ceilingScale = 1.0;
            if (tryPackAtScale(1.0, places)) scale = 1.0;
        } else {
            const double maxScale = (std::max(target.w(), target.h()) - 2.0 * gutter) / std::max(maxNatural, 1e-6);
            // The original command promises every piece at least one pixel. Tiny scraps must not stop the others from fitting.
            const double least = std::max(1e-3, options.pixel / std::max(minNonZeroDim, 1e-6));
            double minScale = std::max(least, bestScale * (1.0 + 1e-4));
            floorScale = least; ceilingScale = maxScale;
            bool fits = maxScale >= minScale && tryPackAtScale(minScale, places);
            if (!fits && !legacyFloor && bestScale <= 0.0) {
                floorScale = minScale = maxScale * 1e-4;
                fits = tryPackAtScale(minScale, places);
            }
            if (fits) {
                // Binary search for largest feasible scale in [minScale, maxScale]
                scale = minScale;
                double lo = minScale, hi = maxScale;
                for (int iter = 0; iter < 24; ++iter) {
                    double mid = 0.5 * (lo + hi);
                    std::vector<Placement> attempt;
                    if (tryPackAtScale(mid, attempt)) {
                        scale = mid;
                        places = std::move(attempt);
                        lo = mid;
                    } else {
                        hi = mid;
                    }
                }
            }
        }
        if (scale > bestScale) {
            bestScale = scale;
            bestPlaces = std::move(places);
            bestShapes = std::move(shapes);
            if (options.keepScale) break;
        }
    }
    if (cancelled) return PG_ERR_CANCELLED;
    if (bestScale <= 0.0) {
        db.add(PG_ERR_INSUFFICIENT_UV_ROOM, PG_DOMAIN_CORNER, 0, floorScale, ceilingScale,
               options.keepScale ? "The pieces do not fit at their present size. Let them scale, or choose a larger area."
                                 : "Insufficient UV room to pack unpinned islands around pinned islands with requested gutter");
        db.flush(outDiagnostics);
        return PG_ERR_INSUFFICIENT_UV_ROOM;
    }

    // Apply placements ONLY to unpinned islands; pinned islands remain byte-for-byte identical!
    PGMeshRef copy = pg_mesh_clone(mesh);
    if (!copy) return PG_ERR_OUT_OF_MEMORY;
    for (size_t i = 0; i < count; ++i) {
        const auto& shape = bestShapes[i];
        const auto& pl = bestPlaces[i];
        const double scale = bestScale * groups[i].density;
        const double rawH = shape.h / groups[i].density;
        const double c = std::cos(shape.angle), s = std::sin(shape.angle);
        for (uint32_t ci : groups[i].corners) {
            auto& uv = copy->corners[ci].uv;
            double x = uv.x, y = uv.y;
            if (shape.angle != 0.0) { x = uv.x * c - uv.y * s; y = uv.x * s + uv.y * c; }
            const double u = x - shape.minU;
            const double v = y - shape.minV;
            double nu = pl.x0 + (pl.rotate ? rawH - v : u) * scale;
            double nv = pl.y0 + (pl.rotate ? u : v) * scale;
            uv = {static_cast<float>(nu), static_cast<float>(nv)};
        }
    }
    *outMesh = copy;
    return PG_OK;
}

void addIsland(PackGroup& group, const IslandData& island) {
    group.corners.insert(group.corners.end(), island.cornerIndices.begin(), island.cornerIndices.end());
    group.minU = std::min(group.minU, island.minU); group.minV = std::min(group.minV, island.minV);
    group.maxU = std::max(group.maxU, island.maxU); group.maxV = std::max(group.maxV, island.maxV);
}

} // namespace

PGStatus pg_uv_pack_islands(
    PGMeshRef mesh,
    uint32_t textureSize,
    uint32_t paddingPixels,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkUVEditable(mesh, outDiagnostics) || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    if (textureSize == 0) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_CORNER, 0, 0, 1, "textureSize must be > 0");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    try {
        auto islands = computeUVIslands(*mesh, true);
        std::vector<PackGroup> groups;
        std::vector<Rect2D> obstacles;
        for (const auto& isl : islands) {
            if (isl.pinned) { obstacles.push_back({isl.minU, isl.minV, isl.maxU, isl.maxV}); continue; }
            PackGroup group;
            group.order = groups.size();
            addIsland(group, isl);
            groups.push_back(std::move(group));
        }
        PGUVPackOptions options{};
        options.max = {1, 1};
        options.pixel = 1.0 / static_cast<double>(textureSize);
        options.gap = static_cast<double>(paddingPixels) / static_cast<double>(textureSize);
        options.rotation = PG_UV_ROTATE_QUARTER;
        if (groups.empty() && (islands.empty() || options.gap < 0.5)) {
            // All islands are pinned: keep strictly untouched!
            *outMesh = pg_mesh_clone(mesh);
            return *outMesh ? PG_OK : PG_ERR_OUT_OF_MEMORY;
        }
        return packGroups(mesh, std::move(groups), obstacles, options, {{false, 0}}, true, nullptr, nullptr, outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

PGStatus pg_uv_pack(PGMeshRef mesh, const uint64_t* faceIDs, size_t faceCount, const PGUVPackOptions* options,
                    PGUVContinue keepGoing, void* context, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics) {
    if (!checkUVEditable(mesh, outDiagnostics) || !outMesh || !options) return PG_ERR_INVALID_ARGUMENT;
    DiagBuilder db;
    if (!std::isfinite(options->min.x) || !std::isfinite(options->min.y) || !std::isfinite(options->max.x) || !std::isfinite(options->max.y) ||
        !(options->max.x > options->min.x) || !(options->max.y > options->min.y) || !std::isfinite(options->gap) || options->gap < 0) {
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_CORNER, 0, "Choose an area with a positive width and height.");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    try {
        auto islands = computeUVIslands(*mesh, true);
        std::vector<uint8_t> chosen(mesh->faces.size(), faceCount == 0 ? 1 : 0);
        for (uint32_t fi : faceCount ? resolveTargetFaces(*mesh, faceIDs, faceCount) : std::vector<uint32_t>{}) chosen[fi] = 1;

        std::vector<PackGroup> groups;
        std::vector<Rect2D> obstacles;
        std::vector<double> uvAreas, worldAreas;
        std::map<std::array<int64_t, 9>, size_t> stacks;
        for (const auto& isl : islands) {
            const bool wanted = std::any_of(isl.faceIndices.begin(), isl.faceIndices.end(), [&](uint32_t f) { return chosen[f] != 0; });
            if (isl.pinned || !wanted) { obstacles.push_back({isl.minU, isl.minV, isl.maxU, isl.maxV}); continue; }
            size_t at = groups.size();
            if (options->keepStacks) {
                auto cell = [](double v) { return static_cast<int64_t>(std::llround(v * 1000.0)); };
                double sumU = 0, sumV = 0, area = 0;
                for (uint32_t c : isl.cornerIndices) { sumU += mesh->corners[c].uv.x; sumV += mesh->corners[c].uv.y; }
                for (uint32_t f : isl.faceIndices) area += std::abs(signedFaceUVAreaTopLeft(*mesh, mesh->faces[f]));
                const double corners = static_cast<double>(std::max<size_t>(1, isl.cornerIndices.size()));
                const std::array<int64_t, 9> key{cell(sumU / corners), cell(sumV / corners), cell(area),
                                                 cell(isl.minU), cell(isl.minV), cell(isl.maxU), cell(isl.maxV),
                                                 static_cast<int64_t>(isl.faceIndices.size()), static_cast<int64_t>(isl.cornerIndices.size())};
                at = stacks.try_emplace(key, at).first->second;
            }
            if (at == groups.size()) {
                groups.emplace_back();
                groups.back().order = at;
                uvAreas.push_back(0);
                worldAreas.push_back(0);
            }
            addIsland(groups[at], isl);
            for (uint32_t fi : isl.faceIndices) {
                uvAreas[at] += std::abs(signedFaceUVAreaTopLeft(*mesh, mesh->faces[fi]));
                worldAreas[at] += pg_mesh_face_area(mesh, mesh->faces[fi].id);
            }
        }
        if (groups.empty()) {
            db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Every chosen piece is pinned, so there is nothing to pack.");
            db.flush(outDiagnostics);
            return PG_ERR_INVALID_ARGUMENT;
        }
        if (options->equalize) {
            double uv = 0, world = 0;
            for (size_t i = 0; i < groups.size(); ++i) {
                if (uvAreas[i] > 1e-14 && worldAreas[i] > 1e-14) { uv += uvAreas[i]; world += worldAreas[i]; }
            }
            for (size_t i = 0; i < groups.size() && world > 0; ++i) {
                if (uvAreas[i] > 1e-14 && worldAreas[i] > 1e-14) groups[i].density = std::sqrt((uv / world) * (worldAreas[i] / uvAreas[i]));
            }
        }
        std::vector<PackTrial> trials = {{false, 0}, {false, 1}, {false, 2}};
        if (options->rotation == PG_UV_ROTATE_ANY) trials.insert(trials.end(), {{true, 0}, {true, 1}, {true, 2}});
        return packGroups(mesh, std::move(groups), obstacles, *options, trials, false, keepGoing, context, outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// UV Analysis (Overlaps, Flipped, Collapsed, Islands, Coverage)
// ============================================================================

PGStatus pg_uv_analyze(PGMeshRef mesh, PGUVAnalysis* outAnalysis) {
    if (!mesh || !outAnalysis) return PG_ERR_INVALID_ARGUMENT;
    try {
        std::memset(outAnalysis, 0, sizeof(PGUVAnalysis));

        auto islands = computeUVIslands(*mesh, true);
        outAnalysis->islandCount = islands.size();

        std::vector<uint64_t> flipped;
        std::vector<uint64_t> collapsed;

        struct UVTri {
            uint32_t faceIdx;
            Vec2d p[3];
            double minX, minY, maxX, maxY;
        };
        std::vector<UVTri> uvTris;
        uvTris.reserve(mesh->faces.size() * 2);

        constexpr double kAreaEps = 1e-8;
        double totalUVArea = 0.0;

        const bool hasCV = mesh->cornerVert.size() == mesh->corners.size();
        const uint32_t* cVert = hasCV ? mesh->cornerVert.data() : nullptr;
        std::vector<PGVec3d> fPts;
        std::vector<std::array<uint32_t, 3>> localTris;
        double gMinX = 1e30, gMinY = 1e30, gMaxX = -1e30, gMaxY = -1e30;

        auto pushUVTri = [&](uint32_t fi, uint32_t c0, uint32_t c1, uint32_t c2) {
            const auto& u0 = mesh->corners[c0].uv;
            const auto& u1 = mesh->corners[c1].uv;
            const auto& u2 = mesh->corners[c2].uv;
            UVTri ut{};
            ut.faceIdx = fi;
            ut.p[0] = {static_cast<double>(u0.x), static_cast<double>(u0.y)};
            ut.p[1] = {static_cast<double>(u1.x), static_cast<double>(u1.y)};
            ut.p[2] = {static_cast<double>(u2.x), static_cast<double>(u2.y)};
            double tArea = 0.5 * std::abs((ut.p[1] - ut.p[0]).cross(ut.p[2] - ut.p[0]));
            if (tArea <= kAreaEps) return;
            ut.minX = std::min({ut.p[0].x, ut.p[1].x, ut.p[2].x});
            ut.minY = std::min({ut.p[0].y, ut.p[1].y, ut.p[2].y});
            ut.maxX = std::max({ut.p[0].x, ut.p[1].x, ut.p[2].x});
            ut.maxY = std::max({ut.p[0].y, ut.p[1].y, ut.p[2].y});
            gMinX = std::min(gMinX, ut.minX);
            gMinY = std::min(gMinY, ut.minY);
            gMaxX = std::max(gMaxX, ut.maxX);
            gMaxY = std::max(gMaxY, ut.maxY);
            uvTris.push_back(ut);
        };

        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
            const auto& f = mesh->faces[fi];
            if (f.cornerCount < 3) continue;

            double signedArea = signedFaceUVAreaTopLeft(*mesh, f);
            if (std::abs(signedArea) <= kAreaEps) {
                collapsed.push_back(f.id);
                continue;
            }
            if (signedArea < -kAreaEps) {
                flipped.push_back(f.id);
            }
            totalUVArea += std::abs(signedArea);

            if (f.cornerCount == 3) {
                pushUVTri(fi, f.cornerStart, f.cornerStart + 1, f.cornerStart + 2);
                continue;
            }
            if (f.cornerCount == 4 && hasCV) {
                const uint32_t c0 = f.cornerStart;
                const uint32_t v0 = cVert[c0], v1 = cVert[c0 + 1], v2 = cVert[c0 + 2], v3 = cVert[c0 + 3];
                if (v0 != kInvalidIdx && v1 != kInvalidIdx && v2 != kInvalidIdx && v3 != kInvalidIdx) {
                    const PGVec3d& p0 = mesh->vertices[v0].position;
                    const PGVec3d& p1 = mesh->vertices[v1].position;
                    const PGVec3d& p2 = mesh->vertices[v2].position;
                    const PGVec3d& p3 = mesh->vertices[v3].position;
                    PGVec3d e01 = sub(p1, p0), e12 = sub(p2, p1), e23 = sub(p3, p2), e30 = sub(p0, p3);
                    PGVec3d fn = add(cross(e01, sub(p2, p0)), cross(sub(p2, p0), sub(p3, p0)));
                    double d012 = dot(cross(e01, sub(p2, p0)), fn);
                    double d023 = dot(cross(sub(p2, p0), sub(p3, p0)), fn);
                    if (d012 >= 0.0 && d023 >= 0.0) {
                        pushUVTri(fi, c0, c0 + 1, c0 + 2);
                        pushUVTri(fi, c0, c0 + 2, c0 + 3);
                        continue;
                    }
                    double d123 = dot(cross(e12, sub(p3, p1)), fn);
                    double d130 = dot(cross(sub(p3, p1), sub(p0, p1)), fn);
                    if (d123 >= 0.0 && d130 >= 0.0) {
                        pushUVTri(fi, c0 + 1, c0 + 2, c0 + 3);
                        pushUVTri(fi, c0 + 1, c0 + 3, c0);
                        continue;
                    }
                }
            }

            fPts.resize(f.cornerCount);
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                uint32_t vi = hasCV ? cVert[f.cornerStart + k] : kInvalidIdx;
                if (vi == kInvalidIdx) vi = mesh->vertIndex.at(mesh->corners[f.cornerStart + k].vertexID);
                fPts[k] = mesh->vertices[vi].position;
            }
            PGVec3d fn = computeNewellNormal(fPts);
            triangulateFaceLocal(fPts, fn, localTris);

            for (const auto& lt : localTris) {
                pushUVTri(fi, f.cornerStart + lt[0], f.cornerStart + lt[1], f.cornerStart + lt[2]);
            }
        }

        constexpr double kOverlapEps = 1e-6;
        std::vector<uint64_t> overlapVec;
        const size_t nTris = uvTris.size();
        if (nTris >= 2) {
            const double spanX = gMaxX - gMinX;
            const double spanY = gMaxY - gMinY;
            if (nTris >= 256 && spanX > 1e-9 && spanY > 1e-9) {
                // 2D uniform spatial grid (CSR) + parallel cell-pair overlap detection.
                const double aspect = std::clamp(spanX / spanY, 0.125, 8.0);
                const double targetCells = std::clamp(static_cast<double>(nTris) * 0.5, 64.0, 65536.0);
                const uint32_t gridW = static_cast<uint32_t>(std::clamp(std::sqrt(targetCells * aspect), 4.0, 256.0));
                const uint32_t gridH = static_cast<uint32_t>(std::clamp(std::sqrt(targetCells / aspect), 4.0, 256.0));
                const double invCellX = static_cast<double>(gridW) / spanX;
                const double invCellY = static_cast<double>(gridH) / spanY;
                const uint32_t numCells = gridW * gridH;

                struct TriCells { uint32_t x0, y0, x1, y1; bool large; };
                std::vector<TriCells> tCells(nTris);
                std::vector<uint32_t> cellCounts(numCells, 0);
                std::vector<uint32_t> largeTris;

                for (uint32_t i = 0; i < nTris; ++i) {
                    const auto& t = uvTris[i];
                    uint32_t x0 = static_cast<uint32_t>(std::clamp((t.minX - gMinX) * invCellX, 0.0, static_cast<double>(gridW - 1)));
                    uint32_t x1 = static_cast<uint32_t>(std::clamp((t.maxX - gMinX) * invCellX, 0.0, static_cast<double>(gridW - 1)));
                    uint32_t y0 = static_cast<uint32_t>(std::clamp((t.minY - gMinY) * invCellY, 0.0, static_cast<double>(gridH - 1)));
                    uint32_t y1 = static_cast<uint32_t>(std::clamp((t.maxY - gMinY) * invCellY, 0.0, static_cast<double>(gridH - 1)));
                    const uint32_t areaCells = (x1 - x0 + 1) * (y1 - y0 + 1);
                    if (areaCells > 32) {
                        tCells[i] = {x0, y0, x1, y1, true};
                        largeTris.push_back(i);
                    } else {
                        tCells[i] = {x0, y0, x1, y1, false};
                        for (uint32_t cy = y0; cy <= y1; ++cy) {
                            const uint32_t rowBase = cy * gridW;
                            for (uint32_t cx = x0; cx <= x1; ++cx) ++cellCounts[rowBase + cx];
                        }
                    }
                }

                std::vector<uint32_t> cellStart(numCells + 1, 0);
                for (uint32_t c = 0; c < numCells; ++c) cellStart[c + 1] = cellStart[c] + cellCounts[c];
                std::vector<uint32_t> cellTris(cellStart[numCells]);
                std::vector<uint32_t> cursor(cellStart.begin(), cellStart.begin() + numCells);
                for (uint32_t i = 0; i < nTris; ++i) {
                    const auto& tc = tCells[i];
                    if (tc.large) continue;
                    for (uint32_t cy = tc.y0; cy <= tc.y1; ++cy) {
                        const uint32_t rowBase = cy * gridW;
                        for (uint32_t cx = tc.x0; cx <= tc.x1; ++cx) {
                            cellTris[cursor[rowBase + cx]++] = i;
                        }
                    }
                }

                std::vector<std::atomic<uint8_t>> faceHit(mesh->faces.size());
                runGeometryRanges(numCells, 256, [&](uint32_t begin, uint32_t end) {
                    for (uint32_t c = begin; c < end; ++c) {
                        const uint32_t s = cellStart[c], e = cellStart[c + 1];
                        if (e - s < 2) continue;
                        for (uint32_t ii = s; ii < e; ++ii) {
                            const uint32_t i = cellTris[ii];
                            const auto& a = uvTris[i];
                            for (uint32_t jj = ii + 1; jj < e; ++jj) {
                                const uint32_t j = cellTris[jj];
                                const auto& b = uvTris[j];
                                if (a.faceIdx == b.faceIdx) continue;
                                if (b.minX > a.maxX - kOverlapEps || a.minX > b.maxX - kOverlapEps) continue;
                                if (b.minY > a.maxY - kOverlapEps || a.minY > b.maxY - kOverlapEps) continue;
                                // Deduplicate multi-cell pairs by testing only in their first shared cell.
                                const uint32_t sx = std::max(tCells[i].x0, tCells[j].x0);
                                const uint32_t sy = std::max(tCells[i].y0, tCells[j].y0);
                                if (sy * gridW + sx != c) continue;
                                if (trianglesOverlap2D(a.p, b.p, kOverlapEps)) {
                                    faceHit[a.faceIdx].store(1, std::memory_order_relaxed);
                                    faceHit[b.faceIdx].store(1, std::memory_order_relaxed);
                                }
                            }
                        }
                    }
                });

                if (!largeTris.empty()) {
                    runGeometryRanges(static_cast<uint32_t>(nTris), 2048, [&](uint32_t begin, uint32_t end) {
                        for (uint32_t i = begin; i < end; ++i) {
                            const auto& a = uvTris[i];
                            for (uint32_t j : largeTris) {
                                if (i == j || (tCells[i].large && j <= i)) continue;
                                const auto& b = uvTris[j];
                                if (a.faceIdx == b.faceIdx) continue;
                                if (b.minX > a.maxX - kOverlapEps || a.minX > b.maxX - kOverlapEps) continue;
                                if (b.minY > a.maxY - kOverlapEps || a.minY > b.maxY - kOverlapEps) continue;
                                if (trianglesOverlap2D(a.p, b.p, kOverlapEps)) {
                                    faceHit[a.faceIdx].store(1, std::memory_order_relaxed);
                                    faceHit[b.faceIdx].store(1, std::memory_order_relaxed);
                                }
                            }
                        }
                    });
                }

                for (size_t fi = 0; fi < faceHit.size(); ++fi) {
                    if (faceHit[fi].load(std::memory_order_relaxed)) overlapVec.push_back(mesh->faces[fi].id);
                }
            } else {
                std::unordered_set<uint64_t> overlapping;
                std::sort(uvTris.begin(), uvTris.end(), [](const UVTri& a, const UVTri& b) {
                    return a.minX < b.minX;
                });
                for (size_t i = 0; i < nTris; ++i) {
                    const auto& a = uvTris[i];
                    for (size_t j = i + 1; j < nTris; ++j) {
                        const auto& b = uvTris[j];
                        if (b.minX > a.maxX - kOverlapEps) break;
                        if (a.faceIdx == b.faceIdx) continue;
                        if (b.minY > a.maxY - kOverlapEps || a.minY > b.maxY - kOverlapEps) continue;
                        if (trianglesOverlap2D(a.p, b.p, kOverlapEps)) {
                            overlapping.insert(mesh->faces[a.faceIdx].id);
                            overlapping.insert(mesh->faces[b.faceIdx].id);
                        }
                    }
                }
                overlapVec.assign(overlapping.begin(), overlapping.end());
            }
        }

        outAnalysis->overlappingFaces = makeSortedUniqueIDList(std::move(overlapVec));
        outAnalysis->flippedFaces = makeSortedUniqueIDList(std::move(flipped));
        outAnalysis->collapsedFaces = makeSortedUniqueIDList(std::move(collapsed));
        outAnalysis->coverage = std::clamp(totalUVArea, 0.0, 1.0);
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}
