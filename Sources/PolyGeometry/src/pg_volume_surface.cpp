#include "pg_mesh_internal.hpp"
#include <algorithm>
#include <cmath>
#include <memory>

using namespace pg;

namespace {

constexpr double kMostCells = 4'200'000;

PGStatus refuse(PGStatus status, const char* why, PGDiagnosticList* out) {
    DiagBuilder db;
    db.add(status, PG_DOMAIN_FACE, 0, why);
    db.flush(out);
    return status;
}

struct Grid {
    int n[3];
    std::vector<float> v;
    float at(int x, int y, int z) const {
        if (x < 0 || y < 0 || z < 0 || x >= n[0] || y >= n[1] || z >= n[2]) return 0; // nothing outside the box
        return v[(size_t(z) * n[1] + y) * n[0] + x];
    }
};

// Every pass spreads each value over its neighbors by quarters and halves, along one axis after another.
void soften(Grid& g, uint32_t passes) {
    std::vector<float> line;
    const size_t stride[3] = {1, size_t(g.n[0]), size_t(g.n[0]) * g.n[1]};
    for (uint32_t pass = 0; pass < passes; ++pass) for (int axis = 0; axis < 3; ++axis) {
        const int u = (axis + 1) % 3, w = (axis + 2) % 3, count = g.n[axis];
        line.resize(size_t(count) + 2);
        line.front() = line.back() = 0;
        for (int b = 0; b < g.n[w]; ++b) for (int a = 0; a < g.n[u]; ++a) {
            float* p = g.v.data() + a * stride[u] + b * stride[w];
            for (int i = 0; i < count; ++i) line[size_t(i) + 1] = p[i * stride[axis]];
            for (int i = 0; i < count; ++i) p[i * stride[axis]] = 0.25f * line[size_t(i)] + 0.5f * line[size_t(i) + 1] + 0.25f * line[size_t(i) + 2];
        }
    }
}

// The value above which the wanted share of everything lies.
double levelKeeping(const std::vector<float>& values, double keep) {
    constexpr size_t kBins = 1 << 16;
    float most = 0;
    for (float v : values) most = std::max(most, v);
    if (!(most > 0)) return 0;
    // Thin smoke matters as much as thick smoke, so the bins are finer near nothing.
    std::vector<double> bins(kBins, 0);
    double total = 0;
    for (float v : values) if (v > 0) {
        bins[std::min(kBins - 1, size_t(std::sqrt(double(v) / most) * kBins))] += v;
        total += v;
    }
    double sum = 0;
    size_t bin = kBins;
    while (bin > 1 && sum < keep * total) sum += bins[--bin];
    const double root = double(std::max<size_t>(bin, 1)) / kBins;
    return root * root * most;
}

// Takes away parts that are tiny beside the largest one.
void dropCrumbs(std::vector<double>& phi, const uint32_t n[3], double share) {
    const size_t stride[3] = {1, n[0], size_t(n[0]) * n[1]};
    std::vector<uint8_t> seen(phi.size(), 0);
    std::vector<std::vector<size_t>> parts;
    size_t largest = 0;
    for (size_t i = 0; i < phi.size(); ++i) {
        if (seen[i] || phi[i] >= 0) continue;
        std::vector<size_t> part{i};
        seen[i] = 1;
        for (size_t k = 0; k < part.size(); ++k) for (size_t step : stride) for (size_t next : {part[k] - step, part[k] + step})
            // The outermost cells are always outside, so a neighbor is always there.
            if (!seen[next] && phi[next] < 0) { seen[next] = 1; part.push_back(next); }
        largest = std::max(largest, part.size());
        parts.push_back(std::move(part));
    }
    for (const auto& part : parts) if (double(part.size()) < share * double(largest)) for (size_t i : part) phi[i] = -phi[i];
}

} // namespace

