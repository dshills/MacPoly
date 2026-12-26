#include "pg_mesh_internal.hpp"
#include <cmath>

using namespace pg;

PGMeshRef pg_mesh_create_empty(const uint8_t uuid[16]) {
    try {
        auto* m = new PGMeshOpaque();
        if (uuid) std::memcpy(m->uuid, uuid, 16);
        m->rebuildTopology();
        return m;
    } catch (...) {
        return nullptr;
    }
}

PGMeshRef pg_mesh_create_plane(const uint8_t uuid[16], double width, double depth, uint32_t segX, uint32_t segZ) {
    if (!isFinite(width) || !isFinite(depth) || width <= 1e-9 || depth <= 1e-9 || segX == 0 || segZ == 0) {
        return nullptr;
    }
    try {
        std::vector<PGVertexRecord> verts;
        verts.reserve(static_cast<size_t>(segX + 1) * (segZ + 1));
        uint64_t nextID = 1;
        for (uint32_t iz = 0; iz <= segZ; ++iz) {
            double vz = -0.5 * depth + depth * (static_cast<double>(iz) / segZ);
            for (uint32_t ix = 0; ix <= segX; ++ix) {
                double vx = -0.5 * width + width * (static_cast<double>(ix) / segX);
                verts.push_back({nextID++, {vx, 0.0, vz}, 0.0f});
            }
        }
        auto vID = [&](uint32_t ix, uint32_t iz) {
            return verts[static_cast<size_t>(iz) * (segX + 1) + ix].id;
        };

        std::vector<FaceSpec> faces;
        faces.reserve(static_cast<size_t>(segX) * segZ);
        for (uint32_t iz = 0; iz < segZ; ++iz) {
            float v0 = static_cast<float>(iz) / static_cast<float>(segZ);
            float v1 = static_cast<float>(iz + 1) / static_cast<float>(segZ);
            for (uint32_t ix = 0; ix < segX; ++ix) {
                float u0 = static_cast<float>(ix) / static_cast<float>(segX);
                float u1 = static_cast<float>(ix + 1) / static_cast<float>(segX);
                FaceSpec fs;
                fs.id = nextID++;
                // CCW for +Y normal: (x0,z0), (x0,z1), (x1,z1), (x1,z0)
                fs.vertexIDs = {vID(ix, iz), vID(ix, iz + 1), vID(ix + 1, iz + 1), vID(ix + 1, iz)};
                fs.uvs = {{u0, v0}, {u0, v1}, {u1, v1}, {u1, v0}};
                faces.push_back(std::move(fs));
            }
        }
        return buildMeshFromSpecs(uuid, nextID, verts, faces, nullptr, false);
    } catch (...) {
        return nullptr;
    }
}

PGMeshRef pg_mesh_create_cube(const uint8_t uuid[16], double sizeX, double sizeY, double sizeZ) {
    if (!isFinite(sizeX) || !isFinite(sizeY) || !isFinite(sizeZ) ||
        sizeX <= 1e-9 || sizeY <= 1e-9 || sizeZ <= 1e-9) {
        return nullptr;
    }
    try {
        double hx = 0.5 * sizeX, hy = 0.5 * sizeY, hz = 0.5 * sizeZ;
        uint64_t nextID = 1;
        std::vector<PGVertexRecord> verts = {
            {nextID++, {-hx, -hy, -hz}, 0.0f}, // 0
            {nextID++, {+hx, -hy, -hz}, 0.0f}, // 1
            {nextID++, {+hx, +hy, -hz}, 0.0f}, // 2
            {nextID++, {-hx, +hy, -hz}, 0.0f}, // 3
            {nextID++, {-hx, -hy, +hz}, 0.0f}, // 4
            {nextID++, {+hx, -hy, +hz}, 0.0f}, // 5
            {nextID++, {+hx, +hy, +hz}, 0.0f}, // 6
            {nextID++, {-hx, +hy, +hz}, 0.0f}, // 7
        };

        // 6 outward CCW faces with clean (0,0) top-left UVs
        const uint32_t quads[6][4] = {
            {4, 5, 6, 7}, // +Z front
            {1, 0, 3, 2}, // -Z back
            {5, 1, 2, 6}, // +X right
            {0, 4, 7, 3}, // -X left
            {7, 6, 2, 3}, // +Y top
            {0, 1, 5, 4}, // -Y bottom
        };
        const PGVec2f quadUVs[4] = {{0.0f, 1.0f}, {1.0f, 1.0f}, {1.0f, 0.0f}, {0.0f, 0.0f}};

        std::vector<FaceSpec> faces;
        faces.reserve(6);
        for (int f = 0; f < 6; ++f) {
            FaceSpec fs;
            fs.id = nextID++;
            for (int k = 0; k < 4; ++k) {
                fs.vertexIDs.push_back(verts[quads[f][k]].id);
                fs.uvs.push_back(quadUVs[k]);
            }
            faces.push_back(std::move(fs));
        }
        return buildMeshFromSpecs(uuid, nextID, verts, faces, nullptr, false);
    } catch (...) {
        return nullptr;
    }
}

