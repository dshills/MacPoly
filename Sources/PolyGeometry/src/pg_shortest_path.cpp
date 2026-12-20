#include "pg_mesh_internal.hpp"
#include <algorithm>
#include <deque>
#include <limits>
#include <tuple>
#include <set>

namespace {
using namespace pg;
using Index = uint32_t;

// A path uses stable IDs externally and dense topology offsets internally.
// Expand the existing incidence rows on demand; a large polygon does not
// allocate a quadratic table of possible diagonal steps.
struct PathGraph {
    const PGMeshOpaque& mesh;
    PGDomain domain;
    bool faceStep, steps;
    Index source, target;
    std::vector<PGVec3d> centers;

    bool directed() const { return domain == PG_DOMAIN_EDGE && !faceStep; }
    size_t size() const {
        if (domain == PG_DOMAIN_VERTEX) return mesh.vertices.size();
        if (domain == PG_DOMAIN_FACE) return mesh.faces.size();
        return mesh.edges.size() * (directed() ? 2 : 1);
    }
    uint64_t id(Index element) const {
        if (domain == PG_DOMAIN_VERTEX) return mesh.vertices[element].id;
        if (domain == PG_DOMAIN_FACE) return mesh.faces[element].id;
        return mesh.edges[element].id;
    }
    PGVec3d point(uint64_t vertexID) const { return mesh.vertices[mesh.vertIndex.at(vertexID)].position; }
    PGVec3d middle(Index i) const {
        const auto& e = mesh.edges[i];
        return lerp(point(e.v0), point(e.v1), 0.5);
    }
    void prepareCenters() {
        if (steps || domain == PG_DOMAIN_VERTEX || directed()) return;
        centers.reserve(mesh.faces.size());
        for (const auto& face : mesh.faces) {
            PGVec3d sum{};
            double perimeter = 0;
            for (Index k = 0; k < face.cornerCount; ++k) {
                const auto& edge = mesh.edges[mesh.edgeIndex.at(mesh.corners[face.cornerStart+k].edgeID)];
                const auto a = point(edge.v0), b = point(edge.v1);
                const double weight = dist(a,b);
                sum = add(sum, mul(lerp(a,b,0.5),weight));
                perimeter += weight;
            }
            centers.push_back(perimeter > 0 ? mul(sum,1/perimeter) : sum);
        }
    }

    // Metric edge and face paths favor straight crossings. Face endpoints
    // already cover their own interiors, so only charge the intervening arms.
    static double crossing(PGVec3d a, PGVec3d pivot, PGVec3d b, bool first = false, bool last = false) {
        const auto x = sub(a,pivot), y = sub(b,pivot);
        const double cosine = std::min(1.0, std::abs(dot(normalize(x),normalize(y))));
        const double span = (first ? 0 : length(x)) + (last ? 0 : length(y));
        return span * (2 - 0.5*std::sqrt(cosine));
    }

    PGVec3d portal(Index a, Index b, Index i) const {
        // Closest point on the shared segment to the line of face centers.
        const auto& e = mesh.edges[i];
        const auto p = point(e.v0), u = sub(point(e.v1),p);
        const auto v = normalize(sub(centers[b],centers[a]));
        const auto normal = sub(u,mul(v,dot(u,v)));
        const double d = lengthSq(normal);
        if (d <= 1e-14*lengthSq(u)) return middle(i);
        return add(p, mul(u, std::clamp(dot(normal,sub(centers[a],p))/d,0.0,1.0)));
    }

    template<class Visit> void neighbors(Index state, Visit visit) const {
        if (domain == PG_DOMAIN_VERTEX) {
            const auto& vertex = mesh.vertices[state];
            auto connect = [&](uint64_t other) {
                const auto j = mesh.vertIndex.at(other);
                if (state != j) visit(j,steps ? 1 : dist(vertex.position,mesh.vertices[j].position));
            };
            for (Index i : mesh.vertexEdges[state]) {
                const auto& edge = mesh.edges[i];
                connect(vertex.id == edge.v0 ? edge.v1 : edge.v0);
            }
            if (faceStep) for (Index ci : mesh.vertexCorners[state]) {
                const auto& face = mesh.faces[mesh.cornerFace[ci]];
                for (Index k = 0; k < face.cornerCount; ++k) connect(mesh.corners[face.cornerStart+k].vertexID);
            }
        } else if (directed()) {
            // Keep separate best distances per exit. This avoids a path
            // touching two consecutive edges at the same corner of the third.
            const auto& edge = mesh.edges[state/2];
            const auto exit = state%2 ? edge.v1 : edge.v0;
            for (Index i : mesh.vertexEdges[mesh.vertIndex.at(exit)]) {
                if (i == state/2) continue;
                const auto& next = mesh.edges[i];
                const bool towardV1 = next.v0 == exit;
                visit(2*i + towardV1,steps ? 1 : crossing(point(state%2 ? edge.v0 : edge.v1),
                    point(exit),point(towardV1 ? next.v1 : next.v0)));
            }
        } else if (domain == PG_DOMAIN_EDGE) {
            for (Index ci : mesh.edgeCorners[state]) {
                const Index fi = mesh.cornerFace[ci];
                const auto& face = mesh.faces[fi];
                for (Index k = 0; k < face.cornerCount; ++k) {
                    const Index j = mesh.edgeIndex.at(mesh.corners[face.cornerStart+k].edgeID);
                    if (j != state) visit(j,steps ? 1 : crossing(middle(state),centers[fi],middle(j)));
                }
            }
        } else {
            const auto& face = mesh.faces[state];
            for (Index k = 0; k < face.cornerCount; ++k) {
                const auto& corner = mesh.corners[face.cornerStart+k];
                const Index edge = mesh.edgeIndex.at(corner.edgeID);
                for (Index ci : mesh.edgeCorners[edge]) {
                    const Index j = mesh.cornerFace[ci];
                    if (j != state) visit(j,steps ? 1 : crossing(centers[state],portal(state,j,edge),centers[j],
                                                               state == source,j == target));
                }
                if (faceStep) for (Index ci : mesh.vertexCorners[mesh.vertIndex.at(corner.vertexID)]) {
                    const Index j = mesh.cornerFace[ci];
                    if (j != state) visit(j,steps ? 1 : crossing(centers[state],point(corner.vertexID),centers[j],
                                                               state == source,j == target));
                }
            }
        }
    }

