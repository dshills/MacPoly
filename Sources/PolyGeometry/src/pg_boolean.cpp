#include "pg_layer_sources.hpp"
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
// Common Helpers for Bisect & CSG Boolean
// ============================================================================

bool checkBooleanEditable(PGMeshRef mesh, const char* name, PGDiagnosticList* outDiag) {
    if (!mesh) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, std::string("Null mesh: ") + name);
        db.flush(outDiag);
        return false;
    }
    if (mesh->readOnlyPreview) {
        DiagBuilder db;
        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0,
               std::string("Read-only preview mesh cannot be modified: ") + name);
        db.flush(outDiag);
        return false;
    }
    return true;
}

// Bridge a hole loop into an outer 2D CCW loop using a visible diagonal, producing a single
// simple polygon loop (with vertex IDs tracked separately).
bool triangulateLoops2D(
    const std::vector<std::vector<uint64_t>>& loopsVertIDs,
    const std::vector<std::vector<Vec2d>>& loopsPts2D,
    std::vector<std::array<uint64_t, 3>>& outTris
) {
    outTris.clear();
    if (loopsVertIDs.empty()) return true;

    struct Loop2D {
        std::vector<uint64_t> ids;
        std::vector<Vec2d> pts;
        double area{0.0};
    };

    auto signedArea2 = [](const std::vector<Vec2d>& pts) -> double {
        double a = 0.0;
        size_t n = pts.size();
        for (size_t i = 0; i < n; ++i) {
            const auto& p = pts[i];
            const auto& q = pts[(i + 1) % n];
            a += p.x * q.y - q.x * p.y;
        }
        return a;
    };

    auto pointInPoly = [](const Vec2d& pt, const std::vector<Vec2d>& poly) -> bool {
        bool inside = false;
        size_t n = poly.size();
        for (size_t i = 0, j = n - 1; i < n; j = i++) {
            const auto& pi = poly[i];
            const auto& pj = poly[j];
            bool cond = ((pi.y > pt.y) != (pj.y > pt.y)) &&
                        (pt.x < (pj.x - pi.x) * (pt.y - pi.y) / (pj.y - pi.y + 1e-30) + pi.x);
            if (cond) inside = !inside;
        }
        return inside;
    };

    std::vector<Loop2D> outers;
    std::vector<Loop2D> holes;
    for (size_t i = 0; i < loopsVertIDs.size(); ++i) {
        if (loopsVertIDs[i].size() < 3) continue;
        Loop2D lp;
        lp.ids = loopsVertIDs[i];
        lp.pts = loopsPts2D[i];
        lp.area = signedArea2(lp.pts);
        if (std::abs(lp.area) < 1e-14) continue;
        if (lp.area > 0.0) outers.push_back(std::move(lp));
        else holes.push_back(std::move(lp));
    }

    // If all loops had negative area (e.g. inverted loop detection), treat largest as outer
    if (outers.empty() && !holes.empty()) {
        for (auto& h : holes) {
            std::reverse(h.ids.begin(), h.ids.end());
            std::reverse(h.pts.begin(), h.pts.end());
            h.area = -h.area;
            outers.push_back(std::move(h));
        }
        holes.clear();
    }

    // Assign each hole to the smallest enclosing outer loop
    std::vector<std::vector<size_t>> outerHoles(outers.size());
    for (size_t hi = 0; hi < holes.size(); ++hi) {
        size_t bestOuter = outers.size();
        double bestArea = std::numeric_limits<double>::infinity();
        const Vec2d& sample = holes[hi].pts[0];
        for (size_t oi = 0; oi < outers.size(); ++oi) {
            if (outers[oi].area < bestArea && pointInPoly(sample, outers[oi].pts)) {
                bestArea = outers[oi].area;
                bestOuter = oi;
            }
        }
        if (bestOuter < outers.size()) {
            outerHoles[bestOuter].push_back(hi);
        }
    }

    auto earClipLoop = [&](const std::vector<uint64_t>& ids, const std::vector<Vec2d>& pts) {
        size_t n = ids.size();
        if (n < 3) return;
        std::vector<size_t> poly(n);
        std::iota(poly.begin(), poly.end(), 0u);
        size_t guard = n * n + 32;
        constexpr double kEps = 1e-12;

        while (poly.size() > 3 && guard-- > 0) {
            size_t m = poly.size();
            size_t bestIdx = m;
            double bestScore = -1.0;

            for (size_t i = 0; i < m; ++i) {
                size_t iPrev = poly[(i + m - 1) % m];
                size_t iCurr = poly[i];
                size_t iNext = poly[(i + 1) % m];
                if (ids[iPrev] == ids[iCurr] || ids[iCurr] == ids[iNext] || ids[iPrev] == ids[iNext]) {
                    continue;
                }
                const Vec2d& a = pts[iPrev];
                const Vec2d& b = pts[iCurr];
                const Vec2d& c = pts[iNext];
                double cross2 = (b - a).cross(c - a);
                if (cross2 <= kEps) continue;

                bool containsOther = false;
                for (size_t k = 0; k < m; ++k) {
                    size_t idx = poly[k];
                    if (ids[idx] == ids[iPrev] || ids[idx] == ids[iCurr] || ids[idx] == ids[iNext]) continue;
                    if (pointInTriangle2D(pts[idx], a, b, c, 1e-12)) {
                        containsOther = true;
                        break;
                    }
                }
                if (containsOther) continue;

                double perim = (b - a).length() + (c - b).length() + (a - c).length();
                double score = (perim > 1e-15) ? (cross2 / (perim * perim)) : 0.0;
                if (bestIdx == m || score > bestScore + 1e-14) {
                    bestScore = score;
                    bestIdx = i;
                }
            }

            if (bestIdx < m) {
                size_t iPrev = poly[(bestIdx + m - 1) % m];
                size_t iCurr = poly[bestIdx];
                size_t iNext = poly[(bestIdx + 1) % m];
                outTris.push_back({ids[iPrev], ids[iCurr], ids[iNext]});
                poly.erase(poly.begin() + static_cast<ptrdiff_t>(bestIdx));
            } else {
                // Relax collinearity epsilon
                bool clipped = false;
                for (size_t i = 0; i < m; ++i) {
                    size_t iPrev = poly[(i + m - 1) % m];
                    size_t iCurr = poly[i];
                    size_t iNext = poly[(i + 1) % m];
                    if (ids[iPrev] == ids[iCurr] || ids[iCurr] == ids[iNext] || ids[iPrev] == ids[iNext]) {
                        poly.erase(poly.begin() + static_cast<ptrdiff_t>(i));
                        clipped = true;
                        break;
                    }
                    double cross2 = (pts[iCurr] - pts[iPrev]).cross(pts[iNext] - pts[iPrev]);
                    if (cross2 > -1e-12) {
                        if (cross2 > 1e-14) {
                            outTris.push_back({ids[iPrev], ids[iCurr], ids[iNext]});
                        }
                        poly.erase(poly.begin() + static_cast<ptrdiff_t>(i));
                        clipped = true;
                        break;
                    }
                }
                if (!clipped) break;
            }
        }
        if (poly.size() == 3) {
            uint64_t a = ids[poly[0]], b = ids[poly[1]], c = ids[poly[2]];
            if (a != b && b != c && a != c) {
                double cross2 = (pts[poly[1]] - pts[poly[0]]).cross(pts[poly[2]] - pts[poly[0]]);
                if (cross2 > 1e-14) {
                    outTris.push_back({a, b, c});
                }
            }
        }
    };

    for (size_t oi = 0; oi < outers.size(); ++oi) {
        std::vector<uint64_t> curIDs = outers[oi].ids;
        std::vector<Vec2d> curPts = outers[oi].pts;

        // Sort holes by rightmost X descending (Eberly bridge ordering)
        auto& hList = outerHoles[oi];
        std::vector<std::pair<double, size_t>> orderedHoles;
        for (size_t hi : hList) {
            double maxX = -std::numeric_limits<double>::infinity();
            for (const auto& p : holes[hi].pts) maxX = std::max(maxX, p.x);
            orderedHoles.push_back({maxX, hi});
        }
        std::sort(orderedHoles.begin(), orderedHoles.end(), [](const auto& a, const auto& b) {
            return a.first > b.first;
        });

        for (const auto& [_, hi] : orderedHoles) {
            const auto& hIDs = holes[hi].ids;
            const auto& hPts = holes[hi].pts;
            size_t hMaxIdx = 0;
            for (size_t k = 1; k < hPts.size(); ++k) {
                if (hPts[k].x > hPts[hMaxIdx].x) hMaxIdx = k;
            }
            const Vec2d M = hPts[hMaxIdx];

            // Find closest visible vertex on curPts
            size_t bestO = curPts.size();
            double bestDistSq = std::numeric_limits<double>::infinity();
            size_t m = curPts.size();
            for (size_t k = 0; k < m; ++k) {
                const Vec2d& P = curPts[k];
                double d2 = (P - M).lengthSq();
                if (d2 >= bestDistSq) continue;
                // Check segment M-P doesn't cross any edge of curPts or hPts
                bool blocked = false;
                for (size_t e = 0; e < m && !blocked; ++e) {
                    size_t e1 = (e + 1) % m;
                    if (e == k || e1 == k) continue;
                    if (segmentsIntersect2D(M, P, curPts[e], curPts[e1], 1e-10)) blocked = true;
                }
                for (size_t e = 0; e < hPts.size() && !blocked; ++e) {
                    size_t e1 = (e + 1) % hPts.size();
                    if (e == hMaxIdx || e1 == hMaxIdx) continue;
                    if (segmentsIntersect2D(M, P, hPts[e], hPts[e1], 1e-10)) blocked = true;
                }
                if (!blocked) {
                    bestDistSq = d2;
                    bestO = k;
                }
            }
            if (bestO == curPts.size()) {
                // Fallback: nearest vertex
                for (size_t k = 0; k < m; ++k) {
                    double d2 = (curPts[k] - M).lengthSq();
                    if (d2 < bestDistSq) { bestDistSq = d2; bestO = k; }
                }
            }
            if (bestO < curPts.size()) {
                std::vector<uint64_t> mergedIDs;
                std::vector<Vec2d> mergedPts;
                mergedIDs.reserve(curIDs.size() + hIDs.size() + 2);
                mergedPts.reserve(curPts.size() + hPts.size() + 2);

                for (size_t k = 0; k <= bestO; ++k) {
                    mergedIDs.push_back(curIDs[k]);
                    mergedPts.push_back(curPts[k]);
                }
                for (size_t k = 0; k < hIDs.size(); ++k) {
                    size_t idx = (hMaxIdx + k) % hIDs.size();
                    mergedIDs.push_back(hIDs[idx]);
                    mergedPts.push_back(hPts[idx]);
                }
                mergedIDs.push_back(hIDs[hMaxIdx]);
                mergedPts.push_back(hPts[hMaxIdx]);
                for (size_t k = bestO; k < curIDs.size(); ++k) {
                    mergedIDs.push_back(curIDs[k]);
                    mergedPts.push_back(curPts[k]);
                }
                curIDs = std::move(mergedIDs);
                curPts = std::move(mergedPts);
            }
        }

        earClipLoop(curIDs, curPts);
    }

    return true;
}

