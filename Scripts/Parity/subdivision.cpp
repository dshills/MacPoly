// P03 native readback and failure checks. See subdivision.py for the independent oracle.
#include "pg_mesh_internal.hpp"
#include <array>
#include <cassert>
#ifdef NDEBUG
#error "Native subdivision checks require assertions."
#endif
#include <thread>

namespace {
using Mesh = std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)>;

Mesh subdivide(PGMeshRef source, uint32_t levels, bool pin) {
    PGMeshRef result = nullptr;
    assert(pg_modifier_subdivide_with_corners(source, levels, true, pin, 5'000'000, &result, nullptr) == PG_OK);
    assert(result && pg_mesh_validate(result, nullptr) == PG_OK);
    return Mesh(result, pg_mesh_release);
}

std::array<uint8_t, 32> digest(PGMeshRef mesh) {
    std::array<uint8_t, 32> result{};
    pg_mesh_compute_hash(mesh, result.data());
    return result;
}

void checkRanges() {
    Mesh cube(pg_mesh_create_cube(nullptr, 2, 2, 2), pg_mesh_release);
    const auto hash = digest(cube.get());
    assert(pg_modifier_preflight_subdivide(cube.get(), 4, 0).status == PG_ERR_LIMIT_EXCEEDED);
    assert(pg_modifier_preflight_subdivide(cube.get(), 4, 3071).status == PG_ERR_LIMIT_EXCEEDED);
    assert(pg_modifier_preflight_subdivide(cube.get(), 4, 3072).status == PG_OK);
    assert(pg_modifier_preflight_subdivide(cube.get(), UINT32_MAX, UINT64_MAX).status == PG_ERR_LIMIT_EXCEEDED);
    PGMeshRef rejected = nullptr;
    assert(pg_modifier_subdivide(cube.get(), 4, false, 3071, &rejected, nullptr) == PG_ERR_LIMIT_EXCEEDED);
    assert(!rejected && hash == digest(cube.get()));
    assert(subdivide(cube.get(), 4, false)->faces.size() == 1536);
    cube->nextID = UINT64_MAX - 1;
    assert(pg_modifier_preflight_subdivide(cube.get(), 1, 1000).status == PG_ERR_LIMIT_EXCEEDED);
}

void checkReuse() {
    Mesh grid(pg_mesh_create_plane(nullptr, 2, 2, 4, 4), pg_mesh_release);
    grid->corners[0].flags = PG_CORNER_UV_PINNED;
    grid->corners[1].flags = PG_CORNER_UNMAPPED_UV;
    for (auto& c : grid->corners) {
        c.flags |= PG_CORNER_HAS_SPLIT_NORMAL;
        c.splitNormal = {0, 1, 0};
    }
    grid->vertices[0].mask = 1;
    auto first = subdivide(grid.get(), 1, false);
    const auto hash = digest(first.get());
    assert(first->vertices[0].mask == 1);
    assert(first->corners[0].flags & PG_CORNER_UV_PINNED);
    assert(first->corners[1].flags & PG_CORNER_UNMAPPED_UV);
    for (const auto& c : first->corners) {
        assert(c.flags & PG_CORNER_HAS_SPLIT_NORMAL);
        assert(c.splitNormal.y == 1);
    }
    Mesh edit(pg_mesh_clone(grid.get()), pg_mesh_release);
    edit->vertices[0].position.x -= 1;
    edit->corners[0].uv = {0.125f, 0.5f};
    edit->edges[0].flags = PG_EDGE_SEAM | PG_EDGE_SHARP | PG_EDGE_CREASE;
    edit->faces[0].materialSlot = 7;
    edit->refreshBounds();
    auto next = subdivide(edit.get(), 1, false);
    assert(first->sharedTopo == next->sharedTopo);
    assert(next->cachedBounds.min.x < first->cachedBounds.min.x);
    assert(next->corners[0].uv.x == 0.125f);
    assert(next->faces[0].materialSlot == 7);
    assert(next->edges[0].flags == edit->edges[0].flags && next->edges[1].flags == edit->edges[0].flags);
    assert(hash == digest(first.get()) && hash != digest(next.get()));

    // Rebuild a genuinely separate topology and compare the same edited sample.
    PGMeshOpaque fresh;
    fresh.vertices = edit->vertices; fresh.edges = edit->edges;
    fresh.corners = edit->corners; fresh.faces = edit->faces;
    fresh.nextID = edit->nextID;
    fresh.rebuildTopology();
    auto clean = subdivide(&fresh, 1, false);
    assert(clean->sharedTopo != next->sharedTopo && digest(clean.get()) == digest(next.get()));
    std::array<std::thread, 8> workers;
    for (auto& worker : workers) worker = std::thread([&] {
        for (int i = 0; i < 20; ++i) {
            auto instance = subdivide(grid.get(), 1, false);
            assert(hash == digest(instance.get()));
        }
    });
    for (auto& worker : workers) worker.join();
    auto weak = std::weak_ptr<PGMeshDerivedTopology>(first->sharedTopo);
    first.reset();
    next.reset();
    assert(weak.expired());
}

