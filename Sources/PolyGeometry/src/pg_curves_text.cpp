#include "pg_mesh_internal.hpp"
#include <cmath>
#include <cstdint>
#include <limits>
#include <numeric>
#include <vector>

using namespace pg;

namespace {

PGVec3d rotateAroundAxis(const PGVec3d& v, const PGVec3d& axisUnit, double angle) {
    double c = std::cos(angle);
    double s = std::sin(angle);
    // Rodrigues' rotation formula
    return add(add(mul(v, c), mul(cross(axisUnit, v), s)),
               mul(axisUnit, dot(axisUnit, v) * (1.0 - c)));
}

double signedArea2D(const std::vector<Vec2d>& pts) {
    double a = 0.0;
    size_t n = pts.size();
    for (size_t i = 0; i < n; ++i) {
        const auto& p = pts[i];
        const auto& q = pts[(i + 1) % n];
        a += p.x * q.y - q.x * p.y;
    }
    return 0.5 * a;
}

bool pointInPolygon2D(const Vec2d& pt, const std::vector<Vec2d>& poly) {
    bool inside = false;
    size_t n = poly.size();
    for (size_t i = 0, j = n - 1; i < n; j = i++) {
        const auto& pi = poly[i];
        const auto& pj = poly[j];
        if (((pi.y > pt.y) != (pj.y > pt.y)) &&
            (pt.x < (pj.x - pi.x) * (pt.y - pi.y) / (pj.y - pi.y + 1e-30) + pi.x)) {
            inside = !inside;
        }
    }
    return inside;
}

bool polygonSelfIntersects2D(const std::vector<Vec2d>& poly) {
    size_t n = poly.size();
    if (n <= 3) return false;
    for (size_t i = 0; i < n; ++i) {
        size_t i1 = (i + 1) % n;
        for (size_t j = i + 2; j < n; ++j) {
            if (i == 0 && j == n - 1) continue;
            size_t j1 = (j + 1) % n;
            if (segmentsIntersect2D(poly[i], poly[i1], poly[j], poly[j1], 1e-10)) {
                return true;
            }
        }
    }
    return false;
}

// Compute miter-offset of a 2D simple polygon (inset > 0 moves inward for CCW, outward for CW).
// Returns false if the offset produces inverted edges or self-intersection.
bool computeOffsetPolygon2D(
    const std::vector<Vec2d>& poly,
    double inset,
    std::vector<Vec2d>& outPoly
) {
    size_t n = poly.size();
    if (n < 3) return false;
    outPoly.resize(n);
    for (size_t i = 0; i < n; ++i) {
        const Vec2d& pPrev = poly[(i + n - 1) % n];
        const Vec2d& pCurr = poly[i];
        const Vec2d& pNext = poly[(i + 1) % n];

        Vec2d e0 = pCurr - pPrev;
        Vec2d e1 = pNext - pCurr;
        double l0 = e0.length();
        double l1 = e1.length();
        if (l0 < 1e-12 || l1 < 1e-12) return false;
        e0 = e0 / l0;
        e1 = e1 / l1;

        // Left-hand inward normal for CCW polygon: (-ey, ex)
        Vec2d n0{-e0.y, e0.x};
        Vec2d n1{-e1.y, e1.x};
        Vec2d bis = n0 + n1;
        double bLen = bis.length();
        if (bLen < 1e-9) {
            outPoly[i] = pCurr + n0 * inset;
        } else {
            bis = bis / bLen;
            double cosHalf = std::max(0.25, bis.dot(n0)); // miter clamp <= 4x
            outPoly[i] = pCurr + bis * (inset / cosHalf);
        }
    }

    // Verify no edge flipped direction or shrank below tolerance, and no self-crossing
    for (size_t i = 0; i < n; ++i) {
        size_t i1 = (i + 1) % n;
        Vec2d origE = poly[i1] - poly[i];
        Vec2d offE = outPoly[i1] - outPoly[i];
        if (offE.length() < 1e-6) return false;
        if (origE.dot(offE) <= 0.0) return false;
    }
    if (polygonSelfIntersects2D(outPoly)) return false;
    return true;
}

// Ear-clip a 2D CCW simple polygon (possibly with bridged duplicate vertex IDs)
void earClip2DIndexed(
    const std::vector<uint32_t>& polyIndices,
    const std::vector<Vec2d>& allPts,
    std::vector<std::array<uint32_t, 3>>& outTris
) {
    size_t n = polyIndices.size();
    if (n < 3) return;
    std::vector<uint32_t> poly = polyIndices;
    size_t guard = n * n + 32;
    constexpr double kEps = 1e-12;

    while (poly.size() > 3 && guard-- > 0) {
        size_t m = poly.size();
        size_t bestIdx = m;
        double bestScore = -1.0;

        for (size_t i = 0; i < m; ++i) {
            uint32_t a = poly[(i + m - 1) % m];
            uint32_t b = poly[i];
            uint32_t c = poly[(i + 1) % m];
            if (a == b || b == c || a == c) continue;
            const Vec2d& pa = allPts[a];
            const Vec2d& pb = allPts[b];
            const Vec2d& pc = allPts[c];
            double cr = (pb - pa).cross(pc - pa);
            if (cr <= kEps) continue;

            bool contains = false;
            for (size_t k = 0; k < m; ++k) {
                uint32_t w = poly[k];
                if (w == a || w == b || w == c) continue;
                if (pointInTriangle2D(allPts[w], pa, pb, pc, 1e-12)) {
                    contains = true;
                    break;
                }
            }
            if (contains) continue;

            double per = (pb - pa).length() + (pc - pb).length() + (pa - pc).length();
            double sc = (per > 1e-15) ? (cr / (per * per)) : 0.0;
            if (bestIdx == m || sc > bestScore + 1e-14) {
                bestScore = sc;
                bestIdx = i;
            }
        }

        if (bestIdx < m) {
            uint32_t a = poly[(bestIdx + m - 1) % m];
            uint32_t b = poly[bestIdx];
            uint32_t c = poly[(bestIdx + 1) % m];
            outTris.push_back({a, b, c});
            poly.erase(poly.begin() + static_cast<ptrdiff_t>(bestIdx));
        } else {
            bool did = false;
            for (size_t i = 0; i < m; ++i) {
                uint32_t a = poly[(i + m - 1) % m];
                uint32_t b = poly[i];
                uint32_t c = poly[(i + 1) % m];
                if (a == b || b == c || a == c) {
                    poly.erase(poly.begin() + static_cast<ptrdiff_t>(i));
                    did = true;
                    break;
                }
                double cr = (allPts[b] - allPts[a]).cross(allPts[c] - allPts[a]);
                if (cr >= -1e-12) {
                    if (cr > 1e-14) outTris.push_back({a, b, c});
                    poly.erase(poly.begin() + static_cast<ptrdiff_t>(i));
                    did = true;
                    break;
                }
            }
            if (!did) break;
        }
    }
    if (poly.size() == 3) {
        uint32_t a = poly[0], b = poly[1], c = poly[2];
        if (a != b && b != c && a != c) {
            double cr = (allPts[b] - allPts[a]).cross(allPts[c] - allPts[a]);
            if (cr > 1e-14) outTris.push_back({a, b, c});
        }
    }
}

} // namespace

