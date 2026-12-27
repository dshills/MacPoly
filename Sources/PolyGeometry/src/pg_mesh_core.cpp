#include "pg_mesh_internal.hpp"
#include "pg_folds.hpp"
#include <algorithm>
#include <cmath>
#include <exception>
#include <array>
#include <memory>
#include <mutex>
#include <numeric>
#include <queue>
#include <sstream>

using namespace pg;

// ============================================================================
// PGMeshOpaque::rebuildTopology
// ============================================================================

void PGMeshOpaque::refreshBounds() {
    PGTraceSpan trace("Mesh.bounds");
    AABB3d box;
    for (const auto& v : vertices) if (isFinite(v.position)) box.expand(v.position);
    setBounds(box);
}

void PGMeshOpaque::setBounds(const AABB3d& box) {
    if (box.valid()) {
        cachedBounds = {box.min, box.max, true};
        tolerance = std::max(1e-9, length(sub(box.max, box.min)) * 1e-10);
    } else {
        cachedBounds = {{0, 0, 0}, {0, 0, 0}, false};
        tolerance = 1e-9;
    }
}

void PGMeshOpaque::rebuildReplicatedTopology(const PGMeshOpaque& src, uint32_t copies,
                                             const std::vector<uint8_t>& reverseFlags, const AABB3d& box) {
    PGTraceSpan trace("Mesh.replicatedIndices");
    const size_t nv = src.vertices.size(), nf = src.faces.size(), ne = src.edges.size(), nc = src.corners.size();
    const uint64_t stride = nv + nf + ne + nc;
    if (!copies || reverseFlags.size() != copies || reverseFlags[0] ||
        nv * copies != vertices.size() || nf * copies != faces.size() ||
        ne * copies != edges.size() || nc * copies != corners.size() ||
        // validateLevel also proves connectivity for a folded control cage.
        sharedTopo == src.sharedTopo || (!src.validated.load() && !src.folded)) {
        throw std::invalid_argument("Replicated topology requires complete blocks of a validated source");
    }
    validated = false;
    sharedTopo->prototype = src.sharedTopo;
    vertIndex.replicate(src.vertIndex, src.nextID, stride, copies);
    faceIndex.replicate(src.faceIndex, src.nextID + nv, stride, copies);
    edgeIndex.replicate(src.edgeIndex, src.nextID + nv + nf, stride, copies);
    cornerIndex.replicate(src.cornerIndex, src.nextID + nv + nf + ne, stride, copies);
    vertexEdges.allocateCopies(src.vertexEdges, copies);
    vertexCorners.allocateCopies(src.vertexCorners, copies);
    edgeCorners.allocateCopies(src.edgeCorners, copies);
    cornerVert.resize(corners.size());
    cornerFace.resize(corners.size());
    cornerNext.resize(corners.size());
    cornerPrev.resize(corners.size());
    cornerTwin.resize(corners.size());

    // A reflected block has more work than a direct copy. Partition by
    // source ranges as well as block so a two-copy mirror uses all cores.
    const size_t slices = std::max<size_t>(1, (nc + 8191) / 8192);
    auto fill = [&](size_t task) noexcept {
        const size_t block = task / slices, slice = task % slices;
        auto begin = [&](size_t count) { return count * slice / slices; };
        auto end = [&](size_t count) { return count * (slice + 1) / slices; };
        const bool reverse = reverseFlags[block];
        const uint32_t vBase = nv * block, eBase = ne * block, fBase = nf * block, cBase = nc * block;
        auto vertexSlot = [&](uint32_t ci) {
            if (!reverse) return cBase + ci;
            const auto& f = src.faces[src.cornerFace[ci]];
            return cBase + f.cornerStart + f.cornerCount - 1 - (ci - f.cornerStart);
        };
        auto edgeSlot = [&](uint32_t ci) {
            return vertexSlot(reverse ? src.cornerNext[ci] : ci);
        };
        auto rows = [&](PGAdjacency& dest, const PGAdjacency& from, auto remap) {
            size_t first = from.items.size() * block;
            for (size_t row = begin(from.size()); row < end(from.size()); ++row) {
                dest.offsets[from.size() * block + row] = first + from.offsets[row];
            }
            for (size_t i = begin(from.items.size()); i < end(from.items.size()); ++i) dest.items[first + i] = remap(from.items[i]);
        };
        rows(vertexEdges, src.vertexEdges, [eBase](uint32_t e) { return eBase + e; });
        rows(vertexCorners, src.vertexCorners, vertexSlot);
        rows(edgeCorners, src.edgeCorners, edgeSlot);
        for (uint32_t ci = begin(nc); ci < end(nc); ++ci) {
            const uint32_t slot = vertexSlot(ci);
            cornerFace[slot] = fBase + src.cornerFace[ci];
            cornerVert[slot] = vBase + src.cornerVert[ci];
            cornerPrev[slot] = vertexSlot(reverse ? src.cornerNext[ci] : src.cornerPrev[ci]);
            cornerNext[slot] = vertexSlot(reverse ? src.cornerPrev[ci] : src.cornerNext[ci]);
            const auto twin = src.cornerTwin[reverse ? src.cornerPrev[ci] : ci];
            cornerTwin[slot] = twin == kInvalidIdx ? kInvalidIdx : edgeSlot(twin);
        }
    };
#if defined(__APPLE__)
    if (corners.size() >= 16384 && copies > 1) {
        dispatch_apply_f(copies * slices, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &fill,
            [](void* context, size_t i) { (*static_cast<decltype(fill)*>(context))(i); });
    } else
#endif
    {
        for (size_t i = 0; i < copies * slices; ++i) fill(i);
    }
    setBounds(box);
}

// Newly cut diagonals are normally in increasing ID order. Shuffled input
// needs only a permutation, never a reordered copy of the split records.
PGQuadHistory::PGQuadHistory(PGQuadSplits&& splits) : records(std::move(splits)) {
    if (std::is_sorted(begin(), end(), [](const auto& a, const auto& b) { return a.diagonal < b.diagonal; })) return;
    byDiagonal.resize(size());
    std::iota(byDiagonal.begin(), byDiagonal.end(), 0u);
    std::sort(byDiagonal.begin(), byDiagonal.end(), [&](uint32_t a, uint32_t b) {
        return records[a].diagonal < records[b].diagonal;
    });
}

const PGQuadSplit* PGQuadHistory::findDiagonal(uint64_t edgeID) const {
    if (!edgeID || empty()) return nullptr;
    if (byDiagonal.empty()) {
        if (edgeID < records.front().diagonal || edgeID > records.back().diagonal) return nullptr;
        const auto it = std::lower_bound(begin(), end(), edgeID,
            [](const PGQuadSplit& q, uint64_t id) { return q.diagonal < id; });
        return it != end() && it->diagonal == edgeID ? &*it : nullptr;
    }
    const auto it = std::lower_bound(byDiagonal.begin(), byDiagonal.end(), edgeID,
        [&](uint32_t i, uint64_t id) { return records[i].diagonal < id; });
    return it != byDiagonal.end() && records[*it].diagonal == edgeID ? &records[*it] : nullptr;
}

// Resolve every directed perimeter edge against the stored loop. A shared
// edge alone is never evidence that two faces came from the same quad.
bool PGMeshOpaque::splitBoundary(const PGQuadSplit& q, std::array<uint32_t, 4>& boundary) const {
    const auto edge = edgeIndex.find(q.diagonal);
    if (edge == edgeIndex.end() || edgeCorners[edge->second].size() != 2 || q.first == q.second) return false;
    unsigned mask = 0;
    for (auto id : {q.first, q.second}) {
        const auto it = faceIndex.find(id);
        if (it == faceIndex.end()) return false;
        const auto& f = faces[it->second];
        if (f.cornerCount != 3) return false;
        unsigned diagonals = 0;
        for (uint32_t ci = f.cornerStart; ci < f.cornerStart + 3; ++ci) {
            const auto& c = corners[ci];
            if (c.edgeID == q.diagonal) {
                if (cornerTwin[ci] == pg::kInvalidIdx) return false;
                ++diagonals;
                continue;
            }
            unsigned k = 0;
            while (k < 4 && q.vertices[k] != c.vertexID) ++k;
            if (k == 4 || (mask & (1u << k)) || corners[cornerNext[ci]].vertexID != q.vertices[(k + 1) % 4])
                return false;
            mask |= 1u << k;
            boundary[k] = ci;
        }
        if (diagonals != 1) return false;
    }
    return mask == 15;
}

bool PGMeshOpaque::validSplitHistory(const PGQuadSplits& splits) const {
    if (splits.empty() || splits.size() > UINT32_MAX || splits.size() > faces.size() / 2) return false;
    std::vector<uint64_t> ids;
    ids.reserve(splits.size() * 8);
    for (const auto& q : splits) {
        std::array<uint32_t, 4> boundary;
        if (!q.diagonal || !splitBoundary(q, boundary)) return false;
        for (auto id : {q.parent, q.corners[0], q.corners[1], q.corners[2], q.corners[3]}) {
            if (!id || id >= nextID || vertIndex.find(id) != vertIndex.end() || edgeIndex.find(id) != edgeIndex.end() ||
                faceIndex.find(id) != faceIndex.end() || cornerIndex.find(id) != cornerIndex.end()) return false;
            ids.push_back(id);
        }
        ids.insert(ids.end(), {q.first, q.second, q.diagonal});
    }
    std::sort(ids.begin(), ids.end());
    return std::adjacent_find(ids.begin(), ids.end()) == ids.end();
}

void PGMeshOpaque::rebuildTopology() {
    quadSplits.reset();
    PGTraceSpan trace("Mesh.indices");
    validated = false;
    replicaPlan.reset();
    sharedTopo->prototype.reset();
    vertIndex.index(vertices);
    edgeIndex.index(edges);
    faceIndex.index(faces);
    cornerIndex.index(corners);
    refreshBounds();

    cornerVert.assign(corners.size(), kInvalidIdx);
    cornerFace.assign(corners.size(), kInvalidIdx);
    cornerNext.assign(corners.size(), kInvalidIdx);
    cornerPrev.assign(corners.size(), kInvalidIdx);
    cornerTwin.assign(corners.size(), kInvalidIdx);
    std::vector<uint32_t> cornerEdge(corners.size(), kInvalidIdx);
    std::vector<std::pair<uint32_t, uint32_t>> endpoints(edges.size());
    for (uint32_t ei = 0; ei < edges.size(); ++ei) {
        auto a = vertIndex.find(edges[ei].v0), b = vertIndex.find(edges[ei].v1);
        endpoints[ei] = {a != vertIndex.end() ? a->second : kInvalidIdx,
                         b != vertIndex.end() ? b->second : kInvalidIdx};
    }
    vertexEdges.build(vertices.size(), [&](auto add) {
        for (uint32_t ei = 0; ei < endpoints.size(); ++ei) {
            auto [a, b] = endpoints[ei];
            if (a != kInvalidIdx) add(a, ei);
            if (b != kInvalidIdx && a != b) add(b, ei);
        }
    });

    for (uint32_t fi = 0; fi < faces.size(); ++fi) {
        const auto& f = faces[fi];
        if (f.cornerCount == 0 || static_cast<size_t>(f.cornerStart) + f.cornerCount > corners.size()) {
            continue;
        }
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            uint32_t ci = f.cornerStart + k;
            uint32_t ni = f.cornerStart + ((k + 1) % f.cornerCount);
            uint32_t pi = f.cornerStart + ((k + f.cornerCount - 1) % f.cornerCount);
            cornerFace[ci] = fi;
            cornerNext[ci] = ni;
            cornerPrev[ci] = pi;

            auto vit = vertIndex.find(corners[ci].vertexID);
            if (vit != vertIndex.end()) {
                cornerVert[ci] = vit->second;

            }
            auto eit = edgeIndex.find(corners[ci].edgeID);
            if (eit != edgeIndex.end()) {
                cornerEdge[ci] = eit->second;
            }
        }
    }

    vertexCorners.build(vertices.size(), [&](auto add) {
        for (uint32_t ci = 0; ci < cornerVert.size(); ++ci)
            if (cornerVert[ci] != kInvalidIdx) add(cornerVert[ci], ci);
    });
    edgeCorners.build(edges.size(), [&](auto add) {
        for (uint32_t ci = 0; ci < cornerEdge.size(); ++ci)
            if (cornerEdge[ci] != kInvalidIdx) add(cornerEdge[ci], ci);
    });

    // Populate twins where an edge has exactly 2 opposite-directed corners
    for (uint32_t ei = 0; ei < edges.size(); ++ei) {
        const auto& ec = edgeCorners[ei];
        if (ec.size() == 2) {
            uint32_t c0 = ec[0];
            uint32_t c1 = ec[1];
            uint32_t n0 = cornerNext[c0];
            uint32_t n1 = cornerNext[c1];
            if (n0 != kInvalidIdx && n1 != kInvalidIdx) {
                uint64_t a0 = corners[c0].vertexID, b0 = corners[n0].vertexID;
                uint64_t a1 = corners[c1].vertexID, b1 = corners[n1].vertexID;
                if (a0 == b1 && b0 == a1) {
                    cornerTwin[c0] = c1;
                    cornerTwin[c1] = c0;
                }
            }
        }
    }
}

// ============================================================================
// Geometry Helpers
// ============================================================================

