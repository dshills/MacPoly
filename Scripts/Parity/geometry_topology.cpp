// Independently reconstruct editable indices from each evaluated mesh and
// compare every lookup, ordered incident list, face cycle and opposite corner.
#include "pg_mesh_internal.hpp"
#ifdef NDEBUG
#error "This check requires assertions. Compile without -DNDEBUG."
#endif
#include <cassert>
#include <cstring>
#include <iostream>

static void check(const PGMeshOpaque& mesh) {
    PGMeshOpaque rebuilt;
    rebuilt.vertices = mesh.vertices;
    rebuilt.edges = mesh.edges;
    rebuilt.faces = mesh.faces;
    rebuilt.corners = mesh.corners;
    rebuilt.nextID = mesh.nextID;
    rebuilt.rebuildTopology();
    auto sameMap = [](auto& a, auto& b, const auto& rows) {
        assert(a.size() == b.size());
        for (size_t i = 0; i < rows.size(); ++i) {
            auto key = rows[i].id;
            assert(a.at(key) == i);
            assert(b.at(key) == i);
            for (uint64_t probe : {key - 1, key + 1, UINT64_MAX, uint64_t{0}}) {
                assert(a.count(probe) == b.count(probe));
                if (a.count(probe)) assert(a.at(probe) == b.at(probe));
            }
        }
    };
    sameMap(mesh.vertIndex, rebuilt.vertIndex, mesh.vertices);
    sameMap(mesh.edgeIndex, rebuilt.edgeIndex, mesh.edges);
    sameMap(mesh.faceIndex, rebuilt.faceIndex, mesh.faces);
    sameMap(mesh.cornerIndex, rebuilt.cornerIndex, mesh.corners);
    assert(mesh.cornerVert == rebuilt.cornerVert);
    assert(mesh.cornerFace == rebuilt.cornerFace);
    assert(mesh.cornerTwin == rebuilt.cornerTwin);
    assert(mesh.cornerNext == rebuilt.cornerNext);
    assert(mesh.cornerPrev == rebuilt.cornerPrev);
    auto sameRows = [](const PGAdjacency& a, const PGAdjacency& b) {
        assert(a.offsets == b.offsets);
        assert(a.items == b.items);
    };
    sameRows(mesh.vertexEdges, rebuilt.vertexEdges);
    sameRows(mesh.vertexCorners, rebuilt.vertexCorners);
    sameRows(mesh.edgeCorners, rebuilt.edgeCorners);
    assert(mesh.tolerance == rebuilt.tolerance);
    const auto a = mesh.cachedBounds, b = rebuilt.cachedBounds;
    assert(a.valid == b.valid);
    assert(a.min.x == b.min.x && a.min.y == b.min.y && a.min.z == b.min.z);
    assert(a.max.x == b.max.x && a.max.y == b.max.y && a.max.z == b.max.z);
    assert(pg_mesh_validate(&rebuilt, nullptr) == PG_OK);
}

// A changed transform must not reuse cached attributes or bounds. Force
// ranges with a partial final worker and more than 32 disjoint slices.
static void checkMaterialization(uint32_t x, uint32_t y, uint32_t count, double sign) {
    uint8_t uuid[16]{};
    auto grid = pg_mesh_create_plane(uuid, 2, 3, x, y);
    auto fresh = pg_mesh_create_plane(uuid, 2, 3, x, y);
    assert(grid && fresh);
    auto evaluate = [=](PGMeshRef input, double shift, double angle) {
        PGMeshRef output = nullptr;
        assert(pg_modifier_array(input, count, {shift,-1.25,0.25}, {0.0,angle,0.0},
                                 {sign,1.0,1.001}, 5000000, &output, nullptr) == PG_OK);
        assert(output && output->validated.load());
        return output;
    };
    auto seed = evaluate(grid, 2.0, 0.0);
    auto warm = evaluate(grid, 4.5, 0.17);
    auto cold = evaluate(fresh, 4.5, 0.17);
    assert(seed->sharedTopo == warm->sharedTopo);
    assert(cold->sharedTopo != warm->sharedTopo);
    assert(warm->vertices.back().position.x != seed->vertices.back().position.x);
    check(*warm);
    check(*cold);
    PGByteBuffer a{}, b{};
    assert(pg_mesh_encode_mpmesh(warm, &a, nullptr) == PG_OK);
    assert(pg_mesh_encode_mpmesh(cold, &b, nullptr) == PG_OK);
    assert(a.size > 0 && a.size == b.size && std::memcmp(a.data, b.data, a.size) == 0);
    PGMeshRef decoded = nullptr;
    assert(pg_mesh_decode_mpmesh(a.data, a.size, false, &decoded, nullptr) == PG_OK);
    check(*decoded);
    pg_byte_buffer_free(&a);
    pg_byte_buffer_free(&b);
    for (auto mesh : {seed, warm, cold, decoded, grid, fresh}) pg_mesh_release(mesh);
}

