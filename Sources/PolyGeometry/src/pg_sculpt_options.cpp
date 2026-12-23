#include "pg_sculpt_session.hpp"
#include <queue>

// Stamps, automatic masks and the brushes added with them. pg_sculpt.cpp owns the session and the stroke.

using namespace pg;

double PGSculptStampOpaque::sample(double u, double v, double texels) const {
    size_t index = 0;
    while (index + 1 < levels.size() && texels >= 1.5) { texels *= 0.5; ++index; }
    const auto& level = levels[index];
    const double x = (u - std::floor(u)) * level.width - 0.5, y = (v - std::floor(v)) * level.height - 0.5;
    const double fx = std::floor(x), fy = std::floor(y);
    auto wrap = [](double i, uint32_t n) { const auto k = static_cast<int64_t>(i) % int64_t(n); return static_cast<uint32_t>(k < 0 ? k + n : k); };
    const uint32_t x0 = wrap(fx, level.width), x1 = wrap(fx + 1, level.width), y0 = wrap(fy, level.height), y1 = wrap(fy + 1, level.height);
    const auto at = [&](uint32_t i, uint32_t j) { return double(level.pixels[size_t(j) * level.width + i]); };
    return std::lerp(std::lerp(at(x0, y0), at(x1, y0), x - fx), std::lerp(at(x0, y1), at(x1, y1), x - fx), y - fy);
}

PGStatus pg_sculpt_stamp_create(const float* pixels, uint32_t width, uint32_t height, PGSculptStampRef* out) {
    if (out) *out = nullptr;
    if (!pixels || !out || width < 1 || height < 1) return PG_ERR_INVALID_ARGUMENT;
    if (width > 2048 || height > 2048) return PG_ERR_LIMIT_EXCEEDED;
    try {
        auto stamp = std::make_unique<PGSculptStampOpaque>();
        stamp->levels.push_back({width, height, std::vector<float>(pixels, pixels + size_t(width) * height)});
        for (float& p : stamp->levels[0].pixels) {
            if (!isFinite(p)) return PG_ERR_NONFINITE;
            p = std::clamp(p, 0.0f, 1.0f);
        }
        while (stamp->levels.back().width > 1 && stamp->levels.back().height > 1) {
            const auto& from = stamp->levels.back();
            PGSculptStampOpaque::Level to{from.width / 2, from.height / 2, {}};
            to.pixels.resize(size_t(to.width) * to.height);
            for (uint32_t y = 0; y < to.height; ++y) for (uint32_t x = 0; x < to.width; ++x) {
                const float* row = from.pixels.data() + size_t(2 * y) * from.width + 2 * x;
                to.pixels[size_t(y) * to.width + x] = 0.25f * (row[0] + row[1] + row[from.width] + row[from.width + 1]);
            }
            stamp->levels.push_back(std::move(to));
        }
        *out = stamp.release();
        return PG_OK;
    } catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}

void pg_sculpt_stamp_release(PGSculptStampRef stamp) {
    if (stamp && stamp->refCount.fetch_sub(1) == 1) delete stamp;
}

PGStatus pg_sculpt_session_set_options(PGSculptSessionRef session, const PGSculptOptions* options) {
    if (!session) return PG_ERR_INVALID_ARGUMENT;
    if (!options) {
        session->setStamp(nullptr);
        session->options = {};
        session->hasOptions = false;
        return PG_OK;
    }
    const auto& o = *options;
    for (double v : {o.creaseAmount, o.planeAngle, o.layerHeight, o.stampScale, o.stampAngle, o.stampJitter})
        if (!isFinite(v)) return PG_ERR_NONFINITE;
    if (!isFinite(o.stampUp)) return PG_ERR_NONFINITE;
    if (o.faceSet > 0xFFFF || o.layerHeight < 0 || (o.stamp && !(o.stampScale > 1e-3 && o.stampScale <= 100)) ||
        o.stampMode > PG_STAMP_ROLLED || o.planeAngle < 0 || o.planeAngle > 3) return PG_ERR_INVALID_ARGUMENT;
    session->setStamp(o.stamp);
    session->options = o; // the same stamp, already retained
    session->hasOptions = true;
    return PG_OK;
}

