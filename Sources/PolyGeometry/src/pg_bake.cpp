#include "pg_mesh_internal.hpp"
#include <cmath>
#include <cstdint>
#include <limits>
#include <mutex>
#include <numeric>
#include <stdexcept>
#include <vector>

using namespace pg;

namespace {

inline uint8_t toByte(double v) {
    double c = std::clamp(v, 0.0, 1.0);
    return static_cast<uint8_t>(std::lround(c * 255.0));
}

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

double pointToAABBDistSq(const PGVec3d& p, const AABB3d& b) {
    double dx = (p.x < b.min.x) ? (b.min.x - p.x) : ((p.x > b.max.x) ? (p.x - b.max.x) : 0.0);
    double dy = (p.y < b.min.y) ? (b.min.y - p.y) : ((p.y > b.max.y) ? (p.y - b.max.y) : 0.0);
    double dz = (p.z < b.min.z) ? (b.min.z - p.z) : ((p.z > b.max.z) ? (p.z - b.max.z) : 0.0);
    return dx * dx + dy * dy + dz * dz;
}

double closestPointOnTriBary(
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

} // namespace

// ============================================================================
// C API: pg_bake_high_to_low
// ============================================================================

PGStatus pg_bake_high_to_low(
    PGMeshRef lowPolyMesh,
    PGMeshRef highPolyMesh,
    PGMat4d highToLowTransform,
    PGBakeMapType mapType,
    uint32_t width,
    uint32_t height,
    double cageDistance,
    uint32_t aoSampleCount,
    uint32_t marginPixels,
    PGByteBuffer* outRGBA8,
    PGDiagnosticList* outDiagnostics
) {
    return pg_bake_udim(lowPolyMesh, highPolyMesh, highToLowTransform, mapType, width, height,
                        cageDistance, aoSampleCount, marginPixels, 1001, nullptr, true, nullptr,
                        outRGBA8, outDiagnostics);
}

PGStatus pg_bake_udim(
    PGMeshRef lowPolyMesh,
    PGMeshRef highPolyMesh,
    PGMat4d highToLowTransform,
    PGBakeMapType mapType,
    uint32_t width,
    uint32_t height,
    double cageDistance,
    uint32_t aoSampleCount,
    uint32_t marginPixels,
    uint32_t tile,
    PGMeshRef cage,
    bool closestFallback,
    PGBakeCoverage* coverage,
    PGByteBuffer* outRGBA8,
    PGDiagnosticList* outDiagnostics
) {
    PGBakeCoverage stats{};
    if (coverage) *coverage = stats;
    if (outRGBA8) {
        outRGBA8->data = nullptr;
        outRGBA8->size = 0;
    }
    if (!lowPolyMesh || !highPolyMesh || !outRGBA8 ||
        lowPolyMesh->faces.empty() || highPolyMesh->faces.empty()) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Invalid or empty mesh/output buffer for baking");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    if (tile < 1001 || tile > 2000 || width == 0 || height == 0 || width > 8192 || height > 8192) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Invalid bake texture dimensions");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    if (!isFinite(highToLowTransform) || !isFinite(cageDistance) || cageDistance <= 1e-7) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Invalid transform or cageDistance");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    double det3 = mat4Det3(highToLowTransform);
    double normMat[9];
    if (std::abs(det3) < 1e-12 || !mat4NormalMatrix(highToLowTransform, normMat)) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Singular highToLowTransform");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        // 1. Triangulate low-poly mesh for display (positions, normals, parity tangents, UVs)
        PGDisplayMeshRef lowDM = pg_mesh_triangulate_display(lowPolyMesh, outDiagnostics);
        if (!lowDM) return PG_ERR_DEGENERATE_GEOMETRY;
        struct DisplayGuard {
            PGDisplayMeshRef ptr;
            ~DisplayGuard() { pg_display_mesh_release(ptr); }
        } dmGuard{lowDM};

