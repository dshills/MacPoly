#include "pg_rework.hpp"
#include "pg_reduce.h"
#include <queue>

// Fewer triangles by joining the two ends of the edge that matters least, again
// and again. The cost of an edge is how far the surface would move, measured
// with quadrics (Garland and Heckbert), plus what the result would lose in
// bending, texture and evenness. Positions are scaled to a bounding diagonal of 1.
using namespace pg;

namespace {

constexpr uint32_t kNone = UINT32_MAX;

struct Quadric {
    double a00 = 0, a01 = 0, a02 = 0, a11 = 0, a12 = 0, a22 = 0, b0 = 0, b1 = 0, b2 = 0, c = 0;

    void plane(const PGVec3d& n, const PGVec3d& at, double w) {
        const double d = -dot(n, at);
        a00 += w * n.x * n.x; a01 += w * n.x * n.y; a02 += w * n.x * n.z;
        a11 += w * n.y * n.y; a12 += w * n.y * n.z; a22 += w * n.z * n.z;
        b0 += w * n.x * d; b1 += w * n.y * d; b2 += w * n.z * d;
        c += w * d * d;
    }
    Quadric& operator+=(const Quadric& o) {
        a00 += o.a00; a01 += o.a01; a02 += o.a02; a11 += o.a11; a12 += o.a12; a22 += o.a22;
        b0 += o.b0; b1 += o.b1; b2 += o.b2; c += o.c;
        return *this;
    }
    double at(const PGVec3d& p) const {
        const double e = a00 * p.x * p.x + a11 * p.y * p.y + a22 * p.z * p.z + 2 * (a01 * p.x * p.y + a02 * p.x * p.z + a12 * p.y * p.z)
            + 2 * (b0 * p.x + b1 * p.y + b2 * p.z) + c;
        return std::max(0.0, e);
    }
    // The place with the least error. Where the surface is flat or straight, the closest such place to `near`.
    PGVec3d best(const PGVec3d& near) const {
        const double soft = 1e-3 * (a00 + a11 + a22) + 1e-300;
        const double m00 = a00 + soft, m11 = a11 + soft, m22 = a22 + soft;
        const double r0 = soft * near.x - b0, r1 = soft * near.y - b1, r2 = soft * near.z - b2;
        const double c00 = m11 * m22 - a12 * a12, c01 = a12 * a02 - a01 * m22, c02 = a01 * a12 - m11 * a02;
        const double det = m00 * c00 + a01 * c01 + a02 * c02;
        if (!(det > 0)) return near;
        const double c11 = m00 * m22 - a02 * a02, c12 = a01 * a02 - m00 * a12, c22 = m00 * m11 - a01 * a01;
        return {(c00 * r0 + c01 * r1 + c02 * r2) / det, (c01 * r0 + c11 * r1 + c12 * r2) / det, (c02 * r0 + c12 * r1 + c22 * r2) / det};
    }
};

// What an edge separates.
enum Line : uint8_t { kBorder = 1, kMaterial = 2, kSharp = 4, kSeam = 8 };
struct Mark { uint32_t flags = 0; uint8_t kinds = 0; };

template <class K> void blend(std::vector<std::pair<K, double>>& a, const std::vector<std::pair<K, double>>& b, double t, size_t most) {
    if (t <= 0) return;
    if (t >= 1) { a = b; return; }
    for (auto& x : a) x.second *= 1 - t;
    for (const auto& [key, w] : b) {
        auto it = std::find_if(a.begin(), a.end(), [k = key](const auto& x) { return x.first == k; });
        if (it != a.end()) it->second += t * w; else a.push_back({key, t * w});
    }
    if (a.size() <= most) return;
    std::sort(a.begin(), a.end(), [](const auto& x, const auto& y) { return x.second != y.second ? x.second > y.second : x.first < y.first; });
    a.resize(most);
    double sum = 0;
    for (const auto& x : a) sum += x.second;
    for (auto& x : a) x.second /= sum;
}

struct Reducer {
    struct Vertex {
        PGVec3d p;
        Quadric q;
        double area = 0;   // of the surface that came together here
        double worth = 1;  // more on and around small details
        double bending = 0; // what joining bones has cost so far
        float keep = 0;
        uint32_t version = 0, mirror = kNone;
        uint16_t lines[2] = {0, 0}; // marked edges, all of them and without UV seams
        bool alive = true, moved = false, border = false;
        std::vector<uint32_t> triangles;
        std::vector<std::pair<uint32_t, double>> from;
        std::vector<std::pair<uint32_t, double>> bones;
        bool locked() const { return keep >= 0.999f; }
    };
    struct Triangle {
        uint32_t v[3], w[3], face, part, region;
        PGVec3f facing; // at first
        bool alive = true, changed = false;
        int slot(uint32_t vertex) const { return v[0] == vertex ? 0 : v[1] == vertex ? 1 : v[2] == vertex ? 2 : -1; }
    };
    struct Join {
        double cost;
        uint32_t u, v, versionU, versionV;
        PGVec3d p;
        bool open; // could also end up at u or at v
        bool lone; // goes without its image on the other side
        double crease = 0; // how much creasing its price already covers
        bool operator>(const Join& o) const { return cost != o.cost ? cost > o.cost : u != o.u ? u > o.u : v > o.v; }
    };

    const PGMeshOpaque& src;
    const PGReduceOptions& options;
    PGReduceReport& report;
    std::vector<Vertex> verts;
    std::vector<Triangle> tris;
    std::vector<Mix> corners; // what each distinct corner is made of
    std::unordered_map<EdgeKey, Mark, EdgeKeyHash> marks;
    std::vector<uint32_t> partCount, regionCount; // triangles in each separate piece, and in each area of one material
    std::unordered_map<EdgeKey, std::array<uint32_t, 2>, EdgeKeyHash> sides;
    PGVec3d middle{};
    double scale = 1, plane = 0;
    int axis = -1;
    size_t live = 0;
    static constexpr double kLone = 0.02; // the price of left and right being cut into different triangles
    int stage = 0; // 0 keeps every line, 1 lets UV seams go, 2 also material borders and sharp edges
    std::vector<uint32_t> stamp;
    uint32_t tick = 0;

    Reducer(const PGMeshOpaque& mesh, const PGReduceOptions& o, PGReduceReport& r) : src(mesh), options(o), report(r) {}

