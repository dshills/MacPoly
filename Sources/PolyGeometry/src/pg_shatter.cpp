#include "pg_mesh_internal.hpp"

using namespace pg;

// Cut a closed mesh into the Voronoi cells of a set of points.
//
// Every cell starts from the whole mesh and loses what lies beyond one plane after another. A point has one side per
// plane, shared by all faces around it, and an edge that changes sides gets one new point. So the open borders that a
// plane leaves are always closed loops, and filling them always closes the piece again. Exact coincidences and loops
// that cannot be filled repeat the cell with its planes moved by about a ten-millionth of the size.
namespace {

struct Refusal { PGStatus code; std::string message; };
struct Retry {};
struct Cancelled {};

using P2 = Vec2d;
double turn(const P2& a, const P2& b, const P2& c) { return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x); }

constexpr uint32_t kCap = 0x80000000u;      // In a face's tag: made by the plane that the other bits number.
constexpr uint32_t kDiagonal = 0x40000000u; // In an edge's flags: inside one face of the source.

// MARK: - Filling

double areaOf(const std::vector<P2>& ring) {
    double sum = 0;
    for (size_t i = 0, j = ring.size() - 1; i < ring.size(); j = i++) sum += ring[j].x * ring[i].y - ring[i].x * ring[j].y;
    return 0.5 * sum;
}

bool contains(const std::vector<P2>& ring, const P2& p) {
    bool in = false;
    for (size_t i = 0, j = ring.size() - 1; i < ring.size(); j = i++)
        if ((ring[i].y > p.y) != (ring[j].y > p.y) && p.x < (ring[j].x - ring[i].x) * (p.y - ring[i].y) / (ring[j].y - ring[i].y) + ring[i].x) in = !in;
    return in;
}

bool crosses(const P2& a, const P2& b, const P2& c, const P2& d) {
    return (turn(a, b, c) > 0) != (turn(a, b, d) > 0) && (turn(c, d, a) > 0) != (turn(c, d, b) > 0);
}

struct Ring { std::vector<uint32_t> nodes; std::vector<P2> at; };

// Joins clockwise holes to a counterclockwise ring by bridges that nothing crosses.
void joinHoles(Ring& ring, std::vector<Ring>& holes) {
    auto rightmost = [](const Ring& h) {
        return size_t(std::max_element(h.at.begin(), h.at.end(), [](const P2& a, const P2& b) { return a.x < b.x; }) - h.at.begin());
    };
    std::sort(holes.begin(), holes.end(), [&](const Ring& a, const Ring& b) { return a.at[rightmost(a)].x > b.at[rightmost(b)].x; });
    std::vector<uint32_t> order;
    for (size_t h = 0; h < holes.size(); ++h) {
        const Ring& hole = holes[h];
        const size_t start = rightmost(hole), n = ring.nodes.size();
        const P2 from = hole.at[start];
        order.resize(n);
        for (uint32_t i = 0; i < n; ++i) order[i] = i;
        std::sort(order.begin(), order.end(), [&](uint32_t a, uint32_t b) { return (ring.at[a] - from).lengthSq() < (ring.at[b] - from).lengthSq(); });
        auto clear = [&](uint32_t target) {
            const P2 to = ring.at[target], before = ring.at[(target + n - 1) % n], after = ring.at[(target + 1) % n];
            const bool left = turn(before, to, from) > 0, right = turn(to, after, from) > 0;
            if (turn(before, to, after) > 0 ? !(left && right) : !(left || right)) return false;
            auto free = [&](const Ring& loop) {
                for (size_t i = 0, j = loop.nodes.size() - 1; i < loop.nodes.size(); j = i++) {
                    const uint32_t a = loop.nodes[j], b = loop.nodes[i];
                    const bool isEnd = a == ring.nodes[target] || b == ring.nodes[target] || a == hole.nodes[start] || b == hole.nodes[start];
                    if (!isEnd && crosses(from, to, loop.at[j], loop.at[i])) return false;
                    // Sides that lie in line with the bridge must not touch it either.
                    const P2 along = to - from, d = loop.at[i] - from;
                    const double length = along.lengthSq(), t = d.dot(along);
                    if (t > 0 && t < length && std::abs(along.cross(d)) <= 1e-9 * length) return false;
                }
                return true;
            };
            if (!free(ring)) return false;
            for (size_t k = h; k < holes.size(); ++k) if (!free(holes[k])) return false;
            return true;
        };
        const auto found = std::find_if(order.begin(), order.end(), clear);
        if (found == order.end()) throw Retry{};
        Ring joined;
        auto put = [&](const Ring& r, size_t i) { joined.nodes.push_back(r.nodes[i]); joined.at.push_back(r.at[i]); };
        for (size_t i = 0; i <= *found; ++i) put(ring, i);
        for (size_t i = 0; i <= hole.nodes.size(); ++i) put(hole, (start + i) % hole.nodes.size());
        for (size_t i = *found; i < n; ++i) put(ring, i);
        ring = std::move(joined);
    }
}

// Cuts ears off a counterclockwise ring, the well shaped ones first. Every point is used.
void clipEars(const Ring& ring, std::vector<std::array<uint32_t, 3>>& out) {
    const uint32_t n = uint32_t(ring.nodes.size());
    const auto& at = ring.at;
    P2 low = at[0], high = at[0];
    for (const auto& p : at) { low = {std::min(low.x, p.x), std::min(low.y, p.y)}; high = {std::max(high.x, p.x), std::max(high.y, p.y)}; }
    const P2 extent = high - low;
    const double span = extent.lengthSq(), tiny = 1e-13 * span;
    std::vector<uint32_t> prev(n), next(n);
    for (uint32_t i = 0; i < n; ++i) { prev[i] = (i + n - 1) % n; next[i] = (i + 1) % n; }

    // Only points where the outline bends inward can lie in an ear. A grid finds them.
    std::vector<uint8_t> gone(n, 0);
    const int cells = n < 24 ? 1 : std::min(128, int(std::sqrt(double(n))));
    auto column = [&](double x) { return std::clamp(int((x - low.x) / std::max(extent.x, 1e-300) * cells), 0, cells - 1); };
    auto row = [&](double y) { return std::clamp(int((y - low.y) / std::max(extent.y, 1e-300) * cells), 0, cells - 1); };
    std::vector<std::vector<uint32_t>> grid(size_t(cells) * cells);
    for (uint32_t i = 0; i < n; ++i)
        if (turn(at[prev[i]], at[i], at[next[i]]) <= tiny) grid[size_t(row(at[i].y)) * cells + column(at[i].x)].push_back(i);

    // A cut close to the pole of a ball leaves points a millionth of its size apart. Where nothing else is left, only
    // what rounding can do to a side of that length counts as flat.
    bool isFine = false;
    auto flat = [&](const P2& a, const P2& b) { return isFine ? 1e-15 * std::sqrt(span * (b - a).lengthSq()) : tiny; };
    auto quality = [&](const P2& a, const P2& b, const P2& c) {
        const double area = turn(a, b, c);
        return area <= std::max({flat(a, b), flat(b, c), flat(c, a)}) ? 0.0 : area / ((b - a).lengthSq() + (c - b).lengthSq() + (a - c).lengthSq());
    };
    auto isEar = [&](uint32_t ia, uint32_t ib, uint32_t ic) {
        const P2 a = at[ia], b = at[ib], c = at[ic];
        const int x0 = column(std::min({a.x, b.x, c.x})), x1 = column(std::max({a.x, b.x, c.x}));
        const int y0 = row(std::min({a.y, b.y, c.y})), y1 = row(std::max({a.y, b.y, c.y}));
        const uint32_t na = ring.nodes[ia], nb = ring.nodes[ib], nc = ring.nodes[ic];
        for (int y = y0; y <= y1; ++y) for (int x = x0; x <= x1; ++x) for (uint32_t k : grid[size_t(y) * cells + x]) {
            if (gone[k]) continue;
            const uint32_t id = ring.nodes[k];
            if (id == na || id == nb || id == nc) continue;
            const P2 p = at[k];
            if (turn(a, b, p) >= -flat(a, b) && turn(b, c, p) >= -flat(b, c) && turn(c, a, p) >= -flat(c, a)) return false;
        }
        return true;
    };
    double wanted = 0.15;
    uint32_t left = n, since = 0, i = 0;
    while (left > 3) {
        if (since > left) {
            if (wanted == 0 && isFine) throw Retry{};
            if (wanted == 0) isFine = true;
            wanted = wanted > 1e-7 ? wanted * 0.25 : 0;
            since = 0;
        }
        const uint32_t a = prev[i], c = next[i];
        if (!(quality(at[a], at[i], at[c]) > wanted) || !isEar(a, i, c)) { i = c; ++since; continue; }
        out.push_back({ring.nodes[a], ring.nodes[i], ring.nodes[c]});
        gone[i] = 1;
        next[a] = c;
        prev[c] = a;
        --left;
        since = 0;
        // Step past the neighbour, so that a round shape is not cut into one fan.
        i = next[c];
    }
    const uint32_t a = prev[i], c = next[i];
    isFine = true;
    if (quality(at[a], at[i], at[c]) <= 0) throw Retry{};
    out.push_back({ring.nodes[a], ring.nodes[i], ring.nodes[c]});
}

