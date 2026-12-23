#include "pg_corner_blend.hpp"
#include <limits>

using namespace pg;

// Cut a drawn outline out of a closed triangle mesh, or fill it.
//
// Every wall is a plane through the eye and one side of the outline. All decisions
// come from the signs of a few determinants, shared by the faces next to each other,
// so neighbours always agree and no crack can open. A tiny random shear of the view
// removes exact coincidences. The finished mesh is still checked, and a failed
// attempt repeats with another shear before the command gives up.
namespace {

struct Refusal : std::runtime_error { using std::runtime_error::runtime_error; };
struct Retry : std::runtime_error { using std::runtime_error::runtime_error; };

using P2 = Vec2d;
double turn(const P2& a, const P2& b, const P2& c) { return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x); }

double areaOf(const std::vector<P2>& ring) {
    double sum = 0;
    for (size_t i = 0, j = ring.size() - 1; i < ring.size(); j = i++) sum += ring[j].x * ring[i].y - ring[i].x * ring[j].y;
    return 0.5 * sum;
}

bool crosses(const P2& a, const P2& b, const P2& c, const P2& d) {
    return (turn(a, b, c) > 0) != (turn(a, b, d) > 0) && (turn(c, d, a) > 0) != (turn(c, d, b) > 0);
}

bool contains(const std::vector<P2>& ring, const P2& p) {
    bool in = false;
    for (size_t i = 0, j = ring.size() - 1; i < ring.size(); j = i++)
        if ((ring[i].y > p.y) != (ring[j].y > p.y) && p.x < (ring[j].x - ring[i].x) * (p.y - ring[i].y) / (ring[j].y - ring[i].y) + ring[i].x) in = !in;
    return in;
}

// Triangles over a counterclockwise ring with clockwise holes. Every point is used. `at` gives the place of an index.
template<class At>
void fillPolygon(std::vector<uint32_t> ring, std::vector<std::vector<uint32_t>> holes, At at, std::vector<std::array<uint32_t, 3>>& out) {
    auto rightmost = [&](const std::vector<uint32_t>& h) {
        return size_t(std::max_element(h.begin(), h.end(), [&](uint32_t a, uint32_t b) { return at(a).x < at(b).x; }) - h.begin());
    };
    std::sort(holes.begin(), holes.end(), [&](const auto& a, const auto& b) { return at(a[rightmost(a)]).x > at(b[rightmost(b)]).x; });
    for (size_t h = 0; h < holes.size(); ++h) {
        const auto& hole = holes[h];
        const size_t start = rightmost(hole);
        const P2 from = at(hole[start]);
        std::vector<uint32_t> order(ring.size());
        for (uint32_t i = 0; i < order.size(); ++i) order[i] = i;
        std::sort(order.begin(), order.end(), [&](uint32_t a, uint32_t b) { return (at(ring[a]) - from).lengthSq() < (at(ring[b]) - from).lengthSq(); });
        auto clear = [&](uint32_t target) {
            const P2 to = at(ring[target]);
            // The bridge has to leave into the inside of the ring.
            const P2 before = at(ring[(target + ring.size() - 1) % ring.size()]), after = at(ring[(target + 1) % ring.size()]);
            const bool convex = turn(before, to, after) > 0;
            const bool left = turn(before, to, from) > 0, right = turn(to, after, from) > 0;
            if (convex ? !(left && right) : !(left || right)) return false;
            auto free = [&](const std::vector<uint32_t>& loop) {
                for (size_t i = 0, j = loop.size() - 1; i < loop.size(); j = i++) {
                    const uint32_t a = loop[j], b = loop[i];
                    if (a == ring[target] || b == ring[target] || a == hole[start] || b == hole[start]) continue;
                    if (crosses(from, to, at(a), at(b))) return false;
                }
                return true;
            };
            if (!free(ring)) return false;
            for (size_t k = h; k < holes.size(); ++k) if (!free(holes[k])) return false;
            return true;
        };
        const auto found = std::find_if(order.begin(), order.end(), clear);
        if (found == order.end()) throw Retry("bridge");
        std::vector<uint32_t> joined(ring.begin(), ring.begin() + *found + 1);
        for (size_t i = 0; i <= hole.size(); ++i) joined.push_back(hole[(start + i) % hole.size()]);
        joined.insert(joined.end(), ring.begin() + *found, ring.end());
        ring = std::move(joined);
    }

    double span = 0;
    for (uint32_t i : ring) span = std::max(span, (at(i) - at(ring[0])).lengthSq());
    const double tiny = 1e-13 * span;
    // How far an ear is from a sliver. The best ones go first, so that points on a straight side are used up from its ends.
    auto quality = [&](const P2& a, const P2& b, const P2& c) {
        const double area = turn(a, b, c);
        return area <= tiny ? 0.0 : area / ((b - a).lengthSq() + (c - b).lengthSq() + (a - c).lengthSq());
    };
    double wanted = 0.15;
    size_t since = 0, i = 0;
    while (ring.size() > 3) {
        const size_t n = ring.size();
        if (since > n) {
            if (wanted == 0) throw Retry("ears");
            wanted = wanted > 1e-7 ? wanted * 0.25 : 0;
            since = 0;
        }
        i %= n;
        const uint32_t ia = ring[(i + n - 1) % n], ib = ring[i], ic = ring[(i + 1) % n];
        const P2 a = at(ia), b = at(ib), c = at(ic);
        const double q = quality(a, b, c);
        bool ear = q > wanted;
        for (size_t k = 0; ear && k < n; ++k) {
            const uint32_t id = ring[k];
            if (id == ia || id == ib || id == ic) continue;
            const P2 p = at(id);
            if (turn(a, b, p) >= -tiny && turn(b, c, p) >= -tiny && turn(c, a, p) >= -tiny) ear = false;
        }
        if (!ear) { ++i; ++since; continue; }
        out.push_back({ia, ib, ic});
        ring.erase(ring.begin() + i);
        since = 0;
        // Step past the neighbour, so that a round shape is not cut into one fan.
        ++i;
    }
    if (ring.size() != 3 || quality(at(ring[0]), at(ring[1]), at(ring[2])) <= 0) throw Retry("last ear");
    out.push_back({ring[0], ring[1], ring[2]});
}

