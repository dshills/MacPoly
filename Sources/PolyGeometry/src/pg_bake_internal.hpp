#pragma once

// Surface queries shared by the high-to-low baker and the wear baker.

#include "pg_mesh_internal.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <limits>
#include <vector>

namespace pg::bake {

struct HighTri {
    uint32_t v[3];
    PGVec3d faceNormal;
    AABB3d bounds;
    PGVec3d centroid;
};

struct BakeHit {
    bool hit{false};
    uint32_t triIdx{0};
    double t{0.0};
    double u{0.0}; // barycentric weight for v[1]
    double v{0.0}; // barycentric weight for v[2]
    PGVec3d point{0, 0, 0};
};

inline double pointToAABBDistSq(const PGVec3d& p, const AABB3d& b) {
    double dx = (p.x < b.min.x) ? (b.min.x - p.x) : ((p.x > b.max.x) ? (p.x - b.max.x) : 0.0);
    double dy = (p.y < b.min.y) ? (b.min.y - p.y) : ((p.y > b.max.y) ? (p.y - b.max.y) : 0.0);
    double dz = (p.z < b.min.z) ? (b.min.z - p.z) : ((p.z > b.max.z) ? (p.z - b.max.z) : 0.0);
    return dx * dx + dy * dy + dz * dz;
}

inline double closestPointOnTriBary(
    const PGVec3d& p,
    const PGVec3d& a, const PGVec3d& b, const PGVec3d& c,
    double& outU, double& outV, PGVec3d& outPt
) {
    PGVec3d ab = sub(b, a);
    PGVec3d ac = sub(c, a);
    PGVec3d ap = sub(p, a);
    double d1 = dot(ab, ap);
    double d2 = dot(ac, ap);
    if (d1 <= 0.0 && d2 <= 0.0) {
        outU = 0.0; outV = 0.0; outPt = a;
        return distSq(p, a);
    }

    PGVec3d bp = sub(p, b);
    double d3 = dot(ab, bp);
    double d4 = dot(ac, bp);
    if (d3 >= 0.0 && d4 <= d3) {
        outU = 1.0; outV = 0.0; outPt = b;
        return distSq(p, b);
    }

    double vc = d1 * d4 - d3 * d2;
    if (vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0) {
        double v = d1 / (d1 - d3);
        outU = v; outV = 0.0; outPt = add(a, mul(ab, v));
        return distSq(p, outPt);
    }

    PGVec3d cp = sub(p, c);
    double d5 = dot(ab, cp);
    double d6 = dot(ac, cp);
    if (d6 >= 0.0 && d5 <= d6) {
        outU = 0.0; outV = 1.0; outPt = c;
        return distSq(p, c);
    }

    double vb = d5 * d2 - d1 * d6;
    if (vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0) {
        double w = d2 / (d2 - d6);
        outU = 0.0; outV = w; outPt = add(a, mul(ac, w));
        return distSq(p, outPt);
    }

    double va = d3 * d6 - d5 * d4;
    if (va <= 0.0 && (d4 - d3) >= 0.0 && (d5 - d6) >= 0.0) {
        double w = (d4 - d3) / ((d4 - d3) + (d5 - d6));
        outU = 1.0 - w; outV = w; outPt = add(b, mul(sub(c, b), w));
        return distSq(p, outPt);
    }

    double denom = 1.0 / (va + vb + vc);
    double v = vb * denom;
    double w = vc * denom;
    outU = v; outV = w;
    outPt = add(a, add(mul(ab, v), mul(ac, w)));
    return distSq(p, outPt);
}

class BakeBVH {
public:
    struct Node {
        AABB3d bounds;
        uint32_t left{0};
        uint32_t right{0};
        uint32_t first{0};
        uint32_t count{0};
        bool isLeaf() const { return count > 0; }
    };

