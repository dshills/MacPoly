#include "pg_mesh_internal.hpp"
#include <cmath>
#include <cstdint>
#include <limits>
#include <map>
#include <numeric>
#include <queue>
#include <set>
#include <unordered_map>
#include <unordered_set>
#include <vector>

using namespace pg;

namespace {

// ============================================================================
// SDF / BVH Closest-Point & Scanline Helpers (for Voxel Remesh)
// ============================================================================

struct RemeshTri {
    PGVec3d p[3];
    AABB3d bounds;
    PGVec3d centroid;
};

double pointToAABBMinDistSq(const PGVec3d& p, const AABB3d& b) {
    double dx = (p.x < b.min.x) ? (b.min.x - p.x) : ((p.x > b.max.x) ? (p.x - b.max.x) : 0.0);
    double dy = (p.y < b.min.y) ? (b.min.y - p.y) : ((p.y > b.max.y) ? (p.y - b.max.y) : 0.0);
    double dz = (p.z < b.min.z) ? (b.min.z - p.z) : ((p.z > b.max.z) ? (p.z - b.max.z) : 0.0);
    return dx * dx + dy * dy + dz * dz;
}

double pointToTriDistSq(const PGVec3d& p, const PGVec3d& a, const PGVec3d& b, const PGVec3d& c) {
    PGVec3d ab = sub(b, a);
    PGVec3d ac = sub(c, a);
    PGVec3d ap = sub(p, a);
    double d1 = dot(ab, ap);
    double d2 = dot(ac, ap);
    if (d1 <= 0.0 && d2 <= 0.0) return distSq(p, a);

    PGVec3d bp = sub(p, b);
    double d3 = dot(ab, bp);
    double d4 = dot(ac, bp);
    if (d3 >= 0.0 && d4 <= d3) return distSq(p, b);

    double vc = d1 * d4 - d3 * d2;
    if (vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0) {
        double v = d1 / (d1 - d3);
        return distSq(p, add(a, mul(ab, v)));
    }

    PGVec3d cp = sub(p, c);
    double d5 = dot(ab, cp);
    double d6 = dot(ac, cp);
    if (d6 >= 0.0 && d5 <= d6) return distSq(p, c);

    double vb = d5 * d2 - d1 * d6;
    if (vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0) {
        double w = d2 / (d2 - d6);
        return distSq(p, add(a, mul(ac, w)));
    }

    double va = d3 * d6 - d5 * d4;
    if (va <= 0.0 && (d4 - d3) >= 0.0 && (d5 - d6) >= 0.0) {
        double w = (d4 - d3) / ((d4 - d3) + (d5 - d6));
        return distSq(p, add(b, mul(sub(c, b), w)));
    }

    double denom = 1.0 / (va + vb + vc);
    double v = vb * denom;
    double w = vc * denom;
    PGVec3d cl = add(a, add(mul(ab, v), mul(ac, w)));
    return distSq(p, cl);
}

class SDFBVH {
public:
    struct Node {
        AABB3d bounds;
        uint32_t left{0};
        uint32_t right{0};
        uint32_t first{0};
        uint32_t count{0};
        bool isLeaf() const { return count > 0; }
    };

    void build(std::vector<RemeshTri>&& tris) {
        tris_ = std::move(tris);
        nodes_.clear();
        if (tris_.empty()) return;
        nodes_.reserve(tris_.size() * 2);
        buildNode(0, static_cast<uint32_t>(tris_.size()));
    }

    double closestDistSq(const PGVec3d& q) const {
        if (nodes_.empty()) return std::numeric_limits<double>::infinity();
        double bestD2 = std::numeric_limits<double>::infinity();
        closestNode(0, q, bestD2);
        return bestD2;
    }

    void raycastAllT(const PGVec3d& orig, const PGVec3d& dir, std::vector<double>& outTs) const {
        outTs.clear();
        if (nodes_.empty()) return;
        PGVec3d invDir{
            std::abs(dir.x) > 1e-18 ? 1.0 / dir.x : 1e30,
            std::abs(dir.y) > 1e-18 ? 1.0 / dir.y : 1e30,
            std::abs(dir.z) > 1e-18 ? 1.0 / dir.z : 1e30
        };
        constexpr double kInf = std::numeric_limits<double>::infinity();
        std::vector<uint32_t> stack;
        stack.reserve(64);
        stack.push_back(0);

        while (!stack.empty()) {
            uint32_t ni = stack.back();
            stack.pop_back();
            const auto& node = nodes_[ni];
            if (!node.bounds.intersectRay(orig, invDir, 0.0, kInf)) continue;
            if (node.isLeaf()) {
                for (uint32_t i = node.first; i < node.first + node.count; ++i) {
                    const auto& tr = tris_[i];
                    double t = 0, u = 0, v = 0;
                    if (rayTriangleIntersect(orig, dir, tr.p[0], tr.p[1], tr.p[2], t, u, v)) {
                        outTs.push_back(t);
                    }
                }
            } else {
                stack.push_back(node.left);
                stack.push_back(node.right);
            }
        }
    }

    double generalizedWindingNumber(const PGVec3d& q) const {
        double omega = 0.0;
        for (const auto& tr : tris_) {
            PGVec3d a = sub(tr.p[0], q);
            PGVec3d b = sub(tr.p[1], q);
            PGVec3d c = sub(tr.p[2], q);
            double la = length(a), lb = length(b), lc = length(c);
            if (la < 1e-14 || lb < 1e-14 || lc < 1e-14) continue;
            double num = dot(a, cross(b, c));
            double den = la * lb * lc + dot(a, b) * lc + dot(b, c) * la + dot(c, a) * lb;
            omega += 2.0 * std::atan2(num, den);
        }
        return omega / (4.0 * kPi);
    }

private:
    uint32_t buildNode(uint32_t start, uint32_t count) {
        uint32_t ni = static_cast<uint32_t>(nodes_.size());
        nodes_.push_back(Node{});
        AABB3d box, cbox;
        for (uint32_t i = start; i < start + count; ++i) {
            box.expand(tris_[i].bounds);
            cbox.expand(tris_[i].centroid);
        }
        nodes_[ni].bounds = box;
        if (count <= 4) {
            nodes_[ni].first = start;
            nodes_[ni].count = count;
            return ni;
        }
        PGVec3d ext = cbox.extent();
        int axis = 0;
        if (ext.y > ext.x && ext.y >= ext.z) axis = 1;
        else if (ext.z > ext.x && ext.z > ext.y) axis = 2;
        double split = getCoord(cbox.center(), axis);
        auto midIt = std::partition(tris_.begin() + start, tris_.begin() + start + count,
            [&](const RemeshTri& t) { return getCoord(t.centroid, axis) < split; });
        uint32_t mid = static_cast<uint32_t>(midIt - tris_.begin());
        if (mid == start || mid == start + count) {
            mid = start + count / 2;
            std::nth_element(tris_.begin() + start, tris_.begin() + mid, tris_.begin() + start + count,
                [&](const RemeshTri& a, const RemeshTri& b) {
                    return getCoord(a.centroid, axis) < getCoord(b.centroid, axis);
                });
        }
        uint32_t l = buildNode(start, mid - start);
        uint32_t r = buildNode(mid, start + count - mid);
        nodes_[ni].left = l;
        nodes_[ni].right = r;
        nodes_[ni].count = 0;
        return ni;
    }

    void closestNode(uint32_t ni, const PGVec3d& q, double& bestD2) const {
        const auto& node = nodes_[ni];
        if (pointToAABBMinDistSq(q, node.bounds) >= bestD2) return;
        if (node.isLeaf()) {
            for (uint32_t i = node.first; i < node.first + node.count; ++i) {
                const auto& tr = tris_[i];
                double d2 = pointToTriDistSq(q, tr.p[0], tr.p[1], tr.p[2]);
                if (d2 < bestD2) bestD2 = d2;
            }
            return;
        }
        double dL = pointToAABBMinDistSq(q, nodes_[node.left].bounds);
        double dR = pointToAABBMinDistSq(q, nodes_[node.right].bounds);
        if (dL < dR) {
            if (dL < bestD2) closestNode(node.left, q, bestD2);
            if (dR < bestD2) closestNode(node.right, q, bestD2);
        } else {
            if (dR < bestD2) closestNode(node.right, q, bestD2);
            if (dL < bestD2) closestNode(node.left, q, bestD2);
        }
    }

    std::vector<RemeshTri> tris_;
    std::vector<Node> nodes_;
};

// Box UV projection helper for remeshed faces
void assignBoxUVs(FaceSpec& fs, const std::vector<PGVec3d>& pts, const PGVec3d& origin, double invSpan) {
    PGVec3d n = computeNewellNormal(pts);
    double ax = std::abs(n.x), ay = std::abs(n.y), az = std::abs(n.z);
    fs.uvs.clear();
    fs.uvs.reserve(pts.size());
    for (const auto& p : pts) {
        double u = 0.0, v = 0.0;
        if (ax >= ay && ax >= az) {
            u = (p.z - origin.z) * invSpan;
            v = (p.y - origin.y) * invSpan;
        } else if (ay >= ax && ay >= az) {
            u = (p.x - origin.x) * invSpan;
            v = (p.z - origin.z) * invSpan;
        } else {
            u = (p.x - origin.x) * invSpan;
            v = (p.y - origin.y) * invSpan;
        }
        fs.uvs.push_back({static_cast<float>(u), static_cast<float>(v)});
    }
}

// ============================================================================
// Garland-Heckbert Symmetric 4x4 Quadric Matrix (for QEM Decimation)
// ============================================================================

struct SymMat4 {
    double m[10]{}; // 00,01,02,03, 11,12,13, 22,23, 33

