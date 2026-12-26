#pragma once

#include "pg_mesh_internal.hpp"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <deque>
#include <vector>

namespace pg {

/// On which side of the line from a to b lies c? Positive is left. The sign is always right, however close c is.
inline double sideOf(const Vec2d& a, const Vec2d& b, const Vec2d& c) {
    const double left = (b.x - a.x) * (c.y - a.y);
    const double right = (b.y - a.y) * (c.x - a.x);
    const double fast = left - right;
    if (std::abs(fast) > 3.3306690738754716e-16 * (std::abs(left) + std::abs(right))) return fast;
    // The exact sum of all products, kept as parts that do not overlap.
    double part[12];
    int count = 0;
    auto addPart = [&](double x) {
        int kept = 0;
        for (int i = 0; i < count; ++i) {
            const double sum = x + part[i], back = sum - x;
            const double rest = (x - (sum - back)) + (part[i] - back);
            if (rest != 0.0) part[kept++] = rest;
            x = sum;
        }
        if (x != 0.0) part[kept++] = x;
        count = kept;
    };
    auto addProduct = [&](double x, double y) {
        const double product = x * y;
        addPart(std::fma(x, y, -product));
        addPart(product);
    };
    addProduct(b.x, c.y); addProduct(-b.x, a.y); addProduct(-a.x, c.y);
    addProduct(-b.y, c.x); addProduct(b.y, a.x); addProduct(a.y, c.x);
    return count ? part[count - 1] : 0.0;
}

/// Triangles over given points that keep every given line as an edge. Used to split one triangle along its cuts.
class CutTriangles {
public:
    enum Line : uint8_t { kFree = 0, kCut = 1, kBorder = 2 };

    /// False if two points are in the same place or two lines cross. Triangles outside the border are left out.
    bool build(const std::vector<Vec2d>& points, const std::vector<std::array<uint32_t, 2>>& lines,
               const std::vector<uint8_t>& kinds, std::vector<std::array<uint32_t, 3>>& out) {
        out.clear();
        p = points;
        t.clear();
        const int n = int(points.size());
        if (n < 3) return false;
        Vec2d low = p[0], high = p[0];
        for (const auto& q : p) {
            low = {std::min(low.x, q.x), std::min(low.y, q.y)};
            high = {std::max(high.x, q.x), std::max(high.y, q.y)};
        }
        const Vec2d middle = (low + high) * 0.5;
        const double wide = std::max(high.x - low.x, high.y - low.y) * 8.0;
        if (!(wide > 0.0)) return false;
        p.push_back({middle.x - 2.0 * wide, middle.y - wide});
        p.push_back({middle.x + 2.0 * wide, middle.y - wide});
        p.push_back({middle.x, middle.y + 2.0 * wide});
        at.assign(p.size(), -1);
        t.push_back({{n, n + 1, n + 2}, {-1, -1, -1}, {0, 0, 0}});
        touch(0);
        last = 0;
        for (int i = 0; i < n; ++i) if (!insert(i)) return false;
        for (size_t i = 0; i < lines.size(); ++i) {
            if (!force(int(lines[i][0]), int(lines[i][1]), kinds[i], 0)) return false;
        }
        improve();

        // Everything that can be reached from outside without crossing the border goes.
        std::vector<uint8_t> outside(t.size(), 0);
        std::vector<int> todo;
        for (int i = 0; i < int(t.size()); ++i) {
            if (t[i].v[0] >= n || t[i].v[1] >= n || t[i].v[2] >= n) { outside[i] = 1; todo.push_back(i); }
        }
        while (!todo.empty()) {
            const Tri tri = t[todo.back()];
            todo.pop_back();
            for (int k = 0; k < 3; ++k) {
                const int next = tri.n[k];
                if (next < 0 || outside[next] || (tri.line[k] & kBorder)) continue;
                outside[next] = 1;
                todo.push_back(next);
            }
        }
        for (int i = 0; i < int(t.size()); ++i) {
            if (!outside[i]) out.push_back({uint32_t(t[i].v[0]), uint32_t(t[i].v[1]), uint32_t(t[i].v[2])});
        }
        return !out.empty();
    }

private:
    /// Edge k runs from v[k] to the next corner, with triangle n[k] on its other side.
    struct Tri {
        int v[3], n[3];
        uint8_t line[3];
    };
    std::vector<Vec2d> p;
    std::vector<Tri> t;
    std::vector<int> at;  // one triangle at every point
    int last = 0;

    void touch(int i) { for (int v : t[i].v) at[v] = i; }
    void relink(int i, int from, int to) {
        if (i < 0) return;
        for (int& n : t[i].n) if (n == from) { n = to; return; }
    }
    static int corner(const Tri& tri, int v) { return tri.v[0] == v ? 0 : tri.v[1] == v ? 1 : tri.v[2] == v ? 2 : -1; }

