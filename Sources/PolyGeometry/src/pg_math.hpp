#pragma once

#include "poly_geometry.h"
#include <cmath>
#include <cstdint>
#include <cstring>
#include <algorithm>
#include <array>
#include <limits>
#include <vector>
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#endif

namespace pg {

constexpr double kPi = 3.14159265358979323846264338327950288;
constexpr double kTwoPi = 2.0 * kPi;

inline bool isFinite(double v) { return std::isfinite(v); }
inline bool isFinite(float v) { return std::isfinite(v); }
inline bool isFinite(const PGVec3d& v) { return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z); }
inline bool isFinite(const PGVec3f& v) { return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z); }
inline bool isFinite(const PGVec2f& v) { return std::isfinite(v.x) && std::isfinite(v.y); }
inline bool isFinite(const PGMat4d& m) {
    for (int i = 0; i < 16; ++i) if (!std::isfinite(m.m[i])) return false;
    return true;
}

struct Vec2d {
    double x{0.0}, y{0.0};
    Vec2d() = default;
    Vec2d(double x_, double y_) : x(x_), y(y_) {}
    Vec2d operator+(const Vec2d& o) const { return {x + o.x, y + o.y}; }
    Vec2d operator-(const Vec2d& o) const { return {x - o.x, y - o.y}; }
    Vec2d operator*(double s) const { return {x * s, y * s}; }
    Vec2d operator/(double s) const { return {x / s, y / s}; }
    double dot(const Vec2d& o) const { return x * o.x + y * o.y; }
    double cross(const Vec2d& o) const { return x * o.y - y * o.x; }
    double lengthSq() const { return x * x + y * y; }
    double length() const { return std::sqrt(lengthSq()); }
};

