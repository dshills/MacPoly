#include "pg_mesh_internal.hpp"
#include <cmath>

using namespace pg;

// Free cutting across faces. `pg_mesh_trace_cut` turns a line seen from an eye
// into segments, and `pg_mesh_cut_segments` cuts them. Neither knows a camera.
namespace {
struct Refusal {
    PGStatus code;
    PGDomain domain;
    uint64_t id;
    std::string message;
};

constexpr size_t kMaxSegments = 200'000;
constexpr size_t kMaxFaceNodes = 2048;

[[noreturn]] void refuse(PGDomain domain, uint64_t id, const std::string& message, PGStatus code = PG_ERR_UNSUPPORTED_OPERATION) {
    throw Refusal{code, domain, id, message};
}

std::string named(const char* kind, uint64_t id) { return std::string(kind) + " " + std::to_string(id); }

double cross2(const Vec2d& a, const Vec2d& b, const Vec2d& c) { return (b - a).cross(c - a); }

double distanceToSegment(const Vec2d& p, const Vec2d& a, const Vec2d& b, double* at = nullptr) {
    const auto span = b - a;
    const double whole = span.lengthSq(), t = whole > 0 ? std::clamp((p - a).dot(span) / whole, 0.0, 1.0) : 0;
    if (at) *at = t;
    return (p - (a + span * t)).length();
}

// A face laid flat along its normal.
struct Flat {
    std::vector<uint32_t> corners;
    std::vector<PGVec3d> points;
    std::vector<Vec2d> ring;
    PGVec3d normal, origin, u, v;
    double size = 0;

    Flat(const PGMeshOpaque& mesh, uint32_t fi) {
        const auto& f = mesh.faces[fi];
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            corners.push_back(f.cornerStart + k);
            points.push_back(mesh.vertices[mesh.cornerVert[f.cornerStart + k]].position);
        }
        normal = computeNewellNormal(points);
        origin = points[0];
        const PGVec3d axis = std::abs(normal.x) < 0.6 ? v3(1, 0, 0) : std::abs(normal.y) < 0.6 ? v3(0, 1, 0) : v3(0, 0, 1);
        u = normalize(cross(axis, normal));
        v = cross(normal, u);
        for (const auto& p : points) {
            ring.push_back(flat(p));
            size = std::max(size, dist(p, origin));
        }
    }

    Vec2d flat(const PGVec3d& p) const { const auto d = sub(p, origin); return {dot(d, u), dot(d, v)}; }

    bool contains(const Vec2d& p) const {
        bool inside = false;
        for (size_t i = 0, j = ring.size() - 1; i < ring.size(); j = i++) {
            const auto &a = ring[i], &b = ring[j];
            if ((a.y > p.y) != (b.y > p.y) && p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) inside = !inside;
        }
        return inside;
    }

    double nearOutline() const { return 1e-6 * size; }

    // A bent face is not flat, so allow some height over it.
    bool holds(const PGVec3d& p) const {
        const auto at = flat(p);
        return (contains(at) || distanceToOutline(at) <= nearOutline()) && std::abs(dot(sub(p, origin), normal)) <= 0.25 * size;
    }

    double distanceToOutline(const Vec2d& p) const {
        double best = std::numeric_limits<double>::infinity();
        for (size_t i = 0; i < ring.size(); ++i) best = std::min(best, distanceToSegment(p, ring[i], ring[(i + 1) % ring.size()]));
        return best;
    }
};

// Up to three source corners. Every attribute of a new corner is their blend.
struct Sample {
    std::array<uint32_t, 3> corner{0, 0, 0};
    std::array<double, 3> weight{1, 0, 0};
};

void carryLayers(const PGMeshOpaque& src, PGMeshOpaque& dst, const std::vector<Sample>& samples) {
    if (!src.layers) return;
    if (!src.layers->withinBudget(samples.size())) throw std::length_error("Map layer budget exceeded");
    auto layers = std::make_shared<PGMeshLayers>(*src.layers);
    for (auto* list : {&layers->uv, &layers->color}) for (auto& layer : list->maps) {
        if (!layer.data) continue;
        const auto& data = *layer.data;
        auto out = std::make_shared<PGMapSample>();
        for (const auto& s : samples) {
            const bool whole = s.weight[0] == 1;
            const uint32_t first = s.corner[0];
            if (list == &layers->color) {
                double c[4] = {0, 0, 0, 0};
                for (int k = 0; k < 3; ++k) if (s.weight[k] > 0) {
                    const auto& v = data.color[s.corner[k]];
                    c[0] += s.weight[k] * v.x; c[1] += s.weight[k] * v.y; c[2] += s.weight[k] * v.z; c[3] += s.weight[k] * v.w;
                }
                out->color.push_back(whole ? data.color[first] : PGVec4f{float(c[0]), float(c[1]), float(c[2]), float(c[3])});
            } else {
                double x = 0, y = 0;
                uint8_t flags = 0;
                for (int k = 0; k < 3; ++k) if (s.weight[k] > 0) {
                    x += s.weight[k] * data.uv[s.corner[k]].x;
                    y += s.weight[k] * data.uv[s.corner[k]].y;
                    flags |= data.flags[s.corner[k]];
                }
                out->uv.push_back(whole ? data.uv[first] : PGVec2f{float(x), float(y)});
                out->flags.push_back(whole ? data.flags[first] : uint8_t(flags & PG_CORNER_UNMAPPED_UV));
            }
        }
        layer.data = std::move(out);
    }
    dst.layers = std::move(layers);
}

PGCornerRecord blend(const PGMeshOpaque& mesh, const Sample& s) {
    if (s.weight[0] == 1) return mesh.corners[s.corner[0]];
    PGCornerRecord c{};
    double x = 0, y = 0;
    PGVec3d normal{0, 0, 0};
    uint32_t any = 0, all = ~0u;
    for (int k = 0; k < 3; ++k) if (s.weight[k] > 0) {
        const auto& from = mesh.corners[s.corner[k]];
        x += s.weight[k] * from.uv.x;
        y += s.weight[k] * from.uv.y;
        normal = add(normal, mul(toVec3d(from.splitNormal), s.weight[k]));
        any |= from.flags;
        all &= from.flags;
    }
    c.uv = {float(x), float(y)};
    c.flags = any & PG_CORNER_UNMAPPED_UV;
    normal = normalize(normal);
    if ((all & PG_CORNER_HAS_SPLIT_NORMAL) && lengthSq(normal) > 0.5) {
        c.flags |= PG_CORNER_HAS_SPLIT_NORMAL;
        c.splitNormal = toVec3f(normal);
    }
    return c;
}

// The outline of one face with everything drawn on it, as a planar graph.
struct Drawing {
    struct Node {
        Vec2d at;
        uint64_t vertex = 0; // 0 until an interior node is created
        Sample sample;
    };
    struct Edge { uint32_t a, b; bool outline, path; };