namespace pg {

PGVec3d computeNewellNormal(const std::vector<PGVec3d>& pts) {
    PGVec3d n{0.0, 0.0, 0.0};
    size_t count = pts.size();
    if (count < 3) return n;
    for (size_t i = 0; i < count; ++i) {
        const auto& curr = pts[i];
        const auto& next = pts[(i + 1) % count];
        n.x += (curr.y - next.y) * (curr.z + next.z);
        n.y += (curr.z - next.z) * (curr.x + next.x);
        n.z += (curr.x - next.x) * (curr.y + next.y);
    }
    return normalize(n, 1e-18);
}

double computePolygonArea(const std::vector<PGVec3d>& pts, const PGVec3d& normal) {
    if (pts.size() < 3) return 0.0;
    PGVec3d sum{0.0, 0.0, 0.0};
    const auto& p0 = pts[0];
    for (size_t i = 1; i + 1 < pts.size(); ++i) {
        sum = add(sum, cross(sub(pts[i], p0), sub(pts[i + 1], p0)));
    }
    return 0.5 * std::abs(dot(sum, normal));
}

bool isFacePlanar(const std::vector<PGVec3d>& pts, const PGVec3d& normal, double tol) {
    if (pts.size() <= 3) return true;
    PGVec3d centroid{0, 0, 0};
    for (const auto& p : pts) centroid = add(centroid, p);
    centroid = mul(centroid, 1.0 / static_cast<double>(pts.size()));
    for (const auto& p : pts) {
        double d = std::abs(dot(sub(p, centroid), normal));
        if (d > tol) return false;
    }
    return true;
}

// Validation and ear clipping must use the same projection. On a steep warped
// face the dominant-axis projection can collapse a real edge to one point.
// In that case project into a local frame orthogonal to the Newell normal.
static void projectFace(const std::vector<PGVec3d>& pts, const PGVec3d& normal, std::vector<Vec2d>& out) {
    int uAxis, vAxis;
    double signFlip;
    buildProjectionBasis(normal, uAxis, vAxis, signFlip);
    for (size_t i = 0; i < pts.size(); ++i) {
        out[i] = project2D(pts[i], uAxis, vAxis, signFlip);
    }
    auto prev = out.back();
    for (const auto& p : out) {
        if (p.x == prev.x && p.y == prev.y) {
            // uAxis is retained, so its direction cannot be parallel to the normal.
            const PGVec3d axis = uAxis == 0 ? v3(1, 0, 0) : uAxis == 1 ? v3(0, 1, 0) : v3(0, 0, 1);
            const auto u = normalize(cross(normal, axis));
            const auto v = cross(normal, u);
            for (size_t i = 0; i < pts.size(); ++i) {
                const auto local = sub(pts[i], pts.front());
                out[i] = {dot(local, u), dot(local, v)};
            }
            return;
        }
        prev = p;
    }
}

bool isPolygonSelfCrossing2D(const std::vector<PGVec3d>& pts, const PGVec3d& normal, double tol) {
    size_t n = pts.size();
    if (n <= 3) return false;
    std::vector<Vec2d> p2(n);
    projectFace(pts, normal, p2);
    double eps = std::max(1e-12, tol * 0.1);
    for (size_t i = 0; i < n; ++i) {
        size_t i1 = (i + 1) % n;
        for (size_t j = i + 2; j < n; ++j) {
            if (i == 0 && j == n - 1) continue; // adjacent
            size_t j1 = (j + 1) % n;
            if (segmentsIntersect2D(p2[i], p2[i1], p2[j], p2[j1], eps)) {
                return true;
            }
        }
    }
    return false;
}

// Ear clipping for larger faces. It makes the same choices as the plain loop in
// triangulateFaceLocal, in the same order, but remembers each ear until it can change.
// Clipping changes only the two neighboring ears. Corners only ever leave the outline,
// so an open ear stays open, and a blocked one stays blocked until its blocker leaves.
// The time grows with the square of the corner count instead of its cube.
static void clipRememberedEars(const std::vector<Vec2d>& p2, std::vector<std::array<uint32_t, 3>>& outTris) {
    constexpr uint32_t kOpen = UINT32_MAX;
    constexpr double kAreaEps = 1e-12;
    struct Ear {
        double score = 0.0;
        uint32_t blocker = kOpen; // first remaining corner inside this ear
        bool convex = false;
        bool clipped = false;
    };
    const uint32_t n = static_cast<uint32_t>(p2.size());
    std::vector<Ear> ears(n);
    std::vector<uint32_t> poly(n); // always in ascending order
    std::iota(poly.begin(), poly.end(), 0u);

    auto findBlocker = [&](size_t i, uint32_t first) {
        const size_t m = poly.size();
        const uint32_t iPrev = poly[(i + m - 1) % m], iCurr = poly[i], iNext = poly[(i + 1) % m];
        const Vec2d &a = p2[iPrev], &b = p2[iCurr], &c = p2[iNext];
        ears[iCurr].blocker = kOpen;
        for (auto it = std::lower_bound(poly.begin(), poly.end(), first); it != poly.end(); ++it) {
            if (*it == iPrev || *it == iCurr || *it == iNext) continue;
            if (pointInTriangle2D(p2[*it], a, b, c, 1e-12)) {
                ears[iCurr].blocker = *it;
                return;
            }
        }
    };
    auto measure = [&](size_t i) {
        const size_t m = poly.size();
        const Vec2d &a = p2[poly[(i + m - 1) % m]], &b = p2[poly[i]], &c = p2[poly[(i + 1) % m]];
        Ear& ear = ears[poly[i]];
        const double cross2 = (b - a).cross(c - a);
        ear.convex = !(cross2 <= kAreaEps); // written like the plain loop, also for NaN
        if (!ear.convex) return;
        const double perim = (b - a).length() + (c - b).length() + (a - c).length();
        ear.score = (perim > 1e-15) ? (cross2 / (perim * perim)) : 0.0;
        findBlocker(i, 0);
    };
    auto clip = [&](size_t i) {
        const size_t m = poly.size();
        outTris.push_back({poly[(i + m - 1) % m], poly[i], poly[(i + 1) % m]});
        ears[poly[i]].clipped = true;
        poly.erase(poly.begin() + static_cast<ptrdiff_t>(i));
        measure((i + m - 2) % (m - 1));
        measure(i % (m - 1));
    };

    outTris.reserve(n - 2);
    for (size_t i = 0; i < n; ++i) measure(i);
    while (poly.size() > 3) {
        const size_t m = poly.size();
        size_t bestIdx = m;
        double bestScore = -1.0;
        // The scores are compared in index order, because the margin makes the order matter.
        for (size_t i = 0; i < m; ++i) {
            const Ear& ear = ears[poly[i]];
            if (!ear.convex) continue;
            if (ear.blocker != kOpen && ears[ear.blocker].clipped) findBlocker(i, ear.blocker);
            if (ear.blocker != kOpen) continue;
            if (bestIdx == m || ear.score > bestScore + 1e-14) {
                bestScore = ear.score;
                bestIdx = i;
            }
        }
        if (bestIdx == m) {
            // Relax collinearity epsilon for nearly-collinear vertices
            for (size_t i = 0; i < m; ++i) {
                const Vec2d& a = p2[poly[(i + m - 1) % m]];
                if ((p2[poly[i]] - a).cross(p2[poly[(i + 1) % m]] - a) >= -1e-12) {
                    bestIdx = i;
                    break;
                }
            }
        }
        if (bestIdx == m) {
            // Fallback fan from poly[0]
            for (size_t i = 1; i + 1 < m; ++i) outTris.push_back({poly[0], poly[i], poly[i + 1]});
            return;
        }
        clip(bestIdx);
    }
    outTris.push_back({poly[0], poly[1], poly[2]});
}

// Another face using both endpoints could introduce the same diagonal during
// this edit. Keep the legacy choice in that case, or for an existing loose edge.
static bool availableDiagonal(const PGMeshOpaque& mesh, uint32_t start, uint32_t offset) {
    auto a = mesh.cornerVert[start + offset], b = mesh.cornerVert[start + offset + 2];
    if (mesh.vertexEdges[a].size() > mesh.vertexEdges[b].size()) std::swap(a, b);
    const auto id = mesh.vertices[b].id;
    for (auto ei : mesh.vertexEdges[a]) {
        const auto& edge = mesh.edges[ei];
        if (edge.v0 == id || edge.v1 == id) return false;
    }
    // Vertex corners are stored in increasing corner index, each loop contiguous.
    const auto other = mesh.vertexCorners[b];
    for (auto ci : mesh.vertexCorners[a]) {
        const auto& face = mesh.faces[mesh.cornerFace[ci]];
        if (face.cornerStart == start || face.cornerCount < 4) continue;
        const auto it = std::lower_bound(other.begin(), other.end(), face.cornerStart);
        if (it != other.end() && *it - face.cornerStart < face.cornerCount) return false;
    }
    return true;
}

// A rigid rotation can change projected triangle quality even when the
// projection still accepts both diagonals. Check both children of each cut
// against the parent normal before choosing by spatial area / perimeter².
static size_t warpedQuadEar(const std::vector<PGVec3d>& pts, const PGVec3d& normal,
                            const PGMeshOpaque& mesh, uint32_t start, double lenTol, size_t projected) {
    std::array<double, 4> scores;
    for (size_t i = 0; i < 4; ++i) {
        const auto& a = pts[(i + 3) % 4];
        const auto& b = pts[i];
        const auto& c = pts[(i + 1) % 4];
        const auto area = cross(sub(b, a), sub(c, a));
        const double twiceArea = length(area);
        const double diagonal = dist(a, c);
        if (!(dot(area, normal) > 0 && twiceArea > 2 * lenTol * lenTol && diagonal > lenTol)) return projected;
        const double perimeter = dist(a, b) + dist(b, c) + diagonal;
        scores[i] = twiceArea / (perimeter * perimeter);
        if (!std::isfinite(scores[i])) return projected;
    }

    // Resolve ties against the same maximum for every loop start and winding.
    const auto* corners = mesh.corners.data() + start;
    const auto best = std::max_element(scores.begin(), scores.end());
    size_t ear = size_t(best - scores.begin());
    for (size_t i = 0; i < 4; ++i) {
        if (scores[i] + 1e-14 >= *best && corners[i].vertexID < corners[ear].vertexID) ear = i;
    }
    if (ear != projected && (!availableDiagonal(mesh, start, 0) || !availableDiagonal(mesh, start, 1)))
        return projected;
    return ear;
}

static bool triangulateFace(
    const std::vector<PGVec3d>& pts,
    const PGVec3d& faceNormal,
    std::vector<std::array<uint32_t, 3>>& outTris,
    const PGMeshOpaque* editMesh, uint32_t start, double lenTol
) {
    outTris.clear();
    size_t n = pts.size();
    if (n < 3) return false;
    if (n == 3) {
        outTris.push_back({0, 1, 2});
        return true;
    }

    std::vector<Vec2d> p2(n);
    projectFace(pts, faceNormal, p2);

    // Signed 2D area to verify CCW orientation
    double signedArea2 = 0.0;
    for (size_t i = 0; i < n; ++i) {
        const auto& a = p2[i];
        const auto& b = p2[(i + 1) % n];
        signedArea2 += (a.x * b.y - b.x * a.y);
    }
    if (signedArea2 < 0.0) {
        for (auto& p : p2) p.x = -p.x;
    }

    // Below about eight corners the bookkeeping costs more than it saves.
    if (n >= 12) {
        clipRememberedEars(p2, outTris);
        return true;
    }

    // Deterministic ear clipping: iterate in index order; pick valid ear
    std::vector<uint32_t> poly(n);
    std::iota(poly.begin(), poly.end(), 0u);

    constexpr double kAreaEps = 1e-12;
    size_t guard = n * n + 16;
    while (poly.size() > 3 && guard-- > 0) {
        size_t m = poly.size();
        bool clipped = false;
        // Prefer convex ear with best minimum angle / non-degenerate quality while deterministic
        size_t bestIdx = m, validEars = 0;
        double bestScore = -1.0;

        for (size_t i = 0; i < m; ++i) {
            uint32_t iPrev = poly[(i + m - 1) % m];
            uint32_t iCurr = poly[i];
            uint32_t iNext = poly[(i + 1) % m];
            const Vec2d& a = p2[iPrev];
            const Vec2d& b = p2[iCurr];
            const Vec2d& c = p2[iNext];

            double cross2 = (b - a).cross(c - a);
            if (cross2 <= kAreaEps) continue; // reflex or collinear

            bool containsOther = false;
            for (size_t k = 0; k < m; ++k) {
                uint32_t idx = poly[k];
                if (idx == iPrev || idx == iCurr || idx == iNext) continue;
                if (pointInTriangle2D(p2[idx], a, b, c, 1e-12)) {
                    containsOther = true;
                    break;
                }
            }
            if (containsOther) continue;
            ++validEars;

            // Quality metric: area / perimeter^2 (favors well-shaped triangles deterministically)
            double perim = (b - a).length() + (c - b).length() + (a - c).length();
            double score = (perim > 1e-15) ? (cross2 / (perim * perim)) : 0.0;
            if (bestIdx == m || score > bestScore + 1e-14) {
                bestScore = score;
                bestIdx = i;
            }
        }

        if (editMesh && n == 4 && validEars == 4)
            bestIdx = warpedQuadEar(pts, faceNormal, *editMesh, start, lenTol, bestIdx);

        if (bestIdx < m) {
            uint32_t iPrev = poly[(bestIdx + m - 1) % m];
            uint32_t iCurr = poly[bestIdx];
            uint32_t iNext = poly[(bestIdx + 1) % m];
            outTris.push_back({iPrev, iCurr, iNext});
            poly.erase(poly.begin() + static_cast<ptrdiff_t>(bestIdx));
            clipped = true;
        }

        if (!clipped) {
            // Relax collinearity epsilon for nearly-collinear vertices
            for (size_t i = 0; i < m; ++i) {
                uint32_t iPrev = poly[(i + m - 1) % m];
                uint32_t iCurr = poly[i];
                uint32_t iNext = poly[(i + 1) % m];
                double cross2 = (p2[iCurr] - p2[iPrev]).cross(p2[iNext] - p2[iPrev]);
                if (cross2 >= -1e-12) {
                    outTris.push_back({iPrev, iCurr, iNext});
                    poly.erase(poly.begin() + static_cast<ptrdiff_t>(i));
                    clipped = true;
                    break;
                }
            }
            if (!clipped) {
                // Fallback fan from poly[0]
                for (size_t i = 1; i + 1 < poly.size(); ++i) {
                    outTris.push_back({poly[0], poly[i], poly[i + 1]});
                }
                return true;
            }
        }
    }
    if (poly.size() == 3) {
        outTris.push_back({poly[0], poly[1], poly[2]});
    }
    return !outTris.empty();
}

bool triangulateFaceLocal(
    const std::vector<PGVec3d>& pts,
    const PGVec3d& faceNormal,
    std::vector<std::array<uint32_t, 3>>& outTris
) {
    return triangulateFace(pts, faceNormal, outTris, nullptr, 0, 0);
}

void triangulateWarpedFace(const std::vector<PGVec3d>& pts, const PGVec3d& faceNormal,
                           const PGMeshOpaque& mesh, uint32_t start, double lenTol,
                           std::vector<std::array<uint32_t, 3>>& outTris) {
    const bool oriented = lengthSq(faceNormal) > 0.5;
    triangulateFace(pts, oriented ? faceNormal : PGVec3d{0, 1, 0}, outTris,
                    oriented ? &mesh : nullptr, start, lenTol);
}

// ============================================================================
// TriangleBVH
// ============================================================================

void TriangleBVH::build(const PGMeshOpaque& mesh) {
    const uint32_t faceCount = static_cast<uint32_t>(mesh.faces.size());
    const size_t cornerCount = mesh.corners.size();
    const bool hasCornerVert = mesh.cornerVert.size() == cornerCount;
    const uint32_t* cVert = hasCornerVert ? mesh.cornerVert.data() : nullptr;
    const PGVertexRecord* verts = mesh.vertices.data();
    const PGFaceRecord* faces = mesh.faces.data();

    auto resolveVert = [&](uint32_t ci) -> uint32_t {
        if (cVert) return cVert[ci];
        auto vit = mesh.vertIndex.find(mesh.corners[ci].vertexID);
        return vit == mesh.vertIndex.end() ? kInvalidIdx : vit->second;
    };

    // Fast parallel extraction when every face is a valid triangle or quad (exact face order preserved).
    bool allTri = faceCount > 0 && hasCornerVert;
    bool allQuad = faceCount > 0 && hasCornerVert;
    if (hasCornerVert) {
        for (uint32_t fi = 0; fi < faceCount; ++fi) {
            const uint32_t cc = faces[fi].cornerCount;
            if (cc != 3) allTri = false;
            if (cc != 4) allQuad = false;
            if (!allTri && !allQuad) break;
        }
    }

    std::vector<TriRef> tris;
    if (allTri && faceCount >= 4096) {
        std::vector<TriRef> raw(faceCount);
        std::vector<uint8_t> ok(faceCount, 0);
        runGeometryRanges(faceCount, 4096, [&](uint32_t begin, uint32_t end) {
            for (uint32_t fi = begin; fi < end; ++fi) {
                const auto& f = faces[fi];
                if (static_cast<size_t>(f.cornerStart) + 3 > cornerCount) continue;
                const uint32_t v0 = cVert[f.cornerStart], v1 = cVert[f.cornerStart + 1], v2 = cVert[f.cornerStart + 2];
                if (v0 == kInvalidIdx || v1 == kInvalidIdx || v2 == kInvalidIdx) continue;
                const PGVec3d& p0 = verts[v0].position;
                const PGVec3d& p1 = verts[v1].position;
                const PGVec3d& p2 = verts[v2].position;
                TriRef tr{};
                tr.faceIdx = fi;
                tr.triInFace = 0;
                tr.v[0] = v0; tr.v[1] = v1; tr.v[2] = v2;
                tr.bounds.min = {std::min({p0.x, p1.x, p2.x}), std::min({p0.y, p1.y, p2.y}), std::min({p0.z, p1.z, p2.z})};
                tr.bounds.max = {std::max({p0.x, p1.x, p2.x}), std::max({p0.y, p1.y, p2.y}), std::max({p0.z, p1.z, p2.z})};
                tr.centroid = mul(add(add(p0, p1), p2), 1.0 / 3.0);
                raw[fi] = tr;
                ok[fi] = 1;
            }
        });
        bool allValid = true;
        for (uint8_t b : ok) if (!b) { allValid = false; break; }
        if (allValid) {
            tris = std::move(raw);
        } else {
            tris.reserve(faceCount);
            for (uint32_t fi = 0; fi < faceCount; ++fi) if (ok[fi]) tris.push_back(raw[fi]);
        }
        buildFromTriangles(mesh.vertices, std::move(tris));
        return;
    }

    if (allQuad && faceCount >= 4096) {
        std::vector<TriRef> raw(static_cast<size_t>(faceCount) * 2);
        std::vector<uint8_t> counts(faceCount, 0);
        runGeometryRanges(faceCount, 4096, [&](uint32_t begin, uint32_t end) {
            std::vector<PGVec3d> fPts(4);
            std::vector<std::array<uint32_t, 3>> localTris;
            for (uint32_t fi = begin; fi < end; ++fi) {
                const auto& f = faces[fi];
                if (static_cast<size_t>(f.cornerStart) + 4 > cornerCount) continue;
                const uint32_t v0 = cVert[f.cornerStart], v1 = cVert[f.cornerStart + 1],
                               v2 = cVert[f.cornerStart + 2], v3 = cVert[f.cornerStart + 3];
                if (v0 == kInvalidIdx || v1 == kInvalidIdx || v2 == kInvalidIdx || v3 == kInvalidIdx) continue;
                const uint32_t vIdxs[4] = {v0, v1, v2, v3};
                fPts[0] = verts[v0].position; fPts[1] = verts[v1].position;
                fPts[2] = verts[v2].position; fPts[3] = verts[v3].position;
                PGVec3d n = computeNewellNormal(fPts);
                cutFace(mesh, fPts, n, localTris);
                uint8_t cnt = static_cast<uint8_t>(std::min<size_t>(2, localTris.size()));
                counts[fi] = cnt;
                for (uint8_t ti = 0; ti < cnt; ++ti) {
                    TriRef tr{};
                    tr.faceIdx = fi;
                    tr.triInFace = ti;
                    tr.v[0] = vIdxs[localTris[ti][0]];
                    tr.v[1] = vIdxs[localTris[ti][1]];
                    tr.v[2] = vIdxs[localTris[ti][2]];
                    const PGVec3d& p0 = verts[tr.v[0]].position;
                    const PGVec3d& p1 = verts[tr.v[1]].position;
                    const PGVec3d& p2 = verts[tr.v[2]].position;
                    tr.bounds.min = {std::min({p0.x, p1.x, p2.x}), std::min({p0.y, p1.y, p2.y}), std::min({p0.z, p1.z, p2.z})};
                    tr.bounds.max = {std::max({p0.x, p1.x, p2.x}), std::max({p0.y, p1.y, p2.y}), std::max({p0.z, p1.z, p2.z})};
                    tr.centroid = mul(add(add(p0, p1), p2), 1.0 / 3.0);
                    raw[static_cast<size_t>(fi) * 2 + ti] = tr;
                }
            }
        });
        bool allTwo = true;
        for (uint8_t c : counts) if (c != 2) { allTwo = false; break; }
        if (allTwo) {
            tris = std::move(raw);
        } else {
            tris.reserve(static_cast<size_t>(faceCount) * 2);
            for (uint32_t fi = 0; fi < faceCount; ++fi) {
                for (uint8_t ti = 0; ti < counts[fi]; ++ti) {
                    tris.push_back(raw[static_cast<size_t>(fi) * 2 + ti]);
                }
            }
        }
        buildFromTriangles(mesh.vertices, std::move(tris));
        return;
    }

    tris.reserve(cornerCount >= 3 * static_cast<size_t>(faceCount)
                 ? cornerCount - 2 * static_cast<size_t>(faceCount) : faceCount);

    std::vector<PGVec3d> fPts;
    std::vector<uint32_t> vIdxs;
    std::vector<std::array<uint32_t, 3>> localTris;

    for (uint32_t fi = 0; fi < faceCount; ++fi) {
        const auto& f = faces[fi];
        if (f.cornerCount < 3 || static_cast<size_t>(f.cornerStart) + f.cornerCount > cornerCount) continue;
        if (f.cornerCount == 3) {
            const uint32_t v0 = resolveVert(f.cornerStart), v1 = resolveVert(f.cornerStart + 1), v2 = resolveVert(f.cornerStart + 2);
            if (v0 == kInvalidIdx || v1 == kInvalidIdx || v2 == kInvalidIdx) continue;
            const PGVec3d& p0 = verts[v0].position;
            const PGVec3d& p1 = verts[v1].position;
            const PGVec3d& p2 = verts[v2].position;
            TriRef tr{};
            tr.faceIdx = fi;
            tr.triInFace = 0;
            tr.v[0] = v0; tr.v[1] = v1; tr.v[2] = v2;
            tr.bounds.min = {std::min({p0.x, p1.x, p2.x}), std::min({p0.y, p1.y, p2.y}), std::min({p0.z, p1.z, p2.z})};
            tr.bounds.max = {std::max({p0.x, p1.x, p2.x}), std::max({p0.y, p1.y, p2.y}), std::max({p0.z, p1.z, p2.z})};
            tr.centroid = mul(add(add(p0, p1), p2), 1.0 / 3.0);
            tris.push_back(tr);
            continue;
        }
        fPts.resize(f.cornerCount);
        vIdxs.resize(f.cornerCount);
        bool validFace = true;
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            const uint32_t vi = resolveVert(f.cornerStart + k);
            if (vi == kInvalidIdx) { validFace = false; break; }
            vIdxs[k] = vi;
            fPts[k] = verts[vi].position;
        }
        if (!validFace) continue;

        PGVec3d n = computeNewellNormal(fPts);
        cutFace(mesh, fPts, n, localTris);
        for (uint32_t ti = 0; ti < localTris.size(); ++ti) {
            TriRef tr{};
            tr.faceIdx = fi;
            tr.triInFace = ti;
            tr.v[0] = vIdxs[localTris[ti][0]];
            tr.v[1] = vIdxs[localTris[ti][1]];
            tr.v[2] = vIdxs[localTris[ti][2]];
            const PGVec3d& p0 = verts[tr.v[0]].position;
            const PGVec3d& p1 = verts[tr.v[1]].position;
            const PGVec3d& p2 = verts[tr.v[2]].position;
            tr.bounds.min = {std::min({p0.x, p1.x, p2.x}), std::min({p0.y, p1.y, p2.y}), std::min({p0.z, p1.z, p2.z})};
            tr.bounds.max = {std::max({p0.x, p1.x, p2.x}), std::max({p0.y, p1.y, p2.y}), std::max({p0.z, p1.z, p2.z})};
            tr.centroid = mul(add(add(p0, p1), p2), 1.0 / 3.0);
            tris.push_back(tr);
        }
    }
    buildFromTriangles(mesh.vertices, std::move(tris));
}

