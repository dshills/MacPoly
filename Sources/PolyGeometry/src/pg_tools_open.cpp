#include "pg_rework.hpp"

using namespace pg;

// Tools that open the surface or give it thickness: rip, offset edge loops and solidify.
namespace {

PGVec3d faceNormal(const PGMeshOpaque& mesh, uint32_t fi) { return computeNewellNormal(facePoints(mesh, fi)); }

struct Ripper {
    const PGMeshOpaque& mesh;
    Rework& work;
    std::vector<uint8_t> path;
    std::set<uint32_t> edges;

    void take(uint32_t ei) { path[ei] = 1; edges.insert(ei); }

    // Edge pairs through a vertex, straightest first. At a border one edge is enough.
    void through(uint32_t vi, uint32_t choice) {
        const uint64_t id = mesh.vertices[vi].id;
        const auto fans = fansAround(mesh, vi, [](uint32_t) { return false; });
        if (fans.empty()) refuseTool(PG_DOMAIN_VERTEX, id, "Vertex " + std::to_string(id) + " has no faces to rip.");
        std::vector<uint32_t> inner;
        bool border = false;
        for (uint32_t ei : mesh.vertexEdges[vi]) if (mesh.edgeCorners[ei].size() == 2) inner.push_back(ei); else border = true;
        auto along = [&](uint32_t ei) {
            const auto& e = mesh.edges[ei];
            return normalize(sub(mesh.vertices[mesh.vertIndex.at(e.v0 == id ? e.v1 : e.v0)].position, mesh.vertices[vi].position));
        };
        std::vector<std::tuple<double, uint64_t, uint32_t, uint32_t>> options;
        if (border) for (uint32_t ei : inner) options.push_back({0, mesh.edges[ei].id, ei, ei});
        else for (size_t i = 0; i < inner.size(); ++i) for (size_t j = i + 1; j < inner.size(); ++j)
            options.push_back({std::round(dot(along(inner[i]), along(inner[j])) * 1e6), std::min(mesh.edges[inner[i]].id, mesh.edges[inner[j]].id), inner[i], inner[j]});
        if (options.empty()) refuseTool(PG_DOMAIN_VERTEX, id, "Vertex " + std::to_string(id) + " belongs to one face only, so there is nothing to rip apart.");
        std::sort(options.begin(), options.end());
        const auto& [score, order, a, b] = options[choice % options.size()];
        take(a);
        take(b);
    }

