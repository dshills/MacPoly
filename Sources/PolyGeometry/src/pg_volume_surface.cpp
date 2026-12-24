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
