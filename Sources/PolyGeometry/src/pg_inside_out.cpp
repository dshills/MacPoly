#include "pg_mesh_internal.hpp"
#include "pg_math.hpp"
#include "pg_inside_out.h"

#include <array>
#include <cmath>
#include <numeric>

using namespace pg;

namespace {

PGVec3d operator-(const PGVec3d& a, const PGVec3d& b) { return sub(a, b); }

struct Shell {
    size_t first = 0, count = 0;  // its faces in `order`
    double volume = 0, area = 0;  // six times the volume and twice the area
    PGVec3d low{INFINITY, INFINITY, INFINITY}, high{-INFINITY, -INFINITY, -INFINITY};
    std::array<PGVec3d, 6> tips;  // its outermost points
    std::vector<std::array<PGVec3d, 3>> caps;  // what would close its openings
    double rim = 0, lid = 0;  // length around the openings, and how much more volume they could stand for
    bool closed = true, open = false;  // `closed` without a tangle, `open` with openings that have caps

    double size() const { return length(high - low); }
    // Two sheets that lie on each other enclose nothing, whatever rounding says.
    // With an opening it has to be clear. The rim is short for the surface, by the rule with which final pictures tell
    // closed from open (OpenSurfaces.swift), and the part is a good deal deeper than its openings are wide.
    bool looksIn() const {
        if (!closed || volume >= -1e-6 * area * size()) return false;
        return !open || (rim * rim < 1.5 * area && -volume > 3 * lid);
    }
};

struct Search {
    const PGMeshOpaque& mesh;
    std::vector<uint32_t> top, order;
    std::vector<Shell> shells;
    size_t work = 0;

    explicit Search(const PGMeshOpaque& mesh) : mesh(mesh), top(mesh.faces.size()) { std::iota(top.begin(), top.end(), 0u); }

    uint32_t root(uint32_t f) {
        while (top[f] != f) f = top[f] = top[top[f]];
        return f;
    }

    const PGVec3d& point(size_t corner) const { return mesh.vertices[mesh.cornerVert[corner]].position; }

    void findShells() {
        const size_t faces = mesh.faces.size();
        std::vector<uint8_t> broken(faces, 0);
        std::vector<uint32_t> loose;  // corners at which an edge with a single face starts
        std::vector<Rim> rims;
        auto meet = [&](uint32_t a, uint32_t b, bool sameWay) {
            const uint32_t f = mesh.cornerFace[a], g = mesh.cornerFace[b];
            if (sameWay || f == g) broken[f] = broken[g] = 1;
            const uint32_t x = root(f), y = root(g);
            if (x != y) top[std::max(x, y)] = std::min(x, y);
        };
        for (size_t e = 0; e < mesh.edges.size(); ++e) {
            const auto around = mesh.edgeCorners[e];
            if (around.size() == 1) loose.push_back(around[0]);
            else if (around.size() == 2) meet(around[0], around[1], mesh.corners[around[0]].vertexID == mesh.corners[around[1]].vertexID);
            else for (uint32_t c : around) { broken[mesh.cornerFace[c]] = 1; meet(around[0], c, false); }
        }
        if (!loose.empty()) joinByPlace(loose, broken, rims, meet);

        std::vector<uint32_t> index(faces, UINT32_MAX);
        for (uint32_t f = 0; f < faces; ++f) {
            uint32_t& i = index[root(f)];
            if (i == UINT32_MAX) { i = uint32_t(shells.size()); shells.emplace_back(); }
            ++shells[i].count;
            if (broken[f]) shells[i].closed = false;
        }
        size_t next = 0;
        for (Shell& s : shells) { s.first = next; next += s.count; s.count = 0; }
        order.resize(faces);
        for (uint32_t f = 0; f < faces; ++f) { Shell& s = shells[index[root(f)]]; order[s.first + s.count++] = f; }
        for (Rim& r : rims) r.shell = index[root(mesh.cornerFace[r.corner])];
        std::sort(rims.begin(), rims.end(), [](const Rim& x, const Rim& y) { return std::tie(x.shell, x.corner) < std::tie(y.shell, y.corner); });
        for (size_t i = 0, j; i < rims.size(); i = j) {
            for (j = i + 1; j < rims.size() && rims[j].shell == rims[i].shell; ++j) {}
            if (shells[rims[i].shell].closed) cap(shells[rims[i].shell], rims.data() + i, j - i);
        }
        for (Shell& s : shells) if (s.closed) measure(s);
    }

    struct Rim { uint64_t from, to; uint32_t corner, shell; };