struct Region { Ring outer; std::vector<Ring> holes; double area; P2 center; };

// Sorts loops into outlines and the holes in them. The solid is to the left of every loop.
std::vector<Region> regionsOf(std::vector<Ring>& loops) {
    std::vector<double> area;
    std::vector<size_t> outers;
    for (const auto& loop : loops) area.push_back(areaOf(loop.at));
    for (size_t i = 0; i < loops.size(); ++i) if (area[i] > 0) outers.push_back(i);
    std::vector<Region> regions(outers.size());
    auto moment = [](const Ring& ring) {
        const P2 o = ring.at[0];
        P2 sum;
        for (size_t i = 1; i + 1 < ring.at.size(); ++i) {
            const P2 a = ring.at[i] - o, b = ring.at[i + 1] - o;
            sum = sum + (a + b) * (a.cross(b) / 6);
        }
        return sum + o * areaOf(ring.at);
    };
    for (size_t i = 0; i < loops.size(); ++i) if (area[i] <= 0) {
        size_t best = outers.size();
        for (size_t k = 0; k < outers.size(); ++k)
            if (area[outers[k]] > -area[i] && contains(loops[outers[k]].at, loops[i].at[0]) && (best == outers.size() || area[outers[k]] < area[outers[best]])) best = k;
        if (best == outers.size()) throw Retry{};
        regions[best].holes.push_back(std::move(loops[i]));
    }
    for (size_t k = 0; k < outers.size(); ++k) {
        auto& region = regions[k];
        region.outer = std::move(loops[outers[k]]);
        region.area = area[outers[k]];
        P2 sum = moment(region.outer);
        for (const auto& hole : region.holes) { region.area += areaOf(hole.at); sum = sum + moment(hole); }
        region.center = region.area > 0 ? sum / region.area : region.outer.at[0];
    }
    return regions;
}

void fill(Region& region, std::vector<std::array<uint32_t, 3>>& out) {
    joinHoles(region.outer, region.holes);
    clipEars(region.outer, out);
}

// MARK: - The source

// Flat triangles and quads stay whole. Everything else is split into triangles first.
struct Source {
    struct Face {
        uint32_t vertex[4], corner[4], edge[4]; // vertices, corners of the mesh, and flags of the edge that leaves each
        uint32_t count, face;
    };
    const PGMeshOpaque& mesh;
    std::vector<Face> faces;
    PGVec3d center;                    // Work happens around zero, where rounding is smallest.
    std::vector<PGVec3d> positions;
    std::vector<uint32_t> solid;       // of each vertex: shells and the hollows in them count as one
    std::vector<PGVec3f> normals;      // of each corner on a smooth face
    double size = 0, volume = 0, tolerance = 0;

    explicit Source(const PGMeshOpaque& mesh) : mesh(mesh) {
        const auto& box = mesh.cachedBounds;
        size = dist(box.min, box.max);
        tolerance = 4 * std::max(1e-9, size * 1e-10);
        if (mesh.faces.empty()) throw Refusal{PG_ERR_EMPTY_RESULT, "This mesh has no faces. Add geometry first."};
        size_t open = 0;
        for (uint32_t twin : mesh.cornerTwin) open += twin == kInvalidIdx;
        if (open) throw Refusal{PG_ERR_NON_MANIFOLD, "Only a closed mesh can shatter, and this one has open or shared edges. Close them with Auto-Repair Mesh, or give the surface a thickness with Solidify."};
        if (!(size > 1e-5)) throw Refusal{PG_ERR_DEGENERATE_GEOMETRY, "This mesh is too small to shatter. Scale it up first."};
        center = mul(add(box.min, box.max), 0.5);
        for (const auto& v : mesh.vertices) positions.push_back(sub(v.position, center));
        split();
        findSolids();
        findNormals();
    }

    const PGVec3d& at(uint32_t v) const { return positions[v]; }

    void split() {
        faces.reserve(mesh.faces.size());
        std::vector<PGVec3d> points;
        std::vector<std::array<uint32_t, 3>> triangles;
        for (uint32_t fi = 0; fi < mesh.faces.size(); ++fi) {
            const auto& f = mesh.faces[fi];
            const uint32_t n = f.cornerCount, c0 = f.cornerStart;
            points.clear();
            for (uint32_t k = 0; k < n; ++k) points.push_back(at(mesh.cornerVert[c0 + k]));
            triangles.clear();
            auto flags = [&](uint32_t k) { return mesh.edges[mesh.edgeIndex.at(mesh.corners[c0 + k].edgeID)].flags; };
            if (n == 3 || (n == 4 && isFlat(points))) {
                Face face{{}, {}, {}, n, fi};
                for (uint32_t k = 0; k < n; ++k) { face.vertex[k] = mesh.cornerVert[c0 + k]; face.corner[k] = c0 + k; face.edge[k] = flags(k); }
                faces.push_back(face);
                continue;
            }
            if (!triangulateFaceLocal(points, computeNewellNormal(points), triangles) || triangles.size() != n - 2)
                throw Refusal{PG_ERR_DEGENERATE_GEOMETRY, "A face of this mesh cannot be split into triangles. Use Auto-Repair Mesh, then shatter it."};
            for (const auto& t : triangles) {
                Face face{{}, {}, {}, 3, fi};
                for (uint32_t k = 0; k < 3; ++k) {
                    face.vertex[k] = mesh.cornerVert[c0 + t[k]];
                    face.corner[k] = c0 + t[k];
                    face.edge[k] = (t[k] + 1) % n == t[(k + 1) % 3] ? flags(t[k]) : kDiagonal;
                }
                faces.push_back(face);
            }
        }
    }

    bool isFlat(const std::vector<PGVec3d>& p) const {
        const auto normal = computeNewellNormal(p);
        if (std::abs(dot(sub(p[2], p[0]), normal)) + std::abs(dot(sub(p[1], p[0]), normal)) + std::abs(dot(sub(p[3], p[0]), normal)) > 1e-7 * size) return false;
        for (int k = 0; k < 4; ++k) {
            const auto a = sub(p[(k + 1) % 4], p[k]), b = sub(p[(k + 2) % 4], p[(k + 1) % 4]);
            if (!(dot(cross(a, b), normal) > 1e-6 * length(a) * length(b))) return false;
        }
        return true;
    }

