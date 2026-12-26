#include "pg_quad_field.hpp"
#include <algorithm>
#include <cmath>
#include <numeric>
#include <queue>

// Field-aligned quad remeshing.
//
// The orientation and position fields come from pg_quad_field. Instead of
// tracing polygons out of the lattice graph, this file contracts the input
// triangulation until one vertex is left per lattice point. Every contraction
// keeps the link condition, so the result has the topology of the input:
// always manifold, with the same handles, holes and parts. Feature lines and
// open boundaries only contract along themselves, so they cannot disappear.
// The remaining triangles then pair up across lattice diagonals into quads.

using namespace pg;
using namespace pg::quad;

namespace {

using Tri = std::array<uint32_t, 3>;
// The low half of a mark holds authored PGEdgeRecord flags, crease weight included.
constexpr uint64_t kMarkFeature = 1ull << 32;  // the result keeps a line of edges here
constexpr uint64_t kMarkBoundary = 1ull << 33; // open edge of the working surface

uint64_t edgeKey(uint32_t a, uint32_t b) { return a < b ? uint64_t(a) << 32 | b : uint64_t(b) << 32 | a; }

struct EdgeMarks {
    std::unordered_map<uint64_t, uint64_t> map;
    uint64_t get(uint32_t a, uint32_t b) const {
        auto it = map.find(edgeKey(a, b));
        return it == map.end() ? 0 : it->second;
    }
    void add(uint32_t a, uint32_t b, uint64_t value) { if (value) map[edgeKey(a, b)] |= value; }
};

/// Neighboring edges belong to one line when these agree. Crease weights may vary.
uint64_t lineKind(uint64_t mark) {
    return (mark & (kMarkFeature | kMarkBoundary | kEdgeMarks)) | (creaseWeight(uint32_t(mark)) > 0 ? PG_EDGE_CREASE : 0);
}

template <class Function>
void forAll(size_t count, const Function& function) {
    auto range = [&](uint32_t begin, uint32_t end) {
        for (uint32_t i = begin; i < end; ++i) function(i);
    };
    runGeometryRanges(static_cast<uint32_t>(count), 512, range);
}

// ----------------------------------------------------------------------------
// Closest point on the original surface, on the side that faces `facing`.
// ----------------------------------------------------------------------------

class Surface {
public:
    struct Hit { uint32_t tri = kInvalidIdx; PGVec3d point{}, normal{}, weights{}; double distance = INFINITY; };

    Surface(const std::vector<PGVec3d>& points, const std::vector<Tri>& tris, const std::vector<uint32_t>& faces)
        : points_(points) {
        std::vector<TriRef> refs;
        refs.reserve(tris.size());
        for (uint32_t i = 0; i < tris.size(); ++i) {
            TriRef ref{};
            ref.faceIdx = faces[i];
            ref.triInFace = i;
            for (int k = 0; k < 3; ++k) { ref.v[k] = tris[i][k]; ref.bounds.expand(points[tris[i][k]]); }
            ref.centroid = mul(add(add(points[ref.v[0]], points[ref.v[1]]), points[ref.v[2]]), 1.0 / 3.0);
            const auto area = cross(sub(points[ref.v[1]], points[ref.v[0]]), sub(points[ref.v[2]], points[ref.v[0]]));
            if (lengthSq(area) > 0) refs.push_back(ref);
        }
        tree_.buildFromTriangles({}, std::move(refs));
    }

    Hit closest(const PGVec3d& p, const PGVec3d& facing) const {
        Hit best;
        if (!tree_.nodes().empty()) visit(0, p, &facing, best);
        if (best.tri == kInvalidIdx && !tree_.nodes().empty()) visit(0, p, nullptr, best);
        return best;
    }
    const TriRef& triangle(uint32_t i) const { return tree_.triangles()[i]; }

private:
    static double boxDistance(const AABB3d& b, const PGVec3d& p) {
        return dist(p, {std::clamp(p.x, b.min.x, b.max.x), std::clamp(p.y, b.min.y, b.max.y),
                        std::clamp(p.z, b.min.z, b.max.z)});
    }

    void visit(uint32_t id, const PGVec3d& p, const PGVec3d* facing, Hit& best) const {
        const auto& node = tree_.nodes()[id];
        if (node.isLeaf()) {
            for (uint32_t i = node.firstTri; i < node.firstTri + node.triCount; ++i) test(i, p, facing, best);
            return;
        }
        uint32_t a = node.left, b = node.right;
        double da = boxDistance(tree_.nodes()[a].bounds, p), db = boxDistance(tree_.nodes()[b].bounds, p);
        if (da > db) { std::swap(a, b); std::swap(da, db); }
        if (da < best.distance) visit(a, p, facing, best);
        if (db < best.distance) visit(b, p, facing, best);
    }

    void test(uint32_t i, const PGVec3d& p, const PGVec3d* facing, Hit& best) const {
        const auto& ref = tree_.triangles()[i];
        const auto a = points_[ref.v[0]], b = points_[ref.v[1]], c = points_[ref.v[2]];
        const auto ab = sub(b, a), ac = sub(c, a);
        const auto area = cross(ab, ac);
        const auto normal = normalize(area, 0);
        if (facing && dot(normal, *facing) <= 0.1) return;
        const double denominator = lengthSq(area);
        const auto ap = sub(p, a);
        const double y = dot(cross(ap, ac), area) / denominator, z = dot(cross(ab, ap), area) / denominator;
        PGVec3d w{1 - y - z, y, z};
        if (w.x < 0 || w.y < 0 || w.z < 0) {
            double nearest = INFINITY;
            auto side = [&](const PGVec3d& from, const PGVec3d& to, int first, int second) {
                const auto edge = sub(to, from);
                const double t = std::clamp(dot(sub(p, from), edge) / std::max(lengthSq(edge), 1e-300), 0.0, 1.0);
                const double d = distSq(p, lerp(from, to, t));
                if (d >= nearest) return;
                nearest = d;
                double v[3] = {0, 0, 0};
                v[first] = 1 - t; v[second] = t;
                w = {v[0], v[1], v[2]};
            };
            side(a, b, 0, 1); side(b, c, 1, 2); side(a, c, 0, 2);
        }
        const auto point = add(a, add(mul(ab, w.y), mul(ac, w.z)));
        const double d = dist(p, point);
        if (d < best.distance || (d == best.distance && best.tri != kInvalidIdx
                                  && ref.triInFace < tree_.triangles()[best.tri].triInFace))
            best = {i, point, normal, w, d};
    }

