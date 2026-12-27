#include "pg_mesh_internal.hpp"
#include <memory>
#include <tuple>
#include <unordered_set>

using namespace pg;

struct PGSurfaceIndexOpaque {
    PGMeshRef target{};
    TriangleBVH tree;
    std::vector<PGVertexRecord> transformed;
    std::vector<PGVec3d> smoothNormals;
    double normalMatrix[9]{};
    double handedness{1};

    ~PGSurfaceIndexOpaque() { pg_mesh_release(target); }
};

namespace {
using Mesh = std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)>;

PGStatus fail(PGStatus status, PGDiagnosticList* diagnostics, const char* message,
              PGDomain domain = PG_DOMAIN_VERTEX, uint64_t id = 0) {
    DiagBuilder errors;
    errors.add(status, domain, id, message);
    errors.flush(diagnostics);
    return status;
}

PGStatus checkMesh(PGMeshRef mesh, PGDiagnosticList* diagnostics) {
    if (!mesh || mesh->readOnlyPreview)
        return fail(PG_ERR_INVALID_ARGUMENT, diagnostics, "An editable mesh is required.");
    return mesh->validated.load() ? PG_OK : pg_mesh_validate(mesh, diagnostics);
}

struct Triangle {
    PGVec3d a, b, c;
    PGVec3d area;

    Triangle(const PGSurfaceIndexOpaque& index, const TriRef& tri)
        : a(index.transformed[tri.v[0]].position),
          b(index.transformed[tri.v[1]].position),
          c(index.transformed[tri.v[2]].position),
          area(cross(sub(b, a), sub(c, a))) {}

    // Barycentrics of the orthogonal projection. Signed areas remain stable
    // when the query point lies far above a comparatively small triangle.
    PGVec3d weights(PGVec3d p) const {
        const auto ap = sub(p, a);
        const double denominator = lengthSq(area);
        const double y = dot(cross(ap, sub(c, a)), area) / denominator;
        const double z = dot(cross(sub(b, a), ap), area) / denominator;
        return {1-y-z, y, z};
    }

    PGVec3d position(PGVec3d w) const {
        return add(a, add(mul(sub(b, a), w.y), mul(sub(c, a), w.z)));
    }

    PGVec3d closest(PGVec3d p) const {
        const auto w = weights(p);
        if (w.x >= 0 && w.y >= 0 && w.z >= 0) return w;
        auto fraction = [&](PGVec3d first, PGVec3d second) {
            auto edge = sub(second, first);
            return std::clamp(dot(sub(p, first), edge) / lengthSq(edge), 0., 1.);
        };
        const double ab = fraction(a,b), bc = fraction(b,c), ac = fraction(a,c);
        PGVec3d best{1-ab,ab,0};
        double distance = distSq(p, position(best));
        for (const auto other : {v3(0,1-bc,bc), v3(1-ac,0,ac)}) {
            const double d = distSq(p, position(other));
            if (d < distance) {
                best = other;
                distance = d;
            }
        }
        return best;
    }
};

struct Match {
    const TriRef* tri{};
    PGVec3d point{}, normal{}, weights{};
    double distance{}, preference{};

    // Resolve vertex-domain triangle indices back to the target face's own
    // corners. Adjacent faces can disagree on UVs and split normals.
    std::array<const PGCornerRecord*,3> corners(const PGMeshOpaque& mesh) const {
        std::array<const PGCornerRecord*,3> result{};
        const auto& face = mesh.faces[tri->faceIdx];
        for (uint32_t i = 0; i < face.cornerCount; ++i) {
            const auto ci = face.cornerStart + i;
            for (unsigned j = 0; j < 3; ++j)
                if (mesh.cornerVert[ci] == tri->v[j]) result[j] = &mesh.corners[ci];
        }
        return result;
    }
};

struct Query {
    const PGSurfaceIndexOpaque& index;
    PGVec3d point;
    const PGVec3d* ray;
    const PGVec3d* hint;
    Match best{};

