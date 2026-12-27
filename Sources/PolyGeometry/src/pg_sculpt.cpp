#include "pg_sculpt_session.hpp"

using namespace pg;

namespace {

void recomputeVertNormalsFor(PGSculptSessionOpaque& sess, const std::vector<uint32_t>& dirtyVerts) {
    // Collect faces adjacent to dirty vertices, then recompute normals of all vertices on those faces
    std::vector<uint32_t> affectedVerts;
    const uint32_t mark = sess.nextMark();
    for (uint32_t vi : dirtyVerts) {
        if (sess.vertexMark[vi] != mark) { sess.vertexMark[vi] = mark; affectedVerts.push_back(vi); }
        for (uint32_t fi : sess.vertFaces[vi]) {
            if (sess.faceMark[fi] == mark) continue;
            sess.faceMark[fi] = mark;
            const auto& f = sess.working->faces[fi];
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                uint32_t v = sess.working->cornerVert[f.cornerStart + k];
                if (sess.vertexMark[v] != mark) { sess.vertexMark[v] = mark; affectedVerts.push_back(v); }
            }
        }
    }

    for (uint32_t vi : affectedVerts) {
        PGVec3d accum{0, 0, 0};
        for (uint32_t fi : sess.vertFaces[vi]) {
            const auto& f = sess.working->faces[fi];
            uint32_t v0 = sess.working->cornerVert[f.cornerStart + 0];
            uint32_t v1 = sess.working->cornerVert[f.cornerStart + 1];
            uint32_t v2 = sess.working->cornerVert[f.cornerStart + 2];
            const auto& p0 = sess.working->vertices[v0].position;
            const auto& p1 = sess.working->vertices[v1].position;
            const auto& p2 = sess.working->vertices[v2].position;
            accum = add(accum, cross(sub(p1, p0), sub(p2, p0)));
            if (f.cornerCount == 4) {
                const auto& p3 = sess.working->vertices[sess.working->cornerVert[f.cornerStart + 3]].position;
                accum = add(accum, cross(sub(p2,p0), sub(p3,p0)));
            }
        }
        double len = length(accum);
        if (len > 1e-15) sess.vertNormals[vi] = mul(accum, 1.0 / len);
    }
}

PGStatus validateDirtyFaces(PGSculptSessionOpaque& sess, const std::vector<uint32_t>& dirtyVerts, DiagBuilder& db) {
    double areaTol = sess.working->tolerance * sess.working->tolerance;
    const uint32_t mark = sess.nextMark();
    for (uint32_t vi : dirtyVerts) {
        if (!isFinite(sess.working->vertices[vi].position) || !isFinite(sess.working->vertices[vi].mask)) {
            db.add(PG_ERR_NONFINITE, PG_DOMAIN_VERTEX, sess.working->vertices[vi].id, "Sculpt produced non-finite vertex");
            return PG_ERR_NONFINITE;
        }
        for (uint32_t fi : sess.vertFaces[vi]) {
            if (sess.faceMark[fi] == mark) continue;
            sess.faceMark[fi] = mark;
            const auto& f = sess.working->faces[fi];
            uint32_t v0 = sess.working->cornerVert[f.cornerStart + 0];
            uint32_t v1 = sess.working->cornerVert[f.cornerStart + 1];
            uint32_t v2 = sess.working->cornerVert[f.cornerStart + 2];
            const auto& p0 = sess.working->vertices[v0].position;
            const auto& p1 = sess.working->vertices[v1].position;
            const auto& p2 = sess.working->vertices[v2].position;
            double area = 0.5 * length(cross(sub(p1, p0), sub(p2, p0)));
            if (!std::isfinite(area) || area < areaTol) {
                db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, f.id, area, areaTol, "Sculpt stroke created degenerate face");
                return PG_ERR_DEGENERATE_GEOMETRY;
            }
            if (f.cornerCount >= 4) {
                for (uint32_t k = 2; k + 1 < f.cornerCount; ++k) {
                    const auto& pa = sess.working->vertices[sess.working->cornerVert[f.cornerStart + k]].position;
                    const auto& pb = sess.working->vertices[sess.working->cornerVert[f.cornerStart + k + 1]].position;
                    double subArea = 0.5 * length(cross(sub(pa, p0), sub(pb, p0)));
                    if (!std::isfinite(subArea) || subArea < areaTol) {
                        db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_FACE, f.id, subArea, areaTol, "Sculpt stroke created degenerate face");
                        return PG_ERR_DEGENERATE_GEOMETRY;
                    }
                }
            }
        }
    }
    return PG_OK;
}

// Collect unique candidate vertices within radius of center (and mirrored center if symmetryX)
void gatherCandidates(
    PGSculptSessionOpaque& sess,
    const PGVec3d& center,
    double radius,
    bool symmetryX,
    std::vector<uint32_t>& outVerts
) {
    outVerts.clear();
    std::vector<uint32_t> triIdx;
    sess.bvh.querySphere(center, radius, triIdx);

    const uint32_t mark = sess.nextMark();
    auto take = [&](uint32_t vi) {
        if ((!sess.locked.empty() && sess.locked[vi]) || sess.vertexMark[vi] == mark) return;
        sess.vertexMark[vi] = mark;
        outVerts.push_back(vi);
    };
    const auto& tris = sess.bvh.triangles();
    for (uint32_t ti : triIdx) {
        for (int k = 0; k < 3; ++k) {
            take(tris[ti].v[k]);
        }
    }

    if (symmetryX && std::abs(center.x) > kSymPlaneEps) {
        PGVec3d mCenter{-center.x, center.y, center.z};
        triIdx.clear();
        sess.bvh.querySphere(mCenter, radius, triIdx);
        for (uint32_t ti : triIdx) {
            for (int k = 0; k < 3; ++k) {
                take(tris[ti].v[k]);
            }
        }
    }
}

