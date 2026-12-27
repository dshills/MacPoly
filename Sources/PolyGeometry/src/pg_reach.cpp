#include "pg_reach.h"
#include "pg_folds.hpp"
#include "pg_layer_sources.hpp"
#include "pg_mesh_internal.hpp"
#include <algorithm>
#include <cstdio>
#include <memory>

using namespace pg;

namespace {
bool validWeights(PGMeshRef mesh, const float* weights, size_t count) {
    if (!mesh || count != mesh->vertices.size() || (count && !weights)) return false;
    return std::all_of(weights, weights + count, [](float w) { return w >= 0 && w <= 1; });
}
constexpr float kNothing = 1e-4f;

bool thickFace(PGMeshRef mesh, const PGFaceRecord& face, const float* weights) {
    for (uint32_t k = 0; k < face.cornerCount; ++k)
        if (weights[mesh->cornerVert[face.cornerStart + k]] > kNothing) return true;
    return false;
}

// Filtering, including the edge paint and point thresholds, must agree in planning and execution.
template<class Visit>
PGStatus selectedBevel(PGMeshRef mesh, PGDomain domain, PGBevelFilter filter, double angle, const float* weights, Visit visit) {
    struct Selection {
        PGIDList ids{};
        ~Selection() { pg_id_list_free(&ids); }
    } selection;
    auto& list = selection.ids;
    const auto status = pg_modifier_bevel_ids(mesh, domain, filter, angle, &list);
    if (status != PG_OK) return status;
    for (size_t i = 0; i < list.count; ++i) {
        const uint64_t id = list.ids[i];
        if (domain == PG_DOMAIN_VERTEX) {
            if (weights[mesh->vertIndex.at(id)] >= 0.5f) visit(id, 1.0f);
        } else {
            const auto& edge = mesh->edges[mesh->edgeIndex.at(id)];
            float share = std::min(weights[mesh->vertIndex.at(edge.v0)], weights[mesh->vertIndex.at(edge.v1)]);
            if (filter == PG_BEVEL_FILTER_WEIGHT) share *= pg_edge_bevel_weight(edge.flags);
            if (share >= 0.02f) visit(id, share);
        }
    }
    return PG_OK;
}

// Count the extra triangles in bevelAttempt's point path. Replacing a
// corner by an arc of steps + 1 vertices adds steps triangles to that face.
uint64_t pointBevelTriangles(PGMeshRef mesh, uint32_t v, uint64_t steps, PGBevelCorner corner) {
    const uint64_t fan = mesh->vertexCorners[v].size();
    const uint64_t rim = fan * steps;
    if (mesh->vertexEdges[v].size() > fan) {
        if (fan <= 1) return rim;
        // A turn curves only the border, leaving straight cuts across the
        // incident faces. The width cancels from the builder's cross product.
        if (steps > 1) {
            const auto center = mesh->vertices[v].position;
            auto toward = [&](uint32_t c) {
                return normalize(sub(mesh->vertices[mesh->cornerVert[c]].position, center));
            };
            PGVec3d first{}, last{};
            for (auto c : mesh->vertexCorners[v]) {
                const auto prev = mesh->cornerPrev[c];
                if (mesh->cornerTwin[prev] == kInvalidIdx) first = toward(prev);
                if (mesh->cornerTwin[c] == kInvalidIdx) last = toward(mesh->cornerNext[c]);
            }
            if (length(cross(last, first)) > 1e-6) return fan + (fan + steps - 2);
        }
        // The gap along a straight border is a polygon with rim + 1 corners.
        return rim + (rim - 1);
    }
    if (fan <= 2) return rim; // Two faces share the arc without a cap.
    // A flat point closes all the arcs with one polygon, sharing their endpoints.
    if (steps == 1 || corner == PG_BEVEL_CORNER_FLAT) return rim + (rim - 2);
    // The default round patch has a central fan, then one quad per rim
    // segment per additional ring. The evaluator checks the emitted count
    // for other profiles and fallback patches after building.
    const uint64_t rings = (steps + 1) / 2;
    return rim + rim * (1 + 2 * (rings - 1));
}

PGPreflightResult preflightResult(PGStatus status, const char* message) {
    PGPreflightResult result{};
    result.status = status;
    std::snprintf(result.message, sizeof(result.message), "%s", message);
    return result;
}

// Indices are 32 bit. With at most 32 segments, even two grids per incident
// edge fit in 64-bit intermediates. Reject unrepresentable topology before sizing bytes.
PGPreflightResult budget(PGMeshRef mesh, uint64_t triangles, uint64_t vertices, uint64_t faces, uint64_t corners,
                         uint64_t limit, const char* message) {
    if (vertices > UINT32_MAX || faces > UINT32_MAX || corners > UINT32_MAX)
        return preflightResult(PG_ERR_OVERFLOW, "Selected modifier exceeds mesh index capacity");
    const bool over = triangles > (limit ? limit : kDefaultMaxTriangles);
    auto result = preflightResult(over ? PG_ERR_LIMIT_EXCEEDED : PG_OK, over ? message : "OK");
    result.estimatedVertices = vertices;
    result.estimatedFaces = faces;
    result.estimatedTriangles = triangles;
    // As in the whole-mesh preflight, allow for adjacency and temporary records.
    const uint64_t layerBytes = mesh->layers ? 9 * mesh->layers->uv.maps.size() + 16 * mesh->layers->color.maps.size() : 0;
    result.estimatedBytes = vertices * (sizeof(PGVertexRecord) + 48) + faces * (sizeof(PGFaceRecord) + 32)
                          + corners * (sizeof(PGCornerRecord) + 48 + layerBytes);
    return result;
}
}