void TriangleBVH::buildFromTriangles(const std::vector<PGVertexRecord>& verts, std::vector<TriRef>&& tris) {
    (void)verts;
    tris_ = std::move(tris);
    nodes_.clear();
    if (tris_.empty()) return;
    // Leaves hold up to four triangles. The vector can grow for uneven splits.
    nodes_.reserve(tris_.size());

    // For large meshes, split the top 4 levels serially into <=16 disjoint ranges, then build
    // each subtree in parallel into its own vector and stitch preserving exact parent < child order
    // and bit-exact tris_ partitioning order.
    if (tris_.size() >= 16384) {
        struct PendingTask { uint32_t parentNode; bool isLeft; uint32_t start; uint32_t count; };
        std::vector<PendingTask> tasks;
        tasks.reserve(16);

        std::function<uint32_t(uint32_t, uint32_t, uint32_t)> splitTop = [&](uint32_t start, uint32_t count, uint32_t depth) -> uint32_t {
            uint32_t nodeIdx = static_cast<uint32_t>(nodes_.size());
            nodes_.push_back(Node{});

            AABB3d box;
            AABB3d cbox;
            for (uint32_t i = start; i < start + count; ++i) {
                box.expand(tris_[i].bounds);
                cbox.expand(tris_[i].centroid);
            }
            nodes_[nodeIdx].bounds = box;

            if (count <= 4) {
                nodes_[nodeIdx].firstTri = start;
                nodes_[nodeIdx].triCount = count;
                return nodeIdx;
            }

            PGVec3d ext = cbox.extent();
            int axis = 0;
            if (ext.y > ext.x && ext.y >= ext.z) axis = 1;
            else if (ext.z > ext.x && ext.z > ext.y) axis = 2;

            double split = getCoord(cbox.center(), axis);
            auto midIt = std::partition(tris_.begin() + start, tris_.begin() + start + count, [&](const TriRef& t) {
                return getCoord(t.centroid, axis) < split;
            });
            uint32_t mid = static_cast<uint32_t>(midIt - tris_.begin());
            if (mid == start || mid == start + count) {
                mid = start + count / 2;
                std::nth_element(tris_.begin() + start, tris_.begin() + mid, tris_.begin() + start + count,
                                 [&](const TriRef& a, const TriRef& b) {
                                     return getCoord(a.centroid, axis) < getCoord(b.centroid, axis);
                                 });
            }

            uint32_t leftCount = mid - start;
            uint32_t rightCount = start + count - mid;
            if (depth >= 3 || leftCount < 1024 || rightCount < 1024) {
                tasks.push_back({nodeIdx, true, start, leftCount});
                tasks.push_back({nodeIdx, false, mid, rightCount});
            } else {
                uint32_t left = splitTop(start, leftCount, depth + 1);
                uint32_t right = splitTop(mid, rightCount, depth + 1);
                nodes_[nodeIdx].left = left;
                nodes_[nodeIdx].right = right;
            }
            nodes_[nodeIdx].triCount = 0;
            return nodeIdx;
        };

        splitTop(0, static_cast<uint32_t>(tris_.size()), 0);
        if (!tasks.empty()) {
            std::vector<std::vector<Node>> subTrees(tasks.size());
            runGeometryRanges(static_cast<uint32_t>(tasks.size()), 1, [&](uint32_t begin, uint32_t end) {
                for (uint32_t ti = begin; ti < end; ++ti) {
                    const auto& task = tasks[ti];
                    auto& local = subTrees[ti];
                    local.reserve(task.count);
                    std::function<uint32_t(uint32_t, uint32_t)> buildLocal = [&](uint32_t s, uint32_t c) -> uint32_t {
                        uint32_t idx = static_cast<uint32_t>(local.size());
                        local.push_back(Node{});
                        AABB3d b, cb;
                        for (uint32_t i = s; i < s + c; ++i) {
                            b.expand(tris_[i].bounds);
                            cb.expand(tris_[i].centroid);
                        }
                        local[idx].bounds = b;
                        if (c <= 4) {
                            local[idx].firstTri = s;
                            local[idx].triCount = c;
                            return idx;
                        }
                        PGVec3d e = cb.extent();
                        int ax = 0;
                        if (e.y > e.x && e.y >= e.z) ax = 1;
                        else if (e.z > e.x && e.z > e.y) ax = 2;
                        double sp = getCoord(cb.center(), ax);
                        auto it = std::partition(tris_.begin() + s, tris_.begin() + s + c, [&](const TriRef& t) {
                            return getCoord(t.centroid, ax) < sp;
                        });
                        uint32_t m = static_cast<uint32_t>(it - tris_.begin());
                        if (m == s || m == s + c) {
                            m = s + c / 2;
                            std::nth_element(tris_.begin() + s, tris_.begin() + m, tris_.begin() + s + c,
                                             [&](const TriRef& a, const TriRef& b2) {
                                                 return getCoord(a.centroid, ax) < getCoord(b2.centroid, ax);
                                             });
                        }
                        uint32_t l = buildLocal(s, m - s);
                        uint32_t r = buildLocal(m, s + c - m);
                        local[idx].left = l;
                        local[idx].right = r;
                        local[idx].triCount = 0;
                        return idx;
                    };
                    buildLocal(task.start, task.count);
                }
            });
            size_t totalNodes = nodes_.size();
            for (const auto& sub : subTrees) totalNodes += sub.size();
            nodes_.reserve(totalNodes);
            for (size_t ti = 0; ti < tasks.size(); ++ti) {
                const uint32_t base = static_cast<uint32_t>(nodes_.size());
                const auto& task = tasks[ti];
                if (task.isLeft) nodes_[task.parentNode].left = base;
                else nodes_[task.parentNode].right = base;
                for (Node n : subTrees[ti]) {
                    if (!n.isLeaf()) {
                        n.left += base;
                        n.right += base;
                    }
                    nodes_.push_back(n);
                }
            }
            return;
        }
        return;
    }

    buildNode(0, static_cast<uint32_t>(tris_.size()));
}

uint32_t TriangleBVH::buildNode(uint32_t start, uint32_t count) {
    uint32_t nodeIdx = static_cast<uint32_t>(nodes_.size());
    nodes_.push_back(Node{});

    AABB3d box;
    AABB3d cbox;
    for (uint32_t i = start; i < start + count; ++i) {
        box.expand(tris_[i].bounds);
        cbox.expand(tris_[i].centroid);
    }
    nodes_[nodeIdx].bounds = box;

    if (count <= 4) {
        nodes_[nodeIdx].firstTri = start;
        nodes_[nodeIdx].triCount = count;
        return nodeIdx;
    }

    PGVec3d ext = cbox.extent();
    int axis = 0;
    if (ext.y > ext.x && ext.y >= ext.z) axis = 1;
    else if (ext.z > ext.x && ext.z > ext.y) axis = 2;

    double split = getCoord(cbox.center(), axis);
    auto midIt = std::partition(tris_.begin() + start, tris_.begin() + start + count, [&](const TriRef& t) {
        return getCoord(t.centroid, axis) < split;
    });
    uint32_t mid = static_cast<uint32_t>(midIt - tris_.begin());
    if (mid == start || mid == start + count) {
        mid = start + count / 2;
        std::nth_element(tris_.begin() + start, tris_.begin() + mid, tris_.begin() + start + count,
                         [&](const TriRef& a, const TriRef& b) {
                             return getCoord(a.centroid, axis) < getCoord(b.centroid, axis);
                         });
    }

    uint32_t left = buildNode(start, mid - start);
    uint32_t right = buildNode(mid, start + count - mid);
    nodes_[nodeIdx].left = left;
    nodes_[nodeIdx].right = right;
    nodes_[nodeIdx].triCount = 0;
    return nodeIdx;
}

void TriangleBVH::refit(const std::vector<PGVertexRecord>& verts) {
    if (nodes_.empty()) return;
    refitNode(0, verts);
}

void TriangleBVH::refitNode(uint32_t nodeIdx, const std::vector<PGVertexRecord>& verts) {
    auto& node = nodes_[nodeIdx];
    if (node.isLeaf()) {
        AABB3d b;
        for (uint32_t i = node.firstTri; i < node.firstTri + node.triCount; ++i) {
            auto& tr = tris_[i];
            tr.bounds = AABB3d{};
            tr.bounds.expand(verts[tr.v[0]].position);
            tr.bounds.expand(verts[tr.v[1]].position);
            tr.bounds.expand(verts[tr.v[2]].position);
            tr.centroid = mul(add(add(verts[tr.v[0]].position, verts[tr.v[1]].position),
                                  verts[tr.v[2]].position), 1.0 / 3.0);
            b.expand(tr.bounds);
        }
        node.bounds = b;
    } else {
        refitNode(node.left, verts);
        refitNode(node.right, verts);
        AABB3d b = nodes_[node.left].bounds;
        b.expand(nodes_[node.right].bounds);
        node.bounds = b;
    }
}

bool TriangleBVH::raycast(
    const PGMeshOpaque& mesh,
    const PGVec3d& origin,
    const PGVec3d& dir,
    PGRayHit& outHit
) const {
    std::memset(&outHit, 0, sizeof(PGRayHit));
    outHit.hit = false;
    if (nodes_.empty()) return false;
    PGVec3d d = normalize(dir, 1e-15);
    if (lengthSq(d) < 0.5) return false;

    PGVec3d invDir{
        std::abs(d.x) > 1e-18 ? 1.0 / d.x : 1e30,
        std::abs(d.y) > 1e-18 ? 1.0 / d.y : 1e30,
        std::abs(d.z) > 1e-18 ? 1.0 / d.z : 1e30
    };

    double bestT = std::numeric_limits<double>::infinity();
    uint32_t bestTriIdx = kInvalidIdx;

    double rootEntry = 0.0;
    if (!nodes_[0].bounds.intersectRayT(origin, invDir, 0.0, bestT, rootEntry)) return false;

    uint32_t stackBuf[128];
    uint32_t sp = 0;
    std::vector<uint32_t> overflow;
    auto push = [&](uint32_t ni) {
        if (sp < 128) stackBuf[sp++] = ni;
        else overflow.push_back(ni);
    };
    push(0);

    while (sp > 0 || !overflow.empty()) {
        uint32_t ni;
        if (!overflow.empty()) { ni = overflow.back(); overflow.pop_back(); }
        else { ni = stackBuf[--sp]; }
        const auto& node = nodes_[ni];

        if (node.isLeaf()) {
            for (uint32_t i = node.firstTri; i < node.firstTri + node.triCount; ++i) {
                const auto& tr = tris_[i];
                const auto& p0 = mesh.vertices[tr.v[0]].position;
                const auto& p1 = mesh.vertices[tr.v[1]].position;
                const auto& p2 = mesh.vertices[tr.v[2]].position;
                double t = 0, u = 0, v = 0;
                if (rayTriangleIntersect(origin, d, p0, p1, p2, t, u, v)) {
                    if (t < bestT) {
                        bestT = t;
                        bestTriIdx = i;
                    }
                }
            }
        } else {
            double tL = 0.0, tR = 0.0;
            const bool hitL = nodes_[node.left].bounds.intersectRayT(origin, invDir, 0.0, bestT, tL);
            const bool hitR = nodes_[node.right].bounds.intersectRayT(origin, invDir, 0.0, bestT, tR);
            if (hitL && hitR) {
                if (tL <= tR) { push(node.right); push(node.left); }
                else { push(node.left); push(node.right); }
            } else if (hitL) {
                push(node.left);
            } else if (hitR) {
                push(node.right);
            }
        }
    }

    if (bestTriIdx == kInvalidIdx) return false;

    const auto& tr = tris_[bestTriIdx];
    const auto& face = mesh.faces[tr.faceIdx];
    PGVec3d hitPt = add(origin, mul(d, bestT));

    // Compute face normal
    const auto& p0 = mesh.vertices[tr.v[0]].position;
    const auto& p1 = mesh.vertices[tr.v[1]].position;
    const auto& p2 = mesh.vertices[tr.v[2]].position;
    PGVec3d triN = normalize(cross(sub(p1, p0), sub(p2, p0)));

    // Find nearest vertex and nearest edge on the hit face
    uint64_t nearestVertID = 0;
    double bestVDist = std::numeric_limits<double>::infinity();
    uint64_t nearestEdgeID = 0;
    double bestEDist = std::numeric_limits<double>::infinity();
    const bool hasCV = mesh.cornerVert.size() == mesh.corners.size();

    for (uint32_t k = 0; k < face.cornerCount; ++k) {
        const uint32_t ciA = face.cornerStart + k;
        const uint32_t ciB = face.cornerStart + ((k + 1) % face.cornerCount);
        const auto& c = mesh.corners[ciA];
        const auto& cn = mesh.corners[ciB];
        uint32_t viA = hasCV ? mesh.cornerVert[ciA] : kInvalidIdx;
        uint32_t viB = hasCV ? mesh.cornerVert[ciB] : kInvalidIdx;
        if (viA == kInvalidIdx) { auto it = mesh.vertIndex.find(c.vertexID); if (it == mesh.vertIndex.end()) continue; viA = it->second; }
        if (viB == kInvalidIdx) { auto it = mesh.vertIndex.find(cn.vertexID); if (it == mesh.vertIndex.end()) continue; viB = it->second; }
        const PGVec3d& pa = mesh.vertices[viA].position;
        const PGVec3d& pb = mesh.vertices[viB].position;

        double vd = distSq(hitPt, pa);
        if (vd < bestVDist || (vd == bestVDist && c.vertexID < nearestVertID)) {
            bestVDist = vd;
            nearestVertID = c.vertexID;
        }

        // Point to segment distance
        PGVec3d ab = sub(pb, pa);
        double ab2 = lengthSq(ab);
        double s = (ab2 > 1e-18) ? std::clamp(dot(sub(hitPt, pa), ab) / ab2, 0.0, 1.0) : 0.0;
        PGVec3d closest = add(pa, mul(ab, s));
        double ed = distSq(hitPt, closest);
        if (ed < bestEDist || (ed == bestEDist && c.edgeID < nearestEdgeID)) {
            bestEDist = ed;
            nearestEdgeID = c.edgeID;
        }
    }

    outHit.hit = true;
    outHit.distance = bestT;
    outHit.point = hitPt;
    outHit.normal = triN;
    outHit.faceID = face.id;
    outHit.nearestVertexID = nearestVertID;
    outHit.nearestEdgeID = nearestEdgeID;
    outHit.triangleIndex = bestTriIdx;
    return true;
}

void TriangleBVH::querySphere(const PGVec3d& center, double radius, std::vector<uint32_t>& outTriIndices) const {
    outTriIndices.clear();
    if (nodes_.empty() || radius < 0.0) return;
    querySphereNode(0, center, radius, outTriIndices);
}

void TriangleBVH::querySphereNode(uint32_t nodeIdx, const PGVec3d& center, double radius, std::vector<uint32_t>& out) const {
    const auto& node = nodes_[nodeIdx];
    if (!node.bounds.overlapsSphere(center, radius)) return;
    if (node.isLeaf()) {
        for (uint32_t i = node.firstTri; i < node.firstTri + node.triCount; ++i) {
            if (tris_[i].bounds.overlapsSphere(center, radius)) {
                out.push_back(i);
            }
        }
    } else {
        querySphereNode(node.left, center, radius, out);
        querySphereNode(node.right, center, radius, out);
    }
}

void TriangleBVH::queryAABBNode(uint32_t nodeIdx, const AABB3d& box, double eps, std::vector<uint32_t>& out) const {
    const auto& node = nodes_[nodeIdx];
    if (!node.bounds.overlaps(box, eps)) return;
    if (node.isLeaf()) {
        for (uint32_t i = node.firstTri; i < node.firstTri + node.triCount; ++i) {
            if (tris_[i].bounds.overlaps(box, eps)) {
                out.push_back(i);
            }
        }
    } else {
        queryAABBNode(node.left, box, eps, out);
        queryAABBNode(node.right, box, eps, out);
    }
}

void TriangleBVH::findIntersectingFaces(const PGMeshOpaque& mesh, std::vector<uint64_t>& outFaceIDs) const {
    outFaceIDs.clear();
    if (nodes_.empty() || tris_.size() < 2) return;

    // Query once per leaf. Its union box conservatively covers every
    // constituent triangle, even when the neighboring leaf is in another
    // worker's range. Keep the original j > i order for the exact tests.
    const double eps = std::max(1e-9, mesh.tolerance);
    std::vector<std::atomic<bool>> hits(mesh.faces.size());
    auto scan = [&](uint32_t begin, uint32_t end) {
        std::vector<uint32_t> candidates;
        for (uint32_t n = begin; n < end; ++n) {
            const auto& node = nodes_[n];
            if (!node.isLeaf()) continue;
            candidates.clear();
            queryAABBNode(0, node.bounds, eps, candidates);
            for (uint32_t i = node.firstTri; i < node.firstTri + node.triCount; ++i) {
                const auto& a = tris_[i];
                for (uint32_t j : candidates) {
                    if (j <= i) continue;
                    const auto& b = tris_[j];
                    if (a.faceIdx == b.faceIdx || !b.bounds.overlaps(a.bounds, eps)) continue;
                    auto shared = [&](uint32_t v) { return v == b.v[0] || v == b.v[1] || v == b.v[2]; };
                    if (shared(a.v[0]) || shared(a.v[1]) || shared(a.v[2])) continue;
                    PGVec3d ap[3], bp[3];
                    for (int k = 0; k < 3; ++k) {
                        ap[k] = mesh.vertices[a.v[k]].position;
                        bp[k] = mesh.vertices[b.v[k]].position;
                    }
                    if (trianglesIntersect3D(ap, bp, eps)) {
                        hits[a.faceIdx].store(true, std::memory_order_relaxed);
                        hits[b.faceIdx].store(true, std::memory_order_relaxed);
                    }
                }
            }
        }
    };
    runGeometryRanges(static_cast<uint32_t>(nodes_.size()), 4096, scan);
    for (size_t i = 0; i < hits.size(); ++i) {
        if (hits[i].load(std::memory_order_relaxed)) outFaceIDs.push_back(mesh.faces[i].id);
    }
    std::sort(outFaceIDs.begin(), outFaceIDs.end());
    outFaceIDs.erase(std::unique(outFaceIDs.begin(), outFaceIDs.end()), outFaceIDs.end());
}