// Apply a single dab internally (no rollback — caller handles atomic transaction)
void applyDabInternal(PGSculptSessionOpaque& sess, const SculptDab& dab, std::vector<uint32_t>& outDirtyVerts,
                      const std::vector<uint32_t>* footprint = nullptr) {
    const auto& [brush, worldPos, prevWorldPos, surfaceNormal, radius, strength, pressure, symmetryX, frontFaceOnly,
                 viewDirection, invert] = dab;
    auto& pass = sess.now();
    if (const double length = dist(worldPos, prevWorldPos); length > 1e-9) {
        // Ease the direction so that one uneven step of the hand does not turn a stamp around.
        const auto direction = mul(sub(worldPos, prevWorldPos), 1 / length);
        pass.stroke.direction = pass.stroke.hasDirection ? normalize(lerp(pass.stroke.direction, direction, 0.6)) : direction;
        if (lengthSq(pass.stroke.direction) < 0.5) pass.stroke.direction = direction;
        pass.stroke.hasDirection = true;
        pass.stroke.travelled += length;
    }
    if (sess.options.autoMask) startStroke(sess, dab);
    struct Count { uint32_t& dabs; ~Count() { ++dabs; } } count{pass.stroke.dabs};

    if (brush == PG_BRUSH_FACE_SET) { faceSetDab(sess, dab); return; }
    if (brush == PG_BRUSH_POSE) {
        if (!pass.pose) findPose(sess, dab);
        poseDab(sess, dab, outDirtyVerts);
        return;
    }

    PGVec3d brushN = normalize(surfaceNormal);
    if (lengthSq(brushN) < 0.5) brushN = {0, 1, 0};
    PGVec3d mirrorN{-brushN.x, brushN.y, brushN.z};
    PGVec3d viewDir = normalize(viewDirection);
    PGVec3d mirrorPos{-worldPos.x, worldPos.y, worldPos.z};
    double sign = invert ? -1.0 : 1.0;
    double effPress = std::clamp(pressure, 0.0, 2.0);
    bool brushOnSymPlane = symmetryX && (std::abs(worldPos.x) <= kSymPlaneEps);
    // On the plane the near half is the one that the stroke comes from.
    const double nearX = !brushOnSymPlane ? worldPos.x : std::abs(prevWorldPos.x) > kSymPlaneEps ? prevWorldPos.x : 1.0;

    const bool whole = sess.options.stamp && sess.options.stampWhole;
    auto falloff = [&](double distance) { return whole ? 1 - smoothRamp(0.9, 1, distance / radius) : brushFalloff(distance, radius); };
    // Automatic masks and the stamp. Exactly 1 without them.
    StampFrame frame;
    auto share = [&](uint32_t vi, const PGVec3d& p, bool mirrorSide, bool onSymPlane, bool centered) {
        // A dab or stroke start on the plane has no side of its own, so each half keeps what it started on.
        const int32_t startSide = pass.stroke.startSide;
        const bool otherHalf = symmetryX && (centered || startSide == 0) ? !onSymPlane && p.x * (startSide < 0 ? -1.0 : 1.0) < 0 : mirrorSide;
        double w = sess.options.autoMask ? autoMaskAt(sess, vi, otherHalf, onSymPlane) : 1.0;
        if (frame.stamp && w > 0) w *= frame.at(p, centered ? p.x < 0 : mirrorSide);
        return w;
    };
    double shared = 1.0; // of the vertex evaluated last

    // Helper: pick whether a vertex uses primary or mirrored brush (guarantees ZERO double displacement across X=0!)
    auto plainWeight = [&](uint32_t vi, bool& outMirrorSide, bool& outOnSymPlane) -> double {
        const PGVec3d& p = sess.working->vertices[vi].position;
        outOnSymPlane = symmetryX && (std::abs(p.x) <= kSymPlaneEps);
        outMirrorSide = symmetryX && !outOnSymPlane && !(p.x * nearX > 0.0);

        if (frontFaceOnly && lengthSq(viewDir) > 0.5) {
            // Front-facing means vertex normal opposes view ray direction (dot(n, -viewDir) > 0, i.e. dot(n, viewDir) < 0)
            // Wait: viewDirection may be camera->surface or surface->camera depending on caller; check against brush surfaceNormal!
            // If dot(viewDir, brushN) < 0, viewDir points camera->surface, so front faces have dot(vN, viewDir) <= 0.
            // If dot(viewDir, brushN) > 0, viewDir points surface->camera, so front faces have dot(vN, viewDir) >= 0.
            double refSign = (dot(viewDir, brushN) >= 0.0) ? 1.0 : -1.0;
            if (dot(sess.vertNormals[vi], outMirrorSide ? mirrorX(viewDir) : viewDir) * refSign < -0.05) {
                return 0.0;
            }
        }

        if (!symmetryX) return falloff(dist(p, worldPos));

        // Pick the side matching p.x sign (strictly closer center, continuous at X=0, zero double displacement!)
        if (outOnSymPlane) {
            return std::max(falloff(dist(p, worldPos)),
                            falloff(dist(p, mirrorPos)));
        }
        return falloff(dist(p, outMirrorSide ? mirrorPos : worldPos));
    };

    auto evaluateVertexWeight = [&](uint32_t vi, bool& mirrorSide, bool& onSymPlane) {
        const double w = plainWeight(vi, mirrorSide, onSymPlane);
        if (w <= 1e-9 || !sess.hasOptions) return w;
        shared = share(vi, sess.working->vertices[vi].position, mirrorSide, onSymPlane, brushOnSymPlane);
        return w * shared;
    };

    if (brush == PG_BRUSH_GRAB) {
        if (!pass.grabActive) {
            pass.grabPatch.clear();
            std::vector<uint32_t> found;
            if (!footprint) gatherCandidates(sess, prevWorldPos, radius, symmetryX, found);
            const auto& cands = footprint ? *footprint : found;
            frame = stampFrame(sess, dab, prevWorldPos, cands);
            // Temporarily evaluate against prevWorldPos as start of grab
            PGVec3d mPrev{-prevWorldPos.x, prevWorldPos.y, prevWorldPos.z};
            bool startOnSym = symmetryX && (std::abs(prevWorldPos.x) <= kSymPlaneEps);
            for (uint32_t vi : cands) {
                const PGVec3d& p = sess.working->vertices[vi].position;
                bool onSym = symmetryX && (std::abs(p.x) <= kSymPlaneEps);
                bool mir = false;
                double w = 0.0;
                if (!symmetryX) {
                    w = falloff(dist(p, prevWorldPos));
                } else if (onSym) {
                    w = std::max(falloff(dist(p, prevWorldPos)),
                                 falloff(dist(p, mPrev)));
                } else if (p.x * (startOnSym ? 1.0 : prevWorldPos.x) > 0.0) {
                    mir = false;
                    w = falloff(dist(p, prevWorldPos));
                } else {
                    mir = true;
                    w = falloff(dist(p, mPrev));
                }
                if (w > 1e-9 && sess.hasOptions) w *= share(vi, p, mir, onSym, startOnSym);
                if (w > 1e-9) {
                    pass.grabPatch.push_back({vi, w, mir, onSym});
                }
            }
            pass.grabActive = true;
            pass.grabOnPlane = startOnSym;
        }

        PGVec3d delta = sub(worldPos, prevWorldPos);
        if (lengthSq(delta) <= 1e-24) return;
        // A grab from the plane pulls each half toward the pointer's copy on that half.
        if (pass.grabOnPlane) delta.x = std::abs(worldPos.x) - std::abs(prevWorldPos.x);
        PGVec3d mDelta{-delta.x, delta.y, delta.z};
        double gain = std::clamp(strength * effPress, 0.0, 2.0) * sign;

        for (const auto& item : pass.grabPatch) {
            auto& v = sess.working->vertices[item.vi];
            double mFactor = 1.0 - static_cast<double>(std::clamp(v.mask, 0.0f, 1.0f));
            if (mFactor <= 1e-9) continue;
            PGVec3d d = item.mirrorSide ? mDelta : delta;
            if (item.onSymPlane) d.x = 0.0;
            v.position = add(v.position, mul(d, item.weight * gain * mFactor));
            if (item.onSymPlane) v.position.x = 0.0;
            outDirtyVerts.push_back(item.vi);
        }
        return;
    }

    std::vector<uint32_t> found;
    if (!footprint) gatherCandidates(sess, worldPos, radius, symmetryX, found);
    const auto& cands = footprint ? *footprint : found;
    if (cands.empty()) return;
    frame = stampFrame(sess, dab, worldPos, cands);

    if (brush == PG_BRUSH_LAYER || brush == PG_BRUSH_SLIDE_RELAX) {
        std::vector<std::tuple<uint32_t, double, double>> layer;
        std::vector<std::tuple<uint32_t, double, bool, bool>> slide;
        for (uint32_t vi : cands) {
            bool mir = false, onSym = false;
            const double w = evaluateVertexWeight(vi, mir, onSym);
            const double free = 1.0 - static_cast<double>(std::clamp(sess.working->vertices[vi].mask, 0.0f, 1.0f));
            if (w <= 1e-9 || free <= 1e-9) continue;
            if (brush == PG_BRUSH_LAYER) layer.emplace_back(vi, w, free * shared);
            else slide.emplace_back(vi, w * free, mir, onSym);
        }
        if (brush == PG_BRUSH_LAYER) layerDab(sess, dab, layer, outDirtyVerts);
        else slideRelaxDab(sess, dab, slide, outDirtyVerts);
        return;
    }
    if (brush == PG_BRUSH_SMOOTH) {
        // Snapshot positions before Laplacian smooth step so updates are simultaneous
        std::vector<std::pair<uint32_t, PGVec3d>> updates;
        updates.reserve(cands.size());
        for (uint32_t vi : cands) {
            bool mir = false, onSym = false;
            double w = evaluateVertexWeight(vi, mir, onSym);
            if (w <= 1e-9) continue;
            double mFactor = 1.0 - static_cast<double>(std::clamp(sess.working->vertices[vi].mask, 0.0f, 1.0f));
            if (mFactor <= 1e-9) continue;
            const auto& nbs = sess.vertNeighbors[vi];
            if (nbs.empty()) continue;
            PGVec3d avg{0, 0, 0};
            for (uint32_t nb : nbs) avg = add(avg, sess.working->vertices[nb].position);
            avg = mul(avg, 1.0 / static_cast<double>(nbs.size()));
            double alpha = std::clamp(strength * effPress * 0.5 * w * mFactor, 0.0, 0.9);
            PGVec3d np = lerp(sess.working->vertices[vi].position, avg, alpha);
            if (onSym) np.x = 0.0;
            updates.push_back({vi, np});
        }
        for (const auto& [vi, np] : updates) {
            sess.working->vertices[vi].position = np;
            outDirtyVerts.push_back(vi);
        }
        return;
    }

    // Precompute local weighted average plane for Flatten and Clay Strips brushes
    PGVec3d planeOrigin = worldPos;
    PGVec3d planeNormal = brushN;
    PGVec3d mirrorPlaneOrigin = mirrorPos;
    PGVec3d mirrorPlaneNormal = mirrorN;
    if (brush == PG_BRUSH_FLATTEN || brush == PG_BRUSH_CLAY_STRIPS || brush == PG_BRUSH_SCRAPE ||
        brush == PG_BRUSH_FILL || brush == PG_BRUSH_MULTIPLANE_SCRAPE) {
        PGVec3d sumP{0, 0, 0}, sumN{0, 0, 0};
        double sumW = 0.0;
        PGVec3d mSumP{0, 0, 0}, mSumN{0, 0, 0};
        double mSumW = 0.0;
        for (uint32_t vi : cands) {
            bool mir = false, onSym = false;
            double w = evaluateVertexWeight(vi, mir, onSym);
            if (w <= 1e-9) continue;
            const auto& p = sess.working->vertices[vi].position;
            const auto& vn = sess.vertNormals[vi];
            if (mir && !brushOnSymPlane) {
                mSumP = add(mSumP, mul(p, w));
                mSumN = add(mSumN, mul(vn, w));
                mSumW += w;
            } else {
                sumP = add(sumP, mul(p, w));
                sumN = add(sumN, mul(vn, w));
                sumW += w;
            }
        }
        if (sumW > 1e-9) {
            planeOrigin = mul(sumP, 1.0 / sumW);
            PGVec3d nAvg = normalize(sumN);
            if (lengthSq(nAvg) > 0.5) planeNormal = nAvg;
        }
        if (mSumW > 1e-9) {
            mirrorPlaneOrigin = mul(mSumP, 1.0 / mSumW);
            PGVec3d mnAvg = normalize(mSumN);
            if (lengthSq(mnAvg) > 0.5) mirrorPlaneNormal = mnAvg;
        }
        // One plane across the middle, not a ridge between two.
        if (brushOnSymPlane) { mirrorPlaneOrigin = planeOrigin; mirrorPlaneNormal = planeNormal; }
    }

    // The two planes of the multi-plane scrape meet in a line along the stroke.
    PGVec3d sideways{0, 0, 0}, mirrorSideways{0, 0, 0};
    double tiltCosine = 1, tiltSine = 0;
    if (brush == PG_BRUSH_MULTIPLANE_SCRAPE) {
        sideways = normalize(cross(planeNormal, pass.stroke.direction));
        if (!pass.stroke.hasDirection || lengthSq(sideways) < 0.5) return;
        // On the plane both halves share one plane, and only the direction is mirrored.
        mirrorSideways = brushOnSymPlane ? normalize(cross(planeNormal, mirrorX(pass.stroke.direction))) : mirrorX(sideways);
        const double tilt = 0.5 * (sess.options.planeAngle > 0 ? sess.options.planeAngle : 1.0471975512) * sign;
        tiltCosine = std::cos(tilt);
        tiltSine = std::sin(tilt);
    }

    double dispScale = strength * effPress * radius * 0.15 * sign;
    for (uint32_t vi : cands) {
        bool mir = false, onSym = false;
        double w = evaluateVertexWeight(vi, mir, onSym);
        if (w <= 1e-9) continue;

        auto& v = sess.working->vertices[vi];
        if (brush == PG_BRUSH_MASK) {
            double deltaM = strength * effPress * w * sign;
            v.mask = static_cast<float>(std::clamp(static_cast<double>(v.mask) + deltaM, 0.0, 1.0));
            sess.touched = true; // no point moved, but a reset has to bring the mask back
            continue;
        }

        double mFactor = 1.0 - static_cast<double>(std::clamp(v.mask, 0.0f, 1.0f));
        if (mFactor <= 1e-9) continue;

        const PGVec3d& cPos = mir ? mirrorPos : worldPos;
        const PGVec3d& cNorm = mir ? mirrorN : brushN;

        if (brush == PG_BRUSH_DRAW) {
            PGVec3d dir = cNorm;
            if (onSym) {
                dir.x = 0.0;
                dir = normalize(dir);
            }
            v.position = add(v.position, mul(dir, dispScale * w * mFactor));
        } else if (brush == PG_BRUSH_INFLATE) {
            PGVec3d dir = sess.vertNormals[vi];
            if (onSym) {
                dir.x = 0.0;
                dir = normalize(dir);
            }
            v.position = add(v.position, mul(dir, dispScale * w * mFactor));
        } else if (brush == PG_BRUSH_PINCH) {
            // Pull vertices tangentially toward brush center (or magnify outward when inverted)
            PGVec3d toCenter = sub(cPos, v.position);
            double nComp = dot(toCenter, cNorm);
            PGVec3d tang = sub(toCenter, mul(cNorm, nComp));
            double alpha = std::clamp(strength * effPress * 0.45 * w * mFactor, 0.0, 0.75) * sign;
            PGVec3d delta = mul(tang, alpha);
            if (onSym) delta.x = 0.0;
            v.position = add(v.position, delta);
        } else if (brush == PG_BRUSH_CREASE) {
            // Sharpen crease: pinch tangentially + carve inward along -normal (inverted pushes ridge out)
            PGVec3d toCenter = sub(cPos, v.position);
            double nComp = dot(toCenter, cNorm);
            PGVec3d tang = sub(toCenter, mul(cNorm, nComp));
            double pinchAlpha = std::clamp(strength * effPress * 0.35 * w * mFactor, 0.0, 0.65);
            PGVec3d nDir = cNorm;
            if (onSym) {
                tang.x = 0.0;
                nDir.x = 0.0;
                nDir = normalize(nDir);
            }
            // Note: standard Crease carves INWARD (-dispScale), inverted raises a sharp ridge (+dispScale)
            PGVec3d carve = mul(nDir, -dispScale * 1.15 * w * mFactor);
            v.position = add(v.position, add(mul(tang, pinchAlpha), carve));
        } else if (brush == PG_BRUSH_CLAY_STRIPS) {
            // Raise vertices smoothly toward an elevated flat clay plateau above the local tangent plane
            const PGVec3d& pOrig = mir ? mirrorPlaneOrigin : planeOrigin;
            PGVec3d pNorm = mir ? mirrorPlaneNormal : planeNormal;
            if (onSym) {
                pNorm.x = 0.0;
                pNorm = normalize(pNorm);
            }
            double plateauOffset = radius * 0.14 * std::clamp(strength * effPress, 0.05, 1.5) * sign;
            PGVec3d targetOrigin = add(pOrig, mul(pNorm, plateauOffset));
            double signedDist = dot(sub(v.position, targetOrigin), pNorm);
            // Pull vertices below plateau up to the clay strip plateau (or carve if inverted)
            bool shouldMove = (sign >= 0.0) ? (signedDist < 0.0) : (signedDist > 0.0);
            if (shouldMove) {
                double alpha = std::clamp(strength * effPress * 0.65 * w * mFactor, 0.0, 0.85);
                v.position = add(v.position, mul(pNorm, -signedDist * alpha));
            }
        } else if (brush == PG_BRUSH_FLATTEN) {
            // Project vertices smoothly onto the local average tangent plane
            const PGVec3d& pOrig = mir ? mirrorPlaneOrigin : planeOrigin;
            PGVec3d pNorm = mir ? mirrorPlaneNormal : planeNormal;
            if (onSym) {
                pNorm.x = 0.0;
                pNorm = normalize(pNorm);
            }
            double signedDist = dot(sub(v.position, pOrig), pNorm);
            double alpha = std::clamp(strength * effPress * 0.60 * w * mFactor, 0.0, 0.85);
            v.position = add(v.position, mul(pNorm, -signedDist * alpha));
        } else if (brush == PG_BRUSH_SNAKE_HOOK) {
            // Pulls and extends organic tendrils/horns dynamically along stroke delta with tapered tip lift
            PGVec3d delta = sub(worldPos, prevWorldPos);
            PGVec3d d = mir ? PGVec3d{-delta.x, delta.y, delta.z} : delta;
            if (onSym) d.x = 0.0;
            double gain = std::clamp(strength * effPress * 0.95, 0.0, 1.5) * w * mFactor;
            PGVec3d lift = mul(cNorm, dispScale * 0.35 * w * w * mFactor);
            if (onSym) lift.x = 0.0;
            v.position = add(v.position, add(mul(d, gain), lift));
        } else if (brush == PG_BRUSH_TWIST) {
            // Rodrigues rotation around local brush surface normal for vortex/spiral sculpting
            PGVec3d rel = sub(v.position, cPos);
            PGVec3d axis = cNorm;
            if (onSym) { axis = PGVec3d{1.0, 0.0, 0.0}; }
            double theta = strength * effPress * 0.55 * w * mFactor * sign * (mir ? -1.0 : 1.0);
            double ct = std::cos(theta);
            double st = std::sin(theta);
            PGVec3d kCrossR = cross(axis, rel);
            double kDotR = dot(axis, rel);
            PGVec3d rotated = add(add(mul(rel, ct), mul(kCrossR, st)), mul(axis, kDotR * (1.0 - ct)));
            v.position = add(cPos, rotated);
        } else if (brush == PG_BRUSH_ELASTIC_GRAB) {
            // Wide smooth elastic volume-preserving pull (Kelvinlet-inspired Gaussian decay)
            PGVec3d delta = sub(worldPos, prevWorldPos);
            PGVec3d d = mir ? PGVec3d{-delta.x, delta.y, delta.z} : delta;
            double dNorm = dist(v.position, cPos) / std::max(radius, 1e-6);
            double elasticW = std::exp(-2.2 * dNorm * dNorm);
            double gain = std::clamp(strength * effPress * 0.85, 0.0, 1.5) * elasticW * mFactor * shared;
            if (onSym) d.x = 0.0;
            v.position = add(v.position, mul(d, gain));
        } else if (brush == PG_BRUSH_SCRAPE) {
            // Hard-surface chisel: shaves peaks strictly above tangent plane (leaves valleys untouched)
            const PGVec3d& pOrig = mir ? mirrorPlaneOrigin : planeOrigin;
            PGVec3d pNorm = mir ? mirrorPlaneNormal : planeNormal;
            if (onSym) {
                pNorm.x = 0.0;
                pNorm = normalize(pNorm);
            }
            double signedDist = dot(sub(v.position, pOrig), pNorm);
            bool shouldScrape = (sign >= 0.0) ? (signedDist > 0.0) : (signedDist < 0.0);
            if (shouldScrape) {
                double alpha = std::clamp(strength * effPress * 0.72 * w * mFactor, 0.0, 0.90);
                v.position = add(v.position, mul(pNorm, -signedDist * alpha));
            }
        } else if (brush == PG_BRUSH_CLOTH_FOLD) {
            // Drapery/cloth wrinkle folds orthogonal to stroke direction
            PGVec3d delta = sub(worldPos, prevWorldPos);
            PGVec3d dir = lengthSq(delta) > 1e-12 ? normalize(delta) : PGVec3d{1.0, 0.0, 0.0};
            PGVec3d foldAxis = normalize(cross(cNorm, dir));
            if (brushOnSymPlane) foldAxis = normalize(cross(brushN, dir));
            if (lengthSq(foldAxis) < 0.25) foldAxis = PGVec3d{0.0, 0.0, 1.0};
            if (brushOnSymPlane && mir) foldAxis = mirrorX(foldAxis);
            double phase = dot(sub(v.position, cPos), foldAxis) * (7.8539816 / std::max(radius, 1e-4));
            double wave = std::sin(phase);
            PGVec3d nDir = cNorm;
            if (onSym) { nDir.x = 0.0; nDir = normalize(nDir); }
            v.position = add(v.position, mul(nDir, dispScale * 1.1 * wave * w * mFactor));
        } else if (brush == PG_BRUSH_BLOB) {
            // Swell like a ball: up along the brush and outward from its center
            PGVec3d out = sub(v.position, cPos);
            out = sub(out, mul(cNorm, dot(out, cNorm)));
            const double spread = std::clamp(strength * effPress * 0.2 * w * mFactor, 0.0, 0.4) * sign;
            v.position = add(v.position, add(mul(cNorm, dispScale * 1.2 * w * mFactor), mul(out, spread)));
        } else if (brush == PG_BRUSH_FILL) {
            // The opposite of Scrape: raises hollows to the local plane and leaves peaks
            const bool flip = mir && !brushOnSymPlane;
            const PGVec3d pNorm = flip ? mirrorX(planeNormal) : planeNormal;
            const double height = dot(sub(v.position, flip ? mirrorX(planeOrigin) : planeOrigin), pNorm);
            if (sign >= 0.0 ? height < 0.0 : height > 0.0) {
                const double alpha = std::clamp(strength * effPress * 0.72 * w * mFactor, 0.0, 0.90);
                v.position = add(v.position, mul(pNorm, -height * alpha));
            }
        } else if (brush == PG_BRUSH_NUDGE) {
            // Shift the surface along itself with the stroke
            PGVec3d d = sub(worldPos, prevWorldPos);
            if (mir) d.x = -d.x;
            const PGVec3d& n = sess.vertNormals[vi];
            d = sub(d, mul(n, dot(d, n)));
            v.position = add(v.position, mul(d, std::clamp(strength * effPress, 0.0, 1.0) * w * mFactor * sign));
        } else if (brush == PG_BRUSH_MULTIPLANE_SCRAPE) {
            const bool flip = mir && !brushOnSymPlane;
            const PGVec3d n = flip ? mirrorX(planeNormal) : planeNormal, side = mir ? mirrorSideways : sideways;
            const PGVec3d q = sub(v.position, flip ? mirrorX(planeOrigin) : planeOrigin);
            const PGVec3d tilted = add(mul(n, tiltCosine), mul(side, dot(q, side) >= 0 ? tiltSine : -tiltSine));
            const double height = dot(q, tilted);
            if (height > 0.0) {
                const double alpha = std::clamp(strength * effPress * 0.72 * w * mFactor, 0.0, 0.90);
                v.position = add(v.position, mul(tilted, -height * alpha));
            }
        }
        if (onSym) v.position.x = 0.0;
        outDirtyVerts.push_back(vi);
    }
}

