#include "pg_mesh_internal.hpp"
#include <numeric>

using namespace pg;

namespace {

struct NormalFace {
    PGVec3d normal;
    double area;
};

struct Contribution {
    uint32_t fan;
    uint32_t corner;
    double value;
};

// Weight 50 is neutral. Successive groups below the largest contribution
// receive this geometric attenuation, with endpoints isolating the extremes.
double weightRatio(double weight) {
    if (weight == 1) return 1e-5;
    if (weight == 100) return 1e5;
    return std::max(weight / 50, (weight - 50) / 2);
}

} // namespace

PGStatus pg_modifier_weighted_normal(
    PGMeshRef mesh, PGNormalWeightMode mode, double weight, double threshold, bool keepSharp,
    PGMeshRef* outMesh, PGDiagnosticList* diagnostics
) {
    if (!mesh || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    *outMesh = nullptr;
    try {
        if (!(weight >= 1 && weight <= 100 && threshold >= 0 && isFinite(threshold)) ||
            (mode != PG_NORMAL_FACE_AREA && mode != PG_NORMAL_CORNER_ANGLE && mode != PG_NORMAL_FACE_AREA_AND_ANGLE)) {
            DiagBuilder errors;
            errors.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0,
                       "Weighted Normal requires a valid mode, weight in 1...100 and a nonnegative threshold");
            errors.flush(diagnostics);
            return PG_ERR_INVALID_ARGUMENT;
        }
        if (mesh->readOnlyPreview) return PG_ERR_UNSUPPORTED_OPERATION;
        if (!mesh->validated.load()) {
            PGStatus s = pg_mesh_validate(mesh, diagnostics);
            if (s != PG_OK) return s;
        }

        auto point = [&](uint32_t ci) { return mesh->vertices[mesh->cornerVert[ci]].position; };
        std::vector<NormalFace> faces;
        faces.reserve(mesh->faces.size());
        for (const auto& f : mesh->faces) {
            PGVec3d sum{};
            const auto origin = point(f.cornerStart);
            for (uint32_t k = 2; k < f.cornerCount; ++k) {
                const auto ci = f.cornerStart + k;
                sum = add(sum, cross(sub(point(ci - 1), origin), sub(point(ci), origin)));
            }
            faces.push_back({normalize(sum, 0), length(sum) * 0.5});
        }

        // Join corresponding corners across smooth edges. A sharp edge, flat
        // face or boundary ends the fan even when both faces share a vertex.
        std::vector<uint32_t> fans;
        auto root = [&](uint32_t index) {
            while (fans[index] != index) {
                fans[index] = fans[fans[index]];
                index = fans[index];
            }
            return index;
        };
        if (keepSharp) {
            fans.resize(mesh->corners.size());
            std::iota(fans.begin(), fans.end(), 0u);
            for (uint32_t ei = 0; ei < mesh->edges.size(); ++ei) {
                if (mesh->edges[ei].flags & PG_EDGE_SHARP) continue;
                const auto adjacent = mesh->edgeCorners[ei];
                if (adjacent.size() != 2) continue;
                const auto a = adjacent[0], b = adjacent[1];
                if (!(mesh->faces[mesh->cornerFace[a]].flags & mesh->faces[mesh->cornerFace[b]].flags & PG_FACE_SMOOTH))
                    continue;
                for (auto corner : {a, b}) {
                    const auto other = mesh->cornerNext[corner == a ? b : a];
                    if (mesh->cornerVert[corner] == mesh->cornerVert[other]) fans[root(corner)] = root(other);
                }
            }
        }

        std::unique_ptr<PGMeshOpaque> result(pg_mesh_clone(mesh));
        if (!result) return PG_ERR_OUT_OF_MEMORY;
        std::vector<Contribution> items;
        const double ratio = weightRatio(weight);
        for (uint32_t vi = 0; vi < mesh->vertices.size(); ++vi) {
            items.clear();
            for (uint32_t ci : mesh->vertexCorners[vi]) {
                const auto& face = faces[mesh->cornerFace[ci]];
                double value = face.area;
                if (mode != PG_NORMAL_FACE_AREA) {
                    const auto p = point(ci);
                    const auto a = sub(point(mesh->cornerPrev[ci]), p);
                    const auto b = sub(point(mesh->cornerNext[ci]), p);
                    const double angle = std::atan2(length(cross(a, b)), dot(a, b));
                    value = mode == PG_NORMAL_CORNER_ANGLE ? angle : value * angle;
                }
                items.push_back({keepSharp ? root(ci) : vi, ci, value});
            }
            std::sort(items.begin(), items.end(), [](const Contribution& a, const Contribution& b) {
                if (a.fan != b.fan) return a.fan < b.fan;
                if (a.value != b.value) return a.value > b.value;
                return a.corner < b.corner;
            });
            for (size_t start = 0, end; start < items.size(); start = end) {
                end = start + 1;
                while (end < items.size() && items[start].fan == items[end].fan) ++end;
                PGVec3d sum{};
                double last = items[start].value;
                double scale = 1;
                for (size_t i = start; i < end; ++i) {
                    const auto& item = items[i];
                    if (last - item.value > threshold) {
                        // Rescale the running sum instead of overflowing a power
                        // for high-valence vertices with weight below 50.
                        if (ratio < 1) sum = mul(sum, ratio);
                        else scale /= ratio;
                        last = item.value;
                    }
                    sum = add(sum, mul(faces[mesh->cornerFace[item.corner]].normal, item.value * scale));
                }
                const auto normal = normalize(sum, 0);
                for (size_t i = start; i < end; ++i) {
                    const auto ci = items[i].corner;
                    auto& c = result->corners[ci];
                    c.splitNormal = toVec3f(lengthSq(normal) > 0.5 ? normal : faces[mesh->cornerFace[ci]].normal);
                    c.flags |= PG_CORNER_HAS_SPLIT_NORMAL;
                }
            }
        }
        return validateAndPublish(result.release(), outMesh, diagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, diagnostics);
    } catch (...) {
        return handleUnknownException(diagnostics);
    }
}
