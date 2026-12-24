#include "pg_rework.hpp"
#include <queue>

using namespace pg;

// Tools that take detail away: collapse, limited dissolve and un-subdivide.
namespace {

struct Groups {
    std::vector<uint32_t> parent;
    explicit Groups(size_t count) : parent(count) { std::iota(parent.begin(), parent.end(), 0); }
    uint32_t root(uint32_t i) { while (parent[i] != i) i = parent[i] = parent[parent[i]]; return i; }
    void join(uint32_t a, uint32_t b) { a = root(a); b = root(b); parent[std::max(a, b)] = std::min(a, b); }
};

bool sameUV(const PGMeshOpaque& mesh, uint32_t a, uint32_t b) {
    auto near = [](PGVec2f x, PGVec2f y) { return std::abs(x.x - y.x) <= 1e-6f && std::abs(x.y - y.y) <= 1e-6f; };
    if (!near(mesh.corners[a].uv, mesh.corners[b].uv)) return false;
    if (mesh.layers) for (const auto& map : mesh.layers->uv.maps) if (map.data && !near(map.data->uv[a], map.data->uv[b])) return false;
    return true;
}

bool sameColor(const PGMeshOpaque& mesh, uint32_t a, uint32_t b) {
    if (mesh.layers) for (const auto& map : mesh.layers->color.maps) if (map.data) {
        const auto &x = map.data->color[a], &y = map.data->color[b];
        if (std::abs(x.x - y.x) + std::abs(x.y - y.y) + std::abs(x.z - y.z) + std::abs(x.w - y.w) > 1e-5f) return false;
    }
    return true;
}

void collapse(const PGMeshOpaque& mesh, PGDomain domain, const std::vector<uint32_t>& selected, Rework& work) {
    Groups vertices(mesh.vertices.size());
    std::vector<uint8_t> touched(mesh.vertices.size()), shrinks(mesh.edges.size());
    auto shrink = [&](uint32_t ei) {
        const uint32_t a = mesh.vertIndex.at(mesh.edges[ei].v0), b = mesh.vertIndex.at(mesh.edges[ei].v1);
        vertices.join(a, b);
        touched[a] = touched[b] = shrinks[ei] = 1;
    };
    if (domain == PG_DOMAIN_EDGE) for (uint32_t ei : selected) shrink(ei);
    else for (uint32_t fi : selected) for (uint32_t k = 0; k < mesh.faces[fi].cornerCount; ++k) shrink(work.edgeOf(mesh.faces[fi].cornerStart + k));

    std::map<uint32_t, std::vector<uint32_t>> islands;
    std::set<uint32_t> faces;
    for (uint32_t vi = 0; vi < touched.size(); ++vi) if (touched[vi]) {
        islands[vertices.root(vi)].push_back(vi);
        for (uint32_t c : mesh.vertexCorners[vi]) faces.insert(mesh.cornerFace[c]);
    }
    for (const auto& [root, members] : islands) {
        PGVec3d middle{0, 0, 0};
        const double share = 1.0 / double(members.size());
        for (uint32_t vi : members) {
            middle = add(middle, mul(mesh.vertices[vi].position, share));
            if (vi != root) work.merged[mesh.vertices[vi].id] = mesh.vertices[root].id;
            work.sources.push_back({mesh.vertices[root].id, mesh.vertices[vi].id, share});
        }
        work.moved[mesh.vertices[root].id] = middle;
        work.selectedVertices.push_back(mesh.vertices[root].id);
    }

    // Average the UVs of every connected part of the map on its own, so that a
    // seam through the collapsed group stays a seam.
    std::vector<uint32_t> local;
    std::unordered_map<uint32_t, uint32_t> at;
    for (const auto& [root, members] : islands) for (uint32_t vi : members) for (uint32_t c : mesh.vertexCorners[vi]) { at[c] = uint32_t(local.size()); local.push_back(c); }
    Groups charts(local.size());
    for (const auto& [root, members] : islands) for (uint32_t vi : members) {
        const auto around = mesh.vertexCorners[vi];
        for (size_t i = 0; i < around.size(); ++i) {
            for (size_t j = 0; j < i; ++j) if (sameUV(mesh, around[i], around[j])) { charts.join(at[around[i]], at[around[j]]); break; }
            const uint32_t next = mesh.cornerNext[around[i]];
            if (shrinks[work.edgeOf(around[i])]) charts.join(at[around[i]], at[next]);
        }
    }
    std::map<std::pair<uint32_t, uint32_t>, std::vector<uint32_t>> chartVertices; // chart, vertex -> corners
    for (uint32_t i = 0; i < local.size(); ++i) chartVertices[{charts.root(i), mesh.cornerVert[local[i]]}].push_back(local[i]);
    std::unordered_map<uint32_t, Mix> average;
    std::unordered_map<uint32_t, double> parts;
    for (const auto& [key, corners] : chartVertices) parts[key.first] += 1;
    for (const auto& [key, corners] : chartVertices) for (uint32_t c : corners)
        average[key.first].add(Mix::of(c), 1.0 / (parts[key.first] * double(corners.size())));

    for (uint32_t fi : faces) {
        const auto before = work.change(fi).corners;
        std::vector<Rework::Corner> after;
        const uint32_t start = mesh.faces[fi].cornerStart;
        for (size_t k = 0; k < before.size(); ++k) {
            const uint32_t c = start + uint32_t(k), vi = mesh.cornerVert[c];
            auto corner = before[k];
            if (touched[vi]) {
                corner.vertex = mesh.vertices[vertices.root(vi)].id;
                if (islands.at(vertices.root(vi)).size() > 1) corner.mix = average.at(charts.root(at.at(c)));
            }
            // The last corner of a run leaves along the edge that stays.
            if (!after.empty() && after.back().vertex == corner.vertex) after.back() = corner; else after.push_back(corner);
        }
        // A run around the end of the loop has its last corner at the front.
        if (after.size() > 1 && after.front().vertex == after.back().vertex) after.pop_back();
        if (after.size() < 3) after.clear();
        work.change(fi).corners = std::move(after);
    }
}

// Joins flat neighbors one edge at a time, always leaving simple outlines.
struct Dissolver {
    const PGMeshOpaque& mesh;
    Rework& work;
    double angle;
    bool keepBorders;
    std::vector<uint8_t> inside;
    std::unordered_map<uint32_t, std::vector<uint32_t>> loops; // group -> corners of its outline
    Groups groups;
    std::vector<PGVec3d> normals;
    const std::set<uint32_t>* only = nullptr; // edges to remove, whatever the angle