// ============================================================================
// Mesh Builder & Helpers
// ============================================================================

PGMeshOpaque* buildMeshFromSpecs(
    const uint8_t uuid[16],
    uint64_t startNextID,
    const std::vector<PGVertexRecord>& vertices,
    const std::vector<FaceSpec>& faceSpecs,
    const std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash>* preservedEdges,
    bool pruneUnusedVertices
) {
    auto m = std::make_unique<PGMeshOpaque>();
    if (uuid) std::memcpy(m->uuid, uuid, 16);
    m->nextID = std::max<uint64_t>(1, startNextID);
    size_t cornerCount = 0;
    for (const auto& fs : faceSpecs) if (fs.vertexIDs.size() >= 3) cornerCount += fs.vertexIDs.size();
    m->vertices.reserve(vertices.size());
    m->faces.reserve(faceSpecs.size());
    m->corners.reserve(cornerCount);

    auto bumpID = [&](uint64_t id) {
        if (id >= m->nextID) m->nextID = id + 1;
    };

    std::unordered_set<uint64_t> usedVerts;
    if (pruneUnusedVertices) {
        usedVerts.reserve(vertices.size());
        for (const auto& fs : faceSpecs) {
            for (uint64_t vid : fs.vertexIDs) usedVerts.insert(vid);
        }
    }

    for (const auto& v : vertices) {
        if (pruneUnusedVertices && usedVerts.find(v.id) == usedVerts.end()) continue;
        PGVertexRecord vr = v;
        if (vr.id == 0) vr.id = m->allocID();
        else bumpID(vr.id);
        m->vertices.push_back(vr);
    }

    EdgeFinder known(cornerCount);
    auto getOrCreateEdge = [&](uint64_t u, uint64_t v) -> uint64_t {
        EdgeKey key(u, v);
        uint32_t* slot = known.find(key.a, key.b, m->edges);
        if (*slot != UINT32_MAX) return m->edges[*slot].id;
        *slot = static_cast<uint32_t>(m->edges.size());

        PGEdgeRecord er{};
        er.v0 = key.a;
        er.v1 = key.b;
        if (preservedEdges) {
            auto pit = preservedEdges->find(key);
            if (pit != preservedEdges->end()) {
                er.id = pit->second.first;
                er.flags = pit->second.second;
            }
        }
        if (er.id == 0) er.id = m->allocID();
        else bumpID(er.id);
        m->edges.push_back(er);
        return er.id;
    };

    for (const auto& fs : faceSpecs) {
        if (fs.vertexIDs.size() < 3) continue;
        PGFaceRecord fr{};
        fr.id = (fs.id != 0) ? fs.id : m->allocID();
        bumpID(fr.id);
        fr.cornerStart = static_cast<uint32_t>(m->corners.size());
        fr.cornerCount = static_cast<uint32_t>(fs.vertexIDs.size());
        fr.materialSlot = fs.materialSlot;
        fr.flags = fs.flags;

        for (size_t k = 0; k < fs.vertexIDs.size(); ++k) {
            uint64_t v0 = fs.vertexIDs[k];
            uint64_t v1 = fs.vertexIDs[(k + 1) % fs.vertexIDs.size()];
            uint64_t eid = getOrCreateEdge(v0, v1);

            PGCornerRecord cr{};
            cr.id = (k < fs.cornerIDs.size() && fs.cornerIDs[k] != 0) ? fs.cornerIDs[k] : m->allocID();
            bumpID(cr.id);
            cr.vertexID = v0;
            cr.edgeID = eid;
            cr.uv = (k < fs.uvs.size()) ? fs.uvs[k] : PGVec2f{0.0f, 0.0f};
            cr.splitNormal = (k < fs.splitNormals.size()) ? fs.splitNormals[k] : PGVec3f{0.0f, 0.0f, 0.0f};
            cr.flags = (k < fs.cornerFlags.size()) ? fs.cornerFlags[k] : PG_CORNER_NONE;
            m->corners.push_back(cr);
        }
        m->faces.push_back(fr);
    }

    m->rebuildTopology();
    return m.release();
}

std::optional<FaceFault> findFaceFault(const std::vector<PGVec3d>& points, double tol, std::vector<std::array<uint32_t, 3>>& triangles) {
    const double areaTol = tol * tol;
    const PGVec3d normal = computeNewellNormal(points);
    if (lengthSq(normal) < 0.5) return FaceFault{0.0, areaTol, "A face has no area"};
    const double area = computePolygonArea(points, normal);
    if (area < areaTol) return FaceFault{area, areaTol, "A face is almost without area"};
    if (isPolygonSelfCrossing2D(points, normal, tol)) return FaceFault{0.0, tol, "The outline of a face crosses itself"};
    // Check triangulation produces non-degenerate triangles
    triangulateFaceLocal(points, normal, triangles);
    for (const auto& t : triangles) {
        const double part = 0.5 * length(cross(sub(points[t[1]], points[t[0]]), sub(points[t[2]], points[t[0]])));
        if (part < areaTol) return FaceFault{part, areaTol, "Three neighboring corners of a face lie on one line"};
    }
    return std::nullopt;
}

PGStatus validateAndPublish(
    PGMeshOpaque* candidate,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    PGTraceSpan trace("Mesh.publish");
    if (!candidate) return PG_ERR_OUT_OF_MEMORY;
    PGStatus st = pg_mesh_validate(candidate, outDiagnostics);
    if (st != PG_OK) {
        pg_mesh_release(candidate);
        if (outMesh) *outMesh = nullptr;
        return st;
    }
    if (outMesh) {
        *outMesh = candidate;
    } else {
        pg_mesh_release(candidate);
    }
    return PG_OK;
}

bool meshHasSplitNormals(const PGMeshOpaque& mesh) {
    for (const auto& c : mesh.corners) {
        if (c.flags & PG_CORNER_HAS_SPLIT_NORMAL) return true;
    }
    return false;
}

std::vector<PGVec3d> computeVertexNormals(const PGMeshOpaque& mesh) {
    PGTraceSpan trace("Mesh.normals");
    std::vector<PGVec3d> vNormals(mesh.vertices.size(), {0.0, 0.0, 0.0});
    const bool hasCV = mesh.cornerVert.size() == mesh.corners.size();
    const uint32_t* cVert = hasCV ? mesh.cornerVert.data() : nullptr;
    std::vector<PGVec3d> fPts;
    std::vector<uint32_t> fVerts;
    for (uint32_t fi = 0; fi < mesh.faces.size(); ++fi) {
        const auto& f = mesh.faces[fi];
        if (f.cornerCount < 3) continue;
        fPts.resize(f.cornerCount);
        fVerts.resize(f.cornerCount);
        bool ok = true;
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            uint32_t vi = hasCV ? cVert[f.cornerStart + k] : kInvalidIdx;
            if (vi == kInvalidIdx) {
                auto it = mesh.vertIndex.find(mesh.corners[f.cornerStart + k].vertexID);
                if (it == mesh.vertIndex.end()) { ok = false; break; }
                vi = it->second;
            }
            fVerts[k] = vi;
            fPts[k] = mesh.vertices[vi].position;
        }
        if (!ok) continue;
        PGVec3d fn = computeNewellNormal(fPts);
        double area = computePolygonArea(fPts, fn);
        PGVec3d weighted = mul(fn, std::max(area, 1e-12));
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            vNormals[fVerts[k]] = add(vNormals[fVerts[k]], weighted);
        }
    }
    for (auto& vn : vNormals) {
        double l = length(vn);
        vn = (l > 1e-15) ? mul(vn, 1.0 / l) : PGVec3d{0.0, 1.0, 0.0};
    }
    return vNormals;
}

} // namespace pg

// ============================================================================
// C API: Memory & Cleanup
// ============================================================================

namespace {
// A stroke typically sends many rays to one immutable snapshot. Keep just
// the last acceleration structure, never a tree per version in undo history.
// The caller holds a mesh reference for the query. Final release clears the
// non-owning key before its address can be recycled. UUIDs survive edits.
std::mutex rayMutex;
PGMeshRef rayTarget = nullptr;
std::shared_ptr<const TriangleBVH> rayTree;

std::shared_ptr<const TriangleBVH> rayIndex(PGMeshRef mesh) {
    {
        std::lock_guard guard(rayMutex);
        if (rayTarget == mesh) return rayTree;
    }
    // Build, traverse and free displaced trees outside the lock.
    auto built = std::make_shared<TriangleBVH>();
    built->build(*mesh);
    std::shared_ptr<const TriangleBVH> displaced;
    std::lock_guard guard(rayMutex);
    displaced.swap(rayTree);
    rayTarget = mesh;
    rayTree = built;
    return built;
}
} // namespace

void pg_mesh_retain(PGMeshRef mesh) {
    if (mesh) mesh->refCount.fetch_add(1, std::memory_order_relaxed);
}

void pg_mesh_release(PGMeshRef mesh) {
    if (mesh && mesh->refCount.fetch_sub(1, std::memory_order_acq_rel) == 1) {
        std::shared_ptr<const TriangleBVH> expired;
        {
            std::lock_guard guard(rayMutex);
            if (rayTarget == mesh) {
                rayTarget = nullptr;
                expired.swap(rayTree);
            }
        }
        delete mesh;
    }
}

void PGMeshOpaque::copyVertexStateTo(PGMeshOpaque& out, std::vector<PGVertexRecord> points) const {
    std::memcpy(out.uuid, uuid, sizeof(uuid));
    out.nextID = nextID;
    out.quadSplits = quadSplits;
    out.readOnlyPreview = readOnlyPreview;
    out.vertices = std::move(points);
    out.faces = faces;
    out.layers = layers;
    out.cachedBounds = cachedBounds;
    out.tolerance = tolerance;
    out.folded = folded;
    out.steadyCuts = steadyCuts;
}

std::unique_ptr<PGMeshOpaque> PGMeshOpaque::copyForVertexEdit(std::vector<PGVertexRecord> points) const {
    auto copy = std::make_unique<PGMeshOpaque>(sharedTopo, records);
    copyVertexStateTo(*copy, std::move(points));
    return copy;
}

PGMeshRef pg_mesh_clone(PGMeshRef mesh) {
    PGTraceSpan trace("Mesh.clone");
    if (!mesh) return nullptr;
    try {
        // The general clone can be edited. Only its derived topology is immutable.
        auto c = std::make_unique<PGMeshOpaque>(mesh->sharedTopo);
        mesh->copyVertexStateTo(*c, mesh->vertices);
        c->edges = mesh->edges;
        c->corners = mesh->corners;
        return c.release();
    } catch (...) {
        return nullptr;
    }
}

void pg_display_mesh_release(PGDisplayMeshRef displayMesh) {
    delete displayMesh;
}

void pg_diagnostic_list_free(PGDiagnosticList* list) {
    if (!list) return;
    std::free(list->items);
    list->items = nullptr;
    list->count = 0;
}

void pg_id_list_free(PGIDList* list) {
    if (!list) return;
    std::free(list->ids);
    list->ids = nullptr;
    list->count = 0;
}

void pg_remap_table_free(PGRemapTable* table) {
    if (!table) return;
    std::free(table->vertexRemaps);
    std::free(table->edgeRemaps);
    std::free(table->faceRemaps);
    pg_id_list_free(&table->createdVertices);
    pg_id_list_free(&table->createdEdges);
    pg_id_list_free(&table->createdFaces);
    pg_id_list_free(&table->deletedVertices);
    pg_id_list_free(&table->deletedEdges);
    pg_id_list_free(&table->deletedFaces);
    pg_id_list_free(&table->selectedResult);
    std::memset(table, 0, sizeof(PGRemapTable));
}

void pg_byte_buffer_free(PGByteBuffer* buf) {
    if (!buf) return;
    std::free(buf->data);
    buf->data = nullptr;
    buf->size = 0;
}

void pg_inspection_report_free(PGInspectionReport* report) {
    if (!report) return;
    pg_id_list_free(&report->boundaryEdges);
    pg_id_list_free(&report->degenerateFaces);
    pg_id_list_free(&report->nonManifoldEdges);
    pg_id_list_free(&report->intersectingFaces);
    pg_id_list_free(&report->unmappedCorners);
    std::memset(report, 0, sizeof(PGInspectionReport));
}

void pg_uv_analysis_free(PGUVAnalysis* analysis) {
    if (!analysis) return;
    pg_id_list_free(&analysis->overlappingFaces);
    pg_id_list_free(&analysis->flippedFaces);
    pg_id_list_free(&analysis->collapsedFaces);
    std::memset(analysis, 0, sizeof(PGUVAnalysis));
}

void pg_uv_island_list_free(PGUVIslandList* list) {
    if (!list) return;
    if (list->islands) {
        for (size_t i = 0; i < list->count; ++i) {
            pg_id_list_free(&list->islands[i].faceIDs);
            pg_id_list_free(&list->islands[i].cornerIDs);
        }
        std::free(list->islands);
    }
    list->islands = nullptr;
    list->count = 0;
}

// ============================================================================
// C API: Core Accessors
// ============================================================================

void pg_mesh_get_uuid(PGMeshRef mesh, uint8_t outUUID[16]) {
    if (!outUUID) return;
    if (!mesh) { std::memset(outUUID, 0, 16); return; }
    std::memcpy(outUUID, mesh->uuid, 16);
}

void pg_mesh_set_uuid(PGMeshRef mesh, const uint8_t uuid[16]) {
    if (!mesh || !uuid) return;
    std::memcpy(mesh->uuid, uuid, 16);
}

uint64_t pg_mesh_get_next_element_id(PGMeshRef mesh) {
    return mesh ? mesh->nextID : 0;
}

bool pg_mesh_is_read_only_preview(PGMeshRef mesh) {
    return mesh ? mesh->readOnlyPreview : false;
}

size_t pg_mesh_vertex_count(PGMeshRef mesh) { return mesh ? mesh->vertices.size() : 0; }
size_t pg_mesh_edge_count(PGMeshRef mesh) { return mesh ? mesh->edges.size() : 0; }
size_t pg_mesh_face_count(PGMeshRef mesh) { return mesh ? mesh->faces.size() : 0; }
size_t pg_mesh_corner_count(PGMeshRef mesh) { return mesh ? mesh->corners.size() : 0; }

size_t pg_mesh_estimated_memory_bytes(PGMeshRef mesh) {
    if (!mesh) return 0;
    size_t bytes = sizeof(PGMeshOpaque);
    if (mesh->quadSplits) bytes += mesh->quadSplits->retainedBytes();
    if (auto plan = std::atomic_load(&mesh->replicaPlan)) bytes += plan->retainedBytes;
    bytes += mesh->vertices.size() * sizeof(PGVertexRecord);
    bytes += mesh->edges.size() * sizeof(PGEdgeRecord);
    bytes += mesh->faces.size() * sizeof(PGFaceRecord);
    bytes += mesh->corners.size() * sizeof(PGCornerRecord);
    bytes += mesh->corners.size() * sizeof(uint32_t) * 4;
    bytes += (mesh->vertices.size() + mesh->edges.size() + mesh->faces.size() + mesh->corners.size()) * 24;
    return bytes;
}

const PGVertexRecord* pg_mesh_vertices(PGMeshRef mesh) {
    return (mesh && !mesh->vertices.empty()) ? mesh->vertices.data() : nullptr;
}
const PGEdgeRecord* pg_mesh_edges(PGMeshRef mesh) {
    return (mesh && !mesh->edges.empty()) ? mesh->edges.data() : nullptr;
}
const PGFaceRecord* pg_mesh_faces(PGMeshRef mesh) {
    return (mesh && !mesh->faces.empty()) ? mesh->faces.data() : nullptr;
}
const PGCornerRecord* pg_mesh_corners(PGMeshRef mesh) {
    return (mesh && !mesh->corners.empty()) ? mesh->corners.data() : nullptr;
}

uint32_t pg_mesh_vertex_index(PGMeshRef mesh, uint64_t vertexID) {
    if (!mesh) return UINT32_MAX;
    auto it = mesh->vertIndex.find(vertexID);
    return it == mesh->vertIndex.end() ? UINT32_MAX : it->second;
}

bool pg_mesh_find_vertex(PGMeshRef mesh, uint64_t vertexID, PGVertexRecord* outRec) {
    if (!mesh) return false;
    auto it = mesh->vertIndex.find(vertexID);
    if (it == mesh->vertIndex.end()) return false;
    if (outRec) *outRec = mesh->vertices[it->second];
    return true;
}

bool pg_mesh_find_edge(PGMeshRef mesh, uint64_t edgeID, PGEdgeRecord* outRec) {
    if (!mesh) return false;
    auto it = mesh->edgeIndex.find(edgeID);
    if (it == mesh->edgeIndex.end()) return false;
    if (outRec) *outRec = mesh->edges[it->second];
    return true;
}

bool pg_mesh_find_face(PGMeshRef mesh, uint64_t faceID, PGFaceRecord* outRec) {
    if (!mesh) return false;
    auto it = mesh->faceIndex.find(faceID);
    if (it == mesh->faceIndex.end()) return false;
    if (outRec) *outRec = mesh->faces[it->second];
    return true;
}

// ============================================================================
// C API: Validation
// ============================================================================

bool pg_mesh_has_validation_certificate(PGMeshRef mesh) {
    // Either the complete validator or a topology-preserving construction
    // already proved this immutable result. A cloned mesh starts uncertified.
    return mesh && !mesh->readOnlyPreview && mesh->validated.load(std::memory_order_acquire);
}

