#include "pg_reach.h"
#include "pg_folds.hpp"
#include "pg_layer_sources.hpp"
#include "pg_mesh_internal.hpp"
#include <cmath>
#include <mutex>
#include <type_traits>
#if defined(__APPLE__)
#include <dispatch/dispatch.h>
#include <sys/sysctl.h>
#endif

using namespace pg;

namespace {

uint64_t countMeshTriangles(const PGMeshOpaque& mesh) {
    uint64_t tris = 0;
    for (const auto& f : mesh.faces) {
        if (f.cornerCount >= 3) tris += (f.cornerCount - 2);
    }
    return tris;
}

uint64_t effectiveLimit(uint64_t maxTriangles) {
    return (maxTriangles == 0) ? kDefaultMaxTriangles : maxTriangles;
}

uint64_t safeMul(uint64_t a, uint64_t b, bool& overflow) {
    if (a == 0 || b == 0) return 0;
    if (a > UINT64_MAX / b) {
        overflow = true;
        return UINT64_MAX;
    }
    return a * b;
}

uint64_t estimateBytes(uint64_t verts, uint64_t faces, uint64_t corners) {
    bool ov = false;
    uint64_t bV = safeMul(verts, sizeof(PGVertexRecord) + 48, ov);
    uint64_t bF = safeMul(faces, sizeof(PGFaceRecord) + 32, ov);
    uint64_t bC = safeMul(corners, sizeof(PGCornerRecord) + 48, ov);
    if (ov || bV > UINT64_MAX - bF || bV + bF > UINT64_MAX - bC) return UINT64_MAX;
    return bV + bF + bC;
}

PGPreflightResult makePreflightError(PGStatus status, const char* msg, uint64_t v = 0, uint64_t f = 0, uint64_t t = 0, uint64_t b = 0) {
    PGPreflightResult r{};
    r.status = status;
    r.estimatedVertices = v;
    r.estimatedFaces = f;
    r.estimatedTriangles = t;
    r.estimatedBytes = b;
    if (msg) std::snprintf(r.message, sizeof(r.message), "%s", msg);
    return r;
}

double axisCoord(const PGVec3d& p, PGAxis axis) {
    switch (axis) {
        case PG_AXIS_X: return p.x;
        case PG_AXIS_Y: return p.y;
        case PG_AXIS_Z: return p.z;
    }
    return p.x;
}

void setAxisCoord(PGVec3d& p, PGAxis axis, double val) {
    switch (axis) {
        case PG_AXIS_X: p.x = val; break;
        case PG_AXIS_Y: p.y = val; break;
        case PG_AXIS_Z: p.z = val; break;
    }
}

PGVec3d mirrorPoint(PGVec3d p, PGAxis axis) {
    switch (axis) {
        case PG_AXIS_X: p.x = -p.x; break;
        case PG_AXIS_Y: p.y = -p.y; break;
        case PG_AXIS_Z: p.z = -p.z; break;
    }
    return p;
}

template <class Work>
void parallelReplicaRanges(size_t tasks, size_t corners, Work&& work) {
#if defined(__APPLE__)
    if (corners >= 16384 && tasks > 1) {
        dispatch_apply_f(tasks, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &work,
                         [](void* context, size_t index) {
            (*static_cast<std::remove_reference_t<Work>*>(context))(index);
        });
        return;
    }
#endif
    for (size_t i = 0; i < tasks; ++i) work(i);
}

// Strict sufficient test for convex triangles and quads. Other faces take the
// validator's own test, including n-gons, concavity and numerical ties.
template <uint32_t n>
bool isRegularFace(const PGMeshOpaque& mesh, uint32_t start, double tol) {
    static_assert(n == 3 || n == 4);
    PGVec3d p[4];
    for (uint32_t j = 0; j < n; ++j) {
        const auto ci = start + j;
        const auto& c = mesh.corners[ci];
        if (c.flags & PG_CORNER_HAS_SPLIT_NORMAL) {
            if (!isFinite(c.splitNormal) || lengthSq(toVec3d(c.splitNormal)) < 1e-12) return false;
        }
        p[j] = mesh.vertices[mesh.cornerVert[ci]].position;
    }
    // Match the reference Newell sum, including its rounding near large offsets.
    PGVec3d normal{};
    for (uint32_t j = 0; j < n; ++j) {
        const auto& a = p[j];
        const auto& b = p[j + 1 == n ? 0 : j + 1];
        normal.x += (a.y - b.y) * (a.z + b.z);
        normal.y += (a.z - b.z) * (a.x + b.x);
        normal.z += (a.x - b.x) * (a.y + b.y);
    }
    normal = normalize(normal, 1e-18);
    if (!(lengthSq(normal) > 0.5)) return false;
    const double twiceAreaLimit = 2.0 * tol * tol;
    PGVec3d area = cross(sub(p[1], p[0]), sub(p[2], p[0]));
    if (n == 4) area = add(area, cross(sub(p[2], p[0]), sub(p[3], p[0])));
    if (!(dot(area, normal) > twiceAreaLimit)) return false;
    if (n == 3) return lengthSq(area) > twiceAreaLimit * twiceAreaLimit;
    // Both unused points must be strictly on the same side of each oriented
    // edge. This also bounds both possible triangulations away from zero area.
    int u, v;
    double sign;
    buildProjectionBasis(normal, u, v, sign);
    const double margin = std::max({1e-12, 0.1 * tol, twiceAreaLimit});
    Vec2d quad[4];
    for (unsigned j = 0; j < 4; ++j) quad[j] = project2D(p[j], u, v, sign);
    for (unsigned j = 0; j < 4; ++j) {
        const auto edge = quad[(j + 1) & 3] - quad[j];
        if (!(edge.cross(quad[(j + 2) & 3] - quad[j]) > margin) ||
            !(edge.cross(quad[(j + 3) & 3] - quad[j]) > margin)) return false;
    }
    return true;
}

bool isRegularTriangleOrQuad(const PGMeshOpaque& mesh, const PGFaceRecord& face, double tol) {
    if (face.cornerCount == 4) return isRegularFace<4>(mesh, face.cornerStart, tol);
    if (face.cornerCount == 3) return isRegularFace<3>(mesh, face.cornerStart, tol);
    return false;
}

// One face the quick test cannot judge must not send the whole mesh through the validator, which is about thirty times slower.
// Callers have proven the topology. When this returns false they still run the validator, which then reports the reason.
bool isSoundFace(const PGMeshOpaque& mesh, const PGFaceRecord& face, double tol) noexcept {
    if (isRegularTriangleOrQuad(mesh, face, tol)) return true;
    if (face.cornerCount < 3) return false;
    try {
        std::vector<PGVec3d> points(face.cornerCount);
        for (uint32_t k = 0; k < face.cornerCount; ++k) {
            const auto& corner = mesh.corners[face.cornerStart + k];
            if ((corner.flags & PG_CORNER_HAS_SPLIT_NORMAL) &&
                (!isFinite(corner.splitNormal) || length(toVec3d(corner.splitNormal)) < 1e-6)) return false;
            points[k] = mesh.vertices[mesh.cornerVert[face.cornerStart + k]].position;
            if (!isFinite(points[k])) return false;
        }
        std::vector<std::array<uint32_t, 3>> triangles;
        return !findFaceFault(points, tol, triangles);
    } catch (...) {
        return false;
    }
}

using ReplicaEndpoints = PGReplicaPlan::Endpoints;

// Only called by replicateMesh on disjoint copies of a validated immutable source.
// The bijections on V/E/F/C and uniform per-copy orientation preserve ownership,
// incidence, single fans, unique IDs, UVs, materials and masks. Geometric validity
// does not automatically follow: each transformed copy can change the tolerance.
PGStatus validateReplicasAndPublish(std::unique_ptr<PGMeshOpaque> candidate,
                                    const std::vector<ReplicaEndpoints>& endpoints,
                                    uint32_t count, double sourceTolerance, PGMeshRef* outMesh,
                                    PGDiagnosticList* diagnostics) {
    PGTraceSpan trace("Replicate.validate");
    const auto& dst = *candidate;
    const auto nv = dst.vertices.size() / count;
    const auto ne = endpoints.size();
    // Copy zero is byte-for-byte identical to the validated source. Its
    // incidence and element IDs are disjoint from the transformed copies.
    // A wider combined bounding box can raise tolerance and invalidate a
    // formerly valid edge or face, so only reuse the proof at equal tolerance.
    const bool same = !dst.folded && dst.tolerance == sourceTolerance;
    std::vector<uint8_t> cuts(dst.folded ? dst.faces.size() : 0);
    const auto start = [=](size_t n) { return same ? n / count : 0; };
    const size_t work = dst.corners.size() - start(dst.corners.size());
    const size_t tasks = std::clamp<size_t>((work + 8191) / 8192, 1, 16);
    std::atomic<bool> regular{true};
    parallelReplicaRanges(tasks, work, [&](size_t task) noexcept {
        auto lo = [&](size_t n) { return start(n) + (n - start(n)) * task / tasks; };
        auto hi = [&](size_t n) { return start(n) + (n - start(n)) * (task + 1) / tasks; };
        for (size_t i = lo(dst.vertices.size()); i < hi(dst.vertices.size()); ++i) {
            if (!isFinite(dst.vertices[i].position)) { regular.store(false); return; }
        }
        const double tol = dst.tolerance;
        // Visit contiguous source edge spans. Only the boundaries between
        // copies need division, so edge validation remains linear even when
        // the source and output counts are not multiples of the task count.
        const size_t end = hi(dst.edges.size());
        for (size_t i = lo(dst.edges.size()); i < end;) {
            const size_t copy = i / ne, first = copy * nv;
            const size_t stop = std::min(end, (copy + 1) * ne);
            for (; i < stop; ++i) {
                const auto [a, b] = endpoints[i - copy * ne];
                if (!(distSq(dst.vertices[first + a].position, dst.vertices[first + b].position) > tol * tol)) {
                    regular.store(false);
                    return;
                }
            }
        }
        for (size_t i = lo(dst.faces.size()); i < hi(dst.faces.size()); ++i) {
            if (!isSoundFace(dst, dst.faces[i], tol)) {
                if (!dst.folded) { regular.store(false); return; }
                cuts[i] = 1;
            }
        }
    });
    if (dst.folded) {
        // Distinct faces can request the same diagonal, so check them in order.
        FoldEdges taken;
        for (size_t i = 0; i < cuts.size() && regular.load(); ++i) {
            if (cuts[i] && !certifiableFold(dst, dst.faces[i], taken)) regular.store(false);
        }
        if (!regular.load()) {
            const auto status = validateLevel(candidate.get(), diagnostics);
            if (status != PG_OK) return status;
        } else if (diagnostics) *diagnostics = {};
        *outMesh = candidate.release();
        return PG_OK;
    }
    if (!regular.load()) return validateAndPublish(candidate.release(), outMesh, diagnostics);
    candidate->validated.store(true);
    if (diagnostics) *diagnostics = {};
    *outMesh = candidate.release();
    return PG_OK;
}

// Replication keeps the editable source's stable IDs and topology in copy zero.
// Later copies reserve disjoint contiguous ID ranges in vertex, face, edge, corner order.
struct ReplicaTransform {
    PGMat4d matrix;
    double normal[9];
};

// Vertex previews can be siblings of the same original mesh. Look through
// live results as well as the source handle's last plan. The index owns
// neither end of the prototype chain, even after its slots are evicted.
struct ReplicaCache {
    std::mutex lock;
    std::array<std::weak_ptr<const PGReplicaPlan>, 16> slots;
    size_t cursor = 0;