        const double offsetU = (tile - 1001) % 10;
        const double offsetV = (tile - 1001) / 10;
        std::vector<PGVec3d> cagePoints;
        if (cage) {
            auto rejectCage = [&] {
                DiagBuilder db;
                db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Cage topology must match target face order and vertex IDs");
                db.flush(outDiagnostics);
                return PG_ERR_INVALID_ARGUMENT;
            };
            if (cage->faces.size() != lowPolyMesh->faces.size() ||
                cage->vertices.size() != lowPolyMesh->vertices.size() ||
                cage->corners.size() != lowPolyMesh->corners.size()) return rejectCage();
            for (size_t i = 0; i < cage->faces.size(); ++i)
                if (cage->faces[i].cornerCount != lowPolyMesh->faces[i].cornerCount ||
                    cage->faces[i].cornerStart != lowPolyMesh->faces[i].cornerStart) return rejectCage();
            for (size_t i = 0; i < cage->corners.size(); ++i) {
                const auto id = cage->corners[i].vertexID;
                const auto vi = cage->vertIndex.find(id);
                if (id != lowPolyMesh->corners[i].vertexID || vi == cage->vertIndex.end()) return rejectCage();
                cagePoints.push_back(cage->vertices[vi->second].position);
            }
        }

        // 2. Transform high-poly mesh into low-poly local space, compute smooth normals & vertex curvature
        const size_t hVertCount = highPolyMesh->vertices.size();
        std::vector<PGVec3d> highPos(hVertCount);
        for (size_t i = 0; i < hVertCount; ++i) {
            highPos[i] = mat4TransformPoint(highToLowTransform, highPolyMesh->vertices[i].position);
        }

        bool flipWinding = (det3 < 0.0);
        std::vector<PGVec3d> highRawNormals = computeVertexNormals(*highPolyMesh);
        std::vector<PGVec3d> highNormals(hVertCount, {0.0, 1.0, 0.0});
        for (size_t i = 0; i < hVertCount; ++i) {
            PGVec3d tn = applyMat3RowMajor(normMat, highRawNormals[i]);
            // Inverse transpose already preserves the outward normal under reflection.
            PGVec3d nn = normalize(tn);
            if (lengthSq(nn) > 0.5) highNormals[i] = nn;
        }

        // Compute per-vertex mean curvature H_v = avg(dot(n_u - n_v, p_u - p_v) / |p_u - p_v|^2)
        std::vector<double> highCurvature(hVertCount, 0.0);
        if (mapType == PG_BAKE_CURVATURE) {
            std::vector<std::vector<uint32_t>> adj(hVertCount);
            for (const auto& e : highPolyMesh->edges) {
                auto it0 = highPolyMesh->vertIndex.find(e.v0);
                auto it1 = highPolyMesh->vertIndex.find(e.v1);
                if (it0 == highPolyMesh->vertIndex.end() || it1 == highPolyMesh->vertIndex.end()) continue;
                adj[it0->second].push_back(it1->second);
                adj[it1->second].push_back(it0->second);
            }
            for (size_t vi = 0; vi < hVertCount; ++vi) {
                if (adj[vi].empty()) continue;
                double sumK = 0.0;
                int countK = 0;
                for (uint32_t nb : adj[vi]) {
                    PGVec3d dp = sub(highPos[nb], highPos[vi]);
                    double d2 = lengthSq(dp);
                    if (d2 <= 1e-14) continue;
                    PGVec3d dn = sub(highNormals[nb], highNormals[vi]);
                    sumK += dot(dn, dp) / d2;
                    ++countK;
                }
                if (countK > 0) highCurvature[vi] = sumK / static_cast<double>(countK);
            }
        }

        // Build high-poly triangle list & BVH
        std::vector<HighTri> highTris;
        highTris.reserve(highPolyMesh->faces.size() * 2);
        std::vector<PGVec3d> fPts;
        std::vector<uint32_t> fVIdx;
        std::vector<std::array<uint32_t, 3>> lTris;