    static double coordinate(const PGVec3d& p, int k) { return k == 0 ? p.x : k == 1 ? p.y : p.z; }
    PGVec3d reflected(PGVec3d p) const { (axis == 0 ? p.x : axis == 1 ? p.y : p.z) = 2 * plane - coordinate(p, axis); return p; }
    PGVec3d onPlane(PGVec3d p) const { (axis == 0 ? p.x : axis == 1 ? p.y : p.z) = plane; return p; }

    uint8_t kindsKept() const { return stage == 0 ? 15 : stage == 1 ? 7 : 1; }
    const Mark* mark(uint32_t a, uint32_t b) const { auto it = marks.find(EdgeKey(a, b)); return it == marks.end() ? nullptr : &it->second; }

    // MARK: Reading the mesh

    bool sameCorner(uint32_t a, uint32_t b) const {
        const auto &x = src.corners[a], &y = src.corners[b];
        if (std::abs(x.uv.x - y.uv.x) + std::abs(x.uv.y - y.uv.y) > 1e-6f) return false;
        if (!src.layers) return true;
        for (const auto& map : src.layers->uv.maps)
            if (map.data && std::abs(map.data->uv[a].x - map.data->uv[b].x) + std::abs(map.data->uv[a].y - map.data->uv[b].y) > 1e-6f) return false;
        for (const auto& map : src.layers->color.maps) if (map.data) {
            const auto &p = map.data->color[a], &q = map.data->color[b];
            if (std::abs(p.x - q.x) + std::abs(p.y - q.y) + std::abs(p.z - q.z) + std::abs(p.w - q.w) > 1e-4f) return false;
        }
        return true;
    }

    void read() {
        const auto box = src.cachedBounds;
        middle = mul(add(box.min, box.max), 0.5);
        const double size = dist(box.min, box.max);
        scale = size > 0 ? 1 / size : 1;
        verts.resize(src.vertices.size());
        stamp.assign(verts.size(), 0);
        for (uint32_t i = 0; i < verts.size(); ++i) {
            auto& v = verts[i];
            v.p = mul(sub(src.vertices[i].position, middle), scale);
            v.from = {{i, 1.0}};
            if (options.keep) v.keep = std::clamp(options.keep[i], 0.0f, 1.0f);
            if (options.bones && options.shares) {
                double sum = 0;
                for (int k = 0; k < 4; ++k) sum += std::max(0.0f, options.shares[4 * i + k]);
                for (int k = 0; k < 4 && sum > 0; ++k)
                    if (options.shares[4 * i + k] > 0) v.bones.push_back({options.bones[4 * i + k], options.shares[4 * i + k] / sum});
            }
        }
        if (options.symmetric) findMirror();
        readTriangles();
        findDetails();
        for (auto& t : tris) {
            const auto n = cross(sub(verts[t.v[1]].p, verts[t.v[0]].p), sub(verts[t.v[2]].p, verts[t.v[0]].p));
            const double twice = length(n);
            if (twice > 1e-18) t.facing = {float(n.x / twice), float(n.y / twice), float(n.z / twice)};
            if (twice > 1e-18) for (uint32_t v : t.v) {
                verts[v].q.plane(mul(n, 1 / twice), verts[t.v[0]].p, verts[v].worth * twice / 6);
                verts[v].area += verts[v].worth * twice / 6;
            }
        }
        readLines();
        sides.clear();
    }

    // Numbers that a point and its mirror image share, to cut both of two mirrored quads the same way.
    std::array<double, 3> evenKey(uint32_t v) const {
        auto p = verts[v].p;
        if (axis >= 0) (axis == 0 ? p.x : axis == 1 ? p.y : p.z) = std::abs(coordinate(p, axis) - plane);
        return {std::round(p.x * 1e6), std::round(p.y * 1e6), std::round(p.z * 1e6)};
    }

    void readTriangles() {
        std::vector<uint32_t> kind(src.corners.size(), kNone);
        for (uint32_t v = 0; v < verts.size(); ++v) {
            std::vector<std::pair<uint32_t, uint32_t>> known;
            for (uint32_t c : src.vertexCorners[v]) {
                for (const auto& [corner, id] : known) if (sameCorner(corner, c)) { kind[c] = id; break; }
                if (kind[c] != kNone) continue;
                kind[c] = uint32_t(corners.size());
                known.push_back({c, kind[c]});
                corners.push_back(Mix::of(c));
            }
        }
        std::vector<std::array<uint32_t, 3>> cut;
        for (uint32_t f = 0; f < src.faces.size(); ++f) {
            const auto& face = src.faces[f];
            const uint32_t start = face.cornerStart;
            const auto points = facePoints(src, f);
            const auto normal = computeNewellNormal(points);
            cut.clear();
            if (face.cornerCount == 4) {
                auto fits = [&](int a, int b, int c) { return dot(cross(sub(points[b], points[a]), sub(points[c], points[a])), normal) > 0; };
                const bool first = fits(0, 1, 2) && fits(0, 2, 3), second = fits(1, 2, 3) && fits(1, 3, 0);
                if (first && second) {
                    const double d0 = dist(points[0], points[2]), d1 = dist(points[1], points[3]);
                    auto v = [&](int k) { return evenKey(src.cornerVert[start + k]); };
                    const bool use = std::abs(d0 - d1) > 1e-5 * (d0 + d1) ? d0 < d1 : std::min(v(0), v(2)) <= std::min(v(1), v(3));
                    if (use) cut = {{0, 1, 2}, {0, 2, 3}}; else cut = {{1, 2, 3}, {1, 3, 0}};
                }
            }
            if (cut.empty()) triangulateFaceLocal(points, normal, cut);
            for (const auto& t : cut) {
                Triangle made{};
                for (int k = 0; k < 3; ++k) {
                    made.v[k] = src.cornerVert[start + t[k]];
                    made.w[k] = kind[start + t[k]];
                    verts[made.v[k]].triangles.push_back(uint32_t(tris.size()));
                }
                made.face = f;
                tris.push_back(made);
            }
        }
        live = tris.size();
        // Separate pieces.
        std::vector<uint32_t> root(verts.size());
        std::iota(root.begin(), root.end(), 0);
        auto find = [&](uint32_t v) { while (root[v] != v) v = root[v] = root[root[v]]; return v; };
        for (const auto& t : tris) { root[find(t.v[1])] = find(t.v[0]); root[find(t.v[2])] = find(t.v[0]); }
        std::unordered_map<uint32_t, uint32_t> number;
        for (auto& t : tris) {
            t.part = number.try_emplace(find(t.v[0]), uint32_t(number.size())).first->second;
            if (t.part >= partCount.size()) partCount.push_back(0);
            ++partCount[t.part];
        }
        report.parts = uint32_t(partCount.size());
        sides.reserve(tris.size() * 2);
        for (uint32_t i = 0; i < tris.size(); ++i) for (int k = 0; k < 3; ++k) {
            auto [it, fresh] = sides.try_emplace(EdgeKey(tris[i].v[k], tris[i].v[(k + 1) % 3]), std::array<uint32_t, 2>{i, kNone});
            if (!fresh) it->second[1] = i;
        }
    }

