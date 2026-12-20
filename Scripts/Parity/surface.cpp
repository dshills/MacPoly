// P05 readback for the nearest, project and transfer fixture.
#include "poly_geometry.h"
#include <algorithm>
#include <array>
#include <iomanip>
#include <iostream>
#include <memory>
#include <vector>
#include <stdexcept>

namespace {
using Mesh = std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)>;

void check(bool condition) {
    if (!condition) throw std::runtime_error("surface fixture failed");
}

Mesh target() {
    // A plane inclined in two axes, with UV coordinates affine in (x,z).
    const PGVec3d points[] = {{-2,.25,-2}, {-2,.75,2}, {2,1.75,2}, {2,1.25,-2}};
    const uint32_t sizes[] = {4}, indices[] = {0,1,2,3};
    const PGVec2f uv[] = {{0,0},{0,1},{1,1},{1,0}};
    PGMeshRef mesh{};
    check(pg_mesh_build_from_raw(nullptr, points, 4, sizes, 1, indices, 4, uv, nullptr, nullptr,
                                 false, &mesh, nullptr) == PG_OK);
    return {mesh, pg_mesh_release};
}

void read(PGMeshRef source, PGSurfaceIndexRef index, const char* label, const PGVec3d* direction, double offset) {
    PGMeshRef result{};
    PGSurfaceReport report{};
    check(pg_mesh_shrinkwrap(source, index, direction, false, offset, 0, 1, nullptr, 0,
                             &report, &result, nullptr) == PG_OK);
    Mesh owned(result, pg_mesh_release);
    check(report.matchedCount == 81 && !report.missedCount && pg_mesh_validate(result, nullptr) == PG_OK);
    std::cout << "\"" << label << "\":[";
    for (size_t i = 0; i < pg_mesh_vertex_count(result); ++i) {
        const auto& p = pg_mesh_vertices(result)[i].position;
        if (i) std::cout << ',';
        std::cout << '[' << p.x << ',' << p.y << ',' << p.z << ']';
    }
    std::cout << "],";
}

Mesh latticeInput() {
    std::vector<PGVec3d> points;
    std::vector<uint32_t> indices;
    for (double y : {-1.5, .25, 1.375}) {
        for (int j = 0; j < 9; ++j) {
            for (int i = 0; i < 9; ++i) {
                const auto b = uint32_t(points.size());
                points.push_back({i*.5-2, y, j*.375-1.5});
                if (i < 8 && j < 8) indices.insert(indices.end(), {b,b+9,b+10,b+1});
            }
        }
    }
    std::vector<uint32_t> counts(indices.size()/4, 4);
    PGMeshRef mesh{};
    check(pg_mesh_build_from_raw(nullptr, points.data(), points.size(), counts.data(), counts.size(),
                                 indices.data(), indices.size(), nullptr, nullptr, nullptr, false,
                                 &mesh, nullptr) == PG_OK);
    return {mesh, pg_mesh_release};
}

void latticeCase(PGMeshRef source, int mode) {
    // Nonuniform scale, quarter turn about Z and translation.
    const PGMat4d transform{{0,1.25,0,0, -.75,0,0,0, 0,0,1.5,0, .125,-.25,.375,1}};
    const auto interpolation = mode < 4 ? PGLatticeInterpolation(mode) : PG_LATTICE_LINEAR;
    const PGLatticeAxis u{4, interpolation};
    const PGLatticeAxis v{mode == 5 ? 1u : 3u, mode == 4 ? PG_LATTICE_BSPLINE : interpolation};
    const PGLatticeAxis w{mode == 5 ? 1u : 4u, mode == 4 ? PG_LATTICE_CATMULL_ROM : interpolation};
    std::vector<PGVec3d> offsets;
    for (double k = 0; k < w.count; ++k)
        for (double j = 0; j < v.count; ++j)
            for (double i = 0; i < u.count; ++i)
                offsets.push_back({.025*(j-1)*(k-1.5), .03*(i-1.5)*(i-1.5)-.04*k, -.025*(i-1.5)*j});
    PGMeshRef result{};
    check(pg_mesh_apply_lattice(source, u,v,w, offsets.data(), offsets.size(), transform, .625, &result, nullptr) == PG_OK);
    Mesh owned(result, pg_mesh_release);
    check(pg_mesh_validate(result, nullptr) == PG_OK);
    std::cout << ",\"lattice" << mode << "\":[";
    for (size_t i = 0; i < pg_mesh_vertex_count(result); ++i) {
        const auto& p = pg_mesh_vertices(result)[i].position;
        if (i) std::cout << ',';
        std::cout << '[' << p.x << ',' << p.y << ',' << p.z << ']';
    }
    std::cout << ']';
}

