#include "pg_mesh_internal.hpp"
#include <memory>

using namespace pg;

namespace {

bool valid(PGLatticeAxis axis) {
    return axis.count >= 1 && axis.count <= 64 && axis.interpolation <= PG_LATTICE_BSPLINE;
}

// Tap weights and derivatives for a single axis. Clamp each index, rather
// than clamping the sample to the hull. A cubic basis extends one cell beyond it.
struct Stencil {
    struct Tap {
        uint32_t index;
        double weight, derivative;
    };
    Tap taps[4]{};
    int count{};

    Stencil(PGLatticeAxis axis, double coord, uint32_t stride) {
        const int last = int(axis.count) - 1;
        const double x = std::clamp(coord + last * .5, -1., last + 1.);
        const int cell = int(std::floor(x));
        const double t = x-cell, s = 1-t;
        auto tap = [&](int delta, double value, double derivative) {
            const uint32_t index = std::clamp(cell + delta, 0, last) * stride;
            if (count && taps[count-1].index == index) {
                taps[count-1].weight += value;
                taps[count-1].derivative += derivative;
            } else {
                taps[count++] = {index, value, derivative};
            }
        };
        if (!last) {
            tap(0, 1, 0);
        } else if (axis.interpolation == PG_LATTICE_LINEAR) {
            tap(0, s, -1);
            tap(1, t, 1);
        } else if (axis.interpolation == PG_LATTICE_BSPLINE) {
            tap(-1, s*s*s/6, -s*s/2);
            tap(0, (4-6*t*t+3*t*t*t)/6, -2*t + 1.5*t*t);
            tap(1, (4-6*s*s+3*s*s*s)/6, 2*s - 1.5*s*s);
            tap(2, t*t*t/6, t*t/2);
        } else {
            const double tension = axis.interpolation == PG_LATTICE_CARDINAL ? .71 : .5;
            auto middle = [&](double x) { return 1 + x*x*((tension-3)+(2-tension)*x); };
            auto slope = [&](double x) { return x*(2*(tension-3)+3*(2-tension)*x); };
            tap(-1, -tension*t*s*s, tension*s*(3*t-1));
            tap(0, middle(t), slope(t));
            tap(1, middle(s), -slope(s));
            tap(2, -tension*s*t*t, tension*t*(3*t-2));
        }
    }
};

struct Displacement {
    PGVec3d value{}, du{}, dv{}, dw{};

    Displacement(const Stencil& u, const Stencil& v, const Stencil& w, const PGVec3d* offsets) {
        for (int k = 0; k < w.count; ++k) {
            const auto z = w.taps[k];
            for (int j = 0; j < v.count; ++j) {
                const auto y = v.taps[j];
                const auto row = offsets + y.index + z.index;
                PGVec3d displacement{}, derivative{};
                for (int i = 0; i < u.count; ++i) {
                    const auto x = u.taps[i];
                    displacement = add(displacement, mul(row[x.index], x.weight));
                    derivative = add(derivative, mul(row[x.index], x.derivative));
                }
                value = add(value, mul(displacement, y.weight*z.weight));
                du = add(du, mul(derivative, y.weight*z.weight));
                dv = add(dv, mul(displacement, y.derivative*z.weight));
                dw = add(dw, mul(displacement, y.weight*z.derivative));
            }
        }
    }

    // Differentiate p + strength*M*offset(M^-1*p) in source coordinates.
    PGMat4d jacobian(const PGMat4d& transform, const double inverseTranspose[9], double strength) const {
        auto matrix = mat4Identity();
        for (int column = 0; column < 3; ++column) {
            const auto basis = inverseTranspose + column*3;
            const auto local = add(mul(du,basis[0]), add(mul(dv,basis[1]),mul(dw,basis[2])));
            const auto d = mul(mat4TransformVector(transform, local), strength);
            matrix.m[column*4] += d.x;
            matrix.m[column*4+1] += d.y;
            matrix.m[column*4+2] += d.z;
        }
        return matrix;
    }
};

PGStatus rejection(PGStatus status, const char* message, PGDiagnosticList* diagnostics, uint64_t id = 0) {
    DiagBuilder errors;
    errors.add(status, PG_DOMAIN_VERTEX, id, message);
    errors.flush(diagnostics);
    return status;
}

} // namespace