    double entry(const AABB3d& bounds) const {
        if (!ray) {
            const PGVec3d closest{std::clamp(point.x, bounds.min.x, bounds.max.x),
                                  std::clamp(point.y, bounds.min.y, bounds.max.y),
                                  std::clamp(point.z, bounds.min.z, bounds.max.z)};
            return dist(point, closest);
        }
        double near = 0, far = best.distance;
        for (int i = 0; i < 3; ++i) {
            const double p = getCoord(point, i), d = getCoord(*ray, i);
            const double lo = getCoord(bounds.min, i), hi = getCoord(bounds.max, i);
            if (d == 0) {
                if (p < lo || p > hi) return INFINITY;
                continue;
            }
            const double a = (lo-p)/d, b = (hi-p)/d;
            near = std::max(near, std::min(a,b));
            far = std::min(far, std::max(a,b));
            if (near > far) return INFINITY;
        }
        return near;
    }

    void tryTriangle(const TriRef& ref) {
        const Triangle triangle(index, ref);
        PGVec3d weights;
        if (ray) {
            const double denominator = dot(triangle.area, *ray);
            if (std::abs(denominator) <= 1e-14 * length(triangle.area)) return;
            const double t = dot(triangle.area, sub(triangle.a, point)) / denominator;
            if (t < -1e-12 || t > best.distance) return;
            weights = triangle.weights(add(point, mul(*ray, t)));
            if (std::min({weights.x, weights.y, weights.z}) < -1e-12) return;
            weights = {std::max(0.,weights.x), std::max(0.,weights.y), std::max(0.,weights.z)};
            weights = mul(weights, 1. / (weights.x + weights.y + weights.z));
        } else {
            weights = triangle.closest(point);
        }
        const auto projected = triangle.position(weights);
        const double distance = dist(point, projected);
        if (!isFinite(distance) || distance > best.distance) return;

        // Seam corners have several equidistant candidates. Prefer the side
        // containing the source face interior, then use stable IDs for ties.
        const double preference = hint ? distSq(*hint, triangle.position(triangle.closest(*hint))) : 0;
        const auto& faces = index.target->faces;
        if (best.tri && distance == best.distance &&
            std::tie(preference, faces[ref.faceIdx].id, ref.triInFace) >=
            std::tie(best.preference, faces[best.tri->faceIdx].id, best.tri->triInFace)) return;
        const auto normal = mul(normalize(triangle.area, 0), index.handedness);
        best = {&ref, projected, normal, weights, distance, preference};
    }

    void visit(uint32_t id) {
        const auto& nodes = index.tree.nodes();
        const auto& node = nodes[id];
        if (node.isLeaf()) {
            for (uint32_t i = 0; i < node.triCount; ++i)
                tryTriangle(index.tree.triangles()[node.firstTri + i]);
            return;
        }
        auto a = node.left, b = node.right;
        double first = entry(nodes[a].bounds), second = entry(nodes[b].bounds);
        if (first > second) {
            std::swap(first, second);
            std::swap(a, b);
        }
        if (first <= best.distance) visit(a);
        if (second <= best.distance) visit(b);
    }
};

Match query(const PGSurfaceIndexOpaque& index, PGVec3d point, const PGVec3d* ray,
            double limit, const PGVec3d* hint = nullptr) {
    Query request{index, point, ray, hint};
    request.best.distance = limit > 0 ? limit : std::numeric_limits<double>::max();
    if (request.entry(index.tree.nodes().front().bounds) <= request.best.distance) request.visit(0);
    return request.best;
}

PGSurfaceHit hit(const PGSurfaceIndexOpaque& index, const Match& match) {
    PGSurfaceHit result{};
    if (!match.tri) return result;
    result.hit = true;
    result.distance = match.distance;
    result.point = match.point;
    result.normal = match.normal;
    result.barycentric = match.weights;
    result.faceID = index.target->faces[match.tri->faceIdx].id;
    result.triangleInFace = match.tri->triInFace;
    const auto corners = match.corners(*index.target);
    for (unsigned i = 0; i < 3; ++i) result.cornerIDs[i] = corners[i]->id;
    return result;
}