    void run(double distance, bool fill, bool selectEdges) {
        std::map<uint32_t, std::vector<uint32_t>> at;
        for (uint32_t ei : edges) {
            if (mesh.edgeCorners[ei].size() != 2) refuseTool(PG_DOMAIN_EDGE, mesh.edges[ei].id, "Edge " + std::to_string(mesh.edges[ei].id) + " is on an open border already. Select edges between two faces.");
            for (uint64_t v : {mesh.edges[ei].v0, mesh.edges[ei].v1}) at[mesh.vertIndex.at(v)].push_back(ei);
        }
        for (const auto& [v, list] : at) if (list.size() > 2)
            refuseTool(PG_DOMAIN_VERTEX, mesh.vertices[v].id, "The path branches at vertex " + std::to_string(mesh.vertices[v].id) + ". Select one line of edges.");

        // Walk every line in one direction. `side` is the corner on the half that moves.
        const bool left = distance > 0;
        std::map<uint32_t, uint32_t> side;
        std::vector<uint32_t> starts;
        for (const auto& [v, list] : at) if (list.size() == 1) starts.push_back(v);
        for (const auto& [v, list] : at) if (list.size() == 2) starts.push_back(v);
        for (uint32_t start : starts) for (uint32_t v = start;;) {
            uint32_t next = kInvalidIdx;
            for (uint32_t ei : at[v]) if (!side.count(ei) && (next == kInvalidIdx || mesh.edges[ei].id < mesh.edges[next].id)) next = ei;
            if (next == kInvalidIdx) break;
            uint32_t c = mesh.edgeCorners[next][0];
            if (mesh.cornerVert[c] != v) c = mesh.edgeCorners[next][1];
            side[next] = left ? c : mesh.cornerTwin[c];
            v = mesh.cornerVert[mesh.cornerNext[c]];
        }

        std::map<uint32_t, uint64_t> copies;
        std::set<uint32_t> moving;
        for (const auto& [v, list] : at) {
            const auto fans = fansAround(mesh, v, [&](uint32_t ei) { return path[ei] != 0; });
            if (fans.size() < 2) continue;
            std::set<uint32_t> near;
            PGVec3d way{0, 0, 0};
            for (uint32_t ei : list) {
                const uint32_t c = side.at(ei), n = mesh.cornerNext[c];
                near.insert(mesh.cornerVert[c] == v ? c : n);
                way = add(way, cross(faceNormal(mesh, mesh.cornerFace[c]), normalize(sub(mesh.vertices[mesh.cornerVert[n]].position, mesh.vertices[mesh.cornerVert[c]].position))));
            }
            way = normalize(way);
            if (lengthSq(way) < 0.5) refuseTool(PG_DOMAIN_VERTEX, mesh.vertices[v].id, "There is no clear direction to rip vertex " + std::to_string(mesh.vertices[v].id) + ".");
            const uint64_t copy = work.vertex(add(mesh.vertices[v].position, mul(way, std::abs(distance))), {{v, 1.0}});
            copies[v] = copy;
            for (const auto& fan : fans) {
                if (std::none_of(fan.begin(), fan.end(), [&](uint32_t c) { return near.count(c) > 0; })) continue;
                for (uint32_t c : fan) {
                    const uint32_t fi = mesh.cornerFace[c];
                    auto& corner = work.change(fi).corners[c - mesh.faces[fi].cornerStart];
                    corner.vertex = copy;
                    corner.mix = sampleFace(mesh, fi, work.position(copy), true);
                    moving.insert(c);
                }
            }
            if (!selectEdges) work.selectedVertices.push_back(copy);
        }
        if (copies.empty()) refuseTool(PG_DOMAIN_EDGE, mesh.edges[*edges.begin()].id,
            "One edge inside the surface cannot open, because both of its ends stay closed. Select two or more connected edges, or an edge that reaches the border.");
        for (const auto& [ei, c] : side) {
            const uint32_t n = mesh.cornerNext[c], twin = mesh.cornerTwin[c];
            const uint32_t va = mesh.cornerVert[c], vb = mesh.cornerVert[n], other = mesh.cornerFace[twin];
            const uint64_t a = mesh.vertices[va].id, b = mesh.vertices[vb].id;
            const uint64_t a2 = copies.count(va) ? copies[va] : a, b2 = copies.count(vb) ? copies[vb] : b;
            if (selectEdges) work.selectedEdges.push_back({a2, b2});
            if (!fill) continue;
            // The moved face runs a2 to b2 and the other one b to a.
            Rework::Face gap{other, {}, 1};
            auto put = [&](uint64_t id, uint32_t edge) { gap.corners.push_back({id, sampleFace(mesh, other, work.position(id), true), edge}); };
            put(a, ei);
            put(b, kInvalidIdx);
            if (b2 != b) put(b2, ei);
            if (a2 != a) put(a2, kInvalidIdx);
            if (a2 == a) gap.corners.back().edge = b2 == b ? kInvalidIdx : ei;
            work.added.push_back(std::move(gap));
        }
    }
};

struct LoopOffset {
    const PGMeshOpaque& mesh;
    Rework& work;
    double width;
    std::vector<uint8_t> path;
    std::unordered_map<uint32_t, uint32_t> degree;
    std::map<std::pair<uint32_t, uint32_t>, std::pair<double, int>> slides; // edge, vertex -> sum of factors
    std::map<std::pair<uint32_t, uint32_t>, uint64_t> splits;

