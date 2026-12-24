#include "pg_rework.hpp"

using namespace pg;

// Finds where faces of one mesh cross, and cuts both along the crossing with the
// same cutter as the knife. The two surfaces keep vertices of their own there,
// because an edge can have two faces at most.
namespace {

struct Tri { uint32_t face; std::array<PGVec3d, 3> p; PGVec3d low, high; };

void addTriangles(const PGMeshOpaque& mesh, uint32_t fi, std::vector<Tri>& out) {
    const auto points = facePoints(mesh, fi);
    std::vector<std::array<uint32_t, 3>> local;
    triangulateFaceLocal(points, computeNewellNormal(points), local);
    for (const auto& t : local) {
        Tri tri{fi, {points[t[0]], points[t[1]], points[t[2]]}, {}, {}};
        const auto &a = tri.p[0], &b = tri.p[1], &c = tri.p[2];
        tri.low = {std::min({a.x, b.x, c.x}), std::min({a.y, b.y, c.y}), std::min({a.z, b.z, c.z})};
        tri.high = {std::max({a.x, b.x, c.x}), std::max({a.y, b.y, c.y}), std::max({a.z, b.z, c.z})};
        out.push_back(tri);
    }
}

// The stretch of a triangle on the plane (n, d), as positions along `axis`.
bool onPlane(const Tri& t, const PGVec3d& n, double d, double tolerance, std::vector<PGVec3d>& out) {
    double side[3];
    int above = 0, below = 0;
    for (int i = 0; i < 3; ++i) {
        side[i] = dot(n, t.p[i]) - d;
        if (std::abs(side[i]) <= tolerance) side[i] = 0;
        above += side[i] > 0;
        below += side[i] < 0;
    }
    if (above + below == 0 || above == 3 || below == 3) return false;
    for (int i = 0; i < 3; ++i) {
        const int j = (i + 1) % 3;
        if (side[i] == 0) out.push_back(t.p[i]);
        if (side[i] * side[j] < 0) out.push_back(lerp(t.p[i], t.p[j], side[i] / (side[i] - side[j])));
    }
    return out.size() >= 2;
}

struct Stretch { PGVec3d a, b; };

bool crossing(const Tri& s, const Tri& t, double tolerance, Stretch& out) {
    const auto ns = normalize(cross(sub(s.p[1], s.p[0]), sub(s.p[2], s.p[0]))), nt = normalize(cross(sub(t.p[1], t.p[0]), sub(t.p[2], t.p[0])));
    const auto axis = cross(ns, nt);
    if (lengthSq(axis) < 1e-16) return false; // faces in one plane have no line in common
    std::vector<PGVec3d> onS, onT;
    if (!onPlane(s, nt, dot(nt, t.p[0]), tolerance, onS) || !onPlane(t, ns, dot(ns, s.p[0]), tolerance, onT)) return false;
    auto ends = [&](std::vector<PGVec3d>& p) {
        std::sort(p.begin(), p.end(), [&](const auto& a, const auto& b) { return dot(axis, a) < dot(axis, b); });
        return Stretch{p.front(), p.back()};
    };
    const auto u = ends(onS), v = ends(onT);
    out.a = dot(axis, u.a) > dot(axis, v.a) ? u.a : v.a;
    out.b = dot(axis, u.b) < dot(axis, v.b) ? u.b : v.b;
    return dot(axis, out.b) - dot(axis, out.a) > tolerance * length(axis);
}

struct Parts {
    std::vector<uint32_t> parent;
    explicit Parts(size_t count) : parent(count) { std::iota(parent.begin(), parent.end(), 0); }
    uint32_t root(uint32_t i) { while (parent[i] != i) i = parent[i] = parent[parent[i]]; return i; }
    void join(uint32_t a, uint32_t b) { parent[root(a)] = root(b); }
};

// How often closed triangles wind around a place: 0 outside, 1 or -1 inside.
double winding(const std::vector<Tri>& tris, const PGVec3d& p) {
    double sum = 0;
    for (const auto& t : tris) {
        const auto a = sub(t.p[0], p), b = sub(t.p[1], p), c = sub(t.p[2], p);
        const double x = length(a), y = length(b), z = length(c);
        sum += 2 * std::atan2(dot(a, cross(b, c)), x * y * z + dot(a, b) * z + dot(b, c) * x + dot(c, a) * y);
    }
    return sum / (4 * 3.14159265358979323846);
}

// Keeps the wanted side of two closed parts that were cut along `line`, and joins
// them there so that the surface stays closed.
void keepSides(const PGMeshOpaque& before, const std::vector<uint8_t>& chosenBefore, const PGMeshOpaque& mesh,
               const std::vector<uint64_t>& line, PGIntersectKeep keep, double reach, Rework& work) {
    const uint32_t count = uint32_t(mesh.faces.size());
    std::set<uint32_t> cuts;
    for (uint64_t id : line) cuts.insert(mesh.edgeIndex.at(id));

    // The cut gives both parts vertices of their own, so they are still separate.
    Parts pieces(mesh.vertices.size()), patches(count);
    for (uint32_t fi = 0; fi < count; ++fi) for (uint32_t k = 1; k < mesh.faces[fi].cornerCount; ++k)
        pieces.join(mesh.cornerVert[mesh.faces[fi].cornerStart], mesh.cornerVert[mesh.faces[fi].cornerStart + k]);
    for (uint32_t ei = 0; ei < mesh.edges.size(); ++ei) if (!cuts.count(ei)) for (uint32_t c : mesh.edgeCorners[ei]) patches.join(mesh.cornerFace[c], mesh.cornerFace[mesh.edgeCorners[ei][0]]);
    std::map<uint32_t, int> sideOf; // 1 selected, 2 the rest, 3 both
    for (uint32_t c = 0; c < before.corners.size(); ++c) {
        auto at = mesh.vertIndex.find(before.corners[c].vertexID);
        if (at != mesh.vertIndex.end()) sideOf[pieces.root(at->second)] |= chosenBefore[before.cornerFace[c]] ? 1 : 2;
    }
    std::set<uint32_t> crossed, open;
    for (uint32_t ei = 0; ei < mesh.edges.size(); ++ei) {
        const uint32_t piece = pieces.root(mesh.vertIndex.at(mesh.edges[ei].v0));
        if (cuts.count(ei)) crossed.insert(piece);
        if (mesh.edgeCorners[ei].size() != 2) open.insert(piece);
    }
    for (const auto& [piece, side] : sideOf) {
        if (side == 3) refuseTool(PG_DOMAIN_FACE, 0, "The selected faces are joined to the rest of the mesh. Select a whole separate part, for example with Select Linked.");
        if (open.count(piece) && (side == 1 || crossed.count(piece)))
            refuseTool(PG_DOMAIN_VERTEX, mesh.vertices[piece].id, std::string(side == 1 ? "The selected part" : "The part that it crosses") + " has an open border, so it has no inside. Fill its holes first, or choose Cut.");
    }

    std::vector<Tri> solid[2]; // selected, rest
    struct Sample { double area = -1; PGVec3d at; };
    std::map<uint32_t, Sample> samples;
    std::vector<uint8_t> selected(count);
    for (uint32_t fi = 0; fi < count; ++fi) {
        const uint32_t piece = pieces.root(mesh.cornerVert[mesh.faces[fi].cornerStart]);
        selected[fi] = sideOf[piece] == 1;
        std::vector<Tri> list;
        addTriangles(mesh, fi, list);
        auto& best = samples[patches.root(fi)];
        for (const auto& t : list) {
            const double area = length(cross(sub(t.p[1], t.p[0]), sub(t.p[2], t.p[0])));
            if (area > best.area) best = {area, mul(add(add(t.p[0], t.p[1]), t.p[2]), 1.0 / 3)};
            if (!open.count(piece)) solid[selected[fi] ? 0 : 1].push_back(t);
        }
    }
    if (double(samples.size()) * double(solid[0].size() + solid[1].size()) > 4e9)
        refuseTool(PG_DOMAIN_FACE, 0, "The parts cross in too many places. Join a smaller part first.", PG_ERR_LIMIT_EXCEEDED);
    std::map<uint32_t, bool> stays;
    for (uint32_t fi = 0; fi < count; ++fi) {
        const uint32_t patch = patches.root(fi);
        if (stays.count(patch)) continue;
        const bool inside = std::abs(winding(solid[selected[fi] ? 1 : 0], samples[patch].at)) > 0.5;
        bool stay = keep == PG_INTERSECT_OVERLAP ? inside : keep == PG_INTERSECT_SUBTRACT && selected[fi] ? inside : !inside;
        // A part that the selection never touches stays as it is.
        if (!selected[fi] && !inside && !crossed.count(pieces.root(mesh.cornerVert[mesh.faces[fi].cornerStart]))) stay = true;
        stays[patch] = stay;
    }

    std::vector<std::pair<PGVec3d, uint64_t>> anchors;
    std::set<uint32_t> joints;
    for (uint32_t ei : cuts) for (uint64_t id : {mesh.edges[ei].v0, mesh.edges[ei].v1}) joints.insert(mesh.vertIndex.at(id));
    for (uint32_t v : joints) if (sideOf[pieces.root(v)] == 2) anchors.push_back({mesh.vertices[v].position, mesh.vertices[v].id});
    std::sort(anchors.begin(), anchors.end(), [](const auto& a, const auto& b) { return std::tie(a.first.x, a.second) < std::tie(b.first.x, b.second); });
    for (uint32_t v : joints) if (sideOf[pieces.root(v)] == 1) {
        const auto p = mesh.vertices[v].position;
        double best = reach;
        uint64_t to = 0;
        for (auto it = std::lower_bound(anchors.begin(), anchors.end(), p.x - reach, [](const auto& a, double x) { return a.first.x < x; }); it != anchors.end() && it->first.x <= p.x + reach; ++it)
            if (dist(it->first, p) <= best) { best = dist(it->first, p); to = it->second; }
        if (to) work.merged[mesh.vertices[v].id] = to;
    }
    for (uint32_t fi = 0; fi < count; ++fi) {
        if (!stays[patches.root(fi)]) { work.remove(fi); continue; }
        if (!selected[fi]) continue;
        const auto& f = mesh.faces[fi];
        const bool turned = keep == PG_INTERSECT_SUBTRACT;
        auto& face = work.change(fi);
        if (turned) for (uint32_t k = 0; k < f.cornerCount; ++k) {
            const uint32_t c = f.cornerStart + f.cornerCount - 1 - k;
            face.corners[k] = {mesh.corners[c].vertexID, Mix::of(c), work.edgeOf(mesh.cornerPrev[c])};
        }
        face.facing = turned ? -1 : 1;
        face.keepNormals = !turned;
        for (auto& corner : face.corners) if (auto it = work.merged.find(corner.vertex); it != work.merged.end()) corner.vertex = it->second;
    }
}
} // namespace

