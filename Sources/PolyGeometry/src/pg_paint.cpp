#include "pg_bake_internal.hpp"
#include <cstring>
#include <memory>
#include <unordered_map>

using namespace pg;
using namespace pg::bake;

namespace {

constexpr int kBlock = PG_PAINT_BLOCK;
constexpr uint8_t kFree = 255;
constexpr double kInside = -1e-7;
constexpr int kMaximumCells = 64;
constexpr size_t kMaximumClaimBytes = size_t(1) << 30;

struct PaintTriangle {
    PGVec3d p[3];
    PGVec3d normal;
    double x[3], y[3];      // Texels, before the tile is taken off.
    double a[3], b[3], c[3]; // Weight k at a place is a*x + b*y + c.
    PGVec3d perX, perY;     // World step of one texel.
    double g00, g01, g11;   // Inverse metric of the map.
    uint64_t faceID;
    uint32_t slot;
    uint32_t island;
    bool mapped;
    bool border[3];         // The edge opposite corner k is on the border of its piece.
    bool atBorder() const { return border[0] || border[1] || border[2]; }
};

/// One triangle inside one tile, in texels of that tile.
struct Placement {
    uint32_t triangle;
    int cellX, cellY;
    uint32_t tile;
    int x0, y0, x1, y1;     // Inclusive.
};

struct Claim {
    std::vector<uint8_t> texels; // 0 inside a piece, else the distance to the nearest one, 255 beyond the margin.
    std::vector<Placement> placements;
};

inline double segmentDistanceSq(double px, double py, double ax, double ay, double bx, double by) {
    const double dx = bx - ax, dy = by - ay, n = dx * dx + dy * dy;
    const double t = n > 0 ? std::clamp(((px - ax) * dx + (py - ay) * dy) / n, 0.0, 1.0) : 0.0;
    const double ex = ax + t * dx - px, ey = ay + t * dy - py;
    return ex * ex + ey * ey;
}

inline uint32_t bitsOf(float v) { v += 0.0f; uint32_t b; std::memcpy(&b, &v, 4); return b; }

} // namespace

struct PGPaintSessionOpaque {
    int width{0}, height{0}, margin{0};
    bool tiled{false};
    std::vector<PaintTriangle> triangles;
    std::vector<PGVec3d> points;
    std::vector<std::array<uint32_t, 3>> places; // Same number for corners at one position.
    BakeBVH bvh;
    std::unordered_map<uint32_t, std::unordered_map<uint32_t, Claim>> claims; // Slot, tile.

    const Claim* claim(uint32_t slot, uint32_t tile) const {
        const auto s = claims.find(slot);
        if (s == claims.end()) return nullptr;
        const auto t = s->second.find(tile);
        return t == s->second.end() ? nullptr : &t->second;
    }

    /// The square that holds a coordinate of a triangle. A border between two squares belongs to the one the triangle lies in.
    static double cell(double at, const double corners[3], int side) {
        const double middle = (corners[0] + corners[1] + corners[2]) / 3;
        return std::floor((at + std::clamp(middle - at, -0.01, 0.01)) / side);
    }

    /// Splits a rectangle in map texels over tiles. A plain image repeats, so every cell lands on the same one.
    template <typename Visit>
    void place(uint32_t index, double x0, double y0, double x1, double y1, Visit&& visit) const {
        const double pad = triangles[index].atBorder() ? margin : 0;
        // A piece that only touches the next tile has nothing to show there, and its margin could cover paint of another object.
        auto last = [&](double low, double high, int side) {
            const double cell = std::floor(high / side);
            return tiled && cell > std::floor(low / side) && high - cell * side < 0.01 ? cell - 1 : cell;
        };
        const double cx0 = std::floor(x0 / width), cx1 = last(x0, x1, width);
        const double cy0 = std::floor(y0 / height), cy1 = last(y0, y1, height);
        if (!(std::abs(cx0) < 1e6 && std::abs(cy0) < 1e6 && std::abs(cx1) < 1e6 && std::abs(cy1) < 1e6)) return;
        if ((cx1 - cx0 + 1) * (cy1 - cy0 + 1) > kMaximumCells) return;
        for (int cy = static_cast<int>(cy0); cy <= static_cast<int>(cy1); ++cy) {
            for (int cx = static_cast<int>(cx0); cx <= static_cast<int>(cx1); ++cx) {
                if (tiled && (cx < 0 || cx > 9 || cy < 0 || cy > 99)) continue;
                Placement p{index, cx, cy, tiled ? 1001u + uint32_t(cx) + 10u * uint32_t(cy) : 1001u, 0, 0, 0, 0};
                const double ox = double(cx) * width, oy = double(cy) * height;
                p.x0 = static_cast<int>(std::max(0.0, std::floor(x0 - ox - pad)));
                p.y0 = static_cast<int>(std::max(0.0, std::floor(y0 - oy - pad)));
                p.x1 = static_cast<int>(std::min(double(width - 1), std::floor(x1 - ox + pad)));
                p.y1 = static_cast<int>(std::min(double(height - 1), std::floor(y1 - oy + pad)));
                if (p.x0 <= p.x1 && p.y0 <= p.y1) visit(p);
            }
        }
    }

    /// Calls `visit(x, y, distance)` for the texels of a placement inside a window. Distance 0 is inside the triangle.
    template <typename Visit>
    void raster(const Placement& at, int x0, int y0, int x1, int y1, Visit&& visit) const {
        const auto& t = triangles[at.triangle];
        const double ox = double(at.cellX) * width + 0.5, oy = double(at.cellY) * height + 0.5;
        x0 = std::max(x0, at.x0); x1 = std::min(x1, at.x1);
        y0 = std::max(y0, at.y0); y1 = std::min(y1, at.y1);
        const bool border = margin > 0 && t.atBorder();
        const double reach = margin;
        for (int y = y0; y <= y1; ++y) {
            const double py = y + oy;
            // The span where every weight is positive.
            double lo = x0, hi = x1;
            for (int k = 0; k < 3; ++k) {
                const double rest = t.b[k] * py + t.c[k] - kInside;
                if (t.a[k] > 0) lo = std::max(lo, std::ceil(-rest / t.a[k] - ox));
                else if (t.a[k] < 0) hi = std::min(hi, std::floor(-rest / t.a[k] - ox));
                else if (rest < 0) hi = lo - 1;
            }
            const bool any = lo <= hi;
            const int first = any ? static_cast<int>(lo) : x1 + 1, last = any ? static_cast<int>(hi) : x1;
            for (int x = first; x <= last; ++x) visit(x, y, 0.0);
            if (!border) continue;
            auto beside = [&](int x) {
                const double px = x + ox;
                double best = reach * reach * 1.0001;
                for (int k = 0; k < 3; ++k) {
                    if (!t.border[k]) continue;
                    const int i = (k + 1) % 3, j = (k + 2) % 3;
                    best = std::min(best, segmentDistanceSq(px, py, t.x[i], t.y[i], t.x[j], t.y[j]));
                }
                if (best > reach * reach) return false;
                visit(x, y, std::max(1e-9, std::sqrt(best)));
                return true;
            };
            if (any) {
                // Distance only grows away from the span, so stop at the first miss.
                for (int x = first - 1; x >= x0; --x) if (!beside(x)) break;
                for (int x = last + 1; x <= x1; ++x) if (!beside(x)) break;
            } else {
                for (int x = x0; x <= x1; ++x) beside(x);
            }
        }
    }

    static uint8_t claimOf(double distance) {
        return distance <= 0 ? 0 : static_cast<uint8_t>(std::min(254.0, 1.0 + distance * 32.0));
    }
};

struct PGPaintPatchOpaque {
    PGPaintSessionRef session{nullptr};
    uint32_t slot{0};
    PGVec3d origin{0, 0, 0};
    PGVec3d normal{0, 0, 0};
    double radius{-1}; // Negative takes whole triangles.
    std::vector<PGPaintBlock> blocks;
    std::vector<std::vector<Placement>> contents;

