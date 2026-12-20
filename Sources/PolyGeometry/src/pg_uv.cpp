#include "pg_mesh_internal.hpp"
#include <cmath>
#include <numeric>
#include <queue>

using namespace pg;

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

struct IslandData {
    std::vector<uint32_t> faceIndices;
    std::vector<uint32_t> cornerIndices;
    double minU{1e30}, minV{1e30}, maxU{-1e30}, maxV{-1e30};
    bool pinned{false};
};

// Partition all faces of mesh into UV islands (faces connected across non-seam edges with continuous UVs)
std::vector<IslandData> computeUVIslands(const PGMeshOpaque& mesh, bool useUVContinuity) {
    size_t nf = mesh.faces.size();
    std::vector<uint8_t> visited(nf, 0);
    std::vector<IslandData> islands;
    constexpr float kUVEps = 1e-4f;

    auto uvClose = [](const PGVec2f& a, const PGVec2f& b) {
        return std::abs(a.x - b.x) <= kUVEps && std::abs(a.y - b.y) <= kUVEps;
    };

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
    next.reserve(freeRects.size() + 8);
    constexpr double kMinDim = 1e-9;
    for (const auto& r : freeRects) {
        if (!r.overlaps(obs)) {
            next.push_back(r);
            continue;
        }
        if (obs.x0 > r.x0 + kMinDim) next.push_back({r.x0, r.y0, obs.x0, r.y1});
        if (obs.x1 < r.x1 - kMinDim) next.push_back({obs.x1, r.y0, r.x1, r.y1});
        if (obs.y0 > r.y0 + kMinDim) next.push_back({r.x0, r.y0, r.x1, obs.y0});
        if (obs.y1 < r.y1 - kMinDim) next.push_back({r.x0, obs.y1, r.x1, r.y1});
    }
    // Prune redundant rectangles contained inside another
    std::vector<Rect2D> pruned;
    pruned.reserve(next.size());
    for (size_t i = 0; i < next.size(); ++i) {
        bool contained = false;
        for (size_t j = 0; j < next.size(); ++j) {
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
        DiagBuilder db;
        auto islands = computeUVIslands(*mesh, true);
        if (islands.empty()) {
            *outMesh = pg_mesh_clone(mesh);
            return PG_OK;
        }

        double gutter = static_cast<double>(paddingPixels) / static_cast<double>(textureSize);
        if (gutter >= 0.5) {
            db.add(PG_ERR_INSUFFICIENT_UV_ROOM, PG_DOMAIN_CORNER, 0, gutter, 0.5, "Padding exceeds tile dimensions");
            db.flush(outDiagnostics);
            return PG_ERR_INSUFFICIENT_UV_ROOM;
        }

        std::vector<size_t> pinnedIdx, unpinnedIdx;
        for (size_t i = 0; i < islands.size(); ++i) {
            if (islands[i].pinned) pinnedIdx.push_back(i);
            else unpinnedIdx.push_back(i);
        }

        if (unpinnedIdx.empty()) {
            // All islands are pinned: keep strictly untouched!
            *outMesh = pg_mesh_clone(mesh);
            return PG_OK;
        }

        // Build base free rectangles in [margin, 1 - margin]^2 after subtracting pinned island obstacles (+ gutter!)
        // Reserve a full pixel margin at tile edges and between charts.
        // Float32 roundoff at the upper bound must not erode that margin.
        if (gutter > 0) gutter += 2.0 * std::numeric_limits<float>::epsilon();
        double borderMargin = gutter;
        std::vector<Rect2D> baseFree = {{borderMargin, borderMargin, 1.0 - borderMargin, 1.0 - borderMargin}};
        for (size_t pi : pinnedIdx) {
            const auto& isl = islands[pi];
            Rect2D obs{
                isl.minU - gutter,
                isl.minV - gutter,
                isl.maxU + gutter,
                isl.maxV + gutter
            };
            subtractObstacle(baseFree, obs);
        }

        // Sort unpinned islands by max dimension descending for best packing
        std::sort(unpinnedIdx.begin(), unpinnedIdx.end(), [&](size_t a, size_t b) {
            double ha = std::max(islands[a].maxU - islands[a].minU, islands[a].maxV - islands[a].minV);
            double hb = std::max(islands[b].maxU - islands[b].minU, islands[b].maxV - islands[b].minV);
            if (std::abs(ha - hb) > 1e-9) return ha > hb;
            return a < b;
        });

        // Compute natural dimensions of unpinned islands
        std::vector<double> rawW(unpinnedIdx.size()), rawH(unpinnedIdx.size());
        double maxNatural = 0.0;
        double minNonZeroDim = 1e30;
        for (size_t i = 0; i < unpinnedIdx.size(); ++i) {
            const auto& isl = islands[unpinnedIdx[i]];
            rawW[i] = std::max(isl.maxU - isl.minU, 1e-6);
            rawH[i] = std::max(isl.maxV - isl.minV, 1e-6);
            maxNatural = std::max({maxNatural, rawW[i], rawH[i]});
            minNonZeroDim = std::min({minNonZeroDim, rawW[i], rawH[i]});
        }

        struct Placement { double x0, y0; bool rotate; };

        auto tryPackAtScale = [&](double s, std::vector<Placement>& outPlaces) -> bool {
            outPlaces.resize(unpinnedIdx.size());
            std::vector<Rect2D> freeRects = baseFree;

            for (size_t i = 0; i < unpinnedIdx.size(); ++i) {
                double w = rawW[i] * s;
                double h = rawH[i] * s;

                // Best-short-side-fit placement
                size_t bestRect = freeRects.size();
                double bestShortSide = 1e30;
                double bestY = 1e30;
                bool rotate = false;
                for (size_t r = 0; r < freeRects.size(); ++r) {
                    for (int turn = 0; turn <= 1; ++turn) {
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

        // Minimum viable scale: each island must be at least 1 pixel wide/tall (1.0 / textureSize) and s >= 1e-3
        double minScale = std::max(1e-3, (1.0 / static_cast<double>(textureSize)) / std::max(minNonZeroDim, 1e-6));
        double maxScale = (1.0 - 2.0 * borderMargin) / std::max(maxNatural, 1e-6);

        std::vector<Placement> bestPlaces;
        if (maxScale < minScale || !tryPackAtScale(minScale, bestPlaces)) {
            db.add(PG_ERR_INSUFFICIENT_UV_ROOM, PG_DOMAIN_CORNER, 0, minScale, maxScale,
                   "Insufficient UV room to pack unpinned islands around pinned islands with requested gutter");
            db.flush(outDiagnostics);
            return PG_ERR_INSUFFICIENT_UV_ROOM;
        }

        // Binary search for largest feasible scale in [minScale, maxScale]
        double lo = minScale, hi = maxScale;
        double bestScale = minScale;
        for (int iter = 0; iter < 24; ++iter) {
            double mid = 0.5 * (lo + hi);
            std::vector<Placement> trial;
            if (tryPackAtScale(mid, trial)) {
                bestScale = mid;
                bestPlaces = std::move(trial);
                lo = mid;
            } else {
                hi = mid;
            }
        }

        // Apply placements ONLY to unpinned islands; pinned islands remain byte-for-byte identical!
        PGMeshRef copy = pg_mesh_clone(mesh);
        if (!copy) return PG_ERR_OUT_OF_MEMORY;

        for (size_t i = 0; i < unpinnedIdx.size(); ++i) {
            const auto& isl = islands[unpinnedIdx[i]];
            const auto& pl = bestPlaces[i];
            for (uint32_t ci : isl.cornerIndices) {
                auto& uv = copy->corners[ci].uv;
                const double u = static_cast<double>(uv.x) - isl.minU;
                const double v = static_cast<double>(uv.y) - isl.minV;
                double nu = pl.x0 + (pl.rotate ? rawH[i] - v : u) * bestScale;
                double nv = pl.y0 + (pl.rotate ? u : v) * bestScale;
                uv = {static_cast<float>(nu), static_cast<float>(nv)};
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
        std::unordered_set<uint64_t> overlapping;

        struct UVTri {
            uint32_t faceIdx;
            Vec2d p[3];
            double minX, minY, maxX, maxY;
        };
        std::vector<UVTri> uvTris;
        uvTris.reserve(mesh->faces.size() * 2);

        constexpr double kAreaEps = 1e-8;
        double totalUVArea = 0.0;

        std::vector<PGVec3d> fPts;
        std::vector<std::array<uint32_t, 3>> localTris;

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

            fPts.resize(f.cornerCount);
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                fPts[k] = mesh->vertices[mesh->vertIndex.at(mesh->corners[f.cornerStart + k].vertexID)].position;
            }
            PGVec3d fn = computeNewellNormal(fPts);
            triangulateFaceLocal(fPts, fn, localTris);

            for (const auto& lt : localTris) {
                UVTri ut{};
                ut.faceIdx = fi;
                ut.minX = ut.minY = 1e30;
                ut.maxX = ut.maxY = -1e30;
                for (int j = 0; j < 3; ++j) {
                    const auto& c = mesh->corners[f.cornerStart + lt[j]];
                    ut.p[j] = {static_cast<double>(c.uv.x), static_cast<double>(c.uv.y)};
                    ut.minX = std::min(ut.minX, ut.p[j].x);
                    ut.minY = std::min(ut.minY, ut.p[j].y);
                    ut.maxX = std::max(ut.maxX, ut.p[j].x);
                    ut.maxY = std::max(ut.maxY, ut.p[j].y);
                }
                double tArea = 0.5 * std::abs((ut.p[1] - ut.p[0]).cross(ut.p[2] - ut.p[0]));
                if (tArea > kAreaEps) uvTris.push_back(ut);
            }
        }

        // Sweep-and-prune by minX for fast 2D overlap detection
        std::sort(uvTris.begin(), uvTris.end(), [](const UVTri& a, const UVTri& b) {
            return a.minX < b.minX;
        });

        constexpr double kOverlapEps = 1e-6;
        for (size_t i = 0; i < uvTris.size(); ++i) {
            const auto& a = uvTris[i];
            for (size_t j = i + 1; j < uvTris.size(); ++j) {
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

        std::vector<uint64_t> overlapVec(overlapping.begin(), overlapping.end());
        outAnalysis->overlappingFaces = makeSortedUniqueIDList(std::move(overlapVec));
        outAnalysis->flippedFaces = makeSortedUniqueIDList(std::move(flipped));
        outAnalysis->collapsedFaces = makeSortedUniqueIDList(std::move(collapsed));
        outAnalysis->coverage = std::clamp(totalUVArea, 0.0, 1.0);
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}
