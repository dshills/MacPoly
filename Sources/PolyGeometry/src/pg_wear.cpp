#include "pg_bake_internal.hpp"
#include <cstring>
#include <memory>

using namespace pg;
using namespace pg::bake;

namespace {

/// Surfaces count as a worn edge once they turn away by this much. Lower values wear the facets of round shapes.
constexpr double kEdgeCosine = 0.8191520442889918;   // 35 degrees
constexpr double kEdgeAngle = 0.6108652381980153;
constexpr double kOppositeCosine = -0.9961946980917455; // 175 degrees: the far side of a plate

struct NormalCone {
    PGVec3d axis{0, 0, 0};
    double halfAngle{0};
};

double angleBetween(const PGVec3d& a, const PGVec3d& b) { return std::acos(std::clamp(dot(a, b), -1.0, 1.0)); }

inline double smoothstep(double a, double b, double x) {
    const double t = std::clamp((x - a) / (b - a), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

inline double lattice(int64_t x, int64_t y, int64_t z, uint32_t seed) {
    uint32_t h = static_cast<uint32_t>(x) * 374761393u + static_cast<uint32_t>(y) * 668265263u
        + static_cast<uint32_t>(z) * 2147483647u + seed * 1274126177u;
    h = (h ^ (h >> 15u)) * 2246822519u;
    h = (h ^ (h >> 13u)) * 3266489917u;
    h ^= h >> 16u;
    return static_cast<double>(h) * 2.3283064365386963e-10;
}

double valueNoise(PGVec3d p, uint32_t seed) {
    // Beyond this the lattice has no fraction left, and the conversion below must stay in range.
    constexpr double limit = 4.0e15;
    p = {std::clamp(p.x, -limit, limit), std::clamp(p.y, -limit, limit), std::clamp(p.z, -limit, limit)};
    const double fx = std::floor(p.x), fy = std::floor(p.y), fz = std::floor(p.z);
    const auto x = static_cast<int64_t>(fx), y = static_cast<int64_t>(fy), z = static_cast<int64_t>(fz);
    auto ease = [](double t) { return t * t * t * (t * (t * 6 - 15) + 10); };
    const double u = ease(p.x - fx), v = ease(p.y - fy), w = ease(p.z - fz);
    auto mix = [](double a, double b, double t) { return a + (b - a) * t; };
    auto row = [&](int64_t j, int64_t k) { return mix(lattice(x, j, k, seed), lattice(x + 1, j, k, seed), u); };
    return mix(mix(row(y, z), row(y + 1, z), v), mix(row(y, z + 1), row(y + 1, z + 1), v), w);
}

/// Fractal noise spread over 0...1. The rotation between octaves hides the lattice.
double breakupNoise(PGVec3d p, uint32_t seed, int octaves) {
    double sum = 0, weight = 0.5, total = 0;
    for (int i = 0; i < octaves; ++i) {
        sum += weight * valueNoise(p, seed + static_cast<uint32_t>(i) * 101u);
        total += weight;
        weight *= 0.55;
        p = {2.03 * (0.36 * p.x + 0.48 * p.y - 0.8 * p.z) + 17.3,
             2.03 * (-0.8 * p.x + 0.6 * p.y) + 5.1,
             2.03 * (0.48 * p.x + 0.64 * p.y + 0.6 * p.z) + 31.7};
    }
    return std::clamp((sum / total - 0.5) * 2.0 + 0.5, 0.0, 1.0);
}

double radicalInverse3(uint32_t i) {
    double f = 1.0, r = 0.0;
    for (; i > 0; i /= 3) { f /= 3.0; r += f * (i % 3); }
    return r;
}

struct WearTriangle {
    uint32_t corner[3];
    uint32_t slot;
    PGVec3d position[3];
    PGVec3d normal[3];
    PGVec3d face;
    Vec2d uv[3];
    double area;
    double mapArea2; // Signed, doubled.
};

} // namespace

struct PGWearSessionOpaque {
    PGWearSettings settings{};
    std::vector<PGVec3d> points;
    std::vector<WearTriangle> triangles;
    BakeBVH bvh;
    std::vector<NormalCone> cones;
    std::vector<std::array<double, 4>> rays; // Local direction and reach.
    double epsilon{1e-9};

    /// Bounds the directions that a node's faces point in, so flat areas are skipped at once.
    void buildCones() {
        const auto& nodes = bvh.nodes();
        const auto& tris = bvh.triangles();
        cones.resize(nodes.size());
        auto merge = [](const NormalCone& a, const NormalCone& b) {
            NormalCone c;
            c.axis = normalize(add(a.axis, b.axis));
            if (lengthSq(c.axis) < 0.5) return NormalCone{a.axis, kTwoPi};
            c.halfAngle = std::max(angleBetween(c.axis, a.axis) + a.halfAngle, angleBetween(c.axis, b.axis) + b.halfAngle);
            return c;
        };
        // Children always follow their parent.
        for (size_t n = nodes.size(); n-- > 0;) {
            if (nodes[n].isLeaf()) {
                NormalCone c{tris[nodes[n].first].faceNormal, 0};
                for (uint32_t i = 1; i < nodes[n].count; ++i) c = merge(c, {tris[nodes[n].first + i].faceNormal, 0});
                cones[n] = c;
            } else {
                cones[n] = merge(cones[nodes[n].left], cones[nodes[n].right]);
            }
        }
    }

    /// Distance along the surface to the nearest place where it turns away convexly, up to `reach`.
    /// It measures to where the two planes meet, so a sharp edge, a chamfer and a small rounding all count,
    /// whether or not their faces share vertices. The gap between two parts does not.
    double distanceToConvexTurn(const PGVec3d& p, const PGVec3d& n, double reach) const {
        const auto& nodes = bvh.nodes();
        const auto& tris = bvh.triangles();
        const auto& verts = bvh.positions();
        double best = reach;
        uint32_t stack[128];
        int sp = 0;
        stack[sp++] = 0;
        while (sp > 0) {
            const uint32_t ni = stack[--sp];
            const auto& node = nodes[ni];
            if (pointToAABBDistSq(p, node.bounds) >= best * best) continue;
            if (angleBetween(n, cones[ni].axis) + cones[ni].halfAngle < kEdgeAngle) continue;
            if (!node.isLeaf()) {
                if (sp + 2 > 128) continue;
                const bool leftFirst = pointToAABBDistSq(p, nodes[node.left].bounds) <= pointToAABBDistSq(p, nodes[node.right].bounds);
                stack[sp++] = leftFirst ? node.right : node.left;
                stack[sp++] = leftFirst ? node.left : node.right;
                continue;
            }
            for (uint32_t i = node.first; i < node.first + node.count; ++i) {
                const auto& tri = tris[i];
                const double c = dot(n, tri.faceNormal);
                if (c > kEdgeCosine || c < kOppositeCosine) continue;
                double u = 0, v = 0;
                PGVec3d q{};
                double d = std::sqrt(closestPointOnTriBary(p, verts[tri.v[0]], verts[tri.v[1]], verts[tri.v[2]], u, v, q));
                if (d >= best) continue;
                const PGVec3d pq = sub(q, p);
                const double below = dot(pq, tri.faceNormal);
                // Convex means that each point lies behind the plane of the other.
                if (dot(pq, n) > epsilon || below < -epsilon) continue;
                d = std::max(d, below / std::sqrt(1.0 - c * c));
                if (d >= best) continue;
                // The straight way between them has to stay inside the solid.
                const PGVec3d inset = mul(normalize(add(n, tri.faceNormal)), -(reach * 1e-3 + epsilon));
                const double length = std::sqrt(lengthSq(pq));
                if (length > epsilon && bvh.raycastAny(add(p, inset), mul(pq, 1.0 / length), length)) continue;
                best = d;
            }
        }
        return best;
    }

    double enclosure(const PGVec3d& p, const PGVec3d& n, double rotation) const {
        const PGVec3d up = std::abs(n.y) < 0.99 ? PGVec3d{0, 1, 0} : PGVec3d{1, 0, 0};
        const PGVec3d tangent = normalize(cross(up, n)), bitangent = cross(n, tangent);
        const PGVec3d origin = add(p, mul(n, settings.dirtWidth * 1e-3 + epsilon));
        const double c = std::cos(kTwoPi * rotation), s = std::sin(kTwoPi * rotation);
        uint32_t blocked = 0;
        for (const auto& ray : rays) {
            const double x = ray[0] * c - ray[1] * s, y = ray[0] * s + ray[1] * c;
            const PGVec3d direction = add(add(mul(tangent, x), mul(bitangent, y)), mul(n, ray[2]));
            if (bvh.raycastAny(origin, direction, ray[3])) ++blocked;
        }
        return static_cast<double>(blocked) / static_cast<double>(rays.size());
    }

    void masks(PGWearTexel& texel, const PGVec3d& p, const PGVec3d& face, double texelSize, double rotation) const {
        const auto& s = settings;
        if (s.edgeWidth > 0) {
            // At least a texel of blur keeps chips from turning into stairs.
            const double soft = std::clamp(texelSize / s.edgeWidth, 0.12, 1.0);
            const double reach = s.edgeWidth * (1.0 + soft * 0.5);
            const double d = distanceToConvexTurn(p, face, reach);
            if (d < reach) {
                double level = 1.0;
                if (s.edgeBreakup > 0) {
                    // Patches decide which stretches of an edge are worn, chips shape the border.
                    // Both only take away, so the chosen width stays the limit.
                    const double patches = smoothstep(0.25, 0.75, 0.6 * breakupNoise(mul(p, 1.0 / (s.edgeWidth * 9.0)), s.seed, 2)
                        + 0.4 * breakupNoise(mul(p, 1.0 / (s.edgeWidth * 2.5)), s.seed + 409u, 3));
                    const double chips = breakupNoise(mul(p, 1.0 / (s.edgeWidth * 0.7)), s.seed + 977u, 4);
                    level = std::min(1.0, 1.0 + s.edgeBreakup * (0.35 - 1.25 * patches - 0.75 * chips));
                }
                level -= d / s.edgeWidth;
                texel.edge = static_cast<float>(smoothstep(-0.5 * soft, 0.5 * soft, level));
            }
        }
        if (s.dirtWidth > 0) {
            // A surface that meets one wall sees half of its sky blocked right at the seam.
            // The root spreads dirt over the width instead of leaving a thin line.
            double level = std::sqrt(std::min(1.0, 2.0 * enclosure(p, face, rotation)));
            if (level > 0 && s.dirtBreakup > 0) {
                const double blotches = 0.6 * breakupNoise(mul(p, 1.0 / (s.dirtWidth * 1.2)), s.seed + 4211u, 3)
                    + 0.4 * breakupNoise(mul(p, 1.0 / (s.dirtWidth * 0.2)), s.seed + 5881u, 3);
                level -= s.dirtBreakup * blotches * 1.3 * (1.0 - level);
            }
            texel.dirt = static_cast<float>(smoothstep(0.05, 0.9, level));
        }
    }
};

PGStatus pg_wear_begin(PGMeshRef mesh, const PGWearSettings* settings, PGWearSessionRef* outSession) {
    if (outSession) *outSession = nullptr;
    if (!mesh || !settings || !outSession || mesh->faces.empty()) return PG_ERR_INVALID_ARGUMENT;
    const auto& s = *settings;
    auto unit = [](double v) { return std::isfinite(v) && v >= 0 && v <= 1; };
    if (!std::isfinite(s.edgeWidth) || !std::isfinite(s.dirtWidth) || s.edgeWidth < 0 || s.dirtWidth < 0 ||
        !unit(s.edgeBreakup) || !unit(s.dirtBreakup) || s.dirtSamples < 4 || s.dirtSamples > 256) return PG_ERR_INVALID_ARGUMENT;
    PGDisplayMeshRef display = nullptr;
    try {
        display = pg_mesh_triangulate_display(mesh, nullptr);
        if (!display) return PG_ERR_DEGENERATE_GEOMETRY;
        struct Guard { PGDisplayMeshRef ref; ~Guard() { pg_display_mesh_release(ref); } } guard{display};
        auto session = std::make_unique<PGWearSessionOpaque>();
        session->settings = s;
        const auto& vertices = display->vertices;
        AABB3d bounds;
        session->points.reserve(vertices.size());
        for (const auto& v : vertices) {
            const PGVec3d p = toVec3d(v.position);
            if (!isFinite(p)) return PG_ERR_DEGENERATE_GEOMETRY;
            session->points.push_back(p);
            bounds.expand(p);
        }
        // Positions are single precision, so the tolerance follows their size.
        const double extent = std::max({std::abs(bounds.min.x), std::abs(bounds.min.y), std::abs(bounds.min.z),
                                        std::abs(bounds.max.x), std::abs(bounds.max.y), std::abs(bounds.max.z)});
        session->epsilon = std::max(1e-12, extent * 5e-7);
        std::vector<HighTri> tris;
        for (size_t i = 0; i + 2 < display->indices.size(); i += 3) {
            WearTriangle t{};
            HighTri h{};
            for (int k = 0; k < 3; ++k) {
                const uint32_t index = display->indices[i + k];
                const auto& v = vertices[index];
                t.corner[k] = h.v[k] = index;
                t.position[k] = session->points[index];
                t.normal[k] = toVec3d(v.normal);
                t.uv[k] = {static_cast<double>(v.uv.x), static_cast<double>(v.uv.y)};
                h.bounds.expand(t.position[k]);
            }
            t.slot = vertices[t.corner[0]].materialSlot;
            const PGVec3d n = cross(sub(t.position[1], t.position[0]), sub(t.position[2], t.position[0]));
            t.area = 0.5 * std::sqrt(lengthSq(n));
            t.face = normalize(n);
            if (!(t.area > 0) || lengthSq(t.face) < 0.5) continue;
            t.mapArea2 = (t.uv[1].x - t.uv[0].x) * (t.uv[2].y - t.uv[0].y) - (t.uv[1].y - t.uv[0].y) * (t.uv[2].x - t.uv[0].x);
            h.faceNormal = t.face;
            h.centroid = mul(add(add(t.position[0], t.position[1]), t.position[2]), 1.0 / 3.0);
            session->triangles.push_back(t);
            tris.push_back(h);
        }
        if (tris.empty()) return PG_ERR_DEGENERATE_GEOMETRY;
        session->bvh.build(session->points, std::move(tris));
        session->buildCones();
        for (uint32_t i = 0; i < s.dirtSamples; ++i) {
            const double u = (i + 0.5) / s.dirtSamples, phi = kTwoPi * radicalInverseVdC(i), r = std::sqrt(u);
            // Shorter rays count nearer walls more, which fades dirt out over its width.
            session->rays.push_back({r * std::cos(phi), r * std::sin(phi), std::sqrt(std::max(0.0, 1.0 - u)),
                                     s.dirtWidth * std::max(0.02, radicalInverse3(i + 1))});
        }
        *outSession = session.release();
        return PG_OK;
    } catch (const std::bad_alloc&) {
        return PG_ERR_OUT_OF_MEMORY;
    } catch (...) {
        return PG_ERR_DEGENERATE_GEOMETRY;
    }
}

void pg_wear_end(PGWearSessionRef session) { delete session; }

PGStatus pg_wear_layout(PGWearSessionRef session, uint32_t slot, PGWearLayout* out) {
    if (!session || !out) return PG_ERR_INVALID_ARGUMENT;
    *out = {};
    for (const auto& t : session->triangles) {
        if (slot != UINT32_MAX && t.slot != slot) continue;
        ++out->triangles;
        out->surfaceArea += t.area;
        const double area = 0.5 * std::abs(t.mapArea2);
        if (!std::isfinite(area) || area <= 1e-12) { ++out->collapsedTriangles; out->collapsedArea += t.area; continue; }
        out->mapArea += area;
        constexpr double tolerance = 1e-4;
        for (const auto& uv : t.uv) {
            if (uv.x < -tolerance || uv.y < -tolerance || uv.x > 1 + tolerance || uv.y > 1 + tolerance) {
                ++out->outsideTriangles;
                out->outsideArea += t.area;
                break;
            }
        }
    }
    return PG_OK;
}

PGStatus pg_wear_rows(PGWearSessionRef session, uint32_t slot, uint32_t width, uint32_t height,
                      uint32_t firstRow, uint32_t rowCount, bool masks, PGWearTexel* out, PGBakeCoverage* coverage) {
    if (!session || !out || width == 0 || height == 0 || width > 8192 || height > 8192 ||
        firstRow >= height || rowCount == 0 || rowCount > height - firstRow) return PG_ERR_INVALID_ARGUMENT;
    try {
        const size_t count = static_cast<size_t>(width) * rowCount;
        std::vector<uint32_t> owner(count, UINT32_MAX);
        std::vector<uint8_t> interior(count, 0);
        PGBakeCoverage stats{};
        double surface = 0, map = 0;
        const int lastRow = static_cast<int>(firstRow + rowCount) - 1;
        auto weights = [&](const WearTriangle& t, uint32_t x, uint32_t y, double w[3]) {
            const double px = (x + 0.5) / width, py = (y + 0.5) / height;
            for (int k = 0; k < 3; ++k) {
                const Vec2d &a = t.uv[(k + 1) % 3], &b = t.uv[(k + 2) % 3];
                w[k] = ((b.x - a.x) * (py - a.y) - (b.y - a.y) * (px - a.x)) / t.mapArea2;
            }
            return std::min({w[0], w[1], w[2]});
        };
        for (uint32_t ti = 0; ti < session->triangles.size(); ++ti) {
            const auto& t = session->triangles[ti];
            if (slot != UINT32_MAX && t.slot != slot) continue;
            if (!std::isfinite(t.mapArea2) || std::abs(t.mapArea2) <= 2e-12) { if (firstRow == 0) ++stats.degenerateTriangles; continue; }
            surface += t.area;
            map += 0.5 * std::abs(t.mapArea2);
            const double x0 = std::clamp(std::min({t.uv[0].x, t.uv[1].x, t.uv[2].x}), 0.0, 1.0);
            const double x1 = std::clamp(std::max({t.uv[0].x, t.uv[1].x, t.uv[2].x}), 0.0, 1.0);
            const double y0 = std::clamp(std::min({t.uv[0].y, t.uv[1].y, t.uv[2].y}), 0.0, 1.0);
            const double y1 = std::clamp(std::max({t.uv[0].y, t.uv[1].y, t.uv[2].y}), 0.0, 1.0);
            const int top = std::max(static_cast<int>(firstRow), static_cast<int>(y0 * height) - 1);
            const int bottom = std::min(lastRow, static_cast<int>(y1 * height) + 1);
            const int left = std::max(0, static_cast<int>(x0 * width) - 1);
            const int right = std::min(static_cast<int>(width) - 1, static_cast<int>(x1 * width) + 1);
            for (int y = top; y <= bottom; ++y) {
                for (int x = left; x <= right; ++x) {
                    double w[3];
                    const double least = weights(t, static_cast<uint32_t>(x), static_cast<uint32_t>(y), w);
                    if (least < -1e-9) continue;
                    const size_t i = static_cast<size_t>(y - static_cast<int>(firstRow)) * width + static_cast<size_t>(x);
                    const bool inside = least > 1e-9;
                    // The first triangle owns a texel. Shared borders are not an overlap.
                    if (owner[i] != UINT32_MAX) {
                        if (inside && interior[i] == 1) { ++stats.overlappingPixels; interior[i] = 2; }
                        continue;
                    }
                    owner[i] = ti;
                    interior[i] = inside ? 1 : 0;
                    ++stats.coveredPixels;
                }
            }
        }
        const double texelSize = map > 0 ? std::sqrt(surface / map) / std::max(width, height) : 0;
        auto evaluate = [&](uint32_t begin, uint32_t end) {
            for (uint32_t i = begin; i < end; ++i) {
                PGWearTexel& texel = out[i];
                texel = {};
                texel.corner[0] = texel.corner[1] = texel.corner[2] = UINT32_MAX;
                if (owner[i] == UINT32_MAX) continue;
                const auto& t = session->triangles[owner[i]];
                const uint32_t x = i % width, y = firstRow + i / width;
                double w[3];
                weights(t, x, y, w);
                double sum = 0;
                for (double& v : w) { v = std::max(0.0, v); sum += v; }
                PGVec3d p{0, 0, 0}, n{0, 0, 0};
                for (int k = 0; k < 3; ++k) {
                    w[k] /= sum;
                    p = add(p, mul(t.position[k], w[k]));
                    n = add(n, mul(t.normal[k], w[k]));
                    texel.corner[k] = t.corner[k];
                    texel.weight[k] = static_cast<float>(w[k]);
                }
                n = normalize(n);
                if (lengthSq(n) < 0.5) n = t.face;
                texel.position = {static_cast<float>(p.x), static_cast<float>(p.y), static_cast<float>(p.z)};
                texel.normal = {static_cast<float>(n.x), static_cast<float>(n.y), static_cast<float>(n.z)};
                if (masks) session->masks(texel, p, t.face, texelSize, pixelHash01(x, y));
            }
        };
        runGeometryRanges<64>(static_cast<uint32_t>(count), 4096, evaluate);
        if (coverage) *coverage = stats;
        return PG_OK;
    } catch (const std::bad_alloc&) {
        return PG_ERR_OUT_OF_MEMORY;
    } catch (...) {
        return PG_ERR_DEGENERATE_GEOMETRY;
    }
}

void pg_dilate_islands(uint8_t* rgba8, uint8_t* covered, uint32_t width, uint32_t height, uint32_t steps) {
    if (!rgba8 || !covered || width == 0 || height == 0) return;
    try { dilateIslands(rgba8, covered, width, height, std::min(steps, 64u)); } catch (...) {}
}

PGStatus pg_wear_fingerprint(PGMeshRef mesh, uint64_t outHash[2]) {
    if (!mesh || !outHash) return PG_ERR_INVALID_ARGUMENT;
    try {
        PGDisplayMeshRef display = pg_mesh_triangulate_display(mesh, nullptr);
        if (!display) return PG_ERR_DEGENERATE_GEOMETRY;
        struct Guard { PGDisplayMeshRef ref; ~Guard() { pg_display_mesh_release(ref); } } guard{display};
        uint64_t a = 14695981039346656037ull, b = 1099511628211ull;
        auto feed = [&](uint32_t word) {
            a = (a ^ word) * 1099511628211ull;
            a ^= a >> 29;
            b = (b + word) * 0x9E3779B97F4A7C15ull;
            b ^= b >> 32;
        };
        // Adding zero turns -0 into +0, which look the same.
        auto number = [&](float v) { v += 0.0f; uint32_t bits; std::memcpy(&bits, &v, 4); feed(bits); };
        for (uint32_t index : display->indices) {
            const auto& v = display->vertices[index];
            number(v.position.x); number(v.position.y); number(v.position.z);
            number(v.uv.x); number(v.uv.y);
            feed(v.materialSlot);
        }
        outHash[0] = a;
        outHash[1] = b;
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}