// ============================================================================
// Exact CSG Boolean Helpers
// ============================================================================

struct SpatialVertexPool {
    double weldEps{1e-7};
    double cellSize{1e-5};
    std::vector<PGVertexRecord> verts;
    uint64_t nextID{1};

    struct GridKey {
        int64_t x, y, z;
        bool operator==(const GridKey& o) const { return x == o.x && y == o.y && z == o.z; }
    };
    struct GridKeyHash {
        size_t operator()(const GridKey& k) const noexcept {
            uint64_t h = static_cast<uint64_t>(k.x) * 73856093ULL ^
                         static_cast<uint64_t>(k.y) * 19349663ULL ^
                         static_cast<uint64_t>(k.z) * 83492791ULL;
            return static_cast<size_t>(h);
        }
    };

    std::unordered_map<GridKey, std::vector<uint32_t>, GridKeyHash> grid;

    explicit SpatialVertexPool(double eps)
        : weldEps(eps), cellSize(std::max(eps * 4.0, 1e-6)) {}

    uint32_t addOrFind(const PGVec3d& p, float mask = 0.0f) {
        int64_t gx = static_cast<int64_t>(std::floor(p.x / cellSize));
        int64_t gy = static_cast<int64_t>(std::floor(p.y / cellSize));
        int64_t gz = static_cast<int64_t>(std::floor(p.z / cellSize));
        double epsSq = weldEps * weldEps;

        uint32_t bestIdx = kInvalidIdx;
        double bestD2 = epsSq;

        for (int64_t dx = -1; dx <= 1; ++dx) {
            for (int64_t dy = -1; dy <= 1; ++dy) {
                for (int64_t dz = -1; dz <= 1; ++dz) {
                    auto it = grid.find({gx + dx, gy + dy, gz + dz});
                    if (it == grid.end()) continue;
                    for (uint32_t idx : it->second) {
                        double d2 = distSq(verts[idx].position, p);
                        if (d2 <= bestD2) {
                            bestD2 = d2;
                            bestIdx = idx;
                        }
                    }
                }
            }
        }
        if (bestIdx != kInvalidIdx) return bestIdx;

        uint32_t idx = static_cast<uint32_t>(verts.size());
        verts.push_back({nextID++, p, mask});
        grid[{gx, gy, gz}].push_back(idx);
        return idx;
    }
};

struct CSGTri {
    uint32_t v[3]; // indices into SpatialVertexPool
    PGVec2f uv[3];
    uint32_t corner[3];                 // the corners of the whole triangle it was cut from
    std::array<float, 3> weight[3];     // where each point lies between them
    uint32_t materialSlot{0};
    uint32_t flags{0};
    PGVec3d normal{0, 1, 0};
    AABB3d bounds;
    PGVec3d centroid{0, 0, 0};
};

// Lightweight BVH over CSGTri array
class CSGBVH {
public:
    struct Node {
        AABB3d bounds;
        uint32_t left{0};
        uint32_t right{0};
        uint32_t first{0};
        uint32_t count{0};
        bool isLeaf() const { return count > 0; }
    };

    void build(const std::vector<CSGTri>& tris) {
        nodes_.clear();
        indices_.resize(tris.size());
        std::iota(indices_.begin(), indices_.end(), 0u);
        if (tris.empty()) return;
        nodes_.reserve(tris.size() * 2);
        buildNode(tris, 0, static_cast<uint32_t>(tris.size()));
    }

    void queryAABB(const AABB3d& box, double eps, std::vector<uint32_t>& out) const {
        out.clear();
        if (nodes_.empty()) return;
        queryNode(0, box, eps, out);
    }

