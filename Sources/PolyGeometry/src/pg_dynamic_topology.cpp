#include "pg_mesh_internal.hpp"
#include <algorithm>
#include <array>

using namespace pg;

namespace {
struct CornerSource { uint32_t a, b; };
struct Candidate { double length; uint32_t edge; };
using Preserved = std::unordered_map<EdgeKey, std::pair<uint64_t,uint32_t>, EdgeKeyHash>;

bool touches(const PGVec3d& a, const PGVec3d& b, const PGVec3d& c, PGVec3d center, double r2) {
    // Project onto the triangle plane first, then test segments for an
    // exterior projection. A tiny dab inside a coarse face still refines it.
    const auto n = cross(sub(b,a),sub(c,a));
    const double d = dot(n, sub(center,a));
    if (d*d > r2 * lengthSq(n)) return false;
    bool interior = true;
    for (auto segment : {std::pair{a,b}, std::pair{b,c}, std::pair{c,a}}) {
        const auto delta = sub(segment.second, segment.first);
        const auto offset = sub(center, segment.first);
        const double t = std::clamp(dot(offset,delta) / std::max(1e-30, lengthSq(delta)), 0.0, 1.0);
        if (lengthSq(sub(offset, mul(delta,t))) <= r2) return true;
        interior &= dot(n,cross(delta,offset)) >= 0;
    }
    return interior && lengthSq(n) > 0;
}

bool sameChart(const PGMeshOpaque& mesh, uint32_t i, uint32_t j) {
    const auto& a = mesh.corners[i];
    const auto& b = mesh.corners[j];
    if (a.flags != b.flags || a.uv.x != b.uv.x || a.uv.y != b.uv.y) return false;
    if (a.flags & (PG_CORNER_UV_PINNED | PG_CORNER_HAS_SPLIT_NORMAL)) return false;
    if (mesh.faces[mesh.cornerFace[i]].materialSlot != mesh.faces[mesh.cornerFace[j]].materialSlot) return false;
    // Contracting across the border of a face set would fray it.
    if ((mesh.faces[mesh.cornerFace[i]].flags ^ mesh.faces[mesh.cornerFace[j]].flags) & PG_FACE_SET_BITS) return false;
    if (!mesh.layers) return true;
    for (const auto& layer : mesh.layers->uv.maps) if (layer.data) {
        const auto& d = *layer.data;
        if (d.flags[i] & PG_CORNER_UV_PINNED || d.flags[i] != d.flags[j] ||
            d.uv[i].x != d.uv[j].x || d.uv[i].y != d.uv[j].y) return false;
    }
    for (const auto& layer : mesh.layers->color.maps) {
        const auto& ca = layer.data->color[i];
        const auto& cb = layer.data->color[j];
        if (ca.x != cb.x || ca.y != cb.y || ca.z != cb.z || ca.w != cb.w) return false;
    }
    return true;
}

bool collapsible(const PGMeshOpaque& m, uint32_t a, uint32_t b) {
    // Interior link condition and a non-inverting one-ring test. Only an
    // uninterrupted chart may contract, even on inactive attribute maps.
    const auto center = lerp(m.vertices[a].position, m.vertices[b].position, 0.5);
    std::unordered_set<uint32_t> neighbors;
    int common = 0;
    for (uint32_t v : {a,b}) {
        const auto loops = m.vertexCorners[v];
        if (loops.size() < 4 || loops.size() > 128 || m.vertices[v].mask >= 1) return false;
        const auto other = v == a ? b : a;
        for (uint32_t e : m.vertexEdges[v]) {
            if (m.edges[e].flags || m.edgeCorners[e].size() != 2) return false;
        }
        for (uint32_t c : loops) {
            if (!sameChart(m, loops[0], c)) return false;
            const uint32_t i = m.cornerVert[m.cornerNext[c]], j = m.cornerVert[m.cornerPrev[c]];
            if (v == a) neighbors.insert(i);
            else if (neighbors.count(i)) ++common;
            if (i == other || j == other) continue;
            const auto& p = m.vertices[v].position;
            const auto& x = m.vertices[i].position;
            const auto& y = m.vertices[j].position;
            const auto before = cross(sub(x,p),sub(y,p));
            const auto after = cross(sub(x,center),sub(y,center));
            if (dot(before,after) <= 0.1 * lengthSq(before)) return false;
        }
    }
    return common == 2;
}

void copyAttributes(const PGMeshOpaque& mesh, PGMeshOpaque& result, const std::vector<CornerSource>& samples) {
    if (!mesh.layers) return;
    auto layers = std::make_shared<PGMeshLayers>(*mesh.layers);
    for (auto& map : layers->uv.maps) if (map.data) {
        const auto& old = *map.data;
        auto next = std::make_shared<PGMapSample>();
        next->uv.reserve(samples.size());
        next->flags.reserve(samples.size());
        for (const auto [i,j] : samples) {
            next->uv.push_back(i == j ? old.uv[i] : lerpUV(old.uv[i], old.uv[j], 0.5));
            next->flags.push_back(i == j ? old.flags[i] : (old.flags[i] | old.flags[j]) & PG_CORNER_UNMAPPED_UV);
        }
        map.data = std::move(next);
    }
    for (auto& map : layers->color.maps) {
        const auto& old = map.data->color;
        auto next = std::make_shared<PGMapSample>();
        next->color.reserve(samples.size());
        for (const auto [i,j] : samples) {
            const auto& x = old[i];
            const auto& y = old[j];
            next->color.push_back(i == j ? x : PGVec4f{
                x.x*0.5f+y.x*0.5f, x.y*0.5f+y.y*0.5f, x.z*0.5f+y.z*0.5f, x.w*0.5f+y.w*0.5f});
        }
        map.data = std::move(next);
    }
    result.layers = std::move(layers);
}

// Each refinement pass bisects a set of independent longest edges. Both
// incident faces are always split, including faces just outside the brush.
// Contraction reserves the entire one-ring to keep topology tests valid.
PGStatus pass(const PGMeshOpaque& m, PGVec3d center, double radius, double detail, bool symmetry,
              bool collapse, uint32_t limit, uint32_t budget,
              std::unique_ptr<PGMeshOpaque>& output, uint32_t& changes, PGDiagnosticList* diagnostics) {
    const PGVec3d mirror{-center.x,center.y,center.z};
    const double r2 = radius*radius;
    std::vector<Candidate> choices;
    for (const auto& f : m.faces) {
        const auto c = f.cornerStart;
        if (f.flags & PG_FACE_SCULPT_HIDDEN) continue;
        const auto& a = m.vertices[m.cornerVert[c]].position;
        const auto& b = m.vertices[m.cornerVert[c+1]].position;
        const auto& p = m.vertices[m.cornerVert[c+2]].position;
        if (!touches(a,b,p,center,r2) && !(symmetry && touches(a,b,p,mirror,r2))) continue;
        for (uint32_t i = c; i < c+3; ++i) {
            const auto& x = m.vertices[m.cornerVert[i]];
            const auto& y = m.vertices[m.cornerVert[m.cornerNext[i]]];
            if (x.mask >= 1 && y.mask >= 1) continue;
            const uint32_t twin = m.cornerTwin[i];
            if (twin != kInvalidIdx && (m.faces[m.cornerFace[twin]].flags & PG_FACE_SCULPT_HIDDEN)) continue;
            const double d = lengthSq(sub(x.position, y.position));
            if (collapse ? d >= 0.36*detail*detail : d <= (16.0/9.0)*detail*detail) continue;
            if (collapse) {
                const auto mid = lerp(x.position,y.position,0.5);
                if (lengthSq(sub(mid,center)) > r2 && !(symmetry && lengthSq(sub(mid,mirror)) <= r2)) continue;
            }
            choices.push_back({d,m.edgeIndex.at(m.corners[i].edgeID)});
        }
    }
    if (choices.empty()) return PG_OK;
    std::sort(choices.begin(), choices.end(), [&](const Candidate& a, const Candidate& b) {
        if (a.length == b.length) return m.edges[a.edge].id < m.edges[b.edge].id;
        return collapse ? a.length < b.length : a.length > b.length;
    });
    std::vector<uint8_t> locked(m.faces.size());
    std::vector<uint64_t> midpoint(m.edges.size());
    std::vector<uint32_t> merge(m.vertices.size(), kInvalidIdx);
    std::vector<PGVertexRecord> verts = m.vertices;
    uint64_t next = m.nextID;
    size_t faceCount = m.faces.size();
    for (const auto& choice : choices) {
        if (changes >= budget) break;
        const auto edge = choice.edge;
        const auto& e = m.edges[edge];
        const auto links = m.edgeCorners[edge];
        if (links.empty() || links.size() > 2 || locked[m.cornerFace[links[0]]]
            || (links.size() == 2 && locked[m.cornerFace[links[1]]])) continue;
        const uint32_t a = m.vertIndex.at(std::min(e.v0,e.v1)), b = m.vertIndex.at(std::max(e.v0,e.v1));
        const auto& va = m.vertices[a];
        const auto& vb = m.vertices[b];
        const auto mid = lerp(va.position,vb.position,0.5);
        const float mask = (va.mask + vb.mask)*0.5f;
        if (collapse) {
            if (links.size() != 2 || faceCount <= 4) continue;
            bool blocked = false;
            for (auto v : {a,b}) for (auto c : m.vertexCorners[v]) blocked |= locked[m.cornerFace[c]] != 0;
            if (blocked || !collapsible(m,a,b)) continue;
            for (auto v : {a,b}) for (auto c : m.vertexCorners[v]) locked[m.cornerFace[c]] = 1;
            merge[a] = b; merge[b] = a;
            verts[a].position = mid;
            verts[a].mask = mask;
            faceCount -= 2;
        } else {
            if (faceCount+links.size() > limit) return PG_ERR_LIMIT_EXCEEDED;
            for (auto c : links) locked[m.cornerFace[c]] = 1;
            midpoint[edge] = next++;
            verts.push_back({midpoint[edge],mid,mask});
            faceCount += links.size();
        }
        ++changes;
    }
    if (!changes) return PG_OK;
    if (m.layers && !m.layers->withinBudget(3 * faceCount)) return PG_ERR_LIMIT_EXCEEDED;
    Preserved preserved;
    preserved.reserve(m.edges.size());
    for (size_t i = 0; i < m.edges.size(); ++i) {
        const auto& edge = m.edges[i];
        if (midpoint[i]) {
            preserved.emplace(EdgeKey(edge.v0,midpoint[i]),std::pair{edge.id,edge.flags});
            preserved.emplace(EdgeKey(edge.v1,midpoint[i]),std::pair{next++,edge.flags});
        } else {
            preserved.emplace(EdgeKey(edge.v0,edge.v1),std::pair{edge.id,edge.flags});
        }
    }
    std::vector<FaceSpec> faces;
    std::vector<CornerSource> samples;
    faces.reserve(faceCount);
    if (m.layers) samples.reserve(3*faceCount);
    for (const auto& f : m.faces) {
        auto makeFace = [&](uint64_t id) -> FaceSpec& {
            auto& face = faces.emplace_back();
            face.id = id;
            face.materialSlot = f.materialSlot;
            face.flags = f.flags;
            return face;
        };
        auto emit = [&](FaceSpec& face, uint32_t i, uint32_t j, uint64_t vertex, uint64_t corner) {
            const auto& a = m.corners[i];
            const auto& b = m.corners[j];
            face.cornerIDs.push_back(corner);
            face.vertexIDs.push_back(vertex);
            face.uvs.push_back(i == j ? a.uv : lerpUV(a.uv,b.uv,0.5));
            uint32_t flags = a.flags;
            PGVec3f normal = a.splitNormal;
            if (i != j) {
                flags = (a.flags | b.flags) & PG_CORNER_UNMAPPED_UV;
                normal = {};
                if (a.flags & b.flags & PG_CORNER_HAS_SPLIT_NORMAL) {
                    auto n = add(toVec3d(a.splitNormal),toVec3d(b.splitNormal));
                    if (lengthSq(n) > 1e-20) {
                        flags |= PG_CORNER_HAS_SPLIT_NORMAL;
                        normal = toVec3f(normalize(n));
                    }
                }
            }
            face.cornerFlags.push_back(flags);
            face.splitNormals.push_back(normal);
            if (m.layers) samples.push_back({i,j});
        };
        if (collapse) {
            bool removed = false;
            for (uint32_t i = f.cornerStart; i < f.cornerStart+3; ++i) {
                if (merge[m.cornerVert[i]] == m.cornerVert[m.cornerNext[i]]) removed = true;
            }
            if (removed) continue;
            auto& face = makeFace(f.id);
            for (uint32_t i = f.cornerStart; i < f.cornerStart+3; ++i) {
                const uint32_t v = m.cornerVert[i], other = merge[v];
                if (other == kInvalidIdx) emit(face,i,i,m.corners[i].vertexID,m.corners[i].id);
                else {
                    const auto id = std::min(m.vertices[v].id,m.vertices[other].id);
                    emit(face,i,m.vertexCorners[other][0],id,m.corners[i].id);
                }
            }
            continue;
        }
        uint32_t i = f.cornerStart;
        uint64_t v = 0;
        for (; i < f.cornerStart+3; ++i) {
            v = midpoint[m.edgeIndex.at(m.corners[i].edgeID)];
            if (v) break;
        }
        auto& face = makeFace(f.id);
        if (!v) {
            for (uint32_t k = f.cornerStart; k < f.cornerStart+3; ++k)
                emit(face,k,k,m.corners[k].vertexID,m.corners[k].id);
        } else {
            const uint32_t j = m.cornerNext[i], k = m.cornerPrev[i];
            emit(face,i,i,m.corners[i].vertexID,m.corners[i].id);
            emit(face,i,j,v,next++);
            emit(face,k,k,m.corners[k].vertexID,m.corners[k].id);
            auto& second = makeFace(next++);
            emit(second,i,j,v,next++);
            emit(second,j,j,m.corners[j].vertexID,m.corners[j].id);
            emit(second,k,k,m.corners[k].vertexID,next++);
        }
    }
    if (collapse) {
        verts.erase(std::remove_if(verts.begin(),verts.end(),[&](const PGVertexRecord& v) {
            const uint32_t other = merge[m.vertIndex.at(v.id)];
            return other != kInvalidIdx && v.id > m.vertices[other].id;
        }), verts.end());
    }
    output.reset(buildMeshFromSpecs(m.uuid,next,verts,faces,&preserved,false));
    if (!output) return PG_ERR_OUT_OF_MEMORY;
    copyAttributes(m,*output,samples);
    return pg_mesh_validate(output.get(), diagnostics);
}
} // namespace