    std::vector<uint64_t> path() {
        prepareCenters();
        const Index fan = directed() ? 2 : 1;
        std::vector<double> best(size(), std::numeric_limits<double>::infinity());
        std::vector<Index> previous(size(), kInvalidIdx);
        // Explicit decrease-key bounds the frontier to one entry per state.
        std::set<std::tuple<double,uint64_t,Index>> frontier;
        for (Index k = 0; k < fan; ++k) {
            best[source*fan+k] = 0;
            frontier.emplace(0,id(source),source*fan+k);
        }
        while (!frontier.empty()) {
            const auto [cost, stableID, here] = *frontier.begin();
            frontier.erase(frontier.begin());
            if (here/fan == target) {
                std::vector<uint64_t> result;
                for (Index i = here; i != kInvalidIdx; i = previous[i]) result.push_back(id(i/fan));
                std::reverse(result.begin(),result.end());
                return result;
            }
            neighbors(here,[&](Index j, double step) {
                const double candidate = cost + step;
                if (!(candidate < best[j])) return;
                const auto key = id(j/fan);
                if (std::isfinite(best[j])) frontier.erase({best[j],key,j});
                previous[j] = here;
                best[j] = candidate;
                frontier.emplace(candidate,key,j);
            });
        }
        return {};
    }

    // Fill the minimum-step corridor by intersecting two breadth-first maps.
    std::vector<Index> hops(Index start, bool edgeMode) const {
        std::vector<Index> distances(size(),kInvalidIdx);
        std::deque<Index> wave;
        auto seed = [&](Index i) { distances[i] = 0; wave.push_back(i); };
        if (edgeMode) {
            seed(mesh.vertIndex.at(mesh.edges[start].v0));
            seed(mesh.vertIndex.at(mesh.edges[start].v1));
        } else seed(start);
        while (!wave.empty()) {
            const Index here = wave.front();
            wave.pop_front();
            neighbors(here,[&](Index j, double) {
                if (distances[j] == kInvalidIdx) {
                    distances[j] = distances[here]+1;
                    wave.push_back(j);
                }
            });
        }
        return distances;
    }

    std::vector<uint64_t> fill() {
        // Edge fill includes all edges entirely within the vertex corridor.
        const bool edgeMode = domain == PG_DOMAIN_EDGE;
        const auto first = id(source), last = id(target);
        const auto a = source, b = target;
        if (edgeMode) domain = PG_DOMAIN_VERTEX;
        steps = true;
        faceStep = false;
        const auto from = hops(a,edgeMode), to = hops(b,edgeMode);
        Index minimum = kInvalidIdx;
        for (Index i = 0; i < from.size(); ++i) if (to[i] == 0) minimum = std::min(minimum, from[i]);
        if (minimum == kInvalidIdx) return {};
        auto inside = [&](Index i) { return uint64_t(from[i]) + to[i] == minimum; };
        std::vector<uint64_t> selected;
        if (edgeMode) {
            for (const auto& e : mesh.edges) {
                if (e.id == first || e.id == last || (inside(mesh.vertIndex.at(e.v0)) &&
                    inside(mesh.vertIndex.at(e.v1)))) selected.push_back(e.id);
            }
        } else {
            for (Index i = 0; i < from.size(); ++i) if (inside(i)) selected.push_back(id(i));
        }
        std::sort(selected.begin(), selected.end());
        return selected;
    }
};
} // namespace

PGStatus pg_mesh_shortest_path(PGMeshRef mesh, PGDomain domain, uint64_t start, uint64_t end,
                               bool topologyOnly, bool faceStep, bool fill, PGIDList* result) {
    if (!result) return PG_ERR_INVALID_ARGUMENT;
    *result = {};
    if (!mesh || start == end || (domain != PG_DOMAIN_VERTEX && domain != PG_DOMAIN_EDGE &&
        domain != PG_DOMAIN_FACE)) return PG_ERR_INVALID_ARGUMENT;
    try {
        const auto& indices = domain == PG_DOMAIN_VERTEX ? mesh->vertIndex :
                              domain == PG_DOMAIN_EDGE ? mesh->edgeIndex : mesh->faceIndex;
        if (!indices.count(start) || !indices.count(end)) return PG_ERR_INVALID_ARGUMENT;
        PathGraph graph{*mesh, domain, faceStep, topologyOnly, indices.at(start), indices.at(end), {}};
        if (graph.size() >= pg::kInvalidIdx) return PG_ERR_LIMIT_EXCEEDED;
        auto path = fill ? graph.fill() : graph.path();
        if (path.empty()) return PG_ERR_EMPTY_RESULT;
        *result = pg::makeIDList(path);
        return result->ids ? PG_OK : PG_ERR_OUT_OF_MEMORY;
    } catch (const std::bad_alloc&) { return PG_ERR_OUT_OF_MEMORY; }
    catch (...) { return PG_ERR_TOPOLOGY_INVARIANT; }
}