PGStatus pg_sculpt_session_set_pass(PGSculptSessionRef session, uint32_t pass) {
    if (!session || pass >= 64) return PG_ERR_INVALID_ARGUMENT;
    try {
        if (pass >= session->passes.size()) session->passes.resize(pass + 1);
    } catch (...) { return PG_ERR_OUT_OF_MEMORY; }
    session->pass = pass;
    return PG_OK;
}

PGStatus pg_sculpt_session_reset(PGSculptSessionRef session) {
    if (!session || !session->working) return PG_ERR_INVALID_ARGUMENT;
    try {
        auto& s = *session;
        if (s.touched) {
            s.needStartNormals();
            s.working->vertices = s.original->vertices;
            s.vertNormals = s.startNormals;
            s.working->cachedBounds = s.original->cachedBounds;
            s.bvh.refit(s.working->vertices);
            s.touched = false;
        }
        s.working->faces = s.original->faces;
        s.layer.clear();
        for (auto& pass : s.passes) pass = {};
        return PG_OK;
    } catch (...) { return PG_ERR_OUT_OF_MEMORY; }
}

PGSculptStrokeState pg_sculpt_session_stroke_state(PGSculptSessionRef session) {
    return session ? session->now().stroke : PGSculptStrokeState{};
}

PGStatus pg_sculpt_session_set_stroke_state(PGSculptSessionRef session, PGSculptStrokeState state) {
    if (!session || !isFinite(state.travelled) || !isFinite(state.direction)) return PG_ERR_INVALID_ARGUMENT;
    session->now().stroke = state;
    return PG_OK;
}

PGVec3d pg::closestOnTriangle(const PGVec3d& p, const PGVec3d& a, const PGVec3d& b, const PGVec3d& c) {
    const auto ab = sub(b, a), ac = sub(c, a), ap = sub(p, a);
    const double d1 = dot(ab, ap), d2 = dot(ac, ap);
    if (d1 <= 0 && d2 <= 0) return a;
    const auto bp = sub(p, b);
    const double d3 = dot(ab, bp), d4 = dot(ac, bp);
    if (d3 >= 0 && d4 <= d3) return b;
    const double vc = d1 * d4 - d3 * d2;
    if (vc <= 0 && d1 >= 0 && d3 <= 0) return add(a, mul(ab, d1 / (d1 - d3)));
    const auto cp = sub(p, c);
    const double d5 = dot(ab, cp), d6 = dot(ac, cp);
    if (d6 >= 0 && d5 <= d6) return c;
    const double vb = d5 * d2 - d1 * d6;
    if (vb <= 0 && d2 >= 0 && d6 <= 0) return add(a, mul(ac, d2 / (d2 - d6)));
    const double va = d3 * d6 - d5 * d4;
    if (va <= 0 && d4 >= d3 && d5 >= d6) return add(b, mul(sub(c, b), (d4 - d3) / ((d4 - d3) + (d5 - d6))));
    const double sum = va + vb + vc;
    if (!(std::abs(sum) > 1e-300)) return a;
    return add(a, add(mul(ab, vb / sum), mul(ac, vc / sum)));
}

