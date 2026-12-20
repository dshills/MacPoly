// Untimed W01 kernel output. The verifier reads a local fixed-width binary
// stream to avoid huge JSON artifacts for the 128² stacks.
#include "poly_geometry.h"
#include <array>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

namespace {
using Mesh = std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)>;

Mesh checked(PGStatus status, PGMeshRef mesh) {
    Mesh result(mesh, pg_mesh_release);
    if (status != PG_OK || !mesh) throw std::runtime_error("mesh operation failed");
    return result;
}

Mesh build(uint32_t n, uint32_t operation, uint32_t edit) {
    // 0 = static shape, 3..11 = the measured edit numerators for trials 0..8.
    const bool stack = operation == 3;
    std::vector<PGVec3d> points;
    std::vector<PGVec2f> uv;
    std::vector<uint32_t> counts(n*n, 4), indices;
    for (uint32_t j = 0; j <= n; ++j) {
        for (uint32_t i = 0; i <= n; ++i) {
            const double x = 2.*i/n-1, z = 2.*j/n-1;
            const double height = i == n/2 && j == n/2 ? edit/2048. : 0;
            points.push_back({2+x, stack ? x*x/4 + z*z/8 : height, z});
            if (i == n || j == n) continue;
            const auto b = j*(n+1)+i;
            for (uint32_t v : {b,b+n+1,b+n+2,b+1}) {
                indices.push_back(v);
                const float shift = stack && i >= n/2 ? .125f : 0;
                uv.push_back({float(v%(n+1))/n+shift, float(v/(n+1))/n});
            }
        }
    }
    PGMeshRef raw{};
    auto status = pg_mesh_build_from_raw(nullptr, points.data(), points.size(), counts.data(), counts.size(),
                                         indices.data(), indices.size(), uv.data(), nullptr, nullptr, false, &raw, nullptr);
    auto cage = checked(status, raw);
    raw = nullptr;
    if (operation == 0) {
        status = pg_modifier_mirror(cage.get(), PG_AXIS_X, false, .001, false, 5000000, &raw, nullptr);
        return checked(status, raw);
    }
    if (operation == 1 || stack) {
        const double step = 3 + (stack ? edit/64. : 0);
        status = pg_modifier_array(cage.get(), stack ? 2 : 4, {step,0,0}, {}, {1,1,1}, 5000000, &raw, nullptr);
        if (!stack) return checked(status, raw);
        cage = checked(status, raw);
        raw = nullptr;
    }
    status = pg_modifier_subdivide(cage.get(), 1, true, 5000000, &raw, nullptr);
    return checked(status, raw);
}

template<class T> void send(const std::vector<T>& records) {
    std::cout.write(reinterpret_cast<const char*>(records.data()), records.size()*sizeof(T));
}

void emit(uint32_t n, uint32_t op, uint32_t edit) {
    auto result = build(n, op, edit);
    auto mesh = result.get();
    if (pg_mesh_validate(mesh, nullptr) != PG_OK) throw std::runtime_error("invalid evaluated mesh");
    const auto nv = uint32_t(pg_mesh_vertex_count(mesh)), ne = uint32_t(pg_mesh_edge_count(mesh));
    const auto nf = uint32_t(pg_mesh_face_count(mesh));
    if (pg_mesh_corner_count(mesh) != 4*nf) throw std::runtime_error("unexpected corner count");
    std::unordered_map<uint64_t,uint32_t> vertices;
    std::vector<PGVec3d> xyz(nv), normals(nf);
    std::vector<std::array<uint32_t,3>> edges(ne);
    std::vector<std::array<uint32_t,5>> faces(nf);
    std::vector<PGVec2f> uv(4*nf);
    for (uint32_t i = 0; i < nv; ++i) {
        const auto& v = pg_mesh_vertices(mesh)[i];
        vertices.emplace(v.id, i);
        xyz[i] = v.position;
    }
    for (uint32_t i = 0; i < ne; ++i) {
        const auto& e = pg_mesh_edges(mesh)[i];
        edges[i] = {vertices.at(e.v0), vertices.at(e.v1), e.flags};
    }
    for (uint32_t i = 0; i < nf; ++i) {
        const auto& f = pg_mesh_faces(mesh)[i];
        if (f.cornerCount != 4) throw std::runtime_error("expected quads");
        faces[i][4] = f.materialSlot;
        normals[i] = pg_mesh_face_normal(mesh, f.id);
        for (uint32_t k = 0; k < 4; ++k) {
            const auto& c = pg_mesh_corners(mesh)[f.cornerStart+k];
            faces[i][k] = vertices.at(c.vertexID);
            uv[4*i+k] = c.uv;
        }
    }
    send(std::vector<uint32_t>{n,op,edit,nv,ne,nf});
    send(xyz); send(edges); send(faces); send(uv); send(normals);
}
} // namespace

int main(int argc, char** argv) {
    try {
        for (int i = 1; i < argc; ++i) {
            const auto n = std::stoul(argv[i]);
            if (n != 32 && n != 128) throw std::runtime_error("unsupported size");
            for (uint32_t op = 0; op < 4; ++op) {
                emit(n, op, 0);
                for (uint32_t edit = 3; edit <= 11; ++edit) emit(n, op, edit);
            }
        }
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
