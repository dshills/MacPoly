#include "pg_mesh_internal.hpp"
#include <cmath>
#include <map>

using namespace pg;

// Basic shapes beside those in pg_primitives.cpp.

PGMeshRef pg_mesh_create_circle(const uint8_t uuid[16], double radius, uint32_t segments, bool fan) {
    if (!isFinite(radius) || radius <= 1e-9 || segments < 3) return nullptr;
    try {
        std::vector<PGVertexRecord> verts;
        std::vector<PGVec2f> uvs;
        uint64_t nextID = 1;
        for (uint32_t s = 0; s < segments; ++s) {
            const double turn = kTwoPi * double(s) / double(segments), x = std::sin(turn), z = std::cos(turn);
            verts.push_back({nextID++, {radius * x, 0, radius * z}, 0.0f});
            uvs.push_back({float(0.5 + 0.5 * x), float(0.5 + 0.5 * z)});
        }
        std::vector<FaceSpec> faces;
        if (fan) {
            const uint64_t middle = nextID++;
            verts.push_back({middle, {0, 0, 0}, 0.0f});
            for (uint32_t s = 0; s < segments; ++s) {
                const uint32_t n = (s + 1) % segments;
                FaceSpec face;
                face.id = nextID++;
                face.vertexIDs = {middle, verts[s].id, verts[n].id};
                face.uvs = {{0.5f, 0.5f}, uvs[s], uvs[n]};
                faces.push_back(std::move(face));
            }
        } else {
            FaceSpec face;
            face.id = nextID++;
            for (const auto& v : verts) face.vertexIDs.push_back(v.id);
            face.uvs = uvs;
            faces.push_back(std::move(face));
        }
        return buildMeshFromSpecs(uuid, nextID, verts, faces, nullptr, false);
    } catch (...) {
        return nullptr;
    }
}

// Triangles of nearly equal size, from an icosahedron whose edges are divided evenly.
PGMeshRef pg_mesh_create_geo_sphere(const uint8_t uuid[16], double radius, uint32_t divisions) {
    if (!isFinite(radius) || radius <= 1e-9 || divisions < 1 || divisions > 256) return nullptr;
    try {
        // One corner points up, so the map has clean poles.
        std::vector<PGVec3d> base = {{0, 1, 0}};
        const double low = 1 / std::sqrt(5.0), wide = 2 / std::sqrt(5.0);
        for (int ring : {0, 1}) for (int k = 0; k < 5; ++k) {
            const double turn = kTwoPi * (k + 0.5 * ring) / 5;
            base.push_back({wide * std::sin(turn), ring ? -low : low, wide * std::cos(turn)});
        }
        base.push_back({0, -1, 0});
        std::vector<std::array<int, 3>> triangles;
        for (int k = 0; k < 5; ++k) {
            const int n = (k + 1) % 5;
            triangles.push_back({0, 1 + k, 1 + n});
            triangles.push_back({1 + k, 6 + k, 1 + n});
            triangles.push_back({1 + n, 6 + k, 6 + n});
            triangles.push_back({6 + k, 11, 6 + n});
        }
        std::vector<PGVertexRecord> verts;
        std::map<std::array<std::pair<int, uint32_t>, 3>, uint64_t> made; // by weights of the base corners
        uint64_t nextID = 1;
        auto vertex = [&](const std::array<int, 3>& t, uint32_t a, uint32_t b, uint32_t c) {
            std::array<std::pair<int, uint32_t>, 3> key = {{{a ? t[0] : -1, a}, {b ? t[1] : -1, b}, {c ? t[2] : -1, c}}};
            std::sort(key.begin(), key.end());
            auto [it, fresh] = made.try_emplace(key, 0);
            if (fresh) {
                PGVec3d p{0, 0, 0};
                for (const auto& [i, w] : key) if (w) p = add(p, mul(base[size_t(i)], double(w)));
                it->second = nextID++;
                verts.push_back({it->second, mul(normalize(p), radius), 0.0f});
            }
            return it->second;
        };
        std::vector<std::array<uint64_t, 3>> loops;
        for (const auto& t : triangles) for (uint32_t i = 0; i < divisions; ++i) for (uint32_t j = 0; j <= i; ++j) {
            // Rows run from the first corner. b and c count steps toward the other two.
            auto at = [&](uint32_t row, uint32_t k) { return vertex(t, divisions - row, row - k, k); };
            loops.push_back({at(i, j), at(i + 1, j), at(i + 1, j + 1)});
            if (j < i) loops.push_back({at(i, j), at(i + 1, j + 1), at(i, j + 1)});
        }
        std::vector<FaceSpec> faces;
        for (const auto& loop : loops) {
            FaceSpec face;
            face.id = nextID++;
            face.flags = PG_FACE_SMOOTH;
            face.vertexIDs = {loop[0], loop[1], loop[2]};
            double u[3], high = 0;
            bool pole[3];
            for (int k = 0; k < 3; ++k) {
                const auto& p = verts[loop[size_t(k)] - 1].position;
                pole[k] = std::abs(p.x) + std::abs(p.z) < 1e-9 * radius;
                u[k] = pole[k] ? 0 : std::atan2(p.x, p.z) / kTwoPi;
                if (u[k] < -1e-12) u[k] += 1;
                if (!pole[k]) high = std::max(high, u[k]);
            }
            // Faces across the seam continue past the right edge of the map.
            double sum = 0;
            for (int k = 0; k < 3; ++k) if (!pole[k]) { if (high - u[k] > 0.5) u[k] += 1; sum += u[k]; }
            for (int k = 0; k < 3; ++k) {
                if (pole[k]) u[k] = sum / 2;
                const double y = std::clamp(verts[loop[size_t(k)] - 1].position.y / radius, -1.0, 1.0);
                face.uvs.push_back({float(u[k]), float(std::acos(y) / kPi)});
            }
            faces.push_back(std::move(face));
        }
        return buildMeshFromSpecs(uuid, nextID, verts, faces, nullptr, false);
    } catch (...) {
        return nullptr;
    }
}