namespace {

uint32_t setOf(const PGFaceRecord& f) { return (f.flags & PG_FACE_SET_BITS) >> PG_FACE_SET_SHIFT; }

// The nearest visible triangle within reach, or none.
const TriRef* nearestTriangle(const PGSculptSessionOpaque& s, const PGVec3d& p, double reach) {
    std::vector<uint32_t> hits;
    const TriRef* best = nullptr;
    // Most dabs start on the surface. Look close by before searching the whole brush.
    for (double r : {reach * 0.1, reach}) {
        hits.clear();
        s.bvh.querySphere(p, r, hits);
        double least = r * r;
        for (uint32_t i : hits) {
            const auto& t = s.bvh.triangles()[i];
            if (s.working->faces[t.faceIdx].flags & PG_FACE_SCULPT_HIDDEN) continue;
            const auto& v = s.working->vertices;
            const double d = distSq(p, closestOnTriangle(p, v[t.v[0]].position, v[t.v[1]].position, v[t.v[2]].position));
            if (d <= least) { least = d; best = &t; }
        }
        if (best) break;
    }
    return best;
}

uint32_t nearestCorner(const PGSculptSessionOpaque& s, const TriRef& t, const PGVec3d& p) {
    uint32_t best = t.v[0];
    for (uint32_t v : t.v) if (distSq(s.working->vertices[v].position, p) < distSq(s.working->vertices[best].position, p)) best = v;
    return best;
}

void buildParts(PGSculptSessionOpaque& s) {
    const size_t n = s.working->vertices.size();
    s.part.assign(n, 0);
    std::vector<uint8_t> seen(n);
    std::vector<uint32_t> members;
    for (uint32_t seed = 0; seed < n; ++seed) {
        if (seen[seed]) continue;
        members.assign(1, seed);
        seen[seed] = 1;
        uint64_t lowest = UINT64_MAX;
        for (size_t i = 0; i < members.size(); ++i) {
            lowest = std::min(lowest, s.working->vertices[members[i]].id);
            for (uint32_t w : s.vertNeighbors[members[i]]) if (!seen[w]) { seen[w] = 1; members.push_back(w); }
        }
        for (uint32_t v : members) s.part[v] = lowest;
    }
}

void buildBorder(PGSculptSessionOpaque& s) {
    const auto& m = *s.working;
    s.border.assign(m.vertices.size(), 2);
    for (size_t e = 0; e < m.edges.size(); ++e) if (m.edgeCorners[e].size() < 2)
        for (uint64_t id : {m.edges[e].v0, m.edges[e].v1}) s.border[m.vertIndex.at(id)] = 0;
    for (uint32_t v = 0; v < s.border.size(); ++v) if (s.border[v] == 2)
        for (uint32_t w : s.vertNeighbors[v]) if (s.border[w] == 0) { s.border[v] = 1; break; }
}

} // namespace

void pg::startStroke(PGSculptSessionOpaque& s, const SculptDab& dab) {
    auto& stroke = s.now().stroke;
    const auto& o = s.options;
    if (!stroke.started) {
        const bool middle = dab.symmetryX && std::abs(dab.previous.x) <= kSymPlaneEps;
        const auto* t = nearestTriangle(s, middle ? besidePlane(dab.previous, 1, dab.radius) : dab.previous, dab.radius);
        if (!t) return;
        stroke.startSide = middle ? 0 : dab.previous.x < 0 ? -1 : 1;
        stroke.started = true;
        stroke.faceSet = setOf(s.working->faces[t->faceIdx]);
        stroke.mirrorFaceSet = stroke.faceSet;
        if ((o.autoMask & PG_AUTOMASK_CONNECTED) && s.part.empty()) buildParts(s);
        if (!s.part.empty()) stroke.part = stroke.mirrorPart = s.part[t->v[0]];
        if (dab.symmetryX) {
            if (const auto* other = nearestTriangle(s, middle ? besidePlane(dab.previous, -1, dab.radius) : mirrorX(dab.previous), dab.radius)) {
                stroke.hasMirror = true;
                stroke.mirrorFaceSet = setOf(s.working->faces[other->faceIdx]);
                if (!s.part.empty()) stroke.mirrorPart = s.part[other->v[0]];
            }
        }
    }
    if ((o.autoMask & PG_AUTOMASK_CONNECTED) && s.part.empty()) buildParts(s);
    if ((o.autoMask & PG_AUTOMASK_OPEN_BORDERS) && s.border.empty()) buildBorder(s);
    if ((o.autoMask & (PG_AUTOMASK_CAVITIES | PG_AUTOMASK_EDGES)) && s.crease.empty()) {
        s.crease.assign(s.working->vertices.size(), std::numeric_limits<float>::quiet_NaN());
        s.creaseReach = creaseReachOf(*s.original);
        s.needStartNormals();
    }
}