    Dissolver(const PGMeshOpaque& m, Rework& w, double a, bool keep) : mesh(m), work(w), angle(a), keepBorders(keep), inside(m.faces.size()), groups(m.faces.size()), normals(m.faces.size()) {}

    bool open(uint32_t ei) const {
        const auto uses = mesh.edgeCorners[ei];
        if (uses.size() != 2 || mesh.cornerTwin[uses[0]] != uses[1]) return false;
        const uint32_t a = uses[0], b = uses[1], f = mesh.cornerFace[a], g = mesh.cornerFace[b];
        if (f == g || !inside[f] || !inside[g]) return false;
        if (only) return only->count(ei) > 0;
        if (dot(normals[f], normals[g]) < std::cos(angle) - 1e-12) return false;
        if (!keepBorders) return true;
        return !mesh.edges[ei].flags && mesh.faces[f].materialSlot == mesh.faces[g].materialSlot &&
            !((mesh.faces[f].flags ^ mesh.faces[g].flags) & PG_FACE_SMOOTH) &&
            sameUV(mesh, a, mesh.cornerNext[b]) && sameUV(mesh, b, mesh.cornerNext[a]) &&
            sameColor(mesh, a, mesh.cornerNext[b]) && sameColor(mesh, b, mesh.cornerNext[a]);
    }