    void findSolids() {
        const uint32_t n = uint32_t(mesh.vertices.size());
        solid.resize(n);
        for (uint32_t i = 0; i < n; ++i) solid[i] = i;
        auto root = [&](uint32_t v) { while (solid[v] != v) v = solid[v] = solid[solid[v]]; return v; };
        for (const auto& f : faces) for (uint32_t k = 1; k < f.count; ++k) {
            const uint32_t a = root(f.vertex[0]), b = root(f.vertex[k]);
            if (a != b) solid[std::max(a, b)] = std::min(a, b);
        }
        for (uint32_t i = 0; i < n; ++i) solid[i] = root(i);

        struct Shell { double volume = 0; AABB3d box; };
        std::map<uint32_t, Shell> shells;
        for (const auto& f : faces) {
            auto& shell = shells[solid[f.vertex[0]]];
            const auto o = at(solid[f.vertex[0]]), a = sub(at(f.vertex[0]), o);
            for (uint32_t k = 1; k + 1 < f.count; ++k) shell.volume += dot(a, cross(sub(at(f.vertex[k]), o), sub(at(f.vertex[k + 1]), o))) / 6;
            for (uint32_t k = 0; k < f.count; ++k) shell.box.expand(at(f.vertex[k]));
        }
        for (const auto& [id, shell] : shells) volume += shell.volume;
        const Refusal reversed{PG_ERR_TOPOLOGY_INVARIANT, "This mesh is inside out. Use Recalculate Normals Outward, then shatter it."};
        if (volume < 0) throw reversed;
        if (!(volume > 1e-9 * size * size * size)) throw Refusal{PG_ERR_DEGENERATE_GEOMETRY, "This mesh has no volume to shatter. Give it a thickness with Solidify."};
        // A hollow belongs to the smallest shell around it.
        std::unordered_map<uint32_t, uint32_t> joined;
        for (const auto& [id, shell] : shells) if (shell.volume < 0) {
            const auto p = at(id);
            uint32_t best = kInvalidIdx;
            for (const auto& [other, around] : shells) {
                const auto &a = around.box.min, &b = around.box.max;
                if (around.volume <= -shell.volume || (best != kInvalidIdx && around.volume >= shells[best].volume)) continue;
                if (p.x < a.x || p.y < a.y || p.z < a.z || p.x > b.x || p.y > b.y || p.z > b.z || !isInside(p, other)) continue;
                best = other;
            }
            if (best == kInvalidIdx) throw reversed;
            joined[id] = best;
        }
        if (!joined.empty()) for (auto& s : solid) if (auto it = joined.find(s); it != joined.end()) s = it->second;
    }

    bool isInside(const PGVec3d& p, uint32_t shell) const {
        const PGVec3d along = normalize({0.5377, 0.6833, 0.4941});
        bool in = false;
        for (const auto& f : faces) if (solid[f.vertex[0]] == shell) for (uint32_t k = 1; k + 1 < f.count; ++k) {
            const auto a = sub(at(f.vertex[0]), p), b = sub(at(f.vertex[k]), p), c = sub(at(f.vertex[k + 1]), p);
            const double u = dot(along, cross(b, c)), v = dot(along, cross(c, a)), w = dot(along, cross(a, b));
            if ((u > 0) != (v > 0) || (u > 0) != (w > 0)) continue;
            if ((dot(a, cross(b, c)) > 0) == (u + v + w > 0)) in = !in;
        }
        return in;
    }

    // The shading of the unbroken surface, which the pieces keep along their broken edges.
    void findNormals() {
        bool any = false;
        for (const auto& f : mesh.faces) any = any || (f.flags & PG_FACE_SMOOTH);
        if (!any) return;
        const uint32_t n = uint32_t(mesh.corners.size());
        std::vector<uint32_t> group(n);
        for (uint32_t i = 0; i < n; ++i) group[i] = i;
        auto root = [&](uint32_t v) { while (group[v] != v) v = group[v] = group[group[v]]; return v; };
        auto join = [&](uint32_t a, uint32_t b) { a = root(a); b = root(b); if (a != b) group[std::max(a, b)] = std::min(a, b); };
        auto isSmooth = [&](uint32_t c) { return (mesh.faces[mesh.cornerFace[c]].flags & PG_FACE_SMOOTH) != 0; };
        for (uint32_t c = 0; c < n; ++c) {
            const uint32_t twin = mesh.cornerTwin[c];
            if (twin < c || !isSmooth(c) || !isSmooth(twin) || (mesh.edges[mesh.edgeIndex.at(mesh.corners[c].edgeID)].flags & PG_EDGE_SHARP)) continue;
            join(c, mesh.cornerNext[twin]);
            join(mesh.cornerNext[c], twin);
        }
        std::vector<PGVec3d> sum(n, {0, 0, 0});
        std::vector<PGVec3d> points;
        for (const auto& f : mesh.faces) if (f.flags & PG_FACE_SMOOTH) {
            points.clear();
            for (uint32_t k = 0; k < f.cornerCount; ++k) points.push_back(at(mesh.cornerVert[f.cornerStart + k]));
            const auto normal = computeNewellNormal(points);
            const auto weighted = mul(normal, std::max(computePolygonArea(points, normal), 1e-12));
            for (uint32_t k = 0; k < f.cornerCount; ++k) { auto& s = sum[root(f.cornerStart + k)]; s = add(s, weighted); }
        }
        normals.resize(n);
        for (uint32_t c = 0; c < n; ++c) {
            const auto& corner = mesh.corners[c];
            normals[c] = corner.flags & PG_CORNER_HAS_SPLIT_NORMAL ? corner.splitNormal : toVec3f(normalize(sum[root(c)], 0));
        }
    }
};

// MARK: - One cell

struct Plane { PGVec3d normal; double offset; uint32_t seed; };

struct Cell {
    struct Corner { uint32_t node, edge; double weight[4]; }; // the edge's flags, and shares of the corners of the source face
    struct Face { uint32_t start, count, tag; };
    struct Touch { uint32_t seed, part; double area; PGVec3d center; };
    struct Cap { std::vector<uint32_t> nodes; uint32_t tag; };

    const Source& source;
    std::vector<PGVec3d> nodes;
    std::vector<uint32_t> origin;  // source vertex, or none
    std::vector<uint32_t> solid;
    std::vector<uint8_t> isRing;   // lies on a face that was cut
    std::vector<Corner> corners;
    std::vector<Face> faces;
    std::vector<Plane> planes;     // those that cut
    std::vector<uint32_t> part;    // of each node, after `finish`
    std::vector<double> volumes;   // of each part
    std::vector<Touch> touches;
    std::vector<Cap> caps;

    explicit Cell(const Source& source) : source(source) {}

    template<class Check> void cut(const std::vector<Plane>& all, const PGVec3d& seed, const Check& check) {
        bool isWhole = true;
        for (const auto& plane : all) {
            check();
            // Planes come nearest first. Once one is further than everything that is left, so are the rest.
            if (!isWhole && plane.offset - dot(plane.normal, seed) > reach(seed) * (1 + 1e-6) + 1e-6 * source.size) break;
            const bool changed = isWhole ? cutSource(plane) : cutAgain(plane);
            if (changed) isWhole = false;
            if (!isWhole && faces.empty()) return;
        }
        if (isWhole) {
            for (uint32_t i = 0; i < source.faces.size(); ++i) keepSource(i);
        }
    }

    double reach(const PGVec3d& seed) const {
        double most = 0;
        for (const auto& p : nodes) most = std::max(most, distSq(p, seed));
        return std::sqrt(most);
    }

    // The first plane works on the shared source, so that a cell copies only what it keeps.
    std::vector<uint32_t> local;
    std::vector<uint8_t> side; // 1 is beyond the plane