double pg::autoMaskAt(PGSculptSessionOpaque& s, uint32_t vi, bool mirrorSide, bool onSymPlane) {
    const uint32_t mask = s.options.autoMask;
    const auto& stroke = s.now().stroke;
    double weight = 1;
    if ((mask & (PG_AUTOMASK_FACE_SET | PG_AUTOMASK_CONNECTED)) && !stroke.started) return 0;
    if (mask & PG_AUTOMASK_FACE_SET) {
        // Points shared with another set would drag that set along, so only inner points move.
        auto inside = [&](uint32_t set) {
            for (uint32_t f : s.vertFaces[vi]) if (setOf(s.working->faces[f]) != set) return false;
            return true;
        };
        if (!inside(mirrorSide ? stroke.mirrorFaceSet : stroke.faceSet) && !(onSymPlane && inside(stroke.mirrorFaceSet))) return 0;
    }
    if (mask & PG_AUTOMASK_CONNECTED) {
        const uint64_t part = s.part[vi];
        if (part != (mirrorSide ? stroke.mirrorPart : stroke.part) && !(onSymPlane && part == stroke.mirrorPart)) return 0;
    }
    if (mask & PG_AUTOMASK_OPEN_BORDERS) weight *= 0.5 * s.border[vi];
    if (mask & (PG_AUTOMASK_CAVITIES | PG_AUTOMASK_EDGES)) {
        float& crease = s.crease[vi];
        if (std::isnan(crease)) crease = static_cast<float>(creaseAt(*s.original, vi, s.startNormals[vi], s.vertNeighbors[vi], s.creaseReach));
        double amount = 0;
        if (mask & PG_AUTOMASK_CAVITIES) amount = smoothRamp(0.1, 0.6, crease);
        if (mask & PG_AUTOMASK_EDGES) amount = std::max(amount, smoothRamp(0.1, 0.6, -crease));
        weight *= 1 - std::clamp(s.options.creaseAmount, 0.0, 1.0) * amount;
    }
    return weight;
}

StampFrame pg::stampFrame(PGSculptSessionOpaque& s, const SculptDab& dab, const PGVec3d& center, const std::vector<uint32_t>& candidates) {
    StampFrame frame;
    const auto& o = s.options;
    if (!o.stamp) return frame;
    const auto& stroke = s.now().stroke;
    const auto n = normalize(dab.normal);
    auto level = [&](const PGVec3d& d) { return normalize(sub(d, mul(n, dot(d, n)))); };
    PGVec3d up = o.stampMode == PG_STAMP_UPRIGHT || !stroke.hasDirection ? level(o.stampUp) : level(stroke.direction);
    if (lengthSq(up) < 0.5) up = level(std::abs(n.y) < 0.9 ? PGVec3d{0, 1, 0} : PGVec3d{0, 0, -1});
    double turn = o.stampAngle;
    if (o.stampMode != PG_STAMP_ROLLED) {
        if (o.stampJitter > 0) {
            uint32_t h = (o.seed + 1) * 2654435761u ^ (stroke.dabs + 1) * 2246822519u;
            h ^= h >> 15; h *= 3266489917u; h ^= h >> 13;
            turn += std::clamp(o.stampJitter, 0.0, 1.0) * 6.283185307179586 * (double(h) / 4294967296.0 - 0.5);
        }
    } else {
        frame.offset = stroke.travelled;
    }
    frame.stamp = o.stamp;
    frame.cosine = std::cos(turn);
    frame.sine = std::sin(turn);
    frame.center = center;
    frame.up = up;
    frame.right = cross(up, n);
    frame.scale = dab.radius * o.stampScale;
    double sum = 0;
    size_t count = 0;
    for (size_t i = 0; i < candidates.size(); i += 1 + candidates.size() / 24) for (uint32_t w : s.vertNeighbors[candidates[i]]) {
        sum += dist(s.working->vertices[candidates[i]].position, s.working->vertices[w].position);
        ++count;
    }
    if (count) frame.texels = sum / double(count) / (2 * frame.scale) * std::max(o.stamp->levels[0].width, o.stamp->levels[0].height);
    return frame;
}

