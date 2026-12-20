// Q08 standalone Release readback. The large case materializes editable records,
// never instances. No wall-clock measurement here is a matched performance trial.
#include "poly_geometry.h"
#include <array>
#include <iomanip>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string>
#include <unordered_map>

namespace {
using Mesh = std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)>;
void check(bool condition, const char* detail) {
    if (!condition) throw std::runtime_error(detail);
}

void large() {
    Mesh grid(pg_mesh_create_plane(nullptr, 2, 2, 128, 128), pg_mesh_release);
    check(bool(grid), "failed to create input grid");
    constexpr uint32_t copies = 153;
    constexpr uint64_t triangles = 2 * copies * 128 * 128;
    auto estimate = pg_modifier_preflight_array(grid.get(), copies, triangles);
    check(estimate.status == PG_OK && estimate.estimatedTriangles == triangles, "wrong expansion estimate");
    const auto before = pg_mesh_get_next_element_id(grid.get());
    const auto nv = pg_mesh_vertex_count(grid.get()), ne = pg_mesh_edge_count(grid.get());
    const auto nf = pg_mesh_face_count(grid.get()), nc = pg_mesh_corner_count(grid.get());
    for (uint64_t limit : std::array<uint64_t,2>{0, triangles-1}) {
        PGMeshRef rejected{};
        check(pg_modifier_preflight_array(grid.get(), copies, limit).status == PG_ERR_LIMIT_EXCEEDED &&
              pg_modifier_array(grid.get(), copies, {3,0,0}, {}, {1,1,1}, limit, &rejected, nullptr)
                  == PG_ERR_LIMIT_EXCEEDED && !rejected, "over-budget output published");
    }
    PGMeshRef raw{};
    auto status = pg_modifier_array(grid.get(), copies, {3,0,0}, {}, {1,1,1}, triangles, &raw, nullptr);
    Mesh result(raw, pg_mesh_release);
    check(status == PG_OK && result, "explicit triangle budget failed");
    check(pg_mesh_vertex_count(raw) == copies*nv && pg_mesh_edge_count(raw) == copies*ne &&
          pg_mesh_face_count(raw) == copies*nf && pg_mesh_corner_count(raw) == copies*nc, "wrong replicated counts");
    const auto* v = pg_mesh_vertices(grid.get());
    const auto* e = pg_mesh_edges(grid.get());
    const auto* f = pg_mesh_faces(grid.get());
    const auto* c = pg_mesh_corners(grid.get());
    std::unordered_map<uint64_t,size_t> vertices, edges;
    for (size_t j=0; j<nv; ++j) vertices.emplace(v[j].id,j);
    for (size_t j=0; j<ne; ++j) edges.emplace(e[j].id,j);
    const auto stride = nv+ne+nf+nc;
    check(pg_mesh_get_next_element_id(raw) == before+(copies-1)*stride, "incorrect next element ID");
    for (size_t i=0; i<copies; ++i) {
        auto first = i ? before+(i-1)*stride : 0;
        auto vertexID = [&](uint64_t id) { return i ? first+vertices.at(id) : id; };
        for (size_t j=0; j<nv; ++j) {
            const auto& b = pg_mesh_vertices(raw)[i*nv+j];
            check(b.id == (i ? first+j : v[j].id) && b.position.x == v[j].position.x+3*i &&
                  b.position.y == v[j].position.y && b.position.z == v[j].position.z && b.mask == v[j].mask,
                  "vertex or mask mismatch");
        }
        for (size_t j=0; j<nf; ++j) {
            const auto& b = pg_mesh_faces(raw)[i*nf+j];
            check(b.id == (i ? first+nv+j : f[j].id) && b.cornerCount == 4 &&
                  b.cornerStart == f[j].cornerStart+i*nc && b.flags == f[j].flags &&
                  b.materialSlot == f[j].materialSlot, "face mismatch");
        }
        for (size_t j=0; j<ne; ++j) {
            const auto& b = pg_mesh_edges(raw)[i*ne+j];
            check(b.id == (i ? first+nv+nf+j : e[j].id) && b.flags == e[j].flags &&
                  b.v0 == vertexID(e[j].v0) && b.v1 == vertexID(e[j].v1), "edge mismatch");
        }
        for (size_t j=0; j<nc; ++j) {
            const auto& b = pg_mesh_corners(raw)[i*nc+j];
            check(b.id == (i ? first+nv+nf+ne+j : c[j].id) && b.vertexID == vertexID(c[j].vertexID) &&
                  b.edgeID == (i ? first+nv+nf+edges.at(c[j].edgeID) : c[j].edgeID) &&
                  b.uv.x == c[j].uv.x && b.uv.y == c[j].uv.y && b.flags == c[j].flags &&
                  b.splitNormal.x == c[j].splitNormal.x && b.splitNormal.y == c[j].splitNormal.y &&
                  b.splitNormal.z == c[j].splitNormal.z, "corner mismatch");
        }
    }
    std::cout << "{\"triangles\":" << triangles << ",\"estimatedBytes\":" << estimate.estimatedBytes
              << ",\"vertices\":" << nv*copies << ",\"edges\":" << ne*copies << ",\"faces\":" << nf*copies
              << ",\"corners\":" << nc*copies << ",\"deniedDefaultAndOneBelow\":true}\n";
}