PGStatus pg_mesh_validate(PGMeshRef mesh, PGDiagnosticList* outDiagnostics) {
    PGTraceSpan trace("Mesh.validate");
    if (!mesh) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_VERTEX, 0, "Null mesh pointer");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        DiagBuilder db;
        PGStatus firstError = PG_OK;
        auto recordErr = [&](PGStatus code, PGDomain domain, uint64_t elemID, double val, double lim, const char* msg) {
            if (firstError == PG_OK) firstError = code;
            db.add(code, domain, elemID, val, lim, msg);
        };

        if (mesh->layers && !mesh->layers->valid(mesh->corners.size())) {
            db.add(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_CORNER, 0, "Invalid or incomplete mesh layer data");
            db.flush(outDiagnostics);
            return PG_ERR_TOPOLOGY_INVARIANT;
        }

        // 1. Check vertices: finite positions/mask, unique non-zero IDs
        // Size the direct table by record count, never by the untrusted nextID
        // or largest ID. Sparse IDs use the same lookup and collision checks.
        // Rebuild from records so explicit validation needs no cached topology.
        struct Element {
            bool seen = false;
            uint32_t vertex = kInvalidIdx;
            uint32_t edge = kInvalidIdx;
        };
        std::vector<Element> ids(mesh->vertices.size() + mesh->edges.size() +
                                 mesh->faces.size() + mesh->corners.size() + 1);
        std::unordered_map<uint64_t, Element> sparse;
        auto element = [&](uint64_t id) -> Element& {
            return id < ids.size() ? ids[id] : sparse[id];
        };
        auto lookup = [&](uint64_t id) -> Element {
            if (id < ids.size()) return ids[id];
            auto it = sparse.find(id);
            return it == sparse.end() ? Element{} : it->second;
        };
        auto duplicate = [&](uint64_t id) {
            return id == 0 || std::exchange(element(id).seen, true);
        };

        AABB3d box;
        for (uint32_t i = 0; i < mesh->vertices.size(); ++i) {
            const auto& v = mesh->vertices[i];
            if (duplicate(v.id)) {
                recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_VERTEX, v.id, 0, 0, "Duplicate or zero vertex ID");
            }
            if (v.id >= mesh->nextID) {
                recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_VERTEX, v.id, static_cast<double>(v.id), static_cast<double>(mesh->nextID), "Vertex ID exceeds nextElementID");
            }
            if (!isFinite(v.position) || !isFinite(v.mask)) {
                recordErr(PG_ERR_NONFINITE, PG_DOMAIN_VERTEX, v.id, 0, 0, "Non-finite vertex position or mask");
            } else {
                box.expand(v.position);
            }
            element(v.id).vertex = i;
        }

        double diag = box.valid() ? length(sub(box.max, box.min)) : 0.0;
        double tol = std::max(1e-9, diag * 1e-10);

        // 2. Check edges: unique IDs, valid distinct endpoints, length >= tol, no duplicate undirected edges
        // Group undirected edges by their lower vertex index. The common
        // low-valence case fits directly in the bucket. An ordered overflow
        // set bounds the work for poles and other high-valence vertices.
        struct Neighbors {
            uint32_t indices[4] = {kInvalidIdx, kInvalidIdx, kInvalidIdx, kInvalidIdx};
        };
        std::vector<Neighbors> neighbors(std::min(mesh->vertices.size(), mesh->edges.size()));
        std::set<std::pair<uint32_t, uint32_t>> extraEdges;
        auto insertEdge = [&](uint32_t a, uint32_t b) {
            if (a > b) std::swap(a, b);
            if (a >= neighbors.size()) return extraEdges.emplace(a, b).second;
            for (auto& other : neighbors[a].indices) {
                if (other == b) return false;
                if (other == kInvalidIdx) {
                    other = b;
                    return true;
                }
            }
            return extraEdges.emplace(a, b).second;
        };

        for (uint32_t i = 0; i < mesh->edges.size(); ++i) {
            const auto& e = mesh->edges[i];
            if (!validEdgeWeights(e.flags)) {
                recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_EDGE, e.id, 0, 0, "Invalid edge crease weight");
            }
            if (duplicate(e.id)) {
                recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_EDGE, e.id, 0, 0, "Duplicate or zero edge ID");
            }
            if (e.id >= mesh->nextID) {
                recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_EDGE, e.id, static_cast<double>(e.id), static_cast<double>(mesh->nextID), "Edge ID exceeds nextElementID");
            }
            const uint32_t v0 = lookup(e.v0).vertex;
            const uint32_t v1 = lookup(e.v1).vertex;
            if (v0 == kInvalidIdx || v1 == kInvalidIdx) {
                recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_EDGE, e.id, 0, 0, "Edge references missing vertex");
                continue;
            }
            if (e.v0 == e.v1) {
                recordErr(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_EDGE, e.id, 0, tol, "An edge starts and ends at the same vertex");
            } else {
                const auto& p0 = mesh->vertices[v0].position;
                const auto& p1 = mesh->vertices[v1].position;
                if (isFinite(p0) && isFinite(p1)) {
                    double len = dist(p0, p1);
                    if (len < tol) {
                        recordErr(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_EDGE, e.id, len, tol, "Two joined vertices are in the same place");
                    }
                }
            }
            if (!insertEdge(v0, v1)) {
                recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_EDGE, e.id, 0, 0, "Duplicate edge between same vertices");
            }
            element(e.id).edge = i;
        }

        // 3. Check corners unique IDs and attribute finiteness
        for (uint32_t i = 0; i < mesh->corners.size(); ++i) {
            const auto& c = mesh->corners[i];
            if (duplicate(c.id)) {
                recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_CORNER, c.id, 0, 0, "Duplicate or zero corner ID");
            }
            if (c.id >= mesh->nextID) {
                recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_CORNER, c.id, static_cast<double>(c.id), static_cast<double>(mesh->nextID), "Corner ID exceeds nextElementID");
            }
            if (!isFinite(c.uv)) {
                recordErr(PG_ERR_NONFINITE, PG_DOMAIN_CORNER, c.id, 0, 0, "Non-finite corner UV");
            }
            if (c.flags & PG_CORNER_HAS_SPLIT_NORMAL) {
                if (!isFinite(c.splitNormal) || length(toVec3d(c.splitNormal)) < 1e-6) {
                    recordErr(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_CORNER, c.id, 0, 1e-6, "Invalid or zero-length split normal");
                }
            }
        }

        // 4. Check faces: unique IDs, valid corner ranges, no repeated vertices, valid edge links, area, self-crossing, duplicate faces
        std::vector<uint8_t> cornerOwned(mesh->corners.size(), 0);
        // Only pairs of uses can contribute to winding and fan checks. Keep
        // the exact count for non-manifold diagnostics even above two.
        struct EdgeUses {
            size_t count = 0;
            struct Use { uint32_t face, corner; };
            std::array<Use, 2> pair;
        };
        std::vector<EdgeUses> edgeUses(mesh->edges.size());
        std::vector<std::pair<uint32_t, uint32_t>> incidences;
        incidences.reserve(mesh->corners.size());
        // For triangles, index the two other IDs under the smallest vertex.
        // The full sorted set still handles overflow, n-gons and missing IDs.
        struct Triangles {
            std::array<std::pair<uint64_t, uint64_t>, 2> other;
        };
        std::vector<Triangles> triangles(std::min(mesh->vertices.size(), mesh->faces.size()));
        std::set<std::vector<uint64_t>> seenFaceVertSets;
        auto insertFace = [&](const std::vector<uint64_t>& loop) {
            if (loop.size() == 3) {
                auto vi = lookup(loop[0]).vertex;
                if (vi < triangles.size()) {
                    // A sorted, unique triple always has a nonzero largest ID.
                    auto key = std::make_pair(loop[1], loop[2]);
                    for (auto& pair : triangles[vi].other) {
                        if (pair == key) return false;
                        if (pair.second == 0) {
                            pair = key;
                            return true;
                        }
                    }
                }
            }
            return seenFaceVertSets.insert(loop).second;
        };

        std::vector<PGVec3d> fPts;
        std::vector<std::array<uint32_t, 3>> localTris;
        std::vector<uint64_t> sortedVerts;
        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
            const auto& f = mesh->faces[fi];
            if (duplicate(f.id)) {
                recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_FACE, f.id, 0, 0, "Duplicate or zero face ID");
            }
            if (f.id >= mesh->nextID) {
                recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_FACE, f.id, static_cast<double>(f.id), static_cast<double>(mesh->nextID), "Face ID exceeds nextElementID");
            }
            if (f.cornerCount < 3) {
                recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_FACE, f.id, f.cornerCount, 3, "A face has fewer than three corners");
                continue;
            }
            if (static_cast<size_t>(f.cornerStart) + f.cornerCount > mesh->corners.size()) {
                recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_FACE, f.id, static_cast<double>(f.cornerStart + f.cornerCount), static_cast<double>(mesh->corners.size()), "Face corner range out of bounds");
                continue;
            }

            std::unordered_set<uint64_t> faceVerts;
            sortedVerts.clear();
            bool unique = true;
            sortedVerts.reserve(f.cornerCount);
            fPts.clear();
            fPts.reserve(f.cornerCount);
            bool faceGeoValid = true;

            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                uint32_t ci = f.cornerStart + k;
                uint32_t ni = f.cornerStart + ((k + 1) % f.cornerCount);
                if (cornerOwned[ci]) {
                    recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_CORNER, mesh->corners[ci].id, 0, 0, "Corner belongs to multiple faces");
                }
                cornerOwned[ci] = 1;

                const auto& c = mesh->corners[ci];
                const auto& cn = mesh->corners[ni];
                // A direct scan of a short loop avoids allocating a set at every triangle.
                const bool repeated = f.cornerCount <= 8
                    ? std::find(sortedVerts.begin(), sortedVerts.end(), c.vertexID) != sortedVerts.end()
                    : !faceVerts.insert(c.vertexID).second;
                if (repeated) {
                    unique = false;
                    recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_CORNER, c.id, 0, 0, "A face uses the same vertex more than once");
                    faceGeoValid = false;
                }
                sortedVerts.push_back(c.vertexID);

                auto vi = lookup(c.vertexID).vertex;
                if (vi == kInvalidIdx) {
                    recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_CORNER, c.id, 0, 0, "Corner references missing vertex");
                    faceGeoValid = false;
                } else {
                    incidences.emplace_back(vi, fi);
                    const auto& pos = mesh->vertices[vi].position;
                    if (!isFinite(pos)) faceGeoValid = false;
                    fPts.push_back(pos);
                }

                auto ei = lookup(c.edgeID).edge;
                if (ei == kInvalidIdx) {
                    recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_CORNER, c.id, 0, 0, "Corner references missing edge");
                } else {
                    const auto& e = mesh->edges[ei];
                    bool matches = (e.v0 == c.vertexID && e.v1 == cn.vertexID) ||
                                   (e.v1 == c.vertexID && e.v0 == cn.vertexID);
                    if (!matches) {
                        recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_CORNER, c.id, 0, 0, "Corner outgoing edge does not match face loop endpoints");
                    }
                    auto& uses = edgeUses[ei];
                    if (uses.count < 2) uses.pair[uses.count] = {fi, ci};
                    ++uses.count;
                }
            }

            if (unique) {
                std::sort(sortedVerts.begin(), sortedVerts.end());
                if (!insertFace(sortedVerts)) {
                    recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_FACE, f.id, 0, 0, "Two faces use the same vertices");
                }
            }

            if (faceGeoValid && fPts.size() == f.cornerCount) {
                if (const auto fault = findFaceFault(fPts, tol, localTris)) {
                    recordErr(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, f.id, fault->value, fault->limit, fault->message);
                }
            }
        }

        // Check unowned corners
        for (uint32_t ci = 0; ci < mesh->corners.size(); ++ci) {
            if (!cornerOwned[ci]) {
                recordErr(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_CORNER, mesh->corners[ci].id, 0, 0, "Orphan corner not referenced by any face");
            }
        }

        // 5. Edge manifoldness & orientation consistency
        for (uint32_t ei = 0; ei < mesh->edges.size(); ++ei) {
            const auto& uses = edgeUses[ei];
            const auto& e = mesh->edges[ei];
            if (uses.count > 2) {
                recordErr(PG_ERR_NON_MANIFOLD, PG_DOMAIN_EDGE, e.id, static_cast<double>(uses.count), 2.0, "More than two faces share an edge");
            } else if (uses.count == 2) {
                uint32_t c0 = uses.pair[0].corner;
                uint32_t c1 = uses.pair[1].corner;
                uint32_t f0 = uses.pair[0].face;
                uint32_t f1 = uses.pair[1].face;
                const auto& fr0 = mesh->faces[f0];
                const auto& fr1 = mesh->faces[f1];
                uint32_t n0 = fr0.cornerStart + ((c0 - fr0.cornerStart + 1) % fr0.cornerCount);
                uint32_t n1 = fr1.cornerStart + ((c1 - fr1.cornerStart + 1) % fr1.cornerCount);
                uint64_t a0 = mesh->corners[c0].vertexID, b0 = mesh->corners[n0].vertexID;
                uint64_t a1 = mesh->corners[c1].vertexID, b1 = mesh->corners[n1].vertexID;
                if (!(a0 == b1 && b0 == a1)) {
                    recordErr(PG_ERR_NON_MANIFOLD, PG_DOMAIN_EDGE, e.id, 0, 0, "Two faces that share an edge face opposite ways");
                }
            }
        }

        // 6. Single-fan per vertex check (detect bow-tie / pinched vertices)
        // Traverse incident faces directly. The face index table is reused
        // across vertices, and cleared only for faces in the current fan.
        PGAdjacency vertFaces;
        vertFaces.build(mesh->vertices.size(), [&](auto add) {
            for (auto [v, face] : incidences) add(v, face);
        });
        constexpr size_t absent = SIZE_MAX;
        std::vector<size_t> local(mesh->faces.size(), absent);
        std::vector<uint8_t> visited;
        std::vector<size_t> queue;
        for (uint32_t vi = 0; vi < mesh->vertices.size(); ++vi) {
            const auto vFaces = vertFaces[vi];
            if (vFaces.size() <= 1) continue;
            uint64_t vid = mesh->vertices[vi].id;
            for (size_t k = 0; k < vFaces.size(); ++k) local[vFaces[k]] = k;

            visited.assign(vFaces.size(), 0);
            visited[0] = 1;
            queue.clear();
            queue.push_back(0);
            for (size_t cursor = 0; cursor < queue.size(); ++cursor) {
                uint32_t fi = vFaces[queue[cursor]];
                const auto& f = mesh->faces[fi];
                for (uint32_t j = 0; j < f.cornerCount; ++j) {
                    uint32_t ci = f.cornerStart + j;
                    if (mesh->corners[ci].vertexID != vid) continue;
                    uint32_t prev = j == 0 ? f.cornerStart + f.cornerCount - 1 : ci - 1;
                    for (uint32_t corner : {ci, prev}) {
                        auto ei = lookup(mesh->corners[corner].edgeID).edge;
                        if (ei == kInvalidIdx) continue;
                        const auto& uses = edgeUses[ei];
                        if (uses.count != 2) continue;
                        uint32_t neighbor = uses.pair[0].face == fi ? uses.pair[1].face : uses.pair[0].face;
                        size_t index = local[neighbor];
                        if (index == absent || visited[index]) continue;
                        visited[index] = 1;
                        queue.push_back(index);
                    }
                }
            }
            for (uint32_t face : vFaces) local[face] = absent;
            size_t countVisited = queue.size();
            if (countVisited != vFaces.size()) {
                recordErr(PG_ERR_NON_MANIFOLD, PG_DOMAIN_VERTEX, vid, static_cast<double>(vFaces.size() - countVisited), 0.0, "Separate groups of faces touch at a single vertex");
            }
        }

        db.flush(outDiagnostics);
        mesh->validated.store(firstError == PG_OK);
        return firstError;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// C API: Geometric Queries & Hash
// ============================================================================

PGBounds3d pg_mesh_bounds(PGMeshRef mesh) {
    if (!mesh) return {{0, 0, 0}, {0, 0, 0}, false};
    return mesh->cachedBounds;
}

double pg_mesh_signed_volume(PGMeshRef mesh) {
    if (!mesh || mesh->faces.empty()) return 0.0;
    double vol6 = 0.0;
    std::vector<PGVec3d> pts;
    std::vector<std::array<uint32_t, 3>> tris;
    for (const auto& f : mesh->faces) {
        if (f.cornerCount < 3 || static_cast<size_t>(f.cornerStart) + f.cornerCount > mesh->corners.size()) continue;
        pts.resize(f.cornerCount);
        bool ok = true;
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            auto it = mesh->vertIndex.find(mesh->corners[f.cornerStart + k].vertexID);
            if (it == mesh->vertIndex.end()) { ok = false; break; }
            pts[k] = mesh->vertices[it->second].position;
        }
        if (!ok) continue;
        if (f.cornerCount == 3) {
            vol6 += dot(pts[0], cross(pts[1], pts[2]));
        } else {
            PGVec3d n = computeNewellNormal(pts);
            triangulateFaceLocal(pts, n, tris);
            for (const auto& t : tris) {
                vol6 += dot(pts[t[0]], cross(pts[t[1]], pts[t[2]]));
            }
        }
    }
    return vol6 / 6.0;
}

double pg_mesh_edge_length(PGMeshRef mesh, uint64_t edgeID) {
    if (!mesh) return 0.0;
    auto eit = mesh->edgeIndex.find(edgeID);
    if (eit == mesh->edgeIndex.end()) return 0.0;
    const auto& e = mesh->edges[eit->second];
    auto it0 = mesh->vertIndex.find(e.v0);
    auto it1 = mesh->vertIndex.find(e.v1);
    if (it0 == mesh->vertIndex.end() || it1 == mesh->vertIndex.end()) return 0.0;
    return dist(mesh->vertices[it0->second].position, mesh->vertices[it1->second].position);
}

double pg_mesh_face_area(PGMeshRef mesh, uint64_t faceID) {
    if (!mesh) return 0.0;
    auto fit = mesh->faceIndex.find(faceID);
    if (fit == mesh->faceIndex.end()) return 0.0;
    const auto& f = mesh->faces[fit->second];
    if (f.cornerCount < 3 || static_cast<size_t>(f.cornerStart) + f.cornerCount > mesh->corners.size()) return 0.0;
    std::vector<PGVec3d> pts(f.cornerCount);
    for (uint32_t k = 0; k < f.cornerCount; ++k) {
        auto it = mesh->vertIndex.find(mesh->corners[f.cornerStart + k].vertexID);
        if (it == mesh->vertIndex.end()) return 0.0;
        pts[k] = mesh->vertices[it->second].position;
    }
    PGVec3d n = computeNewellNormal(pts);
    return computePolygonArea(pts, n);
}