    const PGMeshOpaque& mesh;
    const Flat& face;
    uint64_t faceID;
    std::vector<Node> nodes;
    std::vector<Edge> edges;
    size_t outline = 0;
    double tolerance;

    Drawing(const PGMeshOpaque& m, const Flat& f, uint64_t id) : mesh(m), face(f), faceID(id), tolerance(1e-7 * f.size) {}

    std::string name() const { return named("face", faceID); }

    void closeOutline() {
        outline = nodes.size();
        for (uint32_t i = 0; i < outline; ++i) edges.push_back({i, uint32_t((i + 1) % outline), true, false});
    }

    bool joined(uint32_t a, uint32_t b) const {
        return std::any_of(edges.begin(), edges.end(), [&](const Edge& e) { return (e.a == a && e.b == b) || (e.a == b && e.b == a); });
    }

    // Another face may already have an edge between these two corners.
    bool taken(uint32_t a, uint32_t b) const {
        const auto va = mesh.vertIndex.find(nodes[a].vertex);
        if (!nodes[a].vertex || !nodes[b].vertex || va == mesh.vertIndex.end()) return false;
        for (uint32_t ei : mesh.vertexEdges[va->second]) {
            const auto& e = mesh.edges[ei];
            if ((e.v0 == nodes[a].vertex ? e.v1 : e.v0) == nodes[b].vertex) return true;
        }
        return false;
    }

    uint32_t interior(const Vec2d& at) {
        for (uint32_t i = 0; i < nodes.size(); ++i) if ((nodes[i].at - at).length() <= tolerance) return i;
        if (nodes.size() >= kMaxFaceNodes)
            refuse(PG_DOMAIN_FACE, faceID, "Too many cuts meet in " + name() + ". Apply part of the path first.", PG_ERR_LIMIT_EXCEEDED);
        nodes.push_back({at, 0, {}});
        const uint32_t made = uint32_t(nodes.size() - 1);
        // A point part way along an earlier cut splits it, so that both meet there.
        for (size_t i = 0, count = edges.size(); i < count; ++i) {
            double t = 0;
            const auto e = edges[i];
            if (!e.outline && distanceToSegment(at, nodes[e.a].at, nodes[e.b].at, &t) <= tolerance && t > 0 && t < 1) splitEdge(i, made);
        }
        return made;
    }

    void splitEdge(size_t i, uint32_t at) {
        const auto e = edges[i];
        if (at == e.a || at == e.b) return;
        edges[i].b = at;
        edges.push_back({at, e.b, false, e.path});
    }

    void chord(uint32_t a, uint32_t b) {
        if (a == b) return;
        const Vec2d p = nodes[a].at, q = nodes[b].at, span = q - p;
        const double whole = span.length();
        std::vector<std::pair<double, uint32_t>> stops{{0, a}, {1, b}};
        for (uint32_t i = 0; i < nodes.size(); ++i) {
            double t = 0;
            if (i != a && i != b && distanceToSegment(nodes[i].at, p, q, &t) <= tolerance && t > 0 && t < 1) stops.push_back({t, i});
        }
        for (size_t i = 0, count = edges.size(); i < count; ++i) {
            const auto e = edges[i];
            const Vec2d r = nodes[e.a].at, s = nodes[e.b].at;
            const double sideR = cross2(p, q, r) / whole, sideS = cross2(p, q, s) / whole;
            const double length = (s - r).length(), sideP = cross2(r, s, p) / length, sideQ = cross2(r, s, q) / length;
            auto apart = [&](double x, double y) { return (x > tolerance && y < -tolerance) || (x < -tolerance && y > tolerance); };
            if (!apart(sideR, sideS) || !apart(sideP, sideQ)) continue;
            if (e.outline) refuse(PG_DOMAIN_FACE, faceID, "The cut leaves " + name() + " and comes back. Add a point where it crosses the outline.");
            const uint32_t at = interior(r + (s - r) * (sideR / (sideR - sideS)));
            stops.push_back({sideP / (sideP - sideQ), at});
            // Making the point has split the edge already. A point that was there before has not.
            if (edges[i].b == e.b) splitEdge(i, at);
        }
        std::sort(stops.begin(), stops.end());
        for (size_t i = 0; i + 1 < stops.size(); ++i) {
            const uint32_t from = stops[i].second, to = stops[i + 1].second;
            if (from == to) continue;
            if (joined(from, to)) {
                for (auto& e : edges) if ((e.a == from && e.b == to) || (e.a == to && e.b == from)) e.path = true;
                continue;
            }
            const auto middle = (nodes[from].at + nodes[to].at) * 0.5;
            if (!face.contains(middle) || face.distanceToOutline(middle) <= tolerance)
                refuse(PG_DOMAIN_FACE, faceID, "Part of the cut runs outside " + name() + ". Add a point where it crosses the outline.");
            if (taken(from, to))
                refuse(PG_DOMAIN_VERTEX, nodes[from].vertex, "The cut would double the edge between " + named("vertex", nodes[from].vertex) +
                       " and " + named("vertex", nodes[to].vertex) + ".");
            edges.push_back({from, to, false, true});
        }
    }

    // Closed walks with the region on their left. Outer walks have negative area.
    struct Walk { std::vector<uint32_t> nodes; double area = 0; };
    std::vector<Walk> walks() const {
        std::vector<std::vector<std::pair<double, uint32_t>>> around(nodes.size());
        for (const auto& e : edges) {
            const auto d = nodes[e.b].at - nodes[e.a].at;
            around[e.a].push_back({std::atan2(d.y, d.x), e.b});
            around[e.b].push_back({std::atan2(-d.y, -d.x), e.a});
        }
        std::map<std::pair<uint32_t, uint32_t>, bool> used;
        for (auto& list : around) std::sort(list.begin(), list.end());
        std::vector<Walk> out;
        for (uint32_t start = 0; start < nodes.size(); ++start) for (const auto& [angle, first] : around[start]) {
            if (used[{start, first}]) continue;
            Walk walk;
            uint32_t a = start, b = first;
            do {
                used[{a, b}] = true;
                walk.nodes.push_back(a);
                walk.area += nodes[a].at.cross(nodes[b].at) / 2;
                // The next edge clockwise from the way back keeps the region on the left.
                const auto& list = around[b];
                size_t i = 0;
                while (list[i].second != a) ++i;
                const uint32_t c = list[(i + list.size() - 1) % list.size()].second;
                a = b;
                b = c;
            } while (!(a == start && b == first));
            out.push_back(std::move(walk));
        }
        return out;
    }

