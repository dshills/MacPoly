#include "pg_mesh_internal.hpp"
#include <algorithm>
#include <deque>
#include <limits>
#include <utility>

namespace {
using namespace pg;
using Index = uint32_t;

// Indexed binary heap with one entry per state. Entries never move past an
// equal cost, so ties follow the order in which states were reached and the
// heap layout, not the numeric value of stable IDs.
class Frontier {
    std::vector<std::pair<double,Index>> heap;
    std::vector<Index> slots;

    void swap(size_t a, size_t b) {
        std::swap(heap[a],heap[b]);
        slots[heap[a].second] = Index(a);
        slots[heap[b].second] = Index(b);
    }
public:
    explicit Frontier(size_t states) : slots(states,kInvalidIdx) {}
    bool empty() const { return heap.empty(); }

    // Insert a state, or lower the cost of one that is already waiting.
    void push(double cost, Index state) {
        size_t at = slots[state];
        if (at == kInvalidIdx) {
            at = heap.size();
            heap.emplace_back(cost,state);
            slots[state] = Index(at);
        } else heap[at].first = cost;
        while (at && heap[at].first < heap[(at-1)/2].first) {
            swap(at,(at-1)/2);
            at = (at-1)/2;
        }
    }

    std::pair<double,Index> pop() {
        const auto top = heap.front();
        swap(0,heap.size()-1);
        heap.pop_back();
        slots[top.second] = kInvalidIdx;
        for (size_t at = 0;;) {
            size_t least = at;
            for (size_t child = 2*at+1; child <= 2*at+2 && child < heap.size(); ++child) {
                if (heap[child].first < heap[least].first) least = child;
            }
            if (least == at) return top;
            swap(at,least);
            at = least;
        }
    }
};

// A path uses stable IDs externally and dense topology offsets internally.
// Expand the existing incidence rows on demand; a large polygon does not
// allocate a quadratic table of possible diagonal steps.
struct PathGraph {
    const PGMeshOpaque& mesh;
    PGDomain domain;
    bool faceStep, steps;
    Index source, target;
    std::vector<PGVec3d> centers;
    std::vector<Index> previous;
    PGAdjacency incident;

    bool chain() const { return domain == PG_DOMAIN_EDGE && !faceStep; }
    bool directed() const { return chain() && !steps; }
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

    // Visit the edges around each vertex by first use in the polygon list,
    // starting every polygon with its closing side. Loose edges come last.
    // With the frontier, this decides which of several equal routes wins.
    void prepareIncidence() {
        if (domain == PG_DOMAIN_FACE || (domain == PG_DOMAIN_EDGE && faceStep)) return;
        std::vector<Index> order;
        std::vector<bool> seen(mesh.edges.size());
        order.reserve(mesh.edges.size());
        auto use = [&](Index i) {
            if (!seen[i]) order.push_back(i);
            seen[i] = true;
        };
        for (const auto& face : mesh.faces) for (Index k = 0; k < face.cornerCount; ++k) {
            const Index side = k ? k-1 : face.cornerCount-1;
            use(mesh.edgeIndex.at(mesh.corners[face.cornerStart+side].edgeID));
        }
        for (Index i = 0; i < mesh.edges.size(); ++i) use(i);
        incident.build(mesh.vertices.size(),[&](auto add) {
            for (Index i : order) {
                const Index a = mesh.vertIndex.at(mesh.edges[i].v0), b = mesh.vertIndex.at(mesh.edges[i].v1);
                add(a,i);
                if (a != b) add(b,i);
            }
        });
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
            for (Index i : (incident.size() ? incident : mesh.vertexEdges)[state]) {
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
            for (Index i : incident[mesh.vertIndex.at(exit)]) {
                if (i == state/2) continue;
                const auto& next = mesh.edges[i];
                const bool towardV1 = next.v0 == exit;
                visit(2*i + towardV1,crossing(point(state%2 ? edge.v0 : edge.v1),
                    point(exit),point(towardV1 ? next.v1 : next.v0)));
            }
        } else if (chain()) {
            // Unit steps need one state per edge. Everything at the corner it
            // was entered through is already reached, so leave by the other.
            const auto& edge = mesh.edges[state];
            const auto* from = previous[state] == kInvalidIdx ? nullptr : &mesh.edges[previous[state]];
            for (const uint64_t exit : {edge.v0,edge.v1}) {
                if (from && (from->v0 == exit || from->v1 == exit)) continue;
                for (Index i : incident[mesh.vertIndex.at(exit)]) if (i != state) visit(i,1);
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
        prepareIncidence();
        const Index fan = directed() ? 2 : 1;
        std::vector<double> best(size(), std::numeric_limits<double>::infinity());
        previous.assign(size(), kInvalidIdx);
        Frontier frontier(size());
        for (Index k = 0; k < fan; ++k) {
            best[source*fan+k] = 0;
            frontier.push(0,source*fan+k);
        }
        while (!frontier.empty()) {
            const auto [cost, here] = frontier.pop();
            if (here/fan == target) {
                std::vector<uint64_t> result;
                for (Index i = here; i != kInvalidIdx; i = previous[i]) result.push_back(id(i/fan));
                std::reverse(result.begin(),result.end());
                return result;
            }
            neighbors(here,[&, cost = cost, here = here](Index j, double step) {
                const double candidate = cost + step;
                if (!(candidate < best[j])) return;
                previous[j] = here;
                best[j] = candidate;
                frontier.push(candidate,j);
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
        // Blender measures from the other edge to BOTH ends of the active
        // edge. The farther end sets the limit, so swapping edges can matter.
        const Index limit = edgeMode
            ? std::max(to[mesh.vertIndex.at(mesh.edges[a].v0)], to[mesh.vertIndex.at(mesh.edges[a].v1)])
            : to[a];
        if (limit == kInvalidIdx) return {};
        auto inside = [&](Index i) { return uint64_t(from[i]) + to[i] <= limit; };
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
        PathGraph graph{*mesh, domain, faceStep, topologyOnly, indices.at(start), indices.at(end), {}, {}, {}};
        if (graph.size() >= pg::kInvalidIdx) return PG_ERR_LIMIT_EXCEEDED;
        auto path = fill ? graph.fill() : graph.path();
        if (path.empty()) return PG_ERR_EMPTY_RESULT;
        *result = pg::makeIDList(path);
        return result->ids ? PG_OK : PG_ERR_OUT_OF_MEMORY;
    } catch (const std::bad_alloc&) { return PG_ERR_OUT_OF_MEMORY; }
    catch (...) { return PG_ERR_TOPOLOGY_INVARIANT; }
}