    void build(const std::vector<PGVec3d>& verts, std::vector<HighTri>&& tris) {
        verts_ = &verts;
        tris_ = std::move(tris);
        nodes_.clear();
        if (tris_.empty()) return;
        nodes_.reserve(tris_.size() * 2);
        buildNode(0, static_cast<uint32_t>(tris_.size()));
    }

    const std::vector<HighTri>& triangles() const { return tris_; }
    const std::vector<Node>& nodes() const { return nodes_; }
    const std::vector<PGVec3d>& positions() const { return *verts_; }

    // Cast cage ray from (P + N * cageDist) along (-N) up to 2 * cageDist;
    // prefers front-facing hit closest to target surface P (t ≈ cageDist).
    BakeHit raycastCage(const PGVec3d& surfPos, const PGVec3d& surfNorm, double cageDist) const {
        BakeHit bestFront{};
        BakeHit bestAny{};
        if (nodes_.empty()) return bestFront;

        PGVec3d orig = add(surfPos, mul(surfNorm, cageDist));
        PGVec3d dir = neg(surfNorm);
        double maxT = 2.0 * cageDist;

        PGVec3d invDir{
            std::abs(dir.x) > 1e-18 ? 1.0 / dir.x : 1e30,
            std::abs(dir.y) > 1e-18 ? 1.0 / dir.y : 1e30,
            std::abs(dir.z) > 1e-18 ? 1.0 / dir.z : 1e30
        };

        double bestFrontErr = std::numeric_limits<double>::infinity();
        double bestAnyErr = std::numeric_limits<double>::infinity();

        uint32_t stack[128];
        int sp = 0;
        stack[sp++] = 0;

        while (sp > 0) {
            uint32_t ni = stack[--sp];
            const auto& node = nodes_[ni];
            if (!node.bounds.intersectRay(orig, invDir, 0.0, maxT)) continue;
            if (node.isLeaf()) {
                for (uint32_t i = node.first; i < node.first + node.count; ++i) {
                    const auto& tr = tris_[i];
                    double t = 0.0, u = 0.0, v = 0.0;
                    if (rayTriangleIntersect(orig, dir, (*verts_)[tr.v[0]], (*verts_)[tr.v[1]], (*verts_)[tr.v[2]], t, u, v)) {
                        if (t > maxT) continue;
                        double err = std::abs(t - cageDist);
                        bool front = (dot(tr.faceNormal, surfNorm) > -0.1);
                        if (front && err < bestFrontErr) {
                            bestFrontErr = err;
                            bestFront = {true, i, t, u, v, add(orig, mul(dir, t))};
                        }
                        if (err < bestAnyErr) {
                            bestAnyErr = err;
                            bestAny = {true, i, t, u, v, add(orig, mul(dir, t))};
                        }
                    }
                }
            } else {
                if (sp + 2 <= 128) {
                    stack[sp++] = node.left;
                    stack[sp++] = node.right;
                }
            }
        }
        return bestFront.hit ? bestFront : bestAny;
    }

    // Fast early-exit shadow ray test for Ambient Occlusion
    bool raycastAny(const PGVec3d& orig, const PGVec3d& dir, double maxT) const {
        if (nodes_.empty()) return false;
        PGVec3d invDir{
            std::abs(dir.x) > 1e-18 ? 1.0 / dir.x : 1e30,
            std::abs(dir.y) > 1e-18 ? 1.0 / dir.y : 1e30,
            std::abs(dir.z) > 1e-18 ? 1.0 / dir.z : 1e30
        };
        uint32_t stack[128];
        int sp = 0;
        stack[sp++] = 0;

        while (sp > 0) {
            uint32_t ni = stack[--sp];
            const auto& node = nodes_[ni];
            if (!node.bounds.intersectRay(orig, invDir, 0.0, maxT)) continue;
            if (node.isLeaf()) {
                for (uint32_t i = node.first; i < node.first + node.count; ++i) {
                    const auto& tr = tris_[i];
                    double t = 0.0, u = 0.0, v = 0.0;
                    if (rayTriangleIntersect(orig, dir, (*verts_)[tr.v[0]], (*verts_)[tr.v[1]], (*verts_)[tr.v[2]], t, u, v)) {
                        if (t <= maxT) return true;
                    }
                }
            } else {
                if (sp + 2 <= 128) {
                    stack[sp++] = node.left;
                    stack[sp++] = node.right;
                }
            }
        }
        return false;
    }