    void addPlane(double a, double b, double c, double d, double weight = 1.0) {
        m[0] += weight * a * a;
        m[1] += weight * a * b;
        m[2] += weight * a * c;
        m[3] += weight * a * d;
        m[4] += weight * b * b;
        m[5] += weight * b * c;
        m[6] += weight * b * d;
        m[7] += weight * c * c;
        m[8] += weight * c * d;
        m[9] += weight * d * d;
    }

    SymMat4 operator+(const SymMat4& o) const {
        SymMat4 r;
        for (int i = 0; i < 10; ++i) r.m[i] = m[i] + o.m[i];
        return r;
    }

    SymMat4& operator+=(const SymMat4& o) {
        for (int i = 0; i < 10; ++i) m[i] += o.m[i];
        return *this;
    }

    double eval(const PGVec3d& p) const {
        double x = p.x, y = p.y, z = p.z;
        return m[0] * x * x + 2.0 * m[1] * x * y + 2.0 * m[2] * x * z + 2.0 * m[3] * x +
               m[4] * y * y + 2.0 * m[5] * y * z + 2.0 * m[6] * y +
               m[7] * z * z + 2.0 * m[8] * z +
               m[9];
    }

    bool solveOptimal(PGVec3d& outP) const {
        double a00 = m[0], a01 = m[1], a02 = m[2];
        double a11 = m[4], a12 = m[5], a22 = m[7];
        double b0 = -m[3], b1 = -m[6], b2 = -m[8];

        double c00 = a11 * a22 - a12 * a12;
        double c01 = -(a01 * a22 - a12 * a02);
        double c02 = a01 * a12 - a11 * a02;
        double det = a00 * c00 + a01 * c01 + a02 * c02;
        if (std::abs(det) < 1e-12) return false;

        double c11 = a00 * a22 - a02 * a02;
        double c12 = -(a00 * a12 - a01 * a02);
        double c22 = a00 * a11 - a01 * a01;
        double invDet = 1.0 / det;

        outP.x = (c00 * b0 + c01 * b1 + c02 * b2) * invDet;
        outP.y = (c01 * b0 + c11 * b1 + c12 * b2) * invDet;
        outP.z = (c02 * b0 + c12 * b1 + c22 * b2) * invDet;
        return isFinite(outP);
    }
};

} // namespace

