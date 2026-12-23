#pragma once

#include "pg_mesh_internal.hpp"
#include <numeric>

// Shared by the edit tools that rebuild some faces of a mesh. A tool describes
// new faces by vertex, source corner and source edge. `Rework` then keeps IDs,
// materials, every UV and color map, seams, sharp edges and creases, so that no
// tool has to repeat that work.
namespace pg {

struct ToolRefusal {
    PGStatus code;
    PGDomain domain;
    uint64_t id;
    std::string message;
    double value = 0, limit = 0;
};

[[noreturn]] inline void refuseTool(PGDomain domain, uint64_t id, const std::string& message,
                                    PGStatus code = PG_ERR_UNSUPPORTED_OPERATION, double value = 0, double limit = 0) {
    throw ToolRefusal{code, domain, id, message, value, limit};
}

// Weighted source corners. Every attribute of a new corner is their blend.
struct Mix {
    std::vector<std::pair<uint32_t, double>> terms;

    static Mix of(uint32_t corner) { return {{{corner, 1.0}}}; }
    bool whole() const { return terms.size() == 1 && terms[0].second == 1; }
    void add(const Mix& other, double weight) {
        for (const auto& [corner, w] : other.terms) {
            auto it = std::find_if(terms.begin(), terms.end(), [c = corner](const auto& t) { return t.first == c; });
            if (it != terms.end()) it->second += w * weight; else terms.push_back({corner, w * weight});
        }
    }
    static Mix lerp(const Mix& a, const Mix& b, double t) {
        if (t <= 0) return a;
        if (t >= 1) return b;
        Mix out;
        out.add(a, 1 - t);
        out.add(b, t);
        return out;
    }
};

inline std::vector<PGVec3d> facePoints(const PGMeshOpaque& mesh, uint32_t fi) {
    const auto& f = mesh.faces[fi];
    std::vector<PGVec3d> points;
    for (uint32_t k = 0; k < f.cornerCount; ++k) points.push_back(mesh.vertices[mesh.cornerVert[f.cornerStart + k]].position);
    return points;
}

// The place `p` on a face, or with `beyond` on the flat continuation of it.
inline Mix sampleFace(const PGMeshOpaque& mesh, uint32_t fi, const PGVec3d& p, bool beyond = false) {
    const auto points = facePoints(mesh, fi);
    const uint32_t start = mesh.faces[fi].cornerStart;
    double size = 0;
    for (const auto& q : points) size = std::max(size, dist(q, points[0]));
    for (uint32_t k = 0; k < points.size(); ++k) if (dist(points[k], p) <= 1e-9 * size) return Mix::of(start + k);
    std::vector<std::array<uint32_t, 3>> triangles;
    triangulateFaceLocal(points, computeNewellNormal(points), triangles);
    double best = -std::numeric_limits<double>::infinity();
    Mix out = Mix::of(start);
    for (const auto& t : triangles) {
        const auto &a = points[t[0]], &b = points[t[1]], &c = points[t[2]];
        const auto n = cross(sub(b, a), sub(c, a));
        const double area = lengthSq(n);
        if (area <= 1e-28 * size * size * size * size) continue;
        std::array<double, 3> w = {dot(cross(sub(c, b), sub(p, b)), n) / area, dot(cross(sub(a, c), sub(p, c)), n) / area, 0};
        w[2] = 1 - w[0] - w[1];
        const double inside = std::min({w[0], w[1], w[2]});
        if (inside <= best) continue;
        best = inside;
        if (!beyond) for (auto& x : w) x = std::max(0.0, x);
        double sum = 0;
        for (auto& x : w) sum += x = std::abs(x) < 1e-9 ? 0 : x;
        out.terms.clear();
        for (int k = 0; k < 3; ++k) if (w[k] != 0) out.terms.push_back({start + t[k], w[k] / sum});
    }
    return out;
}

// UV and flags only. The caller sets the IDs and decides about the split normal.
inline void writeMix(const PGMeshOpaque& src, const Mix& mix, PGCornerRecord& corner) {
    if (mix.whole()) {
        const auto& from = src.corners[mix.terms[0].first];
        corner.uv = from.uv;
        corner.flags = from.flags & ~uint32_t(PG_CORNER_HAS_SPLIT_NORMAL);
    } else {
        double x = 0, y = 0;
        uint32_t flags = 0;
        for (const auto& [c, w] : mix.terms) {
            x += w * src.corners[c].uv.x;
            y += w * src.corners[c].uv.y;
            flags |= src.corners[c].flags;
        }
        corner.uv = {float(x), float(y)};
        corner.flags = flags & PG_CORNER_UNMAPPED_UV;
    }
    corner.splitNormal = {0, 0, 0};
}

// One entry per corner of the result: a source corner, or `kMixed` plus an index.
constexpr uint32_t kMixed = 0x80000000u;
inline void carryMixes(const PGMeshOpaque& src, PGMeshOpaque& dst, const std::vector<uint32_t>& source, const std::vector<Mix>& mixes) {
    if (!src.layers) return;
    if (!src.layers->withinBudget(source.size())) refuseTool(PG_DOMAIN_FACE, 0, "The result would exceed the memory for UV and color maps. Edit a smaller part.", PG_ERR_LIMIT_EXCEEDED);
    auto layers = std::make_shared<PGMeshLayers>(*src.layers);
    for (auto* list : {&layers->uv, &layers->color}) for (auto& layer : list->maps) {
        if (!layer.data) continue; // The active UV map lives on the corners.
        const auto& data = *layer.data;
        auto out = std::make_shared<PGMapSample>();
        for (uint32_t s : source) {
            const bool mixed = s & kMixed;
            if (list == &layers->color) {
                if (!mixed) { out->color.push_back(data.color[s]); continue; }
                double c[4] = {0, 0, 0, 0};
                for (const auto& [i, w] : mixes[s & ~kMixed].terms) {
                    const auto& v = data.color[i];
                    c[0] += w * v.x; c[1] += w * v.y; c[2] += w * v.z; c[3] += w * v.w;
                }
                for (auto& x : c) x = std::max(0.0, x); // a place beyond its face can fall below black
                out->color.push_back({float(c[0]), float(c[1]), float(c[2]), float(std::min(1.0, c[3]))});
            } else {
                if (!mixed) { out->uv.push_back(data.uv[s]); out->flags.push_back(data.flags[s]); continue; }
                double x = 0, y = 0;
                uint8_t flags = 0;
                for (const auto& [i, w] : mixes[s & ~kMixed].terms) {
                    x += w * data.uv[i].x;
                    y += w * data.uv[i].y;
                    flags |= data.flags[i];
                }
                out->uv.push_back({float(x), float(y)});
                out->flags.push_back(uint8_t(flags & PG_CORNER_UNMAPPED_UV));
            }
        }
        layer.data = std::move(out);
    }
    dst.layers = std::move(layers);
}

inline uint32_t joinEdgeFlags(uint32_t a, uint32_t b) {
    return ((a | b) & kEdgeMarks) | creaseBits(std::max(creaseWeight(a & ~kEdgeMarks), creaseWeight(b & ~kEdgeMarks)));
}

inline PGVertexSourceList makeSources(const std::vector<PGVertexSource>& sources) {
    PGVertexSourceList out{nullptr, 0};
    if (sources.empty()) return out;
    out.items = cAlloc<PGVertexSource>(sources.size());
    if (!out.items) throw std::bad_alloc();
    std::memcpy(out.items, sources.data(), sources.size() * sizeof(PGVertexSource));
    out.count = sources.size();
    return out;
}

class Rework {
public:
    struct Corner {
        uint64_t vertex;
        Mix mix;
        uint32_t edge = kInvalidIdx; // source of the edge that leaves this corner
    };
    struct Face {
        uint32_t origin;       // material, flags and, for a changed face, the ID
        std::vector<Corner> corners;
        int facing = 1;        // -1 for a turned copy, 0 where any direction is fine
        bool keepNormals = false;
        bool selected = false;
    };