PGPreflightResult pg_modifier_preflight_bevel_within(PGMeshRef mesh, PGDomain domain, uint32_t segments, PGBevelFilter filter,
                                                     double angleRadians, const float* weights, size_t count, uint64_t maxTriangles) {
    return pg_modifier_preflight_bevel_within_options(mesh, domain, {0, segments, 0.5, PG_BEVEL_CORNER_SMOOTH},
                                                      filter, angleRadians, weights, count, maxTriangles);
}

PGPreflightResult pg_modifier_preflight_bevel_within_options(PGMeshRef mesh, PGDomain domain, PGBevelOptions options,
                                                             PGBevelFilter filter, double angleRadians, const float* weights,
                                                             size_t count, uint64_t maxTriangles) {
    const auto segments = options.segments;
    if (!validWeights(mesh, weights, count) || !segments || segments > 32 || !isFinite(angleRadians) ||
        (domain != PG_DOMAIN_VERTEX && domain != PG_DOMAIN_EDGE))
        return preflightResult(PG_ERR_INVALID_ARGUMENT, "Invalid bevel area or settings");
    try {
        const uint64_t steps = segments;
        uint64_t extra = 0, alternateTriangles = 0, pointCapacity = 0;
        std::unordered_map<uint32_t, uint32_t> degree;
        const auto status = selectedBevel(mesh, domain, filter, angleRadians, weights, [&](uint64_t id, float) {
            if (domain == PG_DOMAIN_VERTEX) {
                const auto v = mesh->vertIndex.at(id);
                extra += pointBevelTriangles(mesh, v, steps, options.corner);
                // Keep the full arc and grid allowance for storage and index checks.
                pointCapacity += 2 * steps * steps * mesh->vertexCorners[v].size();
            } else {
                const auto& edge = mesh->edges[mesh->edgeIndex.at(id)];
                ++degree[mesh->vertIndex.at(edge.v0)];
                ++degree[mesh->vertIndex.at(edge.v1)];
                extra += 2 * steps;
            }
        });
        if (status != PG_OK) return preflightResult(status, "Could not select bevel elements");
        // A single strip ends in an arc or a fan. Two strips share an arc.
        // Three strips normally share one triangular grid. Budget memory for
        // the alternate per-side grids too, even on a tight triangle cap.
        for (const auto& [v, n] : degree) {
            const uint64_t fan = mesh->vertexCorners[v].size();
            if (mesh->vertexEdges[v].size() > fan) {
                if (n > 1) extra += n * steps;
            } else if (n == 1) {
                extra += steps + (fan > 3 ? 2 : 0);
            } else if (n >= 3) {
                extra += (n == 3 ? 1 : n) * steps * steps;
                if (n == 3) alternateTriangles += 2 * steps * steps;
            }
        }
        const uint64_t tris = mesh->corners.size() - 2 * mesh->faces.size() + extra;
        const uint64_t growth = domain == PG_DOMAIN_VERTEX ? pointCapacity : extra + alternateTriangles;
        return budget(mesh, tris, count + growth, mesh->faces.size() + growth, mesh->corners.size() + 3 * growth,
                      maxTriangles, "Selected bevel exceeds triangle limit");
    } catch (...) {
        return preflightResult(PG_ERR_OUT_OF_MEMORY, "Could not plan selected bevel");
    }
}

