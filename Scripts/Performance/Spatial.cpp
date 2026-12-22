#include "poly_geometry.h"
#include <algorithm>
#include <cassert>
#include <chrono>
#include <cstdio>
#include <vector>

using Clock = std::chrono::steady_clock;
static double elapsed(Clock::time_point start) {
    return std::chrono::duration<double, std::milli>(Clock::now() - start).count();
}
static void report(const char* name, std::vector<double> times) {
    std::sort(times.begin(), times.end());
    std::fprintf(stderr, "%s median %.4f ms (%zu runs)\n", name, times[times.size()/2], times.size());
}
int main() {
    std::vector<double> strokes, first, inspect;
    for (int trial = 0; trial < 5; ++trial) {
        auto mesh = pg_mesh_create_sinusoid_grid(nullptr, 500, 250, 20, 10, 0.15, 421);
        assert(mesh);
        // Each stroke starts with a new mesh, so the first hit includes index construction.
        PGRayHit hits[12]{};
        auto start = Clock::now();
        for (int i = 0; i < 12; ++i) {
            hits[i] = pg_mesh_raycast(mesh, {-1.1 + i * 0.193, 4, 0.23 + trial * 0.023}, {0, -1, 0});
            if (i == 0) first.push_back(elapsed(start));
        }
        strokes.push_back(elapsed(start));
        for (auto& h : hits) {
            assert(h.hit);
            std::printf("%llu %llu %llu %u %a %a %a %a %a %a %a\n", h.faceID, h.nearestEdgeID,
                        h.nearestVertexID, h.triangleIndex, h.distance, h.point.x, h.point.y, h.point.z,
                        h.normal.x, h.normal.y, h.normal.z);
        }
        assert(!pg_mesh_raycast(mesh, {20, 4, 0}, {0,-1,0}).hit);
        PGInspectionReport r{};
        start = Clock::now();
        auto status = pg_mesh_inspect(mesh, &r);
        inspect.push_back(elapsed(start));
        assert(status == PG_OK && r.isValid);
        std::printf("%d %d %a %a\n", r.isValid, r.isWatertight, r.surfaceArea, r.signedVolume);
        for (auto list : {r.boundaryEdges, r.degenerateFaces, r.nonManifoldEdges,
                          r.intersectingFaces, r.unmappedCorners}) {
            std::printf("%zu", list.count);
            for (size_t i = 0; i < list.count; ++i) std::printf(" %llu", list.ids[i]);
            std::puts("");
        }
        pg_inspection_report_free(&r);
        pg_mesh_release(mesh);
    }
    report("First ray", first);
    report("12 rays including first", strokes);
    report("Full inspection", inspect);
}