    bool clear(uint32_t a, uint32_t b, double sine) const {
        if (a == b || joined(a, b) || taken(a, b)) return false;
        const Vec2d p = nodes[a].at, q = nodes[b].at, span = q - p;
        const double whole = span.length();
        if (whole <= tolerance) return false;
        for (uint32_t i = 0; i < nodes.size(); ++i)
            if (i != a && i != b && distanceToSegment(nodes[i].at, p, q) <= tolerance * 10) return false;
        for (const auto& e : edges) {
            for (const auto& [here, there] : {std::pair(e.a, e.b), std::pair(e.b, e.a)}) {
                if (here != a && here != b) continue;
                const auto out = nodes[there].at - nodes[here].at, mine = here == a ? span : span * -1;
                if (out.dot(mine) > 0 && std::abs(out.cross(mine)) <= sine * out.length() * whole) return false;
            }
            if (e.a == a || e.a == b || e.b == a || e.b == b) continue;
            const Vec2d r = nodes[e.a].at, s = nodes[e.b].at;
            if (cross2(p, q, r) * cross2(p, q, s) <= 0 && cross2(r, s, p) * cross2(r, s, q) <= 0) return false;
        }
        const auto middle = (p + q) * 0.5;
        return face.contains(middle) && face.distanceToOutline(middle) > tolerance;
    }

    // Join the best clear pair, avoiding thin slivers where there is a choice.
    template<class Score>
    bool join(const std::vector<uint32_t>& sources, const std::vector<uint32_t>& targets, Score score) {
        std::vector<std::tuple<double, uint32_t, uint32_t>> pairs;
        for (uint32_t s : sources) for (uint32_t t : targets) if (s != t) pairs.push_back({score(s, t), s, t});
        std::sort(pairs.begin(), pairs.end());
        for (const double sine : {0.1, 1e-4}) for (const auto& [value, s, t] : pairs) {
            if (!clear(s, t, sine)) continue;
            edges.push_back({s, t, false, false});
            return true;
        }
        return false;
    }

    double gap(uint32_t a, uint32_t b) const { return (nodes[a].at - nodes[b].at).length(); }

    [[noreturn]] void stuck() const {
        refuse(PG_DOMAIN_FACE, faceID, "The part of the cut inside " + name() + " cannot be joined to its outline. Continue the cut to an edge.");
    }

    // Faces cannot have holes or loose ends, so join what does not reach the outline.
    void connect() {
        const auto shortest = [&](uint32_t s, uint32_t t) { return gap(s, t); };
        for (size_t guard = 0; guard < 4 * kMaxFaceNodes; ++guard) {
            std::vector<uint32_t> degree(nodes.size(), 0), group(nodes.size());
            for (uint32_t i = 0; i < group.size(); ++i) group[i] = i;
            auto root = [&](uint32_t i) { while (group[i] != i) i = group[i] = group[group[i]]; return i; };
            for (const auto& e : edges) {
                ++degree[e.a]; ++degree[e.b];
                group[root(e.a)] = root(e.b);
            }
            // 1. A cut that does not touch the outline at all.
            uint32_t loose = kInvalidIdx, tip = kInvalidIdx;
            for (uint32_t i = 0; i < nodes.size(); ++i) {
                if (degree[i] == 0) continue;
                if (root(i) != root(0) && loose == kInvalidIdx) loose = i;
                if (degree[i] == 1 && tip == kInvalidIdx) tip = i;
            }
            if (loose != kInvalidIdx) {
                std::vector<uint32_t> own, ends, rest;
                for (uint32_t i = 0; i < nodes.size(); ++i) {
                    if (degree[i] == 0) continue;
                    if (root(i) != root(loose)) { rest.push_back(i); continue; }
                    own.push_back(i);
                    if (degree[i] == 1) ends.push_back(i);
                }
                if (!(!ends.empty() && join(ends, rest, shortest)) && !join(own, rest, shortest)) stuck();
                continue;
            }
            // 2. A loose end. Its own branch is no use as a target.
            if (tip != kInvalidIdx) {
                std::vector<bool> branch(nodes.size(), false);
                for (uint32_t at = tip, last = kInvalidIdx;;) {
                    branch[at] = true;
                    if (at < outline || (degree[at] > 2)) break;
                    uint32_t next = kInvalidIdx;
                    for (const auto& e : edges) {
                        if (e.a == at && e.b != last) next = e.b;
                        else if (e.b == at && e.a != last) next = e.a;
                    }
                    if (next == kInvalidIdx || branch[next]) break;
                    last = at;
                    at = next;
                }
                std::vector<uint32_t> rest;
                for (uint32_t i = 0; i < nodes.size(); ++i) if (degree[i] && !branch[i]) rest.push_back(i);
                if (!join({tip}, rest, shortest)) stuck();
                continue;
            }
            // 3. A loop that hangs on one node, which its face would visit twice.
            bool again = false;
            for (const auto& walk : walks()) {
                if (walk.area <= 0) continue;
                std::map<uint32_t, std::vector<size_t>> visits;
                for (size_t i = 0; i < walk.nodes.size(); ++i) visits[walk.nodes[i]].push_back(i);
                size_t from = 0, to = 0;
                for (const auto& [node, at] : visits) for (size_t k = 0; k + 1 < at.size(); ++k)
                    if (!to || at[k + 1] - at[k] < to - from) { from = at[k]; to = at[k + 1]; }
                if (!to) continue;
                const uint32_t hinge = walk.nodes[from];
                const auto farSide = [&](uint32_t s, uint32_t t) { return gap(s, t) - gap(s, hinge); };
                for (const bool any : {false, true}) {
                    std::vector<uint32_t> inner, outer;
                    for (size_t i = 0; i < walk.nodes.size(); ++i) {
                        const uint32_t n = walk.nodes[i];
                        if (n == hinge || (!any && visits[n].size() > 1)) continue;
                        (i > from && i < to ? inner : outer).push_back(n);
                    }
                    if ((again = join(inner, outer, farSide))) break;
                }
                if (!again) stuck();
                break;
            }
            if (!again) return;
        }
        stuck();
    }
};

struct Cutter {
    PGMeshOpaque& src;
    std::unique_ptr<PGMeshOpaque> dst = std::make_unique<PGMeshOpaque>();
    RemapBuilder remap;

    struct Split { double t; uint64_t vertex; };
    struct Place { PGDomain domain; uint32_t index; double t = 0; Vec2d at{}; };
    std::unordered_map<uint32_t, std::vector<Split>> splits; // by edge index, sorted
    std::unordered_map<uint32_t, Flat> flats;
    std::unordered_map<EdgeKey, uint64_t, EdgeKeyHash> madeEdges;

    explicit Cutter(PGMeshOpaque& mesh) : src(mesh) {}

    const Flat& flat(uint32_t face) {
        auto it = flats.find(face);
        return it != flats.end() ? it->second : flats.emplace(face, Flat(src, face)).first->second;
    }