// Remove repeated points, and of an outline that crosses itself keep the larger loop.
std::vector<P2> cleanOutline(const double* xy, size_t count) {
    std::vector<P2> ring;
    for (size_t i = 0; i < count; ++i) {
        const P2 p{xy[2 * i], xy[2 * i + 1]};
        if (ring.empty() || (p - ring.back()).lengthSq() > 1e-10) ring.push_back(p);
    }
    while (ring.size() > 1 && (ring.front() - ring.back()).lengthSq() <= 1e-10) ring.pop_back();
    for (bool again = true; again && ring.size() > 3;) {
        again = false;
        for (size_t i = 0; i + 2 < ring.size() && !again; ++i) for (size_t j = i + 2; j < ring.size(); ++j) {
            const size_t next = (j + 1) % ring.size();
            if (next == i || !crosses(ring[i], ring[i + 1], ring[j], ring[next])) continue;
            const double a = turn(ring[j], ring[next], ring[i]), b = turn(ring[j], ring[next], ring[i + 1]);
            const P2 meet = ring[i] + (ring[i + 1] - ring[i]) * (a / (a - b));
            std::vector<P2> inner(ring.begin() + i + 1, ring.begin() + j + 1), outer(ring.begin(), ring.begin() + i + 1);
            inner.push_back(meet);
            outer.push_back(meet);
            outer.insert(outer.end(), ring.begin() + j + 1, ring.end());
            ring = std::abs(areaOf(inner)) > std::abs(areaOf(outer)) ? inner : outer;
            again = true;
            break;
        }
    }
    if (ring.size() < 3 || std::abs(areaOf(ring)) < 1e-8) throw Refusal("The outline is too small. Draw it around a larger part.");
    if (areaOf(ring) < 0) std::reverse(ring.begin(), ring.end());
    return ring;
}

struct Cancelled {};
struct KeepGoing {
    bool (*ask)(void);
    void operator()() const { if (ask && !ask()) throw Cancelled{}; }
};

struct Trimmer {
    struct Node {
        PGVertexRecord record;
        Sample sample;
        uint32_t face = 0; // a face of the source next to it
    };
    struct Spot { uint32_t node; Sample sample; };
    struct Crossing { uint32_t wall; double t; uint32_t node; };

    const PGMeshOpaque& src;
    std::vector<P2> outline;
    bool fill;
    uint32_t faceSet;
    PGVec3d rows[3]; // x, y and w of the clip position are linear in the point
    double shift[3];
    PGVec3d away{};  // direction from the viewer into the scene

    std::vector<PGVec3d> clip;
    std::vector<uint8_t> vertexInside;
    std::vector<Node> nodes;
    std::vector<std::vector<Crossing>> crossings; // by slot
    std::vector<uint32_t> edgeSlot;
    std::vector<FaceSpec> specs;
    std::vector<Sample> samples;
    struct CapEdge { uint32_t from, to; };
    std::vector<std::vector<CapEdge>> walls;
    struct Hit { double depth; uint32_t node; int side; uint32_t part; };
    std::vector<std::vector<Hit>> hits; // by corner of the outline
    double nearest = std::numeric_limits<double>::infinity(), farthest = -std::numeric_limits<double>::infinity();
    size_t removed = 0, kept = 0;

    Trimmer(const PGMeshOpaque& mesh, const PGMat4d& m, const double eye[4], std::vector<P2> ring, bool fill, uint32_t faceSet)
        : src(mesh), outline(std::move(ring)), fill(fill), faceSet(faceSet) {
        const int row[3] = {0, 1, 3};
        for (int i = 0; i < 3; ++i) {
            rows[i] = {m.m[row[i]], m.m[row[i] + 4], m.m[row[i] + 8]};
            shift[i] = m.m[row[i] + 12];
        }
        const PGVec3d e{eye[0], eye[1], eye[2]};
        const auto& b = src.cachedBounds;
        away = normalize(eye[3] != 0 ? sub(mul(add(b.min, b.max), 0.5), e) : neg(e));
        if (lengthSq(away) < 0.5) throw Refusal("This view cannot be used for trimming.");
    }