void pg::layerDab(PGSculptSessionOpaque& s, const SculptDab& dab, const std::vector<std::tuple<uint32_t, double, double>>& weights, std::vector<uint32_t>& dirty) {
    s.needStartNormals();
    if (s.layer.empty()) s.layer.assign(s.working->vertices.size(), 0);
    const double height = (s.options.layerHeight > 0 ? s.options.layerHeight : dab.radius * 0.2) * (dab.invert ? -1 : 1);
    for (const auto& [vi, w, share] : weights) {
        // The stroke may cross itself and still stops at one height above the surface it started on.
        const double amount = std::min(share, s.layer[vi] + dab.strength * std::clamp(dab.pressure, 0.0, 2.0) * w);
        if (amount <= s.layer[vi]) continue;
        s.layer[vi] = static_cast<float>(amount);
        auto& v = s.working->vertices[vi];
        const auto& p = s.original->vertices[vi].position;
        v.position = add(p, mul(s.startNormals[vi], height * amount));
        if (dab.symmetryX && std::abs(p.x) <= kSymPlaneEps) v.position.x = 0;
        dirty.push_back(vi);
    }
}

void pg::slideRelaxDab(PGSculptSessionOpaque& s, const SculptDab& dab, const std::vector<std::tuple<uint32_t, double, bool, bool>>& weights, std::vector<uint32_t>& dirty) {
    const auto& m = *s.working;
    if (s.border.empty()) buildBorder(s);
    const auto delta = sub(dab.position, dab.previous);
    const double gain = std::clamp(dab.strength * dab.pressure, 0.0, 1.0);
    std::vector<std::pair<uint32_t, PGVec3d>> moves;
    moves.reserve(weights.size());
    for (const auto& [vi, w, mirrored, onPlane] : weights) {
        const auto& around = s.vertNeighbors[vi];
        if (around.empty() || s.border[vi] == 0) continue; // an open border keeps its outline
        const auto& p = m.vertices[vi].position;
        const auto& n = s.vertNormals[vi];
        PGVec3d mean{0, 0, 0};
        double shortest = std::numeric_limits<double>::infinity();
        for (uint32_t k : around) {
            mean = add(mean, m.vertices[k].position);
            shortest = std::min(shortest, dist(p, m.vertices[k].position));
        }
        auto move = mul(sub(mul(mean, 1.0 / double(around.size())), p), 0.5 * gain * w);
        if (!dab.invert) move = add(move, mul(mirrored ? mirrorX(delta) : delta, gain * w));
        move = sub(move, mul(n, dot(move, n)));
        if (onPlane) move.x = 0;
        // Stay among the faces around the point, where the old surface is known.
        const double far = length(move), limit = 0.45 * shortest;
        if (far > limit) move = mul(move, limit / far);
        if (far <= 1e-14) continue;
        const auto wanted = add(p, move);
        PGVec3d best = p;
        double least = std::numeric_limits<double>::infinity();
        for (uint32_t fi : s.vertFaces[vi]) {
            const auto& f = m.faces[fi];
            const auto corner = [&](uint32_t k) { return m.vertices[m.cornerVert[f.cornerStart + k]].position; };
            for (uint32_t k = 2; k < f.cornerCount; ++k) {
                const auto q = closestOnTriangle(wanted, corner(0), corner(k - 1), corner(k));
                const double d = distSq(q, wanted);
                if (d < least) { least = d; best = q; }
            }
        }
        if (onPlane) best.x = 0;
        moves.emplace_back(vi, best);
    }
    for (const auto& [vi, p] : moves) {
        s.working->vertices[vi].position = p;
        dirty.push_back(vi);
    }
}