    Place resolve(const PGCutPoint& p) {
        if (p.domain == PG_DOMAIN_VERTEX) {
            auto it = src.vertIndex.find(p.elementID);
            if (it == src.vertIndex.end()) refuse(p.domain, p.elementID, "The cut uses " + named("vertex", p.elementID) + ", which is not in the mesh.", PG_ERR_INVALID_ARGUMENT);
            return {PG_DOMAIN_VERTEX, it->second};
        }
        if (p.domain == PG_DOMAIN_EDGE) {
            auto it = src.edgeIndex.find(p.elementID);
            if (it == src.edgeIndex.end()) refuse(p.domain, p.elementID, "The cut uses " + named("edge", p.elementID) + ", which is not in the mesh.", PG_ERR_INVALID_ARGUMENT);
            if (!(p.fraction >= 0 && p.fraction <= 1)) refuse(p.domain, p.elementID, "A cut point on " + named("edge", p.elementID) + " needs a fraction from 0 to 1.", PG_ERR_INVALID_ARGUMENT);
            return onEdge(it->second, p.fraction);
        }
        if (p.domain != PG_DOMAIN_FACE) refuse(p.domain, p.elementID, "A cut point belongs on a vertex, an edge or a face.", PG_ERR_INVALID_ARGUMENT);
        auto it = src.faceIndex.find(p.elementID);
        if (it == src.faceIndex.end()) refuse(p.domain, p.elementID, "The cut uses " + named("face", p.elementID) + ", which is not in the mesh.", PG_ERR_INVALID_ARGUMENT);
        if (!isFinite(p.position)) refuse(p.domain, p.elementID, "A cut point needs finite coordinates.", PG_ERR_NONFINITE);
        const auto& face = flat(it->second);
        const auto at = face.flat(p.position);
        const double near = face.nearOutline();
        size_t side = 0;
        double t = 0, best = std::numeric_limits<double>::infinity();
        for (size_t i = 0; i < face.ring.size(); ++i) {
            double s = 0;
            const double d = distanceToSegment(at, face.ring[i], face.ring[(i + 1) % face.ring.size()], &s);
            if (d < best) { best = d; side = i; t = s; }
        }
        if (!face.holds(p.position))
            refuse(p.domain, p.elementID, "A cut point is not on " + named("face", p.elementID) + ".", PG_ERR_INVALID_ARGUMENT);
        if (best <= near) {
            const uint32_t ci = face.corners[side], ei = src.edgeIndex.at(src.corners[ci].edgeID);
            return onEdge(ei, src.edges[ei].v0 == src.corners[ci].vertexID ? t : 1 - t);
        }
        return {PG_DOMAIN_FACE, it->second, 0, at};
    }

    Place onEdge(uint32_t ei, double t) {
        const auto& e = src.edges[ei];
        if (t <= 1e-6) return {PG_DOMAIN_VERTEX, src.vertIndex.at(e.v0)};
        if (t >= 1 - 1e-6) return {PG_DOMAIN_VERTEX, src.vertIndex.at(e.v1)};
        if (src.edgeCorners[ei].empty()) refuse(PG_DOMAIN_EDGE, e.id, named("edge", e.id) + " has no face to cut.");
        auto& list = splits[ei];
        for (const auto& s : list) if (std::abs(s.t - t) <= 1e-6) return {PG_DOMAIN_EDGE, ei, s.t};
        list.push_back({t, 0});
        return {PG_DOMAIN_EDGE, ei, t};
    }

    uint64_t vertexOf(const Place& p) const {
        if (p.domain == PG_DOMAIN_VERTEX) return src.vertices[p.index].id;
        if (p.domain == PG_DOMAIN_EDGE) for (const auto& s : splits.at(p.index)) if (s.t == p.t) return s.vertex;
        return 0;
    }

    uint64_t allocate() {
        if (dst->nextID == UINT64_MAX) refuse(PG_DOMAIN_VERTEX, 0, "No mesh identifiers remaining", PG_ERR_OVERFLOW);
        return dst->allocID();
    }

    uint64_t addVertex(const PGVec3d& position, double mask) {
        const uint64_t id = allocate();
        dst->vertices.push_back({id, position, float(mask)});
        remap.createdVertices.push_back(id);
        return id;
    }

    uint64_t edgeBetween(uint64_t a, uint64_t b, bool path) {
        auto [it, fresh] = madeEdges.emplace(EdgeKey(a, b), 0);
        if (fresh) {
            it->second = allocate();
            dst->edges.push_back({it->second, a, b, PG_EDGE_NONE});
            remap.createdEdges.push_back(it->second);
            if (path) remap.selectedResult.push_back(it->second);
        }
        return it->second;
    }

    void run(const PGCutSegment* segments, size_t count) {
        std::memcpy(dst->uuid, src.uuid, sizeof(dst->uuid));
        dst->nextID = src.nextID;
        dst->tolerance = src.tolerance;
        dst->vertices = src.vertices;
        dst->edges = src.edges;

        struct Chord { Place a, b; };
        std::map<uint32_t, std::vector<Chord>> chords;
        std::vector<Chord> along;
        for (size_t i = 0; i < count; ++i) {
            const auto a = resolve(segments[i].from), b = resolve(segments[i].to);
            const uint64_t id = segments[i].faceID;
            if (!id) { along.push_back({a, b}); continue; }
            auto it = src.faceIndex.find(id);
            if (it == src.faceIndex.end()) refuse(PG_DOMAIN_FACE, id, "The cut uses " + named("face", id) + ", which is not in the mesh.", PG_ERR_INVALID_ARGUMENT);
            chords[it->second].push_back({a, b});
        }

        // Split the edges once for all faces around them, so no side keeps a T-junction.
        std::vector<uint32_t> cutEdges;
        for (const auto& [ei, list] : splits) cutEdges.push_back(ei);
        std::sort(cutEdges.begin(), cutEdges.end());
        std::unordered_map<uint32_t, std::vector<uint64_t>> pieces;
        std::set<uint32_t> touched;
        for (uint32_t ei : cutEdges) {
            auto& list = splits.at(ei);
            std::sort(list.begin(), list.end(), [](const Split& a, const Split& b) { return a.t < b.t; });
            const auto edge = src.edges[ei];
            const auto &v0 = src.vertices[src.vertIndex.at(edge.v0)], &v1 = src.vertices[src.vertIndex.at(edge.v1)];
            auto& ids = pieces[ei];
            ids.push_back(edge.id);
            uint64_t last = edge.v0;
            for (auto& s : list) {
                s.vertex = addVertex(lerp(v0.position, v1.position, s.t), v0.mask + s.t * (v1.mask - v0.mask));
                if (ids.size() == 1) dst->edges[ei] = {edge.id, last, s.vertex, edge.flags};
                else dst->edges.push_back({ids.back(), last, s.vertex, edge.flags});
                last = s.vertex;
                ids.push_back(allocate());
                remap.createdEdges.push_back(ids.back());
            }
            dst->edges.push_back({ids.back(), last, edge.v1, edge.flags});
            for (uint32_t ci : src.edgeCorners[ei]) touched.insert(src.cornerFace[ci]);
        }
        for (const auto& [a, b] : along) selectAlong(a, b, pieces);
        for (const auto& [face, list] : chords) touched.insert(face);

        std::vector<Sample> samples;
        dst->corners.reserve(src.corners.size() + 8 * touched.size());
        dst->faces.reserve(src.faces.size() + touched.size());
        for (uint32_t fi = 0; fi < src.faces.size(); ++fi) {
            const auto& face = src.faces[fi];
            if (!touched.count(fi)) {
                auto copy = face;
                copy.cornerStart = uint32_t(dst->corners.size());
                for (uint32_t k = 0; k < face.cornerCount; ++k) {
                    dst->corners.push_back(src.corners[face.cornerStart + k]);
                    if (src.layers) samples.push_back({{face.cornerStart + k, 0, 0}, {1, 0, 0}});
                }
                dst->faces.push_back(copy);
                continue;
            }
            cutFace(fi, chords, pieces, samples);
        }
        if (!src.layers) samples.clear();
        carryLayers(src, *dst, samples);
        dst->rebuildTopology();
    }

