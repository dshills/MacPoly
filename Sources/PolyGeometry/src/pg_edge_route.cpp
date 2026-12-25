#include "pg_mesh_internal.hpp"
#include <cmath>

using namespace pg;

namespace {
struct Reject {
    PGDomain domain;
    uint64_t id;
    const char* message;
    PGStatus code = PG_ERR_UNSUPPORTED_OPERATION;
};

// Source plus optional fraction along the original outgoing edge. Each side of
// a split uses its own charts and attributes, even across a marked UV seam.
struct Sample {
    uint32_t index;
    double t = 0;
};

struct Corner {
    PGCornerRecord value;
    Sample sample;
};
using Ring = std::vector<Corner>;

void mapLayers(const PGMeshOpaque& src, PGMeshOpaque& dst, const std::vector<Sample>& samples) {
    if (!src.layers) return;
    if (!src.layers->withinBudget(samples.size())) throw std::length_error("Map layer budget exceeded");
    auto layers = std::make_shared<PGMeshLayers>(*src.layers);
    for (auto* list : {&layers->uv, &layers->color}) for (auto& layer : list->maps) {
        if (!layer.data) continue;
        const auto& data = *layer.data;
        auto out = std::make_shared<PGMapSample>();
        if (list == &layers->color) {
            out->color.reserve(samples.size());
            for (const auto& [i, t] : samples) {
                if (t == 0) {
                    out->color.push_back(data.color[i]);
                    continue;
                }
                auto a = data.color[i], b = data.color[src.cornerNext[i]];
                auto blend = [t](float x, float y) { return static_cast<float>(x + t * (double(y) - x)); };
                out->color.push_back({blend(a.x,b.x), blend(a.y,b.y), blend(a.z,b.z), blend(a.w,b.w)});
            }
        } else {
            out->uv.reserve(samples.size());
            out->flags.reserve(samples.size());
            for (const auto& [i, t] : samples) {
                const uint32_t j = src.cornerNext[i];
                out->uv.push_back(t == 0 ? data.uv[i] : lerpUV(data.uv[i], data.uv[j], t));
                out->flags.push_back(t == 0 ? data.flags[i] : (data.flags[i] | data.flags[j]) & PG_CORNER_UNMAPPED_UV);
            }
        }
        layer.data = out;
    }
    dst.layers = layers;
}

struct Editor {
    PGMeshOpaque& src;
    std::unique_ptr<PGMeshOpaque> dst = std::make_unique<PGMeshOpaque>();
    std::unordered_map<uint32_t, std::vector<Ring>> edits;
    RemapBuilder remap;

    explicit Editor(PGMeshOpaque& input) : src(input) {
        std::memcpy(dst->uuid, src.uuid, sizeof(dst->uuid));
        dst->nextID = src.nextID;
        dst->vertices = src.vertices;
        dst->edges = src.edges;
    }

    uint64_t allocate() {
        if (dst->nextID == UINT64_MAX)
            throw Reject{PG_DOMAIN_VERTEX, 0, "No mesh identifiers remaining", PG_ERR_OVERFLOW};
        return dst->allocID();
    }

