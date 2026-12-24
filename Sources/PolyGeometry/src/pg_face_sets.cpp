#include "pg_sculpt_session.hpp"
#include <optional>

// Face sets and masks edited as a whole, outside a stroke.

using namespace pg;

namespace {

PGStatus say(PGDiagnosticList* out, PGStatus code, const std::string& message) {
    DiagBuilder db;
    db.add(code, PG_DOMAIN_FACE, 0, message);
    db.flush(out);
    return code;
}

struct Around {
    const PGMeshOpaque& mesh;
    uint32_t vertex;
    size_t size() const { return mesh.vertexEdges[vertex].size(); }
    bool empty() const { return size() == 0; }
    struct Iterator {
        const Around& around;
        size_t i;
        uint32_t operator*() const {
            const auto& e = around.mesh.edges[around.mesh.vertexEdges[around.vertex][i]];
            return around.mesh.vertIndex.at(e.v0 == around.mesh.vertices[around.vertex].id ? e.v1 : e.v0);
        }
        Iterator& operator++() { ++i; return *this; }
        bool operator!=(const Iterator& o) const { return i != o.i; }
    };
    Iterator begin() const { return {*this, 0}; }
    Iterator end() const { return {*this, size()}; }
};

// Hidden parts keep their mask.
std::vector<uint8_t> hiddenVertices(const PGMeshOpaque& mesh) {
    std::vector<uint8_t> hidden(mesh.vertices.size());
    for (const auto& f : mesh.faces) if (f.flags & PG_FACE_SCULPT_HIDDEN)
        for (uint32_t k = 0; k < f.cornerCount; ++k) hidden[mesh.cornerVert[f.cornerStart + k]] = 1;
    return hidden;
}

template<class Work>
PGStatus editMask(PGMeshRef mesh, PGMeshRef* out, PGDiagnosticList* diagnostics, Work work) {
    if (out) *out = nullptr;
    if (!mesh || !out) return PG_ERR_INVALID_ARGUMENT;
    if (mesh->readOnlyPreview) return PG_ERR_UNSUPPORTED_OPERATION;
    try {
        std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)> copy(pg_mesh_clone(mesh), pg_mesh_release);
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        work(*copy, hiddenVertices(*mesh));
        *out = copy.release();
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, diagnostics);
    } catch (...) {
        return handleUnknownException(diagnostics);
    }
}

} // namespace

PGStatus pg_mesh_set_face_sets(PGMeshRef mesh, const uint32_t* values, size_t count, PGMeshRef* outMesh) {
    if (outMesh) *outMesh = nullptr;
    if (!mesh || !outMesh || (count && !values) || count != mesh->faces.size()) return PG_ERR_INVALID_ARGUMENT;
    if (mesh->readOnlyPreview) return PG_ERR_UNSUPPORTED_OPERATION;
    constexpr uint32_t bits = PG_FACE_SET_BITS | PG_FACE_SCULPT_HIDDEN;
    for (size_t i = 0; i < count; ++i) if (values[i] & ~bits) return PG_ERR_INVALID_ARGUMENT;
    try {
        PGMeshRef copy = pg_mesh_clone(mesh);
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        for (size_t i = 0; i < count; ++i) copy->faces[i].flags = (copy->faces[i].flags & ~bits) | values[i];
        *outMesh = copy;
        return PG_OK;
    } catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}

bool pg_mesh_has_face_sets(PGMeshRef mesh) {
    return mesh && std::any_of(mesh->faces.begin(), mesh->faces.end(), [](const auto& f) {
        return (f.flags & (PG_FACE_SET_BITS | PG_FACE_SCULPT_HIDDEN)) != 0;
    });
}