void updateWorkingBounds(PGMeshOpaque& mesh) {
    AABB3d box;
    for (const auto& v : mesh.vertices) box.expand(v.position);
    if (box.valid()) {
        mesh.cachedBounds.min = box.min;
        mesh.cachedBounds.max = box.max;
        mesh.cachedBounds.valid = true;
    }
}

} // namespace

// ============================================================================
// C API: Sculpt Engine
// ============================================================================

static PGStatus beginSculpt(PGMeshRef mesh, PGSculptSessionRef* outSession, PGDiagnosticList* outDiagnostics,
                            bool multires, const uint32_t* hidden, size_t hiddenCount) {
    if (!mesh || !outSession) return PG_ERR_INVALID_ARGUMENT;
    *outSession = nullptr;
    if (mesh->readOnlyPreview) {
        DiagBuilder db;
        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "Cannot sculpt a read-only preview mesh");
        db.flush(outDiagnostics);
        return PG_ERR_UNSUPPORTED_OPERATION;
    }

    try {
        // The fixed-resolution API keeps its triangle-only contract.
        for (const auto& f : mesh->faces) {
            if (f.cornerCount != (multires ? 4 : 3)) {
                DiagBuilder db;
                db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, f.id, static_cast<double>(f.cornerCount), 3.0,
                       "Sculpt requires a triangulated mesh; commit triangulation first");
                db.flush(outDiagnostics);
                return PG_ERR_UNSUPPORTED_OPERATION;
            }
        }

        auto sess = std::make_unique<PGSculptSessionOpaque>();
        pg_mesh_retain(mesh);
        sess->original = mesh;
        sess->level = multires;
        sess->working = mesh->copyForVertexEdit(mesh->vertices).release();

        size_t nv = sess->working->vertices.size();
        sess->vertNeighbors.resize(nv);
        sess->vertFaces.resize(nv);

        for (uint32_t ei = 0; ei < sess->working->edges.size(); ++ei) {
            const auto& e = sess->working->edges[ei];
            uint32_t v0 = sess->working->vertIndex.at(e.v0);
            uint32_t v1 = sess->working->vertIndex.at(e.v1);
            sess->vertNeighbors[v0].push_back(v1);
            sess->vertNeighbors[v1].push_back(v0);
        }
        for (uint32_t fi = 0; fi < sess->working->faces.size(); ++fi) {
            const auto& f = sess->working->faces[fi];
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                uint32_t vi = sess->working->vertIndex.at(sess->working->corners[f.cornerStart + k].vertexID);
                sess->vertFaces[vi].push_back(fi);
            }
        }

        sess->vertNormals = computeVertexNormals(*sess->working);
        sess->bvh.build(*sess->working);

        // The hidden part of a triangle sculpt is stored in its faces.
        for (const auto& f : mesh->faces) if (f.flags & PG_FACE_SCULPT_HIDDEN) {
            sess->locked.resize(nv, 0);
            for (uint32_t k = 0; k < f.cornerCount; ++k) sess->locked[mesh->cornerVert[f.cornerStart + k]] = 1;
        }

        if (multires) {
            sess->locked.resize(nv,0);
            if (hiddenCount > mesh->faces.size() || (hiddenCount && !hidden)) return PG_ERR_INVALID_ARGUMENT;
            for (size_t i = 0; i < hiddenCount; ++i) {
                if (hidden[i] >= mesh->faces.size()) return PG_ERR_INVALID_ARGUMENT;
                const auto& f = mesh->faces[hidden[i]];
                for (uint32_t k = 0; k < f.cornerCount; ++k) sess->locked[mesh->cornerVert[f.cornerStart+k]] = 1;
            }
        }
        // Build parent & vertex-to-leaf index for all sculpt sessions so every dab uses O(dirty log N) refitDirty.
        {
            const auto& nodes = sess->bvh.nodes();
            sess->parent.resize(nodes.size(), 0);
            const auto& triangles = sess->bvh.triangles();
            sess->vertexLeaves.build(nv, [&](auto emit) {
                for (uint32_t i = 0; i < nodes.size(); ++i) {
                    const auto& n = nodes[i];
                    if (n.isLeaf()) {
                        for (uint32_t j = n.firstTri; j < n.firstTri + n.triCount; ++j)
                            for (uint32_t v : triangles[j].v) emit(v, i);
                    } else {
                        sess->parent[n.left] = i;
                        sess->parent[n.right] = i;
                    }
                }
            });
        }
        *outSession = sess.release();
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