    PGVec3d project(const PGVec3d& p) const {
        return {dot(rows[0], p) + shift[0], dot(rows[1], p) + shift[1], dot(rows[2], p) + shift[2]};
    }
    PGVec3d corner(size_t j) const { return {outline[j].x, outline[j].y, 1}; }
    double depth(const PGVec3d& p) const { return dot(p, away); }

    void disturb(uint32_t attempt) {
        uint64_t state = 0x9e3779b97f4a7c15ULL * (attempt + 1);
        auto random = [&] {
            state ^= state >> 12; state ^= state << 25; state ^= state >> 27;
            return double((state * 2685821657736338717ULL) >> 11) / 9007199254740992.0 - 0.5;
        };
        const auto& b = src.cachedBounds;
        const double size = std::max(dist(b.min, b.max), 1e-12), amount = 2e-7 * double(1 + attempt * attempt);
        const auto middle = mul(add(b.min, b.max), 0.5);
        const double w = project(middle).z;
        for (int i = 0; i < 2; ++i) {
            const double strength = amount * w * (random() + (random() > 0 ? 0.75 : -0.75)) / size;
            rows[i] = add(rows[i], mul(away, strength));
            shift[i] -= strength * dot(away, middle);
        }
        for (auto& p : outline) { p.x += amount * random(); p.y += amount * random(); }
    }

    uint32_t vertexOf(uint32_t c) const { return src.cornerVert[c]; }

    uint32_t addNode(const PGVec3d& position, double mask, const Sample& sample, uint32_t face) {
        nodes.push_back({{0, position, float(mask)}, sample, face});
        return uint32_t(nodes.size() - 1);
    }

    // Nodes 0 to V-1 are the vertices of the source.
    void prepare() {
        const size_t n = src.vertices.size();
        clip.resize(n);
        vertexInside.assign(n, 0);
        double low[2] = {INFINITY, INFINITY}, high[2] = {-INFINITY, -INFINITY};
        for (const auto& p : outline) {
            low[0] = std::min(low[0], p.x); high[0] = std::max(high[0], p.x);
            low[1] = std::min(low[1], p.y); high[1] = std::max(high[1], p.y);
        }
        nodes.reserve(n);
        double most = 0;
        for (size_t i = 0; i < n; ++i) {
            const auto& v = src.vertices[i];
            clip[i] = project(v.position);
            most = std::max(most, clip[i].z);
            nodes.push_back({v, {}, 0});
        }
        for (size_t i = 0; i < n; ++i) {
            if (clip[i].z <= 1e-6 * most) throw Refusal("Part of the sculpt is behind the view. Move the view back and draw again.");
            const P2 p{clip[i].x / clip[i].z, clip[i].y / clip[i].z};
            if (p.x < low[0] || p.x > high[0] || p.y < low[1] || p.y > high[1]) continue;
            vertexInside[i] = contains(outline, p);
            if (vertexInside[i]) reach(src.vertices[i].position);
        }
        walls.resize(outline.size());
        hits.resize(outline.size());
        edgeSlot.assign(src.edges.size(), kInvalidIdx);

        // Where the edges of the mesh pass through the walls.
        const size_t count = outline.size();
        std::vector<PGVec3d> plane(count);
        for (size_t j = 0; j < count; ++j) plane[j] = cross(corner(j), corner((j + 1) % count));
        for (uint32_t e = 0; e < src.edges.size(); ++e) {
            const auto [a, b] = ends(e);
            const auto &ca = clip[a], &cb = clip[b];
            const double ax = ca.x / ca.z, ay = ca.y / ca.z, bx = cb.x / cb.z, by = cb.y / cb.z;
            const double x0 = std::min(ax, bx), x1 = std::max(ax, bx), y0 = std::min(ay, by), y1 = std::max(ay, by);
            if (x1 < low[0] || x0 > high[0] || y1 < low[1] || y0 > high[1]) continue;
            const auto line = cross(ca, cb);
            std::vector<Crossing> found;
            for (size_t j = 0; j < count; ++j) {
                const auto &p = outline[j], &q = outline[(j + 1) % count];
                if (std::max(p.x, q.x) < x0 || std::min(p.x, q.x) > x1 || std::max(p.y, q.y) < y0 || std::min(p.y, q.y) > y1) continue;
                const double da = dot(plane[j], ca), db = dot(plane[j], cb);
                if ((da > 0) == (db > 0)) continue;
                if ((dot(line, corner(j)) > 0) == (dot(line, corner((j + 1) % count)) > 0)) continue;
                const double t = da / (da - db);
                if (!(t > 1e-12 && t < 1 - 1e-12)) throw Retry("a wall passes through a point");
                const auto position = lerp(src.vertices[a].position, src.vertices[b].position, t);
                reach(position);
                found.push_back({uint32_t(j), t, addNode(position, std::lerp(double(src.vertices[a].mask), double(src.vertices[b].mask), t), {}, 0)});
            }
            if (found.empty()) continue;
            std::sort(found.begin(), found.end(), [](const auto& l, const auto& r) { return l.t < r.t; });
            edgeSlot[e] = uint32_t(crossings.size());
            crossings.push_back(std::move(found));
        }
    }
    void reach(const PGVec3d& p) { nearest = std::min(nearest, depth(p)); farthest = std::max(farthest, depth(p)); }
    std::pair<uint32_t, uint32_t> ends(uint32_t edge) const {
        return {src.vertIndex.at(src.edges[edge].v0), src.vertIndex.at(src.edges[edge].v1)};
    }

