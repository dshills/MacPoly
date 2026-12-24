#include "pg_sculpt_validation.hpp"

using namespace pg;

namespace {
// Keep a repeatable corner as the tangent anchor. Rotating the cage rotates
// all three displacement axes without changing the authored scalar amplitudes.
struct Frame {
    PGVec3d x{}, y{}, z{};
    bool build(const PGMeshOpaque& mesh, uint32_t vi) {
        const auto incident = mesh.vertexCorners[vi];
        if (incident.empty()) return false;
        const auto p = mesh.vertices[vi].position;
        auto direction = [&](uint32_t c) {
            return sub(mesh.vertices[mesh.cornerVert[c]].position, p);
        };
        for (uint32_t c : incident) {
            z = add(z, cross(direction(mesh.cornerNext[c]), direction(mesh.cornerPrev[c])));
        }
        z = normalize(z);
        for (uint32_t c : incident) {
            y = normalize(cross(z, direction(mesh.cornerNext[c])));
            if (lengthSq(y) > 0.5) {
                x = cross(y,z);
                return true;
            }
        }
        return false;
    }
    PGVec3d encode(PGVec3d d) const { return {dot(x,d), dot(y,d), dot(z,d)}; }
    PGVec3d decode(PGVec3d d) const { return add(mul(x,d.x), add(mul(y,d.y), mul(z,d.z))); }
};

bool compatible(const PGMeshOpaque& a, const PGMeshOpaque& b) {
    return a.vertices.size() == b.vertices.size() && a.faces.size() == b.faces.size()
        && a.cornerVert == b.cornerVert && a.cornerNext == b.cornerNext;
}

// Closest point using vertex, edge and interior Voronoi regions. The return
// value contains barycentric weights, including for samples on boundaries.
PGVec3d barycentric(PGVec3d p, PGVec3d a, PGVec3d b, PGVec3d c) {
    const auto ab = sub(b,a), ac = sub(c,a), ap = sub(p,a);
    const double d1 = dot(ab,ap), d2 = dot(ac,ap);
    if (d1 <= 0 && d2 <= 0) return {1,0,0};
    const auto bp = sub(p,b);
    const double d3 = dot(ab,bp), d4 = dot(ac,bp);
    if (d3 >= 0 && d4 <= d3) return {0,1,0};
    const double vc = d1*d4 - d3*d2;
    if (vc <= 0 && d1 >= 0 && d3 <= 0) {
        const double t = d1 / (d1 - d3);
        return {1-t,t,0};
    }
    const auto cp = sub(p,c);
    const double d5 = dot(ab,cp), d6 = dot(ac,cp);
    if (d6 >= 0 && d5 <= d6) return {0,0,1};
    const double vb = d5*d2 - d1*d6;
    if (vb <= 0 && d2 >= 0 && d6 <= 0) {
        const double t = d2 / (d2 - d6);
        return {1-t,0,t};
    }
    const double va = d3*d6 - d5*d4;
    if (va <= 0 && d4 >= d3 && d5 >= d6) {
        const double t = (d4-d3)/((d4-d3)+(d5-d6));
        return {0,1-t,t};
    }
    const double inv = 1 / (va+vb+vc);
    return {va*inv, vb*inv, vc*inv};
}
}

PGStatus pg_multires_capture(PGMeshRef rest, PGMeshRef deformed, PGMultiresPatch* patches,
                             size_t capacity, size_t* written) {
    if (!written || !rest || !deformed || (!patches && capacity) || !compatible(*rest, *deformed))
        return PG_ERR_INVALID_ARGUMENT;
    size_t count = 0;
    for (uint32_t i = 0; i < rest->vertices.size(); ++i) {
        const auto& a = rest->vertices[i];
        const auto& b = deformed->vertices[i];
        const auto d = sub(b.position, a.position);
        if (lengthSq(d) <= 1e-30 && b.mask == a.mask) continue;
        if (count < capacity) {
            Frame frame;
            if (!frame.build(*rest,i)) return PG_ERR_DEGENERATE_GEOMETRY;
            patches[count] = {i, frame.encode(d), double(b.mask) - double(a.mask)};
        }
        ++count;
    }
    *written = count;
    return patches && count > capacity ? PG_ERR_LIMIT_EXCEEDED : PG_OK;
}