PGVec3d pg_mesh_face_normal(PGMeshRef mesh, uint64_t faceID) {
    if (!mesh) return {0, 0, 0};
    auto fit = mesh->faceIndex.find(faceID);
    if (fit == mesh->faceIndex.end()) return {0, 0, 0};
    const auto& f = mesh->faces[fit->second];
    if (f.cornerCount < 3 || static_cast<size_t>(f.cornerStart) + f.cornerCount > mesh->corners.size()) return {0, 0, 0};
    std::vector<PGVec3d> pts(f.cornerCount);
    for (uint32_t k = 0; k < f.cornerCount; ++k) {
        auto it = mesh->vertIndex.find(mesh->corners[f.cornerStart + k].vertexID);
        if (it == mesh->vertIndex.end()) return {0, 0, 0};
        pts[k] = mesh->vertices[it->second].position;
    }
    return computeNewellNormal(pts);
}

PGVec3d pg_mesh_face_center(PGMeshRef mesh, uint64_t faceID) {
    if (!mesh) return {0, 0, 0};
    auto fit = mesh->faceIndex.find(faceID);
    if (fit == mesh->faceIndex.end()) return {0, 0, 0};
    const auto& f = mesh->faces[fit->second];
    if (f.cornerCount == 0 || static_cast<size_t>(f.cornerStart) + f.cornerCount > mesh->corners.size()) return {0, 0, 0};
    PGVec3d c{0, 0, 0};
    for (uint32_t k = 0; k < f.cornerCount; ++k) {
        auto it = mesh->vertIndex.find(mesh->corners[f.cornerStart + k].vertexID);
        if (it == mesh->vertIndex.end()) return {0, 0, 0};
        c = add(c, mesh->vertices[it->second].position);
    }
    return mul(c, 1.0 / static_cast<double>(f.cornerCount));
}

static void feedLayerNames(SHA256& sha, const PGMeshOpaque& mesh) {
    if (mesh.quadSplits) {
        sha.update("quad-splits", 11);
        sha.updateU64(mesh.quadSplits->size());
        for (const auto& split : *mesh.quadSplits)
            for (auto word : std::bit_cast<PGQuadSplit::Words>(split)) sha.updateU64(word);
    }
    if (mesh.layers) {
        for (const auto* list : {&mesh.layers->uv, &mesh.layers->color}) {
            sha.updateU32(list->next); sha.updateU32(list->active); sha.updateU32(list->render);
            sha.updateU32(static_cast<uint32_t>(list->maps.size()));
            for (const auto& layer : list->maps) {
                sha.updateU32(layer.id);
                sha.updateU32(static_cast<uint32_t>(layer.name.size()));
                sha.update(layer.name.data(), layer.name.size());
            }
        }
    }
}

static void feedFace(SHA256& sha, const PGMeshOpaque& mesh, const PGFaceRecord& f) {
    sha.updateU64(f.id);
    sha.updateU32(f.cornerCount);
    sha.updateU32(f.materialSlot);
    sha.updateU32(f.flags);
    if (static_cast<size_t>(f.cornerStart) + f.cornerCount <= mesh.corners.size()) {
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            const auto& c = mesh.corners[f.cornerStart + k];
            sha.updateU64(c.id);
            sha.updateU64(c.vertexID);
            sha.updateU64(c.edgeID);
            sha.updateF32(c.uv.x);
            sha.updateF32(c.uv.y);
            sha.updateF32(c.splitNormal.x);
            sha.updateF32(c.splitNormal.y);
            sha.updateF32(c.splitNormal.z);
            sha.updateU32(c.flags);
            if (mesh.layers) {
                const size_t i = f.cornerStart + k;
                for (const auto& layer : mesh.layers->uv.maps) if (layer.data) {
                    if (i >= layer.data->uv.size()) continue;
                    const auto& uv = layer.data->uv[i];
                    sha.updateF32(uv.x); sha.updateF32(uv.y);
                    sha.updateU32(layer.data->flags[i]);
                }
                for (const auto& layer : mesh.layers->color.maps) {
                    if (i >= layer.data->color.size()) continue;
                    const auto& rgba = layer.data->color[i];
                    sha.updateF32(rgba.x); sha.updateF32(rgba.y);
                    sha.updateF32(rgba.z); sha.updateF32(rgba.w);
                }
            }
        }
    }
}

void pg_mesh_compute_hash(PGMeshRef mesh, uint8_t outSHA256[32]) {
    if (!outSHA256) return;
    SHA256 sha;
    if (!mesh) {
        sha.finish(outSHA256);
        return;
    }
    sha.update("PGMESHv1", 8);
    sha.update(mesh->uuid, 16);
    sha.updateU64(mesh->nextID);
    sha.updateU32(mesh->readOnlyPreview ? 1u : 0u);

    // Canonical sorted vertices by ID (O(N) fast-path when already sorted!)
    const size_t vCount = mesh->vertices.size();
    bool vSorted = true;
    for (size_t i = 1; i < vCount; ++i) {
        if (mesh->vertices[i - 1].id > mesh->vertices[i].id) { vSorted = false; break; }
    }
    sha.updateU64(vCount);
    if (vSorted) {
        for (size_t i = 0; i < vCount; ++i) {
            const auto& v = mesh->vertices[i];
            sha.updateU64(v.id);
            sha.updateF64(v.position.x);
            sha.updateF64(v.position.y);
            sha.updateF64(v.position.z);
            sha.updateF32(v.mask);
        }
    } else {
        std::vector<uint32_t> vOrder(vCount);
        std::iota(vOrder.begin(), vOrder.end(), 0u);
        std::sort(vOrder.begin(), vOrder.end(), [&](uint32_t a, uint32_t b) {
            return mesh->vertices[a].id < mesh->vertices[b].id;
        });
        for (uint32_t idx : vOrder) {
            const auto& v = mesh->vertices[idx];
            sha.updateU64(v.id);
            sha.updateF64(v.position.x);
            sha.updateF64(v.position.y);
            sha.updateF64(v.position.z);
            sha.updateF32(v.mask);
        }
    }

    // Canonical sorted edges by ID (O(E) fast-path when already sorted!)
    const size_t eCount = mesh->edges.size();
    bool eSorted = true;
    for (size_t i = 1; i < eCount; ++i) {
        if (mesh->edges[i - 1].id > mesh->edges[i].id) { eSorted = false; break; }
    }
    sha.updateU64(eCount);
    if (eSorted) {
        for (size_t i = 0; i < eCount; ++i) {
            const auto& e = mesh->edges[i];
            sha.updateU64(e.id);
            sha.updateU64(e.v0);
            sha.updateU64(e.v1);
            sha.updateU32(e.flags);
        }
    } else {
        std::vector<uint32_t> eOrder(eCount);
        std::iota(eOrder.begin(), eOrder.end(), 0u);
        std::sort(eOrder.begin(), eOrder.end(), [&](uint32_t a, uint32_t b) {
            return mesh->edges[a].id < mesh->edges[b].id;
        });
        for (uint32_t idx : eOrder) {
            const auto& e = mesh->edges[idx];
            sha.updateU64(e.id);
            sha.updateU64(e.v0);
            sha.updateU64(e.v1);
            sha.updateU32(e.flags);
        }
    }

    // Canonical sorted faces by ID (O(F) fast-path when already sorted!)
    const size_t fCount = mesh->faces.size();
    bool fSorted = true;
    for (size_t i = 1; i < fCount; ++i) {
        if (mesh->faces[i - 1].id > mesh->faces[i].id) { fSorted = false; break; }
    }
    sha.updateU64(fCount);
    feedLayerNames(sha, *mesh);
    auto hashFace = [&](const PGFaceRecord& f) { feedFace(sha, *mesh, f); };
    if (fSorted) {
        for (size_t i = 0; i < fCount; ++i) hashFace(mesh->faces[i]);
    } else {
        std::vector<uint32_t> fOrder(fCount);
        std::iota(fOrder.begin(), fOrder.end(), 0u);
        std::sort(fOrder.begin(), fOrder.end(), [&](uint32_t a, uint32_t b) {
            return mesh->faces[a].id < mesh->faces[b].id;
        });
        for (uint32_t idx : fOrder) hashFace(mesh->faces[idx]);
    }
    sha.finish(outSHA256);
}

bool pg_mesh_compute_live_key(PGMeshRef mesh, uint8_t outSHA256[32]) {
    if (!mesh || !outSHA256 || mesh->corners.size() < 65536) return false;
    auto ordered = [](const auto& records) {
        return std::is_sorted(records.begin(), records.end(), [](const auto& a, const auto& b) { return a.id < b.id; });
    };
    if (!ordered(mesh->vertices) || !ordered(mesh->edges) || !ordered(mesh->faces)) return false;
    constexpr uint32_t slices = 16;
    std::array<std::array<uint8_t, 32>, 3 * slices> parts;
    auto work = [&](uint32_t first, uint32_t last) {
        for (uint32_t part = first; part < last; ++part) {
            SHA256 sha;
            auto each = [&](const auto& records, auto&& feed) {
                const size_t n = records.size(), slice = part % slices;
                for (size_t i = n * slice / slices; i < n * (slice + 1) / slices; ++i) feed(records[i]);
            };
            if (part < slices) each(mesh->vertices, [&](const PGVertexRecord& v) {
                sha.updateU64(v.id);
                sha.updateF64(v.position.x); sha.updateF64(v.position.y); sha.updateF64(v.position.z);
                sha.updateF32(v.mask);
            });
            else if (part < 2 * slices) each(mesh->edges, [&](const PGEdgeRecord& e) {
                sha.updateU64(e.id); sha.updateU64(e.v0); sha.updateU64(e.v1);
                sha.updateU32(e.flags);
            });
            else each(mesh->faces, [&](const PGFaceRecord& f) { feedFace(sha, *mesh, f); });
            sha.finish(parts[part].data());
        }
    };
    runGeometryRanges<3 * slices>(3 * slices, 1, work);
    SHA256 sha;
    sha.update("PGLIVEv1", 8);
    sha.update(mesh->uuid, 16);
    sha.updateU64(mesh->nextID);
    sha.updateU32(mesh->readOnlyPreview ? 1u : 0u);
    sha.updateU64(mesh->vertices.size());
    sha.updateU64(mesh->edges.size());
    sha.updateU64(mesh->faces.size());
    feedLayerNames(sha, *mesh);
    for (const auto& part : parts) sha.update(part.data(), part.size());
    sha.finish(outSHA256);
    return true;
}

// ============================================================================
// C API: Inspect & Raycast
// ============================================================================