    void emit(const std::array<Spot, 3>& corners, const PGFaceRecord& from, bool whole, uint32_t fi) {
        FaceSpec spec;
        spec.id = whole ? from.id : 0;
        spec.materialSlot = from.materialSlot;
        spec.flags = from.flags;
        for (const auto& spot : corners) {
            const auto c = blend(src, spot.sample);
            spec.vertexIDs.push_back(spot.node);
            spec.uvs.push_back(c.uv);
            spec.splitNormals.push_back(c.splitNormal);
            spec.cornerFlags.push_back(c.flags);
            spec.cornerIDs.push_back(whole ? c.id : 0);
            samples.push_back(spot.sample);
            nodes[spot.node].sample = spot.sample;
            nodes[spot.node].face = fi;
        }
        specs.push_back(std::move(spec));
        ++kept;
    }

    void splitFaces(const std::vector<uint32_t>& part, const KeepGoing& check) {
        const size_t count = outline.size();
        struct Mark { uint32_t wall; Spot spot; };
        for (uint32_t fi = 0; fi < src.faces.size(); ++fi) {
            if (fi % 4096 == 0) check();
            const auto& f = src.faces[fi];
            const uint32_t c0 = f.cornerStart;
            const uint32_t v[3] = {vertexOf(c0), vertexOf(c0 + 1), vertexOf(c0 + 2)};
            const Spot own[3] = {{v[0], {{c0, 0, 0}, {1, 0, 0}}}, {v[1], {{c0 + 1, 0, 0}, {1, 0, 0}}}, {v[2], {{c0 + 2, 0, 0}, {1, 0, 0}}}};
            uint32_t edge[3];
            bool forward[3], cut = false;
            for (int k = 0; k < 3; ++k) {
                edge[k] = src.edgeIndex.at(src.corners[c0 + k].edgeID);
                forward[k] = ends(edge[k]).first == v[k];
                cut = cut || edgeSlot[edge[k]] != kInvalidIdx;
            }
            // Corners of the outline seen in front of or behind this face.
            const auto &a = clip[v[0]], &b = clip[v[1]], &c = clip[v[2]];
            const double facing = dot(cross(a, b), c);
            const int side = facing > 0 ? 1 : -1;
            std::vector<std::pair<uint32_t, Spot>> inside;
            const double x0 = std::min({a.x / a.z, b.x / b.z, c.x / c.z}), x1 = std::max({a.x / a.z, b.x / b.z, c.x / c.z});
            const double y0 = std::min({a.y / a.z, b.y / b.z, c.y / c.z}), y1 = std::max({a.y / a.z, b.y / b.z, c.y / c.z});
            PGVec3d lines[3];
            for (int k = 0; k < 3; ++k) {
                const auto [p, q] = ends(edge[k]);
                lines[k] = cross(clip[p], clip[q]);
            }
            for (uint32_t j = 0; j < count; ++j) {
                if (outline[j].x < x0 || outline[j].x > x1 || outline[j].y < y0 || outline[j].y > y1) continue;
                double w[3];
                bool all = true;
                for (int k = 0; k < 3 && all; ++k) {
                    w[(k + 2) % 3] = dot(lines[k], corner(j)) * (forward[k] ? side : -side);
                    all = w[(k + 2) % 3] > 0;
                }
                if (!all) continue;
                const double sum = w[0] + w[1] + w[2];
                Sample sample{{c0, c0 + 1, c0 + 2}, {w[0] / sum, w[1] / sum, w[2] / sum}};
                PGVec3d position{0, 0, 0};
                double mask = 0;
                for (int k = 0; k < 3; ++k) {
                    position = add(position, mul(src.vertices[v[k]].position, sample.weight[k]));
                    mask += src.vertices[v[k]].mask * sample.weight[k];
                }
                reach(position);
                const uint32_t node = addNode(position, mask, sample, fi);
                inside.push_back({j, {node, sample}});
                hits[j].push_back({depth(position), node, side, part[v[0]]});
            }
            if (!cut && inside.empty()) {
                if (vertexInside[v[0]] != vertexInside[v[1]] || vertexInside[v[0]] != vertexInside[v[2]]) throw Retry("sides differ");
                if (vertexInside[v[0]]) ++removed;
                else emit({own[0], own[1], own[2]}, f, true, fi);
                continue;
            }
            ++removed;

            // The outline of the face with every crossing on it, and where walls enter and leave.
            std::vector<Spot> ring;
            std::vector<std::pair<uint32_t, Spot>> entries, exits;
            for (int k = 0; k < 3; ++k) {
                ring.push_back(own[k]);
                if (edgeSlot[edge[k]] == kInvalidIdx) continue;
                const auto& list = crossings[edgeSlot[edge[k]]];
                for (size_t i = 0; i < list.size(); ++i) {
                    const auto& x = list[forward[k] ? i : list.size() - 1 - i];
                    const double t = forward[k] ? x.t : 1 - x.t;
                    const uint32_t from = c0 + k, to = c0 + (k + 1) % 3;
                    const Spot spot{x.node, {{from, to, 0}, {1 - t, t, 0}}};
                    ring.push_back(spot);
                    const bool startsInside = dot(lines[k], corner(x.wall)) * (forward[k] ? side : -side) > 0;
                    (startsInside ? exits : entries).push_back({x.wall, spot});
                }
            }
            auto find = [](const std::vector<std::pair<uint32_t, Spot>>& list, uint32_t key) -> const Spot* {
                const Spot* found = nullptr;
                for (const auto& [k, spot] : list) if (k == key) {
                    if (found) throw Retry("double crossing");
                    found = &spot;
                }
                return found;
            };
            if (entries.size() != exits.size()) throw Retry("open path");

            struct Path { std::vector<Mark> marks; };
            std::vector<Path> paths;
            size_t used = 0;
            for (const auto& [wall, spot] : entries) {
                Path path;
                path.marks.push_back({wall, spot});
                for (uint32_t j = wall;;) {
                    if (const auto* exit = find(exits, j)) { path.marks.push_back({j, *exit}); break; }
                    j = uint32_t((j + 1) % count);
                    const auto* at = find(inside, j);
                    if (!at || ++used > inside.size()) throw Retry("lost path");
                    path.marks.push_back({j, *at});
                }
                paths.push_back(std::move(path));
            }

            // Lay the face flat.
            const auto &p0 = src.vertices[v[0]].position, &p1 = src.vertices[v[1]].position, &p2 = src.vertices[v[2]].position;
            const auto normal = normalize(cross(sub(p1, p0), sub(p2, p0))), u = normalize(sub(p1, p0)), w = cross(normal, u);
            std::unordered_map<uint32_t, Spot> spots;
            for (const auto& s : ring) spots[s.node] = s;
            for (const auto& [j, s] : inside) spots[s.node] = s;
            auto flat = [&](uint32_t node) { const auto d = sub(nodes[node].record.position, p0); return P2{dot(d, u), dot(d, w)}; };
            auto add = [&](const std::vector<uint32_t>& loop, std::vector<std::vector<uint32_t>> holes) {
                std::vector<std::array<uint32_t, 3>> triangles;
                fillPolygon(loop, std::move(holes), flat, triangles);
                for (const auto& t : triangles) emit({spots.at(t[0]), spots.at(t[1]), spots.at(t[2])}, f, false, fi);
            };
            std::vector<uint32_t> border;
            for (const auto& s : ring) border.push_back(s.node);

            if (paths.empty()) {
                // The whole outline lies in this face.
                if (inside.size() != count) throw Retry("part of the outline");
                std::vector<uint32_t> hole(count);
                for (const auto& [j, s] : inside) hole[j] = s.node;
                for (uint32_t j = 0; j < count; ++j) {
                    const uint32_t from = hole[j], to = hole[(j + 1) % count];
                    // The kept part runs along the outline backwards when the face points at the viewer.
                    walls[j].push_back(side > 0 ? CapEdge{from, to} : CapEdge{to, from});
                }
                if (side > 0) std::reverse(hole.begin(), hole.end());
                add(border, {hole});
                continue;
            }
            if (used != inside.size()) throw Retry("unused corner");
            std::vector<std::pair<std::vector<uint32_t>, bool>> pieces{{border, true}};
            for (const auto& path : paths) {
                const uint32_t in = path.marks.front().spot.node, out = path.marks.back().spot.node;
                auto piece = std::find_if(pieces.begin(), pieces.end(), [&](const auto& p) {
                    return std::count(p.first.begin(), p.first.end(), in) == 1 && std::count(p.first.begin(), p.first.end(), out) == 1;
                });
                if (piece == pieces.end()) throw Retry("crossed paths");
                const auto loop = piece->first;
                const size_t n = loop.size(), i = std::find(loop.begin(), loop.end(), in) - loop.begin(), o = std::find(loop.begin(), loop.end(), out) - loop.begin();
                std::vector<uint32_t> along, against;
                for (const auto& m : path.marks) along.push_back(m.spot.node);
                for (size_t k = (o + 1) % n; k != i; k = (k + 1) % n) along.push_back(loop[k]);
                for (size_t k = i; k != o; k = (k + 1) % n) against.push_back(loop[k]);
                for (size_t k = path.marks.size(); k-- > 1;) against.push_back(path.marks[k].spot.node);
                // The inside of the outline is to its left on the screen.
                const bool alongKept = side < 0;
                *piece = {along, alongKept};
                pieces.push_back({against, !alongKept});
                for (size_t k = 0; k + 1 < path.marks.size(); ++k) {
                    const uint32_t from = path.marks[k].spot.node, to = path.marks[k + 1].spot.node;
                    walls[path.marks[k].wall].push_back(alongKept ? CapEdge{to, from} : CapEdge{from, to});
                }
            }
            for (const auto& [loop, keep] : pieces) if (keep) add(loop, {});
        }
    }