    const PGMeshOpaque& src;
    std::unordered_map<uint32_t, Face> changed; // no corners means deleted
    std::vector<Face> added;
    std::vector<PGVertexRecord> made;
    std::unordered_map<uint64_t, PGVec3d> moved;
    std::unordered_map<uint64_t, uint64_t> merged;
    std::vector<PGVertexSource> sources;
    std::vector<std::pair<uint64_t, uint64_t>> selectedEdges;
    std::vector<uint64_t> selectedVertices;
    uint64_t nextID;

    explicit Rework(const PGMeshOpaque& mesh) : src(mesh), nextID(mesh.nextID) {}

    uint32_t edgeOf(uint32_t corner) const { return src.edgeIndex.at(src.corners[corner].edgeID); }
    Corner original(uint32_t corner) const { return {src.corners[corner].vertexID, Mix::of(corner), edgeOf(corner)}; }

    Face& change(uint32_t fi) {
        auto [it, fresh] = changed.try_emplace(fi);
        if (fresh) {
            it->second.origin = fi;
            const auto& f = src.faces[fi];
            for (uint32_t k = 0; k < f.cornerCount; ++k) it->second.corners.push_back(original(f.cornerStart + k));
        }
        return it->second;
    }
    void remove(uint32_t fi) { change(fi).corners.clear(); }