    uint32_t localNode(uint32_t vertex) {
        if (local.empty()) local.assign(source.mesh.vertices.size(), kInvalidIdx);
        uint32_t& index = local[vertex];
        if (index == kInvalidIdx) index = addNode(source.at(vertex), vertex, source.solid[vertex]);
        return index;
    }
    uint32_t addNode(const PGVec3d& p, uint32_t vertex, uint32_t group) {
        nodes.push_back(p);
        origin.push_back(vertex);
        solid.push_back(group);
        isRing.push_back(0);
        return uint32_t(nodes.size() - 1);
    }
    void keepSource(uint32_t i) {
        const auto& f = source.faces[i];
        faces.push_back({uint32_t(corners.size()), f.count, i});
        for (uint32_t k = 0; k < f.count; ++k) {
            Corner c{localNode(f.vertex[k]), f.edge[k], {0, 0, 0, 0}};
            c.weight[k] = 1;
            corners.push_back(c);
        }
    }

    bool cutSource(const Plane& plane) {
        const auto& vertices = source.positions;
        side.resize(vertices.size());
        size_t beyond = 0;
        for (size_t i = 0; i < vertices.size(); ++i) beyond += side[i] = dot(plane.normal, vertices[i]) > plane.offset;
        if (!beyond) return false;
        if (beyond == vertices.size()) { faces.clear(); return true; }
        const auto sourceSide = side;
        for (uint32_t i = 0; i < source.faces.size(); ++i) {
            const auto& f = source.faces[i];
            uint32_t count = 0;
            for (uint32_t k = 0; k < f.count; ++k) count += sourceSide[f.vertex[k]];
            if (count < f.count) keepSource(i);
        }
        local = {};
        cutAgain(plane);
        return true;
    }

    // Points on the border by the edge they lie on.
    struct Crossings {
        std::vector<std::pair<uint64_t, uint32_t>> table;
        size_t mask = 0, count = 0;
        void clear(size_t expected) {
            size_t size = 64;
            while (size < expected * 2) size *= 2;
            table.assign(size, {UINT64_MAX, 0});
            mask = size - 1;
            count = 0;
        }
        uint32_t& operator[](uint64_t key) {
            if (count * 2 > mask) {
                auto old = std::move(table);
                table.assign(old.size() * 2, {UINT64_MAX, 0});
                mask = table.size() - 1;
                for (const auto& e : old) if (e.first != UINT64_MAX) *slot(e.first) = e;
            }
            auto* s = slot(key);
            if (s->first == UINT64_MAX) { *s = {key, kInvalidIdx}; ++count; }
            return s->second;
        }
        std::pair<uint64_t, uint32_t>* slot(uint64_t key) {
            size_t i = (key * 0x9e3779b97f4a7c15ULL) >> 20 & mask;
            while (table[i].first != key && table[i].first != UINT64_MAX) i = (i + 1) & mask;
            return &table[i];
        }
    } crossings;

    bool cutAgain(const Plane& plane) {
        const uint32_t before = uint32_t(nodes.size());
        side.resize(before);
        size_t beyond = 0;
        for (uint32_t i = 0; i < before; ++i) beyond += side[i] = dot(plane.normal, nodes[i]) > plane.offset;
        if (!beyond) return false;
        std::vector<Corner> keptCorners;
        std::vector<Face> keptFaces;
        std::vector<std::pair<uint32_t, uint32_t>> border; // against the direction of the cut faces
        keptCorners.reserve(corners.size());
        keptFaces.reserve(faces.size());
        crossings.clear(256);
        std::vector<uint32_t> firstTag;   // of each new point: the side it was first met on
        std::vector<uint8_t> isReal;      // and whether it is a corner of the new outlines
        std::set<uint32_t> cutCaps;
        for (const auto& f : faces) {
            const Corner* c = &corners[f.start];
            uint32_t count = 0;
            for (uint32_t k = 0; k < f.count; ++k) count += side[c[k].node];
            if (count == f.count) continue;
            const uint32_t start = uint32_t(keptCorners.size());
            if (!count) {
                keptCorners.insert(keptCorners.end(), c, c + f.count);
                keptFaces.push_back({start, f.count, f.tag});
                continue;
            }
            uint32_t leaves = kInvalidIdx, enters = kInvalidIdx;
            for (uint32_t k = 0; k < f.count; ++k) {
                const Corner &a = c[k], &b = c[(k + 1) % f.count];
                if (!side[a.node]) { keptCorners.push_back(a); isRing[a.node] = 1; }
                if (side[a.node] == side[b.node]) continue;
                const uint32_t low = std::min(a.node, b.node), high = std::max(a.node, b.node);
                const double x = dot(plane.normal, nodes[low]) - plane.offset, y = dot(plane.normal, nodes[high]) - plane.offset, t = x / (x - y);
                uint32_t& node = crossings[uint64_t(low) << 32 | high];
                if (node == kInvalidIdx) {
                    const double length = dist(nodes[low], nodes[high]);
                    if (!(t * length > source.tolerance && (1 - t) * length > source.tolerance)) throw Retry{};
                    node = addNode(lerp(nodes[low], nodes[high], t), kInvalidIdx, solid[low]);
                    isRing[node] = 1;
                    firstTag.push_back(f.tag);
                    isReal.push_back(1);
                } else if ((f.tag & kCap) && firstTag[node - before] == f.tag) {
                    isReal[node - before] = 0; // It cuts an edge inside one broken side.
                }
                const double s = a.node == low ? t : 1 - t;
                Corner cutCorner{node, side[a.node] ? a.edge : uint32_t(PG_EDGE_SHARP), {}};
                for (int w = 0; w < 4; ++w) cutCorner.weight[w] = a.weight[w] + (b.weight[w] - a.weight[w]) * s;
                keptCorners.push_back(cutCorner);
                uint32_t& mark = side[a.node] ? enters : leaves;
                if (mark != kInvalidIdx) throw Retry{};
                mark = node;
            }
            keptFaces.push_back({start, uint32_t(keptCorners.size()) - start, f.tag});
            border.push_back({enters, leaves});
            if (f.tag & kCap) cutCaps.insert(f.tag);
        }
        corners = std::move(keptCorners);
        faces = std::move(keptFaces);
        const auto keep = [&](uint32_t node) { return node < before || isReal[node - before]; };
        std::map<uint32_t, uint32_t> next;
        for (const auto& [from, to] : border) if (!next.emplace(from, to).second) throw Retry{};
        planes.push_back(plane);
        const uint32_t tag = kCap | uint32_t(planes.size() - 1);
        std::vector<std::pair<uint32_t, std::vector<std::array<uint32_t, 3>>>> filled;
        auto cover = [&](uint32_t tag, std::map<uint32_t, uint32_t>& next) {
            filled.push_back({tag, {}});
            for (auto& [group, rings] : ringsOf(next, planes[tag & ~kCap], keep)) for (auto& region : regionsOf(rings)) fill(region, filled.back().second);
        };
        cover(tag, next);
        // Broken sides that lost a part are laid out afresh, so that points which only served to cut them never pile up.
        if (!cutCaps.empty()) {
            std::map<uint32_t, std::vector<uint32_t>> members;
            std::vector<Face> others;
            for (uint32_t i = 0; i < faces.size(); ++i) {
                if (cutCaps.count(faces[i].tag)) members[faces[i].tag].push_back(i); else others.push_back(faces[i]);
            }
            for (const auto& [tag, list] : members) {
                auto next = outlineOf(list);
                cover(tag, next);
            }
            faces = std::move(others);
        }
        for (const auto& [tag, triangles] : filled) for (const auto& t : triangles) {
            faces.push_back({uint32_t(corners.size()), 3, tag});
            for (uint32_t node : t) corners.push_back({node, 0, {0, 0, 0, 0}});
        }
        compact();
        return true;
    }