    const std::vector<PGVec3d>& points_;
    TriangleBVH tree_;
};

// ----------------------------------------------------------------------------
// Working surface: an oriented manifold triangle soup with marked edges.
// ----------------------------------------------------------------------------

struct Shell {
    std::vector<PGVec3d> p;
    std::vector<uint8_t> plane; // symmetry planes this vertex lies on, one bit per axis
    std::vector<Tri> tris;
    std::vector<uint32_t> face; // source face of each triangle
    std::vector<Tri> corner;    // source corners, dropped once the surface is clipped
    EdgeMarks marks;
    uint32_t cutEdges = 0;
};

struct EdgeUse { uint64_t key; uint32_t tri; uint8_t side; };

std::vector<EdgeUse> edgeUses(const std::vector<Tri>& tris) {
    std::vector<EdgeUse> uses;
    uses.reserve(tris.size() * 3);
    for (uint32_t t = 0; t < tris.size(); ++t)
        for (uint8_t k = 0; k < 3; ++k) uses.push_back({edgeKey(tris[t][k], tris[t][(k + 1) % 3]), t, k});
    std::sort(uses.begin(), uses.end(), [](const EdgeUse& a, const EdgeUse& b) {
        return a.key != b.key ? a.key < b.key : (a.tri != b.tri ? a.tri < b.tri : a.side < b.side);
    });
    return uses;
}

template <class Function>
void forEachEdge(const std::vector<EdgeUse>& uses, const Function& function) {
    for (size_t i = 0, j; i < uses.size(); i = j) {
        for (j = i + 1; j < uses.size() && uses[j].key == uses[i].key;) ++j;
        function(std::span<const EdgeUse>(uses).subspan(i, j - i));
    }
}

struct Groups {
    std::vector<uint32_t> parent;
    explicit Groups(size_t n) : parent(n) { std::iota(parent.begin(), parent.end(), 0u); }
    uint32_t find(uint32_t i) {
        while (parent[i] != i) i = parent[i] = parent[parent[i]];
        return i;
    }
    void join(uint32_t a, uint32_t b) {
        a = find(a); b = find(b);
        if (a != b) parent[std::max(a, b)] = std::min(a, b);
    }
};

Shell readShell(const PGMeshOpaque& mesh) {
    Shell shell;
    for (const auto& v : mesh.vertices) shell.p.push_back(v.position);
    shell.plane.assign(shell.p.size(), 0);
    std::vector<PGVec3d> points;
    std::vector<Tri> local;
    for (uint32_t f = 0; f < mesh.faces.size(); ++f) {
        const auto& face = mesh.faces[f];
        points.clear();
        bool usable = face.cornerCount >= 3;
        for (uint32_t k = 0; k < face.cornerCount; ++k) {
            const uint32_t v = mesh.cornerVert[face.cornerStart + k];
            if (v >= mesh.vertices.size() || !isFinite(mesh.vertices[v].position)) { usable = false; break; }
            points.push_back(mesh.vertices[v].position);
        }
        if (!usable) continue;
        local.assign(1, {0, 1, 2});
        if (face.cornerCount > 3) triangulateFaceLocal(points, computeNewellNormal(points), local);
        for (const auto& t : local) {
            Tri vertices{}, corners{};
            for (int k = 0; k < 3; ++k) {
                corners[k] = face.cornerStart + t[k];
                vertices[k] = mesh.cornerVert[corners[k]];
            }
            shell.tris.push_back(vertices);
            shell.corner.push_back(corners);
            shell.face.push_back(f);
        }
    }
    return shell;
}

void dropRepeated(Shell& shell) {
    size_t kept = 0;
    for (size_t i = 0; i < shell.tris.size(); ++i) {
        const auto t = shell.tris[i];
        if (t[0] == t[1] || t[1] == t[2] || t[0] == t[2]) continue;
        shell.tris[kept] = t;
        if (!shell.corner.empty()) shell.corner[kept] = shell.corner[i];
        shell.face[kept++] = shell.face[i];
    }
    shell.tris.resize(kept);
    shell.face.resize(kept);
    if (!shell.corner.empty()) shell.corner.resize(kept);
}

/// Weld the ends of zero-length edges. Broken imports contain them.
void weldZeroEdges(Shell& shell, double tolerance) {
    Groups groups(shell.p.size());
    bool any = false;
    for (const auto& t : shell.tris) for (int k = 0; k < 3; ++k) {
        const uint32_t a = t[k], b = t[(k + 1) % 3];
        if (a != b && dist(shell.p[a], shell.p[b]) <= tolerance) { groups.join(a, b); any = true; }
    }
    if (!any) return dropRepeated(shell);
    for (auto& t : shell.tris) for (auto& v : t) v = groups.find(v);
    EdgeMarks marks;
    for (const auto& [key, mark] : shell.marks.map) {
        const uint32_t a = groups.find(uint32_t(key >> 32)), b = groups.find(uint32_t(key));
        if (a != b) marks.add(a, b, mark);
    }
    shell.marks = std::move(marks);
    dropRepeated(shell);
}

/// Keep the positive side of one local axis and close nothing. Vertices on
/// the plane are flagged so the mirrored copy can share them.
void clipToPositive(Shell& shell, int axis, double tolerance) {
    shell.corner.clear();
    auto coord = [axis](PGVec3d& p) -> double& { return axis == 0 ? p.x : axis == 1 ? p.y : p.z; };
    for (auto& p : shell.p) if (std::abs(coord(p)) <= tolerance) coord(p) = 0;

    std::unordered_map<uint64_t, uint32_t> cuts;
    auto cut = [&](uint32_t a, uint32_t b) {
        auto [it, inserted] = cuts.try_emplace(edgeKey(a, b), static_cast<uint32_t>(shell.p.size()));
        if (inserted) {
            if (a > b) std::swap(a, b);
            const double x = coord(shell.p[a]), y = coord(shell.p[b]);
            auto p = lerp(shell.p[a], shell.p[b], x / (x - y));
            coord(p) = 0;
            const uint8_t shared = shell.plane[a] & shell.plane[b];
            const uint32_t m = it->second;
            shell.p.push_back(p);
            shell.plane.push_back(shared);
            const uint64_t mark = shell.marks.get(a, b);
            shell.marks.add(a, m, mark);
            shell.marks.add(m, b, mark);
            return m;
        }
        return it->second;
    };
    std::vector<Tri> tris;
    std::vector<uint32_t> faces;
    for (size_t i = 0; i < shell.tris.size(); ++i) {
        const auto t = shell.tris[i];
        std::array<uint32_t, 4> loop{};
        int count = 0;
        bool above = false;
        for (int k = 0; k < 3; ++k) {
            const uint32_t a = t[k], b = t[(k + 1) % 3];
            const double x = coord(shell.p[a]), y = coord(shell.p[b]);
            if (x >= 0) loop[count++] = a;
            if (x > 0) above = true;
            if ((x > 0 && y < 0) || (x < 0 && y > 0)) loop[count++] = cut(a, b);
        }
        if (!above) continue; // behind the plane, or lying in it
        for (int k = 2; k < count; ++k) {
            tris.push_back({loop[0], loop[k - 1], loop[k]});
            faces.push_back(shell.face[i]);
        }
    }
    shell.tris = std::move(tris);
    shell.face = std::move(faces);
    for (uint32_t v = 0; v < shell.p.size(); ++v)
        if (coord(shell.p[v]) == 0) shell.plane[v] |= uint8_t(1 << axis);
    dropRepeated(shell);
}

/// Give every part one consistent winding, cut edges with more than two
/// triangles, and split vertices so each has a single fan.
void makeManifold(Shell& shell) {
    const auto uses = edgeUses(shell.tris);
    struct Link { uint32_t tri; uint8_t side, otherSide; };
    std::vector<std::array<Link, 3>> links(shell.tris.size());
    for (auto& l : links) l.fill({kInvalidIdx, 0, 0});
    forEachEdge(uses, [&](std::span<const EdgeUse> e) {
        if (e.size() == 2 && e[0].tri != e[1].tri) {
            links[e[0].tri][e[0].side] = {e[1].tri, e[0].side, e[1].side};
            links[e[1].tri][e[1].side] = {e[0].tri, e[1].side, e[0].side};
        } else if (e.size() > 2) ++shell.cutEdges;
    });

    // Two triangles agree when they run along the shared edge in opposite directions.
    auto agrees = [&](uint32_t t, const Link& l) {
        return shell.tris[t][l.side] != shell.tris[l.tri][l.otherSide];
    };
    std::vector<int8_t> side(shell.tris.size(), 0);
    std::vector<uint32_t> part;
    for (uint32_t seed = 0; seed < shell.tris.size(); ++seed) {
        if (side[seed]) continue;
        part.assign(1, seed);
        side[seed] = 1;
        double kept = 0, flipped = 0;
        for (size_t i = 0; i < part.size(); ++i) {
            const uint32_t t = part[i];
            const auto& v = shell.tris[t];
            const double area = length(cross(sub(shell.p[v[1]], shell.p[v[0]]), sub(shell.p[v[2]], shell.p[v[0]])));
            (side[t] > 0 ? kept : flipped) += area;
            for (const auto& l : links[t]) {
                if (l.tri == kInvalidIdx || side[l.tri]) continue;
                side[l.tri] = agrees(t, l) ? side[t] : int8_t(-side[t]);
                part.push_back(l.tri);
            }
        }
        if (flipped > kept) for (uint32_t t : part) side[t] = int8_t(-side[t]);
    }

    // Corners that see each other across a usable edge share one output vertex.
    Groups corners(shell.tris.size() * 3);
    for (uint32_t t = 0; t < shell.tris.size(); ++t) {
        for (const auto& l : links[t]) {
            if (l.tri == kInvalidIdx || l.tri < t) continue;
            if (agrees(t, l) != (side[t] == side[l.tri])) { ++shell.cutEdges; continue; } // one-sided surface
            for (int k = 0; k < 3; ++k) for (int j = 0; j < 3; ++j) {
                const bool onEdge = k == l.side || k == (l.side + 1) % 3;
                if (onEdge && shell.tris[t][k] == shell.tris[l.tri][j]) corners.join(3 * t + k, 3 * l.tri + j);
            }
        }
    }
    Shell result;
    result.cutEdges = shell.cutEdges;
    result.face = std::move(shell.face);
    std::vector<uint32_t> name(shell.tris.size() * 3, kInvalidIdx);
    for (uint32_t t = 0; t < shell.tris.size(); ++t) {
        const auto& in = shell.tris[t];
        Tri out{};
        for (int k = 0; k < 3; ++k) {
            auto& id = name[corners.find(3 * t + k)];
            if (id == kInvalidIdx) {
                id = static_cast<uint32_t>(result.p.size());
                result.p.push_back(shell.p[in[k]]);
                result.plane.push_back(shell.plane[in[k]]);
            }
            out[k] = id;
        }
        for (int k = 0; k < 3; ++k)
            result.marks.add(out[k], out[(k + 1) % 3], shell.marks.get(in[k], in[(k + 1) % 3]) & ~kMarkBoundary);
        Tri corner = shell.corner.empty() ? Tri{} : shell.corner[t];
        if (side[t] < 0) { std::swap(out[1], out[2]); std::swap(corner[1], corner[2]); }
        result.tris.push_back(out);
        if (!shell.corner.empty()) result.corner.push_back(corner);
    }

    // A cut edge whose ends are still joined elsewhere would leave two edges
    // between one pair of vertices. Give each side its own middle vertex.
    struct Split { uint32_t tri, a, b; };
    std::vector<Split> splits;
    forEachEdge(edgeUses(result.tris), [&](std::span<const EdgeUse> e) {
        const uint32_t a = uint32_t(e[0].key >> 32), b = uint32_t(e[0].key);
        const bool joined = e.size() == 2 && std::any_of(links[e[0].tri].begin(), links[e[0].tri].end(),
            [&](const Link& l) { return l.tri == e[1].tri; }) &&
            result.tris[e[0].tri][e[0].side] != result.tris[e[1].tri][e[1].side];
        if (joined) return;
        if (e.size() == 1) { result.marks.add(a, b, kMarkFeature | kMarkBoundary); return; }
        for (const auto& use : e) splits.push_back({use.tri, a, b});
    });
    for (const auto& split : splits) {
        // An earlier split may have moved this edge to the triangle's second half.
        for (uint32_t t = split.tri; t < result.tris.size(); t = t == split.tri ? static_cast<uint32_t>(result.tris.size()) - 1 : t + 1) {
            const auto tri = result.tris[t];
            int k = 0;
            while (k < 3 && edgeKey(tri[k], tri[(k + 1) % 3]) != edgeKey(split.a, split.b)) ++k;
            if (k == 3) { if (t != split.tri) break; continue; }
            const uint32_t m = static_cast<uint32_t>(result.p.size());
            result.p.push_back(lerp(result.p[split.a], result.p[split.b], 0.5));
            result.plane.push_back(result.plane[split.a] & result.plane[split.b]);
            const uint64_t mark = result.marks.get(split.a, split.b) | kMarkFeature | kMarkBoundary;
            result.marks.add(split.a, m, mark);
            result.marks.add(m, split.b, mark);
            result.tris[t] = {tri[k], m, tri[(k + 2) % 3]};
            result.tris.push_back({m, tri[(k + 1) % 3], tri[(k + 2) % 3]});
            result.face.push_back(result.face[t]);
            if (!result.corner.empty()) result.corner.push_back(result.corner[t]);
            break;
        }
    }
    shell = std::move(result);
}

struct Options {
    double sharpAngle;
    bool authored, materials, uv;
};

/// Mark creases and attribute borders on the edges of the source mesh.
void markFeatures(Shell& shell, const PGMeshOpaque& mesh, const Options& options, double spacing) {
    auto uvDiffers = [&](uint32_t c0, uint32_t c1) {
        auto far = [](PGVec2f a, PGVec2f b) { return std::abs(a.x - b.x) > 1e-6f || std::abs(a.y - b.y) > 1e-6f; };
        if (far(mesh.corners[c0].uv, mesh.corners[c1].uv)) return true;
        if (mesh.layers) for (const auto& map : mesh.layers->uv.maps)
            if (map.data && far(map.data->uv[c0], map.data->uv[c1])) return true;
        return false;
    };
    std::vector<PGVec3d> normals(mesh.faces.size());
    std::vector<PGVec3d> points;
    for (size_t f = 0; f < mesh.faces.size(); ++f) {
        points.clear();
        for (uint32_t k = 0; k < mesh.faces[f].cornerCount; ++k) {
            const uint32_t v = mesh.cornerVert[mesh.faces[f].cornerStart + k];
            if (v < shell.p.size()) points.push_back(shell.p[v]);
        }
        if (points.size() >= 3) normals[f] = computeNewellNormal(points);
    }
    const double threshold = options.sharpAngle > 0 ? std::cos(options.sharpAngle) : -2;
    std::vector<std::pair<uint32_t, uint32_t>> creases;
    for (size_t ei = 0; ei < mesh.edges.size(); ++ei) {
        const auto uses = mesh.edgeCorners[ei];
        if (uses.size() != 2) continue; // open and non-manifold edges become boundaries later
        const uint32_t c0 = uses[0], c1 = uses[1], n0 = mesh.cornerNext[c0], n1 = mesh.cornerNext[c1];
        const uint32_t a = mesh.cornerVert[c0], b = mesh.cornerVert[n0];
        const uint32_t f0 = mesh.cornerFace[c0], f1 = mesh.cornerFace[c1];
        if (f0 == f1 || a == b || a >= shell.p.size() || b >= shell.p.size()) continue;
        const bool opposed = mesh.cornerVert[c1] == b;
        const uint32_t flags = mesh.edges[ei].flags;
        shell.marks.add(a, b, flags);
        bool feature = options.authored && ((flags & PG_EDGE_SHARP) || creaseWeight(flags) > 0);
        feature = feature || (options.materials && mesh.faces[f0].materialSlot != mesh.faces[f1].materialSlot);
        feature = feature || (options.uv && ((flags & PG_EDGE_SEAM) || uvDiffers(c0, opposed ? n1 : c1)
                                             || uvDiffers(n0, opposed ? c1 : n1)));
        if (feature) { shell.marks.add(a, b, kMarkFeature); continue; }
        const double facing = dot(normals[f0], normals[f1]) * (opposed ? 1 : -1);
        if (lengthSq(normals[f0]) > 0.5 && lengthSq(normals[f1]) > 0.5 && facing < threshold) creases.emplace_back(a, b);
    }

    // Isolated specks of sharpness are sculpting noise, not design.
    Groups groups(shell.p.size());
    std::vector<double> size(shell.p.size(), 0);
    std::vector<uint8_t> anchored(shell.p.size(), 0);
    for (auto [a, b] : creases) groups.join(a, b);
    for (auto [a, b] : creases) size[groups.find(a)] += dist(shell.p[a], shell.p[b]);
    for (const auto& [key, mark] : shell.marks.map) if (mark & kMarkFeature)
        anchored[groups.find(uint32_t(key >> 32))] = anchored[groups.find(uint32_t(key))] = 1;
    for (auto [a, b] : creases)
        if (size[groups.find(a)] >= 3 * spacing || anchored[groups.find(a)]) shell.marks.add(a, b, kMarkFeature);
}

/// Halve edges until none is longer than `limit`.
void refine(Shell& shell, std::vector<double>& size, double limit, size_t triangleLimit, const Checkpoint& checkpoint) {
    for (int pass = 0; pass < 40; ++pass) {
        checkpoint(std::min(0.9, pass / 8.0));
        std::unordered_map<uint64_t, uint32_t> middle;
        for (const auto& t : shell.tris) for (int k = 0; k < 3; ++k) {
            const uint32_t a = t[k], b = t[(k + 1) % 3];
            const double scale = size.empty() ? 1.0 : 0.5 * (size[a] + size[b]);
            if (dist(shell.p[a], shell.p[b]) <= limit * scale) continue;
            auto [it, inserted] = middle.try_emplace(edgeKey(a, b), static_cast<uint32_t>(shell.p.size()));
            if (!inserted) continue;
            const uint32_t m = it->second;
            shell.p.push_back(lerp(shell.p[std::min(a, b)], shell.p[std::max(a, b)], 0.5));
            if (!size.empty()) size.push_back(scale);
            const uint64_t mark = shell.marks.get(a, b);
            // Only boundary edges lie in a symmetry plane. An interior chord leaves it.
            shell.plane.push_back(mark & kMarkBoundary ? shell.plane[a] & shell.plane[b] : 0);
            if (mark) {
                shell.marks.map.erase(edgeKey(a, b));
                shell.marks.add(a, m, mark);
                shell.marks.add(m, b, mark);
            }
        }
        if (middle.empty()) return;
        std::vector<Tri> tris;
        std::vector<uint32_t> faces;
        tris.reserve(shell.tris.size() + middle.size() * 2);
        faces.reserve(shell.tris.size() + middle.size() * 2);
        for (size_t i = 0; i < shell.tris.size(); ++i) {
            auto t = shell.tris[i];
            uint32_t m[3];
            int count = 0;
            for (int k = 0; k < 3; ++k) {
                auto it = middle.find(edgeKey(t[k], t[(k + 1) % 3]));
                m[k] = it == middle.end() ? kInvalidIdx : it->second;
                count += m[k] != kInvalidIdx;
            }
            auto emit = [&](uint32_t a, uint32_t b, uint32_t c) {
                tris.push_back({a, b, c});
                faces.push_back(shell.face[i]);
            };
            if (count == 0) emit(t[0], t[1], t[2]);
            else if (count == 3) {
                emit(t[0], m[0], m[2]); emit(m[0], t[1], m[1]); emit(m[2], m[1], t[2]); emit(m[0], m[1], m[2]);
            } else {
                // Rotate so the first edge is split, and for two splits the third is not.
                int k = 0;
                while (m[k] == kInvalidIdx || (count == 2 && m[(k + 1) % 3] == kInvalidIdx)) ++k;
                const uint32_t a = t[k], b = t[(k + 1) % 3], c = t[(k + 2) % 3], ab = m[k], bc = m[(k + 1) % 3];
                if (count == 1) { emit(a, ab, c); emit(ab, b, c); }
                else {
                    emit(ab, b, bc);
                    if (distSq(shell.p[ab], shell.p[c]) < distSq(shell.p[a], shell.p[bc])) {
                        emit(a, ab, c); emit(ab, bc, c);
                    } else { emit(a, ab, bc); emit(a, bc, c); }
                }
            }
        }
        shell.tris = std::move(tris);
        shell.face = std::move(faces);
        if (shell.tris.size() > triangleLimit)
            throw std::length_error("The requested density needs more working triangles than the geometry budget allows. Lower the target face count.");
    }
}

/// An interior edge between two plane vertices would become an edge with four
/// faces once mirrored. Give it a free vertex in the middle.
void splitPlaneChords(Shell& shell, std::vector<double>& size) {
    std::vector<uint64_t> chords;
    forEachEdge(edgeUses(shell.tris), [&](std::span<const EdgeUse> e) {
        const uint32_t a = uint32_t(e[0].key >> 32), b = uint32_t(e[0].key);
        if (e.size() == 2 && (shell.plane[a] & shell.plane[b])) chords.push_back(e[0].key);
    });
    for (uint64_t key : chords) {
        const uint32_t a = uint32_t(key >> 32), b = uint32_t(key), m = static_cast<uint32_t>(shell.p.size());
        shell.p.push_back(lerp(shell.p[a], shell.p[b], 0.5));
        if (!size.empty()) size.push_back(0.5 * (size[a] + size[b]));
        shell.plane.push_back(0);
        if (const uint64_t mark = shell.marks.get(a, b)) { shell.marks.add(a, m, mark); shell.marks.add(m, b, mark); }
        shell.marks.map.erase(key);
        const size_t count = shell.tris.size();
        for (size_t i = 0; i < count; ++i) for (int k = 0; k < 3; ++k) {
            const auto t = shell.tris[i];
            if (edgeKey(t[k], t[(k + 1) % 3]) != key) continue;
            shell.tris[i] = {t[k], m, t[(k + 2) % 3]};
            shell.tris.push_back({m, t[(k + 1) % 3], t[(k + 2) % 3]});
            shell.face.push_back(shell.face[i]);
            break;
        }
    }
}

// ----------------------------------------------------------------------------
// Feature chains: polylines between corners, parameterized by arc length.
// ----------------------------------------------------------------------------

struct Chain {
    std::vector<uint32_t> verts; // a closed chain does not repeat its first vertex
    std::vector<PGVec3d> points; // closed chains do repeat it here
    std::vector<double> length;
    std::vector<uint64_t> marks; // one per segment, since crease weights vary along a line
    bool closed = false;