    PGVec3d onRay(size_t j, double at) const {
        // Where the sight line through a corner of the outline reaches a depth.
        const PGVec3d a = sub(rows[0], mul(rows[2], outline[j].x)), b = sub(rows[1], mul(rows[2], outline[j].y));
        const double x = outline[j].x * shift[2] - shift[0], y = outline[j].y * shift[2] - shift[1];
        const double det = dot(a, cross(b, away));
        if (!(std::abs(det) > 1e-300)) throw Refusal("This view cannot be used for trimming.");
        return mul(add(add(mul(cross(b, away), x), mul(cross(away, a), y)), mul(cross(a, b), at)), 1 / det);
    }

    void capWalls() {
        const size_t count = outline.size();
        std::vector<uint32_t> front(count), back(count);
        std::vector<std::vector<std::pair<uint32_t, uint32_t>>> posts(count); // solid pieces of each sight line
        if (fill) {
            const auto& b = src.cachedBounds;
            const double margin = std::max(0.01 * (farthest - nearest), 1e-3 * dist(b.min, b.max));
            for (size_t j = 0; j < count; ++j) {
                front[j] = addNode(onRay(j, nearest - margin), 0, {}, 0);
                back[j] = addNode(onRay(j, farthest + margin), 0, {}, 0);
                if (project(nodes[front[j]].record.position).z <= 0) throw Refusal("The filled part would reach behind the view. Move the view back and draw again.");
            }
        }
        for (size_t j = 0; j < count; ++j) {
            auto& list = hits[j];
            std::sort(list.begin(), list.end(), [](const auto& a, const auto& b) { return a.depth < b.depth; });
            std::unordered_map<uint32_t, std::vector<Hit>> open;
            std::unordered_map<uint32_t, int> first;
            size_t within = 0;
            uint32_t last = front[j];
            for (const auto& hit : list) {
                auto& stack = open[hit.part];
                if (!first.count(hit.part)) first[hit.part] = hit.side;
                if (hit.side == first[hit.part]) {
                    if (fill && within) throw Refusal("Parts of this sculpt overlap here. Rebuild it as one volume with Remesh, then fill.");
                    if (fill) posts[j].push_back({last, hit.node});
                    stack.push_back(hit);
                    ++within;
                } else {
                    if (stack.empty()) throw Retry("inside out");
                    if (!fill) posts[j].push_back({stack.back().node, hit.node});
                    last = hit.node;
                    stack.pop_back();
                    --within;
                }
            }
            if (within) throw Retry("open sight line");
            if (fill) posts[j].push_back({last, back[j]});
        }
        if (fill) {
            std::vector<PGVec3d> points;
            for (uint32_t n : front) points.push_back(nodes[n].record.position);
            const bool ahead = dot(computeNewellNormal(points), away) < 0;
            for (size_t j = 0; j < count; ++j) {
                const size_t k = (j + 1) % count;
                walls[j].push_back(ahead ? CapEdge{front[k], front[j]} : CapEdge{front[j], front[k]});
                walls[j].push_back(ahead ? CapEdge{back[j], back[k]} : CapEdge{back[k], back[j]});
            }
            auto far = back;
            if (ahead) std::reverse(far.begin(), far.end());
            else std::reverse(front.begin(), front.end());
            close({front}, neg(away));
            close({far}, away);
        }

        for (size_t j = 0; j < count; ++j) {
            if (walls[j].empty()) continue;
            std::unordered_map<uint32_t, uint32_t> next;
            std::unordered_set<uint32_t> entered;
            auto link = [&](uint32_t from, uint32_t to) {
                if (!next.emplace(from, to).second || !entered.insert(to).second) throw Retry("branching wall");
            };
            for (const auto& e : walls[j]) link(e.from, e.to);
            for (size_t k : {j, (j + 1) % count}) for (const auto& [p, q] : posts[k]) {
                if (entered.count(p) && !next.count(p)) link(p, q);
                else link(q, p);
            }
            std::vector<std::vector<uint32_t>> loops;
            while (!next.empty()) {
                std::vector<uint32_t> loop{next.begin()->first};
                for (;;) {
                    auto it = next.find(loop.back());
                    if (it == next.end()) throw Retry("open wall");
                    const uint32_t to = it->second;
                    next.erase(it);
                    if (to == loop.front()) break;
                    loop.push_back(to);
                }
                if (loop.size() < 3) throw Retry("thin wall");
                loops.push_back(std::move(loop));
            }
            // The wall contains the sight lines, so its normal does not depend on the depth.
            const auto plane = cross(corner(j), corner((j + 1) % count));
            const auto normal = normalize(add(add(mul(rows[0], plane.x), mul(rows[1], plane.y)), mul(rows[2], plane.z)));
            close(loops, normal);
        }
    }