namespace {
struct SolidifyLayout {
    uint64_t faces = 0, corners = 0, quads = 0, longest = 0;
    uint64_t surfaceEdges = 0, rims = 0, backCorners = 0;
    bool hasTaper = false;
    void add(uint64_t n) {
        ++faces;
        corners += n;
        quads += n == 4;
        longest = std::max(longest, n);
    }
};

// No heap storage. Count exactly the unsplit loops that will be emitted,
// including a triangular rim where only one endpoint has thickness.
SolidifyLayout solidifyLayout(PGMeshRef mesh, bool createRim, const float* weights) {
    SolidifyLayout layout;
    for (const auto& face : mesh->faces) {
        layout.add(face.cornerCount);
        if (thickFace(mesh, face, weights)) {
            layout.add(face.cornerCount);
            layout.backCorners += face.cornerCount;
        }
    }
    for (size_t i = 0; i < mesh->edges.size(); ++i) {
        const auto loops = mesh->edgeCorners[i];
        layout.surfaceEdges += !loops.empty();
        if (!createRim || loops.size() != 1) continue;
        const auto c = loops[0];
        const int raised = (weights[mesh->cornerVert[c]] > kNothing) + (weights[mesh->cornerVert[mesh->cornerNext[c]]] > kNothing);
        if (raised) {
            ++layout.rims;
            layout.hasTaper |= raised == 1;
            layout.add(2 + raised);
        }
    }
    return layout;
}

constexpr const char* kSolidifyIDLimit = "Selected solidify exceeds element ID capacity";

bool solidifyIDsFit(PGMeshRef mesh, const SolidifyLayout& layout, const float* weights) {
    if (!layout.backCorners) return true;
    const uint64_t available = UINT64_MAX - mesh->nextID;
    // Front faces and edges keep their IDs. All corners, including front loops, are rebuilt.
    uint64_t needed = layout.corners + (layout.faces - mesh->faces.size());
    if (needed > available) return false;
    // At most one vertex and edge per back corner, and two extra edges per rim.
    if (needed + 2 * layout.backCorners + 2 * layout.rims <= available) return true;

    // Only near exhaustion, count shared back vertices and edges once, without allocating.
    auto hasBack = [&](std::span<const uint32_t> loops) {
        if (layout.backCorners == mesh->corners.size()) return !loops.empty();
        return std::any_of(loops.begin(), loops.end(), [&](uint32_t c) {
            return thickFace(mesh, mesh->faces[mesh->cornerFace[c]], weights);
        });
    };
    for (size_t v = 0; v < mesh->vertices.size(); ++v)
        needed += hasBack(mesh->vertexCorners[v]);
    for (size_t e = 0; e < mesh->edges.size(); ++e) {
        const auto loops = mesh->edgeCorners[e];
        needed += hasBack(loops);
        if (!layout.rims || loops.size() != 1) continue;
        const auto c = loops[0];
        const bool a = weights[mesh->cornerVert[c]] > kNothing;
        const bool b = weights[mesh->cornerVert[mesh->cornerNext[c]]] > kNothing;
        // Each raised boundary vertex starts one directed edge. Tapers also add a diagonal.
        needed += a + (a != b);
    }
    return needed <= available;
}

// Only the displaced candidate reveals which quads split. Match splitFolds in face order,
// including its choice of distinct diagonals. Each cut adds an edge, a face and two corners.
bool solidifyFoldIDsFit(const PGMeshOpaque& mesh, uint64_t quads) {
    const uint64_t capacity = (UINT64_MAX - mesh.nextID) / 4;
    if (quads <= capacity) return true;
    const double tol = mesh.tolerance, areaTol = tol * tol;
    FoldEdges taken;
    std::vector<PGVec3d> points(4);
    std::vector<std::array<uint32_t, 3>> triangles;
    for (const auto& face : mesh.faces) {
        if (face.cornerCount != 4) continue;
        for (uint32_t k = 0; k < 4; ++k)
            points[k] = mesh.vertices[mesh.cornerVert[face.cornerStart + k]].position;
        if (soundFace(points, tol, areaTol, triangles)) continue;
        if (foldCut(mesh, face, areaTol, taken) >= 0 && taken.size() > capacity) return false;
    }
    return true;
}

uint64_t solidifyScratch(PGMeshRef mesh, const SolidifyLayout& layout, uint64_t vertices) {
    const uint64_t faces = layout.faces, corners = layout.corners, surfaceEdges = layout.surfaceEdges;
    // Each back edge copies an original edge. A rim adds at most two
    // more edges (vertical or tapered). Wire edges are not reconstructed.
    const uint64_t edges = surfaceEdges + std::min(surfaceEdges, layout.backCorners) + 2 * layout.rims;
    const uint64_t layers = mesh->layers ? 9 * mesh->layers->uv.maps.size() + 16 * mesh->layers->color.maps.size() : 0;

    // Assembly: vertex copies, other-side IDs, reserved FaceSpecs and their
    // three arrays, preserved edge nodes/buckets, EdgeFinder and topology
    // cursors. LayerSources can hold a growing corner list and one map copy.
    const uint64_t assembly = vertices * (sizeof(PGVertexRecord) + 16) + faces * sizeof(FaceSpec)
        + corners * (sizeof(uint64_t) + sizeof(PGVec2f) + sizeof(uint32_t) + 16 + (layers ? 28 : 0))
        + 64 * surfaceEdges + 16 * edges;

    // Validation runs after assembly storage dies. Budget the direct ID table
    // plus sparse nodes/buckets: only gaps below nextID (including replaced
    // corner IDs) can push records past the new dense table. Include face sets,
    // edge uses, fans, triangulation and the largest possible quad split.
    const uint64_t f = faces + layout.quads, c = corners + 2 * layout.quads, e = edges + layout.quads;
    const uint64_t records = vertices + e + f + c;
    const uint64_t preserved = mesh->vertices.size() + surfaceEdges + mesh->faces.size();
    const uint64_t gaps = mesh->nextID > preserved ? mesh->nextID - preserved - 1 : 0;
    const uint64_t sparse = std::min(records, gaps);
    const uint64_t idStorage = 12 * records + 72 * sparse; // Element plus sparse node and rehash space
    const uint64_t incidence = 24 * vertices + 64 * e + 24 * c; // neighbors, edge uses, extra edges and fans
    const uint64_t faceChecks = 96 * f + 32 * std::min(vertices, f) + 160 * layout.longest;
    const uint64_t validation = idStorage + incidence + faceChecks;

    return 2048 + std::max(assembly, validation);
}

// Only a degenerate candidate with quads can need splitFolds. Its records,
// adjacency and ID indices stay live while the replacement is built and
// validated. Include cut sets, corner samples and layer remapping buffers.
uint64_t foldScratch(const PGMeshOpaque& candidate, uint64_t quads) {
    const uint64_t corners = candidate.corners.size();
    const uint64_t layers = candidate.layers ? 9 * candidate.layers->uv.maps.size() + 16 * candidate.layers->color.maps.size() : 0;
    return 4096 + 128 * candidate.vertices.size() + 144 * candidate.edges.size()
        + 96 * candidate.faces.size() + (80 + layers) * corners
        + 48 * quads + (48 + 2 * layers) * (corners + 2 * quads);
}
}