void emit(PGMeshRef mesh) {
    check(pg_mesh_validate(mesh, nullptr) == PG_OK, "invalid mesh");
    PGInspectionReport report{};
    check(pg_mesh_inspect(mesh, &report) == PG_OK, "inspection failed");
    const bool watertight = report.isWatertight;
    pg_inspection_report_free(&report);
    check(watertight, "non-watertight mesh");
    PGDisplayMeshRef display = pg_mesh_triangulate_display(mesh, nullptr);
    check(display != nullptr, "triangulation failed");
    const auto* v = pg_display_mesh_vertices(display);
    const auto* indices = pg_display_mesh_indices(display);
    const auto count = pg_display_mesh_index_count(display);
    check(count > 0 && count%3 == 0, "invalid triangle count");
    std::cout << '[';
    for (size_t k=0; k<count; ++k) {
        check(indices[k] < pg_display_mesh_vertex_count(display), "index overflow");
        const auto& p = v[indices[k]].position;
        if (k) std::cout << ',';
        if (k%3 == 0) std::cout << '[';
        std::cout << '[' << p.x << ',' << p.y << ',' << p.z << ']';
        if (k%3 == 2) std::cout << ']';
    }
    std::cout << ']';
    pg_display_mesh_release(display);
}

void booleanStack() {
    Mesh box(pg_mesh_create_cube(nullptr, 2, 2, 2), pg_mesh_release);
    Mesh cutter(pg_mesh_create_cube(nullptr, 1, 1, 1), pg_mesh_release);
    PGMat4d offset{{1,0,0,0, 0,1,0,0, 0,0,1,0, 1,0,0,1}};
    PGMeshRef raw{};
    check(pg_mesh_boolean(box.get(), cutter.get(), offset, PG_BOOL_DIFFERENCE, &raw, nullptr) == PG_OK,
          "boolean failed");
    Mesh recess(raw, pg_mesh_release);
    raw = nullptr;
    check(pg_modifier_bevel(recess.get(), .05, 1, PG_BEVEL_FILTER_ANGLE, .5235987755982988, 100000, &raw, nullptr)
          == PG_OK, "bevel failed");
    Mesh bevel(raw, pg_mesh_release);
    std::cout << "{\"difference\":";
    emit(recess.get());
    std::cout << ",\"bevel\":";
    emit(bevel.get());
    std::cout << "}\n";
}
} // namespace

int main(int argc, char** argv) {
    try {
        std::cout << std::setprecision(17);
        if (argc == 1) booleanStack();
        else if (argc == 2 && std::string(argv[1]) == "--large") large();
        else throw std::runtime_error("expected [--large]");
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