void pg::faceSetDab(PGSculptSessionOpaque& s, const SculptDab& dab) {
    auto& m = *s.working;
    const auto view = normalize(dab.view);
    const auto normal = normalize(dab.normal);
    const uint32_t bits = dab.invert ? 0 : s.options.faceSet << PG_FACE_SET_SHIFT;
    const bool middle = dab.symmetryX && std::abs(dab.position.x) <= kSymPlaneEps;
    auto paint = [&](const PGVec3d& center, bool mirrored) {
        const auto direction = mirrored ? mirrorX(view) : view;
        const double facing = dot(view, normal) >= 0 ? 1 : -1;
        std::vector<uint32_t> hits;
        s.bvh.querySphere(center, dab.radius, hits);
        const auto* under = nearestTriangle(s, middle ? besidePlane(center, mirrored ? -1 : 1, dab.radius) : center, dab.radius);
        for (uint32_t i : hits) {
            const auto& t = s.bvh.triangles()[i];
            auto& f = m.faces[t.faceIdx];
            if (f.flags & PG_FACE_SCULPT_HIDDEN) continue;
            PGVec3d middle{0, 0, 0};
            for (uint32_t k = 0; k < f.cornerCount; ++k) middle = add(middle, m.vertices[m.cornerVert[f.cornerStart + k]].position);
            middle = mul(middle, 1.0 / f.cornerCount);
            // The face under the pointer counts even when it is larger than the brush.
            if (distSq(middle, center) > dab.radius * dab.radius && !(under && under->faceIdx == t.faceIdx)) continue;
            if (dab.frontFaceOnly && lengthSq(view) > 0.5) {
                const auto &a = m.vertices[t.v[0]].position, &b = m.vertices[t.v[1]].position, &c = m.vertices[t.v[2]].position;
                if (dot(normalize(cross(sub(b, a), sub(c, a))), direction) * facing < -0.05) continue;
            }
            f.flags = (f.flags & ~uint32_t(PG_FACE_SET_BITS)) | bits;
        }
    };
    paint(dab.position, false);
    if (dab.symmetryX) paint(mirrorX(dab.position), true);
}

