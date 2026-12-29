#include "pg_mesh_internal.hpp"
#include <array>
#include <algorithm>

namespace {
using namespace pg;

// A cross section joins two vertices on opposite sides of the opening.
// Keep the tangent oblique to the chord so a skewed rim stays skewed.
// The normal scale is the side of a square of equal section area.
struct Section {
    PGVec3d origin, across, along, normal;

    // Use the dual basis for the two boundary sections. The columns are
    // not generally orthogonal, so a transpose alone would shear the grid.
    Section inverse() const {
        const auto a = cross(along,normal);
        const double d = 1.0 / dot(across,a);
        return {origin, mul(a,d), mul(cross(normal,across),d), mul(cross(across,along),d)};
    }

    PGVec3d project(PGVec3d point) const {
        const auto p = sub(point,origin);
        return {dot(p,across),dot(p,along),dot(p,normal)};
    }

    PGVec3d place(PGVec3d p) const {
        return add(origin,add(mul(across,p.x),add(mul(along,p.y),mul(normal,p.z))));
    }
};

// A boundary corner supplies its UV and color independently of any
// discontinuity across the other incident edges.
struct Sample {
    std::array<uint32_t,4> corners{};
    std::array<double,4> weights{1,0,0,0};
    template<class Channel> float value(Channel read) const {
        double v = 0;
        for (int i=0; i<4; ++i) if (weights[i]) v += weights[i]*read(corners[i]);
        return float(v);
    }
    template<class Read> PGVec2f uv(Read read) const {
        return {value([&](auto i) { return read(i).x; }), value([&](auto i) { return read(i).y; })};
    }
    template<class Read> uint32_t flags(Read read) const {
        for (int i=0; i<4; ++i) if (weights[i] && (read(corners[i]) & PG_CORNER_UNMAPPED_UV))
            return PG_CORNER_UNMAPPED_UV;
        return 0; // New corners are never pinned.
    }
};

void extendLayers(const PGMeshOpaque& base, PGMeshOpaque& output, const std::vector<Sample>& grid,
                  const std::vector<uint32_t>& cornerGrid) {
    if (!base.layers) return;
    auto layers = std::make_shared<PGMeshLayers>(*base.layers);
    for (auto& layer : layers->uv.maps) {
        if (!layer.data) continue; // active UV lives in the corner records
        auto data = std::make_shared<PGMapSample>(*layer.data);
        data->uv.reserve(output.corners.size());
        data->flags.reserve(output.corners.size());
        for (auto index : cornerGrid) {
            data->uv.push_back(grid[index].uv([&](auto i) { return layer.data->uv[i]; }));
            data->flags.push_back(grid[index].flags([&](auto i) { return layer.data->flags[i]; }));
        }
        layer.data = data;
    }
    for (auto& layer : layers->color.maps) {
        auto data = std::make_shared<PGMapSample>(*layer.data);
        data->color.reserve(output.corners.size());
        for (auto index : cornerGrid) {
            const auto& s = grid[index];
            data->color.push_back({s.value([&](auto i){ return layer.data->color[i].x; }),
                                   s.value([&](auto i){ return layer.data->color[i].y; }),
                                   s.value([&](auto i){ return layer.data->color[i].z; }),
                                   s.value([&](auto i){ return layer.data->color[i].w; })});
        }
        layer.data = data;
    }
    output.layers = layers;
}
} // namespace