PGStatus pg_mesh_face_set_resize(PGMeshRef mesh, uint32_t faceSet, bool grow, uint32_t steps, PGMeshRef* outMesh) {
    if (outMesh) *outMesh = nullptr;
    if (!mesh || !outMesh || faceSet < 1 || faceSet > 0xFFFF || steps < 1 || steps > 64) return PG_ERR_INVALID_ARGUMENT;
    if (mesh->readOnlyPreview) return PG_ERR_UNSUPPORTED_OPERATION;
    try {
        std::unique_ptr<PGMeshOpaque, decltype(&pg_mesh_release)> copy(pg_mesh_clone(mesh), pg_mesh_release);
        if (!copy) return PG_ERR_OUT_OF_MEMORY;
        constexpr uint32_t bits = PG_FACE_SET_BITS | PG_FACE_SCULPT_HIDDEN;
        const uint32_t own = faceSet << PG_FACE_SET_SHIFT;
        std::vector<std::pair<uint32_t, uint32_t>> changes;
        for (uint32_t step = 0; step < steps; ++step) {
            changes.clear();
            for (uint32_t i = 0; i < copy->faces.size(); ++i) {
                const auto& f = copy->faces[i];
                if ((f.flags & PG_FACE_SCULPT_HIDDEN) || ((f.flags & PG_FACE_SET_BITS) == own) == grow) continue;
                // A face that joins a hidden neighbour is hidden with it, or one visible face would show that whole set.
                std::optional<uint32_t> joined;
                for (uint32_t c = f.cornerStart; c < f.cornerStart + f.cornerCount && (!joined || (*joined & PG_FACE_SCULPT_HIDDEN)); ++c)
                    for (uint32_t other : copy->vertexCorners[copy->cornerVert[c]]) {
                        const uint32_t value = copy->faces[copy->cornerFace[other]].flags & bits;
                        if (((value & PG_FACE_SET_BITS) == own) != grow) continue;
                        if (!joined || !(value & PG_FACE_SCULPT_HIDDEN)) joined = value;
                        if (!(value & PG_FACE_SCULPT_HIDDEN)) break;
                    }
                if (joined) changes.emplace_back(i, *joined);
            }
            for (const auto& [i, value] : changes) copy->faces[i].flags = (copy->faces[i].flags & ~bits) | value;
        }
        *outMesh = copy.release();
        return PG_OK;
    } catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}

PGStatus pg_mesh_face_regions(PGMeshRef mesh, PGFaceSetSource source, double angle, uint32_t* out, size_t count, uint32_t* outCount) {
    if (!mesh || !out || !outCount || count != mesh->faces.size() || !isFinite(angle) || angle < 0 ||
        source < PG_FACE_SETS_FROM_PARTS || source > PG_FACE_SETS_FROM_MATERIALS) return PG_ERR_INVALID_ARGUMENT;
    try {
        const size_t n = mesh->faces.size();
        *outCount = 0;
        std::fill(out, out + count, 0u);
        std::vector<uint32_t> island;
        if (source == PG_FACE_SETS_FROM_UV) {
            PGUVIslandList list{};
            const auto status = pg_uv_get_islands(mesh, &list);
            if (status != PG_OK) return status;
            island.assign(n, 0);
            for (size_t i = 0; i < list.count; ++i) for (size_t k = 0; k < list.islands[i].faceIDs.count; ++k)
                island[mesh->faceIndex.at(list.islands[i].faceIDs.ids[k])] = uint32_t(i + 1);
            pg_uv_island_list_free(&list);
        }
        std::vector<PGVec3d> normals;
        if (source == PG_FACE_SETS_FROM_SHARP) {
            std::vector<PGVec3d> points;
            for (const auto& f : mesh->faces) {
                points.clear();
                for (uint32_t k = 0; k < f.cornerCount; ++k) points.push_back(mesh->vertices[mesh->cornerVert[f.cornerStart + k]].position);
                normals.push_back(computeNewellNormal(points));
            }
        }
        const double limit = std::cos(std::min(angle, 3.141592653589793));
        auto joined = [&](uint32_t a, uint32_t b, uint32_t edge) {
            switch (source) {
            case PG_FACE_SETS_FROM_PARTS: return true;
            case PG_FACE_SETS_FROM_UV: return island[a] == island[b] && !(mesh->edges[edge].flags & PG_EDGE_SEAM);
            case PG_FACE_SETS_FROM_SHARP: return !(mesh->edges[edge].flags & PG_EDGE_SHARP) && dot(normals[a], normals[b]) >= limit;
            case PG_FACE_SETS_FROM_MATERIALS: return mesh->faces[a].materialSlot == mesh->faces[b].materialSlot;
            }
            return true;
        };
        std::vector<uint32_t> members;
        for (uint32_t seed = 0; seed < n; ++seed) {
            if (out[seed]) continue;
            const uint32_t region = ++*outCount;
            members.assign(1, seed);
            out[seed] = region;
            for (size_t i = 0; i < members.size(); ++i) {
                const auto& f = mesh->faces[members[i]];
                for (uint32_t c = f.cornerStart; c < f.cornerStart + f.cornerCount; ++c) {
                    const uint32_t edge = mesh->edgeIndex.at(mesh->corners[c].edgeID);
                    for (uint32_t other : mesh->edgeCorners[edge]) {
                        const uint32_t g = mesh->cornerFace[other];
                        if (out[g] || !joined(members[i], g, edge)) continue;
                        out[g] = region;
                        members.push_back(g);
                    }
                }
            }
        }
        return PG_OK;
    } catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}