    // Close flat loops. The larger area tells which way the surface looks.
    void close(const std::vector<std::vector<uint32_t>>& loops, PGVec3d normal) {
        PGVec3d u = normalize(cross(std::abs(normal.x) < 0.6 ? PGVec3d{1, 0, 0} : PGVec3d{0, 1, 0}, normal)), w = cross(normal, u);
        const auto origin = nodes[loops[0][0]].record.position;
        auto flat = [&](uint32_t node) { const auto d = sub(nodes[node].record.position, origin); return P2{dot(d, u), dot(d, w)}; };
        std::vector<std::vector<P2>> rings;
        std::vector<double> area;
        double sum = 0;
        for (const auto& loop : loops) {
            rings.emplace_back();
            for (uint32_t n : loop) rings.back().push_back(flat(n));
            area.push_back(areaOf(rings.back()));
            sum += area.back();
        }
        if (sum < 0) {
            u = neg(u);
            for (size_t i = 0; i < rings.size(); ++i) {
                for (auto& p : rings[i]) p.x = -p.x;
                area[i] = -area[i];
            }
        }
        std::vector<std::vector<std::vector<uint32_t>>> holes(loops.size());
        for (size_t i = 0; i < loops.size(); ++i) if (area[i] <= 0) {
            size_t best = loops.size();
            for (size_t k = 0; k < loops.size(); ++k)
                if (area[k] > 0 && contains(rings[k], rings[i][0]) && (best == loops.size() || area[k] < area[best])) best = k;
            if (best == loops.size()) throw Retry("hole without a border");
            holes[best].push_back(loops[i]);
        }
        for (size_t i = 0; i < loops.size(); ++i) if (area[i] > 0) {
            std::vector<std::array<uint32_t, 3>> triangles;
            fillPolygon(loops[i], holes[i], flat, triangles);
            const auto& from = src.faces[nodes[loops[i][0]].face];
            for (const auto& t : triangles) {
                FaceSpec spec;
                spec.materialSlot = from.materialSlot;
                spec.flags = faceSet << PG_FACE_SET_SHIFT;
                for (uint32_t n : t) {
                    const auto c = blend(src, nodes[n].sample);
                    spec.vertexIDs.push_back(n);
                    spec.uvs.push_back(c.uv);
                    spec.cornerFlags.push_back(PG_CORNER_UNMAPPED_UV);
                    samples.push_back(nodes[n].sample);
                }
                specs.push_back(std::move(spec));
            }
        }
    }