void finishingCases() {
    const PGVec3d hinge[] = {{0,0,0}, {2,0,0}, {3,3,0}, {0,3,0}, {2,0,1}, {0,0,1}};
    const PGVec3d strips[] = {{-1,0,0}, {0,0,0}, {0,1,0}, {-1,1,0},
                             {.01,0,0}, {1,0,0}, {1,1,0}, {.01,1,0}};
    const uint32_t counts[] = {4, 4};
    const uint32_t faces[] = {0,1,2,3, 1,0,5,4}, islands[] = {0,1,2,3, 4,5,6,7};
    PGMeshRef raw{};
    check(pg_mesh_build_from_raw(nullptr, hinge, 6, counts, 2, faces, 8, nullptr, nullptr, nullptr,
                                 false, &raw, nullptr) == PG_OK);
    Mesh first(raw, pg_mesh_release);
    struct Case { PGNormalWeightMode mode; double bias; bool keep; };
    const Case cases[] = {
        {PG_NORMAL_FACE_AREA, 50, false}, {PG_NORMAL_CORNER_ANGLE, 50, false},
        {PG_NORMAL_FACE_AREA_AND_ANGLE, 50, false}, {PG_NORMAL_FACE_AREA, 60, false},
        {PG_NORMAL_FACE_AREA, 25, false}, {PG_NORMAL_FACE_AREA, 50, true},
    };
    size_t index = 0;
    for (const auto& [mode, bias, keep] : cases) {
        PGMeshRef output{};
        check(pg_modifier_weighted_normal(raw, mode, bias, .01, keep, &output, nullptr) == PG_OK);
        Mesh owned(output, pg_mesh_release);
        check(pg_mesh_validate(output, nullptr) == PG_OK);
        std::cout << ",\"normal" << index++ << "\":[";
        for (size_t i = 0; i < pg_mesh_corner_count(output); ++i) {
            const auto& c = pg_mesh_corners(output)[i];
            check(c.flags & PG_CORNER_HAS_SPLIT_NORMAL);
            const auto n = c.splitNormal;
            if (i) std::cout << ',';
            std::cout << '[' << n.x << ',' << n.y << ',' << n.z << ']';
        }
        std::cout << ']';
    }
    check(pg_mesh_build_from_raw(nullptr, strips, 8, counts, 2, islands, 8, nullptr, nullptr, nullptr,
                                 false, &raw, nullptr) == PG_OK);
    Mesh second(raw, pg_mesh_release);
    for (bool connected : {false, true}) {
        PGMeshRef output{};
        check(pg_modifier_weld(raw, .02, connected, &output, nullptr) == PG_OK);
        Mesh owned(output, pg_mesh_release);
        check(pg_mesh_validate(output, nullptr) == PG_OK && pg_mesh_face_count(output) == 2);
        std::cout << ",\"weld" << (connected ? "CONNECTED" : "ALL") << "\":[";
        std::vector<std::array<double, 3>> positions;
        for (size_t i = 0; i < pg_mesh_vertex_count(output); ++i) {
            const auto& p = pg_mesh_vertices(output)[i].position;
            positions.push_back({p.x, p.y, p.z});
        }
        std::sort(positions.begin(), positions.end());
        for (size_t i = 0; i < positions.size(); ++i) {
            const auto& p = positions[i];
            if (i) std::cout << ',';
            std::cout << '[' << p[0] << ',' << p[1] << ',' << p[2] << ']';
        }
        std::cout << ']';
    }
}
} // namespace

int main() {
    try {
        auto surface = target();
        const PGMat4d identity{{1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1}};
        PGSurfaceIndexRef raw{};
        check(pg_surface_index_create(surface.get(), identity, &raw, nullptr) == PG_OK);
        std::unique_ptr<PGSurfaceIndexOpaque, decltype(&pg_surface_index_release)> index(raw, pg_surface_index_release);
        Mesh source(pg_mesh_create_plane(nullptr, 2, 2, 8, 8), pg_mesh_release);
        check(bool(source));
        std::cout << std::setprecision(17) << '{';
        const PGVec3d up{0,1,0};
        read(source.get(), raw, "nearest", nullptr, 0);
        read(source.get(), raw, "offset", nullptr, .125);
        read(source.get(), raw, "project", &up, 0);
        PGMeshRef transferred{};
        PGSurfaceReport report{};
        check(pg_mesh_transfer_attributes(source.get(), raw, PG_TRANSFER_UV, 0, &report,
                                            &transferred, nullptr) == PG_OK);
        Mesh owned(transferred, pg_mesh_release);
        check(report.matchedCount == 256 && !report.missedCount);
        std::cout << "\"uv\":[";
        for (size_t i = 0; i < pg_mesh_corner_count(transferred); ++i) {
            const auto& c = pg_mesh_corners(transferred)[i];
            if (i) std::cout << ',';
            std::cout << '[' << c.uv.x << ',' << c.uv.y << ']';
        }
        std::cout << ']';
        finishingCases();
        auto layers = latticeInput();
        for (int mode = 0; mode < 6; ++mode) latticeCase(layers.get(), mode);
        std::cout << "}\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