// ============================================================================
// C API: pg_mesh_create_curve_sweep
// ============================================================================

PGMeshRef pg_mesh_create_curve_sweep(
    const uint8_t uuid[16],
    const PGVec3d* pathPoints,
    size_t pathCount,
    bool closedPath,
    const PGVec2f* profilePoints,
    size_t profileCount,
    double defaultRadius,
    uint32_t defaultProfileSegments,
    bool capEnds
) {
    if (!pathPoints || pathCount < (closedPath ? 3u : 2u)) return nullptr;
    try {
        // 1. Clean path points
        std::vector<PGVec3d> path;
        path.reserve(pathCount);
        for (size_t i = 0; i < pathCount; ++i) {
            if (!isFinite(pathPoints[i])) return nullptr;
            if (!path.empty() && dist(path.back(), pathPoints[i]) <= 1e-8) continue;
            path.push_back(pathPoints[i]);
        }
        if (closedPath && path.size() >= 2 && dist(path.front(), path.back()) <= 1e-8) {
            path.pop_back();
        }
        if (path.size() < (closedPath ? 3u : 2u)) return nullptr;

        // 2. Build 2D CCW profile
        std::vector<Vec2d> profile;
        if (profilePoints && profileCount >= 3) {
            profile.reserve(profileCount);
            for (size_t i = 0; i < profileCount; ++i) {
                if (!isFinite(profilePoints[i])) return nullptr;
                Vec2d p{static_cast<double>(profilePoints[i].x), static_cast<double>(profilePoints[i].y)};
                if (!profile.empty() && (p - profile.back()).length() <= 1e-7) continue;
                profile.push_back(p);
            }
            if (profile.size() >= 2 && (profile.front() - profile.back()).length() <= 1e-7) {
                profile.pop_back();
            }
            if (profile.size() < 3) return nullptr;
            if (signedArea2D(profile) < 0.0) {
                std::reverse(profile.begin(), profile.end());
            }
        } else {
            if (!isFinite(defaultRadius) || defaultRadius <= 1e-9 || defaultProfileSegments < 3) {
                return nullptr;
            }
            profile.resize(defaultProfileSegments);
            for (uint32_t j = 0; j < defaultProfileSegments; ++j) {
                double theta = kTwoPi * static_cast<double>(j) / static_cast<double>(defaultProfileSegments);
                profile[j] = {defaultRadius * std::cos(theta), defaultRadius * std::sin(theta)};
            }
        }

        const size_t n = path.size();
        const size_t m = profile.size();

        // Arc lengths along path and profile for seamless UVs
        std::vector<double> pathArc(n + (closedPath ? 1 : 0), 0.0);
        for (size_t i = 1; i < n; ++i) {
            pathArc[i] = pathArc[i - 1] + dist(path[i], path[i - 1]);
        }
        if (closedPath) {
            pathArc[n] = pathArc[n - 1] + dist(path[0], path[n - 1]);
        }
        double totalPathLen = std::max(1e-9, pathArc.back());

        std::vector<double> profArc(m + 1, 0.0);
        for (size_t j = 0; j < m; ++j) {
            profArc[j + 1] = profArc[j] + (profile[(j + 1) % m] - profile[j]).length();
        }
        double totalProfLen = std::max(1e-9, profArc.back());

        // 3. Parallel-transport (Bishop) frames along path
        std::vector<PGVec3d> T(n), N(n), B(n);
        for (size_t i = 0; i < n; ++i) {
            if (!closedPath && i == 0) {
                T[i] = normalize(sub(path[1], path[0]));
            } else if (!closedPath && i == n - 1) {
                T[i] = normalize(sub(path[n - 1], path[n - 2]));
            } else {
                PGVec3d dPrev = normalize(sub(path[i], path[(i + n - 1) % n]));
                PGVec3d dNext = normalize(sub(path[(i + 1) % n], path[i]));
                PGVec3d avg = add(dPrev, dNext);
                T[i] = (lengthSq(avg) > 1e-12) ? normalize(avg) : dNext;
            }
            if (lengthSq(T[i]) < 0.5) T[i] = {0.0, 0.0, 1.0};
        }

        PGVec3d refUp = (std::abs(T[0].y) < 0.9) ? PGVec3d{0.0, 1.0, 0.0} : PGVec3d{1.0, 0.0, 0.0};
        N[0] = normalize(cross(refUp, T[0]));
        B[0] = cross(T[0], N[0]);

        auto transport = [](const PGVec3d& tPrev, const PGVec3d& nPrev, const PGVec3d& tCurr) -> PGVec3d {
            PGVec3d axis = cross(tPrev, tCurr);
            double sinA = length(axis);
            double cosA = std::clamp(dot(tPrev, tCurr), -1.0, 1.0);
            PGVec3d nNew = nPrev;
            if (sinA > 1e-10) {
                double angle = std::atan2(sinA, cosA);
                nNew = rotateAroundAxis(nPrev, mul(axis, 1.0 / sinA), angle);
            }
            // Re-orthogonalize against tCurr
            nNew = sub(nNew, mul(tCurr, dot(nNew, tCurr)));
            return (lengthSq(nNew) > 1e-12) ? normalize(nNew) : nPrev;
        };

        for (size_t i = 1; i < n; ++i) {
            N[i] = transport(T[i - 1], N[i - 1], T[i]);
            B[i] = cross(T[i], N[i]);
        }

        // Twist-closure correction for closed paths
        if (closedPath) {
            PGVec3d nWrap = transport(T[n - 1], N[n - 1], T[0]);
            double cosT = std::clamp(dot(nWrap, N[0]), -1.0, 1.0);
            double sinT = dot(cross(nWrap, N[0]), T[0]);
            double twistAngle = std::atan2(sinT, cosT);
            for (size_t i = 1; i < n; ++i) {
                double frac = pathArc[i] / totalPathLen;
                N[i] = normalize(rotateAroundAxis(N[i], T[i], twistAngle * frac));
                B[i] = cross(T[i], N[i]);
            }
        }

        // 4. Emit vertices
        uint64_t nextID = 1;
        std::vector<PGVertexRecord> verts;
        verts.reserve(n * m);
        std::vector<std::vector<uint64_t>> ringIDs(n, std::vector<uint64_t>(m));

        for (size_t i = 0; i < n; ++i) {
            for (size_t j = 0; j < m; ++j) {
                PGVec3d pos = add(path[i], add(mul(N[i], profile[j].x), mul(B[i], profile[j].y)));
                uint64_t id = nextID++;
                ringIDs[i][j] = id;
                verts.push_back({id, pos, 0.0f});
            }
        }

        // 5. Emit side quads (outward CCW)
        std::vector<FaceSpec> faces;
        size_t segCount = closedPath ? n : (n - 1);
        faces.reserve(segCount * m + (capEnds ? 2 * m : 0));

        for (size_t i = 0; i < segCount; ++i) {
            size_t i1 = (i + 1) % n;
            float v0 = static_cast<float>(pathArc[i] / totalPathLen);
            float v1 = static_cast<float>(pathArc[i + 1] / totalPathLen);
            for (size_t j = 0; j < m; ++j) {
                size_t j1 = (j + 1) % m;
                float u0 = static_cast<float>(profArc[j] / totalProfLen);
                float u1 = static_cast<float>(profArc[j + 1] / totalProfLen);
                FaceSpec fs;
                fs.id = nextID++;
                fs.flags = PG_FACE_SMOOTH;
                fs.vertexIDs = {ringIDs[i][j], ringIDs[i][j1], ringIDs[i1][j1], ringIDs[i1][j]};
                fs.uvs = {{u0, v0}, {u1, v0}, {u1, v1}, {u0, v1}};
                faces.push_back(std::move(fs));
            }
        }

        // 6. Optional planar end caps when open path
        if (capEnds && !closedPath) {
            double minX = 1e30, maxX = -1e30, minY = 1e30, maxY = -1e30;
            for (const auto& p : profile) {
                minX = std::min(minX, p.x); maxX = std::max(maxX, p.x);
                minY = std::min(minY, p.y); maxY = std::max(maxY, p.y);
            }
            double invSpan = 1.0 / std::max(1e-9, std::max(maxX - minX, maxY - minY));

            std::vector<uint32_t> loop(m);
            std::iota(loop.begin(), loop.end(), 0u);
            std::vector<std::array<uint32_t, 3>> capTris;
            earClip2DIndexed(loop, profile, capTris);

            // Start cap at i = 0 (normal -T[0], reverse winding of CCW profile)
            for (const auto& t : capTris) {
                FaceSpec fs;
                fs.id = nextID++;
                fs.vertexIDs = {ringIDs[0][t[0]], ringIDs[0][t[2]], ringIDs[0][t[1]]};
                for (uint32_t idx : {t[0], t[2], t[1]}) {
                    fs.uvs.push_back({
                        static_cast<float>((profile[idx].x - minX) * invSpan),
                        static_cast<float>((profile[idx].y - minY) * invSpan)
                    });
                }
                faces.push_back(std::move(fs));
            }

            // End cap at i = n - 1 (normal +T[n-1], forward CCW profile)
            for (const auto& t : capTris) {
                FaceSpec fs;
                fs.id = nextID++;
                fs.vertexIDs = {ringIDs[n - 1][t[0]], ringIDs[n - 1][t[1]], ringIDs[n - 1][t[2]]};
                for (uint32_t idx : {t[0], t[1], t[2]}) {
                    fs.uvs.push_back({
                        static_cast<float>((profile[idx].x - minX) * invSpan),
                        static_cast<float>((profile[idx].y - minY) * invSpan)
                    });
                }
                faces.push_back(std::move(fs));
            }
        }

        PGMeshOpaque* candidate = buildMeshFromSpecs(uuid, nextID, verts, faces, nullptr, true);
        if (!candidate) return nullptr;
        if (pg_mesh_validate(candidate, nullptr) != PG_OK) {
            pg_mesh_release(candidate);
            return nullptr;
        }
        return candidate;
    } catch (...) {
        return nullptr;
    }
}