namespace {

struct Limb {
    std::vector<double> weight; // empty when nothing was found
    PGVec3d pivot{};
};

Limb findLimb(PGSculptSessionOpaque& s, const std::vector<uint32_t>& seeds, double radius, bool wholeSet, uint32_t set, uint32_t otherSet) {
    const auto& m = *s.working;
    const size_t n = m.vertices.size();
    using Entry = std::pair<double, uint32_t>;
    auto spread = [&](const std::vector<uint32_t>& from, double limit, auto enter) {
        std::vector<double> reach(n, std::numeric_limits<double>::infinity());
        std::priority_queue<Entry, std::vector<Entry>, std::greater<>> queue;
        for (uint32_t v : from) { reach[v] = 0; queue.push({0, v}); }
        while (!queue.empty()) {
            const auto [d, v] = queue.top();
            queue.pop();
            if (d > reach[v]) continue;
            for (uint32_t w : s.vertNeighbors[v]) {
                const double next = d + dist(m.vertices[v].position, m.vertices[w].position);
                if (next < reach[w] && next < limit && enter(w)) { reach[w] = next; queue.push({next, w}); }
            }
        }
        return reach;
    };
    auto inSet = [&](uint32_t v) {
        for (uint32_t f : s.vertFaces[v]) if (const uint32_t here = setOf(m.faces[f]); here == set || here == otherSet) return true;
        return false;
    };
    const double infinity = std::numeric_limits<double>::infinity();
    const auto near = wholeSet ? spread(seeds, infinity, inSet) : spread(seeds, radius, [](uint32_t) { return true; });

    // Everything that hangs on the rest of the shape only through this region moves with it. The largest other piece is the body.
    std::vector<uint32_t> piece(n, 0), members;
    std::vector<size_t> size{0};
    for (uint32_t v = 0; v < n; ++v) if (near[v] < infinity) piece[v] = kInvalidIdx;
    for (uint32_t v = 0; v < n; ++v) {
        if (near[v] == infinity) continue;
        for (uint32_t start : s.vertNeighbors[v]) {
            if (piece[start] != 0) continue;
            const uint32_t id = static_cast<uint32_t>(size.size());
            members.assign(1, start);
            piece[start] = id;
            for (size_t i = 0; i < members.size(); ++i)
                for (uint32_t w : s.vertNeighbors[members[i]]) if (piece[w] == 0) { piece[w] = id; members.push_back(w); }
            size.push_back(members.size());
        }
    }
    if (size.size() == 1) return {};
    const uint32_t body = static_cast<uint32_t>(std::max_element(size.begin(), size.end()) - size.begin());
    auto moves = [&](uint32_t v) { return piece[v] != 0 && piece[v] != body; };

    Limb limb;
    std::vector<uint32_t> rim;
    PGVec3d sum{0, 0, 0};
    for (uint32_t v = 0; v < n; ++v) {
        if (piece[v] != kInvalidIdx) continue;
        if (std::none_of(s.vertNeighbors[v].begin(), s.vertNeighbors[v].end(), [&](uint32_t w) { return piece[w] == body; })) continue;
        rim.push_back(v);
        sum = add(sum, m.vertices[v].position);
    }
    limb.pivot = mul(sum, 1.0 / double(rim.size()));
    // Bend over a band around the joint instead of folding at one ring of edges.
    const double band = 0.4 * radius;
    const auto far = spread(rim, band, [](uint32_t) { return true; });
    limb.weight.assign(n, 0);
    for (uint32_t v = 0; v < n; ++v) {
        const bool moving = moves(v);
        if (far[v] == infinity) { limb.weight[v] = moving ? 1 : 0; continue; }
        limb.weight[v] = smoothRamp(-band, band, moving ? far[v] : -far[v]);
    }
    return limb;
}

PGVec3d turnAround(const PGVec3d& p, const PGVec3d& pivot, const PGVec3d& axis, double angle) {
    const auto r = sub(p, pivot);
    const double c = std::cos(angle), sn = std::sin(angle);
    return add(pivot, add(add(mul(r, c), mul(cross(axis, r), sn)), mul(axis, dot(axis, r) * (1 - c))));
}

} // namespace

