// Interactive UV editing: points and pieces of the active map, stretch, relaxing and live unfolding.
#include "pg_uv_internal.hpp"
#include <algorithm>
#include <cmath>
#include <mutex>
#include <numeric>

using namespace pg;

namespace {

struct UVTriangle {
    uint32_t p[3];
    uint32_t face;
    Vec2d rest[3]; // Flat shape in meters, turned over for mirrored pieces.
    double w[3];   // Cotangent weight of the edge from corner k to k + 1.
    double area;   // In square meters, always positive.
};

double twice(const Vec2d& a, const Vec2d& b, const Vec2d& c) { return (b - a).cross(c - a); }

struct DisjointSet {
    std::vector<uint32_t> parent;
    explicit DisjointSet(size_t n) : parent(n) { std::iota(parent.begin(), parent.end(), 0u); }
    uint32_t find(uint32_t x) {
        while (parent[x] != x) { parent[x] = parent[parent[x]]; x = parent[x]; }
        return x;
    }
    void join(uint32_t a, uint32_t b) { a = find(a); b = find(b); if (a != b) parent[std::max(a, b)] = std::min(a, b); }
};

} // namespace

struct PGUVLayoutOpaque {
    explicit PGUVLayoutOpaque(PGMeshRef source) : mesh(source) { pg_mesh_retain(mesh); }
    ~PGUVLayoutOpaque() { pg_mesh_release(mesh); }
    PGUVLayoutOpaque(const PGUVLayoutOpaque&) = delete;
    PGUVLayoutOpaque& operator=(const PGUVLayoutOpaque&) = delete;

    PGMeshRef mesh;
    std::vector<PGVec2f> points;
    std::vector<uint8_t> pointFlags;
    std::vector<uint32_t> cornerPoints, facePieces, cornerTwins;
    std::vector<uint8_t> cornerJoined;
    // Only stretch and relaxing need these, so the first of them builds them. See needTriangles.
    std::once_flag trianglesOnce;
    std::vector<UVTriangle> triangles;
    PGAdjacency pointTriangles;
    size_t faceCount{0}, pieceCount{0};
};

namespace {

void buildTriangles(const PGMeshOpaque& mesh, PGUVLayoutOpaque& layout) {
    std::vector<double> signedArea(layout.pieceCount, 0.0);
    for (size_t f = 0; f < mesh.faces.size(); ++f) {
        const auto& face = mesh.faces[f];
        double sum = 0;
        for (uint32_t k = 0; k < face.cornerCount; ++k) {
            const auto& a = mesh.corners[face.cornerStart + k].uv;
            const auto& b = mesh.corners[face.cornerStart + (k + 1) % face.cornerCount].uv;
            sum += static_cast<double>(a.x) * b.y - static_cast<double>(b.x) * a.y;
        }
        signedArea[layout.facePieces[f]] += sum;
    }
    std::vector<PGVec3d> pts;
    std::vector<std::array<uint32_t, 3>> local;
    layout.triangles.reserve(mesh.corners.size());
    for (uint32_t f = 0; f < mesh.faces.size(); ++f) {
        const auto& face = mesh.faces[f];
        if (face.cornerCount < 3) continue;
        pts.resize(face.cornerCount);
        for (uint32_t k = 0; k < face.cornerCount; ++k) pts[k] = mesh.vertices[mesh.cornerVert[face.cornerStart + k]].position;
        triangulateFaceLocal(pts, computeNewellNormal(pts), local);
        // V points down, so a face seen from outside has a negative turning direction.
        const double side = signedArea[layout.facePieces[f]] > 0 ? 1.0 : -1.0;
        for (const auto& t : local) {
            UVTriangle tri{};
            tri.face = f;
            for (int k = 0; k < 3; ++k) tri.p[k] = layout.cornerPoints[face.cornerStart + t[k]];
            if (tri.p[0] == tri.p[1] || tri.p[1] == tri.p[2] || tri.p[2] == tri.p[0]) continue;
            const PGVec3d e1 = sub(pts[t[1]], pts[t[0]]), e2 = sub(pts[t[2]], pts[t[0]]);
            const double length1 = length(e1), doubled = length(cross(e1, e2));
            const double longest = std::max({lengthSq(e1), lengthSq(e2), distSq(pts[t[1]], pts[t[2]])});
            if (!(longest > 0) || !std::isfinite(doubled) || doubled <= 1e-9 * longest) continue; // A sliver has no shape to keep.
            tri.rest[1] = {length1, 0.0};
            tri.rest[2] = {dot(e1, e2) / length1, side * doubled / length1};
            tri.area = 0.5 * doubled;
            for (int k = 0; k < 3; ++k) {
                const Vec2d a = tri.rest[k] - tri.rest[(k + 2) % 3], b = tri.rest[(k + 1) % 3] - tri.rest[(k + 2) % 3];
                // Keep the weights positive. The energy stays valid and every step lowers it.
                tri.w[k] = std::clamp(0.5 * a.dot(b) / doubled, 0.02, 50.0);
            }
            layout.triangles.push_back(tri);
        }
    }
    layout.pointTriangles.build(layout.points.size(), [&](auto emit) {
        for (uint32_t t = 0; t < layout.triangles.size(); ++t)
            for (uint32_t p : layout.triangles[t].p) emit(p, t);
    });
}

/// Safe from several threads at once.
void needTriangles(PGUVLayoutOpaque& layout) {
    std::call_once(layout.trianglesOnce, [&] {
        layout.triangles.clear(); // An earlier try may have run out of memory halfway.
        buildTriangles(*layout.mesh, layout);
    });
}

} // namespace