    // The edges that only one of these faces has, by where they start.
    std::map<uint32_t, uint32_t> outlineOf(const std::vector<uint32_t>& list) const {
        std::unordered_set<uint64_t> edges;
        for (uint32_t i : list) for (uint32_t k = 0; k < faces[i].count; ++k) {
            const uint64_t a = corners[faces[i].start + k].node, b = corners[faces[i].start + (k + 1) % faces[i].count].node;
            if (!edges.erase(b << 32 | a)) edges.insert(a << 32 | b);
        }
        std::map<uint32_t, uint32_t> next;
        for (uint64_t key : edges) if (!next.emplace(uint32_t(key >> 32), uint32_t(key)).second) throw Retry{};
        return next;
    }

    // Follows edges round to loops on a plane, by solid. Points that `keep` refuses lie on straight lines.
    template<class Keep> std::map<uint32_t, std::vector<Ring>> ringsOf(std::map<uint32_t, uint32_t>& next, const Plane& plane, const Keep& keep) const {
        const auto [u, w] = basis(plane.normal);
        const auto o = mul(plane.normal, plane.offset);
        std::map<uint32_t, std::vector<Ring>> loops;
        while (!next.empty()) {
            Ring ring;
            const uint32_t group = solid[next.begin()->first];
            size_t count = 0;
            for (auto it = next.begin(); it != next.end(); ++count) {
                const uint32_t node = it->first, to = it->second;
                next.erase(it);
                if (keep(node)) {
                    const auto d = sub(nodes[node], o);
                    ring.nodes.push_back(node);
                    ring.at.push_back({dot(d, u), dot(d, w)});
                }
                it = next.find(to);
            }
            // Two faces that shared both edges now share the cut itself.
            if (count == 2 && ring.nodes.size() == 2) continue;
            if (ring.nodes.size() < 3) throw Retry{};
            loops[group].push_back(std::move(ring));
        }
        return loops;
    }

    static std::pair<PGVec3d, PGVec3d> basis(const PGVec3d& normal) {
        const auto u = normalize(cross(std::abs(normal.x) < 0.6 ? PGVec3d{1, 0, 0} : PGVec3d{0, 1, 0}, normal));
        return {u, cross(normal, u)};
    }

    void compact() {
        std::vector<uint32_t> index(nodes.size(), kInvalidIdx);
        size_t used = 0;
        for (const auto& f : faces) used += f.count;
        if (used != corners.size()) {
            std::vector<Corner> list;
            list.reserve(used);
            for (auto& f : faces) {
                const uint32_t start = uint32_t(list.size());
                list.insert(list.end(), corners.begin() + f.start, corners.begin() + f.start + f.count);
                f.start = start;
            }
            corners = std::move(list);
        }
        for (const auto& c : corners) index[c.node] = 0;
        uint32_t count = 0;
        for (uint32_t i = 0; i < nodes.size(); ++i) if (index[i] != kInvalidIdx) {
            index[i] = count;
            nodes[count] = nodes[i]; origin[count] = origin[i]; solid[count] = solid[i]; isRing[count] = isRing[i];
            ++count;
        }
        nodes.resize(count); origin.resize(count); solid.resize(count); isRing.resize(count);
        for (auto& c : corners) c.node = index[c.node];
    }

    // Finds loose parts, and lays each broken side out afresh without the points that only served to cut it.
    void finish(bool splitsCaps) {
        if (faces.empty()) return;
        const uint32_t n = uint32_t(nodes.size());
        part.resize(n);
        for (uint32_t i = 0; i < n; ++i) part[i] = i;
        auto root = [&](uint32_t v) { while (part[v] != v) v = part[v] = part[part[v]]; return v; };
        for (const auto& f : faces) for (uint32_t k = 1; k < f.count; ++k) {
            const uint32_t a = root(corners[f.start].node), b = root(corners[f.start + k].node);
            if (a != b) part[std::max(a, b)] = std::min(a, b);
        }
        struct Lump { double volume = 0; AABB3d box; };
        std::map<uint32_t, Lump> lumps;
        for (uint32_t i = 0; i < n; ++i) lumps[root(i)].box.expand(nodes[i]);
        const auto o = nodes[0];
        for (const auto& f : faces) {
            const auto a = sub(nodes[corners[f.start].node], o);
            auto& volume = lumps[root(corners[f.start].node)].volume;
            for (uint32_t k = 1; k + 1 < f.count; ++k)
                volume += dot(a, cross(sub(nodes[corners[f.start + k].node], o), sub(nodes[corners[f.start + k + 1].node], o))) / 6;
        }
        // A hollow stays in the lump around it, and shells that reach into each other stay together.
        const std::vector<std::pair<uint32_t, Lump>> list(lumps.begin(), lumps.end());
        const double margin = 1e-4 * source.size;
        for (size_t i = 0; i < list.size(); ++i) {
            const auto& a = list[i].second.box;
            size_t around = list.size();
            for (size_t j = 0; j < list.size(); ++j) {
                if (i == j) continue;
                const auto& b = list[j].second.box;
                if (b.min.x > a.max.x + margin || a.min.x > b.max.x + margin || b.min.y > a.max.y + margin || a.min.y > b.max.y + margin
                    || b.min.z > a.max.z + margin || a.min.z > b.max.z + margin) continue;
                if (solid[list[i].first] != solid[list[j].first]) {
                    const uint32_t x = root(list[i].first), y = root(list[j].first);
                    part[std::max(x, y)] = std::min(x, y);
                } else if (list[i].second.volume < 0 && list[j].second.volume > 0
                           && (around == list.size() || list[j].second.volume < list[around].second.volume) && holds(b, a)) around = j;
            }
            if (around == list.size()) continue;
            const uint32_t x = root(list[i].first), y = root(list[around].first);
            part[std::max(x, y)] = std::min(x, y);
        }
        std::map<uint32_t, uint32_t> number;
        for (uint32_t i = 0; i < n; ++i) number.emplace(root(i), 0);
        uint32_t count = 0;
        for (auto& [id, index] : number) index = count++;
        for (uint32_t i = 0; i < n; ++i) part[i] = root(i);
        for (auto& p : part) p = number[p];
        volumes.assign(count, 0);
        for (const auto& [id, lump] : list) volumes[part[id]] += lump.volume;

        std::map<uint32_t, std::vector<uint32_t>> sides;
        for (uint32_t i = 0; i < faces.size(); ++i) if (faces[i].tag & kCap) sides[faces[i].tag].push_back(i);
        for (const auto& [tag, list] : sides) {
            const auto& plane = planes[tag & ~kCap];
            const auto [u, w] = basis(plane.normal);
            auto next = outlineOf(list);
            for (auto& [group, rings] : ringsOf(next, plane, [](uint32_t) { return true; })) for (auto& region : regionsOf(rings)) {
                const auto center = add(mul(plane.normal, plane.offset), add(mul(u, region.center.x), mul(w, region.center.y)));
                touches.push_back({plane.seed, part[region.outer.nodes[0]], region.area, center});
                if (!splitsCaps && region.holes.empty() && isRound(region.outer)) {
                    caps.push_back({region.outer.nodes, tag});
                    continue;
                }
                std::vector<std::array<uint32_t, 3>> triangles;
                fill(region, triangles);
                for (const auto& t : triangles) caps.push_back({{t[0], t[1], t[2]}, tag});
            }
        }
    }

    static bool holds(const AABB3d& outer, const AABB3d& inner) {
        return outer.min.x <= inner.min.x && outer.min.y <= inner.min.y && outer.min.z <= inner.min.z
            && outer.max.x >= inner.max.x && outer.max.y >= inner.max.y && outer.max.z >= inner.max.z;
    }