    // Fallback closest-point query on high-poly surface
    BakeHit closestPoint(const PGVec3d& q, double maxDist) const {
        BakeHit best{};
        if (nodes_.empty()) return best;
        double bestD2 = maxDist * maxDist;
        closestNode(0, q, bestD2, best);
        return best;
    }

private:
    uint32_t buildNode(uint32_t start, uint32_t count) {
        uint32_t ni = static_cast<uint32_t>(nodes_.size());
        nodes_.push_back(Node{});
        AABB3d box, cbox;
        for (uint32_t i = start; i < start + count; ++i) {
            box.expand(tris_[i].bounds);
            cbox.expand(tris_[i].centroid);
        }
        nodes_[ni].bounds = box;
        if (count <= 4) {
            nodes_[ni].first = start;
            nodes_[ni].count = count;
            return ni;
        }
        PGVec3d ext = cbox.extent();
        int axis = 0;
        if (ext.y > ext.x && ext.y >= ext.z) axis = 1;
        else if (ext.z > ext.x && ext.z > ext.y) axis = 2;
        double split = getCoord(cbox.center(), axis);
        auto midIt = std::partition(tris_.begin() + start, tris_.begin() + start + count,
            [&](const HighTri& t) { return getCoord(t.centroid, axis) < split; });
        uint32_t mid = static_cast<uint32_t>(midIt - tris_.begin());
        if (mid == start || mid == start + count) {
            mid = start + count / 2;
            std::nth_element(tris_.begin() + start, tris_.begin() + mid, tris_.begin() + start + count,
                [&](const HighTri& a, const HighTri& b) {
                    return getCoord(a.centroid, axis) < getCoord(b.centroid, axis);
                });
        }
        uint32_t l = buildNode(start, mid - start);
        uint32_t r = buildNode(mid, start + count - mid);
        nodes_[ni].left = l;
        nodes_[ni].right = r;
        nodes_[ni].count = 0;
        return ni;
    }

    void closestNode(uint32_t ni, const PGVec3d& q, double& bestD2, BakeHit& best) const {
        const auto& node = nodes_[ni];
        if (pointToAABBDistSq(q, node.bounds) >= bestD2) return;
        if (node.isLeaf()) {
            for (uint32_t i = node.first; i < node.first + node.count; ++i) {
                const auto& tr = tris_[i];
                double u = 0.0, v = 0.0;
                PGVec3d pt{};
                double d2 = closestPointOnTriBary(
                    q, (*verts_)[tr.v[0]], (*verts_)[tr.v[1]], (*verts_)[tr.v[2]], u, v, pt);
                if (d2 < bestD2) {
                    bestD2 = d2;
                    best = {true, i, std::sqrt(d2), u, v, pt};
                }
            }
            return;
        }
        double dL = pointToAABBDistSq(q, nodes_[node.left].bounds);
        double dR = pointToAABBDistSq(q, nodes_[node.right].bounds);
        if (dL < dR) {
            if (dL < bestD2) closestNode(node.left, q, bestD2, best);
            if (dR < bestD2) closestNode(node.right, q, bestD2, best);
        } else {
            if (dR < bestD2) closestNode(node.right, q, bestD2, best);
            if (dL < bestD2) closestNode(node.left, q, bestD2, best);
        }
    }