    double total() const { return length.back(); }
    double wrap(double s) const {
        if (closed) { s = std::fmod(s, total()); if (s < 0) s += total(); }
        return std::clamp(s, 0.0, total());
    }
    size_t segmentEnd(double s) const {
        return std::clamp<size_t>(std::upper_bound(length.begin(), length.end(), s) - length.begin(), 1, length.size() - 1);
    }
    uint64_t markAt(double s) const { return marks[segmentEnd(wrap(s)) - 1]; }
    PGVec3d at(double s) const {
        s = wrap(s);
        const size_t i = segmentEnd(s);
        const double span = length[i] - length[i - 1];
        return lerp(points[i - 1], points[i], span > 0 ? (s - length[i - 1]) / span : 0);
    }
};

struct Features {
    std::vector<Chain> chains;
    std::vector<uint8_t> rank;    // 0 free, 1 on a chain, 2 corner
    std::vector<uint32_t> chain;  // for rank 1
    std::vector<double> s;
    std::vector<PGVec3d> tangent;
};

Features traceFeatures(const Shell& shell, double spacing) {
    Features out;
    const size_t n = shell.p.size();
    out.rank.assign(n, 0);
    out.chain.assign(n, kInvalidIdx);
    out.s.assign(n, 0);
    out.tangent.assign(n, {});
    std::vector<std::pair<uint32_t, uint32_t>> edges;
    for (const auto& [key, mark] : shell.marks.map)
        if (mark & kMarkFeature) edges.emplace_back(uint32_t(key >> 32), uint32_t(key));
    std::sort(edges.begin(), edges.end());
    PGAdjacency links;
    links.build(n, [&](auto add) { for (auto [a, b] : edges) { add(a, b); add(b, a); } });

    std::vector<uint8_t> corner(n, 0);
    for (uint32_t v = 0; v < n; ++v) {
        const auto around = links[v];
        if (around.empty()) continue;
        corner[v] = around.size() != 2 || lineKind(shell.marks.get(v, around[0])) != lineKind(shell.marks.get(v, around[1]))
            || (shell.plane[around[0]] & shell.plane[v]) != (shell.plane[around[1]] & shell.plane[v]);
    }
    std::unordered_set<uint64_t> seen;
    auto walk = [&](uint32_t start, uint32_t next, bool closed) {
        Chain chain;
        chain.closed = closed;
        chain.marks = {shell.marks.get(start, next)};
        chain.verts = {start};
        uint32_t previous = start, current = next;
        seen.insert(edgeKey(previous, current));
        while (current != start && !corner[current]) {
            chain.verts.push_back(current);
            const auto around = links[current];
            const uint32_t following = around[0] == previous ? around[1] : around[0];
            previous = current;
            current = following;
            chain.marks.push_back(shell.marks.get(previous, current));
            seen.insert(edgeKey(previous, current));
        }
        if (!closed) chain.verts.push_back(current);
        for (uint32_t v : chain.verts) chain.points.push_back(shell.p[v]);
        if (closed) chain.points.push_back(shell.p[start]);
        chain.length = {0};
        for (size_t i = 1; i < chain.points.size(); ++i)
            chain.length.push_back(chain.length.back() + dist(chain.points[i - 1], chain.points[i]));
        return chain;
    };
    // Turns are judged over half a cell, so a jagged scan border is not a row of corners.
    auto turnCorners = [&](const Chain& chain) {
        const double r = std::min(0.5 * spacing, chain.total() / 4);
        std::vector<std::pair<double, size_t>> turns;
        for (size_t i = 0; i < chain.verts.size(); ++i) {
            const double s = chain.length[i];
            if (!chain.closed && (s < 1e-12 || s > chain.total() - 1e-12)) continue;
            const auto here = chain.points[i];
            const auto in = normalize(sub(here, chain.at(chain.closed ? s - r : std::max(0.0, s - r))));
            const auto away = normalize(sub(chain.at(chain.closed ? s + r : std::min(chain.total(), s + r)), here));
            const double facing = dot(in, away);
            if (facing < 0.72) turns.emplace_back(facing, i);
        }
        std::sort(turns.begin(), turns.end());
        std::vector<size_t> chosen;
        for (auto [facing, i] : turns) {
            const bool close = std::any_of(chosen.begin(), chosen.end(), [&](size_t j) {
                double gap = std::abs(chain.length[i] - chain.length[j]);
                if (chain.closed) gap = std::min(gap, chain.total() - gap);
                return gap < r;
            });
            if (!close) chosen.push_back(i);
        }
        for (size_t i : chosen) corner[chain.verts[i]] = 1;
        return !chosen.empty();
    };
    auto traceAll = [&](auto&& visit) {
        seen.clear();
        for (uint32_t v = 0; v < n; ++v) if (corner[v])
            for (uint32_t w : links[v]) if (!seen.count(edgeKey(v, w))) visit(walk(v, w, false));
        for (uint32_t v = 0; v < n; ++v) if (!corner[v] && links[v].size() == 2 && !seen.count(edgeKey(v, links[v][0])))
            visit(walk(v, links[v][0], true));
    };
    std::vector<Chain> first;
    traceAll([&](Chain chain) { first.push_back(std::move(chain)); });
    bool changed = false;
    for (const auto& chain : first) changed = turnCorners(chain) || changed;
    if (changed) traceAll([&](Chain chain) { out.chains.push_back(std::move(chain)); });
    else out.chains = std::move(first);

    for (uint32_t c = 0; c < out.chains.size(); ++c) {
        const auto& chain = out.chains[c];
        const double r = 0.25 * spacing;
        for (size_t i = 0; i < chain.verts.size(); ++i) {
            const uint32_t v = chain.verts[i];
            if (corner[v]) { out.rank[v] = 2; continue; }
            out.rank[v] = 1;
            out.chain[v] = c;
            out.s[v] = chain.length[i];
            const double s = chain.length[i];
            auto t = normalize(sub(chain.at(chain.closed ? s + r : std::min(chain.total(), s + r)),
                                   chain.at(chain.closed ? s - r : std::max(0.0, s - r))));
            if (lengthSq(t) < 0.5) t = normalize(sub(chain.points[i + 1], chain.points[i]));
            out.tangent[v] = t;
        }
    }
    return out;
}

// ----------------------------------------------------------------------------
// Field setup
// ----------------------------------------------------------------------------

struct Metric { std::vector<PGVec3d> normal; std::vector<double> area; double total = 0; };

Metric measure(const Shell& shell) {
    Metric m;
    m.normal.assign(shell.p.size(), {});
    m.area.assign(shell.p.size(), 0);
    for (const auto& t : shell.tris) {
        const auto n = mul(cross(sub(shell.p[t[1]], shell.p[t[0]]), sub(shell.p[t[2]], shell.p[t[0]])), 0.5);
        const double area = length(n);
        m.total += area;
        const auto unit = normalize(n, 0);
        for (int k = 0; k < 3; ++k) {
            const auto a = normalize(sub(shell.p[t[(k + 1) % 3]], shell.p[t[k]]), 0);
            const auto b = normalize(sub(shell.p[t[(k + 2) % 3]], shell.p[t[k]]), 0);
            m.normal[t[k]] = add(m.normal[t[k]], mul(unit, std::acos(std::clamp(dot(a, b), -1.0, 1.0))));
            m.area[t[k]] += area / 3;
        }
    }
    for (size_t v = 0; v < m.normal.size(); ++v) {
        auto n = m.normal[v];
        if (shell.plane[v] & 1) n.x = 0;
        if (shell.plane[v] & 2) n.y = 0;
        if (shell.plane[v] & 4) n.z = 0;
        n = normalize(n, 1e-12);
        m.normal[v] = lengthSq(n) > 0.5 ? n : v3(0, 0, 1);
    }
    return m;
}

// Sample on the retained half after symmetry clipping. Normalize by area so
// that the mask redistributes the face budget rather than growing it.
std::vector<double> paintedSizes(const Shell& shell, const Metric& metric, const Surface& surface,
                                 const Shell& original, const PGMeshOpaque& source, double strength) {
    if (strength == 0) return {};
    std::vector<double> sizes(shell.p.size(), 1);
    forAll(shell.p.size(), [&](uint32_t i) {
        const auto hit = surface.closest(shell.p[i], metric.normal[i]);
        if (hit.tri == kInvalidIdx) return;
        const auto& corners = original.corner[surface.triangle(hit.tri).triInFace];
        double mask = 0;
        for (int k = 0; k < 3; ++k)
            mask += getCoord(hit.weights, k) * source.vertices[source.cornerVert[corners[k]]].mask;
        sizes[i] += 3 * strength * std::clamp(mask, 0.0, 1.0);
    });
    const auto [low, high] = std::minmax_element(sizes.begin(), sizes.end());
    if (*high - *low < 1e-6) return {};
    const double mean = std::inner_product(sizes.begin(), sizes.end(), metric.area.begin(), 0.0) / metric.total;
    for (double& d : sizes) d = std::sqrt(mean / d);
    return sizes;
}

// The closest segment supplies a cross-field tangent. Fade it over four
// cells, leaving sharp edges, borders and symmetry planes locked.
bool followCurve(const PGVec3d* points, size_t count, double spacing, FieldInput& input) {
    constexpr size_t batch = 16;
    const double radius = 4 * spacing;
    std::vector<AABB3d> boxes;
    for (size_t i = 1; i < count; ++i) {
        if ((i - 1) % batch == 0) boxes.emplace_back();
        boxes.back().expand(points[i - 1]);
        boxes.back().expand(points[i]);
    }
    std::vector<uint8_t> guided(input.position.size(), 0);
    forAll(input.position.size(), [&](uint32_t i) {
        if (input.lock[i] != Lock::free) return;
        const auto p = input.position[i], n = input.normal[i];
        double best = radius * radius;
        for (size_t j = 0; j < boxes.size(); ++j) {
            const auto& box = boxes[j];
            if (p.x < box.min.x - radius || p.x > box.max.x + radius ||
                p.y < box.min.y - radius || p.y > box.max.y + radius ||
                p.z < box.min.z - radius || p.z > box.max.z + radius) continue;
            for (size_t k = j * batch; k < std::min((j + 1) * batch, count - 1); ++k) {
                const auto edge = sub(points[k + 1], points[k]);
                const double square = lengthSq(edge);
                if (!(square > 0)) continue;
                const double t = std::clamp(dot(sub(p, points[k]), edge) / square, 0.0, 1.0);
                const double d = distSq(p, lerp(points[k], points[k + 1], t));
                if (!(d < best)) continue;
                const auto tangent = sub(edge, mul(n, dot(n, edge)));
                if (lengthSq(tangent) < square * 1e-6) continue;
                best = d;
                input.guide[i] = normalize(tangent, 0);
                guided[i] = 1;
            }
        }
        if (guided[i]) {
            const double pull = 1 - best / (radius * radius);
            input.guideWeight[i] = 4 * pull * pull;
        }
    });
    return std::find(guided.begin(), guided.end(), 1) != guided.end();
}

PGAdjacency vertexNeighbors(size_t count, const std::vector<Tri>& tris) {
    const auto uses = edgeUses(tris);
    std::vector<uint64_t> keys;
    forEachEdge(uses, [&](std::span<const EdgeUse> e) { keys.push_back(e[0].key); });
    PGAdjacency out;
    out.build(count, [&](auto add) {
        for (uint64_t key : keys) { add(uint32_t(key >> 32), uint32_t(key)); add(uint32_t(key), uint32_t(key >> 32)); }
    });
    return out;
}

/// Smoothed principal directions. The weight says how one-sided the bending is.
void curvatureGuide(const Shell& shell, const Metric& metric, const Features& features, double spacing,
                    double strength, FieldInput& input) {
    const size_t n = shell.p.size();
    input.guide.assign(n, {});
    input.guideWeight.assign(n, 0);
    if (strength <= 0) return;
    using Tensor = std::array<double, 6>; // xx xy xz yy yz zz
    std::vector<Tensor> shape(n);
    std::vector<double> mean(n, 0);
    forAll(n, [&](uint32_t v) {
        Tensor sum{};
        double total = 0, edge = 0;
        for (uint32_t w : input.neighbors[v]) {
            const auto d = sub(shell.p[w], shell.p[v]);
            const auto flat = sub(d, mul(metric.normal[v], dot(metric.normal[v], d)));
            const double len = lengthSq(flat);
            edge += length(d);
            if (len < 1e-300 || features.rank[v] || features.rank[w]) continue;
            const double k = dot(sub(metric.normal[w], metric.normal[v]), flat) / len; // normal curvature
            const auto t = mul(flat, 1 / std::sqrt(len));
            const double c[6] = {t.x*t.x, t.x*t.y, t.x*t.z, t.y*t.y, t.y*t.z, t.z*t.z};
            for (int i = 0; i < 6; ++i) sum[i] += k * c[i];
            total += 1;
        }
        if (total > 0) for (auto& x : sum) x /= total;
        shape[v] = sum;
        mean[v] = input.neighbors[v].empty() ? 0 : edge / input.neighbors[v].size();
    });
    double average = 0;
    for (double m : mean) average += m;
    average /= std::max<size_t>(n, 1);
    // Diffusing over k rings spreads about sqrt(k) edges. Aim for half a cell.
    const double rings = 0.5 * spacing / std::max(average, 1e-300);
    const int rounds = static_cast<int>(std::clamp(rings * rings, 2.0, 24.0));
    std::vector<Tensor> next(n);
    for (int round = 0; round < rounds; ++round) {
        forAll(n, [&](uint32_t v) {
            Tensor sum = shape[v];
            for (uint32_t w : input.neighbors[v]) for (int i = 0; i < 6; ++i) sum[i] += shape[w][i];
            for (auto& x : sum) x /= 1.0 + input.neighbors[v].size();
            next[v] = sum;
        });
        shape.swap(next);
    }
    forAll(n, [&](uint32_t v) {
        const auto nrm = metric.normal[v];
        const auto u = normalize(cross(nrm, std::abs(nrm.x) < 0.7 ? v3(1,0,0) : v3(0,1,0)));
        const auto w = cross(nrm, u);
        const auto& s = shape[v];
        auto apply = [&](const PGVec3d& a) {
            return v3(s[0]*a.x + s[1]*a.y + s[2]*a.z, s[1]*a.x + s[3]*a.y + s[4]*a.z, s[2]*a.x + s[4]*a.y + s[5]*a.z);
        };
        const double a = dot(u, apply(u)), b = dot(u, apply(w)), c = dot(w, apply(w));
        const double spread = std::sqrt((a - c) * (a - c) + 4 * b * b);
        const double angle = 0.5 * std::atan2(2 * b, a - c);
        input.guide[v] = add(mul(u, std::cos(angle)), mul(w, std::sin(angle)));
        input.guideWeight[v] = strength * 0.5 * std::min(1.0, spread * spacing * 2);
    });
}

// ----------------------------------------------------------------------------
// Contraction to one vertex per lattice point
// ----------------------------------------------------------------------------

struct Coarse {
    std::vector<PGVec3d> p, n, q, goal;
    std::vector<uint8_t> plane, rank;
    std::vector<uint32_t> chain;
    std::vector<double> s;
    std::vector<Tri> tris;
    std::unordered_set<uint64_t> features;
    std::vector<uint32_t> name; // working vertex to surviving vertex
};

class Contraction {
public:
    Contraction(const Shell& shell, const Metric& metric, const Features& features,
                const std::vector<PGVec3d>& orientation, const std::vector<PGVec3d>& lattice,
                const std::vector<double>& relativeSize, double spacing)
        : shell_(shell), normal_(metric.normal), features_(features), q_(orientation), goal_(lattice),
          weight_(metric.area), size_(relativeSize), h_(spacing), tris_(shell.tris), alive_(shell.tris.size(), 1),
          around_(shell.p.size()), stamp_(shell.p.size(), 0) {
        for (uint32_t t = 0; t < tris_.size(); ++t) for (uint32_t v : tris_[t]) around_[v].push_back(t);
        for (const auto& [key, mark] : shell.marks.map) if (mark & kMarkFeature) marked_.insert(key);
    }