    static bool isRound(const Ring& ring) {
        const size_t n = ring.at.size();
        if (n > 32) return false;
        double winding = 0;
        for (size_t i = 0; i < n; ++i) {
            const P2 a = ring.at[(i + 1) % n] - ring.at[i], b = ring.at[(i + 2) % n] - ring.at[(i + 1) % n];
            const double bend = a.cross(b);
            if (!(bend > 1e-5 * a.length() * b.length())) return false;
            winding += std::atan2(bend, a.dot(b));
        }
        return winding < 7;
    }
};

// MARK: - The new meshes

struct Builder {
    const Source& source;
    const Cell& cell;
    uint32_t insideSlot;
    // Where a new corner gets its attributes: a blend over a face of the source, one of its corners, or a place on a broken side.
    struct Sample { uint32_t face = kInvalidIdx, corner = kInvalidIdx; double weight[4] = {0, 0, 0, 0}; PGVec2f uv{}; };
    std::vector<FaceSpec> specs{};
    std::vector<Sample> samples{};
    std::vector<std::tuple<uint32_t, uint32_t, uint32_t>> capEdges{};

    template<class Value> void blend(const Sample& s, const Value& value) const {
        const auto& f = source.faces[s.face];
        for (uint32_t k = 0; k < f.count; ++k) if (s.weight[k] != 0) value(f.corner[k], s.weight[k]);
    }

    void addSurface(const Cell::Face& f) {
        const auto& from = source.faces[f.tag];
        const auto& record = source.mesh.faces[from.face];
        FaceSpec spec;
        spec.materialSlot = record.materialSlot;
        spec.flags = record.flags;
        for (uint32_t k = 0; k < f.count; ++k) addCorner(spec, cell.corners[f.start + k], f.tag, record.flags & PG_FACE_SMOOTH);
        specs.push_back(std::move(spec));
    }

    void addCorner(FaceSpec& spec, const Cell::Corner& c, uint32_t face, bool isSmooth) {
        Sample sample;
        sample.face = face;
        std::copy(c.weight, c.weight + 4, sample.weight);
        samples.push_back(sample);
        double x = 0, y = 0;
        PGVec3d normal{0, 0, 0};
        uint32_t any = 0, all = ~0u;
        const auto& corners = source.mesh.corners;
        blend(sample, [&](uint32_t from, double share) {
            x += share * corners[from].uv.x;
            y += share * corners[from].uv.y;
            any |= corners[from].flags;
            all &= corners[from].flags;
            const auto n = isSmooth && !source.normals.empty() ? source.normals[from] : corners[from].splitNormal;
            normal = add(normal, mul(toVec3d(n), share));
        });
        uint32_t flags = any & PG_CORNER_UNMAPPED_UV;
        normal = normalize(normal);
        const bool keepsShading = (all & PG_CORNER_HAS_SPLIT_NORMAL) || (isSmooth && cell.isRing[c.node]);
        if (keepsShading && lengthSq(normal) > 0.5) flags |= PG_CORNER_HAS_SPLIT_NORMAL;
        else normal = {0, 0, 0};
        spec.vertexIDs.push_back(c.node + 1);
        spec.uvs.push_back({float(x), float(y)});
        spec.splitNormals.push_back(toVec3f(normal));
        spec.cornerFlags.push_back(flags);
    }

    void addWhole(uint32_t face, const std::vector<uint32_t>& nodeOfCorner) {
        const auto& record = source.mesh.faces[face];
        FaceSpec spec;
        spec.materialSlot = record.materialSlot;
        spec.flags = record.flags;
        for (uint32_t k = 0; k < record.cornerCount; ++k) {
            const uint32_t index = record.cornerStart + k;
            const auto& c = source.mesh.corners[index];
            const bool isSmooth = record.flags & PG_FACE_SMOOTH, isBorder = isSmooth && cell.isRing[nodeOfCorner[k]];
            spec.vertexIDs.push_back(nodeOfCorner[k] + 1);
            spec.uvs.push_back(c.uv);
            spec.splitNormals.push_back(isBorder ? source.normals[index] : c.splitNormal);
            spec.cornerFlags.push_back((c.flags & ~PG_CORNER_UV_PINNED) | (isBorder ? PG_CORNER_HAS_SPLIT_NORMAL : 0));
            samples.push_back({.corner = index});
        }
        specs.push_back(std::move(spec));
    }

    void addCap(const Cell::Cap& cap) {
        const auto [u, w] = Cell::basis(cell.planes[cap.tag & ~kCap].normal);
        FaceSpec spec;
        spec.materialSlot = insideSlot;
        for (uint32_t node : cap.nodes) {
            // Flat across the broken side, one unit of the map for each unit of length.
            const auto& p = cell.nodes[node];
            const PGVec2f uv{float(dot(p, u)), float(dot(p, w))};
            spec.vertexIDs.push_back(node + 1);
            spec.uvs.push_back(uv);
            samples.push_back({.uv = uv});
        }
        specs.push_back(std::move(spec));
    }

    void carryLayers(PGMeshOpaque& mesh) const {
        if (!source.mesh.layers) return;
        if (!source.mesh.layers->withinBudget(samples.size())) throw std::length_error("Map layer budget exceeded");
        auto layers = std::make_shared<PGMeshLayers>(*source.mesh.layers);
        for (auto* list : {&layers->uv, &layers->color}) for (auto& layer : list->maps) {
            if (!layer.data) continue;
            const auto& data = *layer.data;
            const bool isColor = list == &layers->color;
            auto out = std::make_shared<PGMapSample>();
            for (const auto& s : samples) {
                double v[4] = {0, 0, 0, 0};
                uint8_t flags = 0;
                auto take = [&](uint32_t from, double share) {
                    if (isColor) {
                        const auto& c = data.color[from];
                        v[0] += share * c.x; v[1] += share * c.y; v[2] += share * c.z; v[3] += share * c.w;
                    } else {
                        v[0] += share * data.uv[from].x; v[1] += share * data.uv[from].y;
                        flags |= data.flags[from] & PG_CORNER_UNMAPPED_UV;
                    }
                };
                if (s.face != kInvalidIdx) blend(s, take);
                else if (s.corner != kInvalidIdx) take(s.corner, 1);
                else if (isColor) v[0] = v[1] = v[2] = v[3] = 1;
                else { v[0] = s.uv.x; v[1] = s.uv.y; }
                if (isColor) out->color.push_back({float(v[0]), float(v[1]), float(v[2]), float(v[3])});
                else { out->uv.push_back({float(v[0]), float(v[1])}); out->flags.push_back(flags); }
            }
            layer.data = std::move(out);
        }
        mesh.layers = std::move(layers);
    }