    template<class Chords>
    void cutFace(uint32_t fi, const Chords& chords, const std::unordered_map<uint32_t, std::vector<uint64_t>>& pieces,
                 std::vector<Sample>& samples) {
        const auto& face = src.faces[fi];
        const auto& laid = flat(fi);
        Drawing drawing(src, laid, face.id);
        std::vector<uint64_t> sides; // edge that leaves each outline node
        for (uint32_t k = 0; k < face.cornerCount; ++k) {
            const uint32_t ci = face.cornerStart + k, next = src.cornerNext[ci];
            const auto& corner = src.corners[ci];
            const uint32_t ei = src.edgeIndex.at(corner.edgeID);
            drawing.nodes.push_back({laid.ring[k], corner.vertexID, {{ci, 0, 0}, {1, 0, 0}}});
            auto cut = splits.find(ei);
            if (cut == splits.end()) { sides.push_back(corner.edgeID); continue; }
            const bool forward = src.edges[ei].v0 == corner.vertexID;
            const auto& ids = pieces.at(ei);
            const size_t n = cut->second.size();
            sides.push_back(forward ? ids.front() : ids.back());
            for (size_t s = 0; s < n; ++s) {
                const auto& split = cut->second[forward ? s : n - 1 - s];
                const double t = forward ? split.t : 1 - split.t;
                drawing.nodes.push_back({laid.ring[k] + (laid.ring[(k + 1) % laid.ring.size()] - laid.ring[k]) * t,
                                         split.vertex, {{ci, next, 0}, {1 - t, t, 0}}});
                sides.push_back(forward ? ids[s + 1] : ids[n - 1 - s]);
            }
        }
        drawing.closeOutline();
        auto found = chords.find(fi);
        if (found != chords.end()) {
            auto node = [&](const Place& p) -> uint32_t {
                if (p.domain == PG_DOMAIN_FACE) {
                    if (p.index == fi) return drawing.interior(p.at);
                } else {
                    const uint64_t vertex = vertexOf(p);
                    for (uint32_t i = 0; i < drawing.outline; ++i) if (drawing.nodes[i].vertex == vertex) return i;
                }
                refuse(PG_DOMAIN_FACE, face.id, "A cut across " + drawing.name() + " starts or ends on another face.", PG_ERR_INVALID_ARGUMENT);
            };
            for (const auto& c : found->second) {
                const uint32_t a = node(c.a), b = node(c.b);
                drawing.chord(a, b);
            }
            drawing.connect();
        }

        std::vector<std::vector<uint32_t>> loops;
        if (drawing.edges.size() == drawing.outline) {
            loops.emplace_back();
            for (uint32_t i = 0; i < drawing.outline; ++i) loops[0].push_back(i);
        } else {
            for (auto& walk : drawing.walks()) if (walk.area > 0) loops.push_back(std::move(walk.nodes));
            // The part with the first side of the old face keeps its identity.
            std::stable_partition(loops.begin(), loops.end(), [](const std::vector<uint32_t>& loop) {
                for (size_t i = 0; i < loop.size(); ++i) if (loop[i] == 0 && loop[(i + 1) % loop.size()] == 1) return true;
                return false;
            });
        }

        // Place interior nodes on the surface the face is displayed with.
        std::vector<std::array<uint32_t, 3>> triangles;
        for (size_t i = drawing.outline; i < drawing.nodes.size(); ++i) {
            auto& node = drawing.nodes[i];
            if (std::none_of(drawing.edges.begin(), drawing.edges.end(), [&](const Drawing::Edge& e) { return e.a == i || e.b == i; })) continue;
            if (triangles.empty()) triangulateFaceLocal(laid.points, laid.normal, triangles);
            double best = -std::numeric_limits<double>::infinity();
            for (const auto& t : triangles) {
                const auto &a = laid.ring[t[0]], &b = laid.ring[t[1]], &c = laid.ring[t[2]];
                const double area = cross2(a, b, c);
                if (std::abs(area) <= 1e-14 * laid.size * laid.size) continue;
                std::array<double, 3> w = {cross2(node.at, b, c) / area, cross2(a, node.at, c) / area, 0};
                w[2] = 1 - w[0] - w[1];
                const double inside = std::min({w[0], w[1], w[2]});
                if (inside <= best) continue;
                best = inside;
                double sum = 0;
                for (auto& x : w) sum += x = std::max(0.0, x);
                for (auto& x : w) x /= sum;
                node.sample = {{laid.corners[t[0]], laid.corners[t[1]], laid.corners[t[2]]}, w};
            }
            PGVec3d position{0, 0, 0};
            double mask = 0;
            for (int k = 0; k < 3; ++k) {
                const auto& v = src.vertices[src.cornerVert[node.sample.corner[k]]];
                position = add(position, mul(v.position, node.sample.weight[k]));
                mask += node.sample.weight[k] * v.mask;
            }
            if (!std::isfinite(best)) refuse(PG_DOMAIN_FACE, face.id, drawing.name() + " has no area to cut.", PG_ERR_DEGENERATE_GEOMETRY);
            node.vertex = addVertex(position, mask);
        }

        std::set<std::pair<uint32_t, uint32_t>> path;
        for (const auto& e : drawing.edges) if (e.path) { path.insert({e.a, e.b}); path.insert({e.b, e.a}); }
        std::vector<bool> kept(drawing.nodes.size(), false);
        for (size_t l = 0; l < loops.size(); ++l) {
            const auto& loop = loops[l];
            auto piece = face;
            if (l > 0) {
                piece.id = allocate();
                remap.createdFaces.push_back(piece.id);
            }
            piece.cornerStart = uint32_t(dst->corners.size());
            piece.cornerCount = uint32_t(loop.size());
            for (size_t i = 0; i < loop.size(); ++i) {
                const uint32_t a = loop[i], b = loop[(i + 1) % loop.size()];
                const auto& node = drawing.nodes[a];
                auto corner = blend(src, node.sample);
                // A corner shared by several parts keeps its ID in the first.
                if (node.sample.weight[0] != 1 || kept[a]) corner.id = allocate();
                kept[a] = true;
                corner.vertexID = node.vertex;
                corner.edgeID = a < drawing.outline && b == (a + 1) % drawing.outline
                    ? sides[a] : edgeBetween(node.vertex, drawing.nodes[b].vertex, path.count({a, b}) > 0);
                dst->corners.push_back(corner);
                samples.push_back(node.sample);
            }
            dst->faces.push_back(piece);
        }
    }