    bool join(uint32_t ei) {
        uint32_t ca = mesh.edgeCorners[ei][0], cb = mesh.edgeCorners[ei][1];
        const uint32_t ra = groups.root(mesh.cornerFace[ca]), rb = groups.root(mesh.cornerFace[cb]);
        if (ra == rb) return false;
        auto &A = loops.at(ra), &B = loops.at(rb);
        const size_t na = A.size(), nb = B.size();
        size_t i = std::find(A.begin(), A.end(), ca) - A.begin(), j = std::find(B.begin(), B.end(), cb) - B.begin();
        if (i == na || j == nb) return false;
        // The shared chain runs forward in A and backward in B.
        size_t length = 1;
        while (length < std::min(na, nb) && mesh.cornerTwin[A[(i + na - 1) % na]] == B[(j + 1) % nb]) { i = (i + na - 1) % na; j = (j + 1) % nb; ++length; }
        while (length < std::min(na, nb) && mesh.cornerTwin[A[(i + length) % na]] == B[(j + 2 * nb - length) % nb]) ++length;
        if (na + nb - 2 * length < 3 || na + nb - 2 * length > 8192 || length >= na || length >= nb) return false;
        std::vector<uint32_t> out;
        std::set<uint32_t> seen;
        for (size_t k = length; k < na; ++k) out.push_back(A[(i + k) % na]);
        for (size_t k = 1; k <= nb - length; ++k) out.push_back(B[(j + k) % nb]);
        for (uint32_t c : out) if (!seen.insert(mesh.cornerVert[c]).second) return false;
        std::vector<PGVec3d> points;
        for (uint32_t c : out) points.push_back(mesh.vertices[mesh.cornerVert[c]].position);
        const auto normal = computeNewellNormal(points);
        if (!(dot(normal, normals[mesh.cornerFace[ca]]) > 0) ||
            !(dot(normal, normals[mesh.cornerFace[cb]]) > 0) ||
            isPolygonSelfCrossing2D(points, normal, mesh.tolerance)) return false;
        groups.join(ra, rb);
        const uint32_t root = groups.root(ra);
        loops.erase(ra);
        loops.erase(rb);
        loops[root] = std::move(out);
        return true;
    }

    // Is the value at `c` what a straight line between its new neighbors gives?
    bool straight(uint32_t before, uint32_t c, uint32_t after, double t) const {
        auto on = [&](PGVec2f a, PGVec2f m, PGVec2f b) {
            const auto p = lerpUV(a, b, t);
            return std::abs(p.x - m.x) <= 1e-4f && std::abs(p.y - m.y) <= 1e-4f;
        };
        if (!on(mesh.corners[before].uv, mesh.corners[c].uv, mesh.corners[after].uv)) return false;
        if (mesh.layers) {
            for (const auto& map : mesh.layers->uv.maps) if (map.data && !on(map.data->uv[before], map.data->uv[c], map.data->uv[after])) return false;
            for (const auto& map : mesh.layers->color.maps) if (map.data) {
                const auto &a = map.data->color[before], &m = map.data->color[c], &b = map.data->color[after];
                const float s = float(t);
                if (std::abs(std::lerp(a.x, b.x, s) - m.x) + std::abs(std::lerp(a.y, b.y, s) - m.y) + std::abs(std::lerp(a.z, b.z, s) - m.z) > 1e-3f) return false;
            }
        }
        return true;
    }