    const std::vector<PGVec3d>* verts_{nullptr};
    std::vector<HighTri> tris_;
    std::vector<Node> nodes_;
};

// Van der Corput radical inverse in base 2 for Hammersley sequence
inline double radicalInverseVdC(uint32_t bits) {
    bits = (bits << 16u) | (bits >> 16u);
    bits = ((bits & 0x55555555u) << 1u) | ((bits & 0xAAAAAAAAu) >> 1u);
    bits = ((bits & 0x33333333u) << 2u) | ((bits & 0xCCCCCCCCu) >> 2u);
    bits = ((bits & 0x0F0F0F0Fu) << 4u) | ((bits & 0xF0F0F0F0u) >> 4u);
    bits = ((bits & 0x00FF00FFu) << 8u) | ((bits & 0xFF00FF00u) >> 8u);
    return static_cast<double>(bits) * 2.3283064365386963e-10;
}

// Deterministic per-pixel rotation offset in [0, 1) to eliminate AO banding
inline double pixelHash01(uint32_t x, uint32_t y) {
    uint32_t h = x * 374761393u + y * 668265263u;
    h = (h ^ (h >> 13u)) * 1274126177u;
    h = h ^ (h >> 16u);
    return static_cast<double>(h) * 2.3283064365386963e-10;
}

/// Grow covered texels outwards one ring at a time, each new texel averaging its covered neighbours.
/// Marks the new texels covered and returns how many there are.
inline uint32_t dilateIslands(uint8_t* pixels, uint8_t* covered, uint32_t width, uint32_t height, uint32_t steps) {
    static constexpr int kDX[8] = {-1, 1, 0, 0, -1, 1, -1, 1};
    static constexpr int kDY[8] = {0, 0, -1, 1, -1, -1, 1, 1};
    const size_t pixelCount = static_cast<size_t>(width) * height;
    if (steps == 0) return 0;
    std::vector<uint32_t> frontier, nextFrontier;
    std::vector<uint8_t> queued(pixelCount, 0);
    std::vector<std::array<uint8_t, 4>> layer;
    auto neighbours = [&](uint32_t idx, auto&& visit) {
        const int x = static_cast<int>(idx % width), y = static_cast<int>(idx / width);
        for (int k = 0; k < 8; ++k) {
            const int nx = x + kDX[k], ny = y + kDY[k];
            if (nx < 0 || nx >= static_cast<int>(width) || ny < 0 || ny >= static_cast<int>(height)) continue;
            visit(static_cast<size_t>(ny) * width + static_cast<size_t>(nx));
        }
    };
    for (size_t idx = 0; idx < pixelCount; ++idx) {
        if (covered[idx]) continue;
        bool beside = false;
        neighbours(static_cast<uint32_t>(idx), [&](size_t n) { beside |= covered[n] != 0; });
        if (beside) { frontier.push_back(static_cast<uint32_t>(idx)); queued[idx] = 1; }
    }
    uint32_t added = 0;
    for (uint32_t step = 0; step < steps && !frontier.empty(); ++step) {
        nextFrontier.clear();
        layer.resize(frontier.size());
        for (size_t fi = 0; fi < frontier.size(); ++fi) {
            uint32_t sum[4] = {0, 0, 0, 0}, cnt = 0;
            neighbours(frontier[fi], [&](size_t n) {
                if (!covered[n]) return;
                for (int c = 0; c < 4; ++c) sum[c] += pixels[n * 4 + c];
                ++cnt;
            });
            // Every frontier texel touches a covered one, so cnt is never zero.
            for (int c = 0; c < 4; ++c) layer[fi][c] = static_cast<uint8_t>((sum[c] + cnt / 2) / std::max(cnt, 1u));
        }
        for (size_t fi = 0; fi < frontier.size(); ++fi) {
            const uint32_t idx = frontier[fi];
            ++added;
            covered[idx] = 1;
            for (int c = 0; c < 4; ++c) pixels[idx * 4 + c] = layer[fi][c];
            neighbours(idx, [&](size_t n) {
                if (covered[n] || queued[n]) return;
                queued[n] = 1;
                nextFrontier.push_back(static_cast<uint32_t>(n));
            });
        }
        frontier.swap(nextFrontier);
    }
    return added;
}

} // namespace pg::bake