    PGVec3d at(uint32_t v) const { return mesh.vertices[v].position; }
    uint32_t in(uint32_t c) const { return work.edgeOf(mesh.cornerPrev[c]); }
    uint32_t out(uint32_t c) const { return work.edgeOf(c); }
    bool full(uint32_t v) const { return degree.at(v) > 1; }

    void need(uint32_t ei, uint32_t v, double sine) {
        auto& s = slides[{ei, v}];
        if (sine > 0) { s.first += 1 / std::max(0.3, sine); ++s.second; }
    }

    void run(const std::vector<uint32_t>& selected) {
        path.resize(mesh.edges.size());
        for (uint32_t ei : selected) {
            if (mesh.edgeCorners[ei].empty()) refuseTool(PG_DOMAIN_EDGE, mesh.edges[ei].id, "Edge " + std::to_string(mesh.edges[ei].id) + " has no face beside it.");
            path[ei] = 1;
            ++degree[mesh.vertIndex.at(mesh.edges[ei].v0)];
            ++degree[mesh.vertIndex.at(mesh.edges[ei].v1)];
        }
        std::vector<uint32_t> corners;
        std::set<uint32_t> faces;
        for (const auto& [v, d] : degree) for (uint32_t c : mesh.vertexCorners[v]) { corners.push_back(c); faces.insert(mesh.cornerFace[c]); }
        std::sort(corners.begin(), corners.end());
        for (uint32_t c : corners) {
            const uint32_t v = mesh.cornerVert[c], a = in(c), b = out(c);
            const auto toA = normalize(sub(at(mesh.cornerVert[mesh.cornerPrev[c]]), at(v))), toB = normalize(sub(at(mesh.cornerVert[mesh.cornerNext[c]]), at(v)));
            const double sine = length(cross(toA, toB));
            if (path[b] && !path[a]) need(a, v, sine);
            if (path[a] && !path[b]) need(b, v, sine);
            if (!path[a] && !path[b] && full(v)) { need(a, v, 0); need(b, v, 0); }
        }
        std::unordered_map<uint32_t, double> taken;
        double limit = std::numeric_limits<double>::infinity();
        uint32_t tight = 0;
        for (const auto& [key, s] : slides) {
            const auto ei = key.first;
            const double room = 0.999 * dist(at(mesh.vertIndex.at(mesh.edges[ei].v0)), at(mesh.vertIndex.at(mesh.edges[ei].v1)));
            const double sum = taken[ei] += s.second ? s.first / s.second : 1;
            if (room / sum < limit) { limit = room / sum; tight = ei; }
        }
        if (width > limit) {
            char text[200];
            std::snprintf(text, sizeof(text), "An offset of %.4g m is too wide at edge %llu. The largest offset that fits is %.4g m.",
                          width, (unsigned long long)mesh.edges[tight].id, std::floor(limit * 1e6) / 1e6);
            refuseTool(PG_DOMAIN_EDGE, mesh.edges[tight].id, text, PG_ERR_COLLISION, width, limit);
        }
        for (const auto& [key, s] : slides) {
            const auto& e = mesh.edges[key.first];
            const uint32_t v = key.second, a = mesh.vertIndex.at(e.v0), w = a == v ? mesh.vertIndex.at(e.v1) : a;
            const double t = width * (s.second ? s.first / s.second : 1) / dist(at(v), at(w));
            splits[key] = work.vertex(lerp(at(v), at(w), t), {{v, 1 - t}, {w, t}});
        }
        for (uint32_t fi : faces) cut(fi);
    }