    size_t run(const std::vector<uint32_t>& faces) {
        for (uint32_t fi : faces) {
            inside[fi] = 1;
            normals[fi] = computeNewellNormal(facePoints(mesh, fi));
            auto& loop = loops[fi];
            for (uint32_t k = 0; k < mesh.faces[fi].cornerCount; ++k) loop.push_back(mesh.faces[fi].cornerStart + k);
        }
        std::vector<std::pair<double, uint32_t>> order;
        for (uint32_t ei = 0; ei < mesh.edges.size(); ++ei) if (open(ei)) {
            const auto uses = mesh.edgeCorners[ei];
            const double bend = 1 - dot(normals[mesh.cornerFace[uses[0]]], normals[mesh.cornerFace[uses[1]]]);
            order.push_back({std::round(bend * 1e9), ei});
        }
        std::sort(order.begin(), order.end());
        size_t joined = 0;
        for (bool again = true; again;) {
            again = false;
            for (const auto& [bend, ei] : order) if (join(ei)) { ++joined; again = true; }
        }

        // Vertices part way along an outline that no longer bends there.
        std::unordered_map<uint32_t, uint32_t> degree;
        std::unordered_map<uint32_t, std::vector<uint32_t>> owners; // vertex -> groups
        std::set<uint32_t> candidates;
        for (const auto& [root, loop] : loops) for (uint32_t c : loop) { owners[mesh.cornerVert[c]].push_back(root); candidates.insert(mesh.cornerVert[c]); }
        if (only) {
            std::set<uint32_t> along;
            for (uint32_t ei : *only) for (uint64_t v : {mesh.edges[ei].v0, mesh.edges[ei].v1}) if (candidates.count(mesh.vertIndex.at(v))) along.insert(mesh.vertIndex.at(v));
            candidates = std::move(along);
        }
        for (uint32_t v : candidates) {
            uint32_t left = 0;
            for (uint32_t ei : mesh.vertexEdges[v]) {
                const auto uses = mesh.edgeCorners[ei];
                const bool gone = uses.size() == 2 && inside[mesh.cornerFace[uses[0]]] && inside[mesh.cornerFace[uses[1]]] &&
                    groups.root(mesh.cornerFace[uses[0]]) == groups.root(mesh.cornerFace[uses[1]]);
                if (!gone) ++left;
            }
            degree[v] = left;
        }
        size_t dropped = 0;
        std::set<EdgeKey, decltype([](const EdgeKey& x, const EdgeKey& y) { return std::pair(x.a, x.b) < std::pair(y.a, y.b); })> bridges;
        for (uint32_t v : candidates) {
            if (degree[v] != 2) continue;
            const auto& roots = owners[v];
            size_t outside = 0;
            for (uint32_t c : mesh.vertexCorners[v]) outside += !inside[mesh.cornerFace[c]];
            if (outside || roots.empty() || roots.size() > 2) continue;
            struct Place { uint32_t root; size_t at; uint32_t before, here, after; };
            std::vector<Place> places;
            bool good = true;
            for (uint32_t root : roots) {
                const auto& loop = loops.at(root);
                size_t at = 0;
                while (mesh.cornerVert[loop[at]] != v) ++at;
                const uint32_t before = loop[(at + loop.size() - 1) % loop.size()], here = loop[at], after = loop[(at + 1) % loop.size()];
                places.push_back({root, at, before, here, after});
                const auto a = mesh.vertices[mesh.cornerVert[before]].position, m = mesh.vertices[v].position, b = mesh.vertices[mesh.cornerVert[after]].position;
                const double whole = dist(a, m) + dist(m, b);
                good = good && loop.size() > 3 && dot(normalize(sub(m, a)), normalize(sub(b, m))) >= std::cos(angle) - 1e-12 &&
                    mesh.edges[work.edgeOf(before)].flags == mesh.edges[work.edgeOf(here)].flags &&
                    (!keepBorders || straight(before, here, after, dist(a, m) / whole));
            }
            if (!good) continue;
            const EdgeKey bridge(mesh.corners[places[0].before].vertexID, mesh.corners[places[0].after].vertexID);
            bool taken = bridges.count(bridge);
            for (uint32_t ei : mesh.vertexEdges[mesh.cornerVert[places[0].before]]) taken = taken || EdgeKey(mesh.edges[ei].v0, mesh.edges[ei].v1) == bridge;
            if (taken) continue;
            bridges.insert(bridge);
            for (const auto& p : places) loops.at(p.root).erase(loops.at(p.root).begin() + long(p.at));
            ++dropped;
        }

        for (uint32_t fi : faces) {
            const uint32_t root = groups.root(fi);
            if (root != fi) { work.remove(fi); continue; }
            const auto& loop = loops.at(root);
            auto& face = work.change(fi);
            face.selected = true;
            if (joined + dropped == 0) continue;
            face.keepNormals = !only;
            face.corners.clear();
            for (uint32_t c : loop) face.corners.push_back(work.original(c));
        }
        return joined + dropped;
    }
};

// One level of even subdivision seen from behind: the middle of every old face,
// the middle of every old edge, and the old corners.
struct Unsubdivider {
    const PGMeshOpaque& mesh;
    Rework& work;
    std::vector<uint8_t> inside;

    bool closedInside(uint32_t v) const {
        for (uint32_t c : mesh.vertexCorners[v]) if (!inside[mesh.cornerFace[c]] || mesh.cornerTwin[c] == kInvalidIdx || mesh.cornerTwin[mesh.cornerPrev[c]] == kInvalidIdx) return false;
        return true;
    }