    // Eyes, lips and buttons are tiny, yet they are what people look at. They count for more,
    // and so does the surface right around them, which would otherwise swallow them.
    void findDetails() {
        std::vector<uint32_t> root(tris.size());
        std::iota(root.begin(), root.end(), 0);
        auto find = [&](uint32_t t) { while (root[t] != t) t = root[t] = root[root[t]]; return t; };
        for (const auto& [key, pair] : sides)
            if (pair[1] != kNone && src.faces[tris[pair[0]].face].materialSlot == src.faces[tris[pair[1]].face].materialSlot) root[find(pair[0])] = find(pair[1]);
        struct Region { PGVec3d center{0, 0, 0}; double area = 0, radius = 0; };
        std::vector<Region> regions;
        std::unordered_map<uint32_t, uint32_t> number;
        double total = 0;
        auto middleOf = [&](const Triangle& t) { return mul(add(add(verts[t.v[0]].p, verts[t.v[1]].p), verts[t.v[2]].p), 1.0 / 3); };
        for (uint32_t i = 0; i < tris.size(); ++i) {
            auto& t = tris[i];
            t.region = number.try_emplace(find(i), uint32_t(number.size())).first->second;
            if (t.region >= regions.size()) { regions.push_back({}); regionCount.push_back(0); }
            ++regionCount[t.region];
            const double area = length(cross(sub(verts[t.v[1]].p, verts[t.v[0]].p), sub(verts[t.v[2]].p, verts[t.v[0]].p))) / 2;
            regions[t.region].center = add(regions[t.region].center, mul(middleOf(t), area));
            regions[t.region].area += area;
            total += area;
        }
        if (regions.size() < 2) return;
        std::vector<uint32_t> small;
        for (uint32_t r = 0; r < regions.size(); ++r) if (regions[r].area > 0 && regions[r].area < 0.01 * total) {
            regions[r].center = mul(regions[r].center, 1 / regions[r].area);
            small.push_back(r);
        }
        if (small.empty() || small.size() > 200) return; // a heap of screws is no detail
        const double most = kDetailWorth * std::min(1.0, 24.0 / double(small.size()));
        auto worth = [&](uint32_t r) { return most * std::min(8.0, std::sqrt(0.01 * total / regions[r].area)); };
        for (const auto& t : tris) for (uint32_t v : t.v) regions[t.region].radius = std::max(regions[t.region].radius, dist(verts[v].p, regions[t.region].center));
        for (auto& v : verts) for (uint32_t r : small) {
            const double away = dist(v.p, regions[r].center) / regions[r].radius;
            if (away < 2.5) v.worth = std::max(v.worth, 1 + worth(r) * std::min(1.0, (2.5 - away) / 1.3));
        }
    }
    static constexpr double kDetailWorth = 4;

    void readLines() {
        for (const auto& [key, pair] : sides) {
            const uint32_t a = uint32_t(key.a), b = uint32_t(key.b);
            const auto &first = tris[pair[0]];
            Mark mark;
            if (pair[1] == kNone) {
                mark.kinds |= kBorder;
                verts[a].border = verts[b].border = true;
            } else {
                const auto& second = tris[pair[1]];
                if (first.face == second.face) continue; // a diagonal
                if (src.faces[first.face].materialSlot != src.faces[second.face].materialSlot) mark.kinds |= kMaterial;
                if (first.w[first.slot(a)] != second.w[second.slot(a)] || first.w[first.slot(b)] != second.w[second.slot(b)]) mark.kinds |= kSeam;
            }
            marks.emplace(key, mark);
        }
        for (const auto& edge : src.edges) {
            const auto a = src.vertIndex.find(edge.v0), b = src.vertIndex.find(edge.v1);
            auto it = marks.find(EdgeKey(a->second, b->second));
            if (it == marks.end()) continue;
            it->second.flags = edge.flags;
            if (edge.flags & PG_EDGE_SEAM) it->second.kinds |= kSeam;
            if ((edge.flags & PG_EDGE_SHARP) || creaseWeight(edge.flags) > 0 || bevelWeight(edge.flags) > 0) it->second.kinds |= kSharp;
        }
        for (auto it = marks.begin(); it != marks.end();) it = it->second.kinds || it->second.flags ? std::next(it) : marks.erase(it);
        // A line keeps its course: planes through it, upright on the surface.
        for (const auto& [key, mark] : marks) {
            if (!mark.kinds) continue;
            const auto& pair = sides.at(key);
            const uint32_t a = uint32_t(key.a), b = uint32_t(key.b);
            const auto along = sub(verts[b].p, verts[a].p);
            const double strength = mark.kinds & kBorder ? 4 : mark.kinds & (kMaterial | kSharp) ? 1.5 : 0.5;
            for (uint32_t t : pair) {
                if (t == kNone) continue;
                const auto side = normalize(cross(along, normalOf(tris[t])));
                if (lengthSq(side) < 0.5) continue;
                for (uint32_t v : {a, b}) verts[v].q.plane(side, verts[a].p, strength * verts[v].worth * lengthSq(along));
            }
        }
        for (uint32_t v = 0; v < verts.size(); ++v) countLines(v);
    }

    PGVec3d normalOf(const Triangle& t) const { return normalize(cross(sub(verts[t.v[1]].p, verts[t.v[0]].p), sub(verts[t.v[2]].p, verts[t.v[0]].p))); }

    void countLines(uint32_t v) {
        auto& vertex = verts[v];
        vertex.lines[0] = vertex.lines[1] = 0;
        ++tick;
        for (uint32_t t : vertex.triangles) if (tris[t].alive) for (uint32_t w : tris[t].v) {
            if (w == v || stamp[w] == tick) continue;
            stamp[w] = tick;
            if (const auto* m = mark(v, w)) {
                vertex.lines[0] += (m->kinds & 15) != 0;
                vertex.lines[1] += (m->kinds & 7) != 0;
            }
        }
    }

