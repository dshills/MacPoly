#include "poly_geometry.h"
#include <algorithm>
#include <cassert>
#include <chrono>
#include <cstdio>
#include <vector>

// Write sorted results once per operation to compare every ID outside the timed section.
template<class F>
static void measure(const char* name, F operation) {
    std::vector<double> samples;
    std::vector<uint64_t> expected;
    for (int trial = -1; trial < 7; ++trial) {
        PGIDList result{};
        auto start = std::chrono::steady_clock::now();
        auto status = operation(&result);
        auto end = std::chrono::steady_clock::now();
        assert(status == PG_OK && result.count && result.ids);
        if (trial < 0) {
            expected.assign(result.ids, result.ids + result.count);
            assert(std::is_sorted(expected.begin(), expected.end()));
            assert(std::adjacent_find(expected.begin(), expected.end()) == expected.end());
            size_t countWritten = std::fwrite(&result.count, sizeof(result.count), 1, stdout);
            assert(countWritten == 1);
            auto written = std::fwrite(result.ids, sizeof(uint64_t), result.count, stdout);
            assert(written == result.count);
        } else {
            samples.push_back(std::chrono::duration<double, std::milli>(end - start).count());
            assert(std::equal(expected.begin(), expected.end(), result.ids, result.ids + result.count));
        }
        pg_id_list_free(&result);
    }
    std::sort(samples.begin(), samples.end());
    std::fprintf(stderr, "%s %zu IDs, median ms %.3f\n", name, expected.size(), samples[samples.size()/2]);
}

int main() {
    constexpr uint8_t meshID[16] = {4, 2, 1};
    auto grid = pg_mesh_create_sinusoid_grid(meshID, 1000, 500, 20, 10, 0.15, 421);
    assert(grid && pg_mesh_face_count(grid) == 1000000);
    std::vector<uint64_t> selection;
    for (size_t i = 250000; i < 750000; ++i) selection.push_back(pg_mesh_faces(grid)[i].id);
    std::sort(selection.begin(), selection.end());
    measure("Grow faces", [&](PGIDList* ids) {
        return pg_mesh_select_grow(grid, PG_DOMAIN_FACE, selection.data(), selection.size(), ids);
    });
    measure("Shrink faces", [&](PGIDList* ids) {
        return pg_mesh_select_shrink(grid, PG_DOMAIN_FACE, selection.data(), selection.size(), ids);
    });
    measure("Faces to edges", [&](PGIDList* ids) {
        return pg_mesh_convert_selection(grid, PG_DOMAIN_FACE, selection.data(), selection.size(), PG_DOMAIN_EDGE, ids);
    });
    measure("Connected faces", [&](PGIDList* ids) {
        return pg_mesh_select_connected(grid, PG_DOMAIN_FACE, selection.data(), 1, ids);
    });
    pg_mesh_release(grid);
}