    Coarse run(const Checkpoint& checkpoint) {
        for (int pass = 0; pass < 3; ++pass) {
            // The later passes retry edges that were blocked by their surroundings.
            const double flip = pass == 0 ? 0.35 : (pass == 1 ? 0.1 : 0.0);
            sweep(0.62, flip, [&](double f) { checkpoint((pass + f) / 3); });
        }
        removeCrowded();
        return collect();
    }

private:
    /// Near singularities the lattice can leave extra vertices behind. An
    /// interior vertex with three or four small triangles only adds clutter.
    void removeCrowded() {
        for (bool changed = true; changed;) {
            changed = false;
            for (uint32_t v = 0; v < around_.size(); ++v) {
                const size_t valence = around_[v].size();
                if (features_.rank[v] || valence < 3 || valence > 5) continue;
                double area = 0;
                for (uint32_t t : around_[v])
                    area += 0.5 * length(cross(sub(goal_[tris_[t][1]], goal_[tris_[t][0]]), sub(goal_[tris_[t][2]], goal_[tris_[t][0]])));
                const double h = size_.empty() ? h_ : h_ * size_[v];
                if (valence > 3 && area > (valence == 4 ? 1.3 : 1.0) * h * h) continue;
                std::vector<uint32_t> ring;
                neighbors(v, ring);
                std::stable_sort(ring.begin(), ring.end(), [&](uint32_t a, uint32_t b) { return cost(v, a) < cost(v, b); });
                for (uint32_t w : ring) {
                    if (!allowed(v, w, 0)) continue;
                    contract(v, w);
                    changed = true;
                    break;
                }
            }
        }
    }

    struct Item {
        double cost; uint32_t a, b, stamp;
        bool operator<(const Item& o) const { // reversed for a min-heap
            return cost != o.cost ? cost > o.cost : (a != o.a ? a > o.a : b > o.b);
        }
    };