    // MARK: Symmetry

    void findMirror() {
        const double cell = 5e-4, near = 1e-4;
        auto cellOf = [&](const PGVec3d& p) { return std::array<int64_t, 3>{int64_t(std::floor(p.x / cell)), int64_t(std::floor(p.y / cell)), int64_t(std::floor(p.z / cell))}; };
        struct Hash { size_t operator()(const std::array<int64_t, 3>& c) const { return size_t(c[0] * 73856093 ^ c[1] * 19349663 ^ c[2] * 83492791); } };
        std::unordered_map<std::array<int64_t, 3>, std::vector<uint32_t>, Hash> grid;
        grid.reserve(verts.size() * 2);
        for (uint32_t i = 0; i < verts.size(); ++i) grid[cellOf(verts[i].p)].push_back(i);
        std::vector<uint32_t> best;
        size_t most = 0;
        const PGVec3d origin = mul(sub(PGVec3d{0, 0, 0}, middle), scale);
        for (int k : {0, 2, 1}) for (double at : {0.0, coordinate(origin, k)}) {
            if (at != 0 && std::abs(at) < 1e-6) continue; // the same plane
            axis = k; plane = at;
            std::vector<uint32_t> found(verts.size(), kNone);
            size_t count = 0, apart = 0;
            for (uint32_t i = 0; i < verts.size(); ++i) {
                const auto want = reflected(verts[i].p);
                const auto low = cellOf(sub(want, {near, near, near})), high = cellOf(add(want, {near, near, near}));
                double nearest = near * near;
                for (int64_t x = low[0]; x <= high[0]; ++x) for (int64_t y = low[1]; y <= high[1]; ++y) for (int64_t z = low[2]; z <= high[2]; ++z) {
                    const auto it = grid.find({x, y, z});
                    if (it == grid.end()) continue;
                    for (uint32_t j : it->second) {
                        const double d = lengthSq(sub(verts[j].p, want));
                        if (d < nearest) { nearest = d; found[i] = j; }
                    }
                }
                count += found[i] != kNone;
                apart += found[i] != kNone && found[i] != i;
            }
            // Mirrored left and right comes first, then front and back.
            if (apart && count > most + verts.size() / 100) { most = count; best = std::move(found); report.symmetryAxis = uint32_t(k + 1); }
        }
        if (most * 10 < verts.size() * 8) { axis = -1; report.symmetryAxis = 0; return; }
        axis = int(report.symmetryAxis) - 1;
        // The loop leaves the last plane it tried, so work out the right one again from a pair.
        double sum = 0;
        size_t pairs = 0;
        for (uint32_t i = 0; i < verts.size(); ++i) if (best[i] != kNone) { sum += (coordinate(verts[i].p, axis) + coordinate(verts[best[i]].p, axis)) / 2; ++pairs; }
        plane = sum / double(pairs);
        for (uint32_t i = 0; i < verts.size(); ++i) {
            const uint32_t j = best[i];
            if (j != kNone && best[j] == i && std::abs(verts[i].keep - verts[j].keep) < 1e-3f) verts[i].mirror = j;
        }
    }

    // MARK: Choosing

    int linesAt(const Vertex& v) const { return stage == 0 ? v.lines[0] : stage == 1 ? v.lines[1] : 0; }

    // With bones, both sides have to be cut alike, or they would bend differently.
    static bool movesNothing(const Vertex& a, const Vertex& b, const PGVec3d& p) {
        if (!a.bones.empty() || !b.bones.empty()) return false;
        Quadric q = a.q;
        q += b.q;
        return q.at(p) <= 1e-9 * (a.area + b.area);
    }

    bool judge(uint32_t u, uint32_t v, Join& out, int place = 0) const { // place: 1 at u, 2 at v
        const auto &a = verts[u], &b = verts[v];
        if (u == v || !a.alive || !b.alive || (a.locked() && b.locked())) return false;
        const auto* m = mark(u, v);
        const bool line = m && (m->kinds & kindsKept()), border = m && (m->kinds & kBorder);
        if (a.border && b.border && !border) return false; // would pinch the surface
        const int la = linesAt(a), lb = linesAt(b);
        if (la && lb && !line) return false;
        const auto center = lerp(a.p, b.p, 0.5);
        Quadric q = a.q;
        q += b.q;
        // Which end has to stay where it is.
        bool holdA = a.locked() || (la && !lb) || (la && lb && la != 2 && lb == 2) || (a.border && !b.border);
        bool holdB = b.locked() || (lb && !la) || (la && lb && lb != 2 && la == 2) || (b.border && !a.border);
        const bool ends = la && lb && la != 2 && lb != 2;
        bool lone = false;
        const bool across = a.mirror == v, evenA = a.mirror == u, evenB = b.mirror == v;
        if (axis >= 0 && !across) {
            // A point in the middle, or one with a partner, stays. It gives way to a corner if the surface does not move.
            const auto stays = [&](bool first) {
                if ((first ? holdB : holdA) && movesNothing(a, b, first ? b.p : a.p)) lone = true;
                else (first ? holdA : holdB) = true;
            };
            if (evenA != evenB) stays(evenA);
            else if (stage == 0 && (a.mirror != kNone) != (b.mirror != kNone)) stays(a.mirror != kNone);
        }
        if (holdA && holdB) return false;
        PGVec3d p = center;
        if (holdA) p = a.p;
        else if (holdB) p = b.p;
        else if (place) p = place == 1 ? a.p : b.p;
        else if (across) {
            p = onPlane(q.best(onPlane(center)));
        } else {
            double least = std::numeric_limits<double>::infinity();
            const auto solved = q.best(center);
            const double reach = dist(a.p, b.p);
            for (const auto& option : {solved, center, a.p, b.p}) {
                if (ends && dist(option, a.p) != 0 && dist(option, b.p) != 0) continue;
                if (dist(option, center) > 1.5 * reach) continue;
                const double e = q.at(option);
                if (e < least) { least = e; p = option; }
            }
            if (evenA && evenB) p = onPlane(p);
        }
        const double apart = lengthSq(sub(a.p, b.p)), area = a.area + b.area;
        double bend = 0;
        if (!a.bones.empty() || !b.bones.empty()) {
            for (const auto& [bone, w] : a.bones) {
                double other = 0;
                for (const auto& [o, x] : b.bones) if (o == bone) other = x;
                bend += std::abs(w - other);
            }
            for (const auto& [bone, w] : b.bones)
                if (std::none_of(a.bones.begin(), a.bones.end(), [k = bone](const auto& x) { return x.first == k; })) bend += w;
            bend /= 2;
        }
        double cost = q.at(p) + a.bending + b.bending + (0.15 * bend * bend + 2e-4) * apart * area;
        const double keep = std::max(a.keep, b.keep);
        if (keep > 0 && !a.locked() && !b.locked()) cost *= 1 + 12 * keep * keep / (1.02 - keep);
        out = {cost, u, v, a.version, b.version, p, !holdA && !holdB && !across && !place, lone};
        if (lone) out.cost += kLone * apart * area;
        return true;
    }