    PGVec3d position(uint64_t id) const {
        if (id >= src.nextID) return made[madeIndex.at(id)].position;
        auto it = moved.find(id);
        return it != moved.end() ? it->second : src.vertices[src.vertIndex.at(id)].position;
    }

    uint64_t vertex(const PGVec3d& at, const std::vector<std::pair<uint32_t, double>>& from) {
        if (!isFinite(at)) refuseTool(PG_DOMAIN_VERTEX, from.empty() ? 0 : src.vertices[from[0].first].id, "A new vertex would be out of range.", PG_ERR_NONFINITE);
        if (nextID >= UINT64_MAX / 2) refuseTool(PG_DOMAIN_VERTEX, 0, "No mesh identifiers remaining.", PG_ERR_OVERFLOW);
        const uint64_t id = nextID++;
        double mask = 0;
        for (const auto& [v, w] : from) {
            mask += w * src.vertices[v].mask;
            sources.push_back({id, src.vertices[v].id, w});
        }
        madeIndex.emplace(id, made.size());
        made.push_back({id, at, float(mask)});
        return id;
    }

    // `advice` ends a refusal where the result would not be a proper surface.
    PGStatus publish(PGToolResult* out, const std::string& advice) {
        size_t cornerCount = src.corners.size(), faceCount = src.faces.size();
        for (const auto& [fi, f] : changed) cornerCount += f.corners.size();
        for (const auto& f : added) { cornerCount += f.corners.size(); ++faceCount; }
        if (cornerCount - std::min(cornerCount, 2 * faceCount) > kDefaultMaxTriangles || cornerCount >= kMixed)
            refuseTool(PG_DOMAIN_FACE, 0, "The result would exceed five million triangles. Edit a smaller part.", PG_ERR_LIMIT_EXCEEDED);
        checkFaces(advice);

        auto dst = std::make_unique<PGMeshOpaque>();
        std::memcpy(dst->uuid, src.uuid, sizeof(dst->uuid));
        dst->tolerance = src.tolerance;
        dst->nextID = nextID;
        RemapBuilder remap;
        resolveEdges(*dst, remap);

        std::vector<uint32_t> source;
        std::vector<Mix> mixes;
        source.reserve(cornerCount);
        dst->corners.reserve(cornerCount);
        dst->faces.reserve(faceCount);
        std::vector<uint8_t> vertexUsed(src.vertices.size()), cornerUsed(src.corners.size());
        std::vector<uint8_t> madeUsed(made.size());
        std::unordered_map<uint64_t, uint32_t> originOf;
        auto use = [&](uint64_t id) {
            if (id >= src.nextID) madeUsed[madeIndex.at(id)] = 1; else vertexUsed[src.vertIndex.at(id)] = 1;
        };
        auto emit = [&](const Face& f, bool fresh) {
            if (f.corners.empty()) return;
            PGFaceRecord record = src.faces[f.origin];
            if (fresh) { record.id = dst->allocID(); remap.createdFaces.push_back(record.id); }
            originOf[record.id] = f.origin;
            record.cornerStart = uint32_t(dst->corners.size());
            record.cornerCount = uint32_t(f.corners.size());
            for (size_t k = 0; k < f.corners.size(); ++k) {
                const auto& c = f.corners[k];
                PGCornerRecord corner{};
                writeMix(src, c.mix, corner);
                const uint32_t from = c.mix.terms[0].first;
                if (c.mix.whole()) {
                    if (!fresh && src.cornerFace[from] == f.origin && !cornerUsed[from]) { corner.id = src.corners[from].id; cornerUsed[from] = 1; }
                    if (src.corners[from].flags & PG_CORNER_HAS_SPLIT_NORMAL) {
                        if (f.keepNormals) { corner.flags |= PG_CORNER_HAS_SPLIT_NORMAL; corner.splitNormal = src.corners[from].splitNormal; }
                        else remap.discardedSplitNormals = true;
                    }
                }
                if (!corner.id) corner.id = dst->allocID();
                corner.vertexID = c.vertex;
                corner.edgeID = edges.at(EdgeKey(c.vertex, f.corners[(k + 1) % f.corners.size()].vertex)).id;
                use(c.vertex);
                dst->corners.push_back(corner);
                if (c.mix.whole()) source.push_back(from);
                else { source.push_back(kMixed | uint32_t(mixes.size())); mixes.push_back(c.mix); }
            }
            if (f.selected) remap.selectedResult.push_back(record.id);
            dst->faces.push_back(record);
        };
        for (uint32_t fi = 0; fi < src.faces.size(); ++fi) {
            auto it = changed.find(fi);
            if (it != changed.end()) {
                if (it->second.corners.empty()) remap.deletedFaces.push_back(src.faces[fi].id);
                emit(it->second, false);
                continue;
            }
            PGFaceRecord record = src.faces[fi];
            const uint32_t start = record.cornerStart;
            record.cornerStart = uint32_t(dst->corners.size());
            for (uint32_t k = 0; k < record.cornerCount; ++k) {
                dst->corners.push_back(src.corners[start + k]);
                vertexUsed[src.cornerVert[start + k]] = 1;
                source.push_back(start + k);
            }
            dst->faces.push_back(record);
        }
        for (const auto& f : added) emit(f, true);
        if (dst->faces.empty()) refuseTool(PG_DOMAIN_FACE, 0, "Nothing would be left of the mesh. Choose a smaller part.");

        for (uint32_t vi = 0; vi < src.vertices.size(); ++vi) {
            auto v = src.vertices[vi];
            if (!vertexUsed[vi] && (!src.vertexCorners[vi].empty() || merged.count(v.id))) { remap.deletedVertices.push_back(v.id); continue; }
            auto it = moved.find(v.id);
            if (it != moved.end()) v.position = it->second;
            dst->vertices.push_back(v);
        }
        for (size_t i = 0; i < made.size(); ++i) if (madeUsed[i]) {
            dst->vertices.push_back(made[i]);
            remap.createdVertices.push_back(made[i].id);
        }
        for (const auto& [from, to] : merged) remap.vertexRemaps.push_back({from, to});
        std::sort(remap.vertexRemaps.begin(), remap.vertexRemaps.end(), [](const auto& a, const auto& b) { return a.sourceID < b.sourceID; });
        remap.mergedCount = merged.size();
        for (const auto& [a, b] : selectedEdges) if (auto it = edges.find(EdgeKey(a, b)); it != edges.end()) remap.selectedResult.push_back(it->second.id);
        remap.selectedResult.insert(remap.selectedResult.end(), selectedVertices.begin(), selectedVertices.end());
        carryMixes(src, *dst, source, mixes);
        dst->rebuildTopology();

        PGDiagnosticList found{};
        const auto status = validateAndPublish(dst.release(), &out->mesh, &found);
        const uint64_t bad = found.count ? found.items[0].elementID : 0;
        const std::string reason = found.count ? found.items[0].message : "";
        pg_diagnostic_list_free(&found);
        if (status != PG_OK) {
            // Name a place in the mesh that was given, not one in the refused result.
            const auto face = originOf.find(bad);
            const bool vertex = src.vertIndex.count(bad), edge = src.edgeIndex.count(bad);
            const PGDomain domain = vertex ? PG_DOMAIN_VERTEX : edge ? PG_DOMAIN_EDGE : PG_DOMAIN_FACE;
            const uint64_t id = face != originOf.end() ? src.faces[face->second].id : vertex || edge ? bad : 0;
            refuseTool(domain, id, "The result would not be a proper surface" + (id ? std::string(" at ") +
                (domain == PG_DOMAIN_VERTEX ? "vertex " : domain == PG_DOMAIN_EDGE ? "edge " : "face ") + std::to_string(id) : "") +
                " (" + reason + "). " + advice, status);
        }
        remap.flush(&out->remap);
        std::vector<PGVertexSource> kept;
        for (const auto& s : sources) if (s.vertexID < src.nextID || madeUsed[madeIndex.at(s.vertexID)]) kept.push_back(s);
        out->sources = makeSources(kept);
        return PG_OK;
    }

private:
    struct EdgePlan { uint64_t id = 0; uint32_t first = kInvalidIdx, flags = 0; };
    std::unordered_map<uint64_t, size_t> madeIndex;
    std::unordered_map<EdgeKey, EdgePlan, EdgeKeyHash> edges;

