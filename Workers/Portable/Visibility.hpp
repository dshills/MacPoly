#pragma once
#include "Scene.hpp"

namespace portable {
namespace visibility_detail {
using Point = std::array<double, 3>;
inline double dot(Point a, Point b) { return a[0]*b[0] + a[1]*b[1] + a[2]*b[2]; }
inline double length(Point a) { return std::sqrt(dot(a, a)); }
inline Point scale(Point a, double k) { return {a[0]*k, a[1]*k, a[2]*k}; }
inline Point add(Point a, Point b) { return {a[0]+b[0], a[1]+b[1], a[2]+b[2]}; }
inline Point cross(Point a, Point b) {
    return {a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0]};
}

// Reject shear, strong anisotropy and degenerate axes. A reflection is fine.
inline bool regular(Point x, Point y, Point z) {
    const double a = length(x), b = length(y), c = length(z);
    return std::min({a,b,c}) > 1.e-4 && std::max({a,b,c}) < 1.e4 &&
           std::max({a,b,c}) <= 8 * std::min({a,b,c}) &&
           std::abs(dot(x,y)) < a*b*1.e-5 && std::abs(dot(y,z)) < b*c*1.e-5 &&
           std::abs(dot(z,x)) < c*a*1.e-5;
}

struct Plane {
    double x, y, constant, uncertainty;
    double at(double u, double v) const { return x*u + y*v + constant; }
};
struct Triangle {
    Plane edges[3], depth;
};

// Inverse projection gives an unnormalized ray q = z + u*x + v*y in NDC.
// Solve q = b0*A + b1*B + b2*C. The b's are affine screen functions.
// When all are positive the ray hits, at parameter 1 / sum(b).
inline bool uniform(const std::vector<Triangle>& triangles, double u, double v,
                    double du, double dv, std::vector<const Triangle*>& candidates) {
    candidates.clear();
    const Triangle* winner = nullptr;
    double nearest = 0;
    bool covered = false;
    for (const auto& t : triangles) {
        bool outside = false, inside = true;
        for (const auto& edge : t.edges) {
            const double value = edge.at(u,v);
            if (value < -edge.uncertainty) { outside = true; break; }
            if (value <= edge.uncertainty) inside = false;
        }
        // Partial overlap matters even when all four corners miss a thin occluder.
        if (outside) continue;
        candidates.push_back(&t);
        const double r = t.depth.at(u,v);
        if (r > nearest) {
            nearest = r;
            winner = &t;
            covered = inside;
        }
    }
    if (!covered) return false;
    const auto& a = winner->depth;
    for (const auto* t : candidates) {
        if (t == winner) continue;
        // Bound the difference itself. Two overlapping planes can swap
        // depth order inside a tile without crossing any projected edge.
        const auto& b = t->depth;
        const double span = std::abs(a.x-b.x)*du + std::abs(a.y-b.y)*dv;
        if (nearest - b.at(u,v) <= span + a.uncertainty + b.uncertainty) return false;
    }
    return true;
}
} // namespace visibility_detail