    PGMeshOpaque* build(const std::vector<uint8_t>& takesPart) {
        std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash> edges;
        // Faces of more than four corners that no plane touched get their old outline back.
        std::unordered_map<uint32_t, uint32_t> found;
        const auto isUncut = [&](const Cell::Face& f) {
            const auto& from = source.faces[f.tag];
            if (f.count != from.count) return false;
            for (uint32_t k = 0; k < f.count; ++k) if (cell.corners[f.start + k].weight[k] != 1) return false;
            return true;
        };
        const auto isSplit = [&](uint32_t face) { return source.mesh.faces[source.faces[face].face].cornerCount > source.faces[face].count; };
        for (const auto& f : cell.faces) if (!(f.tag & kCap) && isSplit(f.tag) && isUncut(f)) ++found[source.faces[f.tag].face];
        std::map<uint32_t, std::vector<uint32_t>> wholes;
        for (const auto& f : cell.faces) {
            if ((f.tag & kCap) || !takesPart[cell.part[cell.corners[f.start].node]]) continue;
            for (uint32_t k = 0; k < f.count; ++k) {
                const auto& c = cell.corners[f.start + k];
                const uint32_t flags = c.edge & ~kDiagonal;
                if (flags) edges.emplace(EdgeKey(c.node + 1, cell.corners[f.start + (k + 1) % f.count].node + 1), std::pair{uint64_t(0), flags});
            }
            const auto& from = source.faces[f.tag];
            const uint32_t count = source.mesh.faces[from.face].cornerCount;
            if (isSplit(f.tag) && found[from.face] == count - 2) {
                auto& list = wholes[from.face];
                list.resize(count);
                for (uint32_t k = 0; k < 3; ++k) list[from.corner[k] - source.mesh.faces[from.face].cornerStart] = cell.corners[f.start + k].node;
            } else addSurface(f);
        }
        for (const auto& [face, list] : wholes) addWhole(face, list);
        for (const auto& cap : cell.caps) {
            if (!takesPart[cell.part[cap.nodes[0]]]) continue;
            for (size_t k = 0; k < cap.nodes.size(); ++k) capEdges.emplace_back(cap.nodes[k], cap.nodes[(k + 1) % cap.nodes.size()], cap.tag);
            addCap(cap);
        }
        // Broken sides meet everything else at a hard edge.
        std::unordered_map<EdgeKey, uint32_t, EdgeKeyHash> seen;
        for (const auto& [a, b, tag] : capEdges) {
            const EdgeKey key(a + 1, b + 1);
            const auto [it, isNew] = seen.emplace(key, tag);
            if (!isNew && it->second != tag) edges.emplace(key, std::pair{uint64_t(0), uint32_t(PG_EDGE_SHARP)});
        }
        std::vector<PGVertexRecord> vertices(cell.nodes.size());
        for (uint32_t i = 0; i < vertices.size(); ++i)
            vertices[i] = cell.origin[i] == kInvalidIdx ? PGVertexRecord{0, add(cell.nodes[i], source.center), 0} : source.mesh.vertices[cell.origin[i]];
        for (uint32_t i = 0; i < vertices.size(); ++i) vertices[i].id = i + 1;
        auto mesh = std::unique_ptr<PGMeshOpaque>(buildMeshFromSpecs(source.mesh.uuid, vertices.size() + 1, vertices, specs, &edges, true));
        carryLayers(*mesh);
        for (uint32_t twin : mesh->cornerTwin) if (twin == kInvalidIdx) throw Retry{};
        for (uint32_t e = 0; e < mesh->edges.size(); ++e) if (mesh->edgeCorners[e].size() != 2) throw Retry{};
        if (pg_mesh_validate(mesh.get(), nullptr) != PG_OK) throw Retry{};
        mesh->validated.store(true);
        return mesh.release();
    }
};

using Owned = std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)>;

struct Shattering {
    const Source source;
    std::vector<PGVec3d> seeds;
    uint32_t insideSlot;
    std::atomic<bool>& isCancelled;
    struct Piece { std::unique_ptr<Cell> cell; std::vector<Owned> parts; int attempt = 0; };
    std::vector<Piece> pieces;

    static constexpr int kAttempts = 8;

    Shattering(const PGMeshOpaque& mesh, const PGVec3d* points, size_t count, uint32_t slot, std::atomic<bool>& isCancelled)
        : source(mesh), insideSlot(slot), isCancelled(isCancelled), pieces(count) {
        for (size_t i = 0; i < count; ++i) {
            seeds.push_back(sub(points[i], source.center));
            if (!isFinite(seeds[i])) throw Refusal{PG_ERR_NONFINITE, "A piece has no valid place. Try again."};
            for (size_t j = 0; j < i; ++j)
                if (dist(seeds[i], seeds[j]) < 1e-6 * source.size) throw Refusal{PG_ERR_INVALID_ARGUMENT, "Two pieces have the same middle. Use another number of pieces or another seed."};
        }
    }

    void check() const { if (isCancelled) throw Cancelled{}; }

    std::vector<Plane> planes(uint32_t i, int attempt) const {
        std::vector<Plane> list;
        uint64_t state = 0x9e3779b97f4a7c15ULL * (uint64_t(i) * 16 + attempt + 1);
        auto random = [&] {
            state ^= state >> 12; state ^= state << 25; state ^= state >> 27;
            return double((state * 2685821657736338717ULL) >> 11) / 4503599627370496.0 - 1;
        };
        // It has to move a plane well past the tolerance, or a small mesh would meet the same coincidence again.
        const double amount = attempt ? std::max(1e-7, 10 * source.tolerance / source.size) * (1 + attempt * attempt) : 0;
        for (uint32_t j = 0; j < seeds.size(); ++j) {
            if (j == i) continue;
            auto normal = normalize(sub(seeds[j], seeds[i]), 0);
            const auto middle = mul(add(seeds[i], seeds[j]), 0.5);
            if (attempt) normal = normalize(add(normal, mul({random(), random(), random()}, amount)));
            list.push_back({normal, dot(normal, middle) + (attempt ? amount * source.size * random() : 0), j});
        }
        std::sort(list.begin(), list.end(), [&](const Plane& a, const Plane& b) {
            const double x = distSq(seeds[a.seed], seeds[i]), y = distSq(seeds[b.seed], seeds[i]);
            return x == y ? a.seed < b.seed : x < y;
        });
        return list;
    }

    std::unique_ptr<Cell> makeCell(uint32_t i, int attempt) {
        auto cell = std::make_unique<Cell>(source);
        cell->cut(planes(i, attempt), seeds[i], [this] { check(); });
        cell->finish(attempt >= kAttempts / 2);
        return cell;
    }

    template<class Work> void forEach(const Work& work) {
        std::vector<std::exception_ptr> errors(pieces.size());
        struct Context { const Work& work; std::vector<std::exception_ptr>& errors; std::atomic<bool>& isCancelled; } context{work, errors, isCancelled};
        dispatch_apply_f(pieces.size(), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &context, [](void* raw, size_t i) noexcept {
            auto& c = *static_cast<Context*>(raw);
            if (c.isCancelled) return;
            try { c.work(uint32_t(i)); } catch (...) { c.errors[i] = std::current_exception(); }
        });
        if (isCancelled) throw Cancelled{};
        for (const auto& error : errors) if (error) std::rethrow_exception(error);
    }

    [[noreturn]] static void giveUp() {
        throw Refusal{PG_ERR_UNSUPPORTED_OPERATION, "This mesh passes through itself, so its pieces cannot be closed. Rebuild it as one volume with Remesh, then shatter it."};
    }

    void cut() {
        forEach([this](uint32_t i) {
            for (int attempt = 0; attempt < kAttempts; ++attempt) {
                try {
                    check();
                    pieces[i].cell = makeCell(i, attempt);
                    pieces[i].attempt = attempt;
                    return;
                } catch (const Retry&) {}
            }
            giveUp();
        });
        double sum = 0;
        for (const auto& piece : pieces) for (double v : piece.cell->volumes) sum += v;
        if (!(std::abs(sum - source.volume) <= 1e-4 * source.volume)) giveUp();
    }

    // Loose parts of a cell become pieces of their own, apart from crumbs and those over the limit.
    std::vector<std::vector<uint32_t>> choosePieces(size_t most) const {
        std::vector<std::vector<uint32_t>> groups(pieces.size());
        struct Extra { double volume; uint32_t cell, part; };
        std::vector<Extra> extras;
        size_t count = 0;
        for (uint32_t i = 0; i < pieces.size(); ++i) {
            const auto& volumes = pieces[i].cell->volumes;
            groups[i].assign(volumes.size(), 0);
            if (volumes.empty()) continue;
            ++count;
            const uint32_t main = uint32_t(std::max_element(volumes.begin(), volumes.end()) - volumes.begin());
            for (uint32_t p = 0; p < volumes.size(); ++p) if (p != main && volumes[p] > 0.01 * source.volume / pieces.size()) extras.push_back({volumes[p], i, p});
        }
        std::sort(extras.begin(), extras.end(), [](const Extra& a, const Extra& b) {
            return a.volume != b.volume ? a.volume > b.volume : a.cell != b.cell ? a.cell < b.cell : a.part < b.part;
        });
        if (extras.size() > most - count) extras.resize(most - count);
        std::vector<uint32_t> next(pieces.size(), 1);
        for (const auto& e : extras) groups[e.cell][e.part] = next[e.cell]++;
        return groups;
    }