PGStatus publish(Mesh result, PGSurfaceReport counts, PGSurfaceReport* report,
                 PGMeshRef* outMesh, PGDiagnosticList* diagnostics) {
    if (report) *report = counts;
    if (!counts.matchedCount)
        return fail(PG_ERR_EMPTY_RESULT, diagnostics, "No surface matched the projection direction and distance.");
    return validateAndPublish(result.release(), outMesh, diagnostics);
}
} // namespace

size_t pg_surface_index_estimated_bytes(PGMeshRef target) {
    if (!target) return 0;
    // Include the retained snapshot, transformed vertices, optional smooth normals,
    // and capacity for up to two BVH nodes per triangle. Valid meshes use 32-bit indices.
    const size_t triangles = target->corners.size() >= 3 * target->faces.size()
        ? target->corners.size() - 2 * target->faces.size() : target->faces.size();
    return sizeof(PGSurfaceIndexOpaque) + pg_mesh_estimated_memory_bytes(target)
        + target->vertices.size() * (sizeof(PGVertexRecord) + sizeof(PGVec3d))
        + std::max(triangles, 2 * target->faces.size()) * (2 * sizeof(TriRef) + 2 * sizeof(TriangleBVH::Node));
}

PGStatus pg_surface_index_create(PGMeshRef target, PGMat4d transform, PGSurfaceIndexRef* out,
                                 PGDiagnosticList* diagnostics) {
    if (out) *out = nullptr;
    try {
        PGTraceSpan trace("Surface.index");
        if (!out || !normalizeAffineRow(transform)) return PG_ERR_INVALID_ARGUMENT;
        auto status = checkMesh(target, diagnostics);
        if (status != PG_OK) return status;
        auto index = std::make_unique<PGSurfaceIndexOpaque>();
        if (!mat4NormalMatrix(transform, index->normalMatrix) || !isFinite(mat4Det3(transform)))
            return fail(PG_ERR_SINGULAR_SOLVE, diagnostics, "The target transform must be invertible.");
        index->handedness = mat4Det3(transform) < 0 ? -1 : 1;
        pg_mesh_retain(target);
        index->target = target;
        index->transformed = target->vertices;
        for (auto& v : index->transformed) {
            v.position = mat4TransformPoint(transform, v.position);
            if (!isFinite(v.position)) return PG_ERR_NONFINITE;
        }
        // Triangulate in the target's own space before refitting bounds. This
        // preserves the display diagonal under nonuniform scales and reflections.
        index->tree.build(*target);
        if (index->tree.triangles().empty()) return PG_ERR_EMPTY_RESULT;
        index->tree.refit(index->transformed);
        for (const auto& t : index->tree.triangles()) {
            const double area2 = lengthSq(Triangle(*index, t).area);
            if (!isFinite(area2) || area2 <= 0)
                return fail(PG_ERR_DEGENERATE_GEOMETRY, diagnostics, "A transformed target triangle is degenerate.",
                            PG_DOMAIN_FACE, target->faces[t.faceIdx].id);
        }
        if (std::any_of(target->faces.begin(), target->faces.end(),
                        [](const auto& f) { return f.flags & PG_FACE_SMOOTH; }))
            index->smoothNormals = computeVertexNormals(*target);
        *out = index.release();
        return PG_OK;
    } catch (const std::exception& e) { return handleStdException(e, diagnostics); }
    catch (...) { return handleUnknownException(diagnostics); }
}

void pg_surface_index_release(PGSurfaceIndexRef index) { delete index; }

PGSurfaceHit pg_surface_nearest(PGSurfaceIndexRef index, PGVec3d point, double limit) {
    if (!index || !isFinite(point) || !isFinite(limit) || limit < 0) return {};
    return hit(*index, query(*index, point, nullptr, limit));
}