    // MARK: Poses

    using Weights = std::vector<std::pair<uint32_t, double>>;

    PGVec3d posed(uint32_t pose, const Weights& bones, const PGVec3d& p, bool direction = false) const {
        const auto at = direction ? p : add(mul(p, 1 / scale), middle);
        PGVec3d out{0, 0, 0};
        for (const auto& [bone, w] : bones) {
            const double* m = options.poses + (size_t(pose) * options.boneCount + bone) * 16;
            out.x += w * (m[0] * at.x + m[4] * at.y + m[8] * at.z + (direction ? 0 : m[12]));
            out.y += w * (m[1] * at.x + m[5] * at.y + m[9] * at.z + (direction ? 0 : m[13]));
            out.z += w * (m[2] * at.x + m[6] * at.y + m[10] * at.z + (direction ? 0 : m[14]));
        }
        return out;
    }

    // How far a triangle faces the way that its bones would turn it. Below 0 it is inside out.
    double outward(uint32_t pose, const std::array<PGVec3d, 3>& rest, const std::array<const Weights*, 3>& bones) const {
        const auto n = normalize(cross(sub(rest[1], rest[0]), sub(rest[2], rest[0])));
        PGVec3d want{0, 0, 0};
        std::array<PGVec3d, 3> at;
        for (int k = 0; k < 3; ++k) {
            at[k] = posed(pose, *bones[k], rest[k]);
            want = add(want, posed(pose, *bones[k], n, true));
        }
        return dot(normalize(cross(sub(at[1], at[0]), sub(at[2], at[0]))), normalize(want));
    }

    static constexpr double kCrease = 10; // the price of a triangle that turns inside out in a pose
    double paid = 0, unpaid = 0;

    // How much of the surface would turn inside out, or nearly, in the worst of the poses. The larger the triangle, the more it shows.
    double creaseOf(uint32_t u, uint32_t v, const PGVec3d& p) const {
        const auto &a = verts[u], &b = verts[v];
        if (!options.poses || a.bones.empty() || b.bones.empty()) return 0;
        Weights bones = a.bones;
        blend(bones, b.bones, shareOf(a.p, b.p, p), 8);
        double sum = 0;
        for (int end = 0; end < 2; ++end) {
            const uint32_t from = end ? v : u, other = end ? u : v;
            around(from, [&](uint32_t i) {
                const auto& t = tris[i];
                if (slotOf(t, other) >= 0) return;
                const int k = slotOf(t, from);
                std::array<PGVec3d, 3> was = {placeOf(t.v[0]), placeOf(t.v[1]), placeOf(t.v[2])}, now = was;
                std::array<const Weights*, 3> old = {&verts[t.v[0]].bones, &verts[t.v[1]].bones, &verts[t.v[2]].bones}, next = old;
                now[k] = p;
                next[k] = &bones;
                if (next[0]->empty() || next[1]->empty() || next[2]->empty()) return;
                bool rigid = true;
                for (int j = 0; j < 3; ++j) rigid = rigid && next[j]->size() == 1 && (*next[j])[0].first == (*next[0])[0].first;
                if (rigid) return;
                double worst = 0;
                for (uint32_t pose = 0; pose < options.poseCount; ++pose) {
                    const double out = outward(pose, now, next);
                    if (out < 0.2 - worst && out < outward(pose, was, old)) worst = 0.2 - out;
                }
                const double area = 0.5 * length(cross(sub(now[1], now[0]), sub(now[2], now[0])));
                sum += worst * area * area;
            });
        }
        return sum;
    }

    // MARK: Joining

    static double shareOf(const PGVec3d& a, const PGVec3d& b, const PGVec3d& p) {
        const auto way = sub(b, a);
        const double run = lengthSq(way);
        return dist(p, a) == 0 ? 0 : dist(p, b) == 0 ? 1 : run > 0 ? std::clamp(dot(sub(p, a), way) / run, 0.0, 1.0) : 0.5;
    }

    std::vector<uint32_t> shared;

    // A join that is about to happen on the other side of a mirrored shape.
    struct Twin { uint32_t u = kNone, v = kNone; PGVec3d p{0, 0, 0}; } twin;
    uint32_t nameOf(uint32_t w) const { return w == twin.v ? twin.u : w; }
    const PGVec3d& placeOf(uint32_t w) const { return twin.u != kNone && (w == twin.u || w == twin.v) ? twin.p : verts[w].p; }
    // The triangles around a point, and its place in one, as they will be after the join on the other side.
    template <class F> void around(uint32_t w, F&& each) const {
        for (uint32_t i : verts[w].triangles) if (!isGone(tris[i])) each(i);
        if (w == twin.u) for (uint32_t i : verts[twin.v].triangles) if (!isGone(tris[i])) each(i);
    }
    int slotOf(const Triangle& t, uint32_t w) const {
        const int k = t.slot(w);
        return k < 0 && w == twin.u && w != kNone ? t.slot(twin.v) : k;
    }
    bool isGone(const Triangle& t) const { return !t.alive || (twin.u != kNone && t.slot(twin.u) >= 0 && t.slot(twin.v) >= 0); }

    // How far a triangle is from a needle, which has 0.
    static double width(const PGVec3d& a, const PGVec3d& b, const PGVec3d& c) {
        return length(cross(sub(b, a), sub(c, a))) / std::max({lengthSq(sub(b, a)), lengthSq(sub(c, b)), lengthSq(sub(a, c)), 1e-300});
    }