    void cut(uint32_t fi) {
        const auto& f = mesh.faces[fi];
        const auto normal = faceNormal(mesh, fi);
        auto corner = [&](uint64_t id, uint32_t edge) { return Rework::Corner{id, sampleFace(mesh, fi, work.position(id)), edge}; };
        std::vector<std::vector<Rework::Corner>> kept(f.cornerCount);
        std::vector<Rework::Face> extra;
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            const uint32_t c = f.cornerStart + k, v = mesh.cornerVert[c], a = in(c), b = out(c);
            auto& list = kept[k];
            if (!degree.count(v)) { list.push_back(work.original(c)); continue; }
            const auto sa = splits.find({a, v}), sb = splits.find({b, v});
            if (path[a] && path[b]) {
                const auto na = normalize(cross(normal, sub(at(v), at(mesh.cornerVert[mesh.cornerPrev[c]])))), nb = normalize(cross(normal, sub(at(mesh.cornerVert[mesh.cornerNext[c]]), at(v))));
                const double scale = 1 + dot(na, nb);
                if (scale < 0.05) refuseTool(PG_DOMAIN_VERTEX, mesh.vertices[v].id, "The selected edges turn too sharply at vertex " + std::to_string(mesh.vertices[v].id) + ".");
                list.push_back(corner(work.vertex(add(at(v), mul(add(na, nb), width / scale)), {{v, 1.0}}), kInvalidIdx));
            } else if (path[b]) {
                list.push_back(corner(sa->second, kInvalidIdx));
            } else if (path[a]) {
                list.push_back(corner(sb->second, b));
            } else if (full(v)) {
                list.push_back(corner(sa->second, kInvalidIdx));
                list.push_back(corner(sb->second, b));
                extra.push_back({fi, {corner(sa->second, a), work.original(c), corner(sb->second, kInvalidIdx)}});
            } else {
                if (sa != splits.end()) list.push_back(corner(sa->second, a));
                list.push_back(work.original(c));
                if (sb != splits.end()) list.push_back(corner(sb->second, b));
            }
        }
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            const uint32_t c = f.cornerStart + k, n = mesh.cornerNext[c], ei = out(c);
            if (!path[ei]) continue;
            auto qa = kept[k].back(), qb = kept[(k + 1) % f.cornerCount].front();
            auto first = work.original(c), second = work.original(n);
            second.edge = path[out(n)] ? kInvalidIdx : out(n);
            qb.edge = kInvalidIdx;
            qa.edge = path[in(c)] ? kInvalidIdx : in(c);
            work.selectedEdges.push_back({qa.vertex, qb.vertex});
            extra.push_back({fi, {first, second, qb, qa}});
        }
        auto& face = work.change(fi);
        face.corners.clear();
        for (auto& list : kept) for (auto& c : list) face.corners.push_back(std::move(c));
        for (auto& e : extra) work.added.push_back(std::move(e));
    }
};

