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
    bool closed = true;

    double size() const { return length(high - low); }
    // Two sheets that lie on each other enclose nothing, whatever rounding says.
    bool looksIn() const { return closed && volume < -1e-6 * area * size(); }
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
        if (!loose.empty()) joinByPlace(loose, broken, meet);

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
        for (Shell& s : shells) if (s.closed) measure(s);
    }

    // Edges that lie on each other, although their faces have points of their own, as in a box with hard edges.
    template<class Meet> void joinByPlace(const std::vector<uint32_t>& loose, std::vector<uint8_t>& broken, Meet meet) {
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
            if (a == b) { broken[mesh.cornerFace[c]] = 1; continue; }
            edges.push_back({std::min(a, b), std::max(a, b), c, a < b});
        }
        std::sort(edges.begin(), edges.end(), [](const Edge& x, const Edge& y) { return std::tie(x.a, x.b, x.corner) < std::tie(y.a, y.b, y.corner); });
        for (size_t i = 0, j; i < edges.size(); i = j) {
            for (j = i + 1; j < edges.size() && edges[j].a == edges[i].a && edges[j].b == edges[i].b; ++j) {}
            if (j - i == 2) meet(edges[i].corner, edges[i + 1].corner, edges[i].ahead == edges[i + 1].ahead);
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
    }

    // All of `inner` lies in the space that `outer` encloses.
    bool holds(const Shell& outer, const Shell& inner) {
        if (&outer == &inner || !outer.closed || !(outer.low.x < inner.low.x && outer.low.y < inner.low.y && outer.low.z < inner.low.z &&
                                                   outer.high.x > inner.high.x && outer.high.y > inner.high.y && outer.high.z > inner.high.z)) return false;
        for (const PGVec3d& tip : inner.tips) {
            work += outer.count;
            double turns = 0;
            triangles(outer, [&](const PGVec3d& a, const PGVec3d& b, const PGVec3d& c) {
                const PGVec3d u = a - tip, v = b - tip, w = c - tip;
                const double x = length(u), y = length(v), z = length(w);
                turns += std::atan2(dot(u, cross(v, w)), x * y * z + dot(u, v) * z + dot(v, w) * x + dot(w, u) * y);
            });
            if (std::abs(turns) < 1.5 * M_PI) return false;  // 2 pi inside, nothing outside, pi on the surface
        }
        return true;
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