    // Whether `v` can join `u` at `p` without tearing, folding or doubling the surface.
    bool fits(uint32_t u, uint32_t v, const PGVec3d& p) {
        shared.clear();
        ++tick;
        around(u, [&](uint32_t t) {
            if (slotOf(tris[t], v) >= 0) shared.push_back(t);
            for (uint32_t w : tris[t].v) stamp[nameOf(w)] = tick;
        });
        if (shared.empty() || shared.size() > 2) return false;
        size_t common = 0;
        const uint32_t seen = tick++;
        around(v, [&](uint32_t t) {
            for (uint32_t raw : tris[t].v) {
                const uint32_t w = nameOf(raw);
                if (w != u && w != v && stamp[w] == seen) { stamp[w] = tick; ++common; }
            }
        });
        if (common != shared.size()) return false;
        const uint32_t twice = twin.u == kNone ? 0 : 2;
        if (partCount[tris[shared[0]].part] <= (verts[u].border || verts[v].border ? 2u : 4u) + twice) return false;
        // An iris stays, if only as two triangles.
        if (stage < 2) for (uint32_t t : shared) {
            const uint32_t r = tris[t].region, lost = uint32_t(std::count_if(shared.begin(), shared.end(), [&](uint32_t o) { return tris[o].region == r; }));
            if (regionCount[r] < lost + 2) return false;
        }
        double thinnest = -1; // of the triangles around, once it is needed
        for (int end = 0; end < 2; ++end) {
            const uint32_t from = end ? v : u, other = end ? u : v;
            bool good = true;
            around(from, [&](uint32_t i) {
                const auto& t = tris[i];
                if (!good || slotOf(t, other) >= 0) return;
                good = false;
                const int k = slotOf(t, from);
                const auto &a = placeOf(t.v[(k + 1) % 3]), &b = placeOf(t.v[(k + 2) % 3]);
                const auto edge = sub(b, a), before = cross(edge, sub(placeOf(from), a)), after = cross(edge, sub(p, a));
                const double was = length(before), now = length(after);
                if (now <= 1e-14) return;
                // No needles, unless there are worse ones here already, as around the poles of a fine sphere.
                const double slim = width(p, a, b);
                if (slim < 0.04 && slim < width(placeOf(from), a, b)) {
                    if (thinnest < 0) for (uint32_t w : {u, v}) around(w, [&](uint32_t j) {
                        const auto& o = tris[j];
                        thinnest = std::min(thinnest < 0 ? 1 : thinnest, width(placeOf(o.v[0]), placeOf(o.v[1]), placeOf(o.v[2])));
                    });
                    if (slim < thinnest) return;
                }
                if (was > 1e-14 && dot(before, after) < (stage < 2 ? 0.25 : 0.05) * was * now) return;
                // Many small turns must not add up to a fold.
                const double facing = after.x * t.facing.x + after.y * t.facing.y + after.z * t.facing.z;
                if (stage < 2 && facing < 0.15 * now && facing < dot(before, {t.facing.x, t.facing.y, t.facing.z}) / std::max(was, 1e-300) * now) return;
                good = true;
            });
            if (!good) return false;
        }
        if (stage == 2) return true;
        const double crease = creaseOf(u, v, p);
        if (crease <= paid) return true;
        unpaid = std::max(unpaid, crease);
        return false;
    }

    static constexpr size_t kSources = 96; // enough that what is left out does not show

    // What the corner at `p` is made of, for the side of the surface with corner `x` at u and `y` at v.
    // A point beside the edge reads the triangle that it lies in, so that a picture does not slide.
    Mix mixAt(uint32_t u, uint32_t v, uint32_t x, uint32_t y, const PGVec3d& p, double t) const {
        Mix mix = corners[x];
        double least = dist(p, lerp(verts[u].p, verts[v].p, t));
        const Triangle* inside = nullptr;
        std::array<double, 3> share{};
        if (least > 1e-7) for (int end = 0; end < 2; ++end) for (uint32_t i : verts[end ? v : u].triangles) {
            const auto& tri = tris[i];
            if (!tri.alive || tri.w[tri.slot(end ? v : u)] != (end ? y : x)) continue;
            const auto &a = verts[tri.v[0]].p, &b = verts[tri.v[1]].p, &c = verts[tri.v[2]].p;
            const auto n = cross(sub(b, a), sub(c, a));
            const double all = lengthSq(n);
            if (all < 1e-28) continue;
            std::array<double, 3> part = {dot(cross(sub(b, p), sub(c, p)), n) / all, dot(cross(sub(c, p), sub(a, p)), n) / all, 0};
            part[2] = 1 - part[0] - part[1];
            double sum = 0;
            for (auto& w : part) { w = std::max(0.0, w); sum += w; }
            for (auto& w : part) w /= sum;
            const double away = dist(p, add(add(mul(a, part[0]), mul(b, part[1])), mul(c, part[2])));
            if (away < least - 1e-9) { least = away; inside = &tri; share = part; }
        }
        if (!inside) {
            blend(mix.terms, corners[y].terms, t, kSources);
            return mix;
        }
        mix = corners[inside->w[0]];
        const double pair = share[0] + share[1];
        if (pair > 0) blend(mix.terms, corners[inside->w[1]].terms, share[1] / pair, kSources);
        blend(mix.terms, corners[inside->w[2]].terms, share[2], kSources);
        return mix;
    }

