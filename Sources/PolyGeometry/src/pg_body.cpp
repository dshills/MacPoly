#include "pg_reach.h"
#include "pg_mesh_internal.hpp"
#include <algorithm>
#include <cmath>
#include <memory>

using namespace pg;

namespace {
constexpr double kMostCells = 12e6;
constexpr double kThinnest = 0.15; // of the radius, where the weights run out

PGStatus refuse(PGStatus status, const char* why, PGDiagnosticList* out) {
    DiagBuilder db;
    db.add(status, PG_DOMAIN_EDGE, 0, why);
    db.flush(out);
    return status;
}

// Rounds the creases where limbs meet. Every second step pushes out again, so thin limbs keep their size.
void relax(PGMeshOpaque& mesh, uint32_t rounds) {
    const size_t n = mesh.vertices.size();
    std::vector<PGVec3d> sums(n);
    std::vector<double> counts(n);
    for (uint32_t round = 0; round < rounds * 2; ++round) {
        std::fill(sums.begin(), sums.end(), PGVec3d{0, 0, 0});
        std::fill(counts.begin(), counts.end(), 0.0);
        for (const auto& e : mesh.edges) {
            const uint32_t a = mesh.vertIndex.at(e.v0), b = mesh.vertIndex.at(e.v1);
            sums[a] = add(sums[a], mesh.vertices[b].position);
            sums[b] = add(sums[b], mesh.vertices[a].position);
            counts[a] += 1;
            counts[b] += 1;
        }
        const double step = round % 2 ? -0.53 : 0.5;
        for (size_t i = 0; i < n; ++i) if (counts[i] > 0) {
            auto& p = mesh.vertices[i].position;
            p = add(p, mul(sub(mul(sums[i], 1 / counts[i]), p), step));
        }
    }
}
}

PGStatus pg_mesh_edge_body(PGMeshRef mesh, double radius, uint32_t detail, uint32_t smoothing, const float* weights, size_t count,
                           PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics) {
    if (outMesh) *outMesh = nullptr;
    if (!mesh || !outMesh || !isFinite(radius) || radius <= 0 || detail < 3 || detail > 64 || smoothing > 200 || (weights && count != mesh->vertices.size()))
        return PG_ERR_INVALID_ARGUMENT;
    if (mesh->edges.empty()) return refuse(PG_ERR_INVALID_ARGUMENT, "The mesh has no edges to grow a body around", outDiagnostics);
    try {
        auto radiusAt = [&](uint32_t i) { return radius * (weights ? std::max(kThinnest, double(std::clamp(weights[i], 0.0f, 1.0f))) : 1.0); };
        struct Limb { PGVec3d a, b; double ra, rb; };
        std::vector<Limb> limbs;
        limbs.reserve(mesh->edges.size());
        double thinnest = radius;
        PGVec3d low{1e300, 1e300, 1e300}, high{-1e300, -1e300, -1e300};
        for (const auto& e : mesh->edges) {
            const uint32_t i = mesh->vertIndex.at(e.v0), j = mesh->vertIndex.at(e.v1);
            const Limb limb{mesh->vertices[i].position, mesh->vertices[j].position, radiusAt(i), radiusAt(j)};
            thinnest = std::min({thinnest, limb.ra, limb.rb});
            for (const auto& [p, r] : {std::pair{limb.a, limb.ra}, std::pair{limb.b, limb.rb}}) {
                low = {std::min(low.x, p.x - r), std::min(low.y, p.y - r), std::min(low.z, p.z - r)};
                high = {std::max(high.x, p.x + r), std::max(high.y, p.y + r), std::max(high.z, p.z + r)};
            }
            limbs.push_back(limb);
        }
        const PGVec3d size = sub(high, low);
        double h = std::min(2 * M_PI / detail, 1.1) * thinnest;
        const double cells = (size.x / h + 5) * (size.y / h + 5) * (size.z / h + 5);
        if (cells > kMostCells) h *= std::cbrt(cells / kMostCells) * 1.02;
        // Below about one cell in every radius the limbs would break apart.
        if (h > thinnest * 1.1001) return refuse(PG_ERR_LIMIT_EXCEEDED, "The body is too thin for its size. Raise the radius, or split the mesh into parts", outDiagnostics);
        const PGVec3d origin = sub(low, {2 * h, 2 * h, 2 * h});
        const uint32_t nx = uint32_t(size.x / h) + 5, ny = uint32_t(size.y / h) + 5, nz = uint32_t(size.z / h) + 5;
        std::vector<double> phi(size_t(nx) * ny * nz, 1e3 * h);
        for (const auto& limb : limbs) {
            const double r = std::max(limb.ra, limb.rb) + 2 * h;
            const PGVec3d axis = sub(limb.b, limb.a);
            const double span = dot(axis, axis);
            auto range = [&](double a, double b, double o, uint32_t n) {
                return std::pair{uint32_t(std::clamp(std::floor((std::min(a, b) - r - o) / h), 0.0, double(n - 1))),
                                 uint32_t(std::clamp(std::ceil((std::max(a, b) + r - o) / h), 0.0, double(n - 1)))};
            };
            const auto [x0, x1] = range(limb.a.x, limb.b.x, origin.x, nx);
            const auto [y0, y1] = range(limb.a.y, limb.b.y, origin.y, ny);
            const auto [z0, z1] = range(limb.a.z, limb.b.z, origin.z, nz);
            for (uint32_t z = z0; z <= z1; ++z) for (uint32_t y = y0; y <= y1; ++y) for (uint32_t x = x0; x <= x1; ++x) {
                const PGVec3d p{origin.x + x * h, origin.y + y * h, origin.z + z * h}, q = sub(p, limb.a);
                const double t = span > 1e-300 ? std::clamp(dot(q, axis) / span, 0.0, 1.0) : 0;
                double d = length(sub(q, mul(axis, t))) - (limb.ra + (limb.rb - limb.ra) * t);
                if (std::abs(d) < 1e-6 * h) d = d < 0 ? -1e-6 * h : 1e-6 * h; // never exactly on the surface
                double& cell = phi[(size_t(z) * ny + y) * nx + x];
                cell = std::min(cell, d);
            }
        }
        PGMeshRef made = nullptr;
        const PGStatus status = surfaceFromGrid(mesh->uuid, phi, nx, ny, nz, origin, h, low, std::max({size.x, size.y, size.z}), &made, outDiagnostics);
        if (status != PG_OK || smoothing == 0) { *outMesh = made; return status; }
        std::unique_ptr<PGMeshOpaque> soft(pg_mesh_clone(made));
        std::vector<PGVec3d> positions;
        if (soft) {
            relax(*soft, smoothing);
            for (const auto& v : soft->vertices) positions.push_back(v.position);
        }
        const PGStatus moved = soft ? pg_mesh_replace_positions(made, positions.data(), positions.size(), outMesh, outDiagnostics) : PG_ERR_OUT_OF_MEMORY;
        pg_mesh_release(made);
        return moved;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