    void selectAlong(const Place& a, const Place& b, const std::unordered_map<uint32_t, std::vector<uint64_t>>& pieces) {
        for (const auto* p : {&a, &b}) if (p->domain == PG_DOMAIN_FACE)
            refuse(PG_DOMAIN_FACE, src.faces[p->index].id, "A cut inside " + named("face", src.faces[p->index].id) + " needs the face it crosses.", PG_ERR_INVALID_ARGUMENT);
        if (a.domain == b.domain && a.index == b.index && a.t == b.t) return;
        auto on = [&](const Place& p, uint32_t ei) -> double {
            if (p.domain == PG_DOMAIN_EDGE) return p.index == ei ? p.t : -1;
            return src.edges[ei].v0 == src.vertices[p.index].id ? 0 : src.edges[ei].v1 == src.vertices[p.index].id ? 1 : -1;
        };
        std::vector<uint32_t> options;
        if (a.domain == PG_DOMAIN_EDGE) options = {a.index};
        else for (uint32_t ei : src.vertexEdges[a.index]) options.push_back(ei);
        for (uint32_t ei : options) {
            double from = on(a, ei), to = on(b, ei);
            if (from < 0 || to < 0) continue;
            if (from > to) std::swap(from, to);
            auto cut = pieces.find(ei);
            if (cut == pieces.end()) { selectOnce(src.edges[ei].id); return; }
            double start = 0;
            const auto& list = splits.at(ei);
            for (size_t i = 0; i < cut->second.size(); ++i) {
                const double end = i < list.size() ? list[i].t : 1;
                if (start >= from && end <= to) selectOnce(cut->second[i]);
                start = end;
            }
            return;
        }
        refuse(PG_DOMAIN_VERTEX, vertexOf(a), "Two cut points share neither a face nor an edge.", PG_ERR_INVALID_ARGUMENT);
    }

    void selectOnce(uint64_t id) {
        if (std::find(remap.selectedResult.begin(), remap.selectedResult.end(), id) == remap.selectedResult.end()) remap.selectedResult.push_back(id);
    }
};

template<class Work>
PGStatus guarded(PGMeshRef mesh, PGDiagnosticList* diagnostics, Work work) {
    try {
        if (!mesh) refuse(PG_DOMAIN_VERTEX, 0, "Null mesh", PG_ERR_INVALID_ARGUMENT);
        if (mesh->readOnlyPreview) refuse(PG_DOMAIN_FACE, 0, "Read-only preview mesh cannot be edited");
        if (!mesh->validated.load()) {
            const auto status = pg_mesh_validate(mesh, diagnostics);
            if (status != PG_OK) return status;
        }
        return work();
    } catch (const Refusal& error) {
        DiagBuilder db;
        db.add(error.code, error.domain, error.id, error.message);
        db.flush(diagnostics);
        return error.code;
    } catch (const std::exception& error) {
        return handleStdException(error, diagnostics);
    } catch (...) {
        return handleUnknownException(diagnostics);
    }
}

PGVec3d positionOf(const PGMeshOpaque& mesh, PGCutPoint& p) {
    if (p.domain == PG_DOMAIN_VERTEX) {
        auto it = mesh.vertIndex.find(p.elementID);
        if (it == mesh.vertIndex.end()) refuse(p.domain, p.elementID, "The cut uses " + named("vertex", p.elementID) + ", which is not in the mesh.", PG_ERR_INVALID_ARGUMENT);
        p.position = mesh.vertices[it->second].position;
    } else if (p.domain == PG_DOMAIN_EDGE) {
        auto it = mesh.edgeIndex.find(p.elementID);
        if (it == mesh.edgeIndex.end()) refuse(p.domain, p.elementID, "The cut uses " + named("edge", p.elementID) + ", which is not in the mesh.", PG_ERR_INVALID_ARGUMENT);
        if (!(p.fraction >= 0 && p.fraction <= 1)) refuse(p.domain, p.elementID, "A cut point on " + named("edge", p.elementID) + " needs a fraction from 0 to 1.", PG_ERR_INVALID_ARGUMENT);
        const auto& e = mesh.edges[it->second];
        if (p.fraction <= 1e-6 || p.fraction >= 1 - 1e-6) {
            p.elementID = p.fraction < 0.5 ? e.v0 : e.v1;
            p.domain = PG_DOMAIN_VERTEX;
            return positionOf(mesh, p);
        }
        p.position = lerp(mesh.vertices[mesh.vertIndex.at(e.v0)].position, mesh.vertices[mesh.vertIndex.at(e.v1)].position, p.fraction);
    } else if (p.domain != PG_DOMAIN_FACE || !mesh.faceIndex.count(p.elementID)) {
        refuse(p.domain, p.elementID, "The cut uses " + named("face", p.elementID) + ", which is not in the mesh.", PG_ERR_INVALID_ARGUMENT);
    }
    if (!isFinite(p.position)) refuse(p.domain, p.elementID, "A cut point needs finite coordinates.", PG_ERR_NONFINITE);
    if (p.domain == PG_DOMAIN_FACE && !Flat(mesh, mesh.faceIndex.at(p.elementID)).holds(p.position))
        refuse(p.domain, p.elementID, "A cut point is not on " + named("face", p.elementID) + ".", PG_ERR_INVALID_ARGUMENT);
    return p.position;
}

struct Tracer {
    PGMeshOpaque& mesh;
    PGCutPoint from, to;
    PGVec3d eye;
    bool perspective, through;
    PGVec3d a, b, normal, axisA, axisB; // the wedge between both lines of sight
    double diagonal;
    double gAA, gAB, gBB;
    std::vector<double> side;
    struct Found { PGCutSegment segment; double start; };
    std::vector<Found> found;

    // How much of `from` and of `to` there is at a point in the plane. Both are
    // positive between the two lines of sight, and they change evenly along a line.
    std::pair<double, double> wedge(const PGVec3d& p) const {
        const auto d = sub(p, perspective ? eye : a);
        const double x = dot(d, axisA), y = dot(d, axisB), det = gAA * gBB - gAB * gAB;
        const double s = (x * gBB - y * gAB) / det, t = (y * gAA - x * gAB) / det;
        return perspective ? std::pair(s, t) : std::pair(1 - t, t);
    }