    uint32_t sourceEdge(uint64_t a, uint64_t b) const {
        auto it = src.vertIndex.find(a);
        if (it == src.vertIndex.end()) return kInvalidIdx;
        for (uint32_t ei : src.vertexEdges[it->second]) if (EdgeKey(src.edges[ei].v0, src.edges[ei].v1) == EdgeKey(a, b)) return ei;
        return kInvalidIdx;
    }

    void checkFaces(const std::string& advice) const {
        auto check = [&](const Face& f) {
            if (f.corners.empty()) return;
            const auto id = src.faces[f.origin].id;
            std::set<uint64_t> seen;
            std::vector<PGVec3d> points;
            for (const auto& c : f.corners) {
                if (!seen.insert(c.vertex).second) refuseTool(PG_DOMAIN_FACE, id, "Face " + std::to_string(id) + " would touch itself. " + advice, PG_ERR_NON_MANIFOLD);
                points.push_back(position(c.vertex));
            }
            if (f.facing && points.size() > 2 && !(f.facing * dot(computeNewellNormal(points), computeNewellNormal(facePoints(src, f.origin))) > 1e-6))
                refuseTool(PG_DOMAIN_FACE, id, "Face " + std::to_string(id) + " would close up or fold over. " + advice, PG_ERR_COLLISION);
        };
        for (uint32_t fi = 0; fi < src.faces.size() && !changed.empty(); ++fi) if (auto it = changed.find(fi); it != changed.end()) check(it->second);
        for (const auto& f : added) check(f);
    }