PGPreflightResult pg_modifier_preflight_solidify_within(PGMeshRef mesh, bool createRim, const float* weights,
                                                        size_t count, uint64_t maxTriangles) {
    if (!validWeights(mesh, weights, count)) return preflightResult(PG_ERR_INVALID_ARGUMENT, "Invalid solidify area");
    const auto layout = solidifyLayout(mesh, createRim, weights);
    if (!solidifyIDsFit(mesh, layout, weights)) return preflightResult(PG_ERR_OVERFLOW, kSolidifyIDLimit);
    const uint64_t tris = layout.corners - 2 * layout.faces;
    const uint64_t vertices = count + std::min<uint64_t>(count, layout.backCorners);
    const uint64_t cuts = layout.backCorners ? layout.quads : 0;
    auto result = budget(mesh, tris, vertices, layout.faces + cuts, layout.corners + 2 * cuts,
                         maxTriangles, "Selected solidify exceeds triangle limit");
    if (!layout.backCorners) result.estimatedBytes = 0;
    else if (result.status != PG_ERR_OVERFLOW)
        result.estimatedBytes = std::max(result.estimatedBytes, solidifyScratch(mesh, layout, vertices));
    return result;
}

PGStatus pg_mesh_with_mask(PGMeshRef mesh, const float* values, size_t count, PGMeshRef* outMesh) {
    if (outMesh) *outMesh = nullptr;
    if (!outMesh || !validWeights(mesh, values, count) || mesh->readOnlyPreview) return PG_ERR_INVALID_ARGUMENT;
    std::unique_ptr<PGMeshOpaque> copy(pg_mesh_clone(mesh));
    if (!copy) return PG_ERR_OUT_OF_MEMORY;
    for (size_t i = 0; i < count; ++i) copy->vertices[i].mask = values[i];
    *outMesh = copy.release();
    return PG_OK;
}

