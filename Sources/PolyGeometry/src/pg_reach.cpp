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
    if (!validWeights(mesh, weights, count) || !segments || segments > 32 || !isFinite(angleRadians) ||
        (domain != PG_DOMAIN_VERTEX && domain != PG_DOMAIN_EDGE))
        return preflightResult(PG_ERR_INVALID_ARGUMENT, "Invalid bevel area or settings");
    try {
        const uint64_t steps = segments;
        uint64_t extra = 0, alternateTriangles = 0;
        std::unordered_map<uint32_t, uint32_t> degree;
        const auto status = selectedBevel(mesh, domain, filter, angleRadians, weights, [&](uint64_t id, float) {
            if (domain == PG_DOMAIN_VERTEX) {
                const uint64_t fan = mesh->vertexCorners[mesh->vertIndex.at(id)].size();
                extra += 2 * fan * steps * steps; // face arcs plus point grids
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
        const uint64_t growth = extra + alternateTriangles;
        return budget(mesh, tris, count + growth, mesh->faces.size() + growth, mesh->corners.size() + 3 * growth,
                      maxTriangles, "Selected bevel exceeds triangle limit");
    } catch (...) {
        return preflightResult(PG_ERR_OUT_OF_MEMORY, "Could not plan selected bevel");
    }
}

PGPreflightResult pg_modifier_preflight_solidify_within(PGMeshRef mesh, bool createRim, const float* weights,
                                                        size_t count, uint64_t maxTriangles) {
    if (!validWeights(mesh, weights, count)) return preflightResult(PG_ERR_INVALID_ARGUMENT, "Invalid solidify area");
    uint64_t faces = mesh->faces.size(), corners = mesh->corners.size();
    for (const auto& face : mesh->faces) if (thickFace(mesh, face, weights)) {
        ++faces;
        corners += face.cornerCount;
    }
    // Only an original boundary can get a rim. One raised endpoint makes
    // a triangle, two make a quad. Either also guarantees a thick owner.
    if (createRim) for (size_t i = 0; i < mesh->edges.size(); ++i) {
        const auto& loops = mesh->edgeCorners[i];
        if (loops.size() != 1) continue;
        const auto c = loops[0];
        const int raised = (weights[mesh->cornerVert[c]] > kNothing) + (weights[mesh->cornerVert[mesh->cornerNext[c]]] > kNothing);
        if (raised) { ++faces; corners += 2 + raised; }
    }
    // A folded quad can become two triangles without changing the triangle count.
    const uint64_t tris = corners - 2 * faces;
    return budget(mesh, tris, 2 * count, tris, 3 * tris, maxTriangles, "Selected solidify exceeds triangle limit");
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

PGStatus pg_modifier_solidify_within(PGMeshRef mesh, double thickness, double offset, bool createRim,
                                     const float* weights, size_t count, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics) {
    if (outMesh) *outMesh = nullptr;
    if (!outMesh || !validWeights(mesh, weights, count) || mesh->readOnlyPreview || !isFinite(thickness) || !isFinite(offset) ||
        std::abs(thickness) < 1e-9) return PG_ERR_INVALID_ARGUMENT;
    try {
        const auto normals = computeVertexNormals(*mesh);
        double outer = thickness * 0.5 * (1 + offset), inner = thickness * 0.5 * (offset - 1);
        if (thickness < 0) std::swap(outer, inner);

        // A face gets a second side when any of its corners has weight.
        std::vector<uint8_t> thick(mesh->faces.size()), used(count);
        for (size_t f = 0; f < thick.size(); ++f) {
            const auto& face = mesh->faces[f];
            thick[f] = thickFace(mesh, face, weights);
            if (thick[f]) for (uint32_t k = 0; k < face.cornerCount; ++k) used[mesh->cornerVert[face.cornerStart + k]] = 1;
        }

        uint64_t nextID = mesh->nextID;
        std::vector<PGVertexRecord> vertices;
        std::vector<uint64_t> other(count);
        vertices.reserve(count * 2);
        for (size_t i = 0; i < count; ++i) {
            const double w = weights[i] > kNothing ? weights[i] : 0;
            PGVertexRecord v = mesh->vertices[i];
            v.position = add(v.position, mul(normals[i], outer * w));
            vertices.push_back(v);
            if (!used[i]) continue;
            v.id = other[i] = nextID++;
            v.position = add(mesh->vertices[i].position, mul(normals[i], inner * w));
            vertices.push_back(v);
        }

        std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash> kept;
        std::vector<FaceSpec> faces;
        faces.reserve(mesh->faces.size() * 2);
        LayerSources sources(*mesh);
        auto side = [&](size_t f, bool back) {
            const auto& face = mesh->faces[f];
            FaceSpec spec;
            spec.id = back ? nextID++ : face.id;
            spec.materialSlot = face.materialSlot;
            spec.flags = face.flags;
            for (uint32_t k = 0; k < face.cornerCount; ++k) {
                const uint32_t c = face.cornerStart + (back ? face.cornerCount - 1 - k : k);
                spec.vertexIDs.push_back(back ? other[mesh->cornerVert[c]] : mesh->corners[c].vertexID);
                spec.uvs.push_back(mesh->corners[c].uv);
                sources.add(c);
                spec.cornerFlags.push_back(mesh->corners[c].flags & ~uint32_t(PG_CORNER_HAS_SPLIT_NORMAL));
            }
            faces.push_back(std::move(spec));
        };
        for (size_t f = 0; f < thick.size(); ++f) side(f, false);
        for (size_t f = 0; f < thick.size(); ++f) if (thick[f]) side(f, true);

        if (createRim) for (size_t e = 0; e < mesh->edges.size(); ++e) {
            const auto& loops = mesh->edgeCorners[e];
            if (loops.size() != 1 || !thick[mesh->cornerFace[loops[0]]]) continue;
            const uint32_t c0 = loops[0], c1 = mesh->cornerNext[c0], a = mesh->cornerVert[c0], b = mesh->cornerVert[c1];
            const bool wideA = weights[a] > kNothing, wideB = weights[b] > kNothing;
            if (!wideA && !wideB) continue; // nothing opens up here
            const auto& owner = mesh->faces[mesh->cornerFace[c0]];
            FaceSpec rim;
            rim.id = nextID++;
            rim.materialSlot = owner.materialSlot;
            rim.flags = owner.flags;
            rim.vertexIDs = {mesh->vertices[b].id, mesh->vertices[a].id};
            rim.uvs = {mesh->corners[c1].uv, mesh->corners[c0].uv};
            sources.add(c1);
            sources.add(c0);
            // Where the thickness runs out the rim ends in a point.
            if (wideA) { rim.vertexIDs.push_back(other[a]); rim.uvs.push_back(mesh->corners[c0].uv); sources.add(c0); }
            if (wideB) { rim.vertexIDs.push_back(other[b]); rim.uvs.push_back(mesh->corners[c1].uv); sources.add(c1); }
            rim.cornerFlags.assign(rim.vertexIDs.size(), PG_CORNER_NONE);
            faces.push_back(std::move(rim));
        }
        for (const auto& edge : mesh->edges) kept[EdgeKey(edge.v0, edge.v1)] = {edge.id, edge.flags};
        std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(mesh->uuid, nextID, vertices, faces, &kept, false));
        sources.carry(*candidate);
        return publishSplittingFolds(candidate.release(), outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