// On Apple silicon the optimized sincos pair can differ from scalar sin/cos
// by one ULP. Keep sphere vertices and downstream sculpt hashes reproducible.
#if __has_cpp_attribute(clang::no_builtin)
[[clang::no_builtin("sin", "cos")]]
#endif
PGMeshRef pg_mesh_create_uv_sphere(const uint8_t uuid[16], double radius, uint32_t segments, uint32_t rings) {
    if (!isFinite(radius) || radius <= 1e-9 || segments < 3 || rings < 2) {
        return nullptr;
    }
    try {
        uint64_t nextID = 1;
        std::vector<PGVertexRecord> verts;
        verts.reserve(2 + static_cast<size_t>(rings - 1) * segments);

        uint64_t topPoleID = nextID++;
        verts.push_back({topPoleID, {0.0, radius, 0.0}, 0.0f});

        std::vector<std::vector<uint64_t>> ringVerts(rings - 1, std::vector<uint64_t>(segments));
        for (uint32_t r = 1; r < rings; ++r) {
            double phi = kPi * static_cast<double>(r) / static_cast<double>(rings);
            double sinP = std::sin(phi);
            double cosP = std::cos(phi);
            for (uint32_t s = 0; s < segments; ++s) {
                double theta = kTwoPi * static_cast<double>(s) / static_cast<double>(segments);
                double x = radius * sinP * std::sin(theta);
                double y = radius * cosP;
                double z = radius * sinP * std::cos(theta);
                uint64_t id = nextID++;
                ringVerts[r - 1][s] = id;
                verts.push_back({id, {x, y, z}, 0.0f});
            }
        }

        uint64_t botPoleID = nextID++;
        verts.push_back({botPoleID, {0.0, -radius, 0.0}, 0.0f});

        std::vector<FaceSpec> faces;
        // Top cap triangles
        float vRing1 = 1.0f / static_cast<float>(rings);
        for (uint32_t s = 0; s < segments; ++s) {
            uint32_t s1 = (s + 1) % segments;
            float u0 = static_cast<float>(s) / static_cast<float>(segments);
            float u1 = static_cast<float>(s + 1) / static_cast<float>(segments);
            float uMid = 0.5f * (u0 + u1);
            FaceSpec fs;
            fs.id = nextID++;
            fs.flags = PG_FACE_SMOOTH;
            fs.vertexIDs = {topPoleID, ringVerts[0][s], ringVerts[0][s1]};
            fs.uvs = {{uMid, 0.0f}, {u0, vRing1}, {u1, vRing1}};
            faces.push_back(std::move(fs));
        }

        // Middle quads
        for (uint32_t r = 0; r + 1 < rings - 1; ++r) {
            float v0 = static_cast<float>(r + 1) / static_cast<float>(rings);
            float v1 = static_cast<float>(r + 2) / static_cast<float>(rings);
            for (uint32_t s = 0; s < segments; ++s) {
                uint32_t s1 = (s + 1) % segments;
                float u0 = static_cast<float>(s) / static_cast<float>(segments);
                float u1 = static_cast<float>(s + 1) / static_cast<float>(segments);
                FaceSpec fs;
                fs.id = nextID++;
                fs.flags = PG_FACE_SMOOTH;
                fs.vertexIDs = {ringVerts[r][s], ringVerts[r + 1][s], ringVerts[r + 1][s1], ringVerts[r][s1]};
                fs.uvs = {{u0, v0}, {u0, v1}, {u1, v1}, {u1, v0}};
                faces.push_back(std::move(fs));
            }
        }

        // Bottom cap triangles
        uint32_t lastR = rings - 2;
        float vLast = static_cast<float>(rings - 1) / static_cast<float>(rings);
        for (uint32_t s = 0; s < segments; ++s) {
            uint32_t s1 = (s + 1) % segments;
            float u0 = static_cast<float>(s) / static_cast<float>(segments);
            float u1 = static_cast<float>(s + 1) / static_cast<float>(segments);
            float uMid = 0.5f * (u0 + u1);
            FaceSpec fs;
            fs.id = nextID++;
            fs.flags = PG_FACE_SMOOTH;
            fs.vertexIDs = {ringVerts[lastR][s], botPoleID, ringVerts[lastR][s1]};
            fs.uvs = {{u0, vLast}, {uMid, 1.0f}, {u1, vLast}};
            faces.push_back(std::move(fs));
        }

        return buildMeshFromSpecs(uuid, nextID, verts, faces, nullptr, false);
    } catch (...) {
        return nullptr;
    }
}