    int find(const Vec2d& q) {
        int i = last;
        for (size_t step = 0; step < 4 * t.size() + 8; ++step) {
            int next = -1;
            for (int k = 0; k < 3 && next < 0; ++k) {
                const int e = int((k + step) % 3);  // another first edge each time, so that the walk cannot go in circles for long
                if (sideOf(p[t[i].v[e]], p[t[i].v[(e + 1) % 3]], q) < 0.0) next = t[i].n[e];
            }
            if (next < 0) break;
            i = next;
        }
        auto holds = [&](int j) {
            for (int k = 0; k < 3; ++k) if (sideOf(p[t[j].v[k]], p[t[j].v[(k + 1) % 3]], q) < 0.0) return false;
            return true;
        };
        if (holds(i)) return i;
        for (int j = 0; j < int(t.size()); ++j) if (holds(j)) return j;
        return -1;
    }

    bool insert(int i) {
        const int where = find(p[i]);
        if (where < 0) return false;
        int on = -1, zeros = 0;
        for (int k = 0; k < 3; ++k) {
            if (sideOf(p[t[where].v[k]], p[t[where].v[(k + 1) % 3]], p[i]) == 0.0) { on = k; ++zeros; }
        }
        if (zeros > 1) return false;
        const Tri old = t[where];
        const int fresh = int(t.size());
        if (on < 0) {
            const int a = old.v[0], b = old.v[1], c = old.v[2];
            t[where] = {{a, b, i}, {old.n[0], fresh, fresh + 1}, {old.line[0], 0, 0}};
            t.push_back({{b, c, i}, {old.n[1], fresh + 1, where}, {old.line[1], 0, 0}});
            t.push_back({{c, a, i}, {old.n[2], where, fresh}, {old.line[2], 0, 0}});
            relink(old.n[1], where, fresh);
            relink(old.n[2], where, fresh + 1);
            touch(where); touch(fresh); touch(fresh + 1);
        } else {
            const int a = old.v[on], b = old.v[(on + 1) % 3], c = old.v[(on + 2) % 3];
            const int bc = (on + 1) % 3, ca = (on + 2) % 3, other = old.n[on];
            if (other < 0) return false;
            const Tri far = t[other];
            const int e = (corner(far, b));  // the same edge runs from b to a there
            const int d = far.v[(e + 2) % 3], ad = (e + 1) % 3, db = (e + 2) % 3;
            const uint8_t line = old.line[on];
            t[where] = {{a, i, c}, {other, fresh, old.n[ca]}, {line, 0, old.line[ca]}};
            t.push_back({{i, b, c}, {fresh + 1, old.n[bc], where}, {line, old.line[bc], 0}});
            t[other] = {{i, a, d}, {where, far.n[ad], fresh + 1}, {line, far.line[ad], 0}};
            t.push_back({{b, i, d}, {fresh, other, far.n[db]}, {line, 0, far.line[db]}});
            relink(old.n[bc], where, fresh);
            relink(far.n[db], other, fresh + 1);
            touch(where); touch(fresh); touch(other); touch(fresh + 1);
        }
        last = where;
        return true;
    }

    /// Turns the diagonal of the two triangles at edge k. They become (x, q, p) and (q, y, p).
    void turn(int i, int k) {
        const Tri one = t[i];
        const int j = one.n[k];
        const Tri two = t[j];
        const int x = one.v[k], y = one.v[(k + 1) % 3], top = one.v[(k + 2) % 3];
        const int e = corner(two, y), q = two.v[(e + 2) % 3];
        const int yp = (k + 1) % 3, px = (k + 2) % 3, xq = (e + 1) % 3, qy = (e + 2) % 3;
        t[i] = {{x, q, top}, {two.n[xq], j, one.n[px]}, {two.line[xq], 0, one.line[px]}};
        t[j] = {{q, y, top}, {two.n[qy], one.n[yp], i}, {two.line[qy], one.line[yp], 0}};
        relink(two.n[xq], j, i);
        relink(one.n[yp], i, j);
        touch(i); touch(j);
    }

    bool convex(int i, int k) const {
        const Tri &one = t[i], &two = t[one.n[k]];
        const int x = one.v[k], y = one.v[(k + 1) % 3], top = one.v[(k + 2) % 3], q = two.v[(corner(two, y) + 2) % 3];
        return sideOf(p[q], p[y], p[top]) > 0.0 && sideOf(p[top], p[x], p[q]) > 0.0;
    }

    /// The triangle in which the edge runs from a to b.
    bool edge(int a, int b, int& i, int& k) const {
        // Around a, and from the start the other way where the walk ends at the rim.
        const int start = at[a];
        for (const int way : {2, 0}) {
            i = start;
            for (size_t guard = 0; guard <= t.size() && i >= 0; ++guard) {
                k = corner(t[i], a);
                if (k < 0) return false;
                if (t[i].v[(k + 1) % 3] == b) return true;
                i = t[i].n[(k + way) % 3];
                if (i == start) return false;
            }
        }
        return false;
    }