void dump(const PGMeshOpaque& mesh) {
    printf("{\"vertices\":[");
    for (size_t i = 0; i < mesh.vertices.size(); ++i) {
        const auto& p = mesh.vertices[i].position;
        printf("%s[%.17g,%.17g,%.17g]", i ? "," : "", p.x, p.y, p.z);
    }
    printf("],\"creases\":[");
    bool first = true;
    for (const auto& e : mesh.edges) if (e.flags & PG_EDGE_CREASE) {
        printf("%s[%u,%u]", first ? "" : ",", mesh.vertIndex.at(e.v0), mesh.vertIndex.at(e.v1));
        first = false;
    }
    printf("],\"faces\":[");
    for (size_t i = 0; i < mesh.faces.size(); ++i) {
        const auto& f = mesh.faces[i];
        printf("%s[%u,[", i ? "," : "", f.materialSlot);
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            const auto& c = mesh.corners[f.cornerStart + k];
            printf("%s[%u,%.9g,%.9g]", k ? "," : "", mesh.vertIndex.at(c.vertexID), c.uv.x, c.uv.y);
        }
        printf("]]");
    }
    printf("]}");
}
}

int main() {
    checkRanges();
    checkReuse();
    for (const bool closed : {false, true}) {
        Mesh source(closed ? pg_mesh_create_cube(nullptr, 2, 2, 2) :
                             pg_mesh_create_plane(nullptr, 2, 2, 2, 2), pg_mesh_release);
        if (!closed) source->vertices[4].position.y = 0.75;
        for (unsigned i = 0; i < source->faces.size(); ++i) source->faces[i].materialSlot = i % 2;
        source->refreshBounds();
        auto original = subdivide(source.get(), 1, false);
        for (const bool crease : {false, true}) {
            if (crease) {
                for (auto& e : source->edges) {
                    auto a = source->vertices[source->vertIndex.at(e.v0)].position;
                    auto b = source->vertices[source->vertIndex.at(e.v1)].position;
                    if ((closed && a.y == 1 && b.y == 1) || (!closed && a.x == 0 && b.x == 0))
                        e.flags |= PG_EDGE_CREASE;
                }
            }
            for (const bool pin : {false, true}) {
                for (const unsigned levels : {1u, 2u}) {
                    auto evaluated = subdivide(source.get(), levels, pin);
                    if (levels == 1) assert(evaluated->sharedTopo == original->sharedTopo);
                    auto creases = [](const auto& edges) {
                        return std::count_if(edges.begin(), edges.end(), [](auto& e) { return e.flags & PG_EDGE_CREASE; });
                    };
                    assert(creases(evaluated->edges) == (creases(source->edges) << levels));
                    printf("{\"closed\":%d,\"crease\":%d,\"pin\":%d,\"levels\":%u,\"source\":", closed, crease, pin, levels);
                    dump(*source);
                    printf(",\"result\":");
                    dump(*evaluated);
                    printf("}\n");
                }
            }
        }
    }
}
