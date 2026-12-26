#include "pg_quad_field.hpp"
#include <algorithm>
#include <cmath>
#include <numeric>

namespace pg::quad {
namespace {

constexpr uint32_t kParallel = 1024;

PGVec3d tangential(const PGVec3d& v, const PGVec3d& n) { return sub(v, mul(n, dot(n, v))); }

PGVec3d anyTangent(const PGVec3d& n) {
    const double x = std::abs(n.x), y = std::abs(n.y), z = std::abs(n.z);
    const PGVec3d axis = x <= y && x <= z ? v3(1,0,0) : (y <= z ? v3(0,1,0) : v3(0,0,1));
    return normalize(tangential(axis, n));
}

/// Of the four rotations of each cross, the pair that agrees best.
std::pair<PGVec3d, PGVec3d> matchCrosses(const PGVec3d& q0, const PGVec3d& n0,
                                         const PGVec3d& q1, const PGVec3d& n1) {
    const PGVec3d a[2] = {q0, cross(n0, q0)}, b[2] = {q1, cross(n1, q1)};
    double best = -1;
    int first = 0, second = 0;
    for (int i = 0; i < 2; ++i) for (int j = 0; j < 2; ++j) {
        const double score = std::abs(dot(a[i], b[j]));
        if (score > best + 1e-12) { best = score; first = i; second = j; }
    }
    return {a[first], dot(a[first], b[second]) < 0 ? neg(b[second]) : b[second]};
}

/// The point in both tangent planes nearest to the two vertices.
PGVec3d middlePoint(const PGVec3d& p0, const PGVec3d& n0, const PGVec3d& p1, const PGVec3d& n1) {
    const double nn = dot(n0, n1);
    const double d0 = dot(n0, sub(p1, p0)), d1 = dot(n1, sub(p0, p1));
    const double scale = 1 / (1 - nn * nn + 1e-4);
    const double l0 = 2 * (d0 - nn * d1) * scale, l1 = 2 * (d1 - nn * d0) * scale;
    return sub(mul(add(p0, p1), 0.5), mul(add(mul(n0, l0), mul(n1, l1)), 0.25));
}

struct Lattice {
    PGVec3d o, u, v;
    double h;
    Lattice(const PGVec3d& origin, const PGVec3d& q, const PGVec3d& n, double spacing)
        : o(origin), u(q), v(cross(n, q)), h(spacing) {}
    PGVec3d at(double a, double b) const { return add(o, add(mul(u, a * h), mul(v, b * h))); }
    PGVec3d nearest(const PGVec3d& p) const {
        const auto d = sub(p, o);
        return at(std::round(dot(u, d) / h), std::round(dot(v, d) / h));
    }
    std::array<PGVec3d, 4> around(const PGVec3d& p) const {
        const auto d = sub(p, o);
        const double a = std::floor(dot(u, d) / h), b = std::floor(dot(v, d) / h);
        return {at(a, b), at(a + 1, b), at(a, b + 1), at(a + 1, b + 1)};
    }
};

template <class Function>
void forPass(const std::vector<uint32_t>& pass, const Function& function) {
    auto range = [&](uint32_t begin, uint32_t end) {
        for (uint32_t k = begin; k < end; ++k) function(pass[k]);
    };
    runGeometryRanges(static_cast<uint32_t>(pass.size()), kParallel, range);
}

template <class Function>
void forAll(size_t count, const Function& function) {
    auto range = [&](uint32_t begin, uint32_t end) {
        for (uint32_t i = begin; i < end; ++i) function(i);
    };
    runGeometryRanges(static_cast<uint32_t>(count), kParallel, range);
}

} // namespace

void FieldSolver::makePasses(Level& level) {
    const size_t count = level.p.size();
    std::vector<uint32_t> color(count, kInvalidIdx), used;
    level.passes.clear();
    for (uint32_t v = 0; v < count; ++v) {
        used.assign(level.passes.size() + 1, 0);
        for (uint32_t w : level.adjacency[v]) if (color[w] != kInvalidIdx) used[color[w]] = 1;
        const uint32_t c = static_cast<uint32_t>(std::find(used.begin(), used.end(), 0u) - used.begin());
        if (c == level.passes.size()) level.passes.emplace_back();
        color[v] = c;
        level.passes[c].push_back(v);
    }
}

FieldSolver::Level FieldSolver::coarsen(Level& fine) {
    struct Pair { double score; uint32_t a, b; };
    std::vector<Pair> pairs;
    pairs.reserve(fine.adjacency.items.size() / 2);
    for (uint32_t a = 0; a < fine.p.size(); ++a) {
        for (uint32_t b : fine.adjacency[a]) {
            if (b <= a) continue;
            const double facing = dot(fine.n[a], fine.n[b]);
            if (facing <= 0) continue;
            const double x = fine.area[a], y = fine.area[b];
            pairs.push_back({facing * std::min(x, y) / std::max({x, y, 1e-300}), a, b});
        }
    }
    std::sort(pairs.begin(), pairs.end(), [](const Pair& l, const Pair& r) {
        return l.score != r.score ? l.score > r.score : (l.a != r.a ? l.a < r.a : l.b < r.b);
    });

    fine.parent.assign(fine.p.size(), kInvalidIdx);
    Level coarse;
    auto append = [&](uint32_t a, uint32_t b) {
        const auto id = static_cast<uint32_t>(coarse.p.size());
        fine.parent[a] = id;
        if (b == kInvalidIdx) {
            coarse.p.push_back(fine.p[a]); coarse.n.push_back(fine.n[a]);
            coarse.area.push_back(fine.area[a]); coarse.lock.push_back(fine.lock[a]);
            coarse.tangent.push_back(fine.tangent[a]); coarse.anchor.push_back(fine.anchor[a]);
            coarse.guide.push_back(fine.guide[a]); coarse.guideWeight.push_back(fine.guideWeight[a]);
            if (!fine.relativeSize.empty()) coarse.relativeSize.push_back(fine.relativeSize[a]);
            return;
        }
        fine.parent[b] = id;
        const double wa = fine.area[a], wb = fine.area[b], sum = std::max(wa + wb, 1e-300);
        const auto normal = normalize(add(mul(fine.n[a], wa), mul(fine.n[b], wb)));
        coarse.p.push_back(wa + wb > 0 ? mul(add(mul(fine.p[a], wa), mul(fine.p[b], wb)), 1 / sum)
                                       : lerp(fine.p[a], fine.p[b], 0.5));
        coarse.n.push_back(lengthSq(normal) > 0.5 ? normal : fine.n[a]);
        coarse.area.push_back(wa + wb);
        if (!fine.relativeSize.empty())
            coarse.relativeSize.push_back(wa + wb > 0 ? (wa * fine.relativeSize[a] + wb * fine.relativeSize[b]) / sum : 1);

        // Locks survive as guidance. Exact points only matter on the finest level.
        const bool la = fine.lock[a] == Lock::line, lb = fine.lock[b] == Lock::line;
        const uint32_t keep = la || (!lb && fine.lock[a] == Lock::point) ? a : b;
        coarse.lock.push_back(fine.lock[keep]);
        coarse.tangent.push_back(fine.tangent[keep]);
        coarse.anchor.push_back(la && lb && std::abs(dot(fine.tangent[a], fine.tangent[b])) > 0.9
                                ? lerp(fine.anchor[a], fine.anchor[b], 0.5) : fine.anchor[keep]);

        const double ga = fine.guideWeight[a], gb = fine.guideWeight[b];
        PGVec3d guide = ga >= gb ? fine.guide[a] : fine.guide[b];
        if (ga > 0 && gb > 0) {
            const auto [x, y] = matchCrosses(fine.guide[a], fine.n[a], fine.guide[b], fine.n[b]);
            guide = add(mul(x, ga), mul(y, gb));
        }
        guide = normalize(tangential(guide, coarse.n.back()));
        coarse.guide.push_back(guide);
        coarse.guideWeight.push_back(lengthSq(guide) > 0.5 ? (ga + gb) * 0.5 : 0);
    };
    for (const auto& pair : pairs) {
        if (fine.parent[pair.a] == kInvalidIdx && fine.parent[pair.b] == kInvalidIdx) append(pair.a, pair.b);
    }
    for (uint32_t v = 0; v < fine.p.size(); ++v) if (fine.parent[v] == kInvalidIdx) append(v, kInvalidIdx);

    struct Link { uint32_t a, b; float w; };
    std::vector<Link> links;
    links.reserve(fine.adjacency.items.size());
    for (uint32_t a = 0; a < fine.p.size(); ++a) {
        for (size_t k = fine.adjacency.offsets[a]; k < fine.adjacency.offsets[a + 1]; ++k) {
            const uint32_t x = fine.parent[a], y = fine.parent[fine.adjacency.items[k]];
            if (x != y) links.push_back({x, y, fine.weight[k]});
        }
    }
    std::stable_sort(links.begin(), links.end(), [](const Link& l, const Link& r) {
        return l.a != r.a ? l.a < r.a : l.b < r.b;
    });
    size_t kept = 0;
    for (const auto& link : links) {
        if (kept && links[kept - 1].a == link.a && links[kept - 1].b == link.b) links[kept - 1].w += link.w;
        else links[kept++] = link;
    }
    links.resize(kept);
    coarse.adjacency.build(coarse.p.size(), [&](auto add) { for (const auto& l : links) add(l.a, l.b); });
    coarse.weight.reserve(links.size());
    for (const auto& l : links) coarse.weight.push_back(l.w);
    return coarse;
}

FieldSolver::FieldSolver(FieldInput input, const Checkpoint& checkpoint) {
    Level base;
    base.p = std::move(input.position);
    base.n = std::move(input.normal);
    base.area = std::move(input.area);
    base.adjacency = std::move(input.neighbors);
    base.weight.assign(base.adjacency.items.size(), 1);
    base.lock = std::move(input.lock);
    base.tangent = std::move(input.tangent);
    base.anchor = base.p;
    base.guide = std::move(input.guide);
    base.guideWeight = std::move(input.guideWeight);
    base.relativeSize = std::move(input.relativeSize);
    levels_.push_back(std::move(base));
    while (levels_.back().p.size() > 1 && levels_.size() < 32) {
        checkpoint(std::min(1.0, levels_.size() / 20.0));
        auto next = coarsen(levels_.back());
        if (next.p.size() * 20 > levels_.back().p.size() * 19) break; // only separate parts remain
        levels_.push_back(std::move(next));
    }
    for (auto& level : levels_) makePasses(level);
    checkpoint(1);
}

void FieldSolver::solveOrientation(const Checkpoint& checkpoint) {
    for (size_t depth = levels_.size(); depth-- > 0;) {
        auto& level = levels_[depth];
        level.q.resize(level.p.size());
        forAll(level.p.size(), [&](uint32_t v) {
            PGVec3d start{};
            if (level.lock[v] == Lock::line) start = level.tangent[v];
            else if (depth + 1 < levels_.size()) start = levels_[depth + 1].q[level.parent[v]];
            else start = level.guide[v];
            const auto q = normalize(tangential(start, level.n[v]));
            level.q[v] = lengthSq(q) > 0.5 ? q : anyTangent(level.n[v]);
        });
        const int rounds = depth == 0 ? 12 : 10;
        for (int round = 0; round < rounds; ++round) {
            checkpoint(1 - (depth + 1 - (round + 1.0) / rounds) / levels_.size());
            for (const auto& pass : level.passes) forPass(pass, [&](uint32_t v) {
                if (level.lock[v] == Lock::line) return;
                const auto n = level.n[v];
                PGVec3d sum = level.q[v];
                double total = 0;
                if (level.guideWeight[v] > 0) {
                    const auto [mine, other] = matchCrosses(sum, n, level.guide[v], n);
                    total = level.guideWeight[v] * level.adjacency[v].size();
                    sum = normalize(add(mul(mine, 1e-3), mul(other, total)));
                }
                for (size_t k = level.adjacency.offsets[v]; k < level.adjacency.offsets[v + 1]; ++k) {
                    const uint32_t w = level.adjacency.items[k];
                    const auto [mine, other] = matchCrosses(sum, n, level.q[w], level.n[w]);
                    const auto next = normalize(tangential(add(mul(mine, total), mul(other, level.weight[k])), n));
                    total += level.weight[k];
                    if (lengthSq(next) > 0.5) sum = next;
                }
                if (lengthSq(sum) > 0.5) level.q[v] = sum;
            });
        }
    }
}

void FieldSolver::solvePosition(double h, const Checkpoint& checkpoint) {
    for (size_t depth = levels_.size(); depth-- > 0;) {
        auto& level = levels_[depth];
        level.o.resize(level.p.size());
        const auto spacing = [&](uint32_t v) { return level.relativeSize.empty() ? h : h * level.relativeSize[v]; };
        auto constrain = [&](uint32_t v, PGVec3d o) {
            if (level.lock[v] == Lock::point) return level.anchor[v];
            if (level.lock[v] == Lock::line) {
                const auto t = level.tangent[v];
                return add(level.anchor[v], mul(t, dot(t, sub(o, level.anchor[v]))));
            }
            return sub(o, mul(level.n[v], dot(level.n[v], sub(o, level.p[v]))));
        };
        forAll(level.p.size(), [&](uint32_t v) {
            level.o[v] = constrain(v, depth + 1 < levels_.size() ? levels_[depth + 1].o[level.parent[v]] : level.p[v]);
        });
        const int rounds = depth == 0 ? 16 : 10;
        for (int round = 0; round < rounds; ++round) {
            checkpoint(1 - (depth + 1 - (round + 1.0) / rounds) / levels_.size());
            for (const auto& pass : level.passes) forPass(pass, [&](uint32_t v) {
                if (level.lock[v] == Lock::point) return;
                const auto p = level.p[v], n = level.n[v], q = level.q[v];
                PGVec3d sum = level.o[v];
                double total = 0;
                for (size_t k = level.adjacency.offsets[v]; k < level.adjacency.offsets[v + 1]; ++k) {
                    const uint32_t w = level.adjacency.items[k];
                    const auto middle = middlePoint(p, n, level.p[w], level.n[w]);
                    const auto mine = Lattice(sum, q, n, spacing(v)).around(middle);
                    const auto other = Lattice(level.o[w], level.q[w], level.n[w], spacing(w)).around(middle);
                    double best = INFINITY;
                    size_t bi = 0, bj = 0;
                    for (size_t i = 0; i < 4; ++i) for (size_t j = 0; j < 4; ++j) {
                        const double d = distSq(mine[i], other[j]);
                        if (d < best) { best = d; bi = i; bj = j; }
                    }
                    const double weight = level.weight[k];
                    sum = mul(add(mul(mine[bi], total), mul(other[bj], weight)), 1 / (total + weight));
                    total += weight;
                    sum = sub(sum, mul(n, dot(n, sub(sum, p))));
                }
                if (total > 0) level.o[v] = constrain(v, Lattice(sum, q, n, spacing(v)).nearest(p));
            });
        }
    }
}

} // namespace pg::quad
