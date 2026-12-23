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
} // namespace

PGStatus pg_mesh_intersect(PGMeshRef mesh, const uint64_t* faceIDs, size_t count, bool within, bool separate, PGToolResult* out) {
    return runTool(mesh, out, "Mesh.intersect", [&] {
        const auto selected = toolSelection(*mesh, PG_DOMAIN_FACE, faceIDs, count, "Select the faces that cut through the others.");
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
        if (separate) {
            std::vector<uint64_t> line(out->remap.selectedResult.ids, out->remap.selectedResult.ids + out->remap.selectedResult.count);
            const auto& cutMesh = *out->mesh;
            Rework work(cutMesh);
            std::set<uint32_t> edges, touched;
            for (uint64_t id : line) {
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
            for (auto& [fi, face] : work.changed) face.keepNormals = true;
            if (!work.changed.empty()) {
                PGToolResult opened{};
                struct Free { PGToolResult& r; ~Free() { pg_tool_result_free(&r); } } free{opened};
                work.publish(&opened, "Cut without separating.");
                std::unordered_map<uint64_t, std::vector<PGVertexSource>> known;
                for (const auto& s : sources) known[s.vertexID].push_back(s);
                RemapBuilder remap;
                auto all = [](const PGIDList& a) { return std::vector<uint64_t>(a.ids, a.ids + a.count); };
                remap.createdVertices = all(out->remap.createdVertices);
                remap.createdEdges = all(out->remap.createdEdges);
                remap.createdFaces = all(out->remap.createdFaces);
                for (uint64_t id : all(opened.remap.createdVertices)) remap.createdVertices.push_back(id);
                for (uint64_t id : all(opened.remap.createdEdges)) remap.createdEdges.push_back(id);
                remap.selectedResult = line;
                for (uint64_t id : all(opened.remap.createdEdges)) remap.selectedResult.push_back(id);
                for (size_t i = 0; i < opened.sources.count; ++i) {
                    const auto& s = opened.sources.items[i];
                    auto it = known.find(s.sourceID);
                    if (it == known.end()) sources.push_back(s);
                    else for (auto from : it->second) { from.vertexID = s.vertexID; sources.push_back(from); }
                }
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