    double cost(uint32_t a, uint32_t b) const {
        const double h = size_.empty() ? h_ : h_ * 0.5 * (size_[a] + size_[b]);
        return dist(goal_[a], goal_[b]) / h;
    }

    void neighbors(uint32_t v, std::vector<uint32_t>& out) const {
        out.clear();
        for (uint32_t t : around_[v]) for (uint32_t w : tris_[t]) if (w != v) out.push_back(w);
        std::sort(out.begin(), out.end());
        out.erase(std::unique(out.begin(), out.end()), out.end());
    }
    bool isFeature(uint32_t a, uint32_t b) const { return marked_.count(edgeKey(a, b)) != 0; }

    /// Can `u` slide onto `v` without changing topology or folding the surface?
    bool allowed(uint32_t u, uint32_t v, double flip) {
        const uint8_t ru = features_.rank[u], rv = features_.rank[v];
        if (ru == 2 || ru > rv) return false;
        if (ru == 1 && !isFeature(u, v)) return false;
        neighbors(u, nu_);
        neighbors(v, nv_);
        common_.clear();
        std::set_intersection(nu_.begin(), nu_.end(), nv_.begin(), nv_.end(), std::back_inserter(common_));
        size_t shared = 0;
        for (uint32_t t : around_[u]) if (has(t, v)) ++shared;
        if (shared == 0 || common_.size() != shared) return false;
        if (around_[u].size() + around_[v].size() <= 2 * shared) return false;
        for (uint32_t w : common_) if (isFeature(u, w) && isFeature(v, w)) return false;
        if (shell_.plane[v]) for (uint32_t w : nu_) {
            if (w == v || !(shell_.plane[w] & shell_.plane[v])) continue;
            if (!std::binary_search(nv_.begin(), nv_.end(), w) && !isFeature(u, w)) return false;
        }
        if (nu_.size() + nv_.size() > 28 + shared) return false;
        for (uint32_t t : around_[u]) {
            if (has(t, v)) continue;
            Tri moved = tris_[t];
            for (auto& w : moved) if (w == u) w = v;
            for (uint32_t other : around_[v]) if (alive_[other] && same(tris_[other], moved)) return false;
            const auto before = areaVector(tris_[t]), after = areaVector(moved);
            const double la = length(after), lb = length(before);
            if (la <= 1e-14 * h_ * h_) return false;
            auto facing = add(add(normal_[moved[0]], normal_[moved[1]]), normal_[moved[2]]);
            facing = normalize(facing);
            if (dot(after, facing) < flip * la) return false;
            if (lb > 1e-6 * h_ * h_ && dot(before, facing) > 0 && dot(after, before) < (flip - 0.35) * la * lb) return false;
        }
        return true;
    }

    PGVec3d areaVector(const Tri& t) const {
        return cross(sub(shell_.p[t[1]], shell_.p[t[0]]), sub(shell_.p[t[2]], shell_.p[t[0]]));
    }
    bool has(uint32_t t, uint32_t v) const { return tris_[t][0] == v || tris_[t][1] == v || tris_[t][2] == v; }
    static bool same(const Tri& a, const Tri& b) {
        for (uint32_t v : a) if (v != b[0] && v != b[1] && v != b[2]) return false;
        return true;
    }

    void contract(uint32_t u, uint32_t v) {
        for (uint32_t w : nu_) {
            if (w == v || !isFeature(u, w)) continue;
            marked_.erase(edgeKey(u, w));
            marked_.insert(edgeKey(v, w));
        }
        marked_.erase(edgeKey(u, v));
        for (uint32_t t : around_[u]) {
            if (has(t, v)) {
                alive_[t] = 0;
                for (uint32_t w : tris_[t]) if (w != u) {
                    auto& list = around_[w];
                    list.erase(std::find(list.begin(), list.end(), t));
                }
            } else {
                for (auto& w : tris_[t]) if (w == u) w = v;
                around_[v].push_back(t);
            }
        }
        std::vector<uint32_t>().swap(around_[u]);
        if (features_.rank[u] == features_.rank[v]) {
            const double wu = weight_[u], wv = weight_[v];
            if (wu + wv > 0) goal_[v] = mul(add(mul(goal_[u], wu), mul(goal_[v], wv)), 1 / (wu + wv));
        }
        weight_[v] += weight_[u];
        ++stamp_[u];
        ++stamp_[v];
    }

    void sweep(double limit, double flip, const Checkpoint& checkpoint) {
        std::priority_queue<Item> queue;
        auto push = [&](uint32_t a, uint32_t b) {
            if (a > b) std::swap(a, b);
            const double c = cost(a, b);
            if (c < limit) queue.push({c, a, b, stamp_[a] + stamp_[b]});
        };
        std::vector<uint32_t> ring;
        for (uint32_t v = 0; v < around_.size(); ++v) {
            neighbors(v, ring);
            for (uint32_t w : ring) if (w > v) push(v, w);
        }
        size_t steps = 0, expected = std::max<size_t>(queue.size(), 1);
        while (!queue.empty()) {
            if ((++steps & 0x3fff) == 0) checkpoint(std::min(1.0, double(steps) / expected));
            const Item item = queue.top();
            queue.pop();
            if (item.stamp != stamp_[item.a] + stamp_[item.b] || around_[item.a].empty() || around_[item.b].empty()) continue;
            // Keep the vertex that already sits closer to the shared lattice point.
            const auto middle = lerp(goal_[item.a], goal_[item.b], 0.5);
            uint32_t u = item.a, v = item.b;
            const bool prefer = features_.rank[u] != features_.rank[v] ? features_.rank[u] > features_.rank[v]
                : distSq(shell_.p[u], middle) < distSq(shell_.p[v], middle);
            if (prefer) std::swap(u, v);
            if (!allowed(u, v, flip)) {
                std::swap(u, v);
                if (!allowed(u, v, flip)) continue;
            }
            contract(u, v);
            neighbors(v, ring);
            for (uint32_t w : ring) push(v, w);
        }
    }

    Coarse collect() const {
        Coarse out;
        auto& name = out.name;
        name.assign(shell_.p.size(), kInvalidIdx);
        for (uint32_t v = 0; v < shell_.p.size(); ++v) {
            if (around_[v].empty()) continue;
            name[v] = static_cast<uint32_t>(out.p.size());
            out.p.push_back(shell_.p[v]);
            out.n.push_back(normal_[v]);
            out.q.push_back(q_[v]);
            out.goal.push_back(goal_[v]);
            out.plane.push_back(shell_.plane[v]);
            out.rank.push_back(features_.rank[v]);
            out.chain.push_back(features_.chain[v]);
            out.s.push_back(features_.s[v]);
        }
        for (uint32_t t = 0; t < tris_.size(); ++t)
            if (alive_[t]) out.tris.push_back({name[tris_[t][0]], name[tris_[t][1]], name[tris_[t][2]]});
        for (uint64_t key : marked_) out.features.insert(edgeKey(name[key >> 32], name[uint32_t(key)]));
        return out;
    }