    void join(uint32_t u, uint32_t v, PGVec3d p) { // after `fits`
        auto &a = verts[u], &b = verts[v];
        const double t = shareOf(a.p, b.p, p);
        std::vector<std::array<uint32_t, 3>> merged; // corner at u, corner at v, the new one
        for (uint32_t i : shared) {
            const uint32_t x = tris[i].w[tris[i].slot(u)], y = tris[i].w[tris[i].slot(v)];
            if (std::none_of(merged.begin(), merged.end(), [&](const auto& m) { return m[0] == x && m[1] == y; })) {
                Mix mix = mixAt(u, v, x, y, p, t);
                merged.push_back({x, y, uint32_t(corners.size())});
                corners.push_back(std::move(mix));
            }
        }
        for (uint32_t i : shared) {
            tris[i].alive = false;
            --live;
            --partCount[tris[i].part];
            --regionCount[tris[i].region];
        }
        // Lines along v become lines along u.
        std::vector<uint32_t> around;
        ++tick;
        stamp[u] = stamp[v] = tick;
        for (uint32_t i : b.triangles) for (uint32_t w : tris[i].v) if (stamp[w] != tick) { stamp[w] = tick; around.push_back(w); }
        for (uint32_t w : around) {
            const auto it = marks.find(EdgeKey(v, w));
            if (it == marks.end()) continue;
            const Mark moved = it->second;
            marks.erase(it);
            auto& into = marks[EdgeKey(u, w)];
            if (moved.kinds > into.kinds) into.flags = moved.flags;
            into.kinds |= moved.kinds;
        }
        marks.erase(EdgeKey(u, v));

        blend(a.from, b.from, t, 24);
        blend(a.bones, b.bones, t, 8);
        a.moved = a.moved || t > 0;
        a.p = p;
        a.q += b.q;
        a.area += b.area;
        a.bending += b.bending;
        a.keep = std::max(a.keep, b.keep);
        a.border = a.border || b.border;
        ++a.version;
        ++b.version;
        b.alive = false;
        std::vector<uint32_t> next;
        for (int end = 0; end < 2; ++end) for (uint32_t i : verts[end ? v : u].triangles) {
            auto& tri = tris[i];
            if (!tri.alive) continue;
            const int k = tri.slot(end ? v : u);
            for (const auto& m : merged) if (tri.w[k] == m[end]) { tri.w[k] = m[2]; break; }
            tri.v[k] = u;
            tri.changed = true;
            next.push_back(i);
        }
        a.triangles = std::move(next);
        b.triangles.clear();
        countLines(u);
        for (uint32_t w : around) countLines(w);
    }

    using Heap = std::priority_queue<Join, std::vector<Join>, std::greater<Join>>;

    void offerAround(Heap& heap, uint32_t u) {
        std::vector<uint32_t> near;
        ++tick;
        stamp[u] = tick;
        for (uint32_t t : verts[u].triangles) for (uint32_t w : tris[t].v) if (stamp[w] != tick) { stamp[w] = tick; near.push_back(w); }
        Join join{};
        for (uint32_t w : near) if (judge(std::min(u, w), std::max(u, w), join)) heap.push(join);
    }

    bool connected(uint32_t a, uint32_t b) const {
        for (uint32_t t : verts[a].triangles) if (tris[t].alive && tris[t].slot(b) >= 0) return true;
        return false;
    }

    // Does the work of one entry, and of its mirror image. False when it is not possible now.
    bool work(const Join& entry, Heap& heap) {
        uint32_t u = entry.u, v = entry.v;
        // The one that must stay keeps its name.
        if (verts[v].locked() || (verts[v].mirror == v && verts[u].mirror != u)) std::swap(u, v);
        const uint32_t mu = verts[u].mirror, mv = verts[v].mirror;
        const bool alone = axis < 0 || mu == kNone || mv == kNone;
        const bool halfPaired = axis >= 0 && (mu == kNone) != (mv == kNone) && stage == 0;
        if (entry.lone || halfPaired) {
            // One goes without a partner, and the one that stays does not move.
            if (dist(entry.p, verts[u].p) != 0) std::swap(u, v);
            if (dist(entry.p, verts[u].p) != 0 || !fits(u, v, entry.p)) return false;
            const uint32_t partner = verts[v].mirror;
            join(u, v, entry.p);
            if (partner != kNone && partner != u && partner != v) verts[partner].mirror = kNone;
            offerAround(heap, u);
            return true;
        }
        if (alone || mu == v || (mu == u && mv == v)) {
            if (!fits(u, v, entry.p)) return false;
            join(u, v, entry.p);
            verts[u].mirror = alone ? kNone : u;
            if (alone) for (uint32_t m : {mu, mv}) if (m != kNone) verts[m].mirror = kNone;
            offerAround(heap, u);
            return true;
        }
        if (!connected(mu, mv)) return false;
        const auto image = reflected(entry.p);
        if (!fits(u, v, entry.p)) return false;
        twin = {u, v, entry.p};
        const bool both = fits(mu, mv, image);
        twin = {};
        if (!both || !fits(u, v, entry.p)) return false;
        join(u, v, entry.p);
        fits(mu, mv, image); // finds the triangles between them
        join(mu, mv, image);
        verts[u].mirror = mu;
        verts[mu].mirror = u;
        offerAround(heap, u);
        if (mu != u) offerAround(heap, mu);
        return true;
    }

    bool run(size_t target) {
        for (stage = 0; stage < 3; ++stage) {
            for (int round = 0; round < 12 && live > target; ++round) {
                const size_t before = live;
                Heap heap;
                Join join{};
                for (const auto& t : tris) if (t.alive) for (int k = 0; k < 3; ++k) {
                    const uint32_t a = t.v[k], b = t.v[(k + 1) % 3];
                    if ((a < b || verts[a].border) && judge(std::min(a, b), std::max(a, b), join)) heap.push(join);
                }
                while (live > target && !heap.empty()) {
                    const Join next = heap.top();
                    heap.pop();
                    if (!verts[next.u].alive || !verts[next.v].alive || verts[next.u].version != next.versionU || verts[next.v].version != next.versionV) continue;
                    paid = next.crease;
                    unpaid = 0;
                    if (work(next, heap)) report.crossedSeams = report.crossedSeams || stage > 0;
                    else {
                        if (next.open) for (int place : {1, 2}) if (judge(next.u, next.v, join, place)) heap.push(join);
                        // A small crease is better than losing a foot, so it has a price.
                        if (unpaid > next.crease) {
                            join = next;
                            join.crease = unpaid * (1 + 1e-9);
                            join.cost += kCrease * (unpaid - next.crease);
                            heap.push(join);
                        }
                        // Its image may be what does not fit. Where the surface stays the same, it can go alone.
                        const auto &a = verts[next.u], &b = verts[next.v];
                        if (axis >= 0 && !next.lone && a.mirror != next.v && movesNothing(a, b, next.p)) {
                            join = next;
                            join.lone = true;
                            join.open = false;
                            join.cost += kLone * lengthSq(sub(a.p, b.p)) * (a.area + b.area);
                            heap.push(join);
                        }
                    }
                }
                if (live == before) break;
            }
            if (live <= target) return true;
        }
        return leaveOutParts(target);
    }