// ============================================================================
// C API: pg_mesh_create_lathe
// ============================================================================

PGMeshRef pg_mesh_create_lathe(
    const uint8_t uuid[16],
    const PGVec2f* profileRY,
    size_t profileCount,
    uint32_t radialSegments,
    double sweepRadians,
    bool capEnds
) {
    if (!profileRY || profileCount < 2 || radialSegments < 3 ||
        !isFinite(sweepRadians) || std::abs(sweepRadians) <= 1e-6) {
        return nullptr;
    }
    try {
        double absSweep = std::min(std::abs(sweepRadians), kTwoPi);
        bool fullRev = (std::abs(absSweep - kTwoPi) <= 1e-5);

        std::vector<Vec2d> prof;
        prof.reserve(profileCount);
        for (size_t i = 0; i < profileCount; ++i) {
            if (!isFinite(profileRY[i])) return nullptr;
            double r = static_cast<double>(profileRY[i].x);
            double y = static_cast<double>(profileRY[i].y);
            if (r < -1e-6) return nullptr;
            if (r < 1e-7) r = 0.0;
            Vec2d pt{r, y};
            if (!prof.empty() && (pt - prof.back()).length() <= 1e-7) continue;
            prof.push_back(pt);
        }
        if (prof.size() < 2) return nullptr;

        bool closedProfile = (prof.size() >= 3 && (prof.front() - prof.back()).length() <= 1e-7);
        if (closedProfile) prof.pop_back();
        const size_t pCount = prof.size();
        if (pCount < 2) return nullptr;

        // Check signed revolution volume to automatically ensure outward-facing normals
        double signedVol = 0.0;
        size_t segsForVol = closedProfile ? pCount : (pCount - 1);
        for (size_t i = 0; i < segsForVol; ++i) {
            const auto& a = prof[i];
            const auto& b = prof[(i + 1) % pCount];
            signedVol += (b.y - a.y) * (a.x * a.x + a.x * b.x + b.x * b.x);
        }
        if (!closedProfile) {
            // Account for hypothetical closing disks at ends
            if (prof.back().x > 1e-7 && prof.front().x > 1e-7 && std::abs(signedVol) < 1e-12) {
                signedVol = (prof.back().y - prof.front().y);
            }
        }
        if (signedVol < 0.0) {
            std::reverse(prof.begin(), prof.end());
        }

        // Arc lengths along profile for V coordinate
        std::vector<double> profArc(pCount + (closedProfile ? 1 : 0), 0.0);
        for (size_t i = 1; i < pCount; ++i) {
            profArc[i] = profArc[i - 1] + (prof[i] - prof[i - 1]).length();
        }
        if (closedProfile) {
            profArc[pCount] = profArc[pCount - 1] + (prof[0] - prof[pCount - 1]).length();
        }
        double totalProfArc = std::max(1e-9, profArc.back());

        // Emit vertices: pole points get 1 vertex, non-pole rings get colCount vertices
        uint32_t colCount = fullRev ? radialSegments : (radialSegments + 1);
        uint64_t nextID = 1;
        std::vector<PGVertexRecord> verts;
        std::vector<bool> isPole(pCount, false);
        std::vector<uint64_t> poleID(pCount, 0);
        std::vector<std::vector<uint64_t>> ringIDs(pCount);

        for (size_t i = 0; i < pCount; ++i) {
            if (prof[i].x <= 1e-7) {
                isPole[i] = true;
                poleID[i] = nextID++;
                verts.push_back({poleID[i], {0.0, prof[i].y, 0.0}, 0.0f});
            } else {
                ringIDs[i].resize(colCount);
                for (uint32_t s = 0; s < colCount; ++s) {
                    double theta = absSweep * static_cast<double>(s) / static_cast<double>(radialSegments);
                    double x = prof[i].x * std::sin(theta);
                    double z = prof[i].x * std::cos(theta);
                    uint64_t id = nextID++;
                    ringIDs[i][s] = id;
                    verts.push_back({id, {x, prof[i].y, z}, 0.0f});
                }
            }
        }

        // Emit side quads / pole triangles
        std::vector<FaceSpec> faces;
        size_t profSegs = closedProfile ? pCount : (pCount - 1);
        for (size_t i = 0; i < profSegs; ++i) {
            size_t i1 = (i + 1) % pCount;
            if (isPole[i] && isPole[i1]) continue;

            float v0 = static_cast<float>(profArc[i] / totalProfArc);
            float v1 = static_cast<float>(profArc[i + 1] / totalProfArc);

            for (uint32_t s = 0; s < radialSegments; ++s) {
                uint32_t s1 = fullRev ? ((s + 1) % radialSegments) : (s + 1);
                float u0 = static_cast<float>(s) / static_cast<float>(radialSegments);
                float u1 = static_cast<float>(s + 1) / static_cast<float>(radialSegments);
                float uMid = 0.5f * (u0 + u1);

                FaceSpec fs;
                fs.id = nextID++;
                fs.flags = PG_FACE_SMOOTH;
                if (isPole[i] && !isPole[i1]) {
                    fs.vertexIDs = {poleID[i], ringIDs[i1][s1], ringIDs[i1][s]};
                    fs.uvs = {{uMid, v0}, {u1, v1}, {u0, v1}};
                } else if (!isPole[i] && isPole[i1]) {
                    fs.vertexIDs = {ringIDs[i][s], ringIDs[i][s1], poleID[i1]};
                    fs.uvs = {{u0, v0}, {u1, v0}, {uMid, v1}};
                } else {
                    fs.vertexIDs = {ringIDs[i][s], ringIDs[i][s1], ringIDs[i1][s1], ringIDs[i1][s]};
                    fs.uvs = {{u0, v0}, {u1, v0}, {u1, v1}, {u0, v1}};
                }
                faces.push_back(std::move(fs));
            }
        }

        // End caps
        if (capEnds) {
            if (fullRev && !closedProfile) {
                // Close open bottom (i = 0) if r > 0
                if (!isPole[0]) {
                    uint64_t centerID = nextID++;
                    verts.push_back({centerID, {0.0, prof[0].y, 0.0}, 0.0f});
                    for (uint32_t s = 0; s < radialSegments; ++s) {
                        uint32_t s1 = (s + 1) % radialSegments;
                        FaceSpec fs;
                        fs.id = nextID++;
                        // Bottom normal -Y: (center, s, s1) -> (x0,z0)x(x1,z1) = -Y
                        fs.vertexIDs = {centerID, ringIDs[0][s1], ringIDs[0][s]};
                        double th0 = kTwoPi * s / radialSegments;
                        double th1 = kTwoPi * s1 / radialSegments;
                        fs.uvs = {
                            {0.5f, 0.5f},
                            {static_cast<float>(0.5 + 0.5 * std::sin(th1)), static_cast<float>(0.5 + 0.5 * std::cos(th1))},
                            {static_cast<float>(0.5 + 0.5 * std::sin(th0)), static_cast<float>(0.5 + 0.5 * std::cos(th0))}
                        };
                        faces.push_back(std::move(fs));
                    }
                }
                // Close open top (i = pCount - 1) if r > 0
                if (!isPole[pCount - 1]) {
                    uint64_t centerID = nextID++;
                    verts.push_back({centerID, {0.0, prof[pCount - 1].y, 0.0}, 0.0f});
                    for (uint32_t s = 0; s < radialSegments; ++s) {
                        uint32_t s1 = (s + 1) % radialSegments;
                        FaceSpec fs;
                        fs.id = nextID++;
                        // Top normal +Y: (center, s, s1)
                        fs.vertexIDs = {centerID, ringIDs[pCount - 1][s], ringIDs[pCount - 1][s1]};
                        double th0 = kTwoPi * s / radialSegments;
                        double th1 = kTwoPi * s1 / radialSegments;
                        fs.uvs = {
                            {0.5f, 0.5f},
                            {static_cast<float>(0.5 + 0.5 * std::sin(th0)), static_cast<float>(0.5 + 0.5 * std::cos(th0))},
                            {static_cast<float>(0.5 + 0.5 * std::sin(th1)), static_cast<float>(0.5 + 0.5 * std::cos(th1))}
                        };
                        faces.push_back(std::move(fs));
                    }
                }
            } else if (!fullRev) {
                // Partial sweep meridian caps at s = 0 and s = radialSegments
                std::vector<Vec2d> capPoly2D;
                std::vector<uint64_t> capStartIDs;
                std::vector<uint64_t> capEndIDs;
                for (size_t i = 0; i < pCount; ++i) {
                    capPoly2D.push_back(prof[i]);
                    capStartIDs.push_back(isPole[i] ? poleID[i] : ringIDs[i][0]);
                    capEndIDs.push_back(isPole[i] ? poleID[i] : ringIDs[i][radialSegments]);
                }
                // If open profile doesn't start/end on axis, close via axis pole vertices
                if (!closedProfile) {
                    if (!isPole[pCount - 1]) {
                        uint64_t topAxis = nextID++;
                        verts.push_back({topAxis, {0.0, prof[pCount - 1].y, 0.0}, 0.0f});
                        capPoly2D.push_back({0.0, prof[pCount - 1].y});
                        capStartIDs.push_back(topAxis);
                        capEndIDs.push_back(topAxis);
                        // Also close top fan for partial sweep
                        for (uint32_t s = 0; s < radialSegments; ++s) {
                            FaceSpec fs;
                            fs.id = nextID++;
                            fs.vertexIDs = {topAxis, ringIDs[pCount - 1][s], ringIDs[pCount - 1][s + 1]};
                            fs.uvs = {{0.5f, 0.5f}, {0.0f, 1.0f}, {1.0f, 1.0f}};
                            faces.push_back(std::move(fs));
                        }
                    }
                    if (!isPole[0]) {
                        uint64_t botAxis = nextID++;
                        verts.push_back({botAxis, {0.0, prof[0].y, 0.0}, 0.0f});
                        capPoly2D.push_back({0.0, prof[0].y});
                        capStartIDs.push_back(botAxis);
                        capEndIDs.push_back(botAxis);
                        for (uint32_t s = 0; s < radialSegments; ++s) {
                            FaceSpec fs;
                            fs.id = nextID++;
                            fs.vertexIDs = {botAxis, ringIDs[0][s + 1], ringIDs[0][s]};
                            fs.uvs = {{0.5f, 0.5f}, {1.0f, 0.0f}, {0.0f, 0.0f}};
                            faces.push_back(std::move(fs));
                        }
                    }
                }
                if (capPoly2D.size() >= 3) {
                    double a2 = signedArea2D(capPoly2D);
                    std::vector<uint32_t> loop(capPoly2D.size());
                    std::iota(loop.begin(), loop.end(), 0u);
                    if (a2 < 0.0) std::reverse(loop.begin(), loop.end());
                    std::vector<std::array<uint32_t, 3>> cTris;
                    earClip2DIndexed(loop, capPoly2D, cTris);

                    // Compute UV bounds
                    double minR = 1e30, maxR = -1e30, minY = 1e30, maxY = -1e30;
                    for (const auto& p : capPoly2D) {
                        minR = std::min(minR, p.x); maxR = std::max(maxR, p.x);
                        minY = std::min(minY, p.y); maxY = std::max(maxY, p.y);
                    }
                    double invS = 1.0 / std::max(1e-9, std::max(maxR - minR, maxY - minY));

                    // Build vertex position map for orientation check
                    std::unordered_map<uint64_t, PGVec3d> vPos;
                    for (const auto& v : verts) vPos[v.id] = v.position;

                    // Start cap at theta = 0: outward normal is -X
                    PGVec3d startN{-1.0, 0.0, 0.0};
                    // End cap at theta = absSweep: outward normal is (+cos(sweep), 0, -sin(sweep))
                    PGVec3d endN{std::cos(absSweep), 0.0, -std::sin(absSweep)};

                    for (const auto& t : cTris) {
                        auto emitCap = [&](const std::vector<uint64_t>& ids, const PGVec3d& wantN) {
                            uint64_t a = ids[t[0]], b = ids[t[1]], c = ids[t[2]];
                            if (a == b || b == c || a == c) return;
                            PGVec3d tn = cross(sub(vPos[b], vPos[a]), sub(vPos[c], vPos[a]));
                            if (length(tn) <= 1e-12) return;
                            std::array<uint32_t, 3> idx = t;
                            if (dot(tn, wantN) < 0.0) std::swap(idx[1], idx[2]);
                            FaceSpec fs;
                            fs.id = nextID++;
                            fs.vertexIDs = {ids[idx[0]], ids[idx[1]], ids[idx[2]]};
                            for (uint32_t k : idx) {
                                fs.uvs.push_back({
                                    static_cast<float>((capPoly2D[k].x - minR) * invS),
                                    static_cast<float>((capPoly2D[k].y - minY) * invS)
                                });
                            }
                            faces.push_back(std::move(fs));
                        };
                        emitCap(capStartIDs, startN);
                        emitCap(capEndIDs, endN);
                    }
                }
            }
        }

        PGMeshOpaque* candidate = buildMeshFromSpecs(uuid, nextID, verts, faces, nullptr, true);
        if (!candidate) return nullptr;
        if (pg_mesh_validate(candidate, nullptr) != PG_OK) {
            pg_mesh_release(candidate);
            return nullptr;
        }
        return candidate;
    } catch (...) {
        return nullptr;
    }
}