    const Shell& shell_;
    const std::vector<PGVec3d>& normal_;
    const Features& features_;
    const std::vector<PGVec3d>& q_;
    std::vector<PGVec3d> goal_;
    std::vector<double> weight_;
    const std::vector<double>& size_;
    double h_;
    std::vector<Tri> tris_;
    std::vector<uint8_t> alive_;
    std::vector<std::vector<uint32_t>> around_;
    std::vector<uint32_t> stamp_;
    std::unordered_set<uint64_t> marked_;
    std::vector<uint32_t> nu_, nv_, common_;
};

// ----------------------------------------------------------------------------
// The polygon mesh being finished
// ----------------------------------------------------------------------------

using Face = std::array<uint32_t, 4>; // a triangle has kInvalidIdx last
int sides(const Face& f) { return f[3] == kInvalidIdx ? 3 : 4; }

struct Poly {
    std::vector<PGVec3d> p, n;
    std::vector<uint8_t> plane, rank;
    std::vector<Face> faces;
    std::vector<std::vector<uint32_t>> rail;  // per chain, vertices in order including fixed ends
    std::vector<std::vector<double>> railS;
};

struct QuadShape { double worst = 180, spread = 180; };

QuadShape quadShape(const std::array<PGVec3d, 4>& p, const PGVec3d& facing) {
    QuadShape out{0, 0};
    for (int k = 0; k < 4; ++k) {
        const auto a = normalize(sub(p[(k + 1) % 4], p[k]), 0), b = normalize(sub(p[(k + 3) % 4], p[k]), 0);
        double angle = std::acos(std::clamp(dot(a, b), -1.0, 1.0)) * 180 / kPi;
        if (dot(cross(a, b), facing) < 0) angle = 360 - angle;
        out.worst = std::max(out.worst, std::abs(angle - 90));
        out.spread += std::abs(angle - 90) / 4;
    }
    return out;
}

QuadShape faceShape(const Coarse& mesh, const Face& quad) {
    PGVec3d facing{};
    for (uint32_t v : quad) facing = add(facing, mesh.n[v]);
    return quadShape({mesh.p[quad[0]], mesh.p[quad[1]], mesh.p[quad[2]], mesh.p[quad[3]]}, normalize(facing));
}

/// Two triangles on either side of one quad outline a hexagon, which one
/// diagonal can divide into two quads.
void mergeAcrossQuads(const Coarse& mesh, std::vector<Face>& faces, std::vector<uint32_t>& valence) {
    for (bool changed = true; changed;) {
        changed = false;
        std::unordered_map<uint64_t, std::array<uint32_t, 2>> sidesOf;
        for (uint32_t i = 0; i < faces.size(); ++i) for (int k = 0, n = sides(faces[i]); k < n; ++k) {
            auto [it, inserted] = sidesOf.try_emplace(edgeKey(faces[i][k], faces[i][(k + 1) % n]), std::array{i, kInvalidIdx});
            if (!inserted) it->second[1] = i;
        }
        std::vector<uint8_t> touched(faces.size(), 0);
        for (uint32_t i = 0; i < faces.size(); ++i) {
            const auto quad = faces[i];
            if (touched[i] || sides(quad) != 4) continue;
            struct Side { int k; uint32_t face, apex; };
            std::vector<Side> triangles;
            for (int k = 0; k < 4; ++k) {
                const uint64_t key = edgeKey(quad[k], quad[(k + 1) % 4]);
                const auto pair = sidesOf.at(key);
                const uint32_t other = pair[0] == i ? pair[1] : pair[0];
                if (other == kInvalidIdx || touched[other] || sides(faces[other]) != 3 || mesh.features.count(key)) continue;
                uint32_t apex = kInvalidIdx;
                for (int j = 0; j < 3; ++j)
                    if (faces[other][j] != quad[k] && faces[other][j] != quad[(k + 1) % 4]) apex = faces[other][j];
                triangles.push_back({k, other, apex});
            }
            double bestScore = INFINITY;
            Face bestA{}, bestB{};
            size_t first = 0, second = 0;
            for (size_t x = 0; x < triangles.size(); ++x) for (size_t y = x + 1; y < triangles.size(); ++y) {
                if (triangles[x].apex == triangles[y].apex) continue;
                std::vector<uint32_t> loop;
                for (int k = 0; k < 4; ++k) {
                    loop.push_back(quad[k]);
                    for (size_t t : {x, y}) if (triangles[t].k == k) loop.push_back(triangles[t].apex);
                }
                for (int d = 0; d < 3; ++d) {
                    const Face a = {loop[d], loop[d + 1], loop[d + 2], loop[d + 3]};
                    const Face b = {loop[d + 3], loop[(d + 4) % 6], loop[(d + 5) % 6], loop[d]};
                    if (sidesOf.count(edgeKey(loop[d], loop[d + 3]))) continue;
                    // Every corner that loses its inner edge must keep three others.
                    bool thin = false;
                    for (size_t t : {x, y}) for (uint32_t v : {quad[triangles[t].k], quad[(triangles[t].k + 1) % 4]}) {
                        const int lost = int(std::count_if(triangles.begin(), triangles.end(), [&](const Side& s) {
                            return (&s == &triangles[x] || &s == &triangles[y]) && (quad[s.k] == v || quad[(s.k + 1) % 4] == v); }));
                        thin = thin || int(valence[v]) - lost + (v == loop[d] || v == loop[d + 3]) < 3;
                    }
                    if (thin) continue;
                    const auto sa = faceShape(mesh, a), sb = faceShape(mesh, b);
                    const double worst = std::max(sa.worst, sb.worst), score = worst + sa.spread + sb.spread;
                    if (worst > 70 || score >= bestScore) continue;
                    bestScore = score; bestA = a; bestB = b; first = x; second = y;
                }
            }
            if (!std::isfinite(bestScore)) continue;
            for (size_t t : {first, second}) for (uint32_t v : {quad[triangles[t].k], quad[(triangles[t].k + 1) % 4]}) --valence[v];
            ++valence[bestA[0]]; ++valence[bestA[3]];
            sidesOf.try_emplace(edgeKey(bestA[0], bestA[3]), std::array{i, triangles[first].face});
            faces[i] = bestA;
            faces[triangles[first].face] = bestB;
            faces[triangles[second].face] = {kInvalidIdx, kInvalidIdx, kInvalidIdx, kInvalidIdx};
            touched[i] = touched[triangles[first].face] = touched[triangles[second].face] = 1;
            changed = true;
        }
        std::erase_if(faces, [](const Face& f) { return f[0] == kInvalidIdx; });
    }
}

/// Pair triangles across lattice diagonals, best shapes first.
std::vector<Face> pairTriangles(const Coarse& mesh) {
    struct Pair { double score; uint32_t a, b; Face quad; uint32_t u, v; };
    std::vector<Pair> pairs;
    std::vector<uint32_t> valence(mesh.p.size(), 0);
    forEachEdge(edgeUses(mesh.tris), [&](std::span<const EdgeUse> e) {
        const uint32_t u = uint32_t(e[0].key >> 32), v = uint32_t(e[0].key);
        ++valence[u]; ++valence[v];
        if (e.size() != 2 || mesh.features.count(e[0].key)) return;
        const auto& s = mesh.tris[e[0].tri];
        const auto& t = mesh.tris[e[1].tri];
        const int k = e[0].side;
        const Face quad = {s[k], t[(e[1].side + 2) % 3], s[(k + 1) % 3], s[(k + 2) % 3]};
        PGVec3d facing{};
        for (uint32_t w : quad) facing = add(facing, mesh.n[w]);
        const auto shape = quadShape({mesh.p[quad[0]], mesh.p[quad[1]], mesh.p[quad[2]], mesh.p[quad[3]]}, normalize(facing));
        if (shape.worst > 72) return;
        // A lattice diagonal runs at 45 degrees to the field.
        const auto d = normalize(sub(mesh.p[v], mesh.p[u]), 0);
        double skew = 0;
        for (uint32_t w : {u, v}) {
            const double x = std::abs(dot(d, mesh.q[w])), y = std::abs(dot(d, cross(mesh.n[w], mesh.q[w])));
            skew += std::abs(45 - std::atan2(y, x) * 180 / kPi) / 2;
        }
        pairs.push_back({shape.worst + shape.spread + skew, e[0].tri, e[1].tri, quad, u, v});
    });
    std::stable_sort(pairs.begin(), pairs.end(), [](const Pair& a, const Pair& b) { return a.score < b.score; });
    std::vector<uint8_t> used(mesh.tris.size(), 0);
    std::vector<Face> faces;
    for (const auto& pair : pairs) {
        if (used[pair.a] || used[pair.b] || valence[pair.u] <= 3 || valence[pair.v] <= 3) continue;
        used[pair.a] = used[pair.b] = 1;
        --valence[pair.u]; --valence[pair.v];
        faces.push_back(pair.quad);
    }
    for (uint32_t t = 0; t < mesh.tris.size(); ++t)
        if (!used[t]) faces.push_back({mesh.tris[t][0], mesh.tris[t][1], mesh.tris[t][2], kInvalidIdx});
    mergeAcrossQuads(mesh, faces, valence);
    return faces;
}

/// Even out the spacing along every feature line.
void slideRails(Poly& mesh, const Features& features) {
    for (uint32_t c = 0; c < mesh.rail.size(); ++c) {
        auto& s = mesh.railS[c];
        const auto& chain = features.chains[c];
        const size_t n = s.size();
        if (n < 3) continue;
        const auto before = s;
        for (size_t i = 0; i < n; ++i) {
            if (!chain.closed && (i == 0 || i + 1 == n)) continue;
            const double low = i ? before[i - 1] : before[n - 1] - chain.total();
            const double high = i + 1 < n ? before[i + 1] : before[0] + chain.total();
            s[i] = 0.5 * before[i] + 0.25 * (low + high);
            mesh.p[mesh.rail[c][i]] = chain.at(s[i]);
        }
    }
}

Poly toPoly(Coarse mesh, const Features& features) {
    Poly out;
    out.p = mesh.p; out.n = mesh.n; out.plane = mesh.plane; out.rank = mesh.rank;
    out.rail.resize(features.chains.size());
    out.railS.resize(features.chains.size());
    for (uint32_t v = 0; v < mesh.p.size(); ++v) if (mesh.rank[v] == 1) out.rail[mesh.chain[v]].push_back(v);
    for (uint32_t c = 0; c < out.rail.size(); ++c) {
        auto& rail = out.rail[c];
        auto& s = out.railS[c];
        const auto& chain = features.chains[c];
        std::sort(rail.begin(), rail.end(), [&](uint32_t a, uint32_t b) { return mesh.s[a] < mesh.s[b]; });
        for (uint32_t v : rail) s.push_back(mesh.s[v]);
        if (chain.closed) continue;
        rail.insert(rail.begin(), mesh.name[chain.verts.front()]); // corners always survive
        rail.push_back(mesh.name[chain.verts.back()]);
        s.insert(s.begin(), 0);
        s.push_back(chain.total());
    }
    // Judge pairs by where the vertices are heading, not where they started.
    for (uint32_t v = 0; v < mesh.p.size(); ++v) if (mesh.rank[v] == 0) out.p[v] = mesh.goal[v];
    for (int round = 0; round < 100; ++round) slideRails(out, features);
    mesh.p = out.p;
    out.faces = pairTriangles(mesh);
    return out;
}

class Finisher {
public:
    Finisher(const Surface& surface, const Features& features) : surface_(surface), features_(features) {}

    /// Fit a regular polygon of the intended size to every face, then move each
    /// vertex to the average of its fitted corners and back onto the surface.
    /// The size term keeps vertices from sliding off fingertips and noses.
    void relax(Poly& mesh, double length, int rounds, const Checkpoint& checkpoint) const {
        PGAdjacency corners;
        corners.build(mesh.p.size(), [&](auto add) {
            for (uint32_t i = 0; i < mesh.faces.size(); ++i)
                for (int k = 0; k < sides(mesh.faces[i]); ++k) add(mesh.faces[i][k], 4 * i + k);
        });
        std::vector<PGVec3d> fitted(mesh.faces.size() * 4), next(mesh.p.size()), normal(mesh.p.size());
        for (int round = 0; round < rounds; ++round) {
            checkpoint(double(round) / rounds);
            slideRails(mesh, features_);
            forAll(mesh.faces.size(), [&](uint32_t i) {
                const auto& f = mesh.faces[i];
                const int count = sides(f);
                PGVec3d center{}, facing{}, spoke{};
                for (int k = 0; k < count; ++k) { center = add(center, mesh.p[f[k]]); facing = add(facing, mesh.n[f[k]]); }
                center = mul(center, 1.0 / count);
                facing = normalize(facing);
                const auto turn = [&](const PGVec3d& d, double angle) {
                    return add(mul(d, std::cos(angle)), mul(cross(facing, d), std::sin(angle)));
                };
                const double step = 2 * kPi / count;
                for (int k = 0; k < count; ++k) {
                    const auto d = sub(mesh.p[f[k]], center);
                    spoke = add(spoke, turn(sub(d, mul(facing, dot(facing, d))), -step * k));
                }
                spoke = mul(spoke, 1.0 / count);
                const double size = pg::length(spoke), ideal = length / (2 * std::sin(step / 2));
                if (size > 1e-9 * length) spoke = mul(spoke, (0.6 * size + 0.4 * ideal) / size);
                for (int k = 0; k < count; ++k) fitted[4 * i + k] = add(center, turn(spoke, step * k));
            });
            forAll(mesh.p.size(), [&](uint32_t v) {
                next[v] = mesh.p[v];
                normal[v] = mesh.n[v];
                if (mesh.rank[v] || corners[v].empty()) return;
                PGVec3d sum{};
                for (uint32_t c : corners[v]) sum = add(sum, fitted[c]);
                const auto hit = surface_.closest(lerp(mesh.p[v], mul(sum, 1.0 / corners[v].size()), 0.8), mesh.n[v]);
                if (hit.tri == kInvalidIdx) return;
                next[v] = hit.point;
                const auto n = normalize(add(mesh.n[v], hit.normal));
                if (lengthSq(n) > 0.5) normal[v] = n;
            });
            mesh.p.swap(next);
            mesh.n.swap(normal);
        }
        checkpoint(1);
    }