PGStatus pg_mesh_dynamic_remesh(PGMeshRef mesh, PGVec3d center, double radius, double detailSize,
                                bool symmetryX, uint32_t triangleLimit, PGMeshRef* outMesh,
                                uint32_t* splitCount, uint32_t* collapseCount, PGDiagnosticList* outDiagnostics) {
    PGTraceSpan span("Sculpt.dynamicRemesh");
    if (!outMesh || !splitCount || !collapseCount) return PG_ERR_INVALID_ARGUMENT;
    *outMesh = nullptr;
    *splitCount = *collapseCount = 0;
    if (!mesh || mesh->readOnlyPreview || !isFinite(center) || !isFinite(radius) || radius <= 1e-8 ||
        !isFinite(detailSize) || detailSize <= 1e-8 || mesh->faces.empty()) return PG_ERR_INVALID_ARGUMENT;
    if (mesh->faces.size() > triangleLimit || triangleLimit > 20000000 ||
        mesh->nextID > UINT64_MAX - 1000000) return PG_ERR_LIMIT_EXCEEDED;
    try {
        if (mesh->vertices.size() > size_t(triangleLimit) * 3 ||
            mesh->edges.size() > size_t(triangleLimit) * 3) return PG_ERR_LIMIT_EXCEEDED;
        if (!mesh->validated.load()) {
            const auto status = pg_mesh_validate(mesh,outDiagnostics);
            if (status != PG_OK) return status;
        }
        for (const auto& f : mesh->faces) if (f.cornerCount != 3) return PG_ERR_UNSUPPORTED_OPERATION;
        for (size_t e = 0; e < mesh->edges.size(); ++e) if (mesh->edgeCorners[e].empty()) return PG_ERR_UNSUPPORTED_OPERATION;
        std::unique_ptr<PGMeshOpaque> current;
        uint32_t splits = 0, collapses = 0;
        constexpr uint32_t maxEdits = 8192;
        for (int i = 0; i < 8 && splits < maxEdits; ++i) {
            std::unique_ptr<PGMeshOpaque> next;
            uint32_t edits = 0;
            auto status = pass(current ? *current : *mesh, center, radius, detailSize, symmetryX,
                               false, triangleLimit, maxEdits-splits, next, edits, outDiagnostics);
            if (status != PG_OK) return status;
            if (!edits) break;
            splits += edits;
            current = std::move(next);
        }
        // Hysteresis prevents repeatedly contracting and reopening an edge.
        if (!splits) {
            std::unique_ptr<PGMeshOpaque> next;
            auto status = pass(*mesh,center,radius,detailSize,symmetryX,true,triangleLimit,maxEdits,
                               next,collapses,outDiagnostics);
            if (status != PG_OK) return status;
            if (collapses) current = std::move(next);
        }
        if (!current) pg_mesh_retain(mesh);
        *outMesh = current ? current.release() : mesh;
        *splitCount = splits;
        *collapseCount = collapses;
        return PG_OK;
    } catch (const std::exception& e) { return handleStdException(e, outDiagnostics); }
      catch (...) { return handleUnknownException(outDiagnostics); }
}