    PGStatus publish(PGMeshRef* output, PGRemapTable* outRemap, PGDiagnosticList* diagnostics) {
        std::vector<Sample> samples;
        if (src.layers) samples.reserve(src.corners.size());
        dst->corners.reserve(src.corners.size());
        dst->faces.reserve(src.faces.size());
        for (uint32_t f = 0; f < src.faces.size(); ++f) {
            auto old = src.faces[f];
            auto it = edits.find(f);
            if (it == edits.end()) {
                auto face = old;
                face.cornerStart = static_cast<uint32_t>(dst->corners.size());
                for (uint32_t j = 0; j < old.cornerCount; ++j) {
                    dst->corners.push_back(src.corners[old.cornerStart + j]);
                    if (src.layers) samples.push_back({old.cornerStart + j});
                }
                dst->faces.push_back(face);
                continue;
            }
            bool first = true;
            for (const auto& piece : it->second) {
                auto face = old;
                if (!first) {
                    face.id = allocate();
                    remap.createdFaces.push_back(face.id);
                }
                first = false;
                face.cornerStart = static_cast<uint32_t>(dst->corners.size());
                face.cornerCount = static_cast<uint32_t>(piece.size());
                for (const auto& corner : piece) {
                    dst->corners.push_back(corner.value);
                    if (src.layers) samples.push_back(corner.sample);
                }
                dst->faces.push_back(face);
            }
        }
        mapLayers(src, *dst, samples);
        dst->rebuildTopology();
        for (const auto& [fi, pieces] : edits) {
            auto normal = pg_mesh_face_normal(&src, src.faces[fi].id);
            for (const auto& ring : pieces) {
                std::vector<PGVec3d> points;
                for (const auto& c : ring) points.push_back(dst->vertices[dst->vertIndex.at(c.value.vertexID)].position);
                if (!(dot(normal, computeNewellNormal(points)) > 1e-10))
                    throw Reject{PG_DOMAIN_FACE, src.faces[fi].id, "This would fold a face over. Choose other places."};
            }
        }
        auto status = validateAndPublish(dst.release(), output, diagnostics);
        if (status == PG_OK) remap.flush(outRemap);
        return status;
    }
};

// Moving a diagonal removes two old face corners. Their boundary duplicates
// must agree, otherwise rotation would silently destroy authored attributes.
bool continuous(const PGMeshOpaque& src, uint32_t i, uint32_t j) {
    auto a = src.corners[i], b = src.corners[j];
    if (a.flags != b.flags || a.uv.x != b.uv.x || a.uv.y != b.uv.y) return false;
    if (a.flags & PG_CORNER_HAS_SPLIT_NORMAL) {
        if (a.splitNormal.x != b.splitNormal.x || a.splitNormal.y != b.splitNormal.y || a.splitNormal.z != b.splitNormal.z)
            return false;
    }
    if (!src.layers) return true;
    for (const auto& layer : src.layers->uv.maps) if (layer.data) {
        auto p = layer.data->uv[i], q = layer.data->uv[j];
        if (p.x != q.x || p.y != q.y || layer.data->flags[i] != layer.data->flags[j]) return false;
    }
    for (const auto& layer : src.layers->color.maps) {
        auto p = layer.data->color[i], q = layer.data->color[j];
        if (p.x != q.x || p.y != q.y || p.z != q.z || p.w != q.w) return false;
    }
    return true;
}

void rotateEdges(Editor& edit, const uint64_t* ids, size_t count, bool ccw) {
    auto& mesh = edit.src;
    if (count > mesh.edges.size())
        throw Reject{PG_DOMAIN_EDGE, 0, "Select fewer edges.", PG_ERR_INVALID_ARGUMENT};
    std::vector<uint32_t> indices;
    for (size_t n = 0; n < count; ++n) {
        auto it = mesh.edgeIndex.find(ids[n]);
        if (it == mesh.edgeIndex.end())
            throw Reject{PG_DOMAIN_EDGE, ids[n], "The selected edge is not there any more. Select it again.", PG_ERR_INVALID_ARGUMENT};
        indices.push_back(it->second);
    }
    std::sort(indices.begin(), indices.end());
    std::unordered_set<EdgeKey, EdgeKeyHash> occupied;
    occupied.reserve(mesh.edges.size());
    for (const auto& edge : mesh.edges) occupied.emplace(edge.v0, edge.v1);

    for (uint32_t ei : indices) {
        const auto& edge = mesh.edges[ei];
        const auto& uses = mesh.edgeCorners[ei];
        if (uses.size() != 2 || mesh.cornerTwin[uses[0]] != uses[1])
            throw Reject{PG_DOMAIN_EDGE, edge.id, "Only an edge between two faces can be turned. Leave edges at an opening out of the selection."};
        const auto a = uses[0], b = uses[1];
        const auto fa = mesh.cornerFace[a], fb = mesh.cornerFace[b];
        if (edit.edits.contains(fa) || edit.edits.contains(fb))
            throw Reject{PG_DOMAIN_EDGE, edge.id, "Two selected edges share a face. Turn them one after the other."};
        if (!continuous(mesh, a, mesh.cornerNext[b]) || !continuous(mesh, b, mesh.cornerNext[a]))
            throw Reject{PG_DOMAIN_EDGE, edge.id, "A UV seam, pin, paint border or sharp shade runs along this edge, and turning it would lose that."};

        std::vector<uint32_t> perimeter;
        std::unordered_set<uint64_t> visited;
        for (uint32_t base : {a, b}) {
            for (uint32_t i = mesh.cornerNext[base]; i != base; i = mesh.cornerNext[i]) {
                if (!visited.insert(mesh.corners[i].vertexID).second)
                    throw Reject{PG_DOMAIN_EDGE, edge.id, "The two faces beside this edge also touch elsewhere, so it cannot turn."};
                perimeter.push_back(i);
            }
        }
        const size_t size = perimeter.size();
        const size_t i = ccw ? 1 : size - 1;
        const size_t j = (i + mesh.faces[fa].cornerCount - 1) % size;
        EdgeKey diagonal(mesh.corners[perimeter[i]].vertexID, mesh.corners[perimeter[j]].vertexID);
        if (!occupied.insert(diagonal).second)
            throw Reject{PG_DOMAIN_EDGE, edge.id, "An edge already runs where this one would go."};
        const auto newID = edit.allocate();
        edit.dst->edges[ei] = {newID, diagonal.a, diagonal.b, edge.flags};
        edit.remap.edgeRemaps.push_back({edge.id, newID});
        edit.remap.deletedEdges.push_back(edge.id);
        edit.remap.createdEdges.push_back(newID);
        edit.remap.selectedResult.push_back(newID);
        auto emit = [&](uint32_t face, uint32_t old, size_t from, size_t to) {
            auto& loop = edit.edits[face].emplace_back();
            for (size_t k = from;; k = (k + 1) % size) {
                auto ci = perimeter[k];
                loop.push_back({mesh.corners[ci], {ci}});
                if (k == to) break;
            }
            loop.back().value.id = mesh.corners[old].id;
            loop.back().value.edgeID = newID;
        };
        emit(fa, a, i, j);
        emit(fb, b, j, i);
    }
}

struct Arc {
    uint64_t from, to; // vertex index or vertex count + crossed edge index
    uint32_t face;
    uint64_t existing;
};

// Intersect each face with a plane through the endpoints and the averaged
// surface normal. Only a unique, forward-moving section can be committed.
std::vector<Arc> section(const PGMeshOpaque& mesh, uint64_t start, uint64_t finish,
                         const std::vector<PGVec3d>& normals, std::unordered_map<uint64_t, double>& crossings) {
    const uint64_t offset = mesh.vertices.size();
    const PGDomain domain = start < offset ? PG_DOMAIN_VERTEX : PG_DOMAIN_EDGE;
    const auto startID = start < offset ? mesh.vertices[start].id : mesh.edges[start - offset].id;
    auto endpoint = [&](uint64_t token) -> std::pair<PGVec3d, PGVec3d> {
        if (token < offset) return {mesh.vertices[token].position, normals[token]};
        const auto& e = mesh.edges[token - offset];
        const auto a = mesh.vertIndex.at(e.v0), b = mesh.vertIndex.at(e.v1);
        const double t = crossings.at(token);
        return {lerp(mesh.vertices[a].position, mesh.vertices[b].position, t),
                normalize(lerp(normals[a], normals[b], t))};
    };
    const auto [origin, startNormal] = endpoint(start);
    const auto [destination, endNormal] = endpoint(finish);
    const auto delta = sub(destination, origin);
    const auto axis = normalize(delta);
    const auto side = normalize(cross(axis, add(startNormal, endNormal)));
    const double extent = length(delta);
    if (lengthSq(side) < 0.5)
        throw Reject{domain, startID, "There is no clear way between these two places. Choose others."};
    const double tolerance = extent * 1e-10;
    std::vector<double> distances(offset);
    std::unordered_map<uint64_t, double> progress;
    for (uint32_t i = 0; i < offset; ++i) {
        const auto v = sub(mesh.vertices[i].position, origin);
        const double d = dot(side, v);
        distances[i] = std::abs(d) <= tolerance ? 0 : d;
        if (distances[i] == 0) progress.emplace(i, dot(v, axis));
    }
    std::vector<Arc> arcs;
    auto connect = [&](uint64_t a, uint64_t b, uint32_t face, uint64_t existing) {
        if (progress.at(a) > progress.at(b)) std::swap(a, b);
        if (progress.at(a) < -tolerance || progress.at(b) > extent + tolerance ||
            progress.at(b) - progress.at(a) <= tolerance) return;
        arcs.push_back({a, b, face, existing});
    };
    for (uint32_t ei = 0; ei < mesh.edges.size(); ++ei) {
        const auto& e = mesh.edges[ei];
        const auto a = mesh.vertIndex.at(e.v0), b = mesh.vertIndex.at(e.v1);
        const double x = distances[a], y = distances[b];
        if (x == 0 && y == 0) connect(a, b, kInvalidIdx, e.id);
        if ((x < 0 && y > 0) || (x > 0 && y < 0)) {
            // Endpoint fractions come directly from the preview, measured from
            // the stored v0. Do not round-trip those through the plane equation.
            const double t = crossings.emplace(offset + ei, x / (x - y)).first->second;
            const auto hit = lerp(mesh.vertices[a].position, mesh.vertices[b].position, t);
            progress.emplace(offset + ei, dot(sub(hit, origin), axis));
        } else if (crossings.contains(offset + ei)) {
            throw Reject{PG_DOMAIN_EDGE, e.id, "Place both ends of the cut on their edges, away from the corners."};
        }
    }
    for (uint32_t fi = 0; fi < mesh.faces.size(); ++fi) {
        const auto& f = mesh.faces[fi];
        uint64_t hits[2]{};
        int n = 0;
        bool followsEdge = false;
        for (uint32_t k = 0; k < f.cornerCount && n <= 2; ++k) {
            const auto ci = f.cornerStart + k;
            const auto vi = mesh.cornerVert[ci];
            if (distances[vi] == 0) {
                if (distances[mesh.cornerVert[mesh.cornerNext[ci]]] == 0) followsEdge = true;
                if (n < 2) hits[n] = vi;
                ++n;
            } else {
                const auto token = offset + mesh.edgeIndex.at(mesh.corners[ci].edgeID);
                if (!crossings.contains(token)) continue;
                if (n < 2) hits[n] = token;
                ++n;
            }
        }
        if (n == 2 && !followsEdge) connect(hits[0], hits[1], fi, 0);
    }
    std::sort(arcs.begin(), arcs.end(), [&](const Arc& a, const Arc& b) {
        return progress.at(a.from) > progress.at(b.from);
    });
    std::unordered_map<uint64_t, size_t> next;
    std::unordered_map<uint64_t, int> paths;
    paths[finish] = 1;
    for (size_t i = 0; i < arcs.size(); ++i) {
        const auto& a = arcs[i];
        if (const int count = paths[a.to]) {
            paths[a.from] = std::min(2, paths[a.from] + count);
            next[a.from] = i;
        }
    }
    if (paths[start] != 1)
        throw Reject{domain, startID, "There is no clear way across the surface between these two places. Choose others."};
    std::vector<Arc> route;
    for (uint64_t at = start; at != finish;) {
        route.push_back(arcs[next.at(at)]);
        at = route.back().to;
    }
    return route;
}

struct Split {
    uint64_t vertex, secondEdge;
    double t; // relative to edge.v0
};

struct Cut {
    uint64_t a, b, edge;
};

Corner interpolate(Editor& edit, uint32_t ci, double t, uint64_t vertex, uint64_t outgoing) {
    const auto& a = edit.src.corners[ci];
    const auto& b = edit.src.corners[edit.src.cornerNext[ci]];
    PGCornerRecord c{};
    c.id = edit.allocate();
    c.vertexID = vertex;
    c.edgeID = outgoing;
    c.uv = lerpUV(a.uv, b.uv, t);
    c.flags = (a.flags | b.flags) & PG_CORNER_UNMAPPED_UV;
    if (a.flags & b.flags & PG_CORNER_HAS_SPLIT_NORMAL) {
        auto normal = normalize(lerp(toVec3d(a.splitNormal), toVec3d(b.splitNormal), t));
        if (lengthSq(normal) < 0.5)
            throw Reject{PG_DOMAIN_CORNER, a.id, "The shading on both sides of this cut points in opposite directions. Clear the custom shading there first."};
        c.flags |= PG_CORNER_HAS_SPLIT_NORMAL;
        c.splitNormal = toVec3f(normal);
    }
    return {c, {ci, t}};
}

void divide(Editor& edit, uint32_t face, const Cut& cut) {
    auto& pieces = edit.edits.at(face);
    for (auto& ring : pieces) {
        size_t size = ring.size(), a = size, b = size;
        for (size_t i = 0; i < size; ++i) {
            if (ring[i].value.vertexID == cut.a) a = i;
            if (ring[i].value.vertexID == cut.b) b = i;
        }
        if (a == size || b == size) continue;
        if ((a + 1) % size == b || (b + 1) % size == a)
            throw Reject{PG_DOMAIN_EDGE, cut.edge, "The cut runs along an edge that is already there. Choose other places."};
        auto slice = [&](size_t i, size_t j) {
            Ring out;
            while (i != j) {
                out.push_back(ring[i]);
                i = (i + 1) % size;
            }
            out.push_back(ring[j]);
            out.back().value.id = edit.allocate();
            out.back().value.edgeID = cut.edge;
            return out;
        };
        auto left = slice(a, b), right = slice(b, a);
        ring = std::move(left);
        pieces.push_back(std::move(right));
        return;
    }
    throw Reject{PG_DOMAIN_FACE, edit.src.faces[face].id, "Two parts of the cut cross inside one face. Choose the vertices in another order."};
}

void connectPath(Editor& edit, const uint64_t* ids, size_t count, const double* fractions = nullptr) {
    auto& src = edit.src;
    const uint64_t offset = src.vertices.size();
    const auto domain = fractions ? PG_DOMAIN_EDGE : PG_DOMAIN_VERTEX;
    if (count < 2) throw Reject{PG_DOMAIN_VERTEX, 0, "Select at least two vertices.", PG_ERR_INVALID_ARGUMENT};
    if (count > 256 || (src.corners.size() + src.edges.size() + src.vertices.size()) > 64000000 / (count - 1))
        throw Reject{domain, 0, "This path is too long. Connect fewer vertices at once.", PG_ERR_LIMIT_EXCEEDED};
    std::vector<uint64_t> endpoints;
    const auto& index = fractions ? src.edgeIndex : src.vertIndex;
    std::unordered_set<uint64_t> unique;
    for (size_t k = 0; k < count; ++k) {
        auto it = index.find(ids[k]);
        if (it == index.end() || !unique.insert(ids[k]).second)
            throw Reject{domain, ids[k], "Select each vertex only once.", PG_ERR_INVALID_ARGUMENT};
        endpoints.push_back((fractions ? offset : 0) + it->second);
    }

    const auto normals = computeVertexNormals(src);
    std::unordered_map<uint64_t, Split> splits;
    std::unordered_map<uint32_t, std::vector<Cut>> cuts;
    std::unordered_set<uint64_t> visited, traversed;
    auto splitEdge = [&](uint64_t token, double t) {
        const auto ei = token - offset;
        const auto& edge = src.edges[ei];
        if (splits.contains(edge.id) || traversed.contains(edge.id))
            throw Reject{PG_DOMAIN_EDGE, edge.id, "The path crosses the same edge twice. Choose the vertices in another order."};
        const auto& a = src.vertices[src.vertIndex.at(edge.v0)];
        const auto& b = src.vertices[src.vertIndex.at(edge.v1)];
        const auto vertex = edit.allocate();
        const auto second = edit.allocate();
        const float mask = static_cast<float>(a.mask + t * (b.mask - a.mask));
        edit.dst->vertices.push_back({vertex, lerp(a.position, b.position, t), mask});
        edit.dst->edges[ei].v1 = vertex;
        edit.dst->edges.push_back({second, vertex, edge.v1, edge.flags});
        splits[edge.id] = {vertex, second, t};
        edit.remap.createdVertices.push_back(vertex);
        edit.remap.createdEdges.push_back(second);
        // Both incident faces need a new corner, including the face just
        // outside a knife endpoint where there is no new diagonal.
        for (auto ci : src.edgeCorners[ei]) cuts.try_emplace(src.cornerFace[ci]);
        return vertex;
    };
    for (size_t leg = 1; leg < count; ++leg) {
        std::unordered_map<uint64_t, double> crossings;
        if (fractions) {
            crossings.emplace(endpoints[0], fractions[0]);
            crossings.emplace(endpoints[1], fractions[1]);
        }
        auto route = section(src, endpoints[leg - 1], endpoints[leg], normals, crossings);
        // Keep both endpoint vertices first in the remap, in selection order.
        uint64_t from = fractions ? splitEdge(endpoints[0], fractions[0]) : ids[leg - 1];
        const uint64_t finish = fractions ? splitEdge(endpoints[1], fractions[1]) : ids[leg];
        if (leg == 1) visited.insert(from);
        for (const Arc& step : route) {
            uint64_t to;
            if (step.to == endpoints[leg]) {
                to = finish;
            } else if (step.to < offset) {
                to = src.vertices[step.to].id;
            } else {
                to = splitEdge(step.to, crossings.at(step.to));
            }
            if (!visited.insert(to).second)
                throw Reject{PG_DOMAIN_VERTEX, to, "The path comes back to the same vertex. Choose the vertices in another order."};
            auto edge = step.existing;
            if (edge) {
                if (splits.contains(edge))
                    throw Reject{PG_DOMAIN_EDGE, edge, "The path runs back along itself. Choose the vertices in another order."};
                traversed.insert(edge);
            } else {
                edge = edit.allocate();
                edit.dst->edges.push_back({edge, from, to, PG_EDGE_NONE});
                edit.remap.createdEdges.push_back(edge);
                cuts[step.face].push_back({from, to, edge});
            }
            edit.remap.selectedResult.push_back(edge);
            from = to;
        }
    }

    for (uint32_t fi = 0; fi < src.faces.size(); ++fi) {
        const auto& face = src.faces[fi];
        auto cut = cuts.find(fi);
        if (cut == cuts.end()) continue;
        auto& ring = edit.edits[fi].emplace_back();
        for (uint32_t k = 0; k < face.cornerCount; ++k) {
            const uint32_t ci = face.cornerStart + k;
            const auto& corner = src.corners[ci];
            ring.push_back({corner, {ci}});
            auto it = splits.find(corner.edgeID);
            if (it == splits.end()) continue;
            const auto& split = it->second;
            bool forward = src.edges[src.edgeIndex.at(corner.edgeID)].v0 == corner.vertexID;
            if (!forward) ring.back().value.edgeID = split.secondEdge;
            ring.push_back(interpolate(edit, ci, forward ? split.t : 1 - split.t,
                split.vertex, forward ? split.secondEdge : corner.edgeID));
        }
        for (const auto& c : cut->second) divide(edit, fi, c);
    }
}

template<typename Op>
PGStatus perform(PGMeshRef mesh, const uint64_t* ids, size_t count, PGMeshRef* outMesh,
                 PGRemapTable* remap, PGDiagnosticList* diagnostics, Op op) {
    if (outMesh) *outMesh = nullptr;
    if (remap) *remap = {};
    try {
        if (!mesh || !outMesh || !ids || !count)
            throw Reject{PG_DOMAIN_VERTEX, 0, "Select something to edit first.", PG_ERR_INVALID_ARGUMENT};
        if (mesh->readOnlyPreview)
            throw Reject{PG_DOMAIN_FACE, 0, "This shape can only be looked at. Repair it first, then edit it."};
        if (!mesh->validated.load()) {
            const auto status = pg_mesh_validate(mesh, diagnostics);
            if (status != PG_OK) return status;
        }
        Editor edit(*mesh);
        op(edit);
        return edit.publish(outMesh, remap, diagnostics);
    } catch (const Reject& error) {
        DiagBuilder db;
        db.add(error.code, error.domain, error.id, error.message);
        db.flush(diagnostics);
        return error.code;
    } catch (const std::exception& error) {
        return handleStdException(error, diagnostics);
    } catch (...) {
        return handleUnknownException(diagnostics);
    }
}
} // namespace