PGStatus pg::surfaceFromGrid(const uint8_t uuid[16], const std::vector<double>& phi, uint32_t nx, uint32_t ny, uint32_t nz, PGVec3d origin, double h,
                             PGVec3d uvOrigin, double uvSpan, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics) {
    auto gIdx = [&](uint32_t ix, uint32_t iy, uint32_t iz) -> size_t { return (static_cast<size_t>(iz) * ny + iy) * nx + ix; };
    auto gPos = [&](uint32_t ix, uint32_t iy, uint32_t iz) -> PGVec3d { return {origin.x + ix * h, origin.y + iy * h, origin.z + iz * h}; };
    // Cell edge table: 12 edges of a unit cube, corners indexed by (dx | (dy<<1) | (dz<<2))
    // Edges 0..3: along X, 4..7: along Y, 8..11: along Z
    static constexpr int kEdgeCorners[12][2] = {
        {0, 1}, {2, 3}, {4, 5}, {6, 7}, // X edges: (y=0,z=0), (y=1,z=0), (y=0,z=1), (y=1,z=1)
        {0, 2}, {1, 3}, {4, 6}, {5, 7}, // Y edges: (x=0,z=0), (x=1,z=0), (x=0,z=1), (x=1,z=1)
        {0, 4}, {1, 5}, {2, 6}, {3, 7}  // Z edges: (x=0,y=0), (x=1,y=0), (x=0,y=1), (x=1,y=1)
    };
    // 6 faces of the cube, each with its 4 corners (cyclic order) and 4 edges (cyclic order)
    struct CubeFace {
        int c[4];
        int e[4]; // e[k] connects c[k] and c[(k+1)%4]
    };
    static constexpr CubeFace kCubeFaces[6] = {
        {{0, 2, 6, 4}, {4, 10, 6, 8}},   // X = 0
        {{1, 3, 7, 5}, {5, 11, 7, 9}},   // X = 1
        {{0, 1, 5, 4}, {0, 9, 2, 8}},    // Y = 0
        {{2, 3, 7, 6}, {1, 11, 3, 10}},  // Y = 1
        {{0, 1, 3, 2}, {0, 5, 1, 4}},    // Z = 0
        {{4, 5, 7, 6}, {2, 7, 3, 6}}     // Z = 1
    };

    const uint32_t cxCount = nx - 1;
    const uint32_t cyCount = ny - 1;
    const uint32_t czCount = nz - 1;
    auto cIdx = [&](uint32_t ix, uint32_t iy, uint32_t iz) -> size_t {
        return (static_cast<size_t>(iz) * cyCount + iy) * cxCount + ix;
    };

    // For each active cell, store vertex ID per local edge 0..11 (0 if edge has no crossing)
    struct CellVerts {
        uint64_t edgeVert[12]{};
    };
    std::unordered_map<size_t, CellVerts> cellMap;

    uint64_t nextID = 1;
    std::vector<PGVertexRecord> verts;

    // The surface can cross one cell face twice within the same sheet. When that is so on both sides of the face, the two seams
    // would become the same mesh edge, with four faces. Each of them then gets a vertex of its own in the middle.
    struct TwoSeams {
        uint64_t vertex;
        size_t gridEdges[2][2]; // the two grid edges that each seam joins
        PGVec3d middles[2];
    };
    struct Seam { uint64_t a, b, middle; };
    std::unordered_map<size_t, TwoSeams> waiting; // by cell face
    std::unordered_map<size_t, std::vector<Seam>> seams; // by grid edge
    auto gridEdge = [&](uint32_t ix, uint32_t iy, uint32_t iz, int e) -> size_t {
        const int c = kEdgeCorners[e][0];
        return gIdx(ix + (c & 1), iy + ((c >> 1) & 1), iz + ((c >> 2) & 1)) * 3 + static_cast<size_t>(e / 4);
    };

    for (uint32_t iz = 0; iz < czCount; ++iz) {
        for (uint32_t iy = 0; iy < cyCount; ++iy) {
            for (uint32_t ix = 0; ix < cxCount; ++ix) {
                double cv[8];
                uint8_t mask = 0;
                for (int c = 0; c < 8; ++c) {
                    uint32_t dx = static_cast<uint32_t>(c & 1);
                    uint32_t dy = static_cast<uint32_t>((c >> 1) & 1);
                    uint32_t dz = static_cast<uint32_t>((c >> 2) & 1);
                    cv[c] = phi[gIdx(ix + dx, iy + dy, iz + dz)];
                    if (cv[c] < 0.0) mask |= static_cast<uint8_t>(1u << c);
                }
                if (mask == 0 || mask == 0xFF) continue;

                // Find sign-changing edges and their crossing points in [0,1]^3 local cell coords
                bool edgeActive[12]{};
                PGVec3d edgeCross[12]{};
                for (int e = 0; e < 12; ++e) {
                    int c0 = kEdgeCorners[e][0];
                    int c1 = kEdgeCorners[e][1];
                    if ((cv[c0] < 0.0) != (cv[c1] < 0.0)) {
                        edgeActive[e] = true;
                        double t = cv[c0] / (cv[c0] - cv[c1]);
                        t = std::clamp(t, 0.05, 0.95);
                        PGVec3d p0{static_cast<double>(c0 & 1), static_cast<double>((c0 >> 1) & 1), static_cast<double>((c0 >> 2) & 1)};
                        PGVec3d p1{static_cast<double>(c1 & 1), static_cast<double>((c1 >> 1) & 1), static_cast<double>((c1 >> 2) & 1)};
                        edgeCross[e] = lerp(p0, p1, t);
                    }
                }

                // Union-Find over the 12 edges connected via the 6 cell faces (prevents bow-tie vertices!)
                int parent[12];
                for (int e = 0; e < 12; ++e) parent[e] = e;
                auto findP = [&](int a) {
                    while (parent[a] != a) { parent[a] = parent[parent[a]]; a = parent[a]; }
                    return a;
                };
                auto unite = [&](int a, int b) {
                    a = findP(a); b = findP(b);
                    if (a != b) parent[a] = b;
                };

                int turned[6]; // of a face with two seams: 0 when they join edges (0,1) and (2,3), 1 for (3,0) and (1,2), or -1
                for (int f = 0; f < 6; ++f) {
                    turned[f] = -1;
                    const auto& cf = kCubeFaces[f];
                    int activeOnFace[4];
                    int cnt = 0;
                    for (int k = 0; k < 4; ++k) {
                        if (edgeActive[cf.e[k]]) activeOnFace[cnt++] = k;
                    }
                    if (cnt == 2) {
                        unite(cf.e[activeOnFace[0]], cf.e[activeOnFace[1]]);
                    } else if (cnt == 4) {
                        // Ambiguous saddle face: resolve consistently via face-center average sign
                        double avg = 0.25 * (cv[cf.c[0]] + cv[cf.c[1]] + cv[cf.c[2]] + cv[cf.c[3]]);
                        bool c0In = (cv[cf.c[0]] < 0.0);
                        bool centerIn = (avg < 0.0);
                        turned[f] = c0In == centerIn ? 0 : 1;
                        if (c0In == centerIn) {
                            // c0 and c2 are joined inside -> edges (0,1) and (2,3) pair
                            unite(cf.e[0], cf.e[1]);
                            unite(cf.e[2], cf.e[3]);
                        } else {
                            // c1 and c3 are joined -> edges (3,0) and (1,2) pair
                            unite(cf.e[3], cf.e[0]);
                            unite(cf.e[1], cf.e[2]);
                        }
                    }
                }

                // Group active edges by component root
                std::map<int, std::vector<int>> comps;
                for (int e = 0; e < 12; ++e) {
                    if (edgeActive[e]) comps[findP(e)].push_back(e);
                }

                CellVerts cellV{};
                PGVec3d cellOrig = gPos(ix, iy, iz);
                int compIdx = 0;
                for (const auto& [root, edges] : comps) {
                    (void)root;
                    PGVec3d sum{0.0, 0.0, 0.0};
                    for (int e : edges) sum = add(sum, edgeCross[e]);
                    PGVec3d avg = mul(sum, 1.0 / static_cast<double>(edges.size()));
                    avg.x = std::clamp(avg.x, 0.08, 0.92);
                    avg.y = std::clamp(avg.y, 0.08, 0.92);
                    avg.z = std::clamp(avg.z, 0.08, 0.92);
                    if (comps.size() > 1) {
                        // Subtle deterministic separation if saddle produces 2 components inside one cell
                        double jitter = (compIdx == 0 ? -0.02 : 0.02);
                        avg.x = std::clamp(avg.x + jitter, 0.05, 0.95);
                        avg.y = std::clamp(avg.y + jitter, 0.05, 0.95);
                    }
                    ++compIdx;

                    uint64_t vid = nextID++;
                    PGVec3d worldP = add(cellOrig, mul(avg, h));
                    verts.push_back({vid, worldP, 0.0f});
                    for (int e : edges) cellV.edgeVert[e] = vid;
                }
                for (int f = 0; f < 6; ++f) {
                    if (turned[f] < 0) continue;
                    const auto& cf = kCubeFaces[f];
                    const uint64_t vid = cellV.edgeVert[cf.e[0]];
                    if (vid != cellV.edgeVert[cf.e[1]] || vid != cellV.edgeVert[cf.e[2]]) continue;
                    // Axis f / 2, and the grid point where the face starts. Both cells beside it find the same number.
                    const uint32_t side = static_cast<uint32_t>(f % 2);
                    const size_t key = gIdx(ix + (f / 2 == 0 ? side : 0), iy + (f / 2 == 1 ? side : 0), iz + (f / 2 == 2 ? side : 0)) * 3 + static_cast<size_t>(f / 2);
                    const auto other = waiting.find(key);
                    if (other == waiting.end()) {
                        TwoSeams two{vid, {}, {}};
                        for (int s = 0; s < 2; ++s) {
                            const int from = turned[f] ? (3 + 2 * s) % 4 : 2 * s, e0 = cf.e[from], e1 = cf.e[(from + 1) % 4];
                            two.gridEdges[s][0] = gridEdge(ix, iy, iz, e0);
                            two.gridEdges[s][1] = gridEdge(ix, iy, iz, e1);
                            two.middles[s] = add(cellOrig, mul(add(edgeCross[e0], edgeCross[e1]), 0.5 * h));
                        }
                        waiting.emplace(key, two);
                        continue;
                    }
                    for (int s = 0; s < 2; ++s) {
                        const uint64_t middle = nextID++;
                        verts.push_back({middle, other->second.middles[s], 0.0f});
                        for (size_t edge : other->second.gridEdges[s]) seams[edge].push_back({other->second.vertex, vid, middle});
                    }
                    waiting.erase(other);
                }
                cellMap.emplace(cIdx(ix, iy, iz), cellV);
            }
        }
    }

    if (verts.empty()) {
        DiagBuilder db;
        db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, 0, "The surface is empty");
        db.flush(outDiagnostics);
        return PG_ERR_DEGENERATE_GEOMETRY;
    }

    // Map vertex ID -> position for quality checks & UVs
    std::unordered_map<uint64_t, PGVec3d> vPos;
    vPos.reserve(verts.size());
    for (const auto& v : verts) vPos[v.id] = v.position;

    double invBoxSpan = 1.0 / std::max(1e-9, uvSpan);
    std::vector<FaceSpec> faces;
    faces.reserve(verts.size() * 2);

    auto emitQuadOrTris = [&](uint64_t v0, uint64_t v1, uint64_t v2, uint64_t v3) {
        if (v0 == 0 || v1 == 0 || v2 == 0 || v3 == 0) return;
        if (v0 == v1 || v1 == v2 || v2 == v3 || v3 == v0 || v0 == v2 || v1 == v3) return;
        std::vector<PGVec3d> qPts = {vPos[v0], vPos[v1], vPos[v2], vPos[v3]};
        PGVec3d qn = computeNewellNormal(qPts);
        bool quadValid = (lengthSq(qn) >= 0.5 &&
                          computePolygonArea(qPts, qn) > 1e-12 &&
                          !isPolygonSelfCrossing2D(qPts, qn, 1e-9));
        if (quadValid) {
            std::vector<std::array<uint32_t, 3>> lt;
            triangulateFaceLocal(qPts, qn, lt);
            for (const auto& t : lt) {
                double ta = 0.5 * length(cross(sub(qPts[t[1]], qPts[t[0]]), sub(qPts[t[2]], qPts[t[0]])));
                if (ta < 1e-12) { quadValid = false; break; }
            }
        }
        if (quadValid) {
            FaceSpec fs;
            fs.id = nextID++;
            fs.flags = PG_FACE_SMOOTH;
            fs.vertexIDs = {v0, v1, v2, v3};
            assignBoxUVs(fs, qPts, uvOrigin, invBoxSpan);
            faces.push_back(std::move(fs));
        } else {
            // Split along the diagonal with larger minimum triangle area
            double a02 = std::min(
                0.5 * length(cross(sub(qPts[1], qPts[0]), sub(qPts[2], qPts[0]))),
                0.5 * length(cross(sub(qPts[2], qPts[0]), sub(qPts[3], qPts[0]))));
            double a13 = std::min(
                0.5 * length(cross(sub(qPts[1], qPts[0]), sub(qPts[3], qPts[0]))),
                0.5 * length(cross(sub(qPts[2], qPts[1]), sub(qPts[3], qPts[1]))));
            std::array<std::array<uint64_t, 3>, 2> splitTris = (a02 >= a13)
                ? std::array<std::array<uint64_t, 3>, 2>{{{v0, v1, v2}, {v0, v2, v3}}}
                : std::array<std::array<uint64_t, 3>, 2>{{{v0, v1, v3}, {v1, v2, v3}}};
            for (const auto& t : splitTris) {
                std::vector<PGVec3d> tPts = {vPos[t[0]], vPos[t[1]], vPos[t[2]]};
                if (0.5 * length(cross(sub(tPts[1], tPts[0]), sub(tPts[2], tPts[0]))) < 1e-12) continue;
                FaceSpec fs;
                fs.id = nextID++;
                fs.flags = PG_FACE_SMOOTH;
                fs.vertexIDs = {t[0], t[1], t[2]};
                assignBoxUVs(fs, tPts, uvOrigin, invBoxSpan);
                faces.push_back(std::move(fs));
            }
        }
    };

    auto emitAround = [&](size_t gridEdge, uint64_t v0, uint64_t v1, uint64_t v2, uint64_t v3) {
        const auto found = seams.empty() ? seams.end() : seams.find(gridEdge);
        if (found == seams.end()) { emitQuadOrTris(v0, v1, v2, v3); return; }
        const uint64_t around[4] = {v0, v1, v2, v3};
        std::vector<uint64_t> loop;
        size_t first = 0;
        for (int i = 0; i < 4; ++i) {
            const uint64_t a = around[i], b = around[(i + 1) % 4];
            if (a == 0) return;
            loop.push_back(a);
            for (const Seam& seam : found->second) {
                if ((seam.a != a || seam.b != b) && (seam.a != b || seam.b != a)) continue;
                first = loop.size();
                loop.push_back(seam.middle);
            }
        }
        for (size_t i = 1; i + 1 < loop.size(); ++i) {
            FaceSpec fs;
            fs.id = nextID++;
            fs.flags = PG_FACE_SMOOTH;
            fs.vertexIDs = {loop[first], loop[(first + i) % loop.size()], loop[(first + i + 1) % loop.size()]};
            assignBoxUVs(fs, {vPos[fs.vertexIDs[0]], vPos[fs.vertexIDs[1]], vPos[fs.vertexIDs[2]]}, uvOrigin, invBoxSpan);
            faces.push_back(std::move(fs));
        }
    };

    auto lookupVert = [&](uint32_t ix, uint32_t iy, uint32_t iz, int localEdge) -> uint64_t {
        auto it = cellMap.find(cIdx(ix, iy, iz));
        return (it != cellMap.end()) ? it->second.edgeVert[localEdge] : 0;
    };

    // Emit quads for every interior sign-changing grid edge
    // 1) X-edges: (ix, iy, iz) -> (ix+1, iy, iz), shared by 4 cells around (iy, iz)
    for (uint32_t iz = 1; iz + 1 < nz; ++iz) {
        for (uint32_t iy = 1; iy + 1 < ny; ++iy) {
            for (uint32_t ix = 0; ix < cxCount; ++ix) {
                bool s0 = (phi[gIdx(ix, iy, iz)] < 0.0);
                bool s1 = (phi[gIdx(ix + 1, iy, iz)] < 0.0);
                if (s0 == s1) continue;
                // Local X-edge indices: 0:(y=0,z=0), 1:(y=1,z=0), 2:(y=0,z=1), 3:(y=1,z=1)
                uint64_t v0 = lookupVert(ix, iy - 1, iz - 1, 3);
                uint64_t v1 = lookupVert(ix, iy,     iz - 1, 2);
                uint64_t v2 = lookupVert(ix, iy,     iz,     0);
                uint64_t v3 = lookupVert(ix, iy - 1, iz,     1);
                if (s0 && !s1) emitAround(gIdx(ix, iy, iz) * 3 + 0, v0, v1, v2, v3); // normal +X
                else           emitAround(gIdx(ix, iy, iz) * 3 + 0, v0, v3, v2, v1); // normal -X
            }
        }
    }

    // 2) Y-edges: (ix, iy, iz) -> (ix, iy+1, iz), shared by 4 cells around (ix, iz)
    for (uint32_t iz = 1; iz + 1 < nz; ++iz) {
        for (uint32_t iy = 0; iy < cyCount; ++iy) {
            for (uint32_t ix = 1; ix + 1 < nx; ++ix) {
                bool s0 = (phi[gIdx(ix, iy, iz)] < 0.0);
                bool s1 = (phi[gIdx(ix, iy + 1, iz)] < 0.0);
                if (s0 == s1) continue;
                // Local Y-edge indices: 4:(x=0,z=0), 5:(x=1,z=0), 6:(x=0,z=1), 7:(x=1,z=1)
                uint64_t v0 = lookupVert(ix - 1, iy, iz - 1, 7);
                uint64_t v1 = lookupVert(ix - 1, iy, iz,     5);
                uint64_t v2 = lookupVert(ix,     iy, iz,     4);
                uint64_t v3 = lookupVert(ix,     iy, iz - 1, 6);
                if (s0 && !s1) emitAround(gIdx(ix, iy, iz) * 3 + 1, v0, v1, v2, v3); // normal +Y
                else           emitAround(gIdx(ix, iy, iz) * 3 + 1, v0, v3, v2, v1); // normal -Y
            }
        }
    }

    // 3) Z-edges: (ix, iy, iz) -> (ix, iy, iz+1), shared by 4 cells around (ix, iy)
    for (uint32_t iz = 0; iz < czCount; ++iz) {
        for (uint32_t iy = 1; iy + 1 < ny; ++iy) {
            for (uint32_t ix = 1; ix + 1 < nx; ++ix) {
                bool s0 = (phi[gIdx(ix, iy, iz)] < 0.0);
                bool s1 = (phi[gIdx(ix, iy, iz + 1)] < 0.0);
                if (s0 == s1) continue;
                // Local Z-edge indices: 8:(x=0,y=0), 9:(x=1,y=0), 10:(x=0,y=1), 11:(x=1,y=1)
                uint64_t v0 = lookupVert(ix - 1, iy - 1, iz, 11);
                uint64_t v1 = lookupVert(ix,     iy - 1, iz, 10);
                uint64_t v2 = lookupVert(ix,     iy,     iz, 8);
                uint64_t v3 = lookupVert(ix - 1, iy,     iz, 9);
                if (s0 && !s1) emitAround(gIdx(ix, iy, iz) * 3 + 2, v0, v1, v2, v3); // normal +Z
                else           emitAround(gIdx(ix, iy, iz) * 3 + 2, v0, v3, v2, v1); // normal -Z
            }
        }
    }

    PGMeshOpaque* candidate = buildMeshFromSpecs(uuid, nextID, verts, faces, nullptr, true);
    return validateAndPublish(candidate, outMesh, outDiagnostics);
}