PGStatus pg_mesh_grid_fill(PGMeshRef mesh, const uint64_t* ids, size_t count, uint32_t span, int32_t offset,
                           bool simple, PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* diagnostics) {
    using namespace pg;
    if (!mesh || !ids || !outMesh) return PG_ERR_INVALID_ARGUMENT;
    *outMesh = nullptr;
    if (outRemap) *outRemap = {};
    try {
        auto fail = [&](PGStatus code, const char* reason) {
            DiagBuilder db;
            db.add(code,PG_DOMAIN_EDGE,0,reason);
            db.flush(diagnostics);
            return code;
        };
        if (mesh->readOnlyPreview) return fail(PG_ERR_UNSUPPORTED_OPERATION,"This shape can only be looked at. Repair it first, then edit it.");
        if (count < 4 || count%2 || count > mesh->edges.size() || span >= count/2)
            return fail(PG_ERR_INVALID_ARGUMENT,"Select an opening with an even number of edges, at least four, and use fewer columns than half of them.");
        // Bound the quadratic crossing test before allocating the candidate.
        if (count > 8192) return fail(PG_ERR_LIMIT_EXCEEDED,"This opening has more than 8,192 edges. Fill it with one face instead.");
        std::unordered_map<uint64_t,uint32_t> next;
        uint64_t current = UINT64_MAX;
        for (size_t i=0; i<count; ++i) {
            const auto edge = mesh->edgeIndex.find(ids[i]);
            if (edge == mesh->edgeIndex.end() || mesh->edgeCorners[edge->second].size() != 1)
                return fail(PG_ERR_INVALID_ARGUMENT,"Select only edges around an opening, not edges between two faces.");
            const auto ci = mesh->edgeCorners[edge->second][0];
            // Reverse the existing face use to orient every new quad.
            const auto from = mesh->corners[mesh->cornerNext[ci]].vertexID;
            if (!next.emplace(from,ci).second)
                return fail(PG_ERR_TOPOLOGY_INVARIANT,"The selected edges fork. Select the edges around one opening.");
            current = std::min(current,from);
        }
        const auto start = current;
        std::vector<uint32_t> rim;
        std::vector<PGVec3d> points;
        for (size_t i=0; i<count; ++i) {
            const auto it = next.find(current);
            if (it == next.end()) return fail(PG_ERR_TOPOLOGY_INVARIANT,"The selected edges are not connected. Select the edges around one opening.");
            rim.push_back(mesh->cornerNext[it->second]);
            points.push_back(mesh->vertices[mesh->vertIndex.at(current)].position);
            current = mesh->corners[it->second].vertexID;
            next.erase(it);
        }
        if (current != start) return fail(PG_ERR_TOPOLOGY_INVARIANT,"The selected edges do not go all the way around. Select every edge of the opening.");
        const auto normal = computeNewellNormal(points);
        if (lengthSq(normal)<0.5 || isPolygonSelfCrossing2D(points,normal,mesh->tolerance))
            return fail(PG_ERR_DEGENERATE_GEOMETRY,"This opening is too twisted for a grid. Fill it with one face instead.");

        const uint32_t n = uint32_t(count), half = n/2;
        uint32_t anchor = 0;
        auto turn = [&](uint32_t k) {
            return 1.0 - dot(normalize(sub(points[k],points[(k+n-1)%n])),
                             normalize(sub(points[(k+1)%n],points[k])));
        };
        if (!span) {
            // Prefer strong opposite corners, then the most balanced grid.
            for (uint32_t k=1; k<half; ++k)
                if (turn(k)+turn(k+half) > turn(anchor)+turn(anchor+half)+1e-6) anchor = k;
            span = half/2;
            double best = -1;
            for (uint32_t w=1; w<half; ++w) {
                const uint32_t at = (anchor+half-w)%half;
                const double score = turn(at)+turn(at+half);
                if (score > best+1e-6 || (std::abs(score-best)<1e-6 && std::abs(int(half)-2*int(w)) < std::abs(int(half)-2*int(span)))) {
                    best = score;
                    span = w;
                }
            }
        }
        const auto w = span, h = half-w, pitch = w+1;
        const size_t cells = size_t(w)*h;
        const auto corners = mesh->corners.size()+4*cells;
        if (cells*2 > kDefaultMaxTriangles || corners >= kInvalidIdx ||
            mesh->vertices.size()+cells >= kInvalidIdx || mesh->edges.size()+cells*2 >= kInvalidIdx ||
            mesh->nextID >= UINT64_MAX-8*cells || (mesh->layers && !mesh->layers->withinBudget(corners)))
            return fail(PG_ERR_LIMIT_EXCEEDED,"This opening is too large for a grid. Fill it with one face instead.");
        const uint32_t shift = (int64_t(anchor) - int64_t(offset)%n + n)%n;
        auto rimCorner = [&](uint32_t i) { return rim[(i+shift)%n]; };
        auto point = [&](uint32_t i) { return points[(i+shift)%n]; };
        // Transport both side profiles along the rim. Average normalized
        // edge directions first across the grid, then along it, so a long
        // edge cannot dominate the tangent at the opposite end of a chord.
        auto direction = [&](uint32_t x) {
            const auto top = normalize(sub(point(h+x+1),point(h+x)));
            const auto bottom = normalize(sub(point(n-x-1),point(n-x)));
            return normalize(add(top,bottom));
        };
        std::vector<Section> sections;
        std::vector<std::array<PGVec3d,2>> profiles;
        if (!simple && w>1 && h>1) {
            sections.reserve(w+1);
            auto previous = direction(0);
            for (uint32_t x=0; x<=w; ++x) {
                const auto current = x<w ? direction(x) : previous;
                const auto tangent = normalize(add(previous,current));
                previous = current;
                const auto at = point(h+x), chord = sub(point(n-x),at);
                const auto up = cross(normalize(chord),tangent);
                const double sine = length(up);
                // A singular section has no well-defined roll. Use the
                // corner-corrected blend for the entire opening in that case.
                if (sine < 1e-4 || lengthSq(current) < 0.5) {
                    sections.clear();
                    break;
                }
                const double size = length(chord);
                sections.push_back({at,chord,mul(tangent,size),mul(up,size/std::sqrt(sine))});
            }
            if (!sections.empty()) {
                const auto left = sections.front().inverse();
                const auto right = sections.back().inverse();
                profiles.reserve(h-1);
                for (uint32_t y=1; y<h; ++y) {
                    profiles.push_back({left.project(point(h-y)),right.project(point(half+y))});
                }
            }
        }
        const auto& donor = mesh->faces[mesh->cornerFace[rimCorner(0)]];
        auto dst = std::make_unique<PGMeshOpaque>();
        std::copy_n(mesh->uuid,16,dst->uuid);
        dst->nextID = mesh->nextID;
        dst->vertices = mesh->vertices;
        dst->edges = mesh->edges;
        dst->faces = mesh->faces;
        dst->corners = mesh->corners;
        dst->vertices.reserve(mesh->vertices.size()+(w-1)*(h-1));
        dst->edges.reserve(mesh->edges.size()+2*cells-w-h);
        dst->faces.reserve(mesh->faces.size()+cells);
        dst->corners.reserve(corners);
        RemapBuilder remap;
        std::vector<Sample> samples(pitch*(h+1));
        std::vector<uint32_t> vertices(samples.size());
        for (uint32_t x=0; x<=w; ++x) for (uint32_t y=0; y<=h; ++y) {
            const auto index = y*pitch+x;
            auto& s = samples[index];
            if (x==0 || x==w || y==0 || y==h) {
                const auto c = rimCorner(x==0 ? h-y : x==w ? half+y : y==0 ? h+x : n-x);
                vertices[index] = mesh->cornerVert[c];
                s.corners[0] = c;
                continue;
            }
            const double u = double(x)/w, v = double(y)/h;
            const double a = u*(1-u), b = v*(1-v);
            const double horizontal = b/(a+b);
            s.corners = {rimCorner(h-y),rimCorner(half+y),rimCorner(h+x),rimCorner(n-x)};
            s.weights = {(1-u)*horizontal,u*horizontal,(1-v)*(1-horizontal),v*(1-horizontal)};
            PGVec3d position;
            if (!sections.empty()) {
                const auto& profile = profiles[y-1];
                position = sections[x].place(lerp(profile[0],profile[1],u));
            } else {
                const auto row = lerp(point(h-y),point(half+y),u);
                const auto column = lerp(point(h+x),point(n-x),v);
                if (simple) {
                    position = lerp(column,row,horizontal);
                } else {
                    // Singular frame fallback. Subtract the bilinear corner
                    // surface counted twice by the rail interpolants.
                    const auto top = lerp(point(h),point(half),u);
                    const auto bottom = lerp(point(0),point(half+h),u);
                    position = sub(add(row,column),lerp(top,bottom,v));
                }
            }
            const float mask = s.value([&](auto i){ return mesh->vertices[mesh->cornerVert[i]].mask; });
            vertices[index] = uint32_t(dst->vertices.size());
            dst->vertices.push_back({dst->allocID(),position,mask});
            remap.createdVertices.push_back(dst->vertices.back().id);
        }

        std::unordered_map<EdgeKey,uint64_t,EdgeKeyHash> edges;
        for (size_t i=0; i<count; ++i) {
            const auto& edge = mesh->edges[mesh->edgeIndex.at(ids[i])];
            edges.emplace(EdgeKey(edge.v0,edge.v1),edge.id);
        }
        std::vector<uint32_t> cornerGrid;
        cornerGrid.reserve(cells*4);
        const bool strip = (w == 1) != (h == 1);
        if (strip) samples.reserve(samples.size()+2*cells);
        for (uint32_t y=0; y<h; ++y) for (uint32_t x=0; x<w; ++x) {
            const auto i = y*pitch+x;
            const std::array<uint32_t,4> quad = {i,i+1,i+1+pitch,i+pitch};
            auto pos = [&](int k){ return dst->vertices[vertices[quad[k]]].position; };
            if (dot(cross(sub(pos(2),pos(0)),sub(pos(3),pos(1))),normal) <= 0)
                return fail(PG_ERR_DEGENERATE_GEOMETRY,"The grid would fold over itself. Try a different span or offset, or choose Simple Interpolation.");
            const auto faceID = dst->allocID();
            dst->faces.push_back({faceID,uint32_t(dst->corners.size()),4,donor.materialSlot,donor.flags});
            remap.createdFaces.push_back(faceID);
            remap.selectedResult.push_back(faceID);
            for (int k=0; k<4; ++k) {
                const auto a = dst->vertices[vertices[quad[k]]].id;
                const auto b = dst->vertices[vertices[quad[(k+1)%4]]].id;
                const auto [it,fresh] = edges.try_emplace(EdgeKey(a,b),dst->nextID);
                if (fresh) {
                    dst->edges.push_back({dst->allocID(),a,b,PG_EDGE_NONE});
                    remap.createdEdges.push_back(it->second);
                }
                // A strip can copy both endpoints of each long-side edge,
                // even across seams. Prefer these over the two short ends.
                // The wall runs opposite to the quad along the shared edge.
                auto sample = quad[k];
                if (strip && (w == 1 ? k%2 == 0 : k%2 == 1)) {
                    const auto from = samples[quad[(k+3)%4]].corners[0];
                    sample = uint32_t(samples.size());
                    samples.emplace_back().corners[0] = mesh->cornerPrev[from];
                }
                const auto& s = samples[sample];
                const auto uv = s.uv([&](auto j){ return mesh->corners[j].uv; });
                const auto flags = s.flags([&](auto j){ return mesh->corners[j].flags; });
                dst->corners.push_back({dst->allocID(),a,it->second,uv,{},flags});
                cornerGrid.push_back(sample);
            }
        }
        extendLayers(*mesh,*dst,samples,cornerGrid);
        dst->rebuildTopology();
        if (outRemap) {
            remap.flush(outRemap);
            if (outRemap->createdVertices.count != remap.createdVertices.size() ||
                outRemap->createdEdges.count != remap.createdEdges.size() ||
                outRemap->createdFaces.count != cells || outRemap->selectedResult.count != cells) {
                pg_remap_table_free(outRemap);
                return PG_ERR_OUT_OF_MEMORY;
            }
        }
        const auto status = validateAndPublish(dst.release(),outMesh,diagnostics);
        if (status != PG_OK && outRemap) pg_remap_table_free(outRemap);
        return status;
    } catch (const std::exception& e) { return handleStdException(e,diagnostics); }
    catch (...) { return handleUnknownException(diagnostics); }
}