    void fill(const std::vector<uint32_t>& chosen) {
        std::unordered_map<uint64_t, uint32_t> index;
        for (uint32_t ti : chosen) {
            const auto& t = session->triangles[ti];
            if (!t.mapped) continue;
            double x0 = std::min({t.x[0], t.x[1], t.x[2]}), x1 = std::max({t.x[0], t.x[1], t.x[2]});
            double y0 = std::min({t.y[0], t.y[1], t.y[2]}), y1 = std::max({t.y[0], t.y[1], t.y[2]});
            if (radius >= 0) {
                // A large triangle meets the brush only in the shadow of the sphere on its map.
                const PGVec3d d = sub(origin, t.p[0]);
                const double u = dot(d, t.perX), v = dot(d, t.perY);
                const double cx = t.x[0] + t.g00 * u + t.g01 * v, cy = t.y[0] + t.g01 * u + t.g11 * v;
                const double rx = radius * std::sqrt(t.g00) + 1, ry = radius * std::sqrt(t.g11) + 1;
                x0 = std::max(x0, cx - rx); x1 = std::min(x1, cx + rx);
                y0 = std::max(y0, cy - ry); y1 = std::min(y1, cy + ry);
                if (x0 > x1 || y0 > y1) continue;
            }
            session->place(ti, x0, y0, x1, y1, [&](const Placement& p) {
                for (int by = p.y0 / kBlock; by <= p.y1 / kBlock; ++by) {
                    for (int bx = p.x0 / kBlock; bx <= p.x1 / kBlock; ++bx) {
                        const uint64_t key = (uint64_t(p.tile) << 32) | (uint64_t(by) << 16) | uint64_t(bx);
                        const auto [it, fresh] = index.try_emplace(key, static_cast<uint32_t>(blocks.size()));
                        if (fresh) {
                            blocks.push_back({p.tile, static_cast<uint16_t>(bx), static_cast<uint16_t>(by)});
                            contents.emplace_back();
                        }
                        contents[it->second].push_back(p);
                    }
                }
            });
        }
    }

    size_t read(size_t block, PGPaintTexel* out) const {
        for (int i = 0; i < PG_PAINT_BLOCK_TEXELS; ++i) out[i] = {0, 0, 0, -2};
        const auto& where = blocks[block];
        const Claim* claim = session->claim(slot, where.tile);
        if (!claim) return 0;
        const int left = where.x * kBlock, top = where.y * kBlock;
        const int right = std::min(session->width, left + kBlock) - 1, bottom = std::min(session->height, top + kBlock) - 1;
        const double limit = radius * radius;
        std::array<float, PG_PAINT_BLOCK_TEXELS> nearest;
        nearest.fill(1e9f);
        size_t count = 0;
        for (const auto& p : contents[block]) {
            const auto& t = session->triangles[p.triangle];
            const PGVec3d base = sub(t.p[0], origin);
            const double ox = double(p.cellX) * session->width + 0.5 - t.x[0], oy = double(p.cellY) * session->height + 0.5 - t.y[0];
            const bool faceless = lengthSq(normal) < 0.5;
            const float facing = faceless ? 1.0f : static_cast<float>(dot(t.normal, normal));
            session->raster(p, left, top, right, bottom, [&](int x, int y, double distance) {
                const int i = (y - top) * kBlock + (x - left);
                if (distance >= nearest[i]) return;
                if (distance > 0 && PGPaintSessionOpaque::claimOf(distance) > claim->texels[size_t(y) * session->width + x]) return;
                const double u = x + ox, v = y + oy;
                const PGVec3d q{base.x + t.perX.x * u + t.perY.x * v, base.y + t.perX.y * u + t.perY.y * v, base.z + t.perX.z * u + t.perY.z * v};
                if (radius >= 0 && lengthSq(q) > limit) return;
                if (out[i].facing < -1.5f) ++count;
                nearest[i] = static_cast<float>(distance);
                out[i] = {static_cast<float>(q.x), static_cast<float>(q.y), static_cast<float>(q.z), facing};
            });
        }
        return count;
    }
};

PGStatus pg_paint_begin(PGMeshRef mesh, const PGPaintSetup* setup, PGPaintSessionRef* outSession) {
    if (outSession) *outSession = nullptr;
    if (!mesh || !setup || !outSession || mesh->faces.empty() || setup->width < 16 || setup->height < 16 ||
        setup->width > 8192 || setup->height > 8192 || setup->margin > 7 || !isFinite(setup->transform)) return PG_ERR_INVALID_ARGUMENT;
    try {
        PGDisplayMeshRef display = pg_mesh_triangulate_display(mesh, nullptr);
        if (!display) return PG_ERR_DEGENERATE_GEOMETRY;
        struct Guard { PGDisplayMeshRef ref; ~Guard() { pg_display_mesh_release(ref); } } guard{display};
        auto session = std::make_unique<PGPaintSessionOpaque>();
        session->width = static_cast<int>(setup->width);
        session->height = static_cast<int>(setup->height);
        session->margin = static_cast<int>(setup->margin);
        session->tiled = setup->tiled;
        const auto& vertices = display->vertices;
        const size_t count = display->indices.size() / 3;
        session->triangles.reserve(count);
        std::vector<std::array<uint32_t, 3>> sources;
        const double w = session->width, h = session->height;
        const double turn = mat4Det3(setup->transform) < 0 ? -1.0 : 1.0; // A mirrored object turns its faces around.
        for (size_t i = 0; i < count; ++i) {
            PaintTriangle t{};
            std::array<uint32_t, 3> index{};
            for (int k = 0; k < 3; ++k) {
                index[k] = display->indices[3 * i + k];
                const auto& v = vertices[index[k]];
                t.p[k] = mat4TransformPoint(setup->transform, toVec3d(v.position));
                t.x[k] = double(v.uv.x) * w;
                t.y[k] = double(v.uv.y) * h;
                if (!isFinite(t.p[k])) return PG_ERR_DEGENERATE_GEOMETRY;
            }
            const PGVec3d e1 = sub(t.p[1], t.p[0]), e2 = sub(t.p[2], t.p[0]);
            const PGVec3d n = cross(e1, e2);
            t.normal = mul(normalize(n), turn);
            if (lengthSq(t.normal) < 0.5) continue;
            t.slot = vertices[index[0]].materialSlot;
            t.faceID = vertices[index[0]].faceID;
            const double x1 = t.x[1] - t.x[0], y1 = t.y[1] - t.y[0], x2 = t.x[2] - t.x[0], y2 = t.y[2] - t.y[0];
            const double det = x1 * y2 - x2 * y1;
            if (std::isfinite(det) && std::abs(det) > 1e-7) {
                t.perX = mul(sub(mul(e1, y2), mul(e2, y1)), 1 / det);
                t.perY = mul(sub(mul(e2, x1), mul(e1, x2)), 1 / det);
                const double m00 = dot(t.perX, t.perX), m01 = dot(t.perX, t.perY), m11 = dot(t.perY, t.perY);
                const double md = m00 * m11 - m01 * m01;
                if (md > 0 && std::isfinite(1 / md)) {
                    t.g00 = m11 / md; t.g01 = -m01 / md; t.g11 = m00 / md;
                    t.mapped = true;
                }
                for (int k = 0; k < 3; ++k) {
                    const int a = (k + 1) % 3, b = (k + 2) % 3;
                    t.a[k] = -(t.y[b] - t.y[a]) / det;
                    t.b[k] = (t.x[b] - t.x[a]) / det;
                    t.c[k] = -(t.a[k] * t.x[a] + t.b[k] * t.y[a]);
                }
            }
            session->triangles.push_back(t);
            sources.push_back(index);
        }
        if (session->triangles.empty()) return PG_ERR_DEGENERATE_GEOMETRY;

        // Corners meet where they share a position. In the map they also have to share their UVs and slot.
        struct Corner { uint32_t key[6]; uint32_t at; };
        std::vector<Corner> corners;
        corners.reserve(sources.size() * 3);
        for (uint32_t i = 0; i < sources.size(); ++i) {
            for (int k = 0; k < 3; ++k) {
                const auto& v = vertices[sources[i][k]];
                corners.push_back({{bitsOf(v.position.x), bitsOf(v.position.y), bitsOf(v.position.z),
                                    session->triangles[i].slot, bitsOf(v.uv.x), bitsOf(v.uv.y)}, i * 3 + uint32_t(k)});
            }
        }
        std::sort(corners.begin(), corners.end(), [](const Corner& a, const Corner& b) { return std::memcmp(a.key, b.key, 24) < 0; });
        std::vector<uint32_t> node(corners.size());
        session->places.resize(sources.size());
        uint32_t places = 0, nodes = 0;
        for (size_t i = 0; i < corners.size(); ++i) {
            if (i > 0 && std::memcmp(corners[i].key, corners[i - 1].key, 12) != 0) ++places;
            if (i > 0 && std::memcmp(corners[i].key, corners[i - 1].key, 24) != 0) ++nodes;
            node[corners[i].at] = nodes;
            session->places[corners[i].at / 3][corners[i].at % 3] = places;
        }
        struct Edge { uint64_t key; uint32_t triangle; uint32_t corner; };
        std::vector<Edge> edges;
        edges.reserve(corners.size());
        for (uint32_t i = 0; i < sources.size(); ++i) {
            for (uint32_t k = 0; k < 3; ++k) {
                const uint64_t a = node[i * 3 + (k + 1) % 3], b = node[i * 3 + (k + 2) % 3];
                edges.push_back({(std::min(a, b) << 32) | std::max(a, b), i, k});
            }
        }
        std::sort(edges.begin(), edges.end(), [](const Edge& a, const Edge& b) { return a.key < b.key; });
        std::vector<uint32_t> root(sources.size());
        for (uint32_t i = 0; i < root.size(); ++i) root[i] = i;
        auto find = [&](uint32_t i) { while (root[i] != i) i = root[i] = root[root[i]]; return i; };
        for (size_t i = 0; i < edges.size();) {
            size_t end = i + 1;
            while (end < edges.size() && edges[end].key == edges[i].key) ++end;
            if (end == i + 1) session->triangles[edges[i].triangle].border[edges[i].corner] = true;
            for (size_t j = i + 1; j < end; ++j) root[find(edges[j].triangle)] = find(edges[i].triangle);
            i = end;
        }
        std::vector<HighTri> tris;
        tris.reserve(sources.size());
        session->points.reserve(corners.size());
        for (uint32_t i = 0; i < sources.size(); ++i) {
            auto& t = session->triangles[i];
            t.island = find(i);
            HighTri tri{};
            for (uint32_t k = 0; k < 3; ++k) {
                tri.v[k] = i * 3 + k;
                session->points.push_back(t.p[k]);
                tri.bounds.expand(t.p[k]);
            }
            tri.faceNormal = t.normal;
            tri.centroid = mul(add(add(t.p[0], t.p[1]), t.p[2]), 1.0 / 3.0);
            tris.push_back(tri);
        }
        session->bvh.build(session->points, std::move(tris));
        *outSession = session.release();
        return PG_OK;
    } catch (const std::bad_alloc&) {
        return PG_ERR_OUT_OF_MEMORY;
    } catch (...) {
        return PG_ERR_DEGENERATE_GEOMETRY;
    }
}

