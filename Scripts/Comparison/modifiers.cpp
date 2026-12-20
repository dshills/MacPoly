// Link against the Release PolyGeometry target. See docs/BLENDER_COMPARISON.md.
#include "poly_geometry.h"
#include <chrono>
#include <cstdio>
#include <fstream>
#include <iomanip>
#include <string>
#include <string_view>

using Timer = std::chrono::steady_clock;

int main(int argc, char** argv) {
    if (argc != 2) return 1;
    for (unsigned n : {32u, 128u}) {
        auto plane = pg_mesh_create_plane(nullptr, 2, 2, n, n);
        const PGMat4d translate = {{1,0,0,0, 0,1,0,0, 0,0,1,0, 2,0,0,1}};
        PGMeshRef grid = nullptr;
        if (pg_mesh_apply_transform(plane, translate, &grid, nullptr) != PG_OK) return 1;
        pg_mesh_release(plane);
        for (const std::string_view op : {"MIRROR", "ARRAY", "SUBSURF"}) {
            for (int i = -2; i < 9; ++i) {
                PGMeshRef result = nullptr;
                const auto start = Timer::now();
                const auto status = op == "MIRROR"
                    ? pg_modifier_mirror(grid, PG_AXIS_X, false, 0.001, false, 5000000, &result, nullptr)
                    : op == "ARRAY"
                    ? pg_modifier_array(grid, 4, {3,0,0}, {}, {1,1,1}, 5000000, &result, nullptr)
                    : pg_modifier_subdivide(grid, 1, true, 5000000, &result, nullptr);
                const double ms = std::chrono::duration<double, std::milli>(Timer::now() - start).count();
                if (status != PG_OK || !result) return 2;
                const auto b = pg_mesh_bounds(result);
                if (!b.valid) return 3;
                if (i >= 0) {
                    std::printf("%u,%s,%d,%.6f,%zu,%zu,%g,%g,%g,%g,%g,%g\n",
                        n, op.data(), i, ms, pg_mesh_vertex_count(result), pg_mesh_face_count(result),
                        b.min.x,b.min.y,b.min.z,b.max.x,b.max.y,b.max.z);
                }
                // Verify coordinates outside the timed section. Vertex order differs.
                if (i == 8) {
                    const auto stem = std::string(argv[1]) + "/" + std::to_string(n) + op.data();
                    std::ofstream xyz(stem + ".xyz");
                    xyz << std::setprecision(17);
                    const auto vertices = pg_mesh_vertices(result);
                    for (size_t j = 0; j < pg_mesh_vertex_count(result); ++j) {
                        const auto p = vertices[j].position;
                        xyz << p.x << ' ' << p.y << ' ' << p.z << '\n';
                    }
                    xyz.close();
                    if (!xyz) return 4;
                    // Isolate the cost of verifying an already built, warm output.
                    std::ofstream validation(stem + ".validation");
                    for (int j = 0; j < 9; ++j) {
                        const auto t = Timer::now();
                        if (pg_mesh_validate(result, nullptr) != PG_OK) return 5;
                        validation << std::chrono::duration<double, std::milli>(Timer::now() - t).count() << '\n';
                    }
                    validation.close();
                    if (!validation) return 6;
                }
                pg_mesh_release(result);
            }
        }
        pg_mesh_release(grid);
    }
}