    // Colors the vertices of a part in two, joined along edges or across quads.
    bool color(const std::vector<uint32_t>& part, bool across, std::unordered_map<uint32_t, int>& out, int onlyWhere, const std::unordered_map<uint32_t, int>* filter) const {
        std::unordered_map<uint32_t, std::vector<uint32_t>> links;
        for (uint32_t fi : part) {
            const uint32_t s = mesh.faces[fi].cornerStart;
            for (uint32_t k = 0; k < 4; ++k) {
                const uint32_t a = mesh.cornerVert[s + k], b = mesh.cornerVert[s + (k + (across ? 2 : 1)) % 4];
                if (filter && filter->at(a) != onlyWhere) continue;
                links[a].push_back(b);
                links[b].push_back(a);
            }
        }
        std::vector<uint32_t> starts;
        for (const auto& [v, list] : links) starts.push_back(v);
        std::sort(starts.begin(), starts.end());
        for (uint32_t start : starts) {
            if (out.count(start)) continue;
            if (across && !out.empty()) return false; // two answers would be possible
            out[start] = 0;
            std::vector<uint32_t> queue{start};
            for (size_t i = 0; i < queue.size(); ++i) for (uint32_t n : links[queue[i]]) {
                auto [it, fresh] = out.emplace(n, 1 - out[queue[i]]);
                if (fresh) queue.push_back(n); else if (it->second == out[queue[i]]) return false;
            }
        }
        return true;
    }

    void part(const std::vector<uint32_t>& faces) {
        const uint64_t first = mesh.faces[faces[0]].id;
        for (uint32_t fi : faces) if (mesh.faces[fi].cornerCount != 4)
            refuseTool(PG_DOMAIN_FACE, mesh.faces[fi].id, "Face " + std::to_string(mesh.faces[fi].id) + " is not a quad. Only evenly subdivided faces can be joined back.");
        auto stuck = [&] { refuseTool(PG_DOMAIN_FACE, first, "The faces around face " + std::to_string(first) + " are not an even subdivision, so there is no coarser shape to go back to. Select only subdivided faces."); };
        std::unordered_map<uint32_t, int> sides;
        if (!color(faces, false, sides, 0, nullptr)) stuck();
        std::unordered_map<uint32_t, uint32_t> uses;
        for (uint32_t fi : faces) for (uint32_t k = 0; k < 4; ++k) ++uses[mesh.cornerVert[mesh.faces[fi].cornerStart + k]];

        struct Answer { double bend; uint32_t oldest; int edge, center; std::unordered_map<uint32_t, int> roles; };
        std::unique_ptr<Answer> best;
        for (int edge : {0, 1}) {
            bool good = true;
            for (const auto& [v, side] : sides) if (side == edge && uses[v] != (closedInside(v) ? 4u : 2u)) { good = false; break; }
            std::unordered_map<uint32_t, int> roles;
            if (!good || !color(faces, true, roles, 1 - edge, &sides)) continue;
            for (int center : {0, 1}) {
                bool closed = true;
                uint32_t oldest = kInvalidIdx;
                for (const auto& [v, role] : roles) {
                    if (role == center) closed = closed && uses[v] >= 3 && closedInside(v); else oldest = std::min(oldest, v);
                }
                if (!closed) continue;
                // An edge middle lies on the line between the corners it joined.
                double bend = 0;
                std::unordered_map<uint32_t, PGVec3d> pull;
                for (uint32_t fi : faces) for (uint32_t k = 0; k < 4; ++k) {
                    const uint32_t c = mesh.faces[fi].cornerStart + k, v = mesh.cornerVert[c];
                    if (sides.at(v) != edge) continue;
                    for (uint32_t n : {mesh.cornerVert[mesh.cornerNext[c]], mesh.cornerVert[mesh.cornerPrev[c]]})
                        if (roles.at(n) != center) pull[v] = add(pull[v], normalize(sub(mesh.vertices[n].position, mesh.vertices[v].position)));
                }
                for (const auto& [v, sum] : pull) bend += length(sum) / double(uses[v]);
                bend = std::round(bend / double(std::max<size_t>(1, pull.size())) * 1e6);
                if (!best || std::pair(bend, oldest) < std::pair(best->bend, best->oldest)) best = std::make_unique<Answer>(Answer{bend, oldest, edge, center, roles});
            }
        }
        if (!best) stuck();

        for (uint32_t fi : faces) for (uint32_t k = 0; k < 4; ++k) {
            const uint32_t start = mesh.faces[fi].cornerStart + k, v = mesh.cornerVert[start];
            if (sides.at(v) == best->edge || best->roles.at(v) != best->center || mesh.vertexCorners[v][0] != start) continue;
            std::vector<uint32_t> around;
            for (uint32_t c = start;;) { around.push_back(c); c = mesh.cornerTwin[mesh.cornerPrev[c]]; if (c == start) break; }
            uint32_t keep = mesh.cornerFace[start];
            std::vector<Rework::Corner> loop;
            for (size_t i = 0; i < around.size(); ++i) {
                const uint32_t face = mesh.cornerFace[around[i]], corner = mesh.cornerNext[mesh.cornerNext[around[i]]];
                keep = std::min(keep, face);
                if (mesh.faces[face].materialSlot != mesh.faces[keep].materialSlot)
                    refuseTool(PG_DOMAIN_FACE, mesh.faces[face].id, "Faces with different materials would become one at face " + std::to_string(mesh.faces[face].id) + ". Give them one material or leave them out.");
                loop.push_back(work.original(corner));
                const uint32_t middle = mesh.cornerNext[corner], mv = mesh.cornerVert[middle];
                bool everyFace = true;
                for (uint32_t c : mesh.vertexCorners[mv]) everyFace = everyFace && inside[mesh.cornerFace[c]];
                if (!everyFace) loop.push_back(work.original(mesh.cornerNext[around[(i + 1) % around.size()]]));
            }
            for (uint32_t c : around) if (mesh.cornerFace[c] != keep) work.remove(mesh.cornerFace[c]);
            auto& face = work.change(keep);
            face.corners = std::move(loop);
            face.selected = face.keepNormals = true;
        }
    }