    /// One Catmull-Clark style split. Every face becomes quads.
    Poly split(const Poly& mesh) const {
        Poly out;
        out.p = mesh.p; out.n = mesh.n; out.plane = mesh.plane; out.rank = mesh.rank;
        out.rail.resize(mesh.rail.size());
        out.railS.resize(mesh.rail.size());
        std::unordered_map<uint64_t, uint32_t> middle;
        auto add_ = [&](const PGVec3d& p, const PGVec3d& n, uint8_t plane, uint8_t rank) {
            out.p.push_back(p); out.n.push_back(n); out.plane.push_back(plane); out.rank.push_back(rank);
            return static_cast<uint32_t>(out.p.size() - 1);
        };
        for (uint32_t c = 0; c < mesh.rail.size(); ++c) {
            const auto& rail = mesh.rail[c];
            const auto& chain = features_.chains[c];
            const size_t count = rail.size();
            for (size_t i = 0; i < count; ++i) {
                out.rail[c].push_back(rail[i]);
                out.railS[c].push_back(mesh.railS[c][i]);
                const bool last = i + 1 == count;
                if (last && !chain.closed) break;
                const uint32_t a = rail[i], b = rail[(i + 1) % count];
                const double s0 = mesh.railS[c][i], s1 = mesh.railS[c][(i + 1) % count] + (last ? chain.total() : 0);
                const double s = 0.5 * (s0 + s1);
                const uint32_t m = add_(chain.at(s), normalize(add(mesh.n[a], mesh.n[b])),
                                        mesh.plane[a] & mesh.plane[b], 1);
                middle.emplace(edgeKey(a, b), m);
                out.rail[c].push_back(m);
                out.railS[c].push_back(s);
            }
        }
        auto middleOf = [&](uint32_t a, uint32_t b) {
            auto it = middle.find(edgeKey(a, b));
            if (it != middle.end()) return it->second;
            const auto n = normalize(add(mesh.n[a], mesh.n[b]));
            const auto hit = surface_.closest(lerp(mesh.p[a], mesh.p[b], 0.5), n);
            const uint32_t m = add_(hit.point, n, 0, 0);
            middle.emplace(edgeKey(a, b), m);
            return m;
        };
        for (const auto& f : mesh.faces) {
            const int count = sides(f);
            PGVec3d center{}, n{};
            for (int k = 0; k < count; ++k) { center = add(center, mesh.p[f[k]]); n = add(n, mesh.n[f[k]]); }
            n = normalize(n);
            const auto hit = surface_.closest(mul(center, 1.0 / count), n);
            const uint32_t c = add_(hit.point, n, 0, 0);
            for (int k = 0; k < count; ++k)
                out.faces.push_back({f[k], middleOf(f[k], f[(k + 1) % count]), c, middleOf(f[(k + count - 1) % count], f[k])});
        }
        return out;
    }

private:
    const Surface& surface_;
    const Features& features_;
};

/// The same per-face conditions the mesh validator enforces.
bool validFace(const Poly& mesh, const Face& f, double tolerance) {
    std::vector<PGVec3d> points;
    for (int k = 0; k < sides(f); ++k) points.push_back(mesh.p[f[k]]);
    for (size_t k = 0; k < points.size(); ++k)
        if (dist(points[k], points[(k + 1) % points.size()]) < tolerance) return false;
    const auto n = computeNewellNormal(points);
    if (lengthSq(n) < 0.5 || computePolygonArea(points, n) < tolerance * tolerance) return false;
    if (isPolygonSelfCrossing2D(points, n, tolerance)) return false;
    std::vector<Tri> local;
    triangulateFaceLocal(points, n, local);
    for (const auto& t : local)
        if (0.5 * length(cross(sub(points[t[1]], points[t[0]]), sub(points[t[2]], points[t[0]]))) < tolerance * tolerance)
            return false;
    PGVec3d facing{};
    for (int k = 0; k < sides(f); ++k) facing = add(facing, mesh.n[f[k]]);
    return dot(n, facing) > 0;
}

/// Pull folded or collapsed faces apart. Leaves the surface where it must, and
/// after a while lets vertices on feature lines give way too.
size_t untangle(Poly& mesh, double tolerance) {
    std::vector<std::vector<uint32_t>> faces(mesh.p.size());
    for (uint32_t i = 0; i < mesh.faces.size(); ++i)
        for (int k = 0; k < sides(mesh.faces[i]); ++k) faces[mesh.faces[i][k]].push_back(i);
    std::vector<uint32_t> bad;
    for (int round = 0; round < 48; ++round) {
        bad.clear();
        for (uint32_t i = 0; i < mesh.faces.size(); ++i) if (!validFace(mesh, mesh.faces[i], tolerance)) bad.push_back(i);
        if (bad.empty()) return 0;
        std::set<uint32_t> move;
        for (uint32_t i : bad) for (int k = 0; k < sides(mesh.faces[i]); ++k)
            if (!mesh.rank[mesh.faces[i][k]] || (round >= 24 && mesh.rank[mesh.faces[i][k]] == 1)) move.insert(mesh.faces[i][k]);
        for (uint32_t v : move) {
            PGVec3d sum{};
            double count = 0;
            for (uint32_t i : faces[v]) for (int k = 0; k < sides(mesh.faces[i]); ++k)
                if (mesh.faces[i][k] != v) { sum = add(sum, mesh.p[mesh.faces[i][k]]); ++count; }
            auto p = lerp(mesh.p[v], mul(sum, 1 / count), 0.5);
            if (mesh.plane[v] & 1) p.x = 0;
            if (mesh.plane[v] & 2) p.y = 0;
            if (mesh.plane[v] & 4) p.z = 0;
            mesh.p[v] = p;
        }
    }
    return bad.size();
}

/// Reflect across each requested plane, sharing the vertices on it.
/// `source` maps each vertex back to the one it was copied from.
void mirror(Poly& mesh, uint32_t axes, std::vector<uint32_t>& source) {
    source.resize(mesh.p.size());
    std::iota(source.begin(), source.end(), 0u);
    for (int axis = 0; axis < 3; ++axis) {
        if (!(axes >> axis & 1)) continue;
        const uint8_t bit = uint8_t(1 << axis);
        // Share only the ends of open plane edges. A lone touching point stays separate.
        std::unordered_map<uint64_t, int> uses;
        for (const auto& f : mesh.faces) for (int k = 0, n = sides(f); k < n; ++k) ++uses[edgeKey(f[k], f[(k + 1) % n])];
        std::vector<uint8_t> shared(mesh.p.size(), 0);
        for (const auto& [key, count] : uses) {
            const uint32_t a = uint32_t(key >> 32), b = uint32_t(key);
            if (count == 1 && (mesh.plane[a] & mesh.plane[b] & bit)) shared[a] = shared[b] = 1;
        }
        const size_t n = mesh.p.size(), count = mesh.faces.size();
        std::vector<uint32_t> twin(n);
        auto flip = [axis](PGVec3d v) { (axis == 0 ? v.x : axis == 1 ? v.y : v.z) *= -1; return v; };
        for (uint32_t v = 0; v < n; ++v) {
            if (shared[v]) { twin[v] = v; continue; }
            twin[v] = static_cast<uint32_t>(mesh.p.size());
            mesh.p.push_back(flip(mesh.p[v]));
            mesh.n.push_back(flip(mesh.n[v]));
            mesh.plane.push_back(mesh.plane[v]);
            mesh.rank.push_back(mesh.rank[v]);
            source.push_back(source[v]);
        }
        for (size_t i = 0; i < count; ++i) {
            const auto f = mesh.faces[i];
            if (sides(f) == 3) mesh.faces.push_back({twin[f[0]], twin[f[2]], twin[f[1]], kInvalidIdx});
            else mesh.faces.push_back({twin[f[0]], twin[f[3]], twin[f[2]], twin[f[1]]});
        }
    }
}


struct Attributes {
    // Three source corners and weights per output corner.
    struct Sample { Tri corner{kInvalidIdx, kInvalidIdx, kInvalidIdx}; PGVec3d weight{}; };
    std::vector<Sample> samples;
    std::vector<uint32_t> face;
    std::vector<float> mask;
};

/// Read the source at each face, corner and vertex. Corners look slightly
/// toward their own face, so a corner on a border reads the correct side.
Attributes sampleSource(const Poly& mesh, const Surface& surface, const Shell& original, const PGMeshOpaque& source) {
    Attributes out;
    out.samples.resize(mesh.faces.size() * 4);
    out.face.resize(mesh.faces.size());
    out.mask.assign(mesh.p.size(), 0);
    auto find = [&](const PGVec3d& p, const PGVec3d& facing, Attributes::Sample& sample) {
        const auto hit = surface.closest(p, facing);
        if (hit.tri == kInvalidIdx) return kInvalidIdx;
        sample.corner = original.corner[surface.triangle(hit.tri).triInFace];
        sample.weight = hit.weights;
        return surface.triangle(hit.tri).faceIdx;
    };
    forAll(mesh.faces.size(), [&](uint32_t i) {
        const auto& f = mesh.faces[i];
        const int count = sides(f);
        PGVec3d center{}, facing{};
        for (int k = 0; k < count; ++k) { center = add(center, mesh.p[f[k]]); facing = add(facing, mesh.n[f[k]]); }
        center = mul(center, 1.0 / count);
        facing = normalize(facing);
        Attributes::Sample ignored;
        out.face[i] = find(center, facing, ignored);
        for (int k = 0; k < count; ++k) find(lerp(mesh.p[f[k]], center, 1e-2), facing, out.samples[4 * i + k]);
    });
    forAll(mesh.p.size(), [&](uint32_t v) {
        Attributes::Sample sample;
        if (find(mesh.p[v], mesh.n[v], sample) == kInvalidIdx) return;
        double mask = 0;
        for (int k = 0; k < 3; ++k) mask += getCoord(sample.weight, k) * source.vertices[source.cornerVert[sample.corner[k]]].mask;
        out.mask[v] = static_cast<float>(std::clamp(mask, 0.0, 1.0));
    });
    return out;
}

struct Prepared {
    Shell shell;
    Features features;
    Metric metric;
    std::unique_ptr<FieldSolver> field;
    double limit = 0;
};

} // namespace

PGStatus pg_mesh_quad_remesh(PGMeshRef mesh, const PGQuadRemeshOptions* options,
                             PGQuadRemeshProgress progress, void* context,
                             PGMeshRef* outMesh, PGQuadRemeshReport* outReport, PGDiagnosticList* outDiagnostics) {
    return pg_mesh_quad_remesh_guided(mesh, options, 0, nullptr, 0, progress, context, outMesh, outReport, outDiagnostics);
}