PGSurfaceHit pg_surface_raycast(PGSurfaceIndexRef index, PGVec3d origin, PGVec3d direction, double limit) {
    const auto ray = normalize(direction);
    if (!index || !isFinite(origin) || !isFinite(ray) || lengthSq(ray) < .5 ||
        !isFinite(limit) || limit < 0) return {};
    return hit(*index, query(*index, origin, &ray, limit));
}

PGStatus pg_mesh_shrinkwrap(PGMeshRef source, PGSurfaceIndexRef index, const PGVec3d* direction,
                            bool bidirectional, double offset, double limit, double strength,
                            const uint64_t* ids, size_t count, PGSurfaceReport* report,
                            PGMeshRef* out, PGDiagnosticList* diagnostics) {
    if (out) *out = nullptr;
    if (report) *report = {};
    try {
        PGTraceSpan trace("Surface.shrinkwrap");
        if (!index) return fail(PG_ERR_INVALID_ARGUMENT, diagnostics, "The shrinkwrap target is missing.");
        if (!out || !isFinite(offset) || !isFinite(limit) || limit < 0 || !isFinite(strength) ||
            strength < 0 || strength > 1 || (ids == nullptr) != (count == 0) || (!direction && bidirectional))
            return PG_ERR_INVALID_ARGUMENT;
        const PGVec3d ray = direction ? normalize(*direction) : PGVec3d{};
        if (direction && (!isFinite(ray) || lengthSq(ray) < .5))
            return fail(PG_ERR_INVALID_ARGUMENT, diagnostics, "Provide a nonzero projection direction.");
        auto status = checkMesh(source, diagnostics);
        if (status != PG_OK) return status;
        if (count > source->vertices.size()) return PG_ERR_INVALID_ARGUMENT;
        std::unordered_set<uint64_t> selected;
        for (size_t i = 0; i < count; ++i) {
            if (!source->vertIndex.count(ids[i]) || !selected.insert(ids[i]).second)
                return fail(PG_ERR_INVALID_ARGUMENT, diagnostics, "Invalid or duplicate source vertex ID.",
                            PG_DOMAIN_VERTEX, ids[i]);
        }
        Mesh result(pg_mesh_clone(source), pg_mesh_release);
        if (!result) return PG_ERR_OUT_OF_MEMORY;
        PGSurfaceReport counts{};
        for (auto& v : result->vertices) {
            if (count && !selected.count(v.id)) continue;
            auto match = query(*index, v.position, direction ? &ray : nullptr, limit);
            if (bidirectional) {
                const auto reverse = neg(ray);
                auto other = query(*index, v.position, &reverse, limit);
                if (other.tri && (!match.tri || other.distance < match.distance)) match = other;
            }
            if (!match.tri) {
                ++counts.missedCount;
                continue;
            }
            ++counts.matchedCount;
            v.position = lerp(v.position, add(match.point, mul(match.normal, offset)), strength);
            if (!isFinite(v.position)) return PG_ERR_NONFINITE;
        }
        result->refreshBounds();
        status = checkDeformedFaces(source, result.get(), diagnostics);
        if (status != PG_OK) return status;
        return publish(std::move(result), counts, report, out, diagnostics);
    } catch (const std::exception& e) { return handleStdException(e, diagnostics); }
    catch (...) { return handleUnknownException(diagnostics); }
}

