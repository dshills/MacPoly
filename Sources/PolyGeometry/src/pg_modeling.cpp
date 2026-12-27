#include "pg_mesh_internal.hpp"
#include "pg_folds.hpp"
#include "pg_rework.hpp"
#include "pg_layer_sources.hpp"
#include <algorithm>
#include <cmath>
#include <new>
#include <numeric>
#include <queue>

using namespace pg;

namespace {

std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash>
collectPreservedEdges(const PGMeshOpaque& mesh) {
    std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash> out;
    out.reserve(mesh.edges.size());
    for (const auto& e : mesh.edges) {
        out.emplace(EdgeKey(e.v0, e.v1), std::make_pair(e.id, e.flags));
    }
    return out;
}

FaceSpec faceToSpec(const PGMeshOpaque& mesh, uint32_t fi, bool reverseWinding = false) {
    const auto& f = mesh.faces[fi];
    FaceSpec fs;
    fs.id = f.id;
    fs.materialSlot = f.materialSlot;
    fs.flags = f.flags;
    fs.vertexIDs.reserve(f.cornerCount);
    fs.uvs.reserve(f.cornerCount);
    fs.splitNormals.reserve(f.cornerCount);
    fs.cornerFlags.reserve(f.cornerCount);
    fs.cornerIDs.reserve(f.cornerCount);

    for (uint32_t k = 0; k < f.cornerCount; ++k) {
        uint32_t src = reverseWinding ? (f.cornerCount - 1 - k) : k;
        const auto& c = mesh.corners[f.cornerStart + src];
        fs.vertexIDs.push_back(c.vertexID);
        fs.uvs.push_back(c.uv);
        PGVec3f sn = c.splitNormal;
        if (reverseWinding && (c.flags & PG_CORNER_HAS_SPLIT_NORMAL)) {
            sn = {-sn.x, -sn.y, -sn.z};
        }
        fs.splitNormals.push_back(sn);
        fs.cornerFlags.push_back(c.flags);
        fs.cornerIDs.push_back(c.id);
    }
    return fs;
}

// Winding changes permute corner samples, not edges or vertices. Keep all
// original IDs and loose geometry. Only a reversal needs fresh adjacency.
template<class ShouldFlip>
std::unique_ptr<PGMeshOpaque> orientedCopy(const PGMeshOpaque& mesh,
        std::vector<PGVertexRecord> vertices, ShouldFlip flip, const double* normalMatrix = nullptr) {
    std::vector<uint8_t> reversed(mesh.faces.size());
    bool changed = false;
    for (size_t i = 0; i < reversed.size(); ++i) {
        reversed[i] = flip(i);
        changed |= reversed[i];
    }
    auto out = changed ? std::make_unique<PGMeshOpaque>() : std::make_unique<PGMeshOpaque>(mesh.sharedTopo);
    std::memcpy(out->uuid, mesh.uuid, sizeof(out->uuid));
    out->nextID = mesh.nextID;
    out->vertices = std::move(vertices);
    out->edges = mesh.edges;
    out->faces = mesh.faces;
    out->corners = mesh.corners;
    if (changed) {
        std::vector<uint32_t> source;
        if (mesh.layers) source.resize(mesh.corners.size());
        for (size_t fi = 0; fi < mesh.faces.size(); ++fi) {
            const auto& f = mesh.faces[fi];
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                const auto dst = f.cornerStart + k;
                const auto src = reversed[fi] ? f.cornerStart + f.cornerCount - 1 - k : dst;
                if (mesh.layers) source[dst] = src;
                if (!reversed[fi]) continue;
                auto& corner = out->corners[dst];
                corner = mesh.corners[src];
                corner.edgeID = mesh.corners[mesh.cornerPrev[src]].edgeID;
                if (!normalMatrix && (corner.flags & PG_CORNER_HAS_SPLIT_NORMAL))
                    corner.splitNormal = toVec3f(neg(toVec3d(corner.splitNormal)));
            }
        }
        out->rebuildTopology();
        transferMapLayers(mesh, *out, source);
        if (mesh.quadSplits) {
            PGQuadSplits splits;
            for (auto q : *mesh.quadSplits) {
                const auto flipFirst = reversed[mesh.faceIndex.at(q.first)];
                if (flipFirst != reversed[mesh.faceIndex.at(q.second)]) continue;
                if (flipFirst) {
                    std::reverse(q.vertices.begin(), q.vertices.end());
                    std::reverse(q.corners.begin(), q.corners.end());
                }
                splits.push_back(q);
            }
            if (!splits.empty()) out->quadSplits = std::make_shared<const PGQuadHistory>(std::move(splits));
        }
    } else {
        out->quadSplits = mesh.quadSplits;
        out->layers = mesh.layers;
        out->refreshBounds();
    }
    if (normalMatrix) {
        for (auto& c : out->corners) {
            if (c.flags & PG_CORNER_HAS_SPLIT_NORMAL)
                c.splitNormal = toVec3f(normalize(applyMat3RowMajor(normalMatrix, toVec3d(c.splitNormal))));
        }
    }
    return out;
}

// The proportional brush uses the nearest selected position, including
// across disconnected components. Partition the local copy in place so
// dense selections don't require a full scan per unselected vertex.
class FalloffSearch {
    static constexpr size_t leafSize = 16;
    std::vector<PGVec3d>& points;
    std::vector<uint8_t> axes;
    size_t queries = 0;

    static double coordinate(PGVec3d p, uint8_t axis) {
        return axis == 0 ? p.x : (axis == 1 ? p.y : p.z);
    }
    void partition(size_t begin, size_t end) {
        if (end - begin <= leafSize) return;
        AABB3d box;
        for (size_t i = begin; i < end; ++i) box.expand(points[i]);
        auto d = box.extent();
        const uint8_t axis = d.z > std::max(d.x, d.y) ? 2 : (d.y > d.x ? 1 : 0);
        const size_t mid = begin + (end - begin) / 2;
        axes[mid] = axis;
        std::nth_element(points.begin() + begin, points.begin() + mid, points.begin() + end,
            [axis](PGVec3d a, PGVec3d b) { return coordinate(a, axis) < coordinate(b, axis); });
        partition(begin, mid);
        partition(mid + 1, end);
    }
    double nearest(PGVec3d p, size_t begin, size_t end, double best) const {
        if (end - begin <= leafSize || axes.empty()) {
            for (size_t i = begin; i < end; ++i) best = std::min(best, distSq(p, points[i]));
            return best;
        }
        const size_t mid = begin + (end - begin) / 2;
        const uint8_t axis = axes[mid];
        const double delta = coordinate(p, axis) - coordinate(points[mid], axis);
        best = std::min(best, distSq(p, points[mid]));
        best = delta < 0 ? nearest(p, begin, mid, best) : nearest(p, mid + 1, end, best);
        if (delta * delta < best) {
            best = delta < 0 ? nearest(p, mid + 1, end, best) : nearest(p, begin, mid, best);
        }
        return best;
    }
public:
    explicit FalloffSearch(std::vector<PGVec3d>& positions) : points(positions) {}
    double distanceSquared(PGVec3d p, double radiusSquared) {
        // Avoid building a tree for a tiny brush, few candidates, or select-all.
        if (points.size() >= 64 && ++queries == 64) {
            axes.resize(points.size());
            partition(0, points.size());
        }
        return nearest(p, 0, points.size(), radiusSquared);
    }
};

double evalFalloff(double dist, double radius, PGFalloffMode mode) {
    if (dist >= radius || radius <= 1e-12) return 0.0;
    double u = std::clamp(dist / radius, 0.0, 1.0);
    double t = 1.0 - u;
    switch (mode) {
        case PG_FALLOFF_SMOOTH: return t * t * (3.0 - 2.0 * t);
        case PG_FALLOFF_LINEAR: return t;
        case PG_FALLOFF_SPHERE: return std::sqrt(std::max(0.0, 1.0 - u * u));
        case PG_FALLOFF_SHARP:  return t * t;
    }
    return t;
}

bool checkEditable(PGMeshRef mesh, PGDiagnosticList* outDiag) {
    if (!mesh) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_VERTEX, 0, "Null mesh");
        db.flush(outDiag);
        return false;
    }
    if (mesh->readOnlyPreview) {
        DiagBuilder db;
        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "This shape can only be looked at. Repair it first, then edit it.");
        db.flush(outDiag);
        return false;
    }
    return true;
}

// Helper: order a set of boundary edges into a single closed loop of directed vertex IDs
// matching the opposite direction of existing boundary half-edges (so new cap/bridge matches winding).
bool orderBoundaryLoop(
    const PGMeshOpaque& mesh,
    const uint64_t* edgeIDs,
    size_t count,
    std::vector<uint64_t>& outVerts,
    bool& outClosed,
    DiagBuilder& db
) {
    outVerts.clear();
    outClosed = false;
    if (!edgeIDs || count == 0) {
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_EDGE, 0, "Select the edges of an opening first.");
        return false;
    }

    // Collect directed boundary edges reversed from their existing face half-edge
    std::unordered_map<uint64_t, std::vector<uint64_t>> outAdj;
    std::unordered_map<uint64_t, int> inDeg;
    std::unordered_set<uint64_t> seenEdges;

    for (size_t i = 0; i < count; ++i) {
        uint64_t eid = edgeIDs[i];
        if (!seenEdges.insert(eid).second) continue;
        auto eit = mesh.edgeIndex.find(eid);
        if (eit == mesh.edgeIndex.end()) {
            db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_EDGE, eid, "The selected edge is not there any more. Select it again.");
            return false;
        }
        const auto& ec = mesh.edgeCorners[eit->second];
        if (ec.size() != 1) {
            db.add(PG_ERR_NON_MANIFOLD, PG_DOMAIN_EDGE, eid, static_cast<double>(ec.size()), 1.0, "This edge lies between two faces. Select only edges around an opening.");
            return false;
        }
        uint32_t c0 = ec[0];
        uint32_t c1 = mesh.cornerNext[c0];
        // Existing face goes c0.v -> c1.v; new adjacent face must go c1.v -> c0.v
        uint64_t fromV = mesh.corners[c1].vertexID;
        uint64_t toV = mesh.corners[c0].vertexID;
        outAdj[fromV].push_back(toV);
        inDeg[toV]++;
        if (!inDeg.count(fromV)) inDeg[fromV] = 0;
    }

    // Check degree <= 1 (simple loop or simple open chain, no bow-tie vertex)
    uint64_t startV = 0;
    int startCandidates = 0;
    for (const auto& [v, nxt] : outAdj) {
        if (nxt.size() > 1) {
            db.add(PG_ERR_NON_MANIFOLD, PG_DOMAIN_VERTEX, v, static_cast<double>(nxt.size()), 1.0, "The selected border touches itself at one vertex. Select one opening at a time.");
            return false;
        }
        if (inDeg[v] > 1) {
            db.add(PG_ERR_NON_MANIFOLD, PG_DOMAIN_VERTEX, v, static_cast<double>(inDeg[v]), 1.0, "The selected border touches itself at one vertex. Select one opening at a time.");
            return false;
        }
        if (inDeg[v] == 0) {
            startV = v;
            startCandidates++;
        }
    }

    if (startCandidates == 0) {
        outClosed = true;
        startV = outAdj.begin()->first;
    } else if (startCandidates == 1) {
        outClosed = false;
    } else {
        db.add(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_EDGE, edgeIDs[0], "The selected edges are not connected. Select the edges around one opening.");
        return false;
    }

    uint64_t cur = startV;
    std::unordered_set<uint64_t> visited;
    size_t steps = 0;
    while (true) {
        outVerts.push_back(cur);
        visited.insert(cur);
        auto it = outAdj.find(cur);
        if (it == outAdj.end() || it->second.empty()) break;
        uint64_t nxt = it->second[0];
        steps++;
        if (nxt == startV) {
            outClosed = true;
            break;
        }
        if (visited.count(nxt)) {
            db.add(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_VERTEX, nxt, "The selected border touches itself. Select one opening at a time.");
            return false;
        }
        cur = nxt;
    }

    if (steps != seenEdges.size()) {
        db.add(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_EDGE, edgeIDs[0], "The selected edges do not form one loop. Select the edges around one opening.");
        return false;
    }
    return true;
}

// A custom normal is a direction in a fan of incident faces. Its polar
// reference is the mean angle to the fan's edges. Its azimuth spans the
// two boundary rays (a full turn around an interior vertex).
struct FanFrame {
    PGVec3d normal{}, x{}, y{};
    double polar{}, span{};

    double azimuth(PGVec3d v) const {
        const double a = std::atan2(dot(v, y), dot(v, x));
        return a < 0 ? a + kTwoPi : a;
    }

    static double angle(PGVec3d a, PGVec3d b) {
        return std::atan2(length(cross(a, b)), dot(a, b));
    }

    // Preserve the fraction of the reference arc, or of its complement.
    static double mapAngle(double a, double from, double to) {
        return a <= from ? a / from * to : kTwoPi - (kTwoPi - a) / (kTwoPi - from) * (kTwoPi - to);
    }

    PGVec3f transport(PGVec3f authored, const FanFrame& after) const {
        const auto v = toVec3d(authored);
        const double tilt = angle(normal, v);
        if (tilt < 1e-6) return toVec3f(after.normal);
        const double a = mapAngle(tilt, polar, after.polar);
        const double b = mapAngle(azimuth(v), span, after.span);
        const auto tangent = add(mul(after.x, std::cos(b)), mul(after.y, std::sin(b)));
        return toVec3f(add(mul(after.normal, std::cos(a)), mul(tangent, std::sin(a))));
    }
};

using NormalEdits = std::unordered_map<uint32_t, PGVec3f>;

// Without a resolved plane, only exclude translations. Once the control
// face is known, in-plane motion on a planar face also leaves normals alone.
bool relativeMotion(const PGMeshOpaque& m, const std::vector<PGVertexRecord>& moved,
                    std::span<const uint32_t> vertices, double lenTol, std::optional<PGVec3d> normal = {}) {
    auto delta = [&](uint32_t i) { return sub(moved[i].position, m.vertices[i].position); };
    const auto first = delta(vertices.front());
    for (auto i : vertices.subspan(1)) {
        const auto d = sub(delta(i), first);
        if (normal ? std::abs(dot(*normal, d)) > lenTol : lengthSq(d) > lenTol * lenTol) return true;
    }
    return false;
}

// Gather only recorded parents touching a candidate fan. The vertex across
// a triangle's diagonal may be the only one with an authored direction.
template<class Visit>
void visitNearbySplits(const PGMeshOpaque& m, const std::vector<uint32_t>& candidates, Visit visit) {
    const auto& history = *m.quadSplits;
    auto neighborhood = [&](auto include) {
        for (auto fi : candidates) {
            const auto& f = m.faces[fi];
            for (uint32_t i = f.cornerStart; i < f.cornerStart + f.cornerCount; ++i) {
                include(i);
                if (f.cornerCount == 3 && m.cornerTwin[i] != kInvalidIdx)
                    include(m.cornerPrev[m.cornerTwin[i]]);
            }
        }
    };

    // For broad selections a single pass avoids sorting repeated hits from
    // most of the cage. Neither path materializes a filtered pose history.
    if (candidates.size() >= std::max<size_t>(32, history.size() / 2)) {
        std::unordered_set<uint64_t> nearby;
        neighborhood([&](uint32_t ci) { nearby.insert(m.corners[ci].vertexID); });
        for (const auto& q : history) {
            if (std::any_of(q.vertices.begin(), q.vertices.end(), [&](auto v) { return nearby.count(v); }))
                visit(q);
        }
        return;
    }

    std::vector<uint32_t> nearby;
    neighborhood([&](uint32_t ci) { nearby.push_back(m.cornerVert[ci]); });
    std::sort(nearby.begin(), nearby.end());
    nearby.erase(std::unique(nearby.begin(), nearby.end()), nearby.end());

    std::vector<const PGQuadSplit*> local;
    for (auto vi : nearby) {
        for (auto ci : m.vertexCorners[vi]) {
            if (m.faces[m.cornerFace[ci]].cornerCount != 3) continue;
            // An incident diagonal leaves vi on one of its two children.
            // The edge opposite vi is the next edge of this triangle.
            for (auto i : {ci, m.cornerNext[ci]}) {
                if (m.cornerTwin[i] == kInvalidIdx) continue;
                if (const auto* q = history.findDiagonal(m.corners[i].edgeID)) local.push_back(q);
            }
        }
    }
    // All hits point into the same immutable vector. Visit in record order.
    std::sort(local.begin(), local.end());
    local.erase(std::unique(local.begin(), local.end()), local.end());
    for (const auto* q : local) visit(*q);
}

// Work in the control surface before cutting any warped faces. Include
// stationary neighbors: their smooth fans also contain the turned faces.
NormalEdits transportCageNormals(const PGMeshOpaque& m, const std::vector<PGVertexRecord>& moved,
                                 const std::vector<uint32_t>& candidates, double lenTol, double planarityTol) {
    NormalEdits edits;
    if (candidates.empty()) return edits;

    // On later edits only join triangles that subdivision itself would
    // restore. A true authored triangle or a broken split stays independent.
    struct Links { uint32_t prev, next; };
    std::unordered_map<uint32_t, Links> perimeter;
    if (m.quadSplits) {
        visitNearbySplits(m, candidates, [&](const PGQuadSplit& q) {
            std::array<uint32_t, 4> loop;
            if (!usableQuad(m, q, loop)) return;
            for (unsigned i = 0; i < 4; ++i)
                perimeter.emplace(loop[i], Links{loop[(i + 3) % 4], loop[(i + 1) % 4]});
        });
    }
    auto links = [&](uint32_t c) {
        auto it = perimeter.find(c);
        return it == perimeter.end() ? Links{m.cornerPrev[c], m.cornerNext[c]} : it->second;
    };
    auto sameNormal = [&](uint32_t i, uint32_t j) {
        const auto& a = m.corners[i];
        const auto& b = m.corners[j];
        return (a.flags & b.flags & PG_CORNER_HAS_SPLIT_NORMAL) &&
               a.splitNormal.x == b.splitNormal.x && a.splitNormal.y == b.splitNormal.y &&
               a.splitNormal.z == b.splitNormal.z;
    };
    // A UV seam alone doesn't split a normal fan. A sharp edge or a
    // discontinuity in the authored directions at either end does.
    auto across = [&](uint32_t c) {
        const auto t = m.cornerTwin[c];
        if (t == kInvalidIdx || (m.edges[m.edgeIndex.at(m.corners[c].edgeID)].flags & PG_EDGE_SHARP) ||
            !sameNormal(c, links(t).next) || !sameNormal(links(c).next, t)) return kInvalidIdx;
        return t;
    };

    std::unordered_map<uint32_t, std::array<PGVec3d, 2>> normals;
    std::vector<PGVec3d> points;
    std::vector<uint32_t> fan;
    auto frame = [&](const std::vector<PGVertexRecord>& vertices, unsigned side, bool closed, FanFrame& f) {
        auto pos = [&](uint32_t c) { return vertices[m.cornerVert[c]].position; };
        const auto origin = pos(fan.front());
        auto ray = [&](uint32_t c) { return sub(pos(c), origin); };
        for (auto c : fan) {
            auto& normal = normals[m.cornerFace[c]][side];
            if (lengthSq(normal) == 0) {
                points.clear();
                auto i = c;
                do {
                    points.push_back(pos(i));
                    i = links(i).next;
                } while (i != c);
                normal = computeNewellNormal(points);
                if (lengthSq(normal) < 0.5) return false;
            }
            const auto l = links(c);
            const double angle = FanFrame::angle(ray(l.next), ray(l.prev));
            f.normal = add(f.normal, mul(normal, angle));
        }
        f.normal = normalize(f.normal);
        const auto first = ray(links(fan.front()).next);
        f.y = normalize(cross(f.normal, normalize(first)));
        if (lengthSq(f.y) < 0.5) return false;
        f.x = cross(f.y, f.normal);
        for (auto c : fan) f.polar += FanFrame::angle(f.normal, ray(links(c).next));
        f.span = kTwoPi;
        if (!closed) {
            const auto last = ray(links(fan.back()).prev);
            f.polar += FanFrame::angle(f.normal, last);
            f.span = f.azimuth(last);
        }
        f.polar /= (closed ? fan.size() : fan.size() + 1);
        return f.span > 0 && f.polar > 0;
    };

    std::unordered_set<uint32_t> visited;
    auto visit = [&](uint32_t seed) {
        if (!(m.corners[seed].flags & PG_CORNER_HAS_SPLIT_NORMAL) || visited.count(seed)) return;
        // Start at the outgoing boundary, or the earliest face in a ring.
        uint32_t first = seed, c = seed;
        bool closed = false;
        while (true) {
            const auto t = across(c);
            if (t == kInvalidIdx) { first = c; break; }
            c = links(t).next;
            if (c == seed) { closed = true; break; }
            first = std::min(first, c);
        }
        fan.clear();
        c = first;
        do {
            visited.insert(c);
            fan.push_back(c);
            c = across(links(c).prev);
        } while (c != kInvalidIdx && c != first);
        FanFrame before, after;
        if (!frame(m.vertices, 0, closed, before) || !frame(moved, 1, closed, after)) return;
        const auto old = m.corners[first].splitNormal;
        const auto value = before.transport(old, after);
        if (!isFinite(value) || (old.x == value.x && old.y == value.y && old.z == value.z)) return;
        for (auto i : fan) {
            edits[i] = value;
            // The second copy at a restored diagonal must agree bit for bit.
            if (links(i).prev != m.cornerPrev[i]) edits[m.cornerTwin[m.cornerPrev[i]]] = value;
        }
    };
    for (auto fi : candidates) {
        const auto& f = m.faces[fi];
        auto start = f.cornerStart;
        // A stored triangle may start on the internal diagonal.
        if (!perimeter.count(start) && perimeter.count(m.cornerNext[start])) start = m.cornerNext[start];
        if (m.quadSplits && f.cornerCount == 3) {
            // A slide in one triangle's plane can still turn the original
            // quad. Use the same perimeter here as in the normal frames.
            points.clear();
            std::array<uint32_t, 4> vertices;
            auto i = start;
            const size_t count = perimeter.count(start) ? 4 : 3;
            for (size_t k = 0; k < count; ++k) {
                vertices[k] = m.cornerVert[i];
                points.push_back(moved[vertices[k]].position);
                i = links(i).next;
            }
            const auto normal = computeNewellNormal(points);
            if (isFacePlanar(points, normal, planarityTol) &&
                !relativeMotion(m, moved, {vertices.data(), count}, lenTol, normal)) continue;
        }
        auto c = start;
        do {
            visit(c);
            c = links(c).next;
        } while (c != start);
    }
    return edits;
}

} // namespace

// ============================================================================
// pg_mesh_transform_vertices
// ============================================================================

PGStatus pg_mesh_transform_vertices(
    PGMeshRef mesh,
    const uint64_t* vertexIDs,
    size_t vertexCount,
    PGMat4d transform,
    PGVec3d pivot,
    bool proportional,
    double proportionalRadius,
    PGFalloffMode falloff,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    if (!isFinite(transform) || !isFinite(pivot) || (proportional && (!isFinite(proportionalRadius) || proportionalRadius < 0.0))) {
        DiagBuilder db;
        db.add(PG_ERR_NONFINITE, PG_DOMAIN_VERTEX, 0, "This move needs ordinary numbers for its size, turn and place.");
        db.flush(outDiagnostics);
        return PG_ERR_NONFINITE;
    }
    try {
        const size_t vCount = mesh->vertices.size();
        std::vector<uint8_t> isSelected(vCount, 0);
        std::vector<PGVec3d> selPositions;
        selPositions.reserve(vertexCount);
        AABB3d selBox;
        if (vertexIDs) {
            for (size_t i = 0; i < vertexCount; ++i) {
                auto it = mesh->vertIndex.find(vertexIDs[i]);
                if (it != mesh->vertIndex.end()) {
                    uint32_t idx = it->second;
                    if (!isSelected[idx]) {
                        isSelected[idx] = 1;
                        const PGVec3d& sp = mesh->vertices[idx].position;
                        selPositions.push_back(sp);
                        selBox.expand(sp);
                    }
                }
            }
        }
        if (selPositions.empty()) {
            *outMesh = pg_mesh_clone(mesh);
            RemapBuilder rb;
            rb.flush(outRemap);
            return PG_OK;
        }

        PGMat4d worldMat = mat4Mul(mat4Translate(pivot), mat4Mul(transform, mat4Translate(neg(pivot))));
        std::vector<PGVertexRecord> newVerts = mesh->vertices;
        std::vector<uint32_t> movedVerts;
        movedVerts.reserve(selPositions.size() * 4);

        const bool useProp = proportional && proportionalRadius > 1e-12;
        const double propRSq = proportionalRadius * proportionalRadius;
        const double minX = selBox.min.x - proportionalRadius;
        const double maxX = selBox.max.x + proportionalRadius;
        const double minY = selBox.min.y - proportionalRadius;
        const double maxY = selBox.max.y + proportionalRadius;
        const double minZ = selBox.min.z - proportionalRadius;
        const double maxZ = selBox.max.z + proportionalRadius;

        // The falloff leaves points alone that only hidden faces use.
        auto isHidden = [&](uint32_t vi) {
            if (vi >= mesh->vertexCorners.size()) return false;
            bool any = false;
            for (uint32_t ci : mesh->vertexCorners[vi]) {
                const uint32_t fi = mesh->cornerFace[ci];
                if (fi == kInvalidIdx) continue;
                if (!(mesh->faces[fi].flags & PG_FACE_SCULPT_HIDDEN)) return false;
                any = true;
            }
            return any;
        };
        FalloffSearch search(selPositions);
        for (uint32_t vi = 0; vi < vCount; ++vi) {
            double w = 0.0;
            const PGVec3d& p = mesh->vertices[vi].position;
            if (isSelected[vi]) {
                w = 1.0;
            } else if (useProp && !isHidden(vi) && p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY && p.z >= minZ && p.z <= maxZ) {
                const double minDSq = search.distanceSquared(p, propRSq);
                if (minDSq < propRSq) {
                    w = evalFalloff(std::sqrt(minDSq), proportionalRadius, falloff);
                }
            }
            if (w > 0.0) {
                PGVec3d tp = mat4TransformPoint(worldMat, p);
                if (!isFinite(tp)) {
                    DiagBuilder db;
                    db.add(PG_ERR_NONFINITE, PG_DOMAIN_VERTEX, mesh->vertices[vi].id, "This moves a vertex too far away. Use a smaller value.");
                    db.flush(outDiagnostics);
                    return PG_ERR_NONFINITE;
                }
                newVerts[vi].position = (w >= 1.0) ? tp : lerp(p, tp, w);
                movedVerts.push_back(vi);
            }
        }

        // Compute new bounds diagonal for planarity tolerance (fast incremental over old bounds + moved verts when valid)
        AABB3d box;
        for (const auto& v : newVerts) box.expand(v.position);
        double diag = box.valid() ? length(sub(box.max, box.min)) : 0.0;
        double lenTol = std::max(1e-9, diag * 1e-10);
        double areaTol = lenTol * lenTol;
        double planarityTol = std::max(1e-7, diag * 1e-8);

        // Collect affected faces & edges using flat byte flags (zero hash-table allocations!)
        std::vector<uint8_t> faceSeen(mesh->faces.size(), 0);
        std::vector<uint8_t> edgeSeen(mesh->edges.size(), 0);
        std::vector<uint32_t> affectedFaces;
        std::vector<uint32_t> affectedEdges;
        affectedFaces.reserve(movedVerts.size() * 4);
        affectedEdges.reserve(movedVerts.size() * 4);
        for (uint32_t vi : movedVerts) {
            if (vi < mesh->vertexCorners.size()) {
                for (uint32_t ci : mesh->vertexCorners[vi]) {
                    uint32_t fi = mesh->cornerFace[ci];
                    if (fi != kInvalidIdx && !faceSeen[fi]) {
                        faceSeen[fi] = 1;
                        affectedFaces.push_back(fi);
                    }
                }
            }
            if (vi < mesh->vertexEdges.size()) {
                for (uint32_t ei : mesh->vertexEdges[vi]) {
                    if (!edgeSeen[ei]) {
                        edgeSeen[ei] = 1;
                        affectedEdges.push_back(ei);
                    }
                }
            }
        }

        // Single-pass O(affected) edge & face validation + warp detection (zero hash sets, single Newell normal!)
        DiagBuilder db;
        const size_t nVerts = mesh->vertices.size();
        for (uint32_t ei : affectedEdges) {
            const auto& e = mesh->edges[ei];
            uint32_t v0i = (e.v0 >= 1 && e.v0 <= nVerts && mesh->vertices[e.v0 - 1].id == e.v0)
                ? static_cast<uint32_t>(e.v0 - 1) : mesh->vertIndex.at(e.v0);
            uint32_t v1i = (e.v1 >= 1 && e.v1 <= nVerts && mesh->vertices[e.v1 - 1].id == e.v1)
                ? static_cast<uint32_t>(e.v1 - 1) : mesh->vertIndex.at(e.v1);
            double d = dist(newVerts[v0i].position, newVerts[v1i].position);
            if (d <= lenTol) {
                db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_EDGE, e.id, d, lenTol, "This would squeeze an edge to nothing. Move or scale less.");
                db.flush(outDiagnostics);
                return PG_ERR_DEGENERATE_GEOMETRY;
            }
        }

        std::unordered_set<uint32_t> warpedFaces;
        std::vector<uint32_t> normalCandidates;
        std::vector<PGVec3d> fPts;
        fPts.reserve(8);
        for (uint32_t fi : affectedFaces) {
            const auto& f = mesh->faces[fi];
            fPts.resize(f.cornerCount);
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                uint32_t vi = mesh->cornerVert[f.cornerStart + k];
                fPts[k] = newVerts[vi].position;
            }
            PGVec3d fn = computeNewellNormal(fPts);
            const bool warped = f.cornerCount > 3 && (lengthSq(fn) < 0.5 || !isFacePlanar(fPts, fn, planarityTol));
            const std::span<const uint32_t> vertices(mesh->cornerVert.data() + f.cornerStart, f.cornerCount);
            // A child triangle can slide within its own plane, yet change
            // the parent. Its fourth corner may hold the only normal.
            const bool deferPlane = mesh->quadSplits && f.cornerCount == 3;
            if (warped || relativeMotion(*mesh, newVerts, vertices, lenTol, deferPlane ? std::nullopt : std::optional{fn})) {
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    const auto ci = f.cornerStart + k;
                    const auto twin = mesh->cornerTwin[ci];
                    if ((mesh->corners[ci].flags & PG_CORNER_HAS_SPLIT_NORMAL) ||
                        (deferPlane && twin != kInvalidIdx &&
                         (mesh->corners[mesh->cornerPrev[twin]].flags & PG_CORNER_HAS_SPLIT_NORMAL))) {
                        normalCandidates.push_back(fi);
                        break;
                    }
                }
            }
            if (warped) {
                warpedFaces.insert(fi);
                continue;
            }
            double area = computePolygonArea(fPts, fn);
            if (lengthSq(fn) < 0.5 || area <= areaTol) {
                db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, f.id, area, areaTol, "This would flatten a face to nothing. Move or scale less.");
                db.flush(outDiagnostics);
                return PG_ERR_DEGENERATE_GEOMETRY;
            }
            if (f.cornerCount > 3 && isPolygonSelfCrossing2D(fPts, fn, lenTol)) {
                db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, f.id, 0.0, 0.0, "This would fold a face over itself. Move or scale less.");
                db.flush(outDiagnostics);
                return PG_ERR_DEGENERATE_GEOMETRY;
            }
        }
        const auto edits = transportCageNormals(*mesh, newVerts, normalCandidates, lenTol, planarityTol);
        auto normalAt = [&](uint32_t ci) {
            const auto it = edits.find(ci);
            return it == edits.end() ? mesh->corners[ci].splitNormal : it->second;
        };

        // Both builders emit the actual descendants together per parent.
        // Keep previous splits across subsequent drags, never across a
        // general topology rebuild or a user triangulation.
        auto rememberSplits = [&](PGMeshOpaque& result, const RemapBuilder& remap) {
            // Split children received their source value at emission. The
            // other incident faces kept their corner IDs across the rebuild.
            for (const auto& [ci, normal] : edits) {
                const auto it = result.cornerIndex.find(mesh->corners[ci].id);
                if (it != result.cornerIndex.end()) result.corners[it->second].splitNormal = normal;
            }
            PGQuadSplits splits;
            if (mesh->quadSplits) splits.assign(mesh->quadSplits->begin(), mesh->quadSplits->end());
            const auto& entries = remap.faceRemaps;
            for (size_t i = 0, end; i < entries.size(); i = end) {
                const auto parent = entries[i].sourceID;
                end = i + 1;
                while (end < entries.size() && entries[end].sourceID == parent) ++end;
                const auto& f = mesh->faces[mesh->faceIndex.at(parent)];
                if (f.cornerCount != 4 || end - i != 2) continue;
                PGQuadSplit q{parent, entries[i].targetID, entries[i + 1].targetID, 0, {}, {}};
                for (unsigned k = 0; k < 4; ++k) {
                    const auto& c = mesh->corners[f.cornerStart + k];
                    q.vertices[k] = c.vertexID;
                    q.corners[k] = c.id;
                }
                const auto& child = result.faces[result.faceIndex.at(q.first)];
                for (uint32_t j = 0; j < child.cornerCount; ++j) {
                    const auto edge = result.corners[child.cornerStart + j].edgeID;
                    if (mesh->edgeIndex.find(edge) == mesh->edgeIndex.end()) q.diagonal = edge;
                }
                if (q.diagonal) splits.push_back(q);
            }
            if (result.validSplitHistory(splits))
                result.quadSplits = std::make_shared<const PGQuadHistory>(std::move(splits));
        };

        if (warpedFaces.empty()) {
            std::unique_ptr<PGMeshOpaque> candidate;
            if (edits.empty()) {
                candidate = mesh->copyForVertexEdit(std::move(newVerts));
            } else {
                candidate = std::make_unique<PGMeshOpaque>(mesh->sharedTopo);
                mesh->copyVertexStateTo(*candidate, std::move(newVerts));
                candidate->edges = mesh->edges;
                candidate->corners = mesh->corners;
                for (const auto& [ci, normal] : edits) candidate->corners[ci].splitNormal = normal;
            }
            candidate->cachedBounds.min = box.min;
            candidate->cachedBounds.max = box.max;
            candidate->cachedBounds.valid = box.valid();
            candidate->tolerance = lenTol;
            *outMesh = candidate.release();
            RemapBuilder rb;
            rb.flush(outRemap);
            return PG_OK;
        }

        // Fast local-split path when only a subset of faces warped (avoids O(N) FaceSpec/EdgeMap rebuild!)
        std::vector<uint32_t> source;
        if (mesh->layers) source.reserve(mesh->corners.size() + warpedFaces.size() * 6);
        auto keepFace = [&](const PGFaceRecord& f) {
            if (mesh->layers)
                for (uint32_t k = 0; k < f.cornerCount; ++k) source.push_back(f.cornerStart + k);
        };
        {
            bool canUseFastLocalSplit = true;
            uint64_t nextID = mesh->nextID;
            RemapBuilder remap;
            PGEdgeBuffer newEdges = mesh->edges;
            PGFaceBuffer outFaces;
            PGCornerBuffer outCorners;
            outFaces.reserve(mesh->faces.size() + warpedFaces.size() * 2);
            outCorners.reserve(mesh->corners.size() + warpedFaces.size() * 6);

            auto existingEdgeConnects = [&](uint64_t va, uint64_t vb) -> bool {
                auto it = mesh->vertIndex.find(va);
                if (it == mesh->vertIndex.end()) return false;
                uint32_t vi = it->second;
                if (vi >= mesh->vertexEdges.size()) return false;
                for (uint32_t ei : mesh->vertexEdges[vi]) {
                    const auto& e = mesh->edges[ei];
                    if ((e.v0 == va && e.v1 == vb) || (e.v0 == vb && e.v1 == va)) return true;
                }
                return false;
            };

            std::vector<std::array<uint32_t, 3>> localTris;
            std::unordered_map<EdgeKey, uint64_t, EdgeKeyHash> localEdgeMap;
            std::unordered_set<EdgeKey, EdgeKeyHash> addedDiagonals;

            for (uint32_t fi = 0; fi < mesh->faces.size() && canUseFastLocalSplit; ++fi) {
                const auto& f = mesh->faces[fi];
                if (!warpedFaces.count(fi)) {
                    keepFace(f);
                    PGFaceRecord nf = f;
                    nf.cornerStart = static_cast<uint32_t>(outCorners.size());
                    outFaces.push_back(nf);
                    outCorners.insert(outCorners.end(),
                                      mesh->corners.begin() + f.cornerStart,
                                      mesh->corners.begin() + f.cornerStart + f.cornerCount);
                    continue;
                }

                // Seed boundary edge IDs of this warped face
                localEdgeMap.clear();
                fPts.resize(f.cornerCount);
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    const auto& c0 = mesh->corners[f.cornerStart + k];
                    const auto& c1 = mesh->corners[f.cornerStart + ((k + 1) % f.cornerCount)];
                    localEdgeMap[EdgeKey(c0.vertexID, c1.vertexID)] = c0.edgeID;
                    fPts[k] = newVerts[mesh->cornerVert[f.cornerStart + k]].position;
                }
                PGVec3d fn = computeNewellNormal(fPts);
                triangulateWarpedFace(fPts, fn, *mesh, f.cornerStart, lenTol, localTris);
                if (localTris.empty()) {
                    canUseFastLocalSplit = false;
                    break;
                }

                remap.deletedFaces.push_back(f.id);
                for (const auto& lt : localTris) {
                    // Check triangle area and edges
                    PGVec3d p0 = fPts[lt[0]], p1 = fPts[lt[1]], p2 = fPts[lt[2]];
                    PGVec3d cr = cross(sub(p1, p0), sub(p2, p0));
                    double triArea = 0.5 * length(cr);
                    if (triArea <= areaTol) {
                        canUseFastLocalSplit = false;
                        break;
                    }

                    uint64_t newFID = nextID++;
                    PGFaceRecord tf{};
                    tf.id = newFID;
                    tf.cornerStart = static_cast<uint32_t>(outCorners.size());
                    tf.cornerCount = 3;
                    tf.materialSlot = f.materialSlot;
                    tf.flags = f.flags;

                    for (int j = 0; j < 3; ++j) {
                        const auto& srcC = mesh->corners[f.cornerStart + lt[j]];
                        const auto& nxtC = mesh->corners[f.cornerStart + lt[(j + 1) % 3]];
                        EdgeKey ek(srcC.vertexID, nxtC.vertexID);
                        uint64_t eid = 0;
                        auto eit = localEdgeMap.find(ek);
                        if (eit != localEdgeMap.end()) {
                            eid = eit->second;
                        } else {
                            // Brand-new internal diagonal: verify it doesn't collide with an existing edge or earlier split diagonal
                            if (existingEdgeConnects(srcC.vertexID, nxtC.vertexID) ||
                                !addedDiagonals.insert(ek).second ||
                                dist(fPts[lt[j]], fPts[lt[(j + 1) % 3]]) <= lenTol) {
                                canUseFastLocalSplit = false;
                                break;
                            }
                            eid = nextID++;
                            PGEdgeRecord ne{};
                            ne.id = eid;
                            ne.v0 = ek.a;
                            ne.v1 = ek.b;
                            ne.flags = 0;
                            newEdges.push_back(ne);
                            localEdgeMap[ek] = eid;
                        }

                        PGCornerRecord nc = srcC;
                        nc.splitNormal = normalAt(f.cornerStart + lt[j]);
                        nc.id = nextID++;
                        nc.edgeID = eid;
                        outCorners.push_back(nc);
                        if (mesh->layers) source.push_back(f.cornerStart + lt[j]);
                    }
                    if (!canUseFastLocalSplit) break;

                    outFaces.push_back(tf);
                    remap.faceRemaps.push_back({f.id, newFID});
                    remap.createdFaces.push_back(newFID);
                }
            }

            if (canUseFastLocalSplit && (!mesh->layers || mesh->layers->withinBudget(source.size()))) {
                auto candidate = std::make_unique<PGMeshOpaque>();
                std::memcpy(candidate->uuid, mesh->uuid, 16);
                candidate->nextID = nextID;
                candidate->vertices = std::move(newVerts);
                candidate->edges = std::move(newEdges);
                candidate->faces = std::move(outFaces);
                candidate->corners = std::move(outCorners);
                candidate->rebuildTopology();
                transferMapLayers(*mesh, *candidate, source);
                rememberSplits(*candidate, remap);
                *outMesh = candidate.release();
                remap.flush(outRemap);
                return PG_OK;
            }
        }

        RemapBuilder remap;
        source.clear();
        auto preservedEdges = collectPreservedEdges(*mesh);
        uint64_t nextID = mesh->nextID;

        std::vector<FaceSpec> newFaces;
        newFaces.reserve(mesh->faces.size());
        std::vector<std::array<uint32_t, 3>> localTris;

        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
            const auto& f = mesh->faces[fi];
            if (f.cornerCount <= 3) {
                keepFace(f);
                newFaces.push_back(faceToSpec(*mesh, fi, false));
                continue;
            }
            fPts.resize(f.cornerCount);
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                uint32_t vi = mesh->vertIndex.at(mesh->corners[f.cornerStart + k].vertexID);
                fPts[k] = newVerts[vi].position;
            }
            PGVec3d fn = computeNewellNormal(fPts);
            if (lengthSq(fn) < 0.5 || !isFacePlanar(fPts, fn, planarityTol)) {
                // A full rebuild can also visit previously warped, untouched faces.
                if (warpedFaces.count(fi))
                    triangulateWarpedFace(fPts, fn, *mesh, f.cornerStart, lenTol, localTris);
                else
                    triangulateFaceLocal(fPts, lengthSq(fn) > 0.5 ? fn : PGVec3d{0, 1, 0}, localTris);
                remap.deletedFaces.push_back(f.id);
                for (const auto& lt : localTris) {
                    FaceSpec fs;
                    fs.id = nextID++;
                    fs.materialSlot = f.materialSlot;
                    fs.flags = f.flags;
                    for (int j = 0; j < 3; ++j) {
                        const auto& c = mesh->corners[f.cornerStart + lt[j]];
                        if (mesh->layers) source.push_back(f.cornerStart + lt[j]);
                        fs.vertexIDs.push_back(c.vertexID);
                        fs.uvs.push_back(c.uv);
                        fs.splitNormals.push_back(normalAt(f.cornerStart + lt[j]));
                        fs.cornerFlags.push_back(c.flags);
                        fs.cornerIDs.push_back(nextID++);
                    }
                    remap.faceRemaps.push_back({f.id, fs.id});
                    remap.createdFaces.push_back(fs.id);
                    newFaces.push_back(std::move(fs));
                }
            } else {
                keepFace(f);
                newFaces.push_back(faceToSpec(*mesh, fi, false));
            }
        }

        std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(
            mesh->uuid, nextID, newVerts, newFaces, &preservedEdges, false));
        for (size_t e = 0; e < mesh->edges.size(); ++e)
            if (mesh->edgeCorners[e].empty()) candidate->edges.push_back(mesh->edges[e]);
        if (candidate->edges.size() != candidate->edgeIndex.size()) candidate->rebuildTopology();
        transferMapLayers(*mesh, *candidate, source);
        rememberSplits(*candidate, remap);
        PGStatus st = validateAndPublish(candidate.release(), outMesh, outDiagnostics);
        if (st == PG_OK) remap.flush(outRemap);
        return st;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// pg_mesh_apply_transform
// ============================================================================

PGStatus pg_mesh_apply_transform(
    PGMeshRef mesh,
    PGMat4d transform,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    if (!isFinite(transform)) {
        DiagBuilder db;
        db.add(PG_ERR_NONFINITE, PG_DOMAIN_VERTEX, 0, "This move needs ordinary numbers for its size, turn and place.");
        db.flush(outDiagnostics);
        return PG_ERR_NONFINITE;
    }
    double det = mat4Det3(transform);
    double minCol = mat4MinColumnLength(transform);
    if (minCol < 1e-6 || std::abs(det) < 1e-18) {
        DiagBuilder db;
        db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_VERTEX, 0, minCol, 1e-6, "A size of 0 would flatten the shape. Use a larger one.");
        db.flush(outDiagnostics);
        return PG_ERR_DEGENERATE_GEOMETRY;
    }
    try {
        double nMat[9];
        if (!mat4NormalMatrix(transform, nMat)) {
            DiagBuilder db;
            db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_VERTEX, 0, det, 1e-18, "This would flatten the shape. Use a size above 0 on every axis.");
            db.flush(outDiagnostics);
            return PG_ERR_DEGENERATE_GEOMETRY;
        }
        bool reverseWinding = (det < 0.0);

        std::vector<PGVertexRecord> newVerts = mesh->vertices;
        for (auto& v : newVerts) {
            v.position = mat4TransformPoint(transform, v.position);
            if (!isFinite(v.position)) {
                DiagBuilder db;
                db.add(PG_ERR_NONFINITE, PG_DOMAIN_VERTEX, v.id, "This moves a vertex too far away. Use a smaller value.");
                db.flush(outDiagnostics);
                return PG_ERR_NONFINITE;
            }
        }

        auto candidate = orientedCopy(*mesh, std::move(newVerts), [reverseWinding](size_t) { return reverseWinding; }, nMat);
        return validateAndPublish(candidate.release(), outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// pg_mesh_extrude_region
// ============================================================================

// Both operations retain all original face corners, then append a quad for
// each boundary edge. A cap vertex may have distinct colors on either side
// of a seam, so sample the selected face's two loops, never the vertex.
//
// `from` names the source corner of every new corner. The first `kept` ones are
// original corners. Where several of those became one, `joined` has the others.
using JoinedCorners = std::unordered_map<uint32_t, std::vector<uint32_t>>;
static void finishRegionEdit(const PGMeshOpaque& src, PGMeshOpaque& dst, const std::vector<uint32_t>& from,
                             size_t kept, const JoinedCorners& joined) {
    if (dst.corners.size() != from.size() || kept > from.size())
        throw std::invalid_argument("Invalid region corner layout");
    // The face builder does not emit loose edges. Keep those edges, and
    // carry seam, sharp and crease marks to displaced copies on the cap.
    for (uint32_t i = 0; i < src.edges.size(); ++i) {
        const auto& edge = src.edges[i];
        if (src.edgeCorners[i].empty()) dst.edges.push_back(edge);
    }
    if (dst.edgeIndex.size() != dst.edges.size()) dst.rebuildTopology();
    for (size_t i = 0; i < kept; ++i) {
        const auto& origin = src.corners[from[i]];
        const auto& to = dst.corners[i];
        if (origin.edgeID == to.edgeID) continue;
        const auto& edge = src.edges[src.edgeIndex.at(origin.edgeID)];
        if (edge.flags) dst.edges[dst.edgeIndex.at(to.edgeID)].flags = edge.flags;
    }
    if (!src.layers) return;
    if (!src.layers->withinBudget(dst.corners.size()))
        throw std::length_error("Region exceeds the map layer budget");
    auto layers = std::make_shared<PGMeshLayers>(*src.layers);
    for (auto& map : layers->uv.maps) {
        if (!map.data) continue; // active UV is stored on the corner records
        auto samples = std::make_shared<PGMapSample>();
        const auto& input = *map.data;
        samples->uv.reserve(from.size());
        for (size_t i = 0; i < kept; ++i) samples->uv.push_back(input.uv[from[i]]);
        for (const auto& [i, others] : joined) {
            PGVec2f sum = samples->uv[i];
            for (uint32_t c : others) sum = {sum.x + input.uv[c].x, sum.y + input.uv[c].y};
            const float share = 1.0f / static_cast<float>(others.size() + 1);
            samples->uv[i] = {sum.x * share, sum.y * share};
        }
        if (!input.flags.empty()) {
            samples->flags.reserve(from.size());
            for (size_t i = 0; i < kept; ++i) samples->flags.push_back(input.flags[from[i]]);
        }
        samples->flags.resize(from.size(), PG_CORNER_NONE);
        for (size_t i = kept; i < from.size(); ++i) samples->uv.push_back(dst.corners[i].uv);
        map.data = std::move(samples);
    }
    for (auto& map : layers->color.maps) {
        auto samples = std::make_shared<PGMapSample>();
        samples->color.reserve(from.size());
        const auto& input = map.data->color;
        for (uint32_t c : from) samples->color.push_back(input[c]);
        map.data = std::move(samples);
    }
    dst.layers = std::move(layers);
}

/// Every original corner stays, and every side of the border adds a quad.
template<typename Boundary>
static void finishRegionEdit(const PGMeshOpaque& src, PGMeshOpaque& dst, const std::vector<Boundary>& boundary) {
    std::vector<uint32_t> from(src.corners.size());
    std::iota(from.begin(), from.end(), 0u);
    from.reserve(from.size() + 4 * boundary.size());
    for (const auto& edge : boundary) {
        const uint32_t a = edge.cornerIdx, b = src.cornerNext[a];
        from.insert(from.end(), {a, b, b, a});
    }
    finishRegionEdit(src, dst, from, src.corners.size(), {});
}

PGStatus pg_mesh_extrude_region(
    PGMeshRef mesh,
    const uint64_t* faceIDs,
    size_t faceCount,
    double distance,
    PGVec3d customDirection,
    bool useCustomDirection,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    if (!isFinite(distance) || std::abs(distance) < 1e-12 || !faceIDs || faceCount == 0) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, distance, 1e-12, "Select at least one face, and use a distance other than 0.");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    if (useCustomDirection && (!isFinite(customDirection) || length(customDirection) < 1e-12)) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "The direction to extrude in needs a length above 0.");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        std::unordered_set<uint32_t> selFaces;
        for (size_t i = 0; i < faceCount; ++i) {
            auto it = mesh->faceIndex.find(faceIDs[i]);
            if (it != mesh->faceIndex.end()) selFaces.insert(it->second);
        }
        if (selFaces.empty()) {
            DiagBuilder db;
            db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "The selected faces are not there any more. Select them again.");
            db.flush(outDiagnostics);
            return PG_ERR_INVALID_ARGUMENT;
        }

        // Collect perimeter corners (directed edges on boundary of selFaces)
        struct PerimEdge {
            uint32_t faceIdx;
            uint32_t cornerIdx;
            uint64_t v0;
            uint64_t v1;
            uint64_t edgeID;
        };
        std::vector<PerimEdge> perimeter;
        std::unordered_set<uint64_t> perimVerts;
        std::unordered_set<uint64_t> selVerts;

        PGVec3d avgNormal{0, 0, 0};
        for (uint32_t fi : selFaces) {
            const auto& f = mesh->faces[fi];
            PGVec3d fn = pg_mesh_face_normal(mesh, f.id);
            double fa = pg_mesh_face_area(mesh, f.id);
            avgNormal = add(avgNormal, mul(fn, std::max(fa, 1e-12)));

            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                uint32_t ci = f.cornerStart + k;
                uint32_t ni = f.cornerStart + ((k + 1) % f.cornerCount);
                uint64_t v0 = mesh->corners[ci].vertexID;
                uint64_t v1 = mesh->corners[ni].vertexID;
                selVerts.insert(v0);

                uint32_t twin = mesh->cornerTwin[ci];
                bool isPerim = (twin == kInvalidIdx) || !selFaces.count(mesh->cornerFace[twin]);
                if (isPerim) {
                    perimeter.push_back({fi, ci, v0, v1, mesh->corners[ci].edgeID});
                    perimVerts.insert(v0);
                    perimVerts.insert(v1);
                }
            }
        }

        if (perimeter.empty()) {
            DiagBuilder db;
            db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, faceIDs[0], "The whole closed shape is selected, so there is no border to pull out. Select some of its faces, or scale it instead.");
            db.flush(outDiagnostics);
            return PG_ERR_UNSUPPORTED_OPERATION;
        }

        PGVec3d dir = useCustomDirection ? normalize(customDirection) : normalize(avgNormal);
        if (lengthSq(dir) < 0.5) {
            DiagBuilder db;
            db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, faceIDs[0], "The selected faces point in opposite directions, so there is no way out for all of them. Extrude each face on its own.");
            db.flush(outDiagnostics);
            return PG_ERR_DEGENERATE_GEOMETRY;
        }
        PGVec3d delta = mul(dir, distance);

        // Build new vertices:
        // - Interior selected vertices (in selVerts but NOT in perimVerts): moved ONCE in place
        // - Perimeter vertices: original stays on base/unselected faces; create ONE new cap vertex at pos + delta
        RemapBuilder remap;
        remap.discardedSplitNormals = meshHasSplitNormals(*mesh);
        uint64_t nextID = mesh->nextID;

        std::vector<PGVertexRecord> newVerts = mesh->vertices;
        std::unordered_map<uint64_t, uint64_t> capVertMap; // origVertID -> capVertID

        for (uint64_t vid : selVerts) {
            uint32_t vi = mesh->vertIndex.at(vid);
            if (!perimVerts.count(vid)) {
                // Pure interior vertex of selection: move once
                newVerts[vi].position = add(newVerts[vi].position, delta);
                capVertMap[vid] = vid;
            } else {
                // Perimeter vertex: create new cap vertex
                uint64_t newVID = nextID++;
                PGVertexRecord nv = mesh->vertices[vi];
                nv.id = newVID;
                nv.position = add(nv.position, delta);
                newVerts.push_back(nv);
                capVertMap[vid] = newVID;
                remap.createdVertices.push_back(newVID);
                remap.vertexRemaps.push_back({vid, newVID});
            }
        }

        auto preservedEdges = collectPreservedEdges(*mesh);
        std::vector<FaceSpec> newFaces;
        newFaces.reserve(mesh->faces.size() + perimeter.size());

        // Copy unselected faces unchanged; update selected cap faces to use capVertMap
        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
            FaceSpec fs = faceToSpec(*mesh, fi, false);
            if (selFaces.count(fi)) {
                for (auto& vid : fs.vertexIDs) {
                    vid = capVertMap.at(vid);
                }
                // Clear split normals on modified cap
                for (auto& cf : fs.cornerFlags) cf &= ~static_cast<uint32_t>(PG_CORNER_HAS_SPLIT_NORMAL);
                remap.selectedResult.push_back(fs.id);
            }
            newFaces.push_back(std::move(fs));
        }

        // Build side walls ONLY along perimeter edges (NO interior walls between adjacent selected faces!)
        double runningU = 0.0;
        float vSpan = static_cast<float>(std::abs(distance));
        for (const auto& pe : perimeter) {
            uint64_t c0 = capVertMap.at(pe.v0);
            uint64_t c1 = capVertMap.at(pe.v1);
            const auto& p0 = mesh->vertices[mesh->vertIndex.at(pe.v0)].position;
            const auto& p1 = mesh->vertices[mesh->vertIndex.at(pe.v1)].position;
            double edgeLen = dist(p0, p1);
            float u0 = static_cast<float>(runningU);
            float u1 = static_cast<float>(runningU + edgeLen);
            runningU += edgeLen;

            FaceSpec wall;
            wall.id = nextID++;
            wall.materialSlot = mesh->faces[pe.faceIdx].materialSlot;
            wall.flags = mesh->faces[pe.faceIdx].flags;
            // Winding (v0, v1, c1, c0) opposes both unselected face (v1 -> v0) and cap face (c0 -> c1)
            wall.vertexIDs = {pe.v0, pe.v1, c1, c0};
            wall.uvs = {{u0, 0.0f}, {u1, 0.0f}, {u1, vSpan}, {u0, vSpan}};
            wall.cornerFlags = {PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE};
            remap.createdFaces.push_back(wall.id);
            newFaces.push_back(std::move(wall));
        }

        std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(
            mesh->uuid, nextID, newVerts, newFaces, &preservedEdges, false));
        finishRegionEdit(*mesh, *candidate, perimeter);
        PGStatus st = validateAndPublish(candidate.release(), outMesh, outDiagnostics);
        if (st == PG_OK) remap.flush(outRemap);
        return st;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// pg_mesh_inset_faces
// ============================================================================

/// The largest size below `high` that `fits`, with three digits and rounded down, so that the number shown also works. 0 if none does.
template <typename Fits> static double largestThatFits(double high, Fits fits) {
    auto shorten = [](double value) {
        const double unit = std::pow(10.0, std::floor(std::log10(value)) - 2);
        return std::floor(value / unit * (1 + 1e-12)) * unit;
    };
    high *= 1 - 1e-6;
    if (!(high > 1e-9) || !isFinite(high)) return 0;
    if (fits(shorten(high))) return shorten(high);
    double best = 0;
    for (int i = 0; i < 24; ++i) {
        const double middle = shorten((best + high) / 2);
        if (middle <= best || middle <= 1e-9) break;
        if (fits(middle)) best = middle; else high = middle;
    }
    return best;
}

/// A border on its way inward. All sides move at the same speed. A side that gets used up vanishes: its two ends meet and go on
/// as one corner between the sides that are left.
class ShrinkingBorder {
public:
    enum class End { none, closed, cutInTwo };

    /// `sides` are the inward directions of the sides, from corner i to corner i + 1.
    ShrinkingBorder(const std::vector<PGVec3d>& corners, const std::vector<PGVec3d>& sides, const PGVec3d& normal, double tolerance)
        : sides(sides), normal(normal), tolerance(tolerance), nodes(corners.size()), joined(corners.size()) {
        const size_t n = corners.size();
        for (size_t i = 0; i < n; ++i) {
            joined[i] = i;
            nodes[i] = {corners[i], {}, (i + n - 1) % n, i, (i + n - 1) % n, (i + 1) % n};
        }
        left = n;
        for (size_t i = 0; i < n; ++i) if (!steer(i)) { end = End::closed; return; }
    }

    /// Moves on to `size`, unless the face closes or would be cut in two before that.
    void advance(double size) {
        while (end == End::none) {
            double next = INFINITY;
            size_t shortest = first;
            each([&](size_t a) {
                const double rate = dot(sub(nodes[a].speed, nodes[nodes[a].next].speed), along(a));
                if (rate <= 1e-12) return;
                const double time = now + std::max(span(a), 0.0) / rate;
                if (time < next) { next = time; shortest = a; }
            });
            const double cut = firstCut(std::min(next, size));
            if (cut < next && cut <= size) { move(cut); end = End::cutInTwo; return; }
            if (!(next <= size)) {
                if (!isFinite(size)) { end = End::closed; return; }
                move(size);
                joinShortSides();
                return;
            }
            move(next);
            if (!join(shortest)) return;
            joinShortSides();
        }
    }

    End how() const { return end; }
    double reached() const { return now; }
    /// The corner that corner i has become part of.
    size_t root(size_t i) const { while (joined[i] != i) i = joined[i]; return i; }
    const PGVec3d& place(size_t i) const { return nodes[root(i)].place; }
    /// Whether any side vanished.
    bool hasJoined() const { return left < nodes.size(); }
    /// The corners that are left, in order, each with the side that starts there.
    std::vector<std::pair<size_t, size_t>> corners() const {
        std::vector<std::pair<size_t, size_t>> list;
        each([&](size_t a) { list.emplace_back(a, nodes[a].after); });
        return list;
    }

private:
    struct Node {
        PGVec3d place, speed;
        size_t before, after; // sides
        size_t prev, next;    // nodes
    };
    const std::vector<PGVec3d>& sides;
    PGVec3d normal;
    double tolerance, now = 0;
    std::vector<Node> nodes;
    std::vector<size_t> joined;
    size_t first = 0, left = 0;
    End end = End::none;

    template <typename Body> void each(Body body) const {
        size_t a = first;
        for (size_t k = 0; k < left; ++k, a = nodes[a].next) body(a);
    }
    PGVec3d direction(size_t side) const { return cross(sides[side], normal); }
    PGVec3d along(size_t a) const { return direction(nodes[a].after); }
    double span(size_t a) const { return dot(sub(nodes[nodes[a].next].place, nodes[a].place), along(a)); }

    /// Where a corner goes, from the two sides that meet there. False when they face each other.
    bool steer(size_t a) {
        const PGVec3d& n1 = sides[nodes[a].before];
        PGVec3d way = add(n1, sides[nodes[a].after]);
        const double size = length(way);
        if (size < 1e-6) return false;
        way = mul(way, 1.0 / size);
        const double half = dot(way, n1);
        if (half < 1e-4) return false;
        nodes[a].speed = mul(way, 1.0 / half);
        return true;
    }

    void move(double time) {
        const double step = time - now;
        each([&](size_t a) { nodes[a].place = add(nodes[a].place, mul(nodes[a].speed, step)); });
        now = time;
    }

    /// The side after a node is used up, so the next node becomes part of this one.
    bool join(size_t a) {
        const size_t b = nodes[a].next;
        if (left <= 3) { end = End::closed; return false; }
        nodes[a].place = mul(add(nodes[a].place, nodes[b].place), 0.5);
        nodes[a].after = nodes[b].after;
        nodes[a].next = nodes[b].next;
        nodes[nodes[a].next].prev = a;
        joined[b] = a;
        first = a;
        --left;
        if (!steer(a)) { end = End::closed; return false; }
        return true;
    }

    void joinShortSides() {
        size_t a = first;
        for (size_t kept = 0; kept < left;) {
            if (span(a) <= tolerance) {
                if (!join(a)) return;
                kept = 0;
            } else {
                a = nodes[a].next;
                ++kept;
            }
        }
    }

    /// When a corner that points inward first meets a side it does not belong to, at most at `limit`.
    double firstCut(double limit) const {
        double found = INFINITY;
        each([&](size_t v) {
            const Node& corner = nodes[v];
            if (dot(cross(direction(corner.before), direction(corner.after)), normal) >= -1e-9) return;
            each([&](size_t a) {
                const size_t b = nodes[a].next;
                if (a == v || b == v) return;
                const PGVec3d& inward = sides[nodes[a].after];
                const double gap = dot(sub(corner.place, nodes[a].place), inward), rate = 1 - dot(corner.speed, inward);
                if (rate <= 1e-12 || gap < -tolerance) return;
                const double wait = std::max(gap, 0.0) / rate, time = now + wait;
                if (time > limit || time >= found) return;
                const PGVec3d way = direction(nodes[a].after), at = add(corner.place, mul(corner.speed, wait));
                if (dot(sub(at, add(nodes[a].place, mul(nodes[a].speed, wait))), way) < -tolerance ||
                    dot(sub(add(nodes[b].place, mul(nodes[b].speed, wait)), at), way) < -tolerance) return;
                found = time;
            });
        });
        return found;
    }
};

/// One region for all faces, or a region for every face on its own. With `widest`, it makes no mesh and only finds the
/// largest thickness that fits all regions. Depth has no say in that.
static PGStatus insetRegions(
    PGMeshRef mesh,
    const uint64_t* faceIDs,
    size_t faceCount,
    double thickness,
    double depth,
    bool eachFace,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics,
    double* widest = nullptr
) {
    if (!checkEditable(mesh, outDiagnostics) || (!outMesh && !widest)) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    if (!isFinite(thickness) || !isFinite(depth) || thickness <= 1e-9 || !faceIDs || faceCount == 0) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, thickness, 1e-9, "Select at least one face, and use a thickness above 0.");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        DiagBuilder db;
        std::unordered_set<uint32_t> selFaces;
        for (size_t i = 0; i < faceCount; ++i) {
            auto it = mesh->faceIndex.find(faceIDs[i]);
            if (it != mesh->faceIndex.end()) selFaces.insert(it->second);
        }
        if (selFaces.empty()) {
            db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "The selected faces are not there any more. Select them again.");
            db.flush(outDiagnostics);
            return PG_ERR_INVALID_ARGUMENT;
        }

        struct BoundEdge {
            uint32_t faceIdx;
            uint32_t cornerIdx;
            uint64_t v0;
            uint64_t v1;
        };
        struct Region {
            std::unordered_set<uint64_t> verts;
            std::vector<BoundEdge> loop;
            std::vector<PGVec3d> origPts, insetPts;
            std::vector<size_t> joined; // the corner of the inner border that each corner became, by its first one
            PGVec3d normal;
        };
        std::vector<std::unordered_set<uint32_t>> selections;
        if (eachFace) {
            // Mesh order makes new IDs independent of the order of the selection.
            std::vector<uint32_t> order(selFaces.begin(), selFaces.end());
            std::sort(order.begin(), order.end());
            size_t sides = 0;
            for (uint32_t fi : order) sides += mesh->faces[fi].cornerCount;
            if (mesh->corners.size() + 4 * sides - 2 * (mesh->faces.size() + sides) > 5'000'000) {
                db.add(PG_ERR_LIMIT_EXCEEDED, PG_DOMAIN_FACE, faceIDs[0], "Select fewer faces, so that the result fits five million triangles.");
                db.flush(outDiagnostics);
                return PG_ERR_LIMIT_EXCEEDED;
            }
            selections.reserve(order.size());
            for (uint32_t fi : order) selections.push_back({fi});
        } else {
            selections.push_back(std::move(selFaces));
        }
        constexpr size_t kNoRegion = SIZE_MAX;
        std::vector<size_t> regionOf(mesh->faces.size(), kNoRegion);
        std::vector<Region> regions;
        regions.reserve(selections.size());

        for (const auto& selFaces : selections) {
        const uint64_t firstFace = eachFace ? mesh->faces[*selFaces.begin()].id : faceIDs[0];
        for (uint32_t fi : selFaces) regionOf[fi] = regions.size();
        // Compute plane normal and verify planarity across selected faces
        PGVec3d planeNormal{0, 0, 0};
        PGVec3d centroid{0, 0, 0};
        size_t ptCount = 0;
        for (uint32_t fi : selFaces) {
            const auto& f = mesh->faces[fi];
            PGVec3d fn = pg_mesh_face_normal(mesh, f.id);
            double fa = pg_mesh_face_area(mesh, f.id);
            planeNormal = add(planeNormal, mul(fn, std::max(fa, 1e-12)));
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                centroid = add(centroid, mesh->vertices[mesh->vertIndex.at(mesh->corners[f.cornerStart + k].vertexID)].position);
                ptCount++;
            }
        }
        planeNormal = normalize(planeNormal);
        if (lengthSq(planeNormal) < 0.5 || ptCount == 0) {
            db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, firstFace, "These faces point in opposite directions, so they have no common plane to inset in. Inset each face on its own, or choose faces that lie in one plane.");
            db.flush(outDiagnostics);
            return PG_ERR_DEGENERATE_GEOMETRY;
        }
        centroid = mul(centroid, 1.0 / static_cast<double>(ptCount));

        // A face on its own may be slightly bent. Its border follows its own corners.
        double planarityTol = eachFace ? INFINITY : std::max(1e-5, mesh->tolerance * 1e4);
        for (uint32_t fi : selFaces) {
            const auto& f = mesh->faces[fi];
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                const auto& pos = mesh->vertices[mesh->vertIndex.at(mesh->corners[f.cornerStart + k].vertexID)].position;
                if (std::abs(dot(sub(pos, centroid), planeNormal)) > planarityTol) {
                    db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, f.id, "These faces do not lie in one plane. Inset each face on its own, or choose faces that do.");
                    db.flush(outDiagnostics);
                    return PG_ERR_UNSUPPORTED_OPERATION;
                }
            }
        }

        // Collect boundary edges of selFaces
        std::vector<BoundEdge> bEdges;
        std::unordered_map<uint64_t, BoundEdge> nextByV0;
        std::unordered_map<uint64_t, BoundEdge> prevByV1;
        std::unordered_set<uint64_t> selVerts;

        for (uint32_t fi : selFaces) {
            const auto& f = mesh->faces[fi];
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                uint32_t ci = f.cornerStart + k;
                uint32_t ni = f.cornerStart + ((k + 1) % f.cornerCount);
                uint64_t v0 = mesh->corners[ci].vertexID;
                uint64_t v1 = mesh->corners[ni].vertexID;
                selVerts.insert(v0);
                uint32_t twin = mesh->cornerTwin[ci];
                if (twin == kInvalidIdx || !selFaces.count(mesh->cornerFace[twin])) {
                    BoundEdge be{fi, ci, v0, v1};
                    bEdges.push_back(be);
                    if (nextByV0.count(v0) || prevByV1.count(v1)) {
                        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_VERTEX, v0, "The selected faces touch only at a corner there. Inset each face on its own, or select faces that share edges.");
                        db.flush(outDiagnostics);
                        return PG_ERR_UNSUPPORTED_OPERATION;
                    }
                    nextByV0[v0] = be;
                    prevByV1[v1] = be;
                }
            }
        }

        if (bEdges.empty()) {
            db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, firstFace, "The whole closed shape is selected, so it has no border to inset. Inset each face on its own, or select some of its faces.");
            db.flush(outDiagnostics);
            return PG_ERR_UNSUPPORTED_OPERATION;
        }

        // Trace boundary loop; reject if more than 1 loop (hole or disconnected non-simple region)
        std::vector<BoundEdge> loop;
        uint64_t startV = bEdges[0].v0;
        uint64_t curV = startV;
        do {
            auto it = nextByV0.find(curV);
            if (it == nextByV0.end()) {
                db.add(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_VERTEX, curV, "The border of the selected faces has a gap. Select them again, or inset each face on its own.");
                db.flush(outDiagnostics);
                return PG_ERR_TOPOLOGY_INVARIANT;
            }
            loop.push_back(it->second);
            curV = it->second.v1;
        } while (curV != startV && loop.size() <= bEdges.size());

        if (curV != startV || loop.size() != bEdges.size()) {
            db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, firstFace, "The selected faces lie apart or surround a hole. Inset each face on its own, or select one patch of faces without a hole.");
            db.flush(outDiagnostics);
            return PG_ERR_UNSUPPORTED_OPERATION;
        }

        // Compute inward offset positions for each boundary vertex
        size_t n = loop.size();
        std::vector<PGVec3d> origPts(n);
        std::vector<PGVec3d> insetPts(n);
        std::vector<PGVec3d> sides(n); // the way inward from every side
        for (size_t i = 0; i < n; ++i) {
            origPts[i] = mesh->vertices[mesh->vertIndex.at(loop[i].v0)].position;
        }

        for (size_t i = 0; i < n; ++i) {
            const PGVec3d& pPrev = origPts[(i + n - 1) % n];
            const PGVec3d& pCurr = origPts[i];
            const PGVec3d& pNext = origPts[(i + 1) % n];

            PGVec3d e1 = normalize(sub(pCurr, pPrev));
            PGVec3d e2 = normalize(sub(pNext, pCurr));
            // Left of CCW edge = cross(N, edgeDir) points inward
            PGVec3d n1 = normalize(cross(planeNormal, e1));
            PGVec3d n2 = normalize(cross(planeNormal, e2));
            sides[i] = n2;

            PGVec3d bis = add(n1, n2);
            double bisLen = length(bis);
            if (bisLen < 1e-6) {
                db.add(PG_ERR_COLLISION, PG_DOMAIN_VERTEX, loop[i].v0, thickness, 0.0, "A corner there folds back on itself, so no inset fits. Leave that face out of the selection.");
                db.flush(outDiagnostics);
                return PG_ERR_COLLISION;
            }
            bis = mul(bis, 1.0 / bisLen);
            double cosHalf = dot(bis, n1);
            if (cosHalf < 1e-4) {
                db.add(PG_ERR_COLLISION, PG_DOMAIN_VERTEX, loop[i].v0, thickness, 0.0, "A corner there is too sharp for an inset. Leave that face out of the selection.");
                db.flush(outDiagnostics);
                return PG_ERR_COLLISION;
            }
        }

        std::unordered_map<uint64_t, size_t> borderIndex;
        if (selFaces.size() > 1) for (size_t i = 0; i < n; ++i) borderIndex[loop[i].v0] = i;
        const double smallest = mesh->tolerance * mesh->tolerance;
        // The inner faces after the border moved over the plane. One that lost all but two corners is gone. The others still have to face the same way.
        auto facesStand = [&](const ShrinkingBorder& border) {
            std::vector<size_t> spots;
            std::vector<PGVec3d> points;
            for (uint32_t fi : selFaces) {
                const auto& f = mesh->faces[fi];
                spots.clear();
                points.clear();
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    const uint64_t vid = mesh->corners[f.cornerStart + k].vertexID;
                    const uint32_t vi = mesh->vertIndex.at(vid);
                    const auto it = borderIndex.find(vid);
                    const size_t spot = it == borderIndex.end() ? n + vi : border.root(it->second);
                    if (!spots.empty() && spots.back() == spot) continue;
                    spots.push_back(spot);
                    points.push_back(it == borderIndex.end() ? mesh->vertices[vi].position : border.place(it->second));
                }
                while (spots.size() > 1 && spots.back() == spots.front()) { spots.pop_back(); points.pop_back(); }
                if (spots.size() < 3) continue;
                std::sort(spots.begin(), spots.end());
                if (std::adjacent_find(spots.begin(), spots.end()) != spots.end()) return false;
                if (dot(computeNewellNormal(points), planeNormal) < 0.5 || computePolygonArea(points, planeNormal) <= smallest ||
                    isPolygonSelfCrossing2D(points, planeNormal, mesh->tolerance)) return false;
            }
            return true;
        };
        // Every side that is left keeps its direction, and neither the inner face nor the ring around it folds over.
        auto stands = [&](const ShrinkingBorder& border) {
            if (border.how() != ShrinkingBorder::End::none) return false;
            const auto corners = border.corners();
            std::vector<PGVec3d> points;
            points.reserve(corners.size());
            for (const auto& [corner, side] : corners) points.push_back(border.place(corner));
            for (size_t i = 0; i < corners.size(); ++i) {
                const size_t side = corners[i].second;
                const PGVec3d origDir = sub(origPts[(side + 1) % n], origPts[side]), newDir = sub(points[(i + 1) % points.size()], points[i]);
                if (length(newDir) <= mesh->tolerance || dot(origDir, newDir) <= mesh->tolerance * length(origDir)) return false;
            }
            if (dot(computeNewellNormal(points), planeNormal) < 0.5 || computePolygonArea(points, planeNormal) <= smallest ||
                isPolygonSelfCrossing2D(points, planeNormal, mesh->tolerance)) return false;
            if (!border.hasJoined()) return true;
            for (size_t i = 0; i < n; ++i) {
                const size_t j = (i + 1) % n;
                if (border.root(i) != border.root(j)) continue;
                if (0.5 * dot(cross(sub(origPts[j], origPts[i]), sub(border.place(i), origPts[i])), planeNormal) <= smallest) return false;
            }
            return selFaces.size() == 1 || facesStand(border);
        };
        auto shrink = [&](double size) {
            ShrinkingBorder border(origPts, sides, planeNormal, mesh->tolerance);
            border.advance(size);
            return border;
        };
        if (widest) {
            *widest = std::min(*widest, largestThatFits(shrink(INFINITY).reached(), [&](double size) { return stands(shrink(size)); }));
            continue;
        }
        const ShrinkingBorder border = shrink(thickness);
        if (!stands(border)) {
            double best = INFINITY;
            const bool known = insetRegions(mesh, faceIDs, faceCount, 1, 0, eachFace, nullptr, nullptr, nullptr, &best) == PG_OK && best > 0;
            char message[256] = "This face is too thin for an inset. Leave it out of the selection.";
            const bool alone = faceCount == 1;
            const char* reason = border.how() == ShrinkingBorder::End::cutInTwo ? " at a narrow place, and would cut it in two"
                : border.how() == ShrinkingBorder::End::closed ? ", whose sides would meet in the middle" : "";
            if (known) std::snprintf(message, sizeof(message), "The inset is wider than %s%s. The widest that fits is %.4g m.",
                                     alone ? "the face" : eachFace ? "one of the selected faces" : "the selected faces",
                                     reason, best);
            db.add(PG_ERR_COLLISION, PG_DOMAIN_FACE, firstFace, thickness, known ? best : 0, message);
            db.flush(outDiagnostics);
            return PG_ERR_COLLISION;
        }
        std::vector<size_t> joined(n);
        for (size_t i = 0; i < n; ++i) {
            joined[i] = border.root(i);
            insetPts[i] = add(border.place(i), mul(planeNormal, depth));
        }
        regions.push_back({std::move(selVerts), std::move(loop), std::move(origPts), std::move(insetPts), std::move(joined), planeNormal});
        }
        if (widest) return PG_OK;

        // Build new vertices & faces
        RemapBuilder remap;
        remap.discardedSplitNormals = meshHasSplitNormals(*mesh);
        uint64_t nextID = mesh->nextID;

        std::vector<PGVertexRecord> newVerts = mesh->vertices;
        std::vector<std::unordered_map<uint64_t, uint64_t>> insetVertMaps(regions.size());
        std::vector<BoundEdge> allLoops;
        for (size_t r = 0; r < regions.size(); ++r) {
        const auto& [selVerts, loop, origPts, insetPts, joined, planeNormal] = regions[r];
        auto& insetVertMap = insetVertMaps[r];
        std::unordered_set<uint64_t> bVertSet;
        allLoops.insert(allLoops.end(), loop.begin(), loop.end());

        std::vector<uint64_t> made(loop.size(), 0); // by the first corner of each that joined
        for (size_t i = 0; i < loop.size(); ++i) {
            uint64_t origVID = loop[i].v0;
            bVertSet.insert(origVID);
            uint64_t& newVID = made[joined[i]];
            if (!newVID) {
                newVID = nextID++;
                PGVertexRecord nv = mesh->vertices[mesh->vertIndex.at(origVID)];
                nv.id = newVID;
                nv.position = insetPts[i];
                newVerts.push_back(nv);
                remap.createdVertices.push_back(newVID);
            }
            insetVertMap[origVID] = newVID;
            remap.vertexRemaps.push_back({origVID, newVID});
        }
        // Shift purely interior vertices by depth
        for (uint64_t vid : selVerts) {
            if (!bVertSet.count(vid)) {
                uint32_t vi = mesh->vertIndex.at(vid);
                newVerts[vi].position = add(newVerts[vi].position, mul(planeNormal, depth));
                insetVertMap[vid] = vid;
            }
        }
        }

        auto preservedEdges = collectPreservedEdges(*mesh);
        std::vector<FaceSpec> newFaces;
        newFaces.reserve(mesh->faces.size() + allLoops.size());

        std::vector<uint32_t> cornerFrom; // the source corner of every new one
        cornerFrom.reserve(mesh->corners.size() + 4 * allLoops.size());
        JoinedCorners joinedCorners;

        // Retain cap corner IDs, UVs, pins and authored layers.
        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
            FaceSpec fs = faceToSpec(*mesh, fi, false);
            if (regionOf[fi] != kNoRegion) {
                const auto& insetVertMap = insetVertMaps[regionOf[fi]];
                for (auto& vid : fs.vertexIDs) vid = insetVertMap.at(vid);
                for (auto& cf : fs.cornerFlags) cf &= ~static_cast<uint32_t>(PG_CORNER_HAS_SPLIT_NORMAL);
                const uint32_t start = mesh->faces[fi].cornerStart, count = mesh->faces[fi].cornerCount;
                // Corners that met become one. The last of them stays, because the side that is left starts there.
                uint32_t sidesLeft = 0;
                for (uint32_t k = 0; k < count; ++k) sidesLeft += fs.vertexIDs[k] != fs.vertexIDs[(k + 1) % count];
                if (sidesLeft < 3) {
                    remap.deletedFaces.push_back(fs.id);
                    continue;
                }
                if (sidesLeft < count) {
                    FaceSpec less;
                    less.id = fs.id;
                    less.materialSlot = fs.materialSlot;
                    less.flags = fs.flags;
                    for (uint32_t k = 0; k < count; ++k) {
                        if (fs.vertexIDs[k] == fs.vertexIDs[(k + 1) % count]) continue;
                        std::vector<uint32_t> others;
                        PGVec2f uv = fs.uvs[k];
                        for (uint32_t back = (k + count - 1) % count; fs.vertexIDs[back] == fs.vertexIDs[k]; back = (back + count - 1) % count) {
                            others.push_back(start + back);
                            uv = {uv.x + fs.uvs[back].x, uv.y + fs.uvs[back].y};
                        }
                        const float share = 1.0f / static_cast<float>(others.size() + 1);
                        less.vertexIDs.push_back(fs.vertexIDs[k]);
                        less.uvs.push_back({uv.x * share, uv.y * share});
                        less.splitNormals.push_back(fs.splitNormals[k]);
                        less.cornerFlags.push_back(fs.cornerFlags[k]);
                        less.cornerIDs.push_back(fs.cornerIDs[k]);
                        if (!others.empty()) joinedCorners[static_cast<uint32_t>(cornerFrom.size())] = std::move(others);
                        cornerFrom.push_back(start + k);
                    }
                    fs = std::move(less);
                } else {
                    for (uint32_t k = 0; k < count; ++k) cornerFrom.push_back(start + k);
                }
                remap.selectedResult.push_back(fs.id);
            } else {
                for (uint32_t k = 0; k < mesh->faces[fi].cornerCount; ++k) cornerFrom.push_back(mesh->faces[fi].cornerStart + k);
            }
            newFaces.push_back(std::move(fs));
        }
        const size_t keptCorners = cornerFrom.size();

        // A duplicated pair of edge UVs would collapse every rim quad.
        // Unroll a strip using the boundary length and the sloped rim width.
        const auto vSpan = static_cast<float>(std::hypot(thickness, depth));
        for (size_t r = 0; r < regions.size(); ++r) {
        const auto& loop = regions[r].loop;
        const auto& origPts = regions[r].origPts;
        const auto& insetPts = regions[r].insetPts;
        const auto& insetVertMap = insetVertMaps[r];
        const size_t n = loop.size();
        double runningU = 0.0;
        for (size_t i = 0; i < n; ++i) {
            const auto& be = loop[i];
            uint64_t i0 = insetVertMap.at(be.v0);
            uint64_t i1 = insetVertMap.at(be.v1);
            const auto& origF = mesh->faces[be.faceIdx];
            const float u0 = static_cast<float>(runningU);
            runningU += dist(origPts[i], origPts[(i + 1) % n]);
            const float u1 = static_cast<float>(runningU);

            FaceSpec rim;
            rim.id = nextID++;
            rim.materialSlot = origF.materialSlot;
            rim.flags = origF.flags;
            const uint32_t next = mesh->cornerNext[be.cornerIdx];
            if (i0 == i1) {
                // The side vanished on the way, so the ring has a triangle there, unrolled in its true shape.
                const PGVec3d side = sub(origPts[(i + 1) % n], origPts[i]), way = sub(insetPts[i], origPts[i]);
                const double size = length(side), at = dot(way, side) / size, height = std::sqrt(std::max(lengthSq(way) - at * at, 0.0));
                rim.vertexIDs = {be.v0, be.v1, i1};
                rim.uvs = {{u0, 0.0f}, {u1, 0.0f}, {static_cast<float>(u0 + at), static_cast<float>(height)}};
                rim.cornerFlags.assign(3, PG_CORNER_NONE);
                cornerFrom.insert(cornerFrom.end(), {be.cornerIdx, next, be.cornerIdx});
            } else {
                rim.vertexIDs = {be.v0, be.v1, i1, i0};
                rim.uvs = {{u0, 0.0f}, {u1, 0.0f}, {u1, vSpan}, {u0, vSpan}};
                rim.cornerFlags.assign(4, PG_CORNER_NONE);
                cornerFrom.insert(cornerFrom.end(), {be.cornerIdx, next, next, be.cornerIdx});
            }
            remap.createdFaces.push_back(rim.id);
            newFaces.push_back(std::move(rim));
        }
        }

        std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(
            mesh->uuid, nextID, newVerts, newFaces, &preservedEdges, false));
        finishRegionEdit(*mesh, *candidate, cornerFrom, keptCorners, joinedCorners);
        PGStatus st = validateAndPublish(candidate.release(), outMesh, outDiagnostics);
        if (st == PG_OK) remap.flush(outRemap);
        return st;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

double pg_mesh_widest_inset(PGMeshRef mesh, const uint64_t* faceIDs, size_t faceCount, bool eachFace) {
    double widest = INFINITY;
    return insetRegions(mesh, faceIDs, faceCount, 1, 0, eachFace, nullptr, nullptr, nullptr, &widest) == PG_OK && isFinite(widest) ? widest : 0;
}

PGStatus pg_mesh_inset_faces(
    PGMeshRef mesh, const uint64_t* faceIDs, size_t faceCount, double thickness, double depth,
    PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics
) {
    return insetRegions(mesh, faceIDs, faceCount, thickness, depth, false, outMesh, outRemap, outDiagnostics);
}

PGStatus pg_mesh_inset_individual(
    PGMeshRef mesh, const uint64_t* faceIDs, size_t faceCount, double thickness, double depth,
    PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics
) {
    return insetRegions(mesh, faceIDs, faceCount, thickness, depth, true, outMesh, outRemap, outDiagnostics);
}

// ============================================================================
// pg_mesh_loop_cut
// ============================================================================

PGStatus pg_mesh_loop_cut(
    PGMeshRef mesh,
    uint64_t startEdgeID,
    uint32_t cutCount,
    double slide,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    if (cutCount < 1 || cutCount > 32 || !isFinite(slide) || slide < -1.0 || slide > 1.0) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_EDGE, startEdgeID, static_cast<double>(cutCount), 32.0, "Use 1 to 32 cuts, and a slide from -1 to 1.");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    auto startIt = mesh->edgeIndex.find(startEdgeID);
    if (startIt == mesh->edgeIndex.end()) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_EDGE, startEdgeID, "The selected edge is not there any more. Select it again.");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        // Walk quad strip in both directions from startEdgeID.
        // Each step across a quad records (faceIdx, entryCornerIdx) where entryCornerIdx is the corner
        // whose outgoing edge is the crossed edge, and its opposite corner (+2) is the exit edge.
        struct StripQuad {
            uint32_t faceIdx;
            uint32_t entryCorner; // directed left->right along cut parameter t in [0,1]
        };

        uint32_t startEi = startIt->second;
        const auto& startCorners = mesh->edgeCorners[startEi];
        if (startCorners.empty()) {
            DiagBuilder db;
            db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_EDGE, startEdgeID, "This edge has no faces to cut. Select an edge of a face with four sides.");
            db.flush(outDiagnostics);
            return PG_ERR_UNSUPPORTED_OPERATION;
        }

        // Canonical orientation of startEdge: (leftV -> rightV) = (c0.v -> next(c0).v)
        uint32_t cStart0 = startCorners[0];
        std::vector<StripQuad> fwdQuads, bwdQuads;
        std::unordered_set<uint32_t> visitedFaces;

        // Forward walk starting at cStart0:
        // In face fi, cEntry goes (u0 -> v0). Opposite edge cOpp = cEntry+2 goes (v1 -> u1).
        // Twin of cOpp goes (u1 -> v1), maintaining exact left->right orientation!
        auto walkStrip = [&](uint32_t firstCorner, std::vector<StripQuad>& outStrip) {
            uint32_t ci = firstCorner;
            while (ci != kInvalidIdx) {
                uint32_t fi = mesh->cornerFace[ci];
                if (fi == kInvalidIdx || visitedFaces.count(fi)) break;
                const auto& f = mesh->faces[fi];
                if (f.cornerCount != 4) break;
                visitedFaces.insert(fi);
                outStrip.push_back({fi, ci});
                uint32_t localIdx = ci - f.cornerStart;
                uint32_t oppC = f.cornerStart + ((localIdx + 2) % 4);
                ci = mesh->cornerTwin[oppC];
            }
        };

        walkStrip(cStart0, fwdQuads);
        if (mesh->cornerTwin[cStart0] != kInvalidIdx) {
            // Backward walk starts at twin of cStart0, which runs right->left!
            // So in backward quads, the edge oriented left->right is oppC of twin!
            uint32_t ci = mesh->cornerTwin[cStart0];
            while (ci != kInvalidIdx) {
                uint32_t fi = mesh->cornerFace[ci];
                if (fi == kInvalidIdx || visitedFaces.count(fi)) break;
                const auto& f = mesh->faces[fi];
                if (f.cornerCount != 4) break;
                visitedFaces.insert(fi);
                uint32_t localIdx = ci - f.cornerStart;
                uint32_t oppC = f.cornerStart + ((localIdx + 2) % 4);
                // oppC runs left->right!
                bwdQuads.push_back({fi, oppC});
                ci = mesh->cornerTwin[oppC];
            }
        }

        std::vector<StripQuad> strip;
        for (auto it = bwdQuads.rbegin(); it != bwdQuads.rend(); ++it) strip.push_back(*it);
        for (const auto& sq : fwdQuads) strip.push_back(sq);

        if (strip.empty()) {
            DiagBuilder db;
            db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_EDGE, startEdgeID, "A loop cut runs through faces with four sides, and this edge has none beside it. Select another edge.");
            db.flush(outDiagnostics);
            return PG_ERR_UNSUPPORTED_OPERATION;
        }

        // Compute cut parameter values t in (0, 1)
        std::vector<double> tVals(cutCount);
        double step = 1.0 / static_cast<double>(cutCount + 1);
        double maxShift = step * 0.96;
        for (uint32_t i = 0; i < cutCount; ++i) {
            tVals[i] = std::clamp(step * static_cast<double>(i + 1) + slide * maxShift, 0.001, 0.999);
        }

        // For each crossed edge (oriented left -> right as pair<uint64_t, uint64_t>), create cutCount vertices
        RemapBuilder remap;
        remap.discardedSplitNormals = meshHasSplitNormals(*mesh);
        uint64_t nextID = mesh->nextID;

        std::vector<PGVertexRecord> newVerts = mesh->vertices;
        auto preservedEdges = collectPreservedEdges(*mesh);

        // Map EdgeKey -> (leftVertID, rightVertID, vector of cut vertex IDs from left to right)
        struct SplitEdgeInfo {
            uint64_t leftV;
            uint64_t rightV;
            uint64_t origEdgeID;
            uint32_t origFlags;
            std::vector<uint64_t> cutVerts; // size == cutCount
        };
        std::unordered_map<EdgeKey, SplitEdgeInfo, EdgeKeyHash> splitEdges;

        auto ensureSplitEdge = [&](uint64_t leftV, uint64_t rightV, uint64_t origEdgeID) -> const SplitEdgeInfo& {
            EdgeKey ek(leftV, rightV);
            auto it = splitEdges.find(ek);
            if (it != splitEdges.end()) return it->second;

            SplitEdgeInfo info{};
            info.leftV = leftV;
            info.rightV = rightV;
            info.origEdgeID = origEdgeID;
            info.origFlags = mesh->edges[mesh->edgeIndex.at(origEdgeID)].flags;

            const auto& vL = mesh->vertices[mesh->vertIndex.at(leftV)];
            const auto& vR = mesh->vertices[mesh->vertIndex.at(rightV)];
            info.cutVerts.reserve(cutCount);
            for (uint32_t i = 0; i < cutCount; ++i) {
                uint64_t nid = nextID++;
                PGVertexRecord nv{};
                nv.id = nid;
                nv.position = lerp(vL.position, vR.position, tVals[i]);
                nv.mask = static_cast<float>(vL.mask + (vR.mask - vL.mask) * tVals[i]);
                newVerts.push_back(nv);
                info.cutVerts.push_back(nid);
                remap.createdVertices.push_back(nid);
            }
            // Propagate sharp/seam flags to descendant sub-edges!
            uint64_t prev = leftV;
            for (uint32_t i = 0; i <= cutCount; ++i) {
                uint64_t cur = (i < cutCount) ? info.cutVerts[i] : rightV;
                uint64_t subEID = nextID++;
                preservedEdges[EdgeKey(prev, cur)] = {subEID, info.origFlags};
                remap.edgeRemaps.push_back({origEdgeID, subEID});
                remap.createdEdges.push_back(subEID);
                prev = cur;
            }
            remap.deletedEdges.push_back(origEdgeID);
            auto [insIt, _] = splitEdges.emplace(ek, std::move(info));
            return insIt->second;
        };

        auto getOrderedCutVerts = [&](const SplitEdgeInfo& info, uint64_t fromV, uint64_t toV) -> std::vector<uint64_t> {
            (void)toV;
            if (fromV == info.leftV) return info.cutVerts;
            std::vector<uint64_t> rev(info.cutVerts.rbegin(), info.cutVerts.rend());
            return rev;
        };

        // Pre-populate all crossed edges in strip
        std::unordered_map<uint32_t, uint32_t> stripFaceEntry;
        for (const auto& sq : strip) {
            stripFaceEntry[sq.faceIdx] = sq.entryCorner;
            const auto& f = mesh->faces[sq.faceIdx];
            uint32_t k0 = sq.entryCorner - f.cornerStart;
            uint32_t c0 = f.cornerStart + k0;
            uint32_t c1 = f.cornerStart + ((k0 + 1) % 4);
            uint32_t c2 = f.cornerStart + ((k0 + 2) % 4);
            uint32_t c3 = f.cornerStart + ((k0 + 3) % 4);
            // Entry edge: c0.v -> c1.v (left -> right)
            ensureSplitEdge(mesh->corners[c0].vertexID, mesh->corners[c1].vertexID, mesh->corners[c0].edgeID);
            // Exit edge: c3.v -> c2.v (left -> right)
            ensureSplitEdge(mesh->corners[c3].vertexID, mesh->corners[c2].vertexID, mesh->corners[c2].edgeID);
        }

        // Also check if any NON-strip face shares a split edge (e.g. a triangle or n-gon pole at strip end!)
        // If so, insert the split vertices into that face's boundary edge so the mesh stays strictly manifold (no T-junctions)!
        std::vector<FaceSpec> newFaces;
        newFaces.reserve(mesh->faces.size() + strip.size() * cutCount);

        // A split vertex can have different values on each incident face.
        // Record the source corners in output order, including terminal fans.
        struct Sample {
            uint32_t a, b;
            double t;

            uint32_t flags(uint32_t left, uint32_t right) const {
                return a == b ? left & kPGMapFlags : (left | right) & PG_CORNER_UNMAPPED_UV;
            }
            PGVec2f uv(PGVec2f left, PGVec2f right) const {
                return a == b ? left : lerpUV(left, right, t);
            }
        };
        std::vector<Sample> samples;
        if (mesh->layers) {
            const size_t minimum = mesh->corners.size() + strip.size() * cutCount * 4;
            if (!mesh->layers->withinBudget(minimum)) return PG_ERR_LIMIT_EXCEEDED;
            samples.reserve(minimum);
        }
        auto appendSample = [&](FaceSpec& face, const Sample& sample) {
            const auto& left = mesh->corners[sample.a];
            const auto& right = mesh->corners[sample.b];
            face.uvs.push_back(sample.uv(left.uv, right.uv));
            face.cornerFlags.push_back(sample.flags(left.flags, right.flags));
            if (mesh->layers) samples.push_back(sample);
        };

        std::unordered_set<EdgeKey, EdgeKeyHash> newCutEdgeKeys;

        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
            auto sit = stripFaceEntry.find(fi);
            if (sit == stripFaceEntry.end()) {
                // Non-strip face: check if any of its edges was split (at strip end next to non-quad)
                const auto& f = mesh->faces[fi];
                bool touchedSplit = false;
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    uint32_t c0 = f.cornerStart + k;
                    uint32_t c1 = f.cornerStart + ((k + 1) % f.cornerCount);
                    if (splitEdges.count(EdgeKey(mesh->corners[c0].vertexID, mesh->corners[c1].vertexID))) {
                        touchedSplit = true;
                        break;
                    }
                }
                if (!touchedSplit) {
                    newFaces.push_back(faceToSpec(*mesh, fi, false));
                    if (mesh->layers) {
                        for (uint32_t k = 0; k < f.cornerCount; ++k) {
                            const auto c = f.cornerStart + k;
                            samples.push_back({c, c, 0});
                        }
                    }
                } else {
                    // Fan/subdivide the end face cleanly to avoid T-junctions by inserting split vertices on its boundary edge
                    // (and triangulating if it would create collinear n-gon)
                    std::vector<Sample> ring;
                    std::vector<uint64_t> ids;
                    std::vector<PGVec3d> pts;
                    for (uint32_t k = 0; k < f.cornerCount; ++k) {
                        uint32_t c0 = f.cornerStart + k;
                        uint32_t c1 = f.cornerStart + ((k + 1) % f.cornerCount);
                        const auto& cr0 = mesh->corners[c0];
                        const auto& cr1 = mesh->corners[c1];
                        ring.push_back({c0, c0, 0});
                        ids.push_back(cr0.vertexID);
                        const auto& start = mesh->vertices[mesh->cornerVert[c0]].position;
                        pts.push_back(start);

                        EdgeKey ek(cr0.vertexID, cr1.vertexID);
                        auto eit = splitEdges.find(ek);
                        if (eit != splitEdges.end()) {
                            auto mids = getOrderedCutVerts(eit->second, cr0.vertexID, cr1.vertexID);
                            bool forward = (cr0.vertexID == eit->second.leftV);
                            for (uint32_t m = 0; m < mids.size(); ++m) {
                                double t = forward ? tVals[m] : (1.0 - tVals[cutCount - 1 - m]);
                                ring.push_back({c0, c1, t});
                                ids.push_back(mids[m]);
                                pts.push_back(lerp(start, mesh->vertices[mesh->cornerVert[c1]].position, t));
                            }
                        }
                    }
                    PGVec3d fn = computeNewellNormal(pts);
                    std::vector<std::array<uint32_t, 3>> tris;
                    if (!triangulateFaceLocal(pts, fn, tris) || tris.size() + 2 != pts.size()) {
                        DiagBuilder db;
                        db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, f.id, "The loop cut ends in a face that is too thin to divide. Select another edge.");
                        db.flush(outDiagnostics);
                        return PG_ERR_DEGENERATE_GEOMETRY;
                    }
                    remap.deletedFaces.push_back(f.id);
                    for (const auto& lt : tris) {
                        FaceSpec tfs;
                        tfs.id = nextID++;
                        tfs.materialSlot = f.materialSlot;
                        tfs.flags = f.flags;
                        for (int j = 0; j < 3; ++j) {
                            tfs.vertexIDs.push_back(ids[lt[j]]);
                            appendSample(tfs, ring[lt[j]]);
                        }
                        remap.faceRemaps.push_back({f.id, tfs.id});
                        remap.createdFaces.push_back(tfs.id);
                        newFaces.push_back(std::move(tfs));
                    }
                }
                continue;
            }

            // Strip quad face: split into (cutCount + 1) quads with independent per-face UV interpolation
            const auto& f = mesh->faces[fi];
            uint32_t k0 = sit->second - f.cornerStart;
            const uint32_t c0 = f.cornerStart + k0;
            const uint32_t c1 = f.cornerStart + ((k0 + 1) % 4);
            const uint32_t c2 = f.cornerStart + ((k0 + 2) % 4);
            const uint32_t c3 = f.cornerStart + ((k0 + 3) % 4);
            const auto& cr0 = mesh->corners[c0];
            const auto& cr1 = mesh->corners[c1];
            const auto& cr2 = mesh->corners[c2];
            const auto& cr3 = mesh->corners[c3];

            const auto& botInfo = splitEdges.at(EdgeKey(cr0.vertexID, cr1.vertexID));
            const auto& topInfo = splitEdges.at(EdgeKey(cr3.vertexID, cr2.vertexID));
            auto botMids = getOrderedCutVerts(botInfo, cr0.vertexID, cr1.vertexID);
            auto topMids = getOrderedCutVerts(topInfo, cr3.vertexID, cr2.vertexID);

            bool botFwd = (cr0.vertexID == botInfo.leftV);
            bool topFwd = (cr3.vertexID == topInfo.leftV);

            std::array<uint64_t, 34> botRow, topRow; // at most 32 cuts plus endpoints
            std::array<Sample, 34> bot, top;
            botRow[0] = cr0.vertexID; bot[0] = {c0, c0, 0};
            botRow[cutCount + 1] = cr1.vertexID; bot[cutCount + 1] = {c1, c1, 0};
            topRow[0] = cr3.vertexID; top[0] = {c3, c3, 0};
            topRow[cutCount + 1] = cr2.vertexID; top[cutCount + 1] = {c2, c2, 0};

            for (uint32_t i = 0; i < cutCount; ++i) {
                double tb = botFwd ? tVals[i] : (1.0 - tVals[cutCount - 1 - i]);
                double tt = topFwd ? tVals[i] : (1.0 - tVals[cutCount - 1 - i]);
                botRow[i + 1] = botMids[i];
                topRow[i + 1] = topMids[i];
                bot[i + 1] = {c0, c1, tb};
                top[i + 1] = {c3, c2, tt};
                newCutEdgeKeys.insert(EdgeKey(botMids[i], topMids[i]));
            }

            remap.deletedFaces.push_back(f.id);
            for (uint32_t s = 0; s <= cutCount; ++s) {
                FaceSpec qfs;
                qfs.id = nextID++;
                qfs.materialSlot = f.materialSlot;
                qfs.flags = f.flags;
                qfs.vertexIDs = {botRow[s], botRow[s + 1], topRow[s + 1], topRow[s]};
                qfs.uvs.reserve(4);
                qfs.cornerFlags.reserve(4);
                appendSample(qfs, bot[s]);
                appendSample(qfs, bot[s + 1]);
                appendSample(qfs, top[s + 1]);
                appendSample(qfs, top[s]);
                remap.faceRemaps.push_back({f.id, qfs.id});
                remap.createdFaces.push_back(qfs.id);
                newFaces.push_back(std::move(qfs));
            }
        }

        // Pre-register newly created loop-cut edges so we can report them in selectedResult
        for (const auto& ek : newCutEdgeKeys) {
            if (!preservedEdges.count(ek)) {
                uint64_t eid = nextID++;
                preservedEdges[ek] = {eid, PG_EDGE_NONE};
                remap.createdEdges.push_back(eid);
                remap.selectedResult.push_back(eid);
            }
        }

        std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(
            mesh->uuid, nextID, newVerts, newFaces, &preservedEdges, false));
        for (size_t e = 0; e < mesh->edges.size(); ++e) {
            if (mesh->edgeCorners[e].empty()) candidate->edges.push_back(mesh->edges[e]);
        }
        if (candidate->edgeIndex.size() != candidate->edges.size()) candidate->rebuildTopology();

        if (mesh->layers) {
            if (samples.size() != candidate->corners.size()) return PG_ERR_TOPOLOGY_INVARIANT;
            if (!mesh->layers->withinBudget(samples.size())) return PG_ERR_LIMIT_EXCEEDED;
            auto layers = std::make_shared<PGMeshLayers>(*mesh->layers);
            for (auto& layer : layers->uv.maps) {
                if (!layer.data) continue; // Active UVs already live in the corner records.
                const auto& src = *layer.data;
                auto dst = std::make_shared<PGMapSample>();
                dst->uv.reserve(samples.size());
                dst->flags.reserve(samples.size());
                for (const auto& sample : samples) {
                    const auto a = sample.a, b = sample.b;
                    dst->uv.push_back(sample.uv(src.uv[a], src.uv[b]));
                    dst->flags.push_back(sample.flags(src.flags[a], src.flags[b]));
                }
                layer.data = std::move(dst);
            }
            for (auto& layer : layers->color.maps) {
                const auto& src = layer.data->color;
                auto dst = std::make_shared<PGMapSample>();
                dst->color.reserve(samples.size());
                for (const auto& sample : samples) {
                    const auto& a = src[sample.a];
                    const auto& b = src[sample.b];
                    const auto t = float(sample.t);
                    dst->color.push_back({std::lerp(a.x, b.x, t), std::lerp(a.y, b.y, t),
                                          std::lerp(a.z, b.z, t), std::lerp(a.w, b.w, t)});
                }
                layer.data = std::move(dst);
            }
            candidate->layers = std::move(layers);
        }
        PGStatus st = validateAndPublish(candidate.release(), outMesh, outDiagnostics);
        if (st == PG_OK) remap.flush(outRemap);
        return st;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

namespace {

// A validated source and a position-only clone share every topology invariant.
// Check exactly the geometry predicates used by pg_mesh_validate. Fall back to
// that validator for polygons, uncertified inputs or any failure so the full
// diagnostic list (including IDs and order) remains available.
bool validTriangleDeformation(const PGMeshOpaque& mesh) {
    if (mesh.corners.size() != mesh.faces.size() * 3 ||
        mesh.cornerVert.size() != mesh.corners.size() ||
        mesh.edgeCorners.size() != mesh.edges.size()) return false;
    const double tol = mesh.tolerance;
    const double areaTol = tol * tol;
    if (!std::isfinite(areaTol)) return false;
    for (const auto& v : mesh.vertices) {
        if (!isFinite(v.position) || !isFinite(v.mask)) return false;
    }
    // Every non-loose edge is tested below in its incident triangle.
    for (size_t i = 0; i < mesh.edges.size(); ++i) {
        if (mesh.edgeCorners[i].empty()) return false;
    }
    std::vector<PGVec3d> pts(3);
    for (const auto& f : mesh.faces) {
        for (size_t i = 0; i < 3; ++i)
            pts[i] = mesh.vertices[mesh.cornerVert[f.cornerStart + i]].position;
        if (dist(pts[0], pts[1]) < tol || dist(pts[1], pts[2]) < tol ||
            dist(pts[2], pts[0]) < tol) return false;
        // A triangle cannot self-cross and triangulateFaceLocal emits (0,1,2).
        const auto normal = computeNewellNormal(pts);
        if (!(lengthSq(normal) >= 0.5) || !(computePolygonArea(pts, normal) >= areaTol)) return false;
        const auto twiceArea = cross(sub(pts[1], pts[0]), sub(pts[2], pts[0]));
        if (!(0.5 * length(twiceArea) >= areaTol)) return false;
    }
    return true;
}

// True when a quad is strictly convex in the validator's own projection, by a
// margin far above its tolerances. Its outline then cannot cross, and both
// ways to cut it give triangles above the area limit.
bool clearlyConvex(const std::vector<PGVec3d>& pts, const PGVec3d& normal, double tol) {
    int u, v;
    double flip;
    buildProjectionBasis(normal, u, v, flip);
    Vec2d p[4];
    for (size_t i = 0; i < 4; ++i) p[i] = project2D(pts[i], u, v, flip);
    const double shortest = std::max(1e-6, tol * 1e5);
    double turn = 0;
    for (size_t i = 0; i < 4; ++i) {
        const Vec2d &a = p[i], &b = p[(i + 1) % 4], &c = p[(i + 2) % 4];
        const double x1 = b.x - a.x, y1 = b.y - a.y, x2 = c.x - b.x, y2 = c.y - b.y;
        const double l1 = std::sqrt(x1 * x1 + y1 * y1), l2 = std::sqrt(x2 * x2 + y2 * y2), area = x1 * y2 - x2 * y1;
        if (!(l1 > shortest) || !(std::abs(area) > 1e-3 * l1 * l2) || area * turn < 0) return false;
        turn = area;
    }
    return true;
}

// The predicates of pg_mesh_validate that depend on positions, for faces of any size.
bool validDeformation(PGMeshOpaque& mesh, const uint32_t* moved, size_t movedCount, bool keepFolds) {
    if (mesh.cornerVert.size() != mesh.corners.size() || mesh.edgeCorners.size() != mesh.edges.size()) return false;
    const double tol = mesh.tolerance, areaTol = tol * tol;
    if (!std::isfinite(areaTol)) return false;
    // Slices only read the mesh. The answer is whether every element passes, so their order does not matter.
    std::atomic<bool> valid{true};
    auto each = [&](size_t count, auto&& passes) {
        auto range = [&](uint32_t first, uint32_t last) {
            auto check = passes();
            for (uint32_t i = first; i < last; ++i) {
                if ((i & 255) == 0 && !valid.load(std::memory_order_relaxed)) return;
                if (!check(i)) { valid.store(false, std::memory_order_relaxed); return; }
            }
        };
        runGeometryRanges(uint32_t(count), 8192, range);
        return valid.load();
    };
    auto vertex = [&](uint32_t i) {
        return isFinite(mesh.vertices[i].position) && isFinite(mesh.vertices[i].mask);
    };
    auto edge = [&](uint32_t i) {
        const auto& e = mesh.edges[i];
        const auto a = mesh.vertIndex.find(e.v0), b = mesh.vertIndex.find(e.v1);
        return a != mesh.vertIndex.end() && b != mesh.vertIndex.end() &&
            !(dist(mesh.vertices[a->second].position, mesh.vertices[b->second].position) < tol);
    };
    auto face = [&] { return [&, pts = std::vector<PGVec3d>(), cut = std::vector<std::array<uint32_t, 3>>()](uint32_t at) mutable {
        const auto& f = mesh.faces[at];
        pts.resize(f.cornerCount);
        for (size_t i = 0; i < f.cornerCount; ++i) pts[i] = mesh.vertices[mesh.cornerVert[f.cornerStart + i]].position;
        const auto normal = computeNewellNormal(pts);
        if (!(lengthSq(normal) >= 0.5) || !(computePolygonArea(pts, normal) >= areaTol)) return false;
        if (f.cornerCount == 4 && clearlyConvex(pts, normal, tol)) return true;
        if (isPolygonSelfCrossing2D(pts, normal, tol)) return false;
        triangulateFaceLocal(pts, normal, cut);
        for (const auto& t : cut)
            if (0.5 * length(cross(sub(pts[t[1]], pts[t[0]]), sub(pts[t[2]], pts[t[0]]))) < areaTol) return false;
        return true;
    }; };

    // Bound both the overflow indices (16 KiB) and the number of entries in
    // the diagonal set. Failure to obtain scratch leaves validation to validateLevel.
    constexpr size_t maxFolds = 4096;
    std::array<uint32_t, 64> local;
    std::unique_ptr<uint32_t[]> overflow;
    std::span<uint32_t> failed(local);
    auto extend = [&](size_t capacity) {
        if (capacity <= local.size() || capacity > maxFolds) return false;
        overflow.reset(new (std::nothrow) uint32_t[capacity]);
        if (!overflow) return false;
        failed = {overflow.get(), capacity};
        return true;
    };
    size_t n = 0;
    if (moved && mesh.vertexEdges.size() == mesh.vertices.size() &&
        mesh.vertexCorners.size() == mesh.vertices.size() && mesh.cornerFace.size() == mesh.corners.size()) {
        // The source certificate and unchanged tolerance cover untouched elements.
        auto checkFace = face();
        for (size_t j = 0; j < movedCount; ++j) {
            const uint32_t i = moved[j];
            if (!vertex(i)) return false;
            for (uint32_t e : mesh.vertexEdges[i]) if (!edge(e)) return false;
            for (uint32_t c : mesh.vertexCorners[i]) {
                const auto fi = mesh.cornerFace[c];
                if (fi >= mesh.faces.size()) return false;
                if (checkFace(fi)) continue;
                if (!keepFolds || mesh.faces[fi].cornerCount != 4) return false;
                // moved is in vertex index order. Only the first moved corner
                // owns a failure, even when several corners move after overflow.
                const auto* v = mesh.cornerVert.data() + mesh.faces[fi].cornerStart;
                if (j && std::any_of(v, v + 4, [&](uint32_t a) {
                    return a < i && std::binary_search(moved, moved + j, a);
                })) continue;
                if (n == failed.size()) {
                    if (overflow || !extend(std::min(mesh.faces.size(), maxFolds))) return false;
                    std::copy(local.begin(), local.end(), failed.begin());
                }
                failed[n++] = fi;
            }
        }
    } else {
        if (!each(mesh.vertices.size(), [&] { return vertex; }) ||
            !each(mesh.edges.size(), [&] { return edge; })) return false;
        if (!keepFolds) return each(mesh.faces.size(), face);

        // Workers never grow a shared list. Mark the face ranges containing
        // overflow, then replay just those ranges after all workers have joined.
        std::atomic<uint32_t> count{0};
        std::atomic<uint64_t> replay{0};
        const size_t width = (mesh.faces.size() + 63) / 64;
        auto rangeBit = [&](size_t i) { return uint64_t{1} << (i / width); };
        if (!each(mesh.faces.size(), [&] {
            return [&, check = face()](uint32_t i) mutable {
                if (check(i)) return true;
                if (mesh.faces[i].cornerCount != 4) return false;
                const auto slot = count.fetch_add(1, std::memory_order_relaxed);
                if (slot >= maxFolds) return false;
                if (slot < local.size()) local[slot] = i;
                else replay.fetch_or(rangeBit(i), std::memory_order_relaxed);
                return true;
            };
        })) return false;
        n = count.load(std::memory_order_relaxed);
        if (n > local.size()) {
            if (!extend(n)) return false;
            const auto mask = replay.load(std::memory_order_relaxed);
            size_t used = 0;
            // Slot order depends on scheduling. A marked range can also
            // contain inline failures, so replace all of its entries.
            for (uint32_t i : local) if (!(mask & rangeBit(i))) failed[used++] = i;
            auto checkFace = face();
            for (size_t start = 0; start < mesh.faces.size(); start += width) {
                if (!(mask & rangeBit(start))) continue;
                const size_t end = std::min(start + width, mesh.faces.size());
                for (size_t i = start; i < end; ++i) {
                    if (mesh.faces[i].cornerCount != 4 || checkFace(uint32_t(i))) continue;
                    if (used == n) return false;
                    failed[used++] = uint32_t(i);
                }
            }
            if (used != n) return false;
        }
    }
    if (!n) return true;
    // splitFolds adds an edge, a face and two corners per cut.
    if (mesh.vertexEdges.size() != mesh.vertices.size() || mesh.nextID > UINT64_MAX - 4 * n ||
        mesh.edges.size() >= UINT32_MAX - n || mesh.faces.size() >= UINT32_MAX - n ||
        mesh.corners.size() >= UINT32_MAX - 2 * n ||
        (mesh.layers && !mesh.layers->withinBudget(mesh.corners.size() + 2 * n))) return false;

    // Match splitFolds' face order. Only certify the preferred diagonal on
    // proven topology. Leave conflicts and alternate cuts to validateLevel.
    std::sort(failed.begin(), failed.begin() + n);
    FoldEdges taken;
    for (uint32_t i = 0; i < n; ++i) {
        const auto& f = mesh.faces[failed[i]];
        const auto* v = mesh.cornerVert.data() + f.cornerStart;
        const auto diagonal = std::minmax(v[0], v[2]);
        if (taken.contains(diagonal) || !certifiableFold(mesh, f, taken) || !taken.contains(diagonal)) return false;
    }
    mesh.folded = true;
    return true;
}

} // namespace

static PGStatus deformPositions(PGMeshRef mesh, const PGVec3d* positions, size_t count, bool keepFolds, PGMeshRef* outMesh) {
    if (outMesh) *outMesh = nullptr;
    if (!mesh || !outMesh || mesh->readOnlyPreview || count != mesh->vertices.size() || (count && !positions)) return PG_ERR_INVALID_ARGUMENT;
    // Topology is proved once for the source and shared by every frame. A source
    // that is not valid itself can still be moved into a valid shape.
    if (!mesh->validated.load() && pg_mesh_validate(mesh, nullptr) != PG_OK) {
        const PGStatus status = pg_mesh_replace_positions(mesh, positions, count, outMesh, nullptr);
        if (status == PG_OK) (*outMesh)->lineEnd = mesh->lineEnd;
        return status;
    }
    try {
        auto candidate = mesh->copyForVertexEdit(mesh->vertices);
        // Track a bounded set of edits while copying positions. A broad pose
        // goes straight to the parallel full check, without an allocation.
        std::array<uint32_t, 128> moved;
        size_t edits = 0;
        AABB3d bounds;
        for (size_t i = 0; i < count; ++i) {
            auto& p = candidate->vertices[i].position;
            if (edits < moved.size() && std::memcmp(&p, &positions[i], sizeof(p))) moved[edits++] = uint32_t(i);
            p = positions[i];
            if (isFinite(p)) bounds.expand(p);
        }
        candidate->setBounds(bounds);
        const bool sparse = edits < moved.size() && mesh->tolerance == candidate->tolerance;
        candidate->folded = false;
        candidate->steadyCuts = keepFolds;
        if (keepFolds && mesh->quadSplits) candidate->quadSplits = splitsForPose(*mesh);
        if (validDeformation(*candidate, sparse ? moved.data() : nullptr, edits, keepFolds))
            candidate->validated.store(!candidate->folded);
        else if (!keepFolds || validateLevel(candidate.get(), nullptr) != PG_OK) return PG_ERR_DEGENERATE_GEOMETRY;
        candidate->lineEnd = mesh->lineEnd;
        *outMesh = candidate.release();
        return PG_OK;
    } catch (const std::exception& e) { return handleStdException(e, nullptr); }
    catch (...) { return handleUnknownException(nullptr); }
}

PGStatus pg_mesh_deform_positions(PGMeshRef mesh, const PGVec3d* positions, size_t count, PGMeshRef* outMesh) {
    return deformPositions(mesh, positions, count, false, outMesh);
}

PGStatus pg_mesh_deform_positions_keeping_folds(PGMeshRef mesh, const PGVec3d* positions, size_t count, PGMeshRef* outMesh) {
    return deformPositions(mesh, positions, count, true, outMesh);
}

bool pg_mesh_supports_triangle_deform(PGMeshRef mesh) {
    if (!mesh || mesh->readOnlyPreview || mesh->faces.empty() ||
        mesh->corners.size() != mesh->faces.size() * 3) return false;
    for (const auto& face : mesh->faces) if (face.cornerCount != 3) return false;
    for (const auto& corner : mesh->corners)
        if (corner.flags & PG_CORNER_HAS_SPLIT_NORMAL) return false;

    // Procedural cages may construct connectivity without a validation pass.
    // Certify the immutable source once. Each new deformation still checks
    // geometry in pg_mesh_replace_positions, including changed tolerances.
    return mesh->validated.load() || pg_mesh_validate(mesh, nullptr) == PG_OK;
}

PGStatus pg_mesh_replace_positions(
    PGMeshRef mesh, const PGVec3d* positions, size_t count,
    PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics
) {
    return pg_mesh_replace_positions_and_normals(mesh, positions, count, nullptr, 0, outMesh, outDiagnostics);
}

PGStatus pg_mesh_replace_positions_and_normals(
    PGMeshRef mesh, const PGVec3d* positions, size_t count, const PGVec3f* cornerNormals, size_t cornerCount,
    PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics
) {
    if (outMesh) *outMesh = nullptr;
    if (!checkEditable(mesh, outDiagnostics) || !outMesh || count != mesh->vertices.size() || (count && !positions) ||
        (cornerNormals && cornerCount != mesh->corners.size()))
        return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    try {
        auto candidate = cornerNormals ? std::unique_ptr<PGMeshOpaque>(pg_mesh_clone(mesh))
                                       : mesh->copyForVertexEdit(mesh->vertices);
        if (!candidate) return PG_ERR_OUT_OF_MEMORY;
        for (size_t i = 0; i < count; ++i) candidate->vertices[i].position = positions[i];
        if (cornerNormals) {
            for (size_t i = 0; i < cornerCount; ++i) {
                auto& corner = candidate->corners[i];
                if (corner.flags & PG_CORNER_HAS_SPLIT_NORMAL) corner.splitNormal = cornerNormals[i];
            }
        }
        candidate->refreshBounds();
        if (!cornerNormals && mesh->validated.load() && validTriangleDeformation(*candidate)) {
            candidate->validated.store(true);
            if (outDiagnostics) *outDiagnostics = {};
            *outMesh = candidate.release();
            return PG_OK;
        }
        return validateAndPublish(candidate.release(), outMesh, outDiagnostics);
    } catch (const std::exception& e) { return handleStdException(e, outDiagnostics); }
    catch (...) { return handleUnknownException(outDiagnostics); }
}

namespace {

PGCornerRecord interpolateCorner(const PGCornerRecord& a, const PGCornerRecord& b, double t, uint64_t v) {
    PGCornerRecord c{};
    c.vertexID = v;
    c.uv = lerpUV(a.uv, b.uv, t);
    c.flags = (a.flags | b.flags) & PG_CORNER_UNMAPPED_UV;
    if (a.flags & b.flags & PG_CORNER_HAS_SPLIT_NORMAL) {
        const auto n = normalize(lerp(toVec3d(a.splitNormal), toVec3d(b.splitNormal), t));
        if (lengthSq(n) > 0.5) {
            c.splitNormal = toVec3f(n);
            c.flags |= PG_CORNER_HAS_SPLIT_NORMAL;
        }
    }
    return c;
}

void appendCorner(FaceSpec& spec, const PGCornerRecord& c) {
    spec.vertexIDs.push_back(c.vertexID);
    spec.cornerIDs.push_back(c.id);
    spec.uvs.push_back(c.uv);
    spec.cornerFlags.push_back(c.flags);
    spec.splitNormals.push_back(c.splitNormal);
}

} // namespace

PGStatus pg_mesh_refine_faces(
    PGMeshRef mesh, const uint64_t* faceIDs, size_t count, uint32_t cuts,
    double offset, uint64_t maxTriangles, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics
) {
    if (outMesh) *outMesh = nullptr;
    if (!checkEditable(mesh, outDiagnostics) || !outMesh)
        return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    try {
        auto reject = [&](const char* message, PGStatus status = PG_ERR_INVALID_ARGUMENT) {
            DiagBuilder db;
            db.add(status, PG_DOMAIN_FACE, 0, message);
            db.flush(outDiagnostics);
            return status;
        };
        if ((count && !faceIDs) || !std::isfinite(offset) || cuts > 4 || mesh->faces.empty())
            return reject("There is nothing to divide, or the number of cuts is out of range.");
        const uint32_t steps = cuts + 1;
        std::vector<uint8_t> selected(mesh->faces.size(), count == 0);
        for (size_t i = 0; i < count; ++i) {
            auto it = mesh->faceIndex.find(faceIDs[i]);
            if (it == mesh->faceIndex.end()) return reject("The selected face is not there any more. Select it again.");
            selected[it->second] = true;
        }
        std::vector<uint8_t> split(mesh->edges.size());
        if (cuts) {
            for (uint32_t i = 0; i < mesh->edges.size(); ++i) {
                for (const auto ci : mesh->edgeCorners[i]) split[i] |= selected[mesh->cornerFace[ci]];
            }
        }
        uint64_t triangles = 0;
        for (uint32_t i = 0; i < mesh->faces.size(); ++i) {
            const auto& f = mesh->faces[i];
            if (selected[i]) {
                triangles += (cuts && f.cornerCount == 4) ? 2 * steps * steps : uint64_t(f.cornerCount) * steps;
            } else {
                triangles += f.cornerCount - 2;
                for (uint32_t j = 0; j < f.cornerCount; ++j)
                    triangles += cuts * split[mesh->edgeIndex.at(mesh->corners[f.cornerStart + j].edgeID)];
            }
        }
        if (triangles > (maxTriangles ? maxTriangles : 5000000))
            return reject("This makes too many triangles. Select fewer faces or use fewer cuts.", PG_ERR_LIMIT_EXCEEDED);

        auto edges = collectPreservedEdges(*mesh);
        auto vertices = mesh->vertices;
        uint64_t next = mesh->nextID;
        std::unordered_map<uint64_t, std::array<uint64_t, 4>> splits;
        for (uint32_t i = 0; i < mesh->edges.size(); ++i) {
            if (!split[i]) continue;
            const auto& e = mesh->edges[i];
            const auto& a = mesh->vertices[mesh->vertIndex.at(e.v0)];
            const auto& b = mesh->vertices[mesh->vertIndex.at(e.v1)];
            auto& ids = splits[e.id];
            edges.erase(EdgeKey(e.v0, e.v1));
            uint64_t prev = e.v0;
            for (uint32_t k = 1; k < steps; ++k) {
                const double t = double(k) / steps;
                const uint64_t id = ids[k - 1] = next++;
                vertices.push_back({id, lerp(a.position, b.position, t), static_cast<float>(a.mask + t * (b.mask - a.mask))});
                edges[EdgeKey(prev, id)] = {k == 1 ? e.id : next++, e.flags};
                prev = id;
            }
            edges[EdgeKey(prev, e.v1)] = {next++, e.flags};
        }

        std::vector<FaceSpec> faces;
        faces.reserve(mesh->faces.size());
        LayerSources sources(*mesh);
        struct Loop { PGCornerRecord c; uint32_t source; };
        auto between = [&](const Loop& a, const Loop& b, double t, uint64_t v) {
            return Loop{interpolateCorner(a.c, b.c, t, v), sources.mix(a.source, b.source, t)};
        };
        for (uint32_t i = 0; i < mesh->faces.size(); ++i) {
            const auto& f = mesh->faces[i];
            const uint32_t n = f.cornerCount;
            std::vector<Loop> ring;
            for (uint32_t j = 0; j < n; ++j) {
                const auto& a = mesh->corners[f.cornerStart + j];
                ring.push_back({a, f.cornerStart + j});
                const auto it = splits.find(a.edgeID);
                if (it == splits.end()) continue;
                const uint32_t bi = f.cornerStart + ((j + 1) % n);
                const auto& e = mesh->edges[mesh->edgeIndex.at(a.edgeID)];
                for (uint32_t k = 1; k < steps; ++k) {
                    const auto v = it->second[(e.v0 == a.vertexID ? k : steps - k) - 1];
                    ring.push_back(between({a, f.cornerStart + j}, {mesh->corners[bi], bi}, double(k) / steps, v));
                }
            }
            bool first = true;
            auto emit = [&](std::span<const Loop> corners) {
                auto& piece = faces.emplace_back();
                piece.id = first ? f.id : next++;
                first = false;
                piece.materialSlot = f.materialSlot;
                piece.flags = f.flags;
                for (const auto& loop : corners) {
                    appendCorner(piece, loop.c);
                    sources.add(loop.source);
                }
            };
            if (!selected[i]) {
                emit(ring);
                continue;
            }
            auto vertex = [&](uint32_t j) -> const PGVertexRecord& {
                return mesh->vertices[mesh->cornerVert[f.cornerStart + j]];
            };
            if (cuts && n == 4) {
                // Reuse the oriented boundary; only the interior of this grid
                // belongs exclusively to this face. UVs stay face-varying.
                Loop grid[6][6]{};
                for (uint32_t k = 0; k <= steps; ++k) {
                    grid[0][k] = ring[k];
                    grid[k][steps] = ring[steps + k];
                    grid[steps][k] = ring[3 * steps - k];
                    grid[k][0] = ring[(4 * steps - k) % (4 * steps)];
                }
                for (uint32_t row = 1; row < steps; ++row) {
                    const double v = double(row) / steps;
                    for (uint32_t col = 1; col < steps; ++col) {
                        const double u = double(col) / steps;
                        const auto p = lerp(lerp(vertex(0).position, vertex(1).position, u),
                                            lerp(vertex(3).position, vertex(2).position, u), v);
                        const auto mask = std::lerp(std::lerp(vertex(0).mask, vertex(1).mask, u),
                                                    std::lerp(vertex(3).mask, vertex(2).mask, u), v);
                        const uint64_t id = next++;
                        vertices.push_back({id, p, static_cast<float>(mask)});
                        grid[row][col] = between(grid[0][col], grid[steps][col], v, id);
                    }
                }
                for (uint32_t row = 0; row < steps; ++row) {
                    for (uint32_t col = 0; col < steps; ++col)
                        emit(std::array{grid[row][col], grid[row][col + 1], grid[row + 1][col + 1], grid[row + 1][col]});
                }
                continue;
            }
            // Poke and polygon fans need a center inside every directed edge.
            // Reject unsupported concavities instead of emitting overlapping faces.
            PGVec3d point{}, splitNormal{};
            double mask = 0;
            PGCornerRecord center{};
            bool normals = true;
            std::vector<PGVec3d> original;
            for (uint32_t j = 0; j < n; ++j) {
                const auto& c = mesh->corners[f.cornerStart + j];
                original.push_back(vertex(j).position);
                point = add(point, vertex(j).position);
                mask += vertex(j).mask;
                center.uv.x += c.uv.x / n;
                center.uv.y += c.uv.y / n;
                center.flags |= c.flags & PG_CORNER_UNMAPPED_UV;
                normals &= (c.flags & PG_CORNER_HAS_SPLIT_NORMAL) != 0;
                splitNormal = add(splitNormal, toVec3d(c.splitNormal));
            }
            const auto normal = computeNewellNormal(original);
            point = add(mul(point, 1.0 / n), mul(normal, offset));
            for (uint32_t j = 0; j < n; ++j) {
                const auto a = original[j], b = original[(j + 1) % n];
                if (dot(cross(sub(b, a), sub(point, a)), normal) <= 0)
                    return reject("This face bends inward, so its corners cannot all meet in the middle. Cut it in two first.");
            }
            if (normals && lengthSq(splitNormal) > 1e-12) {
                center.splitNormal = toVec3f(normalize(splitNormal));
                center.flags |= PG_CORNER_HAS_SPLIT_NORMAL;
            }
            center.vertexID = next++;
            vertices.push_back({center.vertexID, point, static_cast<float>(mask / n)});
            const Loop middle{center, sources.average(f.cornerStart, n)};
            if (steps == 2) {
                for (size_t j = 0; j < ring.size(); j += 2)
                    emit(std::array{ring[j], ring[j + 1], middle, ring[(j + ring.size() - 1) % ring.size()]});
            } else {
                for (size_t j = 0; j < ring.size(); ++j) {
                    auto b = ring[(j + 1) % ring.size()];
                    b.c.id = 0;
                    emit(std::array{ring[j], b, middle});
                }
            }
        }
        std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(mesh->uuid, next, vertices, faces, &edges, false));
        sources.carry(*candidate);
        return validateAndPublish(candidate.release(), outMesh, outDiagnostics);
    } catch (const std::exception& e) { return handleStdException(e, outDiagnostics); }
    catch (...) { return handleUnknownException(outDiagnostics); }
}

PGStatus pg_mesh_cut_face(
    PGMeshRef mesh, PGDomain domain, uint64_t firstID, uint64_t secondID,
    double firstFraction, double secondFraction, PGMeshRef* outMesh,
    PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics
) {
    if (outMesh) *outMesh = nullptr;
    if (!checkEditable(mesh, outDiagnostics) || !outMesh)
        return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    try {
        auto reject = [&](const char* message) {
            DiagBuilder db;
            db.add(PG_ERR_INVALID_ARGUMENT, domain, firstID, message);
            db.flush(outDiagnostics);
            return PG_ERR_INVALID_ARGUMENT;
        };
        const bool knife = domain == PG_DOMAIN_EDGE;
        if ((!knife && domain != PG_DOMAIN_VERTEX) || firstID == secondID)
            return reject("Select two different vertices or two different edges.");
        if (knife && !(firstFraction > 0 && firstFraction < 1 && secondFraction > 0 && secondFraction < 1))
            return reject("Place both ends of the cut on their edges, away from the corners.");

        // Ambiguous or already connected endpoints must fail before allocating IDs.
        uint32_t target = kInvalidIdx;
        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
            const auto& face = mesh->faces[fi];
            bool a = false, b = false;
            for (uint32_t i = 0; i < face.cornerCount; ++i) {
                const auto& c = mesh->corners[face.cornerStart + i];
                const uint64_t id = knife ? c.edgeID : c.vertexID;
                a |= id == firstID;
                b |= id == secondID;
            }
            if (!a || !b) continue;
            if (target != kInvalidIdx) return reject("These two places share more than one face. Choose two that share just one.");
            target = fi;
        }
        if (target == kInvalidIdx && knife)
            return cutEdgePath(mesh, firstID, secondID, firstFraction, secondFraction,
                               outMesh, outRemap, outDiagnostics);
        if (target == kInvalidIdx) return reject("These two places are not on the same face. Choose two that share one.");
        auto edges = collectPreservedEdges(*mesh);
        if (!knife && edges.count(EdgeKey(firstID, secondID))) return reject("An edge already joins these two vertices.");
        RemapBuilder remap;
        auto vertices = mesh->vertices;
        uint64_t next = mesh->nextID;
        const uint64_t input[2] = {firstID, secondID};
        const double fractions[2] = {firstFraction, secondFraction};
        uint64_t endpoints[2] = {firstID, secondID};
        if (knife) {
            for (size_t i = 0; i != 2; ++i) {
                const auto& e = mesh->edges[mesh->edgeIndex.at(input[i])];
                const auto& a = mesh->vertices[mesh->vertIndex.at(e.v0)];
                const auto& b = mesh->vertices[mesh->vertIndex.at(e.v1)];
                const double t = fractions[i];
                const uint64_t mid = endpoints[i] = next++;
                vertices.push_back({mid, lerp(a.position, b.position, t), static_cast<float>(a.mask + t * (b.mask - a.mask))});
                remap.createdVertices.push_back(mid);
                // Keep one old ID and copy the full edge flag set to both children.
                edges.erase(EdgeKey(e.v0, e.v1));
                edges[EdgeKey(e.v0, mid)] = {e.id, e.flags};
                const uint64_t second = next++;
                edges[EdgeKey(mid, e.v1)] = {second, e.flags};
                remap.createdEdges.push_back(second);
            }
        }
        const uint64_t cut = next++;
        edges[EdgeKey(endpoints[0], endpoints[1])] = {cut, PG_EDGE_NONE};
        remap.createdEdges.push_back(cut);
        remap.selectedResult.push_back(cut);
        std::vector<FaceSpec> faces;
        faces.reserve(mesh->faces.size() + 1);
        LayerSources sources(*mesh);
        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
            const auto& face = mesh->faces[fi];
            auto spec = faceToSpec(*mesh, fi);
            std::vector<uint32_t> loops(face.cornerCount);
            std::iota(loops.begin(), loops.end(), face.cornerStart);
            // Insert into every incident face. Differing UVs on the other side
            // of a seam are interpolated from that face's own directed corners.
            for (uint32_t k = face.cornerCount; knife && k > 0; --k) {
                const uint32_t ci = face.cornerStart + k - 1;
                const auto& a = mesh->corners[ci];
                if (a.edgeID != firstID && a.edgeID != secondID) continue;
                const auto& b = mesh->corners[mesh->cornerNext[ci]];
                const auto& e = mesh->edges[mesh->edgeIndex.at(a.edgeID)];
                const size_t i = a.edgeID == firstID ? 0 : 1;
                const double t = a.vertexID == e.v0 ? fractions[i] : 1.0 - fractions[i];
                const auto point = interpolateCorner(a, b, t, endpoints[i]);
                spec.vertexIDs.insert(spec.vertexIDs.begin() + k, endpoints[i]);
                spec.cornerIDs.insert(spec.cornerIDs.begin() + k, next++);
                loops.insert(loops.begin() + k, sources.mix(ci, mesh->cornerNext[ci], t));
                spec.uvs.insert(spec.uvs.begin() + k, point.uv);
                spec.cornerFlags.insert(spec.cornerFlags.begin() + k, point.flags);
                spec.splitNormals.insert(spec.splitNormals.begin() + k, point.splitNormal);
            }
            if (fi != target) {
                for (const auto loop : loops) sources.add(loop);
                faces.push_back(std::move(spec));
                continue;
            }
            const size_t size = spec.vertexIDs.size();
            auto index = [&](uint64_t id) {
                return static_cast<size_t>(std::find(spec.vertexIDs.begin(), spec.vertexIDs.end(), id) - spec.vertexIDs.begin());
            };
            size_t start = index(endpoints[0]), end = index(endpoints[1]);
            if (start >= size || end >= size) return reject("One end of the cut is not on this face. Choose both ends again.");
            std::vector<PGVec3d> original;
            for (uint32_t k = 0; k < face.cornerCount; ++k)
                original.push_back(mesh->vertices[mesh->cornerVert[face.cornerStart + k]].position);
            const auto normal = computeNewellNormal(original);
            for (int child = 0; child < 2; ++child) {
                FaceSpec piece;
                piece.id = child ? next++ : face.id;
                if (child) remap.createdFaces.push_back(piece.id);
                piece.flags = face.flags;
                piece.materialSlot = face.materialSlot;
                std::vector<PGVec3d> positions;
                for (size_t i = start;; i = (i + 1) % size) {
                    const auto id = spec.vertexIDs[i];
                    piece.vertexIDs.push_back(id);
                    piece.cornerIDs.push_back(child && (i == start || i == end) ? next++ : spec.cornerIDs[i]);
                    sources.add(loops[i]);
                    piece.uvs.push_back(spec.uvs[i]);
                    piece.cornerFlags.push_back(spec.cornerFlags[i]);
                    piece.splitNormals.push_back(spec.splitNormals[i]);
                    if (knife && (id == endpoints[0] || id == endpoints[1]))
                        positions.push_back(vertices[mesh->vertices.size() + (id == endpoints[1])].position);
                    else positions.push_back(mesh->vertices[mesh->vertIndex.at(id)].position);
                    if (i == end) break;
                }
                if (positions.size() < 3 || dot(normal, computeNewellNormal(positions)) <= 0)
                    return reject("This cut would run outside the face. Choose two places with a clear line between them.");
                faces.push_back(std::move(piece));
                std::swap(start, end);
            }
        }
        std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(mesh->uuid, next, vertices, faces, &edges, false));
        sources.carry(*candidate);
        const auto status = validateAndPublish(candidate.release(), outMesh, outDiagnostics);
        if (status == PG_OK) remap.flush(outRemap);
        return status;
    } catch (const std::exception& e) { return handleStdException(e, outDiagnostics); }
    catch (...) { return handleUnknownException(outDiagnostics); }
}

PGStatus pg_mesh_slide_edges(
    PGMeshRef mesh, const uint64_t* edgeIDs, size_t count, double factor,
    PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics
) {
    if (outMesh) *outMesh = nullptr;
    if (!checkEditable(mesh, outDiagnostics) || !outMesh)
        return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    try {
        auto reject = [&](const char* message) {
            DiagBuilder db;
            db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_EDGE, 0, message);
            db.flush(outDiagnostics);
            return PG_ERR_INVALID_ARGUMENT;
        };
        if (!edgeIDs || !count || !(std::abs(factor) < 1.0))
            return reject("Select edges in a row, and use a slide from -1 to 1.");
        std::map<uint64_t, std::vector<uint32_t>> incident;
        std::set<uint32_t> unused;
        for (size_t i = 0; i < count; ++i) {
            auto it = mesh->edgeIndex.find(edgeIDs[i]);
            if (it == mesh->edgeIndex.end() || !unused.insert(it->second).second)
                return reject("A selected edge is not there any more. Select the edges again.");
            const auto& e = mesh->edges[it->second];
            incident[e.v0].push_back(it->second);
            incident[e.v1].push_back(it->second);
        }
        // Start each open chain at its largest endpoint ID, then start each
        // remaining loop at its smallest ID. These are the original single-
        // strip orientations and are independent of input order.
        std::vector<uint64_t> starts;
        starts.reserve(incident.size());
        for (auto it = incident.rbegin(); it != incident.rend(); ++it) {
            if (it->second.size() == 1) starts.push_back(it->first);
        }
        for (auto& [v, edges] : incident) {
            if (edges.size() > 2) return reject("The selected edges fork. Select edges in a single row.");
            if (edges.size() == 2) starts.push_back(v);
            std::sort(edges.begin(), edges.end());
        }
        std::map<uint64_t, uint64_t> rails;
        auto setRail = [&](uint64_t v, uint64_t to) {
            if (incident.count(to)) return false;
            return rails.emplace(v, to).first->second == to;
        };
        // Resolve all rails before moving any vertex. No strip may use
        // another strip's moving vertex as a target.
        auto start = starts.begin();
        uint64_t at = *start++;
        while (!unused.empty()) {
            const auto& options = incident.at(at);
            auto edge = std::find_if(options.begin(), options.end(), [&](uint32_t e) { return unused.count(e); });
            if (edge == options.end()) {
                if (start == starts.end()) return reject("These edges have no clear direction to slide in. Select a row of edges between faces with four sides.");
                at = *start++;
                continue;
            }
            unused.erase(*edge);
            const auto& e = mesh->edges[*edge];
            const auto corners = mesh->edgeCorners[*edge];
            uint32_t side = kInvalidIdx;
            for (const auto ci : corners) {
                if ((mesh->corners[ci].vertexID == at) == (factor >= 0)) side = ci;
            }
            if (side == kInvalidIdx || mesh->faces[mesh->cornerFace[side]].cornerCount != 4)
                return reject("There are no faces with four sides in that direction. Slide the other way.");
            const auto next = mesh->cornerNext[side];
            if (!setRail(mesh->corners[side].vertexID, mesh->corners[mesh->cornerPrev[side]].vertexID)
                || !setRail(mesh->corners[next].vertexID, mesh->corners[mesh->cornerNext[next]].vertexID))
                return reject("These edges have no clear direction to slide in. Select a row of edges between faces with four sides.");
            at = at == e.v0 ? e.v1 : e.v0;
        }
        auto vertices = mesh->vertices;
        std::set<uint32_t> affected;
        for (const auto& [v, to] : rails) {
            const auto index = mesh->vertIndex.at(v);
            vertices[index].position = lerp(vertices[index].position, mesh->vertices[mesh->vertIndex.at(to)].position, std::abs(factor));
            for (const auto ci : mesh->vertexCorners[index]) affected.insert(mesh->cornerFace[ci]);
        }
        for (const auto fi : affected) {
            const auto& face = mesh->faces[fi];
            std::vector<PGVec3d> before, after;
            for (uint32_t k = 0; k < face.cornerCount; ++k) {
                const auto vi = mesh->cornerVert[face.cornerStart + k];
                before.push_back(mesh->vertices[vi].position);
                after.push_back(vertices[vi].position);
            }
            if (dot(computeNewellNormal(before), computeNewellNormal(after)) <= 0)
                return reject("This slides too far and would fold a face over. Slide less.");
        }
        RemapBuilder remap;
        remap.selectedResult.assign(edgeIDs, edgeIDs + count);
        auto* candidate = pg_mesh_clone(mesh);
        if (!candidate) return PG_ERR_OUT_OF_MEMORY;
        candidate->vertices = std::move(vertices);
        candidate->validated = false;
        candidate->refreshBounds();
        const auto status = validateAndPublish(candidate, outMesh, outDiagnostics);
        if (status == PG_OK) remap.flush(outRemap);
        return status;
    } catch (const std::exception& e) { return handleStdException(e, outDiagnostics); }
    catch (...) { return handleUnknownException(outDiagnostics); }
}

// ============================================================================
// pg_mesh_bevel_edges
// ============================================================================

namespace {
// What one attempt learned, for the search for the largest width that works.
struct BevelProbe {
    bool exact = false; // a corner was made with exact crossings
    double limit = std::numeric_limits<double>::infinity();
    PGDomain domain = PG_DOMAIN_EDGE;
    uint64_t element = 0;
    bool tooWide = false;
    // Faces made by the attempt, with the original element they replace, so that
    // a message never names something the caller cannot find.
    struct Origin { PGDomain domain; uint64_t element; };
    std::unordered_map<uint64_t, Origin> made;
};

// `strict` also refuses results with a face turned over. Selections that only
// use corners supported before open borders and corners of four or more edges
// are let through by the modifier, so that saved scenes keep their shape.
// Fractions along the two legs of a corner, from A (1, 0) to B (0, 1). The corner
// itself is at (1, 1). A half is the circle of the superellipse family.
// Around a point the curves of two faces run along the same edge. A conic with the
// same middle leaves the edge at once, so the two never touch.
PGVec2d profileAt(double profile, double t, bool conic) {
    const double reach = 2 * std::sqrt(profile) - 1, high = 0.5 * (1 + std::abs(reach)); // the middle is at (high, high)
    double x = 1 - t, y = t;
    if (conic) {
        const double w = (2 * high - 1) / std::max(0.1, 2 - 2 * high), k0 = (1 - t) * (1 - t), k1 = 2 * t * (1 - t) * w, k2 = t * t;
        x = (k0 + k1) / (k0 + k1 + k2);
        y = (k1 + k2) / (k0 + k1 + k2);
    } else if (high > 0.999999) {
        x = std::min(1.0, 2 - 2 * t);
        y = std::min(1.0, 2 * t);
    } else if (high > 0.500001) {
        const double r = -std::log(2.0) / std::log(high);
        // Follow the smaller fraction, which changes evenly on each half.
        const double small = 2 * high * std::min(t, 1 - t), large = std::pow(1 - std::pow(small, r), 1 / r);
        x = t < 0.5 ? large : small;
        y = t < 0.5 ? small : large;
    }
    return reach < 0 ? PGVec2d{1 - y, 1 - x} : PGVec2d{x, y};
}

// Every corner turns the same way.
bool isConvexQuad(const std::vector<PGVec3d>& p) {
    const auto up = computeNewellNormal(p);
    for (size_t i = 0; i < 4; ++i) if (!(dot(cross(sub(p[(i + 1) % 4], p[i]), sub(p[(i + 2) % 4], p[(i + 1) % 4])), up) > 0)) return false;
    return true;
}

// The curve between A and B. `at` runs evenly along it, except for the circle,
// which keeps the steps of its formula.
class BevelCurve {
public:
    BevelCurve(const PGVec3d& corner, const PGVec3d& a, const PGVec3d& b, uint32_t segments, double profile, bool conic)
        : origin_(sub(add(a, b), corner)), a_(a), b_(b), halves_(segments % 2 == 0), circle_(profile == 0.5) {
        if (circle_) return;
        for (int i = 0; i <= kSteps; ++i) {
            curve_.push_back(profileAt(profile, double(i) / kSteps, conic));
            along_.push_back(i ? along_.back() + dist(place(curve_[i - 1]), place(curve_[i])) : 0);
        }
    }
    // Shares of the two legs.
    PGVec2d shares(double t) const {
        t = std::clamp(t, 0.0, 1.0);
        if (circle_) {
            const double k0 = (1 - t) * (1 - t), k1 = 2 * t * (1 - t) * 0.70710678, k2 = t * t, whole = k0 + k1 + k2;
            return {(k0 + k1) / whole, (k1 + k2) / whole};
        }
        // Both legs get half of the points, so that a square corner stays exact.
        const double middle = along_[kSteps / 2];
        const double want = !halves_ ? along_.back() * t : t > 0.5 ? middle + (along_.back() - middle) * (2 * t - 1) : middle * 2 * t;
        const size_t i = std::clamp<size_t>(size_t(std::lower_bound(along_.begin(), along_.end(), want) - along_.begin()), 1, kSteps);
        const double step = along_[i] - along_[i - 1], u = step > 0 ? (want - along_[i - 1]) / step : 0;
        return {std::lerp(curve_[i - 1].x, curve_[i].x, u), std::lerp(curve_[i - 1].y, curve_[i].y, u)};
    }
    PGVec3d at(double t) const { return place(shares(t)); }
private:
    static constexpr int kSteps = 128;
    PGVec3d place(const PGVec2d& p) const { return add(origin_, add(mul(sub(a_, origin_), p.x), mul(sub(b_, origin_), p.y))); }
    PGVec3d origin_, a_, b_;
    bool halves_, circle_;
    std::vector<PGVec2d> curve_;
    std::vector<double> along_;
};

// Points between A and B, evenly spaced along the curve.
std::vector<PGVec3d> profilePoints(const PGVec3d& corner, const PGVec3d& a, const PGVec3d& b, uint32_t segments, double profile, bool conic) {
    const BevelCurve curve(corner, a, b, segments, profile, conic);
    std::vector<PGVec3d> out;
    for (uint32_t s = 1; s < segments; ++s) out.push_back(curve.at(double(s) / segments));
    return out;
}

// The surface inside a corner where three or more rounded edges meet. Side j runs
// from places[j] to places[j + 1] around the edge that passes through crests[j].
class BevelCorner {
public:
    BevelCorner(const PGVec3d& apex, std::vector<PGVec3d> places, const std::vector<PGVec3d>& crests, uint32_t segments, double profile)
        : apex_(apex), places_(std::move(places)), bulge_(2 * std::sqrt(profile) - 1), segments_(segments),
          even_({1, 1, 0}, {1, 0, 0}, {0, 1, 0}, segments, profile, false) {
        for (size_t j = 0; j < places_.size(); ++j) {
            sides_.emplace_back(crests[j], places_[j], places_[(j + 1) % places_.size()], segments, profile, false);
            along_.push_back(sub(apex, crests[j]));
            const double size = length(along_.back());
            sound_ &= size > 1e-9;
            if (size > 0) along_.back() = mul(along_.back(), 1 / size);
        }
    }

    // The strips run on until they meet, in creases that end in one sharp point.
    // Crease j starts at places[j]. A place on it has a share `t` of side j, up to
    // middle(j), and a share of the side before it, which pairs with `t`.
    // With `exact` the strips cross where they really do, which very uneven widths may not allow.
    bool preparePoint(bool exact) {
        const size_t n = places_.size();
        if (!sound_) return false;
        exact_ = false;
        middles_.assign(n, 0.5);
        tip_ = {0, 0, 0};
        double miss = 0;
        for (size_t j = 0; j < n; ++j) {
            const size_t before = (j + n - 1) % n;
            const auto across = cross(along_[before], along_[j]);
            if (!(length(across) > 0.05)) return false;
            for (int i = 1; i <= 8; ++i) miss = std::max(miss, std::abs(dot(across, sub(strip(before, 1 - i / 16.0), strip(j, i / 16.0)))));
            tip_ = add(tip_, mul(meet(j, 0.5, 0.5), 1.0 / n));
        }
        // Edges of different widths cross at other shares. Three strips still share one point.
        if (exact && n == 3 && miss > 1e-6 * dist(places_[0], places_[1])) {
            exact_ = true;
            // Along the line at `t` on side 0, how much sooner it meets side 2 than side 1.
            auto lead = [&](double t) {
                const auto from = strip(0, t);
                return dot(along_[0], sub(meet(0, paired(0, t), t), from)) - dot(along_[0], sub(meet(1, t, unpaired(1, t)), from));
            };
            double a = 0, b = 1;
            if (!(lead(a) < 0) || !(lead(b) > 0)) return false;
            for (int i = 0; i < 50; ++i) (lead((a + b) / 2) < 0 ? a : b) = (a + b) / 2;
            const double t = (a + b) / 2;
            middles_ = {t, unpaired(1, t), paired(0, t)};
            tip_ = meet(0, middles_[2], t);
            for (double m : middles_) if (!(m > 0.02 && m < 0.98)) return false;
            if (dist(tip_, meet(2, middles_[1], middles_[2])) > 1e-4 * dist(places_[0], places_[1])) return false;
        }
        return isFinite(tip_);
    }
    PGVec3d tip() const { return tip_; }
    bool isExact() const { return exact_; }
    double middle(size_t j) const { return middles_[j]; }
    PGVec3d crease(size_t j, double t) const {
        if (exact_) return meet(j, paired(j, t), t);
        return add(meet(j, 1 - t, t), mul(sub(tip_, meet(j, 0.5, 0.5)), 4 * t * t));
    }
    // The share of the side before crease j for `t` on side j, and the way back.
    double paired(size_t j, double t) const {
        if (!exact_) return 1 - t;
        const size_t before = (j + places_.size() - 1) % places_.size();
        return level(before, cross(along_[before], along_[j]), strip(j, t), 1, 0);
    }
    double unpaired(size_t j, double s) const {
        if (!exact_) return 1 - s;
        const size_t before = (j + places_.size() - 1) % places_.size();
        return level(j, cross(along_[before], along_[j]), strip(before, s), 0, 1);
    }
    // Where the line that starts at `t` on side j reaches the plane `up` at `level`.
    bool reach(size_t j, double t, const PGVec3d& up, double level, PGVec3d& place) const {
        const auto base = strip(j, t);
        const double climb = dot(up, along_[j]), way = (level - dot(up, base)) / climb;
        place = add(base, mul(along_[j], way));
        return climb > 0.05 && way > 0;
    }

    // One plane across the pointed corner, just beyond the middles of the curves.
    // `cuts` receives where it crosses each crease.
    bool cut(PGVec3d& up, double& level, std::vector<double>& cuts) const {
        up = computeNewellNormal(places_);
        if (dot(up, sub(apex_, places_[0])) < 0) up = mul(up, -1);
        double low = -std::numeric_limits<double>::infinity();
        for (size_t j = 0; j < sides_.size(); ++j) for (uint32_t c = exact_ ? 0 : segments_; c <= (exact_ ? 2 * segments_ : segments_); ++c) low = std::max(low, dot(up, strip(j, 0.5 * c / segments_)));
        const double room = dot(up, tip_) - low;
        if (!(room > 0)) return false;
        level = low + 0.15 * std::min(1.0, 4 * bulge_) * room;
        for (size_t j = 0; j < places_.size(); ++j) {
            double a = middles_[j], b = 0; // above the plane, below it
            if (!(dot(up, places_[j]) < level)) return false;
            for (int i = 0; i < 50; ++i) (dot(up, crease(j, (a + b) / 2)) > level ? a : b) = (a + b) / 2;
            cuts[j] = (a + b) / 2;
        }
        return true;
    }

    // The surface of a corner of three edges is part of one superellipsoid, which is
    // a sphere for a round profile.
    bool prepareRound() {
        if (places_.size() != 3) return false;
        power_ = -std::log(2.0) / std::log(0.5 * (1 + bulge_));
        middle_ = mul(sub(add(add(places_[0], places_[1]), places_[2]), apex_), 0.5);
        for (size_t i = 0; i < 3; ++i) axes_[i] = sub(places_[i], middle_);
        const double volume = dot(axes_[0], cross(axes_[1], axes_[2])), size = length(axes_[0]) * length(axes_[1]) * length(axes_[2]);
        for (size_t j = 0; j < 3; ++j) for (uint32_t c = 0; c < segments_; ++c) {
            const auto from = sides_[j].at(double(c) / segments_);
            const auto up = normalize(cross(sub(sides_[j].at(double(c + 1) / segments_), from), along_[j]));
            if (isFinite(up) && length(up) > 0.5) lids_.push_back({up, dot(up, from)});
        }
        // Nearly flat corners have no such middle.
        return size > 0 && std::abs(volume) > 0.05 * size;
    }
    PGVec3d round(const std::array<double, 3>& share) const {
        std::array<double, 3> way;
        double most = 0, whole = 0;
        for (size_t i = 0; i < 3; ++i) most = std::max(most, way[i] = even_.shares(share[i]).y);
        for (double& w : way) whole += std::pow(w /= most, power_);
        auto result = middle_;
        for (size_t i = 0; i < 3; ++i) result = add(result, mul(axes_[i], way[i] * std::pow(whole, -1 / power_)));
        // Edges of different angles or widths have curves of their own.
        for (size_t i = 0; i < 3; ++i) {
            const size_t next = (i + 1) % 3;
            const double both = share[i] + share[next];
            if (!(both > 1e-12)) continue;
            const double at = share[next] / both;
            const auto [x, y] = even_.shares(at);
            const auto own = sub(sides_[i].at(at), add(middle_, add(mul(axes_[i], x), mul(axes_[next], y))));
            result = add(result, mul(own, both * both));
        }
        // The flat faces of the strips lie a little below a square curve, and the
        // corner stays below them.
        if (bulge_ > 0) {
            double scale = 1;
            for (const auto& [up, level] : lids_) {
                const double height = dot(up, sub(result, middle_)), most = level - dot(up, middle_);
                if (most > 0 && height * scale > most) scale = most / height;
            }
            result = lerp(middle_, result, scale);
        }
        return result;
    }

private:
    // On the flat faces of the strip, which only touch the curve.
    PGVec3d strip(size_t j, double t) const {
        const double at = std::clamp(t, 0.0, 1.0) * segments_, from = std::min(std::floor(at + 1e-9), segments_ - 1.0);
        return lerp(sides_[j].at(from / segments_), sides_[j].at((from + 1) / segments_), std::max(0.0, at - from));
    }
    // The share of side j, from `a` toward `b`, that is as far along `up` as `goal`.
    double level(size_t j, const PGVec3d& up, const PGVec3d& goal, double a, double b) const {
        const double want = dot(up, goal), way = dot(up, strip(j, b)) > dot(up, strip(j, a)) ? 1 : -1;
        for (int i = 0; i < 50; ++i) (way * (dot(up, strip(j, (a + b) / 2)) - want) < 0 ? a : b) = (a + b) / 2;
        return (a + b) / 2;
    }
    // Where the line at `s` on the strip before places[j] crosses the one at `t` on the strip after it.
    PGVec3d meet(size_t j, double s, double t) const {
        const size_t n = places_.size(), before = (j + n - 1) % n;
        const auto p = strip(before, s), q = strip(j, t);
        const auto &d = along_[before], &e = along_[j];
        const auto gap = sub(q, p);
        const double turn = dot(d, e), rest = 1 - turn * turn;
        const double u = (dot(gap, d) - dot(gap, e) * turn) / rest, v = (dot(gap, d) * turn - dot(gap, e)) / rest;
        return lerp(add(p, mul(d, u)), add(q, mul(e, v)), 0.5);
    }
    PGVec3d apex_;
    std::vector<PGVec3d> places_;
    double bulge_, power_ = 2;
    uint32_t segments_;
    bool sound_ = true, exact_ = false;
    std::vector<double> middles_;
    BevelCurve even_;
    std::vector<BevelCurve> sides_;
    std::vector<PGVec3d> along_;
    PGVec3d tip_{0, 0, 0}, middle_{0, 0, 0};
    std::array<PGVec3d, 3> axes_{};
    std::vector<std::pair<PGVec3d, double>> lids_;
};

// Keeps textures and colors in place around a bevel. Strips blend between the
// faces beside them, or unfold from the first one where a seam runs along the edge.
struct BevelCarry {
    const PGMeshOpaque& mesh;
    const std::unordered_map<uint64_t, PGVec3d>& at;

    bool same(uint32_t a, uint32_t b) const {
        auto equal = [](const PGVec2f& u, const PGVec2f& v) { return std::abs(u.x - v.x) + std::abs(u.y - v.y) < 1e-6f; };
        if (!equal(mesh.corners[a].uv, mesh.corners[b].uv)) return false;
        if (mesh.layers) for (const auto& map : mesh.layers->uv.maps) if (map.data && !equal(map.data->uv[a], map.data->uv[b])) return false;
        return true;
    }
    // A corner between two bevels can slide past the edge of its own face.
    Mix on(uint32_t fi, uint64_t vertex) const { return sampleFace(mesh, fi, at.at(vertex), true); }

    // `a` and `b` run from the first face to the second at the ends of the edge.
    std::vector<std::pair<uint64_t, Mix>> strip(uint32_t ei, const std::vector<uint64_t>& a, const std::vector<uint64_t>& b) const {
        const uint32_t c0 = mesh.edgeCorners[ei][0], c1 = mesh.edgeCorners[ei][1];
        const uint32_t f0 = mesh.cornerFace[c0], f1 = mesh.cornerFace[c1];
        const bool joined = same(c0, mesh.cornerNext[c1]) && same(mesh.cornerNext[c0], c1);
        const auto way = sub(mesh.vertices[mesh.cornerVert[mesh.cornerNext[c0]]].position, mesh.vertices[mesh.cornerVert[c0]].position);
        const auto up = computeNewellNormal(facePoints(mesh, f0));
        const auto outward = normalize(cross(way, up));
        const bool flat = dot(up, computeNewellNormal(facePoints(mesh, f1))) > 1 - 1e-9;
        std::vector<std::pair<uint64_t, Mix>> out;
        for (const auto* arc : {&a, &b}) {
            const auto first = on(f0, arc->front()), last = on(f1, arc->back());
            double run = 0, whole = 0;
            for (size_t s = 1; s < arc->size(); ++s) whole += dist(at.at((*arc)[s - 1]), at.at((*arc)[s]));
            for (size_t s = 0; s < arc->size(); ++s) {
                if (s) run += dist(at.at((*arc)[s - 1]), at.at((*arc)[s]));
                const double part = whole > 0 ? run / whole : double(s) / double(arc->size() - 1);
                const auto& p = at.at((*arc)[s]);
                out.push_back({(*arc)[s], joined && flat ? Mix::lerp(sampleFace(mesh, f0, p, true), sampleFace(mesh, f1, p, true), part)
                    : joined ? Mix::lerp(first, last, part)
                    : s == 0 ? first : sampleFace(mesh, f0, add(at.at(arc->front()), mul(outward, run)), true)});
            }
        }
        return out;
    }
};

PGStatus bevelAttempt(
    PGMeshRef mesh,
    const uint64_t* edgeIDs,
    size_t edgeCount,
    double width,
    uint32_t segments,
    const BevelShape& shape,
    bool strict,
    BevelProbe& probe,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
) {
    try {
        DiagBuilder db;
        RemapBuilder remap;
        remap.discardedSplitNormals = meshHasSplitNormals(*mesh);

        std::unordered_set<uint32_t> bevelEdges;
        for (size_t i = 0; i < edgeCount && !shape.vertices; ++i) {
            auto eit = mesh->edgeIndex.find(edgeIDs[i]);
            if (eit == mesh->edgeIndex.end()) {
                db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_EDGE, edgeIDs[i], "The selected edge is not there any more. Select it again.");
                db.flush(outDiagnostics);
                return PG_ERR_INVALID_ARGUMENT;
            }
            uint32_t ei = eit->second;
            if (mesh->edgeCorners[ei].size() != 2 || mesh->cornerTwin[mesh->edgeCorners[ei][0]] == kInvalidIdx) {
                db.add(PG_ERR_UNSUPPORTED_JUNCTION, PG_DOMAIN_EDGE, edgeIDs[i], "Only an edge between two faces can be beveled. Leave open border edges out of the selection");
                db.flush(outDiagnostics);
                return PG_ERR_UNSUPPORTED_JUNCTION;
            }
            bevelEdges.insert(ei);
        }

        // Count beveled edges incident to each vertex & validate junction degrees
        std::unordered_map<uint32_t, std::vector<uint32_t>> vertBevelEdges;
        for (uint32_t ei : bevelEdges) {
            const auto& e = mesh->edges[ei];
            vertBevelEdges[mesh->vertIndex.at(e.v0)].push_back(ei);
            vertBevelEdges[mesh->vertIndex.at(e.v1)].push_back(ei);
        }
        if (shape.vertices) for (size_t i = 0; i < edgeCount; ++i) {
            const auto found = mesh->vertIndex.find(edgeIDs[i]);
            if (found == mesh->vertIndex.end() || mesh->vertexCorners[found->second].empty()) {
                db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_VERTEX, edgeIDs[i], found == mesh->vertIndex.end() ? "The selected vertex is not there any more. Select it again." : "This vertex has no faces to bevel");
                db.flush(outDiagnostics);
                return PG_ERR_INVALID_ARGUMENT;
            }
            vertBevelEdges[found->second] = {};
        }

        // Corners of four or more beveled edges and corners on an open border
        // use a stricter width limit than the original one to three edge corners.
        const bool custom = shape.custom(segments), square = shape.profile > 0.9999 && segments > 1;
        bool extended = custom || shape.weighted;
        std::unordered_set<uint32_t> borderVerts;
        for (const auto& [vi, bList] : vertBevelEdges) {
            if (bList.size() > 3) extended = true;
            for (uint32_t ei : mesh->vertexEdges[vi]) {
                const auto uses = mesh->edgeCorners[ei].size();
                if (uses == 2) continue;
                if (uses != 1) {
                    db.add(PG_ERR_UNSUPPORTED_JUNCTION, PG_DOMAIN_VERTEX, mesh->vertices[vi].id,
                           "A loose edge meets the bevel at this vertex. Delete the loose edge first");
                    db.flush(outDiagnostics);
                    return PG_ERR_UNSUPPORTED_JUNCTION;
                }
                borderVerts.insert(vi);
                extended = true;
            }
        }
        strict |= extended;

        // Compute circular ordered fan of corners around each touched vertex
        // Walking around v: start at outgoing corner c (v -> nextV), twin(c) enters v from nextV,
        // prev(twin(c)) is the next outgoing corner from v!
        auto getVertexFan = [&](uint32_t vi) -> std::vector<uint32_t> {
            std::vector<uint32_t> fan;
            if (mesh->vertexCorners[vi].empty()) return fan;
            uint32_t startC = mesh->vertexCorners[vi][0];
            // On an open border, start at the corner that follows the border.
            for (uint32_t c : mesh->vertexCorners[vi]) {
                if (mesh->cornerTwin[mesh->cornerPrev[c]] == kInvalidIdx) startC = c;
            }
            uint32_t curC = startC;
            size_t guard = mesh->vertexCorners[vi].size() + 2;
            do {
                fan.push_back(curC);
                uint32_t tw = mesh->cornerTwin[curC];
                if (tw == kInvalidIdx) break;
                curC = mesh->cornerNext[tw]; //Wait: curC is v -> u; tw is u -> v; next(tw) is outgoing from v!
            } while (curC != startC && guard-- > 0);
            return fan;
        };

        // Collision bound check: compute maxFeasibleWidth across all edges along which vertices will slide
        double maxFeasible = std::numeric_limits<double>::infinity();
        std::unordered_map<uint32_t, int> edgeSlideCount; // how many ends of edge ei get slid along ei

        for (const auto& [vi, bList] : vertBevelEdges) {
            for (uint32_t ei : mesh->vertexEdges[vi]) {
                if (bevelEdges.count(ei)) {
                    // Beveled edge itself shrinks if its endpoint has >=2 beveled edges
                    if (bList.size() >= 2) edgeSlideCount[ei]++;
                } else {
                    // Unbeveled edge incident to beveled vertex slides along ei
                    edgeSlideCount[ei]++;
                }
            }
        }
        for (const auto& [ei, cnt] : edgeSlideCount) {
            double len = pg_mesh_edge_length(mesh, mesh->edges[ei].id);
            double limit = (cnt >= 2) ? (len * 0.48) : (len * 0.90);
            maxFeasible = std::min(maxFeasible, limit);
            if (maxFeasible == limit) probe.element = mesh->edges[ei].id;
        }
        // Also ensure beveled edges themselves don't collapse if both ends miter
        for (uint32_t ei : bevelEdges) {
            double len = pg_mesh_edge_length(mesh, mesh->edges[ei].id);
            const auto& e = mesh->edges[ei];
            size_t d0 = vertBevelEdges[mesh->vertIndex.at(e.v0)].size();
            size_t d1 = vertBevelEdges[mesh->vertIndex.at(e.v1)].size();
            const double before = maxFeasible;
            if (d0 >= 2 && d1 >= 2) maxFeasible = std::min(maxFeasible, len * 0.48);
            else if (d0 >= 2 || d1 >= 2) maxFeasible = std::min(maxFeasible, len * 0.90);
            if (maxFeasible < before) probe.element = e.id;
        }

        if (!std::isfinite(maxFeasible)) maxFeasible = 0.0;
        if (!extended) {
            remap.maxFeasibleWidth = probe.limit = maxFeasible;
            if (width > maxFeasible) {
                probe.tooWide = true;
                return PG_ERR_COLLISION;
            }
        }

        // Partition fan around each touched vertex into sectors separated by beveled edges!
        // For each corner c = (face fi, vertex vi), assign a new vertex ID for its sector.
        // Key: (faceIdx, vertIdx) -> newVertID (or for 1-bevel-edge opposite face, ordered list of verts replacing v).
        uint64_t nextID = mesh->nextID;
        std::vector<PGVertexRecord> newVerts = mesh->vertices;
        std::unordered_map<uint64_t, PGVec3d> vertPosMap;
        for (const auto& v : mesh->vertices) vertPosMap[v.id] = v.position;

        uint64_t workingOn = 0; // the vertex that is being replaced
        auto createVert = [&](const PGVec3d& p, float mask) -> uint64_t {
            uint64_t nid = nextID++;
            newVerts.push_back({nid, p, mask});
            vertPosMap[nid] = p;
            remap.createdVertices.push_back(nid);
            if (shape.sources) shape.sources->push_back({nid, workingOn, 1.0});
            return nid;
        };

        // Precompute face normals
        std::vector<PGVec3d> faceNormals(mesh->faces.size());
        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
            faceNormals[fi] = pg_mesh_face_normal(mesh, mesh->faces[fi].id);
        }

        // A planar sector may span several triangles after a Boolean. Its two boundary
        // edges determine the miter, regardless of the intervening triangulation.
        // The width at the edge that leaves a corner.
        auto widthAt = [&](uint32_t corner) {
            if (shape.shares) {
                const auto share = shape.shares->find(mesh->corners[corner].edgeID);
                return share == shape.shares->end() ? 0 : width * double(share->second);
            }
            return shape.weighted ? width * double(bevelWeight(mesh->edges[mesh->edgeIndex.at(mesh->corners[corner].edgeID)].flags)) : width;
        };
        auto computeCornerOffset = [&](uint32_t fi, uint32_t ci, bool prevBeveled, bool outBeveled,
                                       uint32_t lastCorner = kInvalidIdx) -> PGVec3d {
            uint32_t vi = mesh->cornerVert[ci];
            PGVec3d p = mesh->vertices[vi].position;
            uint32_t nextC = mesh->cornerNext[lastCorner == kInvalidIdx ? ci : lastCorner];
            uint32_t prevC = mesh->cornerPrev[ci];
            PGVec3d dOut = normalize(sub(mesh->vertices[mesh->cornerVert[nextC]].position, p));
            PGVec3d dPrev = normalize(sub(mesh->vertices[mesh->cornerVert[prevC]].position, p));

            if (prevBeveled && outBeveled) {
                const auto fn = faceNormals[fi];
                const auto nOut = normalize(cross(fn, dOut));
                const auto nPrev = normalize(cross(dPrev, fn));
                // Project the displacement onto each inward normal to get exactly width.
                // At a straight split (opposite edge directions) both normals coincide.
                const double denominator = 1.0 + dot(nPrev, nOut);
                if (shape.weighted) {
                    // Keep each edge at its own distance, or use the middle one
                    // where two edges run nearly straight on.
                    const double turn = dot(nPrev, nOut), wPrev = widthAt(prevC), wOut = widthAt(lastCorner == kInvalidIdx ? ci : lastCorner), rest = 1 - turn * turn;
                    if (rest > 0.03) return add(p, add(mul(nPrev, (wPrev - turn * wOut) / rest), mul(nOut, (wOut - turn * wPrev) / rest)));
                    const double middle = 0.5 * (wPrev + wOut);
                    return denominator > 1e-8 ? add(p, mul(add(nPrev, nOut), middle / denominator)) : add(p, mul(normalize(add(dOut, dPrev)), middle));
                }
                if (denominator > 1e-8)
                    return add(p, mul(add(nPrev, nOut), width / denominator));
                return add(p, mul(normalize(add(dOut, dPrev)), width));
            } else if (outBeveled) {
                // Slide along prev edge by width
                return add(p, mul(dPrev, widthAt(lastCorner == kInvalidIdx ? ci : lastCorner)));
            } else if (prevBeveled) {
                // Slide along out edge by width
                return add(p, mul(dOut, widthAt(prevC)));
            }
            return p;
        };

        // For each corner ci of the mesh, store the list of vertex IDs that replace ci in its face!
        // Usually 1 vertex ID; for an unbeveled face touching a degree-1 beveled vertex, 2+ (arc) vertex IDs!
        std::vector<std::vector<uint64_t>> cornerReplacement(mesh->corners.size());
        for (uint32_t ci = 0; ci < mesh->corners.size(); ++ci) {
            cornerReplacement[ci] = {mesh->corners[ci].vertexID};
        }

        // For each beveled edge ei, track the 4 corner vertices at its two endpoints:
        // Edge ei has 2 corners: c0 (in f0, going a -> b) and c1 (in f1, going b -> a).
        // We need at vertex a: (vInF0_at_a, vInF1_at_a), and at vertex b: (vInF0_at_b, vInF1_at_b).
        // Plus for segments > 1, the subdivided arc vertices between them!
        std::unordered_map<uint64_t, uint64_t> cornerVertAtBevel; // key = (uint64_t(fi)<<32) | vi -> vertID
        auto faceVertKey = [](uint32_t fi, uint32_t vi) -> uint64_t {
            return (static_cast<uint64_t>(fi) << 32) | static_cast<uint64_t>(vi);
        };

        // Also store 3-edge corner triangles/patches to emit
        struct CornerPatch3 {
            uint32_t vi;
            std::array<uint64_t, 3> cornerVerts; // ordered CCW around vi viewed from outside
            std::array<uint32_t, 3> bevelEdgeIdx;
            uint32_t materialSlot;
            uint32_t faceFlags;
        };
        std::vector<CornerPatch3> cornerPatches3;

        // A corner of four or more beveled edges. arcs[s] runs from sector s-1 to
        // sector s, so the patch follows them backwards.
        struct CornerPatchN {
            uint32_t vi, source;
            std::vector<uint64_t> sectors;
            std::vector<std::vector<uint64_t>> arcs;
            PGVec3d facing;
            std::vector<PGVec3d> sides; // faces beside arcs[s]
            std::vector<PGVec3d> crests; // on the edge under arcs[s]
            double profile = 0.5;
            bool shallower = false; // than the chosen profile
        };
        std::vector<CornerPatchN> cornerPatchesN;
        // Two or more beveled edges at a border keep the border vertex and close
        // the gap with a fan from it to the arcs.
        struct BorderFan {
            uint64_t vertex;
            uint32_t source;
            std::vector<uint64_t> chain;
        };
        std::vector<BorderFan> borderFans, vertexGaps;
        // The part of an unselected edge that a sliding corner leaves behind.
        struct Stub { uint64_t a, b; uint32_t flags; };
        std::vector<Stub> stubs;
        std::unordered_set<uint32_t> flatEnds;
        auto edgeFlagsAt = [&](uint32_t corner) {
            return mesh->edges[mesh->edgeIndex.at(mesh->corners[corner].edgeID)].flags;
        };

        // Also store arc chains across each beveled edge at each endpoint:
        // Key: (bevelEdgeIdx, vertIdx) -> ordered vector of (segments+1) vertex IDs from c0's face to c1's face
        struct ArcKey {
            uint32_t ei;
            uint32_t vi;
            bool operator==(const ArcKey& o) const { return ei == o.ei && vi == o.vi; }
        };
        struct ArcKeyHash {
            size_t operator()(const ArcKey& k) const noexcept {
                return (static_cast<size_t>(k.ei) << 32) ^ k.vi;
            }
        };
        std::unordered_map<ArcKey, std::vector<uint64_t>, ArcKeyHash> edgeEndArcs;

        // Build circular arc points between pA and pB around original vertex pOrig
        auto makeArcPoints = [&](const PGVec3d& pOrig, const PGVec3d& pA, const PGVec3d& pB, float mask,
                                 uint64_t idA, uint64_t idB, double profile) -> std::vector<uint64_t> {
            std::vector<uint64_t> ids;
            ids.reserve(segments + 1);
            ids.push_back(idA);
            if (segments > 1 && profile != 0.5) {
                for (const auto& p : profilePoints(pOrig, pA, pB, segments, profile, shape.vertices)) ids.push_back(createVert(p, mask));
            } else if (segments > 1) {
                // Quadratic Bezier / circular blend with control point pulled toward pOrig
                // For a 90-degree fillet, circular arc weight w_mid ~ sqrt(2)/2; quadratic Bezier control = pOrig gives smooth convex curve
                for (uint32_t s = 1; s < segments; ++s) {
                    double t = static_cast<double>(s) / static_cast<double>(segments);
                    double om = 1.0 - t;
                    // Rational quadratic Bezier with weight 0.7071 for near-circular profile
                    double w0 = om * om;
                    double w1 = 2.0 * om * t * 0.70710678;
                    double w2 = t * t;
                    double invW = 1.0 / (w0 + w1 + w2);
                    PGVec3d pt = mul(add(add(mul(pA, w0), mul(pOrig, w1)), mul(pB, w2)), invW);
                    ids.push_back(createVert(pt, mask));
                }
            }
            ids.push_back(idB);
            return ids;
        };

        // Process each touched vertex
        for (const auto& [vi, bList] : vertBevelEdges) {
            auto fan = getVertexFan(vi);
            if (fan.size() != mesh->vertexCorners[vi].size() || fan.empty()) {
                db.add(PG_ERR_UNSUPPORTED_JUNCTION, PG_DOMAIN_VERTEX, mesh->vertices[vi].id, "The faces around this vertex do not connect properly. Repair the mesh first.");
                db.flush(outDiagnostics);
                return PG_ERR_UNSUPPORTED_JUNCTION;
            }
            size_t valence = fan.size();
            float vMask = mesh->vertices[vi].mask;
            PGVec3d pOrig = mesh->vertices[vi].position;
            const uint64_t vID = mesh->vertices[vi].id;
            workingOn = vID;
            auto toward = [&](uint32_t vertex) {
                return normalize(sub(mesh->vertices[mesh->cornerVert[vertex]].position, pOrig));
            };
            // Round over the beveled edge where the section crosses it, which
            // gives a true arc at corners the original profile did not cover.
            auto crest = [&](const PGVec3d& a, const PGVec3d& b, const PGVec3d& along) {
                return add(pOrig, mul(along, std::max(0.0, dot(sub(lerp(a, b, 0.5), pOrig), along))));
            };
            auto storeArc = [&](uint32_t cOut, const std::vector<uint64_t>& arc) {
                const uint32_t ei = mesh->edgeIndex.at(mesh->corners[cOut].edgeID);
                const bool forward = mesh->edgeCorners[ei][0] == cOut;
                edgeEndArcs[{ei, vi}] = forward ? arc : std::vector<uint64_t>(arc.rbegin(), arc.rend());
            };

            if (shape.vertices) {
                // One point on every edge around the vertex. Each face then runs from
                // the point on its incoming edge to the one on its outgoing edge.
                const bool open = borderVerts.count(vi) > 0;
                std::vector<uint64_t> points;
                std::vector<std::vector<uint64_t>> arcs;
                std::vector<PGVec3d> sides;
                PGVec3d facing{0, 0, 0};
                if (open) points.push_back(createVert(add(pOrig, mul(toward(mesh->cornerPrev[fan.front()]), width)), vMask));
                for (uint32_t c : fan) points.push_back(createVert(add(pOrig, mul(toward(mesh->cornerNext[c]), width)), vMask));
                // Where an open border turns, only the border itself is curved. Curves
                // between its faces as well would run into it.
                const auto turn = open ? cross(sub(vertPosMap.at(points.back()), pOrig), sub(vertPosMap.at(points.front()), pOrig)) : PGVec3d{0, 0, 0};
                const bool turned = open && valence > 1 && segments > 1 && length(turn) > 1e-6 * width * width;
                for (size_t i = 0; i < valence; ++i) {
                    const uint64_t a = points[open ? i : (i + valence - 1) % valence], b = points[open ? i + 1 : i];
                    // Two faces back to back share one curve.
                    if (!open && valence == 2 && i == 1) arcs.push_back({arcs[0].rbegin(), arcs[0].rend()});
                    else if (turned) arcs.push_back({a, b});
                    else arcs.push_back(makeArcPoints(pOrig, vertPosMap.at(a), vertPosMap.at(b), vMask, a, b, shape.profile));
                    cornerReplacement[fan[i]] = arcs[i];
                    sides.push_back(faceNormals[mesh->cornerFace[fan[i]]]);
                    facing = add(facing, sides[i]);
                }
                if (open && valence > 1) {
                    std::vector<uint64_t> chain = {points.front()};
                    for (const auto& arc : arcs) chain.insert(chain.end(), arc.begin() + 1, arc.end());
                    if (turned) {
                        const auto edge = makeArcPoints(pOrig, vertPosMap.at(points.back()), vertPosMap.at(points.front()), vMask,
                                                        points.back(), points.front(), std::max(0.25, shape.profile));
                        chain.insert(chain.end(), edge.begin() + 1, edge.end() - 1);
                    }
                    vertexGaps.push_back({vID, fan.front(), std::move(chain)});
                } else if (!open && valence > 2) {
                    cornerPatchesN.push_back({vi, fan.front(), std::move(points), std::move(arcs), normalize(facing), std::move(sides)});
                }
                continue;
            }

            // Identify indices in `fan` whose outgoing edge is beveled
            std::vector<size_t> bevPos;
            for (size_t i = 0; i < valence; ++i) {
                uint32_t ei = mesh->edgeIndex.at(mesh->corners[fan[i]].edgeID);
                if (bevelEdges.count(ei)) bevPos.push_back(i);
            }
            if (bevPos.size() != bList.size()) {
                db.add(PG_ERR_UNSUPPORTED_JUNCTION, PG_DOMAIN_VERTEX, mesh->vertices[vi].id, "The faces around this vertex do not connect properly. Repair the mesh first.");
                db.flush(outDiagnostics);
                return PG_ERR_UNSUPPORTED_JUNCTION;
            }

            auto sectorPosition = [&](const std::vector<uint32_t>& secCorners) {
                const uint32_t first = secCorners.front(), last = secCorners.back();
                const uint32_t face = mesh->cornerFace[first];
                const bool planar = std::all_of(secCorners.begin(), secCorners.end(), [&](uint32_t c) {
                    return dot(faceNormals[face], faceNormals[mesh->cornerFace[c]]) >= 1.0 - 1e-10;
                });
                if (planar) return computeCornerOffset(face, first, true, true, last);
                // The two planes meet along the intervening unselected edge.
                if (secCorners.size() == 2 && !shape.weighted) return computeCornerOffset(face, first, true, false);
                return lerp(computeCornerOffset(face, first, true, false),
                            computeCornerOffset(mesh->cornerFace[last], last, false, true), 0.5);
            };

            if (borderVerts.count(vi)) {
                // The end sectors slide along the border, far enough to keep the
                // strip `width` away from the beveled edge.
                auto widthOf = [&](uint32_t end) { return widthAt(mesh->cornerPrev[end]); };
                auto alongBorder = [&](uint32_t end, uint32_t beveled) {
                    const auto border = toward(end), edge = toward(beveled);
                    return add(pOrig, mul(border, widthOf(beveled) / std::max(0.25, length(cross(border, edge)))));
                };
                const size_t count = bevPos.size();
                std::vector<uint64_t> ids;
                std::vector<PGVec3d> places;
                for (size_t s = 0; s <= count; ++s) {
                    const size_t from = s == 0 ? 0 : bevPos[s - 1] + 1, to = s == count ? valence - 1 : bevPos[s];
                    const std::vector<uint32_t> sector(fan.begin() + from, fan.begin() + to + 1);
                    PGVec3d place;
                    if (s == 0) place = alongBorder(mesh->cornerPrev[fan.front()], mesh->cornerNext[fan[bevPos.front()]]);
                    else if (s == count) place = alongBorder(mesh->cornerNext[fan.back()], mesh->cornerNext[fan[bevPos.back()]]);
                    else place = sectorPosition(sector);
                    places.push_back(place);
                    ids.push_back(createVert(place, vMask));
                    for (uint32_t c : sector) cornerReplacement[c] = {ids.back()};
                }
                BorderFan cap{vID, fan.front(), {ids.front()}};
                for (size_t s = 0; s < count; ++s) {
                    const uint32_t cOut = fan[bevPos[s]];
                    // With one beveled edge the arc is the new border, so a
                    // straight border stays straight.
                    const auto control = count == 1 ? pOrig : crest(places[s], places[s + 1], toward(mesh->cornerNext[cOut]));
                    const auto arc = makeArcPoints(control, places[s], places[s + 1], vMask, ids[s], ids[s + 1], shape.profile);
                    cap.chain.insert(cap.chain.end(), arc.begin() + 1, arc.end());
                    storeArc(cOut, arc);
                }
                if (count > 1) {
                    stubs.push_back({ids.front(), vID, edgeFlagsAt(mesh->cornerPrev[fan.front()])});
                    stubs.push_back({ids.back(), vID, edgeFlagsAt(fan.back())});
                    borderFans.push_back(std::move(cap));
                }
                continue;
            }

            if (bevPos.size() == 1) {
                // Single beveled edge at vi: fan[b0] is outgoing along beveled edge!
                // Wait: face of fan[b0] has beveled edge as OUTGOING; face of fan[(b0+valence-1)%valence] has beveled edge as PREV!
                // Let's double check!
                // In getVertexFan: curC is outgoing (v -> u). twin(curC) is (u -> v). next(twin(curC)) is outgoing (v -> w) in twin's face!
                // So in twin's face (which is fan[(i+1)%valence]), the PREV edge of fan[(i+1)%valence] IS twin(curC) = the same edge as fan[i]!
                size_t b0 = bevPos[0];
                uint32_t cOut = fan[b0];
                uint32_t fOut = mesh->cornerFace[cOut];
                uint32_t cIn = fan[(b0 + 1) % valence];
                uint32_t fIn = mesh->cornerFace[cIn];
                uint32_t bEi = mesh->edgeIndex.at(mesh->corners[cOut].edgeID);

                PGVec3d pOut = computeCornerOffset(fOut, cOut, false, true);
                PGVec3d pIn  = computeCornerOffset(fIn, cIn, true, false);
                uint64_t idOut = createVert(pOut, vMask);
                uint64_t idIn  = createVert(pIn, vMask);

                cornerReplacement[cOut] = {idOut};
                cornerReplacement[cIn]  = {idIn};
                cornerVertAtBevel[faceVertKey(fOut, vi)] = idOut;
                cornerVertAtBevel[faceVertKey(fIn, vi)]  = idIn;

                // Where the edge ends against a straight run of edges, a cap from
                // the vertex would have no area. The arc then runs through it.
                const auto run = sub(pIn, pOut);
                // The same goes for a square profile, which leads to the vertex.
                const bool straight = valence > 3 && (square || (dot(sub(pOrig, pOut), run) > 0 && dot(sub(pIn, pOrig), run) > 0 &&
                    length(cross(sub(pOrig, pOut), run)) <= 1e-7 * lengthSq(run)));
                // Create arc from idOut -> idIn (matches cOut's face -> cIn's face)
                std::vector<uint64_t> arc;
                if (straight) {
                    flatEnds.insert(vi);
                    const uint32_t middle = segments / 2;
                    arc.push_back(idOut);
                    for (uint32_t s = 1; s < segments; ++s) {
                        arc.push_back(s == middle ? vID : createVert(s < middle ? lerp(pOut, pOrig, double(s) / middle)
                            : lerp(pOrig, pIn, double(s - middle) / (segments - middle)), vMask));
                    }
                    arc.push_back(idIn);
                } else {
                    arc = makeArcPoints(pOrig, pOut, pIn, vMask, idOut, idIn, shape.profile);
                }

                // Store arc oriented from edgeCorners[bEi][0]'s face to edgeCorners[bEi][1]'s face
                uint32_t f0 = mesh->cornerFace[mesh->edgeCorners[bEi][0]];
                if (f0 == fOut) {
                    edgeEndArcs[{bEi, vi}] = arc;
                } else {
                    std::vector<uint64_t> rev(arc.rbegin(), arc.rend());
                    edgeEndArcs[{bEi, vi}] = std::move(rev);
                }

                // Remaining faces in fan between cIn and cOut:
                if (valence == 3) {
                    // Single opposite face fan[(b0+2)%3] connects pIn -> pOut!
                    uint32_t cOpp = fan[(b0 + 2) % valence];
                    // In cOpp, prev edge is shared with fIn (at idIn) and outgoing edge is shared with fOut (at idOut)!
                    // Wait: fan[b0+1] = cIn (outgoing edge is shared with fan[b0+2] = cOpp's prev edge!).
                    // So cOpp enters at idIn and leaves at idOut -> replace cOpp with reversed arc (idIn -> idOut)!
                    std::vector<uint64_t> oppArc(arc.rbegin(), arc.rend());
                    cornerReplacement[cOpp] = std::move(oppArc);
                } else {
                    // Valence >= 4 with 1 beveled edge: keep original vertex v for non-adjacent faces and cap with triangle(s)
                    // Wait: to keep manifold without valence-4 ambiguity, reject valence > 3 for single-edge terminal or fan-cap:
                    // Actually, fan[(b0+1)%v] (fIn) slid along edge e_in to idIn, which is shared with fan[(b0+2)%v]!
                    // And fan[b0] (fOut) slid along edge e_out to idOut, which is shared with fan[(b0+v-1)%v]!
                    // So fan[(b0+2)%v] gets {idIn, origV}, fan[(b0+v-1)%v] gets {origV, idOut}, and we cap with a triangle fan from origV to arc!
                    // That's 100% manifold for ANY valence >= 4!
                    uint32_t cAfterIn = fan[(b0 + 2) % valence];
                    uint32_t cBeforeOut = fan[(b0 + valence - 1) % valence];
                    cornerReplacement[cAfterIn] = {idIn, mesh->vertices[vi].id};
                    cornerReplacement[cBeforeOut] = {mesh->vertices[vi].id, idOut};
                    if (straight) {
                        cornerReplacement[cAfterIn].assign(arc.rbegin(), arc.rend() - std::max(1u, segments / 2));
                        if (segments == 1) cornerReplacement[cAfterIn] = {idIn, vID};
                        cornerReplacement[cBeforeOut].assign(arc.rend() - segments / 2 - 1, arc.rend());
                        if (segments == 1) cornerReplacement[cBeforeOut] = {vID, idOut};
                    }
                    for (auto [corner, flags] : {std::pair(cAfterIn, edgeFlagsAt(cIn)), std::pair(cBeforeOut, edgeFlagsAt(cBeforeOut))}) {
                        const auto& along = cornerReplacement[corner];
                        for (size_t k = 0; k + 1 < along.size(); ++k) stubs.push_back({along[k], along[k + 1], flags});
                    }
                    // Emit cap triangles (origV, arc[s+1], arc[s]) -> stored in cornerPatches via special list?
                    // Even simpler: keep origV and directly add fan triangles below!
                    // Actually let's handle it cleanly by recording a mini fan-cap struct!
                }
            } else {
                // 2 or 3 beveled edges!
                // Split the circular fan into S = bevPos.size() sectors:
                // Sector s consists of fan indices: (bevPos[s] + 1) .. bevPos[(s + 1) % S] (mod valence)
                size_t numSectors = bevPos.size();
                std::vector<uint64_t> sectorVert(numSectors, 0);
                std::vector<PGVec3d> sectorPos(numSectors);

                for (size_t s = 0; s < numSectors; ++s) {
                    size_t startIdx = (bevPos[s] + 1) % valence;
                    size_t endIdx = bevPos[(s + 1) % numSectors];
                    std::vector<uint32_t> secCorners;
                    size_t idx = startIdx;
                    while (true) {
                        secCorners.push_back(fan[idx]);
                        if (idx == endIdx) break;
                        idx = (idx + 1) % valence;
                    }

                    const PGVec3d pos = sectorPosition(secCorners);
                    const uint64_t id = createVert(pos, vMask);
                    sectorVert[s] = id;
                    sectorPos[s] = pos;
                    for (uint32_t c : secCorners) {
                        cornerReplacement[c] = {id};
                        cornerVertAtBevel[faceVertKey(mesh->cornerFace[c], vi)] = id;
                    }
                }

                // Three-edge corners keep their first patch in selections that were
                // always supported. That patch can overlap itself on a flat sheet.
                const bool rounded = numSectors > 3 || ((extended || shape.carry) && numSectors == 3);
                std::vector<std::vector<uint64_t>> cornerArcs;
                std::vector<PGVec3d> crests;
                std::vector<PGVec3d> arcSides;
                PGVec3d cornerFacing{0, 0, 0};
                for (uint32_t c : fan) cornerFacing = add(cornerFacing, faceNormals[mesh->cornerFace[c]]);
                cornerFacing = normalize(cornerFacing);
                // Fully hollow strips would all meet in one point at a corner of a box, and
                // sooner at a sharper one. Past that point the corner would fold.
                double cornerProfile = rounded ? std::max(0.01, shape.profile) : shape.profile;
                bool shallower = false;
                if (rounded && shape.carry && segments > 1 && shape.profile < 0.25) {
                    auto profileOf = [](double bulge) { return 0.25 * (1 + bulge) * (1 + bulge); };
                    auto fits = [&](double bulge) {
                        std::vector<PGVec3d> outline;
                        for (size_t s = 0; s < numSectors; ++s) {
                            const auto &a = sectorPos[(s + numSectors - 1) % numSectors], &b = sectorPos[s];
                            outline.push_back(a);
                            for (const auto& p : profilePoints(crest(a, b, toward(mesh->cornerNext[fan[bevPos[s]]])), a, b, 16, profileOf(bulge), false)) outline.push_back(p);
                        }
                        return !isPolygonSelfCrossing2D(outline, cornerFacing, 1e-9 * width) && !isPolygonSelfCrossing2D(outline, computeNewellNormal(sectorPos), 1e-9 * width);
                    };
                    double clean = 0, folded = -0.999;
                    if (fits(clean) && !fits(folded)) {
                        for (int i = 0; i < 12; ++i) { const double middle = (clean + folded) / 2; (fits(middle) ? clean : folded) = middle; }
                        // Uneven corners bend in ways that the outline does not show.
                        double shortest = std::numeric_limits<double>::infinity(), longest = 0;
                        for (size_t s = 0; s < numSectors; ++s) {
                            const double side = dist(sectorPos[s], sectorPos[(s + 1) % numSectors]);
                            shortest = std::min(shortest, side);
                            longest = std::max(longest, side);
                        }
                        const double even = longest > 0 ? shortest / longest : 1;
                        const double most = profileOf(std::max(0.8 * clean, -0.35 - 0.65 * std::clamp((even - 0.85) / 0.15, 0.0, 1.0)));
                        shallower = cornerProfile < most - 0.015; // less cannot be seen
                        cornerProfile = std::max(cornerProfile, most);
                    }
                }
                // Now build arcs across each beveled edge bevPos[s] between sector (s - 1) and sector s!
                // Note: fan[bevPos[s]] belongs to sector (s - 1), and fan[(bevPos[s] + 1) % valence] belongs to sector s!
                for (size_t s = 0; s < numSectors; ++s) {
                    uint32_t cOut = fan[bevPos[s]];
                    uint32_t fOut = mesh->cornerFace[cOut];
                    uint32_t bEi = mesh->edgeIndex.at(mesh->corners[cOut].edgeID);
                    size_t prevSec = (s + numSectors - 1) % numSectors;
                    uint64_t idA = sectorVert[prevSec];
                    uint64_t idB = sectorVert[s];

                    // For 2-edge miter, BOTH beveled edges share the EXACT same pair of sector vertices (idA, idB)!
                    // Reuse the arc vertices if the opposite edge already created them, so the two strips weld seamlessly!
                    std::vector<uint64_t> arc;
                    if (numSectors == 2 && s == 1) {
                        uint32_t prevBEi = mesh->edgeIndex.at(mesh->corners[fan[bevPos[0]]].edgeID);
                        const auto& existing = edgeEndArcs.at({prevBEi, vi});
                        // existing goes from existing[0] to existing.back(); match idA -> idB
                        if (existing.front() == idA && existing.back() == idB) {
                            arc = existing;
                        } else {
                            arc.assign(existing.rbegin(), existing.rend());
                        }
                    } else {
                        const auto control = rounded
                            ? crest(sectorPos[prevSec], sectorPos[s], toward(mesh->cornerNext[cOut])) : pOrig;
                        arc = makeArcPoints(control, sectorPos[prevSec], sectorPos[s], vMask, idA, idB, cornerProfile);
                    }
                    if (rounded) {
                        cornerArcs.push_back(arc);
                        crests.push_back(crest(sectorPos[prevSec], sectorPos[s], toward(mesh->cornerNext[cOut])));
                        arcSides.push_back(normalize(add(faceNormals[fOut], faceNormals[mesh->cornerFace[fan[(bevPos[s] + 1) % valence]]])));
                    }

                    uint32_t f0 = mesh->cornerFace[mesh->edgeCorners[bEi][0]];
                    if (f0 == fOut) {
                        edgeEndArcs[{bEi, vi}] = arc;
                    } else {
                        std::vector<uint64_t> rev(arc.rbegin(), arc.rend());
                        edgeEndArcs[{bEi, vi}] = std::move(rev);
                    }
                }

                if (rounded) {
                    cornerPatchesN.push_back({vi, mesh->vertexCorners[vi][0], sectorVert, std::move(cornerArcs), cornerFacing, std::move(arcSides), std::move(crests), cornerProfile, shallower});
                } else if (numSectors == 3) {
                    // Record 3-edge corner patch!
                    // Winding check: around vi, going from fan[i] to fan[i+1] goes in the direction of twin(cOut) = CW around vi!
                    // Let's verify on a cube corner (+1,+1,+1):
                    // Top (+Y): edge along +Z? No, Top is (7,6,2,3) -> at vertex 6 (+1,+1,+1), outgoing edge is 6->2 (-Z).
                    // Twin of 6->2 is Right (+X) face's 2->6, whose next outgoing is 6->5 (-Y).
                    // Twin of 6->5 is Front (+Z) face's 5->6, whose next outgoing is 6->7 (-X).
                    // So fan order is: Top -> Right -> Front.
                    // Viewed from (+1,+1,+1), Top=(0,1,0), Right=(1,0,0), Front=(0,0,1):
                    // (Right - Top) x (Front - Top) = (1,-1,0) x (0,-1,1) = (-1, -1, -1) = INWARD!
                    // So CCW outward order is REVERSED: (sec[0], sec[2], sec[1])!
                    // Let's also verify against bevel strip edges!
                    // Bevel strip across bevPos[s] connects fOut (sector s-1) -> fIn (sector s).
                    // Wait: let's check bevel strip winding below and orient the 3-corner patch directly opposite to the 3 strip edges!
                    uint32_t matSlot = mesh->faces[mesh->cornerFace[fan[0]]].materialSlot;
                    uint32_t fFlags = mesh->faces[mesh->cornerFace[fan[0]]].flags;
                    CornerPatch3 cp{};
                    cp.vi = vi;
                    cp.cornerVerts = {sectorVert[0], sectorVert[1], sectorVert[2]};
                    cp.bevelEdgeIdx = {
                        mesh->edgeIndex.at(mesh->corners[fan[bevPos[0]]].edgeID),
                        mesh->edgeIndex.at(mesh->corners[fan[bevPos[1]]].edgeID),
                        mesh->edgeIndex.at(mesh->corners[fan[bevPos[2]]].edgeID)
                    };
                    cp.materialSlot = matSlot;
                    cp.faceFlags = fFlags;
                    cornerPatches3.push_back(cp);
                }
            }
        }

        // Also handle single-edge terminal cap triangles when valence >= 4
        std::vector<FaceSpec> extraCapFaces;
        // Remap original face loops by corner, so coincident vertices on
        // opposite sides of a seam can carry different UVs and colors.
        std::vector<uint32_t> originalLoops;
        if (mesh->layers) originalLoops.reserve(mesh->corners.size());
        struct ColorSource { uint32_t from, to; float step; };
        const bool painted = mesh->layers && !mesh->layers->color.maps.empty();
        std::vector<ColorSource> generatedColors;
        std::vector<uint32_t> terminalColors;
        for (const auto& [vi, bList] : vertBevelEdges) {
            if (shape.vertices || bList.size() != 1 || borderVerts.count(vi) || flatEnds.count(vi)) continue;
            auto fan = getVertexFan(vi);
            if (fan.size() <= 3) continue;
            uint32_t bEi = bList[0];
            // Find which face is cOut vs cIn
            size_t b0 = 0;
            for (size_t i = 0; i < fan.size(); ++i) {
                if (mesh->edgeIndex.at(mesh->corners[fan[i]].edgeID) == bEi) { b0 = i; break; }
            }
            uint32_t cOut = fan[b0];
            uint32_t fOut = mesh->cornerFace[cOut];
            const auto& rawArc = edgeEndArcs.at({bEi, vi});
            uint32_t f0 = mesh->cornerFace[mesh->edgeCorners[bEi][0]];
            std::vector<uint64_t> arc = (f0 == fOut) ? rawArc : std::vector<uint64_t>(rawArc.rbegin(), rawArc.rend());
            // Arc runs idOut -> idIn; bevel strip end runs idIn -> idOut, so cap triangle runs (origV, arc[s], arc[s+1])!
            // Let's verify: cBeforeOut has edge origV -> idOut (so cap needs idOut -> origV? Wait: cBeforeOut runs prev->origV->idOut->next,
            // so edge in cBeforeOut is origV -> idOut. Cap needs idOut -> origV, i.e. (arc[s], arc[s+1], origV)? Wait:
            // arc[0] = idOut, arc[last] = idIn. If cap is (origV, arc[s+1], arc[s]), then edge for s=0 is arc[0]->origV = idOut->origV! YES!
            uint64_t origVID = mesh->vertices[vi].id;
            for (uint32_t s = 0; s < segments; ++s) {
                FaceSpec tf;
                tf.id = nextID++;
                probe.made[tf.id] = {PG_DOMAIN_VERTEX, origVID};
                tf.materialSlot = mesh->faces[fOut].materialSlot;
                tf.flags = mesh->faces[fOut].flags;
                tf.vertexIDs = {origVID, arc[s + 1], arc[s]};
                tf.uvs = {{0, 0}, {1, 0}, {0.5f, 1}};
                tf.cornerFlags = {PG_CORNER_UNMAPPED_UV, PG_CORNER_UNMAPPED_UV, PG_CORNER_UNMAPPED_UV};
                remap.createdFaces.push_back(tf.id);
                if (painted) terminalColors.insert(terminalColors.end(), 3, cOut);
                extraCapFaces.push_back(std::move(tf));
            }
        }

        for (const auto& fan : borderFans) {
            const auto& f = mesh->faces[mesh->cornerFace[fan.source]];
            for (size_t s = 0; s + 1 < fan.chain.size(); ++s) {
                FaceSpec tf;
                tf.id = nextID++;
                probe.made[tf.id] = {PG_DOMAIN_VERTEX, fan.vertex};
                tf.materialSlot = f.materialSlot;
                tf.flags = f.flags;
                tf.vertexIDs = {fan.vertex, fan.chain[s + 1], fan.chain[s]};
                tf.uvs = {{0, 0}, {1, 0}, {0.5f, 1}};
                tf.cornerFlags = {PG_CORNER_UNMAPPED_UV, PG_CORNER_UNMAPPED_UV, PG_CORNER_UNMAPPED_UV};
                remap.createdFaces.push_back(tf.id);
                remap.selectedResult.push_back(tf.id);
                if (painted) terminalColors.insert(terminalColors.end(), 3, fan.source);
                extraCapFaces.push_back(std::move(tf));
            }
        }

        for (const auto& gap : vertexGaps) {
            const auto& f = mesh->faces[mesh->cornerFace[gap.source]];
            FaceSpec tf;
            tf.id = nextID++;
            probe.made[tf.id] = {PG_DOMAIN_VERTEX, gap.vertex};
            tf.materialSlot = f.materialSlot;
            tf.flags = f.flags;
            tf.vertexIDs.assign(gap.chain.rbegin(), gap.chain.rend());
            tf.uvs.resize(gap.chain.size());
            tf.cornerFlags.resize(gap.chain.size());
            remap.createdFaces.push_back(tf.id);
            remap.selectedResult.push_back(tf.id);
            if (painted) terminalColors.insert(terminalColors.end(), gap.chain.size(), gap.source);
            extraCapFaces.push_back(std::move(tf));
        }

        // Every sliding corner moves in proportion to the width, so the width at
        // which a side of a face shrinks to nothing follows from this one.
        auto refuse = [&](PGDomain domain, uint64_t element) {
            probe.tooWide = true;
            probe.domain = domain;
            probe.element = element;
            return PG_ERR_COLLISION;
        };
        if (extended) {
            uint64_t tightest = 0;
            for (uint32_t c = 0; c < mesh->corners.size(); ++c) {
                const uint32_t n = mesh->cornerNext[c];
                const uint64_t a = cornerReplacement[c].back(), b = cornerReplacement[n].front();
                if (a == mesh->corners[c].vertexID && b == mesh->corners[n].vertexID) continue;
                const auto before = sub(mesh->vertices[mesh->cornerVert[n]].position, mesh->vertices[mesh->cornerVert[c]].position);
                const double whole = lengthSq(before), lost = whole - dot(before, sub(vertPosMap.at(b), vertPosMap.at(a)));
                if (lost <= 0) continue;
                const double limit = 0.999 * width * whole / lost;
                if (limit < probe.limit) {
                    probe.limit = limit;
                    tightest = mesh->corners[c].edgeID;
                }
            }
            probe.element = tightest;
            remap.maxFeasibleWidth = std::isfinite(probe.limit) ? probe.limit : 0;
            if (width > probe.limit) return refuse(PG_DOMAIN_EDGE, tightest);
        }
        auto normalOf = [&](const std::vector<uint64_t>& loop) {
            std::vector<PGVec3d> points;
            for (uint64_t id : loop) points.push_back(vertPosMap.at(id));
            return computeNewellNormal(points);
        };

        // 1. Rebuild all original faces using cornerReplacement
        auto preservedEdges = collectPreservedEdges(*mesh);
        // An unselected edge keeps its ID and marks when its ends slide.
        for (uint32_t c = 0; c < mesh->corners.size(); ++c) {
            const auto& e = mesh->edges[mesh->edgeIndex.at(mesh->corners[c].edgeID)];
            const uint64_t a = cornerReplacement[c].back(), b = cornerReplacement[mesh->cornerNext[c]].front();
            if (EdgeKey(a, b) == EdgeKey(e.v0, e.v1) || bevelEdges.count(mesh->edgeIndex.at(e.id))) continue;
            preservedEdges.erase(EdgeKey(e.v0, e.v1));
            preservedEdges[EdgeKey(a, b)] = {e.id, e.flags};
        }
        // A crease goes to both sides of the strip and a seam to the far one.
        if (shape.carry) for (uint32_t ei : bevelEdges) {
            const auto& e = mesh->edges[ei];
            const uint32_t c0 = mesh->edgeCorners[ei][0], crease = e.flags & ~kEdgeMarks;
            const auto &a = edgeEndArcs.at({ei, mesh->cornerVert[c0]}), &b = edgeEndArcs.at({ei, mesh->cornerVert[mesh->cornerNext[c0]]});
            if (crease) preservedEdges.emplace(EdgeKey(a.front(), b.front()), std::make_pair(uint64_t(0), crease));
            if (crease || (e.flags & PG_EDGE_SEAM))
                preservedEdges.emplace(EdgeKey(a.back(), b.back()), std::make_pair(uint64_t(0), crease | (e.flags & PG_EDGE_SEAM)));
        }
        for (const auto& stub : stubs) {
            if (stub.flags) preservedEdges.emplace(EdgeKey(stub.a, stub.b), std::make_pair(uint64_t(0), stub.flags));
        }
        std::vector<FaceSpec> newFaces;
        newFaces.reserve(mesh->faces.size() + bevelEdges.size() * segments + cornerPatches3.size() * segments * segments);

        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
            const auto& f = mesh->faces[fi];
            FaceSpec fs;
            fs.id = f.id;
            fs.materialSlot = f.materialSlot;
            fs.flags = f.flags;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                uint32_t ci = f.cornerStart + k;
                const auto& c = mesh->corners[ci];
                const auto& rep = cornerReplacement[ci];
                for (uint64_t vid : rep) {
                    if (mesh->layers) originalLoops.push_back(ci);
                    fs.cornerIDs.push_back(vid == rep.front() ? c.id : 0);
                    fs.vertexIDs.push_back(vid);
                    fs.uvs.push_back(c.uv);
                    fs.splitNormals.push_back({0, 0, 0});
                    fs.cornerFlags.push_back(c.flags & ~static_cast<uint32_t>(PG_CORNER_HAS_SPLIT_NORMAL));
                }
            }
            if (strict && fs.vertexIDs.size() >= 3) {
                bool moved = false;
                for (uint32_t k = 0; k < f.cornerCount && !moved; ++k) {
                    const auto& rep = cornerReplacement[f.cornerStart + k];
                    moved = rep.size() != 1 || rep[0] != mesh->corners[f.cornerStart + k].vertexID;
                }
                if (moved && !(dot(normalOf(fs.vertexIDs), faceNormals[fi]) > 1e-6)) return refuse(PG_DOMAIN_FACE, f.id);
            }
            newFaces.push_back(std::move(fs));
        }

        // 2. Emit bevel strip quads for each beveled edge
        // For beveled edge ei: c0 in f0 runs a -> b, c1 in f1 runs b -> a.
        // arcA runs from f0's vertex at a to f1's vertex at a.
        // arcB runs from f0's vertex at b to f1's vertex at b.
        // In f0, the shrunk edge runs arcA[0] -> arcB[0], so strip quad 0 MUST have edge arcB[0] -> arcA[0]!
        // In f1, the shrunk edge runs arcB[seg] -> arcA[seg], so last strip quad MUST have edge arcA[seg] -> arcB[seg]!
        // Therefore strip quad s (for s = 0..segments-1) is:
        //   (arcA[s], arcA[s+1], arcB[s+1], arcB[s]) !
        // Check: edge 3->0 is arcB[0] -> arcA[0] (opposes f0!). Edge 1->2 is arcA[seg] -> arcB[seg] (opposes f1!). EXACT!
        // Also note strip end at a has directed edge arcA[s] -> arcA[s+1] (from f0 toward f1)!
        // And strip end at b has directed edge arcB[s+1] -> arcB[s] (from f1 toward f0)!
        for (uint32_t ei : bevelEdges) {
            uint32_t c0 = mesh->edgeCorners[ei][0];
            uint32_t c1 = mesh->cornerNext[c0];
            uint32_t va = mesh->vertIndex.at(mesh->corners[c0].vertexID);
            uint32_t vb = mesh->vertIndex.at(mesh->corners[c1].vertexID);
            uint32_t f0 = mesh->cornerFace[c0];

            const auto& arcA = edgeEndArcs.at({ei, va});
            const auto& arcB = edgeEndArcs.at({ei, vb});

            for (uint32_t s = 0; s < segments; ++s) {
                FaceSpec qf;
                qf.id = nextID++;
                probe.made[qf.id] = {PG_DOMAIN_EDGE, mesh->edges[ei].id};
                qf.materialSlot = mesh->faces[f0].materialSlot;
                qf.flags = mesh->faces[f0].flags;
                qf.vertexIDs = {arcA[s], arcA[s + 1], arcB[s + 1], arcB[s]};
                float u0 = static_cast<float>(s) / static_cast<float>(segments);
                float u1 = static_cast<float>(s + 1) / static_cast<float>(segments);
                qf.uvs = {{u0, 0.0f}, {u1, 0.0f}, {u1, 1.0f}, {u0, 1.0f}};
                qf.cornerFlags = {PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE};
                if (painted) {
                    // The twin runs from B to A. Interpolate the two samples
                    // at A separately from those at B along the whole strip.
                    const uint32_t b1 = mesh->cornerTwin[c0], a1 = mesh->cornerNext[b1];
                    generatedColors.insert(generatedColors.end(), {
                        {c0, a1, float(s)}, {c0, a1, float(s+1)}, {c1, b1, float(s+1)}, {c1, b1, float(s)}
                    });
                }
                // A flat end keeps its vertex in the middle of a single strip.
                if (segments == 1) for (const bool atB : {true, false}) {
                    const uint32_t vertex = atB ? vb : va;
                    if (!flatEnds.count(vertex)) continue;
                    const size_t at = atB ? 3 : 1;
                    qf.vertexIDs.insert(qf.vertexIDs.begin() + at, mesh->vertices[vertex].id);
                    qf.uvs.insert(qf.uvs.begin() + at, PGVec2f{0.5f, atB ? 1.0f : 0.0f});
                    qf.cornerFlags.push_back(PG_CORNER_NONE);
                    if (painted) {
                        const uint32_t b1 = mesh->cornerTwin[c0];
                        generatedColors.insert(generatedColors.end() - (atB ? 1 : 4 + flatEnds.count(vb) - 1),
                                               {atB ? c1 : c0, atB ? b1 : mesh->cornerNext[b1], 0.5f});
                    }
                }
                // A strip whose ends turn against each other crosses itself as a
                // quad. Fold it along the diagonal that faces outward instead.
                if (qf.vertexIDs.size() == 4) {
                    std::vector<PGVec3d> points;
                    for (uint64_t id : qf.vertexIDs) points.push_back(vertPosMap.at(id));
                    const auto up = add(faceNormals[f0], faceNormals[mesh->cornerFace[mesh->edgeCorners[ei][1]]]);
                    size_t from = 4;
                    if (isPolygonSelfCrossing2D(points, computeNewellNormal(points), mesh->tolerance)) {
                        for (size_t d : {0, 1}) {
                            const auto across = sub(points[d + 2], points[d]);
                            if (dot(cross(sub(points[d + 1], points[d]), across), up) > 0 &&
                                dot(cross(across, sub(points[(d + 3) % 4], points[d])), up) > 0) { from = d; break; }
                        }
                    }
                    // Only a strip that was never supported is checked for folding.
                    if (from == 4 && extended && !(dot(computeNewellNormal(points), up) > 0))
                        return refuse(PG_DOMAIN_EDGE, mesh->edges[ei].id);
                    if (from < 4) {
                        const std::array<std::array<size_t, 3>, 2> halves = {{{from, from + 1, from + 2}, {from, from + 2, (from + 3) % 4}}};
                        std::vector<ColorSource> colors;
                        if (painted) {
                            colors.assign(generatedColors.end() - 4, generatedColors.end());
                            generatedColors.resize(generatedColors.size() - 4);
                        }
                        for (const auto& half : halves) {
                            FaceSpec tf;
                            tf.id = &half == &halves[0] ? qf.id : nextID++;
                            probe.made[tf.id] = {PG_DOMAIN_EDGE, mesh->edges[ei].id};
                            tf.materialSlot = qf.materialSlot;
                            tf.flags = qf.flags;
                            for (size_t k : half) {
                                tf.vertexIDs.push_back(qf.vertexIDs[k]);
                                tf.uvs.push_back(qf.uvs[k]);
                                tf.cornerFlags.push_back(PG_CORNER_NONE);
                                if (painted) generatedColors.push_back(colors[k]);
                            }
                            remap.createdFaces.push_back(tf.id);
                            remap.selectedResult.push_back(tf.id);
                            newFaces.push_back(std::move(tf));
                        }
                        continue;
                    }
                }
                remap.createdFaces.push_back(qf.id);
                remap.selectedResult.push_back(qf.id);
                newFaces.push_back(std::move(qf));
            }
        }

        // 3. Emit 3-edge corner patches!
        // At 3-edge corner vi, the 3 arcs along the 3 beveled edges form a closed triangle of (segments+1) vertices per side!
        // Let's orient each arc to oppose the adjacent bevel strip's boundary edge!
        // At vertex vi, for beveled edge bEi:
        //   If c0 of bEi starts at vi (va == vi), strip end runs arc[s] -> arc[s+1] (from f0 to f1).
        //   So the corner patch MUST run OPPOSITE: arc[s+1] -> arc[s] (from f1 to f0)!
        //   Wait: in fan order around vi, cOut (fOut, sector s-1) -> fIn (sector s).
        //   Since cOut starts at vi, strip end ALWAYS runs from sector s-1 -> sector s!
        //   Therefore, the corner patch boundary MUST run from sector s -> sector s-1!
        //   That means the 3 corner vertices in corner-patch CCW order are:
        //     C0 = sectorVert[0], C1 = sectorVert[2], C2 = sectorVert[1]!
        //   Side C0 -> C1 = sector[0] -> sector[2] (opposes bevEdge[0] which ran sector[2] -> sector[0]!).
        //   Side C1 -> C2 = sector[2] -> sector[1] (opposes bevEdge[2] which ran sector[1] -> sector[2]!).
        //   Side C2 -> C0 = sector[1] -> sector[0] (opposes bevEdge[1] which ran sector[0] -> sector[1]!).
        for (const auto& cp : cornerPatches3) {
            auto getDirectedArc = [&](uint32_t bEi, uint64_t fromV, uint64_t toV) -> std::vector<uint64_t> {
                const auto& raw = edgeEndArcs.at({bEi, cp.vi});
                if (raw.front() == fromV && raw.back() == toV) return raw;
                return std::vector<uint64_t>(raw.rbegin(), raw.rend());
            };

            workingOn = mesh->vertices[cp.vi].id;
            uint64_t c0 = cp.cornerVerts[0];
            uint64_t c1 = cp.cornerVerts[2];
            uint64_t c2 = cp.cornerVerts[1];

            if (painted) {
                // The corner patch takes its color from the same incident
                // face as its material. There are segments² triangles.
                const uint32_t source = mesh->vertexCorners[cp.vi][0];
                generatedColors.insert(generatedColors.end(), 3 * segments * segments, ColorSource{source, source, 0});
            }
            if (segments == 1) {
                FaceSpec tf;
                tf.id = nextID++;
                probe.made[tf.id] = {PG_DOMAIN_VERTEX, mesh->vertices[cp.vi].id};
                tf.materialSlot = cp.materialSlot;
                tf.flags = cp.faceFlags;
                tf.vertexIDs = {c0, c1, c2};
                tf.uvs = {{0, 0}, {1, 0}, {0.5f, 1}};
                tf.cornerFlags = {PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE};
                remap.createdFaces.push_back(tf.id);
                remap.selectedResult.push_back(tf.id);
                newFaces.push_back(std::move(tf));
            } else {
                // Triangular barycentric grid of side `segments` matching the 3 boundary arcs exactly!
                auto arc01 = getDirectedArc(cp.bevelEdgeIdx[0], c0, c1);
                auto arc12 = getDirectedArc(cp.bevelEdgeIdx[2], c1, c2);
                auto arc20 = getDirectedArc(cp.bevelEdgeIdx[1], c2, c0);

                // Grid G[row][col] for row = 0..segments, col = 0..row
                // Top apex (row=0, col=0) = c0
                // Left edge (row=r, col=0) = arc01[r] (c0 -> c1)
                // Right edge (row=r, col=r) = arc20[segments - r] (c0 -> c2)
                // Bottom edge (row=segments, col=c) = arc12[c] (c1 -> c2)
                std::vector<std::vector<uint64_t>> G(segments + 1);
                PGVec3d pOrig = mesh->vertices[cp.vi].position;
                float mask = mesh->vertices[cp.vi].mask;

                // Estimate spherical center for smooth interior points
                PGVec3d pC0 = vertPosMap.at(c0), pC1 = vertPosMap.at(c1), pC2 = vertPosMap.at(c2);
                PGVec3d triCenter = mul(add(add(pC0, pC1), pC2), 1.0 / 3.0);
                // Pull interior slightly toward pOrig to match the rational Bezier arc curvature
                PGVec3d apexPull = sub(pOrig, triCenter);

                for (uint32_t r = 0; r <= segments; ++r) {
                    G[r].resize(r + 1, 0);
                    for (uint32_t c = 0; c <= r; ++c) {
                        if (c == 0) {
                            G[r][c] = arc01[r];
                        } else if (c == r) {
                            G[r][c] = arc20[segments - r];
                        } else if (r == segments) {
                            G[r][c] = arc12[c];
                        } else {
                            // Barycentric coordinates (u for c1, v for c2, w for c0)
                            double u = static_cast<double>(r - c) / static_cast<double>(segments);
                            double v = static_cast<double>(c) / static_cast<double>(segments);
                            double w = 1.0 - u - v;
                            PGVec3d lin = add(add(mul(pC0, w), mul(pC1, u)), mul(pC2, v));
                            // Smooth cubic bump 27*u*v*w peaks at 1 at center, 0 on boundaries
                            double bump = 27.0 * u * v * w * 0.35;
                            PGVec3d pt = add(lin, mul(apexPull, bump));
                            G[r][c] = createVert(pt, mask);
                        }
                    }
                }

                // Continuous triangular UV patch instead of one overlaid
                // full-size UV triangle per tessellated cell.
                auto patchUV = [segments](uint32_t r, uint32_t c) -> PGVec2f {
                    return {(r - 0.5f * c) / segments, float(c) / segments};
                };
                // Emit triangles in CCW order (matching c0 -> c1 -> c2)
                for (uint32_t r = 0; r < segments; ++r) {
                    for (uint32_t c = 0; c <= r; ++c) {
                        // Upward triangle: (G[r][c], G[r+1][c], G[r+1][c+1])
                        FaceSpec t1;
                        t1.id = nextID++;
                        probe.made[t1.id] = {PG_DOMAIN_VERTEX, mesh->vertices[cp.vi].id};
                        t1.materialSlot = cp.materialSlot;
                        t1.flags = cp.faceFlags;
                        t1.vertexIDs = {G[r][c], G[r + 1][c], G[r + 1][c + 1]};
                        t1.uvs = {patchUV(r,c), patchUV(r+1,c), patchUV(r+1,c+1)};
                        t1.cornerFlags = {PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE};
                        remap.createdFaces.push_back(t1.id);
                        remap.selectedResult.push_back(t1.id);
                        newFaces.push_back(std::move(t1));

                        if (c < r) {
                            // Downward triangle: (G[r][c], G[r+1][c+1], G[r][c+1])
                            FaceSpec t2;
                            t2.id = nextID++;
                            probe.made[t2.id] = {PG_DOMAIN_VERTEX, mesh->vertices[cp.vi].id};
                            t2.materialSlot = cp.materialSlot;
                            t2.flags = cp.faceFlags;
                            t2.vertexIDs = {G[r][c], G[r + 1][c + 1], G[r][c + 1]};
                            t2.uvs = {patchUV(r,c), patchUV(r+1,c+1), patchUV(r,c+1)};
                            t2.cornerFlags = {PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE};
                            remap.createdFaces.push_back(t2.id);
                            remap.selectedResult.push_back(t2.id);
                            newFaces.push_back(std::move(t2));
                        }
                    }
                }
            }
        }

        // 4. Corners of four or more edges. A flat single-segment corner is one
        // face. Otherwise one triangular grid per side meets at a center point,
        // on a dome that is a sphere where the corner is even.
        // Corners that had to be made in another way than the one chosen.
        struct Others {
            std::array<size_t, 4> count{};
            uint64_t first = 0;
            void add(int kind, uint64_t vertex) { ++count[kind]; if (!first) first = vertex; }
        } other;
        enum { cutStraight, noFlatFace, noPoint, lessHollow };
        for (const auto& cp : cornerPatchesN) {
            workingOn = mesh->vertices[cp.vi].id;
            if (cp.shallower) other.add(lessHollow, workingOn);
            const size_t n = cp.sectors.size();
            const auto& sourceFace = mesh->faces[mesh->cornerFace[cp.source]];
            const uint64_t vertexID = mesh->vertices[cp.vi].id;
            const PGVec3d apex = mesh->vertices[cp.vi].position;
            // Against the fan order, to face the same way as the surface.
            std::vector<uint64_t> ring;
            std::vector<PGVec3d> places;
            PGVec3d mean{0, 0, 0};
            for (size_t j = 0; j < n; ++j) {
                ring.push_back(cp.sectors[(n - j) % n]);
                places.push_back(vertPosMap.at(ring.back()));
                mean = add(mean, mul(places.back(), 1.0 / n));
            }
            double reach = 0, uneven = 0;
            const auto normal = computeNewellNormal(places);
            for (const auto& p : places) {
                reach += dist(p, mean) / n;
                uneven = std::max(uneven, std::abs(dot(sub(p, mean), normal)));
            }
            auto rimUV = [&](double j, double radius) -> PGVec2f {
                const double angle = kTwoPi * j / double(n);
                return {float(0.5 + 0.5 * radius * std::cos(angle)), float(0.5 + 0.5 * radius * std::sin(angle))};
            };
            auto emit = [&](std::vector<uint64_t> loop, std::vector<PGVec2f> uvs) {
                FaceSpec face;
                face.id = nextID++;
                probe.made[face.id] = {PG_DOMAIN_VERTEX, vertexID};
                face.materialSlot = sourceFace.materialSlot;
                face.flags = sourceFace.flags;
                face.cornerFlags.assign(loop.size(), PG_CORNER_NONE);
                if (painted) generatedColors.insert(generatedColors.end(), loop.size(), ColorSource{cp.source, cp.source, 0});
                face.vertexIDs = std::move(loop);
                face.uvs = std::move(uvs);
                remap.createdFaces.push_back(face.id);
                remap.selectedResult.push_back(face.id);
                newFaces.push_back(std::move(face));
            };
            if (shape.carry && !cp.crests.empty() && segments > 1 && (!square || segments % 2 == 1)) {
                std::vector<PGVec3d> crests;
                for (size_t j = 0; j < n; ++j) crests.push_back(cp.crests[(n - j) % n]);
                BevelCorner form(apex, places, crests, segments, cp.profile);
                auto loopOf = [&](size_t j) { const auto& arc = cp.arcs[(n - j) % n]; return std::vector<uint64_t>(arc.rbegin(), arc.rend()); };
                auto upright = [&](const PGVec3d& a, const PGVec3d& b, const PGVec3d& c, size_t j) {
                    const auto up = cross(sub(b, a), sub(c, a));
                    const double size = length(up);
                    return size > 1e-9 * reach * reach && (dot(up, cp.facing) > 1e-4 * size || dot(up, cp.sides[(n - j) % n]) > 1e-4 * size);
                };
                const float mask = mesh->vertices[cp.vi].mask;
                const bool flat = shape.corner == PG_BEVEL_CORNER_FLAT, pointed = shape.corner == PG_BEVEL_CORNER_POINT;
                // Every strip runs on until it meets its neighbors, or the flat face.
                auto runOnce = [&](bool flat, bool exact) {
                    std::vector<double> cuts(n, 0);
                    PGVec3d up{0, 0, 0};
                    double level = 0;
                    if (!form.preparePoint(exact) || (flat && !form.cut(up, level, cuts))) return false;
                    if (!flat) for (size_t j = 0; j < n; ++j) cuts[j] = form.middle(j);
                    struct Spot { PGVec3d place; PGVec2f uv; uint64_t id; };
                    std::vector<Spot> spots; // the places themselves come first
                    constexpr size_t kNone = std::numeric_limits<size_t>::max();
                    std::vector<std::vector<uint64_t>> loops;
                    for (size_t j = 0; j < n; ++j) {
                        loops.push_back(loopOf(j));
                        spots.push_back({places[j], rimUV(double(j), 1), loops[j][0]});
                    }
                    auto spot = [&](const PGVec3d& place, const PGVec2f& uv, uint64_t id = 0) { spots.push_back({place, uv, id}); return spots.size() - 1; };
                    std::vector<size_t> ends;
                    if (!flat) ends.assign(n, spot(form.tip(), rimUV(0, 0)));
                    else for (size_t j = 0; j < n; ++j) ends.push_back(spot(form.crease(j, cuts[j]), rimUV(double(j), 1 - cuts[j] / form.middle(j))));
                    // The places on each crease where a line of either strip ends, from the outside in.
                    // `after` is the share of side j, and `before` that of the side before it.
                    struct Knot { double after, before; size_t spot; };
                    std::vector<std::vector<Knot>> creases(n);
                    for (size_t j = 0; j < n; ++j) {
                        auto& knots = creases[j];
                        Knot end{cuts[j], form.paired(j, cuts[j]), ends[j]};
                        knots.push_back({0, 1, j});
                        for (uint32_t c = 1; c < segments; ++c) {
                            const double t = double(c) / segments;
                            if (std::abs(t - end.after) < 0.01) end.after = t;
                            else if (t < end.after) knots.push_back({t, form.paired(j, t), kNone});
                        }
                        for (uint32_t c = 1; c < segments; ++c) {
                            const double s = 1 - double(c) / segments, line = double(segments - c) / segments;
                            if (std::abs(s - end.before) < 0.01) { end.before = line; continue; }
                            if (s < end.before) continue;
                            const double t = form.unpaired(j, s);
                            auto same = std::find_if(knots.begin() + 1, knots.end(), [&](const Knot& k) { return std::abs(k.after - t) < 1e-3 && std::abs(k.before - s) < 1e-3; });
                            if (same != knots.end()) same->before = line;
                            else knots.push_back({t, line, kNone});
                        }
                        std::sort(knots.begin() + 1, knots.end(), [](const Knot& a, const Knot& b) { return a.after < b.after; });
                        for (size_t k = 1; k < knots.size(); ++k) {
                            if (!(knots[k].before < knots[k - 1].before) || !(knots[k].after < end.after)) return false;
                            knots[k].spot = spot(form.crease(j, knots[k].after), rimUV(double(j), 1 - knots[k].after / form.middle(j)));
                        }
                        knots.push_back(end);
                    }
                    std::vector<std::vector<size_t>> made;
                    std::vector<size_t> sideOf, rim;
                    for (size_t j = 0; j < n; ++j) {
                        const size_t next = (j + 1) % n;
                        std::vector<size_t> outer{j};
                        for (uint32_t c = 1; c < segments; ++c) outer.push_back(spot(vertPosMap.at(loops[j][c]), rimUV(double(j) + double(c) / segments, 1), loops[j][c]));
                        outer.push_back(next);
                        // The far border of the strip, along one crease, the flat face and the other crease.
                        std::vector<std::pair<double, size_t>> border;
                        for (const auto& knot : creases[j]) border.push_back({knot.after, knot.spot});
                        if (flat) {
                            rim.push_back(ends[j]);
                            const double from = creases[j].back().after, to = creases[next].back().before;
                            for (uint32_t c = 1; c < segments; ++c) {
                                const double t = double(c) / segments;
                                if (t <= from + 1e-9 || t >= to - 1e-9) continue;
                                PGVec3d place;
                                if (!form.reach(j, t, up, level, place)) return false;
                                const auto a = spots[ends[j]].uv, b = spots[ends[next]].uv;
                                const float part = float((t - from) / (to - from));
                                border.push_back({t, spot(place, {std::lerp(a.x, b.x, part), std::lerp(a.y, b.y, part)})});
                                rim.push_back(border.back().second);
                            }
                        }
                        // Two ends on one line belong to the face after it, or both faces would claim the piece between them.
                        const size_t turn = border.size();
                        for (auto knot = creases[next].rbegin(); knot != creases[next].rend(); ++knot) border.push_back({knot->before, knot->spot});
                        if (border[turn].second != border[turn - 1].second && border[turn].first < border[turn - 1].first + 1e-6) border[turn].first = border[turn - 1].first + 1e-6;
                        for (uint32_t c = 0; c < segments; ++c) {
                            std::vector<size_t> face{outer[c], outer[c + 1]};
                            for (auto at = border.rbegin(); at != border.rend(); ++at) {
                                if (at->first < double(c) / segments - 1e-9 || at->first > double(c + 1) / segments + 1e-9) continue;
                                if (std::find(face.begin(), face.end(), at->second) == face.end()) face.push_back(at->second);
                            }
                            if (face.size() < 3) return false;
                            made.push_back(std::move(face));
                            sideOf.push_back(j);
                        }
                    }
                    auto placesOf = [&](const std::vector<size_t>& face) { std::vector<PGVec3d> out; for (size_t s : face) out.push_back(spots[s].place); return out; };
                    if (flat) {
                        const auto outline = placesOf(rim);
                        const auto facing = computeNewellNormal(outline);
                        if (!(dot(facing, cp.facing) > 0) || isPolygonSelfCrossing2D(outline, facing, 1e-9 * reach)) return false;
                        made.push_back(rim);
                        sideOf.push_back(n);
                    }
                    // Strips that do not meet exactly leave bent faces, which are split.
                    std::vector<std::vector<size_t>> faces;
                    for (size_t f = 0; f < made.size(); ++f) {
                        const auto& face = made[f];
                        const auto outline = placesOf(face);
                        const auto facing = computeNewellNormal(outline);
                        bool level = true;
                        for (const auto& p : outline) level &= std::abs(dot(facing, sub(p, outline[0]))) < 1e-7 * reach;
                        if (sideOf[f] == n || (level && !isPolygonSelfCrossing2D(outline, facing, 1e-9 * reach))) {
                            if (sideOf[f] < n && !(dot(facing, cp.facing) > 1e-4 || dot(facing, cp.sides[(n - sideOf[f]) % n]) > 1e-4)) return false;
                            faces.push_back(face);
                            continue;
                        }
                        for (size_t i = 1; i + 1 < face.size(); ++i) {
                            if (!upright(outline[0], outline[i], outline[i + 1], sideOf[f])) return false;
                            faces.push_back({face[0], face[i], face[i + 1]});
                        }
                    }
                    for (const auto& face : faces) {
                        std::vector<uint64_t> ids;
                        std::vector<PGVec2f> uvs;
                        for (size_t s : face) {
                            if (!spots[s].id) spots[s].id = createVert(spots[s].place, mask);
                            ids.push_back(spots[s].id);
                            uvs.push_back(spots[s].uv);
                        }
                        emit(std::move(ids), std::move(uvs));
                    }
                    return true;
                };
                auto runOn = [&](bool flat) {
                    if (shape.exact && runOnce(flat, true)) { probe.exact |= form.isExact(); return true; }
                    return runOnce(flat, false);
                };
                // An odd number of segments cuts the edge off a square profile.
                if (square && runOn(false)) continue;
                if ((pointed || (flat && shape.profile > 0.25 + 1e-6)) && runOn(flat)) continue;
                if (!pointed && !flat && form.prepareRound()) {
                    // An even three-sided grid from places[0] down to the side between the others.
                    const std::array<std::vector<uint64_t>, 3> loops{loopOf(0), loopOf(1), loopOf(2)};
                    std::vector<PGVec3d> spots;
                    std::vector<PGVec2f> uvs;
                    std::vector<uint64_t> ids;
                    auto index = [](uint32_t r, uint32_t c) { return r * (r + 1) / 2 + c; };
                    for (uint32_t r = 0; r <= segments; ++r) for (uint32_t c = 0; c <= r; ++c) {
                        const std::array<double, 3> share{double(segments - r) / segments, double(r - c) / segments, double(c) / segments};
                        ids.push_back(c == 0 ? loops[0][r] : c == r ? loops[2][segments - r] : r == segments ? loops[1][c] : 0);
                        spots.push_back(ids.back() ? vertPosMap.at(ids.back()) : form.round(share));
                        PGVec2f uv{0, 0};
                        for (int i = 0; i < 3; ++i) { const auto rim = rimUV(i, 1); uv.x += float(share[i]) * rim.x; uv.y += float(share[i]) * rim.y; }
                        uvs.push_back(uv);
                    }
                    using Triangle = std::array<uint32_t, 3>;
                    std::vector<Triangle> triangles;
                    for (uint32_t r = 0; r < segments; ++r) for (uint32_t c = 0; c <= r; ++c) {
                        triangles.push_back({index(r, c), index(r + 1, c), index(r + 1, c + 1)});
                        if (c < r) triangles.push_back({index(r, c), index(r + 1, c + 1), index(r, c + 1)});
                    }
                    auto stands = [&](const Triangle& t) {
                        for (size_t j = 0; j < 3; ++j) if (upright(spots[t[0]], spots[t[1]], spots[t[2]], j)) return true;
                        return false;
                    };
                    // Turn the edges that would leave a notch in a round corner, or a ridge in a hollow one.
                    const double way = shape.profile < 0.25 ? -1 : 1;
                    double notch = 0; // sine of the deepest one left
                    for (uint32_t pass = 0; pass < 2 * segments; ++pass) {
                        bool turned = false;
                        notch = 0;
                        std::unordered_map<uint64_t, std::pair<size_t, uint32_t>> across; // directed edge to its triangle and third corner
                        for (size_t t = 0; t < triangles.size(); ++t) for (int k = 0; k < 3; ++k)
                            across[(uint64_t(triangles[t][k]) << 32) | triangles[t][(k + 1) % 3]] = {t, triangles[t][(k + 2) % 3]};
                        std::vector<bool> touched(triangles.size(), false);
                        for (size_t t = 0; t < triangles.size(); ++t) for (int k = 0; k < 3 && !touched[t]; ++k) {
                            const uint32_t a = triangles[t][k], b = triangles[t][(k + 1) % 3], c = triangles[t][(k + 2) % 3];
                            const auto other = across.find((uint64_t(b) << 32) | a);
                            if (other == across.end() || touched[other->second.first]) continue;
                            const uint32_t d = other->second.second;
                            const double rise = way * dot(cross(sub(spots[b], spots[a]), sub(spots[c], spots[a])), sub(spots[d], spots[a]));
                            if (!(rise > 1e-9 * reach * reach * reach)) continue;
                            const Triangle one{a, d, c}, two{d, b, c};
                            const uint64_t made = (uint64_t(c) << 32) | d, back = (uint64_t(d) << 32) | c;
                            if (!stands(one) || !stands(two) || across.count(made) || across.count(back)) {
                                const auto up = normalize(cross(sub(spots[b], spots[a]), sub(spots[c], spots[a])));
                                const auto beside = normalize(cross(sub(spots[a], spots[b]), sub(spots[d], spots[b])));
                                notch = std::max(notch, dot(up, beside) > 0 ? length(cross(up, beside)) : 1.0);
                                continue;
                            }
                            across[made] = across[back] = {t, a};
                            const size_t o = other->second.first;
                            triangles[t] = one;
                            triangles[o] = two;
                            touched[t] = touched[o] = turned = true;
                        }
                        if (!turned) break;
                    }
                    if ((shape.profile < 0.5 || notch < 0.2) && std::all_of(triangles.begin(), triangles.end(), stands)) {
                        for (size_t i = 0; i < ids.size(); ++i) if (!ids[i]) ids[i] = createVert(spots[i], mask);
                        for (const auto& [a, b, c] : triangles) emit({ids[a], ids[b], ids[c]}, {uvs[a], uvs[b], uvs[c]});
                        continue;
                    }
                }
                // A nearly square curve can be too tight for a slanted corner. Cut
                // straight, it looks almost the same. The dome over four or more edges
                // gets notches a little later.
                if (shape.profile > (n == 3 ? 0.5 : 0.65) && !pointed && !flat && (runOn(true) || runOn(false))) {
                    other.add(cutStraight, vertexID);
                    continue;
                }
            }
            if (shape.corner == PG_BEVEL_CORNER_FLAT) {
                // One face across the corner, and one that closes each curve.
                const double bulge = shape.vertices || segments == 1 ? 0 : 2 * std::sqrt(shape.profile) - 1;
                std::vector<std::pair<std::vector<uint64_t>, PGVec3d>> flat;
                std::vector<uint64_t> middle;
                for (size_t j = 0; j < n; ++j) {
                    const auto& arc = cp.arcs[(n - j) % n];
                    if (bulge > 1e-6) {
                        middle.push_back(arc.back());
                        flat.push_back({{arc.rbegin(), arc.rend()}, cp.sides[(n - j) % n]});
                    } else middle.insert(middle.end(), arc.rbegin(), arc.rend() - 1);
                }
                flat.push_back({middle, cp.facing});
                const bool fits = std::all_of(flat.begin(), flat.end(), [&](const auto& face) {
                    std::vector<PGVec3d> points;
                    for (uint64_t id : face.first) points.push_back(vertPosMap.at(id));
                    const auto up = computeNewellNormal(points);
                    return dot(up, face.second) > 1e-6 && !isPolygonSelfCrossing2D(points, up, 1e-9 * reach);
                });
                if (fits) {
                    for (auto& [loop, up] : flat) {
                        std::vector<PGVec2f> uvs(loop.size());
                        emit(std::move(loop), std::move(uvs));
                    }
                    continue;
                }
            }
            if (segments == 1 && uneven <= 0.05 * reach && dot(normal, cp.facing) > 0 &&
                !isPolygonSelfCrossing2D(places, normal, 1e-9 * reach)) {
                std::vector<PGVec2f> uvs;
                for (size_t j = 0; j < n; ++j) uvs.push_back(rimUV(double(j), 1));
                emit(ring, std::move(uvs));
                continue;
            }

            // Height of the dome over the sector points, from the slope of the
            // faces: 0.366 at the corner of a cube, 0.414 along a straight ridge.
            const auto rise = sub(apex, mean);
            const bool domed = segments > 1 && length(rise) > 1e-9 * reach;
            const auto axis = domed ? normalize(rise) : normal;
            double slope = 0;
            for (uint32_t c : mesh->vertexCorners[cp.vi])
                slope += std::abs(dot(axis, faceNormals[mesh->cornerFace[c]])) / mesh->vertexCorners[cp.vi].size();
            struct Side { size_t j; std::vector<uint64_t> loop; PGVec3d facing; };
            std::vector<Side> sides;
            for (size_t j = 0; j < n; ++j) {
                const auto& arc = cp.arcs[(n - j) % n];
                sides.push_back({j, std::vector<uint64_t>(arc.rbegin(), arc.rend()), cp.sides[(n - j) % n]});
            }
            bool placed = false;
            // Other profiles change the height of the dome, and hollow ones turn it
            // over. `bottom` then takes the place of the original vertex.
            const double bulge = 2 * std::sqrt(shape.profile) - 1;
            double peak = slope / (1 + slope);
            PGVec3d bottom = apex;
            if (custom && shape.vertices) {
                peak = 1 - std::pow(1 - std::abs(bulge), 1.5);
                if (bulge < 0) { peak = -peak; bottom = sub(mean, rise); }
            } else if (custom && shape.profile != 0.5) {
                const double high = 0.5 * (1 + std::abs(bulge));
                const double cube = high > 0.999999 ? 1 : 1.5 * (std::pow(3.0, std::log2(high)) - 1.0 / 3);
                const double round = 1.5 * (std::sqrt(1.0 / 3) - 1.0 / 3);
                peak = cube <= round ? peak * cube / round : std::lerp(peak, 1.0, (cube - round) / (1 - round));
                if (bulge < 0) { peak *= -0.5; bottom = sub(mean, mul(rise, 0.5)); }
            }
            const double pull = std::min(0.98, std::abs(bulge));
            const double tension = !custom ? 1 : pull / (1 - pull) / (std::sqrt(2.0) / 2);
            // Try the dome, then a flat patch, then the original vertex, which
            // suits corners that are hollow on one side and raised on another.
            for (const double round : {1.0, 0.0, -1.0}) {
                const auto center = round < 0 ? apex : domed ? add(mean, mul(rise, round * (custom ? peak : slope / (1 + slope)))) : mean;
                auto dome = [&](const PGVec3d& rim, double t) {
                    if (custom) {
                        const double height = dot(sub(bottom, rim), axis), drop = dot(sub(center, rim), axis);
                        if (!domed || round <= 0 || std::abs(height) <= 1e-9 * reach || drop * height <= 0) return lerp(center, rim, t);
                        const auto control = lerp(rim, bottom, std::clamp(drop / height, 0.0, 1.0));
                        const double whole = dist(rim, center);
                        const double w = whole > 0 ? tension * std::sqrt(std::max(0.0, 1 - drop * drop / (whole * whole))) : 1;
                        auto point = [&](double u) {
                            const double k0 = (1 - u) * (1 - u), k1 = 2 * u * (1 - u) * w, k2 = u * u;
                            return mul(add(add(mul(center, k0), mul(control, k1)), mul(rim, k2)), 1 / (k0 + k1 + k2));
                        };
                        // Even steps along the curve.
                        constexpr int kSteps = 24;
                        std::array<PGVec3d, kSteps + 1> curve;
                        std::array<double, kSteps + 1> along{};
                        for (int i = 0; i <= kSteps; ++i) {
                            curve[i] = point(double(i) / kSteps);
                            if (i) along[i] = along[i - 1] + dist(curve[i - 1], curve[i]);
                        }
                        int i = 1;
                        while (i < kSteps && along[i] < t * along[kSteps]) ++i;
                        const double step = along[i] - along[i - 1];
                        return lerp(curve[i - 1], curve[i], step > 0 ? (t * along[kSteps] - along[i - 1]) / step : 0);
                    }
                    const double height = dot(sub(apex, rim), axis);
                    if (!domed || round <= 0 || height <= 1e-9 * reach) return lerp(center, rim, t);
                    // Leave the center level and arrive along the line from the
                    // rim to the original vertex, which stays inside the shape.
                    const auto control = lerp(rim, apex, std::clamp(dot(sub(center, rim), axis) / height, 0.0, 1.0));
                    const double whole = dist(rim, center), drop = dot(sub(center, rim), axis);
                    const double w = whole > 0 ? std::sqrt(std::max(0.0, 1 - drop * drop / (whole * whole))) : 1;
                    const double k0 = (1 - t) * (1 - t), k1 = 2 * t * (1 - t) * w, k2 = t * t;
                    return mul(add(add(mul(center, k0), mul(control, k1)), mul(rim, k2)), 1 / (k0 + k1 + k2));
                };
                // Curves that bulge toward the corner need rays from the center to
                // every point of the rim. A square profile then keeps its edges.
                if (custom && (square || (shape.vertices && bulge > 1e-6))) {
                    const uint32_t rings = square ? 1 : (segments + 1) / 2;
                    const size_t around = n * segments;
                    std::vector<std::vector<PGVec3d>> spots(rings + 1);
                    std::vector<PGVec3d> facings;
                    for (const auto& side : sides) for (uint32_t c = 0; c < segments; ++c) {
                        facings.push_back(side.facing);
                        for (uint32_t r = 1; r <= rings; ++r) spots[r].push_back(r == rings ? vertPosMap.at(side.loop[c]) : dome(vertPosMap.at(side.loop[c]), double(r) / rings));
                    }
                    auto level = [&](const PGVec3d& a, const PGVec3d& b, const PGVec3d& c, size_t k) {
                        const auto up = cross(sub(b, a), sub(c, a));
                        return dot(up, cp.facing) > 0 || dot(up, facings[k]) > 0;
                    };
                    bool folded = false;
                    for (size_t k = 0; k < around; ++k) {
                        const size_t next = (k + 1) % around;
                        folded |= !level(center, spots[1][k], spots[1][next], k);
                        for (uint32_t r = 1; r < rings; ++r)
                            folded |= !level(spots[r][k], spots[r + 1][k], spots[r + 1][next], k) || !level(spots[r][k], spots[r + 1][next], spots[r][next], k);
                    }
                    if (folded) continue;
                    const float mask = mesh->vertices[cp.vi].mask;
                    const uint64_t middle = createVert(center, mask);
                    std::vector<std::vector<uint64_t>> ids(rings + 1);
                    for (uint32_t r = 1; r < rings; ++r) for (const auto& p : spots[r]) ids[r].push_back(createVert(p, mask));
                    for (const auto& side : sides) ids[rings].insert(ids[rings].end(), side.loop.begin(), side.loop.end() - 1);
                    auto uv = [&](size_t k, uint32_t r) { return rimUV(double(k) / segments, double(r) / rings); };
                    for (size_t k = 0; k < around; ++k) {
                        const size_t next = (k + 1) % around;
                        emit({middle, ids[1][k], ids[1][next]}, {uv(k, 0), uv(k, 1), uv(k + 1, 1)});
                        for (uint32_t r = 1; r < rings; ++r) {
                            const std::vector<PGVec3d> quad{spots[r][k], spots[r + 1][k], spots[r + 1][next], spots[r][next]};
                            // Slivers near the ends of the curves can be too bent for one face.
                            if (isPolygonSelfCrossing2D(quad, computeNewellNormal(quad), 1e-9 * reach) || !isConvexQuad(quad)) {
                                emit({ids[r][k], ids[r + 1][k], ids[r + 1][next]}, {uv(k, r), uv(k, r + 1), uv(k + 1, r + 1)});
                                emit({ids[r][k], ids[r + 1][next], ids[r][next]}, {uv(k, r), uv(k + 1, r + 1), uv(k + 1, r)});
                            } else emit({ids[r][k], ids[r + 1][k], ids[r + 1][next], ids[r][next]}, {uv(k, r), uv(k, r + 1), uv(k + 1, r + 1), uv(k + 1, r)});
                        }
                    }
                    placed = true;
                    break;
                }
                // Work out the grid before creating anything, to test it first.
                std::vector<PGVec3d> spokes(n * segments);
                for (size_t j = 0; j < n; ++j)
                    for (uint32_t r = 1; r < segments; ++r) spokes[j * segments + r] = dome(places[j], double(r) / segments);
                auto place = [&](const Side& side, uint32_t r, uint32_t c) -> PGVec3d {
                    if (r == 0) return center;
                    if (r == segments) return vertPosMap.at(side.loop[c]);
                    if (c == 0) return spokes[side.j * segments + r];
                    if (c == r) return spokes[(side.j + 1) % n * segments + r];
                    const double at = double(c) / r * segments;
                    const uint32_t k = std::min(segments - 1, uint32_t(at));
                    return dome(lerp(vertPosMap.at(side.loop[k]), vertPosMap.at(side.loop[k + 1]), at - k), double(r) / segments);
                };
                bool folded = false;
                auto faces = [&](const Side& side, const PGVec3d& a, const PGVec3d& b, const PGVec3d& c) {
                    const auto up = cross(sub(b, a), sub(c, a));
                    if (!(dot(up, cp.facing) > 0) && !(dot(up, side.facing) > 0)) folded = true;
                };
                for (const auto& side : sides) for (uint32_t r = 0; r < segments; ++r) for (uint32_t c = 0; c <= r; ++c) {
                    faces(side, place(side, r, c), place(side, r + 1, c), place(side, r + 1, c + 1));
                    if (c < r) faces(side, place(side, r, c), place(side, r + 1, c + 1), place(side, r, c + 1));
                }
                if (folded) continue;
                const float mask = mesh->vertices[cp.vi].mask;
                const uint64_t middle = createVert(center, mask);
                std::vector<uint64_t> spokeIDs(n * segments);
                for (size_t j = 0; j < n; ++j)
                    for (uint32_t r = 1; r < segments; ++r) spokeIDs[j * segments + r] = createVert(spokes[j * segments + r], mask);
                for (const auto& side : sides) {
                    std::vector<std::vector<uint64_t>> grid(segments + 1);
                    for (uint32_t r = 0; r <= segments; ++r) for (uint32_t c = 0; c <= r; ++c) {
                        grid[r].push_back(r == 0 ? middle : r == segments ? side.loop[c] : c == 0 ? spokeIDs[side.j * segments + r]
                            : c == r ? spokeIDs[(side.j + 1) % n * segments + r] : createVert(place(side, r, c), mask));
                    }
                    auto uv = [&](uint32_t r, uint32_t c) {
                        return rimUV(double(side.j) + (r ? double(c) / r : 0), double(r) / segments);
                    };
                    for (uint32_t r = 0; r < segments; ++r) for (uint32_t c = 0; c <= r; ++c) {
                        emit({grid[r][c], grid[r + 1][c], grid[r + 1][c + 1]}, {uv(r, c), uv(r + 1, c), uv(r + 1, c + 1)});
                        if (c < r) emit({grid[r][c], grid[r + 1][c + 1], grid[r][c + 1]}, {uv(r, c), uv(r + 1, c + 1), uv(r, c + 1)});
                    }
                }
                placed = true;
                break;
            }
            if (!placed) return refuse(PG_DOMAIN_VERTEX, vertexID);
            if (shape.carry && segments > 1 && !square) {
                if (shape.corner == PG_BEVEL_CORNER_FLAT) other.add(noFlatFace, vertexID);
                else if (shape.corner == PG_BEVEL_CORNER_POINT && !shape.vertices) other.add(noPoint, vertexID);
            }
        }

        for (auto& ef : extraCapFaces) {
            newFaces.push_back(std::move(ef));
        }

        std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(
            mesh->uuid, nextID, newVerts, newFaces, &preservedEdges, true));
        // The face builder prunes unused vertices. Restore unrelated loose
        // geometry, including wire endpoints that also belong to faces.
        const auto builtVertices = candidate->vertices.size(), builtEdges = candidate->edges.size();
        for (size_t i = 0; i < mesh->vertices.size(); ++i) {
            if (mesh->vertexCorners[i].empty()) candidate->vertices.push_back(mesh->vertices[i]);
        }
        for (size_t i = 0; i < mesh->edges.size(); ++i) {
            if (mesh->edgeCorners[i].empty()) candidate->edges.push_back(mesh->edges[i]);
        }
        if (candidate->vertices.size() != builtVertices || candidate->edges.size() != builtEdges)
            candidate->rebuildTopology();

        if (shape.carry) {
            if (mesh->layers && !mesh->layers->withinBudget(candidate->corners.size())) throw std::length_error("Layer memory budget exceeded");
            const BevelCarry carry{*mesh, vertPosMap};
            std::vector<Mix> mixes;
            auto put = [&](Mix mix) { mixes.push_back(std::move(mix)); };
            // What the curves around a vertex take, for the faces that fill it.
            struct Rim { bool joined, flat; uint32_t source; std::vector<std::pair<uint64_t, Mix>> known; };
            std::unordered_map<uint32_t, Rim> rims;
            auto rimOf = [&](uint32_t vi) -> const Rim& {
                auto [it, fresh] = rims.try_emplace(vi);
                auto& rim = it->second;
                if (!fresh) return rim;
                const auto& uses = mesh->vertexCorners[vi];
                rim.source = uses[0];
                rim.joined = std::all_of(uses.begin(), uses.end(), [&](uint32_t c) { return carry.same(c, uses[0]); });
                rim.flat = std::all_of(uses.begin(), uses.end(), [&](uint32_t c) {
                    return dot(faceNormals[mesh->cornerFace[c]], faceNormals[mesh->cornerFace[uses[0]]]) > 1 - 1e-9;
                });
                rim.known.push_back({mesh->vertices[vi].id, Mix::of(uses[0])});
                for (uint32_t c : uses) for (uint64_t id : cornerReplacement[c])
                    if (id != mesh->vertices[vi].id) rim.known.push_back({id, carry.on(mesh->cornerFace[c], id)});
                for (uint32_t ei : vertBevelEdges.at(vi)) {
                    const auto& arc = edgeEndArcs.at({ei, vi});
                    for (auto& entry : carry.strip(ei, arc, arc)) rim.known.push_back(std::move(entry));
                }
                return rim;
            };
            std::unordered_map<uint32_t, std::vector<std::pair<uint64_t, Mix>>> strips;
            for (size_t index = 0; index < newFaces.size(); ++index) {
                const auto& face = newFaces[index];
                if (index < mesh->faces.size()) {
                    const auto& f = mesh->faces[index];
                    for (uint32_t c = f.cornerStart; c < f.cornerStart + f.cornerCount; ++c) for (uint64_t id : cornerReplacement[c])
                        put(id == mesh->corners[c].vertexID ? Mix::of(c) : carry.on(uint32_t(index), id));
                    continue;
                }
                const auto origin = probe.made.at(face.id);
                if (origin.domain == PG_DOMAIN_EDGE) {
                    const uint32_t ei = mesh->edgeIndex.at(origin.element), c0 = mesh->edgeCorners[ei][0];
                    const uint32_t va = mesh->cornerVert[c0], vb = mesh->cornerVert[mesh->cornerNext[c0]];
                    auto [it, fresh] = strips.try_emplace(ei);
                    if (fresh) it->second = carry.strip(ei, edgeEndArcs.at({ei, va}), edgeEndArcs.at({ei, vb}));
                    const auto& known = it->second;
                    for (uint64_t id : face.vertexIDs) {
                        const auto found = std::find_if(known.begin(), known.end(), [&](const auto& k) { return k.first == id; });
                        if (found != known.end()) { put(found->second); continue; }
                        // The original vertex in the middle of a single flat end.
                        const size_t half = known.size() / 2, from = id == mesh->vertices[va].id ? 0 : half;
                        put(Mix::lerp(known[from].second, known[from + half - 1].second, 0.5));
                    }
                    continue;
                }
                const uint32_t vi = mesh->vertIndex.at(origin.element);
                const auto& rim = rimOf(vi);
                const uint32_t base = mesh->cornerFace[rim.source];
                const auto& anchor = mesh->vertices[vi].position;
                for (uint64_t id : face.vertexIDs) {
                    const auto& p = vertPosMap.at(id);
                    if (!rim.joined) {
                        // Unfold from one face, and keep the distance to the vertex.
                        const auto off = sub(p, anchor), flat = sub(off, mul(faceNormals[base], dot(off, faceNormals[base])));
                        put(sampleFace(*mesh, base, add(anchor, mul(normalize(flat), length(off))), true));
                        continue;
                    }
                    const auto found = std::find_if(rim.known.begin(), rim.known.end(), [&](const auto& k) { return k.first == id; });
                    if (found != rim.known.end()) { put(found->second); continue; }
                    if (rim.flat) { put(sampleFace(*mesh, base, p, true)); continue; }
                    Mix blend;
                    double sum = 0;
                    for (size_t k = 1; k < rim.known.size(); ++k) sum += 1 / std::max(1e-300, lengthSq(sub(p, vertPosMap.at(rim.known[k].first))));
                    for (size_t k = 1; k < rim.known.size(); ++k)
                        blend.add(rim.known[k].second, 1 / std::max(1e-300, lengthSq(sub(p, vertPosMap.at(rim.known[k].first)))) / sum);
                    put(std::move(blend));
                }
            }
            if (mixes.size() != candidate->corners.size()) throw std::invalid_argument("Incomplete bevel corner map");
            std::vector<uint32_t> source(mixes.size());
            for (uint32_t i = 0; i < mixes.size(); ++i) {
                source[i] = kMixed | i;
                writeMix(*mesh, mixes[i], candidate->corners[i]);
            }
            carryMixes(*mesh, *candidate, source, mixes);
        } else if (mesh->layers) {
            const size_t n = candidate->corners.size();
            if (!mesh->layers->withinBudget(n)) throw std::length_error("Layer memory budget exceeded");
            auto layers = std::make_shared<PGMeshLayers>(*mesh->layers);
            for (auto& map : layers->uv.maps) {
                if (!map.data) continue; // The active map lives on the corners.
                auto data = std::make_shared<PGMapSample>();
                data->uv.reserve(n);
                data->flags.reserve(n);
                for (uint32_t ci : originalLoops) {
                    data->uv.push_back(map.data->uv[ci]);
                    data->flags.push_back(map.data->flags[ci]);
                }
                for (size_t i = originalLoops.size(); i < n; ++i) {
                    data->uv.push_back(candidate->corners[i].uv);
                    data->flags.push_back(candidate->corners[i].flags & kPGMapFlags);
                }
                map.data = std::move(data);
            }
            if (painted && originalLoops.size() + generatedColors.size() + terminalColors.size() != n)
                throw std::invalid_argument("Incomplete bevel color map");
            for (auto& map : layers->color.maps) {
                const auto& src = map.data->color;
                auto data = std::make_shared<PGMapSample>();
                data->color.reserve(n);
                for (uint32_t ci : originalLoops) data->color.push_back(src[ci]);
                for (auto [from, to, step] : generatedColors) {
                    const auto& a = src[from];
                    const auto& b = src[to];
                    const float t = step / segments;
                    data->color.push_back({std::lerp(a.x,b.x,t), std::lerp(a.y,b.y,t),
                                           std::lerp(a.z,b.z,t), std::lerp(a.w,b.w,t)});
                }
                for (uint32_t ci : terminalColors) data->color.push_back(src[ci]);
                map.data = std::move(data);
            }
            candidate->layers = std::move(layers);
        }
        PGStatus st = validateAndPublish(candidate.release(), outMesh, outDiagnostics);
        if (st == PG_OK) {
            remap.flush(outRemap);
            DiagBuilder notes;
            auto note = [&](int kind, const char* one, const char* many) {
                const size_t count = other.count[kind];
                if (count) notes.add(PG_OK, PG_DOMAIN_VERTEX, other.first, count == 1 ? std::string(one) : std::to_string(count) + many);
            };
            note(cutStraight, "1 corner is cut straight. Lower the profile toward 0.5 to round it.",
                 " corners are cut straight. Lower the profile toward 0.5 to round them.");
            note(noFlatFace, "1 corner is rounded, because one flat face does not fit there.", " corners are rounded, because one flat face does not fit there.");
            note(noPoint, "1 corner is rounded, because its edges do not meet in one clean point.", " corners are rounded, because their edges do not meet in one clean point.");
            note(lessHollow, "1 corner is less hollow, because it is too sharp for this profile.", " corners are less hollow, because they are too sharp for this profile.");
            if (!notes.items.empty() && outDiagnostics) { pg_diagnostic_list_free(outDiagnostics); notes.flush(outDiagnostics); }
        } else probe.tooWide = st != PG_ERR_OUT_OF_MEMORY;
        return st;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// Strips that cross exactly can leave faces too thin to keep where widths differ
// a lot. The simpler crossing gets a chance before a bevel is refused.
PGStatus bevelTry(
    PGMeshRef mesh, const uint64_t* edgeIDs, size_t edgeCount, double width, uint32_t segments, const BevelShape& shape, bool strict,
    BevelProbe& probe, PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics
) {
    const size_t before = shape.sources ? shape.sources->size() : 0;
    const auto status = bevelAttempt(mesh, edgeIDs, edgeCount, width, segments, shape, strict, probe, outMesh, outRemap, outDiagnostics);
    if (status == PG_OK || !probe.tooWide || !probe.exact) return status;
    if (shape.sources) shape.sources->resize(before);
    if (outDiagnostics) pg_diagnostic_list_free(outDiagnostics);
    BevelShape simpler = shape;
    simpler.exact = false;
    probe = {};
    return bevelAttempt(mesh, edgeIDs, edgeCount, width, segments, simpler, strict, probe, outMesh, outRemap, outDiagnostics);
}
} // namespace

PGStatus pg::bevelMeshEdges(
    PGMeshRef mesh, const uint64_t* edgeIDs, size_t edgeCount, double width, uint32_t segments, bool strict,
    PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics, const BevelShape& shape
) {
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    DiagBuilder db;
    if (!isFinite(width) || width <= 1e-9 || segments < 1 || segments > (shape.carry ? 32 : 8) || !(shape.profile >= 0 && shape.profile <= 1) || !edgeIDs || edgeCount == 0) {
        db.add(PG_ERR_INVALID_ARGUMENT, shape.vertices ? PG_DOMAIN_VERTEX : PG_DOMAIN_EDGE, 0, width, 1e-9,
               shape.carry ? "Select something to bevel, and use a width above 0, 1 to 32 segments and a profile from 0 to 1."
                           : "Select at least one edge, and use a width above 0 and 1 to 8 segments.");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    BevelProbe probe;
    PGDiagnosticList found{};
    const auto status = bevelTry(mesh, edgeIDs, edgeCount, width, segments, shape, strict, probe, outMesh, outRemap, &found);
    // Damage that was there before the bevel keeps its own diagnosis.
    if (!probe.tooWide || (!mesh->validated.load() && pg_mesh_validate(mesh, nullptr) != PG_OK)) {
        if (outDiagnostics) *outDiagnostics = found;
        else pg_diagnostic_list_free(&found);
        return status;
    }
    if (found.count && found.items[0].elementID) {
        const auto& item = found.items[0];
        const auto made = probe.made.find(item.elementID);
        const bool known = item.domain == PG_DOMAIN_FACE ? mesh->faceIndex.count(item.elementID)
            : item.domain == PG_DOMAIN_EDGE ? mesh->edgeIndex.count(item.elementID)
            : item.domain == PG_DOMAIN_VERTEX && mesh->vertIndex.count(item.elementID);
        if (made != probe.made.end()) {
            probe.domain = made->second.domain;
            probe.element = made->second.element;
        } else if (known) {
            probe.domain = item.domain;
            probe.element = item.elementID;
        }
    }
    if (!probe.element) probe.element = edgeIDs[0];
    pg_diagnostic_list_free(&found);

    // Report only a width that has been tried. The limit is usually right, and
    // halving finds the rest, with fewer steps on a heavy mesh.
    auto works = [&](double candidate) {
        BevelProbe scratch;
        BevelShape quiet = shape;
        quiet.sources = nullptr;
        PGMeshRef result = nullptr;
        const auto st = bevelTry(mesh, edgeIDs, edgeCount, candidate, segments, quiet, strict, scratch, &result, nullptr, nullptr);
        if (result) pg_mesh_release(result);
        return st == PG_OK;
    };
    // Three digits, rounded down, so that the number shown also works.
    auto shorten = [](double value) {
        const double unit = std::pow(10.0, std::floor(std::log10(value)) - 2);
        return std::floor(value / unit * (1 + 1e-12)) * unit;
    };
    double best = 0, high = std::min(width, probe.limit);
    if (high > 1e-9 && works(shorten(high))) {
        best = shorten(high);
    } else {
        const int steps = mesh->faces.size() > 100000 ? 5 : 12;
        for (int i = 0; i < steps && high > 1e-9; ++i) {
            const double middle = shorten(best > 0 ? (best + high) / 2 : high / (i < 4 ? 2 : 8));
            if (middle <= best || middle <= 1e-9) break;
            if (works(middle)) best = middle; else high = middle;
        }
    }
    const char* place = probe.domain == PG_DOMAIN_FACE ? "face" : probe.domain == PG_DOMAIN_VERTEX ? "vertex" : "edge";
    char message[256];
    if (best > 0) {
        std::snprintf(message, sizeof(message), "A bevel of %.4g m is too wide at %s %llu, where a face would close up or fold over. "
                      "The largest width that works is %.4g m.", width, place, (unsigned long long)probe.element, best);
    } else if (BevelShape rounder = shape; shape.vertices && shape.profile > 0.5 && (rounder.profile = 0.5, rounder.sources = nullptr, [&] {
        BevelProbe unused;
        PGMeshRef made = nullptr;
        PGDiagnosticList ignored{};
        const bool ok = bevelAttempt(mesh, edgeIDs, edgeCount, width, segments, rounder, strict, unused, &made, nullptr, &ignored) == PG_OK;
        pg_diagnostic_list_free(&ignored);
        pg_mesh_release(made);
        return ok;
    }())) {
        std::snprintf(message, sizeof(message), "This profile folds over at vertex %llu, which lies on a straight side of a face. "
                      "Lower the profile toward 0.5, or use an even number of segments.", (unsigned long long)probe.element);
    } else {
        std::snprintf(message, sizeof(message), "These %s cannot be beveled at %s %llu, because a face there would fold over at any width. "
                      "Leave that place out of the selection.", shape.vertices ? "vertices" : "edges", place, (unsigned long long)probe.element);
    }
    RemapBuilder remap;
    remap.maxFeasibleWidth = best;
    remap.flush(outRemap);
    const auto code = best > 0 ? PG_ERR_COLLISION : PG_ERR_UNSUPPORTED_JUNCTION;
    db.add(code, probe.domain, probe.element, width, best, message);
    db.flush(outDiagnostics);
    return code;
}

PGStatus pg_mesh_bevel_edges(
    PGMeshRef mesh, const uint64_t* edgeIDs, size_t edgeCount, double width, uint32_t segments,
    PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics
) {
    return pg::bevelMeshEdges(mesh, edgeIDs, edgeCount, width, segments, true, outMesh, outRemap, outDiagnostics);
}

PGStatus pg_mesh_bevel(PGMeshRef mesh, PGDomain domain, const uint64_t* ids, size_t count, PGBevelOptions options, PGToolResult* out) {
    return runTool(mesh, out, "Mesh.bevel", [&] {
        const char* prompt = "Select edges or vertices to bevel.";
        if (domain != PG_DOMAIN_VERTEX && domain != PG_DOMAIN_EDGE) refuseTool(domain, 0, prompt, PG_ERR_INVALID_ARGUMENT);
        toolSelection(*mesh, domain, ids, count, prompt);
        std::vector<PGVertexSource> sources;
        const double profile = domain == PG_DOMAIN_VERTEX && options.profile > kSquarestPointProfile && options.profile <= 1 ? kSquarestPointProfile : options.profile;
        const BevelShape shape{profile, options.corner, domain == PG_DOMAIN_VERTEX, true, &sources};
        const auto status = bevelMeshEdges(mesh, ids, count, options.width, options.segments, true, &out->mesh, &out->remap, &out->diagnostics, shape);
        if (status == PG_OK) out->sources = makeSources(sources);
        return status;
    });
}

// ============================================================================
// pg_mesh_bridge_loops
// ============================================================================

PGStatus pg_mesh_bridge_loops(
    PGMeshRef mesh,
    const uint64_t* loopAEdges,
    size_t countA,
    const uint64_t* loopBEdges,
    size_t countB,
    int32_t twist,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
) {
    return pg_mesh_bridge_loops_with_cuts(mesh, loopAEdges, countA, loopBEdges, countB, twist, 0,
                                          outMesh, outRemap, outDiagnostics);
}

PGStatus pg_mesh_bridge_loops_with_cuts(
    PGMeshRef mesh, const uint64_t* loopAEdges, size_t countA, const uint64_t* loopBEdges, size_t countB,
    int32_t twist, uint32_t cuts, PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics
) {
    if (outMesh) *outMesh = nullptr;
    if (cuts > 64 || countA > 16384 || countA > 262144 / (cuts + 1)) {
        DiagBuilder db;
        db.add(PG_ERR_LIMIT_EXCEEDED, PG_DOMAIN_EDGE, 0, "This bridge is too large. Use up to 64 cuts and 16,384 edges on each side.");
        db.flush(outDiagnostics);
        return PG_ERR_LIMIT_EXCEEDED;
    }
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    if (!loopAEdges || !loopBEdges || countA == 0 || countB == 0) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_EDGE, 0, "Select the edges of two openings to join.");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    if (countA != countB) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_EDGE, loopAEdges[0], static_cast<double>(countA), static_cast<double>(countB),
               "Both openings need the same number of edges. Add or remove edges on one side.");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        DiagBuilder db;
        std::vector<uint64_t> vertsA, vertsB;
        bool closedA = false, closedB = false;
        if (!orderBoundaryLoop(*mesh, loopAEdges, countA, vertsA, closedA, db) ||
            !orderBoundaryLoop(*mesh, loopBEdges, countB, vertsB, closedB, db)) {
            db.flush(outDiagnostics);
            return db.items.empty() ? PG_ERR_INVALID_ARGUMENT : db.items[0].code;
        }
        if (closedA != closedB || vertsA.size() != vertsB.size()) {
            db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_EDGE, loopAEdges[0], "Both sides must be full loops, or both open rows of the same length.");
            db.flush(outDiagnostics);
            return PG_ERR_INVALID_ARGUMENT;
        }

        // Check disjointness (no shared vertex between loop A and loop B -> prevents bow-ties)
        std::unordered_set<uint64_t> setA(vertsA.begin(), vertsA.end());
        for (uint64_t vb : vertsB) {
            if (setA.count(vb)) {
                db.add(PG_ERR_NON_MANIFOLD, PG_DOMAIN_VERTEX, vb, "The two openings share a vertex. Select two that do not touch.");
                db.flush(outDiagnostics);
                return PG_ERR_NON_MANIFOLD;
            }
        }

        // Reverse vertsB so bridge quad (a_i, a_{i+1}, b_{j+1}, b_j) has edges:
        //   a_i -> a_{i+1} (matches vertsA which already opposes loop A's existing face!)
        //   b_{j+1} -> b_j (matches vertsB which already opposes loop B's existing face! So b_j -> b_{j+1} is reversed vertsB!)
        std::reverse(vertsB.begin(), vertsB.end());

        size_t n = vertsA.size();
        size_t bestOffset = 0;
        // Flatten once. The offset search can stop once a partial sum
        // cannot beat the current match. Ties retain the first offset.
        std::vector<PGVec3d> a(n), b(n * 2);
        for (size_t i = 0; i < n; ++i) {
            a[i] = mesh->vertices[mesh->vertIndex.at(vertsA[i])].position;
            b[i] = b[i+n] = mesh->vertices[mesh->vertIndex.at(vertsB[i])].position;
        }
        if (closedA) {
            double bestDistSum = std::numeric_limits<double>::infinity();
            for (size_t off = 0; off < n; ++off) {
                double sum = 0.0;
                for (size_t i = 0; i < n; ++i) {
                    sum += distSq(a[i], b[i + off]);
                    if (sum >= bestDistSum) break;
                }
                if (sum < bestDistSum) {
                    bestDistSum = sum;
                    bestOffset = off;
                }
            }
            int64_t shifted = (static_cast<int64_t>(bestOffset) + static_cast<int64_t>(twist)) % static_cast<int64_t>(n);
            if (shifted < 0) shifted += static_cast<int64_t>(n);
            bestOffset = static_cast<size_t>(shifted);
        }

        RemapBuilder remap;
        auto preservedEdges = collectPreservedEdges(*mesh);
        uint64_t nextID = mesh->nextID;

        std::vector<FaceSpec> newFaces;
        newFaces.reserve(mesh->faces.size() + countA * (cuts + 1));
        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
            newFaces.push_back(faceToSpec(*mesh, fi, false));
        }

        // Determine material from first edge of loop A
        uint32_t matSlot = 0;
        uint32_t fFlags = 0;
        auto firstE = mesh->edgeIndex.at(loopAEdges[0]);
        if (!mesh->edgeCorners[firstE].empty()) {
            uint32_t adjF = mesh->cornerFace[mesh->edgeCorners[firstE][0]];
            if (adjF != kInvalidIdx) {
                matSlot = mesh->faces[adjF].materialSlot;
                fFlags = mesh->faces[adjF].flags;
            }
        }

        size_t numQuads = closedA ? n : (n - 1);
        double diag = mesh->cachedBounds.valid ? length(sub(mesh->cachedBounds.max, mesh->cachedBounds.min)) : 1.0;
        double planeTol = std::max(1e-7, diag * 1e-6);
        std::vector<PGVertexRecord> vertices = mesh->vertices;
        vertices.reserve(vertices.size() + n * cuts);
        std::vector<uint64_t> lower = vertsA, upper(n);
        std::vector<PGVec3d> lowPos = a, highPos(n);
        for (uint32_t row = 0; row <= cuts; ++row) {
            const double t = double(row + 1) / (cuts + 1);
            const float v0 = float(row) / (cuts + 1), v1 = float(t);
            for (size_t i = 0; i < n; ++i) {
                const size_t j = (i + bestOffset) % n;
                if (row == cuts) {
                    upper[i] = vertsB[j];
                    highPos[i] = b[j];
                } else {
                    const auto& start = mesh->vertices[mesh->vertIndex.at(vertsA[i])];
                    const auto& end = mesh->vertices[mesh->vertIndex.at(vertsB[j])];
                    upper[i] = nextID++;
                    highPos[i] = lerp(a[i], b[j], t);
                    vertices.push_back({upper[i], highPos[i], float(std::lerp(start.mask, end.mask, t))});
                    remap.createdVertices.push_back(upper[i]);
                }
            }
            for (size_t i = 0; i < numQuads; ++i) {
                const size_t i1 = (i + 1) % n;
                const uint64_t va0 = lower[i], va1 = lower[i1], vb1 = upper[i1], vb0 = upper[i];
                const float u0 = float(i) / numQuads, u1 = float(i + 1) / numQuads;
                const auto& p0 = lowPos[i];
                const auto& p1 = lowPos[i1];
                const auto& p2 = highPos[i1];
                const auto& p3 = highPos[i];
                PGVec3d triN = cross(sub(p1, p0), sub(p2, p0));
                double triNLen = length(triN);
                bool warped = true;
                if (triNLen > 1e-12) {
                    double offPlane = std::abs(dot(mul(triN, 1.0 / triNLen), sub(p3, p0)));
                    warped = offPlane > planeTol;
                }

                if (!warped) {
                    FaceSpec qf;
                    qf.id = nextID++;
                    qf.materialSlot = matSlot;
                    qf.flags = fFlags;
                    qf.vertexIDs = {va0, va1, vb1, vb0};
                    qf.uvs = {{u0, v0}, {u1, v0}, {u1, v1}, {u0, v1}};
                    qf.cornerFlags = {PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE};
                    remap.createdFaces.push_back(qf.id);
                    remap.selectedResult.push_back(qf.id);
                    newFaces.push_back(std::move(qf));
                } else {
                    // Split warped twisted bridge quad deterministically into two planar triangles.
                    FaceSpec t1;
                    t1.id = nextID++;
                    t1.materialSlot = matSlot;
                    t1.flags = fFlags;
                    t1.vertexIDs = {va0, va1, vb1};
                    t1.uvs = {{u0, v0}, {u1, v0}, {u1, v1}};
                    t1.cornerFlags = {PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE};
                    remap.createdFaces.push_back(t1.id);
                    remap.selectedResult.push_back(t1.id);
                    newFaces.push_back(std::move(t1));

                    FaceSpec t2;
                    t2.id = nextID++;
                    t2.materialSlot = matSlot;
                    t2.flags = fFlags;
                    t2.vertexIDs = {va0, vb1, vb0};
                    t2.uvs = {{u0, v0}, {u1, v1}, {u0, v1}};
                    t2.cornerFlags = {PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE};
                    remap.createdFaces.push_back(t2.id);
                    remap.selectedResult.push_back(t2.id);
                    newFaces.push_back(std::move(t2));
                }
            }

            lower.swap(upper);
            lowPos.swap(highPos);
        }

        std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(
            mesh->uuid, nextID, vertices, newFaces, &preservedEdges, false));
        for (size_t e = 0; e < mesh->edges.size(); ++e) {
            if (mesh->edgeCorners[e].empty()) candidate->edges.push_back(mesh->edges[e]);
        }
        if (candidate->edgeIndex.size() != candidate->edges.size()) candidate->rebuildTopology();
        if (mesh->layers) {
            std::vector<uint32_t> source(candidate->corners.size(), kInvalidIdx);
            std::iota(source.begin(), source.begin() + mesh->corners.size(), 0u);
            transferMapLayers(*mesh, *candidate, source);
        }
        PGStatus st = validateAndPublish(candidate.release(), outMesh, outDiagnostics);
        if (st == PG_OK) remap.flush(outRemap);
        return st;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// pg_mesh_fill_loop
// ============================================================================

PGStatus pg_mesh_fill_loop(
    PGMeshRef mesh,
    const uint64_t* edgeIDs,
    size_t edgeCount,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    if (!edgeIDs || edgeCount < 3) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_EDGE, 0, static_cast<double>(edgeCount), 3.0, "Select at least three edges around the opening.");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        DiagBuilder db;
        std::vector<uint64_t> loopVerts;
        bool closed = false;
        if (!orderBoundaryLoop(*mesh, edgeIDs, edgeCount, loopVerts, closed, db)) {
            db.flush(outDiagnostics);
            return db.items.empty() ? PG_ERR_INVALID_ARGUMENT : db.items[0].code;
        }
        if (!closed || loopVerts.size() < 3) {
            db.add(PG_ERR_TOPOLOGY_INVARIANT, PG_DOMAIN_EDGE, edgeIDs[0], "The selected edges do not go all the way around. Select every edge of the opening.");
            db.flush(outDiagnostics);
            return PG_ERR_TOPOLOGY_INVARIANT;
        }

        std::vector<PGVec3d> pts;
        pts.reserve(loopVerts.size());
        for (uint64_t vid : loopVerts) {
            pts.push_back(mesh->vertices[mesh->vertIndex.at(vid)].position);
        }
        PGVec3d fn = computeNewellNormal(pts);
        if (lengthSq(fn) < 0.5) {
            db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_EDGE, edgeIDs[0], "The opening is flat like a line, so no face fits there.");
            db.flush(outDiagnostics);
            return PG_ERR_DEGENERATE_GEOMETRY;
        }

        // Compute planar UVs in dominant projection
        int uAxis = 0, vAxis = 1; double signFlip = 1.0;
        buildProjectionBasis(fn, uAxis, vAxis, signFlip);
        double minU = 1e30, maxU = -1e30, minV = 1e30, maxV = -1e30;
        std::vector<Vec2d> p2(pts.size());
        for (size_t i = 0; i < pts.size(); ++i) {
            p2[i] = project2D(pts[i], uAxis, vAxis, signFlip);
            minU = std::min(minU, p2[i].x); maxU = std::max(maxU, p2[i].x);
            minV = std::min(minV, p2[i].y); maxV = std::max(maxV, p2[i].y);
        }
        double spanU = std::max(maxU - minU, 1e-6);
        double spanV = std::max(maxV - minV, 1e-6);

        RemapBuilder remap;
        auto preservedEdges = collectPreservedEdges(*mesh);
        uint64_t nextID = mesh->nextID;

        std::vector<FaceSpec> newFaces;
        newFaces.reserve(mesh->faces.size() + 1);
        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
            newFaces.push_back(faceToSpec(*mesh, fi, false));
        }

        uint32_t matSlot = 0;
        auto firstE = mesh->edgeIndex.at(edgeIDs[0]);
        if (!mesh->edgeCorners[firstE].empty()) {
            uint32_t adjF = mesh->cornerFace[mesh->edgeCorners[firstE][0]];
            if (adjF != kInvalidIdx) matSlot = mesh->faces[adjF].materialSlot;
        }

        // The cap takes the colors of the faces around it, and its own UV layout.
        LayerSources sources(*mesh);
        for (uint32_t i = 0; i < mesh->corners.size(); ++i) sources.add(i);
        std::unordered_map<uint64_t, uint32_t> around;
        for (size_t i = 0; mesh->layers && i < edgeCount; ++i) {
            for (const auto ci : mesh->edgeCorners[mesh->edgeIndex.at(edgeIDs[i])])
                for (const auto loop : {ci, mesh->cornerNext[ci]}) around.emplace(mesh->corners[loop].vertexID, loop);
        }
        for (const auto id : loopVerts) {
            const auto it = around.find(id);
            sources.add(it == around.end() ? LayerSources::kNone : LayerSources::colorOnly(it->second));
        }

        FaceSpec cap;
        cap.id = nextID++;
        cap.materialSlot = matSlot;
        cap.flags = 0;
        cap.vertexIDs = loopVerts;
        for (size_t i = 0; i < p2.size(); ++i) {
            cap.uvs.push_back({
                static_cast<float>((p2[i].x - minU) / spanU),
                static_cast<float>((p2[i].y - minV) / spanV)
            });
            cap.cornerFlags.push_back(PG_CORNER_NONE);
        }
        remap.createdFaces.push_back(cap.id);
        remap.selectedResult.push_back(cap.id);
        newFaces.push_back(std::move(cap));

        std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(mesh->uuid, nextID, mesh->vertices, newFaces, &preservedEdges, false));
        sources.carry(*candidate);
        PGStatus st = validateAndPublish(candidate.release(), outMesh, outDiagnostics);
        if (st == PG_OK) remap.flush(outRemap);
        return st;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// pg_mesh_merge_vertices & pg_mesh_weld_by_distance
// ============================================================================

namespace {

PGStatus applyVertexMergeMap(
    PGMeshRef mesh,
    const std::unordered_map<uint64_t, uint64_t>& mergeToTarget,
    const std::unordered_map<uint64_t, PGVec3d>& newTargetPositions,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics,
    const std::unordered_map<uint64_t, float>* modifierMasks = nullptr
) {
    RemapBuilder remap;
    remap.discardedSplitNormals = !modifierMasks && meshHasSplitNormals(*mesh);
    remap.mergedCount = mergeToTarget.size();

    // Preserve edge marks and the stronger crease across merged edges.
    std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash> preservedEdges;
    for (const auto& e : mesh->edges) {
        uint64_t a = mergeToTarget.count(e.v0) ? mergeToTarget.at(e.v0) : e.v0;
        uint64_t b = mergeToTarget.count(e.v1) ? mergeToTarget.at(e.v1) : e.v1;
        if (a == b) {
            remap.deletedEdges.push_back(e.id);
            continue;
        }
        EdgeKey ek(a, b);
        auto it = preservedEdges.find(ek);
        if (it == preservedEdges.end()) {
            preservedEdges.emplace(ek, std::make_pair(e.id, e.flags));
        } else {
            auto& prior = it->second.second;
            prior = joinEdgeFlags(prior, e.flags);
            remap.edgeRemaps.push_back({e.id, it->second.first});
        }
    }

    std::vector<PGVertexRecord> newVerts;
    newVerts.reserve(mesh->vertices.size());
    for (const auto& v : mesh->vertices) {
        if (mergeToTarget.count(v.id)) {
            remap.deletedVertices.push_back(v.id);
            remap.vertexRemaps.push_back({v.id, mergeToTarget.at(v.id)});
            continue;
        }
        PGVertexRecord nv = v;
        auto pit = newTargetPositions.find(v.id);
        if (pit != newTargetPositions.end()) nv.position = pit->second;
        if (modifierMasks) {
            auto mask = modifierMasks->find(v.id);
            if (mask != modifierMasks->end()) nv.mask = mask->second;
        }
        newVerts.push_back(nv);
    }

    std::vector<FaceSpec> newFaces;
    newFaces.reserve(mesh->faces.size());
    for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
        const auto& f = mesh->faces[fi];
        FaceSpec fs;
        fs.id = f.id;
        fs.materialSlot = f.materialSlot;
        fs.flags = f.flags;
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            const auto& c = mesh->corners[f.cornerStart + k];
            uint64_t vid = mergeToTarget.count(c.vertexID) ? mergeToTarget.at(c.vertexID) : c.vertexID;
            if (!fs.vertexIDs.empty() && fs.vertexIDs.back() == vid) continue;
            fs.vertexIDs.push_back(vid);
            fs.uvs.push_back(c.uv);
            fs.splitNormals.push_back(c.splitNormal);
            fs.cornerFlags.push_back(modifierMasks ? c.flags : c.flags & ~static_cast<uint32_t>(PG_CORNER_HAS_SPLIT_NORMAL));
            fs.cornerIDs.push_back(c.id);
        }
        if (fs.vertexIDs.size() > 1 && fs.vertexIDs.front() == fs.vertexIDs.back()) {
            fs.vertexIDs.pop_back();
            fs.uvs.pop_back();
            fs.splitNormals.pop_back();
            fs.cornerFlags.pop_back();
            fs.cornerIDs.pop_back();
        }
        if (fs.vertexIDs.size() < 3) {
            remap.deletedFaces.push_back(f.id);
            continue;
        }
        newFaces.push_back(std::move(fs));
    }

    // A merge removes exactly the mapped vertices. A face-only rebuild would
    // also silently prune loose points, wires and the secondary corner maps.
    std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(
        mesh->uuid, mesh->nextID, newVerts, newFaces, &preservedEdges, false));
    if (candidate->edges.size() < preservedEdges.size()) {
        for (const auto& edge : mesh->edges) {
            auto mapped = [&](uint64_t v) {
                auto it = mergeToTarget.find(v);
                return it == mergeToTarget.end() ? v : it->second;
            };
            EdgeKey key(mapped(edge.v0), mapped(edge.v1));
            if (key.a == key.b) continue;
            const auto& [id, flags] = preservedEdges.at(key);
            if (edge.id != id || candidate->edgeIndex.find(id) != candidate->edgeIndex.end()) continue;
            auto wire = edge;
            wire.v0 = key.a;
            wire.v1 = key.b;
            wire.flags = flags;
            candidate->edges.push_back(wire);
        }
        candidate->rebuildTopology();
    }
    if (mesh->layers) {
        std::vector<uint32_t> source;
        source.reserve(candidate->corners.size());
        for (const auto& corner : candidate->corners) source.push_back(mesh->cornerIndex.at(corner.id));
        transferMapLayers(*mesh, *candidate, source);
    }
    PGStatus st = validateAndPublish(candidate.release(), outMesh, outDiagnostics);
    if (st == PG_OK) remap.flush(outRemap);
    return st;
}

} // namespace

PGStatus pg_mesh_merge_vertices(
    PGMeshRef mesh,
    const uint64_t* vertexIDs,
    size_t vertexCount,
    bool toActive,
    uint64_t activeVertexID,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    if (!vertexIDs || vertexCount < 2) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_VERTEX, 0, "Select at least two vertices to merge.");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    try {
        std::vector<uint64_t> valid;
        std::unordered_set<uint64_t> seen;
        for (size_t i = 0; i < vertexCount; ++i) {
            if (mesh->vertIndex.count(vertexIDs[i]) && seen.insert(vertexIDs[i]).second) {
                valid.push_back(vertexIDs[i]);
            }
        }
        if (valid.size() < 2) {
            DiagBuilder db;
            db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_VERTEX, 0, "Select at least two different vertices to merge.");
            db.flush(outDiagnostics);
            return PG_ERR_INVALID_ARGUMENT;
        }

        uint64_t targetID = (toActive && seen.count(activeVertexID)) ? activeVertexID : valid[0];
        PGVec3d targetPos{0, 0, 0};
        if (toActive && seen.count(activeVertexID)) {
            targetPos = mesh->vertices[mesh->vertIndex.at(targetID)].position;
        } else {
            for (uint64_t vid : valid) {
                targetPos = add(targetPos, mesh->vertices[mesh->vertIndex.at(vid)].position);
            }
            targetPos = mul(targetPos, 1.0 / static_cast<double>(valid.size()));
        }

        std::unordered_map<uint64_t, uint64_t> mergeMap;
        for (uint64_t vid : valid) {
            if (vid != targetID) mergeMap[vid] = targetID;
        }
        std::unordered_map<uint64_t, PGVec3d> targetPosMap{{targetID, targetPos}};
        return applyVertexMergeMap(mesh, mergeMap, targetPosMap, outMesh, outRemap, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

static PGStatus weldByDistance(
    PGMeshRef mesh,
    const uint64_t* vertexIDs,
    size_t vertexCount,
    double distance,
    bool connectedOnly,
    bool modifier,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    if (!isFinite(distance) || distance < 0.0) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_VERTEX, 0, distance, 0.0, "Use a distance of 0 or more.");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        std::vector<uint32_t> candidates;
        if (!vertexIDs || vertexCount == 0) {
            candidates.resize(mesh->vertices.size());
            std::iota(candidates.begin(), candidates.end(), 0u);
        } else {
            std::unordered_set<uint32_t> seen;
            for (size_t i = 0; i < vertexCount; ++i) {
                auto it = mesh->vertIndex.find(vertexIDs[i]);
                if (it != mesh->vertIndex.end() && seen.insert(it->second).second) {
                    candidates.push_back(it->second);
                }
            }
        }

        // Spatial grid hash for fast clustering
        size_t n = candidates.size();
        std::vector<size_t> parent(n);
        std::iota(parent.begin(), parent.end(), 0);
        auto findRoot = [&](size_t x) {
            while (parent[x] != x) { parent[x] = parent[parent[x]]; x = parent[x]; }
            return x;
        };
        auto unite = [&](size_t a, size_t b) {
            a = findRoot(a); b = findRoot(b);
            if (a == b) return;
            if (mesh->vertices[candidates[a]].id < mesh->vertices[candidates[b]].id) parent[b] = a;
            else parent[a] = b;
        };

        double cellSize = std::max(distance, 1e-6);
        double d2Max = distance * distance;

        struct CellKey {
            int64_t x, y, z;
            bool operator==(const CellKey& o) const { return x == o.x && y == o.y && z == o.z; }
        };
        struct CellKeyHash {
            size_t operator()(const CellKey& k) const noexcept {
                uint64_t h = static_cast<uint64_t>(k.x) * 73856093ULL ^
                             static_cast<uint64_t>(k.y) * 19349663ULL ^
                             static_cast<uint64_t>(k.z) * 83492791ULL;
                return static_cast<size_t>(h);
            }
        };

        if (connectedOnly) {
            // Modifier inputs always include all vertices, in storage order.
            for (const auto& edge : mesh->edges) {
                const auto a = mesh->vertIndex.at(edge.v0), b = mesh->vertIndex.at(edge.v1);
                if (distSq(mesh->vertices[a].position, mesh->vertices[b].position) <= d2Max) unite(a, b);
            }
        } else {
            auto cell = [cellSize](double coordinate) {
                // Leave room for +/-1 neighbor probes even on extreme coordinates.
                return static_cast<int64_t>(std::clamp(std::floor(coordinate / cellSize), -0x1p62, 0x1p62));
            };
            std::unordered_map<CellKey, std::vector<size_t>, CellKeyHash> grid;
            grid.reserve(n);
            for (size_t i = 0; i < n; ++i) {
                const auto& p = mesh->vertices[candidates[i]].position;
                const CellKey key{cell(p.x), cell(p.y), cell(p.z)};
                // Coincident samples have identical neighbors. Only index the
                // first, but keep every sample for ID remapping and averaging.
                auto& bucket = grid[key];
                auto same = std::find_if(bucket.begin(), bucket.end(), [&](size_t j) {
                    const auto& q = mesh->vertices[candidates[j]].position;
                    return p.x == q.x && p.y == q.y && p.z == q.z;
                });
                if (same != bucket.end()) {
                    unite(i, *same);
                    continue;
                }
                if (distance == 0) {
                    bucket.push_back(i);
                    continue;
                }
                for (int dx = -1; dx <= 1; ++dx) {
                    for (int dy = -1; dy <= 1; ++dy) {
                        for (int dz = -1; dz <= 1; ++dz) {
                            auto it = grid.find({key.x + dx, key.y + dy, key.z + dz});
                            if (it == grid.end()) continue;
                            for (size_t j : it->second) {
                                if (distSq(p, mesh->vertices[candidates[j]].position) <= d2Max) unite(i, j);
                            }
                        }
                    }
                }
                bucket.push_back(i);
            }
        }

        // Do not allocate cluster records for unaffected vertices.
        struct Cluster {
            PGVec3d position;
            double mask;
            size_t count;
        };
        std::unordered_map<uint64_t, Cluster> clusters;
        std::unordered_map<uint64_t, uint64_t> mergeMap;
        for (size_t i = 0; i < n; ++i) {
            auto root = findRoot(i);
            if (root == i) continue;
            const auto& vertex = mesh->vertices[candidates[i]];
            const auto& target = mesh->vertices[candidates[root]];
            auto& group = clusters.try_emplace(target.id, Cluster{target.position, target.mask, 1}).first->second;
            group.position = add(group.position, vertex.position);
            group.mask += vertex.mask;
            ++group.count;
            mergeMap.emplace(vertex.id, target.id);
        }
        std::unordered_map<uint64_t, PGVec3d> targetPosMap;
        std::unordered_map<uint64_t, float> targetMasks;
        for (const auto& [id, group] : clusters) {
            targetPosMap.emplace(id, mul(group.position, 1.0 / group.count));
            if (modifier) targetMasks.emplace(id, static_cast<float>(group.mask / group.count));
        }

        if (mergeMap.empty()) {
            *outMesh = pg_mesh_clone(mesh);
            if (!*outMesh) return PG_ERR_OUT_OF_MEMORY;
            RemapBuilder rb;
            rb.mergedCount = 0;
            rb.flush(outRemap);
            return PG_OK;
        }
        return applyVertexMergeMap(mesh, mergeMap, targetPosMap, outMesh, outRemap, outDiagnostics,
                                   modifier ? &targetMasks : nullptr);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

PGStatus pg_mesh_weld_by_distance(
    PGMeshRef mesh,
    const uint64_t* vertexIDs,
    size_t vertexCount,
    double distance,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
) {
    return weldByDistance(mesh, vertexIDs, vertexCount, distance, false, false, outMesh, outRemap, outDiagnostics);
}

PGStatus pg_modifier_weld(
    PGMeshRef mesh, double distance, bool connectedOnly,
    PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics
) {
    if (outMesh) *outMesh = nullptr;
    return weldByDistance(mesh, nullptr, 0, distance, connectedOnly, true, outMesh, nullptr, outDiagnostics);
}

// ============================================================================
// pg_mesh_split_edges
// ============================================================================

PGStatus pg_mesh_split_edges(
    PGMeshRef mesh,
    const uint64_t* edgeIDs,
    size_t edgeCount,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    if (!edgeIDs || edgeCount == 0) {
        *outMesh = pg_mesh_clone(mesh);
        RemapBuilder rb;
        rb.flush(outRemap);
        return PG_OK;
    }

    try {
        std::unordered_set<uint32_t> splitEdges;
        std::unordered_set<uint32_t> touchedVerts;
        for (size_t i = 0; i < edgeCount; ++i) {
            auto eit = mesh->edgeIndex.find(edgeIDs[i]);
            if (eit != mesh->edgeIndex.end()) {
                splitEdges.insert(eit->second);
                touchedVerts.insert(mesh->vertIndex.at(mesh->edges[eit->second].v0));
                touchedVerts.insert(mesh->vertIndex.at(mesh->edges[eit->second].v1));
            }
        }
        if (splitEdges.empty()) {
            *outMesh = pg_mesh_clone(mesh);
            RemapBuilder rb;
            rb.flush(outRemap);
            return PG_OK;
        }

        RemapBuilder remap;
        uint64_t nextID = mesh->nextID;
        std::vector<PGVertexRecord> newVerts = mesh->vertices;
        // Map (faceIdx, oldVertID) -> newVertID
        std::unordered_map<uint64_t, uint64_t> cornerVertRemap;
        auto fvKey = [](uint32_t fi, uint32_t vi) {
            return (static_cast<uint64_t>(fi) << 32) | static_cast<uint64_t>(vi);
        };

        for (uint32_t vi : touchedVerts) {
            const auto& vCorners = mesh->vertexCorners[vi];
            if (vCorners.size() <= 1) continue;

            // Collect incident faces at vi
            std::vector<uint32_t> incFaces;
            std::unordered_map<uint32_t, size_t> fLocal;
            for (uint32_t ci : vCorners) {
                uint32_t fi = mesh->cornerFace[ci];
                if (fi != kInvalidIdx && !fLocal.count(fi)) {
                    fLocal[fi] = incFaces.size();
                    incFaces.push_back(fi);
                }
            }

            // Build adjacency across NON-split edges incident to vi
            std::vector<std::vector<size_t>> adj(incFaces.size());
            for (size_t k = 0; k < incFaces.size(); ++k) {
                uint32_t fi = incFaces[k];
                const auto& f = mesh->faces[fi];
                for (uint32_t j = 0; j < f.cornerCount; ++j) {
                    uint32_t ci = f.cornerStart + j;
                    if (mesh->corners[ci].vertexID != mesh->vertices[vi].id) continue;
                    uint32_t prevCi = f.cornerStart + ((j + f.cornerCount - 1) % f.cornerCount);
                    uint32_t pair[2] = {ci, prevCi};
                    for (uint32_t cIdx : pair) {
                        uint32_t ei = mesh->edgeIndex.at(mesh->corners[cIdx].edgeID);
                        if (splitEdges.count(ei)) continue;
                        uint32_t tw = mesh->cornerTwin[cIdx];
                        if (tw == kInvalidIdx) continue;
                        uint32_t nbF = mesh->cornerFace[tw];
                        auto it = fLocal.find(nbF);
                        if (it != fLocal.end()) adj[k].push_back(it->second);
                    }
                }
            }

            // Connected components of incFaces
            std::vector<int> comp(incFaces.size(), -1);
            int numComps = 0;
            for (size_t k = 0; k < incFaces.size(); ++k) {
                if (comp[k] != -1) continue;
                std::queue<size_t> q;
                comp[k] = numComps;
                q.push(k);
                while (!q.empty()) {
                    size_t u = q.front(); q.pop();
                    for (size_t nb : adj[u]) {
                        if (comp[nb] == -1) { comp[nb] = numComps; q.push(nb); }
                    }
                }
                numComps++;
            }

            if (numComps > 1) {
                std::vector<uint64_t> compVertID(numComps, mesh->vertices[vi].id);
                for (int c = 1; c < numComps; ++c) {
                    uint64_t nid = nextID++;
                    PGVertexRecord nv = mesh->vertices[vi];
                    nv.id = nid;
                    newVerts.push_back(nv);
                    compVertID[c] = nid;
                    remap.createdVertices.push_back(nid);
                    remap.vertexRemaps.push_back({mesh->vertices[vi].id, nid});
                }
                for (size_t k = 0; k < incFaces.size(); ++k) {
                    if (comp[k] > 0) {
                        cornerVertRemap[fvKey(incFaces[k], vi)] = compVertID[comp[k]];
                    }
                }
            }
        }

        // Preserve edge flags (including on duplicated split edges!)
        auto preservedEdges = collectPreservedEdges(*mesh);
        std::vector<FaceSpec> newFaces;
        newFaces.reserve(mesh->faces.size());
        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
            FaceSpec fs = faceToSpec(*mesh, fi, false);
            for (size_t k = 0; k < fs.vertexIDs.size(); ++k) {
                uint32_t vi = mesh->vertIndex.at(fs.vertexIDs[k]);
                auto it = cornerVertRemap.find(fvKey(fi, vi));
                if (it != cornerVertRemap.end()) fs.vertexIDs[k] = it->second;
            }
            // Propagate original edge flags onto new split edge endpoints
            const auto& origF = mesh->faces[fi];
            for (size_t k = 0; k < fs.vertexIDs.size(); ++k) {
                uint64_t u = fs.vertexIDs[k];
                uint64_t v = fs.vertexIDs[(k + 1) % fs.vertexIDs.size()];
                EdgeKey ek(u, v);
                if (!preservedEdges.count(ek)) {
                    uint64_t origEID = mesh->corners[origF.cornerStart + k].edgeID;
                    uint32_t origFlags = mesh->edges[mesh->edgeIndex.at(origEID)].flags;
                    uint64_t newEID = nextID++;
                    preservedEdges[ek] = {newEID, origFlags};
                    remap.edgeRemaps.push_back({origEID, newEID});
                    remap.createdEdges.push_back(newEID);
                }
            }
            newFaces.push_back(std::move(fs));
        }

        std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(mesh->uuid, nextID, newVerts, newFaces, &preservedEdges, true));
        if (mesh->layers) {
            // Faces and corners keep their order. Only points and edges are doubled.
            std::vector<uint32_t> source;
            for (const auto& f : mesh->faces) for (uint32_t k = 0; k < f.cornerCount; ++k) source.push_back(f.cornerStart + k);
            transferMapLayers(*mesh, *candidate, source);
        }
        PGStatus st = validateAndPublish(candidate.release(), outMesh, outDiagnostics);
        if (st == PG_OK) remap.flush(outRemap);
        return st;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// pg_mesh_delete_elements
// ============================================================================

PGStatus pg_mesh_delete_elements(
    PGMeshRef mesh,
    PGDomain domain,
    const uint64_t* elementIDs,
    size_t count,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    if (!elementIDs || count == 0) {
        *outMesh = pg_mesh_clone(mesh);
        RemapBuilder rb;
        rb.flush(outRemap);
        return PG_OK;
    }

    try {
        std::unordered_set<uint32_t> facesToDelete;
        std::unordered_set<uint64_t> explicitDelVerts, explicitDelEdges;

        if (domain == PG_DOMAIN_FACE) {
            for (size_t i = 0; i < count; ++i) {
                auto it = mesh->faceIndex.find(elementIDs[i]);
                if (it != mesh->faceIndex.end()) facesToDelete.insert(it->second);
            }
        } else if (domain == PG_DOMAIN_EDGE) {
            for (size_t i = 0; i < count; ++i) {
                auto it = mesh->edgeIndex.find(elementIDs[i]);
                if (it != mesh->edgeIndex.end()) {
                    explicitDelEdges.insert(elementIDs[i]);
                    for (uint32_t ci : mesh->edgeCorners[it->second]) {
                        if (mesh->cornerFace[ci] != kInvalidIdx) facesToDelete.insert(mesh->cornerFace[ci]);
                    }
                }
            }
        } else if (domain == PG_DOMAIN_VERTEX) {
            for (size_t i = 0; i < count; ++i) {
                auto it = mesh->vertIndex.find(elementIDs[i]);
                if (it != mesh->vertIndex.end()) {
                    explicitDelVerts.insert(elementIDs[i]);
                    for (uint32_t ci : mesh->vertexCorners[it->second]) {
                        if (mesh->cornerFace[ci] != kInvalidIdx) facesToDelete.insert(mesh->cornerFace[ci]);
                    }
                }
            }
        } else if (domain == PG_DOMAIN_CORNER) {
            for (size_t i = 0; i < count; ++i) {
                auto it = mesh->cornerIndex.find(elementIDs[i]);
                if (it != mesh->cornerIndex.end() && mesh->cornerFace[it->second] != kInvalidIdx) {
                    facesToDelete.insert(mesh->cornerFace[it->second]);
                }
            }
        }

        RemapBuilder remap;
        // Prune only what belonged to the deleted region. A separate loose
        // point or wire can be the start of another part of the model.
        auto candidate = std::make_unique<PGMeshOpaque>();
        std::memcpy(candidate->uuid, mesh->uuid, sizeof(candidate->uuid));
        candidate->nextID = mesh->nextID;
        std::vector<uint32_t> source;
        if (mesh->layers) source.reserve(mesh->corners.size());
        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) {
            auto f = mesh->faces[fi];
            if (facesToDelete.contains(fi)) {
                remap.deletedFaces.push_back(f.id);
                continue;
            }
            const uint32_t start = f.cornerStart;
            f.cornerStart = static_cast<uint32_t>(candidate->corners.size());
            candidate->faces.push_back(f);
            for (uint32_t i = 0; i < f.cornerCount; ++i) {
                candidate->corners.push_back(mesh->corners[start+i]);
                if (mesh->layers) source.push_back(start+i);
            }
        }
        std::vector<uint8_t> keep(mesh->vertices.size());
        for (size_t i = 0; i < mesh->edges.size(); ++i) {
            const auto& e = mesh->edges[i];
            const auto uses = mesh->edgeCorners[i];
            const bool removed = explicitDelEdges.contains(e.id) || explicitDelVerts.contains(e.v0) ||
                explicitDelVerts.contains(e.v1) || (!uses.empty() && std::all_of(uses.begin(),uses.end(),
                    [&](uint32_t ci) { return facesToDelete.contains(mesh->cornerFace[ci]); }));
            if (removed) {
                remap.deletedEdges.push_back(e.id);
                continue;
            }
            candidate->edges.push_back(e);
            keep[mesh->vertIndex.at(e.v0)] = keep[mesh->vertIndex.at(e.v1)] = 1;
        }
        for (size_t i = 0; i < mesh->vertices.size(); ++i) {
            const auto& vertex = mesh->vertices[i];
            if (keep[i] || (mesh->vertexEdges[i].empty() && !explicitDelVerts.contains(vertex.id)))
                candidate->vertices.push_back(vertex);
            else remap.deletedVertices.push_back(vertex.id);
        }
        candidate->rebuildTopology();
        transferMapLayers(*mesh,*candidate,source);
        PGStatus st = validateAndPublish(candidate.release(), outMesh, outDiagnostics);
        if (st == PG_OK) remap.flush(outRemap);
        return st;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// pg_mesh_dissolve_edges
// ============================================================================

PGStatus pg_mesh_dissolve_edges(
    PGMeshRef mesh,
    const uint64_t* edgeIDs,
    size_t edgeCount,
    PGMeshRef* outMesh,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    if (!edgeIDs || edgeCount == 0) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_EDGE, 0, "Select at least one edge to dissolve.");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        DiagBuilder db;
        std::unordered_set<uint32_t> toDissolve;
        for (size_t i = 0; i < edgeCount; ++i) {
            auto eit = mesh->edgeIndex.find(edgeIDs[i]);
            if (eit == mesh->edgeIndex.end()) {
                db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_EDGE, edgeIDs[i], "The selected edge is not there any more. Select it again.");
                db.flush(outDiagnostics);
                return PG_ERR_INVALID_ARGUMENT;
            }
            uint32_t ei = eit->second;
            const auto& ec = mesh->edgeCorners[ei];
            if (ec.size() != 2 || mesh->cornerTwin[ec[0]] == kInvalidIdx) {
                db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_EDGE, edgeIDs[i], "Only an edge between two faces can be dissolved. Leave edges at an opening out of the selection.");
                db.flush(outDiagnostics);
                return PG_ERR_UNSUPPORTED_OPERATION;
            }
            uint32_t f0 = mesh->cornerFace[ec[0]];
            uint32_t f1 = mesh->cornerFace[ec[1]];
            if (f0 == f1) {
                db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_EDGE, edgeIDs[i], "The same face lies on both sides of this edge. Leave it out of the selection.");
                db.flush(outDiagnostics);
                return PG_ERR_UNSUPPORTED_OPERATION;
            }
            // Check coplanarity
            PGVec3d n0 = pg_mesh_face_normal(mesh, mesh->faces[f0].id);
            PGVec3d n1 = pg_mesh_face_normal(mesh, mesh->faces[f1].id);
            if (dot(n0, n1) < 0.995) {
                db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_EDGE, edgeIDs[i], dot(n0, n1), 0.995, "The faces beside this edge do not lie in one plane, so they cannot become one face. Leave it out of the selection.");
                db.flush(outDiagnostics);
                return PG_ERR_UNSUPPORTED_OPERATION;
            }
            toDissolve.insert(ei);
        }

        // Group faces connected by dissolved edges using Union-Find
        size_t nf = mesh->faces.size();
        std::vector<size_t> fParent(nf);
        std::iota(fParent.begin(), fParent.end(), 0);
        auto findF = [&](size_t x) {
            while (fParent[x] != x) { fParent[x] = fParent[fParent[x]]; x = fParent[x]; }
            return x;
        };
        for (uint32_t ei : toDissolve) {
            uint32_t f0 = mesh->cornerFace[mesh->edgeCorners[ei][0]];
            uint32_t f1 = mesh->cornerFace[mesh->edgeCorners[ei][1]];
            size_t r0 = findF(f0), r1 = findF(f1);
            if (r0 != r1) fParent[r1] = r0;
        }

        std::unordered_map<size_t, std::vector<uint32_t>> groups;
        for (uint32_t fi = 0; fi < nf; ++fi) groups[findF(fi)].push_back(fi);

        RemapBuilder remap;
        remap.discardedSplitNormals = meshHasSplitNormals(*mesh);
        auto preservedEdges = collectPreservedEdges(*mesh);
        uint64_t nextID = mesh->nextID;

        std::vector<FaceSpec> newFaces;
        LayerSources sources(*mesh);
        for (const auto& [root, fList] : groups) {
            if (fList.size() == 1) {
                const auto& only = mesh->faces[fList[0]];
                for (uint32_t k = 0; k < only.cornerCount; ++k) sources.add(only.cornerStart + k);
                newFaces.push_back(faceToSpec(*mesh, fList[0], false));
                continue;
            }
            // Trace outer boundary of merged face group (corners whose twin is NOT in the same group)
            std::unordered_set<uint32_t> gSet(fList.begin(), fList.end());
            struct DirHalf { uint64_t v0, v1; PGVec2f uv; uint32_t corner; };
            std::unordered_map<uint64_t, DirHalf> outMap;
            size_t boundCount = 0;

            for (uint32_t fi : fList) {
                const auto& f = mesh->faces[fi];
                for (uint32_t k = 0; k < f.cornerCount; ++k) {
                    uint32_t ci = f.cornerStart + k;
                    uint32_t tw = mesh->cornerTwin[ci];
                    if (tw != kInvalidIdx && gSet.count(mesh->cornerFace[tw])) continue; // internal dissolved edge
                    uint32_t ni = mesh->cornerNext[ci];
                    uint64_t v0 = mesh->corners[ci].vertexID;
                    uint64_t v1 = mesh->corners[ni].vertexID;
                    if (outMap.count(v0)) {
                        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_VERTEX, v0, "The joined face would touch itself. Select fewer edges.");
                        db.flush(outDiagnostics);
                        return PG_ERR_UNSUPPORTED_OPERATION;
                    }
                    outMap[v0] = {v0, v1, mesh->corners[ci].uv, ci};
                    boundCount++;
                }
            }

            if (boundCount < 3) {
                db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, mesh->faces[fList[0]].id, "The joined face would have no area. Select fewer edges.");
                db.flush(outDiagnostics);
                return PG_ERR_DEGENERATE_GEOMETRY;
            }

            FaceSpec merged;
            merged.id = nextID++;
            merged.materialSlot = mesh->faces[fList[0]].materialSlot;
            merged.flags = mesh->faces[fList[0]].flags;

            uint64_t startV = outMap.begin()->first;
            uint64_t cur = startV;
            size_t traced = 0;
            do {
                auto it = outMap.find(cur);
                if (it == outMap.end()) break;
                merged.vertexIDs.push_back(it->second.v0);
                merged.uvs.push_back(it->second.uv);
                sources.add(it->second.corner);
                merged.cornerFlags.push_back(PG_CORNER_NONE);
                cur = it->second.v1;
                traced++;
            } while (cur != startV && traced <= boundCount);

            if (cur != startV || traced != boundCount) {
                db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, mesh->faces[fList[0]].id, "The joined face would have a hole. Select fewer edges.");
                db.flush(outDiagnostics);
                return PG_ERR_UNSUPPORTED_OPERATION;
            }

            for (uint32_t fi : fList) {
                remap.deletedFaces.push_back(mesh->faces[fi].id);
                remap.faceRemaps.push_back({mesh->faces[fi].id, merged.id});
            }
            remap.createdFaces.push_back(merged.id);
            remap.selectedResult.push_back(merged.id);
            newFaces.push_back(std::move(merged));
        }

        for (uint32_t ei : toDissolve) remap.deletedEdges.push_back(mesh->edges[ei].id);

        std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(mesh->uuid, nextID, mesh->vertices, newFaces, &preservedEdges, true));
        sources.carry(*candidate);
        PGStatus st = validateAndPublish(candidate.release(), outMesh, outDiagnostics);
        if (st == PG_OK) remap.flush(outRemap);
        return st;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// pg_mesh_separate_faces
// ============================================================================

PGStatus pg_mesh_separate_faces(
    PGMeshRef mesh,
    const uint64_t* faceIDs,
    size_t faceCount,
    const uint8_t newMeshUUID[16],
    PGMeshRef* outRemaining,
    PGMeshRef* outSeparated,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(mesh, outDiagnostics) || !outRemaining || !outSeparated) {
        return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    }
    if (!faceIDs || faceCount == 0) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Select at least one face to separate.");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        std::unordered_set<uint32_t> sel;
        for (size_t i = 0; i < faceCount; ++i) {
            auto it = mesh->faceIndex.find(faceIDs[i]);
            if (it != mesh->faceIndex.end()) sel.insert(it->second);
        }
        if (sel.empty()) {
            DiagBuilder db;
            db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "The selected faces are not there any more. Select them again.");
            db.flush(outDiagnostics);
            return PG_ERR_INVALID_ARGUMENT;
        }

        // Traverse each original buffer in order. Shared boundary vertices and
        // edges belong to both parts. Unselected points and wires stay home.
        auto partition = [&](bool separate) {
            auto out = std::make_unique<PGMeshOpaque>();
            std::memcpy(out->uuid, separate && newMeshUUID ? newMeshUUID : mesh->uuid, 16);
            out->nextID = mesh->nextID;
            std::vector<uint8_t> vertices(mesh->vertices.size()), edges(mesh->edges.size());
            std::vector<uint32_t> source;
            for (uint32_t i = 0; i < mesh->faces.size(); ++i) {
                if (sel.contains(i) != separate) continue;
                auto face = mesh->faces[i];
                auto start = face.cornerStart;
                face.cornerStart = static_cast<uint32_t>(out->corners.size());
                out->faces.push_back(face);
                for (uint32_t j = start; j < start + face.cornerCount; ++j) {
                    const auto& corner = mesh->corners[j];
                    out->corners.push_back(corner);
                    edges[mesh->edgeIndex.at(corner.edgeID)] = 1;
                    vertices[mesh->cornerVert[j]] = 1;
                    if (mesh->layers) source.push_back(j);
                }
            }
            for (size_t i = 0; i < edges.size(); ++i) {
                const auto& edge = mesh->edges[i];
                if (!separate && mesh->edgeCorners[i].empty()) {
                    vertices[mesh->vertIndex.at(edge.v0)] = 1;
                    vertices[mesh->vertIndex.at(edge.v1)] = 1;
                } else if (!edges[i]) continue;
                out->edges.push_back(edge);
            }
            for (size_t i = 0; i < vertices.size(); ++i) {
                if (vertices[i] || (!separate && mesh->vertexEdges[i].empty()))
                    out->vertices.push_back(mesh->vertices[i]);
            }
            out->rebuildTopology();
            transferMapLayers(*mesh, *out, source);
            return out;
        };
        auto remaining = partition(false);
        auto separated = partition(true);
        auto status = pg_mesh_validate(remaining.get(), outDiagnostics);
        if (status != PG_OK) return status;
        status = pg_mesh_validate(separated.get(), outDiagnostics);
        if (status != PG_OK) return status;
        *outRemaining = remaining.release();
        *outSeparated = separated.release();
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// pg_mesh_join_meshes
// ============================================================================

// Layer IDs are local to a mesh. Match by name, retain the destination's
// identities and append new names without stealing an existing binding.
static bool joinLayers(const PGMeshOpaque& a, const PGMeshOpaque& b, PGMeshOpaque& dst,
                       const std::vector<uint32_t>& secondaryOrder) {
    if (!a.layers && !b.layers) return true;
    const PGMeshLayers defaults;
    const auto& left = a.layers ? *a.layers : defaults;
    const auto& right = b.layers ? *b.layers : defaults;
    auto out = std::make_shared<PGMeshLayers>(left);
    auto named = [](const PGMapList& list, const std::string& name) -> const PGMeshLayer* {
        for (const auto& map : list.maps) if (map.name == name) return &map;
        return nullptr;
    };
    auto extend = [&](PGMapList& target, const PGMapList& from) {
        if (target.maps.empty()) { target = from; return true; }
        for (const auto& map : from.maps) {
            if (named(target, map.name)) continue;
            if (target.maps.size() >= kPGMaxLayerCount || target.next == UINT32_MAX) return false;
            const uint32_t id = map.id >= target.next ? map.id : target.next;
            target.maps.push_back({id, map.name, nullptr});
            target.next = id + 1;
        }
        target.next = std::max(target.next, from.next);
        return true;
    };
    const size_t n = dst.corners.size();
    if (!extend(out->uv, right.uv) || !extend(out->color, right.color) || !out->withinBudget(n)) return false;
    for (bool color : {false, true}) {
        auto& list = color ? out->color : out->uv;
        for (auto& map : list.maps) {
            const bool active = !color && list.active == map.id;
            auto data = std::make_shared<PGMapSample>();
            if (color) data->color.resize(n, {1,1,1,1});
            else if (!active) {
                data->uv.resize(n);
                data->flags.resize(n, PG_CORNER_UNMAPPED_UV);
            }
            auto append = [&](const PGMeshOpaque& src, const PGMeshLayers& layers, bool second) {
                const auto* input = named(color ? layers.color : layers.uv, map.name);
                const size_t start = second ? a.corners.size() : 0;
                if (!input && !active) return;
                for (size_t i = 0; i < src.corners.size(); ++i) {
                    const size_t j = second ? secondaryOrder[i] : i;
                    if (color) {
                        data->color[start+i] = input->data->color[j];
                        continue;
                    }
                    PGVec2f uv{};
                    uint32_t flags = PG_CORNER_UNMAPPED_UV;
                    if (input && input->data) {
                        uv = input->data->uv[j];
                        flags = input->data->flags[j];
                    } else if (input) {
                        uv = src.corners[j].uv;
                        flags = src.corners[j].flags & kPGMapFlags;
                    }
                    if (active) {
                        auto& corner = dst.corners[start+i];
                        corner.uv = uv;
                        corner.flags = (corner.flags & ~kPGMapFlags) | flags;
                    } else {
                        data->uv[start+i] = uv;
                        data->flags[start+i] = static_cast<uint8_t>(flags);
                    }
                }
            };
            append(a, left, false);
            append(b, right, true);
            if (!active) map.data = std::move(data);
        }
    }
    dst.layers = std::move(out);
    return true;
}

PGStatus pg_mesh_join_meshes(
    PGMeshRef primary,
    PGMeshRef secondary,
    PGMat4d secondaryToPrimary,
    uint32_t materialSlotOffset,
    PGMeshRef* outJoined,
    PGRemapTable* outRemap,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(primary, outDiagnostics) || !checkEditable(secondary, outDiagnostics) || !outJoined) {
        return PG_ERR_INVALID_ARGUMENT;
    }
    if (!isFinite(secondaryToPrimary)) {
        DiagBuilder db;
        db.add(PG_ERR_NONFINITE, PG_DOMAIN_VERTEX, 0, "One of the objects has a place, turn or size that is not an ordinary number.");
        db.flush(outDiagnostics);
        return PG_ERR_NONFINITE;
    }
    double det = mat4Det3(secondaryToPrimary);
    double minCol = mat4MinColumnLength(secondaryToPrimary);
    if (minCol < 1e-6 || std::abs(det) < 1e-18) {
        DiagBuilder db;
        db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_VERTEX, 0, minCol, 1e-6, "One of the objects has a size of 0. Give it a size above 0 first.");
        db.flush(outDiagnostics);
        return PG_ERR_DEGENERATE_GEOMETRY;
    }

    try {
        double nMat[9];
        mat4NormalMatrix(secondaryToPrimary, nMat);
        bool reverseWinding = (det < 0.0);

        RemapBuilder remap;
        std::unique_ptr<PGMeshOpaque> candidate = std::make_unique<PGMeshOpaque>();
        std::memcpy(candidate->uuid, primary->uuid, 16);
        candidate->nextID = primary->nextID;
        auto& verts = candidate->vertices;
        auto& edges = candidate->edges;
        auto& faces = candidate->faces;
        auto& corners = candidate->corners;
        verts.reserve(primary->vertices.size() + secondary->vertices.size());
        edges.reserve(primary->edges.size() + secondary->edges.size());
        faces.reserve(primary->faces.size() + secondary->faces.size());
        corners.reserve(primary->corners.size() + secondary->corners.size());
        verts = primary->vertices;
        edges = primary->edges;
        faces = primary->faces;
        corners = primary->corners;
        // Allocate the secondary domains in buffer order, including loose
        // geometry. The existing topology indices then give constant-time remaps.
        const uint64_t firstVertex = candidate->nextID;
        for (auto vertex : secondary->vertices) {
            const auto old = vertex.id;
            vertex.id = candidate->allocID();
            vertex.position = mat4TransformPoint(secondaryToPrimary, vertex.position);
            verts.push_back(vertex);
            remap.vertexRemaps.push_back({old, vertex.id});
            remap.createdVertices.push_back(vertex.id);
        }
        const uint64_t firstEdge = candidate->nextID;
        for (auto edge : secondary->edges) {
            const auto old = edge.id;
            edge.id = candidate->allocID();
            edge.v0 = firstVertex + secondary->vertIndex.at(edge.v0);
            edge.v1 = firstVertex + secondary->vertIndex.at(edge.v1);
            edges.push_back(edge);
            remap.edgeRemaps.push_back({old, edge.id});
            remap.createdEdges.push_back(edge.id);
        }
        std::vector<uint32_t> source;
        const bool layered = primary->layers || secondary->layers;
        if (layered) source.reserve(secondary->corners.size());
        for (auto face : secondary->faces) {
            const auto start = face.cornerStart;
            const auto old = face.id;
            face.id = candidate->allocID();
            if (face.materialSlot > UINT32_MAX - materialSlotOffset) return PG_ERR_OVERFLOW;
            face.materialSlot += materialSlotOffset;
            face.cornerStart = static_cast<uint32_t>(corners.size());
            faces.push_back(face);
            remap.faceRemaps.push_back({old, face.id});
            remap.createdFaces.push_back(face.id);
            for (uint32_t k = 0; k < face.cornerCount; ++k) {
                const auto ci = start + (reverseWinding ? face.cornerCount - 1 - k : k);
                if (layered) source.push_back(ci);
                auto c = secondary->corners[ci];
                c.id = candidate->allocID();
                c.vertexID = firstVertex + secondary->cornerVert[ci];
                const auto edge = secondary->corners[reverseWinding ? secondary->cornerPrev[ci] : ci].edgeID;
                c.edgeID = firstEdge + secondary->edgeIndex.at(edge);
                if (c.flags & PG_CORNER_HAS_SPLIT_NORMAL)
                    c.splitNormal = toVec3f(normalize(applyMat3RowMajor(nMat, toVec3d(c.splitNormal))));
                corners.push_back(c);
            }
        }
        if (!joinLayers(*primary, *secondary, *candidate, source)) {
            DiagBuilder db;
            db.add(PG_ERR_LIMIT_EXCEEDED, PG_DOMAIN_FACE, 0, "Together the objects have too many UV or color layers. Remove some first.");
            db.flush(outDiagnostics);
            return PG_ERR_LIMIT_EXCEEDED;
        }
        candidate->rebuildTopology();
        PGStatus st = validateAndPublish(candidate.release(), outJoined, outDiagnostics);
        if (st == PG_OK) remap.flush(outRemap);
        return st;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// Normals, Edge Flags, Face Attributes
// ============================================================================

PGStatus pg_mesh_flip_normals(
    PGMeshRef mesh,
    const uint64_t* faceIDs,
    size_t faceCount,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    try {
        std::unordered_set<uint32_t> toFlip;
        if (!faceIDs || faceCount == 0) {
            for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) toFlip.insert(fi);
        } else {
            for (size_t i = 0; i < faceCount; ++i) {
                auto it = mesh->faceIndex.find(faceIDs[i]);
                if (it != mesh->faceIndex.end()) toFlip.insert(it->second);
            }
        }

        auto candidate = orientedCopy(*mesh, mesh->vertices, [&](uint32_t i) { return toFlip.contains(i); });
        return validateAndPublish(candidate.release(), outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

PGStatus pg_mesh_recalculate_normals(
    PGMeshRef mesh,
    bool outward,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    try {
        size_t nf = mesh->faces.size();
        if (nf == 0) {
            *outMesh = pg_mesh_clone(mesh);
            return PG_OK;
        }

        // Build edge-based face adjacency (works even if current winding is inconsistent!)
        struct Adj { uint32_t nbFace; bool sameDirection; };
        std::vector<std::vector<Adj>> adj(nf);
        std::vector<uint8_t> hasBoundary(nf, 0);

        for (uint32_t ei = 0; ei < mesh->edges.size(); ++ei) {
            const auto& ec = mesh->edgeCorners[ei];
            if (ec.size() == 1) {
                uint32_t fi = mesh->cornerFace[ec[0]];
                if (fi != kInvalidIdx) hasBoundary[fi] = 1;
            } else if (ec.size() == 2) {
                uint32_t c0 = ec[0], c1 = ec[1];
                uint32_t f0 = mesh->cornerFace[c0], f1 = mesh->cornerFace[c1];
                if (f0 == kInvalidIdx || f1 == kInvalidIdx || f0 == f1) continue;
                uint64_t a0 = mesh->corners[c0].vertexID;
                uint64_t b0 = mesh->corners[mesh->cornerNext[c0]].vertexID;
                uint64_t a1 = mesh->corners[c1].vertexID;
                uint64_t b1 = mesh->corners[mesh->cornerNext[c1]].vertexID;
                bool sameDir = (a0 == a1 && b0 == b1);
                adj[f0].push_back({f1, sameDir});
                adj[f1].push_back({f0, sameDir});
            }
        }

        std::vector<int> flipFlag(nf, -1); // -1 = unvisited, 0 = keep, 1 = flip
        for (uint32_t seed = 0; seed < nf; ++seed) {
            if (flipFlag[seed] != -1) continue;
            std::vector<uint32_t> comp;
            std::queue<uint32_t> q;
            flipFlag[seed] = 0;
            q.push(seed);
            bool compHasBoundary = false;

            while (!q.empty()) {
                uint32_t cur = q.front(); q.pop();
                comp.push_back(cur);
                if (hasBoundary[cur]) compHasBoundary = true;
                for (const auto& nb : adj[cur]) {
                    int desired = nb.sameDirection ? (1 - flipFlag[cur]) : flipFlag[cur];
                    if (flipFlag[nb.nbFace] == -1) {
                        flipFlag[nb.nbFace] = desired;
                        q.push(nb.nbFace);
                    }
                }
            }

            if (!compHasBoundary) {
                // Closed shell: compute signed volume under current flipFlag
                double vol6 = 0.0;
                std::vector<PGVec3d> pts;
                std::vector<std::array<uint32_t, 3>> tris;
                for (uint32_t fi : comp) {
                    const auto& f = mesh->faces[fi];
                    pts.resize(f.cornerCount);
                    for (uint32_t k = 0; k < f.cornerCount; ++k) {
                        uint32_t idx = flipFlag[fi] ? (f.cornerCount - 1 - k) : k;
                        pts[k] = mesh->vertices[mesh->vertIndex.at(mesh->corners[f.cornerStart + idx].vertexID)].position;
                    }
                    PGVec3d fn = computeNewellNormal(pts);
                    triangulateFaceLocal(pts, fn, tris);
                    for (const auto& t : tris) {
                        vol6 += dot(pts[t[0]], cross(pts[t[1]], pts[t[2]]));
                    }
                }
                if ((outward && vol6 < 0.0) || (!outward && vol6 > 0.0)) {
                    for (uint32_t fi : comp) flipFlag[fi] = 1 - flipFlag[fi];
                }
            } else if (!outward) {
                for (uint32_t fi : comp) flipFlag[fi] = 1 - flipFlag[fi];
            }
        }

        auto candidate = orientedCopy(*mesh, mesh->vertices, [&](size_t i) { return flipFlag[i] == 1; });
        return validateAndPublish(candidate.release(), outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

float pg_edge_crease_weight(uint32_t flags) {
    return creaseWeight(flags);
}

float pg_edge_bevel_weight(uint32_t flags) {
    return bevelWeight(flags);
}

PGStatus pg_mesh_set_edge_bevel_weights(PGMeshRef mesh, const uint64_t* edgeIDs,
                                        const float* weights, size_t count, PGMeshRef* outMesh) {
    if (!outMesh) return PG_ERR_INVALID_ARGUMENT;
    *outMesh = nullptr;
    if (!mesh || (count && (!edgeIDs || !weights))) return PG_ERR_INVALID_ARGUMENT;
    if (mesh->readOnlyPreview) return PG_ERR_UNSUPPORTED_OPERATION;
    try {
        std::unique_ptr<PGMeshOpaque> copy(pg_mesh_clone(mesh));
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        for (size_t i = 0; i < count; ++i) {
            auto it = copy->edgeIndex.find(edgeIDs[i]);
            if (it == copy->edgeIndex.end() || !(weights[i] >= 0 && weights[i] <= 1)) return PG_ERR_INVALID_ARGUMENT;
            auto& flags = copy->edges[it->second].flags;
            flags = (flags & kEdgeMarks) | edgeWeightBits(creaseWeight(flags), weights[i]);
        }
        *outMesh = copy.release();
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

PGStatus pg_mesh_set_edge_creases(PGMeshRef mesh, const uint64_t* edgeIDs,
                                  const float* weights, size_t count, PGMeshRef* outMesh) {
    if (!outMesh) return PG_ERR_INVALID_ARGUMENT;
    *outMesh = nullptr;
    if (!mesh || (count && (!edgeIDs || !weights))) return PG_ERR_INVALID_ARGUMENT;
    if (mesh->readOnlyPreview) return PG_ERR_UNSUPPORTED_OPERATION;
    try {
        std::unique_ptr<PGMeshOpaque> copy(pg_mesh_clone(mesh));
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        for (size_t i = 0; i < count; ++i) {
            auto it = copy->edgeIndex.find(edgeIDs[i]);
            if (it == copy->edgeIndex.end() || !(weights[i] >= 0 && weights[i] <= 1))
                return PG_ERR_INVALID_ARGUMENT;
            auto& flags = copy->edges[it->second].flags;
            flags = (flags & kEdgeMarks) | edgeWeightBits(weights[i], bevelWeight(flags));
        }
        *outMesh = copy.release();
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

PGStatus pg_mesh_set_edge_flags(
    PGMeshRef mesh,
    const uint64_t* edgeIDs,
    size_t edgeCount,
    uint32_t setFlags,
    uint32_t clearFlags,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    if ((setFlags | clearFlags) & ~(kEdgeMarks | PG_EDGE_CREASE)) return PG_ERR_INVALID_ARGUMENT;
    try {
        PGMeshRef copy = pg_mesh_clone(mesh);
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        const bool crease = (setFlags | clearFlags) & PG_EDGE_CREASE;
        const float weight = setFlags & PG_EDGE_CREASE ? 1.0f : 0.0f;
        if (crease) { clearFlags &= kEdgeMarks; setFlags &= kEdgeMarks; }
        if (edgeIDs) {
            for (size_t i = 0; i < edgeCount; ++i) {
                auto it = copy->edgeIndex.find(edgeIDs[i]);
                if (it != copy->edgeIndex.end()) {
                    auto& flags = copy->edges[it->second].flags;
                    flags = (flags & ~clearFlags) | setFlags;
                    if (crease) flags = (flags & kEdgeMarks) | edgeWeightBits(weight, bevelWeight(flags));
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

PGStatus pg_mesh_set_face_attributes(
    PGMeshRef mesh,
    const uint64_t* faceIDs,
    size_t faceCount,
    bool updateSmooth,
    bool smoothValue,
    bool updateMaterialSlot,
    uint32_t materialSlot,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!checkEditable(mesh, outDiagnostics) || !outMesh) return mesh && mesh->readOnlyPreview ? PG_ERR_UNSUPPORTED_OPERATION : PG_ERR_INVALID_ARGUMENT;
    try {
        PGMeshRef copy = pg_mesh_clone(mesh);
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        if (faceIDs) {
            for (size_t i = 0; i < faceCount; ++i) {
                auto it = copy->faceIndex.find(faceIDs[i]);
                if (it != copy->faceIndex.end()) {
                    auto& f = copy->faces[it->second];
                    if (updateSmooth) {
                        if (smoothValue) f.flags |= PG_FACE_SMOOTH;
                        else f.flags &= ~static_cast<uint32_t>(PG_FACE_SMOOTH);
                    }
                    if (updateMaterialSlot) {
                        f.materialSlot = materialSlot;
                    }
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