    void run(const std::vector<uint32_t>& faces) {
        for (uint32_t fi : faces) inside[fi] = 1;
        std::vector<uint8_t> seen(mesh.faces.size());
        for (uint32_t start : faces) {
            if (seen[start]) continue;
            std::vector<uint32_t> found{start};
            seen[start] = 1;
            for (size_t i = 0; i < found.size(); ++i) for (uint32_t k = 0; k < mesh.faces[found[i]].cornerCount; ++k) {
                const uint32_t twin = mesh.cornerTwin[mesh.faces[found[i]].cornerStart + k];
                if (twin == kInvalidIdx) continue;
                const uint32_t n = mesh.cornerFace[twin];
                if (inside[n] && !seen[n]) { seen[n] = 1; found.push_back(n); }
            }
            std::sort(found.begin(), found.end());
            part(found);
        }
    }
};

// Several passes made one edit: list what differs between the first and last mesh.
void describeWhole(const PGMeshOpaque& before, const PGMeshOpaque& after, PGToolResult* out) {
    RemapBuilder remap;
    for (const auto& v : before.vertices) if (!after.vertIndex.count(v.id)) remap.deletedVertices.push_back(v.id);
    for (const auto& e : before.edges) if (!after.edgeIndex.count(e.id)) remap.deletedEdges.push_back(e.id);
    for (const auto& f : before.faces) if (!after.faceIndex.count(f.id)) remap.deletedFaces.push_back(f.id);
    for (const auto& e : after.edges) if (!before.edgeIndex.count(e.id)) remap.createdEdges.push_back(e.id);
    remap.selectedResult.assign(out->remap.selectedResult.ids, out->remap.selectedResult.ids + out->remap.selectedResult.count);
    pg_remap_table_free(&out->remap);
    remap.flush(&out->remap);
}
} // namespace

void pg_tool_result_free(PGToolResult* result) {
    if (!result) return;
    pg_remap_table_free(&result->remap);
    pg_diagnostic_list_free(&result->diagnostics);
    std::free(result->sources.items);
    result->sources = {nullptr, 0};
}

PGStatus pg_mesh_collapse(PGMeshRef mesh, PGDomain domain, const uint64_t* ids, size_t count, PGToolResult* out) {
    return runTool(mesh, out, "Mesh.collapse", [&] {
        if (domain != PG_DOMAIN_EDGE && domain != PG_DOMAIN_FACE) refuseTool(domain, 0, "Select edges or faces to collapse.", PG_ERR_INVALID_ARGUMENT);
        const auto selected = toolSelection(*mesh, domain, ids, count, "Select edges or faces to collapse.");
        Rework work(*mesh);
        collapse(*mesh, domain, selected, work);
        return work.publish(out, "Collapse a smaller part, or leave this place out of the selection.");
    });
}