PGStatus pg_mesh_mask_invert(PGMeshRef mesh, PGMeshRef* outMesh) {
    return editMask(mesh, outMesh, nullptr, [](PGMeshOpaque& m, const std::vector<uint8_t>& hidden) {
        for (size_t v = 0; v < m.vertices.size(); ++v) if (!hidden[v]) m.vertices[v].mask = std::clamp(1.0f - m.vertices[v].mask, 0.0f, 1.0f);
    });
}

PGStatus pg_mesh_mask_clear(PGMeshRef mesh, PGMeshRef* outMesh) {
    return editMask(mesh, outMesh, nullptr, [](PGMeshOpaque& m, const std::vector<uint8_t>& hidden) {
        for (size_t v = 0; v < m.vertices.size(); ++v) if (!hidden[v]) m.vertices[v].mask = 0.0f;
    });
}

PGStatus pg_mesh_mask_edit(PGMeshRef mesh, PGMaskEdit edit, uint32_t steps, PGMeshRef* outMesh) {
    if (steps < 1 || steps > 64 || edit < PG_MASK_GROW || edit > PG_MASK_EDGES) return PG_ERR_INVALID_ARGUMENT;
    return editMask(mesh, outMesh, nullptr, [&](PGMeshOpaque& m, const std::vector<uint8_t>& hidden) {
        if (edit == PG_MASK_CAVITIES || edit == PG_MASK_EDGES) {
            const auto normals = computeVertexNormals(m);
            const double reach = creaseReachOf(m), sign = edit == PG_MASK_CAVITIES ? 1 : -1;
            for (uint32_t v = 0; v < m.vertices.size(); ++v) if (!hidden[v]) {
                const double amount = smoothRamp(0.1, 0.6, sign * creaseAt(m, v, normals[v], Around{m, v}, reach));
                m.vertices[v].mask = std::max(m.vertices[v].mask, float(amount));
            }
            return;
        }
        PGAdjacency around;
        around.build(m.vertices.size(), [&](auto emit) {
            for (const auto& e : m.edges) {
                const uint32_t a = m.vertIndex.at(e.v0), b = m.vertIndex.at(e.v1);
                emit(a, b);
                emit(b, a);
            }
        });
        std::vector<float> next(m.vertices.size());
        for (uint32_t step = 0; step < steps; ++step) {
            for (uint32_t v = 0; v < next.size(); ++v) {
                const float own = m.vertices[v].mask;
                float low = own, high = own;
                double sum = 0;
                for (uint32_t w : around[v]) {
                    low = std::min(low, m.vertices[w].mask);
                    high = std::max(high, m.vertices[w].mask);
                    sum += m.vertices[w].mask;
                }
                const double mean = around[v].size() ? sum / double(around[v].size()) : own;
                double value = own;
                if (edit == PG_MASK_GROW) value = high;
                if (edit == PG_MASK_SHRINK) value = low;
                if (edit == PG_MASK_BLUR) value = 0.5 * (own + mean);
                if (edit == PG_MASK_SHARPEN) value = 0.5 + (own - 0.5) * 1.6 + 0.5 * (own - mean);
                next[v] = hidden[v] ? own : float(std::clamp(value, 0.0, 1.0));
            }
            for (uint32_t v = 0; v < next.size(); ++v) m.vertices[v].mask = next[v];
        }
    });
}