inline PGVec3d v3(double x, double y, double z) { return {x, y, z}; }
inline PGVec3d add(const PGVec3d& a, const PGVec3d& b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
inline PGVec3d sub(const PGVec3d& a, const PGVec3d& b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
inline PGVec3d mul(const PGVec3d& a, double s) { return {a.x * s, a.y * s, a.z * s}; }
inline PGVec3d mulComp(const PGVec3d& a, const PGVec3d& b) { return {a.x * b.x, a.y * b.y, a.z * b.z}; }
inline PGVec3d neg(const PGVec3d& a) { return {-a.x, -a.y, -a.z}; }
inline double dot(const PGVec3d& a, const PGVec3d& b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline PGVec3d cross(const PGVec3d& a, const PGVec3d& b) {
    return {
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}
inline double lengthSq(const PGVec3d& a) { return dot(a, a); }
inline double length(const PGVec3d& a) { return std::sqrt(lengthSq(a)); }
inline double dist(const PGVec3d& a, const PGVec3d& b) { return length(sub(a, b)); }
inline double distSq(const PGVec3d& a, const PGVec3d& b) { return lengthSq(sub(a, b)); }
inline PGVec3d normalize(const PGVec3d& a, double eps = 1e-15) {
    double l = length(a);
    if (l <= eps) return {0.0, 0.0, 0.0};
    return mul(a, 1.0 / l);
}
inline PGVec3d lerp(const PGVec3d& a, const PGVec3d& b, double t) {
    return {a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t};
}
inline PGVec2f lerpUV(const PGVec2f& a, const PGVec2f& b, double t) {
    float ft = static_cast<float>(t);
    return {a.x + (b.x - a.x) * ft, a.y + (b.y - a.y) * ft};
}
inline PGVec3f toVec3f(const PGVec3d& v) {
    return {static_cast<float>(v.x), static_cast<float>(v.y), static_cast<float>(v.z)};
}
inline PGVec3d toVec3d(const PGVec3f& v) {
    return {static_cast<double>(v.x), static_cast<double>(v.y), static_cast<double>(v.z)};
}

inline PGMat4d mat4Identity() {
    PGMat4d m{};
    m.m[0] = 1.0; m.m[5] = 1.0; m.m[10] = 1.0; m.m[15] = 1.0;
    return m;
}

inline PGMat4d mat4Mul(const PGMat4d& a, const PGMat4d& b) {
    PGMat4d r{};
    for (int col = 0; col < 4; ++col) {
        for (int row = 0; row < 4; ++row) {
            double s = 0.0;
            for (int k = 0; k < 4; ++k) {
                s += a.m[k * 4 + row] * b.m[col * 4 + k];
            }
            r.m[col * 4 + row] = s;
        }
    }
    return r;
}

inline PGMat4d mat4Translate(const PGVec3d& t) {
    PGMat4d m = mat4Identity();
    m.m[12] = t.x; m.m[13] = t.y; m.m[14] = t.z;
    return m;
}

inline PGMat4d mat4Scale(const PGVec3d& s) {
    PGMat4d m{};
    m.m[0] = s.x; m.m[5] = s.y; m.m[10] = s.z; m.m[15] = 1.0;
    return m;
}

inline PGMat4d mat4RotateEulerXYZ(const PGVec3d& r) {
    double cx = std::cos(r.x), sx = std::sin(r.x);
    double cy = std::cos(r.y), sy = std::sin(r.y);
    double cz = std::cos(r.z), sz = std::sin(r.z);
    // R = Rz * Ry * Rx
    PGMat4d rx = mat4Identity();
    rx.m[5] = cx; rx.m[6] = sx; rx.m[9] = -sx; rx.m[10] = cx;
    PGMat4d ry = mat4Identity();
    ry.m[0] = cy; ry.m[2] = -sy; ry.m[8] = sy; ry.m[10] = cy;
    PGMat4d rz = mat4Identity();
    rz.m[0] = cz; rz.m[1] = sz; rz.m[4] = -sz; rz.m[5] = cz;
    return mat4Mul(rz, mat4Mul(ry, rx));
}

inline PGVec3d mat4TransformPoint(const PGMat4d& m, const PGVec3d& p) {
    double x = m.m[0] * p.x + m.m[4] * p.y + m.m[8]  * p.z + m.m[12];
    double y = m.m[1] * p.x + m.m[5] * p.y + m.m[9]  * p.z + m.m[13];
    double z = m.m[2] * p.x + m.m[6] * p.y + m.m[10] * p.z + m.m[14];
    double w = m.m[3] * p.x + m.m[7] * p.y + m.m[11] * p.z + m.m[15];
    if (std::abs(w - 1.0) > 1e-12 && std::abs(w) > 1e-15) {
        x /= w; y /= w; z /= w;
    }
    return {x, y, z};
}

inline PGVec3d mat4TransformVector(const PGMat4d& m, const PGVec3d& v) {
    return {
        m.m[0] * v.x + m.m[4] * v.y + m.m[8]  * v.z,
        m.m[1] * v.x + m.m[5] * v.y + m.m[9]  * v.z,
        m.m[2] * v.x + m.m[6] * v.y + m.m[10] * v.z
    };
}

inline double mat4Det3(const PGMat4d& m) {
    double a00 = m.m[0], a01 = m.m[4], a02 = m.m[8];
    double a10 = m.m[1], a11 = m.m[5], a12 = m.m[9];
    double a20 = m.m[2], a21 = m.m[6], a22 = m.m[10];
    return a00 * (a11 * a22 - a12 * a21)
         - a01 * (a10 * a22 - a12 * a20)
         + a02 * (a10 * a21 - a11 * a20);
}

inline bool mat4NormalMatrix(const PGMat4d& m, double outN[9]) {
    // Upper-left 3x3 row-major extraction for cofactor / inverse-transpose
    double a00 = m.m[0], a01 = m.m[4], a02 = m.m[8];
    double a10 = m.m[1], a11 = m.m[5], a12 = m.m[9];
    double a20 = m.m[2], a21 = m.m[6], a22 = m.m[10];
    double c00 =  (a11 * a22 - a12 * a21);
    double c01 = -(a10 * a22 - a12 * a20);
    double c02 =  (a10 * a21 - a11 * a20);
    double c10 = -(a01 * a22 - a02 * a21);
    double c11 =  (a00 * a22 - a02 * a20);
    double c12 = -(a00 * a21 - a01 * a20);
    double c20 =  (a01 * a12 - a02 * a11);
    double c21 = -(a00 * a12 - a02 * a10);
    double c22 =  (a00 * a11 - a01 * a10);
    double det = a00 * c00 + a01 * c01 + a02 * c02;
    if (std::abs(det) < 1e-18) return false;
    double invDet = 1.0 / det;
    // Cofactor matrix divided by det IS inverse-transpose! (stored row-major)
    outN[0] = c00 * invDet; outN[1] = c01 * invDet; outN[2] = c02 * invDet;
    outN[3] = c10 * invDet; outN[4] = c11 * invDet; outN[5] = c12 * invDet;
    outN[6] = c20 * invDet; outN[7] = c21 * invDet; outN[8] = c22 * invDet;
    return true;
}

inline PGVec3d applyMat3RowMajor(const double n[9], const PGVec3d& v) {
    return {
        n[0] * v.x + n[1] * v.y + n[2] * v.z,
        n[3] * v.x + n[4] * v.y + n[5] * v.z,
        n[6] * v.x + n[7] * v.y + n[8] * v.z
    };
}

// Compute minimum singular scale magnitude check for 3x3 linear part
inline double mat4MinColumnLength(const PGMat4d& m) {
    double c0 = std::sqrt(m.m[0]*m.m[0] + m.m[1]*m.m[1] + m.m[2]*m.m[2]);
    double c1 = std::sqrt(m.m[4]*m.m[4] + m.m[5]*m.m[5] + m.m[6]*m.m[6]);
    double c2 = std::sqrt(m.m[8]*m.m[8] + m.m[9]*m.m[9] + m.m[10]*m.m[10]);
    return std::min({c0, c1, c2});
}

// Dominant-axis 2D projection preserving CCW orientation with respect to normal n
inline void buildProjectionBasis(const PGVec3d& normal, int& uAxis, int& vAxis, double& signFlip) {
    double ax = std::abs(normal.x);
    double ay = std::abs(normal.y);
    double az = std::abs(normal.z);
    if (ax >= ay && ax >= az) {
        // Drop X: (y, z) is CCW when nx > 0
        uAxis = 1; vAxis = 2; signFlip = (normal.x >= 0.0) ? 1.0 : -1.0;
    } else if (ay >= ax && ay >= az) {
        // Drop Y: (z, x) is CCW when ny > 0
        uAxis = 2; vAxis = 0; signFlip = (normal.y >= 0.0) ? 1.0 : -1.0;
    } else {
        // Drop Z: (x, y) is CCW when nz > 0
        uAxis = 0; vAxis = 1; signFlip = (normal.z >= 0.0) ? 1.0 : -1.0;
    }
}

inline double getCoord(const PGVec3d& p, int axis) {
    return axis == 0 ? p.x : (axis == 1 ? p.y : p.z);
}

inline Vec2d project2D(const PGVec3d& p, int uAxis, int vAxis, double signFlip) {
    return {getCoord(p, uAxis) * signFlip, getCoord(p, vAxis)};
}

// 2D segment intersection test (strict interior or improper overlap, excluding shared endpoints when caller skips adjacent edges)
inline bool segmentsIntersect2D(const Vec2d& a, const Vec2d& b, const Vec2d& c, const Vec2d& d, double eps = 1e-12) {
    auto orient = [](const Vec2d& p, const Vec2d& q, const Vec2d& r) {
        return (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x);
    };
    auto onSeg = [&](const Vec2d& p, const Vec2d& q, const Vec2d& r) {
        return r.x <= std::max(p.x, q.x) + eps && r.x >= std::min(p.x, q.x) - eps &&
               r.y <= std::max(p.y, q.y) + eps && r.y >= std::min(p.y, q.y) - eps;
    };
    double o1 = orient(a, b, c);
    double o2 = orient(a, b, d);
    double o3 = orient(c, d, a);
    double o4 = orient(c, d, b);

    if (((o1 > eps && o2 < -eps) || (o1 < -eps && o2 > eps)) &&
        ((o3 > eps && o4 < -eps) || (o3 < -eps && o4 > eps))) {
        return true;
    }
    if (std::abs(o1) <= eps && onSeg(a, b, c)) return true;
    if (std::abs(o2) <= eps && onSeg(a, b, d)) return true;
    if (std::abs(o3) <= eps && onSeg(c, d, a)) return true;
    if (std::abs(o4) <= eps && onSeg(c, d, b)) return true;
    return false;
}

inline bool pointInTriangle2D(const Vec2d& p, const Vec2d& a, const Vec2d& b, const Vec2d& c, double eps = 1e-12) {
    double c1 = (b - a).cross(p - a);
    double c2 = (c - b).cross(p - b);
    double c3 = (a - c).cross(p - c);
    return (c1 >= -eps && c2 >= -eps && c3 >= -eps);
}

inline bool pointStrictlyInTriangle2D(const Vec2d& p, const Vec2d& a, const Vec2d& b, const Vec2d& c, double eps = 1e-10) {
    double area = (b - a).cross(c - a);
    if (std::abs(area) <= eps) return false;
    double s = area > 0 ? 1.0 : -1.0;
    double c1 = s * (b - a).cross(p - a);
    double c2 = s * (c - b).cross(p - b);
    double c3 = s * (a - c).cross(p - c);
    return (c1 > eps && c2 > eps && c3 > eps);
}

// Strict 2D triangle-triangle overlap (positive area overlap)
inline bool trianglesOverlap2D(const Vec2d a[3], const Vec2d b[3], double eps = 1e-9) {
    // Separating Axis Theorem on 6 edge normals
    auto testEdge = [&](const Vec2d& p0, const Vec2d& p1, const Vec2d t1[3], const Vec2d t2[3]) -> bool {
        Vec2d e = p1 - p0;
        Vec2d n{-e.y, e.x};
        double len = n.length();
        if (len <= eps) return false;
        n = n / len;
        double min1 = 1e30, max1 = -1e30;
        double min2 = 1e30, max2 = -1e30;
        for (int i = 0; i < 3; ++i) {
            double d1 = t1[i].dot(n);
            double d2 = t2[i].dot(n);
            min1 = std::min(min1, d1); max1 = std::max(max1, d1);
            min2 = std::min(min2, d2); max2 = std::max(max2, d2);
        }
        return (max1 <= min2 + eps || max2 <= min1 + eps);
    };
    for (int i = 0; i < 3; ++i) {
        if (testEdge(a[i], a[(i + 1) % 3], a, b)) return false;
        if (testEdge(b[i], b[(i + 1) % 3], a, b)) return false;
    }
    return true;
}

// 3D AABB helpers
struct AABB3d {
    PGVec3d min{std::numeric_limits<double>::infinity(),
                std::numeric_limits<double>::infinity(),
                std::numeric_limits<double>::infinity()};
    PGVec3d max{-std::numeric_limits<double>::infinity(),
                -std::numeric_limits<double>::infinity(),
                -std::numeric_limits<double>::infinity()};

    void expand(const PGVec3d& p) {
        min.x = std::min(min.x, p.x); min.y = std::min(min.y, p.y); min.z = std::min(min.z, p.z);
        max.x = std::max(max.x, p.x); max.y = std::max(max.y, p.y); max.z = std::max(max.z, p.z);
    }
    void expand(const AABB3d& b) {
        if (!b.valid()) return;
        expand(b.min);
        expand(b.max);
    }
    bool valid() const {
        return min.x <= max.x && min.y <= max.y && min.z <= max.z;
    }
    PGVec3d center() const {
        return {(min.x + max.x) * 0.5, (min.y + max.y) * 0.5, (min.z + max.z) * 0.5};
    }
    PGVec3d extent() const {
        return {max.x - min.x, max.y - min.y, max.z - min.z};
    }
    bool overlaps(const AABB3d& o, double eps = 0.0) const {
        return (min.x <= o.max.x + eps && max.x >= o.min.x - eps) &&
               (min.y <= o.max.y + eps && max.y >= o.min.y - eps) &&
               (min.z <= o.max.z + eps && max.z >= o.min.z - eps);
    }
    bool overlapsSphere(const PGVec3d& c, double r) const {
        double d2 = 0.0;
        auto clampAxis = [](double v, double lo, double hi) {
            if (v < lo) return lo - v;
            if (v > hi) return v - hi;
            return 0.0;
        };
        double dx = clampAxis(c.x, min.x, max.x);
        double dy = clampAxis(c.y, min.y, max.y);
        double dz = clampAxis(c.z, min.z, max.z);
        d2 = dx * dx + dy * dy + dz * dz;
        return d2 <= r * r;
    }
    bool intersectRay(const PGVec3d& orig, const PGVec3d& invDir, double tMin, double tMax) const {
        double tx1 = (min.x - orig.x) * invDir.x;
        double tx2 = (max.x - orig.x) * invDir.x;
        tMin = std::max(tMin, std::min(tx1, tx2));
        tMax = std::min(tMax, std::max(tx1, tx2));

        double ty1 = (min.y - orig.y) * invDir.y;
        double ty2 = (max.y - orig.y) * invDir.y;
        tMin = std::max(tMin, std::min(ty1, ty2));
        tMax = std::min(tMax, std::max(ty1, ty2));

        double tz1 = (min.z - orig.z) * invDir.z;
        double tz2 = (max.z - orig.z) * invDir.z;
        tMin = std::max(tMin, std::min(tz1, tz2));
        tMax = std::min(tMax, std::max(tz1, tz2));

        return tMax >= std::max(0.0, tMin);
    }
    bool intersectRayT(const PGVec3d& orig, const PGVec3d& invDir, double tMin, double tMax, double& outEntry) const {
        double tx1 = (min.x - orig.x) * invDir.x;
        double tx2 = (max.x - orig.x) * invDir.x;
        tMin = std::max(tMin, std::min(tx1, tx2));
        tMax = std::min(tMax, std::max(tx1, tx2));

        double ty1 = (min.y - orig.y) * invDir.y;
        double ty2 = (max.y - orig.y) * invDir.y;
        tMin = std::max(tMin, std::min(ty1, ty2));
        tMax = std::min(tMax, std::max(ty1, ty2));

        double tz1 = (min.z - orig.z) * invDir.z;
        double tz2 = (max.z - orig.z) * invDir.z;
        tMin = std::max(tMin, std::min(tz1, tz2));
        tMax = std::min(tMax, std::max(tz1, tz2));

        outEntry = std::max(0.0, tMin);
        return tMax >= outEntry;
    }
};

// Möller-Trumbore ray-triangle intersection (double-sided for picking)
inline bool rayTriangleIntersect(
    const PGVec3d& orig, const PGVec3d& dir,
    const PGVec3d& v0, const PGVec3d& v1, const PGVec3d& v2,
    double& outT, double& outU, double& outV
) {
    constexpr double kEps = 1e-12;
    PGVec3d e1 = sub(v1, v0);
    PGVec3d e2 = sub(v2, v0);
    PGVec3d pvec = cross(dir, e2);
    double det = dot(e1, pvec);
    if (std::abs(det) < kEps) return false;
    double invDet = 1.0 / det;
    PGVec3d tvec = sub(orig, v0);
    double u = dot(tvec, pvec) * invDet;
    if (u < -1e-9 || u > 1.0 + 1e-9) return false;
    PGVec3d qvec = cross(tvec, e1);
    double v = dot(dir, qvec) * invDet;
    if (v < -1e-9 || u + v > 1.0 + 1e-9) return false;
    double t = dot(e2, qvec) * invDet;
    if (t < 1e-9) return false;
    outT = t;
    outU = std::clamp(u, 0.0, 1.0);
    outV = std::clamp(v, 0.0, 1.0);
    return true;
}

// 3D segment-triangle strict intersection (for non-adjacent triangle-triangle intersection)
inline bool segmentTriangleIntersect3D(
    const PGVec3d& p0, const PGVec3d& p1,
    const PGVec3d& v0, const PGVec3d& v1, const PGVec3d& v2,
    double eps = 1e-9
) {
    PGVec3d dir = sub(p1, p0);
    PGVec3d e1 = sub(v1, v0);
    PGVec3d e2 = sub(v2, v0);
    PGVec3d pvec = cross(dir, e2);
    double det = dot(e1, pvec);
    if (std::abs(det) < eps) return false;
    double invDet = 1.0 / det;
    PGVec3d tvec = sub(p0, v0);
    double u = dot(tvec, pvec) * invDet;
    if (u < eps || u > 1.0 - eps) return false;
    PGVec3d qvec = cross(tvec, e1);
    double v = dot(dir, qvec) * invDet;
    if (v < eps || u + v > 1.0 - eps) return false;
    double t = dot(e2, qvec) * invDet;
    return (t > eps && t < 1.0 - eps);
}

// 3D triangle-triangle intersection (excludes shared vertices/edges touching at boundary)
inline bool trianglesIntersect3D(
    const PGVec3d a[3], const PGVec3d b[3],
    double eps = 1e-9
) {
    PGVec3d na = cross(sub(a[1], a[0]), sub(a[2], a[0]));
    PGVec3d nb = cross(sub(b[1], b[0]), sub(b[2], b[0]));
    double la = length(na), lb = length(nb);
    if (la <= eps || lb <= eps) return false;
    na = mul(na, 1.0 / la);
    nb = mul(nb, 1.0 / lb);

    double da[3], db[3];
    for (int i = 0; i < 3; ++i) {
        da[i] = dot(sub(b[i], a[0]), na);
        db[i] = dot(sub(a[i], b[0]), nb);
    }
    if ((da[0] > eps && da[1] > eps && da[2] > eps) ||
        (da[0] < -eps && da[1] < -eps && da[2] < -eps)) return false;
    if ((db[0] > eps && db[1] > eps && db[2] > eps) ||
        (db[0] < -eps && db[1] < -eps && db[2] < -eps)) return false;

    // Coplanar case
    if (std::abs(da[0]) <= eps && std::abs(da[1]) <= eps && std::abs(da[2]) <= eps) {
        int uAxis, vAxis; double signFlip;
        buildProjectionBasis(na, uAxis, vAxis, signFlip);
        Vec2d a2[3], b2[3];
        for (int i = 0; i < 3; ++i) {
            a2[i] = project2D(a[i], uAxis, vAxis, signFlip);
            b2[i] = project2D(b[i], uAxis, vAxis, signFlip);
        }
        return trianglesOverlap2D(a2, b2, eps);
    }

    // Check edges of A against triangle B and edges of B against triangle A
    for (int i = 0; i < 3; ++i) {
        if (segmentTriangleIntersect3D(a[i], a[(i + 1) % 3], b[0], b[1], b[2], eps)) return true;
        if (segmentTriangleIntersect3D(b[i], b[(i + 1) % 3], a[0], a[1], a[2], eps)) return true;
    }
    return false;
}

// ============================================================================
// Hardware-Accelerated SHA-256 (FIPS 180-4, ARMv8 CommonCrypto on Apple Silicon)
// ============================================================================

#ifdef __APPLE__
class SHA256 {
public:
    SHA256() { reset(); }

    void reset() {
        CC_SHA256_Init(&ctx_);
        bufLen_ = 0;
    }

    inline void flush() {
        if (bufLen_ > 0) {
            CC_SHA256_Update(&ctx_, buf_, static_cast<CC_LONG>(bufLen_));
            bufLen_ = 0;
        }
    }

    inline void update(const void* data, size_t len) {
        if (len == 0) return;
        if (bufLen_ + len <= sizeof(buf_)) {
            std::memcpy(buf_ + bufLen_, data, len);
            bufLen_ += len;
            return;
        }
        flush();
        if (len >= sizeof(buf_)) {
            const auto* p = static_cast<const uint8_t*>(data);
            while (len > 0) {
                size_t chunk = (len > 0x40000000ULL) ? 0x40000000ULL : len;
                CC_SHA256_Update(&ctx_, p, static_cast<CC_LONG>(chunk));
                p += chunk;
                len -= chunk;
            }
        } else {
            std::memcpy(buf_, data, len);
            bufLen_ = len;
        }
    }

    inline void updateU32(uint32_t v) {
        if (bufLen_ + 4 > sizeof(buf_)) flush();
        std::memcpy(buf_ + bufLen_, &v, 4);
        bufLen_ += 4;
    }

    inline void updateU64(uint64_t v) {
        if (bufLen_ + 8 > sizeof(buf_)) flush();
        std::memcpy(buf_ + bufLen_, &v, 8);
        bufLen_ += 8;
    }

    inline void updateF32(float v) {
        if (v == 0.0f) v = 0.0f; // normalize -0.0
        if (bufLen_ + 4 > sizeof(buf_)) flush();
        std::memcpy(buf_ + bufLen_, &v, 4);
        bufLen_ += 4;
    }

    inline void updateF64(double v) {
        if (v == 0.0) v = 0.0; // normalize -0.0
        if (bufLen_ + 8 > sizeof(buf_)) flush();
        std::memcpy(buf_ + bufLen_, &v, 8);
        bufLen_ += 8;
    }

    void finish(uint8_t out[32]) {
        flush();
        CC_SHA256_Final(out, &ctx_);
    }

private:
    CC_SHA256_CTX ctx_{};
    uint8_t buf_[16384];
    size_t bufLen_{0};
};
#else
class SHA256 {
public:
    SHA256() { reset(); }

    void reset() {
        h_[0] = 0x6a09e667u; h_[1] = 0xbb67ae85u;
        h_[2] = 0x3c6ef372u; h_[3] = 0xa54ff53au;
        h_[4] = 0x510e527fu; h_[5] = 0x9b05688cu;
        h_[6] = 0x1f83d9abu; h_[7] = 0x5be0cd19u;
        bitLen_ = 0;
        bufLen_ = 0;
    }

    void update(const void* data, size_t len) {
        const auto* bytes = static_cast<const uint8_t*>(data);
        for (size_t i = 0; i < len; ++i) {
            buf_[bufLen_++] = bytes[i];
            if (bufLen_ == 64) {
                transform(buf_);
                bitLen_ += 512;
                bufLen_ = 0;
            }
        }
    }

    void updateU32(uint32_t v) {
        uint8_t b[4] = {
            static_cast<uint8_t>(v & 0xFFu),
            static_cast<uint8_t>((v >> 8) & 0xFFu),
            static_cast<uint8_t>((v >> 16) & 0xFFu),
            static_cast<uint8_t>((v >> 24) & 0xFFu)
        };
        update(b, 4);
    }

    void updateU64(uint64_t v) {
        uint8_t b[8];
        for (int i = 0; i < 8; ++i) b[i] = static_cast<uint8_t>((v >> (i * 8)) & 0xFFu);
        update(b, 8);
    }

    void updateF32(float v) {
        if (v == 0.0f) v = 0.0f; // normalize -0.0
        uint32_t bits = 0;
        std::memcpy(&bits, &v, 4);
        updateU32(bits);
    }

    void updateF64(double v) {
        if (v == 0.0) v = 0.0; // normalize -0.0
        uint64_t bits = 0;
        std::memcpy(&bits, &v, 8);
        updateU64(bits);
    }

    void finish(uint8_t out[32]) {
        uint64_t totalBits = bitLen_ + static_cast<uint64_t>(bufLen_) * 8;
        buf_[bufLen_++] = 0x80u;
        if (bufLen_ > 56) {
            while (bufLen_ < 64) buf_[bufLen_++] = 0;
            transform(buf_);
            bufLen_ = 0;
        }
        while (bufLen_ < 56) buf_[bufLen_++] = 0;
        for (int i = 7; i >= 0; --i) {
            buf_[bufLen_++] = static_cast<uint8_t>((totalBits >> (i * 8)) & 0xFFu);
        }
        transform(buf_);
        for (int i = 0; i < 8; ++i) {
            out[i * 4 + 0] = static_cast<uint8_t>((h_[i] >> 24) & 0xFFu);
            out[i * 4 + 1] = static_cast<uint8_t>((h_[i] >> 16) & 0xFFu);
            out[i * 4 + 2] = static_cast<uint8_t>((h_[i] >> 8) & 0xFFu);
            out[i * 4 + 3] = static_cast<uint8_t>(h_[i] & 0xFFu);
        }
    }

private:
    static inline uint32_t rotr(uint32_t x, uint32_t n) { return (x >> n) | (x << (32 - n)); }

    void transform(const uint8_t block[64]) {
        static constexpr uint32_t k[64] = {
            0x428a2f98u,0x71374491u,0xb5c0fbcfu,0xe9b5dba5u,0x3956c25bu,0x59f111f1u,0x923f82a4u,0xab1c5ed5u,
            0xd807aa98u,0x12835b01u,0x243185beu,0x550c7dc3u,0x72be5d74u,0x80deb1feu,0x9bdc06a7u,0xc19bf174u,
            0xe49b69c1u,0xefbe4786u,0x0fc19dc6u,0x240ca1ccu,0x2de92c6fu,0x4a7484aau,0x5cb0a9dcu,0x76f988dau,
            0x983e5152u,0xa831c66du,0xb00327c8u,0xbf597fc7u,0xc6e00bf3u,0xd5a79147u,0x06ca6351u,0x14292967u,
            0x27b70a85u,0x2e1b2138u,0x4d2c6dfcu,0x53380d13u,0x650a7354u,0x766a0abbu,0x81c2c92eu,0x92722c85u,
            0xa2bfe8a1u,0xa81a664bu,0xc24b8b70u,0xc76c51a3u,0xd192e819u,0xd6990624u,0xf40e3585u,0x106aa070u,
            0x19a4c116u,0x1e376c08u,0x2748774cu,0x34b0bcb5u,0x391c0cb3u,0x4ed8aa4au,0x5b9cca4fu,0x682e6ff3u,
            0x748f82eeu,0x78a5636fu,0x84c87814u,0x8cc70208u,0x90befffau,0xa4506cebu,0xbef9a3f7u,0xc67178f2u
        };
        uint32_t w[64];
        for (int i = 0; i < 16; ++i) {
            w[i] = (static_cast<uint32_t>(block[i * 4]) << 24) |
                   (static_cast<uint32_t>(block[i * 4 + 1]) << 16) |
                   (static_cast<uint32_t>(block[i * 4 + 2]) << 8) |
                   (static_cast<uint32_t>(block[i * 4 + 3]));
        }
        for (int i = 16; i < 64; ++i) {
            uint32_t s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
            uint32_t s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16] + s0 + w[i - 7] + s1;
        }
        uint32_t a = h_[0], b = h_[1], c = h_[2], d = h_[3];
        uint32_t e = h_[4], f = h_[5], g = h_[6], h = h_[7];
        for (int i = 0; i < 64; ++i) {
            uint32_t S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
            uint32_t ch = (e & f) ^ ((~e) & g);
            uint32_t t1 = h + S1 + ch + k[i] + w[i];
            uint32_t S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
            uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
            uint32_t t2 = S0 + maj;
            h = g; g = f; f = e; e = d + t1;
            d = c; c = b; b = a; a = t1 + t2;
        }
        h_[0] += a; h_[1] += b; h_[2] += c; h_[3] += d;
        h_[4] += e; h_[5] += f; h_[6] += g; h_[7] += h;
    }

    uint32_t h_[8]{};
    uint64_t bitLen_{0};
    uint8_t buf_[64]{};
    size_t bufLen_{0};
};
#endif

} // namespace pg