    std::shared_ptr<const PGReplicaPlan> lookup(const PGMeshOpaque& src, const std::vector<uint8_t>& reversed) {
        auto matches = [&](const auto& plan) {
            return plan && plan->topology->prototype == src.sharedTopo &&
                   plan->nextID == src.nextID && plan->reversed == reversed;
        };
        if (auto plan = std::atomic_load(&src.replicaPlan); matches(plan)) return plan;
        std::lock_guard guard(lock);
        for (const auto& slot : slots) {
            if (auto plan = slot.lock(); matches(plan)) return plan;
        }
        return {};
    }

    void store(const std::shared_ptr<const PGReplicaPlan>& plan) {
        std::lock_guard guard(lock);
        slots[cursor++ % slots.size()] = plan;
    }
};

// `placements`, when given, holds `count` transforms starting with the identity
// and replaces the repeated step.
PGStatus replicateMesh(PGMeshOpaque& src, uint32_t count, PGMat4d step,
                       PGMeshRef* outMesh, PGDiagnosticList* diagnostics, const PGMat4d* placements = nullptr) {
    PGTraceSpan replica("Replicate");
    const size_t nv = src.vertices.size(), ne = src.edges.size();
    const size_t nf = src.faces.size(), nc = src.corners.size();
    const size_t stride = nv + nf + ne + nc;
    auto fail = [&](PGStatus status, const char* message) {
        DiagBuilder db;
        db.add(status, PG_DOMAIN_FACE, 0, message);
        db.flush(diagnostics);
        return status;
    };
    // Reserve retired parent and corner IDs after all live domains. Neither
    // the layout of live replicas nor the cached topology offsets change.
    // Explicit placements use the same disjoint ID layout and per-copy
    // winding as a linear array. They still require ordinary valid input.
    const size_t history = src.quadSplits ? src.quadSplits->size() : 0;
    if (std::max({nv, ne, nf, nc}) > UINT32_MAX / count ||
        (count > 1 && stride + 5 * history > (UINT64_MAX - src.nextID) / (count - 1))) {
        return fail(PG_ERR_OVERFLOW, "Replicated mesh exceeds index or element ID capacity");
    }

    // Folded control cages have already passed validateLevel. Only the
    // modifier path can carry them onward to subdivision. Placement meshes
    // still need ordinary validation.
    const bool folded = src.folded && !placements;
    if (!folded && !src.validated.load()) {
        PGStatus status = pg_mesh_validate(&src, diagnostics);
        if (status != PG_OK) return status;
    }
    // A one-copy stack is an identity. Keep the original index ranges even
    // when no new IDs are available, and avoid retaining a chain of templates.
    if (count == 1 || stride == 0) {
        auto* clone = pg_mesh_clone(&src);
        if (!clone) return fail(PG_ERR_OUT_OF_MEMORY, "Could not copy identity mesh");
        clone->validated.store(!folded);
        if (diagnostics) *diagnostics = {};
        *outMesh = clone;
        return PG_OK;
    }
    std::vector<ReplicaTransform> transforms(count);
    std::vector<uint8_t> reversed(count);
    PGMat4d matrix = mat4Identity();
    for (uint32_t copy = 0; copy < count; ++copy) {
        auto& transform = transforms[copy];
        transform.matrix = matrix;
        const double det = mat4Det3(matrix);
        if (!std::isfinite(det) || !isFinite(matrix)) {
            return fail(PG_ERR_NONFINITE, "Cumulative array transform is non-finite");
        }
        if (mat4MinColumnLength(matrix) < 1e-6 || !mat4NormalMatrix(matrix, transform.normal)) {
            return fail(PG_ERR_DEGENERATE_GEOMETRY, "Cumulative array scale collapsed below tolerance");
        }
        reversed[copy] = det < 0;
        if (!placements) matrix = mat4Mul(step, matrix);
        else if (copy + 1 < count) matrix = placements[copy + 1];
    }

    // Convert the immutable topology to offsets once, independent of copy count.
    static ReplicaCache cache;
    auto prior = cache.lookup(src, reversed);
    std::shared_ptr<PGReplicaPlan> fresh;
    if (!prior) {
        PGTraceSpan trace("Replicate.offsets");
        fresh = std::make_shared<PGReplicaPlan>();
        fresh->nextID = src.nextID;
        fresh->reversed = reversed;
        fresh->topology = std::make_shared<PGMeshDerivedTopology>();
        auto& endpoints = fresh->endpoints;
        auto& cornerEdge = fresh->cornerEdge;
        endpoints.resize(ne);
        cornerEdge.resize(nc);
        for (uint32_t ei = 0; ei < ne; ++ei) {
            const auto& uses = src.edgeCorners[ei];
            if (uses.empty()) {
                const auto& edge = src.edges[ei];
                endpoints[ei] = {src.vertIndex.at(edge.v0), src.vertIndex.at(edge.v1)};
            } else {
                uint32_t c = uses[0];
                uint32_t a = src.cornerVert[c], b = src.cornerVert[src.cornerNext[c]];
                endpoints[ei] = {std::min(a, b), std::max(a, b)};
                for (uint32_t ci : uses) cornerEdge[ci] = ei;
            }
        }
    }

    if (src.layers && !src.layers->withinBudget(nc * count))
        return fail(PG_ERR_LIMIT_EXCEEDED, "Replicated corner layers exceed their memory budget");
    const auto& plan = prior ? *prior : *fresh;
    const auto& endpoints = plan.endpoints;
    const auto& cornerEdge = plan.cornerEdge;
    auto candidate = std::make_unique<PGMeshOpaque>(plan.topology);
    auto& dst = *candidate;
    std::memcpy(dst.uuid, src.uuid, sizeof(dst.uuid));
    dst.nextID = src.nextID + (count - 1) * stride;
    {
        PGTraceSpan trace("Replicate.allocate");
        dst.vertices.resize(nv * count);
        dst.faces.resize(nf * count);
        dst.edges.resize(ne * count);
        dst.corners.resize(nc * count);
    }

    // Ranges never overlap, and the callback neither allocates nor throws. The
    // source and the offsets above are immutable until all dispatch workers join.
    const size_t slices = std::max<size_t>(1, std::min<size_t>(8, (nc + 16383) / 16384));
    // Keep the reduction bounded independently of the requested copy count.
    // Ranges own their bounds and publish exactly once after writing vertices.
    std::array<AABB3d, 32> bounds;
    const size_t tasks = count * slices;
    const size_t workers = std::min(tasks, bounds.size());
    auto fill = [&](size_t task, AABB3d& box) noexcept {
        const size_t copy = task / slices, slice = task % slices;
        auto lo = [&](size_t n) { return n * slice / slices; };
        auto hi = [&](size_t n) { return n * (slice + 1) / slices; };
        if (!copy) {
            auto copyRange = [&](const auto& input, auto& output) {
                const auto n = input.size();
                if (n) std::copy(input.begin() + lo(n), input.begin() + hi(n), output.begin() + lo(n));
            };
            for (size_t vi = lo(nv); vi < hi(nv); ++vi) {
                const auto& v = src.vertices[vi];
                dst.vertices[vi] = v;
                if (isFinite(v.position)) box.expand(v.position);
            }
            copyRange(src.faces, dst.faces);
            copyRange(src.edges, dst.edges);
            copyRange(src.corners, dst.corners);
            return;
        }
        const auto& transform = transforms[copy];
        const bool flip = reversed[copy];
        const uint64_t first = src.nextID + (copy - 1) * stride;
        const uint64_t firstEdge = first + nv + nf;
        for (size_t vi = lo(nv); vi < hi(nv); ++vi) {
            const auto& v = src.vertices[vi];
            const PGVec3d p = mat4TransformPoint(transform.matrix, v.position);
            dst.vertices[copy * nv + vi] = {first + vi, p, v.mask};
            if (isFinite(p)) box.expand(p);
        }
        for (size_t ei = lo(ne); ei < hi(ne); ++ei) {
            const auto [a, b] = endpoints[ei];
            dst.edges[copy * ne + ei] = {firstEdge + ei, first + std::min(a, b), first + std::max(a, b), src.edges[ei].flags};
        }
        for (size_t fi = lo(nf); fi < hi(nf); ++fi) {
            const auto& face = src.faces[fi];
            auto& outFace = dst.faces[copy * nf + fi];
            outFace = face;
            outFace.id = first + nv + fi;
            outFace.cornerStart += static_cast<uint32_t>(copy * nc);
            for (uint32_t k = 0; k < face.cornerCount; ++k) {
                const uint32_t source = face.cornerStart + (flip ? face.cornerCount - 1 - k : k);
                const uint32_t outgoing = flip ? src.cornerPrev[source] : source;
                auto& corner = dst.corners[outFace.cornerStart + k];
                corner = src.corners[source];
                corner.id = firstEdge + ne + face.cornerStart + k;
                corner.vertexID = first + src.cornerVert[source];
                corner.edgeID = firstEdge + cornerEdge[outgoing];
                if (corner.flags & PG_CORNER_HAS_SPLIT_NORMAL) {
                    const auto normal = applyMat3RowMajor(transform.normal, toVec3d(corner.splitNormal));
                    corner.splitNormal = toVec3f(normalize(normal));
                }
            }
        }
    };
    {
        PGTraceSpan trace("Replicate.fill");
        parallelReplicaRanges(workers, nc * count, [&](size_t worker) noexcept {
            AABB3d local;
            for (size_t task = worker * tasks / workers; task < (worker + 1) * tasks / workers; ++task) {
                fill(task, local);
            }
            bounds[worker] = local;
        });
    }
    {
        PGTraceSpan trace("Replicate.topology");
        AABB3d box;
        for (size_t i = 0; i < workers; ++i) box.expand(bounds[i]);
        if (prior) dst.setBounds(box);
        else dst.rebuildReplicatedTopology(src, count, reversed, box);
    }
    if (src.layers) {
        std::vector<uint32_t> indices(nc * count);
        for (size_t copy = 0; copy < count; ++copy) {
            for (const auto& face : src.faces) {
                for (uint32_t k = 0; k < face.cornerCount; ++k)
                    indices[copy*nc + face.cornerStart + k] = face.cornerStart + (reversed[copy] ? face.cornerCount-1-k : k);
            }
        }
        transferMapLayers(src, dst, indices);
    }
    if (history) {
        auto splits = std::make_shared<PGQuadSplits>();
        splits->reserve(history * count);
        splits->insert(splits->end(), src.quadSplits->begin(), src.quadSplits->end());
        for (size_t copy = 1; copy < count; ++copy) {
            for (const auto& q : *src.quadSplits) {
                PGQuadSplit replica{};
                replica.parent = dst.nextID++;
                replica.first = dst.faces[copy * nf + src.faceIndex.at(q.first)].id;
                replica.second = dst.faces[copy * nf + src.faceIndex.at(q.second)].id;
                replica.diagonal = dst.edges[copy * ne + src.edgeIndex.at(q.diagonal)].id;
                for (unsigned k = 0; k < 4; ++k) {
                    const auto vertex = q.vertices[reversed[copy] ? 3 - k : k];
                    replica.vertices[k] = dst.vertices[copy * nv + src.vertIndex.at(vertex)].id;
                    replica.corners[k] = dst.nextID++;
                }
                splits->push_back(replica);
            }
        }
        dst.quadSplits = std::move(splits);
        dst.steadyCuts = src.steadyCuts;
    }
    if (folded) {
        // Do not mark a folded cage as an ordinary validated mesh. Recheck
        // every copy, including tolerance changes from widely spaced copies.
        dst.steadyCuts = src.steadyCuts;
        dst.folded = true;
    }
    const auto status = validateReplicasAndPublish(std::move(candidate), endpoints, count, src.tolerance, outMesh, diagnostics);
    if (status != PG_OK) return status;
    if (fresh) {
        if (!fresh->admit()) return status;
        prior = std::move(fresh);
        cache.store(prior);
    }
    std::atomic_store(&src.replicaPlan, prior);
    // Alias the result's topology to its admitted plan, keeping the same
    // address for all index references and subdivision stencil lookups.
    // Ownership runs only upstream (result -> plan -> topology -> source
    // topology). The last live user releases its charge against the 64 MiB cap.
    (*outMesh)->sharedTopo = {prior, prior->topology.get()};
    return status;
}

// Weld and bisect change connectivity. Split each crossing edge exactly once,
// while interpolating corner attributes independently on each side of a UV seam.
PGStatus mirrorWithTopologyChange(PGMeshOpaque& src, PGAxis axis, bool weld, double tolerance,
                                  bool bisect, uint64_t limit, PGMeshRef* out, PGDiagnosticList* diagnostics) {
    PGTraceSpan mirror(bisect ? "Mirror.bisect" : "Mirror.weld");
    if (!src.validated.load()) {
        const auto status = pg_mesh_validate(&src, diagnostics);
        if (status != PG_OK) return status;
    }
    const auto nv = src.vertices.size(), ne = src.edges.size(), nc = src.corners.size();
    // At most one split per edge and one additional corner per boundary crossing.
    const uint64_t maxIDs = nv + 3 * ne + src.faces.size() + 8 * nc;
    if (maxIDs > UINT64_MAX - src.nextID || 2 * (nv + ne) > UINT32_MAX || 4 * nc + 2 * ne > UINT32_MAX) {
        return PG_ERR_OVERFLOW;
    }
    uint64_t nextID = src.nextID;
    const double epsilon = weld ? std::max(tolerance, 1e-9) : 1e-9;
    std::vector<PGVertexRecord> vertices;
    vertices.reserve(nv * 2);
    std::unordered_map<uint64_t, uint64_t> reflected;
    reflected.reserve(nv);
    auto addVertex = [&](PGVertexRecord v) {
        const double distance = axisCoord(v.position, axis);
        if (std::abs(distance) <= epsilon) setAxisCoord(v.position, axis, 0);
        reflected[v.id] = (weld && std::abs(distance) <= epsilon) ? v.id : 0;
        vertices.push_back(v);
    };
    for (const auto& v : src.vertices) {
        if (!bisect || axisCoord(v.position, axis) >= -epsilon) addVertex(v);
    }

    std::vector<uint64_t> cutVertex(ne, 0);
    std::vector<PGEdgeRecord> retainedEdges;
    retainedEdges.reserve(ne);
    for (size_t i = 0; i < ne; ++i) {
        auto edge = src.edges[i];
        const bool keepA = reflected.contains(edge.v0), keepB = reflected.contains(edge.v1);
        if (!keepA && !keepB) continue;
        if (keepA != keepB) {
            const auto& a = src.vertices[src.vertIndex.at(keepA ? edge.v0 : edge.v1)];
            const auto& b = src.vertices[src.vertIndex.at(keepA ? edge.v1 : edge.v0)];
            const double da = axisCoord(a.position, axis), db = axisCoord(b.position, axis);
            // An endpoint already on the plane is the intersection. A second
            // vertex here would manufacture a zero-length edge.
            if (da <= epsilon) continue;
            const double t = da / (da - db);
            PGVertexRecord cut{nextID++, lerp(a.position, b.position, t),
                               static_cast<float>((1 - t) * a.mask + t * b.mask)};
            setAxisCoord(cut.position, axis, 0);
            addVertex(cut);
            cutVertex[i] = cut.id;
            edge.v0 = a.id;
            edge.v1 = cut.id;
        }
        retainedEdges.push_back(edge);
    }
    const size_t baseCount = vertices.size();
    for (size_t i = 0; i < baseCount; ++i) {
        auto v = vertices[i];
        auto& mirrorID = reflected.at(v.id);
        if (mirrorID) continue;
        v.id = mirrorID = nextID++;
        v.position = mirrorPoint(v.position, axis);
        vertices.push_back(v);
    }

    std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash> preserved;
    std::vector<PGEdgeRecord> loose;
    for (const auto& e : retainedEdges) {
        const uint64_t a = reflected.at(e.v0), b = reflected.at(e.v1);
        const bool shared = e.v0 == a && e.v1 == b;
        if (src.edgeCorners[src.edgeIndex.at(e.id)].empty()) {
            loose.push_back(e);
            if (!shared) loose.push_back({nextID++, std::min(a,b), std::max(a,b), e.flags});
        } else {
            preserved[{e.v0, e.v1}] = {e.id, e.flags};
            if (!shared) preserved[{a, b}] = {0, e.flags};
        }
    }

    std::vector<FaceSpec> faces;
    faces.reserve(src.faces.size() * 2);
    uint64_t triangles = 0;
    LayerSources sources(src);
    std::vector<uint32_t> loops; // of the kept half, for its reflection
    for (const auto& f : src.faces) {
        FaceSpec base;
        std::vector<uint32_t> from;
        base.id = f.id;
        base.materialSlot = f.materialSlot;
        base.flags = f.flags;
        auto append = [&](uint64_t id, PGVec2f uv, PGVec3f normal, uint32_t flags, uint64_t cornerID, uint32_t source) {
            base.vertexIDs.push_back(id);
            base.uvs.push_back(uv);
            base.splitNormals.push_back(normal);
            base.cornerFlags.push_back(flags);
            base.cornerIDs.push_back(cornerID);
            from.push_back(source);
        };
        for (uint32_t k = 0; k < f.cornerCount; ++k) {
            const auto ci = f.cornerStart + k;
            const auto& a = src.corners[ci];
            if (reflected.contains(a.vertexID)) append(a.vertexID, a.uv, a.splitNormal, a.flags, a.id, ci);
            if (!bisect) continue;
            const auto cut = cutVertex[src.edgeIndex.at(a.edgeID)];
            if (!cut) continue;
            const auto ni = src.cornerNext[ci];
            const auto& b = src.corners[ni];
            const double da = axisCoord(src.vertices[src.cornerVert[ci]].position, axis);
            const double db = axisCoord(src.vertices[src.cornerVert[ni]].position, axis);
            const double t = da / (da - db);
            uint32_t flags = a.flags & b.flags;
            flags |= (a.flags | b.flags) & PG_CORNER_UNMAPPED_UV;
            PGVec3f normal{};
            if ((a.flags | b.flags) & PG_CORNER_HAS_SPLIT_NORMAL) {
                const auto na = (a.flags & PG_CORNER_HAS_SPLIT_NORMAL) ? toVec3d(a.splitNormal) : pg_mesh_face_normal(&src, f.id);
                const auto nb = (b.flags & PG_CORNER_HAS_SPLIT_NORMAL) ? toVec3d(b.splitNormal) : pg_mesh_face_normal(&src, f.id);
                const auto blended = lerp(na, nb, t);
                normal = toVec3f(lengthSq(blended) > 1e-18 ? normalize(blended) : pg_mesh_face_normal(&src, f.id));
                flags |= PG_CORNER_HAS_SPLIT_NORMAL;
            }
            append(cut, lerpUV(a.uv, b.uv, t), normal, flags, 0, sources.mix(ci, ni, t));
        }
        const auto& ids = base.vertexIDs;
        if (ids.size() < 3) continue;
        if (weld && std::all_of(ids.begin(), ids.end(), [&](auto id) { return reflected.at(id) == id; })) continue;
        triangles += (ids.size() - 2) * 2;
        if (triangles > limit) {
            DiagBuilder db;
            db.add(PG_ERR_LIMIT_EXCEEDED, PG_DOMAIN_FACE, f.id, triangles, limit, "Clipped mirror exceeds triangle budget");
            db.flush(diagnostics);
            return PG_ERR_LIMIT_EXCEEDED;
        }
        for (const auto source : from) sources.add(source);
        if (src.layers) loops.insert(loops.end(), from.begin(), from.end());
        faces.push_back(std::move(base));
    }
    const size_t retained = faces.size();
    for (size_t i = 0, start = 0; i < retained; ++i) {
        const auto& base = faces[i];
        FaceSpec mirror;
        mirror.id = nextID++;
        mirror.flags = base.flags;
        mirror.materialSlot = base.materialSlot;
        for (size_t j = base.vertexIDs.size(); j-- > 0;) {
            mirror.vertexIDs.push_back(reflected.at(base.vertexIDs[j]));
            mirror.uvs.push_back(base.uvs[j]);
            if (src.layers) sources.add(loops[start + j]);
            mirror.cornerFlags.push_back(base.cornerFlags[j]);
            mirror.splitNormals.push_back(toVec3f(mirrorPoint(toVec3d(base.splitNormals[j]), axis)));
        }
        start += base.vertexIDs.size();
        faces.push_back(std::move(mirror));
    }
    std::unique_ptr<PGMeshOpaque> candidate;
    {
        PGTraceSpan trace("Mirror.topology");
        candidate.reset(buildMeshFromSpecs(src.uuid, nextID, vertices, faces, &preserved, false));
        if (!loose.empty()) {
            candidate->edges.insert(candidate->edges.end(), loose.begin(), loose.end());
            candidate->rebuildTopology();
        }
    }
    sources.carry(*candidate);
    return validateAndPublish(candidate.release(), out, diagnostics);
}

std::vector<uint64_t> filterBevelEdges(const PGMeshOpaque& mesh, PGBevelFilter filter, double angleRadians) {
    std::vector<uint64_t> out;
    for (uint32_t ei = 0; ei < mesh.edges.size(); ++ei) {
        const auto& ec = mesh.edgeCorners[ei];
        if (ec.size() != 2 || mesh.cornerTwin[ec[0]] == kInvalidIdx) continue;
        const auto& e = mesh.edges[ei];
        if (filter == PG_BEVEL_FILTER_ALL) {
            out.push_back(e.id);
        } else if (filter == PG_BEVEL_FILTER_SHARP) {
            if (e.flags & PG_EDGE_SHARP) out.push_back(e.id);
        } else if (filter == PG_BEVEL_FILTER_WEIGHT) {
            if (bevelWeight(e.flags) > 0) out.push_back(e.id);
        } else if (filter == PG_BEVEL_FILTER_ANGLE) {
            uint32_t f0 = mesh.cornerFace[ec[0]];
            uint32_t f1 = mesh.cornerFace[ec[1]];
            PGVec3d n0 = pg_mesh_face_normal(const_cast<PGMeshRef>(&mesh), mesh.faces[f0].id);
            PGVec3d n1 = pg_mesh_face_normal(const_cast<PGMeshRef>(&mesh), mesh.faces[f1].id);
            double d = std::clamp(dot(n0, n1), -1.0, 1.0);
            double ang = std::acos(d);
            if (ang >= angleRadians - 1e-6) {
                out.push_back(e.id);
            }
        }
    }
    return out;
}

} // namespace