PGStatus pg_mesh_mask_outline(PGMeshRef mesh, PGScreenOutline outline, bool frontOnly, bool erase, PGMeshRef* outMesh, PGDiagnosticList* diagnostics) {
    if (!outline.xy || outline.count < 3 || outline.count > 4096 || !isFinite(outline.toClip)) return PG_ERR_INVALID_ARGUMENT;
    for (size_t i = 0; i < outline.count * 2; ++i) if (!isFinite(outline.xy[i])) return PG_ERR_NONFINITE;
    return editMask(mesh, outMesh, diagnostics, [&](PGMeshOpaque& m, const std::vector<uint8_t>& hidden) {
        double low[2] = {INFINITY, INFINITY}, high[2] = {-INFINITY, -INFINITY};
        for (size_t i = 0; i < outline.count * 2; ++i) {
            low[i % 2] = std::min(low[i % 2], outline.xy[i]);
            high[i % 2] = std::max(high[i % 2], outline.xy[i]);
        }
        const double* t = outline.toClip.m;
        auto inside = [&](const PGVec3d& p) {
            const double w = t[3] * p.x + t[7] * p.y + t[11] * p.z + t[15];
            if (w <= 1e-9) return false;
            const double x = (t[0] * p.x + t[4] * p.y + t[8] * p.z + t[12]) / w, y = (t[1] * p.x + t[5] * p.y + t[9] * p.z + t[13]) / w;
            if (x < low[0] || x > high[0] || y < low[1] || y > high[1]) return false;
            bool in = false;
            for (size_t i = 0, j = outline.count - 1; i < outline.count; j = i++) {
                const double xi = outline.xy[2 * i], yi = outline.xy[2 * i + 1], xj = outline.xy[2 * j], yj = outline.xy[2 * j + 1];
                if ((yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) in = !in;
            }
            return in;
        };
        const auto normals = frontOnly ? computeVertexNormals(m) : std::vector<PGVec3d>{};
        const PGVec3d eye{outline.eye[0], outline.eye[1], outline.eye[2]};
        auto faces = [&](const PGVec3d& p, const PGVec3d& n) {
            return dot(n, outline.eye[3] != 0 ? sub(eye, p) : eye) > 0;
        };
        for (uint32_t v = 0; v < m.vertices.size(); ++v) {
            if (hidden[v]) continue;
            const auto& p = m.vertices[v].position;
            bool hit = inside(p) && (!frontOnly || faces(p, normals[v]));
            if (!hit && outline.symmetryX) hit = inside(mirrorX(p)) && (!frontOnly || faces(mirrorX(p), mirrorX(normals[v])));
            if (hit) m.vertices[v].mask = erase ? 0.0f : 1.0f;
        }
    });
}

PGStatus pg_mesh_mask_extract(PGMeshRef mesh, double threshold, double thickness, const uint8_t uuid[16], PGMeshRef* outMesh, PGDiagnosticList* diagnostics) {
    if (outMesh) *outMesh = nullptr;
    if (!mesh || !outMesh || !uuid || !isFinite(threshold) || !isFinite(thickness)) return PG_ERR_INVALID_ARGUMENT;
    if (!(thickness > 1e-6)) return say(diagnostics, PG_ERR_INVALID_ARGUMENT, "The new object needs a thickness above zero.");
    try {
        std::vector<uint8_t> chosen(mesh->faces.size());
        for (size_t i = 0; i < chosen.size(); ++i) {
            const auto& f = mesh->faces[i];
            chosen[i] = !(f.flags & PG_FACE_SCULPT_HIDDEN);
            for (uint32_t k = 0; k < f.cornerCount && chosen[i]; ++k) chosen[i] = mesh->vertices[mesh->cornerVert[f.cornerStart + k]].mask >= threshold;
        }
        if (std::find(chosen.begin(), chosen.end(), 1) == chosen.end())
            return say(diagnostics, PG_ERR_INVALID_ARGUMENT, "No face is fully masked. Paint a mask over the part to extract.");

        // Two pieces that only touch in a point would share one wall edge. Give each its own point.
        std::vector<PGVertexRecord> vertices = mesh->vertices;
        for (auto& v : vertices) v.mask = 0;
        std::vector<uint64_t> cornerVertex(mesh->corners.size());
        for (size_t c = 0; c < cornerVertex.size(); ++c) cornerVertex[c] = mesh->corners[c].vertexID;
        uint64_t next = mesh->nextID;
        for (uint32_t v = 0; v < mesh->vertices.size(); ++v) {
            std::vector<uint32_t> open;
            for (uint32_t c : mesh->vertexCorners[v]) if (chosen[mesh->cornerFace[c]]) open.push_back(c);
            for (bool first = true; !open.empty(); first = false) {
                std::vector<uint32_t> fan{open.back()};
                open.pop_back();
                for (size_t i = 0; i < fan.size(); ++i) {
                    // Corners at this point joined across an edge that both faces use.
                    for (uint32_t edgeCorner : {fan[i], mesh->cornerPrev[fan[i]]}) {
                        const uint32_t twin = mesh->cornerTwin[edgeCorner];
                        if (twin == kInvalidIdx) continue;
                        const uint32_t other = mesh->cornerVert[twin] == v ? twin : mesh->cornerNext[twin];
                        const auto it = std::find(open.begin(), open.end(), other);
                        if (it != open.end()) { fan.push_back(other); open.erase(it); }
                    }
                }
                if (first) continue;
                auto copy = vertices[v];
                copy.id = next++;
                vertices.push_back(copy);
                for (uint32_t c : fan) cornerVertex[c] = copy.id;
            }
        }
        std::vector<FaceSpec> specs;
        for (size_t i = 0; i < chosen.size(); ++i) {
            if (!chosen[i]) continue;
            const auto& f = mesh->faces[i];
            FaceSpec spec;
            spec.id = f.id;
            spec.materialSlot = f.materialSlot;
            spec.flags = f.flags & ~uint32_t(PG_FACE_SET_BITS | PG_FACE_SCULPT_HIDDEN);
            for (uint32_t c = f.cornerStart; c < f.cornerStart + f.cornerCount; ++c) {
                spec.vertexIDs.push_back(cornerVertex[c]);
                spec.uvs.push_back(mesh->corners[c].uv);
                spec.cornerFlags.push_back(mesh->corners[c].flags & PG_CORNER_UNMAPPED_UV);
            }
            specs.push_back(std::move(spec));
        }
        PGMeshRef clean = nullptr, shell = nullptr;
        auto status = validateAndPublish(buildMeshFromSpecs(uuid, next, vertices, specs, nullptr, true), &clean, diagnostics);
        if (status != PG_OK) return status;
        status = pg_modifier_solidify(clean, thickness, 1, true, 0, &shell, diagnostics);
        pg_mesh_release(clean);
        if (status != PG_OK) return status;
        for (uint32_t c = 0; c < shell->corners.size(); ++c) if (shell->cornerTwin[c] == kInvalidIdx) {
            pg_mesh_release(shell);
            return say(diagnostics, PG_ERR_UNSUPPORTED_OPERATION, "The masked part does not form a clean piece. Grow or blur the mask and try again.");
        }
        *outMesh = shell;
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, diagnostics);
    } catch (...) {
        return handleUnknownException(diagnostics);
    }
}