PGStatus pg_modifier_bevel_within(PGMeshRef mesh, PGDomain domain, PGBevelOptions options, bool earlierCorners, PGBevelFilter filter, double angleRadians,
                                  const float* weights, size_t count, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics) {
    if (outMesh) *outMesh = nullptr;
    if (!outMesh || !validWeights(mesh, weights, count) || mesh->readOnlyPreview) return PG_ERR_INVALID_ARGUMENT;
    try {
        const bool points = domain == PG_DOMAIN_VERTEX;
        std::vector<uint64_t> chosen;
        std::unordered_map<uint64_t, float> shares;
        const auto status = selectedBevel(mesh, domain, filter, angleRadians, weights, [&](uint64_t id, float share) {
            chosen.push_back(id);
            if (!points) shares[id] = share;
        });
        if (status != PG_OK) return status;
        if (chosen.empty()) {
            *outMesh = pg_mesh_clone(mesh);
            return *outMesh ? PG_OK : PG_ERR_OUT_OF_MEMORY;
        }
        BevelShape shape;
        shape.profile = points ? std::min(options.profile, kSquarestPointProfile) : options.profile;
        shape.corner = options.corner;
        shape.vertices = points;
        shape.carry = !earlierCorners; // with it come the corners without dents
        if (!points) {
            shape.weighted = std::any_of(shares.begin(), shares.end(), [](const auto& s) { return s.second < 1; });
            if (shape.weighted) shape.shares = &shares;
        }
        return bevelMeshEdges(mesh, chosen.data(), chosen.size(), options.width, options.segments, !earlierCorners, outMesh, nullptr, outDiagnostics, shape);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

namespace {
// A tapered rim ends on a front vertex. If both rims of a raised boundary
// vertex taper away from it, neither shares an edge with the back. The
// resulting two fans would meet only at its copy and fail mesh validation.
bool pinchedRim(PGMeshRef mesh, size_t vertex, const float* weights) {
    bool boundary = false;
    for (auto edge : mesh->vertexEdges[vertex]) {
        const auto loops = mesh->edgeCorners[edge];
        if (loops.size() != 1) continue;
        boundary = true;
        const auto a = mesh->cornerVert[loops[0]], b = mesh->cornerVert[mesh->cornerNext[loops[0]]];
        if (weights[a == vertex ? b : a] > kNothing) return false;
    }
    return boundary;
}

PGStatus buildSolidify(PGMeshRef mesh, double thickness, double offset, bool createRim, const float* weights,
                       const SolidifyLayout& layout, std::unique_ptr<PGMeshOpaque>& candidate, PGDiagnosticList* diagnostics) {
    // Mark back-side vertices in the same buffer that will hold their IDs.
    const size_t count = mesh->vertices.size();
    std::vector<uint64_t> other(count);
    size_t copies = 0;
    for (const auto& face : mesh->faces) if (thickFace(mesh, face, weights)) {
        for (uint32_t k = 0; k < face.cornerCount; ++k) {
            auto& mark = other[mesh->cornerVert[face.cornerStart + k]];
            if (!mark) { mark = 1; ++copies; }
        }
    }
    uint64_t nextID = mesh->nextID;
    std::vector<PGVertexRecord> vertices;
    vertices.reserve(count + copies);
    {
        const auto normals = computeVertexNormals(*mesh);
        double outer = thickness * 0.5 * (1 + offset), inner = thickness * 0.5 * (offset - 1);
        if (thickness < 0) std::swap(outer, inner);
        for (size_t i = 0; i < count; ++i) {
            const double w = weights[i] > kNothing ? weights[i] : 0;
            PGVertexRecord v = mesh->vertices[i];
            v.position = add(v.position, mul(normals[i], outer * w));
            vertices.push_back(v);
            if (!other[i]) continue;
            v.id = other[i] = nextID++;
            if (layout.hasTaper && w > 0 && pinchedRim(mesh, i, weights)) {
                DiagBuilder error;
                error.add(PG_ERR_NON_MANIFOLD, PG_DOMAIN_VERTEX, v.id, 2, 0, "Separate groups of faces touch at a single vertex");
                error.flush(diagnostics);
                return PG_ERR_NON_MANIFOLD;
            }
            v.position = add(mesh->vertices[i].position, mul(normals[i], inner * w));
            vertices.push_back(v);
        }
    }
    std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash> kept;
    std::vector<FaceSpec> faces;
    faces.reserve(layout.faces);
    LayerSources sources(*mesh);
    auto side = [&](size_t f, bool back) {
        const auto& face = mesh->faces[f];
        FaceSpec spec;
        spec.id = back ? nextID++ : face.id;
        spec.materialSlot = face.materialSlot;
        spec.flags = face.flags;
        spec.vertexIDs.reserve(face.cornerCount);
        spec.uvs.reserve(face.cornerCount);
        spec.cornerFlags.reserve(face.cornerCount);
        for (uint32_t k = 0; k < face.cornerCount; ++k) {
            const uint32_t c = face.cornerStart + (back ? face.cornerCount - 1 - k : k);
            spec.vertexIDs.push_back(back ? other[mesh->cornerVert[c]] : mesh->corners[c].vertexID);
            spec.uvs.push_back(mesh->corners[c].uv);
            sources.add(c);
            spec.cornerFlags.push_back(mesh->corners[c].flags & ~uint32_t(PG_CORNER_HAS_SPLIT_NORMAL));
        }
        faces.push_back(std::move(spec));
    };
    for (size_t f = 0; f < mesh->faces.size(); ++f) side(f, false);
    for (size_t f = 0; f < mesh->faces.size(); ++f) if (thickFace(mesh, mesh->faces[f], weights)) side(f, true);

    if (createRim) for (size_t e = 0; e < mesh->edges.size(); ++e) {
        const auto& loops = mesh->edgeCorners[e];
        if (loops.size() != 1) continue;
        const uint32_t c0 = loops[0], c1 = mesh->cornerNext[c0], a = mesh->cornerVert[c0], b = mesh->cornerVert[c1];
        const bool wideA = weights[a] > kNothing, wideB = weights[b] > kNothing;
        if (!wideA && !wideB) continue; // nothing opens up here
        const auto& owner = mesh->faces[mesh->cornerFace[c0]];
        FaceSpec rim;
        rim.id = nextID++;
        rim.materialSlot = owner.materialSlot;
        rim.flags = owner.flags;
        rim.vertexIDs.reserve(2 + wideA + wideB);
        rim.uvs.reserve(2 + wideA + wideB);
        rim.vertexIDs.push_back(mesh->vertices[b].id);
        rim.vertexIDs.push_back(mesh->vertices[a].id);
        rim.uvs.push_back(mesh->corners[c1].uv);
        rim.uvs.push_back(mesh->corners[c0].uv);
        sources.add(c1);
        sources.add(c0);
        // Where the thickness runs out the rim ends in a point.
        if (wideA) { rim.vertexIDs.push_back(other[a]); rim.uvs.push_back(mesh->corners[c0].uv); sources.add(c0); }
        if (wideB) { rim.vertexIDs.push_back(other[b]); rim.uvs.push_back(mesh->corners[c1].uv); sources.add(c1); }
        rim.cornerFlags.assign(rim.vertexIDs.size(), PG_CORNER_NONE);
        faces.push_back(std::move(rim));
    }
    kept.reserve(layout.surfaceEdges);
    for (size_t i = 0; i < mesh->edges.size(); ++i) if (!mesh->edgeCorners[i].empty()) {
        const auto& edge = mesh->edges[i];
        kept[EdgeKey(edge.v0, edge.v1)] = {edge.id, edge.flags};
    }
    candidate.reset(buildMeshFromSpecs(mesh->uuid, nextID, vertices, faces, &kept, false));
    sources.carry(*candidate);
    return PG_OK;
}
}

PGStatus pg_modifier_solidify_within(PGMeshRef mesh, double thickness, double offset, bool createRim,
                                     const float* weights, size_t count, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics) {
    return pg_modifier_solidify_within_reserving(mesh, thickness, offset, createRim, weights, count, nullptr, nullptr,
                                                outMesh, outDiagnostics);
}

PGStatus pg_modifier_solidify_within_reserving(PGMeshRef mesh, double thickness, double offset, bool createRim,
                                               const float* weights, size_t count, bool (*reserve)(void*, uint64_t), void* context,
                                               PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics) {
    if (outMesh) *outMesh = nullptr;
    if (!outMesh || !validWeights(mesh, weights, count) || mesh->readOnlyPreview || !isFinite(thickness) || !isFinite(offset) ||
        std::abs(thickness) < 1e-9) return PG_ERR_INVALID_ARGUMENT;
    try {
        const auto layout = solidifyLayout(mesh, createRim, weights);
        if (!layout.backCorners) {
            pg_mesh_retain(mesh);
            *outMesh = mesh;
            return PG_OK;
        }
        auto overflow = [&] {
            DiagBuilder error;
            error.add(PG_ERR_OVERFLOW, PG_DOMAIN_FACE, 0, kSolidifyIDLimit);
            error.flush(outDiagnostics);
            return PG_ERR_OVERFLOW;
        };
        if (!solidifyIDsFit(mesh, layout, weights)) return overflow();
        std::unique_ptr<PGMeshOpaque> candidate;
        const auto built = buildSolidify(mesh, thickness, offset, createRim, weights, layout, candidate, outDiagnostics);
        if (built != PG_OK) return built;
        const auto status = pg_mesh_validate(candidate.get(), outDiagnostics);
        if (status == PG_OK) {
            *outMesh = candidate.release();
            return PG_OK;
        }
        if (status != PG_ERR_DEGENERATE_GEOMETRY || !layout.quads) return status;
        if (outDiagnostics) pg_diagnostic_list_free(outDiagnostics);
        if (!solidifyFoldIDsFit(*candidate, layout.quads)) return overflow();
        if (reserve && !reserve(context, foldScratch(*candidate, layout.quads))) return PG_ERR_LIMIT_EXCEEDED;
        return publishSplittingFolds(candidate.release(), outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