    // An edge keeps its ID where both ends stay, or where it alone moved to new
    // ends. Edges that become one join their marks.
    void resolveEdges(PGMeshOpaque& dst, RemapBuilder& remap) {
        std::vector<uint8_t> used(src.edges.size());
        std::vector<EdgeKey> order;
        auto visit = [&](const Face& f) {
            for (size_t k = 0; k < f.corners.size(); ++k) {
                const auto& c = f.corners[k];
                const EdgeKey key(c.vertex, f.corners[(k + 1) % f.corners.size()].vertex);
                auto [it, fresh] = edges.try_emplace(key);
                if (fresh) order.push_back(key);
                if (c.edge == kInvalidIdx) continue;
                if (it->second.first == kInvalidIdx) it->second.first = c.edge;
                it->second.flags = joinEdgeFlags(it->second.flags, src.edges[c.edge].flags);
            }
        };
        for (uint32_t fi = 0; fi < src.faces.size(); ++fi) {
            auto it = changed.find(fi);
            if (it != changed.end()) { visit(it->second); continue; }
            const auto& f = src.faces[fi];
            for (uint32_t k = 0; k < f.cornerCount; ++k) used[edgeOf(f.cornerStart + k)] = 1;
        }
        for (const auto& f : added) visit(f);
        for (uint32_t ei = 0; ei < src.edges.size(); ++ei) if (src.edgeCorners[ei].empty()) used[ei] = 1;

        std::vector<PGEdgeRecord> records(src.edges.begin(), src.edges.end());
        for (const auto& key : order) {
            const uint32_t ei = sourceEdge(key.a, key.b);
            if (ei == kInvalidIdx) continue;
            auto& plan = edges.at(key);
            plan.id = src.edges[ei].id;
            records[ei].flags = joinEdgeFlags(src.edges[ei].flags, plan.flags);
            used[ei] = 1;
        }
        std::vector<PGEdgeRecord> fresh;
        for (const auto& key : order) {
            auto& plan = edges.at(key);
            if (plan.id) continue;
            if (plan.first != kInvalidIdx && !used[plan.first]) {
                used[plan.first] = 1;
                plan.id = src.edges[plan.first].id;
                records[plan.first] = {plan.id, key.a, key.b, plan.flags};
            } else {
                plan.id = dst.allocID();
                fresh.push_back({plan.id, key.a, key.b, plan.flags});
                remap.createdEdges.push_back(plan.id);
            }
        }
        // A wire edge follows a merged end, unless a face edge is there already.
        std::set<std::pair<uint64_t, uint64_t>> wires;
        for (uint32_t ei = 0; ei < src.edges.size(); ++ei) {
            auto& e = records[ei];
            if (used[ei] && src.edgeCorners[ei].empty() && !merged.empty()) {
                for (auto* v : {&e.v0, &e.v1}) if (auto it = merged.find(*v); it != merged.end()) *v = it->second;
                const EdgeKey key(e.v0, e.v1);
                if (e.v0 == e.v1 || edges.count(key) || !wires.insert({key.a, key.b}).second) used[ei] = 0;
            }
            if (used[ei]) dst.edges.push_back(e); else remap.deletedEdges.push_back(e.id);
        }
        for (const auto& e : fresh) dst.edges.push_back(e);
    }
};

// Runs a tool behind the C boundary and turns a refusal into a diagnostic.
template<class Work>
PGStatus runTool(PGMeshRef mesh, PGToolResult* out, const char* label, Work work) {
    if (!out) return PG_ERR_INVALID_ARGUMENT;
    *out = {};
    PGTraceSpan trace(label);
    PGStatus status = PG_OK;
    try {
        if (!mesh) refuseTool(PG_DOMAIN_VERTEX, 0, "There is no mesh to edit.", PG_ERR_INVALID_ARGUMENT);
        if (mesh->readOnlyPreview) refuseTool(PG_DOMAIN_FACE, 0, "A preview mesh cannot be edited.");
        if (!mesh->validated.load()) {
            status = pg_mesh_validate(mesh, &out->diagnostics);
            if (status != PG_OK) return status;
        }
        status = work();
    } catch (const ToolRefusal& r) {
        DiagBuilder db;
        db.add(r.code, r.domain, r.id, r.value, r.limit, r.message.c_str());
        db.flush(&out->diagnostics);
        status = r.code;
    } catch (const std::exception& e) {
        status = handleStdException(e, &out->diagnostics);
    } catch (...) {
        status = handleUnknownException(&out->diagnostics);
    }
    if (status != PG_OK && out->mesh) { pg_mesh_release(out->mesh); out->mesh = nullptr; }
    return status;
}

// Selected element indices, refusing missing and repeated IDs.
inline std::vector<uint32_t> toolSelection(const PGMeshOpaque& mesh, PGDomain domain, const uint64_t* ids, size_t count, const char* prompt) {
    if (!ids || !count) refuseTool(domain, 0, prompt, PG_ERR_INVALID_ARGUMENT);
    const auto& index = domain == PG_DOMAIN_VERTEX ? mesh.vertIndex : domain == PG_DOMAIN_EDGE ? mesh.edgeIndex : mesh.faceIndex;
    std::vector<uint32_t> out;
    for (size_t i = 0; i < count; ++i) {
        auto it = index.find(ids[i]);
        if (it == index.end()) refuseTool(domain, ids[i], "Element " + std::to_string(ids[i]) + " is not in the mesh.", PG_ERR_INVALID_ARGUMENT);
        out.push_back(it->second);
    }
    std::sort(out.begin(), out.end());
    if (std::adjacent_find(out.begin(), out.end()) != out.end()) refuseTool(domain, 0, "An element is listed twice.", PG_ERR_INVALID_ARGUMENT);
    return out;
}

// Groups of faces around a vertex that stay joined when `cut` edges open.
template<class Cut>
std::vector<std::vector<uint32_t>> fansAround(const PGMeshOpaque& mesh, uint32_t vi, Cut cut) {
    const auto corners = mesh.vertexCorners[vi];
    std::vector<std::vector<uint32_t>> fans;
    std::unordered_set<uint32_t> seen;
    for (uint32_t start : corners) {
        if (!seen.insert(start).second) continue;
        std::vector<uint32_t> fan{start};
        for (size_t i = 0; i < fan.size(); ++i) {
            const uint32_t c = fan[i], prev = mesh.cornerPrev[c];
            // Across the outgoing edge the neighbor's corner here follows the twin.
            if (const uint32_t t = mesh.cornerTwin[c]; t != kInvalidIdx && !cut(mesh.edgeIndex.at(mesh.corners[c].edgeID)))
                if (const uint32_t n = mesh.cornerNext[t]; seen.insert(n).second) fan.push_back(n);
            if (const uint32_t t = mesh.cornerTwin[prev]; t != kInvalidIdx && !cut(mesh.edgeIndex.at(mesh.corners[prev].edgeID)))
                if (seen.insert(t).second) fan.push_back(t);
        }
        fans.push_back(std::move(fan));
    }
    return fans;
}

} // namespace pg