PGStatus pg_mesh_quad_remesh_guided(PGMeshRef mesh, const PGQuadRemeshOptions* options,
                                    double maskStrength, const PGVec3d* guide, size_t guideCount,
                                    PGQuadRemeshProgress progress, void* context,
                                    PGMeshRef* outMesh, PGQuadRemeshReport* outReport, PGDiagnosticList* outDiagnostics) {
    if (outMesh) *outMesh = nullptr;
    if (outReport) *outReport = {};
    auto refuse = [&](PGStatus status, const char* message) {
        DiagBuilder errors;
        errors.add(status, PG_DOMAIN_FACE, 0, message);
        errors.flush(outDiagnostics);
        return status;
    };
    if (!mesh || !options || !outMesh || mesh->faces.empty())
        return refuse(PG_ERR_INVALID_ARGUMENT, "Quad remeshing needs a mesh with faces.");
    if (!isFinite(maskStrength) || maskStrength < 0 || maskStrength > 1)
        return refuse(PG_ERR_INVALID_ARGUMENT, "Choose a mask strength from 0 to 1.");
    if (guideCount == 1 || guideCount > 1025 || (guideCount && !guide))
        return refuse(PG_ERR_INVALID_ARGUMENT, "Choose a guide with 2 to 1025 points.");
    for (size_t i = 0; i < guideCount; ++i) if (!isFinite(guide[i]))
        return refuse(PG_ERR_INVALID_ARGUMENT, "The flow guide contains invalid coordinates.");
    if (options->targetFaces < 4 || options->targetFaces > 2000000)
        return refuse(PG_ERR_INVALID_ARGUMENT, "Choose a target between 4 and 2,000,000 faces.");
    if (options->mode != PG_QUAD_PURE && options->mode != PG_QUAD_DOMINANT)
        return refuse(PG_ERR_INVALID_ARGUMENT, "Unknown quad mode.");
    if (options->symmetryAxes > 7 || !isFinite(options->sharpAngle) || options->sharpAngle < 0 || options->sharpAngle > kPi
        || !isFinite(options->curvatureAlignment) || options->curvatureAlignment < 0 || options->curvatureAlignment > 1)
        return refuse(PG_ERR_INVALID_ARGUMENT, "Quad remesh settings are out of range.");

    try {
        PGTraceSpan trace("Mesh.quadRemesh");
        double reached = 0;
        auto stage = [&](double from, double to) -> Checkpoint {
            return [&, from, to](double fraction) {
                reached = std::max(reached, from + (to - from) * std::clamp(fraction, 0.0, 1.0));
                if (progress && !progress(context, reached)) throw Cancelled{};
            };
        };
        stage(0, 0)(0);

        Shell original = readShell(*mesh);
        AABB3d box;
        for (const auto& t : original.tris) for (uint32_t v : t) box.expand(original.p[v]);
        if (original.tris.empty() || !box.valid())
            return refuse(PG_ERR_DEGENERATE_GEOMETRY, "The mesh has no usable surface.");
        const double diagonal = dist(box.min, box.max);
        double whole = 0;
        for (const auto& t : original.tris)
            whole += 0.5 * length(cross(sub(original.p[t[1]], original.p[t[0]]), sub(original.p[t[2]], original.p[t[0]])));
        if (!(whole > diagonal * diagonal * 1e-12))
            return refuse(PG_ERR_DEGENERATE_GEOMETRY, "The mesh has no surface area.");

        const bool pure = options->mode == PG_QUAD_PURE;
        const double target = options->targetFaces;
        // A pure result splits every coarse cell in four.
        const double cells = pure ? target / 4 : target;
        const Options wanted{options->sharpAngle, options->keepMarkedEdges, options->keepMaterialBorders, options->transferUVs};
        double h = std::sqrt(whole / cells);
        markFeatures(original, *mesh, wanted, h);
        weldZeroEdges(original, diagonal * 1e-10);
        makeManifold(original);
        const uint32_t cutEdges = original.cutEdges;
        const Surface surface(original.p, original.tris, original.face);
        Shell base = original;
        double copies = 1;
        for (int axis = 0; axis < 3; ++axis) if (options->symmetryAxes >> axis & 1) {
            clipToPositive(base, axis, diagonal * 1e-9);
            copies *= 2;
        }
        if (base.tris.empty())
            return refuse(PG_ERR_EMPTY_RESULT, "Symmetry copies the positive side, and this mesh has nothing there.");
        if (options->symmetryAxes) makeManifold(base);
        std::vector<double> sizes;
        {
            const auto metric = measure(base);
            if (!(metric.total > 0)) return refuse(PG_ERR_EMPTY_RESULT, "No usable surface on the retained side.");
            h = std::sqrt(metric.total * copies / cells);
            sizes = paintedSizes(base, metric, surface, original, *mesh, maskStrength);
        }
        const size_t budget = options->triangleLimit ? options->triangleLimit : 6000000;

        auto prepare = [&](double spacing, const Checkpoint& step) {
            Prepared out;
            out.shell = base;
            out.limit = 0.6 * spacing;
            FieldInput input;
            input.relativeSize = sizes;
            refine(out.shell, input.relativeSize, out.limit, budget, step);
            if (options->symmetryAxes) splitPlaneChords(out.shell, input.relativeSize);
            out.features = traceFeatures(out.shell, spacing);
            out.metric = measure(out.shell);
            input.position = out.shell.p;
            input.normal = out.metric.normal;
            input.area = out.metric.area;
            input.neighbors = vertexNeighbors(out.shell.p.size(), out.shell.tris);
            input.tangent = out.features.tangent;
            for (uint8_t rank : out.features.rank)
                input.lock.push_back(rank == 0 ? Lock::free : (rank == 1 ? Lock::line : Lock::point));
            curvatureGuide(out.shell, out.metric, out.features, spacing, options->curvatureAlignment, input);
            if (guideCount && !followCurve(guide, guideCount, spacing, input)) return out;
            out.field = std::make_unique<FieldSolver>(std::move(input), step);
            return out;
        };

        // Features and topology change the count, so correct the spacing by measurement.
        Prepared work;
        Poly poly;
        Features lines; // the chains that `poly` rides on
        double bestError = INFINITY, bestSpacing = h;
        constexpr int attempts = 3;
        for (int attempt = 0; attempt < attempts; ++attempt) {
            const double from = 0.02 + 0.8 * attempt / attempts, span = 0.8 / attempts;
            if (!work.field || work.limit > 0.66 * h) {
                work = prepare(h, stage(from, from + 0.2 * span));
                if (!work.field) {
                    if (!poly.faces.empty()) break;
                    return refuse(PG_ERR_INVALID_ARGUMENT, "Place the guide curve closer to the surface and along it.");
                }
                work.field->solveOrientation(stage(from + 0.2 * span, from + 0.4 * span));
            }
            work.field->solvePosition(h, stage(from + 0.4 * span, from + 0.7 * span));
            Coarse coarse = Contraction(work.shell, work.metric, work.features, work.field->orientation(),
                                 work.field->latticePoint(), work.field->relativeSize(), h).run(stage(from + 0.7 * span, from + span));
            Poly candidate = toPoly(std::move(coarse), work.features);
            double count = 0;
            for (const auto& f : candidate.faces) count += pure ? sides(f) : 1;
            count *= copies;
            const double error = std::abs(std::log(count / target));
            if (error < bestError) {
                bestError = error;
                bestSpacing = h;
                poly = std::move(candidate);
                lines = work.features;
                if (error < 0.07 || attempt + 1 == attempts) break;
                h *= std::clamp(std::sqrt(count / target), 0.5, 2.0);
            } else break;
        }

        const Finisher finisher(surface, lines);
        finisher.relax(poly, bestSpacing, 30, stage(0.82, 0.88));
        if (pure) {
            poly = finisher.split(poly);
            finisher.relax(poly, bestSpacing / 2, 12, stage(0.88, 0.95));
        }
        const double tolerance = std::max(1e-9, diagonal * 1e-10) * 4;
        if (untangle(poly, tolerance)) { // rare, and only on tangled input
            std::vector<Face> faces;
            for (const auto& f : poly.faces) {
                if (sides(f) == 3 || validFace(poly, f, tolerance)) { faces.push_back(f); continue; }
                const bool other = distSq(poly.p[f[0]], poly.p[f[2]]) > distSq(poly.p[f[1]], poly.p[f[3]]);
                faces.push_back(other ? Face{f[0], f[1], f[3], kInvalidIdx} : Face{f[0], f[1], f[2], kInvalidIdx});
                faces.push_back(other ? Face{f[1], f[2], f[3], kInvalidIdx} : Face{f[0], f[2], f[3], kInvalidIdx});
            }
            poly.faces = std::move(faces);
        }

        const auto attributes = sampleSource(poly, surface, original, *mesh);
        stage(0.96, 0.96)(1);
        const size_t oneSide = poly.faces.size();
        std::vector<uint32_t> origin;
        mirror(poly, options->symmetryAxes, origin);

        std::vector<PGVertexRecord> vertices(poly.p.size());
        for (uint32_t v = 0; v < vertices.size(); ++v) vertices[v] = {v + 1ull, poly.p[v], attributes.mask[origin[v]]};
        // Every reflection appends the previous faces in order, wound the other way.
        std::vector<FaceSpec> specs(poly.faces.size());
        std::vector<Attributes::Sample> cornerSamples;
        std::vector<uint32_t> firstCorner(poly.faces.size());
        PGQuadRemeshReport report{};
        uint64_t nextID = vertices.size() + 1;
        for (size_t i = 0; i < poly.faces.size(); ++i) {
            const auto& f = poly.faces[i];
            const size_t from = i % oneSide;
            const bool reversed = std::popcount(i / oneSide) & 1;
            const int count = sides(f);
            auto& spec = specs[i];
            spec.id = nextID++;
            const uint32_t source = attributes.face[from];
            if (source != kInvalidIdx) {
                spec.materialSlot = mesh->faces[source].materialSlot;
                spec.flags = mesh->faces[source].flags;
            }
            for (int k = 0; k < count; ++k) {
                spec.vertexIDs.push_back(f[k] + 1ull);
                const auto& sample = attributes.samples[4 * from + (reversed ? (count - k) % count : k)];
                cornerSamples.push_back(sample);
                PGVec2f uv{};
                uint32_t flags = PG_CORNER_UNMAPPED_UV;
                if (options->transferUVs && sample.corner[0] != kInvalidIdx) {
                    double x = 0, y = 0;
                    flags = 0;
                    for (int j = 0; j < 3; ++j) {
                        const auto& c = mesh->corners[sample.corner[j]];
                        x += getCoord(sample.weight, j) * c.uv.x;
                        y += getCoord(sample.weight, j) * c.uv.y;
                        flags |= c.flags & PG_CORNER_UNMAPPED_UV;
                    }
                    uv = {static_cast<float>(x), static_cast<float>(y)};
                }
                spec.uvs.push_back(uv);
                spec.cornerFlags.push_back(flags);
            }
            if (count == 4) ++report.quadCount; else ++report.triangleCount;
        }

        std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash> marks;
        std::unordered_map<uint64_t, uint32_t> lineEdges;
        for (uint32_t c = 0; c < poly.rail.size(); ++c) {
            const auto& rail = poly.rail[c];
            const auto& chain = lines.chains[c];
            const auto& s = poly.railS[c];
            for (size_t i = 0; i < rail.size(); ++i) {
                const bool last = i + 1 == rail.size();
                if (last && !chain.closed) break;
                const double middle = (s[i] + (last ? s[0] + chain.total() : s[i + 1])) / 2;
                lineEdges[edgeKey(rail[i], rail[(i + 1) % rail.size()])] = static_cast<uint32_t>(chain.markAt(middle));
            }
        }
        std::unordered_set<uint64_t> counted;
        for (const auto& f : poly.faces) for (int k = 0, n = sides(f); k < n; ++k) {
            const uint32_t a = f[k], b = f[(k + 1) % n];
            auto it = lineEdges.find(edgeKey(origin[a], origin[b]));
            if (it == lineEdges.end() || !counted.insert(edgeKey(a, b)).second) continue;
            ++report.featureEdgeCount;
            if (it->second) marks.emplace(EdgeKey(a + 1ull, b + 1ull), std::make_pair(uint64_t(0), it->second));
        }

        std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)> result(
            buildMeshFromSpecs(mesh->uuid, nextID, vertices, specs, &marks), pg_mesh_release);
        if (mesh->layers) {
            auto layers = std::make_shared<PGMeshLayers>(*mesh->layers);
            // Untransferred UV maps stay defined, so materials keep their bindings, but unmapped.
            for (auto* list : {&layers->uv, &layers->color}) for (auto& map : list->maps) {
                if (!map.data) continue;
                const auto& in = *map.data;
                auto data = std::make_shared<PGMapSample>();
                const bool color = list == &layers->color;
                if (color) data->color.assign(cornerSamples.size(), {1, 1, 1, 1});
                else { data->uv.resize(cornerSamples.size()); data->flags.assign(cornerSamples.size(), PG_CORNER_UNMAPPED_UV); }
                for (size_t i = 0; i < cornerSamples.size(); ++i) {
                    const auto& s = cornerSamples[i];
                    if (s.corner[0] == kInvalidIdx || (!color && !options->transferUVs)) continue;
                    double sum[4] = {};
                    uint8_t flags = 0;
                    for (int j = 0; j < 3; ++j) {
                        const double w = getCoord(s.weight, j);
                        if (color) {
                            const auto& c = in.color[s.corner[j]];
                            sum[0] += w * c.x; sum[1] += w * c.y; sum[2] += w * c.z; sum[3] += w * c.w;
                        } else {
                            sum[0] += w * in.uv[s.corner[j]].x; sum[1] += w * in.uv[s.corner[j]].y;
                            flags |= in.flags[s.corner[j]] & PG_CORNER_UNMAPPED_UV;
                        }
                    }
                    if (color) data->color[i] = {float(sum[0]), float(sum[1]), float(sum[2]), float(sum[3])};
                    else { data->uv[i] = {float(sum[0]), float(sum[1])}; data->flags[i] = flags; }
                }
                map.data = std::move(data);
            }
            if (!layers->withinBudget(result->corners.size()))
                return refuse(PG_ERR_LIMIT_EXCEEDED, "The resampled mesh layers exceed the memory budget.");
            result->layers = std::move(layers);
        }

        for (size_t v = 0; v < result->vertices.size(); ++v) {
            const auto edges = result->vertexEdges[v];
            const bool open = std::any_of(edges.begin(), edges.end(),
                                          [&](uint32_t e) { return result->edgeCorners[e].size() == 1; });
            if (!open && edges.size() != 4) ++report.irregularVertexCount;
        }
        report.edgeLength = pure ? bestSpacing / 2 : bestSpacing;
        report.cutEdgeCount = cutEdges;
        report.workingTriangles = work.shell.tris.size();
        stage(0.99, 0.99)(1);
        const PGStatus status = validateAndPublish(result.release(), outMesh, outDiagnostics);
        if (status == PG_OK) {
            if (outReport) *outReport = report;
            if (progress) progress(context, 1);
        }
        return status;
    } catch (const Cancelled&) {
        return refuse(PG_ERR_CANCELLED, "Quad remeshing was cancelled.");
    } catch (const std::length_error& e) {
        return refuse(PG_ERR_LIMIT_EXCEEDED, e.what());
    } catch (const std::exception& e) { return handleStdException(e, outDiagnostics); }
    catch (...) { return handleUnknownException(outDiagnostics); }
}