PGStatus pg_mesh_limited_dissolve(PGMeshRef mesh, const uint64_t* faceIDs, size_t count, double angle, bool keepBorders, PGToolResult* out) {
    return runTool(mesh, out, "Mesh.limitedDissolve", [&] {
        if (!(angle >= 0 && angle <= kPi)) refuseTool(PG_DOMAIN_FACE, 0, "Choose an angle from 0 to 180 degrees.", PG_ERR_INVALID_ARGUMENT);
        const auto faces = toolSelection(*mesh, PG_DOMAIN_FACE, faceIDs, count, "Select faces to simplify.");
        Rework work(*mesh);
        if (!Dissolver(*mesh, work, angle, keepBorders).run(faces))
            refuseTool(PG_DOMAIN_FACE, 0, "Nothing here is flatter than this angle. Raise the angle, or let it join across borders.");
        return work.publish(out, "Use a smaller angle.");
    });
}

PGStatus pg_mesh_unsubdivide(PGMeshRef mesh, const uint64_t* faceIDs, size_t count, uint32_t levels, PGToolResult* out) {
    return runTool(mesh, out, "Mesh.unsubdivide", [&] {
        if (levels < 1 || levels > 8) refuseTool(PG_DOMAIN_FACE, 0, "Choose 1 to 8 levels.", PG_ERR_INVALID_ARGUMENT);
        auto faces = toolSelection(*mesh, PG_DOMAIN_FACE, faceIDs, count, "Select subdivided faces.");
        PGMeshRef current = mesh;
        pg_mesh_retain(current);
        struct Release { PGMeshRef& ref; ~Release() { if (ref) pg_mesh_release(ref); } } release{current};
        for (uint32_t level = 0; level < levels; ++level) {
            Rework work(*current);
            Unsubdivider{*current, work, std::vector<uint8_t>(current->faces.size())}.run(faces);
            PGToolResult step{};
            struct Free { PGToolResult& r; ~Free() { pg_tool_result_free(&r); } } free{step};
            work.publish(&step, "Undo fewer levels.");
            pg_mesh_release(current);
            current = step.mesh;
            faces = toolSelection(*current, PG_DOMAIN_FACE, step.remap.selectedResult.ids, step.remap.selectedResult.count, "Nothing is left to join.");
            if (level + 1 == levels) std::swap(out->remap, step.remap);
        }
        describeWhole(*mesh, *current, out);
        out->mesh = std::exchange(current, nullptr);
        return PG_OK;
    });
}

PGStatus pg_mesh_delete_edge_loops(PGMeshRef mesh, const uint64_t* edgeIDs, size_t count, bool whole, PGToolResult* out) {
    return runTool(mesh, out, "Mesh.deleteEdgeLoops", [&] {
        const auto selected = toolSelection(*mesh, PG_DOMAIN_EDGE, edgeIDs, count, "Select an edge of each loop to delete.");
        std::set<uint32_t> edges(selected.begin(), selected.end());
        if (whole) {
            std::set<uint32_t> walked;
            for (uint32_t ei : selected) {
                if (walked.count(ei)) continue;
                PGIDList loop{nullptr, 0};
                struct Free { PGIDList& l; ~Free() { pg_id_list_free(&l); } } free{loop};
                if (pg_mesh_select_loop(mesh, mesh->edges[ei].id, &loop) != PG_OK) continue;
                for (size_t i = 0; i < loop.count; ++i) walked.insert(mesh->edgeIndex.at(loop.ids[i]));
            }
            edges.insert(walked.begin(), walked.end());
        }
        std::set<uint32_t> beside;
        for (uint32_t ei : edges) {
            const auto uses = mesh->edgeCorners[ei];
            if (uses.size() != 2) refuseTool(PG_DOMAIN_EDGE, mesh->edges[ei].id, "Edge " + std::to_string(mesh->edges[ei].id) + " is on an open border, so there is no second face to join. Select an edge inside the surface.");
            for (uint32_t c : uses) beside.insert(mesh->cornerFace[c]);
        }
        Rework work(*mesh);
        Dissolver tool(*mesh, work, 3.14159265358979323846, false);
        tool.only = &edges;
        tool.run({beside.begin(), beside.end()});
        for (uint32_t ei : edges) {
            const auto uses = mesh->edgeCorners[ei];
            if (tool.groups.root(mesh->cornerFace[uses[0]]) != tool.groups.root(mesh->cornerFace[uses[1]]))
                refuseTool(PG_DOMAIN_EDGE, mesh->edges[ei].id, "The faces beside edge " + std::to_string(mesh->edges[ei].id) + " cannot become one face without it. Choose another loop.");
        }
        return work.publish(out, "Choose another loop.");
    });
}
