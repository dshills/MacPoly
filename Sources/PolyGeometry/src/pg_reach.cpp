#include "pg_reach.h"
#include "pg_folds.hpp"
#include "pg_layer_sources.hpp"
#include "pg_mesh_internal.hpp"
#include <algorithm>
#include <memory>

using namespace pg;

namespace {
bool validWeights(PGMeshRef mesh, const float* weights, size_t count) {
    if (!mesh || count != mesh->vertices.size() || (count && !weights)) return false;
    return std::all_of(weights, weights + count, [](float w) { return w >= 0 && w <= 1; });
}
constexpr float kNothing = 1e-4f;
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
        PGIDList list{};
        const PGStatus status = pg_modifier_bevel_ids(mesh, domain, filter, angleRadians, &list);
        if (status != PG_OK) return status;
        const bool points = domain == PG_DOMAIN_VERTEX;
        std::vector<uint64_t> chosen;
        std::unordered_map<uint64_t, float> shares;
        for (size_t i = 0; i < list.count; ++i) {
            const uint64_t id = list.ids[i];
            if (points) {
                if (weights[mesh->vertIndex.at(id)] >= 0.5f) chosen.push_back(id);
                continue;
            }
            const auto& edge = mesh->edges[mesh->edgeIndex.at(id)];
            float share = std::min(weights[mesh->vertIndex.at(edge.v0)], weights[mesh->vertIndex.at(edge.v1)]);
            if (filter == PG_BEVEL_FILTER_WEIGHT) share *= pg_edge_bevel_weight(edge.flags);
            if (share < 0.02f) continue; // too thin to see, and it would leave slivers
            shares[id] = share;
            chosen.push_back(id);
        }
        pg_id_list_free(&list);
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
            for (uint32_t k = 0; k < face.cornerCount; ++k)
                if (weights[mesh->cornerVert[face.cornerStart + k]] > kNothing) thick[f] = 1;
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