void pg_paint_end(PGPaintSessionRef session) { delete session; }

PGStatus pg_paint_tiles(PGPaintSessionRef session, uint32_t slot, uint32_t* outTiles, size_t capacity, size_t* outCount) {
    if (!session || !outCount || (capacity > 0 && !outTiles)) return PG_ERR_INVALID_ARGUMENT;
    *outCount = 0;
    try {
        if (!session->claims.count(slot)) {
            std::unordered_map<uint32_t, Claim> tiles;
            const size_t bytes = size_t(session->width) * session->height;
            size_t held = 0;
            for (const auto& [_, other] : session->claims) held += other.size() * bytes;
            bool full = false;
            for (uint32_t i = 0; i < session->triangles.size(); ++i) {
                const auto& t = session->triangles[i];
                if (t.slot != slot || !t.mapped) continue;
                session->place(i, std::min({t.x[0], t.x[1], t.x[2]}), std::min({t.y[0], t.y[1], t.y[2]}),
                               std::max({t.x[0], t.x[1], t.x[2]}), std::max({t.y[0], t.y[1], t.y[2]}), [&](const Placement& p) {
                    if (full) return;
                    if (!tiles.count(p.tile) && held + (tiles.size() + 1) * bytes > kMaximumClaimBytes) { full = true; return; }
                    tiles[p.tile].placements.push_back(p);
                });
            }
            if (full) return PG_ERR_OUT_OF_MEMORY;
            for (auto& [_, claim] : tiles) claim.texels.assign(bytes, kFree);
            session->claims.emplace(slot, std::move(tiles));
        }
        std::vector<uint32_t> numbers;
        for (const auto& [tile, _] : session->claims[slot]) numbers.push_back(tile);
        std::sort(numbers.begin(), numbers.end());
        *outCount = numbers.size();
        for (size_t i = 0; i < std::min(capacity, numbers.size()); ++i) outTiles[i] = numbers[i];
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

PGStatus pg_paint_prepare(PGPaintSessionRef session, uint32_t slot, uint32_t tile, uint32_t blockRow) {
    if (!session) return PG_ERR_INVALID_ARGUMENT;
    auto* claim = const_cast<Claim*>(session->claim(slot, tile));
    const int top = static_cast<int>(std::min<uint32_t>(blockRow, 1024)) * kBlock;
    if (!claim || top >= session->height) return PG_ERR_INVALID_ARGUMENT;
    const int bottom = std::min(session->height, top + kBlock) - 1;
    uint8_t* texels = claim->texels.data();
    for (const auto& p : claim->placements) {
        if (p.y1 < top || p.y0 > bottom) continue;
        session->raster(p, 0, top, session->width - 1, bottom, [&](int x, int y, double distance) {
            uint8_t& texel = texels[size_t(y) * session->width + x];
            texel = std::min(texel, PGPaintSessionOpaque::claimOf(distance));
        });
    }
    return PG_OK;
}

PGPaintHit pg_paint_raycast(PGPaintSessionRef session, PGVec3d origin, PGVec3d direction) {
    PGPaintHit out{};
    if (!session || !isFinite(origin) || !isFinite(direction)) return out;
    const PGVec3d dir = normalize(direction);
    if (lengthSq(dir) < 0.5) return out;
    const PGVec3d inverse{std::abs(dir.x) > 1e-18 ? 1 / dir.x : 1e30, std::abs(dir.y) > 1e-18 ? 1 / dir.y : 1e30,
                          std::abs(dir.z) > 1e-18 ? 1 / dir.z : 1e30};
    const auto& nodes = session->bvh.nodes();
    const auto& tris = session->bvh.triangles();
    double best = std::numeric_limits<double>::infinity(), bu = 0, bv = 0;
    uint32_t found = UINT32_MAX, stack[128];
    int sp = 0;
    stack[sp++] = 0;
    while (sp > 0) {
        const auto& node = nodes[stack[--sp]];
        if (!node.bounds.intersectRay(origin, inverse, 0.0, best)) continue;
        if (!node.isLeaf()) {
            if (sp + 2 <= 128) { stack[sp++] = node.left; stack[sp++] = node.right; }
            continue;
        }
        for (uint32_t i = node.first; i < node.first + node.count; ++i) {
            const auto& t = session->triangles[tris[i].v[0] / 3];
            double d = 0, u = 0, v = 0;
            if (rayTriangleIntersect(origin, dir, t.p[0], t.p[1], t.p[2], d, u, v) && d < best) {
                best = d; bu = u; bv = v; found = tris[i].v[0] / 3;
            }
        }
    }
    if (found == UINT32_MAX) return out;
    const auto& t = session->triangles[found];
    out.hit = true;
    out.distance = best;
    out.point = add(origin, mul(dir, best));
    out.normal = dot(t.normal, dir) > 0 ? neg(t.normal) : t.normal;
    out.faceID = t.faceID;
    out.slot = t.slot;
    out.triangle = found;
    if (!t.mapped) return out;
    const double x = t.x[0] + (t.x[1] - t.x[0]) * bu + (t.x[2] - t.x[0]) * bv;
    const double y = t.y[0] + (t.y[1] - t.y[0]) * bu + (t.y[2] - t.y[0]) * bv;
    const double cx = session->cell(x, t.x, session->width), cy = session->cell(y, t.y, session->height);
    if (!session->tiled || (cx >= 0 && cx <= 9 && cy >= 0 && cy <= 99)) {
        out.tile = session->tiled ? 1001 + static_cast<uint32_t>(cx) + 10 * static_cast<uint32_t>(cy) : 1001;
        out.x = static_cast<uint32_t>(std::clamp(x - cx * session->width, 0.0, session->width - 1.0));
        out.y = static_cast<uint32_t>(std::clamp(y - cy * session->height, 0.0, session->height - 1.0));
    }
    out.texelSize = std::sqrt(length(cross(t.perX, t.perY)));
    return out;
}

template <typename Choose>
static PGStatus makePatch(PGPaintSessionRef session, uint32_t slot, PGPaintPatchRef* outPatch, Choose&& choose) {
    if (outPatch) *outPatch = nullptr;
    if (!session || !outPatch || !session->claims.count(slot)) return PG_ERR_INVALID_ARGUMENT;
    try {
        auto patch = std::make_unique<PGPaintPatchOpaque>();
        patch->session = session;
        patch->slot = slot;
        std::vector<uint32_t> chosen;
        choose(*patch, chosen);
        patch->fill(chosen);
        *outPatch = patch.release();
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

PGStatus pg_paint_near(PGPaintSessionRef session, uint32_t slot, PGVec3d center, PGVec3d normal, double radius, PGPaintPatchRef* outPatch) {
    if (!isFinite(center) || !isFinite(normal) || !std::isfinite(radius) || radius <= 0) return PG_ERR_INVALID_ARGUMENT;
    return makePatch(session, slot, outPatch, [&](PGPaintPatchOpaque& patch, std::vector<uint32_t>& chosen) {
        patch.origin = center;
        patch.normal = normalize(normal);
        patch.radius = radius;
        const auto& nodes = session->bvh.nodes();
        const auto& tris = session->bvh.triangles();
        std::vector<uint32_t> stack{0};
        const double limit = radius * radius;
        const bool faceless = lengthSq(patch.normal) < 0.5;
        while (!stack.empty()) {
            const auto& node = nodes[stack.back()];
            stack.pop_back();
            if (pointToAABBDistSq(center, node.bounds) > limit) continue;
            if (!node.isLeaf()) { stack.push_back(node.left); stack.push_back(node.right); continue; }
            for (uint32_t i = node.first; i < node.first + node.count; ++i) {
                const uint32_t index = tris[i].v[0] / 3;
                const auto& t = session->triangles[index];
                if (t.slot != slot || !t.mapped || (!faceless && dot(t.normal, patch.normal) <= 0)) continue;
                double u = 0, v = 0;
                PGVec3d q{};
                if (closestPointOnTriBary(center, t.p[0], t.p[1], t.p[2], u, v, q) <= limit) chosen.push_back(index);
            }
        }
        // The tree has no fixed order for equal distances. Triangle order keeps results repeatable.
        std::sort(chosen.begin(), chosen.end());
    });
}

static void centre(PGPaintPatchOpaque& patch, const std::vector<uint32_t>& chosen) {
    AABB3d box;
    for (uint32_t i : chosen) for (const auto& p : patch.session->triangles[i].p) box.expand(p);
    if (!chosen.empty()) patch.origin = box.center();
}

PGStatus pg_paint_faces(PGPaintSessionRef session, uint32_t slot, const uint64_t* faceIDs, size_t count, PGPaintPatchRef* outPatch) {
    return makePatch(session, slot, outPatch, [&](PGPaintPatchOpaque& patch, std::vector<uint32_t>& chosen) {
        std::vector<uint64_t> wanted;
        if (faceIDs) { wanted.assign(faceIDs, faceIDs + count); std::sort(wanted.begin(), wanted.end()); }
        for (uint32_t i = 0; i < session->triangles.size(); ++i) {
            const auto& t = session->triangles[i];
            if (t.slot == slot && t.mapped && (!faceIDs || std::binary_search(wanted.begin(), wanted.end(), t.faceID))) chosen.push_back(i);
        }
        centre(patch, chosen);
    });
}

PGStatus pg_paint_island(PGPaintSessionRef session, uint32_t triangle, PGPaintPatchRef* outPatch) {
    if (!session || triangle >= session->triangles.size()) return PG_ERR_INVALID_ARGUMENT;
    const uint32_t island = session->triangles[triangle].island;
    return makePatch(session, session->triangles[triangle].slot, outPatch, [&](PGPaintPatchOpaque& patch, std::vector<uint32_t>& chosen) {
        for (uint32_t i = 0; i < session->triangles.size(); ++i) if (session->triangles[i].island == island) chosen.push_back(i);
        centre(patch, chosen);
    });
}

void pg_paint_patch_release(PGPaintPatchRef patch) { delete patch; }

size_t pg_paint_patch_blocks(PGPaintPatchRef patch, const PGPaintBlock** outBlocks, PGVec3d* outOrigin) {
    if (!patch) return 0;
    if (outBlocks) *outBlocks = patch->blocks.data();
    if (outOrigin) *outOrigin = patch->origin;
    return patch->blocks.size();
}

size_t pg_paint_patch_read(PGPaintPatchRef patch, size_t block, PGPaintTexel* outTexels) {
    return patch && outTexels && block < patch->blocks.size() ? patch->read(block, outTexels) : 0;
}

PGStatus pg_paint_flood(PGPaintSessionRef session, uint32_t slot, const uint32_t* tiles, size_t tileCount,
                        uint32_t tile, uint32_t x, uint32_t y, uint8_t* marks) {
    if (!session || !tiles || tileCount == 0 || !marks || x >= uint32_t(session->width) || y >= uint32_t(session->height)) return PG_ERR_INVALID_ARGUMENT;
    try {
        const int w = session->width, h = session->height;
        const uint64_t area = uint64_t(w) * uint64_t(h);
        std::vector<const Claim*> claims(tileCount);
        std::unordered_map<uint32_t, uint64_t> order;
        for (size_t i = 0; i < tileCount; ++i) {
            claims[i] = session->claim(slot, tiles[i]);
            if (!claims[i]) return PG_ERR_INVALID_ARGUMENT;
            order[tiles[i]] = i;
        }
        if (!order.count(tile)) return PG_ERR_INVALID_ARGUMENT;
        // The texel inside a piece that is nearest to a place on its border.
        auto texelAt = [&](const PaintTriangle& t, double px, double py) -> uint64_t {
            const double cx = session->cell(px, t.x, w), cy = session->cell(py, t.y, h);
            uint32_t number = 1001;
            if (session->tiled) {
                if (cx < 0 || cx > 9 || cy < 0 || cy > 99) return UINT64_MAX;
                number = 1001 + uint32_t(cx) + 10 * uint32_t(cy);
            }
            const auto found = order.find(number);
            if (found == order.end()) return UINT64_MAX;
            const double lx = px - cx * w, ly = py - cy * h;
            uint64_t best = UINT64_MAX;
            double nearest = 1e9;
            for (int j = int(ly) - 1; j <= int(ly) + 1; ++j) {
                for (int i = int(lx) - 1; i <= int(lx) + 1; ++i) {
                    if (i < 0 || j < 0 || i >= w || j >= h || claims[found->second]->texels[size_t(j) * w + i] != 0) continue;
                    const double dx = i + 0.5 - lx, dy = j + 0.5 - ly, d = dx * dx + dy * dy;
                    if (d < nearest) { nearest = d; best = found->second * area + uint64_t(j) * w + uint64_t(i); }
                }
            }
            return best;
        };
        // Borders that lie on the same edge of the surface join their pieces. So does an edge inside a piece that lies on the border of a square.
        auto onSquare = [](double a, double b, int side) {
            const double line = std::round(a / side) * side;
            return std::abs(a - line) < 0.01 && std::abs(b - line) < 0.01;
        };
        struct Side { uint64_t key; uint32_t triangle; uint8_t from, to; };
        std::vector<Side> sides;
        for (uint32_t i = 0; i < session->triangles.size(); ++i) {
            const auto& t = session->triangles[i];
            if (t.slot != slot || !t.mapped) continue;
            for (uint8_t k = 0; k < 3; ++k) {
                uint8_t a = (k + 1) % 3, b = (k + 2) % 3;
                if (!t.border[k] && !onSquare(t.x[a], t.x[b], w) && !onSquare(t.y[a], t.y[b], h)) continue;
                uint64_t pa = session->places[i][a], pb = session->places[i][b];
                if (pa > pb) { std::swap(pa, pb); std::swap(a, b); }
                sides.push_back({(pa << 32) | pb, i, a, b});
            }
        }
        std::sort(sides.begin(), sides.end(), [](const Side& a, const Side& b) { return a.key < b.key; });
        std::vector<std::pair<uint64_t, uint64_t>> links;
        for (size_t i = 0; i < sides.size();) {
            size_t end = i + 1;
            while (end < sides.size() && sides[end].key == sides[i].key) ++end;
            for (size_t j = i + 1; j < end; ++j) {
                const auto &s = session->triangles[sides[j - 1].triangle], &t = session->triangles[sides[j].triangle];
                const auto &a = sides[j - 1], &b = sides[j];
                const double la = std::hypot(s.x[a.to] - s.x[a.from], s.y[a.to] - s.y[a.from]);
                const double lb = std::hypot(t.x[b.to] - t.x[b.from], t.y[b.to] - t.y[b.from]);
                const int steps = static_cast<int>(std::min(65536.0, std::ceil(std::max(la, lb) * 2) + 1));
                for (int n = 0; n <= steps; ++n) {
                    const double f = double(n) / steps;
                    const uint64_t p = texelAt(s, s.x[a.from] + (s.x[a.to] - s.x[a.from]) * f, s.y[a.from] + (s.y[a.to] - s.y[a.from]) * f);
                    const uint64_t q = texelAt(t, t.x[b.from] + (t.x[b.to] - t.x[b.from]) * f, t.y[b.from] + (t.y[b.to] - t.y[b.from]) * f);
                    if (p == UINT64_MAX || q == UINT64_MAX || p == q) continue;
                    if (!links.empty() && links.back().first == q && links.back().second == p) continue;
                    links.push_back({p, q});
                    links.push_back({q, p});
                }
            }
            i = end;
        }
        // Faces that lie across the border of a square go on at the other side of it.
        auto numbered = [&](double cx, double cy) -> uint64_t {
            if (session->tiled && (cx < 0 || cx > 9 || cy < 0 || cy > 99)) return UINT64_MAX;
            const auto found = order.find(session->tiled ? 1001 + uint32_t(cx) + 10 * uint32_t(cy) : 1001);
            return found == order.end() ? UINT64_MAX : found->second;
        };
        for (const auto& t : session->triangles) {
            if (t.slot != slot || !t.mapped) continue;
            for (int axis = 0; axis < 2; ++axis) {
                const double* u = axis == 0 ? t.x : t.y;
                const double* v = axis == 0 ? t.y : t.x;
                const int across = axis == 0 ? w : h, along = axis == 0 ? h : w;
                const double first = std::floor(std::min({u[0], u[1], u[2]}) / across) + 1, last = std::ceil(std::max({u[0], u[1], u[2]}) / across) - 1;
                if (last - first >= kMaximumCells) continue;
                for (double c = first; c <= last; ++c) {
                    // The part of the line that the face covers.
                    const double line = c * across;
                    double low = INFINITY, high = -INFINITY;
                    for (int k = 0; k < 3; ++k) {
                        const int n = (k + 1) % 3;
                        if ((u[k] < line) == (u[n] < line)) continue;
                        const double at = v[k] + (v[n] - v[k]) * ((line - u[k]) / (u[n] - u[k]));
                        low = std::min(low, at);
                        high = std::max(high, at);
                    }
                    if (!(high - low <= double(along) * kMaximumCells)) continue;
                    for (double r = std::floor(low); r <= std::floor(high); ++r) {
                        const double other = std::floor(r / along);
                        const uint64_t near = axis == 0 ? numbered(c - 1, other) : numbered(other, c - 1), far = axis == 0 ? numbered(c, other) : numbered(other, c);
                        if (near == UINT64_MAX || far == UINT64_MAX) continue;
                        const uint64_t place = uint64_t(r - other * along);
                        const uint64_t p = near * area + (axis == 0 ? place * w + uint64_t(w - 1) : uint64_t(h - 1) * w + place);
                        const uint64_t q = far * area + (axis == 0 ? place * w : place);
                        if (claims[near]->texels[p % area] != 0 || claims[far]->texels[q % area] != 0) continue;
                        links.push_back({p, q});
                        links.push_back({q, p});
                    }
                }
            }
        }
        std::sort(links.begin(), links.end());
        links.erase(std::unique(links.begin(), links.end()), links.end());

        std::vector<uint64_t> queue;
        auto visit = [&](uint64_t i) {
            if (marks[i] == 1 && claims[i / area]->texels[i % area] == 0) { marks[i] = 2; queue.push_back(i); }
        };
        visit(order[tile] * area + uint64_t(y) * w + x);
        // A place on a border can fall on a texel whose centre is outside.
        if (queue.empty()) {
            for (int j = std::max(0, int(y) - 1); j <= std::min(h - 1, int(y) + 1) && queue.empty(); ++j)
                for (int i = std::max(0, int(x) - 1); i <= std::min(w - 1, int(x) + 1) && queue.empty(); ++i)
                    visit(order[tile] * area + uint64_t(j) * w + i);
        }
        for (size_t next = 0; next < queue.size(); ++next) {
            const uint64_t i = queue[next], local = i % area;
            const int cx = int(local % w), cy = int(local / w);
            if (cx > 0) visit(i - 1);
            if (cx + 1 < w) visit(i + 1);
            if (cy > 0) visit(i - w);
            if (cy + 1 < h) visit(i + w);
            for (auto it = std::lower_bound(links.begin(), links.end(), std::make_pair(i, uint64_t(0))); it != links.end() && it->first == i; ++it) {
                visit(it->second);
            }
        }
        // Carry the area over the margin, so that no old color shines through at the border.
        size_t begin = 0;
        for (int ring = 0; ring < session->margin; ++ring) {
            const size_t end = queue.size();
            for (size_t n = begin; n < end; ++n) {
                const uint64_t i = queue[n], local = i % area;
                const int cx = int(local % w), cy = int(local / w);
                for (int dy = -1; dy <= 1; ++dy) {
                    for (int dx = -1; dx <= 1; ++dx) {
                        if (cx + dx < 0 || cx + dx >= w || cy + dy < 0 || cy + dy >= h) continue;
                        const uint64_t j = i + int64_t(dy) * w + dx;
                        const uint8_t claim = claims[j / area]->texels[j % area];
                        if (marks[j] == 2 || claim == 0 || claim == kFree) continue;
                        marks[j] = 2;
                        queue.push_back(j);
                    }
                }
            }
            begin = end;
        }
        return PG_OK;
    } catch (...) {
        return PG_ERR_OUT_OF_MEMORY;
    }
}

// MARK: - Pixels

namespace {

struct Tables {
    float linear[256];
    uint8_t encoded[65536];
    Tables() {
        for (int i = 0; i < 256; ++i) {
            const double v = i / 255.0;
            linear[i] = static_cast<float>(v <= 0.04045 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4));
        }
        for (int i = 0; i < 65536; ++i) {
            const double v = i / 65535.0, e = v <= 0.0031308 ? 12.92 * v : 1.055 * std::pow(v, 1 / 2.4) - 0.055;
            encoded[i] = static_cast<uint8_t>(e * 255 + 0.5);
        }
    }
};
const Tables& tables() { static const Tables t; return t; }

inline float unit(float v) { return v > 0 ? (v < 1 ? v : 1) : 0; }
inline uint8_t byte(float v) { return static_cast<uint8_t>(unit(v) * 255 + 0.5f); }
inline uint8_t encode(const Tables& t, float v) { return t.encoded[static_cast<int>(unit(v) * 65535 + 0.5f)]; }
inline float smooth(float a, float b, float x) { const float t = unit((x - a) / (b - a)); return t * t * (3 - 2 * t); }
inline float height16(const uint8_t* p) { return static_cast<float>(p[0] | (p[1] << 8)) / 65535.0f; }
inline void setHeight16(uint8_t* p, float v) {
    const int n = static_cast<int>(unit(v) * 65535 + 0.5f);
    p[0] = static_cast<uint8_t>(n & 255);
    p[1] = static_cast<uint8_t>(n >> 8);
}

/// Four premultiplied values, so that empty paint never bleeds its color.
inline void load(const Tables& t, const uint8_t* p, PGPaintPlane plane, float out[4]) {
    switch (plane) {
    case PG_PAINT_COLOR: {
        const float a = p[3] / 255.0f;
        out[0] = t.linear[p[0]] * a; out[1] = t.linear[p[1]] * a; out[2] = t.linear[p[2]] * a; out[3] = a;
        break;
    }
    case PG_PAINT_FINISH: {
        const float a = p[1] / 255.0f, b = p[3] / 255.0f;
        out[0] = p[0] / 255.0f * a; out[1] = a; out[2] = p[2] / 255.0f * b; out[3] = b;
        break;
    }
    case PG_PAINT_HEIGHT: {
        const float a = p[2] / 255.0f;
        out[0] = height16(p) * a; out[1] = a; out[2] = out[3] = 0;
        break;
    }
    case PG_PAINT_MASK: out[0] = p[0] / 255.0f; out[1] = 1; out[2] = out[3] = 0; break;
    }
}

inline void store(const Tables& t, const float v[4], PGPaintPlane plane, const bool channels[2], uint8_t* p) {
    switch (plane) {
    case PG_PAINT_COLOR:
        if (!channels[0]) return;
        if (v[3] > 0) for (int k = 0; k < 3; ++k) p[k] = encode(t, v[k] / v[3]);
        p[3] = byte(v[3]);
        break;
    case PG_PAINT_FINISH:
        for (int c = 0; c < 2; ++c) {
            if (!channels[c]) continue;
            if (v[2 * c + 1] > 0) p[2 * c] = byte(v[2 * c] / v[2 * c + 1]);
            p[2 * c + 1] = byte(v[2 * c + 1]);
        }
        break;
    case PG_PAINT_HEIGHT:
        if (!channels[0]) return;
        if (v[1] > 0) setHeight16(p, v[0] / v[1]);
        p[2] = byte(v[1]);
        break;
    case PG_PAINT_MASK: if (channels[0]) p[0] = byte(v[0]); break;
    }
}

struct Local { float s, t, d; };
inline Local local(const PGPaintTexel& p, const PGPaintDab& dab) {
    const float x = p.x - dab.center[0], y = p.y - dab.center[1], z = p.z - dab.center[2], r = 1 / dab.radius;
    return {(x * dab.across[0] + y * dab.across[1] + z * dab.across[2]) * r,
            (x * dab.down[0] + y * dab.down[1] + z * dab.down[2]) * r, std::sqrt(x * x + y * y + z * z) * r};
}

template <typename Read>
inline void bilinear(float u, float v, uint32_t w, uint32_t h, Read&& read) {
    const float x = std::clamp(u * w - 0.5f, 0.0f, float(w - 1)), y = std::clamp(v * h - 0.5f, 0.0f, float(h - 1));
    const uint32_t x0 = uint32_t(x), y0 = uint32_t(y), x1 = std::min(x0 + 1, w - 1), y1 = std::min(y0 + 1, h - 1);
    const float fx = x - x0, fy = y - y0;
    read(size_t(y0) * w + x0, (1 - fx) * (1 - fy));
    read(size_t(y0) * w + x1, fx * (1 - fy));
    read(size_t(y1) * w + x0, (1 - fx) * fy);
    read(size_t(y1) * w + x1, fx * fy);
}

inline float weightOf(const PGPaintTexel& p, const PGPaintDab& dab, const Local& at) {
    float weight = dab.flow * smooth(0.0f, 0.2f, p.facing);
    if (dab.tip.pixels) {
        if (std::abs(at.s) >= 1 || std::abs(at.t) >= 1 || at.d >= 1.42f) return 0;
        float shape = 0;
        bilinear(at.s * 0.5f + 0.5f, at.t * 0.5f + 0.5f, dab.tip.width, dab.tip.height, [&](size_t i, float w) {
            const uint8_t* q = dab.tip.pixels + i * 4;
            shape += w * (0.2126f * q[0] + 0.7152f * q[1] + 0.0722f * q[2]) * q[3];
        });
        weight *= shape / (255.0f * 255.0f);
        // Full hardness leaves the picture whole. Otherwise its rim fades.
        if (dab.hardness < 1) weight *= 1 - smooth(dab.hardness, 1.0f, std::min(1.0f, at.d));
        return weight;
    }
    if (at.d >= 1) return 0;
    return dab.hardness >= 1 ? weight : weight * (1 - smooth(dab.hardness, 1.0f, at.d));
}

inline float luminance(const float c[3]) { return 0.2126f * c[0] + 0.7152f * c[1] + 0.0722f * c[2]; }

inline float mixed(PGPaintBlend mode, float b, float s) {
    switch (mode) {
    case PG_PAINT_MULTIPLY: return b * s;
    case PG_PAINT_SCREEN: return b + s - b * s;
    case PG_PAINT_OVERLAY: return b < 0.5f ? 2 * b * s : 1 - 2 * (1 - b) * (1 - s);
    case PG_PAINT_ADD: return std::min(1.0f, b + s);
    case PG_PAINT_SUBTRACT: return std::max(0.0f, b - s);
    default: return s;
    }
}

/// Height has its level at one half, so adding means raising from there.
inline float mixedHeight(PGPaintBlend mode, float b, float s) {
    if (mode == PG_PAINT_ADD) return unit(b + s - 0.5f);
    if (mode == PG_PAINT_SUBTRACT) return unit(b - s + 0.5f);
    return mixed(mode, b, s);
}

/// The hue and strength of one color at the brightness of the other.
inline void hue(const float b[3], const float s[3], float out[3]) {
    const float l = luminance(b), shift = l - luminance(s);
    float low = 1e9f, high = -1e9f;
    for (int k = 0; k < 3; ++k) { out[k] = s[k] + shift; low = std::min(low, out[k]); high = std::max(high, out[k]); }
    if (low < 0 && l > low) for (int k = 0; k < 3; ++k) out[k] = l + (out[k] - l) * l / (l - low);
    if (high > 1 && high > l) for (int k = 0; k < 3; ++k) out[k] = l + (out[k] - l) * (1 - l) / (high - l);
}

inline void mixedColor(PGPaintBlend mode, const float b[3], const float s[3], float out[3]) {
    if (mode == PG_PAINT_HUE) { hue(b, s, out); return; }
    for (int k = 0; k < 3; ++k) out[k] = mixed(mode, b[k], s[k]);
}

} // namespace

bool pg_paint_stamp(const PGPaintTexel* texels, const PGPaintDab* dab, float* coverage, float* added) {
    return pg_paint_stamp_bounds(texels, dab, coverage, added, nullptr);
}

bool pg_paint_stamp_bounds(const PGPaintTexel* texels, const PGPaintDab* dab, float* coverage, float* added, PGPaintBounds* bounds) {
    PGPaintBounds changed{kBlock, kBlock, 0, 0};
    for (int i = 0; i < PG_PAINT_BLOCK_TEXELS; ++i) {
        added[i] = 0;
        if (texels[i].facing <= 0) continue;
        const float w = weightOf(texels[i], *dab, local(texels[i], *dab));
        if (w <= 0) continue;
        const float old = coverage[i], now = dab->buildUp ? old + (1 - old) * w : std::max(old, w);
        // Even where an earlier dab was stronger, a picture has to follow the brush a little.
        added[i] = now > 0 ? std::max((now - old) / now, 0.0f) : 0;
        if (now > old) {
            coverage[i] = now;
            const uint32_t x = i % kBlock, y = i / kBlock;
            changed.x0 = std::min(changed.x0, x);
            changed.y0 = std::min(changed.y0, y);
            changed.x1 = std::max(changed.x1, x + 1);
            changed.y1 = y + 1;
        }
    }
    if (bounds) *bounds = changed;
    return changed.y1 > 0;
}

void pg_paint_tint(const PGPaintTexel* texels, const PGPaintDab* dab, const float* projection, PGPaintPicture picture,
                   PGPaintPlane plane, const float* added, float* paint) {
    if (!picture.pixels || picture.width == 0 || picture.height == 0) return;
    const auto& t = tables();
    for (int i = 0; i < PG_PAINT_BLOCK_TEXELS; ++i) {
        if (added[i] <= 0) continue;
        float u, v;
        if (projection) {
            const float* m = projection;
            const auto& p = texels[i];
            const float w = m[8] * p.x + m[9] * p.y + m[10] * p.z + m[11];
            u = w > 1e-9f ? (m[0] * p.x + m[1] * p.y + m[2] * p.z + m[3]) / w : -1;
            v = w > 1e-9f ? (m[4] * p.x + m[5] * p.y + m[6] * p.z + m[7]) / w : -1;
        } else {
            const auto at = local(texels[i], *dab);
            u = at.s * 0.5f + 0.5f;
            v = at.t * 0.5f + 0.5f;
        }
        float value[4] = {0, 0, 0, 0};
        if (u >= 0 && u <= 1 && v >= 0 && v <= 1) {
            bilinear(u, v, picture.width, picture.height, [&](size_t k, float w) {
                float c[4];
                load(t, picture.pixels + k * 4, plane, c);
                for (int j = 0; j < 4; ++j) value[j] += c[j] * w;
            });
        }
        for (int j = 0; j < 4; ++j) paint[i * 4 + j] += (value[j] - paint[i * 4 + j]) * added[i];
    }
}

void pg_paint_apply(const uint8_t* before, uint8_t* after, PGPaintPlane plane, const float* coverage, const float* paint,
                    const float value[4], const bool channels[2], float strength, bool erase, bool fade) {
    pg_paint_apply_bounds(before, after, plane, coverage, paint, value, channels, strength, erase, fade, {0, 0, kBlock, kBlock});
}

void pg_paint_apply_bounds(const uint8_t* before, uint8_t* after, PGPaintPlane plane, const float* coverage, const float* paint,
                           const float value[4], const bool channels[2], float strength, bool erase, bool fade, PGPaintBounds bounds) {
    if (bounds.x1 > kBlock || bounds.y1 > kBlock) return;
    const auto& t = tables();
    for (uint32_t y = bounds.y0; y < bounds.y1; ++y) for (uint32_t x = bounds.x0; x < bounds.x1; ++x) {
        const uint32_t i = y * kBlock + x;
        const uint8_t* b = before + i * 4;
        uint8_t* o = after + i * 4;
        std::memcpy(o, b, 4);
        const float a = coverage[i] * strength * (paint && fade ? unit(paint[i * 4 + 3]) : 1.0f);
        if (a <= 0) continue;
        const float* s = paint && !fade ? paint + i * 4 : value; // Premultiplied.
        float d[4], r[4];
        load(t, b, plane, d);
        if (plane == PG_PAINT_MASK) {
            r[0] = d[0] + (s[0] - d[0]) * a;
            r[1] = 1; r[2] = r[3] = 0;
        } else if (erase) {
            for (int k = 0; k < 4; ++k) r[k] = d[k] * (1 - a);
        } else if (plane == PG_PAINT_COLOR) {
            for (int k = 0; k < 4; ++k) r[k] = s[k] * a + d[k] * (1 - s[3] * a);
        } else {
            for (int c = 0; c < 2; ++c) {
                const float keep = 1 - s[2 * c + 1] * a;
                r[2 * c] = s[2 * c] * a + d[2 * c] * keep;
                r[2 * c + 1] = s[2 * c + 1] * a + d[2 * c + 1] * keep;
            }
        }
        store(t, r, plane, channels, o);
    }
}

void pg_paint_gradient(const PGPaintTexel* texels, const float m[12], const float line[4], bool radial,
                       const float from[4], const float to[4], float* coverage, float* paint) {
    const float dx = line[2] - line[0], dy = line[3] - line[1], n = std::max(dx * dx + dy * dy, 1e-12f);
    for (int i = 0; i < PG_PAINT_BLOCK_TEXELS; ++i) {
        const auto& p = texels[i];
        coverage[i] = 0;
        if (p.facing < -1.5f) continue;
        const float w = m[8] * p.x + m[9] * p.y + m[10] * p.z + m[11];
        if (w <= 1e-9f) continue; // Behind the camera.
        const float x = (m[0] * p.x + m[1] * p.y + m[2] * p.z + m[3]) / w - line[0];
        const float y = (m[4] * p.x + m[5] * p.y + m[6] * p.z + m[7]) / w - line[1];
        const float t = unit(radial ? std::sqrt((x * x + y * y) / n) : (x * dx + y * dy) / n);
        coverage[i] = 1;
        for (int k = 0; k < 4; ++k) paint[i * 4 + k] = from[k] + (to[k] - from[k]) * t;
    }
}

void pg_paint_similar(const uint8_t* pixels, const uint8_t color[4], uint32_t tolerance, uint8_t* marks, size_t count) {
    for (size_t i = 0; i < count; ++i) {
        uint32_t most = 0;
        for (int k = 0; k < 3; ++k) most = std::max(most, static_cast<uint32_t>(std::abs(int(pixels[i * 4 + k]) - int(color[k]))));
        marks[i] = most <= tolerance ? 1 : 0;
    }
}

void pg_paint_gather(const PGPaintTexel* texels, const PGPaintDab* dab, float reach, const uint8_t* pixels, PGPaintPlane plane,
                     float* cells, uint32_t size) {
    const auto& t = tables();
    for (int i = 0; i < PG_PAINT_BLOCK_TEXELS; ++i) {
        if (texels[i].facing <= 0) continue;
        const auto at = local(texels[i], *dab);
        if (std::abs(at.s) > reach || std::abs(at.t) > reach) continue;
        float c[4];
        load(t, pixels + i * 4, plane, c);
        // Surfaces that face the brush count more than a side wall in the same cell.
        const float weight = texels[i].facing;
        bilinear(at.s / reach * 0.5f + 0.5f, at.t / reach * 0.5f + 0.5f, size, size, [&](size_t k, float w) {
            float* cell = cells + k * 5;
            for (int j = 0; j < 4; ++j) cell[j] += c[j] * w * weight;
            cell[4] += w * weight;
        });
    }
}

void pg_paint_complete(float* cells, uint32_t size, float blur) {
    try {
        // Average down until every hole has a value, then hand the averages back up.
        std::vector<std::vector<float>> levels;
        std::vector<uint32_t> sizes{size};
        for (size_t i = 0; i < size_t(size) * size; ++i) {
            float* c = cells + i * 5;
            if (c[4] > 1e-4f) { for (int j = 0; j < 4; ++j) c[j] /= c[4]; c[4] = 1; }
            else c[0] = c[1] = c[2] = c[3] = c[4] = 0;
        }
        auto level = [&](size_t n) { return n == 0 ? cells : levels[n - 1].data(); };
        while (sizes.back() > 1) {
            const uint32_t above = sizes.back(), n = (above + 1) / 2;
            const float* from = level(sizes.size() - 1);
            std::vector<float> made(size_t(n) * n * 5, 0);
            for (uint32_t y = 0; y < above; ++y) for (uint32_t x = 0; x < above; ++x) {
                const float* a = from + (size_t(y) * above + x) * 5;
                float* b = made.data() + (size_t(y / 2) * n + x / 2) * 5;
                for (int j = 0; j < 4; ++j) b[j] += a[j] * a[4];
                b[4] += a[4];
            }
            for (size_t i = 0; i < size_t(n) * n; ++i) {
                float* b = made.data() + i * 5;
                if (b[4] > 0) { for (int j = 0; j < 4; ++j) b[j] /= b[4]; b[4] = 1; }
            }
            levels.push_back(std::move(made));
            sizes.push_back(n);
        }
        for (size_t n = sizes.size() - 1; n-- > 0;) {
            float* to = level(n);
            const float* from = level(n + 1);
            for (uint32_t y = 0; y < sizes[n]; ++y) for (uint32_t x = 0; x < sizes[n]; ++x) {
                float* a = to + (size_t(y) * sizes[n] + x) * 5;
                if (a[4] > 0) continue;
                std::memcpy(a, from + (size_t(y / 2) * sizes[n + 1] + x / 2) * 5, 20);
            }
        }
        const int radius = static_cast<int>(std::clamp(blur, 0.0f, size / 2.0f));
        if (radius < 1) return;
        std::vector<float> line(size_t(size) * 4);
        // Three box passes each way come close to a Gaussian.
        for (int pass = 0; pass < 6; ++pass) {
            const size_t step = pass % 2 == 0 ? 5 : size_t(size) * 5, across = pass % 2 == 0 ? size_t(size) * 5 : 5;
            for (uint32_t row = 0; row < size; ++row) {
                float* first = cells + row * across;
                double sum[4] = {0, 0, 0, 0};
                const int n = static_cast<int>(size);
                auto at = [&](int i) { return first + size_t(std::clamp(i, 0, n - 1)) * step; };
                for (int i = -radius; i <= radius; ++i) for (int j = 0; j < 4; ++j) sum[j] += at(i)[j];
                for (int i = 0; i < n; ++i) {
                    for (int j = 0; j < 4; ++j) {
                        line[size_t(i) * 4 + j] = static_cast<float>(sum[j] / (2 * radius + 1));
                        sum[j] += at(i + radius + 1)[j] - at(i - radius)[j];
                    }
                }
                for (int i = 0; i < n; ++i) std::memcpy(at(i), &line[size_t(i) * 4], 16);
            }
        }
    } catch (...) {}
}

static inline void readCells(const float* cells, uint32_t size, float s, float t, float reach, float out[4]) {
    out[0] = out[1] = out[2] = out[3] = 0;
    bilinear(s / reach * 0.5f + 0.5f, t / reach * 0.5f + 0.5f, size, size, [&](size_t k, float w) {
        for (int j = 0; j < 4; ++j) out[j] += cells[k * 5 + j] * w;
    });
}

bool pg_paint_pull(const PGPaintTexel* texels, const PGPaintDab* dab, float reach, const float* cells, uint32_t size,
                   const float offset[2], PGPaintPlane plane, const bool channels[2], uint8_t* pixels) {
    const auto& t = tables();
    bool any = false;
    for (int i = 0; i < PG_PAINT_BLOCK_TEXELS; ++i) {
        if (texels[i].facing <= 0) continue;
        const auto at = local(texels[i], *dab);
        const float w = weightOf(texels[i], *dab, at);
        if (w <= 0) continue;
        float now[4], next[4];
        load(t, pixels + i * 4, plane, now);
        readCells(cells, size, at.s - offset[0], at.t - offset[1], reach, next);
        for (int j = 0; j < 4; ++j) next[j] = now[j] + (next[j] - now[j]) * w;
        store(t, next, plane, channels, pixels + i * 4);
        any = true;
    }
    return any;
}

void pg_paint_tint_cells(const PGPaintTexel* texels, const PGPaintDab* dab, float reach, const float* cells, uint32_t size,
                         const float* added, float* paint) {
    for (int i = 0; i < PG_PAINT_BLOCK_TEXELS; ++i) {
        if (added[i] <= 0) continue;
        const auto at = local(texels[i], *dab);
        float value[4];
        readCells(cells, size, at.s, at.t, reach, value);
        for (int j = 0; j < 4; ++j) paint[i * 4 + j] += (value[j] - paint[i * 4 + j]) * added[i];
    }
}

void pg_paint_read_color(const uint8_t* pixels, const float factor[3], float* out, size_t count) {
    const auto& t = tables();
    for (size_t i = 0; i < count; ++i) {
        for (int k = 0; k < 3; ++k) out[i * 4 + k] = unit((pixels ? t.linear[pixels[i * 4 + k]] : 1.0f) * factor[k]);
        out[i * 4 + 3] = pixels ? pixels[i * 4 + 3] / 255.0f : 1.0f;
    }
}

void pg_paint_write_color(const float* color, uint8_t* out, size_t count) {
    const auto& t = tables();
    for (size_t i = 0; i < count; ++i) {
        for (int k = 0; k < 3; ++k) out[i * 4 + k] = encode(t, color[i * 4 + k]);
        out[i * 4 + 3] = byte(color[i * 4 + 3]);
    }
}

void pg_paint_read_finish(const uint8_t* pixels, const float factor[2], float* out, size_t count) {
    for (size_t i = 0; i < count; ++i) {
        out[i * 2] = unit((pixels ? pixels[i * 4 + 1] / 255.0f : 1.0f) * factor[0]);
        out[i * 2 + 1] = unit((pixels ? pixels[i * 4 + 2] / 255.0f : 1.0f) * factor[1]);
    }
}

void pg_paint_write_finish(const float* finish, const uint8_t* pixels, uint8_t* out, size_t count) {
    for (size_t i = 0; i < count; ++i) {
        out[i * 4] = pixels ? pixels[i * 4] : 255;
        out[i * 4 + 1] = byte(finish[i * 2]);
        out[i * 4 + 2] = byte(finish[i * 2 + 1]);
        out[i * 4 + 3] = pixels ? pixels[i * 4 + 3] : 255;
    }
}

void pg_paint_write_normal(const float* height, const uint8_t* pixels, float scale, const float slope[2], uint8_t* out,
                           uint32_t width, uint32_t rows) {
    const size_t stride = width + 2;
    for (uint32_t y = 0; y < rows; ++y) {
        for (uint32_t x = 0; x < width; ++x) {
            const float* h = height + (y + 1) * stride + x + 1;
            const size_t i = (size_t(y) * width + x) * 4;
            float nx = 0, ny = 0, nz = 1;
            if (pixels) {
                nx = (pixels[i] / 255.0f * 2 - 1) * scale;
                ny = (pixels[i + 1] / 255.0f * 2 - 1) * scale;
                nz = pixels[i + 2] / 255.0f * 2 - 1;
            }
            const float dx = (h[1] - h[-1]) * 0.5f * slope[0], dy = (h[stride] - *(h - stride)) * 0.5f * slope[1];
            if (pixels && scale == 1 && dx == 0 && dy == 0) { std::memcpy(out + i, pixels + i, 4); continue; }
            // The slopes add up. The rest of the base normal stays as it is.
            nz = std::max(nz, 1e-3f);
            nx -= dx * nz;
            ny -= dy * nz;
            const float n = 1 / std::sqrt(nx * nx + ny * ny + nz * nz);
            out[i] = byte(nx * n * 0.5f + 0.5f);
            out[i + 1] = byte(ny * n * 0.5f + 0.5f);
            out[i + 2] = byte(nz * n * 0.5f + 0.5f);
            out[i + 3] = 255;
        }
    }
}

void pg_paint_blend(float* below, const uint8_t* layer, const uint8_t* mask, PGPaintPlane plane, PGPaintBlend blend,
                    float opacity, size_t count) {
    const auto& t = tables();
    for (size_t i = 0; i < count; ++i) {
        const uint8_t* p = layer + i * 4;
        const float m = opacity * (mask ? mask[i * 4] / 255.0f : 1.0f);
        if (m <= 0) continue;
        if (plane == PG_PAINT_COLOR) {
            if (p[3] == 0) continue;
            float* b = below + i * 4;
            const float s[3] = {t.linear[p[0]], t.linear[p[1]], t.linear[p[2]]}, a = p[3] / 255.0f * m;
            float r[3];
            mixedColor(blend, b, s, r);
            for (int k = 0; k < 3; ++k) b[k] += (r[k] - b[k]) * a;
        } else if (plane == PG_PAINT_FINISH) {
            for (int c = 0; c < 2; ++c) {
                if (p[2 * c + 1] == 0) continue;
                float& b = below[i * 2 + c];
                b += (mixed(blend, b, p[2 * c] / 255.0f) - b) * (p[2 * c + 1] / 255.0f * m);
            }
        } else if (plane == PG_PAINT_HEIGHT) {
            if (p[2] == 0) continue;
            below[i] += (mixedHeight(blend, below[i], height16(p)) - below[i]) * (p[2] / 255.0f * m);
        }
    }
}

void pg_paint_merge(const uint8_t* lower, float lowerOpacity, const uint8_t* lowerMask, const uint8_t* upper, float upperOpacity,
                    const uint8_t* upperMask, PGPaintPlane plane, PGPaintBlend blend, uint8_t* out, size_t count) {
    const auto& t = tables();
    const bool all[2] = {true, true};
    for (size_t i = 0; i < count; ++i) {
        const float m0 = lowerOpacity * (lowerMask ? lowerMask[i * 4] / 255.0f : 1.0f);
        const float m1 = upperOpacity * (upperMask ? upperMask[i * 4] / 255.0f : 1.0f);
        float a[4], b[4], r[4] = {0, 0, 0, 0};
        load(t, lower + i * 4, plane, a);
        load(t, upper + i * 4, plane, b);
        for (int k = 0; k < 4; ++k) { a[k] *= m0; b[k] *= m1; }
        if (plane == PG_PAINT_COLOR) {
            float mix[3] = {0, 0, 0};
            if (a[3] > 0 && b[3] > 0) {
                const float x[3] = {a[0] / a[3], a[1] / a[3], a[2] / a[3]}, y[3] = {b[0] / b[3], b[1] / b[3], b[2] / b[3]};
                mixedColor(blend, x, y, mix);
            }
            for (int k = 0; k < 3; ++k) r[k] = b[k] * (1 - a[3]) + a[3] * b[3] * mix[k] + a[k] * (1 - b[3]);
            r[3] = b[3] + a[3] * (1 - b[3]);
        } else {
            const int pairs = plane == PG_PAINT_FINISH ? 2 : 1;
            for (int c = 0; c < pairs; ++c) {
                const float va = a[2 * c], ca = a[2 * c + 1], vb = b[2 * c], cb = b[2 * c + 1];
                float mix = 0;
                if (ca > 0 && cb > 0) mix = plane == PG_PAINT_HEIGHT ? mixedHeight(blend, va / ca, vb / cb) : mixed(blend, va / ca, vb / cb);
                r[2 * c] = vb * (1 - ca) + ca * cb * mix + va * (1 - cb);
                r[2 * c + 1] = cb + ca * (1 - cb);
            }
        }
        std::memset(out + i * 4, 0, 4);
        store(t, r, plane, all, out + i * 4);
    }
}