PGStatus pg_sculpt_session_begin(PGMeshRef mesh, PGSculptSessionRef* out, PGDiagnosticList* diagnostics) {
    return beginSculpt(mesh, out, diagnostics, false, nullptr, 0);
}

PGStatus pg_multires_session_begin(PGMeshRef mesh, const uint32_t* hidden, size_t count,
                                   PGSculptSessionRef* out, PGDiagnosticList* diagnostics) {
    return beginSculpt(mesh, out, diagnostics, true, hidden, count);
}

PGStatus pg_sculpt_session_dab(
    PGSculptSessionRef session,
    PGSculptBrush brush,
    PGVec3d worldPos,
    PGVec3d prevWorldPos,
    PGVec3d surfaceNormal,
    double radius,
    double strength,
    double pressure,
    bool symmetryX,
    bool frontFaceOnly,
    PGVec3d viewDirection,
    bool invert,
    PGDiagnosticList* outDiagnostics
) {
    if (!session || !session->working) return PG_ERR_INVALID_ARGUMENT;
    if (!isFinite(worldPos) || !isFinite(prevWorldPos) || !isFinite(surfaceNormal) ||
        !isFinite(radius) || !isFinite(strength) || !isFinite(pressure) || radius <= 1e-9 || strength < 0.0) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_VERTEX, 0, radius, 1e-9, "Invalid sculpt dab parameters");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    try {
        // Limit the rollback journal to the brush footprint, including the
        // original grab patch when the cursor has moved away from it.
        const SculptDab dab{brush, worldPos, prevWorldPos, surfaceNormal, radius, strength, pressure,
                            symmetryX, frontFaceOnly, viewDirection, invert};
        std::vector<uint32_t> candidates;
        const auto stroke = session->now().stroke;
        if (brush == PG_BRUSH_GRAB && session->now().grabActive) {
            for (const auto& item : session->now().grabPatch) candidates.push_back(item.vi);
        } else if (brush == PG_BRUSH_POSE) {
            if (!session->now().pose) findPose(*session, dab);
            if (session->now().pose) for (const auto& item : session->now().pose->items) candidates.push_back(item.vi);
        } else if (brush != PG_BRUSH_FACE_SET) {
            gatherCandidates(*session, brush == PG_BRUSH_GRAB ? prevWorldPos : worldPos, radius, symmetryX, candidates);
        }
        std::vector<PGVertexRecord> backup;
        backup.reserve(candidates.size());
        for (uint32_t vi : candidates) backup.push_back(session->working->vertices[vi]);
        std::vector<float> layer(brush == PG_BRUSH_LAYER ? candidates.size() : 0);
        if (!session->layer.empty()) for (size_t i = 0; i < layer.size(); ++i) layer[i] = session->layer[candidates[i]];
        std::vector<uint32_t> dirty;
        // The rollback journal has already walked this exact brush footprint.
        applyDabInternal(*session, dab, dirty, &candidates);

        if (!dirty.empty()) {
            DiagBuilder db;
            PGStatus st = validateDirtyFaces(*session, dirty, db);
            if (st != PG_OK) {
                for (size_t i = 0; i < candidates.size(); ++i) session->working->vertices[candidates[i]] = backup[i];
                for (size_t i = 0; i < layer.size(); ++i) session->layer[candidates[i]] = layer[i];
                session->now().stroke = stroke;
                db.flush(outDiagnostics);
                return st;
            }
            session->touched = true;
            recomputeVertNormalsFor(*session, dirty);
            if (session->parent.empty()) {
                updateWorkingBounds(*session->working);
                session->bvh.refit(session->working->vertices);
            } else {
                // No face traversal overlaps the refit. A fresh generation lets the BVH
                // reuse the face marks without allocating a hash node for every ancestor.
                const auto mark = session->nextMark();
                auto& visited = session->faceMark;
                if (visited.size() < session->parent.size()) visited.resize(session->parent.size());
                std::vector<uint32_t> ordered;
                ordered.reserve(dirty.size());
                for (uint32_t v : dirty) {
                    for (uint32_t leaf : session->vertexLeaves[v]) {
                        uint32_t i = leaf;
                        while (visited[i] != mark) {
                            visited[i] = mark;
                            ordered.push_back(i);
                            if (i == 0) break;
                            i = session->parent[i];
                        }
                    }
                }
                std::sort(ordered.rbegin(),ordered.rend());
                session->bvh.refitDirty(session->working->vertices, ordered);
                const auto& bounds = session->bvh.nodes().front().bounds;
                session->working->cachedBounds = {bounds.min, bounds.max, true};
            }
        }
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

PGStatus pg_sculpt_session_stroke(
    PGSculptSessionRef session,
    PGSculptBrush brush,
    const PGVec3d* points,
    const PGVec3d* normals,
    const double* pressures,
    size_t sampleCount,
    double radius,
    double strength,
    bool symmetryX,
    bool frontFaceOnly,
    PGVec3d viewDirection,
    bool invert,
    PGDiagnosticList* outDiagnostics
) {
    if (!session || !session->working || !points || sampleCount == 0) return PG_ERR_INVALID_ARGUMENT;
    if (!isFinite(radius) || !isFinite(strength) || radius <= 1e-9 || strength < 0.0) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_VERTEX, 0, radius, 1e-9, "Invalid sculpt stroke parameters");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    for (size_t i = 0; i < sampleCount; ++i) {
        if (!isFinite(points[i]) || (normals && !isFinite(normals[i])) || (pressures && !isFinite(pressures[i]))) {
            DiagBuilder db;
            db.add(PG_ERR_NONFINITE, PG_DOMAIN_VERTEX, 0, "Non-finite sculpt stroke sample");
            db.flush(outDiagnostics);
            return PG_ERR_NONFINITE;
        }
    }

    try {
        // Atomic snapshot for rollback on invalid stroke
        std::vector<PGVertexRecord> backupVerts = session->working->vertices;
        std::vector<PGVec3d> backupNormals = session->vertNormals;
        PGBounds3d backupBounds = session->working->cachedBounds;
        std::vector<float> backupLayer = session->layer;

        session->restart();

        double maxSpacing = std::max(1e-6, 0.25 * radius);
        std::vector<uint32_t> allDirty;

        auto getN = [&](size_t i) -> PGVec3d { return normals ? normals[i] : PGVec3d{0, 1, 0}; };
        auto getP = [&](size_t i) -> double  { return pressures ? pressures[i] : 1.0; };

        if (sampleCount == 1) {
            applyDabInternal(*session, {brush, points[0], points[0], getN(0), radius, strength, getP(0),
                                        symmetryX, frontFaceOnly, viewDirection, invert}, allDirty);
        } else {
            for (size_t i = 1; i < sampleCount; ++i) {
                PGVec3d p0 = points[i - 1], p1 = points[i];
                PGVec3d n0 = getN(i - 1),   n1 = getN(i);
                double pr0 = getP(i - 1),   pr1 = getP(i);
                double segLen = dist(p0, p1);
                size_t steps = std::max<size_t>(1, static_cast<size_t>(std::ceil(segLen / maxSpacing)));

                PGVec3d prevStepPos = p0;
                for (size_t s = 1; s <= steps; ++s) {
                    double t = static_cast<double>(s) / static_cast<double>(steps);
                    PGVec3d curPos = lerp(p0, p1, t);
                    PGVec3d curN = normalize(lerp(n0, n1, t));
                    double curPr = pr0 + (pr1 - pr0) * t;

                    std::vector<uint32_t> stepDirty;
                    applyDabInternal(*session, {brush, curPos, prevStepPos, curN, radius, strength, curPr,
                                                symmetryX, frontFaceOnly, viewDirection, invert}, stepDirty);
                    if (!stepDirty.empty()) {
                        recomputeVertNormalsFor(*session, stepDirty);
                        if (!session->parent.empty()) {
                            const auto mark = session->nextMark();
                            auto& visited = session->faceMark;
                            if (visited.size() < session->parent.size()) visited.resize(session->parent.size());
                            std::vector<uint32_t> ordered;
                            ordered.reserve(stepDirty.size());
                            for (uint32_t v : stepDirty) {
                                for (uint32_t leaf : session->vertexLeaves[v]) {
                                    uint32_t idx = leaf;
                                    while (visited[idx] != mark) {
                                        visited[idx] = mark;
                                        ordered.push_back(idx);
                                        if (idx == 0) break;
                                        idx = session->parent[idx];
                                    }
                                }
                            }
                            std::sort(ordered.rbegin(), ordered.rend());
                            session->bvh.refitDirty(session->working->vertices, ordered);
                        }
                        allDirty.insert(allDirty.end(), stepDirty.begin(), stepDirty.end());
                    }
                    prevStepPos = curPos;
                }
            }
        }

        session->restart();

        if (!allDirty.empty()) {
            std::sort(allDirty.begin(), allDirty.end());
            allDirty.erase(std::unique(allDirty.begin(), allDirty.end()), allDirty.end());

            DiagBuilder db;
            PGStatus st = validateDirtyFaces(*session, allDirty, db);
            if (st != PG_OK) {
                // Atomic rollback!
                session->working->vertices = std::move(backupVerts);
                session->vertNormals = std::move(backupNormals);
                session->layer = std::move(backupLayer);
                session->working->cachedBounds = backupBounds;
                session->bvh.refit(session->working->vertices);
                db.flush(outDiagnostics);
                return st;
            }
            session->touched = true;
            if (!session->parent.empty()) {
                const auto mark = session->nextMark();
                auto& visited = session->faceMark;
                if (visited.size() < session->parent.size()) visited.resize(session->parent.size());
                std::vector<uint32_t> ordered;
                ordered.reserve(allDirty.size());
                for (uint32_t v : allDirty) {
                    for (uint32_t leaf : session->vertexLeaves[v]) {
                        uint32_t idx = leaf;
                        while (visited[idx] != mark) {
                            visited[idx] = mark;
                            ordered.push_back(idx);
                            if (idx == 0) break;
                            idx = session->parent[idx];
                        }
                    }
                }
                std::sort(ordered.rbegin(), ordered.rend());
                session->bvh.refitDirty(session->working->vertices, ordered);
                const auto& bounds = session->bvh.nodes().front().bounds;
                session->working->cachedBounds = {bounds.min, bounds.max, true};
            } else {
                updateWorkingBounds(*session->working);
                session->bvh.refit(session->working->vertices);
            }
        }
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

PGMeshRef pg_sculpt_session_snapshot(PGSculptSessionRef session) {
    if (!session || !session->working) return nullptr;
    try {
        return session->working->copyForVertexEdit(session->working->vertices).release();
    } catch (...) {
        return nullptr;
    }
}

PGStatus pg_sculpt_session_finish(PGSculptSessionRef session, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics) {
    if (!session || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    try {
        // Finish consumes the private working copy. Earlier preview snapshots
        // own their vertex buffers independently, so no final clone is needed.
        std::unique_ptr<PGMeshOpaque> result(session->working);
        session->working = nullptr;
        PGStatus st = publishSculptClone(*session->original, std::move(result), outMesh, outDiagnostics, session->level);
        delete session;
        return st;
    } catch (const std::exception& e) {
        delete session;
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        delete session;
        return handleUnknownException(outDiagnostics);
    }
}

void pg_sculpt_session_cancel(PGSculptSessionRef session) {
    delete session;
}
