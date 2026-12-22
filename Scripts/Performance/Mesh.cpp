#include "poly_geometry.h"
#include <algorithm>
#include <cassert>
#include <chrono>
#include <cstdio>
#include <unordered_set>
#include <vector>

using Clock = std::chrono::steady_clock;

static void run(int x, int z, int selected, int trials) {
    constexpr uint8_t meshID[16] = {4, 2, 1};
    PGMeshRef grid = pg_mesh_create_sinusoid_grid(meshID, x, z, 20, 10, 0.15, 421);
    assert(grid);
    const auto vertices = pg_mesh_vertices(grid);
    const auto count = pg_mesh_vertex_count(grid);
    auto center = vertices[count / 2];
    std::vector<uint64_t> ids{center.id};
    std::unordered_set<uint64_t> seen{center.id};
    for (size_t i = 1; i <= count && ids.size() < size_t(selected); ++i) {
        const auto id = vertices[(i * 7919ULL) % count].id;
        if (seen.insert(id).second) ids.push_back(id);
    }
    assert(ids.size() == size_t(selected));
    std::vector<double> edits, displays;
    for (int i = -1; i < trials; ++i) {
        PGMat4d transform{};
        transform.m[0] = transform.m[5] = transform.m[10] = transform.m[15] = 1;
        transform.m[13] = 0.01 * (1 + (i + 5) % 5);
        PGMeshRef mesh = nullptr;
        PGRemapTable remap{};
        const auto start = Clock::now();
        auto status = pg_mesh_transform_vertices(grid, ids.data(), ids.size(), transform, center.position,
                                                 true, 0.44725, PG_FALLOFF_SMOOTH, &mesh, &remap, nullptr);
        const auto edited = Clock::now();
        assert(status == PG_OK && mesh);
        auto display = pg_mesh_triangulate_display(mesh, nullptr);
        const auto ready = Clock::now();
        assert(display && pg_display_mesh_index_count(display) == 6u * x * z);
        if (i >= 0) {
            edits.push_back(std::chrono::duration<double, std::milli>(edited - start).count());
            displays.push_back(std::chrono::duration<double, std::milli>(ready - edited).count());
            // Compare the actual mesh and display output outside the timed region.
            uint8_t hash[32];
            pg_mesh_compute_hash(mesh, hash);
            for (auto byte : hash) std::printf("%02x", byte);
            std::printf("\n");
            if (i == 0) {
                auto dump = [&](const char* suffix, const void* data, size_t bytes) {
                    char name[80];
                    std::snprintf(name, sizeof(name), "%d-%d.%s", x, selected, suffix);
                    auto f = std::fopen(name, "wb");
                    assert(f);
                    auto written = std::fwrite(data, 1, bytes, f);
                    assert(written == bytes);
                    std::fclose(f);
                };
                dump("vertices", pg_display_mesh_vertices(display), pg_display_mesh_vertex_count(display) * sizeof(PGDisplayVertex));
                dump("indices", pg_display_mesh_indices(display), pg_display_mesh_index_count(display) * sizeof(uint32_t));
            }
        }
        pg_display_mesh_release(display);
        pg_mesh_release(mesh);
        pg_remap_table_free(&remap);
    }
    std::sort(edits.begin(), edits.end());
    std::sort(displays.begin(), displays.end());
    std::fprintf(stderr, "%d triangles, %d selected, %d samples, median ms edit %.3f display %.3f\n",
                 2 * x * z, selected, trials, edits[trials / 2], displays[trials / 2]);
    pg_mesh_release(grid);
}

int main() {
    run(250, 100, 4096, 13);
    run(500, 250, 12000, 5);
    run(1000, 500, 1, 7);
}