PGStatus pg_mesh_transfer_attributes(PGMeshRef source, PGSurfaceIndexRef index,
                                      uint32_t channels, double limit,
                                      PGSurfaceReport* report, PGMeshRef* out,
                                      PGDiagnosticList* diagnostics) {
    if (out) *out = nullptr;
    if (report) *report = {};
    try {
        PGTraceSpan trace("Surface.transfer");
        constexpr uint32_t supported = PG_TRANSFER_UV | PG_TRANSFER_MASK | PG_TRANSFER_MATERIAL_SLOT | PG_TRANSFER_NORMAL;
        if (!index) return fail(PG_ERR_INVALID_ARGUMENT, diagnostics, "The transfer target is missing.");
        if (!out || !channels || (channels & ~supported) || !isFinite(limit) || limit < 0)
            return PG_ERR_INVALID_ARGUMENT;
        auto status = checkMesh(source, diagnostics);
        if (status != PG_OK) return status;
        Mesh result(pg_mesh_clone(source), pg_mesh_release);
        if (!result) return PG_ERR_OUT_OF_MEMORY;
        PGSurfaceReport counts{};
        const auto& target = *index->target;
        auto sample = [&](PGVec3d p, const PGVec3d* hint = nullptr) {
            const auto m = query(*index, p, nullptr, limit, hint);
            if (m.tri) ++counts.matchedCount; else ++counts.missedCount;
            return m;
        };
        if (channels & PG_TRANSFER_MASK) {
            for (auto& v : result->vertices) {
                const auto match = sample(v.position);
                if (!match.tri) continue;
                double mask = 0;
                for (int i = 0; i < 3; ++i)
                    mask += getCoord(match.weights, i) * target.vertices[match.tri->v[i]].mask;
                v.mask = static_cast<float>(std::clamp(mask, 0., 1.));
            }
        }
        if (channels & ~PG_TRANSFER_MASK) {
            for (auto& face : result->faces) {
                const auto center = pg_mesh_face_center(source, face.id);
                if (channels & PG_TRANSFER_MATERIAL_SLOT) {
                    const auto match = sample(center);
                    if (match.tri) face.materialSlot = target.faces[match.tri->faceIdx].materialSlot;
                }
                if (!(channels & (PG_TRANSFER_NORMAL | PG_TRANSFER_UV))) continue;
                for (uint32_t k = 0; k < face.cornerCount; ++k) {
                    const auto ci = face.cornerStart + k;
                    auto& corner = result->corners[ci];
                    const auto p = source->vertices[source->cornerVert[ci]].position;
                    const auto match = sample(p, &center);
                    if (!match.tri) continue;
                    const auto triCorners = match.corners(target);
                    double u = 0, v = 0;
                    PGVec3d normal{};
                    for (int i = 0; i < 3; ++i) {
                        const double weight = getCoord(match.weights, i);
                        if (weight == 0) continue;
                        const auto& c = *triCorners[i];
                        if (channels & PG_TRANSFER_UV) {
                            if (c.flags & PG_CORNER_UNMAPPED_UV)
                                return fail(PG_ERR_INVALID_ARGUMENT, diagnostics, "Target contains unmapped UVs.",
                                            PG_DOMAIN_CORNER, c.id);
                            u += weight * c.uv.x;
                            v += weight * c.uv.y;
                        }
                        if (channels & PG_TRANSFER_NORMAL) {
                            auto n = match.normal;
                            if (c.flags & PG_CORNER_HAS_SPLIT_NORMAL) {
                                n = normalize(applyMat3RowMajor(index->normalMatrix, toVec3d(c.splitNormal)));
                            } else if (target.faces[match.tri->faceIdx].flags & PG_FACE_SMOOTH) {
                                n = normalize(applyMat3RowMajor(index->normalMatrix, index->smoothNormals[match.tri->v[i]]));
                            }
                            normal = add(normal, mul(n, weight));
                        }
                    }
                    if (channels & PG_TRANSFER_UV) {
                        corner.uv = {static_cast<float>(u), static_cast<float>(v)};
                        corner.flags &= ~PG_CORNER_UNMAPPED_UV;
                    }
                    if (channels & PG_TRANSFER_NORMAL) {
                        if (lengthSq(normal) < 1e-20)
                            return fail(PG_ERR_DEGENERATE_GEOMETRY, diagnostics, "Target normals cancel at the sample.",
                                        PG_DOMAIN_CORNER, corner.id);
                        corner.splitNormal = toVec3f(normalize(normal));
                        corner.flags |= PG_CORNER_HAS_SPLIT_NORMAL;
                    }
                }
            }
        }
        return publish(std::move(result), counts, report, out, diagnostics);
    } catch (const std::exception& e) { return handleStdException(e, diagnostics); }
    catch (...) { return handleUnknownException(diagnostics); }
}