    void build(const std::vector<std::vector<uint32_t>>& groups) {
        forEach([&](uint32_t i) {
            auto& piece = pieces[i];
            if (piece.cell->volumes.empty()) return;
            const uint32_t count = *std::max_element(groups[i].begin(), groups[i].end()) + 1;
            const size_t parts = groups[i].size();
            for (int attempt = piece.attempt;;) {
                try {
                    check();
                    if (attempt != piece.attempt) {
                        auto again = makeCell(i, attempt);
                        // The parts have to be the same ones, or the choice above means something else.
                        if (again->volumes.size() != parts) throw Retry{};
                        piece.cell = std::move(again);
                    }
                    std::vector<Owned> made;
                    for (uint32_t g = 0; g < count; ++g) {
                        std::vector<uint8_t> takes(parts);
                        for (size_t p = 0; p < parts; ++p) takes[p] = groups[i][p] == g;
                        Builder builder{source, *piece.cell, insideSlot};
                        made.emplace_back(builder.build(takes), pg_mesh_release);
                    }
                    piece.parts = std::move(made);
                    return;
                } catch (const Retry&) {
                    if (++attempt >= kAttempts) giveUp();
                }
            }
        });
    }

    // The two sides of a break are found by where they are and how large.
    std::vector<PGShatterBond> bonds(const std::vector<std::vector<uint32_t>>& groups, const std::vector<uint32_t>& first) const {
        std::map<std::pair<uint32_t, uint32_t>, double> areas;
        for (uint32_t i = 0; i < pieces.size(); ++i) for (const auto& touch : pieces[i].cell->touches) {
            if (touch.seed < i) continue;
            const Cell::Touch* best = nullptr;
            double least = INFINITY;
            for (const auto& other : pieces[touch.seed].cell->touches) if (other.seed == i) {
                const double error = distSq(touch.center, other.center) + std::abs(touch.area - other.area);
                if (error < least) { least = error; best = &other; }
            }
            if (!best) continue;
            const uint32_t a = first[i] + groups[i][touch.part], b = first[touch.seed] + groups[touch.seed][best->part];
            areas[{a, b}] += std::min(touch.area, best->area);
        }
        std::vector<PGShatterBond> list;
        for (const auto& [pair, area] : areas) if (area > 1e-10 * source.size * source.size) list.push_back({pair.first, pair.second, area});
        return list;
    }
};

// One request. The caller and the worker share it, so that a cancelled caller can leave while the worker winds down.
struct Job {
    const Owned mesh;
    const std::vector<PGVec3d> seeds;
    const uint32_t insideSlot;
    std::atomic<bool> isCancelled{false};
    const dispatch_semaphore_t done = dispatch_semaphore_create(0);
    std::vector<Owned> pieces;
    std::vector<PGShatterBond> bonds;
    std::exception_ptr error;

    Job(PGMeshRef mesh, const PGVec3d* seeds, size_t count, uint32_t slot)
        : mesh((pg_mesh_retain(mesh), mesh), pg_mesh_release), seeds(seeds, seeds + count), insideSlot(slot) {}
    ~Job() { dispatch_release(done); }

    void run() noexcept {
        try {
            size_t triangles = 0;
            for (const auto& f : mesh->faces) triangles += std::max(f.cornerCount, 2u) - 2;
            if (triangles > 200000) throw Refusal{PG_ERR_LIMIT_EXCEEDED, "This mesh has more than 200,000 triangles. Simplify it with Decimate, then shatter it."};
            if (!mesh->validated.load() && pg_mesh_validate(mesh.get(), nullptr) != PG_OK)
                throw Refusal{PG_ERR_TOPOLOGY_INVARIANT, "This mesh has broken faces. Use Auto-Repair Mesh, then shatter it."};
            if (isCancelled) throw Cancelled{};
            Shattering work(*mesh, seeds.data(), seeds.size(), insideSlot, isCancelled);
            work.cut();
            const auto groups = work.choosePieces(500);
            work.build(groups);
            std::vector<uint32_t> first;
            uint32_t total = 0;
            for (const auto& piece : work.pieces) { first.push_back(total); total += uint32_t(piece.parts.size()); }
            if (total < 2) throw Refusal{PG_ERR_EMPTY_RESULT, "The mesh stayed in one piece. Use more pieces or another seed."};
            bonds = work.bonds(groups, first);
            for (auto& piece : work.pieces) for (auto& part : piece.parts) pieces.push_back(std::move(part));
        } catch (...) {
            error = std::current_exception();
        }
    }
};

} // namespace

PGStatus pg_mesh_shatter(PGMeshRef mesh, const PGVec3d* seeds, size_t count, uint32_t insideSlot, bool (*keepGoing)(void* context),
                         void* context, PGShatterPieceList* outPieces, PGShatterBondList* outBonds, PGDiagnosticList* outDiagnostics) {
    if (outBonds) *outBonds = {nullptr, 0};
    if (outPieces) *outPieces = {nullptr, 0};
    if (!mesh || !seeds || !outPieces || !outBonds || count < 2 || count > 500) return PG_ERR_INVALID_ARGUMENT;
    auto refuse = [&](PGStatus code, const std::string& message) {
        DiagBuilder diagnostics;
        diagnostics.add(code, PG_DOMAIN_FACE, 0, message);
        diagnostics.flush(outDiagnostics);
        return code;
    };
    try {
        PGTraceSpan trace("Mesh.shatter");
        if (mesh->readOnlyPreview) return refuse(PG_ERR_INVALID_ARGUMENT, "A preview cannot be shattered.");
        const auto job = std::make_shared<Job>(mesh, seeds, count, insideSlot);
        dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), new std::shared_ptr<Job>(job), [](void* raw) {
            const std::unique_ptr<std::shared_ptr<Job>> job(static_cast<std::shared_ptr<Job>*>(raw));
            (*job)->run();
            dispatch_semaphore_signal((*job)->done);
        });
        while (dispatch_semaphore_wait(job->done, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC)) != 0) {
            if (!keepGoing || keepGoing(context)) continue;
            job->isCancelled = true;
            throw Cancelled{};
        }
        if (job->error) std::rethrow_exception(job->error);
        const auto& bonds = job->bonds;
        outPieces->items = cAlloc<PGMeshRef>(job->pieces.size());
        outBonds->items = cAlloc<PGShatterBond>(bonds.size());
        if (!outPieces->items || (!bonds.empty() && !outBonds->items)) {
            pg_shatter_pieces_free(outPieces);
            pg_shatter_bonds_free(outBonds);
            return PG_ERR_OUT_OF_MEMORY;
        }
        for (auto& piece : job->pieces) outPieces->items[outPieces->count++] = piece.release();
        std::copy(bonds.begin(), bonds.end(), outBonds->items);
        outBonds->count = bonds.size();
        return PG_OK;
    } catch (const Cancelled&) {
        return refuse(PG_ERR_CANCELLED, "Shattering was cancelled.");
    } catch (const Refusal& e) {
        return refuse(e.code, e.message);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

void pg_shatter_pieces_free(PGShatterPieceList* pieces) {
    if (!pieces) return;
    for (size_t i = 0; i < pieces->count; ++i) pg_mesh_release(pieces->items[i]);
    std::free(pieces->items);
    *pieces = {nullptr, 0};
}

void pg_shatter_bonds_free(PGShatterBondList* bonds) {
    if (!bonds) return;
    std::free(bonds->items);
    *bonds = {nullptr, 0};
}