    static bool same(const PGCutPoint& p, const PGCutPoint& q) {
        if (p.domain != q.domain || p.elementID != q.elementID) return false;
        if (p.domain == PG_DOMAIN_FACE) return p.position.x == q.position.x && p.position.y == q.position.y && p.position.z == q.position.z;
        return p.domain != PG_DOMAIN_EDGE || p.fraction == q.fraction;
    }

    bool visible(const PGVec3d& p, uint64_t face) const {
        const auto origin = perspective ? eye : sub(p, mul(eye, 2 * diagonal));
        const auto line = sub(p, origin);
        const auto hit = pg_mesh_raycast(&mesh, origin, normalize(line));
        return !hit.hit || hit.faceID == face || hit.distance >= length(line) - 1e-6 * diagonal;
    }

    void add(PGCutPoint p, PGCutPoint q, uint64_t face) {
        auto wp = same(p, from) ? std::pair(1.0, 0.0) : same(p, to) ? std::pair(0.0, 1.0) : wedge(p.position);
        auto wq = same(q, from) ? std::pair(1.0, 0.0) : same(q, to) ? std::pair(0.0, 1.0) : wedge(q.position);
        double low = 0, high = 1;
        bool lowAtFrom = false, highAtFrom = false;
        for (const bool atFrom : {false, true}) { // `from` has no share of `to`
            const double x = atFrom ? wp.second : wp.first, y = atFrom ? wq.second : wq.first;
            const double slack = 1e-9 * (std::abs(x) + std::abs(y));
            if (x < -slack && y < -slack) return;
            if (x < -slack) { const double t = x / (x - y); if (t > low) { low = t; lowAtFrom = atFrom; } }
            if (y < -slack) { const double t = x / (x - y); if (t < high) { high = t; highAtFrom = atFrom; } }
        }
        if (high - low <= 1e-7) return;
        const PGVec3d p0 = p.position, q0 = q.position;
        if (!through) {
            int seen = 0;
            for (const double t : {0.04, 0.5, 0.96}) seen += visible(lerp(p0, q0, low + (high - low) * t), face);
            if (seen < 2) return;
        }
        // A cut that stops inside this face or edge ends at a chosen point, or on
        // the hidden side below it.
        auto stop = [&](PGCutPoint& point, double t, bool atFrom) {
            const auto& chosen = atFrom ? from : to;
            const auto position = lerp(p0, q0, t);
            if (dist(position, chosen.position) <= 1e-6 * diagonal) { point = chosen; return true; }
            if (!through) return false;
            if (face) {
                point = {PG_DOMAIN_FACE, face, 0, position};
            } else {
                const auto& e = mesh.edges[mesh.edgeIndex.at(point.domain == PG_DOMAIN_EDGE ? point.elementID : current)];
                const auto v0 = mesh.vertices[mesh.vertIndex.at(e.v0)].position, v1 = mesh.vertices[mesh.vertIndex.at(e.v1)].position;
                point = {PG_DOMAIN_EDGE, e.id, std::clamp(dist(position, v0) / dist(v0, v1), 0.0, 1.0), position};
            }
            return true;
        };
        if (low > 0 && !stop(p, low, lowAtFrom)) return;
        if (high < 1 && !stop(q, high, highAtFrom)) return;
        auto share = [&](const PGVec3d& at) { const auto w = wedge(at); return w.second / (w.first + w.second); };
        double start = share(p.position), end = share(q.position);
        if (start > end) { std::swap(start, end); std::swap(p, q); }
        found.push_back({{p, q, face}, start});
    }
    uint64_t current = 0; // the edge being followed

    PGCutPoint vertexPoint(uint32_t vi) const { return {PG_DOMAIN_VERTEX, mesh.vertices[vi].id, 0, mesh.vertices[vi].position}; }