    // Count ray-triangle intersections along ray (orig, dir) using Möller-Trumbore
    int countRayHits(
        const std::vector<CSGTri>& tris,
        const std::vector<PGVertexRecord>& verts,
        const PGVec3d& orig,
        const PGVec3d& dir,
        bool& outAmbiguous
    ) const {
        outAmbiguous = false;
        if (nodes_.empty()) return 0;
        PGVec3d invDir{
            std::abs(dir.x) > 1e-18 ? 1.0 / dir.x : 1e30,
            std::abs(dir.y) > 1e-18 ? 1.0 / dir.y : 1e30,
            std::abs(dir.z) > 1e-18 ? 1.0 / dir.z : 1e30
        };
        int hits = 0;
        std::vector<uint32_t> stack;
        stack.reserve(64);
        stack.push_back(0);
        constexpr double kInf = std::numeric_limits<double>::infinity();

        while (!stack.empty()) {
            uint32_t ni = stack.back();
            stack.pop_back();
            const auto& node = nodes_[ni];
            if (!node.bounds.intersectRay(orig, invDir, 0.0, kInf)) continue;
            if (node.isLeaf()) {
                for (uint32_t i = node.first; i < node.first + node.count; ++i) {
                    const auto& tr = tris[indices_[i]];
                    const auto& p0 = verts[tr.v[0]].position;
                    const auto& p1 = verts[tr.v[1]].position;
                    const auto& p2 = verts[tr.v[2]].position;
                    PGVec3d e1 = sub(p1, p0);
                    PGVec3d e2 = sub(p2, p0);
                    PGVec3d pvec = cross(dir, e2);
                    double det = dot(e1, pvec);
                    if (std::abs(det) < 1e-12) continue;
                    double invDet = 1.0 / det;
                    PGVec3d tvec = sub(orig, p0);
                    double u = dot(tvec, pvec) * invDet;
                    if (u < -1e-7 || u > 1.0 + 1e-7) continue;
                    PGVec3d qvec = cross(tvec, e1);
                    double v = dot(dir, qvec) * invDet;
                    if (v < -1e-7 || u + v > 1.0 + 1e-7) continue;
                    double t = dot(e2, qvec) * invDet;
                    if (t > 1e-9) {
                        if (u < 1e-5 || v < 1e-5 || u + v > 1.0 - 1e-5) {
                            outAmbiguous = true;
                        }
                        ++hits;
                    }
                }
            } else {
                stack.push_back(node.left);
                stack.push_back(node.right);
            }
        }
        return hits;
    }

private:
    uint32_t buildNode(const std::vector<CSGTri>& tris, uint32_t start, uint32_t count) {
        uint32_t ni = static_cast<uint32_t>(nodes_.size());
        nodes_.push_back(Node{});
        AABB3d box, cbox;
        for (uint32_t i = start; i < start + count; ++i) {
            const auto& tr = tris[indices_[i]];
            box.expand(tr.bounds);
            cbox.expand(tr.centroid);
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
        auto midIt = std::partition(indices_.begin() + start, indices_.begin() + start + count,
            [&](uint32_t idx) { return getCoord(tris[idx].centroid, axis) < split; });
        uint32_t mid = static_cast<uint32_t>(midIt - indices_.begin());
        if (mid == start || mid == start + count) {
            mid = start + count / 2;
            std::nth_element(indices_.begin() + start, indices_.begin() + mid, indices_.begin() + start + count,
                [&](uint32_t a, uint32_t b) { return getCoord(tris[a].centroid, axis) < getCoord(tris[b].centroid, axis); });
        }
        uint32_t l = buildNode(tris, start, mid - start);
        uint32_t r = buildNode(tris, mid, start + count - mid);
        nodes_[ni].left = l;
        nodes_[ni].right = r;
        nodes_[ni].count = 0;
        return ni;
    }

    void queryNode(uint32_t ni, const AABB3d& box, double eps, std::vector<uint32_t>& out) const {
        const auto& node = nodes_[ni];
        if (!node.bounds.overlaps(box, eps)) return;
        if (node.isLeaf()) {
            for (uint32_t i = node.first; i < node.first + node.count; ++i) {
                out.push_back(indices_[i]);
            }
        } else {
            queryNode(node.left, box, eps, out);
            queryNode(node.right, box, eps, out);
        }
    }

    std::vector<Node> nodes_;
    std::vector<uint32_t> indices_;
};

// Exact solid-angle generalized winding number (Jacobson et al. 2013)
double computeGeneralizedWindingNumber(
    const PGVec3d& q,
    const std::vector<CSGTri>& tris,
    const std::vector<PGVertexRecord>& verts
) {
    double totalOmega = 0.0;
    for (const auto& tr : tris) {
        PGVec3d a = sub(verts[tr.v[0]].position, q);
        PGVec3d b = sub(verts[tr.v[1]].position, q);
        PGVec3d c = sub(verts[tr.v[2]].position, q);
        double la = length(a);
        double lb = length(b);
        double lc = length(c);
        if (la < 1e-14 || lb < 1e-14 || lc < 1e-14) continue;
        double num = dot(a, cross(b, c));
        double den = la * lb * lc + dot(a, b) * lc + dot(b, c) * la + dot(c, a) * lb;
        totalOmega += 2.0 * std::atan2(num, den);
    }
    return totalOmega / (4.0 * kPi);
}

enum class TriClass {
    Outside,
    Inside,
    CoplanarSame,
    CoplanarOpp
};

// Closest point on triangle & barycentrics
double pointToTriangleDistSq(
    const PGVec3d& p,
    const PGVec3d& a, const PGVec3d& b, const PGVec3d& c,
    PGVec3d& outClosest
) {
    PGVec3d ab = sub(b, a);
    PGVec3d ac = sub(c, a);
    PGVec3d ap = sub(p, a);
    double d1 = dot(ab, ap);
    double d2 = dot(ac, ap);
    if (d1 <= 0.0 && d2 <= 0.0) { outClosest = a; return distSq(p, a); }

    PGVec3d bp = sub(p, b);
    double d3 = dot(ab, bp);
    double d4 = dot(ac, bp);
    if (d3 >= 0.0 && d4 <= d3) { outClosest = b; return distSq(p, b); }

    double vc = d1 * d4 - d3 * d2;
    if (vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0) {
        double v = d1 / (d1 - d3);
        outClosest = add(a, mul(ab, v));
        return distSq(p, outClosest);
    }

    PGVec3d cp = sub(p, c);
    double d5 = dot(ab, cp);
    double d6 = dot(ac, cp);
    if (d6 >= 0.0 && d5 <= d6) { outClosest = c; return distSq(p, c); }

    double vb = d5 * d2 - d1 * d6;
    if (vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0) {
        double w = d2 / (d2 - d6);
        outClosest = add(a, mul(ac, w));
        return distSq(p, outClosest);
    }

    double va = d3 * d6 - d5 * d4;
    if (va <= 0.0 && (d4 - d3) >= 0.0 && (d5 - d6) >= 0.0) {
        double w = (d4 - d3) / ((d4 - d3) + (d5 - d6));
        outClosest = add(b, mul(sub(c, b), w));
        return distSq(p, outClosest);
    }

    double denom = 1.0 / (va + vb + vc);
    double v = vb * denom;
    double w = vc * denom;
    outClosest = add(a, add(mul(ab, v), mul(ac, w)));
    return distSq(p, outClosest);
}

TriClass classifyPointAgainstMesh(
    const PGVec3d& p,
    const PGVec3d& nSelf,
    const std::vector<CSGTri>& otherTris,
    const CSGBVH& otherBVH,
    const std::vector<PGVertexRecord>& verts,
    double coplanarEps
) {
    // 1. Check coplanarity against nearby triangles of other mesh
    AABB3d qBox;
    qBox.min = sub(p, {coplanarEps, coplanarEps, coplanarEps});
    qBox.max = add(p, {coplanarEps, coplanarEps, coplanarEps});
    std::vector<uint32_t> cands;
    otherBVH.queryAABB(qBox, coplanarEps, cands);
    double bestD2 = coplanarEps * coplanarEps;
    uint32_t bestTri = kInvalidIdx;
    for (uint32_t ti : cands) {
        const auto& tr = otherTris[ti];
        PGVec3d cl;
        double d2 = pointToTriangleDistSq(p, verts[tr.v[0]].position, verts[tr.v[1]].position, verts[tr.v[2]].position, cl);
        if (d2 <= bestD2) {
            bestD2 = d2;
            bestTri = ti;
        }
    }
    if (bestTri != kInvalidIdx) {
        double nd = dot(nSelf, otherTris[bestTri].normal);
        if (std::abs(nd) > 0.5) {
            return (nd > 0.0) ? TriClass::CoplanarSame : TriClass::CoplanarOpp;
        }
    }

    // 2. Fast exact classification: direct solid angle for small/medium meshes,
    //    multi-ray BVH parity with solid-angle tiebreaker for large meshes.
    if (otherTris.size() <= 1024) {
        double w = computeGeneralizedWindingNumber(p, otherTris, verts);
        return (w > 0.5) ? TriClass::Inside : TriClass::Outside;
    }

    static const PGVec3d dirs[3] = {
        normalize({0.8731, 0.3412, 0.3489}),
        normalize({-0.4127, 0.8219, -0.3924}),
        normalize({0.2519, -0.4712, 0.8453})
    };
    int insideVotes = 0;
    bool anyAmbig = false;
    for (int r = 0; r < 3; ++r) {
        bool ambig = false;
        int hits = otherBVH.countRayHits(otherTris, verts, p, dirs[r], ambig);
        if (ambig) anyAmbig = true;
        if (hits & 1) ++insideVotes;
    }
    if (!anyAmbig && (insideVotes == 0 || insideVotes == 3)) {
        return (insideVotes == 3) ? TriClass::Inside : TriClass::Outside;
    }
    double w = computeGeneralizedWindingNumber(p, otherTris, verts);
    return (w > 0.5) ? TriClass::Inside : TriClass::Outside;
}

// Compute 3D segment intersection between a triangle (v0,v1,v2) and plane (pOrig, pNorm).
// Returns number of unique intersection points (0, 1, or 2) in outPts.
int intersectTriangleWithPlane(
    const PGVec3d v[3],
    const PGVec3d& pOrig,
    const PGVec3d& pNorm,
    double eps,
    PGVec3d outPts[2]
) {
    double d[3];
    for (int i = 0; i < 3; ++i) {
        d[i] = dot(sub(v[i], pOrig), pNorm);
        if (std::abs(d[i]) <= eps) d[i] = 0.0;
    }
    if ((d[0] > 0.0 && d[1] > 0.0 && d[2] > 0.0) ||
        (d[0] < 0.0 && d[1] < 0.0 && d[2] < 0.0)) {
        return 0;
    }

    std::vector<PGVec3d> pts;
    pts.reserve(4);
    auto addUnique = [&](const PGVec3d& p) {
        for (const auto& q : pts) {
            if (distSq(p, q) <= eps * eps * 4.0) return;
        }
        pts.push_back(p);
    };

    for (int i = 0; i < 3; ++i) {
        if (d[i] == 0.0) addUnique(v[i]);
    }
    for (int i = 0; i < 3; ++i) {
        int j = (i + 1) % 3;
        if ((d[i] > 0.0 && d[j] < 0.0) || (d[i] < 0.0 && d[j] > 0.0)) {
            double t = d[i] / (d[i] - d[j]);
            addUnique(lerp(v[i], v[j], t));
        }
    }
    if (pts.empty()) return 0;
    if (pts.size() == 1) {
        outPts[0] = pts[0];
        return 1;
    }
    // Keep the two most distant points
    double maxD2 = -1.0;
    for (size_t i = 0; i < pts.size(); ++i) {
        for (size_t j = i + 1; j < pts.size(); ++j) {
            double d2 = distSq(pts[i], pts[j]);
            if (d2 > maxD2) {
                maxD2 = d2;
                outPts[0] = pts[i];
                outPts[1] = pts[j];
            }
        }
    }
    return 2;
}

// Clip a 2D segment (p0, p1) against a CCW 2D triangle (a, b, c).
bool clipSegmentToTriangle2D(
    const Vec2d& p0, const Vec2d& p1,
    const Vec2d tri[3],
    double eps,
    double& outT0, double& outT1
) {
    double tMin = 0.0, tMax = 1.0;
    Vec2d d = p1 - p0;
    for (int i = 0; i < 3; ++i) {
        Vec2d e = tri[(i + 1) % 3] - tri[i];
        // Inside half-space: e.cross(x - tri[i]) >= -eps
        double num = e.cross(p0 - tri[i]);
        double den = e.cross(d);
        if (std::abs(den) < 1e-14) {
            if (num < -eps) return false;
        } else if (den > 0.0) {
            double t = -num / den;
            tMin = std::max(tMin, t);
        } else {
            double t = -num / den;
            tMax = std::min(tMax, t);
        }
        if (tMin > tMax + 1e-10) return false;
    }
    if (tMax - tMin <= 1e-9) return false;
    outT0 = std::clamp(tMin, 0.0, 1.0);
    outT1 = std::clamp(tMax, 0.0, 1.0);
    return outT1 - outT0 > 1e-9;
}

// Compute exact intersection segment(s) between two 3D triangles.
// Non-coplanar: adds at most 1 shared segment to both outSegsA and outSegsB.
// Coplanar: clips B's edges into A (outSegsA) and A's edges into B (outSegsB).
void computeTrianglePairSegments(
    const PGVec3d a[3], const PGVec3d& na,
    const PGVec3d b[3], const PGVec3d& nb,
    double eps,
    std::vector<std::pair<PGVec3d, PGVec3d>>& outSegsA,
    std::vector<std::pair<PGVec3d, PGVec3d>>& outSegsB
) {
    // Check coplanarity
    double daMax = 0.0;
    for (int i = 0; i < 3; ++i) {
        daMax = std::max(daMax, std::abs(dot(sub(b[i], a[0]), na)));
    }
    double nDot = std::abs(dot(na, nb));
    if (daMax <= eps * 10.0 && nDot > 1.0 - 1e-6) {
        int uAxis = 0, vAxis = 1;
        double signFlip = 1.0;
        buildProjectionBasis(na, uAxis, vAxis, signFlip);
        Vec2d a2[3], b2[3];
        for (int i = 0; i < 3; ++i) {
            a2[i] = project2D(a[i], uAxis, vAxis, signFlip);
            b2[i] = project2D(b[i], uAxis, vAxis, signFlip);
        }
        // Ensure both 2D triangles are CCW for clipping
        double areaA = (a2[1] - a2[0]).cross(a2[2] - a2[0]);
        Vec2d aCCW[3] = {a2[0], a2[1], a2[2]};
        if (areaA < 0.0) std::swap(aCCW[1], aCCW[2]);
        double areaB = (b2[1] - b2[0]).cross(b2[2] - b2[0]);
        Vec2d bCCW[3] = {b2[0], b2[1], b2[2]};
        if (areaB < 0.0) std::swap(bCCW[1], bCCW[2]);

        for (int e = 0; e < 3; ++e) {
            int e1 = (e + 1) % 3;
            double t0 = 0.0, t1 = 1.0;
            if (clipSegmentToTriangle2D(b2[e], b2[e1], aCCW, eps * 4.0, t0, t1)) {
                PGVec3d p0 = lerp(b[e], b[e1], t0);
                PGVec3d p1 = lerp(b[e], b[e1], t1);
                if (dist(p0, p1) > eps * 2.0) {
                    outSegsA.push_back({p0, p1});
                    outSegsB.push_back({p0, p1});
                }
            }
            if (clipSegmentToTriangle2D(a2[e], a2[e1], bCCW, eps * 4.0, t0, t1)) {
                PGVec3d p0 = lerp(a[e], a[e1], t0);
                PGVec3d p1 = lerp(a[e], a[e1], t1);
                if (dist(p0, p1) > eps * 2.0) {
                    outSegsB.push_back({p0, p1});
                    outSegsA.push_back({p0, p1});
                }
            }
        }
        return;
    }

    // Non-coplanar: intersect A with plane(B) and B with plane(A)
    PGVec3d segA[2], segB[2];
    int nA = intersectTriangleWithPlane(a, b[0], nb, eps, segA);
    if (nA < 2) return;
    int nB = intersectTriangleWithPlane(b, a[0], na, eps, segB);
    if (nB < 2) return;

    PGVec3d lineDir = normalize(cross(na, nb));
    if (lengthSq(lineDir) < 0.5) return;
    PGVec3d lineOrig = segA[0];

    double a0 = dot(sub(segA[0], lineOrig), lineDir);
    double a1 = dot(sub(segA[1], lineOrig), lineDir);
    if (a0 > a1) std::swap(a0, a1);

    double b0 = dot(sub(segB[0], lineOrig), lineDir);
    double b1 = dot(sub(segB[1], lineOrig), lineDir);
    if (b0 > b1) std::swap(b0, b1);

    double lo = std::max(a0, b0);
    double hi = std::min(a1, b1);
    if (hi - lo <= eps * 2.0) return;

    // Pick exact endpoints on the line (using exact endpoint from whichever interval bounds it)
    auto pickEndpoint = [&](double t) -> PGVec3d {
        if (std::abs(t - dot(sub(segA[0], lineOrig), lineDir)) <= eps) return segA[0];
        if (std::abs(t - dot(sub(segA[1], lineOrig), lineDir)) <= eps) return segA[1];
        if (std::abs(t - dot(sub(segB[0], lineOrig), lineDir)) <= eps) return segB[0];
        if (std::abs(t - dot(sub(segB[1], lineOrig), lineDir)) <= eps) return segB[1];
        return add(lineOrig, mul(lineDir, t));
    };

    PGVec3d pLo = pickEndpoint(lo);
    PGVec3d pHi = pickEndpoint(hi);
    if (dist(pLo, pHi) <= eps * 2.0) return;

    outSegsA.push_back({pLo, pHi});
    outSegsB.push_back({pLo, pHi});
}

// Point-to-segment distance in 2D
double pointToSegmentDist2D(const Vec2d& p, const Vec2d& a, const Vec2d& b, double& outT) {
    Vec2d ab = b - a;
    double l2 = ab.lengthSq();
    if (l2 <= 1e-24) { outT = 0.0; return (p - a).length(); }
    outT = std::clamp((p - a).dot(ab) / l2, 0.0, 1.0);
    Vec2d proj = a + ab * outT;
    return (p - proj).length();
}

// Compute barycentric coordinates of 2D point p in triangle (a, b, c)
void computeBarycentric2D(const Vec2d& p, const Vec2d& a, const Vec2d& b, const Vec2d& c,
                          double& w0, double& w1, double& w2) {
    Vec2d v0 = b - a;
    Vec2d v1 = c - a;
    Vec2d v2 = p - a;
    double den = v0.cross(v1);
    if (std::abs(den) < 1e-24) {
        w0 = 1.0; w1 = 0.0; w2 = 0.0;
        return;
    }
    double inv = 1.0 / den;
    w1 = v2.cross(v1) * inv;
    w2 = v0.cross(v2) * inv;
    w0 = 1.0 - w1 - w2;
}

// Subdivide a single CSGTri using constrained 2D triangulation (planar segment arrangement +
// incremental point insertion + constraint edge recovery via cavity ear-clipping).
void subdivideTriangleWithConstraints(
    const CSGTri& tri,
    const std::vector<std::pair<uint32_t, uint32_t>>& constraintSegs,
    const std::vector<uint32_t>& extraVerts,
    SpatialVertexPool& pool,
    std::vector<CSGTri>& outSubTris
) {
    if (constraintSegs.empty() && extraVerts.empty()) {
        outSubTris.push_back(tri);
        return;
    }

    int uAxis = 0, vAxis = 1;
    double signFlip = 1.0;
    buildProjectionBasis(tri.normal, uAxis, vAxis, signFlip);

    auto proj = [&](const PGVec3d& p) -> Vec2d {
        return project2D(p, uAxis, vAxis, signFlip);
    };

    const PGVec3d pA = pool.verts[tri.v[0]].position;
    const PGVec3d pB = pool.verts[tri.v[1]].position;
    const PGVec3d pC = pool.verts[tri.v[2]].position;
    Vec2d t2[3] = {proj(pA), proj(pB), proj(pC)};
    bool flip2D = ((t2[1] - t2[0]).cross(t2[2] - t2[0]) < 0.0);
    auto to2D = [&](const PGVec3d& p) -> Vec2d {
        Vec2d q = proj(p);
        if (flip2D) q.x = -q.x;
        return q;
    };
    t2[0] = to2D(pA);
    t2[1] = to2D(pB);
    t2[2] = to2D(pC);

    double triArea2D = (t2[1] - t2[0]).cross(t2[2] - t2[0]);
    if (triArea2D <= 1e-16) {
        outSubTris.push_back(tri);
        return;
    }

    // Local vertex table: maps local index -> global vertex pool index
    std::vector<uint32_t> localToGlobal;
    std::vector<Vec2d> localPts;
    std::unordered_map<uint32_t, uint32_t> globalToLocal;

    auto addLocalVert = [&](uint32_t gIdx) -> uint32_t {
        auto it = globalToLocal.find(gIdx);
        if (it != globalToLocal.end()) return it->second;
        uint32_t li = static_cast<uint32_t>(localToGlobal.size());
        localToGlobal.push_back(gIdx);
        localPts.push_back(to2D(pool.verts[gIdx].position));
        globalToLocal[gIdx] = li;
        return li;
    };

    addLocalVert(tri.v[0]);
    addLocalVert(tri.v[1]);
    addLocalVert(tri.v[2]);

    // Collect raw constraint segments (including triangle boundary edges)
    std::vector<std::pair<uint32_t, uint32_t>> rawSegs;
    rawSegs.push_back({0, 1});
    rawSegs.push_back({1, 2});
    rawSegs.push_back({2, 0});
    for (const auto& seg : constraintSegs) {
        if (seg.first == seg.second) continue;
        uint32_t a = addLocalVert(seg.first);
        uint32_t b = addLocalVert(seg.second);
        if (a != b) rawSegs.push_back({a, b});
    }
    for (uint32_t gv : extraVerts) {
        addLocalVert(gv);
    }

    // 1. Planar arrangement: split all raw segments at pairwise 2D intersections & lying points
    double snapEps = std::max(pool.weldEps * 2.0, 1e-7);
    std::vector<std::vector<std::pair<double, uint32_t>>> segSplits(rawSegs.size());
    for (size_t i = 0; i < rawSegs.size(); ++i) {
        segSplits[i].push_back({0.0, rawSegs[i].first});
        segSplits[i].push_back({1.0, rawSegs[i].second});
    }

    // Add pairwise crossing points into pool & segSplits
    for (size_t i = 0; i < rawSegs.size(); ++i) {
        const Vec2d a0 = localPts[rawSegs[i].first];
        const Vec2d a1 = localPts[rawSegs[i].second];
        Vec2d da = a1 - a0;
        for (size_t j = i + 1; j < rawSegs.size(); ++j) {
            if (rawSegs[i].first == rawSegs[j].first || rawSegs[i].first == rawSegs[j].second ||
                rawSegs[i].second == rawSegs[j].first || rawSegs[i].second == rawSegs[j].second) {
                continue;
            }
            const Vec2d b0 = localPts[rawSegs[j].first];
            const Vec2d b1 = localPts[rawSegs[j].second];
            Vec2d db = b1 - b0;
            double denom = da.cross(db);
            if (std::abs(denom) <= 1e-14) continue;
            Vec2d diff = b0 - a0;
            double ta = diff.cross(db) / denom;
            double tb = diff.cross(da) / denom;
            if (ta > 1e-7 && ta < 1.0 - 1e-7 && tb > 1e-7 && tb < 1.0 - 1e-7) {
                Vec2d ip2 = a0 + da * ta;
                double w0, w1, w2;
                computeBarycentric2D(ip2, t2[0], t2[1], t2[2], w0, w1, w2);
                PGVec3d ip3 = add(add(mul(pA, w0), mul(pB, w1)), mul(pC, w2));
                uint32_t gIdx = pool.addOrFind(ip3);
                uint32_t lIdx = addLocalVert(gIdx);
                segSplits[i].push_back({ta, lIdx});
                segSplits[j].push_back({tb, lIdx});
            }
        }
    }

    // Snap any local vertex lying on any raw segment into that segment's split list
    for (size_t i = 0; i < rawSegs.size(); ++i) {
        const Vec2d a0 = localPts[rawSegs[i].first];
        const Vec2d a1 = localPts[rawSegs[i].second];
        for (uint32_t lv = 0; lv < localPts.size(); ++lv) {
            if (lv == rawSegs[i].first || lv == rawSegs[i].second) continue;
            double t = 0.0;
            double d = pointToSegmentDist2D(localPts[lv], a0, a1, t);
            if (d <= snapEps && t > 1e-6 && t < 1.0 - 1e-6) {
                segSplits[i].push_back({t, lv});
            }
        }
    }

    // Build deduplicated elementary constraint segments
    std::set<std::pair<uint32_t, uint32_t>> elemSegSet;
    for (size_t i = 0; i < rawSegs.size(); ++i) {
        auto& sp = segSplits[i];
        std::sort(sp.begin(), sp.end(), [](const auto& x, const auto& y) { return x.first < y.first; });
        for (size_t k = 0; k + 1 < sp.size(); ++k) {
            uint32_t u = sp[k].second;
            uint32_t v = sp[k + 1].second;
            if (u == v) continue;
            if (u > v) std::swap(u, v);
            elemSegSet.insert({u, v});
        }
    }

    // 2. Incremental triangulation starting from root triangle (0, 1, 2)
    struct Tri2D {
        uint32_t v[3];
        bool alive{true};
    };
    std::vector<Tri2D> tris;
    tris.push_back({{0, 1, 2}, true});

    auto triCross = [&](uint32_t a, uint32_t b, uint32_t c) -> double {
        return (localPts[b] - localPts[a]).cross(localPts[c] - localPts[a]);
    };

    // Insert every non-corner vertex lv >= 3
    for (uint32_t lv = 3; lv < localPts.size(); ++lv) {
        const Vec2d& p = localPts[lv];
        // Check if p lies on an edge of any alive triangle first
        int edgeHitTri = -1;
        int edgeHitK = -1;
        double bestEdgeDist = snapEps;

        for (size_t ti = 0; ti < tris.size(); ++ti) {
            if (!tris[ti].alive) continue;
            for (int k = 0; k < 3; ++k) {
                uint32_t a = tris[ti].v[k];
                uint32_t b = tris[ti].v[(k + 1) % 3];
                if (a == lv || b == lv) { edgeHitTri = -2; break; }
                double t = 0.0;
                double d = pointToSegmentDist2D(p, localPts[a], localPts[b], t);
                if (d < bestEdgeDist && t > 1e-6 && t < 1.0 - 1e-6) {
                    bestEdgeDist = d;
                    edgeHitTri = static_cast<int>(ti);
                    edgeHitK = k;
                }
            }
            if (edgeHitTri == -2) break;
        }
        if (edgeHitTri == -2) continue; // already inserted

        if (edgeHitTri >= 0) {
            uint32_t ea = tris[static_cast<size_t>(edgeHitTri)].v[edgeHitK];
            uint32_t eb = tris[static_cast<size_t>(edgeHitTri)].v[(edgeHitK + 1) % 3];
            // Split all alive triangles sharing edge (ea, eb)
            size_t curSize = tris.size();
            for (size_t ti = 0; ti < curSize; ++ti) {
                if (!tris[ti].alive) continue;
                for (int k = 0; k < 3; ++k) {
                    uint32_t u = tris[ti].v[k];
                    uint32_t v = tris[ti].v[(k + 1) % 3];
                    uint32_t w = tris[ti].v[(k + 2) % 3];
                    if ((u == ea && v == eb) || (u == eb && v == ea)) {
                        tris[ti].alive = false;
                        if (triCross(u, lv, w) > 1e-14) tris.push_back({{u, lv, w}, true});
                        if (triCross(lv, v, w) > 1e-14) tris.push_back({{lv, v, w}, true});
                        break;
                    }
                }
            }
            continue;
        }

        // Otherwise find triangle strictly containing p
        for (size_t ti = 0; ti < tris.size(); ++ti) {
            if (!tris[ti].alive) continue;
            uint32_t a = tris[ti].v[0], b = tris[ti].v[1], c = tris[ti].v[2];
            if (pointInTriangle2D(p, localPts[a], localPts[b], localPts[c], 1e-10)) {
                tris[ti].alive = false;
                if (triCross(a, b, lv) > 1e-14) tris.push_back({{a, b, lv}, true});
                if (triCross(b, c, lv) > 1e-14) tris.push_back({{b, c, lv}, true});
                if (triCross(c, a, lv) > 1e-14) tris.push_back({{c, a, lv}, true});
                break;
            }
        }
    }

    // 3. Enforce every elementary constraint segment (cu, cv) via cavity re-triangulation
    auto hasEdge = [&](uint32_t u, uint32_t v) -> bool {
        for (const auto& t : tris) {
            if (!t.alive) continue;
            for (int k = 0; k < 3; ++k) {
                uint32_t a = t.v[k], b = t.v[(k + 1) % 3];
                if ((a == u && b == v) || (a == v && b == u)) return true;
            }
        }
        return false;
    };

    auto strictCross = [&](const Vec2d& a, const Vec2d& b, const Vec2d& c, const Vec2d& d) -> bool {
        auto orient = [](const Vec2d& p, const Vec2d& q, const Vec2d& r) {
            return (q - p).cross(r - p);
        };
        double o1 = orient(a, b, c);
        double o2 = orient(a, b, d);
        double o3 = orient(c, d, a);
        double o4 = orient(c, d, b);
        constexpr double kE = 1e-12;
        return ((o1 > kE && o2 < -kE) || (o1 < -kE && o2 > kE)) &&
               ((o3 > kE && o4 < -kE) || (o3 < -kE && o4 > kE));
    };

    auto earClipLocalPoly = [&](std::vector<uint32_t> poly) {
        if (poly.size() < 3) return;
        // Verify CCW
        double area = 0.0;
        for (size_t i = 0; i < poly.size(); ++i) {
            const auto& p = localPts[poly[i]];
            const auto& q = localPts[poly[(i + 1) % poly.size()]];
            area += p.x * q.y - q.x * p.y;
        }
        if (area < 0.0) std::reverse(poly.begin(), poly.end());

        size_t guard = poly.size() * poly.size() + 16;
        while (poly.size() > 3 && guard-- > 0) {
            size_t m = poly.size();
            size_t bestIdx = m;
            double bestScore = -1.0;
            for (size_t i = 0; i < m; ++i) {
                uint32_t a = poly[(i + m - 1) % m];
                uint32_t b = poly[i];
                uint32_t c = poly[(i + 1) % m];
                double cr = triCross(a, b, c);
                if (cr <= 1e-13) continue;
                bool ok = true;
                for (size_t k = 0; k < m; ++k) {
                    uint32_t w = poly[k];
                    if (w == a || w == b || w == c) continue;
                    if (pointInTriangle2D(localPts[w], localPts[a], localPts[b], localPts[c], 1e-12)) {
                        ok = false; break;
                    }
                }
                if (!ok) continue;
                double per = (localPts[b] - localPts[a]).length() +
                             (localPts[c] - localPts[b]).length() +
                             (localPts[a] - localPts[c]).length();
                double sc = (per > 1e-15) ? (cr / (per * per)) : 0.0;
                if (bestIdx == m || sc > bestScore) { bestScore = sc; bestIdx = i; }
            }
            if (bestIdx < m) {
                uint32_t a = poly[(bestIdx + m - 1) % m];
                uint32_t b = poly[bestIdx];
                uint32_t c = poly[(bestIdx + 1) % m];
                tris.push_back({{a, b, c}, true});
                poly.erase(poly.begin() + static_cast<ptrdiff_t>(bestIdx));
            } else {
                // Fallback ear
                bool did = false;
                for (size_t i = 0; i < m; ++i) {
                    uint32_t a = poly[(i + m - 1) % m];
                    uint32_t b = poly[i];
                    uint32_t c = poly[(i + 1) % m];
                    if (triCross(a, b, c) > 1e-14) {
                        tris.push_back({{a, b, c}, true});
                        poly.erase(poly.begin() + static_cast<ptrdiff_t>(i));
                        did = true;
                        break;
                    }
                }
                if (!did) break;
            }
        }
        if (poly.size() == 3 && triCross(poly[0], poly[1], poly[2]) > 1e-14) {
            tris.push_back({{poly[0], poly[1], poly[2]}, true});
        }
    };

    for (const auto& [cu, cv] : elemSegSet) {
        if (hasEdge(cu, cv)) continue;
        // Find all alive triangles with an edge strictly crossing segment (cu, cv)
        std::vector<size_t> crossingTris;
        for (size_t ti = 0; ti < tris.size(); ++ti) {
            if (!tris[ti].alive) continue;
            bool crosses = false;
            for (int k = 0; k < 3; ++k) {
                uint32_t a = tris[ti].v[k];
                uint32_t b = tris[ti].v[(k + 1) % 3];
                if (a == cu || a == cv || b == cu || b == cv) continue;
                if (strictCross(localPts[cu], localPts[cv], localPts[a], localPts[b])) {
                    crosses = true;
                    break;
                }
            }
            if (crosses) crossingTris.push_back(ti);
        }
        if (crossingTris.empty()) continue;

        // Collect directed boundary edges of the cavity
        std::map<std::pair<uint32_t, uint32_t>, int> edgeCount;
        for (size_t ti : crossingTris) {
            tris[ti].alive = false;
            for (int k = 0; k < 3; ++k) {
                uint32_t a = tris[ti].v[k];
                uint32_t b = tris[ti].v[(k + 1) % 3];
                auto revIt = edgeCount.find({b, a});
                if (revIt != edgeCount.end() && revIt->second > 0) {
                    revIt->second--;
                    if (revIt->second == 0) edgeCount.erase(revIt);
                } else {
                    edgeCount[{a, b}]++;
                }
            }
        }
        // Trace boundary cycle of cavity
        std::unordered_map<uint32_t, uint32_t> nextOf;
        for (const auto& [e, cnt] : edgeCount) {
            if (cnt > 0) nextOf[e.first] = e.second;
        }
        if (nextOf.find(cu) == nextOf.end() || nextOf.find(cv) == nextOf.end()) {
            // Restore triangles if cavity disconnected
            for (size_t ti : crossingTris) tris[ti].alive = true;
            continue;
        }
        // Path 1: cu -> ... -> cv
        std::vector<uint32_t> poly1;
        uint32_t cur = cu;
        size_t guard = nextOf.size() + 4;
        while (guard-- > 0) {
            poly1.push_back(cur);
            if (cur == cv) break;
            auto it = nextOf.find(cur);
            if (it == nextOf.end()) break;
            cur = it->second;
        }
        // Path 2: cv -> ... -> cu
        std::vector<uint32_t> poly2;
        cur = cv;
        guard = nextOf.size() + 4;
        while (guard-- > 0) {
            poly2.push_back(cur);
            if (cur == cu) break;
            auto it = nextOf.find(cur);
            if (it == nextOf.end()) break;
            cur = it->second;
        }
        if (poly1.back() == cv && poly2.back() == cu) {
            earClipLocalPoly(poly1);
            earClipLocalPoly(poly2);
        } else {
            for (size_t ti : crossingTris) tris[ti].alive = true;
        }
    }

    // 4. Emit CSGTri for each surviving sub-triangle with interpolated UVs
    for (const auto& t : tris) {
        if (!t.alive) continue;
        uint32_t gv[3] = {
            localToGlobal[t.v[0]],
            localToGlobal[t.v[1]],
            localToGlobal[t.v[2]]
        };
        if (gv[0] == gv[1] || gv[1] == gv[2] || gv[2] == gv[0]) continue;
        const PGVec3d& q0 = pool.verts[gv[0]].position;
        const PGVec3d& q1 = pool.verts[gv[1]].position;
        const PGVec3d& q2 = pool.verts[gv[2]].position;
        PGVec3d n = cross(sub(q1, q0), sub(q2, q0));
        double area2 = length(n);
        if (area2 <= 1e-14) continue;
        // Preserve original triangle orientation!
        if (dot(n, tri.normal) < 0.0) {
            std::swap(gv[1], gv[2]);
            n = neg(n);
        }

        CSGTri st{};
        st.v[0] = gv[0];
        st.v[1] = gv[1];
        st.v[2] = gv[2];
        st.materialSlot = tri.materialSlot;
        st.flags = tri.flags;
        st.normal = mul(n, 1.0 / area2);
        for (int k = 0; k < 3; ++k) {
            double w0, w1, w2;
            Vec2d pk = to2D(pool.verts[gv[k]].position);
            computeBarycentric2D(pk, t2[0], t2[1], t2[2], w0, w1, w2);
            st.uv[k] = {
                static_cast<float>(w0 * tri.uv[0].x + w1 * tri.uv[1].x + w2 * tri.uv[2].x),
                static_cast<float>(w0 * tri.uv[0].y + w1 * tri.uv[1].y + w2 * tri.uv[2].y)
            };
            st.corner[k] = tri.corner[k];
            st.weight[k] = {float(w0), float(w1), float(w2)};
            st.bounds.expand(pool.verts[gv[k]].position);
        }
        st.centroid = mul(add(add(pool.verts[gv[0]].position,
                                  pool.verts[gv[1]].position),
                              pool.verts[gv[2]].position), 1.0 / 3.0);
        outSubTris.push_back(st);
    }
}

void extractMeshCSGTris(
    const PGMeshOpaque& mesh,
    const PGMat4d* transform,
    bool reverseWinding,
    SpatialVertexPool& pool,
    std::vector<CSGTri>& outTris
) {
    outTris.clear();
    std::vector<PGVec3d> fPts;
    std::vector<uint32_t> fPoolV;
    std::vector<PGVec2f> fUVs;
    std::vector<std::array<uint32_t, 3>> localTris;

    for (const auto& f : mesh.faces) {
        if (f.cornerCount < 3 || static_cast<size_t>(f.cornerStart) + f.cornerCount > mesh.corners.size()) continue;
        fPts.resize(f.cornerCount);
        fPoolV.resize(f.cornerCount);
        fUVs.resize(f.cornerCount);
        bool ok = true;
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            const auto& c = mesh.corners[f.cornerStart + k];
            auto vit = mesh.vertIndex.find(c.vertexID);
            if (vit == mesh.vertIndex.end()) { ok = false; break; }
            PGVec3d p = mesh.vertices[vit->second].position;
            if (transform) p = mat4TransformPoint(*transform, p);
            fPts[k] = p;
            fPoolV[k] = pool.addOrFind(p, mesh.vertices[vit->second].mask);
            fUVs[k] = c.uv;
        }
        if (!ok) continue;

        PGVec3d fn = computeNewellNormal(fPts);
        if (lengthSq(fn) < 0.5) continue;
        triangulateFaceLocal(fPts, fn, localTris);

        for (const auto& lt : localTris) {
            uint32_t v0 = fPoolV[lt[0]];
            uint32_t v1 = fPoolV[lt[1]];
            uint32_t v2 = fPoolV[lt[2]];
            PGVec2f uv0 = fUVs[lt[0]];
            PGVec2f uv1 = fUVs[lt[1]];
            PGVec2f uv2 = fUVs[lt[2]];
            uint32_t c1 = f.cornerStart + lt[1], c2 = f.cornerStart + lt[2];
            if (reverseWinding) {
                std::swap(v1, v2);
                std::swap(uv1, uv2);
                std::swap(c1, c2);
            }
            if (v0 == v1 || v1 == v2 || v2 == v0) continue;
            const PGVec3d& p0 = pool.verts[v0].position;
            const PGVec3d& p1 = pool.verts[v1].position;
            const PGVec3d& p2 = pool.verts[v2].position;
            PGVec3d n = cross(sub(p1, p0), sub(p2, p0));
            double l = length(n);
            if (l <= 1e-14) continue;

            CSGTri tr{};
            tr.v[0] = v0; tr.v[1] = v1; tr.v[2] = v2;
            tr.uv[0] = uv0; tr.uv[1] = uv1; tr.uv[2] = uv2;
            tr.corner[0] = f.cornerStart + lt[0]; tr.corner[1] = c1; tr.corner[2] = c2;
            tr.weight[0] = {1, 0, 0}; tr.weight[1] = {0, 1, 0}; tr.weight[2] = {0, 0, 1};
            tr.materialSlot = f.materialSlot;
            tr.flags = f.flags;
            tr.normal = mul(n, 1.0 / l);
            tr.bounds.expand(p0); tr.bounds.expand(p1); tr.bounds.expand(p2);
            tr.centroid = mul(add(add(p0, p1), p2), 1.0 / 3.0);
            outTris.push_back(tr);
        }
    }
}

} // namespace

