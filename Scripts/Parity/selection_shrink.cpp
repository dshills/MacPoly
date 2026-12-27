// Link with Release PolyGeometry. Time only the selection call and verify every returned ID.
#include "poly_geometry.h"
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <vector>

int main() {
    for (const unsigned n : {256u, 1024u, 4096u}) {
        auto polygon = pg_mesh_create_circle(nullptr, 10.0, n, false);
        if (!polygon || pg_mesh_corner_count(polygon) != n) return 1;
        std::vector<uint64_t> ids;
        for (unsigned j = 0; j < n; ++j) ids.push_back(pg_mesh_corners(polygon)[j].id);
        std::sort(ids.begin(), ids.end());
        std::vector<double> ms;
        for (int trial = -1; trial < 15; ++trial) {
            PGIDList result{};
            const auto start = std::chrono::steady_clock::now();
            const auto status = pg_mesh_select_shrink(polygon, PG_DOMAIN_CORNER, ids.data(), ids.size(), &result);
            const double elapsed = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
            if (status != PG_OK || result.count != n || !std::equal(ids.begin(), ids.end(), result.ids)) return 2;
            pg_id_list_free(&result);
            if (trial >= 0) ms.push_back(elapsed);
        }
        pg_mesh_release(polygon);
        std::sort(ms.begin(), ms.end());
        std::printf("%u corners, median %.4f ms\n", n, ms[ms.size()/2]);
    }
}