// With a bar width, every face gets an opening and only bars along its edges stay.
void solidify(const PGMeshOpaque& mesh, const std::vector<uint32_t>& selected, double thickness, Rework& work, double bar = 0) {
    std::vector<uint8_t> inside(mesh.faces.size());
    std::set<uint32_t> touched;
    for (uint32_t fi : selected) {
        inside[fi] = 1;
        for (uint32_t k = 0; k < mesh.faces[fi].cornerCount; ++k) touched.insert(mesh.cornerVert[mesh.faces[fi].cornerStart + k]);
    }
    auto rim = [&](uint32_t ei) {
        const auto uses = mesh.edgeCorners[ei];
        return uses.size() != 2 || inside[mesh.cornerFace[uses[0]]] != inside[mesh.cornerFace[uses[1]]];
    };
    std::unordered_map<uint32_t, uint64_t> outer, inner; // by corner
    for (uint32_t v : touched) {
        auto fans = fansAround(mesh, v, rim);
        std::stable_partition(fans.begin(), fans.end(), [&](const auto& fan) { return !inside[mesh.cornerFace[fan[0]]]; });
        for (size_t i = 0; i < fans.size(); ++i) {
            // The rest of the mesh keeps its vertex, and the panel gets a copy.
            const uint64_t id = i == 0 ? mesh.vertices[v].id : work.vertex(mesh.vertices[v].position, {{v, 1.0}});
            const bool panel = inside[mesh.cornerFace[fans[i][0]]];
            PGVec3d way{0, 0, 0};
            for (uint32_t c : fans[i]) {
                const uint32_t fi = mesh.cornerFace[c];
                if (panel) outer[c] = id;
                else if (i > 0) work.change(fi).corners[c - mesh.faces[fi].cornerStart].vertex = id;
                const auto p = mesh.vertices[v].position;
                const auto a = normalize(sub(mesh.vertices[mesh.cornerVert[mesh.cornerPrev[c]]].position, p)), b = normalize(sub(mesh.vertices[mesh.cornerVert[mesh.cornerNext[c]]].position, p));
                way = add(way, mul(faceNormal(mesh, fi), std::acos(std::clamp(dot(a, b), -1.0, 1.0))));
            }
            if (!panel) continue;
            way = normalize(way);
            double slope = 0;
            for (uint32_t c : fans[i]) slope += dot(way, faceNormal(mesh, mesh.cornerFace[c])) / double(fans[i].size());
            if (slope < 0.05) refuseTool(PG_DOMAIN_VERTEX, mesh.vertices[v].id, "The faces around vertex " + std::to_string(mesh.vertices[v].id) + " fold back on each other, so there is no side to thicken.");
            const uint64_t copy = work.vertex(sub(mesh.vertices[v].position, mul(way, thickness / std::max(0.2, slope))), {{v, 1.0}});
            for (uint32_t c : fans[i]) inner[c] = copy;
        }
    }
    const bool grows = thickness < 0; // the copy is then the outside
    if (bar > 0) {
        double limit = std::numeric_limits<double>::infinity();
        uint64_t tight = 0;
        struct Window { std::vector<PGVec3d> shift; };
        std::vector<Window> windows;
        for (uint32_t fi : selected) {
            const auto& f = mesh.faces[fi];
            const auto points = facePoints(mesh, fi);
            const auto normal = computeNewellNormal(points);
            const uint32_t n = f.cornerCount;
            Window window;
            for (uint32_t k = 0; k < n; ++k) {
                const auto &p = points[k];
                const auto na = normalize(cross(normal, sub(p, points[(k + n - 1) % n]))), nb = normalize(cross(normal, sub(points[(k + 1) % n], p)));
                const double scale = 1 + dot(na, nb);
                if (scale < 0.05) refuseTool(PG_DOMAIN_FACE, f.id, "Face " + std::to_string(f.id) + " has a corner too sharp for an opening.");
                window.shift.push_back(mul(add(na, nb), 1 / scale));
            }
            for (uint32_t k = 0; k < n; ++k) {
                const uint32_t next = (k + 1) % n, c = f.cornerStart + k;
                const auto way = normalize(sub(points[next], points[k]));
                const double used = dot(sub(window.shift[k], window.shift[next]), way);
                for (const auto* side : {&outer, &inner}) {
                    const double room = dot(sub(work.position(side->at(f.cornerStart + next)), work.position(side->at(c))), way);
                    if (room <= 0) refuseTool(PG_DOMAIN_FACE, f.id, "The thickness is larger than face " + std::to_string(f.id) + " has room for. Use a smaller thickness.");
                    if (used > 1e-12 && 0.999 * room / used < limit) { limit = 0.999 * room / used; tight = f.id; }
                }
            }
            windows.push_back(std::move(window));
        }
        if (bar > limit) {
            char text[200];
            std::snprintf(text, sizeof(text), "Bars of %.4g m leave no opening in face %llu. The widest that fit are %.4g m.", bar, (unsigned long long)tight, std::floor(limit * 1e6) / 1e6);
            refuseTool(PG_DOMAIN_FACE, tight, text, PG_ERR_COLLISION, bar, limit);
        }
        for (size_t i = 0; i < selected.size(); ++i) {
            const uint32_t fi = selected[i];
            const auto& f = mesh.faces[fi];
            // front and back corners of the opening
            std::vector<Rework::Corner> front, back;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                const uint32_t c = f.cornerStart + k;
                const auto step = mul(windows[i].shift[k], bar);
                const auto mix = sampleFace(mesh, fi, add(mesh.vertices[mesh.cornerVert[c]].position, step));
                std::vector<std::pair<uint32_t, double>> from;
                for (const auto& [corner, w] : mix.terms) from.push_back({mesh.cornerVert[corner], w});
                front.push_back({work.vertex(add(work.position(outer.at(c)), step), from), mix});
                back.push_back({work.vertex(add(work.position(inner.at(c)), step), from), mix});
            }
            auto put = [&](std::vector<Rework::Corner> corners, int facing) {
                if (grows) {
                    // Turned over, the edge that leaves a corner is the one that led to it.
                    std::vector<Rework::Corner> turned;
                    for (size_t k = corners.size(); k-- > 0;) { turned.push_back(corners[k]); turned.back().edge = corners[(k + corners.size() - 1) % corners.size()].edge; }
                    corners = std::move(turned);
                }
                work.added.push_back({fi, std::move(corners), facing, false, true});
            };
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                const uint32_t c = f.cornerStart + k, n = mesh.cornerNext[c], ei = work.edgeOf(c), m = (k + 1) % f.cornerCount;
                put({{outer.at(c), Mix::of(c), ei}, {outer.at(n), Mix::of(n)}, front[m], front[k]}, grows ? -1 : 1);
                put({{inner.at(n), Mix::of(n), ei}, {inner.at(c), Mix::of(c)}, back[k], back[m]}, grows ? 1 : -1);
                put({front[k], front[m], back[m], back[k]}, 0);
                if (rim(ei)) put({{outer.at(n), Mix::of(n), ei}, {outer.at(c), Mix::of(c)}, {inner.at(c), Mix::of(c), ei}, {inner.at(n), Mix::of(n)}}, 0);
            }
            work.remove(fi);
        }
        return;
    }
    for (uint32_t fi : selected) {
        const auto& f = mesh.faces[fi];
        auto loop = [&](const std::unordered_map<uint32_t, uint64_t>& ids, bool turned) {
            std::vector<Rework::Corner> out;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                const uint32_t c = f.cornerStart + (turned ? f.cornerCount - 1 - k : k);
                out.push_back({ids.at(c), Mix::of(c), work.edgeOf(turned ? mesh.cornerPrev[c] : c)});
            }
            return out;
        };
        auto& face = work.change(fi);
        face.corners = loop(outer, grows);
        face.facing = grows ? -1 : 1;
        face.selected = true;
        work.added.push_back({fi, loop(inner, !grows), grows ? 1 : -1, false, true});
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            const uint32_t c = f.cornerStart + k, n = mesh.cornerNext[c], ei = work.edgeOf(c);
            if (!rim(ei)) continue;
            Rework::Face wall{fi, {{outer.at(n), Mix::of(n), ei}, {outer.at(c), Mix::of(c)}, {inner.at(c), Mix::of(c), ei}, {inner.at(n), Mix::of(n)}}, 0, false, true};
            if (grows) wall.corners = {{outer.at(c), Mix::of(c), ei}, {outer.at(n), Mix::of(n)}, {inner.at(n), Mix::of(n), ei}, {inner.at(c), Mix::of(c)}};
            work.added.push_back(std::move(wall));
        }
    }
}
} // namespace