// Optional acceleration for small, well-conditioned perspective scenes.
// Empty or zero always means to use the full four primary visibility probes.
// Input is a validated, loaded Scene, using the same eye and Float32 invVP
// as the OptiX launch. Diagnostics do not use this mask.
inline std::vector<uint8_t> visibilityTiles(const Scene& scene, const RGB& eye, const float* invVP) {
    using namespace visibility_detail;
    constexpr size_t tile = 16;
    const size_t cols = (scene.width+tile-1)/tile, rows = (scene.height+tile-1)/tile;
    size_t count = 0;
    for (const auto& instance : scene.instances) {
        count += scene.meshes[instance.mesh].triangles;
        if (count > 256 || count*cols*rows > 4000000) return {};
    }
    if (!count || !invVP || invVP[3] != 0 || invVP[7] != 0) return {};
    const float nearW = invVP[15], farW = invVP[11] + invVP[15];
    // Keep both unprojections away from the device's denominator and
    // normalization fallbacks. A fallback direction is not affine in NDC.
    if (!(farW > 1.e-6f && farW < 1.e3f && nearW > 2*farW)) return {};
    // Restrict the fast path to pinhole matrices with no off-axis shift.
    if (!(std::abs(invVP[8]) + std::abs(invVP[9]) + std::abs(invVP[10]) < 1.e-10)) return {};
    auto column = [&](int i) -> Point { return {invVP[i], invVP[i+1], invVP[i+2]}; };
    const double size = length(column(12));
    if (!(size >= .5 && size <= 2)) return {};
    const Point z = scale(column(12), 1/size);
    const Point x = scale(column(0), 1/size);
    const Point y = scale(column(4), 1/size);
    if (!regular(x,y,z) || length(x)+length(y) > 2) return {};

    // One extra pixel around the complete jitter domain and a separate
    // roundoff allowance for camera, transform and intersection arithmetic.
    const double du = double(tile+2)/scene.width, dv = double(tile+2)/scene.height;
    const double nearClip = float(scene.nearClip), farClip = float(scene.farClip);
    std::vector<Triangle> triangles;
    triangles.reserve(count);
    for (const auto& instance : scene.instances) {
        const auto& mesh = scene.meshes[instance.mesh];
        if (mesh.positions.empty() || mesh.indices.empty()) return {};
        Point m[4];
        for (int i = 0; i < 4; ++i)
            for (int j = 0; j < 3; ++j)
                m[i][j] = float(instance.model[4*i+j] - (i == 3 ? eye[j] : 0));
        if (!regular(m[0],m[1],m[2])) return {};
        for (size_t i = 0; i < mesh.triangles; ++i) {
            Point p[3];
            double closest = farClip, magnitude = 0;
            for (int k = 0; k < 3; ++k) {
                const auto id = scalar<uint32_t>(mesh.indices, 3*i+k);
                Point v = m[3];
                double terms = length(v);
                for (int j = 0; j < 3; ++j) {
                    const auto term = scale(m[j], scalar<float>(mesh.positions, 3*id+j));
                    terms += length(term);
                    v = add(v,term);
                }
                // The front halfspace and far sphere are convex. Clipping
                // cannot create a new boundary if every vertex is inside both.
                const double depth = dot(z,v);
                if (!(depth > nearClip*1.01 && length(v) < farClip*.99)) return {};
                closest = std::min(closest, depth);
                magnitude = std::max(magnitude, terms);
                p[k] = v;
            }
            if (closest < 1.e-4 || magnitude > 32*closest || magnitude > 1.e6) return {};
            const double det = dot(p[0],cross(p[1],p[2]));
            if (std::abs(det) < 1.e-8*magnitude*magnitude*magnitude) return {};
            // Expand each edge by both the tile radius and an angular
            // allowance scaled by cancellation in the camera-relative model.
            const double guard = 64*std::numeric_limits<float>::epsilon()*(1 + magnitude/closest);
            auto plane = [&](Point axis) -> Plane {
                return {dot(axis,x), dot(axis,y), dot(axis,z), guard*length(axis)};
            };
            Triangle t{};
            Point sum{};
            for (int k = 0; k < 3; ++k) {
                auto axis = scale(cross(p[(k+1)%3], p[(k+2)%3]), 1/det);
                sum = add(sum,axis);
                auto& e = t.edges[k];
                e = plane(axis);
                e.uncertainty += std::abs(e.x)*du + std::abs(e.y)*dv;
            }
            t.depth = plane(sum);
            triangles.push_back(t);
        }
    }
    std::vector<uint8_t> mask(cols*rows);
    std::vector<const Triangle*> candidates;
    candidates.reserve(count);
    for (size_t j = 0; j < rows; ++j) {
        const double v = 1 - double(2*j+1)*tile/scene.height;
        for (size_t i = 0; i < cols; ++i) {
            const double u = double(2*i+1)*tile/scene.width - 1;
            mask[j*cols+i] = uniform(triangles,u,v,du,dv,candidates);
        }
    }
    return mask;
}
} // namespace portable