void pg::findPose(PGSculptSessionOpaque& s, const SculptDab& dab) {
    PGSculptSessionOpaque::Pose pose;
    pose.grab = dab.previous;
    const auto* hit = nearestTriangle(s, pose.grab, dab.radius);
    if (!hit) return;
    const bool wholeSet = (s.options.autoMask & PG_AUTOMASK_FACE_SET) != 0;
    const char* tooLarge = wholeSet
        ? "This face set covers the whole part, so there is no joint to turn around. Start on a smaller face set."
        : "The brush covers the whole part, so there is no joint to turn around. Make the brush smaller.";
    pose.onSymPlane = dab.symmetryX && std::abs(pose.grab.x) <= std::max(kSymPlaneEps, 0.1 * dab.radius);
    uint32_t set = setOf(s.working->faces[hit->faceIdx]);
    std::vector<uint32_t> seeds{nearestCorner(s, *hit, pose.grab)}, otherSeeds;
    uint32_t otherSet = set;
    const bool middle = dab.symmetryX && std::abs(pose.grab.x) <= kSymPlaneEps;
    // On the plane both sides find the same face, so look for the partner of the point instead.
    const auto across = mirrorX(middle ? s.working->vertices[seeds[0]].position : pose.grab);
    if (dab.symmetryX) if (const auto* opposite = nearestTriangle(s, across, dab.radius)) {
        // A limb in the middle grows from both sides, so that it ends up even.
        (pose.onSymPlane ? seeds : otherSeeds).push_back(nearestCorner(s, *opposite, across));
        otherSet = setOf(s.working->faces[opposite->faceIdx]);
    }
    if (middle) {
        if (const auto* t = nearestTriangle(s, besidePlane(pose.grab, 1, dab.radius), dab.radius)) set = setOf(s.working->faces[t->faceIdx]);
        if (const auto* t = nearestTriangle(s, besidePlane(pose.grab, -1, dab.radius), dab.radius)) otherSet = setOf(s.working->faces[t->faceIdx]);
    }
    const auto limb = findLimb(s, seeds, dab.radius, wholeSet, set, pose.onSymPlane ? otherSet : set);
    if (limb.weight.empty()) throw SculptRefusal(tooLarge);
    pose.pivot = limb.pivot;
    if (pose.onSymPlane) pose.pivot.x = pose.grab.x = 0;
    Limb other;
    if (!otherSeeds.empty()) other = findLimb(s, otherSeeds, dab.radius, wholeSet, otherSet, otherSet);
    pose.mirrorPivot = other.pivot;
    for (uint32_t v = 0; v < limb.weight.size(); ++v) {
        double a = limb.weight[v], b = other.weight.empty() ? 0 : other.weight[v];
        if ((a <= 1e-6 && b <= 1e-6) || (!s.locked.empty() && s.locked[v])) continue;
        const double free = 1.0 - double(std::clamp(s.working->vertices[v].mask, 0.0f, 1.0f));
        if (free <= 1e-9) continue;
        // Where both limbs meet, share the turn instead of adding it up.
        const double share = free / std::max(1.0, a + b);
        pose.items.push_back({v, a * share, b * share, s.working->vertices[v].position});
    }
    s.now().pose = std::move(pose);
}

void pg::poseDab(PGSculptSessionOpaque& s, const SculptDab& dab, std::vector<uint32_t>& dirty) {
    if (!s.now().pose) return;
    const auto& pose = *s.now().pose;
    auto to = sub(dab.position, pose.pivot);
    const auto from = sub(pose.grab, pose.pivot);
    if (pose.onSymPlane) to.x = 0;
    const auto turn = cross(from, to);
    const double sine = length(turn), cosine = dot(from, to);
    if (lengthSq(from) < 1e-18 || lengthSq(to) < 1e-18) return;
    const double angle = std::atan2(sine, cosine) * std::clamp(dab.strength, 0.0, 1.0);
    const auto axis = sine > 1e-15 ? mul(turn, 1 / sine) : PGVec3d{1, 0, 0};
    dirty.reserve(pose.items.size());
    for (const auto& item : pose.items) {
        PGVec3d p = item.start;
        if (item.weight > 0) p = add(p, sub(turnAround(item.start, pose.pivot, axis, angle * item.weight), item.start));
        if (item.mirrorWeight > 0) {
            const auto start = mirrorX(item.start);
            p = add(p, mirrorX(sub(turnAround(start, mirrorX(pose.mirrorPivot), axis, angle * item.mirrorWeight), start)));
        }
        if (dab.symmetryX && std::abs(item.start.x) <= kSymPlaneEps) p.x = 0;
        s.working->vertices[item.vi].position = p;
        dirty.push_back(item.vi);
    }
}