PGMeshRef pg_mesh_create_cylinder(const uint8_t uuid[16], double radius, double height, uint32_t segments, bool capEnds) {
    if (!isFinite(radius) || !isFinite(height) || radius <= 1e-9 || height <= 1e-9 || segments < 3) {
        return nullptr;
    }
    return pg_mesh_create_cone(uuid, radius, radius, height, segments, capEnds);
}

PGMeshRef pg_mesh_create_cone(const uint8_t uuid[16], double radiusBottom, double radiusTop, double height, uint32_t segments, bool capEnds) {
    if (!isFinite(radiusBottom) || !isFinite(radiusTop) || !isFinite(height) ||
        height <= 1e-9 || radiusBottom < 0.0 || radiusTop < 0.0 ||
        (radiusBottom <= 1e-9 && radiusTop <= 1e-9) || segments < 3) {
        return nullptr;
    }
    try {
        double hy = 0.5 * height;
        uint64_t nextID = 1;
        std::vector<PGVertexRecord> verts;
        std::vector<FaceSpec> faces;

        bool hasTop = radiusTop > 1e-9;
        bool hasBot = radiusBottom > 1e-9;

        std::vector<uint64_t> topRing, botRing;
        uint64_t topApex = 0, botApex = 0;

        if (hasTop) {
            topRing.resize(segments);
            for (uint32_t s = 0; s < segments; ++s) {
                double theta = kTwoPi * static_cast<double>(s) / static_cast<double>(segments);
                uint64_t id = nextID++;
                topRing[s] = id;
                verts.push_back({id, {radiusTop * std::sin(theta), hy, radiusTop * std::cos(theta)}, 0.0f});
            }
        } else {
            topApex = nextID++;
            verts.push_back({topApex, {0.0, hy, 0.0}, 0.0f});
        }

        if (hasBot) {
            botRing.resize(segments);
            for (uint32_t s = 0; s < segments; ++s) {
                double theta = kTwoPi * static_cast<double>(s) / static_cast<double>(segments);
                uint64_t id = nextID++;
                botRing[s] = id;
                verts.push_back({id, {radiusBottom * std::sin(theta), -hy, radiusBottom * std::cos(theta)}, 0.0f});
            }
        } else {
            botApex = nextID++;
            verts.push_back({botApex, {0.0, -hy, 0.0}, 0.0f});
        }

        // Side faces
        for (uint32_t s = 0; s < segments; ++s) {
            uint32_t s1 = (s + 1) % segments;
            float u0 = static_cast<float>(s) / static_cast<float>(segments);
            float u1 = static_cast<float>(s + 1) / static_cast<float>(segments);
            FaceSpec fs;
            fs.id = nextID++;
            fs.flags = PG_FACE_SMOOTH;
            if (hasTop && hasBot) {
                fs.vertexIDs = {topRing[s], botRing[s], botRing[s1], topRing[s1]};
                fs.uvs = {{u0, 0.0f}, {u0, 1.0f}, {u1, 1.0f}, {u1, 0.0f}};
            } else if (!hasTop && hasBot) {
                fs.vertexIDs = {topApex, botRing[s], botRing[s1]};
                fs.uvs = {{0.5f * (u0 + u1), 0.0f}, {u0, 1.0f}, {u1, 1.0f}};
            } else {
                fs.vertexIDs = {topRing[s], botApex, topRing[s1]};
                fs.uvs = {{u0, 0.0f}, {0.5f * (u0 + u1), 1.0f}, {u1, 0.0f}};
            }
            faces.push_back(std::move(fs));
        }

        if (capEnds) {
            if (hasTop) {
                FaceSpec topCap;
                topCap.id = nextID++;
                topCap.flags = 0; // flat cap
                for (uint32_t s = 0; s < segments; ++s) {
                    double theta = kTwoPi * static_cast<double>(s) / static_cast<double>(segments);
                    topCap.vertexIDs.push_back(topRing[s]);
                    topCap.uvs.push_back({
                        static_cast<float>(0.5 + 0.5 * std::sin(theta)),
                        static_cast<float>(0.5 + 0.5 * std::cos(theta))
                    });
                }
                faces.push_back(std::move(topCap));
            }
            if (hasBot) {
                FaceSpec botCap;
                botCap.id = nextID++;
                botCap.flags = 0; // flat cap
                for (uint32_t k = 0; k < segments; ++k) {
                    uint32_t s = segments - 1 - k;
                    double theta = kTwoPi * static_cast<double>(s) / static_cast<double>(segments);
                    botCap.vertexIDs.push_back(botRing[s]);
                    botCap.uvs.push_back({
                        static_cast<float>(0.5 + 0.5 * std::sin(theta)),
                        static_cast<float>(0.5 - 0.5 * std::cos(theta))
                    });
                }
                faces.push_back(std::move(botCap));
            }
        }

        return buildMeshFromSpecs(uuid, nextID, verts, faces, nullptr, false);
    } catch (...) {
        return nullptr;
    }
}