        for (const auto& f : highPolyMesh->faces) {
            if (f.cornerCount < 3 || static_cast<size_t>(f.cornerStart) + f.cornerCount > highPolyMesh->corners.size()) continue;
            fPts.resize(f.cornerCount);
            fVIdx.resize(f.cornerCount);
            bool ok = true;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                auto vit = highPolyMesh->vertIndex.find(highPolyMesh->corners[f.cornerStart + k].vertexID);
                if (vit == highPolyMesh->vertIndex.end()) { ok = false; break; }
                fVIdx[k] = vit->second;
                fPts[k] = highPos[vit->second];
            }
            if (!ok) continue;
            PGVec3d fn = computeNewellNormal(fPts);
            if (lengthSq(fn) < 0.5) continue;
            triangulateFaceLocal(fPts, fn, lTris);
            for (const auto& lt : lTris) {
                uint32_t i0 = fVIdx[lt[0]], i1 = fVIdx[lt[1]], i2 = fVIdx[lt[2]];
                if (flipWinding) std::swap(i1, i2);
                const auto& p0 = highPos[i0];
                const auto& p1 = highPos[i1];
                const auto& p2 = highPos[i2];
                PGVec3d tn = normalize(cross(sub(p1, p0), sub(p2, p0)));
                if (lengthSq(tn) < 0.5) continue;
                HighTri ht{};
                ht.v[0] = i0; ht.v[1] = i1; ht.v[2] = i2;
                ht.faceNormal = flipWinding ? neg(tn) : tn;
                ht.bounds.expand(p0); ht.bounds.expand(p1); ht.bounds.expand(p2);
                ht.centroid = mul(add(add(p0, p1), p2), 1.0 / 3.0);
                highTris.push_back(ht);
            }
        }

        if (highTris.empty()) {
            DiagBuilder db;
            db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, 0, "High-poly mesh has no valid triangles");
            db.flush(outDiagnostics);
            return PG_ERR_DEGENERATE_GEOMETRY;
        }

        BakeBVH bvh;
        bvh.build(highPos, std::move(highTris));
        const auto& bvhTris = bvh.triangles();

        // 3. Allocate RGBA8 target buffer and initialize neutral background
        const size_t pixelCount = static_cast<size_t>(width) * height;
        std::vector<uint8_t> pixels(pixelCount * 4u);
        std::vector<uint8_t> covered(pixelCount, 0);

        uint8_t bgR = 128, bgG = 128, bgB = 128;
        if (mapType == PG_BAKE_TANGENT_NORMAL) { bgR = 128; bgG = 128; bgB = 255; }
        else if (mapType == PG_BAKE_AMBIENT_OCCLUSION) { bgR = 255; bgG = 255; bgB = 255; }
        for (size_t i = 0; i < pixelCount; ++i) {
            pixels[i * 4 + 0] = bgR;
            pixels[i * 4 + 1] = bgG;
            pixels[i * 4 + 2] = bgB;
            pixels[i * 4 + 3] = 255;
        }

        // Precompute AO Hammersley sample table
        const uint32_t aoSamples = std::clamp(aoSampleCount == 0 ? 32u : aoSampleCount, 4u, 256u);
        std::vector<std::pair<double, double>> hammersley(aoSamples);
        for (uint32_t s = 0; s < aoSamples; ++s) {
            double u1 = (static_cast<double>(s) + 0.5) / static_cast<double>(aoSamples);
            double u2 = radicalInverseVdC(s);
            hammersley[s] = {u1, u2};
        }

        // 4. Rasterize every low-poly UV triangle
        const auto& dVerts = lowDM->vertices;
        const auto& dIndices = lowDM->indices;
        const double invW = 1.0 / static_cast<double>(width);
        const double invH = 1.0 / static_cast<double>(height);
        const double aoEps = std::max(1e-5, cageDistance * 1e-4);

        auto edgeFn = [](const Vec2d& a, const Vec2d& b, const Vec2d& p) {
            return (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x);
        };

        if (cage && !dIndices.empty() && *std::max_element(dIndices.begin(), dIndices.end()) >= cagePoints.size())
            throw std::out_of_range("Cage has fewer corners than the target");

        // A texel depends only on its own rays and on earlier triangles that cover it. Bands of rows are
        // therefore independent, and visiting triangles in order within each keeps the result identical.
        std::mutex statsMutex;
        auto bakeRows = [&](uint32_t firstRow, uint32_t endRow) {
            PGBakeCoverage band{};
            for (size_t ti = 0; ti + 2 < dIndices.size(); ti += 3) {
                const PGDisplayVertex& dv0 = dVerts[dIndices[ti + 0]];
                const PGDisplayVertex& dv1 = dVerts[dIndices[ti + 1]];
                const PGDisplayVertex& dv2 = dVerts[dIndices[ti + 2]];

                Vec2d uv0{static_cast<double>(dv0.uv.x), static_cast<double>(dv0.uv.y)};
                Vec2d uv1{static_cast<double>(dv1.uv.x), static_cast<double>(dv1.uv.y)};
                Vec2d uv2{static_cast<double>(dv2.uv.x), static_cast<double>(dv2.uv.y)};

                for (auto* uv : {&uv0, &uv1, &uv2}) {
                    uv->x -= offsetU;
                    uv->y -= offsetV;
                }
                double area2 = edgeFn(uv0, uv1, uv2);
                if (!std::isfinite(area2) || std::abs(area2) <= 1e-12) { if (firstRow == 0) ++band.degenerateTriangles; continue; }
                double invArea = 1.0 / area2;

                double minU = std::min({uv0.x, uv1.x, uv2.x});
                double maxU = std::max({uv0.x, uv1.x, uv2.x});
                double minV = std::min({uv0.y, uv1.y, uv2.y});
                double maxV = std::max({uv0.y, uv1.y, uv2.y});

                if (minU > 1 || maxU < 0 || minV > 1 || maxV < 0) continue;
                minU = std::max(0., minU); maxU = std::min(1., maxU);
                minV = std::max(0., minV); maxV = std::min(1., maxV);
                int x0 = std::max(0, static_cast<int>(std::floor(minU * width)) - 1);
                int x1 = std::min(static_cast<int>(width) - 1, static_cast<int>(std::ceil(maxU * width)) + 1);
                int y0 = std::max(static_cast<int>(firstRow), static_cast<int>(std::floor(minV * height)) - 1);
                int y1 = std::min(static_cast<int>(endRow) - 1, static_cast<int>(std::ceil(maxV * height)) + 1);
                if (x0 > x1 || y0 > y1) continue;

                PGVec3d p0 = toVec3d(dv0.position), p1 = toVec3d(dv1.position), p2 = toVec3d(dv2.position);
                PGVec3d n0 = toVec3d(dv0.normal),   n1 = toVec3d(dv1.normal),   n2 = toVec3d(dv2.normal);
                PGVec3d t0{dv0.tangent.x, dv0.tangent.y, dv0.tangent.z};
                PGVec3d t1{dv1.tangent.x, dv1.tangent.y, dv1.tangent.z};
                PGVec3d t2{dv2.tangent.x, dv2.tangent.y, dv2.tangent.z};
                double par0 = dv0.tangent.w, par1 = dv1.tangent.w, par2 = dv2.tangent.w;

                for (int py = y0; py <= y1; ++py) {
                    double cv = (static_cast<double>(py) + 0.5) * invH;
                    for (int px = x0; px <= x1; ++px) {
                        double cu = (static_cast<double>(px) + 0.5) * invW;
                        Vec2d q{cu, cv};

                        double w0 = edgeFn(uv1, uv2, q) * invArea;
                        double w1 = edgeFn(uv2, uv0, q) * invArea;
                        double w2 = edgeFn(uv0, uv1, q) * invArea;
                        if (w0 < -1e-9 || w1 < -1e-9 || w2 < -1e-9) continue;
                        const size_t idx = static_cast<size_t>(py) * width + static_cast<size_t>(px);
                        const bool interior = std::min({w0,w1,w2}) > 1e-9;
                        // Shared edge samples are owned once. Count only overlapping interiors.
                        if (covered[idx]) {
                            if (interior && covered[idx] == 2) { ++band.overlappingPixels; covered[idx] = 3; }
                            continue;
                        }
                        ++band.coveredPixels;
                        covered[idx] = interior ? 2 : 1;

                        // Clamp slightly outside edge samples back onto triangle
                        w0 = std::max(0.0, w0);
                        w1 = std::max(0.0, w1);
                        w2 = std::max(0.0, w2);
                        double wSum = w0 + w1 + w2;
                        if (wSum <= 1e-12) continue;
                        w0 /= wSum; w1 /= wSum; w2 /= wSum;

                        PGVec3d P = add(add(mul(p0, w0), mul(p1, w1)), mul(p2, w2));
                        PGVec3d N = normalize(add(add(mul(n0, w0), mul(n1, w1)), mul(n2, w2)));
                        if (lengthSq(N) < 0.5) N = {0.0, 1.0, 0.0};

                        PGVec3d T = add(add(mul(t0, w0), mul(t1, w1)), mul(t2, w2));
                        T = sub(T, mul(N, dot(N, T)));
                        if (lengthSq(T) > 1e-12) {
                            T = normalize(T);
                        } else {
                            PGVec3d up = (std::abs(N.y) < 0.99) ? PGVec3d{0, 1, 0} : PGVec3d{1, 0, 0};
                            T = normalize(cross(up, N));
                        }
                        double parity = (w0 * par0 + w1 * par1 + w2 * par2) >= 0.0 ? 1.0 : -1.0;
                        PGVec3d B = mul(cross(N, T), parity);

                        PGVec3d projection = N;
                        double reach = cageDistance;
                        if (cage) {
                            PGVec3d C = add(add(mul(cagePoints[dIndices[ti]], w0),
                                               mul(cagePoints[dIndices[ti + 1]], w1)),
                                           mul(cagePoints[dIndices[ti + 2]], w2));
                            const PGVec3d direction = sub(C, P);
                            reach = std::sqrt(lengthSq(direction));
                            projection = normalize(direction);
                        }
                        BakeHit hit{};
                        if (reach > 1e-7 && dot(projection, N) > 0)
                            hit = bvh.raycastCage(P, projection, reach);
                        if (!hit.hit && closestFallback) {
                            hit = bvh.closestPoint(P, cageDistance * 2.0);
                            if (hit.hit) ++band.fallbackPixels;
                        }
                        if (!hit.hit) {
                            ++band.missedPixels;
                            continue;
                        }

                        uint8_t r = bgR, g = bgG, b = bgB;

                        if (mapType == PG_BAKE_TANGENT_NORMAL) {
                            PGVec3d Nh = N;
                            if (hit.hit) {
                                const auto& ht = bvhTris[hit.triIdx];
                                double b0 = 1.0 - hit.u - hit.v;
                                Nh = normalize(add(add(mul(highNormals[ht.v[0]], b0),
                                                       mul(highNormals[ht.v[1]], hit.u)),
                                                   mul(highNormals[ht.v[2]], hit.v)));
                                if (lengthSq(Nh) < 0.5) Nh = ht.faceNormal;
                            }
                            PGVec3d tsN = normalize({dot(Nh, T), dot(Nh, B), dot(Nh, N)});
                            if (lengthSq(tsN) < 0.5) tsN = {0.0, 0.0, 1.0};
                            r = toByte(tsN.x * 0.5 + 0.5);
                            g = toByte(tsN.y * 0.5 + 0.5);
                            b = toByte(tsN.z * 0.5 + 0.5);
                        } else if (mapType == PG_BAKE_AMBIENT_OCCLUSION) {
                            PGVec3d surfP = hit.hit ? hit.point : P;
                            PGVec3d surfN = N;
                            if (hit.hit) {
                                const auto& ht = bvhTris[hit.triIdx];
                                double b0 = 1.0 - hit.u - hit.v;
                                PGVec3d interpN = normalize(add(add(mul(highNormals[ht.v[0]], b0),
                                                                    mul(highNormals[ht.v[1]], hit.u)),
                                                                mul(highNormals[ht.v[2]], hit.v)));
                                if (lengthSq(interpN) > 0.5) surfN = interpN;
                            }
                            PGVec3d up = (std::abs(surfN.y) < 0.99) ? PGVec3d{0, 1, 0} : PGVec3d{1, 0, 0};
                            PGVec3d U = normalize(cross(up, surfN));
                            PGVec3d V = cross(surfN, U);
                            PGVec3d rayOrig = add(surfP, mul(surfN, aoEps));
                            double rot = pixelHash01(static_cast<uint32_t>(px), static_cast<uint32_t>(py));

                            uint32_t occluded = 0;
                            for (uint32_t s = 0; s < aoSamples; ++s) {
                                double u1 = hammersley[s].first;
                                double u2 = hammersley[s].second + rot;
                                if (u2 >= 1.0) u2 -= 1.0;
                                double rad = std::sqrt(u1);
                                double phi = kTwoPi * u2;
                                double lx = rad * std::cos(phi);
                                double ly = rad * std::sin(phi);
                                double lz = std::sqrt(std::max(0.0, 1.0 - u1));
                                PGVec3d dir = add(add(mul(U, lx), mul(V, ly)), mul(surfN, lz));
                                if (bvh.raycastAny(rayOrig, dir, cageDistance)) {
                                    ++occluded;
                                }
                            }
                            double ao = 1.0 - static_cast<double>(occluded) / static_cast<double>(aoSamples);
                            r = g = b = toByte(ao);
                        } else if (mapType == PG_BAKE_CURVATURE) {
                            double val = 0.5;
                            if (hit.hit) {
                                const auto& ht = bvhTris[hit.triIdx];
                                double b0 = 1.0 - hit.u - hit.v;
                                double H = b0 * highCurvature[ht.v[0]] +
                                           hit.u * highCurvature[ht.v[1]] +
                                           hit.v * highCurvature[ht.v[2]];
                                val = 0.5 + 0.5 * std::tanh(H * cageDistance * 0.5);
                            }
                            r = g = b = toByte(val);
                        } else if (mapType == PG_BAKE_HEIGHT) {
                            double val = 0.5;
                            if (hit.hit) {
                                double signedDist = dot(sub(hit.point, P), N);
                                val = std::clamp(0.5 + signedDist / (2.0 * cageDistance), 0.0, 1.0);
                            }
                            r = g = b = toByte(val);
                        }

                        pixels[idx * 4 + 0] = r;
                        pixels[idx * 4 + 1] = g;
                        pixels[idx * 4 + 2] = b;
                        pixels[idx * 4 + 3] = 255;
                    }
                }
            }

            std::lock_guard guard(statsMutex);
            stats.degenerateTriangles += band.degenerateTriangles;
            stats.overlappingPixels += band.overlappingPixels;
            stats.coveredPixels += band.coveredPixels;
            stats.fallbackPixels += band.fallbackPixels;
            stats.missedPixels += band.missedPixels;
        };
        runGeometryRanges<64>(height, 64, bakeRows);

        // 5. Iterative BFS UV-island margin dilation so mipmaps never bleed background seams
        uint32_t dilateSteps = std::min<uint32_t>(marginPixels, 64u);
        if (dilateSteps > 0) {
            static constexpr int kDX[8] = {-1, 1, 0, 0, -1, 1, -1, 1};
            static constexpr int kDY[8] = {0, 0, -1, 1, -1, -1, 1, 1};

            std::vector<uint32_t> frontier;
            frontier.reserve(pixelCount / 4);
            // Seed frontier with uncovered pixels adjacent to at least one covered pixel
            std::vector<uint8_t> queued(pixelCount, 0);
            for (uint32_t y = 0; y < height; ++y) {
                for (uint32_t x = 0; x < width; ++x) {
                    size_t idx = static_cast<size_t>(y) * width + x;
                    if (covered[idx]) continue;
                    for (int k = 0; k < 8; ++k) {
                        int nx = static_cast<int>(x) + kDX[k];
                        int ny = static_cast<int>(y) + kDY[k];
                        if (nx >= 0 && nx < static_cast<int>(width) &&
                            ny >= 0 && ny < static_cast<int>(height) &&
                            covered[static_cast<size_t>(ny) * width + static_cast<size_t>(nx)]) {
                            frontier.push_back(static_cast<uint32_t>(idx));
                            queued[idx] = 1;
                            break;
                        }
                    }
                }
            }

            std::vector<uint32_t> nextFrontier;
            std::vector<std::array<uint8_t, 3>> layerColors;
            for (uint32_t step = 0; step < dilateSteps && !frontier.empty(); ++step) {
                nextFrontier.clear();
                layerColors.resize(frontier.size());
                for (size_t fi = 0; fi < frontier.size(); ++fi) {
                    uint32_t idx = frontier[fi];
                    int x = static_cast<int>(idx % width);
                    int y = static_cast<int>(idx / width);
                    uint32_t sumR = 0, sumG = 0, sumB = 0, cnt = 0;
                    for (int k = 0; k < 8; ++k) {
                        int nx = x + kDX[k];
                        int ny = y + kDY[k];
                        if (nx < 0 || nx >= static_cast<int>(width) || ny < 0 || ny >= static_cast<int>(height)) continue;
                        size_t nIdx = static_cast<size_t>(ny) * width + static_cast<size_t>(nx);
                        if (covered[nIdx]) {
                            sumR += pixels[nIdx * 4 + 0];
                            sumG += pixels[nIdx * 4 + 1];
                            sumB += pixels[nIdx * 4 + 2];
                            ++cnt;
                        }
                    }
                    if (cnt > 0) {
                        layerColors[fi] = {
                            static_cast<uint8_t>((sumR + cnt / 2) / cnt),
                            static_cast<uint8_t>((sumG + cnt / 2) / cnt),
                            static_cast<uint8_t>((sumB + cnt / 2) / cnt)
                        };
                    } else {
                        layerColors[fi] = {bgR, bgG, bgB};
                    }
                }

                for (size_t fi = 0; fi < frontier.size(); ++fi) {
                    uint32_t idx = frontier[fi];
                    ++stats.marginPixels;
                    covered[idx] = 1;
                    pixels[idx * 4 + 0] = layerColors[fi][0];
                    pixels[idx * 4 + 1] = layerColors[fi][1];
                    pixels[idx * 4 + 2] = layerColors[fi][2];
                    pixels[idx * 4 + 3] = 255;

                    int x = static_cast<int>(idx % width);
                    int y = static_cast<int>(idx / width);
                    for (int k = 0; k < 8; ++k) {
                        int nx = x + kDX[k];
                        int ny = y + kDY[k];
                        if (nx < 0 || nx >= static_cast<int>(width) || ny < 0 || ny >= static_cast<int>(height)) continue;
                        size_t nIdx = static_cast<size_t>(ny) * width + static_cast<size_t>(nx);
                        if (!covered[nIdx] && !queued[nIdx]) {
                            queued[nIdx] = 1;
                            nextFrontier.push_back(static_cast<uint32_t>(nIdx));
                        }
                    }
                }
                frontier.swap(nextFrontier);
            }
        }

        // 6. Export to C-allocated PGByteBuffer
        uint8_t* outBuf = cAlloc<uint8_t>(pixels.size());
        if (!outBuf) {
            DiagBuilder db;
            db.add(PG_ERR_OUT_OF_MEMORY, PG_DOMAIN_FACE, 0, "Failed to allocate bake pixel buffer");
            db.flush(outDiagnostics);
            return PG_ERR_OUT_OF_MEMORY;
        }
        std::memcpy(outBuf, pixels.data(), pixels.size());
        outRGBA8->data = outBuf;
        outRGBA8->size = pixels.size();
        if (coverage) *coverage = stats;
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