// ============================================================================
// C API: pg_mesh_extrude_2d_polygons
// ============================================================================

PGStatus pg_mesh_extrude_2d_polygons(
    const uint8_t uuid[16],
    const PGVec2f* points,
    size_t totalPoints,
    const uint32_t* polygonCounts,
    size_t polygonCount,
    double depth,
    double bevelSize,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (outMesh) *outMesh = nullptr;
    if (!points || !polygonCounts || polygonCount == 0 || totalPoints < 3 ||
        !isFinite(depth) || depth <= 1e-7 || !isFinite(bevelSize) || bevelSize < 0.0) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "Invalid arguments for 2D polygon extrusion");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        // 1. Parse and clean polygon contours (remove duplicates & collinear points)
        struct Contour {
            std::vector<Vec2d> pts;
            double absArea{0.0};
            bool isHole{false};
            int parentOuter{-1};
        };

        std::vector<Contour> contours;
        size_t cursor = 0;
        for (size_t pi = 0; pi < polygonCount; ++pi) {
            uint32_t cnt = polygonCounts[pi];
            if (cursor + cnt > totalPoints) {
                DiagBuilder db;
                db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, "polygonCounts sum exceeds totalPoints");
                db.flush(outDiagnostics);
                return PG_ERR_INVALID_ARGUMENT;
            }
            std::vector<Vec2d> raw;
            raw.reserve(cnt);
            for (uint32_t k = 0; k < cnt; ++k) {
                const auto& fp = points[cursor + k];
                if (!isFinite(fp)) {
                    DiagBuilder db;
                    db.add(PG_ERR_NONFINITE, PG_DOMAIN_VERTEX, 0, "Non-finite 2D polygon point");
                    db.flush(outDiagnostics);
                    return PG_ERR_NONFINITE;
                }
                Vec2d p{static_cast<double>(fp.x), static_cast<double>(fp.y)};
                if (!raw.empty() && (p - raw.back()).length() <= 1e-6) continue;
                raw.push_back(p);
            }
            cursor += cnt;
            if (raw.size() >= 2 && (raw.front() - raw.back()).length() <= 1e-6) {
                raw.pop_back();
            }
            if (raw.size() < 3) continue;

            // Remove collinear redundant vertices
            std::vector<Vec2d> cleaned;
            cleaned.reserve(raw.size());
            size_t rn = raw.size();
            for (size_t i = 0; i < rn; ++i) {
                const Vec2d& prev = raw[(i + rn - 1) % rn];
                const Vec2d& curr = raw[i];
                const Vec2d& next = raw[(i + 1) % rn];
                Vec2d d1 = curr - prev;
                Vec2d d2 = next - curr;
                double l1 = d1.length(), l2 = d2.length();
                if (l1 < 1e-7 || l2 < 1e-7) continue;
                double cr = std::abs(d1.cross(d2));
                if (cr < 1e-8 * l1 * l2 && d1.dot(d2) > 0.0) continue;
                cleaned.push_back(curr);
            }
            if (cleaned.size() < 3) continue;
            double area = signedArea2D(cleaned);
            if (std::abs(area) < 1e-10) continue;

            Contour c;
            c.pts = std::move(cleaned);
            c.absArea = std::abs(area);
            contours.push_back(std::move(c));
        }

        if (contours.empty()) {
            DiagBuilder db;
            db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, 0, "No valid non-degenerate 2D polygons provided");
            db.flush(outDiagnostics);
            return PG_ERR_DEGENERATE_GEOMETRY;
        }

        // 2. Classify nesting depth: even = outer (CCW), odd = hole (CW)
        size_t nc = contours.size();
        for (size_t i = 0; i < nc; ++i) {
            int depthCount = 0;
            int smallestParent = -1;
            double smallestParentArea = std::numeric_limits<double>::infinity();
            const Vec2d& sample = contours[i].pts[0];
            for (size_t j = 0; j < nc; ++j) {
                if (i == j) continue;
                if (contours[j].absArea > contours[i].absArea && pointInPolygon2D(sample, contours[j].pts)) {
                    ++depthCount;
                    if (contours[j].absArea < smallestParentArea) {
                        smallestParentArea = contours[j].absArea;
                        smallestParent = static_cast<int>(j);
                    }
                }
            }
            contours[i].isHole = ((depthCount & 1) != 0);
            contours[i].parentOuter = contours[i].isHole ? smallestParent : -1;

            double sa = signedArea2D(contours[i].pts);
            if (!contours[i].isHole && sa < 0.0) {
                std::reverse(contours[i].pts.begin(), contours[i].pts.end());
            } else if (contours[i].isHole && sa > 0.0) {
                std::reverse(contours[i].pts.begin(), contours[i].pts.end());
            }
        }

        // Compute global 2D UV bounding box
        double minX = 1e30, maxX = -1e30, minY = 1e30, maxY = -1e30;
        for (const auto& c : contours) {
            for (const auto& p : c.pts) {
                minX = std::min(minX, p.x); maxX = std::max(maxX, p.x);
                minY = std::min(minY, p.y); maxY = std::max(maxY, p.y);
            }
        }
        double invUVSpan = 1.0 / std::max(1e-9, std::max(maxX - minX, maxY - minY));

        // 3. Determine safe bevel size (capped < 40% of depth and non-self-intersecting)
        double effBevel = (bevelSize > 1e-7) ? std::min(bevelSize, depth * 0.4) : 0.0;
        std::vector<std::vector<Vec2d>> capRings(nc);
        bool useBevel = false;
        if (effBevel > 1e-7) {
            double trial = effBevel;
            for (int iter = 0; iter < 8; ++iter) {
                bool allOk = true;
                for (size_t i = 0; i < nc; ++i) {
                    if (!computeOffsetPolygon2D(contours[i].pts, trial, capRings[i])) {
                        allOk = false;
                        break;
                    }
                }
                // Verify offset holes still stay strictly inside their offset outer
                if (allOk) {
                    for (size_t i = 0; i < nc; ++i) {
                        if (!contours[i].isHole || contours[i].parentOuter < 0) continue;
                        const auto& outerCap = capRings[static_cast<size_t>(contours[i].parentOuter)];
                        for (const auto& hp : capRings[i]) {
                            if (!pointInPolygon2D(hp, outerCap)) { allOk = false; break; }
                        }
                        if (!allOk) break;
                    }
                }
                if (allOk) {
                    effBevel = trial;
                    useBevel = true;
                    break;
                }
                trial *= 0.5;
                if (trial < 1e-6) break;
            }
        }
        if (!useBevel) {
            for (size_t i = 0; i < nc; ++i) capRings[i] = contours[i].pts;
        }

        // 4. Create vertices for rings along Z
        double halfD = 0.5 * depth;
        uint64_t nextID = 1;
        std::vector<PGVertexRecord> verts;
        std::vector<FaceSpec> faces;

        // Per contour: backCapIDs, [backWallIDs, frontWallIDs], frontCapIDs
        std::vector<std::vector<uint64_t>> backCapIDs(nc);
        std::vector<std::vector<uint64_t>> frontCapIDs(nc);

        auto emitRingBridge = [&](const std::vector<uint64_t>& rA,
                                  const std::vector<uint64_t>& rB,
                                  const std::vector<double>& arc,
                                  double totalArc,
                                  float v0, float v1) {
            size_t m = rA.size();
            for (size_t k = 0; k < m; ++k) {
                size_t k1 = (k + 1) % m;
                float u0 = static_cast<float>(arc[k] / totalArc);
                float u1 = static_cast<float>(arc[k + 1] / totalArc);
                FaceSpec fs;
                fs.id = nextID++;
                fs.vertexIDs = {rA[k], rA[k1], rB[k1], rB[k]};
                fs.uvs = {{u0, v0}, {u1, v0}, {u1, v1}, {u0, v1}};
                faces.push_back(std::move(fs));
            }
        };

        for (size_t i = 0; i < nc; ++i) {
            const auto& base = contours[i].pts;
            const auto& cap = capRings[i];
            size_t m = base.size();

            std::vector<double> arc(m + 1, 0.0);
            for (size_t k = 0; k < m; ++k) {
                arc[k + 1] = arc[k] + (base[(k + 1) % m] - base[k]).length();
            }
            double totalArc = std::max(1e-9, arc.back());

            auto makeRing = [&](const std::vector<Vec2d>& xy, double z) -> std::vector<uint64_t> {
                std::vector<uint64_t> ids(xy.size());
                for (size_t k = 0; k < xy.size(); ++k) {
                    uint64_t id = nextID++;
                    ids[k] = id;
                    verts.push_back({id, {xy[k].x, xy[k].y, z}, 0.0f});
                }
                return ids;
            };

            if (useBevel) {
                auto r0 = makeRing(cap, -halfD);
                auto r1 = makeRing(base, -halfD + effBevel);
                auto r2 = makeRing(base, +halfD - effBevel);
                auto r3 = makeRing(cap, +halfD);
                float vBev = static_cast<float>(effBevel / depth);
                emitRingBridge(r0, r1, arc, totalArc, 0.0f, vBev);
                emitRingBridge(r1, r2, arc, totalArc, vBev, 1.0f - vBev);
                emitRingBridge(r2, r3, arc, totalArc, 1.0f - vBev, 1.0f);
                backCapIDs[i] = std::move(r0);
                frontCapIDs[i] = std::move(r3);
            } else {
                auto r0 = makeRing(cap, -halfD);
                auto r1 = makeRing(cap, +halfD);
                emitRingBridge(r0, r1, arc, totalArc, 0.0f, 1.0f);
                backCapIDs[i] = std::move(r0);
                frontCapIDs[i] = std::move(r1);
            }
        }

        // 5. Triangulate front (+Z, CCW) and back (-Z, CW) caps for each outer contour + its holes
        for (size_t oi = 0; oi < nc; ++oi) {
            if (contours[oi].isHole) continue;

            // Gather cap 2D points & corresponding front/back vertex IDs into one local array
            std::vector<Vec2d> localPts;
            std::vector<uint64_t> localFrontIDs;
            std::vector<uint64_t> localBackIDs;

            std::vector<uint32_t> outerLoop;
            for (size_t k = 0; k < capRings[oi].size(); ++k) {
                uint32_t idx = static_cast<uint32_t>(localPts.size());
                localPts.push_back(capRings[oi][k]);
                localFrontIDs.push_back(frontCapIDs[oi][k]);
                localBackIDs.push_back(backCapIDs[oi][k]);
                outerLoop.push_back(idx);
            }

            // Collect direct child holes
            struct HoleEntry {
                double maxX;
                size_t maxIdxInHole;
                std::vector<uint32_t> loop;
            };
            std::vector<HoleEntry> holeEntries;
            for (size_t hi = 0; hi < nc; ++hi) {
                if (!contours[hi].isHole || contours[hi].parentOuter != static_cast<int>(oi)) continue;
                HoleEntry he;
                he.maxX = -std::numeric_limits<double>::infinity();
                he.maxIdxInHole = 0;
                for (size_t k = 0; k < capRings[hi].size(); ++k) {
                    uint32_t idx = static_cast<uint32_t>(localPts.size());
                    localPts.push_back(capRings[hi][k]);
                    localFrontIDs.push_back(frontCapIDs[hi][k]);
                    localBackIDs.push_back(backCapIDs[hi][k]);
                    he.loop.push_back(idx);
                    if (capRings[hi][k].x > he.maxX) {
                        he.maxX = capRings[hi][k].x;
                        he.maxIdxInHole = k;
                    }
                }
                holeEntries.push_back(std::move(he));
            }

            // Bridge holes from rightmost X to leftmost X
            std::sort(holeEntries.begin(), holeEntries.end(), [](const HoleEntry& a, const HoleEntry& b) {
                return a.maxX > b.maxX;
            });

            std::vector<uint32_t> mergedLoop = outerLoop;
            for (const auto& he : holeEntries) {
                uint32_t hVert = he.loop[he.maxIdxInHole];
                const Vec2d& M = localPts[hVert];
                size_t bestPos = mergedLoop.size();
                double bestD2 = std::numeric_limits<double>::infinity();
                size_t ml = mergedLoop.size();

                for (size_t k = 0; k < ml; ++k) {
                    uint32_t oVert = mergedLoop[k];
                    const Vec2d& P = localPts[oVert];
                    double d2 = (P - M).lengthSq();
                    if (d2 >= bestD2) continue;

                    bool blocked = false;
                    for (size_t e = 0; e < ml && !blocked; ++e) {
                        size_t e1 = (e + 1) % ml;
                        if (mergedLoop[e] == oVert || mergedLoop[e1] == oVert) continue;
                        if (segmentsIntersect2D(M, P, localPts[mergedLoop[e]], localPts[mergedLoop[e1]], 1e-10)) {
                            blocked = true;
                        }
                    }
                    for (size_t e = 0; e < he.loop.size() && !blocked; ++e) {
                        size_t e1 = (e + 1) % he.loop.size();
                        if (he.loop[e] == hVert || he.loop[e1] == hVert) continue;
                        if (segmentsIntersect2D(M, P, localPts[he.loop[e]], localPts[he.loop[e1]], 1e-10)) {
                            blocked = true;
                        }
                    }
                    if (!blocked) {
                        bestD2 = d2;
                        bestPos = k;
                    }
                }
                if (bestPos == mergedLoop.size()) {
                    for (size_t k = 0; k < ml; ++k) {
                        double d2 = (localPts[mergedLoop[k]] - M).lengthSq();
                        if (d2 < bestD2) { bestD2 = d2; bestPos = k; }
                    }
                }
                if (bestPos < ml) {
                    std::vector<uint32_t> nextLoop;
                    nextLoop.reserve(ml + he.loop.size() + 2);
                    for (size_t k = 0; k <= bestPos; ++k) nextLoop.push_back(mergedLoop[k]);
                    for (size_t k = 0; k < he.loop.size(); ++k) {
                        nextLoop.push_back(he.loop[(he.maxIdxInHole + k) % he.loop.size()]);
                    }
                    nextLoop.push_back(hVert);
                    for (size_t k = bestPos; k < ml; ++k) nextLoop.push_back(mergedLoop[k]);
                    mergedLoop = std::move(nextLoop);
                }
            }

            std::vector<std::array<uint32_t, 3>> capTris;
            earClip2DIndexed(mergedLoop, localPts, capTris);

            for (const auto& t : capTris) {
                // Front cap (+Z, CCW)
                FaceSpec fFront;
                fFront.id = nextID++;
                fFront.vertexIDs = {localFrontIDs[t[0]], localFrontIDs[t[1]], localFrontIDs[t[2]]};
                for (uint32_t idx : t) {
                    fFront.uvs.push_back({
                        static_cast<float>((localPts[idx].x - minX) * invUVSpan),
                        static_cast<float>((localPts[idx].y - minY) * invUVSpan)
                    });
                }
                faces.push_back(std::move(fFront));

                // Back cap (-Z, CW)
                FaceSpec fBack;
                fBack.id = nextID++;
                fBack.vertexIDs = {localBackIDs[t[0]], localBackIDs[t[2]], localBackIDs[t[1]]};
                for (uint32_t idx : {t[0], t[2], t[1]}) {
                    fBack.uvs.push_back({
                        static_cast<float>((localPts[idx].x - minX) * invUVSpan),
                        static_cast<float>((localPts[idx].y - minY) * invUVSpan)
                    });
                }
                faces.push_back(std::move(fBack));
            }
        }

        PGMeshOpaque* candidate = buildMeshFromSpecs(uuid, nextID, verts, faces, nullptr, true);
        return validateAndPublish(candidate, outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