// ============================================================================
// C API: pg_mesh_voxel_remesh (SDF + Manifold Surface Nets)
// ============================================================================

PGStatus pg_mesh_voxel_remesh(
    PGMeshRef mesh,
    double voxelSize,
    uint32_t maxResolution,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (outMesh) *outMesh = nullptr;
    if (!mesh || mesh->faces.empty()) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Null or empty mesh for voxel remesh");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    if (mesh->readOnlyPreview) {
        DiagBuilder db;
        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "Read-only preview mesh cannot be remeshed");
        db.flush(outDiagnostics);
        return PG_ERR_UNSUPPORTED_OPERATION;
    }
    if (!isFinite(voxelSize) || voxelSize <= 1e-9) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Invalid voxelSize");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        // 1. Extract mesh triangles and build SDF BVH
        std::vector<RemeshTri> tris;
        tris.reserve(mesh->faces.size() * 2);
        std::vector<PGVec3d> fPts;
        std::vector<std::array<uint32_t, 3>> lTris;
        AABB3d bounds;

        for (const auto& f : mesh->faces) {
            if (f.cornerCount < 3 || static_cast<size_t>(f.cornerStart) + f.cornerCount > mesh->corners.size()) continue;
            fPts.resize(f.cornerCount);
            bool ok = true;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                auto vit = mesh->vertIndex.find(mesh->corners[f.cornerStart + k].vertexID);
                if (vit == mesh->vertIndex.end()) { ok = false; break; }
                fPts[k] = mesh->vertices[vit->second].position;
            }
            if (!ok) continue;
            PGVec3d fn = computeNewellNormal(fPts);
            if (lengthSq(fn) < 0.5) continue;
            triangulateFaceLocal(fPts, fn, lTris);
            for (const auto& lt : lTris) {
                RemeshTri rt{};
                rt.p[0] = fPts[lt[0]];
                rt.p[1] = fPts[lt[1]];
                rt.p[2] = fPts[lt[2]];
                rt.bounds.expand(rt.p[0]);
                rt.bounds.expand(rt.p[1]);
                rt.bounds.expand(rt.p[2]);
                rt.centroid = mul(add(add(rt.p[0], rt.p[1]), rt.p[2]), 1.0 / 3.0);
                bounds.expand(rt.bounds);
                tris.push_back(rt);
            }
        }
        if (tris.empty() || !bounds.valid()) {
            DiagBuilder db;
            db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, 0, "Mesh has no valid triangles to remesh");
            db.flush(outDiagnostics);
            return PG_ERR_DEGENERATE_GEOMETRY;
        }

        SDFBVH bvh;
        bvh.build(std::move(tris));

        // 2. Determine safe grid resolution capped by maxResolution <= 160
        uint32_t resCap = (maxResolution == 0) ? 160u : std::min<uint32_t>(std::max<uint32_t>(maxResolution, 8u), 160u);
        PGVec3d ext = bounds.extent();
        double maxExt = std::max({ext.x, ext.y, ext.z, 1e-6});
        double h = std::max(voxelSize, maxExt / static_cast<double>(resCap - 5u));

        // Pad bounds by 2.5 voxels on all sides so surface stays strictly interior
        PGVec3d origin = sub(bounds.min, {2.5 * h, 2.5 * h, 2.5 * h});
        uint32_t nx = std::min<uint32_t>(resCap, static_cast<uint32_t>(std::ceil((ext.x + 5.0 * h) / h)) + 1u);
        uint32_t ny = std::min<uint32_t>(resCap, static_cast<uint32_t>(std::ceil((ext.y + 5.0 * h) / h)) + 1u);
        uint32_t nz = std::min<uint32_t>(resCap, static_cast<uint32_t>(std::ceil((ext.z + 5.0 * h) / h)) + 1u);
        nx = std::max<uint32_t>(nx, 6u);
        ny = std::max<uint32_t>(ny, 6u);
        nz = std::max<uint32_t>(nz, 6u);

        auto gIdx = [&](uint32_t ix, uint32_t iy, uint32_t iz) -> size_t {
            return (static_cast<size_t>(iz) * ny + iy) * nx + ix;
        };
        auto gPos = [&](uint32_t ix, uint32_t iy, uint32_t iz) -> PGVec3d {
            return {origin.x + ix * h, origin.y + iy * h, origin.z + iz * h};
        };

        const size_t totalGrid = static_cast<size_t>(nx) * ny * nz;
        std::vector<uint8_t> insideX(totalGrid, 0);
        std::vector<uint8_t> insideY(totalGrid, 0);

        // 3a. Scanline +X parity (parallel over iz)
        runGeometryRanges(nz, 4, [&](uint32_t zBegin, uint32_t zEnd) {
            std::vector<double> hitTs;
            for (uint32_t iz = zBegin; iz < zEnd; ++iz) {
                double z = origin.z + iz * h + h * 1.13e-5;
                for (uint32_t iy = 0; iy < ny; ++iy) {
                    double y = origin.y + iy * h - h * 1.71e-5;
                    double startX = origin.x - h;
                    bvh.raycastAllT({startX, y, z}, {1.0, 0.0, 0.0}, hitTs);
                    if (hitTs.empty()) continue;
                    std::sort(hitTs.begin(), hitTs.end());
                    size_t p = 0;
                    for (uint32_t ix = 0; ix < nx; ++ix) {
                        double targetT = (origin.x + ix * h) - startX;
                        while (p < hitTs.size() && hitTs[p] < targetT) ++p;
                        insideX[gIdx(ix, iy, iz)] = static_cast<uint8_t>(p & 1u);
                    }
                }
            }
        });

        // 3b. Scanline +Y parity for cross-check (parallel over iz)
        runGeometryRanges(nz, 4, [&](uint32_t zBegin, uint32_t zEnd) {
            std::vector<double> hitTs;
            for (uint32_t iz = zBegin; iz < zEnd; ++iz) {
                double z = origin.z + iz * h - h * 1.37e-5;
                for (uint32_t ix = 0; ix < nx; ++ix) {
                    double x = origin.x + ix * h + h * 1.93e-5;
                    double startY = origin.y - h;
                    bvh.raycastAllT({x, startY, z}, {0.0, 1.0, 0.0}, hitTs);
                    if (hitTs.empty()) continue;
                    std::sort(hitTs.begin(), hitTs.end());
                    size_t p = 0;
                    for (uint32_t iy = 0; iy < ny; ++iy) {
                        double targetT = (origin.y + iy * h) - startY;
                        while (p < hitTs.size() && hitTs[p] < targetT) ++p;
                        insideY[gIdx(ix, iy, iz)] = static_cast<uint8_t>(p & 1u);
                    }
                }
            }
        });

        // Reconcile signs: boundary shell is strictly outside (0); disagreements resolved by exact winding number
        std::vector<uint8_t> inside(totalGrid, 0);
        if (nz > 2) {
            runGeometryRanges(nz - 2, 4, [&](uint32_t begin, uint32_t end) {
                for (uint32_t iz = begin + 1; iz < end + 1; ++iz) {
                    for (uint32_t iy = 1; iy + 1 < ny; ++iy) {
                        for (uint32_t ix = 1; ix + 1 < nx; ++ix) {
                            size_t id = gIdx(ix, iy, iz);
                            if (insideX[id] == insideY[id]) {
                                inside[id] = insideX[id];
                            } else {
                                double wn = bvh.generalizedWindingNumber(gPos(ix, iy, iz));
                                inside[id] = (wn > 0.5) ? 1u : 0u;
                            }
                        }
                    }
                }
            });
        }

        // 4. Evaluate exact signed distance only on the narrow band around sign changes
        std::vector<double> phi(totalGrid);
        for (size_t i = 0; i < totalGrid; ++i) {
            phi[i] = inside[i] ? (-4.0 * h) : (4.0 * h);
        }

        std::vector<uint8_t> narrow(totalGrid, 0);
        if (nz > 2) {
            runGeometryRanges(nz - 2, 4, [&](uint32_t begin, uint32_t end) {
                for (uint32_t iz = begin + 1; iz < end + 1; ++iz) {
                    for (uint32_t iy = 1; iy + 1 < ny; ++iy) {
                        for (uint32_t ix = 1; ix + 1 < nx; ++ix) {
                            size_t id = gIdx(ix, iy, iz);
                            uint8_t s = inside[id];
                            if (inside[gIdx(ix + 1, iy, iz)] != s || inside[gIdx(ix - 1, iy, iz)] != s ||
                                inside[gIdx(ix, iy + 1, iz)] != s || inside[gIdx(ix, iy - 1, iz)] != s ||
                                inside[gIdx(ix, iy, iz + 1)] != s || inside[gIdx(ix, iy, iz - 1)] != s) {
                                narrow[id] = 1;
                            }
                        }
                    }
                }
            });
        }

        runGeometryRanges(nz, 4, [&](uint32_t zBegin, uint32_t zEnd) {
            for (uint32_t iz = zBegin; iz < zEnd; ++iz) {
                for (uint32_t iy = 0; iy < ny; ++iy) {
                    for (uint32_t ix = 0; ix < nx; ++ix) {
                        size_t id = gIdx(ix, iy, iz);
                        if (!narrow[id]) continue;
                        double d = std::sqrt(bvh.closestDistSq(gPos(ix, iy, iz)));
                        // Keep non-zero sign magnitude so sign tests never hit exact 0 ambiguity
                        d = std::max(d, 1e-6 * h);
                        phi[id] = inside[id] ? -d : d;
                    }
                }
            }
        });

        // 5. Manifold Surface Nets extraction
        return surfaceFromGrid(mesh->uuid, phi, nx, ny, nz, gPos(0, 0, 0), h, bounds.min, maxExt, outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// C API: pg_mesh_decimate_qem (Garland-Heckbert Quadric Error Metrics)
// ============================================================================

PGStatus pg_mesh_decimate_qem(
    PGMeshRef mesh,
    double targetRatio,
    bool preserveBoundaries,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (outMesh) *outMesh = nullptr;
    if (!mesh || mesh->faces.empty()) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Null or empty mesh for QEM decimation");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    if (mesh->readOnlyPreview) {
        DiagBuilder db;
        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "Read-only preview mesh cannot be decimated");
        db.flush(outDiagnostics);
        return PG_ERR_UNSUPPORTED_OPERATION;
    }
    if (!isFinite(targetRatio) || targetRatio <= 0.0 || targetRatio > 1.0) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "targetRatio must be in (0.0, 1.0]");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        if (targetRatio >= 1.0 - 1e-9) {
            PGMeshRef cloned = pg_mesh_clone(mesh);
            return validateAndPublish(cloned, outMesh, outDiagnostics);
        }

        // 1. Build working triangle mesh
        struct QVert {
            PGVec3d pos;
            float mask{0.0f};
            SymMat4 Q;
            uint32_t version{0};
            bool alive{true};
            bool isBoundary{false};
            std::vector<uint32_t> tris;
        };
        struct QTri {
            uint32_t v[3];
            PGVec2f uv[3];
            uint32_t materialSlot{0};
            uint32_t flags{0};
            bool alive{true};
        };

        std::vector<QVert> verts(mesh->vertices.size());
        for (size_t i = 0; i < mesh->vertices.size(); ++i) {
            verts[i].pos = mesh->vertices[i].position;
            verts[i].mask = mesh->vertices[i].mask;
        }

        std::vector<QTri> tris;
        tris.reserve(mesh->faces.size() * 2);
        std::vector<PGVec3d> fPts;
        std::vector<uint32_t> fVIdx;
        std::vector<PGVec2f> fUVs;
        std::vector<std::array<uint32_t, 3>> lTris;

        for (const auto& f : mesh->faces) {
            if (f.cornerCount < 3 || static_cast<size_t>(f.cornerStart) + f.cornerCount > mesh->corners.size()) continue;
            fPts.resize(f.cornerCount);
            fVIdx.resize(f.cornerCount);
            fUVs.resize(f.cornerCount);
            bool ok = true;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                const auto& c = mesh->corners[f.cornerStart + k];
                auto vit = mesh->vertIndex.find(c.vertexID);
                if (vit == mesh->vertIndex.end()) { ok = false; break; }
                fVIdx[k] = vit->second;
                fPts[k] = mesh->vertices[vit->second].position;
                fUVs[k] = c.uv;
            }
            if (!ok) continue;
            PGVec3d fn = computeNewellNormal(fPts);
            if (lengthSq(fn) < 0.5) continue;
            triangulateFaceLocal(fPts, fn, lTris);
            for (const auto& lt : lTris) {
                uint32_t ti = static_cast<uint32_t>(tris.size());
                QTri qt{};
                qt.v[0] = fVIdx[lt[0]]; qt.v[1] = fVIdx[lt[1]]; qt.v[2] = fVIdx[lt[2]];
                qt.uv[0] = fUVs[lt[0]]; qt.uv[1] = fUVs[lt[1]]; qt.uv[2] = fUVs[lt[2]];
                qt.materialSlot = f.materialSlot;
                qt.flags = f.flags;
                tris.push_back(qt);
                verts[qt.v[0]].tris.push_back(ti);
                verts[qt.v[1]].tris.push_back(ti);
                verts[qt.v[2]].tris.push_back(ti);
            }
        }

        if (tris.empty()) {
            PGMeshRef cloned = pg_mesh_clone(mesh);
            return validateAndPublish(cloned, outMesh, outDiagnostics);
        }

        double diag = mesh->cachedBounds.valid
            ? length(sub(mesh->cachedBounds.max, mesh->cachedBounds.min))
            : 1.0;
        double edgeTol = std::max(1e-8, diag * 1e-9);
        double areaTol = edgeTol * edgeTol;

        // 2. Compute per-vertex fundamental error quadrics from incident triangle planes
        std::unordered_map<EdgeKey, std::vector<uint32_t>, EdgeKeyHash> initEdgeTris;
        initEdgeTris.reserve(tris.size() * 2);

        for (uint32_t ti = 0; ti < tris.size(); ++ti) {
            const auto& t = tris[ti];
            const auto& p0 = verts[t.v[0]].pos;
            const auto& p1 = verts[t.v[1]].pos;
            const auto& p2 = verts[t.v[2]].pos;
            PGVec3d cr = cross(sub(p1, p0), sub(p2, p0));
            double l = length(cr);
            if (l > 1e-15) {
                PGVec3d n = mul(cr, 1.0 / l);
                double d = -dot(n, p0);
                double w = 0.5 * l; // area-weighted plane quadric
                verts[t.v[0]].Q.addPlane(n.x, n.y, n.z, d, w);
                verts[t.v[1]].Q.addPlane(n.x, n.y, n.z, d, w);
                verts[t.v[2]].Q.addPlane(n.x, n.y, n.z, d, w);
            }
            initEdgeTris[EdgeKey(t.v[0], t.v[1])].push_back(ti);
            initEdgeTris[EdgeKey(t.v[1], t.v[2])].push_back(ti);
            initEdgeTris[EdgeKey(t.v[2], t.v[0])].push_back(ti);
        }

        // Boundary detection & perpendicular boundary plane penalties
        bool hasAnyBoundary = false;
        for (const auto& [ek, et] : initEdgeTris) {
            if (et.size() == 1) {
                hasAnyBoundary = true;
                uint32_t u = static_cast<uint32_t>(ek.a);
                uint32_t v = static_cast<uint32_t>(ek.b);
                verts[u].isBoundary = true;
                verts[v].isBoundary = true;
                if (preserveBoundaries) {
                    const auto& t = tris[et[0]];
                    PGVec3d fn = normalize(cross(sub(verts[t.v[1]].pos, verts[t.v[0]].pos),
                                                 sub(verts[t.v[2]].pos, verts[t.v[0]].pos)));
                    PGVec3d edgeDir = sub(verts[v].pos, verts[u].pos);
                    double eLen = length(edgeDir);
                    PGVec3d bn = normalize(cross(edgeDir, fn));
                    if (lengthSq(bn) > 0.5 && eLen > 1e-12) {
                        double bd = -dot(bn, verts[u].pos);
                        double bw = 100.0 * eLen * eLen;
                        verts[u].Q.addPlane(bn.x, bn.y, bn.z, bd, bw);
                        verts[v].Q.addPlane(bn.x, bn.y, bn.z, bd, bw);
                    }
                }
            }
        }

        // 3. Candidate edge collapse evaluation & priority queue
        struct Candidate {
            double cost;
            uint32_t u;
            uint32_t v;
            uint32_t verU;
            uint32_t verV;
            PGVec3d optPos;
            bool operator>(const Candidate& o) const {
                if (cost != o.cost) return cost > o.cost;
                if (u != o.u) return u > o.u;
                return v > o.v;
            }
        };

        auto evaluateEdge = [&](uint32_t u, uint32_t v, Candidate& outCand) -> bool {
            if (u == v || !verts[u].alive || !verts[v].alive) return false;
            if (u > v) std::swap(u, v);

            const PGVec3d& pu = verts[u].pos;
            const PGVec3d& pv = verts[v].pos;
            SymMat4 Q = verts[u].Q + verts[v].Q;

            PGVec3d bestP = lerp(pu, pv, 0.5);
            double bestCost = std::max(0.0, Q.eval(bestP));

            if (preserveBoundaries && (verts[u].isBoundary != verts[v].isBoundary)) {
                // Keep boundary vertex fixed on the boundary
                bestP = verts[u].isBoundary ? pu : pv;
                bestCost = std::max(0.0, Q.eval(bestP));
            } else {
                PGVec3d solved{};
                double eLen = dist(pu, pv);
                PGVec3d mid = lerp(pu, pv, 0.5);
                if (Q.solveOptimal(solved) && dist(solved, mid) <= std::max(eLen * 1.5, 1e-6)) {
                    double sc = std::max(0.0, Q.eval(solved));
                    if (sc < bestCost) {
                        bestCost = sc;
                        bestP = solved;
                    }
                }
                double cu = std::max(0.0, Q.eval(pu));
                if (cu < bestCost) { bestCost = cu; bestP = pu; }
                double cv = std::max(0.0, Q.eval(pv));
                if (cv < bestCost) { bestCost = cv; bestP = pv; }
            }

            outCand = {bestCost, u, v, verts[u].version, verts[v].version, bestP};
            return true;
        };

        std::priority_queue<Candidate, std::vector<Candidate>, std::greater<Candidate>> heap;
        for (const auto& [ek, et] : initEdgeTris) {
            (void)et;
            Candidate cand{};
            if (evaluateEdge(static_cast<uint32_t>(ek.a), static_cast<uint32_t>(ek.b), cand)) {
                heap.push(cand);
            }
        }

        // 4. Topology-preserving iterative edge collapse
        size_t liveTriCount = tris.size();
        size_t minTris = hasAnyBoundary ? 2u : 4u;
        size_t targetTris = std::max<size_t>(minTris, static_cast<size_t>(std::round(static_cast<double>(tris.size()) * targetRatio)));

        std::vector<uint32_t> sharedTris;
        std::unordered_set<uint32_t> nbU, nbV;

        while (liveTriCount > targetTris && !heap.empty()) {
            Candidate cand = heap.top();
            heap.pop();

            uint32_t u = cand.u;
            uint32_t v = cand.v;
            if (!verts[u].alive || !verts[v].alive) continue;
            if (cand.verU != verts[u].version || cand.verV != verts[v].version) continue;

            // Gather live incident triangles & 1-ring neighbor sets of u and v
            sharedTris.clear();
            nbU.clear();
            nbV.clear();
            for (uint32_t ti : verts[u].tris) {
                if (!tris[ti].alive) continue;
                const auto& t = tris[ti];
                bool hasV = false;
                for (int k = 0; k < 3; ++k) {
                    if (t.v[k] == v) hasV = true;
                    if (t.v[k] != u) nbU.insert(t.v[k]);
                }
                if (hasV) sharedTris.push_back(ti);
            }
            if (sharedTris.empty() || sharedTris.size() > 2) continue;

            for (uint32_t ti : verts[v].tris) {
                if (!tris[ti].alive) continue;
                const auto& t = tris[ti];
                for (int k = 0; k < 3; ++k) {
                    if (t.v[k] != v) nbV.insert(t.v[k]);
                }
            }

            // Reject collapsing an interior chord between two boundary vertices (would pinch boundary!)
            if (verts[u].isBoundary && verts[v].isBoundary && sharedTris.size() != 1) continue;
            if (preserveBoundaries && verts[u].isBoundary && verts[v].isBoundary) {
                // Allow boundary edge collapse only if nearly collinear, otherwise keep strong boundary
                // (boundary plane penalty already weighs cost, just avoid killing a 2-edge boundary)
                if (liveTriCount <= 4) continue;
            }

            // Link condition: |N(u) ∩ N(v)| == |sharedTris|
            size_t sharedNbCount = 0;
            for (uint32_t w : nbU) {
                if (w != v && nbV.count(w)) ++sharedNbCount;
            }
            if (sharedNbCount != sharedTris.size()) continue;

            // Ensure no surviving triangle would collapse onto an existing triangle with the same 3 vertices
            bool createsDupTri = false;
            std::set<std::array<uint32_t, 3>> existingU;
            for (uint32_t ti : verts[u].tris) {
                if (!tris[ti].alive) continue;
                if (std::find(sharedTris.begin(), sharedTris.end(), ti) != sharedTris.end()) continue;
                std::array<uint32_t, 3> key = {tris[ti].v[0], tris[ti].v[1], tris[ti].v[2]};
                std::sort(key.begin(), key.end());
                existingU.insert(key);
            }
            for (uint32_t ti : verts[v].tris) {
                if (!tris[ti].alive) continue;
                if (std::find(sharedTris.begin(), sharedTris.end(), ti) != sharedTris.end()) continue;
                std::array<uint32_t, 3> key = {
                    tris[ti].v[0] == v ? u : tris[ti].v[0],
                    tris[ti].v[1] == v ? u : tris[ti].v[1],
                    tris[ti].v[2] == v ? u : tris[ti].v[2]
                };
                if (key[0] == key[1] || key[1] == key[2] || key[2] == key[0]) {
                    createsDupTri = true; break;
                }
                std::sort(key.begin(), key.end());
                if (existingU.count(key)) { createsDupTri = true; break; }
            }
            if (createsDupTri) continue;

            // Normal-flip & degeneracy check for all surviving triangles incident to u or v
            bool flipsOrDegen = false;
            auto checkSurviving = [&](const std::vector<uint32_t>& triList) {
                for (uint32_t ti : triList) {
                    if (!tris[ti].alive) continue;
                    if (std::find(sharedTris.begin(), sharedTris.end(), ti) != sharedTris.end()) continue;
                    const auto& t = tris[ti];
                    PGVec3d oldP[3] = {verts[t.v[0]].pos, verts[t.v[1]].pos, verts[t.v[2]].pos};
                    PGVec3d newP[3] = {
                        (t.v[0] == u || t.v[0] == v) ? cand.optPos : oldP[0],
                        (t.v[1] == u || t.v[1] == v) ? cand.optPos : oldP[1],
                        (t.v[2] == u || t.v[2] == v) ? cand.optPos : oldP[2]
                    };
                    if (dist(newP[0], newP[1]) < edgeTol ||
                        dist(newP[1], newP[2]) < edgeTol ||
                        dist(newP[2], newP[0]) < edgeTol) {
                        flipsOrDegen = true; return;
                    }
                    PGVec3d nOld = normalize(cross(sub(oldP[1], oldP[0]), sub(oldP[2], oldP[0])));
                    PGVec3d crNew = cross(sub(newP[1], newP[0]), sub(newP[2], newP[0]));
                    double newArea = 0.5 * length(crNew);
                    if (newArea < areaTol) { flipsOrDegen = true; return; }
                    PGVec3d nNew = mul(crNew, 1.0 / (2.0 * newArea));
                    if (dot(nOld, nNew) < 0.2) { flipsOrDegen = true; return; }
                }
            };
            checkSurviving(verts[u].tris);
            if (!flipsOrDegen) checkSurviving(verts[v].tris);
            if (flipsOrDegen) continue;

            // Check remaining closed-shell tetrahedron guard (never collapse below 4 faces)
            if (liveTriCount - sharedTris.size() < minTris) break;

            // Compute interpolation factor t along (u -> v) for UV blending
            PGVec3d uvVec = sub(verts[v].pos, verts[u].pos);
            double uvLenSq = lengthSq(uvVec);
            double tBlend = (uvLenSq > 1e-18)
                ? std::clamp(dot(sub(cand.optPos, verts[u].pos), uvVec) / uvLenSq, 0.0, 1.0)
                : 0.5;

            // Gather representative UVs for u and v from shared triangles for smooth UV blending
            PGVec2f uvU{0.0f, 0.0f}, uvV{0.0f, 0.0f};
            bool foundSharedUV = false;
            for (uint32_t ti : sharedTris) {
                const auto& t = tris[ti];
                for (int k = 0; k < 3; ++k) {
                    if (t.v[k] == u) uvU = t.uv[k];
                    if (t.v[k] == v) uvV = t.uv[k];
                }
                foundSharedUV = true;
                break;
            }
            PGVec2f blendedUV = lerpUV(uvU, uvV, tBlend);

            // Execute collapse: merge v into u
            for (uint32_t ti : sharedTris) {
                tris[ti].alive = false;
                --liveTriCount;
            }

            verts[u].pos = cand.optPos;
            verts[u].mask = verts[u].mask + static_cast<float>(tBlend) * (verts[v].mask - verts[u].mask);
            verts[u].Q += verts[v].Q;
            verts[u].isBoundary = verts[u].isBoundary || verts[v].isBoundary;
            verts[u].version++;
            verts[v].alive = false;
            verts[v].version++;

            // Compact verts[u].tris and transfer live triangles from v -> u
            std::vector<uint32_t> mergedTris;
            mergedTris.reserve(verts[u].tris.size() + verts[v].tris.size());
            for (uint32_t ti : verts[u].tris) {
                if (!tris[ti].alive) continue;
                if (foundSharedUV) {
                    for (int k = 0; k < 3; ++k) {
                        if (tris[ti].v[k] == u) {
                            // Only blend UV if continuous with shared edge UV (preserve UV seams!)
                            float du = std::abs(tris[ti].uv[k].x - uvU.x) + std::abs(tris[ti].uv[k].y - uvU.y);
                            if (du < 1e-3f) tris[ti].uv[k] = blendedUV;
                        }
                    }
                }
                mergedTris.push_back(ti);
            }
            for (uint32_t ti : verts[v].tris) {
                if (!tris[ti].alive) continue;
                for (int k = 0; k < 3; ++k) {
                    if (tris[ti].v[k] == v) {
                        tris[ti].v[k] = u;
                        if (foundSharedUV) {
                            float dv = std::abs(tris[ti].uv[k].x - uvV.x) + std::abs(tris[ti].uv[k].y - uvV.y);
                            if (dv < 1e-3f) tris[ti].uv[k] = blendedUV;
                        }
                    }
                }
                mergedTris.push_back(ti);
            }
            verts[u].tris = std::move(mergedTris);
            verts[v].tris.clear();

            // Re-evaluate all edges incident to u
            std::unordered_set<uint32_t> newNbs;
            for (uint32_t ti : verts[u].tris) {
                if (!tris[ti].alive) continue;
                for (int k = 0; k < 3; ++k) {
                    if (tris[ti].v[k] != u) newNbs.insert(tris[ti].v[k]);
                }
            }
            for (uint32_t w : newNbs) {
                Candidate nc{};
                if (evaluateEdge(u, w, nc)) heap.push(nc);
            }
        }

        // 5. Build clean output mesh from surviving triangles
        uint64_t nextID = 1;
        std::vector<PGVertexRecord> outVerts;
        std::vector<uint64_t> oldToNewID(verts.size(), 0);
        for (size_t i = 0; i < verts.size(); ++i) {
            if (!verts[i].alive) continue;
            uint64_t id = nextID++;
            oldToNewID[i] = id;
            outVerts.push_back({id, verts[i].pos, verts[i].mask});
        }

        std::vector<FaceSpec> outFaces;
        outFaces.reserve(liveTriCount);
        for (const auto& t : tris) {
            if (!t.alive) continue;
            uint64_t id0 = oldToNewID[t.v[0]];
            uint64_t id1 = oldToNewID[t.v[1]];
            uint64_t id2 = oldToNewID[t.v[2]];
            if (id0 == 0 || id1 == 0 || id2 == 0) continue;
            if (id0 == id1 || id1 == id2 || id2 == id0) continue;
            FaceSpec fs;
            fs.id = nextID++;
            fs.vertexIDs = {id0, id1, id2};
            fs.uvs = {t.uv[0], t.uv[1], t.uv[2]};
            fs.materialSlot = t.materialSlot;
            fs.flags = t.flags;
            outFaces.push_back(std::move(fs));
        }

        PGMeshOpaque* candidate = buildMeshFromSpecs(mesh->uuid, nextID, outVerts, outFaces, nullptr, true);
        return validateAndPublish(candidate, outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// C API: pg_mesh_auto_repair (V1.9 One-Click Mesh Auto-Repair)
// ============================================================================

PGStatus pg_mesh_auto_repair(
    PGMeshRef mesh,
    double weldTolerance,
    bool fillHoles,
    uint32_t maxHoleEdges,
    bool recalculateNormals,
    PGMeshRef* outMesh,
    PGMeshRepairReport* outReport,
    PGDiagnosticList* outDiagnostics
) {
    if (outMesh) *outMesh = nullptr;
    if (outReport) {
        *outReport = PGMeshRepairReport{0, 0, 0, 0, 0, 0, false, false};
    }
    if (!mesh || mesh->vertices.empty() || mesh->faces.empty()) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Null or empty mesh for auto-repair");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        PGMeshRepairReport rep{};
        double tol = (isFinite(weldTolerance) && weldTolerance > 0.0) ? weldTolerance : 1e-5;
        double tolSq = tol * tol;
        double cellSize = std::max(tol * 2.0, 1e-6);
        double invCell = 1.0 / cellSize;

        struct CellKey {
            int64_t x, y, z;
            bool operator==(const CellKey& o) const { return x == o.x && y == o.y && z == o.z; }
        };
        struct CellHash {
            size_t operator()(const CellKey& k) const {
                size_t h = std::hash<int64_t>{}(k.x);
                h ^= std::hash<int64_t>{}(k.y) + 0x9e3779b97f4a7c15ULL + (h << 6) + (h >> 2);
                h ^= std::hash<int64_t>{}(k.z) + 0x9e3779b97f4a7c15ULL + (h << 6) + (h >> 2);
                return h;
            }
        };

        // 1. Spatial-hash coincident vertex welding (deterministic lowest-index canonical)
        std::unordered_map<CellKey, std::vector<uint32_t>, CellHash> grid;
        std::vector<uint32_t> oldToCanonical(mesh->vertices.size(), 0);
        std::vector<PGVec3d> canonPositions;
        std::vector<float> canonMasks;
        canonPositions.reserve(mesh->vertices.size());
        canonMasks.reserve(mesh->vertices.size());

        for (uint32_t i = 0; i < mesh->vertices.size(); ++i) {
            const PGVec3d& p = mesh->vertices[i].position;
            int64_t cx = static_cast<int64_t>(std::floor(p.x * invCell));
            int64_t cy = static_cast<int64_t>(std::floor(p.y * invCell));
            int64_t cz = static_cast<int64_t>(std::floor(p.z * invCell));
            uint32_t found = UINT32_MAX;
            for (int64_t dz = -1; dz <= 1 && found == UINT32_MAX; ++dz) {
                for (int64_t dy = -1; dy <= 1 && found == UINT32_MAX; ++dy) {
                    for (int64_t dx = -1; dx <= 1 && found == UINT32_MAX; ++dx) {
                        auto it = grid.find(CellKey{cx + dx, cy + dy, cz + dz});
                        if (it == grid.end()) continue;
                        for (uint32_t ci : it->second) {
                            PGVec3d d = sub(p, canonPositions[ci]);
                            if (dot(d, d) <= tolSq) {
                                found = ci;
                                break;
                            }
                        }
                    }
                }
            }
            if (found != UINT32_MAX) {
                oldToCanonical[i] = found;
                rep.weldedVertices++;
            } else {
                uint32_t ci = static_cast<uint32_t>(canonPositions.size());
                canonPositions.push_back(p);
                canonMasks.push_back(mesh->vertices[i].mask);
                oldToCanonical[i] = ci;
                grid[CellKey{cx, cy, cz}].push_back(ci);
            }
        }

        // 2. Clean faces: remove collapsed edges, zero-area slivers, and duplicate faces
        struct CleanFace {
            std::vector<uint32_t> verts;
            std::vector<PGVec2f> uvs;
            uint32_t materialSlot{0};
            uint32_t flags{0};
        };
        std::vector<CleanFace> cleanFaces;
        cleanFaces.reserve(mesh->faces.size());

        struct FaceSetHash {
            size_t operator()(const std::vector<uint32_t>& v) const {
                size_t h = v.size();
                for (uint32_t x : v) {
                    h ^= std::hash<uint32_t>{}(x) + 0x9e3779b9 + (h << 6) + (h >> 2);
                }
                return h;
            }
        };
        std::unordered_set<std::vector<uint32_t>, FaceSetHash> seenFaceSets;

        for (const auto& f : mesh->faces) {
            if (f.cornerCount < 3 || static_cast<size_t>(f.cornerStart) + f.cornerCount > mesh->corners.size()) {
                rep.removedDegenerateFaces++;
                continue;
            }
            std::vector<uint32_t> fVerts;
            std::vector<PGVec2f> fUVs;
            fVerts.reserve(f.cornerCount);
            fUVs.reserve(f.cornerCount);
            bool validLookup = true;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                const auto& c = mesh->corners[f.cornerStart + k];
                auto vit = mesh->vertIndex.find(c.vertexID);
                if (vit == mesh->vertIndex.end()) { validLookup = false; break; }
                uint32_t cv = oldToCanonical[vit->second];
                if (!fVerts.empty() && fVerts.back() == cv) continue;
                fVerts.push_back(cv);
                fUVs.push_back(c.uv);
            }
            if (!validLookup) {
                rep.removedDegenerateFaces++;
                continue;
            }
            while (fVerts.size() > 1 && fVerts.front() == fVerts.back()) {
                fVerts.pop_back();
                fUVs.pop_back();
            }
            // Reject faces with repeated non-adjacent vertices or < 3 unique vertices
            std::vector<uint32_t> sortedV = fVerts;
            std::sort(sortedV.begin(), sortedV.end());
            auto uniqEnd = std::unique(sortedV.begin(), sortedV.end());
            if (static_cast<size_t>(uniqEnd - sortedV.begin()) != fVerts.size() || fVerts.size() < 3) {
                rep.removedDegenerateFaces++;
                continue;
            }

            std::vector<PGVec3d> pts;
            pts.reserve(fVerts.size());
            for (uint32_t vi : fVerts) pts.push_back(canonPositions[vi]);
            PGVec3d fn = computeNewellNormal(pts);
            if (lengthSq(fn) < 0.25 || computePolygonArea(pts, fn) < 1e-12) {
                rep.removedDegenerateFaces++;
                continue;
            }
            if (!seenFaceSets.insert(sortedV).second) {
                rep.removedDuplicateFaces++;
                continue;
            }

            CleanFace cf;
            cf.verts = std::move(fVerts);
            cf.uvs = std::move(fUVs);
            cf.materialSlot = f.materialSlot;
            cf.flags = f.flags;
            cleanFaces.push_back(std::move(cf));
        }

        if (cleanFaces.empty()) {
            DiagBuilder db;
            db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, 0, "Auto-repair found no valid non-degenerate faces");
            db.flush(outDiagnostics);
            return PG_ERR_DEGENERATE_GEOMETRY;
        }

        // 3. Optional open boundary loop hole capping (for loops of length 3..maxHoleEdges)
        if (fillHoles && maxHoleEdges >= 3) {
            auto dirKey = [](uint32_t a, uint32_t b) -> uint64_t {
                return (static_cast<uint64_t>(a) << 32) | static_cast<uint64_t>(b);
            };
            std::unordered_map<uint64_t, uint32_t> dirEdgeCount;
            dirEdgeCount.reserve(cleanFaces.size() * 4);
            for (const auto& cf : cleanFaces) {
                size_t n = cf.verts.size();
                for (size_t k = 0; k < n; ++k) {
                    uint32_t a = cf.verts[k];
                    uint32_t b = cf.verts[(k + 1) % n];
                    dirEdgeCount[dirKey(a, b)]++;
                }
            }

            // Boundary half-edges (a -> b) lack an opposite (b -> a).
            // The hole cap traverses the reversed directed edge (b -> a) so winding matches neighbors!
            std::unordered_map<uint32_t, std::vector<uint32_t>> nextBoundary;
            for (const auto& [dk, cnt] : dirEdgeCount) {
                if (cnt != 1) continue;
                uint32_t a = static_cast<uint32_t>(dk >> 32);
                uint32_t b = static_cast<uint32_t>(dk & 0xFFFFFFFFu);
                if (dirEdgeCount.find(dirKey(b, a)) == dirEdgeCount.end()) {
                    nextBoundary[b].push_back(a);
                }
            }

            std::unordered_set<uint64_t> visitedHoleEdges;
            std::vector<uint32_t> sortedStarts;
            sortedStarts.reserve(nextBoundary.size());
            for (const auto& [u, _] : nextBoundary) sortedStarts.push_back(u);
            std::sort(sortedStarts.begin(), sortedStarts.end());

            for (uint32_t startU : sortedStarts) {
                const auto& outs = nextBoundary[startU];
                if (outs.size() != 1) continue;
                uint32_t nextV = outs[0];
                if (visitedHoleEdges.count(dirKey(startU, nextV))) continue;

                std::vector<uint32_t> loop;
                loop.push_back(startU);
                uint32_t curr = nextV;
                bool closed = false;
                while (loop.size() <= maxHoleEdges) {
                    if (curr == startU) {
                        closed = true;
                        break;
                    }
                    auto it = nextBoundary.find(curr);
                    if (it == nextBoundary.end() || it->second.size() != 1) break;
                    uint32_t nxt = it->second[0];
                    if (visitedHoleEdges.count(dirKey(curr, nxt))) break;
                    loop.push_back(curr);
                    curr = nxt;
                }

                if (!closed || loop.size() < 3 || loop.size() > maxHoleEdges) continue;
                for (size_t k = 0; k < loop.size(); ++k) {
                    visitedHoleEdges.insert(dirKey(loop[k], loop[(k + 1) % loop.size()]));
                }

                if (loop.size() == 3) {
                    CleanFace cap;
                    cap.verts = {loop[0], loop[1], loop[2]};
                    cap.uvs = {{0, 0}, {1, 0}, {0.5f, 1}};
                    cleanFaces.push_back(std::move(cap));
                    rep.filledHoles++;
                } else {
                    // Add centroid vertex + fan triangles (always planar-safe & manifold)
                    PGVec3d centroid{0, 0, 0};
                    for (uint32_t vi : loop) centroid = add(centroid, canonPositions[vi]);
                    centroid = mul(centroid, 1.0 / static_cast<double>(loop.size()));
                    uint32_t cIdx = static_cast<uint32_t>(canonPositions.size());
                    canonPositions.push_back(centroid);
                    canonMasks.push_back(0.0f);
                    for (size_t k = 0; k < loop.size(); ++k) {
                        uint32_t u = loop[k];
                        uint32_t v = loop[(k + 1) % loop.size()];
                        CleanFace tri;
                        tri.verts = {u, v, cIdx};
                        tri.uvs = {{0, 0}, {1, 0}, {0.5f, 0.5f}};
                        cleanFaces.push_back(std::move(tri));
                    }
                    rep.filledHoles++;
                }
            }
        }

        // 4. Compact referenced vertices & build half-edge mesh
        std::vector<uint8_t> usedVert(canonPositions.size(), 0);
        for (const auto& cf : cleanFaces) {
            for (uint32_t vi : cf.verts) usedVert[vi] = 1;
        }
        uint64_t nextID = std::max<uint64_t>(mesh->nextID, 1);
        std::vector<PGVertexRecord> outVerts;
        std::vector<uint64_t> canonToID(canonPositions.size(), 0);
        for (size_t i = 0; i < canonPositions.size(); ++i) {
            if (!usedVert[i]) continue;
            uint64_t id = nextID++;
            canonToID[i] = id;
            outVerts.push_back({id, canonPositions[i], canonMasks[i]});
        }

        std::vector<FaceSpec> outFaces;
        outFaces.reserve(cleanFaces.size());
        for (const auto& cf : cleanFaces) {
            FaceSpec fs;
            fs.id = nextID++;
            fs.materialSlot = cf.materialSlot;
            fs.flags = cf.flags;
            fs.vertexIDs.reserve(cf.verts.size());
            for (uint32_t vi : cf.verts) fs.vertexIDs.push_back(canonToID[vi]);
            fs.uvs = cf.uvs;
            outFaces.push_back(std::move(fs));
        }

        PGMeshOpaque* built = buildMeshFromSpecs(mesh->uuid, nextID, outVerts, outFaces, nullptr, true);
        if (!built) {
            DiagBuilder db;
            db.add(PG_ERR_NON_MANIFOLD, PG_DOMAIN_FACE, 0, "Auto-repair could not construct manifold mesh");
            db.flush(outDiagnostics);
            return PG_ERR_NON_MANIFOLD;
        }

        PGMeshRef published = nullptr;
        PGStatus pubSt = validateAndPublish(built, &published, outDiagnostics);
        if (pubSt != PG_OK || !published) {
            return pubSt;
        }

        // 5. Optional consistent outward normal orientation
        if (recalculateNormals && !published->readOnlyPreview) {
            std::vector<PGVec3d> normalsBefore(published->faces.size());
            for (size_t fi = 0; fi < published->faces.size(); ++fi) {
                const auto& f = published->faces[fi];
                std::vector<PGVec3d> pts;
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    auto vit = published->vertIndex.find(published->corners[f.cornerStart + k].vertexID);
                    if (vit != published->vertIndex.end()) pts.push_back(published->vertices[vit->second].position);
                }
                normalsBefore[fi] = computeNewellNormal(pts);
            }
            PGMeshRef oriented = nullptr;
            PGStatus normSt = pg_mesh_recalculate_normals(published, true, &oriented, nullptr);
            if (normSt == PG_OK && oriented) {
                size_t countCheck = std::min(normalsBefore.size(), oriented->faces.size());
                for (size_t fi = 0; fi < countCheck; ++fi) {
                    const auto& f = oriented->faces[fi];
                    std::vector<PGVec3d> pts;
                    for (uint32_t k = 0; k < f.cornerCount; ++k) {
                        auto vit = oriented->vertIndex.find(oriented->corners[f.cornerStart + k].vertexID);
                        if (vit != oriented->vertIndex.end()) pts.push_back(oriented->vertices[vit->second].position);
                    }
                    PGVec3d nAfter = computeNewellNormal(pts);
                    if (dot(normalsBefore[fi], nAfter) < -0.25) {
                        rep.flippedFaces++;
                    }
                }
                pg_mesh_release(published);
                published = oriented;
            }
        }

        // 6. Final manifold & watertight telemetry
        uint32_t openEdges = 0;
        for (size_t ei = 0; ei < published->edgeCorners.size(); ++ei) {
            if (published->edgeCorners[ei].size() == 1) openEdges++;
        }
        rep.openBoundaryEdgesAfter = openEdges;
        rep.isManifoldAfter = !published->readOnlyPreview;
        rep.isWatertightAfter = rep.isManifoldAfter && (openEdges == 0);

        if (outReport) *outReport = rep;
        if (outMesh) *outMesh = published;
        else pg_mesh_release(published);
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