// ============================================================================
// Mirror Modifier
// ============================================================================

PGPreflightResult pg_modifier_preflight_mirror(PGMeshRef mesh, PGAxis axis, bool weldCenter, uint64_t maxTriangles) {

    if (axis != PG_AXIS_X && axis != PG_AXIS_Y && axis != PG_AXIS_Z) return makePreflightError(PG_ERR_INVALID_ARGUMENT, "Invalid mirror axis");
    if (!mesh) return makePreflightError(PG_ERR_INVALID_ARGUMENT, "Null mesh");
    uint64_t limit = effectiveLimit(maxTriangles);
    uint64_t tris = countMeshTriangles(*mesh);
    bool ov = false;
    uint64_t estV = safeMul(mesh->vertices.size(), 2, ov);
    uint64_t estF = safeMul(mesh->faces.size(), 2, ov);
    uint64_t estT = safeMul(tris, 2, ov);
    uint64_t estC = safeMul(mesh->corners.size(), 2, ov);
    uint64_t estB = estimateBytes(estV, estF, estC);
    if (!weldCenter && mesh->quadSplits)
        estB += sizeof(PGQuadSplits) + 2 * mesh->quadSplits->size() * sizeof(PGQuadSplit);
    if (ov || estT > limit) {
        return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Mirror modifier exceeds triangle limit", estV, estF, estT, estB);
    }
    return makePreflightError(PG_OK, "OK", estV, estF, estT, estB);
}