PGStatus pg_mesh_inspect(PGMeshRef mesh, PGInspectionReport* outReport) {
    if (!mesh || !outReport) return PG_ERR_INVALID_ARGUMENT;
    try {
        std::memset(outReport, 0, sizeof(PGInspectionReport));

        std::vector<uint64_t> boundaryEdges;
        std::vector<uint64_t> nonManifoldEdges;
        std::vector<uint64_t> degenerateFaces;
        std::vector<uint64_t> unmappedCorners;
        std::vector<uint64_t> intersectingFaces;

        double totalArea = 0.0;
        auto measure = [&] {
            for (uint32_t ei = 0; ei < mesh->edges.size(); ++ei) {
                size_t uses = mesh->edgeCorners[ei].size();
                if (uses == 1) {
                    boundaryEdges.push_back(mesh->edges[ei].id);
                } else if (uses > 2) {
                    nonManifoldEdges.push_back(mesh->edges[ei].id);
                } else if (uses == 2) {
                    uint32_t c0 = mesh->edgeCorners[ei][0];
                    if (mesh->cornerTwin[c0] == kInvalidIdx) {
                        nonManifoldEdges.push_back(mesh->edges[ei].id);
                    }
                }
            }

            double areaTol = mesh->tolerance * mesh->tolerance;
            const bool hasCV = mesh->cornerVert.size() == mesh->corners.size();
            const uint32_t* cVert = hasCV ? mesh->cornerVert.data() : nullptr;
            std::vector<PGVec3d> pts;
            for (const auto& f : mesh->faces) {
                if (f.cornerCount < 3 || static_cast<size_t>(f.cornerStart) + f.cornerCount > mesh->corners.size()) {
                    degenerateFaces.push_back(f.id);
                    continue;
                }
                if (f.cornerCount == 3 && hasCV) {
                    const uint32_t v0 = cVert[f.cornerStart], v1 = cVert[f.cornerStart + 1], v2 = cVert[f.cornerStart + 2];
                    if (v0 == kInvalidIdx || v1 == kInvalidIdx || v2 == kInvalidIdx) {
                        degenerateFaces.push_back(f.id);
                        continue;
                    }
                    const PGVec3d& p0 = mesh->vertices[v0].position;
                    const PGVec3d& p1 = mesh->vertices[v1].position;
                    const PGVec3d& p2 = mesh->vertices[v2].position;
                    double area = 0.5 * length(cross(sub(p1, p0), sub(p2, p0)));
                    if (area < areaTol) {
                        degenerateFaces.push_back(f.id);
                    } else {
                        totalArea += area;
                    }
                    continue;
                }
                pts.resize(f.cornerCount);
                bool ok = true;
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    uint32_t vi = hasCV ? cVert[f.cornerStart + k] : kInvalidIdx;
                    if (vi == kInvalidIdx) {
                        auto it = mesh->vertIndex.find(mesh->corners[f.cornerStart + k].vertexID);
                        if (it == mesh->vertIndex.end()) { ok = false; break; }
                        vi = it->second;
                    }
                    pts[k] = mesh->vertices[vi].position;
                }
                if (!ok) {
                    degenerateFaces.push_back(f.id);
                    continue;
                }
                PGVec3d n = computeNewellNormal(pts);
                double area = computePolygonArea(pts, n);
                if (lengthSq(n) < 0.5 || area < areaTol) {
                    degenerateFaces.push_back(f.id);
                } else {
                    totalArea += area;
                }
            }

            for (const auto& c : mesh->corners) {
                if (c.flags & PG_CORNER_UNMAPPED_UV) {
                    unmappedCorners.push_back(c.id);
                }
            }
        };

        // Independent passes over immutable data. Retain the full diagnostic
        // validation and the exact serial reduction order of area and volume.
        PGStatus validStatus = PG_OK;
        double volume = 0;
        auto inspect = [&](uint32_t begin, uint32_t end) {
            for (uint32_t job = begin; job < end; ++job) {
                switch (job) {
                case 0: {
                    rayIndex(mesh)->findIntersectingFaces(*mesh, intersectingFaces);
                    break;
                }
                case 1: {
                    PGDiagnosticList diag{nullptr, 0};
                    validStatus = pg_mesh_validate(mesh, &diag);
                    pg_diagnostic_list_free(&diag);
                    break;
                }
                case 2: measure(); break;
                case 3: volume = pg_mesh_signed_volume(mesh); break;
                }
            }
        };
        // Avoid dispatch for small meshes and overlapping large validator
        // and BVH scratch allocations above one million triangles.
        if (mesh->faces.size() >= 8192 && mesh->corners.size() <= 3000000)
            runGeometryRanges<4>(4, 4, inspect);
        else
            inspect(0, 4);

        outReport->boundaryEdges = makeSortedUniqueIDList(std::move(boundaryEdges));
        outReport->degenerateFaces = makeSortedUniqueIDList(std::move(degenerateFaces));
        outReport->nonManifoldEdges = makeSortedUniqueIDList(std::move(nonManifoldEdges));
        outReport->intersectingFaces = makeSortedUniqueIDList(std::move(intersectingFaces));
        outReport->unmappedCorners = makeSortedUniqueIDList(std::move(unmappedCorners));
        outReport->signedVolume = volume;
        outReport->surfaceArea = totalArea;
        outReport->bounds = mesh->cachedBounds;
        outReport->isValid = (validStatus == PG_OK);
        outReport->isWatertight = outReport->isValid && !mesh->faces.empty() &&
                                  outReport->boundaryEdges.count == 0 &&
                                  outReport->nonManifoldEdges.count == 0;
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

PGRayHit pg_mesh_raycast(PGMeshRef mesh, PGVec3d origin, PGVec3d direction) {
    PGRayHit hit{};
    hit.hit = false;
    if (!mesh || mesh->faces.empty()) return hit;
    try {
        rayIndex(mesh)->raycast(*mesh, origin, direction, hit);
        return hit;
    } catch (...) {
        hit.hit = false;
        return hit;
    }
}

// ============================================================================
// C API: Display Triangulation (Normals, Tangents, Submeshes, Wireframe)
// ============================================================================

PGDisplayMeshRef pg_mesh_triangulate_display(PGMeshRef mesh, PGDiagnosticList* outDiagnostics) {
    PGTraceSpan trace("Mesh.display");
    if (!mesh) return nullptr;
    try {
        if (mesh->layers && !mesh->layers->valid(mesh->corners.size())) return nullptr;
        const PGVec2f* renderUV = mesh->layers ? mesh->layers->renderUV() : nullptr;
        auto dm = std::make_unique<PGDisplayMeshOpaque>();
        if (mesh->faces.empty()) return dm.release();

        // 1. Precompute face normals and face areas (O(N) direct cornerVert L1 array lookup + fast triangle path)
        const uint32_t faceCount = static_cast<uint32_t>(mesh->faces.size());
        const uint32_t vertCount = static_cast<uint32_t>(mesh->vertices.size());
        const uint32_t cornerCount = static_cast<uint32_t>(mesh->corners.size());
        const PGVertexRecord* vertsData = mesh->vertices.data();
        const uint32_t* cVertData = mesh->cornerVert.data();

        std::vector<PGVec3d, PGOverwriteAllocator<PGVec3d>> faceNormals(faceCount);
        std::vector<double, PGOverwriteAllocator<double>> faceAreas(faceCount);

        auto computeFaceRange = [&](uint32_t fStart, uint32_t fEnd) {
            std::vector<PGVec3d> fPts;
            fPts.reserve(8);
            for (uint32_t fi = fStart; fi < fEnd; ++fi) {
                const auto& f = mesh->faces[fi];
                faceNormals[fi] = {0, 1, 0};
                faceAreas[fi] = 0.0;
                if (f.cornerCount < 3 || static_cast<size_t>(f.cornerStart) + f.cornerCount > cornerCount) continue;
                if (f.cornerCount == 3) {
                    uint32_t v0 = cVertData[f.cornerStart + 0];
                    uint32_t v1 = cVertData[f.cornerStart + 1];
                    uint32_t v2 = cVertData[f.cornerStart + 2];
                    if (v0 == kInvalidIdx || v1 == kInvalidIdx || v2 == kInvalidIdx) continue;
                    const PGVec3d& p0 = vertsData[v0].position;
                    const PGVec3d& p1 = vertsData[v1].position;
                    const PGVec3d& p2 = vertsData[v2].position;
                    PGVec3d cr = cross(sub(p1, p0), sub(p2, p0));
                    double l = length(cr);
                    if (l > 1e-15) {
                        faceNormals[fi] = mul(cr, 1.0 / l);
                        faceAreas[fi] = 0.5 * l;
                    }
                    continue;
                }
                if (f.cornerCount == 4) {
                    uint32_t v0 = cVertData[f.cornerStart + 0];
                    uint32_t v1 = cVertData[f.cornerStart + 1];
                    uint32_t v2 = cVertData[f.cornerStart + 2];
                    uint32_t v3 = cVertData[f.cornerStart + 3];
                    if (v0 == kInvalidIdx || v1 == kInvalidIdx || v2 == kInvalidIdx || v3 == kInvalidIdx) continue;
                    // Exact Newell normal & area for a quad: 0.5 * ((p2 - p0) x (p3 - p1))!
                    PGVec3d cr = cross(sub(vertsData[v2].position, vertsData[v0].position),
                                       sub(vertsData[v3].position, vertsData[v1].position));
                    double l = length(cr);
                    if (l > 1e-15) {
                        faceNormals[fi] = mul(cr, 1.0 / l);
                        faceAreas[fi] = 0.5 * l;
                    }
                    continue;
                }
                fPts.resize(f.cornerCount);
                bool ok = true;
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    uint32_t vi = cVertData[f.cornerStart + k];
                    if (vi == kInvalidIdx) { ok = false; break; }
                    fPts[k] = vertsData[vi].position;
                }
                if (!ok) continue;
                PGVec3d n = computeNewellNormal(fPts);
                if (lengthSq(n) > 0.5) {
                    faceNormals[fi] = n;
                    faceAreas[fi] = computePolygonArea(fPts, n);
                }
            }
        };

        runGeometryRanges(faceCount, 4096, computeFaceRange);
        std::vector<PGVec3d> fPts;
        fPts.reserve(8);

        // 2. Compute per-corner smooth/sharp/split normals
        bool hasSmooth = false;
        bool packedTriangles = uint64_t(faceCount) * 3 == cornerCount;
        bool singleSlot = true;
        bool orderedFaces = true;
        // Whether the faces own all corners in order, without gaps or overlaps. Imported previews can differ.
        bool tiled = true;
        uint64_t nextCorner = 0;
        for (uint32_t fi = 0; fi < faceCount; ++fi) {
            const auto& f = mesh->faces[fi];
            if (f.flags & PG_FACE_SMOOTH) hasSmooth = true;
            if (fi && mesh->faces[fi - 1].cornerStart > f.cornerStart) orderedFaces = false;
            if (f.cornerCount != 3 || f.cornerStart != fi * 3) packedTriangles = false;
            if (f.cornerStart != nextCorner) tiled = false;
            nextCorner += f.cornerCount;
            if (f.materialSlot != mesh->faces[0].materialSlot) singleSlot = false;
        }
        if (nextCorner != cornerCount) tiled = false;
        // Flat faces and authored split normals never read smooth accumulators.
        std::vector<uint8_t> vertNeedsPerCornerBFS(hasSmooth ? vertCount : 0, 0);
        bool hasSharpEdges = false;
        if (hasSmooth) for (const auto& e : mesh->edges) {
            if (e.flags & PG_EDGE_SHARP) {
                hasSharpEdges = true;
                auto it0 = mesh->vertIndex.find(e.v0);
                auto it1 = mesh->vertIndex.find(e.v1);
                if (it0 != mesh->vertIndex.end()) vertNeedsPerCornerBFS[it0->second] = 1;
                if (it1 != mesh->vertIndex.end()) vertNeedsPerCornerBFS[it1->second] = 1;
            }
        }
        std::vector<uint8_t> cornerEdgeSharp;
        if (hasSharpEdges) {
            cornerEdgeSharp.assign(cornerCount, 0);
            for (uint32_t ei = 0; ei < mesh->edges.size(); ++ei) {
                if (!(mesh->edges[ei].flags & PG_EDGE_SHARP)) continue;
                for (uint32_t ci : mesh->edgeCorners[ei]) cornerEdgeSharp[ci] = 1;
            }
        }
        // Adjacency is built in corner order. Gather each vertex's incident
        // normals in the same order as the face loop, without shared writes.
        std::vector<PGVec3d, PGOverwriteAllocator<PGVec3d>> smoothVertNormals(hasSmooth ? vertCount : 0);
        auto smoothRange = [&](uint32_t start, uint32_t end) {
            std::vector<uint32_t> sorted;
            for (uint32_t vi = start; vi < end; ++vi) {
                PGVec3d accum{};
                if (vertNeedsPerCornerBFS[vi]) continue;
                auto incident = mesh->vertexCorners[vi];
                if (!orderedFaces) {
                    // Imported meshes can store faces out of order. Retain
                    // the original summation order, even in that case.
                    sorted.assign(incident.begin(), incident.end());
                    std::sort(sorted.begin(), sorted.end(), [&](uint32_t a, uint32_t b) {
                        return mesh->cornerFace[a] < mesh->cornerFace[b];
                    });
                    incident = sorted;
                }
                for (uint32_t ci : incident) {
                    const uint32_t fi = mesh->cornerFace[ci];
                    if (fi == kInvalidIdx || mesh->faces[fi].cornerCount < 3) continue;
                    if (!(mesh->faces[fi].flags & PG_FACE_SMOOTH)) {
                        vertNeedsPerCornerBFS[vi] = 1;
                        break;
                    }
                    PGVec3d weighted = mul(faceNormals[fi], std::max(faceAreas[fi], 1e-12));
                    accum = add(accum, weighted);
                }
                auto n = normalize(accum);
                smoothVertNormals[vi] = lengthSq(n) > 0.5 ? n : PGVec3d{0, 1, 0};
            }
        };
        if (hasSmooth) runGeometryRanges(vertCount, 4096, smoothRange);

        // Resolve each normal directly at its only consumer. Every worker
        // reads the same completed face and smooth-vertex accumulations.
        auto cornerNormal = [&](uint32_t fi, uint32_t ci) -> PGVec3d {
            if (fi == kInvalidIdx) return {0, 1, 0};
            const auto& c = mesh->corners[ci];
            if (c.flags & PG_CORNER_HAS_SPLIT_NORMAL) {
                PGVec3d sn = normalize(toVec3d(c.splitNormal));
                return (lengthSq(sn) > 0.5) ? sn : faceNormals[fi];
            }
            if (!(mesh->faces[fi].flags & PG_FACE_SMOOTH)) {
                return faceNormals[fi];
            }

            uint32_t vi = cVertData[ci];
            if (vi != kInvalidIdx && !vertNeedsPerCornerBFS[vi]) {
                return smoothVertNormals[vi];
            }

            // Walk smooth connected fan around c.vertexID not crossing sharp edges or flat faces.
            // Stack-allocated small buffers avoid heap allocation in the hot corner loop.
            uint32_t visitedBuf[64];
            uint32_t visitedCount = 0;
            uint32_t queueBuf[64];
            uint32_t qHead = 0, qTail = 0;
            std::unordered_set<uint32_t> visitedOverflow;
            std::vector<uint32_t> queueOverflow;

            auto markVisited = [&](uint32_t fIdx) -> bool {
                if (visitedOverflow.empty()) {
                    for (uint32_t k = 0; k < visitedCount; ++k) if (visitedBuf[k] == fIdx) return false;
                    if (visitedCount < 64) { visitedBuf[visitedCount++] = fIdx; return true; }
                    visitedOverflow.reserve(128);
                    for (uint32_t k = 0; k < visitedCount; ++k) visitedOverflow.insert(visitedBuf[k]);
                }
                return visitedOverflow.insert(fIdx).second;
            };
            auto pushQueue = [&](uint32_t fIdx) {
                if (qTail < 64) queueBuf[qTail++] = fIdx;
                else queueOverflow.push_back(fIdx);
            };
            size_t qOverflowHead = 0;
            markVisited(fi);
            pushQueue(fi);
            PGVec3d accum = mul(faceNormals[fi], std::max(faceAreas[fi], 1e-12));

            while (qHead < qTail || qOverflowHead < queueOverflow.size()) {
                uint32_t curF = (qHead < qTail) ? queueBuf[qHead++] : queueOverflow[qOverflowHead++];
                const auto& cf = mesh->faces[curF];
                for (uint32_t j = 0; j < cf.cornerCount; ++j) {
                    uint32_t cCur = cf.cornerStart + j;
                    if (mesh->corners[cCur].vertexID != c.vertexID) continue;
                    uint32_t cPrev = cf.cornerStart + ((j + cf.cornerCount - 1) % cf.cornerCount);
                    uint32_t edgeCornerPair[2] = { cCur, cPrev };
                    for (uint32_t ecIdx : edgeCornerPair) {
                        if (hasSharpEdges && cornerEdgeSharp[ecIdx]) continue;
                        uint32_t twin = mesh->cornerTwin[ecIdx];
                        if (twin == kInvalidIdx) continue;
                        uint32_t nbF = mesh->cornerFace[twin];
                        if (nbF == kInvalidIdx) continue;
                        if (!(mesh->faces[nbF].flags & PG_FACE_SMOOTH)) continue;
                        if (markVisited(nbF)) {
                            accum = add(accum, mul(faceNormals[nbF], std::max(faceAreas[nbF], 1e-12)));
                            pushQueue(nbF);
                        }
                    }
                }
            }
            PGVec3d n = normalize(accum);
            return (lengthSq(n) > 0.5) ? n : faceNormals[fi];
        };

        // 3. One material on a packed triangle mesh needs no index sort.
        std::map<uint32_t, std::vector<std::array<uint32_t, 3>>> matTriangles;
        const bool directIndices = packedTriangles && singleSlot &&
            std::find(mesh->cornerVert.begin(), mesh->cornerVert.end(), kInvalidIdx) == mesh->cornerVert.end();
        if (directIndices) {
            dm->indices.resize(cornerCount);
            std::iota(dm->indices.begin(), dm->indices.end(), 0u);
            dm->submeshes.push_back({mesh->faces[0].materialSlot, 0, cornerCount});
        }
        std::vector<std::array<uint32_t, 3>> localTris;
        // Hands over the corners of each triangle of a face, with scratch space of the caller.
        auto splitFace = [&](uint32_t fi, std::vector<PGVec3d>& fPts, std::vector<std::array<uint32_t, 3>>& localTris, auto&& add) {
            const auto& f = mesh->faces[fi];
            if (f.cornerCount < 3 || static_cast<size_t>(f.cornerStart) + f.cornerCount > cornerCount) return;
            if (f.cornerCount == 3) {
                uint32_t c0 = f.cornerStart;
                if (cVertData[c0] != kInvalidIdx && cVertData[c0 + 1] != kInvalidIdx && cVertData[c0 + 2] != kInvalidIdx) {
                    add(c0, c0 + 1, c0 + 2);
                }
                return;
            }
            if (f.cornerCount == 4) {
                uint32_t c0 = f.cornerStart;
                uint32_t v0 = cVertData[c0], v1 = cVertData[c0 + 1], v2 = cVertData[c0 + 2], v3 = cVertData[c0 + 3];
                if (v0 != kInvalidIdx && v1 != kInvalidIdx && v2 != kInvalidIdx && v3 != kInvalidIdx) {
                    const PGVec3d& p0 = vertsData[v0].position;
                    const PGVec3d& p1 = vertsData[v1].position;
                    const PGVec3d& p2 = vertsData[v2].position;
                    const PGVec3d& p3 = vertsData[v3].position;
                    const PGVec3d& fn = faceNormals[fi];
                    // Fast convexity check for diagonal (0, 2)
                    double d012 = dot(cross(sub(p1, p0), sub(p2, p0)), fn);
                    double d023 = dot(cross(sub(p2, p0), sub(p3, p0)), fn);
                    if (d012 > 0.0 && d023 > 0.0) {
                        add(c0, c0 + 1, c0 + 2);
                        add(c0, c0 + 2, c0 + 3);
                        return;
                    }
                    // Alternate diagonal (1, 3) for concave-at-0/2 quad
                    double d123 = dot(cross(sub(p2, p1), sub(p3, p1)), fn);
                    double d130 = dot(cross(sub(p3, p1), sub(p0, p1)), fn);
                    if (d123 > 0.0 && d130 > 0.0) {
                        add(c0 + 1, c0 + 2, c0 + 3);
                        add(c0 + 1, c0 + 3, c0);
                        return;
                    }
                }
            }
            fPts.resize(f.cornerCount);
            bool ok = true;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                uint32_t vi = cVertData[f.cornerStart + k];
                if (vi == kInvalidIdx) { ok = false; break; }
                fPts[k] = vertsData[vi].position;
            }
            if (!ok) return;

            cutFace(*mesh, fPts, faceNormals[fi], localTris);
            for (const auto& lt : localTris) {
                add(f.cornerStart + lt[0], f.cornerStart + lt[1], f.cornerStart + lt[2]);
            }
        };
        const bool tiles = tiled && !directIndices;
        auto& slot0Bucket = matTriangles[0];
        if (!directIndices && !tiles) slot0Bucket.reserve(faceCount);
        const uint32_t facesToSort = directIndices || tiles ? 0 : faceCount;
        for (uint32_t fi = 0; fi < facesToSort; ++fi) {
            const uint32_t slot = mesh->faces[fi].materialSlot;
            auto& bucket = slot == 0 ? slot0Bucket : matTriangles[slot];
            splitFace(fi, fPts, localTris, [&](uint32_t a, uint32_t b, uint32_t c) { bucket.push_back({a, b, c}); });
        }

        // 4. Compute Lengyel/MikkTSpace-consistent tangents with parity sign w in {-1, +1}
        auto triangleDirections = [&](uint32_t c0, uint32_t c1, uint32_t c2, PGVec3d& sdir, PGVec3d& tdir) {
            uint32_t v0 = cVertData[c0];
            uint32_t v1 = cVertData[c1];
            uint32_t v2 = cVertData[c2];
            if (v0 == kInvalidIdx || v1 == kInvalidIdx || v2 == kInvalidIdx) return false;

            const PGVec3d& p0 = vertsData[v0].position;
            const PGVec3d& p1 = vertsData[v1].position;
            const PGVec3d& p2 = vertsData[v2].position;
            const PGVec2f& w0 = renderUV ? renderUV[c0] : mesh->corners[c0].uv;
            const PGVec2f& w1 = renderUV ? renderUV[c1] : mesh->corners[c1].uv;
            const PGVec2f& w2 = renderUV ? renderUV[c2] : mesh->corners[c2].uv;

            PGVec3d e1 = sub(p1, p0);
            PGVec3d e2 = sub(p2, p0);
            double du1 = static_cast<double>(w1.x) - static_cast<double>(w0.x);
            double dv1 = static_cast<double>(w1.y) - static_cast<double>(w0.y);
            double du2 = static_cast<double>(w2.x) - static_cast<double>(w0.x);
            double dv2 = static_cast<double>(w2.y) - static_cast<double>(w0.y);

            double det = du1 * dv2 - du2 * dv1;
            if (std::abs(det) > 1e-12) {
                double r = 1.0 / det;
                sdir = mul(sub(mul(e1, dv2), mul(e2, dv1)), r);
                tdir = mul(sub(mul(e2, du1), mul(e1, du2)), r);
                return true;
            }
            return false;
        };

        // 5. Populate PGDisplayVertex buffer in disjoint slices.
        dm->vertices.resize(cornerCount);
        const PGCornerRecord* cornersData = mesh->corners.data();
        const uint32_t* cFaceData = mesh->cornerFace.data();
        const PGFaceRecord* facesData = mesh->faces.data();
        PGDisplayVertex* outVerts = dm->vertices.data();
        auto emit = [&](uint32_t ci, PGVec3d t, PGVec3d bitangent) {
            const auto& c = cornersData[ci];
            uint32_t fi = cFaceData[ci];
            uint32_t vi = cVertData[ci];
            PGVec3d pos = (vi != kInvalidIdx) ? vertsData[vi].position : PGVec3d{0, 0, 0};
            float mask = (vi != kInvalidIdx) ? vertsData[vi].mask : 0.0f;

            PGVec3d n = cornerNormal(fi, ci);
            PGVec3d orthoT = sub(t, mul(n, dot(n, t)));
            double tLen = length(orthoT);
            float parity = 1.0f;
            if (tLen > 1e-10) {
                orthoT = mul(orthoT, 1.0 / tLen);
                parity = (dot(cross(n, t), bitangent) < 0.0) ? -1.0f : 1.0f;
            } else {
                PGVec3d up = (std::abs(n.y) < 0.99) ? PGVec3d{0, 1, 0} : PGVec3d{1, 0, 0};
                orthoT = normalize(cross(up, n));
                parity = 1.0f;
            }

            PGDisplayVertex dv{};
            dv.position = toVec3f(pos);
            dv.normal = toVec3f(n);
            dv.tangent = {
                static_cast<float>(orthoT.x),
                static_cast<float>(orthoT.y),
                static_cast<float>(orthoT.z),
                parity
            };
            dv.uv = renderUV ? renderUV[ci] : c.uv;
            dv.vertexID = c.vertexID;
            dv.faceID = (fi != kInvalidIdx) ? facesData[fi].id : 0;
            dv.materialSlot = (fi != kInvalidIdx) ? facesData[fi].materialSlot : 0;
            // The viewport reads mask and face set from one number. Without sets it is the mask alone.
            dv.mask = mask;
            if (fi != kInvalidIdx) if (const uint32_t set = (facesData[fi].flags & PG_FACE_SET_BITS) >> PG_FACE_SET_SHIFT) dv.mask += 2.0f * float(set);
            outVerts[ci] = dv;
        };

        if (tiles) {
            // Every corner belongs to one face, so a range of faces writes its own vertices. The ranges keep their
            // triangles apart and join them in face order, which gives the same index buffer as one long loop.
            constexpr uint32_t parts = 16;
            std::array<std::map<uint32_t, std::vector<uint32_t>>, parts> found;
            auto buildFaces = [&](uint32_t from, uint32_t to) {
                std::vector<PGVec3d> points, along, across;
                std::vector<std::array<uint32_t, 3>> split;
                for (uint32_t part = from; part < to; ++part) {
                    const auto lo = uint32_t(uint64_t(faceCount) * part / parts), hi = uint32_t(uint64_t(faceCount) * (part + 1) / parts);
                    uint32_t slot = 0;
                    std::vector<uint32_t>* bucket = nullptr;
                    for (uint32_t fi = lo; fi < hi; ++fi) {
                        const auto& f = facesData[fi];
                        along.assign(f.cornerCount, {0, 0, 0});
                        across.assign(f.cornerCount, {0, 0, 0});
                        splitFace(fi, points, split, [&](uint32_t a, uint32_t b, uint32_t c) {
                            if (!bucket || slot != f.materialSlot) {
                                slot = f.materialSlot;
                                bucket = &found[part][slot];
                                if (bucket->empty()) bucket->reserve(size_t(hi - fi) * 6);
                            }
                            bucket->insert(bucket->end(), {a, b, c});
                            PGVec3d s{}, t{};
                            if (!triangleDirections(a, b, c, s, t)) return;
                            for (uint32_t ci : {a, b, c}) {
                                along[ci - f.cornerStart] = add(along[ci - f.cornerStart], s);
                                across[ci - f.cornerStart] = add(across[ci - f.cornerStart], t);
                            }
                        });
                        for (uint32_t k = 0; k < f.cornerCount; ++k) emit(f.cornerStart + k, along[k], across[k]);
                    }
                }
            };
            const uint32_t always = 0, never = UINT32_MAX;
            const uint32_t threshold = faceCount >= 4096 ? always : never;
            runGeometryRanges<parts>(parts, threshold, buildFaces);

            std::map<uint32_t, size_t> sizes;
            for (const auto& part : found) for (const auto& [slot, list] : part) sizes[slot] += list.size();
            size_t total = 0;
            std::map<uint32_t, size_t> next;
            for (const auto& [slot, size] : sizes) {
                dm->submeshes.push_back({slot, static_cast<uint32_t>(total), static_cast<uint32_t>(size)});
                next[slot] = total;
                total += size;
            }
            struct Piece { const std::vector<uint32_t>* list; size_t start; };
            std::array<std::vector<Piece>, parts> pieces;
            for (uint32_t part = 0; part < parts; ++part) {
                for (const auto& [slot, list] : found[part]) {
                    pieces[part].push_back({&list, next[slot]});
                    next[slot] += list.size();
                }
            }
            dm->indices.resize(total);
            auto join = [&](uint32_t from, uint32_t to) {
                for (uint32_t part = from; part < to; ++part) {
                    for (const auto& piece : pieces[part]) std::copy(piece.list->begin(), piece.list->end(), dm->indices.begin() + piece.start);
                }
            };
            runGeometryRanges<parts>(parts, threshold, join);
        } else if (packedTriangles) {
            // Each corner belongs to exactly one triangle. Reuse its tangent
            // basis immediately, avoiding two full-size double3 scratch streams.
            auto buildTriangles = [&](uint32_t start, uint32_t end) {
                for (uint32_t fi = start; fi < end; ++fi) {
                    const uint32_t ci = fi * 3;
                    PGVec3d s{}, t{};
                    triangleDirections(ci, ci + 1, ci + 2, s, t);
                    // Match the mixed topology path's addition to +0.
                    s = add({}, s);
                    t = add({}, t);
                    for (uint32_t j = 0; j < 3; ++j) emit(ci + j, s, t);
                }
            };
            runGeometryRanges(faceCount, 4096, buildTriangles);
        } else {
            std::vector<PGVec3d> tan1(cornerCount, {0, 0, 0});
            std::vector<PGVec3d> tan2(cornerCount, {0, 0, 0});
            for (const auto& [slot, tris] : matTriangles) {
                (void)slot;
                for (const auto& tri : tris) {
                    PGVec3d s{}, t{};
                    if (!triangleDirections(tri[0], tri[1], tri[2], s, t)) continue;
                    for (uint32_t ci : tri) {
                        tan1[ci] = add(tan1[ci], s);
                        tan2[ci] = add(tan2[ci], t);
                    }
                }
            }
            auto buildVertices = [&](uint32_t start, uint32_t end) {
                for (uint32_t ci = start; ci < end; ++ci) emit(ci, tan1[ci], tan2[ci]);
            };
            runGeometryRanges(cornerCount, 16384, buildVertices);
        }

        // 6. Emit material-sorted submeshes & pre-reserved triangle index buffer
        size_t totalTriCount = 0;
        for (const auto& [slot, tris] : matTriangles) {
            (void)slot;
            totalTriCount += tris.size();
        }
        if (!tiles) dm->indices.reserve(totalTriCount * 3);
        for (const auto& [slot, tris] : matTriangles) {
            if (tris.empty()) continue;
            PGDisplaySubmesh sm{};
            sm.materialSlot = slot;
            sm.indexOffset = static_cast<uint32_t>(dm->indices.size());
            sm.indexCount = static_cast<uint32_t>(tris.size() * 3);
            for (const auto& t : tris) {
                dm->indices.push_back(t[0]);
                dm->indices.push_back(t[1]);
                dm->indices.push_back(t[2]);
            }
            dm->submeshes.push_back(sm);
        }

        // 7. Emit wireframe edge index pairs (2 display vertex indices per mesh edge)
        // Nearly always every edge belongs to a face and has a fixed place. Otherwise go through them one by one.
        const uint32_t edgeCount = static_cast<uint32_t>(mesh->edges.size());
        std::atomic<bool> direct{mesh->lineEnd == 0};
        if (direct) {
            dm->wireIndices.resize(size_t(edgeCount) * 2);
            auto drawEdges = [&](uint32_t start, uint32_t end) {
                for (uint32_t ei = start; ei < end; ++ei) {
                    const auto& ec = mesh->edgeCorners[ei];
                    const uint32_t c1 = ec.empty() ? kInvalidIdx : mesh->cornerNext[ec[0]];
                    if (c1 == kInvalidIdx) { direct = false; return; }
                    dm->wireIndices[size_t(ei) * 2] = ec[0];
                    dm->wireIndices[size_t(ei) * 2 + 1] = c1;
                }
            };
            runGeometryRanges(edgeCount, 16384, drawEdges);
        }
        if (!direct) {
            dm->wireIndices.clear();
            dm->wireIndices.reserve(size_t(edgeCount) * 2);
        }
        std::vector<uint32_t> vertRepDisplayIdx;
        for (uint32_t ei = 0; !direct && ei < edgeCount; ++ei) {
            if (mesh->lineEnd && mesh->edges[ei].id >= mesh->lineEnd) continue;
            const auto& ec = mesh->edgeCorners[ei];
            if (!ec.empty()) {
                uint32_t c0 = ec[0];
                uint32_t c1 = mesh->cornerNext[c0];
                if (c1 != kInvalidIdx) {
                    dm->wireIndices.push_back(c0);
                    dm->wireIndices.push_back(c1);
                    continue;
                }
            }
            // Lazy build of vertRepDisplayIdx only when a loose edge exists
            if (vertRepDisplayIdx.empty()) {
                vertRepDisplayIdx.assign(vertCount, kInvalidIdx);
                for (uint32_t ci = 0; ci < cornerCount; ++ci) {
                    uint32_t vi = cVertData[ci];
                    if (vi != kInvalidIdx && vertRepDisplayIdx[vi] == kInvalidIdx) {
                        vertRepDisplayIdx[vi] = ci;
                    }
                }
            }
            // Fallback for loose edge
            const auto& e = mesh->edges[ei];
            auto it0 = mesh->vertIndex.find(e.v0);
            auto it1 = mesh->vertIndex.find(e.v1);
            if (it0 != mesh->vertIndex.end() && it1 != mesh->vertIndex.end()) {
                uint32_t d0 = vertRepDisplayIdx[it0->second];
                uint32_t d1 = vertRepDisplayIdx[it1->second];
                if (d0 != kInvalidIdx && d1 != kInvalidIdx) {
                    dm->wireIndices.push_back(d0);
                    dm->wireIndices.push_back(d1);
                }
            }
        }

        return dm.release();
    } catch (const std::exception& e) {
        handleStdException(e, outDiagnostics);
        return nullptr;
    } catch (...) {
        handleUnknownException(outDiagnostics);
        return nullptr;
    }
}