PGStatus pg_mesh_intersect(PGMeshRef mesh, const uint64_t* faceIDs, size_t count, bool within, bool separate, PGIntersectKeep keep, PGToolResult* out) {
    return runTool(mesh, out, "Mesh.intersect", [&] {
        const auto selected = toolSelection(*mesh, PG_DOMAIN_FACE, faceIDs, count, "Select the faces that cut through the others.");
        if (keep < PG_INTERSECT_CUT || keep > PG_INTERSECT_OVERLAP) refuseTool(PG_DOMAIN_FACE, 0, "Choose cut, combine, subtract or keep overlap.", PG_ERR_INVALID_ARGUMENT);
        if (keep != PG_INTERSECT_CUT && (within || separate))
            refuseTool(PG_DOMAIN_FACE, 0, "Within Selection and Separate only work with Cut. Turn them off, or choose Cut.", PG_ERR_INVALID_ARGUMENT);
        std::vector<uint8_t> chosen(mesh->faces.size());
        for (uint32_t fi : selected) chosen[fi] = 1;
        if (!within && selected.size() == mesh->faces.size())
            refuseTool(PG_DOMAIN_FACE, 0, "Every face is selected. Select one part to cut it with the rest, or choose to cut the selection with itself.", PG_ERR_INVALID_ARGUMENT);
        std::vector<Tri> tris;
        for (uint32_t fi = 0; fi < mesh->faces.size(); ++fi) if (chosen[fi] || !within) addTriangles(*mesh, fi, tris);
        std::sort(tris.begin(), tris.end(), [](const Tri& a, const Tri& b) { return a.low.x < b.low.x; });

        PGVec3d low{INFINITY, INFINITY, INFINITY}, high{-INFINITY, -INFINITY, -INFINITY};
        for (const auto& t : tris) {
            low = {std::min(low.x, t.low.x), std::min(low.y, t.low.y), std::min(low.z, t.low.z)};
            high = {std::max(high.x, t.high.x), std::max(high.y, t.high.y), std::max(high.z, t.high.z)};
        }
        const double tolerance = 1e-9 * dist(low, high);
        auto touching = [&](uint32_t f, uint32_t g) {
            for (uint32_t i = 0; i < mesh->faces[f].cornerCount; ++i) for (uint32_t j = 0; j < mesh->faces[g].cornerCount; ++j)
                if (mesh->cornerVert[mesh->faces[f].cornerStart + i] == mesh->cornerVert[mesh->faces[g].cornerStart + j]) return true;
            return false;
        };
        std::map<std::pair<uint32_t, uint32_t>, std::vector<Stretch>> found;
        size_t tests = 0;
        for (size_t i = 0; i < tris.size(); ++i) for (size_t j = i + 1; j < tris.size() && tris[j].low.x <= tris[i].high.x; ++j) {
            const auto &s = tris[i], &t = tris[j];
            if (++tests > 400'000'000) refuseTool(PG_DOMAIN_FACE, 0, "There are too many faces to compare. Select a smaller part.", PG_ERR_LIMIT_EXCEEDED);
            if (s.face == t.face || (!within && chosen[s.face] == chosen[t.face])) continue;
            if (s.low.y > t.high.y || t.low.y > s.high.y || s.low.z > t.high.z || t.low.z > s.high.z) continue;
            Stretch line;
            if (!crossing(s, t, tolerance, line) || touching(s.face, t.face)) continue;
            found[std::minmax(s.face, t.face)].push_back(line);
        }
        // Join pieces from the triangles of one pair of faces into whole lines.
        std::vector<PGCutSegment> segments;
        for (auto& [pair, list] : found) {
            for (bool again = true; again;) {
                again = false;
                for (size_t i = 0; i < list.size() && !again; ++i) for (size_t j = i + 1; j < list.size() && !again; ++j) {
                    auto &a = list[i], &b = list[j];
                    const auto way = normalize(sub(a.b, a.a));
                    auto off = [&](const PGVec3d& p) { return length(cross(sub(p, a.a), way)); };
                    if (off(b.a) > 10 * tolerance || off(b.b) > 10 * tolerance) continue;
                    auto along = [&](const PGVec3d& p) { return dot(sub(p, a.a), way); };
                    if (along(b.a) > along(b.b)) std::swap(b.a, b.b);
                    if (along(b.a) > along(a.b) + 10 * tolerance || along(b.b) < -10 * tolerance) continue;
                    if (along(b.a) < 0) a.a = b.a;
                    if (dot(sub(b.b, a.b), way) > 0) a.b = b.b;
                    list.erase(list.begin() + long(j));
                    again = true;
                }
            }
            for (const auto& line : list) for (uint32_t fi : {pair.first, pair.second}) {
                const uint64_t id = mesh->faces[fi].id;
                segments.push_back({{PG_DOMAIN_FACE, id, 0, line.a}, {PG_DOMAIN_FACE, id, 0, line.b}, id});
            }
        }
        if (segments.empty()) refuseTool(PG_DOMAIN_FACE, 0, within ? "The selected faces do not cross each other." : "The selected faces do not cross any other face.");

        auto status = pg_mesh_cut_segments(mesh, segments.data(), segments.size(), &out->mesh, &out->remap, &out->diagnostics);
        if (status != PG_OK) return status;

        // Weights for a new vertex come from the face it was made on.
        std::vector<PGVertexSource> sources;
        std::vector<std::pair<PGVec3d, uint32_t>> places;
        for (const auto& s : segments) for (const auto& p : {s.from.position, s.to.position}) places.push_back({p, mesh->faceIndex.at(s.faceID)});
        std::sort(places.begin(), places.end(), [](const auto& a, const auto& b) { return a.first.x < b.first.x; });
        const double reach = 1e-5 * dist(low, high);
        for (size_t i = 0; i < out->remap.createdVertices.count; ++i) {
            const uint64_t id = out->remap.createdVertices.ids[i];
            const uint32_t vi = out->mesh->vertIndex.at(id);
            const auto p = out->mesh->vertices[vi].position;
            // Prefer a face that survives beside the vertex, since two surfaces meet here.
            std::set<uint64_t> beside;
            for (uint32_t c : out->mesh->vertexCorners[vi]) beside.insert(out->mesh->faces[out->mesh->cornerFace[c]].id);
            uint32_t face = kInvalidIdx;
            double best = INFINITY;
            auto it = std::lower_bound(places.begin(), places.end(), p.x - reach, [](const auto& a, double x) { return a.first.x < x; });
            for (; it != places.end() && it->first.x <= p.x + reach; ++it) {
                const double gap = dist(it->first, p) + (beside.count(mesh->faces[it->second].id) ? 0 : reach);
                if (gap < best) { best = gap; face = it->second; }
            }
            // A vertex where two cuts meet inside a face has no segment end of its own.
            for (uint64_t f : beside) if (face == kInvalidIdx) if (auto at = mesh->faceIndex.find(f); at != mesh->faceIndex.end()) face = at->second;
            if (face == kInvalidIdx) continue;
            for (const auto& [c, w] : sampleFace(*mesh, face, p).terms) sources.push_back({id, mesh->corners[c].vertexID, w});
        }
        if (separate || keep != PG_INTERSECT_CUT) {
            std::vector<uint64_t> line(out->remap.selectedResult.ids, out->remap.selectedResult.ids + out->remap.selectedResult.count);
            const auto& cutMesh = *out->mesh;
            Rework work(cutMesh);
            std::set<uint32_t> edges, touched;
            if (keep != PG_INTERSECT_CUT) keepSides(*mesh, chosen, cutMesh, line, keep, reach, work);
            else for (uint64_t id : line) {
                const uint32_t ei = cutMesh.edgeIndex.at(id);
                edges.insert(ei);
                touched.insert({cutMesh.vertIndex.at(cutMesh.edges[ei].v0), cutMesh.vertIndex.at(cutMesh.edges[ei].v1)});
            }
            for (uint32_t v : touched) {
                const auto fans = fansAround(cutMesh, v, [&](uint32_t ei) { return edges.count(ei) > 0; });
                for (size_t i = 1; i < fans.size(); ++i) {
                    const uint64_t copy = work.vertex(cutMesh.vertices[v].position, {{v, 1.0}});
                    for (uint32_t c : fans[i]) work.change(cutMesh.cornerFace[c]).corners[c - cutMesh.faces[cutMesh.cornerFace[c]].cornerStart].vertex = copy;
                }
            }
            if (keep == PG_INTERSECT_CUT) for (auto& [fi, face] : work.changed) face.keepNormals = true;
            if (!work.changed.empty()) {
                PGToolResult opened{};
                struct Free { PGToolResult& r; ~Free() { pg_tool_result_free(&r); } } free{opened};
                work.publish(&opened, keep == PG_INTERSECT_CUT ? "Cut without separating." : "Move the selected part slightly, so that no faces lie on top of each other.");
                const auto& result = *opened.mesh;
                if (keep != PG_INTERSECT_CUT) {
                    auto borders = [](const PGMeshOpaque& m) { size_t n = 0; for (uint32_t ei = 0; ei < m.edges.size(); ++ei) n += m.edgeCorners[ei].size() == 1; return n; };
                    if (borders(result) > borders(*mesh))
                        refuseTool(PG_DOMAIN_FACE, 0, "The parts touch without crossing cleanly, so the result would have a hole. Move the selected part slightly.");
                }
                std::unordered_map<uint64_t, std::vector<PGVertexSource>> known;
                for (const auto& s : sources) known[s.vertexID].push_back(s);
                RemapBuilder remap;
                auto compare = [](const auto& was, const auto& wasIndex, const auto& now, const auto& nowIndex, auto& created, auto& deleted) {
                    for (const auto& x : now) if (wasIndex.find(x.id) == wasIndex.end()) created.push_back(x.id);
                    for (const auto& x : was) if (nowIndex.find(x.id) == nowIndex.end()) deleted.push_back(x.id);
                };
                compare(mesh->vertices, mesh->vertIndex, result.vertices, result.vertIndex, remap.createdVertices, remap.deletedVertices);
                compare(mesh->edges, mesh->edgeIndex, result.edges, result.edgeIndex, remap.createdEdges, remap.deletedEdges);
                compare(mesh->faces, mesh->faceIndex, result.faces, result.faceIndex, remap.createdFaces, remap.deletedFaces);
                for (uint64_t id : line) if (result.edgeIndex.find(id) != result.edgeIndex.end()) remap.selectedResult.push_back(id);
                if (separate) for (size_t i = 0; i < opened.remap.createdEdges.count; ++i) remap.selectedResult.push_back(opened.remap.createdEdges.ids[i]);
                for (size_t i = 0; i < opened.sources.count; ++i) {
                    const auto& s = opened.sources.items[i];
                    auto it = known.find(s.sourceID);
                    if (it == known.end()) sources.push_back(s);
                    else for (auto from : it->second) { from.vertexID = s.vertexID; sources.push_back(from); }
                }
                std::erase_if(sources, [&](const auto& s) { return result.vertIndex.find(s.vertexID) == result.vertIndex.end(); });
                pg_mesh_release(out->mesh);
                out->mesh = opened.mesh;
                pg_remap_table_free(&out->remap);
                remap.flush(&out->remap);
            }
        }
        out->sources = makeSources(sources);
        return PG_OK;
    });
}