static void checkReplicaTolerance() {
    uint8_t uuid[16]{};
    PGMeshRef src = pg_mesh_create_plane(uuid, 1, 1, 8, 8);
    assert(src && pg_mesh_validate(src, nullptr) == PG_OK);
    PGMeshRef nearby = nullptr;
    assert(pg_modifier_array(src, 2, {2,0,0}, {}, {1,1,1}, 5000000, &nearby, nullptr) == PG_OK);
    assert(nearby && nearby->tolerance == src->tolerance);
    check(*nearby);
    pg_mesh_release(nearby);

    // The step makes the output tolerance roughly 0.2. The enlarged second
    // copy has edges of length 1 but copy zero still has edges of length 0.125.
    // Reusing validation without checking tolerance would accept this mesh.
    PGMeshRef wide = nullptr;
    assert(pg_modifier_array(src, 2, {2e9,0,0}, {}, {8,8,8}, 5000000, &wide, nullptr) ==
           PG_ERR_DEGENERATE_GEOMETRY);
    assert(!wide);

    // Shrinking the second copy at unchanged tolerance must still be checked.
    PGMeshRef tiny = pg_mesh_create_plane(uuid, 1e-3, 1e-3, 8, 8);
    assert(tiny && pg_mesh_validate(tiny, nullptr) == PG_OK);
    assert(pg_modifier_array(tiny, 2, {1,0,0}, {}, {2e-6,1,1}, 5000000, &wide, nullptr) ==
           PG_ERR_DEGENERATE_GEOMETRY);
    assert(!wide);
    pg_mesh_release(tiny);
    pg_mesh_release(src);
}

int main() {
    checkReplicaTolerance();
    checkMaterialization(9, 7, 67, -1);
    checkMaterialization(33, 25, 8, 1);
    checkMaterialization(71, 63, 17, 1);
    PGFlatIDMap sparse;
    sparse[27] = 0;
    sparse[3] = 1;
    PGFlatIDMap generated;
    generated.generated(43, 50, &sparse);
    assert(generated.at(27) == 0 && generated.at(3) == 1);
    assert(generated.at(43) == 2 && generated.at(92) == 51);
    assert(!generated.count(42) && !generated.count(93));
    uint8_t uuid[16]{};
    assert(PGReplicaPlan::resident.load() == 0);
    auto source = pg_mesh_create_plane(uuid, 2, 3, 128, 128);
    assert(source);
    PGMeshRef first = nullptr, moved = nullptr, reflected = nullptr;
    assert(pg_modifier_array(source, 4, {3,0,0}, {}, {1,1,1}, 5000000, &first, nullptr) == PG_OK);
    const auto allocated = PGReplicaPlan::resident.load();
    assert(allocated > 0 && allocated <= PGReplicaPlan::capacity);
    // Rebuild the coordinates under a new step. Reuse connectivity only.
    assert(pg_modifier_array(source, 4, {4,0,0}, {}, {1,1,1}, 5000000, &moved, nullptr) == PG_OK);
    assert(moved->sharedTopo == first->sharedTopo);
    assert(moved->vertices.back().position.x == first->vertices.back().position.x + 3);
    assert(pg_modifier_array(source, 4, {4,0,0}, {}, {-1,1,1}, 5000000, &reflected, nullptr) == PG_OK);
    assert(reflected->sharedTopo != first->sharedTopo);
    pg_mesh_release(source);
    assert(PGReplicaPlan::resident.load() == 0);
    for (auto m : {first, moved, reflected}) {
        check(*m);
        pg_mesh_release(m);
    }
    for (auto original : {pg_mesh_create_cube(uuid, 2, 2, 2), pg_mesh_create_plane(uuid, 2, 3, 31, 12),
                          pg_mesh_create_uv_sphere(uuid, 1, 17, 11)}) {
        assert(original);
        check(*original);
        PGMeshRef current = original;
        for (int i = 0; i < 4; ++i) {
            PGMeshRef next = nullptr;
            if (i % 2 == 0) {
                assert(pg_modifier_array(current, 3, {3, 1, 2}, {0, 0.2, 0}, {-1, 1, 1}, 5000000, &next, nullptr) == PG_OK);
            } else {
                assert(pg_modifier_mirror(current, PG_AXIS_Y, false, 1e-4, false, 5000000, &next, nullptr) == PG_OK);
            }
            pg_mesh_release(current);
            current = next;
            check(*current);
            auto clone = pg_mesh_clone(current);
            assert(clone && clone->sharedTopo == current->sharedTopo);
            check(*clone);
            pg_mesh_release(clone);
        }
        pg_mesh_release(current);
    }
    std::cout << "All replicated topology and map checks passed.\n";
}
