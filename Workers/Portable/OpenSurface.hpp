#pragma once
#include "Scene.hpp"
#include <algorithm>
#include <cmath>
#include <vector>

namespace portable {

// Single material slot equivalent of PolyMetal/OpenSurfaces.swift. Position
// quantization welds UV seams. Only long unpaired rims make a mesh two-sided.
inline bool isOpen(const Mesh& mesh) {
    if (mesh.triangles > 2000000) return false;
    using Point = std::array<float, 3>;
    auto point = [&](size_t i) -> Point {
        return {scalar<float>(mesh.positions, 3*i), scalar<float>(mesh.positions, 3*i+1),
                scalar<float>(mesh.positions, 3*i+2)};
    };
    auto delta = [](Point a, Point b) -> Point { return {a[0]-b[0], a[1]-b[1], a[2]-b[2]}; };
    auto length = [](Point a) { return std::sqrt(a[0]*a[0] + a[1]*a[1] + a[2]*a[2]); };
    const size_t count = mesh.positions.size() / (3 * sizeof(float));
    Point low = point(0), high = low;
    for (size_t i = 1; i < count; ++i) {
        const auto p = point(i);
        for (int k = 0; k < 3; ++k) {
            low[k] = std::min(low[k], p[k]);
            high[k] = std::max(high[k], p[k]);
        }
    }
    const auto span = delta(high, low);
    const float size = std::max({span[0], span[1], span[2]});
    if (!(size > 0) || !std::isfinite(size)) return false;
    std::vector<uint64_t> locations(count);
    for (size_t i = 0; i < count; ++i) {
        const auto d = delta(point(i), low);
        for (int k = 0; k < 3; ++k)
            locations[i] |= uint64_t(std::round(d[k] / size * 1048576.f)) << (21*k);
    }
    auto mix = [](uint64_t x) {
        x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9ULL;
        x = (x ^ (x >> 27)) * 0x94D049BB133111EBULL;
        return x ^ (x >> 31);
    };
    struct Edge { uint64_t key; float length; int turn; };
    std::vector<Edge> edges;
    edges.reserve(3 * mesh.triangles);
    uint64_t sum = 0;
    float area = 0;
    for (size_t i = 0; i < mesh.triangles; ++i) {
        uint32_t v[3];
        for (int k = 0; k < 3; ++k) v[k] = scalar<uint32_t>(mesh.indices, 3*i+k);
        const auto a = delta(point(v[1]), point(v[0])), b = delta(point(v[2]), point(v[0]));
        area += length({a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0]}) * .5f;
        for (int k = 0; k < 3; ++k) {
            const auto s = v[k], t = v[(k+1)%3];
            const auto p = locations[s], q = locations[t];
            if (p == q) continue;
            const auto key = mix(mix(std::min(p, q)) + std::max(p, q));
            sum = p < q ? sum + key : sum - key;
            edges.push_back({key, length(delta(point(s), point(t))), p < q ? 1 : -1});
        }
    }
    if (!sum) return false;
    // Retain the first representative and sum the boundary in Metal's key order.
    std::stable_sort(edges.begin(), edges.end(), [](Edge a, Edge b) { return a.key < b.key; });
    float rim = 0;
    for (size_t i = 0; i < edges.size();) {
        const auto first = edges[i];
        int turn = 0;
        do { turn += edges[i++].turn; } while (i < edges.size() && edges[i].key == first.key);
        if (turn) rim += first.length;
    }
    return rim * rim > 3 * area;
}

} // namespace portable