    void run() {
        const auto bounds = pg_mesh_bounds(&mesh);
        diagonal = dist(bounds.min, bounds.max);
        a = positionOf(mesh, from);
        b = positionOf(mesh, to);
        if (!isFinite(eye)) refuse(PG_DOMAIN_VERTEX, 0, "The view is not finite.", PG_ERR_NONFINITE);
        if (!perspective) eye = normalize(eye);
        axisA = perspective ? sub(a, eye) : eye;
        axisB = perspective ? sub(b, eye) : sub(b, a);
        const auto turn = cross(axisA, axisB);
        if (same(from, to) || !(length(turn) > 1e-7 * length(axisA) * length(axisB)) || dist(a, b) <= 1e-9 * diagonal)
            refuse(from.domain, from.elementID, "These two points line up in this view. Turn the view or choose another point.");
        normal = normalize(turn);
        gAA = dot(axisA, axisA); gAB = dot(axisA, axisB); gBB = dot(axisB, axisB);

        // Vertices this close to the plane are cut through, which avoids slivers.
        const double snap = 1e-7 * diagonal;
        side.resize(mesh.vertices.size());
        std::vector<double> raw(mesh.vertices.size());
        for (uint32_t i = 0; i < side.size(); ++i) {
            raw[i] = dot(normal, sub(mesh.vertices[i].position, a));
            side[i] = std::abs(raw[i]) <= snap ? 0 : raw[i];
        }
        std::unordered_map<uint32_t, double> fixed; // chosen fractions, used as given
        for (const auto* p : {&from, &to}) {
            if (p->domain == PG_DOMAIN_VERTEX) side[mesh.vertIndex.at(p->elementID)] = 0;
            if (p->domain != PG_DOMAIN_EDGE) continue;
            const uint32_t ei = mesh.edgeIndex.at(p->elementID);
            const uint32_t v0 = mesh.vertIndex.at(mesh.edges[ei].v0), v1 = mesh.vertIndex.at(mesh.edges[ei].v1);
            if (side[v0] == 0 && side[v1] == 0) continue; // the cut follows this edge
            const double sign = side[v0] != 0 ? side[v0] : -side[v1];
            if (side[v0] == 0) side[v0] = std::copysign(snap, sign);
            if (side[v1] == 0) side[v1] = std::copysign(snap, -sign);
            fixed[ei] = p->fraction;
        }

        for (uint32_t ei = 0; ei < mesh.edges.size(); ++ei) {
            const auto& e = mesh.edges[ei];
            const uint32_t v0 = mesh.vertIndex.at(e.v0), v1 = mesh.vertIndex.at(e.v1);
            if (side[v0] != 0 || side[v1] != 0 || mesh.edgeCorners[ei].empty()) continue;
            current = e.id;
            std::vector<std::pair<double, PGCutPoint>> stops{{0, vertexPoint(v0)}, {1, vertexPoint(v1)}};
            for (const auto* p : {&from, &to})
                if (p->domain == PG_DOMAIN_EDGE && p->elementID == e.id) stops.push_back({p->fraction, *p});
            std::sort(stops.begin(), stops.end(), [](const auto& x, const auto& y) { return x.first < y.first; });
            for (size_t i = 0; i + 1 < stops.size(); ++i) add(stops[i].second, stops[i + 1].second, 0);
        }
        for (uint32_t fi = 0; fi < mesh.faces.size(); ++fi) {
            const auto& f = mesh.faces[fi];
            bool above = false, below = false, holds = false;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                const double s = side[mesh.cornerVert[f.cornerStart + k]];
                above |= s >= 0;
                below |= s <= 0;
            }
            for (const auto* p : {&from, &to}) holds |= p->domain == PG_DOMAIN_FACE && p->elementID == f.id;
            if (!holds && !(above && below)) continue;
            crossFace(fi, fixed);
        }
        if (found.size() > kMaxSegments) refuse(PG_DOMAIN_FACE, 0, "This cut crosses too many faces.", PG_ERR_LIMIT_EXCEEDED);
        if (found.empty()) refuse(from.domain, from.elementID, "This line crosses no visible face. Choose points on the same side of the shape, or cut through.");
        std::stable_sort(found.begin(), found.end(), [](const Found& x, const Found& y) { return x.start < y.start; });
    }

    void crossFace(uint32_t fi, const std::unordered_map<uint32_t, double>& fixed) {
        const auto& f = mesh.faces[fi];
        const Flat laid(mesh, fi);
        const auto along = cross(laid.normal, normal);
        if (length(along) < 1e-7) return; // seen exactly from its side
        struct Stop { double at; PGCutPoint point; uint32_t corner; };
        std::vector<Stop> stops;
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            const uint32_t ci = f.cornerStart + k, v = mesh.cornerVert[ci], n = mesh.cornerVert[mesh.cornerNext[ci]];
            if (side[v] == 0) {
                stops.push_back({dot(along, mesh.vertices[v].position), vertexPoint(v), k});
            } else if (side[n] != 0 && (side[v] > 0) != (side[n] > 0)) {
                const uint32_t ei = mesh.edgeIndex.at(mesh.corners[ci].edgeID);
                const uint32_t v0 = mesh.vertIndex.at(mesh.edges[ei].v0), v1 = mesh.vertIndex.at(mesh.edges[ei].v1);
                auto it = fixed.find(ei);
                double t = it != fixed.end() ? it->second : side[v0] / (side[v0] - side[v1]);
                t = std::clamp(t, 2e-6, 1 - 2e-6);
                const auto p = lerp(mesh.vertices[v0].position, mesh.vertices[v1].position, t);
                stops.push_back({dot(along, p), {PG_DOMAIN_EDGE, mesh.edges[ei].id, it != fixed.end() ? it->second : t, p}, kInvalidIdx});
            }
        }
        for (const auto* p : {&from, &to})
            if (p->domain == PG_DOMAIN_FACE && p->elementID == f.id) stops.push_back({dot(along, p->position), *p, kInvalidIdx});
        std::sort(stops.begin(), stops.end(), [](const Stop& x, const Stop& y) { return x.at < y.at; });
        for (size_t i = 0; i + 1 < stops.size(); ++i) {
            const auto &p = stops[i], &q = stops[i + 1];
            if (p.corner != kInvalidIdx && q.corner != kInvalidIdx) {
                const uint32_t gap = p.corner > q.corner ? p.corner - q.corner : q.corner - p.corner;
                if (gap == 1 || gap + 1 == f.cornerCount) continue; // an existing edge
            }
            const auto middle = laid.flat(lerp(p.point.position, q.point.position, 0.5));
            if (laid.contains(middle) && laid.distanceToOutline(middle) > 1e-9 * laid.size) add(p.point, q.point, f.id);
        }
    }
};
} // namespace

void pg_cut_segment_list_free(PGCutSegmentList* list) {
    if (!list) return;
    std::free(list->items);
    *list = {nullptr, 0};
}

PGStatus pg_mesh_trace_cut(PGMeshRef mesh, PGCutPoint from, PGCutPoint to, PGVec3d eye, bool perspective,
                           bool through, PGCutSegmentList* outSegments, PGDiagnosticList* outDiagnostics) {
    if (outSegments) *outSegments = {nullptr, 0};
    return guarded(mesh, outDiagnostics, [&] {
        if (!outSegments) refuse(PG_DOMAIN_VERTEX, 0, "No output", PG_ERR_INVALID_ARGUMENT);
        Tracer tracer{*mesh, from, to, eye, perspective, through, {}, {}, {}, {}, {}, 0, 0, 0, 0, {}, {}};
        tracer.run();
        outSegments->items = cAlloc<PGCutSegment>(tracer.found.size());
        if (!outSegments->items) throw std::bad_alloc();
        outSegments->count = tracer.found.size();
        for (size_t i = 0; i < tracer.found.size(); ++i) outSegments->items[i] = tracer.found[i].segment;
        return PG_OK;
    });
}

PGStatus pg_mesh_cut_segments(PGMeshRef mesh, const PGCutSegment* segments, size_t count,
                              PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics) {
    if (outMesh) *outMesh = nullptr;
    if (outRemap) *outRemap = {};
    return guarded(mesh, outDiagnostics, [&] {
        if (!outMesh || !segments || !count) refuse(PG_DOMAIN_VERTEX, 0, "Choose at least two points to cut between.", PG_ERR_INVALID_ARGUMENT);
        if (count > kMaxSegments) refuse(PG_DOMAIN_FACE, 0, "This cut crosses too many faces.", PG_ERR_LIMIT_EXCEEDED);
        Cutter cutter(*mesh);
        cutter.run(segments, count);
        if (cutter.remap.createdEdges.empty() && cutter.remap.createdVertices.empty())
            refuse(PG_DOMAIN_VERTEX, 0, "The cut only follows edges that are already there.");
        PGDiagnosticList found{};
        const auto status = validateAndPublish(cutter.dst.release(), outMesh, &found);
        if (status == PG_OK) {
            cutter.remap.flush(outRemap);
            pg_diagnostic_list_free(&found);
            return status;
        }
        // Name an element of the mesh that was given, not one of the refused result.
        const uint64_t bad = found.count ? found.items[0].elementID : 0;
        const std::string reason = found.count ? found.items[0].message : "";
        pg_diagnostic_list_free(&found);
        const uint64_t face = mesh->faceIndex.count(bad) ? bad : segments[0].faceID;
        refuse(face ? PG_DOMAIN_FACE : segments[0].from.domain, face ? face : segments[0].from.elementID,
               "The cut would leave a part too thin to keep near " + (face ? named("face", face) : "its start") +
               " (" + reason + "). Move the points further apart.", status);
        return status;
    });
}