PGMeshRef pg_mesh_create_torus(
    const uint8_t uuid[16],
    double majorRadius,
    double minorRadius,
    uint32_t majorSegments,
    uint32_t minorSegments
) {
    if (!isFinite(majorRadius) || !isFinite(minorRadius) ||
        minorRadius <= 1e-9 || majorRadius <= minorRadius + 1e-9 ||
        majorSegments < 3 || minorSegments < 3) {
        return nullptr;
    }
    try {
        uint64_t nextID = 1;
        std::vector<PGVertexRecord> verts;
        verts.reserve(static_cast<size_t>(majorSegments) * minorSegments);

        std::vector<std::vector<uint64_t>> grid(majorSegments, std::vector<uint64_t>(minorSegments));
        for (uint32_t i = 0; i < majorSegments; ++i) {
            double theta = kTwoPi * static_cast<double>(i) / static_cast<double>(majorSegments);
            double sinT = std::sin(theta), cosT = std::cos(theta);
            for (uint32_t j = 0; j < minorSegments; ++j) {
                double phi = kTwoPi * static_cast<double>(j) / static_cast<double>(minorSegments);
                double r = majorRadius + minorRadius * std::cos(phi);
                double x = r * sinT;
                double y = minorRadius * std::sin(phi);
                double z = r * cosT;
                uint64_t id = nextID++;
                grid[i][j] = id;
                verts.push_back({id, {x, y, z}, 0.0f});
            }
        }

        std::vector<FaceSpec> faces;
        faces.reserve(static_cast<size_t>(majorSegments) * minorSegments);
        for (uint32_t i = 0; i < majorSegments; ++i) {
            uint32_t i1 = (i + 1) % majorSegments;
            float u0 = static_cast<float>(i) / static_cast<float>(majorSegments);
            float u1 = static_cast<float>(i + 1) / static_cast<float>(majorSegments);
            for (uint32_t j = 0; j < minorSegments; ++j) {
                uint32_t j1 = (j + 1) % minorSegments;
                float v0 = 1.0f - static_cast<float>(j) / static_cast<float>(minorSegments);
                float v1 = 1.0f - static_cast<float>(j + 1) / static_cast<float>(minorSegments);
                FaceSpec fs;
                fs.id = nextID++;
                fs.flags = PG_FACE_SMOOTH;
                // Outward CCW: (i,j), (i+1,j), (i+1,j+1), (i,j+1)
                fs.vertexIDs = {grid[i][j], grid[i1][j], grid[i1][j1], grid[i][j1]};
                fs.uvs = {{u0, v0}, {u1, v0}, {u1, v1}, {u0, v1}};
                faces.push_back(std::move(fs));
            }
        }

        return buildMeshFromSpecs(uuid, nextID, verts, faces, nullptr, false);
    } catch (...) {
        return nullptr;
    }
}