PGStatus pg_mesh_apply_lattice(PGMeshRef source, PGLatticeAxis u, PGLatticeAxis v, PGLatticeAxis w,
                               const PGVec3d* offsets, size_t offsetCount, PGMat4d transform,
                               double strength, PGMeshRef* out, PGDiagnosticList* diagnostics) {
    if (out) *out = nullptr;
    try {
        PGTraceSpan trace("Lattice.evaluate");
        if (!source || source->readOnlyPreview || !out || !offsets || !valid(u) || !valid(v) || !valid(w) ||
            u.count * v.count * w.count != offsetCount || !normalizeAffineRow(transform) || !isFinite(strength))
            return PG_ERR_INVALID_ARGUMENT;
        if (!source->validated.load()) {
            const auto status = pg_mesh_validate(source, diagnostics);
            if (status != PG_OK) return status;
        }
        double inverseTranspose[9];
        if (!mat4NormalMatrix(transform, inverseTranspose) || !isFinite(mat4Det3(transform)))
            return rejection(PG_ERR_SINGULAR_SOLVE, "The lattice transform must be invertible.", diagnostics);
        bool changed = false;
        for (size_t i = 0; i < offsetCount; ++i) {
            if (!isFinite(offsets[i])) return PG_ERR_NONFINITE;
            changed |= lengthSq(offsets[i]) > 0;
        }
        if (!changed || strength == 0) {
            pg_mesh_retain(source);
            *out = source;
            return PG_OK;
        }
        std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)> result(pg_mesh_clone(source), pg_mesh_release);
        if (!result) return PG_ERR_OUT_OF_MEMORY;
        const auto center = v3(transform.m[12], transform.m[13], transform.m[14]);
        const auto* n = inverseTranspose;
        for (uint32_t i = 0; i < result->vertices.size(); ++i) {
            auto& vertex = result->vertices[i];
            const auto p = sub(vertex.position, center);
            const auto local = v3(n[0]*p.x+n[3]*p.y+n[6]*p.z, n[1]*p.x+n[4]*p.y+n[7]*p.z,
                                  n[2]*p.x+n[5]*p.y+n[8]*p.z);
            if (!isFinite(local)) return PG_ERR_NONFINITE;
            const Displacement delta(Stencil(u, local.x, 1), Stencil(v, local.y, u.count),
                                     Stencil(w, local.z, u.count*v.count), offsets);
            vertex.position = add(vertex.position, mul(mat4TransformVector(transform, delta.value), strength));
            if (!isFinite(vertex.position)) return PG_ERR_NONFINITE;
            const auto jacobian = delta.jacobian(transform, n, strength);
            double normals[9];
            if (!isFinite(jacobian) || !(mat4Det3(jacobian) > 0) || !mat4NormalMatrix(jacobian, normals))
                return rejection(PG_ERR_COLLISION, "The lattice folds at this vertex. Reduce strength.",
                                 diagnostics, vertex.id);
            for (const auto ci : source->vertexCorners[i]) {
                auto& c = result->corners[ci];
                if (c.flags & PG_CORNER_HAS_SPLIT_NORMAL)
                    c.splitNormal = toVec3f(normalize(applyMat3RowMajor(normals, toVec3d(c.splitNormal))));
            }
        }
        result->refreshBounds();
        const auto status = checkDeformedFaces(source, result.get(), diagnostics);
        if (status != PG_OK) return status;
        return validateAndPublish(result.release(), out, diagnostics);
    } catch (const std::exception& e) { return handleStdException(e, diagnostics); }
    catch (...) { return handleUnknownException(diagnostics); }
}
