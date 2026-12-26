#include "pg_bake_internal.hpp"
#include "pg_cut_triangles.hpp"
#include "pg_layer_sources.hpp"
#include "pg_mesh_internal.hpp"
#include <cmath>
#include <cstdint>
#include <deque>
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
        : weldEps(eps), cellSize(eps * 4.0) {}

    uint32_t addOrFind(const PGVec3d& p, float mask = 0.0f) {
        const auto cell = [&](double x) {
            return static_cast<int64_t>(std::clamp(std::floor(x / cellSize), -0x1p62, 0x1p62));
        };
        double epsSq = weldEps * weldEps;

        uint32_t bestIdx = kInvalidIdx;
        double bestD2 = epsSq;

        // Only the cells that a point this near can lie in, mostly one.
        for (int64_t x = cell(p.x - weldEps); x <= cell(p.x + weldEps); ++x) {
            for (int64_t y = cell(p.y - weldEps); y <= cell(p.y + weldEps); ++y) {
                for (int64_t z = cell(p.z - weldEps); z <= cell(p.z + weldEps); ++z) {
                    auto it = grid.find({x, y, z});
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
        grid[{cell(p.x), cell(p.y), cell(p.z)}].push_back(idx);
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
        double size,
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
                    if (std::abs(det) < 1e-16 * size * size) continue;
                    double invDet = 1.0 / det;
                    PGVec3d tvec = sub(orig, p0);
                    double u = dot(tvec, pvec) * invDet;
                    if (u < -1e-7 || u > 1.0 + 1e-7) continue;
                    PGVec3d qvec = cross(tvec, e1);
                    double v = dot(dir, qvec) * invDet;
                    if (v < -1e-7 || u + v > 1.0 + 1e-7) continue;
                    double t = dot(e2, qvec) * invDet;
                    if (t > 1e-12 * size) {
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
        if (la == 0.0 || lb == 0.0 || lc == 0.0) continue;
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

double windingClass(const PGVec3d& p, const std::vector<CSGTri>& tris, const CSGBVH& bvh, const std::vector<PGVertexRecord>& verts, double size) {
    // Direct solid angle for small and medium meshes, rays with the solid angle as a tiebreaker for large ones.
    if (tris.size() > 1024) {
        static const PGVec3d dirs[3] = {
            normalize({0.8731, 0.3412, 0.3489}),
            normalize({-0.4127, 0.8219, -0.3924}),
            normalize({0.2519, -0.4712, 0.8453})
        };
        int insideVotes = 0;
        bool unsure = false;
        for (const auto& dir : dirs) {
            bool ambiguous = false;
            if (bvh.countRayHits(tris, verts, p, dir, size, ambiguous) & 1) ++insideVotes;
            unsure = unsure || ambiguous;
        }
        if (!unsure && (insideVotes == 0 || insideVotes == 3)) return insideVotes == 3 ? 1.0 : 0.0;
    }
    return computeGeneralizedWindingNumber(p, tris, verts);
}

// Barycentric coordinates of a 2D point in triangle (a, b, c)
void computeBarycentric2D(const Vec2d& p, const Vec2d& a, const Vec2d& b, const Vec2d& c, double& w0, double& w1, double& w2) {
    const Vec2d v0 = b - a, v1 = c - a, v2 = p - a;
    const double den = v0.cross(v1);
    if (den == 0.0) { w0 = 1.0; w1 = 0.0; w2 = 0.0; return; }
    w1 = v2.cross(v1) / den;
    w2 = v0.cross(v2) / den;
    w0 = 1.0 - w1 - w2;
}

/// All triangles of both meshes and the lines between them. A line is an edge of a mesh or a place where the meshes meet.
/// Every line has one list of the points on it, and all triangles that touch the line use that list, so no seam can open.
class CutLines {
public:
    CutLines(SpatialVertexPool& pool, const std::vector<CSGTri>& trisA, const std::vector<CSGTri>& trisB, double near)
        : pool_(pool), a_(trisA), b_(trisB), near_(near), of_(trisA.size() + trisB.size()), waiting_(of_.size(), 0), partners_(of_.size()) {}

    const CSGTri& tri(uint32_t t) const { return t < a_.size() ? a_[t] : b_[t - a_.size()]; }
    const std::vector<uint32_t>& partners(uint32_t t) const { return partners_[t]; }
    bool isCut(uint32_t t) const { return !of_[t].empty(); }

    /// Points that a thin triangle, which is left out, had on the edge of its neighbor.
    void addThin(uint32_t from, uint32_t to, uint32_t middle) { thin_.push_back({from, to, middle}); }

    /// Finds where two triangles meet. A point closer to the other plane than the tolerance lies in it, for both questions:
    /// where the triangles cross, and whether they lie in one plane.
    void meet(uint32_t ta, uint32_t tb) {
        const CSGTri &one = tri(ta), &two = tri(tb);
        double da[3], db[3];
        distances(one, two, da);
        if ((da[0] > 0 && da[1] > 0 && da[2] > 0) || (da[0] < 0 && da[1] < 0 && da[2] < 0)) return;
        distances(two, one, db);
        if ((db[0] > 0 && db[1] > 0 && db[2] > 0) || (db[0] < 0 && db[1] < 0 && db[2] < 0)) return;
        const bool flatA = da[0] == 0 && da[1] == 0 && da[2] == 0, flatB = db[0] == 0 && db[1] == 0 && db[2] == 0;
        if (flatA || flatB) {
            partners_[ta].push_back(tb);
            partners_[tb].push_back(ta);
            for (int k = 0; k < 3; ++k) {
                clipEdge(two.v[k], two.v[(k + 1) % 3], one, ta, tb);
                clipEdge(one.v[k], one.v[(k + 1) % 3], two, ta, tb);
            }
            return;
        }
        PGVec3d pa[2], pb[2];
        if (!crossing(one, da, pa) || !crossing(two, db, pb)) return;
        PGVec3d dir = cross(one.normal, two.normal);
        const double l = length(dir);
        if (l < 1e-300) return;
        dir = mul(dir, 1.0 / l);
        double a0 = dot(sub(pa[0], pb[0]), dir), a1 = dot(sub(pa[1], pb[0]), dir), b0 = 0.0, b1 = dot(sub(pb[1], pb[0]), dir);
        if (a0 > a1) { std::swap(a0, a1); std::swap(pa[0], pa[1]); }
        if (b0 > b1) { std::swap(b0, b1); std::swap(pb[0], pb[1]); }
        const double lo = std::max(a0, b0), hi = std::min(a1, b1);
        if (hi < lo) return;
        const uint32_t u = pool_.addOrFind(a0 >= b0 ? pa[0] : pb[0]), v = pool_.addOrFind(a1 <= b1 ? pa[1] : pb[1]);
        addCut(u, v, ta, tb);
    }

    /// Shares points between lines and triangles until nothing changes. False if that has no end: two lines that are nearly
    /// one can cross again after every new point, because each point bends them a little.
    bool settle() {
        most_ = pool_.verts.size() + pool_.verts.size() / 8 + 64;
        for (const auto& [from, to, middle] : thin_) {
            const uint32_t s = line(from, to);
            putOn(s, middle, kInvalidIdx);
        }
        for (uint32_t t = 0; t < of_.size(); ++t) if (!of_[t].empty()) wake(t);
        for (;;) {
            while (!queue_.empty()) {
                if (pool_.verts.size() > most_) return false;
                const uint32_t t = queue_.front();
                queue_.pop_front();
                waiting_[t] = 0;
                settle(t);
            }
            // A whole triangle beside a line that now has points on it needs them too.
            bool more = false;
            if (split_.empty()) return true;
            for (uint32_t t = 0; t < of_.size(); ++t) {
                if (!of_[t].empty()) continue;
                const auto& tr = tri(t);
                for (int k = 0; k < 3; ++k) {
                    if (!hasSplit(tr.v[k]) || !hasSplit(tr.v[(k + 1) % 3])) continue;
                    const auto it = index_.find(EdgeKey(tr.v[k], tr.v[(k + 1) % 3]));
                    if (it == index_.end() || lines_[it->second].on.empty()) continue;
                    ownEdges(t);
                    wake(t);
                    more = true;
                    break;
                }
            }
            if (!more) return true;
        }
    }

    /// Splits a triangle along its lines. Points are named as in the pool, and the pieces face the same way as the triangle.
    bool split(uint32_t t, std::vector<std::array<uint32_t, 3>>& pieces) {
        const auto& tr = tri(t);
        pieces.clear();
        points_.clear();
        for (uint32_t s : of_[t]) {
            points_.push_back(lines_[s].a);
            points_.push_back(lines_[s].b);
            points_.insert(points_.end(), lines_[s].on.begin(), lines_[s].on.end());
        }
        std::sort(points_.begin(), points_.end());
        points_.erase(std::unique(points_.begin(), points_.end()), points_.end());
        const auto local = [&](uint32_t v) { return uint32_t(std::lower_bound(points_.begin(), points_.end(), v) - points_.begin()); };
        flat_.clear();
        for (uint32_t v : points_) flat_.push_back(flatten(tr, v));
        ends_.clear();
        kinds_.clear();
        for (size_t i = 0; i < of_[t].size(); ++i) {
            const auto& s = lines_[of_[t][i]];
            uint32_t from = s.a;
            for (size_t k = 0; k <= s.on.size(); ++k) {
                const uint32_t to = k < s.on.size() ? s.on[k] : s.b;
                ends_.push_back({local(from), local(to)});
                kinds_.push_back(i < 3 ? CutTriangles::kBorder : CutTriangles::kCut);
                from = to;
            }
        }
        if (!triangles_.build(flat_, ends_, kinds_, pieces)) return false;
        for (auto& piece : pieces) for (auto& v : piece) v = points_[v];
        return true;
    }

    /// The pieces of all lines where the meshes meet. What lies on one side of them is all inside or all outside.
    std::unordered_set<EdgeKey, EdgeKeyHash> cuts() const {
        std::unordered_set<EdgeKey, EdgeKeyHash> all;
        for (const auto& s : lines_) {
            if (!s.cut) continue;
            uint32_t from = s.a;
            for (uint32_t to : s.on) { all.insert(EdgeKey(from, to)); from = to; }
            all.insert(EdgeKey(from, s.b));
        }
        return all;
    }

    Vec2d flatten(const CSGTri& tr, uint32_t v) const {
        int uAxis = 0, vAxis = 1;
        double sign = 1.0;
        buildProjectionBasis(tr.normal, uAxis, vAxis, sign);
        return project2D(pool_.verts[v].position, uAxis, vAxis, sign);
    }

private:
    struct Line {
        uint32_t a, b;
        bool cut = false;
        std::vector<uint32_t> on;    // from a to b
        std::vector<uint32_t> tris;
    };
    SpatialVertexPool& pool_;
    const std::vector<CSGTri>&a_, &b_;
    const double near_;
    size_t most_ = 0;
    std::vector<Line> lines_;
    std::unordered_map<EdgeKey, uint32_t, EdgeKeyHash> index_;
    std::vector<std::vector<uint32_t>> of_;  // the lines of each triangle, its own three edges first
    std::vector<uint8_t> waiting_;
    std::vector<std::vector<uint32_t>> partners_;  // triangles of the other mesh in the same plane
    std::vector<std::array<uint32_t, 3>> thin_;
    std::vector<uint8_t> split_;  // points at the end of a line with points on it
    std::deque<uint32_t> queue_;
    std::vector<uint32_t> points_;
    std::vector<Vec2d> flat_;
    std::vector<std::array<uint32_t, 2>> ends_;
    std::vector<uint8_t> kinds_;
    CutTriangles triangles_;

    const PGVec3d& at(uint32_t v) const { return pool_.verts[v].position; }
    bool hasSplit(uint32_t v) const { return v < split_.size() && split_[v]; }
    void wake(uint32_t t) { if (!waiting_[t]) { waiting_[t] = 1; queue_.push_back(t); } }

    void distances(const CSGTri& from, const CSGTri& to, double (&d)[3]) const {
        for (int k = 0; k < 3; ++k) {
            d[k] = dot(sub(at(from.v[k]), at(to.v[0])), to.normal);
            if (std::abs(d[k]) <= near_ || from.v[k] == to.v[0] || from.v[k] == to.v[1] || from.v[k] == to.v[2]) d[k] = 0.0;
        }
    }

    /// Always from the same end, so that both triangles at an edge find the same point.
    PGVec3d between(uint32_t u, uint32_t v, double du, double dv) const {
        if (u > v) { std::swap(u, v); std::swap(du, dv); }
        return lerp(at(u), at(v), du / (du - dv));
    }

    bool crossing(const CSGTri& tr, const double (&d)[3], PGVec3d (&out)[2]) const {
        int n = 0;
        for (int k = 0; k < 3 && n < 2; ++k) if (d[k] == 0.0) out[n++] = at(tr.v[k]);
        for (int k = 0; k < 3 && n < 2; ++k) {
            const int j = (k + 1) % 3;
            if ((d[k] > 0 && d[j] < 0) || (d[k] < 0 && d[j] > 0)) out[n++] = between(tr.v[k], tr.v[j], d[k], d[j]);
        }
        return n == 2;
    }

    /// The part of an edge that lies in a triangle of the same plane.
    void clipEdge(uint32_t u, uint32_t v, const CSGTri& in, uint32_t ta, uint32_t tb) {
        double from = 0.0, to = 1.0;
        for (int k = 0; k < 3; ++k) {
            const PGVec3d& p = at(in.v[k]);
            const PGVec3d side = normalize(cross(in.normal, sub(at(in.v[(k + 1) % 3]), p)));
            double du = dot(sub(at(u), p), side), dv = dot(sub(at(v), p), side);
            if (std::abs(du) <= near_) du = 0.0;
            if (std::abs(dv) <= near_) dv = 0.0;
            if (du <= 0 && dv <= 0 && (du < 0 || dv < 0)) return;
            if (du < 0) from = std::max(from, du / (du - dv));
            else if (dv < 0) to = std::min(to, du / (du - dv));
        }
        if (from >= to) return;
        const auto place = [&](double x) {
            return x <= 0.0 ? u : x >= 1.0 ? v : pool_.addOrFind(u < v ? lerp(at(u), at(v), x) : lerp(at(v), at(u), 1.0 - x));
        };
        const uint32_t first = place(from), second = place(to);
        addCut(first, second, ta, tb);
    }

    uint32_t line(uint32_t u, uint32_t v) {
        const auto [it, fresh] = index_.try_emplace(EdgeKey(u, v), uint32_t(lines_.size()));
        if (fresh) lines_.push_back({u, v, false, {}, {}});
        return it->second;
    }

    void attach(uint32_t s, uint32_t t) {
        if (std::find(of_[t].begin(), of_[t].end(), s) != of_[t].end()) return;
        of_[t].push_back(s);
        lines_[s].tris.push_back(t);
    }

    void ownEdges(uint32_t t) {
        if (!of_[t].empty()) return;
        const auto& tr = tri(t);
        for (int k = 0; k < 3; ++k) attach(line(tr.v[k], tr.v[(k + 1) % 3]), t);
    }

    void addCut(uint32_t u, uint32_t v, uint32_t ta, uint32_t tb) {
        if (u == v) return;
        const uint32_t s = line(u, v);
        lines_[s].cut = true;
        for (uint32_t t : {ta, tb}) { ownEdges(t); attach(s, t); }
    }

    bool isOn(const Line& s, uint32_t v) const { return v == s.a || v == s.b || std::find(s.on.begin(), s.on.end(), v) != s.on.end(); }

    bool putOn(uint32_t index, uint32_t v, uint32_t self) {
        Line& s = lines_[index];
        if (isOn(s, v)) return false;
        const PGVec3d along = sub(at(s.b), at(s.a));
        const auto place = [&](uint32_t p) { return dot(sub(at(p), at(s.a)), along); };
        const double x = place(v);
        if (x <= 0.0 || x >= dot(along, along)) return false;
        s.on.insert(std::upper_bound(s.on.begin(), s.on.end(), x, [&](double y, uint32_t p) { return y < place(p); }), v);
        if (split_.size() < pool_.verts.size()) split_.resize(pool_.verts.size(), 0);
        split_[s.a] = split_[s.b] = 1;
        for (uint32_t t : s.tris) if (t != self) wake(t);
        return true;
    }

    void settle(uint32_t t) {
        struct Piece { uint32_t line, a, b; Vec2d p, q, low, high; };
        std::vector<Piece> pieces;
        std::vector<uint32_t> points;
        for (int round = 0; round < 24 && pool_.verts.size() <= most_; ++round) {
            bool changed = false;
            points.clear();
            for (uint32_t s : of_[t]) {
                points.push_back(lines_[s].a);
                points.push_back(lines_[s].b);
                points.insert(points.end(), lines_[s].on.begin(), lines_[s].on.end());
            }
            std::sort(points.begin(), points.end());
            points.erase(std::unique(points.begin(), points.end()), points.end());
            // In order of x, so that a line only looks at the points beside it.
            std::sort(points.begin(), points.end(), [&](uint32_t a, uint32_t b) { return at(a).x != at(b).x ? at(a).x < at(b).x : a < b; });
            for (uint32_t s : of_[t]) {
                AABB3d box;
                box.expand(at(lines_[s].a));
                box.expand(at(lines_[s].b));
                const PGVec3d from = at(lines_[s].a), along = sub(at(lines_[s].b), from);
                const double l2 = dot(along, along);
                const auto begin = std::lower_bound(points.begin(), points.end(), box.min.x - near_, [&](uint32_t v, double x) { return at(v).x < x; });
                for (auto it = begin; it != points.end(); ++it) {
                    const uint32_t v = *it;
                    const PGVec3d& p = at(v);
                    if (p.x > box.max.x + near_) break;
                    if (p.y < box.min.y - near_ || p.y > box.max.y + near_ ||
                        p.z < box.min.z - near_ || p.z > box.max.z + near_) continue;
                    const PGVec3d d = sub(p, from);
                    const double x = dot(d, along) / l2;
                    if (x <= 0.0 || x >= 1.0 || lengthSq(sub(d, mul(along, x))) > near_ * near_) continue;
                    changed = putOn(s, v, t) || changed;
                }
            }
            pieces.clear();
            const auto& tr = tri(t);
            for (uint32_t s : of_[t]) {
                uint32_t a = lines_[s].a;
                for (size_t k = 0; k <= lines_[s].on.size(); ++k) {
                    const uint32_t b = k < lines_[s].on.size() ? lines_[s].on[k] : lines_[s].b;
                    const Vec2d p = flatten(tr, a), q = flatten(tr, b);
                    pieces.push_back({s, a, b, p, q, {std::min(p.x, q.x), std::min(p.y, q.y)}, {std::max(p.x, q.x), std::max(p.y, q.y)}});
                    a = b;
                }
            }
            std::sort(pieces.begin(), pieces.end(), [](const Piece& m, const Piece& n) {
                return m.low.x != n.low.x ? m.low.x < n.low.x : m.line != n.line ? m.line < n.line : m.a < n.a;
            });
            for (size_t i = 0; i < pieces.size(); ++i) {
                const Piece& m = pieces[i];
                for (size_t j = i + 1; j < pieces.size(); ++j) {
                    const Piece& n = pieces[j];
                    if (n.low.x > m.high.x) break;
                    if (m.high.y < n.low.y || n.high.y < m.low.y) continue;
                    if (m.line == n.line || m.a == n.a || m.a == n.b || m.b == n.a || m.b == n.b) continue;
                    const double na = sideOf(m.p, m.q, n.p), nb = sideOf(m.p, m.q, n.q);
                    if (!((na > 0 && nb < 0) || (na < 0 && nb > 0))) continue;
                    const double ma = sideOf(n.p, n.q, m.p), mb = sideOf(n.p, n.q, m.q);
                    if (!((ma > 0 && mb < 0) || (ma < 0 && mb > 0))) continue;
                    const uint32_t v = pool_.addOrFind(lerp(at(m.a), at(m.b), ma / (ma - mb)));
                    const uint32_t lineM = m.line, lineN = n.line;
                    changed = putOn(lineM, v, t) || changed;
                    changed = putOn(lineN, v, t) || changed;
                }
            }
            if (!changed) return;
        }
    }
};

void extractMeshCSGTris(
    const PGMeshOpaque& mesh,
    const PGMat4d* transform,
    bool reverseWinding,
    SpatialVertexPool& pool,
    std::vector<CSGTri>& outTris,
    std::vector<std::array<uint32_t, 3>>& outThin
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
            // A triangle thinner than the tolerance is a line. Its middle point goes onto the edge of the neighbor.
            const double e0 = dist(p0, p1), e1 = dist(p1, p2), e2 = dist(p2, p0), longest = std::max({e0, e1, e2});
            if (l <= pool.weldEps * longest) {
                if (longest == e0) outThin.push_back({v0, v1, v2});
                else if (longest == e1) outThin.push_back({v1, v2, v0});
                else outThin.push_back({v2, v0, v1});
                continue;
            }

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

namespace {
bool isClosed(const PGMeshOpaque& mesh);
}

static PGStatus bisectAtTolerance(
    PGMeshRef mesh,
    PGVec3d planeOrigin,
    PGVec3d planeNormal,
    bool clearInner,
    bool clearOuter,
    bool fillCap,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics,
    bool retry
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
        double planeEps = std::max(1e-7, diag * 1e-8) * (retry ? 10 : 1);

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
        // A near-coplanar cut can leave a sliver that cap triangulation discards.
        // Retry only a leaking cap on a closed source. Open sheets remain valid inputs.
        if (fillCap && clearInner != clearOuter && !candidate->faces.empty() &&
            !isClosed(*candidate) && isClosed(*mesh)) {
            if (!retry) {
                return bisectAtTolerance(mesh, planeOrigin, planeNormal, clearInner, clearOuter,
                                         fillCap, outMesh, outDiagnostics, true);
            }
            DiagBuilder db;
            db.add(PG_ERR_NON_MANIFOLD, PG_DOMAIN_FACE, 0,
                   "The cap would leave a hole. Move or tilt the cutting plane slightly.");
            db.flush(outDiagnostics);
            return PG_ERR_NON_MANIFOLD;
        }
        sources.carry(*candidate);
        return validateAndPublish(candidate.release(), outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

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
    return bisectAtTolerance(mesh, planeOrigin, planeNormal, clearInner, clearOuter,
                             fillCap, outMesh, outDiagnostics, false);
}

// ============================================================================
// C API: pg_mesh_boolean
// ============================================================================

namespace {

/// Every edge has a face on both sides.
bool isClosed(const PGMeshOpaque& mesh) {
    for (uint32_t e = 0; e < mesh.edges.size(); ++e) if (mesh.edgeCorners[e].size() & 1) return false;
    return !mesh.faces.empty();
}

double volumeOf(const std::vector<CSGTri>& tris, const std::vector<PGVertexRecord>& verts) {
    if (tris.empty()) return 0.0;
    const PGVec3d o = verts[tris[0].v[0]].position;
    double six = 0.0;
    for (const auto& t : tris) {
        six += dot(sub(verts[t.v[0]].position, o), cross(sub(verts[t.v[1]].position, o), sub(verts[t.v[2]].position, o)));
    }
    return six / 6.0;
}

struct Cut {
    SpatialVertexPool pool;
    std::vector<CSGTri> kept;
    double volumeA = 0.0, volumeB = 0.0;
    explicit Cut(double near) : pool(near) {}
};

/// Right at a cut, the angles around the line tell which pieces are inside the other mesh. A gap in a cut line gives
/// a whole area the wrong side, and shows up here.
bool sidesAgree(const std::vector<PGVertexRecord>& verts, const std::vector<CSGTri> (&pieces)[2], const std::vector<TriClass> (&classes)[2],
                const std::unordered_set<EdgeKey, EdgeKeyHash>& cuts, double near) {
    struct Use { uint32_t tri = kInvalidIdx; int k = 0; };
    struct Uses { Use use[2][2]; int count[2] = {0, 0}; };
    std::unordered_map<EdgeKey, Uses, EdgeKeyHash> at;
    at.reserve(cuts.size());
    for (int side = 0; side < 2; ++side) {
        for (uint32_t i = 0; i < pieces[side].size(); ++i) {
            const auto& v = pieces[side][i].v;
            for (int k = 0; k < 3; ++k) {
                const EdgeKey key(v[k], v[(k + 1) % 3]);
                if (!cuts.count(key)) continue;
                auto& uses = at[key];
                if (uses.count[side] < 2) uses.use[side][uses.count[side]] = {i, k};
                ++uses.count[side];
            }
        }
    }
    constexpr double turn = 6.283185307179586;
    for (const auto& [key, uses] : at) {
        if (uses.count[0] != 2 || uses.count[1] != 2) continue;
        const PGVec3d from = verts[key.a].position, axis = normalize(sub(verts[key.b].position, from));
        const PGVec3d u = normalize(cross(axis, std::abs(axis.x) < 0.6 ? PGVec3d{1, 0, 0} : PGVec3d{0, 1, 0})), w = cross(axis, u);
        double angle[2][2], blur[2][2];
        bool along[2][2];
        for (int side = 0; side < 2; ++side) {
            for (int n = 0; n < 2; ++n) {
                const auto [tri, k] = uses.use[side][n];
                const auto& v = pieces[side][tri].v;
                const PGVec3d d = sub(verts[v[(k + 2) % 3]].position, from);
                const double x = dot(d, u), y = dot(d, w);
                angle[side][n] = std::atan2(y, x);
                // The line's own direction is vague where it is short.
                const double vague = 1.0 + length(d) / dist(from, verts[key.b].position);
                blur[side][n] = 4.0 * near * vague / std::max(std::hypot(x, y), 1e-300);
                along[side][n] = v[k] == key.a;
            }
        }
        for (int side = 0; side < 2; ++side) {
            const int other = 1 - side;
            if (along[other][0] == along[other][1]) continue;
            // The solid lies between the face that runs along the line and, turning back, the other one.
            const int start = along[other][0] ? 0 : 1, stop = 1 - start;
            const auto back = [&](double a) { return std::fmod(angle[other][start] - a + 2.0 * turn, turn); };
            const double width = back(angle[other][stop]);
            for (int n = 0; n < 2; ++n) {
                const TriClass c = classes[side][uses.use[side][n].tri];
                if (c != TriClass::Inside && c != TriClass::Outside) continue;
                const double x = back(angle[side][n]), unsure = blur[side][n] + blur[other][0] + blur[other][1];
                if (unsure > 0.5 || x < unsure || turn - x < unsure || std::abs(x - width) < unsure) continue;
                if ((x < width) != (c == TriClass::Inside)) return false;
            }
        }
    }
    return true;
}

/// One try with one tolerance. False when a face could not be split along its cuts.
bool cutMeshes(const PGMeshOpaque& meshA, const PGMeshOpaque& meshB, const PGMat4d& place, bool mirrored, PGBooleanOp op,
               double near, double size, bool closed, Cut& result) {
    auto& pool = result.pool;
    std::vector<CSGTri> trisA, trisB;
    std::vector<std::array<uint32_t, 3>> thin;
    extractMeshCSGTris(meshA, nullptr, false, pool, trisA, thin);
    extractMeshCSGTris(meshB, &place, mirrored, pool, trisB, thin);
    result.volumeA = volumeOf(trisA, pool.verts);
    result.volumeB = volumeOf(trisB, pool.verts);

    CSGBVH bvhA, bvhB;
    bvhA.build(trisA);
    bvhB.build(trisB);

    // 1. Where the meshes meet
    const uint32_t countA = uint32_t(trisA.size());
    CutLines lines(pool, trisA, trisB, near);
    for (const auto& [from, to, middle] : thin) lines.addThin(from, to, middle);
    std::vector<uint32_t> found;
    for (uint32_t ia = 0; ia < countA; ++ia) {
        bvhB.queryAABB(trisA[ia].bounds, near * 2.0, found);
        for (uint32_t ib : found) {
            if (trisA[ia].bounds.overlaps(trisB[ib].bounds, near * 2.0)) lines.meet(ia, countA + ib);
        }
    }
    if (!lines.settle() && closed) return false;

    // 2. Split the triangles along the lines
    std::vector<CSGTri> pieces[2];
    std::vector<uint32_t> owner[2];
    std::vector<std::array<uint32_t, 3>> parts;
    for (int side = 0; side < 2; ++side) {
        const auto& tris = side == 0 ? trisA : trisB;
        pieces[side].reserve(tris.size() * 2);
        for (uint32_t i = 0; i < tris.size(); ++i) {
            const uint32_t t = i + (side == 0 ? 0 : countA);
            const CSGTri& whole = tris[i];
            if (!lines.isCut(t) || !lines.split(t, parts)) {
                if (closed && lines.isCut(t)) return false;
                pieces[side].push_back(whole);
                owner[side].push_back(t);
                continue;
            }
            const Vec2d corner[3] = {lines.flatten(whole, whole.v[0]), lines.flatten(whole, whole.v[1]), lines.flatten(whole, whole.v[2])};
            for (const auto& part : parts) {
                CSGTri piece = whole;
                piece.bounds = AABB3d{};
                for (int k = 0; k < 3; ++k) {
                    double w0, w1, w2;
                    computeBarycentric2D(lines.flatten(whole, part[k]), corner[0], corner[1], corner[2], w0, w1, w2);
                    piece.v[k] = part[k];
                    piece.uv[k] = {float(w0 * whole.uv[0].x + w1 * whole.uv[1].x + w2 * whole.uv[2].x),
                                   float(w0 * whole.uv[0].y + w1 * whole.uv[1].y + w2 * whole.uv[2].y)};
                    piece.weight[k] = {float(w0), float(w1), float(w2)};
                    piece.bounds.expand(pool.verts[part[k]].position);
                }
                piece.centroid = mul(add(add(pool.verts[part[0]].position, pool.verts[part[1]].position), pool.verts[part[2]].position), 1.0 / 3.0);
                pieces[side].push_back(piece);
                owner[side].push_back(t);
            }
        }
    }

    // 3. Which pieces are inside the other mesh, outside, or in the plane of one of its faces
    const auto cuts = closed ? lines.cuts() : std::unordered_set<EdgeKey, EdgeKeyHash>{};
    std::vector<TriClass> classes[2];
    for (int side = 0; side < 2; ++side) {
        const auto& own = pieces[side];
        const auto& other = side == 0 ? trisB : trisA;
        const auto& bvh = side == 0 ? bvhB : bvhA;
        const auto classify = [&](uint32_t i, const PGVec3d& at) {
            const auto& piece = own[i];
            for (uint32_t partner : lines.partners(owner[side][i])) {
                const auto& tr = lines.tri(partner);
                bool inside = true;
                for (int k = 0; k < 3 && inside; ++k) {
                    const PGVec3d& p = pool.verts[tr.v[k]].position;
                    const PGVec3d edge = sub(pool.verts[tr.v[(k + 1) % 3]].position, p);
                    inside = dot(cross(tr.normal, edge), sub(at, p)) >= 0.0;
                }
                if (inside) return dot(piece.normal, tr.normal) > 0.0 ? TriClass::CoplanarSame : TriClass::CoplanarOpp;
            }
            if (other.empty()) return TriClass::Outside;
            return windingClass(at, other, bvh, pool.verts, size) > 0.5 ? TriClass::Inside : TriClass::Outside;
        };
        classes[side].resize(own.size());
        if (!closed) {
            // Around an open mesh, inside fades into outside, so every piece is asked by itself.
            for (uint32_t i = 0; i < own.size(); ++i) classes[side][i] = classify(i, own[i].centroid);
            continue;
        }
        // Pieces belong together across every edge that is not a cut. The largest one answers for all.
        std::vector<uint32_t> root(own.size());
        std::iota(root.begin(), root.end(), 0u);
        const auto find = [&](uint32_t i) {
            while (root[i] != i) i = root[i] = root[root[i]];
            return i;
        };
        std::unordered_map<EdgeKey, uint32_t, EdgeKeyHash> first;
        first.reserve(own.size() * 3 / 2);
        for (uint32_t i = 0; i < own.size(); ++i) {
            for (int k = 0; k < 3; ++k) {
                const EdgeKey key(own[i].v[k], own[i].v[(k + 1) % 3]);
                const auto [it, fresh] = first.try_emplace(key, i);
                if (!fresh && !cuts.count(key)) root[find(i)] = find(it->second);
            }
        }
        // Its largest piece and some others spread over it answer for the whole area, and they have to agree.
        constexpr uint32_t kSamples = 7;
        struct Area { uint32_t count = 0, seen = 0, largest = kInvalidIdx, sample[kSamples] = {}; double size = -1.0; };
        std::vector<Area> areas(own.size());
        for (uint32_t i = 0; i < own.size(); ++i) {
            const auto& a = pool.verts[own[i].v[0]].position;
            const double s = lengthSq(cross(sub(pool.verts[own[i].v[1]].position, a), sub(pool.verts[own[i].v[2]].position, a)));
            Area& area = areas[find(i)];
            ++area.count;
            if (s > area.size) { area.size = s; area.largest = i; }
        }
        for (uint32_t i = 0; i < own.size(); ++i) {
            Area& area = areas[find(i)];
            const uint32_t n = std::min(area.count, kSamples), slot = uint32_t(uint64_t(area.seen) * n / area.count);
            area.sample[slot] = i;
            ++area.seen;
        }
        // A point on the surface of the other mesh is neither inside nor outside.
        std::vector<uint32_t> around;
        const auto isClear = [&](const PGVec3d& p) {
            AABB3d box;
            box.expand(p);
            bvh.queryAABB(box, near * 2.0, around);
            for (uint32_t k : around) {
                const auto& v = other[k].v;
                double x, y;
                PGVec3d on;
                if (pg::bake::closestPointOnTriBary(p, pool.verts[v[0]].position, pool.verts[v[1]].position, pool.verts[v[2]].position, x, y, on) < near * near * 4.0) return false;
            }
            return true;
        };
        for (uint32_t i = 0; i < own.size(); ++i) {
            if (root[i] != i) continue;
            const Area& area = areas[i];
            const uint32_t n = std::min(area.count, kSamples);
            bool known = false;
            for (uint32_t k = 0; k <= n; ++k) {
                const uint32_t piece = k == 0 ? area.largest : area.sample[k - 1];
                TriClass c = classify(piece, own[piece].centroid);
                if (c == TriClass::Inside || c == TriClass::Outside) {
                    // The middle first, then points towards the corners.
                    PGVec3d at = own[piece].centroid;
                    bool clear = isClear(at);
                    for (int corner = 0; corner < 3 && !clear; ++corner) {
                        at = lerp(own[piece].centroid, pool.verts[own[piece].v[corner]].position, 0.5);
                        clear = isClear(at);
                        if (clear) c = classify(piece, at);
                    }
                    if (!clear) continue;
                }
                if (known && c != classes[side][i]) return false;
                classes[side][i] = c;
                known = true;
            }
            if (!known) classes[side][i] = classify(area.largest, own[area.largest].centroid);
        }
        for (uint32_t i = 0; i < own.size(); ++i) classes[side][i] = classes[side][find(i)];
    }

    if (closed && !sidesAgree(pool.verts, pieces, classes, cuts, near)) return false;

    // 4. Keep what belongs to the result. Where faces lie in one plane, those of A stay.
    auto& kept = result.kept;
    kept.reserve(pieces[0].size() + pieces[1].size());
    for (size_t i = 0; i < pieces[0].size(); ++i) {
        const TriClass c = classes[0][i];
        const bool keep = op == PG_BOOL_UNION ? c == TriClass::Outside || c == TriClass::CoplanarSame
                        : op == PG_BOOL_DIFFERENCE ? c == TriClass::Outside || c == TriClass::CoplanarOpp
                        : c == TriClass::Inside || c == TriClass::CoplanarSame;
        if (keep) kept.push_back(pieces[0][i]);
    }
    for (size_t i = 0; i < pieces[1].size(); ++i) {
        const TriClass c = classes[1][i];
        if (c != (op == PG_BOOL_UNION ? TriClass::Outside : TriClass::Inside)) continue;
        CSGTri t = pieces[1][i];
        for (auto& corner : t.corner) corner += uint32_t(meshA.corners.size());
        if (op == PG_BOOL_DIFFERENCE) {
            std::swap(t.v[1], t.v[2]);
            std::swap(t.uv[1], t.uv[2]);
            std::swap(t.weight[1], t.weight[2]);
            t.normal = neg(t.normal);
        }
        kept.push_back(t);
    }

    // 5. Two faces on the same three points cancel each other when they look opposite ways, and count once otherwise.
    std::map<std::array<uint32_t, 3>, uint32_t> seen;
    std::vector<uint8_t> gone(kept.size(), 0);
    for (uint32_t i = 0; i < kept.size(); ++i) {
        std::array<uint32_t, 3> key = {kept[i].v[0], kept[i].v[1], kept[i].v[2]};
        std::sort(key.begin(), key.end());
        const auto [it, fresh] = seen.try_emplace(key, i);
        if (fresh) continue;
        gone[i] = 1;
        if (dot(kept[i].normal, kept[it->second].normal) < 0.0) { gone[it->second] = 1; seen.erase(it); }
    }
    size_t n = 0;
    for (size_t i = 0; i < kept.size(); ++i) if (!gone[i]) kept[n++] = kept[i];
    kept.resize(n);
    return true;
}

/// Is every edge used as often in one direction as in the other?
bool isBalanced(const std::vector<CSGTri>& tris) {
    std::unordered_map<EdgeKey, int, EdgeKeyHash> sum;
    sum.reserve(tris.size() * 3 / 2);
    for (const auto& t : tris) {
        for (int k = 0; k < 3; ++k) sum[EdgeKey(t.v[k], t.v[(k + 1) % 3])] += t.v[k] < t.v[(k + 1) % 3] ? 1 : -1;
    }
    return std::all_of(sum.begin(), sum.end(), [](const auto& e) { return e.second == 0; });
}

/// A face with next to no area gets its long edge turned, and the neighbor across that edge takes in its point.
void turnThinFaces(const SpatialVertexPool& pool, std::vector<CSGTri>& tris) {
    const auto at = [&](uint32_t v) { return pool.verts[v].position; };
    for (int round = 0; round < 4; ++round) {
        std::unordered_map<EdgeKey, std::array<uint32_t, 3>, EdgeKeyHash> uses;  // two faces, and how many there are
        uses.reserve(tris.size() * 3 / 2);
        for (uint32_t i = 0; i < tris.size(); ++i) {
            for (int k = 0; k < 3; ++k) {
                auto& use = uses[EdgeKey(tris[i].v[k], tris[i].v[(k + 1) % 3])];
                if (use[2] < 2) use[use[2]] = i;
                ++use[2];
            }
        }
        std::vector<uint8_t> touched(tris.size(), 0);
        bool turned = false;
        for (uint32_t i = 0; i < tris.size(); ++i) {
            auto& thin = tris[i];
            int k = 0;
            double longest = 0.0;
            for (int n = 0; n < 3; ++n) {
                const double l = dist(at(thin.v[n]), at(thin.v[(n + 1) % 3]));
                if (l > longest) { longest = l; k = n; }
            }
            const uint32_t u = thin.v[k], v = thin.v[(k + 1) % 3], w = thin.v[(k + 2) % 3];
            if (touched[i] || length(cross(sub(at(v), at(u)), sub(at(w), at(u)))) > pool.weldEps * 1e-3 * longest) continue;
            const auto& use = uses[EdgeKey(u, v)];
            if (use[2] != 2) continue;
            const uint32_t j = use[0] == i ? use[1] : use[0];
            auto& wide = tris[j];
            int m = 0;
            while (m < 3 && wide.v[m] != v) ++m;
            if (j == i || touched[j] || m == 3 || wide.v[(m + 1) % 3] != u) continue;
            const uint32_t far = wide.v[(m + 2) % 3];
            if (far == w || uses.count(EdgeKey(w, far))) continue;
            // The neighbor (v, u, far) becomes (v, w, far) and (w, u, far).
            const double x = std::clamp(dot(sub(at(w), at(v)), sub(at(u), at(v))) / (longest * longest), 0.0, 1.0);
            const int n = (m + 1) % 3;
            const PGVec2f uv = {float(wide.uv[m].x + x * (wide.uv[n].x - wide.uv[m].x)), float(wide.uv[m].y + x * (wide.uv[n].y - wide.uv[m].y))};
            std::array<float, 3> weight;
            for (int q = 0; q < 3; ++q) weight[q] = float(wide.weight[m][q] + x * (wide.weight[n][q] - wide.weight[m][q]));
            thin = wide;
            wide.v[n] = w; wide.uv[n] = uv; wide.weight[n] = weight;
            thin.v[m] = w; thin.uv[m] = uv; thin.weight[m] = weight;
            touched[i] = touched[j] = 1;
            uses[EdgeKey(w, far)] = {i, j, 2};
            turned = true;
        }
        if (!turned) return;
    }
}

/// Where a closed result touches itself along a line or at a point, each part gets points of its own there.
void separateTouchingParts(SpatialVertexPool& pool, std::vector<CSGTri>& tris) {
    struct Use { uint32_t tri; int k; };
    std::unordered_map<EdgeKey, std::vector<Use>, EdgeKeyHash> uses;
    uses.reserve(tris.size() * 3 / 2);
    for (uint32_t i = 0; i < tris.size(); ++i) {
        for (int k = 0; k < 3; ++k) uses[EdgeKey(tris[i].v[k], tris[i].v[(k + 1) % 3])].push_back({i, k});
    }
    std::vector<uint32_t> root(tris.size() * 3);
    std::iota(root.begin(), root.end(), 0u);
    const auto find = [&](uint32_t i) {
        while (root[i] != i) i = root[i] = root[root[i]];
        return i;
    };
    const auto join = [&](const Use& a, const Use& b) {
        // The edge runs the other way in the second face.
        root[find(a.tri * 3 + a.k)] = find(b.tri * 3 + (b.k + 1) % 3);
        root[find(a.tri * 3 + (a.k + 1) % 3)] = find(b.tri * 3 + b.k);
    };
    for (auto& [key, all] : uses) {
        if (all.size() == 1) continue;
        if (all.size() == 2) {
            // Around open shapes, two faces can look opposite ways. They stay apart.
            if (tris[all[0].tri].v[all[0].k] != tris[all[1].tri].v[all[1].k]) join(all[0], all[1]);
            continue;
        }
        // Around the edge, the solid lies behind a face that runs along it. The next face that way closes the same part.
        const PGVec3d from = pool.verts[key.a].position, axis = normalize(sub(pool.verts[key.b].position, from));
        PGVec3d u = std::abs(axis.x) < 0.6 ? PGVec3d{1, 0, 0} : PGVec3d{0, 1, 0};
        u = normalize(cross(axis, u));
        const PGVec3d w = cross(axis, u);
        struct Around { double angle; bool along; Use use; };
        std::vector<Around> ring;
        std::vector<uint8_t> done(all.size(), 0);
        for (const auto& use : all) {
            const auto& t = tris[use.tri];
            const PGVec3d d = sub(pool.verts[t.v[(use.k + 2) % 3]].position, from);
            ring.push_back({std::atan2(dot(d, w), dot(d, u)), t.v[use.k] == key.a, use});
        }
        std::sort(ring.begin(), ring.end(), [](const Around& a, const Around& b) {
            return a.angle != b.angle ? a.angle > b.angle : a.use.tri < b.use.tri;
        });
        // Like brackets, so that all faces find a partner even where some lie on each other.
        std::vector<size_t> open;
        for (size_t i = 0; i < ring.size() * 2 && !(i >= ring.size() && open.empty()); ++i) {
            const auto& now = ring[i % ring.size()];
            if (now.along) { if (i < ring.size()) open.push_back(i); continue; }
            if (open.empty() || done[i % ring.size()]) continue;
            join(ring[open.back()].use, now.use);
            open.pop_back();
            done[i % ring.size()] = 1;
        }
    }
    std::unordered_map<uint32_t, uint32_t> firstPart;   // the part that keeps the point
    std::unordered_map<uint32_t, uint32_t> own;         // the other parts' own points
    for (uint32_t i = 0; i < tris.size(); ++i) {
        for (int k = 0; k < 3; ++k) {
            const uint32_t part = find(i * 3 + uint32_t(k)), v = tris[i].v[k];
            const auto [it, fresh] = firstPart.try_emplace(v, part);
            if (fresh || it->second == part) continue;
            const auto [mine, made] = own.try_emplace(part, uint32_t(pool.verts.size()));
            if (made) {
                PGVertexRecord copy = pool.verts[v];
                copy.id = pool.nextID++;
                pool.verts.push_back(copy);
            }
            tris[i].v[k] = mine->second;
        }
    }
}

} // namespace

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
        AABB3d bounds;
        for (const auto& v : meshA->vertices) bounds.expand(v.position);
        for (const auto& v : meshB->vertices) bounds.expand(mat4TransformPoint(bToATransform, v.position));
        const double size = bounds.valid() ? length(sub(bounds.max, bounds.min)) : 1.0;
        const double away = bounds.valid() ? std::max(length(bounds.max), length(bounds.min)) : 1.0;
        // The one tolerance: a ten-millionth of the size of both shapes together, as fine as positions in game files.
        // Numbers far from the middle are coarser.
        const double near = std::max({size * 1e-7, away * 1e-13, 1e-300});
        const bool closed = isClosed(*meshA) && isClosed(*meshB);

        // Joining lines up the maps of both meshes, with the corners of A first.
        std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)> joined(nullptr, pg_mesh_release);
        if (meshA->layers || meshB->layers) {
            PGMeshRef both = nullptr;
            const auto status = pg_mesh_join_meshes(meshA, meshB, mat4Identity(), 0, &both, nullptr, meshA->layers ? outDiagnostics : nullptr);
            joined.reset(both);
            if (status != PG_OK && meshA->layers) return status;
        }

        const auto build = [&](Cut& cut) {
            LayerSources sources(joined ? *joined : *meshA);
            std::vector<FaceSpec> faces;
            faces.reserve(cut.kept.size());
            uint64_t nextFaceID = cut.pool.nextID + 1;
            for (const auto& t : cut.kept) {
                FaceSpec face;
                face.id = nextFaceID++;
                face.vertexIDs = {cut.pool.verts[t.v[0]].id, cut.pool.verts[t.v[1]].id, cut.pool.verts[t.v[2]].id};
                face.uvs = {t.uv[0], t.uv[1], t.uv[2]};
                for (const auto& w : t.weight) sources.add(sources.inside(t.corner, w));
                face.materialSlot = t.materialSlot;
                face.flags = t.flags;
                faces.push_back(std::move(face));
            }
            std::unique_ptr<PGMeshOpaque> made(buildMeshFromSpecs(meshA->uuid, nextFaceID, cut.pool.verts, faces, nullptr, true));
            sources.carry(*made);
            return made;
        };

        // The mesh of a cut, with hair-thin faces turned away and own points for parts that only touch.
        const auto finish = [&](Cut& cut, PGStatus& status) {
            auto made = build(cut);
            status = pg_mesh_validate(made.get(), nullptr);
            if (status == PG_ERR_DEGENERATE_GEOMETRY) {
                turnThinFaces(cut.pool, cut.kept);
                made = build(cut);
                status = pg_mesh_validate(made.get(), nullptr);
            }
            if (status == PG_ERR_NON_MANIFOLD) {
                separateTouchingParts(cut.pool, cut.kept);
                made = build(cut);
                status = pg_mesh_validate(made.get(), nullptr);
            }
            return made;
        };
        const double finest = std::max(away * 1e-13, 1e-300);

        if (!closed) {
            // An open shape has no inside to check against, so the first valid mesh is the result.
            std::unique_ptr<PGMeshOpaque> made;
            for (const double now : {near, std::max(near * 0.1, finest), std::max(near * 0.01, finest), near * 10.0}) {
                Cut cut(now);
                PGStatus status = PG_OK;
                cutMeshes(*meshA, *meshB, bToATransform, det3 < 0.0, op, now, size, false, cut);
                made = finish(cut, status);
                if (status == PG_OK) break;
            }
            return validateAndPublish(made.release(), outMesh, outDiagnostics);
        }

        // Closed shapes must give a closed shape with a possible volume. If not, try finer tolerances, which tell nearly
        // parallel faces apart, then a coarser one, and then move the second shape by less than anyone can see.
        struct Try { double near, nudge; };
        for (const Try& now : {Try{near, 0.0}, Try{std::max(near * 0.1, finest), 0.0}, Try{std::max(near * 0.01, finest), 0.0}, Try{near * 10.0, 0.0},
                               Try{std::max(near * 0.1, finest), near * 3.0}, Try{std::max(near * 0.1, finest), near * -3.0}}) {
            PGMat4d place = bToATransform;
            place.m[12] += now.nudge * 0.8731;
            place.m[13] += now.nudge * 0.6412;
            place.m[14] += now.nudge * 0.7489;
            Cut cut(now.near);
            if (!cutMeshes(*meshA, *meshB, place, det3 < 0.0, op, now.near, size, true, cut) || !isBalanced(cut.kept)) continue;
            const double made = volumeOf(cut.kept, cut.pool.verts), a = cut.volumeA, b = cut.volumeB;
            if (a >= 0.0 && b >= 0.0) {
                const double slack = 1e-6 * (a + b) + 1e-6 * size * size * size;
                const double least = op == PG_BOOL_UNION ? std::max(a, b) : op == PG_BOOL_DIFFERENCE ? std::max(0.0, a - b) : 0.0;
                const double most = op == PG_BOOL_UNION ? a + b : op == PG_BOOL_DIFFERENCE ? a : std::min(a, b);
                if (made < least - slack || made > most + slack) continue;
            }
            PGStatus status = PG_OK;
            auto candidate = finish(cut, status);
            if (status != PG_OK || !(cut.kept.empty() || isClosed(*candidate))) continue;
            if (outMesh) *outMesh = candidate.release();
            return PG_OK;
        }
        DiagBuilder db;
        db.add(PG_ERR_NON_MANIFOLD, PG_DOMAIN_FACE, 0,
               "These two shapes meet in a way that leaves no clean result. Move or turn one of them a little and try again.");
        db.flush(outDiagnostics);
        return PG_ERR_NON_MANIFOLD;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
