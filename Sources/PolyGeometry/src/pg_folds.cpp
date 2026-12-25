#include "pg_folds.hpp"
#include "pg_corner_blend.hpp"

using namespace pg;

std::unique_ptr<PGMeshOpaque> pg::splitFolds(const PGMeshOpaque& mesh, FoldRule rule) {
    AABB3d box;
    for (const auto& v : mesh.vertices) box.expand(v.position);
    const double tol = box.valid() ? std::max(1e-9, length(sub(box.max, box.min)) * 1e-10) : 1e-9, areaTol = tol * tol;
    std::vector<int8_t> cuts(mesh.faces.size(), -1);
    std::vector<PGVec3d> points;
    std::vector<std::array<uint32_t, 3>> triangles;
    FoldEdges taken;
    size_t count = 0;
    for (size_t f = 0; f < mesh.faces.size(); ++f) {
        const auto& face = mesh.faces[f];
        if (face.cornerCount != 4) continue;
        points.clear();
        for (uint32_t k = 0; k < 4; ++k) points.push_back(mesh.vertices[mesh.cornerVert[face.cornerStart + k]].position);
        if (soundFace(points, tol, areaTol, triangles)) continue;
        cuts[f] = static_cast<int8_t>(foldCut(mesh, face, areaTol, taken, rule));
        count += cuts[f] >= 0;
    }
    if (!count) return nullptr;

    std::unique_ptr<PGMeshOpaque> out(pg_mesh_clone(const_cast<PGMeshRef>(&mesh)));
    if (!out) throw std::bad_alloc();
    // The clone shares its topology with the source, so start one of its own.
    auto next = std::make_unique<PGMeshOpaque>();
    std::memcpy(next->uuid, mesh.uuid, sizeof(next->uuid));
    next->nextID = mesh.nextID;
    next->readOnlyPreview = mesh.readOnlyPreview;
    next->vertices = std::move(out->vertices);
    next->edges = std::move(out->edges);
    out.reset();
    std::vector<Sample> samples;
    samples.reserve(mesh.corners.size() + 2 * count);
    next->corners.reserve(mesh.corners.size() + 2 * count);
    next->faces.reserve(mesh.faces.size() + count);
    next->edges.reserve(mesh.edges.size() + count);
    auto corner = [&](uint32_t source, uint64_t id, uint64_t edge) {
        auto c = mesh.corners[source];
        c.id = id;
        c.edgeID = edge;
        next->corners.push_back(c);
        samples.push_back({{source, 0, 0}, {1, 0, 0}});
    };
    for (size_t f = 0; f < mesh.faces.size(); ++f) {
        const auto& face = mesh.faces[f];
        auto copy = face;
        copy.cornerStart = static_cast<uint32_t>(next->corners.size());
        auto keep = [&](uint32_t c) { corner(c, mesh.corners[c].id, mesh.corners[c].edgeID); };
        if (cuts[f] < 0) {
            for (uint32_t k = 0; k < face.cornerCount; ++k) keep(face.cornerStart + k);
            next->faces.push_back(copy);
            continue;
        }
        const uint32_t s = face.cornerStart, a = s + cuts[f], b = a + 1, c = a + 2, d = s + (cuts[f] + 3) % 4;
        const uint64_t edge = next->nextID++;
        next->edges.push_back({edge, mesh.corners[a].vertexID, mesh.corners[c].vertexID, PG_EDGE_NONE});
        keep(a); keep(b); corner(c, next->nextID++, edge);
        copy.cornerCount = 3;
        next->faces.push_back(copy);
        copy.id = next->nextID++;
        copy.cornerStart += 3;
        corner(a, next->nextID++, edge); keep(c); keep(d);
        next->faces.push_back(copy);
    }
    next->rebuildTopology();
    carryLayers(mesh, *next, samples);
    return next;
}

PGStatus pg::validateLevel(PGMeshRef mesh, PGDiagnosticList* diagnostics) {
    const auto status = pg_mesh_validate(mesh, diagnostics);
    mesh->folded = false;
    if (status != PG_ERR_DEGENERATE_GEOMETRY) return status;
    auto split = splitFolds(*mesh);
    if (!split || pg_mesh_validate(split.get(), nullptr) != PG_OK) return status;
    if (diagnostics) pg_diagnostic_list_free(diagnostics);
    mesh->folded = true;
    return PG_OK;
}

PGStatus pg::publishSplittingFolds(PGMeshOpaque* candidate, PGMeshRef* outMesh, PGDiagnosticList* diagnostics) {
    std::unique_ptr<PGMeshOpaque> mesh(candidate);
    if (!mesh) return PG_ERR_OUT_OF_MEMORY;
    if (pg_mesh_validate(mesh.get(), nullptr) == PG_ERR_DEGENERATE_GEOMETRY) {
        if (auto split = splitFolds(*mesh); split && pg_mesh_validate(split.get(), nullptr) == PG_OK) mesh = std::move(split);
    }
    return validateAndPublish(mesh.release(), outMesh, diagnostics);
}

bool pg_mesh_has_folds(PGMeshRef mesh) { return mesh && mesh->folded; }

PGStatus pg_mesh_split_folds(PGMeshRef mesh, PGMeshRef* outMesh, PGDiagnosticList* diagnostics) {
    if (outMesh) *outMesh = nullptr;
    if (!mesh || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    try {
        auto split = splitFolds(*mesh);
        *outMesh = split ? split.release() : pg_mesh_clone(mesh);
        if (*outMesh) (*outMesh)->folded = false;
        return *outMesh ? PG_OK : PG_ERR_OUT_OF_MEMORY;
    } catch (const std::exception& e) { return handleStdException(e, diagnostics); }
    catch (...) { return handleUnknownException(diagnostics); }
}