    void mark(int i, int k, uint8_t kind) {
        t[i].line[k] |= kind;
        const int j = t[i].n[k];
        if (j >= 0) t[j].line[corner(t[j], t[i].v[(k + 1) % 3])] |= kind;
    }

    bool force(int a, int b, uint8_t kind, int depth) {
        if (a == b) return true;
        if (depth > 64) return false;
        int i, k;
        if (edge(a, b, i, k)) { mark(i, k, kind); return true; }
        // The triangle at a through which the line leaves.
        const int start = at[a];
        i = start;
        int right = -1, left = -1;
        for (size_t guard = 0; guard <= t.size(); ++guard) {
            k = corner(t[i], a);
            const int x = t[i].v[(k + 1) % 3], y = t[i].v[(k + 2) % 3];
            const double sx = sideOf(p[a], p[x], p[b]), sy = sideOf(p[a], p[y], p[b]);
            if (sx == 0.0 && (p[x] - p[a]).dot(p[b] - p[a]) > 0.0) return force(a, x, kind, depth + 1) && force(x, b, kind, depth + 1);
            if (sx > 0.0 && sy < 0.0) { right = x; left = y; break; }
            i = t[i].n[(k + 2) % 3];
            if (i < 0 || i == start) return false;
        }
        if (right < 0) return false;
        std::deque<std::array<int, 2>> across;
        int e = (k + 1) % 3;
        for (size_t guard = 0; guard <= t.size(); ++guard) {
            if (t[i].line[e]) return false;
            across.push_back({right, left});
            const int j = t[i].n[e];
            if (j < 0) return false;
            const int z = t[j].v[(corner(t[j], left) + 2) % 3];
            if (z == b) break;
            const double side = sideOf(p[a], p[b], p[z]);
            if (side == 0.0) return force(a, z, kind, depth + 1) && force(z, b, kind, depth + 1);
            (side > 0.0 ? left : right) = z;
            i = j;
            // The next edge runs from right to left, seen from triangle j.
            e = corner(t[j], right);
            if (t[j].v[(e + 1) % 3] != left) return false;
        }
        size_t guard = 64 + across.size() * across.size() * 4;
        while (!across.empty()) {
            if (guard-- == 0) return false;
            const auto [x, y] = across.front();
            across.pop_front();
            if (!edge(x, y, i, k)) return false;
            if (!convex(i, k)) { across.push_back({x, y}); continue; }
            const int top = t[i].v[(k + 2) % 3];
            const int j = t[i].n[k], q = t[j].v[(corner(t[j], y) + 2) % 3];
            turn(i, k);
            if (top == a || top == b || q == a || q == b) continue;
            const double st = sideOf(p[a], p[b], p[top]), sq = sideOf(p[a], p[b], p[q]);
            if (st > 0.0 && sq < 0.0) across.push_back({q, top});
            else if (st < 0.0 && sq > 0.0) across.push_back({top, q});
        }
        if (!edge(a, b, i, k)) return false;
        mark(i, k, kind);
        return true;
    }

    /// Turns diagonals until the triangles are as round as the lines allow.
    void improve() {
        const int n = int(p.size()) - 3;
        std::vector<int> todo(t.size());
        for (int i = 0; i < int(t.size()); ++i) todo[i] = i;
        size_t guard = 24 * t.size() + 64;
        while (!todo.empty() && guard-- > 0) {
            const int i = todo.back();
            todo.pop_back();
            for (int k = 0; k < 3; ++k) {
                const int j = t[i].n[k];
                if (j < 0 || t[i].line[k]) continue;
                const int x = t[i].v[k], y = t[i].v[(k + 1) % 3], top = t[i].v[(k + 2) % 3], q = t[j].v[(corner(t[j], y) + 2) % 3];
                if (x >= n || y >= n || top >= n || q >= n) continue;
                // The two angles across the diagonal together: more than half a turn asks for the other diagonal.
                const Vec2d a = p[x] - p[top], b = p[y] - p[top], c = p[y] - p[q], d = p[x] - p[q];
                const double cosTop = a.dot(b), sinTop = a.cross(b), cosFar = c.dot(d), sinFar = c.cross(d);
                const double sum = sinTop * cosFar + cosTop * sinFar;
                if (sum >= -1e-9 * (std::abs(sinTop * cosFar) + std::abs(cosTop * sinFar)) || !convex(i, k)) continue;
                turn(i, k);
                todo.push_back(i);
                todo.push_back(j);
                break;
            }
        }
    }
};

} // namespace pg