PGStatus pg_volume_surface(const float* values, int32_t nx, int32_t ny, int32_t nz, PGVec3d size, double keep, uint32_t detail,
                           uint32_t smoothing, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics) {
    if (outMesh) *outMesh = nullptr;
    if (!values || !outMesh || nx < 1 || ny < 1 || nz < 1 || nx > 256 || ny > 256 || nz > 256 || !isFinite(size) || size.x <= 0 || size.y <= 0 ||
        size.z <= 0 || !(keep > 0 && keep < 1) || detail < 8 || detail > 256 || smoothing > 20) return PG_ERR_INVALID_ARGUMENT;
    try {
        const size_t count = size_t(nx) * size_t(ny) * size_t(nz);
        Grid grid{{nx, ny, nz}, std::vector<float>(count)};
        for (size_t i = 0; i < count; ++i) grid.v[i] = values[i] > 0 && std::isfinite(values[i]) ? values[i] : 0;
        soften(grid, smoothing);
        const double level = levelKeeping(grid.v, keep);
        if (!(level > 0)) return refuse(PG_ERR_DEGENERATE_GEOMETRY, "There is nothing here at this frame", outDiagnostics);

        const double longest = std::max({size.x, size.y, size.z});
        double h = longest / detail;
        const double cells = (size.x / h + 6) * (size.y / h + 6) * (size.z / h + 6);
        if (cells > kMostCells) h *= std::cbrt(cells / kMostCells) * 1.02;
        // Two empty cells on every side close the surface where the smoke meets its box.
        const uint32_t n[3] = {uint32_t(std::ceil(size.x / h)) + 5, uint32_t(std::ceil(size.y / h)) + 5, uint32_t(std::ceil(size.z / h)) + 5};
        const PGVec3d origin{-0.5 * (n[0] - 1) * h, -0.5 * (n[1] - 1) * h, -0.5 * (n[2] - 1) * h};
        std::vector<double> phi(size_t(n[0]) * n[1] * n[2]);
        auto place = [&](double p, double side, int cellCount, int& low) {
            const double q = (p / side + 0.5) * cellCount - 0.5;
            low = int(std::floor(q));
            return float(q - low);
        };
        for (uint32_t z = 0; z < n[2]; ++z) for (uint32_t y = 0; y < n[1]; ++y) for (uint32_t x = 0; x < n[0]; ++x) {
            double& cell = phi[(size_t(z) * n[1] + y) * n[0] + x];
            if (x == 0 || y == 0 || z == 0 || x + 1 == n[0] || y + 1 == n[1] || z + 1 == n[2]) { cell = 1; continue; }
            int i, j, k;
            const float u = place(origin.x + x * h, size.x, nx, i), v = place(origin.y + y * h, size.y, ny, j), w = place(origin.z + z * h, size.z, nz, k);
            float sum = 0;
            for (int c = 0; c < 8; ++c) {
                const int a = c & 1, b = c >> 1 & 1, d = c >> 2;
                sum += grid.at(i + a, j + b, k + d) * (a ? u : 1 - u) * (b ? v : 1 - v) * (d ? w : 1 - w);
            }
            cell = 1 - sum / level;
            if (std::abs(cell) < 1e-6) cell = cell < 0 ? -1e-6 : 1e-6; // never exactly on the surface
        }
        dropCrumbs(phi, n, 0.005);
        const uint8_t uuid[16] = {};
        return surfaceFromGrid(uuid, phi, n[0], n[1], n[2], origin, h, {-size.x / 2, -size.y / 2, -size.z / 2}, longest, outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// Shapes may overlap, have small gaps, or be open. Rays along each axis count how often they go in and out, two of three have to agree
// that a place is inside, and cells that the surface touches are at least half full, so that thin parts and open sheets show as well.
PGStatus pg_volume_fill(const PGVec3d* points, size_t pointCount, const int32_t* triangles, size_t triangleCount,
                        int32_t nx, int32_t ny, int32_t nz, uint32_t softness, float* values) {
    if (!points || !triangles || !values || pointCount == 0 || triangleCount == 0 || nx < 1 || ny < 1 || nz < 1 || nx > 256 || ny > 256 || nz > 256 ||
        softness > 512) return PG_ERR_INVALID_ARGUMENT;
    for (size_t i = 0; i < triangleCount * 3; ++i) if (triangles[i] < 0 || size_t(triangles[i]) >= pointCount) return PG_ERR_INVALID_ARGUMENT;
    for (size_t i = 0; i < pointCount; ++i) if (!isFinite(points[i])) return PG_ERR_INVALID_ARGUMENT;
    try {
        const int n[3] = {nx, ny, nz}, fine[3] = {2 * nx, 2 * ny, 2 * nz};
        const size_t stride[3] = {1, size_t(fine[0]), size_t(fine[0]) * fine[1]}, count = size_t(nx) * ny * nz;
        std::vector<uint8_t> votes(stride[2] * fine[2], 0);
        Grid grid{{nx, ny, nz}, std::vector<float>(count, 0)};
        auto axisOf = [](const PGVec3d& p, int axis) { return axis == 0 ? p.x : axis == 1 ? p.y : p.z; };
        for (int axis = 0; axis < 3; ++axis) {
            const int u = (axis + 1) % 3, w = (axis + 2) % 3;
            struct Crossing { uint32_t column; float depth; int turn; };
            std::vector<Crossing> crossings;
            for (size_t t = 0; t < triangleCount; ++t) {
                double p[3][3];
                for (int c = 0; c < 3; ++c) {
                    const PGVec3d& at = points[triangles[3 * t + c]];
                    // A little off the grid, so that rays rarely meet an edge or a corner.
                    p[c][0] = axisOf(at, u) * 2 - 0.5 + 1.7e-5; p[c][1] = axisOf(at, w) * 2 - 0.5 + 2.9e-5; p[c][2] = axisOf(at, axis) * 2 - 0.5;
                }
                const double area = (p[1][0] - p[0][0]) * (p[2][1] - p[0][1]) - (p[1][1] - p[0][1]) * (p[2][0] - p[0][0]);
                if (area == 0) continue;
                auto range = [&](int k, int most) {
                    return std::pair{int(std::clamp(std::ceil(std::min({p[0][k], p[1][k], p[2][k]})), 0.0, double(most))),
                                     int(std::clamp(std::floor(std::max({p[0][k], p[1][k], p[2][k]})), -1.0, double(most - 1)))};
                };
                const auto [a0, a1] = range(0, fine[u]);
                const auto [b0, b1] = range(1, fine[w]);
                for (int b = b0; b <= b1; ++b) for (int a = a0; a <= a1; ++a) {
                    double s[3];
                    for (int c = 0; c < 3; ++c) {
                        const double* q = p[(c + 1) % 3]; const double* r = p[(c + 2) % 3];
                        s[c] = ((q[0] - a) * (r[1] - b) - (q[1] - b) * (r[0] - a)) / area;
                    }
                    if (s[0] < 0 || s[1] < 0 || s[2] < 0) continue;
                    crossings.push_back({uint32_t(b) * uint32_t(fine[u]) + uint32_t(a), float(s[0] * p[0][2] + s[1] * p[1][2] + s[2] * p[2][2]), area > 0 ? 1 : -1});
                }
            }
            std::sort(crossings.begin(), crossings.end(), [](const Crossing& a, const Crossing& b) { return a.column != b.column ? a.column < b.column : a.depth < b.depth; });
            for (size_t i = 0; i < crossings.size();) {
                size_t end = i;
                int whole = 0;
                while (end < crossings.size() && crossings[end].column == crossings[i].column) whole += crossings[end++].turn;
                // A ray that never comes out went through a gap, and says nothing.
                if (whole == 0) {
                    const size_t base = (crossings[i].column % fine[u]) * stride[u] + (crossings[i].column / fine[u]) * stride[w];
                    int inside = 0;
                    for (size_t k = i; k + 1 < end; ++k) {
                        inside += crossings[k].turn;
                        if (inside == 0) continue;
                        const int from = int(std::clamp(std::ceil(double(crossings[k].depth)), 0.0, double(fine[axis])));
                        const int to = int(std::clamp(std::ceil(double(crossings[k + 1].depth)), 0.0, double(fine[axis])));
                        for (int d = from; d < to; ++d) ++votes[base + d * stride[axis]];
                    }
                }
                i = end;
            }
        }
        for (int z = 0; z < fine[2]; ++z) for (int y = 0; y < fine[1]; ++y) for (int x = 0; x < fine[0]; ++x)
            if (votes[x + y * stride[1] + z * stride[2]] >= 2) grid.v[(size_t(z / 2) * ny + y / 2) * nx + x / 2] += 0.125f;
        for (size_t t = 0; t < triangleCount; ++t) {
            const PGVec3d a = points[triangles[3 * t]], ab = sub(points[triangles[3 * t + 1]], a), ac = sub(points[triangles[3 * t + 2]], a);
            const double longest = std::max({length(ab), length(ac), length(sub(ab, ac))});
            const int steps = int(std::clamp(std::ceil(longest * 1.5), 1.0, 1024.0));
            for (int i = 0; i <= steps; ++i) for (int j = 0; i + j <= steps; ++j) {
                const PGVec3d p = add(a, add(mul(ab, double(i) / steps), mul(ac, double(j) / steps)));
                const int x = int(std::floor(std::clamp(p.x, -1.0, 1e6))), y = int(std::floor(std::clamp(p.y, -1.0, 1e6))), z = int(std::floor(std::clamp(p.z, -1.0, 1e6)));
                if (x < 0 || y < 0 || z < 0 || x >= n[0] || y >= n[1] || z >= n[2]) continue;
                float& cell = grid.v[(size_t(z) * ny + y) * nx + x];
                cell = std::max(cell, 0.5f);
            }
        }
        soften(grid, softness);
        std::copy(grid.v.begin(), grid.v.end(), values);
        return PG_OK;
    } catch (const std::bad_alloc&) {
        return PG_ERR_OUT_OF_MEMORY;
    } catch (...) {
        return PG_ERR_INVALID_ARGUMENT;
    }
}