PGStatus pg_mesh_rotate_edges(PGMeshRef mesh, const uint64_t* edgeIDs, size_t count, bool counterClockwise,
    PGMeshRef* outMesh, PGRemapTable* remap, PGDiagnosticList* diagnostics) {
    return perform(mesh, edgeIDs, count, outMesh, remap, diagnostics, [&](Editor& edit) {
        rotateEdges(edit, edgeIDs, count, counterClockwise);
    });
}

PGStatus pg_mesh_connect_path(PGMeshRef mesh, const uint64_t* vertexIDs, size_t count,
    PGMeshRef* outMesh, PGRemapTable* remap, PGDiagnosticList* diagnostics) {
    return perform(mesh, vertexIDs, count, outMesh, remap, diagnostics, [&](Editor& edit) {
        connectPath(edit, vertexIDs, count);
    });
}

PGStatus pg::cutEdgePath(PGMeshRef mesh, uint64_t firstID, uint64_t secondID, double firstFraction,
    double secondFraction, PGMeshRef* outMesh, PGRemapTable* remap, PGDiagnosticList* diagnostics) {
    const uint64_t edges[] = {firstID, secondID};
    const double fractions[] = {firstFraction, secondFraction};
    return perform(mesh, edges, 2, outMesh, remap, diagnostics, [&](Editor& edit) {
        connectPath(edit, edges, 2, fractions);
    });
}