    // Closes every opening in thought, with a fan of triangles around its middle.
    void cap(Shell& s, const Rim* rims, size_t count) const {
        std::vector<uint64_t> places;
        for (size_t i = 0; i < count; ++i) { places.push_back(rims[i].from); places.push_back(rims[i].to); }
        std::sort(places.begin(), places.end());
        places.erase(std::unique(places.begin(), places.end()), places.end());
        auto at = [&](uint64_t place) { return size_t(std::lower_bound(places.begin(), places.end(), place) - places.begin()); };
        std::vector<size_t> up(places.size());
        std::iota(up.begin(), up.end(), size_t(0));
        auto top = [&](size_t i) { while (up[i] != i) i = up[i] = up[up[i]]; return i; };
        std::vector<int> balance(places.size(), 0);
        for (size_t i = 0; i < count; ++i) {
            const size_t a = at(rims[i].from), b = at(rims[i].to);
            ++balance[a]; --balance[b];
            up[top(a)] = top(b);
        }
        // Around an opening every point is left as often as it is reached.
        if (std::any_of(balance.begin(), balance.end(), [](int b) { return b != 0; })) { s.closed = false; return; }
        struct Loop { PGVec3d sum{0, 0, 0}; double edges = 0, area = 0, reach = 0; };
        std::vector<Loop> loops(places.size());
        for (size_t i = 0; i < count; ++i) {
            Loop& loop = loops[top(at(rims[i].from))];
            const PGVec3d p = point(rims[i].corner);
            loop.sum = {loop.sum.x + p.x, loop.sum.y + p.y, loop.sum.z + p.z};
            ++loop.edges;
        }
        s.open = true;
        for (size_t i = 0; i < count; ++i) {
            Loop& loop = loops[top(at(rims[i].from))];
            const PGVec3d middle = mul(loop.sum, 1 / loop.edges), a = point(rims[i].corner), b = point(mesh.cornerNext[rims[i].corner]);
            s.caps.push_back({middle, b, a});
            s.rim += length(b - a);
            loop.area += length(cross(b - middle, a - middle));
            loop.reach = std::max(loop.reach, length(a - middle));
        }
        for (const Loop& loop : loops) s.lid += loop.area * 2 * loop.reach;
    }

    // Edges that lie on each other, although their faces have points of their own, as in a box with hard edges.
    template<class Meet> void joinByPlace(const std::vector<uint32_t>& loose, std::vector<uint8_t>& broken, std::vector<Rim>& rims, Meet meet) {
        const PGVec3d low = mesh.cachedBounds.min, wide = mesh.cachedBounds.max - low;
        const double size = std::max({wide.x, wide.y, wide.z}), step = size > 0 ? 1048576.0 / size : 0;
        auto place = [&](size_t corner) {
            const PGVec3d p = mul(point(corner) - low, step);
            return uint64_t(std::llround(p.x)) | uint64_t(std::llround(p.y)) << 21 | uint64_t(std::llround(p.z)) << 42;
        };
        struct Edge { uint64_t a, b; uint32_t corner; bool ahead; };
        std::vector<Edge> edges;
        edges.reserve(loose.size());
        for (uint32_t c : loose) {
            const uint64_t a = place(c), b = place(mesh.cornerNext[c]);
            if (a == b) continue;  // drawn together to a point, as at the end of a cone made of quads
            edges.push_back({std::min(a, b), std::max(a, b), c, a < b});
        }
        std::sort(edges.begin(), edges.end(), [](const Edge& x, const Edge& y) { return std::tie(x.a, x.b, x.corner) < std::tie(y.a, y.b, y.corner); });
        for (size_t i = 0, j; i < edges.size(); i = j) {
            for (j = i + 1; j < edges.size() && edges[j].a == edges[i].a && edges[j].b == edges[i].b; ++j) {}
            if (j - i == 2) meet(edges[i].corner, edges[i + 1].corner, edges[i].ahead == edges[i + 1].ahead);
            else if (j - i == 1) rims.push_back({edges[i].ahead ? edges[i].a : edges[i].b, edges[i].ahead ? edges[i].b : edges[i].a, edges[i].corner, 0});
            else for (size_t k = i; k < j; ++k) broken[mesh.cornerFace[edges[k].corner]] = 1;
        }
    }

    template<class Use> void triangles(const Shell& s, Use use) const {
        for (size_t i = s.first; i < s.first + s.count; ++i) {
            const auto& f = mesh.faces[order[i]];
            for (uint32_t k = 2; k < f.cornerCount; ++k) use(point(f.cornerStart), point(f.cornerStart + k - 1), point(f.cornerStart + k));
        }
    }

    void measure(Shell& s) const {
        const PGVec3d middle = point(mesh.faces[order[s.first]].cornerStart);  // near the part, so that nothing is lost to rounding far from the origin
        auto reach = [&](const PGVec3d& p) {
            if (p.x < s.low.x) { s.low.x = p.x; s.tips[0] = p; }
            if (p.y < s.low.y) { s.low.y = p.y; s.tips[1] = p; }
            if (p.z < s.low.z) { s.low.z = p.z; s.tips[2] = p; }
            if (p.x > s.high.x) { s.high.x = p.x; s.tips[3] = p; }
            if (p.y > s.high.y) { s.high.y = p.y; s.tips[4] = p; }
            if (p.z > s.high.z) { s.high.z = p.z; s.tips[5] = p; }
        };
        triangles(s, [&](const PGVec3d& a, const PGVec3d& b, const PGVec3d& c) {
            const PGVec3d n = cross(b - a, c - a);
            s.volume += dot(a - middle, n);
            s.area += length(n);
            reach(a); reach(b); reach(c);
        });
        for (const auto& [a, b, c] : s.caps) s.volume += dot(a - middle, cross(b - a, c - a));
    }