PGStatus pg_modifier_mirror(
    PGMeshRef mesh,
    PGAxis axis,
    bool weldCenter,
    double weldTolerance,
    bool bisect,
    uint64_t maxTriangles,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!mesh || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    if (mesh->readOnlyPreview) {
        DiagBuilder db;
        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "Cannot apply modifier to read-only preview mesh");
        db.flush(outDiagnostics);
        return PG_ERR_UNSUPPORTED_OPERATION;
    }
    if (!isFinite(weldTolerance) || weldTolerance < 0.0) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_VERTEX, 0, weldTolerance, 0.0, "Invalid weld tolerance");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }
    // Clipping or removing welded caps can shrink the result. Only plain
    // reflection has an exact double-input triangle count. Count emitted
    // triangles in mirrorWithTopologyChange before publishing in other modes.
    auto pre = pg_modifier_preflight_mirror(mesh, axis, weldCenter, bisect || weldCenter ? UINT64_MAX : maxTriangles);
    if (pre.status != PG_OK) {
        DiagBuilder db;
        db.add(pre.status, PG_DOMAIN_FACE, 0, static_cast<double>(pre.estimatedTriangles), static_cast<double>(effectiveLimit(maxTriangles)), pre.message);
        db.flush(outDiagnostics);
        return pre.status;
    }

    try {
        if (!bisect && !weldCenter) {
            PGVec3d scale{1, 1, 1};
            setAxisCoord(scale, axis, -1);
            return replicateMesh(*mesh, 2, mat4Scale(scale), outMesh, outDiagnostics);
        }
        return mirrorWithTopologyChange(*mesh, axis, weldCenter, weldTolerance, bisect,
                                        effectiveLimit(maxTriangles), outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// Array Modifier
// ============================================================================

PGPreflightResult pg_modifier_preflight_array(PGMeshRef mesh, uint32_t count, uint64_t maxTriangles) {
    if (!mesh || count == 0) return makePreflightError(PG_ERR_INVALID_ARGUMENT, "Invalid mesh or array count == 0");
    uint64_t limit = effectiveLimit(maxTriangles);
    uint64_t tris = countMeshTriangles(*mesh);
    bool ov = false;
    uint64_t estV = safeMul(mesh->vertices.size(), count, ov);
    uint64_t estF = safeMul(mesh->faces.size(), count, ov);
    uint64_t estT = safeMul(tris, count, ov);
    uint64_t estC = safeMul(mesh->corners.size(), count, ov);
    uint64_t estB = estimateBytes(estV, estF, estC);
    const uint64_t estimatedEdges = safeMul(mesh->edges.size(), count, ov);
    const uint64_t edgeBytes = safeMul(estimatedEdges, sizeof(PGEdgeRecord) + 48, ov);
    const uint64_t matrixBytes = safeMul(count, sizeof(ReplicaTransform) + 1, ov);
    if (ov || estB > UINT64_MAX - edgeBytes || estB + edgeBytes > UINT64_MAX - matrixBytes ||
        std::max({estV, estF, estC, estimatedEdges}) > UINT32_MAX) {
        return makePreflightError(PG_ERR_OVERFLOW, "Array exceeds index or memory capacity", estV, estF, estT, UINT64_MAX);
    }
    estB += edgeBytes + matrixBytes;
    if (mesh->quadSplits && count > 1)
        estB += sizeof(PGQuadSplits) + count * mesh->quadSplits->size() * sizeof(PGQuadSplit);
    if (count > 256 && !maxTriangles) {
        return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "More than 256 copies requires an explicit triangle budget", estV, estF, estT, estB);
    }
    if (estT > limit) {
        return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Array modifier exceeds triangle limit", estV, estF, estT, estB);
    }
#if defined(__APPLE__)
    // A triangle budget alone cannot bound very large arrays of loose points.
    static const uint64_t hostMemory = [] {
        uint64_t bytes = 0;
        size_t size = sizeof(bytes);
        return sysctlbyname("hw.memsize", &bytes, &size, nullptr, 0) == 0 ? bytes : uint64_t{0};
    }();
    if (hostMemory && estB > hostMemory) {
        return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Array estimate exceeds physical memory", estV, estF, estT, estB);
    }
#endif
    return makePreflightError(PG_OK, "OK", estV, estF, estT, estB);
}

PGStatus pg_modifier_array(
    PGMeshRef mesh,
    uint32_t count,
    PGVec3d offset,
    PGVec3d rotationRadians,
    PGVec3d scale,
    uint64_t maxTriangles,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!mesh || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    if (mesh->readOnlyPreview) {
        DiagBuilder db;
        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "Cannot apply modifier to read-only preview mesh");
        db.flush(outDiagnostics);
        return PG_ERR_UNSUPPORTED_OPERATION;
    }
    if (!isFinite(offset) || !isFinite(rotationRadians) || !isFinite(scale)) {
        DiagBuilder db;
        db.add(PG_ERR_NONFINITE, PG_DOMAIN_VERTEX, 0, "Non-finite array modifier parameters");
        db.flush(outDiagnostics);
        return PG_ERR_NONFINITE;
    }
    if (std::abs(scale.x) < 1e-6 || std::abs(scale.y) < 1e-6 || std::abs(scale.z) < 1e-6) {
        DiagBuilder db;
        db.add(PG_ERR_DEGENERATE_GEOMETRY, PG_DOMAIN_VERTEX, 0, "Array scale magnitude below 1e-6");
        db.flush(outDiagnostics);
        return PG_ERR_DEGENERATE_GEOMETRY;
    }

    auto pre = pg_modifier_preflight_array(mesh, count, maxTriangles);
    if (pre.status != PG_OK) {
        DiagBuilder db;
        db.add(pre.status, PG_DOMAIN_FACE, 0, static_cast<double>(pre.estimatedTriangles), static_cast<double>(effectiveLimit(maxTriangles)), pre.message);
        db.flush(outDiagnostics);
        return pre.status;
    }

    try {
        PGMat4d stepMat = mat4Mul(mat4Translate(offset), mat4Mul(mat4RotateEulerXYZ(rotationRadians), mat4Scale(scale)));
        return replicateMesh(*mesh, count, stepMat, outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

PGStatus pg_modifier_array_placements(
    PGMeshRef mesh, const PGMat4d* placements, uint32_t count, uint64_t maxTriangles,
    PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics
) {
    if (outMesh) *outMesh = nullptr;
    if (!mesh || !outMesh || !placements || !count) return PG_ERR_INVALID_ARGUMENT;
    auto fail = [&](PGStatus status, const char* message) {
        DiagBuilder db;
        db.add(status, PG_DOMAIN_FACE, 0, message);
        db.flush(outDiagnostics);
        return status;
    };
    if (mesh->readOnlyPreview) return fail(PG_ERR_UNSUPPORTED_OPERATION, "Cannot apply modifier to read-only preview mesh");
    const PGMat4d identity = mat4Identity();
    if (!std::equal(std::begin(identity.m), std::end(identity.m), std::begin(placements[0].m)))
        return fail(PG_ERR_INVALID_ARGUMENT, "The first array placement must be the identity");
    const auto pre = pg_modifier_preflight_array(mesh, count, maxTriangles);
    if (pre.status != PG_OK) return fail(pre.status, pre.message);
    try {
        return replicateMesh(*mesh, count, identity, outMesh, outDiagnostics, placements);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// Bevel Modifier
// ============================================================================

static PGPreflightResult bevelBudget(PGMeshRef mesh, const std::vector<uint64_t>& edges, uint32_t segments, uint64_t maxTriangles) {
    uint64_t limit = effectiveLimit(maxTriangles);
    uint64_t baseTris = countMeshTriangles(*mesh);
    bool ov = false;
    uint64_t addQuads = safeMul(edges.size(), segments, ov);
    uint64_t addCornerTris = safeMul(mesh->vertices.size(), static_cast<uint64_t>(segments) * segments, ov);
    // A corner of four or more edges has one grid for each edge.
    std::unordered_map<uint64_t, uint32_t> degree;
    for (uint64_t id : edges) {
        const auto& e = mesh->edges[mesh->edgeIndex.at(id)];
        for (uint64_t v : {e.v0, e.v1}) if (++degree[v] > 3) addCornerTris += (degree[v] == 4 ? 3 : 1) * uint64_t(segments) * segments;
    }
    uint64_t addTris = safeMul(addQuads, 2, ov);
    if (!ov && addTris <= UINT64_MAX - baseTris) addTris += baseTris; else ov = true;
    if (!ov && addTris <= UINT64_MAX - addCornerTris) addTris += addCornerTris; else ov = true;
    uint64_t estF = mesh->faces.size() + addQuads + addCornerTris;
    uint64_t estV = mesh->vertices.size() + safeMul(edges.size(), segments + 2, ov) * 2;
    uint64_t estB = estimateBytes(estV, estF, estF * 4);
    if (ov || addTris > limit) {
        return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Bevel modifier exceeds triangle limit", estV, estF, addTris, estB);
    }
    return makePreflightError(PG_OK, "OK", estV, estF, addTris, estB);
}

PGPreflightResult pg_modifier_preflight_bevel(PGMeshRef mesh, uint32_t segments, PGBevelFilter filter, double angleRadians, uint64_t maxTriangles) {
    if (!mesh || segments < 1 || segments > 8) return makePreflightError(PG_ERR_INVALID_ARGUMENT, "Invalid mesh or bevel segments (must be 1..8)");
    return bevelBudget(mesh, filterBevelEdges(*mesh, filter, angleRadians), segments, maxTriangles);
}

// Corners where the edges meet or turn. An edge that runs straight through a
// vertex makes no corner there, so evenly divided sides stay whole.
static std::vector<uint64_t> bevelCorners(const PGMeshOpaque& mesh, const std::vector<uint64_t>& edges, bool all) {
    std::unordered_map<uint64_t, std::vector<PGVec3d>> ways;
    std::vector<uint64_t> order, out;
    for (uint64_t id : edges) {
        const auto& e = mesh.edges[mesh.edgeIndex.at(id)];
        for (int side = 0; side < 2; ++side) {
            const uint64_t from = side ? e.v1 : e.v0, to = side ? e.v0 : e.v1;
            const PGVec3d a = mesh.vertices[mesh.vertIndex.at(from)].position, b = mesh.vertices[mesh.vertIndex.at(to)].position;
            const PGVec3d d{b.x - a.x, b.y - a.y, b.z - a.z};
            const double size = std::sqrt(dot(d, d));
            auto& list = ways[from];
            if (list.empty()) order.push_back(from);
            list.push_back(size > 0 ? PGVec3d{d.x / size, d.y / size, d.z / size} : PGVec3d{0, 0, 0});
        }
    }
    for (uint64_t id : order) {
        const auto& list = ways[id];
        if (all || list.size() > 2 || (list.size() == 2 && dot(list[0], list[1]) > -0.9998)) out.push_back(id);
    }
    return out;
}

PGPreflightResult pg_modifier_preflight_bevel_shaped(PGMeshRef mesh, PGDomain domain, uint32_t segments, PGBevelFilter filter, double angleRadians, uint64_t maxTriangles) {
    if (!mesh || segments < 1 || segments > 32) return makePreflightError(PG_ERR_INVALID_ARGUMENT, "Invalid mesh or bevel segments (must be 1..32)");
    const auto edges = filterBevelEdges(*mesh, filter, angleRadians);
    if (domain != PG_DOMAIN_VERTEX) return bevelBudget(mesh, edges, segments, maxTriangles);
    bool ov = false;
    uint64_t patches = 0;
    for (uint64_t id : bevelCorners(*mesh, edges, filter == PG_BEVEL_FILTER_ALL)) patches += mesh->vertexCorners[mesh->vertIndex.at(id)].size();
    const uint64_t added = safeMul(patches, 2 * uint64_t(segments) * segments, ov);
    const uint64_t tris = countMeshTriangles(*mesh) + added, faces = mesh->faces.size() + added, points = mesh->vertices.size() + added;
    const uint64_t bytes = estimateBytes(points, faces, faces * 4);
    if (ov || tris > effectiveLimit(maxTriangles)) return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Bevel modifier exceeds triangle limit", points, faces, tris, bytes);
    return makePreflightError(PG_OK, "OK", points, faces, tris, bytes);
}

PGStatus pg_modifier_bevel_shaped(PGMeshRef mesh, PGDomain domain, PGBevelOptions options, PGBevelFilter filter, double angleRadians,
                                  uint64_t maxTriangles, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics) {
    if (!mesh || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    const auto pre = pg_modifier_preflight_bevel_shaped(mesh, domain, options.segments, filter, angleRadians, maxTriangles);
    if (pre.status != PG_OK) {
        DiagBuilder db;
        db.add(pre.status, PG_DOMAIN_EDGE, 0, static_cast<double>(pre.estimatedTriangles), static_cast<double>(effectiveLimit(maxTriangles)), pre.message);
        db.flush(outDiagnostics);
        return pre.status;
    }
    try {
        auto ids = filterBevelEdges(*mesh, filter, angleRadians);
        const bool points = domain == PG_DOMAIN_VERTEX;
        if (points) ids = bevelCorners(*mesh, ids, filter == PG_BEVEL_FILTER_ALL);
        if (ids.empty()) {
            *outMesh = pg_mesh_clone(mesh);
            return PG_OK;
        }
        BevelShape shape;
        shape.profile = points && options.profile > kSquarestPointProfile && options.profile <= 1 ? kSquarestPointProfile : options.profile;
        shape.corner = options.corner;
        shape.vertices = points;
        shape.carry = true;
        shape.weighted = filter == PG_BEVEL_FILTER_WEIGHT && !points;
        return bevelMeshEdges(mesh, ids.data(), ids.size(), options.width, options.segments, true, outMesh, nullptr, outDiagnostics, shape);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

PGStatus pg_modifier_bevel(
    PGMeshRef mesh,
    double width,
    uint32_t segments,
    PGBevelFilter filter,
    double angleRadians,
    uint64_t maxTriangles,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!mesh || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    auto pre = pg_modifier_preflight_bevel(mesh, segments, filter, angleRadians, maxTriangles);
    if (pre.status != PG_OK) {
        DiagBuilder db;
        db.add(pre.status, PG_DOMAIN_EDGE, 0, static_cast<double>(pre.estimatedTriangles), static_cast<double>(effectiveLimit(maxTriangles)), pre.message);
        db.flush(outDiagnostics);
        return pre.status;
    }
    try {
        auto edgeIDs = filterBevelEdges(*mesh, filter, angleRadians);
        if (edgeIDs.empty()) {
            *outMesh = pg_mesh_clone(mesh);
            return PG_OK;
        }
        return bevelMeshEdges(mesh, edgeIDs.data(), edgeIDs.size(), width, segments, false, outMesh, nullptr, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// Solidify Modifier
// ============================================================================

PGPreflightResult pg_modifier_preflight_solidify(PGMeshRef mesh, bool createRim, uint64_t maxTriangles) {
    if (!mesh) return makePreflightError(PG_ERR_INVALID_ARGUMENT, "Null mesh");
    uint64_t limit = effectiveLimit(maxTriangles);
    uint64_t bEdges = 0;
    if (createRim) {
        for (uint32_t ei = 0; ei < mesh->edges.size(); ++ei) {
            if (mesh->edgeCorners[ei].size() == 1) bEdges++;
        }
    }
    uint64_t tris = countMeshTriangles(*mesh);
    bool ov = false;
    uint64_t estV = safeMul(mesh->vertices.size(), 2, ov);
    uint64_t estF = safeMul(mesh->faces.size(), 2, ov) + bEdges;
    uint64_t estT = safeMul(tris, 2, ov) + safeMul(bEdges, 2, ov);
    uint64_t estC = safeMul(mesh->corners.size(), 2, ov) + safeMul(bEdges, 4, ov);
    uint64_t estB = estimateBytes(estV, estF, estC);
    if (ov || estT > limit) {
        return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Solidify modifier exceeds triangle limit", estV, estF, estT, estB);
    }
    return makePreflightError(PG_OK, "OK", estV, estF, estT, estB);
}

PGStatus pg_modifier_solidify(
    PGMeshRef mesh,
    double thickness,
    double offset,
    bool createRim,
    uint64_t maxTriangles,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!mesh || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    if (mesh->readOnlyPreview) {
        DiagBuilder db;
        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "Cannot apply modifier to read-only preview mesh");
        db.flush(outDiagnostics);
        return PG_ERR_UNSUPPORTED_OPERATION;
    }
    if (!isFinite(thickness) || !isFinite(offset) || std::abs(thickness) < 1e-9) {
        DiagBuilder db;
        db.add(PG_ERR_INVALID_ARGUMENT, PG_DOMAIN_FACE, 0, thickness, 1e-9, "Solidify requires non-zero finite thickness");
        db.flush(outDiagnostics);
        return PG_ERR_INVALID_ARGUMENT;
    }

    auto pre = pg_modifier_preflight_solidify(mesh, createRim, maxTriangles);
    if (pre.status != PG_OK) {
        DiagBuilder db;
        db.add(pre.status, PG_DOMAIN_FACE, 0, static_cast<double>(pre.estimatedTriangles), static_cast<double>(effectiveLimit(maxTriangles)), pre.message);
        db.flush(outDiagnostics);
        return pre.status;
    }

    try {
        auto vNormals = computeVertexNormals(*mesh);
        double outerDist = thickness * 0.5 * (1.0 + offset);
        double innerDist = thickness * 0.5 * (offset - 1.0);
        // Ensure outer is on +normal side and inner is on -normal side if thickness > 0; if thickness < 0 flip shells
        bool swapShells = (thickness < 0.0);
        if (swapShells) std::swap(outerDist, innerDist);

        uint64_t nextID = mesh->nextID;
        std::vector<PGVertexRecord> verts;
        verts.reserve(mesh->vertices.size() * 2);

        std::unordered_map<uint64_t, uint64_t> innerMap;
        innerMap.reserve(mesh->vertices.size());

        for (size_t i = 0; i < mesh->vertices.size(); ++i) {
            PGVertexRecord vOut = mesh->vertices[i];
            vOut.position = add(vOut.position, mul(vNormals[i], outerDist));
            verts.push_back(vOut);

            uint64_t inID = nextID++;
            PGVertexRecord vIn = mesh->vertices[i];
            vIn.id = inID;
            vIn.position = add(vIn.position, mul(vNormals[i], innerDist));
            verts.push_back(vIn);
            innerMap[vOut.id] = inID;
        }

        std::vector<FaceSpec> faces;
        faces.reserve(mesh->faces.size() * 2 + mesh->edges.size());

        LayerSources sources(*mesh);
        // Outer faces (original winding)
        for (const auto& f : mesh->faces) {
            FaceSpec fs;
            fs.id = f.id;
            fs.materialSlot = f.materialSlot;
            fs.flags = f.flags;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                const auto& c = mesh->corners[f.cornerStart + k];
                fs.vertexIDs.push_back(c.vertexID);
                sources.add(f.cornerStart + k);
                fs.uvs.push_back(c.uv);
                fs.cornerFlags.push_back(c.flags & ~static_cast<uint32_t>(PG_CORNER_HAS_SPLIT_NORMAL));
            }
            faces.push_back(std::move(fs));
        }

        // Inner faces (reversed winding)
        for (const auto& f : mesh->faces) {
            FaceSpec fs;
            fs.id = nextID++;
            fs.materialSlot = f.materialSlot;
            fs.flags = f.flags;
            for (uint32_t k = 0; k < f.cornerCount; ++k) {
                uint32_t src = f.cornerCount - 1 - k;
                const auto& c = mesh->corners[f.cornerStart + src];
                fs.vertexIDs.push_back(innerMap.at(c.vertexID));
                sources.add(f.cornerStart + src);
                fs.uvs.push_back(c.uv);
                fs.cornerFlags.push_back(c.flags & ~static_cast<uint32_t>(PG_CORNER_HAS_SPLIT_NORMAL));
            }
            faces.push_back(std::move(fs));
        }

        // Rim quads on open boundary edges
        if (createRim) {
            for (uint32_t ei = 0; ei < mesh->edges.size(); ++ei) {
                const auto& ec = mesh->edgeCorners[ei];
                if (ec.size() != 1) continue;
                uint32_t c0 = ec[0];
                uint32_t c1 = mesh->cornerNext[c0];
                uint32_t fi = mesh->cornerFace[c0];
                uint64_t v0Out = mesh->corners[c0].vertexID;
                uint64_t v1Out = mesh->corners[c1].vertexID;
                uint64_t v0In = innerMap.at(v0Out);
                uint64_t v1In = innerMap.at(v1Out);

                FaceSpec rim;
                rim.id = nextID++;
                rim.materialSlot = mesh->faces[fi].materialSlot;
                rim.flags = mesh->faces[fi].flags;
                // Winding (v1Out, v0Out, v0In, v1In) opposes outer (v0Out->v1Out) and inner (v1In->v0In)!
                rim.vertexIDs = {v1Out, v0Out, v0In, v1In};
                rim.uvs = {mesh->corners[c1].uv, mesh->corners[c0].uv, mesh->corners[c0].uv, mesh->corners[c1].uv};
                for (const auto loop : {c1, c0, c0, c1}) sources.add(loop);
                rim.cornerFlags = {PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE, PG_CORNER_NONE};
                faces.push_back(std::move(rim));
            }
        }

        std::unique_ptr<PGMeshOpaque> candidate(buildMeshFromSpecs(mesh->uuid, nextID, verts, faces, nullptr, false));
        sources.carry(*candidate);
        return publishSplittingFolds(candidate.release(), outMesh, outDiagnostics);
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

// ============================================================================
// Catmull-Clark Subdivision Modifier
// ============================================================================

#include <array>
#include <mutex>

namespace {

bool continuousCorner(const PGMeshOpaque& m, uint32_t i, uint32_t j) {
    const auto& a = m.corners[i];
    const auto& b = m.corners[j];
    if (a.vertexID != b.vertexID || a.flags != b.flags || a.uv.x != b.uv.x || a.uv.y != b.uv.y ||
        a.splitNormal.x != b.splitNormal.x || a.splitNormal.y != b.splitNormal.y ||
        a.splitNormal.z != b.splitNormal.z) return false;
    if (!m.layers) return true;
    for (const auto& layer : m.layers->uv.maps) {
        if (!layer.data) continue; // Active UVs and pins are on the corners.
        const auto& data = *layer.data;
        const auto u = data.uv[i], v = data.uv[j];
        if (u.x != v.x || u.y != v.y || data.flags[i] != data.flags[j]) return false;
    }
    for (const auto& layer : m.layers->color.maps) {
        const auto u = layer.data->color[i], v = layer.data->color[j];
        if (u.x != v.x || u.y != v.y || u.z != v.z || u.w != v.w) return false;
    }
    return true;
}

// No allocation during preflight. Recheck the live samples even on a topology
// cache hit. An edit to one half must never be erased by restoring its parent.
bool usableQuad(const PGMeshOpaque& m, const PGQuadSplit& q, std::array<uint32_t, 4>& loop) {
    if (!m.splitBoundary(q, loop)) return false;
    const auto& a = m.faces[m.faceIndex.at(q.first)];
    const auto& b = m.faces[m.faceIndex.at(q.second)];
    const auto edge = m.edgeIndex.at(q.diagonal);
    if (m.edges[edge].flags || a.flags != b.flags || a.materialSlot != b.materialSlot ||
        (a.flags & PG_FACE_SCULPT_HIDDEN)) return false;
    for (auto ci : m.edgeCorners[edge])
        if (!continuousCorner(m, ci, m.cornerNext[m.cornerTwin[ci]])) return false;

    // A moving cage already selected these parents at rest. Keep checking
    // its live boundary and attributes above, even when another face folds.
    if (m.steadyCuts) return true;

    // Require all turns to agree in the mean tangent plane. Concave,
    // collapsed and folded outlines keep their explicit triangulation.
    auto pos = [&](unsigned k) { return m.vertices[m.cornerVert[loop[k % 4]]].position; };
    const auto normal = normalize(cross(sub(pos(2), pos(0)), sub(pos(3), pos(1))));
    for (unsigned k = 0; k < 4; ++k) {
        const auto in = normalize(sub(pos(k + 1), pos(k)));
        const auto out = normalize(sub(pos(k + 2), pos(k + 1)));
        if (!(dot(cross(in, out), normal) > 1e-10)) return false;
    }
    return true;
}

std::unique_ptr<PGMeshOpaque> subdivisionCage(const PGMeshOpaque& src) {
    auto dst = std::make_unique<PGMeshOpaque>();
    std::memcpy(dst->uuid, src.uuid, sizeof(dst->uuid));
    dst->nextID = src.nextID;
    dst->vertices = src.vertices;
    std::vector<const PGQuadSplit*> parents(src.faces.size());
    std::vector<uint8_t> remove(src.edges.size());
    std::array<uint32_t, 4> loop;
    for (const auto& q : *src.quadSplits) {
        if (!usableQuad(src, q, loop)) continue;
        parents[src.faceIndex.at(q.first)] = parents[src.faceIndex.at(q.second)] = &q;
        remove[src.edgeIndex.at(q.diagonal)] = 1;
    }
    dst->edges.reserve(src.edges.size());
    for (size_t i = 0; i < src.edges.size(); ++i)
        if (!remove[i]) dst->edges.push_back(src.edges[i]);

    std::vector<uint32_t> source;
    if (src.layers) source.reserve(src.corners.size());
    dst->faces.reserve(src.faces.size());
    dst->corners.reserve(src.corners.size());
    for (size_t i = 0; i < src.faces.size(); ++i) {
        const auto* q = parents[i];
        auto face = src.faces[i];
        if (q && face.id == q->second) continue;
        if (q) {
            src.splitBoundary(*q, loop);
            face.id = q->parent;
            face.cornerCount = 4;
        }
        face.cornerStart = static_cast<uint32_t>(dst->corners.size());
        dst->faces.push_back(face);
        for (uint32_t k = 0; k < face.cornerCount; ++k) {
            const auto ci = q ? loop[k] : src.faces[i].cornerStart + k;
            auto corner = src.corners[ci];
            if (q) corner.id = q->corners[k];
            dst->corners.push_back(corner);
            if (src.layers) source.push_back(ci);
        }
    }
    dst->rebuildTopology();
    transferMapLayers(src, *dst, source);
    return dst;
}

PGPreflightResult subdivisionBudget(PGMeshRef mesh, uint32_t levels, uint64_t maxTriangles,
                                    bool useHistory, bool& restore) {
    PGTraceSpan trace("Subdivide.preflight");
    if (!mesh) return makePreflightError(PG_ERR_INVALID_ARGUMENT, "Null mesh");
    if ((!maxTriangles && levels > 3) || levels > 32)
        return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Subdivision needs an explicit, representable triangle budget");

    uint64_t v = mesh->vertices.size(), e = mesh->edges.size(), f = mesh->faces.size(), c = mesh->corners.size();
    uint64_t nextID = mesh->nextID;
    const uint64_t limit = effectiveLimit(maxTriangles);
    if (!levels) {
        const uint64_t tris = countMeshTriangles(*mesh);
        return makePreflightError(tris <= limit ? PG_OK : PG_ERR_LIMIT_EXCEEDED,
            tris <= limit ? "OK" : "Mesh already exceeds triangle limit", v, f, tris, estimateBytes(v, f, c));
    }

    uint64_t cageBytes = 0;
    if (useHistory && mesh->quadSplits && (!mesh->folded || mesh->steadyCuts)) {
        std::array<uint32_t, 4> loop;
        for (const auto& q : *mesh->quadSplits) {
            if (!usableQuad(*mesh, q, loop)) continue;
            --e;
            --f;
            c -= 2;
            restore = true;
        }
        if (restore) {
            // The transient control mesh, lookup tables, provenance mapping,
            // copied layers and validation scratch coexist with the source.
            const uint64_t stride = mesh->layers ? 9 * (mesh->layers->uv.maps.size() - 1) +
                                                   16 * mesh->layers->color.maps.size() : 0;
            cageBytes = 4096 + v * 384 + mesh->edges.size() * 320 + mesh->faces.size() * 320 +
                        mesh->corners.size() * (320 + stride);
        }
    }

    // Every step consumes 32-bit-indexable domains, so these 64-bit sums and
    // products are bounded independently of user-supplied levels and limits.
    constexpr uint64_t maxIndex = UINT32_MAX - 1;
    uint64_t bytes = 0;
    for (uint32_t step = 0; step < levels; ++step) {
        if (v > maxIndex || e > maxIndex || f > maxIndex || c > maxIndex)
            return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Subdivision input exceeds index capacity");
        const uint64_t newV = v + e + f, newE = 2 * e + c, newF = c, newC = 4 * c;
        const uint64_t freshIDs = e + f + newE + newF + newC;
        // Include index tables, adjacency, old/new levels and stencil scratch.
        bytes = cageBytes + 2 * (newV * 256 + newE * 192 + newF * 128 + newC * 176);
        if (newV > maxIndex || newE > maxIndex || newC > maxIndex ||
            !nextID || freshIDs >= UINT64_MAX - nextID)
            return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Subdivision exceeds index or ID capacity",
                                      newV, newF, 2 * newF, bytes);
        v = newV; e = newE; f = newF; c = newC;
        nextID += freshIDs;
    }
    if (2 * f > limit)
        return makePreflightError(PG_ERR_LIMIT_EXCEEDED, "Catmull-Clark subdivision exceeds triangle limit",
                                  v, f, 2 * f, bytes);
    return makePreflightError(PG_OK, "OK", v, f, 2 * f, bytes);
}

} // namespace

// Only the transient pose gets the eligible subset. Usually it can share the
// entire immutable list. The editable mesh always retains its full history.
namespace pg {
std::shared_ptr<const PGQuadSplits> splitsForPose(const PGMeshOpaque& rest) {
    const auto& splits = *rest.quadSplits;
    std::shared_ptr<PGQuadSplits> kept;
    std::array<uint32_t, 4> loop;
    for (auto it = splits.begin(); it != splits.end(); ++it) {
        if (!usableQuad(rest, *it, loop)) {
            if (!kept) kept = std::make_shared<PGQuadSplits>(splits.begin(), it);
        } else if (kept) {
            kept->push_back(*it);
        }
    }
    if (!kept) return rest.quadSplits;
    return kept->empty() ? nullptr : kept;
}
} // namespace pg

PGPreflightResult pg_modifier_preflight_subdivide(PGMeshRef mesh, uint32_t levels, uint64_t maxTriangles) {
    bool restore = false;
    return subdivisionBudget(mesh, levels, maxTriangles, true, restore);
}

PGPreflightResult pg_modifier_preflight_subdivide_faces(PGMeshRef mesh, uint32_t levels, uint64_t maxTriangles) {
    bool restore = false;
    return subdivisionBudget(mesh, levels, maxTriangles, false, restore);
}

namespace {

// A child topology owns its stencil. No position, mask, UV, crease or normal
// sample is cached. An entry expires when either the source or result is freed.
struct SubdivisionTopology final : PGMeshDerivedTopology {
    struct Edge { uint32_t a, b, left, right; };
    std::vector<Edge> inputs;
    std::vector<uint32_t> halfEdges;
    bool hasLooseEdges = false;
};

struct SubdivisionCache {
    struct Entry {
        std::weak_ptr<PGMeshDerivedTopology> source;
        uint64_t nextID = 0;
        std::weak_ptr<SubdivisionTopology> child;
    };
    std::mutex lock;
    std::array<Entry, 16> slots;
    size_t cursor = 0;

    std::shared_ptr<SubdivisionTopology> lookup(const PGMeshOpaque& mesh) {
        std::lock_guard guard(lock);
        for (const auto& entry : slots) {
            if (entry.nextID == mesh.nextID && entry.source.lock() == mesh.sharedTopo) {
                if (auto child = entry.child.lock()) return child;
            }
        }
        return {};
    }

    void store(const PGMeshOpaque& mesh, const std::shared_ptr<SubdivisionTopology>& child) {
        std::lock_guard guard(lock);
        slots[cursor++ % slots.size()] = {mesh.sharedTopo, mesh.nextID, child};
    }
};

template<class Fill>
void subdivisionFill(size_t size, const Fill& fill) {
    constexpr size_t chunk = 2048;
    parallelReplicaRanges((size + chunk - 1) / chunk, size, [&](size_t block) noexcept {
        for (size_t i = block * chunk, end = std::min(size, (block + 1) * chunk); i < end; ++i)
            fill(static_cast<uint32_t>(i));
    });
}

std::shared_ptr<SubdivisionTopology> subdivisionStencil(const PGMeshOpaque& src) {
    PGTraceSpan trace("Subdivide.stencil");
    auto stencil = std::make_shared<SubdivisionTopology>();
    stencil->inputs.resize(src.edges.size());
    stencil->halfEdges.resize(src.corners.size());
    for (uint32_t i = 0; i < src.edges.size(); ++i) {
        const auto& e = src.edges[i];
        const auto& uses = src.edgeCorners[i];
        auto& edge = stencil->inputs[i];
        edge = {src.vertIndex.at(e.v0), src.vertIndex.at(e.v1), kInvalidIdx, kInvalidIdx};
        if (uses.empty()) stencil->hasLooseEdges = true;
        if (uses.size() == 2) {
            edge.left = src.cornerFace[uses[0]];
            edge.right = src.cornerFace[uses[1]];
        }
        for (uint32_t c : uses) {
            stencil->halfEdges[c] = 2 * i + (src.corners[c].vertexID == e.v1);
        }
    }
    return stencil;
}

struct SubdivisionAttributes {
    PGVec2f uv{};
    PGVec3f normal{};
    uint32_t flags = 0;
};

// Only interpolate split normals across corners of the same face. UV pins
// belong to the original corner, and an unmapped input stays visible as such.
SubdivisionAttributes subdivisionAverage(PGVec2f uv, PGVec3d sum, uint32_t flags, bool allNormals) {
    SubdivisionAttributes result{uv, {}, flags & PG_CORNER_UNMAPPED_UV};
    if (allNormals && lengthSq(sum) > 1e-24) {
        result.normal = toVec3f(normalize(sum));
        result.flags |= PG_CORNER_HAS_SPLIT_NORMAL;
    }
    return result;
}

SubdivisionAttributes subdivisionMidpoint(const PGCornerRecord& a, const PGCornerRecord& b) {
    return subdivisionAverage(lerpUV(a.uv, b.uv, 0.5), add(toVec3d(a.splitNormal), toVec3d(b.splitNormal)),
                              a.flags | b.flags, (a.flags & b.flags & PG_CORNER_HAS_SPLIT_NORMAL) != 0);
}

// Only original vertex IDs are sparse. All newly generated domains are dense.
// Form adjacency directly from the subdivision stencil, without rebuilding
// hash tables or resolving the same ID for every incident face.
void indexSubdivision(const PGMeshOpaque& src, PGMeshOpaque& out, const SubdivisionTopology& stencil) {
    const uint32_t nv = src.vertices.size(), ne = src.edges.size(), nf = src.faces.size(), nc = src.corners.size();
    PGTraceSpan trace("Subdivide.index");
    const uint64_t halfEdge = src.nextID + ne + nf;
    out.sharedTopo->prototype = src.sharedTopo;
    out.vertIndex.generated(src.nextID, ne + nf, &src.vertIndex);
    out.edgeIndex.generated(halfEdge, out.edges.size());
    out.faceIndex.generated(halfEdge + out.edges.size(), nc);
    out.cornerIndex.generated(halfEdge + out.edges.size() + nc, 4 * nc);
    out.cornerVert.resize(4 * nc);
    out.cornerFace.resize(4 * nc);
    out.cornerNext.resize(4 * nc);
    out.cornerPrev.resize(4 * nc);
    out.cornerTwin.assign(4 * nc, kInvalidIdx);
    subdivisionFill(nc, [&](uint32_t c) {
        const uint32_t start = 4 * c;
        out.cornerVert[start] = src.cornerVert[c];
        out.cornerVert[start + 1] = nv + stencil.halfEdges[c] / 2;
        out.cornerVert[start + 2] = nv + ne + src.cornerFace[c];
        out.cornerVert[start + 3] = nv + stencil.halfEdges[src.cornerPrev[c]] / 2;
        for (uint32_t k = 0; k < 4; ++k) {
            out.cornerFace[start + k] = c;
            out.cornerNext[start + k] = start + ((k + 1) & 3);
            out.cornerPrev[start + k] = start + ((k + 3) & 3);
        }
    });
    out.vertexCorners.build(out.vertices.size(), [&](auto add) {
        for (uint32_t i = 0; i < 4 * nc; ++i) add(out.cornerVert[i], i);
    });
    out.vertexEdges.build(out.vertices.size(), [&](auto add) {
        for (uint32_t i = 0; i < ne; ++i) {
            add(stencil.inputs[i].a, 2 * i);
            add(nv + i, 2 * i);
            add(stencil.inputs[i].b, 2 * i + 1);
            add(nv + i, 2 * i + 1);
        }
        for (uint32_t c = 0; c < nc; ++c) {
            add(out.cornerVert[4 * c + 1], 2 * ne + c);
            add(out.cornerVert[4 * c + 2], 2 * ne + c);
        }
    });
    out.edgeCorners.build(out.edges.size(), [&](auto add) {
        for (uint32_t i = 0; i < 4 * nc; ++i) add(out.corners[i].edgeID - halfEdge, i);
    });
    subdivisionFill(out.edges.size(), [&](uint32_t i) {
        const auto uses = out.edgeCorners[i];
        if (uses.size() == 2) {
            out.cornerTwin[uses[0]] = uses[1];
            out.cornerTwin[uses[1]] = uses[0];
        }
    });
}

// Starting with a validated manifold, splitting each edge into two and joining
// each edge point to the incident face points preserves fan connectivity,
// orientation and corner ownership. Dedicated ID ranges prevent collisions.
// Geometry and interpolated data still require checking at the new tolerance.
bool regularSubdivision(const PGMeshOpaque& out) {
    PGTraceSpan trace("Subdivide.validate.fast");
    std::atomic<bool> valid = true;
    const auto tolerance2 = out.tolerance * out.tolerance;
    subdivisionFill(out.vertices.size(), [&](uint32_t i) {
        const auto& v = out.vertices[i];
        if (!isFinite(v.position) || !isFinite(v.mask)) valid.store(false, std::memory_order_relaxed);
    });
    subdivisionFill(out.faces.size(), [&](uint32_t i) {
        const auto& face = out.faces[i];
        for (uint32_t k = 0; k < 4; ++k) {
            const uint32_t c = face.cornerStart + k;
            const auto& a = out.vertices[out.cornerVert[c]];
            const auto& b = out.vertices[out.cornerVert[out.cornerNext[c]]];
            if (!isFinite(out.corners[c].uv) || !(distSq(a.position, b.position) > tolerance2)) {
                valid.store(false, std::memory_order_relaxed);
                return;
            }
        }
        if (!isSoundFace(out, face, out.tolerance)) valid.store(false, std::memory_order_relaxed);
    });
    return valid.load();
}

std::unique_ptr<PGMeshOpaque> catmullClarkOnce(
    const PGMeshOpaque& src, bool preserveBoundaries, bool pinBoundaryCorners
) {
    static SubdivisionCache cache;
    auto stencil = cache.lookup(src);
    const bool reuse = bool(stencil);
    if (!reuse) stencil = subdivisionStencil(src);
    auto out = std::make_unique<PGMeshOpaque>(stencil);
    std::memcpy(out->uuid, src.uuid, sizeof(out->uuid));
    const uint32_t nv = src.vertices.size(), ne = src.edges.size(), nf = src.faces.size(), nc = src.corners.size();

    // One point per edge and face, two halves per edge, one spoke and one quad
    // per corner. Disjoint ranges keep identity independent of thread ordering.
    const uint64_t edgePoint = src.nextID;
    const uint64_t facePoint = edgePoint + ne;
    const uint64_t halfEdge = facePoint + nf;
    const uint64_t spoke = halfEdge + 2 * ne;
    const uint64_t quad = spoke + nc;
    const uint64_t corner = quad + nc;
    out->nextID = corner + 4 * nc;
    std::vector<SubdivisionAttributes> faceValues;
    std::vector<PGVec3d> midpoints;
    std::vector<float> sharp;
    {
        PGTraceSpan trace("Subdivide.allocate");
        out->vertices.resize(nv + ne + nf);
        out->edges.resize(2 * ne + nc);
        out->faces.resize(nc);
        out->corners.resize(4 * nc, PGCornerRecord{});
        faceValues.resize(nf);
        midpoints.resize(ne);
        sharp.resize(ne);
    }
    {
        PGTraceSpan trace("Subdivide.fill");
        subdivisionFill(nf, [&](uint32_t fi) {
            const auto& face = src.faces[fi];
            PGVec3d sum{}, normals{};
            double u = 0, v = 0, mask = 0;
            uint32_t flags = 0;
            bool allNormals = true;
            for (uint32_t c = face.cornerStart; c < face.cornerStart + face.cornerCount; ++c) {
                const auto& p = src.vertices[src.cornerVert[c]];
                const auto& loop = src.corners[c];
                sum = add(sum, p.position);
                mask += p.mask;
                u += loop.uv.x; v += loop.uv.y;
                flags |= loop.flags;
                allNormals &= bool(loop.flags & PG_CORNER_HAS_SPLIT_NORMAL);
                normals = add(normals, toVec3d(loop.splitNormal));
            }
            const double inv = 1.0 / face.cornerCount;
            out->vertices[nv + ne + fi] = {facePoint + fi, mul(sum, inv), float(mask * inv)};
            faceValues[fi] = subdivisionAverage({float(u * inv), float(v * inv)}, normals, flags, allNormals);
        });

        subdivisionFill(ne, [&](uint32_t i) {
            const auto& e = src.edges[i];
            const auto& indices = stencil->inputs[i];
            const auto& a = src.vertices[indices.a];
            const auto& b = src.vertices[indices.b];
            const PGVec3d midpoint = lerp(a.position, b.position, 0.5);
            midpoints[i] = midpoint;
            sharp[i] = indices.left == kInvalidIdx ? 1.0f : creaseWeight(e.flags);
            PGVec3d point = midpoint;
            if (sharp[i] < 1) {
                const auto& left = out->vertices[nv + ne + indices.left];
                const auto& right = out->vertices[nv + ne + indices.right];
                point = mul(add(add(a.position, b.position), add(left.position, right.position)), 0.25);
                if (sharp[i] > 0) point = lerp(point, midpoint, sharp[i]);
            }
            out->vertices[nv + i] = {edgePoint + i, point, (a.mask + b.mask) * 0.5f};
            out->edges[2 * i] = {halfEdge + 2 * i, e.v0, edgePoint + i, e.flags};
            out->edges[2 * i + 1] = {halfEdge + 2 * i + 1, e.v1, edgePoint + i, e.flags};
        });

        subdivisionFill(nv, [&](uint32_t i) {
            const auto& p = src.vertices[i];
            const auto& edges = src.vertexEdges[i];
            const auto& corners = src.vertexCorners[i];
            uint32_t creases = 0;
            bool explicitCrease = false;
            PGVec3d neighbors{}, edgeSum{};
            // Blend the smooth, two-edge and corner rules at the second
            // and third highest incident weights. Full creases and open
            // boundaries keep their original sharp masks.
            float first = 0, second = 0, third = 0;
            PGVec3d firstNeighbor{}, secondNeighbor{};
            for (uint32_t ei : edges) {
                edgeSum = add(edgeSum, midpoints[ei]);
                if (!sharp[ei]) continue;
                explicitCrease |= creaseWeight(src.edges[ei].flags) > 0.0f;
                const auto& edge = stencil->inputs[ei];
                const auto neighbor = src.vertices[edge.a == i ? edge.b : edge.a].position;
                neighbors = add(neighbors, neighbor);
                if (sharp[ei] > first) {
                    third = second; second = first; first = sharp[ei];
                    secondNeighbor = firstNeighbor; firstNeighbor = neighbor;
                } else if (sharp[ei] > second) {
                    third = second; second = sharp[ei]; secondNeighbor = neighbor;
                } else if (sharp[ei] > third) {
                    third = sharp[ei];
                }
                ++creases;
            }
            PGVec3d position = p.position;
            if (creases && creases != 2 && !explicitCrease && !preserveBoundaries) {
                position = lerp(p.position, mul(neighbors, 1.0 / creases), 0.25);
            } else if (second < 1 && !corners.empty() && !edges.empty()) {
                PGVec3d faceSum{};
                for (uint32_t c : corners)
                    faceSum = add(faceSum, out->vertices[nv + ne + src.cornerFace[c]].position);
                const double n = static_cast<double>(corners.size());
                const auto f = mul(faceSum, 1.0 / n);
                const auto r = mul(edgeSum, 1.0 / edges.size());
                position = mul(add(add(f, mul(r, 2.0)), mul(p.position, n - 3.0)), 1.0 / n);
            }
            if (second > third && (explicitCrease || creases == 2)) {
                const auto ridge = pinBoundaryCorners && corners.size() == 1 ? p.position :
                    add(mul(p.position, 0.75), mul(add(firstNeighbor, secondNeighbor), 0.125));
                if (second == 1 && third == 0) position = ridge;
                else position = add(mul(position, 1 - double(second)),
                                    add(mul(ridge, double(second) - third), mul(p.position, third)));
            } else if (third > 0 && third < 1) {
                position = lerp(position, p.position, third);
            }
            out->vertices[i] = {p.id, position, p.mask};
        });

        subdivisionFill(nc, [&](uint32_t c) {
            const uint32_t fi = src.cornerFace[c], prev = src.cornerPrev[c];
            const auto& face = src.faces[fi];
            const auto& loop = src.corners[c];
            const uint32_t nextHalf = stencil->halfEdges[c], prevHalf = stencil->halfEdges[prev] ^ 1;
            const uint64_t nextID = edgePoint + nextHalf / 2, prevID = edgePoint + prevHalf / 2;
            out->edges[2 * ne + c] = {spoke + c, nextID, facePoint + fi, PG_EDGE_NONE};
            out->faces[c] = {quad + c, 4 * c, 4, face.materialSlot, face.flags};
            auto emit = [&](uint32_t offset, uint64_t vertex, uint64_t edge, SubdivisionAttributes values) {
                const uint32_t index = 4 * c + offset;
                out->corners[index] = {corner + index, vertex, edge, values.uv, values.normal, values.flags};
            };
            emit(0, loop.vertexID, halfEdge + nextHalf, {loop.uv, loop.splitNormal, loop.flags});
            emit(1, nextID, spoke + c, subdivisionMidpoint(loop, src.corners[src.cornerNext[c]]));
            emit(2, facePoint + fi, spoke + prev, faceValues[fi]);
            emit(3, prevID, halfEdge + prevHalf, subdivisionMidpoint(loop, src.corners[prev]));
        });
    }
    transferMapLayers(src, *out, {}, true);
    if (!reuse) {
        indexSubdivision(src, *out, *stencil);
        cache.store(src, stencil);
    }
    {
        PGTraceSpan trace("Subdivide.bounds");
        out->refreshBounds();
    }
    // A loose edge has no incident quad to witness its length. Route such cases,
    // concave quads and borderline floating-point inputs to full validation.
    if ((src.validated.load() || src.folded) && !stencil->hasLooseEdges && regularSubdivision(*out)) {
        out->validated.store(true);
    }
    return out;
}

} // namespace

static PGStatus subdivideMesh(
    PGMeshRef mesh, uint32_t levels, bool preserveBoundaries, bool pinBoundaryCorners, uint64_t maxTriangles,
    PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics, bool sculptLevel, bool keepsFolds, bool useHistory = true
) {
    PGTraceSpan operation("Subdivide");
    if (!mesh || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    *outMesh = nullptr;
    if (mesh->readOnlyPreview) {
        DiagBuilder db;
        db.add(PG_ERR_UNSUPPORTED_OPERATION, PG_DOMAIN_FACE, 0, "Cannot apply modifier to read-only preview mesh");
        db.flush(outDiagnostics);
        return PG_ERR_UNSUPPORTED_OPERATION;
    }
    bool restore = false;
    const auto pre = subdivisionBudget(mesh, levels, maxTriangles, useHistory && !sculptLevel, restore);
    if (pre.status != PG_OK) {
        DiagBuilder db;
        db.add(pre.status, PG_DOMAIN_FACE, 0, static_cast<double>(pre.estimatedTriangles),
               static_cast<double>(effectiveLimit(maxTriangles)), pre.message);
        db.flush(outDiagnostics);
        return pre.status;
    }
    if (levels == 0) {
        *outMesh = pg_mesh_clone(mesh);
        return *outMesh ? PG_OK : PG_ERR_OUT_OF_MEMORY;
    }
    try {
        // A pose (including its disjoint copies) needs stable cuts across frames.
        // Only multires refinement may also read a raw, folded sculpt level.
        const bool acceptsFoldedInput = mesh->folded && (sculptLevel || mesh->steadyCuts);
        if (!mesh->validated.load() && !acceptsFoldedInput) {
            PGTraceSpan trace("Subdivide.validate.input");
            const auto status = pg_mesh_validate(mesh, outDiagnostics);
            if (status != PG_OK) return status;
        }
        std::unique_ptr<PGMeshOpaque> current;
        if (restore) {
            current = subdivisionCage(*mesh);
            current->steadyCuts = mesh->steadyCuts;
            const auto status = current->steadyCuts ? validateLevel(current.get(), outDiagnostics)
                                                    : pg_mesh_validate(current.get(), outDiagnostics);
            if (status != PG_OK) return status;
        }
        for (uint32_t level = 0; level < levels; ++level) {
            const auto& input = current ? *current : *mesh;
            if (input.layers && !input.layers->withinBudget(input.corners.size() * 4)) return PG_ERR_LIMIT_EXCEEDED;
            current = catmullClarkOnce(input, preserveBoundaries, pinBoundaryCorners);
            if (!current->validated.load()) {
                PGTraceSpan trace("Subdivide.validate.full");
                // A pose can fold a few of the many small quads, as at a shoulder. That must not cost the whole surface.
                current->steadyCuts = !sculptLevel;
                const auto status = validateLevel(current.get(), outDiagnostics);
                if (status != PG_OK) return status;
            }
        }
        if (current->folded && !keepsFolds) {
            PGTraceSpan trace("Subdivide.folds");
            // Corner 0 of every quad is a corner of the face it came from and corner 2 the middle of that face.
            if (auto split = splitFolds(*current)) current = std::move(split);
            const auto status = pg_mesh_validate(current.get(), outDiagnostics);
            if (status != PG_OK) return status;
        }
        if (outDiagnostics) *outDiagnostics = {};
        PGTraceSpan trace("Subdivide.handoff");
        *outMesh = current.release();
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

PGStatus pg_modifier_subdivide_with_corners(
    PGMeshRef mesh, uint32_t levels, bool preserveBoundaries, bool pinBoundaryCorners, uint64_t maxTriangles,
    PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics
) {
    return subdivideMesh(mesh, levels, preserveBoundaries, pinBoundaryCorners, maxTriangles, outMesh, outDiagnostics, false, false);
}

PGStatus pg_modifier_subdivide_keeping_folds(
    PGMeshRef mesh, uint32_t levels, bool preserveBoundaries, bool pinBoundaryCorners, uint64_t maxTriangles,
    PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics
) {
    return subdivideMesh(mesh, levels, preserveBoundaries, pinBoundaryCorners, maxTriangles, outMesh, outDiagnostics, false, true);
}

PGStatus pg_modifier_subdivide_faces(
    PGMeshRef mesh, uint32_t levels, bool preserveBoundaries, bool pinBoundaryCorners, bool keepsFolds,
    uint64_t maxTriangles, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics
) {
    return subdivideMesh(mesh, levels, preserveBoundaries, pinBoundaryCorners, maxTriangles, outMesh, outDiagnostics,
                         false, keepsFolds, false);
}

PGStatus pg_multires_subdivide(PGMeshRef mesh, uint64_t maxTriangles, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics) {
    return subdivideMesh(mesh, 1, true, true, maxTriangles, outMesh, outDiagnostics, true, true);
}

PGStatus pg_modifier_subdivide(
    PGMeshRef mesh, uint32_t levels, bool preserveBoundaries, uint64_t maxTriangles,
    PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics
) {
    return pg_modifier_subdivide_with_corners(mesh, levels, preserveBoundaries, false,
                                              maxTriangles, outMesh, outDiagnostics);
}

PGStatus pg_modifier_bevel_ids(PGMeshRef mesh, PGDomain domain, PGBevelFilter filter, double angleRadians, PGIDList* outIDs) {
    if (!mesh || !outIDs || !isFinite(angleRadians)) return PG_ERR_INVALID_ARGUMENT;
    try {
        auto ids = filterBevelEdges(*mesh, filter, angleRadians);
        if (domain == PG_DOMAIN_VERTEX) ids = bevelCorners(*mesh, ids, filter == PG_BEVEL_FILTER_ALL);
        *outIDs = makeIDList(ids);
        return PG_OK;
    } catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}