PGStatus pg_multires_restore(PGMeshRef rest, const PGMultiresPatch* patches, size_t count,
                             PGMeshRef* result, PGDiagnosticList* diagnostics) {
    if (result) *result = nullptr;
    if (!result || !rest || rest->readOnlyPreview || (!patches && count) || count > rest->vertices.size())
        return PG_ERR_INVALID_ARGUMENT;
    try {
        std::unique_ptr<PGMeshOpaque> candidate(pg_mesh_clone(rest));
        if (!candidate) return PG_ERR_OUT_OF_MEMORY;
        for (size_t i = 0; i < count; ++i) {
            const auto& patch = patches[i];
            if (patch.vertex >= candidate->vertices.size() || (i && patches[i-1].vertex >= patch.vertex) ||
                !isFinite(patch.delta) || !(std::abs(patch.maskDelta) <= 1)) return PG_ERR_INVALID_ARGUMENT;
            Frame frame;
            if (!frame.build(*rest, patch.vertex)) return PG_ERR_DEGENERATE_GEOMETRY;
            auto& v = candidate->vertices[patch.vertex];
            v.position = add(v.position, frame.decode(patch.delta));
            v.mask = static_cast<float>(std::clamp(double(v.mask) + patch.maskDelta, 0.0, 1.0));
        }
        candidate->refreshBounds();
        return publishSculptClone(*rest, std::move(candidate), result, diagnostics, true);
    } catch (const std::exception& e) { return handleStdException(e, diagnostics); }
    catch (...) { return handleUnknownException(diagnostics); }
}

PGStatus pg_multires_reproject(PGMeshRef rest, PGMeshRef deformed, PGMeshRef target, double tolerance,
                               PGMeshRef* result, PGDiagnosticList* diagnostics) {
    if (result) *result = nullptr;
    if (!result || !rest || !deformed || !target || !compatible(*rest,*deformed) ||
        target->readOnlyPreview || !std::isfinite(tolerance) || tolerance <= 0)
        return PG_ERR_INVALID_ARGUMENT;
    try {
        TriangleBVH bvh;
        bvh.build(*rest);
        std::unique_ptr<PGMeshOpaque> candidate(pg_mesh_clone(target));
        if (!candidate) return PG_ERR_OUT_OF_MEMORY;
        std::vector<uint32_t> hits;
        size_t work = 0;
        for (auto& v : candidate->vertices) {
            hits.clear();
            bvh.querySphere(v.position, tolerance, hits);
            work += hits.size();
            if (work > 50000000) return PG_ERR_LIMIT_EXCEEDED;
            bool found = false;
            double best = tolerance * tolerance;
            PGVec3d offset{};
            double mask = 0;
            for (uint32_t index : hits) {
                const auto& t = bvh.triangles()[index];
                const auto a = rest->vertices[t.v[0]].position;
                const auto b = rest->vertices[t.v[1]].position;
                const auto c = rest->vertices[t.v[2]].position;
                const auto w = barycentric(v.position,a,b,c);
                const auto q = add(mul(a,w.x), add(mul(b,w.y), mul(c,w.z)));
                const auto distance = distSq(q, v.position);
                if (!isFinite(w) || distance > best || (found && distance == best)) continue;
                found = true;
                best = distance;
                const auto& x = deformed->vertices[t.v[0]];
                const auto& y = deformed->vertices[t.v[1]];
                const auto& z = deformed->vertices[t.v[2]];
                offset = add(mul(sub(x.position,a),w.x), add(mul(sub(y.position,b),w.y), mul(sub(z.position,c),w.z)));
                mask = x.mask*w.x + y.mask*w.y + z.mask*w.z;
                if (distance == 0) break;
            }
            if (!found) return PG_ERR_INVALID_ARGUMENT;
            v.position = add(v.position,offset);
            v.mask = static_cast<float>(std::clamp(mask,0.0,1.0));
        }
        candidate->refreshBounds();
        const auto status = validateLevel(candidate.get(), diagnostics);
        if (status == PG_OK) *result = candidate.release();
        return status;
    } catch (const std::exception& e) { return handleStdException(e, diagnostics); }
    catch (...) { return handleUnknownException(diagnostics); }
}