    PGMeshOpaque* build(const uint8_t uuid[16]) {
        uint64_t nextID = src.nextID;
        std::vector<PGVertexRecord> vertices;
        vertices.reserve(nodes.size());
        for (auto& node : nodes) {
            if (!node.record.id) node.record.id = nextID++;
            vertices.push_back(node.record);
        }
        for (auto& spec : specs) for (auto& id : spec.vertexIDs) id = nodes[id].record.id;
        std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash> edges;
        edges.reserve(src.edges.size());
        for (uint32_t e = 0; e < src.edges.size(); ++e) {
            const auto& edge = src.edges[e];
            edges.emplace(EdgeKey(edge.v0, edge.v1), std::pair{edge.id, edge.flags});
            if (edgeSlot[e] == kInvalidIdx || !edge.flags) continue;
            uint64_t from = edge.v0;
            for (const auto& x : crossings[edgeSlot[e]]) {
                edges.emplace(EdgeKey(from, nodes[x.node].record.id), std::pair{uint64_t(0), edge.flags});
                from = nodes[x.node].record.id;
            }
            edges.emplace(EdgeKey(from, edge.v1), std::pair{uint64_t(0), edge.flags});
        }
        auto mesh = std::unique_ptr<PGMeshOpaque>(buildMeshFromSpecs(uuid, nextID, vertices, specs, &edges, true));
        carryLayers(src, *mesh, samples);
        for (uint32_t c = 0; c < mesh->corners.size(); ++c) if (mesh->cornerTwin[c] == kInvalidIdx) throw Retry("open edge");
        for (uint32_t e = 0; e < mesh->edges.size(); ++e) if (mesh->edgeCorners[e].size() != 2) throw Retry("shared edge");
        return mesh.release();
    }
};