    // Around a point: 2 pi inside, nothing outside, pi on the surface.
    double turns(const Shell& outer, const PGVec3d& tip) {
        work += outer.count + outer.caps.size();
        double sum = 0;
        auto add = [&](const PGVec3d& a, const PGVec3d& b, const PGVec3d& c) {
            const PGVec3d u = a - tip, v = b - tip, w = c - tip;
            const double x = length(u), y = length(v), z = length(w);
            sum += std::atan2(dot(u, cross(v, w)), x * y * z + dot(u, v) * z + dot(v, w) * x + dot(w, u) * y);
        };
        triangles(outer, add);
        for (const auto& [a, b, c] : outer.caps) add(a, b, c);
        return std::abs(sum);
    }

    // The lining of a bottle or a sleeve shares its rim with the outer wall, so most of its faces decide.
    bool lines(const Shell& outer, const Shell& inner) {
        const double slack = 1e-6 * outer.size();
        if (outer.low.x > inner.low.x + slack || outer.low.y > inner.low.y + slack || outer.low.z > inner.low.z + slack ||
            outer.high.x < inner.high.x - slack || outer.high.y < inner.high.y - slack || outer.high.z < inner.high.z - slack) return false;
        return 4 * within(outer, inner) >= 3 * looks(inner);
    }

    static size_t looks(const Shell& s) { return std::min<size_t>(s.count, 12); }

    // How many of a dozen faces of `inner` have their middle in the space that `outer` encloses.
    size_t within(const Shell& outer, const Shell& inner) {
        const size_t looks = this->looks(inner);
        size_t found = 0;
        for (size_t i = 0; i < looks; ++i) {
            const auto& f = mesh.faces[order[inner.first + i * inner.count / looks]];
            PGVec3d middle{0, 0, 0};
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                const PGVec3d& p = point(f.cornerStart + k);
                middle = {middle.x + p.x, middle.y + p.y, middle.z + p.z};
            }
            if (turns(outer, mul(middle, 1.0 / f.cornerCount)) > 1.5 * M_PI) ++found;
        }
        return found;
    }

    // All of `inner` lies in the space that `outer` encloses.
    bool holds(const Shell& outer, const Shell& inner) {
        if (&outer == &inner || !outer.closed) return false;
        if (inner.open) return lines(outer, inner);
        if (outer.open || !(outer.low.x < inner.low.x && outer.low.y < inner.low.y && outer.low.z < inner.low.z &&
                                                   outer.high.x > inner.high.x && outer.high.y > inner.high.y && outer.high.z > inner.high.z)) return false;
        for (const PGVec3d& tip : inner.tips) if (turns(outer, tip) < 1.5 * M_PI) return false;
        // A window that sits in its ring has every tip in the ring, but not its middle.
        return within(outer, inner) == looks(inner);
    }
};

}  // namespace

PGStatus pg_mesh_inside_out_parts(PGMeshRef mesh, PGInsideOutParts* out) {
    if (!mesh || !out) return PG_ERR_INVALID_ARGUMENT;
    *out = {};
    try {
        if (mesh->faces.empty()) return PG_OK;
        Search search(*mesh);
        search.findShells();
        std::vector<PGInsideOutPart> parts;
        std::vector<uint64_t> ids;
        for (const Shell& s : search.shells) {
            if (!s.looksIn()) continue;
            // Thousands of parts within each other are nobody's hollow shape. Rather say nothing than take seconds.
            bool isCavity = false;
            for (const Shell& outer : search.shells) {
                if (++search.work > 20'000'000) { isCavity = true; break; }
                if (search.holds(outer, s)) { isCavity = true; break; }
            }
            if (isCavity) continue;
            PGInsideOutPart part{ids.size(), 0, -s.volume / 6, {s.low, s.high, true}};
            auto take = [&](const Shell& shell) {
                for (size_t i = shell.first; i < shell.first + shell.count; ++i) ids.push_back(mesh->faces[search.order[i]].id);
            };
            take(s);
            // A hollow shape that is inside out as a whole has a cavity that looks outward.
            for (const Shell& inner : search.shells) {
                if (++search.work > 20'000'000) break;
                if (inner.closed && inner.volume > 0 && search.holds(s, inner)) take(inner);
            }
            part.faceCount = ids.size() - part.firstFace;
            parts.push_back(part);
        }
        if (parts.empty()) return PG_OK;
        PGInsideOutParts result{};
        result.parts = static_cast<PGInsideOutPart*>(std::malloc(parts.size() * sizeof(PGInsideOutPart)));
        if (!result.parts) return PG_ERR_OUT_OF_MEMORY;
        std::copy(parts.begin(), parts.end(), result.parts);
        result.count = parts.size();
        result.faces = makeIDList(ids);
        if (!result.faces.ids) { std::free(result.parts); return PG_ERR_OUT_OF_MEMORY; }
        *out = result;
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

void pg_inside_out_parts_free(PGInsideOutParts* parts) {
    if (!parts) return;
    std::free(parts->parts);
    pg_id_list_free(&parts->faces);
    *parts = {};
}