PGStatus pg_uv_layout_create(PGMeshRef mesh, PGUVLayoutRef* outLayout, PGDiagnosticList* outDiagnostics) {
    if (!mesh || !outLayout) return PG_ERR_INVALID_ARGUMENT;
    *outLayout = nullptr;
    try {
        auto layout = std::make_unique<PGUVLayoutOpaque>(mesh);
        const size_t corners = mesh->corners.size();
        layout->faceCount = mesh->faces.size();
        layout->cornerPoints.assign(corners, kInvalidIdx);
        layout->cornerTwins = mesh->cornerTwin;
        layout->cornerTwins.resize(corners, kInvalidIdx);
        layout->cornerJoined.assign(corners, 0);
        for (const auto& c : mesh->corners) {
            if (isFinite(c.uv)) continue;
            DiagBuilder db;
            db.add(PG_ERR_NONFINITE, PG_DOMAIN_CORNER, c.id, "This UV map has an invalid position. Unfold it again.");
            db.flush(outDiagnostics);
            return PG_ERR_NONFINITE;
        }
        for (uint32_t e = 0; e < mesh->edges.size(); ++e) {
            if (mesh->edges[e].flags & PG_EDGE_SEAM) continue;
            for (uint32_t c : mesh->edgeCorners[e]) {
                const uint32_t twin = mesh->cornerTwin[c];
                layout->cornerJoined[c] = twin != kInvalidIdx && uvClose(mesh->corners[c].uv, mesh->corners[mesh->cornerNext[twin]].uv) &&
                    uvClose(mesh->corners[mesh->cornerNext[c]].uv, mesh->corners[twin].uv);
            }
        }
        // The same pieces in the same order as computeUVIslands, without its lists.
        layout->facePieces.assign(mesh->faces.size(), kInvalidIdx);
        std::vector<uint32_t> open;
        for (uint32_t seed = 0; seed < mesh->faces.size(); ++seed) {
            if (layout->facePieces[seed] != kInvalidIdx) continue;
            const auto piece = static_cast<uint32_t>(layout->pieceCount++);
            layout->facePieces[seed] = piece;
            open.push_back(seed);
            while (!open.empty()) {
                const auto& face = mesh->faces[open.back()];
                open.pop_back();
                for (uint32_t c = face.cornerStart; c < face.cornerStart + face.cornerCount; ++c) {
                    if (!layout->cornerJoined[c]) continue;
                    const uint32_t other = mesh->cornerFace[mesh->cornerTwin[c]];
                    if (other == kInvalidIdx || layout->facePieces[other] != kInvalidIdx) continue;
                    layout->facePieces[other] = piece;
                    open.push_back(other);
                }
            }
        }
        std::vector<uint32_t> cornerPiece(corners, 0);
        for (uint32_t c = 0; c < corners; ++c)
            if (mesh->cornerFace[c] != kInvalidIdx) cornerPiece[c] = layout->facePieces[mesh->cornerFace[c]];
        for (uint32_t v = 0; v < mesh->vertices.size(); ++v) {
            const auto around = mesh->vertexCorners[v];
            for (size_t i = 0; i < around.size(); ++i) {
                const uint32_t c = around[i];
                for (size_t j = 0; j < i; ++j) {
                    const uint32_t o = around[j];
                    if (cornerPiece[o] != cornerPiece[c] || !uvClose(mesh->corners[o].uv, mesh->corners[c].uv)) continue;
                    layout->cornerPoints[c] = layout->cornerPoints[o];
                    break;
                }
                if (layout->cornerPoints[c] == kInvalidIdx) {
                    layout->cornerPoints[c] = static_cast<uint32_t>(layout->points.size());
                    layout->points.push_back(mesh->corners[c].uv);
                }
            }
        }
        layout->pointFlags.assign(layout->points.size(), 0);
        for (uint32_t c = 0; c < corners; ++c) {
            const uint32_t p = layout->cornerPoints[c];
            if (p == kInvalidIdx) continue;
            if (!layout->cornerJoined[c]) {
                layout->pointFlags[p] |= PG_UV_POINT_BORDER;
                const uint32_t nextC = mesh->cornerNext[c];
                if (nextC != kInvalidIdx && layout->cornerPoints[nextC] != kInvalidIdx) {
                    layout->pointFlags[layout->cornerPoints[nextC]] |= PG_UV_POINT_BORDER;
                }
            }
            if (mesh->corners[c].flags & PG_CORNER_UV_PINNED) layout->pointFlags[p] |= PG_UV_POINT_PINNED;
        }
        *outLayout = layout.release();
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

void pg_uv_layout_free(PGUVLayoutRef layout) { delete layout; }
size_t pg_uv_layout_point_count(PGUVLayoutRef layout) { return layout->points.size(); }
size_t pg_uv_layout_piece_count(PGUVLayoutRef layout) { return layout->pieceCount; }
const PGVec2f* pg_uv_layout_points(PGUVLayoutRef layout) { return layout->points.data(); }
const uint8_t* pg_uv_layout_point_flags(PGUVLayoutRef layout) { return layout->pointFlags.data(); }
const uint32_t* pg_uv_layout_corner_points(PGUVLayoutRef layout) { return layout->cornerPoints.data(); }
const uint32_t* pg_uv_layout_face_pieces(PGUVLayoutRef layout) { return layout->facePieces.data(); }
const uint32_t* pg_uv_layout_corner_twins(PGUVLayoutRef layout) { return layout->cornerTwins.data(); }
const uint8_t* pg_uv_layout_corner_joined(PGUVLayoutRef layout) { return layout->cornerJoined.data(); }

PGStatus pg_uv_set_coordinates(PGMeshRef mesh, const PGVec2f* uv, size_t count, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics) {
    if (!mesh || !outMesh || mesh->readOnlyPreview || count != mesh->corners.size() || (count && !uv)) return PG_ERR_INVALID_ARGUMENT;
    for (size_t i = 0; i < count; ++i) {
        if (isFinite(uv[i])) continue;
        DiagBuilder db;
        db.add(PG_ERR_NONFINITE, PG_DOMAIN_CORNER, mesh->corners[i].id, "The edit would move a UV point out of range.");
        db.flush(outDiagnostics);
        return PG_ERR_NONFINITE;
    }
    PGMeshRef copy = pg_mesh_clone(mesh);
    if (!copy) return PG_ERR_OUT_OF_MEMORY;
    for (size_t i = 0; i < count; ++i) {
        auto& c = copy->corners[i];
        if (c.uv.x == uv[i].x && c.uv.y == uv[i].y) continue;
        c.uv = uv[i];
        c.flags &= ~static_cast<uint32_t>(PG_CORNER_UNMAPPED_UV);
    }
    *outMesh = copy;
    return PG_OK;
}

// ============================================================================
// Stretch
// ============================================================================

PGStatus pg_uv_layout_stretch(PGUVLayoutRef layout, const PGVec2f* points, bool angle, float* faceValues) {
    if (!layout || !points || !faceValues) return PG_ERR_INVALID_ARGUMENT;
    for (size_t i = 0; i < layout->points.size(); ++i) if (!isFinite(points[i])) return PG_ERR_NONFINITE;
    auto at = [&](uint32_t p) { return Vec2d(points[p].x, points[p].y); };
    try {
        needTriangles(*layout);
        std::vector<double> faceUV(layout->faceCount, 0.0), faceRest(layout->faceCount, 0.0), faceAngle(layout->faceCount, 0.0);
        double totalUV = 0, totalRest = 0;
        for (const auto& t : layout->triangles) {
            const Vec2d a = at(t.p[0]), b = at(t.p[1]), c = at(t.p[2]);
            const double uv = 0.5 * twice(a, b, c), rest = 0.5 * twice(t.rest[0], t.rest[1], t.rest[2]);
            faceUV[t.face] += std::abs(uv);
            faceRest[t.face] += t.area;
            totalUV += std::abs(uv);
            totalRest += t.area;
            if (angle) {
                const double det = 2 * rest; // rest[0] is the origin and rest[1] lies on the first axis.
                const Vec2d du = (b - a) / t.rest[1].x;
                const Vec2d dv = ((c - a) - du * t.rest[2].x) / t.rest[2].y;
                const double sx = du.x + dv.y, sy = du.y - dv.x;
                const double dx = du.x - dv.y, dy = du.y + dv.x;
                const double sum = 0.5 * std::sqrt(sx * sx + sy * sy), difference = 0.5 * std::sqrt(dx * dx + dy * dy);
                const double large = sum + difference, small = std::max(0.0, sum - difference);
                faceAngle[t.face] += t.area * (uv * det <= 0 || large <= 1e-15 ? 1.0 : 1.0 - small / large);
            }
        }
        const double average = totalRest > 0 ? totalUV / totalRest : 0;
        for (size_t f = 0; f < layout->faceCount; ++f) {
            if (angle) { faceValues[f] = faceRest[f] > 0 ? static_cast<float>(faceAngle[f] / faceRest[f]) : 0.f; continue; }
            if (!(faceRest[f] > 0) || !(average > 0)) { faceValues[f] = 0.f; continue; }
            faceValues[f] = static_cast<float>(std::clamp(std::log2(std::max(faceUV[f], 1e-30) / (faceRest[f] * average)), -16.0, 16.0));
        }
        return PG_OK;
    } catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}

// ============================================================================
// As-rigid-as-possible solver
// ============================================================================

struct PGUVSolverOpaque {
    const PGUVLayoutOpaque* layout;
    std::vector<uint32_t> triangles;     // Those with at least one free point
    std::vector<uint32_t> free;          // Row to point
    std::vector<int32_t> row;            // Point to row, -1 for anchors
    std::vector<Vec2d> now;              // By point
    std::vector<PGVec2f> start;          // By point, for the fold guard
    std::vector<uint32_t> part;          // Connected part by row
    struct Part { double scale{1}; size_t anchors{0}; bool fit{false}; Vec2d center; };
    std::vector<Part> parts;
    std::vector<uint32_t> triPart;
    std::vector<uint32_t> anchorPoints, anchorParts; // One entry for each anchor and part it holds
    std::vector<size_t> rowStart;        // Sparse rows between free points
    std::vector<uint32_t> column;
    std::vector<double> value, diagonal, invDiagonal;
    std::vector<Vec2d> rhs, r, z, p, q;
};

PGStatus pg_uv_solver_create(PGUVLayoutRef layout, const PGVec2f* points, const uint8_t* movable, bool fitScale,
                             PGUVSolverRef* outSolver, PGDiagnosticList* outDiagnostics) {
    if (!layout || !points || !movable || !outSolver) return PG_ERR_INVALID_ARGUMENT;
    *outSolver = nullptr;
    try {
        needTriangles(*layout);
        auto s = std::make_unique<PGUVSolverOpaque>();
        const size_t n = layout->points.size();
        s->layout = layout;
        s->row.assign(n, -1);
        s->start.assign(points, points + n);
        s->now.resize(n);
        for (size_t i = 0; i < n; ++i) {
            if (!isFinite(points[i])) return PG_ERR_NONFINITE;
            s->now[i] = {points[i].x, points[i].y};
            if (!movable[i] || layout->pointTriangles[i].empty()) continue;
            s->row[i] = static_cast<int32_t>(s->free.size());
            s->free.push_back(static_cast<uint32_t>(i));
            for (uint32_t t : layout->pointTriangles[i]) s->triangles.push_back(t);
        }
        std::sort(s->triangles.begin(), s->triangles.end());
        s->triangles.erase(std::unique(s->triangles.begin(), s->triangles.end()), s->triangles.end());
        if (s->free.empty()) {
            DiagBuilder db;
            db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_CORNER, 0, "Nothing here can move. Every point is pinned, on a kept border or without a face.");
            db.flush(outDiagnostics);
            return PG_ERR_INVALID_ARGUMENT;
        }
        const size_t rows = s->free.size();
        DisjointSet sets(rows);
        std::vector<std::pair<uint64_t, double>> entries;
        entries.reserve(s->triangles.size() * 6);
        s->diagonal.assign(rows, 0.0);
        for (uint32_t ti : s->triangles) {
            const auto& t = layout->triangles[ti];
            for (int k = 0; k < 3; ++k) {
                const int32_t a = s->row[t.p[k]], b = s->row[t.p[(k + 1) % 3]];
                if (a >= 0) s->diagonal[a] += t.w[k];
                if (b >= 0) s->diagonal[b] += t.w[k];
                if (a >= 0 && b >= 0) {
                    sets.join(a, b);
                    entries.push_back({(static_cast<uint64_t>(a) << 32) | static_cast<uint32_t>(b), t.w[k]});
                    entries.push_back({(static_cast<uint64_t>(b) << 32) | static_cast<uint32_t>(a), t.w[k]});
                }
            }
        }
        std::sort(entries.begin(), entries.end(), [](const auto& a, const auto& b) { return a.first < b.first; });
        s->rowStart.assign(rows + 1, 0);
        for (size_t i = 0; i < entries.size();) {
            double sum = 0;
            const uint64_t key = entries[i].first;
            for (; i < entries.size() && entries[i].first == key; ++i) sum += entries[i].second;
            s->column.push_back(static_cast<uint32_t>(key));
            s->value.push_back(-sum);
            s->rowStart[(key >> 32) + 1] = s->column.size();
        }
        for (size_t i = 1; i <= rows; ++i) s->rowStart[i] = std::max(s->rowStart[i], s->rowStart[i - 1]);

        std::vector<int32_t> partOf(rows, -1);
        s->part.resize(rows);
        for (uint32_t i = 0; i < rows; ++i) {
            const uint32_t root = sets.find(i);
            if (partOf[root] < 0) { partOf[root] = static_cast<int32_t>(s->parts.size()); s->parts.emplace_back(); }
            s->part[i] = static_cast<uint32_t>(partOf[root]);
        }
        std::vector<double> uv(s->parts.size(), 0.0), rest(s->parts.size(), 0.0);
        std::vector<std::pair<uint32_t, uint32_t>> anchors;
        s->triPart.reserve(s->triangles.size());
        for (uint32_t ti : s->triangles) {
            const auto& t = layout->triangles[ti];
            uint32_t part = 0;
            for (uint32_t p : t.p) if (s->row[p] >= 0) part = s->part[s->row[p]];
            for (uint32_t p : t.p) if (s->row[p] < 0) anchors.push_back({part, p});
            s->triPart.push_back(part);
            uv[part] += 0.5 * std::abs(twice(s->now[t.p[0]], s->now[t.p[1]], s->now[t.p[2]]));
            rest[part] += t.area;
        }
        std::sort(anchors.begin(), anchors.end());
        anchors.erase(std::unique(anchors.begin(), anchors.end()), anchors.end());
        for (const auto& a : anchors) {
            s->anchorParts.push_back(a.first);
            s->anchorPoints.push_back(a.second);
            ++s->parts[a.first].anchors;
        }
        std::vector<size_t> sizes(s->parts.size(), 0);
        for (size_t i = 0; i < rows; ++i) { auto& part = s->parts[s->part[i]]; part.center = part.center + s->now[s->free[i]]; ++sizes[s->part[i]]; }
        std::vector<uint8_t> collapsed(s->parts.size(), 0);
        size_t collapsedParts = 0;
        for (size_t i = 0; i < s->parts.size(); ++i) {
            auto& part = s->parts[i];
            part.center = part.center / static_cast<double>(sizes[i]);
            part.scale = std::sqrt(uv[i] / rest[i]);
            part.fit = fitScale && part.anchors >= 2;
            if (!(uv[i] > 1e-14) || !std::isfinite(part.scale)) { collapsed[i] = 1; ++collapsedParts; }
        }
        if (collapsedParts) {
            DiagBuilder db;
            if (collapsedParts == s->parts.size()) {
                db.add(PG_ERR_SINGULAR_SOLVE, PG_DOMAIN_CORNER, 0, "This part of the map is collapsed to a line or a point. Unfold it first.");
                db.flush(outDiagnostics);
                return PG_ERR_SINGULAR_SOLVE;
            }
            // Hold those still, so that one bad piece does not keep the rest from moving.
            std::vector<uint8_t> hold(movable, movable + n);
            for (size_t i = 0; i < rows; ++i) if (collapsed[s->part[i]]) hold[s->free[i]] = 0;
            std::vector<uint32_t> faces;
            for (size_t i = 0; i < s->triangles.size(); ++i) if (collapsed[s->triPart[i]]) faces.push_back(layout->triangles[s->triangles[i]].face);
            const uint32_t first = *std::min_element(faces.begin(), faces.end());
            std::vector<uint32_t> pieces;
            for (uint32_t f : faces) pieces.push_back(layout->facePieces[f]);
            std::sort(pieces.begin(), pieces.end());
            const size_t count = static_cast<size_t>(std::unique(pieces.begin(), pieces.end()) - pieces.begin());
            const PGStatus status = pg_uv_solver_create(layout, points, hold.data(), fitScale, outSolver, outDiagnostics);
            if (status != PG_OK) return status;
            if (outDiagnostics && outDiagnostics->items) pg_diagnostic_list_free(outDiagnostics);
            db.add(PG_ERR_SINGULAR_SOLVE, PG_DOMAIN_FACE, first, count == 1
                ? "Left a collapsed piece as it is, at face " + std::to_string(first + 1) + " of the mesh. Unfold it first."
                : "Left " + std::to_string(count) + " collapsed pieces as they are, the first at face " + std::to_string(first + 1) + " of the mesh. Unfold them first.");
            db.flush(outDiagnostics);
            return PG_OK;
        }
        s->invDiagonal.resize(rows);
        for (size_t i = 0; i < rows; ++i) s->invDiagonal[i] = 1.0 / s->diagonal[i];
        for (auto* v : {&s->rhs, &s->r, &s->z, &s->p, &s->q}) v->resize(rows);
        *outSolver = s.release();
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}

void pg_uv_solver_free(PGUVSolverRef solver) { delete solver; }

PGStatus pg_uv_solver_move(PGUVSolverRef s, const uint32_t* points, const PGVec2f* positions, size_t count) {
    if (!s || (count && (!points || !positions))) return PG_ERR_INVALID_ARGUMENT;
    for (size_t i = 0; i < count; ++i) {
        if (points[i] >= s->now.size() || s->row[points[i]] >= 0) return PG_ERR_INVALID_ARGUMENT;
        if (!isFinite(positions[i])) return PG_ERR_NONFINITE;
    }
    try {
        // Fit one move, turn and scale to the anchors of each part, so a whole piece follows without waiting for the solver.
        struct Fit { Vec2d from, to; double n{0}, cosine{0}, sine{0}, size{0}; };
        std::vector<Fit> fits(s->parts.size());
        std::vector<Vec2d> old;
        old.reserve(s->anchorPoints.size());
        for (uint32_t p : s->anchorPoints) old.push_back(s->now[p]);
        for (size_t i = 0; i < count; ++i) s->now[points[i]] = {positions[i].x, positions[i].y};
        for (size_t i = 0; i < old.size(); ++i) {
            auto& f = fits[s->anchorParts[i]];
            f.from = f.from + old[i]; f.to = f.to + s->now[s->anchorPoints[i]]; f.n += 1;
        }
        for (auto& f : fits) if (f.n > 0) { f.from = f.from / f.n; f.to = f.to / f.n; }
        for (size_t i = 0; i < old.size(); ++i) {
            auto& f = fits[s->anchorParts[i]];
            const Vec2d a = old[i] - f.from, b = s->now[s->anchorPoints[i]] - f.to;
            f.cosine += a.dot(b); f.sine += a.cross(b); f.size += a.lengthSq();
        }
        for (size_t i = 0; i < fits.size(); ++i) {
            auto& f = fits[i];
            if (f.size > 1e-18 && s->parts[i].fit) {
                f.cosine /= f.size; f.sine /= f.size;
                const double factor = std::hypot(f.cosine, f.sine);
                if (factor > 1e-3) { s->parts[i].scale *= factor; continue; }
            }
            f.cosine = 1; f.sine = 0;
        }
        for (size_t i = 0; i < s->free.size(); ++i) {
            const auto& f = fits[s->part[i]];
            if (f.n == 0) continue;
            const Vec2d d = s->now[s->free[i]] - f.from;
            s->now[s->free[i]] = f.to + Vec2d(d.x * f.cosine - d.y * f.sine, d.x * f.sine + d.y * f.cosine);
        }
        return PG_OK;
    } catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}

PGStatus pg_uv_solver_step(PGUVSolverRef s, uint32_t rounds, uint32_t innerRounds, PGUVContinue keepGoing, void* context, double* outMovement) {
    if (!s) return PG_ERR_INVALID_ARGUMENT;
    const auto& layout = *s->layout;
    const size_t rows = s->free.size();
    double moved = 0;
    auto multiply = [&](const std::vector<Vec2d>& in, std::vector<Vec2d>& out) {
        const Vec2d* inPtr = in.data();
        Vec2d* outPtr = out.data();
        const double* diagPtr = s->diagonal.data();
        const size_t* rowPtr = s->rowStart.data();
        const uint32_t* colPtr = s->column.data();
        const double* valPtr = s->value.data();
        auto range = [&](uint32_t begin, uint32_t end) {
            for (uint32_t i = begin; i < end; ++i) {
                double sx = inPtr[i].x * diagPtr[i];
                double sy = inPtr[i].y * diagPtr[i];
                const size_t kEnd = rowPtr[i + 1];
                for (size_t k = rowPtr[i]; k < kEnd; ++k) {
                    const double v = valPtr[k];
                    const Vec2d& iv = inPtr[colPtr[k]];
                    sx += v * iv.x;
                    sy += v * iv.y;
                }
                outPtr[i] = {sx, sy};
            }
        };
        if (rows >= 131072) runGeometryRanges(static_cast<uint32_t>(rows), 4096, range);
        else range(0, static_cast<uint32_t>(rows));
    };
    try {
        std::vector<double> along(s->parts.size()), size(s->parts.size());
        std::vector<Vec2d> turns(s->triangles.size());
        const double* invDiag = s->invDiagonal.data();
        const bool singlePart = s->parts.size() == 1;
        for (uint32_t round = 0; round < rounds; ++round) {
            if (keepGoing && !keepGoing(context)) return PG_ERR_CANCELLED;
            // Best turn for every triangle.
            std::fill(along.begin(), along.end(), 0.0);
            std::fill(size.begin(), size.end(), 0.0);
            if (singlePart && s->triangles.size() >= 262144) {
                const uint32_t nt = static_cast<uint32_t>(s->triangles.size());
                const uint32_t chunks = std::min<uint32_t>(16, (nt + 4095) / 4096);
                std::vector<double> chunkAlong(chunks, 0.0), chunkSize(chunks, 0.0);
                runGeometryRanges(chunks, 1, [&](uint32_t cb, uint32_t ce) {
                    for (uint32_t ci = cb; ci < ce; ++ci) {
                        const uint32_t b = static_cast<uint32_t>((uint64_t(ci) * nt) / chunks);
                        const uint32_t e = static_cast<uint32_t>((uint64_t(ci + 1) * nt) / chunks);
                        double la = 0, ls = 0;
                        for (uint32_t i = b; i < e; ++i) {
                            const auto& t = layout.triangles[s->triangles[i]];
                            double c = 0, sn = 0, m = 0;
                            for (int k = 0; k < 3; ++k) {
                                const int k1 = k == 2 ? 0 : k + 1;
                                const Vec2d x = t.rest[k1] - t.rest[k], u = s->now[t.p[k1]] - s->now[t.p[k]];
                                c += t.w[k] * (x.x * u.x + x.y * u.y);
                                sn += t.w[k] * (x.x * u.y - x.y * u.x);
                                m += t.w[k] * (x.x * x.x + x.y * x.y);
                            }
                            const double h = std::sqrt(c * c + sn * sn);
                            turns[i] = h > 1e-30 ? Vec2d(c / h, sn / h) : Vec2d(1, 0);
                            la += h; ls += m;
                        }
                        chunkAlong[ci] = la; chunkSize[ci] = ls;
                    }
                });
                for (uint32_t ci = 0; ci < chunks; ++ci) { along[0] += chunkAlong[ci]; size[0] += chunkSize[ci]; }
            } else {
                for (size_t i = 0; i < s->triangles.size(); ++i) {
                    const auto& t = layout.triangles[s->triangles[i]];
                    double c = 0, sn = 0, m = 0;
                    for (int k = 0; k < 3; ++k) {
                        const int k1 = k == 2 ? 0 : k + 1;
                        const Vec2d x = t.rest[k1] - t.rest[k], u = s->now[t.p[k1]] - s->now[t.p[k]];
                        c += t.w[k] * (x.x * u.x + x.y * u.y);
                        sn += t.w[k] * (x.x * u.y - x.y * u.x);
                        m += t.w[k] * (x.x * x.x + x.y * x.y);
                    }
                    const double h = std::sqrt(c * c + sn * sn);
                    turns[i] = h > 1e-30 ? Vec2d(c / h, sn / h) : Vec2d(1, 0);
                    along[s->triPart[i]] += h;
                    size[s->triPart[i]] += m;
                }
            }
            for (size_t i = 0; i < s->parts.size(); ++i) {
                if (s->parts[i].fit && size[i] > 0 && along[i] > 0) s->parts[i].scale = along[i] / size[i];
            }
            std::fill(s->rhs.begin(), s->rhs.end(), Vec2d());
            for (size_t i = 0; i < s->triangles.size(); ++i) {
                const auto& t = layout.triangles[s->triangles[i]];
                const double scale = s->parts[s->triPart[i]].scale;
                for (int k = 0; k < 3; ++k) {
                    const uint32_t pa = t.p[k], pb = t.p[(k + 1) % 3];
                    const int32_t a = s->row[pa], b = s->row[pb];
                    const Vec2d x = t.rest[(k + 1) % 3] - t.rest[k];
                    const Vec2d d = Vec2d(x.x * turns[i].x - x.y * turns[i].y, x.x * turns[i].y + x.y * turns[i].x) * (scale * t.w[k]);
                    if (a >= 0) { s->rhs[a] = s->rhs[a] - d; if (b < 0) s->rhs[a] = s->rhs[a] + s->now[pb] * t.w[k]; }
                    if (b >= 0) { s->rhs[b] = s->rhs[b] + d; if (a < 0) s->rhs[b] = s->rhs[b] + s->now[pa] * t.w[k]; }
                }
            }
            // Conjugate gradients from the present places. Both axes share the matrix but keep their own step.
            std::vector<Vec2d>& x = s->z; // Reused below, so gather first.
            for (size_t i = 0; i < rows; ++i) x[i] = s->now[s->free[i]];
            multiply(x, s->q);
            Vec2d rz, first;
            for (size_t i = 0; i < rows; ++i) {
                const double rx = s->rhs[i].x - s->q[i].x, ry = s->rhs[i].y - s->q[i].y;
                s->r[i] = {rx, ry};
                const double id = invDiag[i];
                const double px = rx * id, py = ry * id;
                s->p[i] = {px, py};
                rz.x += rx * px; rz.y += ry * py;
            }
            first = rz;
            for (uint32_t inner = 0; inner < innerRounds; ++inner) {
                multiply(s->p, s->q);
                Vec2d pq;
                for (size_t i = 0; i < rows; ++i) { pq.x += s->p[i].x * s->q[i].x; pq.y += s->p[i].y * s->q[i].y; }
                const Vec2d alpha(pq.x > 1e-300 ? rz.x / pq.x : 0, pq.y > 1e-300 ? rz.y / pq.y : 0);
                Vec2d next;
                for (size_t i = 0; i < rows; ++i) {
                    x[i].x += alpha.x * s->p[i].x; x[i].y += alpha.y * s->p[i].y;
                    const double rx = s->r[i].x - alpha.x * s->q[i].x;
                    const double ry = s->r[i].y - alpha.y * s->q[i].y;
                    s->r[i] = {rx, ry};
                    const double id = invDiag[i];
                    next.x += rx * rx * id; next.y += ry * ry * id;
                }
                if (next.x <= 1e-12 * first.x && next.y <= 1e-12 * first.y) break;
                const Vec2d beta(rz.x > 1e-300 ? next.x / rz.x : 0, rz.y > 1e-300 ? next.y / rz.y : 0);
                for (size_t i = 0; i < rows; ++i) {
                    const double id = invDiag[i];
                    s->p[i] = {s->r[i].x * id + beta.x * s->p[i].x, s->r[i].y * id + beta.y * s->p[i].y};
                }
                rz = next;
            }
            // A part without anchors may drift, so it keeps its middle.
            std::vector<Vec2d> drift(s->parts.size());
            std::vector<size_t> counts(s->parts.size(), 0);
            for (size_t i = 0; i < rows; ++i) { drift[s->part[i]] = drift[s->part[i]] + x[i]; ++counts[s->part[i]]; }
            for (size_t i = 0; i < drift.size(); ++i) drift[i] = s->parts[i].anchors ? Vec2d() : s->parts[i].center - drift[i] / static_cast<double>(counts[i]);
            moved = 0;
            for (size_t i = 0; i < rows; ++i) {
                const Vec2d place = x[i] + drift[s->part[i]];
                if (!std::isfinite(place.x) || !std::isfinite(place.y)) return PG_ERR_SINGULAR_SOLVE;
                moved = std::max(moved, (place - s->now[s->free[i]]).lengthSq());
                s->now[s->free[i]] = place;
            }
            moved = std::sqrt(moved);
            if (moved < 1e-7) break;
        }
        if (outMovement) *outMovement = moved;
        return PG_OK;
    } catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}

void pg_uv_solver_read(PGUVSolverRef s, bool guard, PGVec2f* points) {
    const size_t n = s->now.size();
    for (size_t i = 0; i < n; ++i) points[i] = {static_cast<float>(s->now[i].x), static_cast<float>(s->now[i].y)};
    if (!guard) return;
    const auto& layout = *s->layout;
    auto facing = [&](const UVTriangle& t, const PGVec2f* from) {
        auto at = [&](int k) { return Vec2d(from[t.p[k]].x, from[t.p[k]].y); };
        return twice(at(0), at(1), at(2)) * t.rest[2].y;
    };
    // Go back towards the start, only where it is needed. Everything at its start has no new folds, so this ends.
    std::vector<uint8_t> halvings;
    try { halvings.assign(n, 0); } catch (...) { std::copy(s->start.begin(), s->start.end(), points); return; }
    for (bool folded = true; folded;) {
        folded = false;
        for (uint32_t ti : s->triangles) {
            const auto& t = layout.triangles[ti];
            if (facing(t, points) > 0 || facing(t, s->start.data()) <= 0) continue;
            for (uint32_t p : t.p) {
                if (s->row[p] < 0 || halvings[p] > 8) continue;
                folded = true;
                if (++halvings[p] > 8) { points[p] = s->start[p]; continue; }
                points[p] = {0.5f * (points[p].x + s->start[p].x), 0.5f * (points[p].y + s->start[p].y)};
            }
        }
    }
}

PGStatus pg_uv_layout_relax_brush(PGUVLayoutRef layout, PGVec2f* points, const uint8_t* fixedPoints, PGVec2f center, float radius, float strength) {
    if (!layout || !points || !isFinite(center) || !(radius > 0) || !std::isfinite(radius) || !(strength >= 0)) return PG_ERR_INVALID_ARGUMENT;
    try {
        needTriangles(*layout);
        const size_t n = layout->points.size();
        const float invR2 = 1.0f / (radius * radius);
        const float clampedStr = std::min(1.f, strength);
        std::vector<std::pair<uint32_t, float>> touched;
        for (uint32_t i = 0; i < n; ++i) {
            if (fixedPoints && fixedPoints[i]) continue;
            const float dx = points[i].x - center.x, dy = points[i].y - center.y;
            const float d = (dx * dx + dy * dy) * invR2;
            if (d >= 1.0f) continue;
            if (layout->pointTriangles[i].empty()) continue;
            const float oneMinusD = 1.0f - d;
            touched.push_back({i, clampedStr * oneMinusD * oneMinusD});
        }
        if (touched.empty()) return PG_OK;

        // Compact local solver over only touched points + adjacent triangles (avoids O(N) full-mesh arrays per dab).
        const size_t rows = touched.size();
        std::unordered_map<uint32_t, int32_t> localRow;
        localRow.reserve(rows * 2);
        for (size_t r = 0; r < rows; ++r) {
            const uint32_t p = touched[r].first;
            if (!isFinite(points[p])) return PG_ERR_NONFINITE;
            localRow.emplace(p, static_cast<int32_t>(r));
        }

        std::vector<uint32_t> tris;
        tris.reserve(rows * 6);
        for (const auto& [p, _] : touched) {
            for (uint32_t ti : layout->pointTriangles[p]) tris.push_back(ti);
        }
        std::sort(tris.begin(), tris.end());
        tris.erase(std::unique(tris.begin(), tris.end()), tris.end());

        // Validate anchor points in touched triangles and build sparse local system
        DisjointSet sets(rows);
        std::vector<double> diag(rows, 0.0);
        std::vector<std::pair<uint64_t, double>> entries;
        entries.reserve(tris.size() * 6);
        std::vector<std::array<int32_t, 3>> triRows(tris.size());
        for (size_t idx = 0; idx < tris.size(); ++idx) {
            const auto& t = layout->triangles[tris[idx]];
            for (int k = 0; k < 3; ++k) {
                const uint32_t gp = t.p[k];
                if (!isFinite(points[gp])) return PG_ERR_NONFINITE;
                auto it = localRow.find(gp);
                triRows[idx][k] = (it == localRow.end()) ? -1 : it->second;
            }
            for (int k = 0; k < 3; ++k) {
                const int32_t a = triRows[idx][k], b = triRows[idx][(k + 1) % 3];
                if (a >= 0) diag[a] += t.w[k];
                if (b >= 0) diag[b] += t.w[k];
                if (a >= 0 && b >= 0) {
                    sets.join(a, b);
                    entries.push_back({(static_cast<uint64_t>(a) << 32) | static_cast<uint32_t>(b), t.w[k]});
                    entries.push_back({(static_cast<uint64_t>(b) << 32) | static_cast<uint32_t>(a), t.w[k]});
                }
            }
        }

        // Partition into connected components and compute per-part scale / anchors
        std::vector<int32_t> partOf(rows, -1);
        std::vector<uint32_t> rowPart(rows);
        size_t numParts = 0;
        for (uint32_t r = 0; r < rows; ++r) {
            const uint32_t root = sets.find(r);
            if (partOf[root] < 0) partOf[root] = static_cast<int32_t>(numParts++);
            rowPart[r] = static_cast<uint32_t>(partOf[root]);
        }
        std::vector<double> uvArea(numParts, 0.0), restArea(numParts, 0.0), partScale(numParts, 1.0);
        std::vector<size_t> partAnchors(numParts, 0), partCounts(numParts, 0);
        std::vector<Vec2d> partCenter(numParts);
        std::vector<uint32_t> triPart(tris.size(), 0);
        for (size_t idx = 0; idx < tris.size(); ++idx) {
            const auto& t = layout->triangles[tris[idx]];
            uint32_t prt = 0;
            for (int k = 0; k < 3; ++k) if (triRows[idx][k] >= 0) prt = rowPart[triRows[idx][k]];
            for (int k = 0; k < 3; ++k) if (triRows[idx][k] < 0) ++partAnchors[prt];
            triPart[idx] = prt;
            const Vec2d p0(points[t.p[0]].x, points[t.p[0]].y);
            const Vec2d p1(points[t.p[1]].x, points[t.p[1]].y);
            const Vec2d p2(points[t.p[2]].x, points[t.p[2]].y);
            uvArea[prt] += 0.5 * std::abs(twice(p0, p1, p2));
            restArea[prt] += t.area;
        }
        for (size_t r = 0; r < rows; ++r) {
            const uint32_t gp = touched[r].first;
            partCenter[rowPart[r]] = partCenter[rowPart[r]] + Vec2d(points[gp].x, points[gp].y);
            ++partCounts[rowPart[r]];
        }
        std::vector<uint8_t> collapsed(numParts, 0);
        size_t collapsedCount = 0;
        for (size_t prt = 0; prt < numParts; ++prt) {
            partCenter[prt] = partCenter[prt] / static_cast<double>(partCounts[prt]);
            partScale[prt] = std::sqrt(uvArea[prt] / restArea[prt]);
            if (!(uvArea[prt] > 1e-14) || !std::isfinite(partScale[prt])) { collapsed[prt] = 1; ++collapsedCount; }
        }
        if (collapsedCount == numParts) return PG_OK;
        // Fallback to full solver if only a subset of parts are collapsed (rare edge case)
        if (collapsedCount > 0) {
            std::vector<uint8_t> movable(n, 0);
            for (const auto& [p, _] : touched) movable[p] = 1;
            PGUVSolverRef solver = nullptr;
            const PGStatus made = pg_uv_solver_create(layout, points, movable.data(), false, &solver, nullptr);
            if (made == PG_ERR_INVALID_ARGUMENT || made == PG_ERR_SINGULAR_SOLVE) return PG_OK;
            if (made != PG_OK) return made;
            std::unique_ptr<PGUVSolverOpaque> owner(solver);
            const PGStatus status = pg_uv_solver_step(solver, 3, 16, nullptr, nullptr, nullptr);
            if (status != PG_OK) return status;
            for (const auto& [p, amount] : touched) {
                if (solver->row[p] < 0) continue;
                solver->now[p] = Vec2d(points[p].x, points[p].y) * (1.0 - amount) + solver->now[p] * amount;
            }
            std::vector<PGVec2f> result(n);
            pg_uv_solver_read(solver, true, result.data());
            for (const auto& [p, amount] : touched) points[p] = result[p];
            return PG_OK;
        }

        std::sort(entries.begin(), entries.end(), [](const auto& a, const auto& b) { return a.first < b.first; });
        std::vector<size_t> rowStart(rows + 1, 0);
        std::vector<uint32_t> column;
        std::vector<double> value;
        column.reserve(entries.size());
        value.reserve(entries.size());
        for (size_t i = 0; i < entries.size();) {
            double sum = 0;
            const uint64_t key = entries[i].first;
            for (; i < entries.size() && entries[i].first == key; ++i) sum += entries[i].second;
            column.push_back(static_cast<uint32_t>(key));
            value.push_back(-sum);
            rowStart[(key >> 32) + 1] = column.size();
        }
        for (size_t i = 1; i <= rows; ++i) rowStart[i] = std::max(rowStart[i], rowStart[i - 1]);
        std::vector<double> invDiag(rows);
        for (size_t i = 0; i < rows; ++i) invDiag[i] = 1.0 / diag[i];

        std::vector<Vec2d> now(rows), rhs(rows), rVec(rows), pVec(rows), qVec(rows), xVec(rows);
        for (size_t i = 0; i < rows; ++i) now[i] = {points[touched[i].first].x, points[touched[i].first].y};

        auto posOf = [&](size_t triIdx, int k) -> Vec2d {
            const int32_t r = triRows[triIdx][k];
            if (r >= 0) return now[r];
            const uint32_t gp = layout->triangles[tris[triIdx]].p[k];
            return {points[gp].x, points[gp].y};
        };
        auto multiply = [&](const std::vector<Vec2d>& in, std::vector<Vec2d>& out) {
            for (size_t i = 0; i < rows; ++i) {
                double sx = in[i].x * diag[i], sy = in[i].y * diag[i];
                for (size_t k = rowStart[i]; k < rowStart[i + 1]; ++k) {
                    sx += value[k] * in[column[k]].x;
                    sy += value[k] * in[column[k]].y;
                }
                out[i] = {sx, sy};
            }
        };

        std::vector<Vec2d> turns(tris.size());
        for (uint32_t round = 0; round < 3; ++round) {
            for (size_t idx = 0; idx < tris.size(); ++idx) {
                const auto& t = layout->triangles[tris[idx]];
                const Vec2d u0 = posOf(idx, 0), u1 = posOf(idx, 1), u2 = posOf(idx, 2);
                const Vec2d up[3] = {u0, u1, u2};
                double c = 0, sn = 0;
                for (int k = 0; k < 3; ++k) {
                    const int k1 = k == 2 ? 0 : k + 1;
                    const Vec2d x = t.rest[k1] - t.rest[k], u = up[k1] - up[k];
                    c += t.w[k] * (x.x * u.x + x.y * u.y);
                    sn += t.w[k] * (x.x * u.y - x.y * u.x);
                }
                const double h = std::sqrt(c * c + sn * sn);
                turns[idx] = h > 1e-30 ? Vec2d(c / h, sn / h) : Vec2d(1, 0);
            }
            std::fill(rhs.begin(), rhs.end(), Vec2d());
            for (size_t idx = 0; idx < tris.size(); ++idx) {
                const auto& t = layout->triangles[tris[idx]];
                const double scale = partScale[triPart[idx]];
                for (int k = 0; k < 3; ++k) {
                    const int k1 = k == 2 ? 0 : k + 1;
                    const int32_t a = triRows[idx][k], b = triRows[idx][k1];
                    const Vec2d x = t.rest[k1] - t.rest[k];
                    const Vec2d d = Vec2d(x.x * turns[idx].x - x.y * turns[idx].y, x.x * turns[idx].y + x.y * turns[idx].x) * (scale * t.w[k]);
                    if (a >= 0) {
                        rhs[a] = rhs[a] - d;
                        if (b < 0) {
                            const auto& pb = points[t.p[k1]];
                            rhs[a] = rhs[a] + Vec2d(pb.x, pb.y) * t.w[k];
                        }
                    }
                    if (b >= 0) {
                        rhs[b] = rhs[b] + d;
                        if (a < 0) {
                            const auto& pa = points[t.p[k]];
                            rhs[b] = rhs[b] + Vec2d(pa.x, pa.y) * t.w[k];
                        }
                    }
                }
            }
            xVec = now;
            multiply(xVec, qVec);
            Vec2d rz, first;
            for (size_t i = 0; i < rows; ++i) {
                const double rx = rhs[i].x - qVec[i].x, ry = rhs[i].y - qVec[i].y;
                rVec[i] = {rx, ry};
                const double id = invDiag[i];
                pVec[i] = {rx * id, ry * id};
                rz.x += rx * pVec[i].x; rz.y += ry * pVec[i].y;
            }
            first = rz;
            for (uint32_t inner = 0; inner < 16; ++inner) {
                multiply(pVec, qVec);
                Vec2d pq;
                for (size_t i = 0; i < rows; ++i) { pq.x += pVec[i].x * qVec[i].x; pq.y += pVec[i].y * qVec[i].y; }
                const Vec2d alpha(pq.x > 1e-300 ? rz.x / pq.x : 0, pq.y > 1e-300 ? rz.y / pq.y : 0);
                Vec2d next;
                for (size_t i = 0; i < rows; ++i) {
                    xVec[i].x += alpha.x * pVec[i].x; xVec[i].y += alpha.y * pVec[i].y;
                    const double rx = rVec[i].x - alpha.x * qVec[i].x;
                    const double ry = rVec[i].y - alpha.y * qVec[i].y;
                    rVec[i] = {rx, ry};
                    const double id = invDiag[i];
                    next.x += rx * rx * id; next.y += ry * ry * id;
                }
                if (next.x <= 1e-12 * first.x && next.y <= 1e-12 * first.y) break;
                const Vec2d beta(rz.x > 1e-300 ? next.x / rz.x : 0, rz.y > 1e-300 ? next.y / rz.y : 0);
                for (size_t i = 0; i < rows; ++i) {
                    const double id = invDiag[i];
                    pVec[i] = {rVec[i].x * id + beta.x * pVec[i].x, rVec[i].y * id + beta.y * pVec[i].y};
                }
                rz = next;
            }
            std::vector<Vec2d> drift(numParts);
            for (size_t i = 0; i < rows; ++i) drift[rowPart[i]] = drift[rowPart[i]] + xVec[i];
            for (size_t prt = 0; prt < numParts; ++prt) {
                drift[prt] = partAnchors[prt] ? Vec2d() : partCenter[prt] - drift[prt] / static_cast<double>(partCounts[prt]);
            }
            double moved = 0;
            for (size_t i = 0; i < rows; ++i) {
                const Vec2d place = xVec[i] + drift[rowPart[i]];
                if (!std::isfinite(place.x) || !std::isfinite(place.y)) return PG_ERR_SINGULAR_SOLVE;
                moved = std::max(moved, (place - now[i]).lengthSq());
                now[i] = place;
            }
            if (std::sqrt(moved) < 1e-7) break;
        }

        // Blend by brush falloff and run local fold-guard only over touched triangles.
        std::vector<PGVec2f> startLocal(rows), outLocal(rows);
        for (size_t i = 0; i < rows; ++i) {
            const uint32_t gp = touched[i].first;
            const float amount = touched[i].second;
            startLocal[i] = points[gp];
            const Vec2d blended = Vec2d(points[gp].x, points[gp].y) * (1.0 - amount) + now[i] * amount;
            outLocal[i] = {static_cast<float>(blended.x), static_cast<float>(blended.y)};
        }
        auto facingLocal = [&](size_t idx, bool useStart) {
            const auto& t = layout->triangles[tris[idx]];
            auto getP = [&](int k) -> Vec2d {
                const int32_t r = triRows[idx][k];
                const PGVec2f v = (r >= 0) ? (useStart ? startLocal[r] : outLocal[r]) : points[t.p[k]];
                return {v.x, v.y};
            };
            return twice(getP(0), getP(1), getP(2)) * t.rest[2].y;
        };
        std::vector<uint8_t> halvings(rows, 0);
        for (bool folded = true; folded;) {
            folded = false;
            for (size_t idx = 0; idx < tris.size(); ++idx) {
                if (facingLocal(idx, false) > 0 || facingLocal(idx, true) <= 0) continue;
                for (int k = 0; k < 3; ++k) {
                    const int32_t r = triRows[idx][k];
                    if (r < 0 || halvings[r] > 8) continue;
                    folded = true;
                    if (++halvings[r] > 8) { outLocal[r] = startLocal[r]; continue; }
                    outLocal[r] = {0.5f * (outLocal[r].x + startLocal[r].x), 0.5f * (outLocal[r].y + startLocal[r].y)};
                }
            }
        }
        for (size_t i = 0; i < rows; ++i) points[touched[i].first] = outLocal[i];
        return PG_OK;
    } catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}

// ============================================================================
// Matching pieces
// ============================================================================

PGStatus pg_uv_stack_pieces(PGMeshRef mesh, uint64_t targetFace, const uint64_t* faceIDs, size_t faceCount, double tolerance,
                            PGUVContinue keepGoing, void* context, PGMeshRef* outMesh, size_t outCounts[3], PGDiagnosticList* outDiagnostics) {
    if (!mesh || !outMesh || !outCounts || !faceIDs || mesh->readOnlyPreview) return PG_ERR_INVALID_ARGUMENT;
    outCounts[0] = outCounts[1] = outCounts[2] = 0;
    try {
        const auto target = mesh->faceIndex.find(targetFace);
        if (target == mesh->faceIndex.end()) return PG_ERR_INVALID_ARGUMENT;
        PGUVLayoutRef made = nullptr;
        if (const auto status = pg_uv_layout_create(mesh, &made, outDiagnostics); status != PG_OK) return status;
        std::unique_ptr<PGUVLayoutOpaque> layout(made);
        const auto islands = computeUVIslands(*mesh, true);
        const uint32_t home = layout->facePieces[target->second];
        std::vector<uint32_t> wanted;
        for (size_t i = 0; i < faceCount; ++i) {
            const auto it = mesh->faceIndex.find(faceIDs[i]);
            if (it != mesh->faceIndex.end() && layout->facePieces[it->second] != home) wanted.push_back(layout->facePieces[it->second]);
        }
        std::sort(wanted.begin(), wanted.end());
        wanted.erase(std::unique(wanted.begin(), wanted.end()), wanted.end());

        std::unique_ptr<PGMeshOpaque> copy(pg_mesh_clone(mesh));
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        const auto& a = islands[home];
        auto edgeLength = [&](uint32_t c) {
            return dist(mesh->vertices[mesh->cornerVert[c]].position, mesh->vertices[mesh->cornerVert[mesh->cornerNext[c]]].position);
        };
        auto size = [&](const IslandData& piece) {
            double sum = 0;
            for (uint32_t c : piece.cornerIndices) sum += edgeLength(c) * edgeLength(c);
            return std::sqrt(sum);
        };
        const double sizeA = size(a);
        std::vector<uint32_t> match(mesh->corners.size(), kInvalidIdx), stamp(mesh->faces.size(), 0);
        std::vector<uint32_t> touched, best;
        uint32_t serial = 0;
        uint64_t work = 0;
        std::vector<std::pair<uint32_t, uint32_t>> queue; // Face of a, corner of b that matches its first corner
        for (uint32_t piece : wanted) {
            const auto& b = islands[piece];
            if (b.pinned) { ++outCounts[2]; continue; }
            if (b.faceIndices.size() != a.faceIndices.size() || b.cornerIndices.size() != a.cornerIndices.size()) { ++outCounts[1]; continue; }
            const double sizeB = size(b);
            const double limit = tolerance * tolerance;
            double bestError = sizeA > 0 && sizeB > 0 ? limit : -1;
            best.clear();
            // Walk both pieces side by side from every possible start, unmirrored first. A mirrored match has to be clearly better.
            for (int mirrored = 0; mirrored < 2 && bestError >= 0; ++mirrored) {
                if (mirrored && !best.empty() && bestError < 1e-6) break;
                const uint32_t seed = a.faceIndices[0];
                const uint32_t seedCorner = mesh->faces[seed].cornerStart, sides = mesh->faces[seed].cornerCount;
                for (uint32_t start : b.cornerIndices) {
                    if (mesh->faces[mesh->cornerFace[start]].cornerCount != sides) continue;
                    if ((++work & 255) == 0 && keepGoing && !keepGoing(context)) return PG_ERR_CANCELLED;
                    ++serial;
                    touched.clear();
                    queue.assign(1, {seedCorner, start});
                    stamp[seed] = serial;
                    double error = 0;
                    bool same = true;
                    for (size_t head = 0; head < queue.size() && same; ++head) {
                        uint32_t ca = queue[head].first, cb = queue[head].second;
                        const uint32_t n = mesh->faces[mesh->cornerFace[ca]].cornerCount;
                        if (mesh->faces[mesh->cornerFace[cb]].cornerCount != n) { same = false; break; }
                        for (uint32_t k = 0; k < n && same; ++k) {
                            match[ca] = cb;
                            touched.push_back(ca);
                            // The edge that leaves ca. Seen in a mirror, it is the one that arrives at cb.
                            const uint32_t eb = mirrored ? mesh->cornerPrev[cb] : cb;
                            const double difference = edgeLength(ca) / sizeA - edgeLength(eb) / sizeB;
                            error += difference * difference;
                            if (layout->cornerJoined[ca] != layout->cornerJoined[eb] || error > bestError * (mirrored && !best.empty() ? 0.5 : 1.0)) { same = false; break; }
                            if (layout->cornerJoined[ca]) {
                                const uint32_t ta = mesh->cornerTwin[ca], tb = mesh->cornerTwin[eb];
                                // ta starts where the edge ends.
                                const uint32_t partner = mirrored ? mesh->cornerNext[tb] : tb;
                                const uint32_t fa = mesh->cornerFace[ta];
                                if (stamp[fa] == serial) {
                                    if (match[ta] != kInvalidIdx && match[ta] != partner) same = false;
                                } else {
                                    stamp[fa] = serial;
                                    queue.push_back({ta, partner});
                                }
                            }
                            ca = mesh->cornerNext[ca];
                            cb = mirrored ? mesh->cornerPrev[cb] : mesh->cornerNext[cb];
                        }
                    }
                    if (same && touched.size() == a.cornerIndices.size()) {
                        // Every corner of b has to be used exactly once.
                        std::vector<uint32_t> used;
                        used.reserve(touched.size());
                        for (uint32_t c : a.cornerIndices) used.push_back(match[c]);
                        auto check = used;
                        std::sort(check.begin(), check.end());
                        if (check == b.cornerIndices) { bestError = error; best = std::move(used); }
                    }
                    for (uint32_t c : touched) match[c] = kInvalidIdx;
                }
            }
            if (best.empty()) { ++outCounts[1]; continue; }
            for (size_t i = 0; i < best.size(); ++i) {
                auto& c = copy->corners[best[i]];
                c.uv = mesh->corners[a.cornerIndices[i]].uv;
                c.flags &= ~static_cast<uint32_t>(PG_CORNER_UNMAPPED_UV);
            }
            ++outCounts[0];
        }
        *outMesh = copy.release();
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}