PGStatus pg_mesh_rip(PGMeshRef mesh, PGDomain domain, const uint64_t* ids, size_t count, double distance, uint32_t choice, bool fill, PGToolResult* out) {
    return runTool(mesh, out, "Mesh.rip", [&] {
        const char* prompt = "Select vertices, or a line of edges, to rip.";
        if (domain != PG_DOMAIN_VERTEX && domain != PG_DOMAIN_EDGE) refuseTool(domain, 0, prompt, PG_ERR_INVALID_ARGUMENT);
        if (!isFinite(distance) || std::abs(distance) < 1e-9) refuseTool(domain, 0, "Choose a distance other than zero.", PG_ERR_INVALID_ARGUMENT);
        const auto selected = toolSelection(*mesh, domain, ids, count, prompt);
        Rework work(*mesh);
        Ripper ripper{*mesh, work, std::vector<uint8_t>(mesh->edges.size()), {}};
        if (domain == PG_DOMAIN_EDGE) for (uint32_t ei : selected) ripper.take(ei);
        else {
            std::set<uint32_t> chosen(selected.begin(), selected.end()), joined;
            for (uint32_t v : selected) for (uint32_t ei : mesh->vertexEdges[v]) {
                const uint32_t a = mesh->vertIndex.at(mesh->edges[ei].v0), b = mesh->vertIndex.at(mesh->edges[ei].v1);
                if (!chosen.count(a) || !chosen.count(b) || mesh->edgeCorners[ei].size() != 2) continue;
                ripper.take(ei);
                joined.insert({a, b});
            }
            for (uint32_t v : selected) if (!joined.count(v)) ripper.through(v, choice);
        }
        ripper.run(distance, fill, domain == PG_DOMAIN_EDGE);
        return work.publish(out, "Rip by a smaller distance.");
    });
}