size_t pg_display_mesh_vertex_count(PGDisplayMeshRef dm) { return dm ? dm->vertices.size() : 0; }
size_t pg_display_mesh_index_count(PGDisplayMeshRef dm) { return dm ? dm->indices.size() : 0; }
size_t pg_display_mesh_submesh_count(PGDisplayMeshRef dm) { return dm ? dm->submeshes.size() : 0; }
const PGDisplayVertex* pg_display_mesh_vertices(PGDisplayMeshRef dm) {
    return (dm && !dm->vertices.empty()) ? dm->vertices.data() : nullptr;
}
const uint32_t* pg_display_mesh_indices(PGDisplayMeshRef dm) {
    return (dm && !dm->indices.empty()) ? dm->indices.data() : nullptr;
}
const PGDisplaySubmesh* pg_display_mesh_submeshes(PGDisplayMeshRef dm) {
    return (dm && !dm->submeshes.empty()) ? dm->submeshes.data() : nullptr;
}
size_t pg_display_mesh_wire_index_count(PGDisplayMeshRef dm) { return dm ? dm->wireIndices.size() : 0; }
const uint32_t* pg_display_mesh_wire_indices(PGDisplayMeshRef dm) {
    return (dm && !dm->wireIndices.empty()) ? dm->wireIndices.data() : nullptr;
}

// ============================================================================
// C API: Commit Triangulate
// ============================================================================

void pg_mesh_hide_added_edges(PGMeshRef split, PGMeshRef original) {
    if (split && original) split->lineEnd = original->nextID;
}

PGStatus pg_mesh_commit_triangulate(
    PGMeshRef mesh,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
) {
    if (!mesh || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    if (mesh->readOnlyPreview) {
        DiagBuilder db;
        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "Cannot edit a read-only preview mesh");
        db.flush(outDiagnostics);
        return PG_ERR_UNSUPPORTED_OPERATION;
    }
    try {
        RemapBuilder remap;
        std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash> preservedEdges;
        for (const auto& e : mesh->edges) {
            preservedEdges.emplace(EdgeKey(e.v0, e.v1), std::make_pair(e.id, e.flags));
        }

        uint64_t nextID = mesh->nextID;
        std::vector<FaceSpec> newFaces;
        std::vector<uint32_t> source;
        newFaces.reserve(mesh->faces.size() * 2);

        std::vector<PGVec3d> fPts;
        std::vector<std::array<uint32_t, 3>> localTris;

        for (const auto& f : mesh->faces) {
            if (f.cornerCount == 3) {
                FaceSpec fs;
                fs.id = f.id;
                fs.materialSlot = f.materialSlot;
                fs.flags = f.flags;
                for (uint32_t k = 0; k < 3; ++k) {
                    const auto& c = mesh->corners[f.cornerStart + k];
                    fs.vertexIDs.push_back(c.vertexID);
                    fs.uvs.push_back(c.uv);
                    fs.splitNormals.push_back(c.splitNormal);
                    fs.cornerFlags.push_back(c.flags);
                    fs.cornerIDs.push_back(c.id);
                    if (mesh->layers) source.push_back(f.cornerStart + k);
                }
                newFaces.push_back(std::move(fs));
                continue;
            }

            fPts.resize(f.cornerCount);
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                uint32_t vi = mesh->vertIndex.at(mesh->corners[f.cornerStart + k].vertexID);
                fPts[k] = mesh->vertices[vi].position;
            }
            PGVec3d fn = computeNewellNormal(fPts);
            cutFace(*mesh, fPts, fn, localTris);
            remap.deletedFaces.push_back(f.id);

            for (const auto& lt : localTris) {
                FaceSpec fs;
                fs.id = nextID++;
                fs.materialSlot = f.materialSlot;
                fs.flags = f.flags;
                for (int j = 0; j < 3; ++j) {
                    const auto& c = mesh->corners[f.cornerStart + lt[j]];
                    fs.vertexIDs.push_back(c.vertexID);
                    fs.uvs.push_back(c.uv);
                    fs.splitNormals.push_back(c.splitNormal);
                    fs.cornerFlags.push_back(c.flags);
                    fs.cornerIDs.push_back(nextID++);
                    if (mesh->layers) source.push_back(f.cornerStart + lt[j]);
                }
                remap.faceRemaps.push_back({f.id, fs.id});
                remap.createdFaces.push_back(fs.id);
                newFaces.push_back(std::move(fs));
            }
        }

        auto* candidate = buildMeshFromSpecs(mesh->uuid, nextID, mesh->vertices, newFaces, &preservedEdges, false);
        std::unique_ptr<PGMeshOpaque> owned(candidate);
        if (mesh->layers && !mesh->layers->withinBudget(source.size())) return PG_ERR_LIMIT_EXCEEDED;
        transferMapLayers(*mesh, *candidate, source);
        PGStatus st = validateAndPublish(owned.release(), outMesh, outDiagnostics);
        if (st == PG_OK) {
            remap.flush(outRemap);
        }
        return st;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// C API: Build From Raw Indexed Polygon Soup
// ============================================================================

PGStatus pg_mesh_build_from_raw(
    const uint8_t uuid[16],
    const PGVec3d* positions,
    size_t vertexCount,
    const uint32_t* faceCornerCounts,
    size_t faceCount,
    const uint32_t* faceVertexIndices,
    size_t totalCornerCount,
    const PGVec2f* cornerUVs,
    const PGVec3f* cornerNormals,
    const uint32_t* faceMaterialSlots,
    bool allowReadOnlyFallback,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!outMesh) return PG_ERR_INVALID_ARGUMENT;
    *outMesh = nullptr;

    try {
        DiagBuilder db;
        if (vertexCount > 0 && !positions) {
            db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_VERTEX, 0, "Null positions array with non-zero vertexCount");
            db.flush(outDiagnostics);
            return PG_ERR_INVALID_ARGUMENT;
        }
        if (faceCount > 0 && (!faceCornerCounts || !faceVertexIndices)) {
            db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Null face arrays with non-zero faceCount");
            db.flush(outDiagnostics);
            return PG_ERR_INVALID_ARGUMENT;
        }

        // Validate indices & finite positions before building
        size_t sumCorners = 0;
        for (size_t fi = 0; fi < faceCount; ++fi) {
            if (faceCornerCounts[fi] < 3) {
                db.add(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_FACE, fi + 1, faceCornerCounts[fi], 3, "Raw face has fewer than 3 corners");
                db.flush(outDiagnostics);
                return PG_ERR_TOPOLOGY_INVARIANT;
            }
            if (faceCornerCounts[fi] > totalCornerCount - sumCorners) {
                db.add(PG_ERR_OVERFLOW, PG_DOMAIN_FACE, fi + 1, 0, static_cast<double>(totalCornerCount), "Face corner counts exceed totalCornerCount");
                db.flush(outDiagnostics);
                return PG_ERR_OVERFLOW;
            }
            sumCorners += faceCornerCounts[fi];
        }
        for (size_t i = 0; i < vertexCount; ++i) {
            if (!isFinite(positions[i])) {
                db.add(PG_ERR_NONFINITE, PG_DOMAIN_VERTEX, i + 1, 0, 0, "Non-finite vertex position in raw input");
                db.flush(outDiagnostics);
                return PG_ERR_NONFINITE;
            }
        }
        for (size_t ci = 0; ci < sumCorners; ++ci) {
            if (faceVertexIndices[ci] >= vertexCount) {
                db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_CORNER, ci + 1, faceVertexIndices[ci], static_cast<double>(vertexCount), "Face vertex index out of bounds");
                db.flush(outDiagnostics);
                return PG_ERR_INVALID_ARGUMENT;
            }
        }

        // Written straight into the records, in the order and with the IDs that buildMeshFromSpecs gives.
        auto built = std::make_unique<PGMeshOpaque>();
        auto& m = *built;
        if (uuid) std::memcpy(m.uuid, uuid, 16);
        m.vertices.resize(vertexCount);
        for (size_t i = 0; i < vertexCount; ++i) {
            m.vertices[i] = PGVertexRecord{};
            m.vertices[i].id = i + 1;
            m.vertices[i].position = positions[i];
        }
        m.faces.resize(faceCount);
        m.corners.resize(sumCorners);
        m.edges.reserve(sumCorners / 2 + 1);
        m.nextID = 1 + vertexCount + faceCount;
        EdgeFinder known(sumCorners);
        size_t ci = 0;
        for (size_t fi = 0; fi < faceCount; ++fi) {
            const uint32_t count = faceCornerCounts[fi];
            const size_t start = ci;
            auto& face = m.faces[fi] = PGFaceRecord{};
            face.id = 1 + vertexCount + fi;
            face.cornerStart = static_cast<uint32_t>(start);
            face.cornerCount = count;
            face.materialSlot = faceMaterialSlots ? faceMaterialSlots[fi] : 0;
            for (uint32_t k = 0; k < count; ++k, ++ci) {
                const uint64_t v0 = faceVertexIndices[ci] + 1ULL, v1 = faceVertexIndices[start + (k + 1) % count] + 1ULL;
                const uint64_t a = std::min(v0, v1), b = std::max(v0, v1);
                uint32_t* slot = known.find(a, b, m.edges);
                if (*slot == UINT32_MAX) {
                    *slot = static_cast<uint32_t>(m.edges.size());
                    PGEdgeRecord edge{};
                    edge.id = m.allocID();
                    edge.v0 = a;
                    edge.v1 = b;
                    m.edges.push_back(edge);
                }
                auto& corner = m.corners[ci] = PGCornerRecord{};
                corner.edgeID = m.edges[*slot].id;
                corner.id = m.allocID();
                corner.vertexID = v0;
                corner.flags = PG_CORNER_UNMAPPED_UV;
                if (cornerUVs) {
                    corner.uv = cornerUVs[ci];
                    corner.flags = PG_CORNER_NONE;
                }
                if (cornerNormals && isFinite(cornerNormals[ci]) && length(toVec3d(cornerNormals[ci])) > 1e-6) {
                    corner.splitNormal = cornerNormals[ci];
                    corner.flags |= PG_CORNER_HAS_SPLIT_NORMAL;
                }
            }
        }
        m.rebuildTopology();
        auto* candidate = built.release();
        PGStatus st = pg_mesh_validate(candidate, outDiagnostics);
        if (st == PG_OK) {
            *outMesh = candidate;
            return PG_OK;
        }

        // Read-only triangle preview fallback if allowed and triangles are readable
        if (allowReadOnlyFallback && !candidate->faces.empty() && !candidate->vertices.empty()) {
            // Ensure no nonfinite data before offering read-only preview
            bool allFinite = true;
            for (const auto& v : candidate->vertices) {
                if (!isFinite(v.position)) { allFinite = false; break; }
            }
            if (allFinite) {
                candidate->readOnlyPreview = true;
                *outMesh = candidate;
                return (st == PG_ERR_NON_MANIFOLD) ? PG_ERR_NON_MANIFOLD : st;
            }
        }

        pg_mesh_release(candidate);
        *outMesh = nullptr;
        return st;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