// ============================================================================
// C API: pg_mesh_bisect
// ============================================================================

PGStatus pg_mesh_bisect(
    PGMeshRef mesh,
    PGVec3d planeOrigin,
    PGVec3d planeNormal,
    bool clearInner,
    bool clearOuter,
    bool fillCap,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (outMesh) *outMesh = nullptr;
    if (!checkBooleanEditable(mesh, "mesh", outDiagnostics)) return PG_ERR_INVALID_ARGUMENT;
    if (!isFinite(planeOrigin) || !isFinite(planeNormal)) {
        DiagBuilder db;
        db.add(PG_ERR_NONFINITE, PG_DOMAIN_FACE, 0, "Non-finite bisect plane parameters");
        db.flush(outDiagnostics);
        return PG_ERR_NONFINITE;
    }
    double nLen = length(planeNormal);
    if (nLen <= 1e-12) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Zero-length bisect plane normal");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    if (clearInner && clearOuter) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Cannot clear both inner and outer sides");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        PGVec3d n = mul(planeNormal, 1.0 / nLen);
        double diag = mesh->cachedBounds.valid
            ? length(sub(mesh->cachedBounds.max, mesh->cachedBounds.min))
            : 1.0;
        double planeEps = std::max(1e-7, diag * 1e-8);

        // Classify vertices relative to plane
        size_t nv = mesh->vertices.size();
        std::vector<double> vDist(nv, 0.0);
        std::vector<int8_t> vSide(nv, 0);
        for (size_t i = 0; i < nv; ++i) {
            double d = dot(sub(mesh->vertices[i].position, planeOrigin), n);
            vDist[i] = d;
            if (d > planeEps) vSide[i] = 1;
            else if (d < -planeEps) vSide[i] = -1;
            else { vSide[i] = 0; vDist[i] = 0.0; }
        }

        // Start vertex list from existing vertices; allocate split vertices cleanly
        std::vector<PGVertexRecord> outVerts = mesh->vertices;
        uint64_t nextID = std::max<uint64_t>(1, mesh->nextID);

        // Edge split cache: unordered edge (vA, vB) -> new vertex ID on plane
        std::unordered_map<EdgeKey, uint64_t, EdgeKeyHash> splitCache;

        auto getSplitVertex = [&](uint64_t idA, uint32_t idxA, uint64_t idB, uint32_t idxB, double& outT) -> uint64_t {
            double dA = vDist[idxA];
            double dB = vDist[idxB];
            double denom = dA - dB;
            outT = (std::abs(denom) > 1e-18) ? std::clamp(dA / denom, 1e-6, 1.0 - 1e-6) : 0.5;

            EdgeKey key(idA, idB);
            auto it = splitCache.find(key);
            if (it != splitCache.end()) return it->second;

            PGVec3d p = lerp(mesh->vertices[idxA].position, mesh->vertices[idxB].position, outT);
            // Snap strictly onto the plane
            double pd = dot(sub(p, planeOrigin), n);
            p = sub(p, mul(n, pd));
            float mask = mesh->vertices[idxA].mask +
                         static_cast<float>(outT) * (mesh->vertices[idxB].mask - mesh->vertices[idxA].mask);
            uint64_t newID = nextID++;
            outVerts.push_back({newID, p, mask});
            splitCache.emplace(key, newID);
            return newID;
        };

        std::vector<FaceSpec> outFaces;
        outFaces.reserve(mesh->faces.size() * 2);
        LayerSources sources(*mesh);
        std::unordered_map<uint64_t, uint32_t> around; // the colors a cap takes over
        auto addSource = [&](uint64_t vertex, uint32_t source) {
            sources.add(source);
            if (fillCap && mesh->layers) around.emplace(vertex, source);
        };

        struct PolyCorner {
            uint64_t vID;
            uint32_t origVIdx; // kInvalidIdx if newly created on plane
            int8_t side;
            PGVec2f uv;
            uint32_t source;
        };

        auto emitClippedPoly = [&](const std::vector<PolyCorner>& poly,
                                   uint32_t matSlot, uint32_t flags,
                                   int8_t keepSign) {
            std::vector<uint64_t> vids;
            std::vector<PGVec2f> uvs;
            std::vector<uint32_t> loops;
            size_t m = poly.size();
            vids.reserve(m + 2);
            uvs.reserve(m + 2);

            auto pushV = [&](uint64_t id, const PGVec2f& uv, uint32_t source) {
                if (!vids.empty() && vids.back() == id) return;
                vids.push_back(id);
                uvs.push_back(uv);
                loops.push_back(source);
            };

            for (size_t i = 0; i < m; ++i) {
                const auto& c0 = poly[i];
                const auto& c1 = poly[(i + 1) % m];
                bool in0 = (keepSign > 0) ? (c0.side >= 0) : (c0.side <= 0);

                if (in0) {
                    pushV(c0.vID, c0.uv, c0.source);
                }
                if ((c0.side > 0 && c1.side < 0) || (c0.side < 0 && c1.side > 0)) {
                    double t = 0.5;
                    uint64_t sID = getSplitVertex(c0.vID, c0.origVIdx, c1.vID, c1.origVIdx, t);
                    pushV(sID, lerpUV(c0.uv, c1.uv, t), sources.mix(c0.source, c1.source, t));
                }
            }
            if (vids.size() >= 2 && vids.front() == vids.back()) {
                vids.pop_back();
                uvs.pop_back();
                loops.pop_back();
            }
            if (vids.size() >= 3) {
                FaceSpec fs;
                fs.id = nextID++;
                for (size_t i = 0; i < vids.size(); ++i) addSource(vids[i], loops[i]);
                fs.vertexIDs = std::move(vids);
                fs.uvs = std::move(uvs);
                fs.materialSlot = matSlot;
                fs.flags = flags;
                outFaces.push_back(std::move(fs));
            }
        };

        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
            const auto& f = mesh->faces[fi];
            if (f.cornerCount < 3 || static_cast<size_t>(f.cornerStart) + f.cornerCount > mesh->corners.size()) continue;

            std::vector<PolyCorner> corners(f.cornerCount);
            bool hasPos = false, hasNeg = false;
            bool ok = true;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                const auto& c = mesh->corners[f.cornerStart + k];
                auto vit = mesh->vertIndex.find(c.vertexID);
                if (vit == mesh->vertIndex.end()) { ok = false; break; }
                int8_t s = vSide[vit->second];
                if (s > 0) hasPos = true;
                else if (s < 0) hasNeg = true;
                corners[k] = {c.vertexID, vit->second, s, c.uv, f.cornerStart + k};
            }
            if (!ok) continue;

            if (!hasPos && !hasNeg) {
                // Entire face lies on the bisect plane
                PGVec3d fn = pg_mesh_face_normal(mesh, f.id);
                bool facesOuter = (dot(fn, n) >= 0.0);
                bool keep = false;
                if (!clearInner && !clearOuter) keep = true;
                else if (clearInner && !clearOuter) keep = facesOuter;
                else if (clearOuter && !clearInner) keep = !facesOuter;
                if (keep) {
                    FaceSpec fs;
                    fs.id = nextID++;
                    fs.materialSlot = f.materialSlot;
                    fs.flags = f.flags;
                    for (const auto& c : corners) {
                        fs.vertexIDs.push_back(c.vID);
                        fs.uvs.push_back(c.uv);
                        addSource(c.vID, c.source);
                    }
                    outFaces.push_back(std::move(fs));
                }
                continue;
            }

            if (hasPos && !hasNeg) {
                if (!clearOuter) {
                    FaceSpec fs;
                    fs.id = nextID++;
                    fs.materialSlot = f.materialSlot;
                    fs.flags = f.flags;
                    for (const auto& c : corners) {
                        fs.vertexIDs.push_back(c.vID);
                        fs.uvs.push_back(c.uv);
                        addSource(c.vID, c.source);
                    }
                    outFaces.push_back(std::move(fs));
                }
                continue;
            }

            if (hasNeg && !hasPos) {
                if (!clearInner) {
                    FaceSpec fs;
                    fs.id = nextID++;
                    fs.materialSlot = f.materialSlot;
                    fs.flags = f.flags;
                    for (const auto& c : corners) {
                        fs.vertexIDs.push_back(c.vID);
                        fs.uvs.push_back(c.uv);
                        addSource(c.vID, c.source);
                    }
                    outFaces.push_back(std::move(fs));
                }
                continue;
            }

            // Face crosses the plane! Count sign transitions; if > 2 (concave multi-crossing), triangulate first.
            int transitions = 0;
            for (size_t i = 0; i < corners.size(); ++i) {
                int8_t s0 = corners[i].side;
                int8_t s1 = corners[(i + 1) % corners.size()].side;
                if ((s0 > 0 && s1 < 0) || (s0 < 0 && s1 > 0)) ++transitions;
            }
            if (corners.size() > 3 && transitions > 2) {
                std::vector<PGVec3d> fPts(corners.size());
                for (size_t k = 0; k < corners.size(); ++k) {
                    fPts[k] = mesh->vertices[corners[k].origVIdx].position;
                }
                PGVec3d fn = computeNewellNormal(fPts);
                std::vector<std::array<uint32_t, 3>> lTris;
                triangulateFaceLocal(fPts, fn, lTris);
                for (const auto& lt : lTris) {
                    std::vector<PolyCorner> tri = {corners[lt[0]], corners[lt[1]], corners[lt[2]]};
                    if (!clearOuter) emitClippedPoly(tri, f.materialSlot, f.flags, +1);
                    if (!clearInner) emitClippedPoly(tri, f.materialSlot, f.flags, -1);
                }
            } else {
                if (!clearOuter) emitClippedPoly(corners, f.materialSlot, f.flags, +1);
                if (!clearInner) emitClippedPoly(corners, f.materialSlot, f.flags, -1);
            }
        }

        // Fill cap along open boundary loops lying on the cut plane
        if (fillCap && (clearInner != clearOuter) && !outFaces.empty()) {
            // Map vertex ID -> position
            std::unordered_map<uint64_t, PGVec3d> vPos;
            vPos.reserve(outVerts.size());
            for (const auto& v : outVerts) vPos[v.id] = v.position;

            // Count undirected edges and remember directed half-edges
            std::unordered_map<EdgeKey, std::vector<std::pair<uint64_t, uint64_t>>, EdgeKeyHash> edgeHalfs;
            for (const auto& fs : outFaces) {
                size_t m = fs.vertexIDs.size();
                for (size_t k = 0; k < m; ++k) {
                    uint64_t a = fs.vertexIDs[k];
                    uint64_t b = fs.vertexIDs[(k + 1) % m];
                    edgeHalfs[EdgeKey(a, b)].push_back({a, b});
                }
            }

            // Collect reversed boundary half-edges lying on the cut plane
            double capEps = planeEps * 10.0;
            std::unordered_map<uint64_t, std::vector<uint64_t>> capAdj;
            for (const auto& [ek, halfs] : edgeHalfs) {
                if (halfs.size() != 1) continue;
                uint64_t a = halfs[0].first;
                uint64_t b = halfs[0].second;
                auto itA = vPos.find(a);
                auto itB = vPos.find(b);
                if (itA == vPos.end() || itB == vPos.end()) continue;
                if (std::abs(dot(sub(itA->second, planeOrigin), n)) <= capEps &&
                    std::abs(dot(sub(itB->second, planeOrigin), n)) <= capEps) {
                    // Cap needs reverse edge b -> a
                    capAdj[b].push_back(a);
                }
            }

            // Trace closed loops
            PGVec3d capN = clearInner ? neg(n) : n;
            int uAxis = 0, vAxis = 1;
            double signFlip = 1.0;
            buildProjectionBasis(capN, uAxis, vAxis, signFlip);

            std::vector<std::vector<uint64_t>> capLoopIDs;
            std::vector<std::vector<Vec2d>> capLoopPts;
            std::set<std::pair<uint64_t, uint64_t>> usedCapEdges;

            for (const auto& [startV, nexts] : capAdj) {
                for (uint64_t firstNext : nexts) {
                    if (usedCapEdges.count({startV, firstNext})) continue;
                    std::vector<uint64_t> loop;
                    loop.push_back(startV);
                    usedCapEdges.insert({startV, firstNext});
                    uint64_t cur = firstNext;
                    size_t guard = capAdj.size() + 4;
                    bool closed = false;
                    while (guard-- > 0) {
                        if (cur == startV) { closed = true; break; }
                        loop.push_back(cur);
                        auto it = capAdj.find(cur);
                        if (it == capAdj.end()) break;
                        uint64_t nxt = 0;
                        for (uint64_t cand : it->second) {
                            if (!usedCapEdges.count({cur, cand})) {
                                nxt = cand;
                                break;
                            }
                        }
                        if (nxt == 0) break;
                        usedCapEdges.insert({cur, nxt});
                        cur = nxt;
                    }
                    if (closed && loop.size() >= 3) {
                        std::vector<Vec2d> pts2(loop.size());
                        for (size_t k = 0; k < loop.size(); ++k) {
                            pts2[k] = project2D(vPos[loop[k]], uAxis, vAxis, signFlip);
                        }
                        capLoopIDs.push_back(std::move(loop));
                        capLoopPts.push_back(std::move(pts2));
                    }
                }
            }

            if (!capLoopIDs.empty()) {
                // Compute planar UV bounds for cap
                double minU = 1e30, maxU = -1e30, minV = 1e30, maxV = -1e30;
                for (const auto& pts : capLoopPts) {
                    for (const auto& p : pts) {
                        minU = std::min(minU, p.x); maxU = std::max(maxU, p.x);
                        minV = std::min(minV, p.y); maxV = std::max(maxV, p.y);
                    }
                }
                double invSpan = 1.0 / std::max(1e-9, std::max(maxU - minU, maxV - minV));

                std::vector<std::array<uint64_t, 3>> capTris;
                triangulateLoops2D(capLoopIDs, capLoopPts, capTris);
                for (const auto& t : capTris) {
                    const PGVec3d& p0 = vPos[t[0]];
                    const PGVec3d& p1 = vPos[t[1]];
                    const PGVec3d& p2 = vPos[t[2]];
                    PGVec3d tn = cross(sub(p1, p0), sub(p2, p0));
                    if (length(tn) <= 1e-14) continue;
                    std::array<uint64_t, 3> triIDs = t;
                    if (dot(tn, capN) < 0.0) std::swap(triIDs[1], triIDs[2]);

                    FaceSpec fs;
                    fs.id = nextID++;
                    fs.vertexIDs = {triIDs[0], triIDs[1], triIDs[2]};
                    for (int k = 0; k < 3; ++k) {
                        const auto it = around.find(triIDs[k]);
                        sources.add(it == around.end() ? LayerSources::kNone : LayerSources::colorOnly(it->second));
                        Vec2d q = project2D(vPos[triIDs[k]], uAxis, vAxis, signFlip);
                        fs.uvs.push_back({
                            static_cast<float>((q.x - minU) * invSpan),
                            static_cast<float>((q.y - minV) * invSpan)
                        });
                    }
                    outFaces.push_back(std::move(fs));
                }
            }
        }

        std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(
            mesh->uuid, nextID, outVerts, outFaces, nullptr, true
        ));
        sources.carry(*candidate);
        return validateAndPublish(candidate.release(), outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// C API: pg_mesh_boolean
// ============================================================================

PGStatus pg_mesh_boolean(
    PGMeshRef meshA,
    PGMeshRef meshB,
    PGMat4d bToATransform,
    PGBooleanOp op,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (outMesh) *outMesh = nullptr;
    if (!checkBooleanEditable(meshA, "meshA", outDiagnostics)) return PG_ERR_INVALID_ARGUMENT;
    if (!checkBooleanEditable(meshB, "meshB", outDiagnostics)) return PG_ERR_INVALID_ARGUMENT;
    if (!isFinite(bToATransform)) {
        DiagBuilder db;
        db.add(PG_ERR_NONFINITE, PG_DOMAIN_FACE, 0, "Non-finite bToATransform");
        db.flush(outDiagnostics);
        return PG_ERR_NONFINITE;
    }
    double det3 = mat4Det3(bToATransform);
    if (std::abs(det3) < 1e-12) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Singular bToATransform");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        // Compute combined scale for tolerances
        AABB3d combinedBounds;
        if (meshA->cachedBounds.valid) {
            combinedBounds.expand(meshA->cachedBounds.min);
            combinedBounds.expand(meshA->cachedBounds.max);
        }
        for (const auto& v : meshB->vertices) {
            combinedBounds.expand(mat4TransformPoint(bToATransform, v.position));
        }
        double diag = combinedBounds.valid() ? length(sub(combinedBounds.max, combinedBounds.min)) : 1.0;
        double weldEps = std::max(1e-7, diag * 1e-8);
        double coplanarEps = std::max(1e-6, diag * 1e-6);

        SpatialVertexPool pool(weldEps);

        std::vector<CSGTri> trisA, trisB;
        extractMeshCSGTris(*meshA, nullptr, false, pool, trisA);
        extractMeshCSGTris(*meshB, &bToATransform, det3 < 0.0, pool, trisB);

        if (trisA.empty() && trisB.empty()) {
            PGMeshOpaque* empty = buildMeshFromSpecs(meshA->uuid, 1, {}, {}, nullptr, true);
            return validateAndPublish(empty, outMesh, outDiagnostics);
        }

        CSGBVH bvhA, bvhB;
        bvhA.build(trisA);
        bvhB.build(trisB);

        // 1. Collect all triangle-triangle intersection segments
        std::vector<std::vector<std::pair<uint32_t, uint32_t>>> segsA(trisA.size());
        std::vector<std::vector<std::pair<uint32_t, uint32_t>>> segsB(trisB.size());

        std::vector<uint32_t> candB;
        std::vector<std::pair<PGVec3d, PGVec3d>> pairSegsA, pairSegsB;

        for (size_t ia = 0; ia < trisA.size(); ++ia) {
            const auto& ta = trisA[ia];
            bvhB.queryAABB(ta.bounds, weldEps * 8.0, candB);
            if (candB.empty()) continue;

            PGVec3d aPts[3] = {
                pool.verts[ta.v[0]].position,
                pool.verts[ta.v[1]].position,
                pool.verts[ta.v[2]].position
            };

            for (uint32_t ib : candB) {
                const auto& tb = trisB[ib];
                if (!ta.bounds.overlaps(tb.bounds, weldEps * 4.0)) continue;
                PGVec3d bPts[3] = {
                    pool.verts[tb.v[0]].position,
                    pool.verts[tb.v[1]].position,
                    pool.verts[tb.v[2]].position
                };
                pairSegsA.clear();
                pairSegsB.clear();
                computeTrianglePairSegments(aPts, ta.normal, bPts, tb.normal, weldEps, pairSegsA, pairSegsB);
                for (const auto& s : pairSegsA) {
                    uint32_t u = pool.addOrFind(s.first);
                    uint32_t v = pool.addOrFind(s.second);
                    if (u != v) segsA[ia].push_back({u, v});
                }
                for (const auto& s : pairSegsB) {
                    uint32_t u = pool.addOrFind(s.first);
                    uint32_t v = pool.addOrFind(s.second);
                    if (u != v) segsB[ib].push_back({u, v});
                }
            }
        }

        // 2. Propagate edge-lying split vertices across adjacent triangles in A and in B
        //    so shared edges NEVER suffer T-junctions!
        auto buildExtraVertsPerTri = [&](const std::vector<CSGTri>& tris,
                                         const std::vector<std::vector<std::pair<uint32_t, uint32_t>>>& segs) {
            std::unordered_map<EdgeKey, std::vector<uint32_t>, EdgeKeyHash> edgeSplits;
            auto pointOnSeg3D = [&](const PGVec3d& p, const PGVec3d& a, const PGVec3d& b) -> bool {
                PGVec3d ab = sub(b, a);
                double l2 = lengthSq(ab);
                if (l2 <= 1e-24) return false;
                double t = dot(sub(p, a), ab) / l2;
                if (t <= 1e-6 || t >= 1.0 - 1e-6) return false;
                PGVec3d proj = add(a, mul(ab, t));
                return distSq(p, proj) <= weldEps * weldEps * 9.0;
            };

            for (size_t ti = 0; ti < tris.size(); ++ti) {
                if (segs[ti].empty()) continue;
                const auto& tr = tris[ti];
                for (const auto& s : segs[ti]) {
                    uint32_t pts[2] = {s.first, s.second};
                    for (uint32_t pv : pts) {
                        for (int k = 0; k < 3; ++k) {
                            uint32_t eu = tr.v[k];
                            uint32_t ev = tr.v[(k + 1) % 3];
                            if (pv == eu || pv == ev) continue;
                            if (pointOnSeg3D(pool.verts[pv].position, pool.verts[eu].position, pool.verts[ev].position)) {
                                edgeSplits[EdgeKey(eu, ev)].push_back(pv);
                            }
                        }
                    }
                }
            }

            std::vector<std::vector<uint32_t>> extra(tris.size());
            for (size_t ti = 0; ti < tris.size(); ++ti) {
                const auto& tr = tris[ti];
                for (int k = 0; k < 3; ++k) {
                    EdgeKey ek(tr.v[k], tr.v[(k + 1) % 3]);
                    auto it = edgeSplits.find(ek);
                    if (it != edgeSplits.end()) {
                        for (uint32_t pv : it->second) {
                            extra[ti].push_back(pv);
                        }
                    }
                }
            }
            return extra;
        };

        auto extraA = buildExtraVertsPerTri(trisA, segsA);
        auto extraB = buildExtraVertsPerTri(trisB, segsB);

        // 3. Subdivide every intersected triangle cleanly into matching sub-triangles
        std::vector<CSGTri> subA, subB;
        subA.reserve(trisA.size() * 2);
        subB.reserve(trisB.size() * 2);
        for (size_t ia = 0; ia < trisA.size(); ++ia) {
            subdivideTriangleWithConstraints(trisA[ia], segsA[ia], extraA[ia], pool, subA);
        }
        for (size_t ib = 0; ib < trisB.size(); ++ib) {
            subdivideTriangleWithConstraints(trisB[ib], segsB[ib], extraB[ib], pool, subB);
        }

        // 4. Classify each sub-triangle against the opposite original solid
        std::vector<CSGTri> kept;
        kept.reserve(subA.size() + subB.size());

        for (const auto& t : subA) {
            TriClass cls = classifyPointAgainstMesh(t.centroid, t.normal, trisB, bvhB, pool.verts, coplanarEps);
            bool keep = false;
            switch (op) {
                case PG_BOOL_UNION:
                    keep = (cls == TriClass::Outside || cls == TriClass::CoplanarSame);
                    break;
                case PG_BOOL_DIFFERENCE:
                    keep = (cls == TriClass::Outside || cls == TriClass::CoplanarOpp);
                    break;
                case PG_BOOL_INTERSECTION:
                    keep = (cls == TriClass::Inside || cls == TriClass::CoplanarSame);
                    break;
            }
            if (keep) kept.push_back(t);
        }

        for (const auto& t : subB) {
            TriClass cls = classifyPointAgainstMesh(t.centroid, t.normal, trisA, bvhA, pool.verts, coplanarEps);
            bool keep = false;
            bool flip = false;
            switch (op) {
                case PG_BOOL_UNION:
                    keep = (cls == TriClass::Outside);
                    break;
                case PG_BOOL_DIFFERENCE:
                    keep = (cls == TriClass::Inside);
                    flip = true;
                    break;
                case PG_BOOL_INTERSECTION:
                    keep = (cls == TriClass::Inside);
                    break;
            }
            if (keep) {
                CSGTri outT = t;
                for (auto& corner : outT.corner) corner += uint32_t(meshA->corners.size());
                if (flip) {
                    std::swap(outT.v[1], outT.v[2]);
                    std::swap(outT.uv[1], outT.uv[2]);
                    std::swap(outT.weight[1], outT.weight[2]);
                    outT.normal = neg(outT.normal);
                }
                kept.push_back(outT);
            }
        }

        // 5. Deduplicate identical or mutually cancelling opposite faces & degenerate slivers
        double tol = std::max(1e-9, diag * 1e-10);
        double areaTol = tol * tol;

        struct SortedTri {
            uint32_t a, b, c;
            bool operator<(const SortedTri& o) const {
                if (a != o.a) return a < o.a;
                if (b != o.b) return b < o.b;
                return c < o.c;
            }
        };

        std::map<SortedTri, std::vector<size_t>> triGroups;
        for (size_t i = 0; i < kept.size(); ++i) {
            const auto& t = kept[i];
            if (t.v[0] == t.v[1] || t.v[1] == t.v[2] || t.v[2] == t.v[0]) continue;
            const auto& p0 = pool.verts[t.v[0]].position;
            const auto& p1 = pool.verts[t.v[1]].position;
            const auto& p2 = pool.verts[t.v[2]].position;
            double area = 0.5 * length(cross(sub(p1, p0), sub(p2, p0)));
            if (area < areaTol * 4.0) continue;
            if (dist(p0, p1) < tol * 2.0 || dist(p1, p2) < tol * 2.0 || dist(p2, p0) < tol * 2.0) continue;

            uint32_t s[3] = {t.v[0], t.v[1], t.v[2]};
            std::sort(s, s + 3);
            triGroups[{s[0], s[1], s[2]}].push_back(i);
        }

        // Joining lines up the maps of both meshes, with the corners of A first.
        std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)> joined(nullptr, pg_mesh_release);
        if (meshA->layers || meshB->layers) {
            PGMeshRef both = nullptr;
            const auto status = pg_mesh_join_meshes(meshA, meshB, mat4Identity(), 0, &both, nullptr, meshA->layers ? outDiagnostics : nullptr);
            joined.reset(both);
            if (status != PG_OK && meshA->layers) return status;
        }
        LayerSources sources(joined ? *joined : *meshA);

        std::vector<FaceSpec> faceSpecs;
        faceSpecs.reserve(triGroups.size());
        uint64_t nextFaceID = pool.nextID + 1;

        for (const auto& [st, idxs] : triGroups) {
            (void)st;
            // Cancel opposite-winding pairs; keep single surviving orientation if odd
            if (idxs.size() == 2) {
                const auto& t0 = kept[idxs[0]];
                const auto& t1 = kept[idxs[1]];
                if (dot(t0.normal, t1.normal) < 0.0) {
                    continue; // opposite faces cancel cleanly
                }
            }
            const auto& t = kept[idxs[0]];
            FaceSpec fs;
            fs.id = nextFaceID++;
            fs.vertexIDs = {pool.verts[t.v[0]].id, pool.verts[t.v[1]].id, pool.verts[t.v[2]].id};
            fs.uvs = {t.uv[0], t.uv[1], t.uv[2]};
            for (const auto& w : t.weight) sources.add(sources.inside(t.corner, w));
            fs.materialSlot = t.materialSlot;
            fs.flags = t.flags;
            faceSpecs.push_back(std::move(fs));
        }

        std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(
            meshA->uuid, nextFaceID, pool.verts, faceSpecs, nullptr, true
        ));
        sources.carry(*candidate);
        return validateAndPublish(candidate.release(), outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