    // The last way: small pieces go, the smallest first.
    bool leaveOutParts(size_t target) {
        std::vector<double> area(partCount.size(), 0);
        std::vector<bool> held(partCount.size(), false);
        for (const auto& t : tris) if (t.alive) {
            area[t.part] += length(cross(sub(verts[t.v[1]].p, verts[t.v[0]].p), sub(verts[t.v[2]].p, verts[t.v[0]].p)));
            for (uint32_t v : t.v) if (verts[v].keep > 0) held[t.part] = true;
        }
        std::vector<uint32_t> order;
        for (uint32_t i = 0; i < area.size(); ++i) if (partCount[i] && !held[i]) order.push_back(i);
        std::sort(order.begin(), order.end(), [&](uint32_t a, uint32_t b) { return area[a] != area[b] ? area[a] < area[b] : a < b; });
        const double largest = *std::max_element(area.begin(), area.end());
        std::vector<bool> gone(partCount.size(), false);
        for (uint32_t i : order) {
            if (live <= target || area[i] > 0.02 * largest) break;
            gone[i] = true;
            live -= partCount[i];
            ++report.partsLeftOut;
        }
        for (auto& t : tris) if (gone[t.part]) t.alive = false;
        return live <= target;
    }

    // MARK: Writing

    void write(PGToolResult* out) {
        std::vector<PGVertexRecord> vertices;
        std::vector<PGVertexSource> sources;
        std::vector<bool> used(verts.size(), false);
        for (const auto& t : tris) if (t.alive) for (uint32_t v : t.v) used[v] = true;
        for (uint32_t i = 0; i < verts.size(); ++i) {
            if (!used[i]) continue;
            const auto& v = verts[i];
            PGVertexRecord record = src.vertices[i];
            if (v.moved) {
                record.position = add(mul(v.p, 1 / scale), middle);
                double mask = 0;
                for (const auto& [from, w] : v.from) {
                    mask += w * src.vertices[from].mask;
                    sources.push_back({record.id, src.vertices[from].id, w});
                }
                record.mask = float(mask);
            }
            vertices.push_back(record);
        }
        std::vector<uint32_t> left(src.faces.size(), 0);
        std::vector<bool> touched(src.faces.size(), false);
        for (const auto& t : tris) { if (t.alive && !t.changed) ++left[t.face]; else touched[t.face] = true; }

        uint64_t next = src.nextID;
        std::vector<FaceSpec> specs;
        std::vector<uint32_t> cornerOf; // per new corner, an entry of `corners`, or a source corner in a face that is still whole
        std::vector<bool> original;
        std::vector<bool> done(src.faces.size(), false);
        for (const auto& t : tris) {
            if (!t.alive) continue;
            const auto& face = src.faces[t.face];
            FaceSpec spec;
            spec.materialSlot = face.materialSlot;
            spec.flags = face.flags;
            if (!touched[t.face]) {
                if (done[t.face]) continue;
                done[t.face] = true;
                spec.id = face.id;
                for (uint32_t c = face.cornerStart; c < face.cornerStart + face.cornerCount; ++c) {
                    spec.vertexIDs.push_back(src.corners[c].vertexID);
                    spec.cornerIDs.push_back(src.corners[c].id);
                    cornerOf.push_back(c);
                    original.push_back(true);
                }
            } else {
                spec.id = next++;
                for (int k = 0; k < 3; ++k) {
                    spec.vertexIDs.push_back(src.vertices[t.v[k]].id);
                    spec.cornerIDs.push_back(next++);
                    cornerOf.push_back(t.w[k]);
                    original.push_back(false);
                }
            }
            specs.push_back(std::move(spec));
        }
        std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash> edges;
        for (const auto& e : src.edges) edges.emplace(EdgeKey(e.v0, e.v1), std::pair<uint64_t, uint32_t>{e.id, 0});
        for (const auto& [key, mark] : marks) if (mark.flags) {
            auto [it, fresh] = edges.try_emplace(EdgeKey(src.vertices[key.a].id, src.vertices[key.b].id), std::pair<uint64_t, uint32_t>{0, mark.flags});
            if (fresh) it->second.first = next++; else it->second.second = mark.flags;
        }
        std::unique_ptr<PGMeshOpaque, void (*)(PGMeshOpaque*)> made(buildMeshFromSpecs(src.uuid, next, vertices, specs, &edges), [](PGMeshOpaque* m) { pg_mesh_release(m); });
        std::vector<uint32_t> source(cornerOf.size());
        for (size_t i = 0; i < cornerOf.size(); ++i) {
            auto& corner = made->corners[i];
            if (original[i]) {
                source[i] = cornerOf[i];
                const auto& from = src.corners[cornerOf[i]];
                corner.uv = from.uv;
                corner.splitNormal = from.splitNormal;
                corner.flags = from.flags;
            } else {
                const auto& mix = corners[cornerOf[i]];
                source[i] = mix.whole() ? mix.terms[0].first : kMixed | cornerOf[i];
                writeMix(src, mix, corner);
            }
        }
        carryMixes(src, *made, source, corners);
        const auto status = validateAndPublish(made.release(), &out->mesh, &out->diagnostics);
        if (status != PG_OK) refuseTool(PG_DOMAIN_FACE, 0, "The reduced mesh would not be a proper surface. Repair the mesh first, or ask for more triangles.", status);
        out->sources = makeSources(sources);
    }
};

} // namespace

PGStatus pg_mesh_reduce(PGMeshRef mesh, PGReduceOptions options, PGReduceReport* report, PGToolResult* out) {
    return runTool(mesh, out, "Mesh.reduce", [&] {
        PGReduceReport unused{};
        auto& r = report ? *report : unused;
        r = {};
        if (options.triangles < 4) refuseTool(PG_DOMAIN_FACE, 0, "Ask for at least 4 triangles.", PG_ERR_INVALID_ARGUMENT);
        Reducer work(*mesh, options, r);
        work.read();
        r.before = uint32_t(work.live);
        for (const auto& t : work.tris) r.kept += work.verts[t.v[0]].locked() && work.verts[t.v[1]].locked() && work.verts[t.v[2]].locked();
        const bool reached = work.live <= options.triangles || work.run(options.triangles);
        r.after = uint32_t(work.live);
        if (!reached) refuseTool(PG_DOMAIN_FACE, 0, "The smallest this mesh can get is " + std::to_string(work.live) + " triangles.", PG_ERR_LIMIT_EXCEEDED, double(options.triangles), double(work.live));
        work.write(out);
        return PG_OK;
    });
}