PGMeshRef pg_mesh_create_sinusoid_grid(
    const uint8_t uuid[16],
    uint32_t quadsX,
    uint32_t quadsZ,
    double sizeX,
    double sizeZ,
    double amplitude,
    uint32_t seed
) {
    if (!isFinite(sizeX) || !isFinite(sizeZ) || !isFinite(amplitude) ||
        quadsX == 0 || quadsZ == 0 || sizeX <= 1e-9 || sizeZ <= 1e-9) {
        return nullptr;
    }
    try {
        // Fast direct construction for large grids (up to 250k+ triangles)
        auto* m = new PGMeshOpaque();
        if (uuid) std::memcpy(m->uuid, uuid, 16);

        uint64_t nx = static_cast<uint64_t>(quadsX) + 1;
        uint64_t nz = static_cast<uint64_t>(quadsZ) + 1;
        uint64_t vCount = nx * nz;
        uint64_t fCount = static_cast<uint64_t>(quadsX) * quadsZ * 2;
        uint64_t eCount = static_cast<uint64_t>(quadsX) * nz + nx * quadsZ + static_cast<uint64_t>(quadsX) * quadsZ;

        m->vertices.reserve(static_cast<size_t>(vCount));
        m->edges.reserve(static_cast<size_t>(eCount));
        m->faces.reserve(static_cast<size_t>(fCount));
        m->corners.reserve(static_cast<size_t>(fCount * 3));

        // Deterministic phase offsets derived from seed
        double phaseX = static_cast<double>(seed % 360) * (kPi / 180.0);
        double phaseZ = static_cast<double>((seed * 2654435761u) % 360) * (kPi / 180.0);
        double freqX = kTwoPi * 3.0 / sizeX;
        double freqZ = kTwoPi * 2.0 / sizeZ;

        for (uint32_t iz = 0; iz <= quadsZ; ++iz) {
            double z = -0.5 * sizeZ + sizeZ * (static_cast<double>(iz) / quadsZ);
            for (uint32_t ix = 0; ix <= quadsX; ++ix) {
                double x = -0.5 * sizeX + sizeX * (static_cast<double>(ix) / quadsX);
                double y = amplitude * (0.6 * std::sin(x * freqX + phaseX) * std::cos(z * freqZ + phaseZ)
                                      + 0.4 * std::sin((x + z) * freqX * 0.5 + phaseZ));
                m->vertices.push_back({m->allocID(), {x, y, z}, 0.0f});
            }
        }

        auto vID = [&](uint32_t ix, uint32_t iz) -> uint64_t {
            return m->vertices[static_cast<size_t>(iz) * nx + ix].id;
        };

        // Pre-allocate horizontal, vertical, and diagonal edges directly in O(N)
        std::vector<uint64_t> hEdge(static_cast<size_t>(quadsX) * nz);
        for (uint32_t iz = 0; iz <= quadsZ; ++iz) {
            for (uint32_t ix = 0; ix < quadsX; ++ix) {
                uint64_t eid = m->allocID();
                hEdge[static_cast<size_t>(iz) * quadsX + ix] = eid;
                m->edges.push_back({eid, vID(ix, iz), vID(ix + 1, iz), PG_EDGE_NONE});
            }
        }

        std::vector<uint64_t> vEdge(static_cast<size_t>(nx) * quadsZ);
        for (uint32_t iz = 0; iz < quadsZ; ++iz) {
            for (uint32_t ix = 0; ix <= quadsX; ++ix) {
                uint64_t eid = m->allocID();
                vEdge[static_cast<size_t>(iz) * nx + ix] = eid;
                m->edges.push_back({eid, vID(ix, iz), vID(ix, iz + 1), PG_EDGE_NONE});
            }
        }

        std::vector<uint64_t> dEdge(static_cast<size_t>(quadsX) * quadsZ);
        for (uint32_t iz = 0; iz < quadsZ; ++iz) {
            for (uint32_t ix = 0; ix < quadsX; ++ix) {
                uint64_t eid = m->allocID();
                dEdge[static_cast<size_t>(iz) * quadsX + ix] = eid;
                m->edges.push_back({eid, vID(ix, iz), vID(ix + 1, iz + 1), PG_EDGE_NONE});
            }
        }

        // Emit 2 CCW (+Y) triangles per quad:
        // Tri 0: (ix, iz) -> (ix, iz+1) -> (ix+1, iz+1)
        // Tri 1: (ix, iz) -> (ix+1, iz+1) -> (ix+1, iz)
        for (uint32_t iz = 0; iz < quadsZ; ++iz) {
            float v0 = static_cast<float>(iz) / static_cast<float>(quadsZ);
            float v1 = static_cast<float>(iz + 1) / static_cast<float>(quadsZ);
            for (uint32_t ix = 0; ix < quadsX; ++ix) {
                float u0 = static_cast<float>(ix) / static_cast<float>(quadsX);
                float u1 = static_cast<float>(ix + 1) / static_cast<float>(quadsX);

                uint64_t v00 = vID(ix, iz);
                uint64_t v01 = vID(ix, iz + 1);
                uint64_t v11 = vID(ix + 1, iz + 1);
                uint64_t v10 = vID(ix + 1, iz);

                uint64_t eTop   = hEdge[static_cast<size_t>(iz) * quadsX + ix];
                uint64_t eBot   = hEdge[static_cast<size_t>(iz + 1) * quadsX + ix];
                uint64_t eLeft  = vEdge[static_cast<size_t>(iz) * nx + ix];
                uint64_t eRight = vEdge[static_cast<size_t>(iz) * nx + (ix + 1)];
                uint64_t eDiag  = dEdge[static_cast<size_t>(iz) * quadsX + ix];

                // Tri 0
                uint32_t cStart0 = static_cast<uint32_t>(m->corners.size());
                m->corners.push_back({m->allocID(), v00, eLeft, {u0, v0}, {0,0,0}, PG_CORNER_NONE});
                m->corners.push_back({m->allocID(), v01, eBot,  {u0, v1}, {0,0,0}, PG_CORNER_NONE});
                m->corners.push_back({m->allocID(), v11, eDiag, {u1, v1}, {0,0,0}, PG_CORNER_NONE});
                m->faces.push_back({m->allocID(), cStart0, 3, 0, PG_FACE_SMOOTH});

                // Tri 1
                uint32_t cStart1 = static_cast<uint32_t>(m->corners.size());
                m->corners.push_back({m->allocID(), v00, eDiag,  {u0, v0}, {0,0,0}, PG_CORNER_NONE});
                m->corners.push_back({m->allocID(), v11, eRight, {u1, v1}, {0,0,0}, PG_CORNER_NONE});
                m->corners.push_back({m->allocID(), v10, eTop,   {u1, v0}, {0,0,0}, PG_CORNER_NONE});
                m->faces.push_back({m->allocID(), cStart1, 3, 0, PG_FACE_SMOOTH});
            }
        }

        m->rebuildTopology();
        return m;
    } catch (...) {
        return nullptr;
    }
}