std::vector<uint32_t> partsOf(const PGMeshOpaque& mesh) {
    std::vector<uint32_t> part(mesh.vertices.size());
    for (uint32_t i = 0; i < part.size(); ++i) part[i] = i;
    auto root = [&](uint32_t v) {
        while (part[v] != v) v = part[v] = part[part[v]];
        return v;
    };
    for (const auto& e : mesh.edges) part[root(mesh.vertIndex.at(e.v0))] = root(mesh.vertIndex.at(e.v1));
    for (uint32_t i = 0; i < part.size(); ++i) part[i] = root(i);
    return part;
}

PGMeshRef trimOnce(const PGMeshOpaque& mesh, const PGScreenOutline& outline, const PGMat4d& toClip, const double eye[4], bool fill, uint32_t faceSet,
                   const KeepGoing& check, bool& touched) {
    const auto ring = cleanOutline(outline.xy, outline.count);
    const auto part = partsOf(mesh);
    touched = true;
    for (uint32_t attempt = 0; attempt < 8; ++attempt) {
        try {
            Trimmer trim(mesh, toClip, eye, ring, fill, faceSet);
            trim.disturb(attempt);
            check();
            trim.prepare();
            trim.splitFaces(part, check);
            if (!trim.removed) { touched = false; return nullptr; }
            if (!trim.kept) throw Refusal(fill ? "The outline covers the whole sculpt. Draw across a part of it." : "This would cut away the whole sculpt. Draw around a part of it.");
            trim.capWalls();
            check();
            std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)> result(trim.build(mesh.uuid), pg_mesh_release);
            if (pg_mesh_validate(result.get(), nullptr) != PG_OK) throw Retry("invalid face");
            return result.release();
        } catch (const Retry&) {}
    }
    throw Refusal("This outline does not leave a closed surface here. Draw it a little differently, or rebuild the sculpt with Remesh first.");
}

} // namespace

PGStatus pg_mesh_trim_outline(PGMeshRef mesh, PGScreenOutline outline, bool fill, uint32_t faceSet, bool (*keepGoing)(void), PGMeshRef* outMesh, PGDiagnosticList* diagnostics) {
    if (outMesh) *outMesh = nullptr;
    if (!mesh || !outMesh || !outline.xy || faceSet > 0xFFFF || !isFinite(outline.toClip)) return PG_ERR_INVALID_ARGUMENT;
    PGMeshRef first = nullptr;
    const KeepGoing check{keepGoing};
    auto refuse = [&](PGStatus code, const std::string& message) {
        DiagBuilder db;
        db.add(code, PG_DOMAIN_FACE, 0, message);
        db.flush(diagnostics);
        pg_mesh_release(first);
        return code;
    };
    if (outline.count < 3 || outline.count > 512) return refuse(PG_ERR_INVALID_ARGUMENT, "The outline needs between 3 and 512 points.");
    for (size_t i = 0; i < outline.count * 2; ++i) if (!isFinite(outline.xy[i])) return refuse(PG_ERR_NONFINITE, "The outline has a point without a place.");
    if (mesh->readOnlyPreview) return refuse(PG_ERR_UNSUPPORTED_OPERATION, "A preview cannot be trimmed.");
    for (const auto& f : mesh->faces) {
        if (f.cornerCount != 3) return refuse(PG_ERR_UNSUPPORTED_OPERATION, "Trimming needs a triangle sculpt.");
        if (f.flags & PG_FACE_SCULPT_HIDDEN) return refuse(PG_ERR_UNSUPPORTED_OPERATION, "Part of the sculpt is hidden. Show all of it before trimming.");
    }
    try {
        for (uint32_t c = 0; c < mesh->corners.size(); ++c) if (mesh->cornerTwin[c] == kInvalidIdx)
            return refuse(PG_ERR_UNSUPPORTED_OPERATION, "The sculpt has open or shared borders. Close them before trimming.");
        bool touched = false, again = false;
        first = trimOnce(*mesh, outline, outline.toClip, outline.eye, fill, faceSet, check, touched);
        PGMeshRef result = first;
        if (outline.symmetryX) {
            PGMat4d mirrored = outline.toClip;
            for (int i = 0; i < 4; ++i) mirrored.m[i] = -mirrored.m[i];
            const double eye[4] = {-outline.eye[0], outline.eye[1], outline.eye[2], outline.eye[3]};
            result = trimOnce(first ? *first : *mesh, outline, mirrored, eye, fill, faceSet, check, again);
            if (!again) result = first;
        }
        if (!touched && !again) return refuse(PG_ERR_INVALID_ARGUMENT, "The outline does not touch the sculpt.");
        if (result != first) pg_mesh_release(first);
        first = nullptr;
        result->validated.store(true);
        *outMesh = result;
        return PG_OK;
    } catch (const Cancelled&) {
        return refuse(PG_ERR_CANCELLED, "Trimming was cancelled.");
    } catch (const Refusal& e) {
        return refuse(PG_ERR_UNSUPPORTED_OPERATION, e.what());
    } catch (const std::exception& e) {
        pg_mesh_release(first);
        return handleStdException(e, diagnostics);
    } catch (...) {
        pg_mesh_release(first);
        return handleUnknownException(diagnostics);
    }
}