PGStatus pg_mesh_offset_edge_loops(PGMeshRef mesh, const uint64_t* edgeIDs, size_t count, double width, PGToolResult* out) {
    return runTool(mesh, out, "Mesh.offsetEdgeLoops", [&] {
        if (!isFinite(width) || width <= 1e-9) refuseTool(PG_DOMAIN_EDGE, 0, "Choose an offset above zero.", PG_ERR_INVALID_ARGUMENT);
        const auto selected = toolSelection(*mesh, PG_DOMAIN_EDGE, edgeIDs, count, "Select edges to offset.");
        Rework work(*mesh);
        LoopOffset{*mesh, work, width, {}, {}, {}, {}}.run(selected);
        return work.publish(out, "Use a smaller offset.");
    });
}

PGStatus pg_mesh_wireframe_faces(PGMeshRef mesh, const uint64_t* faceIDs, size_t count, double width, double thickness, PGToolResult* out) {
    return runTool(mesh, out, "Mesh.wireframeFaces", [&] {
        if (!isFinite(width) || width <= 1e-9) refuseTool(PG_DOMAIN_FACE, 0, "Choose a bar width above zero.", PG_ERR_INVALID_ARGUMENT);
        if (!isFinite(thickness) || std::abs(thickness) < 1e-9) refuseTool(PG_DOMAIN_FACE, 0, "Choose a thickness other than zero.", PG_ERR_INVALID_ARGUMENT);
        const auto selected = toolSelection(*mesh, PG_DOMAIN_FACE, faceIDs, count, "Select the faces to turn into bars.");
        Rework work(*mesh);
        solidify(*mesh, selected, thickness, work, width);
        return work.publish(out, "Use thinner bars.");
    });
}

PGStatus pg_mesh_solidify_faces(PGMeshRef mesh, const uint64_t* faceIDs, size_t count, double thickness, PGToolResult* out) {
    return runTool(mesh, out, "Mesh.solidifyFaces", [&] {
        if (!isFinite(thickness) || std::abs(thickness) < 1e-9) refuseTool(PG_DOMAIN_FACE, 0, "Choose a thickness other than zero.", PG_ERR_INVALID_ARGUMENT);
        const auto selected = toolSelection(*mesh, PG_DOMAIN_FACE, faceIDs, count, "Select faces to thicken.");
        Rework work(*mesh);
        solidify(*mesh, selected, thickness, work);
        return work.publish(out, "Use a smaller thickness.");
    });
}
