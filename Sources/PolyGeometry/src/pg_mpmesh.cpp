#include "pg_mesh_internal.hpp"
#include <cstring>

using namespace pg;

namespace {

constexpr uint8_t kMagic[4] = {'M', 'P', 'M', 'S'};
constexpr uint32_t kSchemaVersion = 1;
constexpr size_t kHeaderSize = 40;
constexpr size_t kDirEntrySize = 32;

constexpr uint32_t kSecVertices = 1;
constexpr uint32_t kSecEdges    = 2;
constexpr uint32_t kSecFaces    = 3;
constexpr uint32_t kSecCorners  = 4;

constexpr uint32_t kStrideVertex = 36; // u64 id + 3*f64 pos + f32 mask
constexpr uint32_t kStrideEdge   = 28; // u64 id + u64 v0 + u64 v1 + u32 flags
constexpr uint32_t kStrideFace   = 24; // u64 id + u32 start + u32 count + u32 mat + u32 flags
constexpr uint32_t kStrideCorner = 48; // u64 id + u64 vid + u64 eid + 2*f32 uv + 3*f32 n + u32 flags

inline void writeU32(uint8_t* p, uint32_t v) {
    p[0] = static_cast<uint8_t>(v & 0xFFu);
    p[1] = static_cast<uint8_t>((v >> 8) & 0xFFu);
    p[2] = static_cast<uint8_t>((v >> 16) & 0xFFu);
    p[3] = static_cast<uint8_t>((v >> 24) & 0xFFu);
}

inline void writeU64(uint8_t* p, uint64_t v) {
    for (int i = 0; i < 8; ++i) p[i] = static_cast<uint8_t>((v >> (i * 8)) & 0xFFu);
}

inline void writeF32(uint8_t* p, float v) {
    uint32_t bits = 0;
    std::memcpy(&bits, &v, 4);
    writeU32(p, bits);
}

inline void writeF64(uint8_t* p, double v) {
    uint64_t bits = 0;
    std::memcpy(&bits, &v, 8);
    writeU64(p, bits);
}

inline uint32_t readU32(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) |
          (static_cast<uint32_t>(p[1]) << 8) |
          (static_cast<uint32_t>(p[2]) << 16) |
          (static_cast<uint32_t>(p[3]) << 24);
}

inline uint64_t readU64(const uint8_t* p) {
    uint64_t v = 0;
    for (int i = 0; i < 8; ++i) v |= (static_cast<uint64_t>(p[i]) << (i * 8));
    return v;
}

inline float readF32(const uint8_t* p) {
    uint32_t bits = readU32(p);
    float v = 0.0f;
    std::memcpy(&v, &bits, 4);
    return v;
}

inline double readF64(const uint8_t* p) {
    uint64_t bits = readU64(p);
    double v = 0.0;
    std::memcpy(&v, &bits, 8);
    return v;
}

inline size_t align8(size_t n) {
    return (n + 7u) & ~static_cast<size_t>(7u);
}

struct DirEntry {
    uint32_t type;
    uint32_t stride;
    uint64_t offset;
    uint64_t count;
    uint64_t byteSize;
};

} // namespace

PGStatus pg_mesh_encode_mpmesh(PGMeshRef mesh, PGByteBuffer* outBuffer, PGDiagnosticList* outDiagnostics) {
    if (!mesh || !outBuffer) return PG_ERR_INVALID_ARGUMENT;
    outBuffer->data = nullptr;
    outBuffer->size = 0;

    try {
        uint64_t vBytes = static_cast<uint64_t>(mesh->vertices.size()) * kStrideVertex;
        uint64_t eBytes = static_cast<uint64_t>(mesh->edges.size()) * kStrideEdge;
        uint64_t fBytes = static_cast<uint64_t>(mesh->faces.size()) * kStrideFace;
        uint64_t cBytes = static_cast<uint64_t>(mesh->corners.size()) * kStrideCorner;

        constexpr uint32_t sectionCount = 4;
        size_t dirEnd = kHeaderSize + sectionCount * kDirEntrySize;

        size_t offV = align8(dirEnd);
        size_t offE = align8(offV + static_cast<size_t>(vBytes));
        size_t offF = align8(offE + static_cast<size_t>(eBytes));
        size_t offC = align8(offF + static_cast<size_t>(fBytes));
        size_t totalSize = align8(offC + static_cast<size_t>(cBytes));

        uint8_t* buf = static_cast<uint8_t*>(std::calloc(totalSize, 1));
        if (!buf) {
            DiagBuilder db;
            db.add(PG_ERR_OUT_OF_MEMORY, PG_DOMAIN_VERTEX, 0, "Failed to allocate mpmesh output buffer");
            db.flush(outDiagnostics);
            return PG_ERR_OUT_OF_MEMORY;
        }

        // Write header
        std::memcpy(buf + 0, kMagic, 4);
        writeU32(buf + 4, kSchemaVersion);
        std::memcpy(buf + 8, mesh->uuid, 16);
        writeU64(buf + 24, mesh->nextID);
        writeU32(buf + 32, sectionCount);
        writeU32(buf + 36, mesh->readOnlyPreview ? 1u : 0u);

        DirEntry entries[4] = {
            {kSecVertices, kStrideVertex, offV, mesh->vertices.size(), vBytes},
            {kSecEdges,    kStrideEdge,   offE, mesh->edges.size(),    eBytes},
            {kSecFaces,    kStrideFace,   offF, mesh->faces.size(),    fBytes},
            {kSecCorners,  kStrideCorner, offC, mesh->corners.size(),  cBytes}
        };

        for (uint32_t i = 0; i < sectionCount; ++i) {
            uint8_t* d = buf + kHeaderSize + i * kDirEntrySize;
            writeU32(d + 0,  entries[i].type);
            writeU32(d + 4,  entries[i].stride);
            writeU64(d + 8,  entries[i].offset);
            writeU64(d + 16, entries[i].count);
            writeU64(d + 24, entries[i].byteSize);
        }

        // Write vertices
        for (size_t i = 0; i < mesh->vertices.size(); ++i) {
            const auto& v = mesh->vertices[i];
            uint8_t* p = buf + offV + i * kStrideVertex;
            writeU64(p + 0,  v.id);
            writeF64(p + 8,  v.position.x);
            writeF64(p + 16, v.position.y);
            writeF64(p + 24, v.position.z);
            writeF32(p + 32, v.mask);
        }

        // Write edges
        for (size_t i = 0; i < mesh->edges.size(); ++i) {
            const auto& e = mesh->edges[i];
            uint8_t* p = buf + offE + i * kStrideEdge;
            writeU64(p + 0,  e.id);
            writeU64(p + 8,  e.v0);
            writeU64(p + 16, e.v1);
            writeU32(p + 24, e.flags);
        }

        // Write faces
        for (size_t i = 0; i < mesh->faces.size(); ++i) {
            const auto& f = mesh->faces[i];
            uint8_t* p = buf + offF + i * kStrideFace;
            writeU64(p + 0,  f.id);
            writeU32(p + 8,  f.cornerStart);
            writeU32(p + 12, f.cornerCount);
            writeU32(p + 16, f.materialSlot);
            writeU32(p + 20, f.flags);
        }

        // Write corners
        for (size_t i = 0; i < mesh->corners.size(); ++i) {
            const auto& c = mesh->corners[i];
            uint8_t* p = buf + offC + i * kStrideCorner;
            writeU64(p + 0,  c.id);
            writeU64(p + 8,  c.vertexID);
            writeU64(p + 16, c.edgeID);
            writeF32(p + 24, c.uv.x);
            writeF32(p + 28, c.uv.y);
            writeF32(p + 32, c.splitNormal.x);
            writeF32(p + 36, c.splitNormal.y);
            writeF32(p + 40, c.splitNormal.z);
            writeU32(p + 44, c.flags);
        }

        outBuffer->data = buf;
        outBuffer->size = totalSize;
        return PG_OK;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}

PGStatus pg_mesh_decode_mpmesh(
    const uint8_t* data,
    size_t size,
    bool allowReadOnlyFallback,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
) {
    if (!outMesh) return PG_ERR_INVALID_ARGUMENT;
    *outMesh = nullptr;

    DiagBuilder db;
    if (!data || size < kHeaderSize) {
        db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_VERTEX, 0, static_cast<double>(size), static_cast<double>(kHeaderSize),
               "mpmesh buffer truncated before header");
        db.flush(outDiagnostics);
        return PG_ERR_MALFORMED_BINARY;
    }

    try {
        if (std::memcmp(data, kMagic, 4) != 0) {
            db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_VERTEX, 0, "Invalid mpmesh magic header (expected MPMS)");
            db.flush(outDiagnostics);
            return PG_ERR_MALFORMED_BINARY;
        }

        uint32_t version = readU32(data + 4);
        if (version != kSchemaVersion) {
            db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_VERTEX, 0, version, kSchemaVersion, "Unsupported mpmesh schema version");
            db.flush(outDiagnostics);
            return PG_ERR_MALFORMED_BINARY;
        }

        uint8_t uuid[16];
        std::memcpy(uuid, data + 8, 16);
        uint64_t nextID = readU64(data + 24);
        uint32_t sectionCount = readU32(data + 32);
        // uint32_t headerFlags = readU32(data + 36);

        if (sectionCount == 0 || sectionCount > 16) {
            db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_VERTEX, 0, sectionCount, 16, "Invalid mpmesh section count");
            db.flush(outDiagnostics);
            return PG_ERR_MALFORMED_BINARY;
        }

        // Overflow-safe directory bounds check BEFORE allocation
        uint64_t dirBytes = static_cast<uint64_t>(sectionCount) * kDirEntrySize;
        if (dirBytes > size - kHeaderSize) {
            db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_VERTEX, 0, static_cast<double>(kHeaderSize + dirBytes), static_cast<double>(size),
                   "mpmesh section directory exceeds file size");
            db.flush(outDiagnostics);
            return PG_ERR_MALFORMED_BINARY;
        }
        uint64_t dirEnd = kHeaderSize + dirBytes;

        std::vector<DirEntry> sections;
        sections.reserve(sectionCount);
        std::unordered_set<uint32_t> seenTypes;

        for (uint32_t i = 0; i < sectionCount; ++i) {
            const uint8_t* d = data + kHeaderSize + i * kDirEntrySize;
            DirEntry e{};
            e.type     = readU32(d + 0);
            e.stride   = readU32(d + 4);
            e.offset   = readU64(d + 8);
            e.count    = readU64(d + 16);
            e.byteSize = readU64(d + 24);

            if (!seenTypes.insert(e.type).second) {
                db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_VERTEX, e.type, "Duplicate mpmesh section type");
                db.flush(outDiagnostics);
                return PG_ERR_MALFORMED_BINARY;
            }

            uint32_t expectedStride = 0;
            switch (e.type) {
                case kSecVertices: expectedStride = kStrideVertex; break;
                case kSecEdges:    expectedStride = kStrideEdge;   break;
                case kSecFaces:    expectedStride = kStrideFace;   break;
                case kSecCorners:  expectedStride = kStrideCorner; break;
                default:
                    db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_VERTEX, e.type, "Unknown mpmesh section type");
                    db.flush(outDiagnostics);
                    return PG_ERR_MALFORMED_BINARY;
            }

            if (e.stride != expectedStride) {
                db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_VERTEX, e.type, e.stride, expectedStride, "Unexpected mpmesh section stride");
                db.flush(outDiagnostics);
                return PG_ERR_MALFORMED_BINARY;
            }

            // Alignment check (8-byte aligned)
            if ((e.offset & 7ULL) != 0) {
                db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_VERTEX, e.type, static_cast<double>(e.offset), 8.0, "Unaligned mpmesh section offset");
                db.flush(outDiagnostics);
                return PG_ERR_MALFORMED_BINARY;
            }

            // Overflow-safe count * stride == byteSize check
            if (e.stride > 0 && e.count > UINT64_MAX / e.stride) {
                db.add(PG_ERR_OVERFLOW, PG_DOMAIN_VERTEX, e.type, static_cast<double>(e.count), 0.0, "Integer overflow in mpmesh section byteSize");
                db.flush(outDiagnostics);
                return PG_ERR_OVERFLOW;
            }
            if (e.count * e.stride != e.byteSize) {
                db.add(PG_ERR_OVERFLOW, PG_DOMAIN_VERTEX, e.type, static_cast<double>(e.byteSize), static_cast<double>(e.count * e.stride),
                       "mpmesh section byteSize mismatch with count * stride");
                db.flush(outDiagnostics);
                return PG_ERR_OVERFLOW;
            }

            // Bounds check against total buffer size (overflow-safe)
            if (e.offset < dirEnd || e.offset > size || e.byteSize > size - e.offset) {
                db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_VERTEX, e.type, static_cast<double>(e.offset), static_cast<double>(size),
                       "mpmesh section range out of bounds");
                db.flush(outDiagnostics);
                return PG_ERR_MALFORMED_BINARY;
            }

            sections.push_back(e);
        }

        // Check section non-overlap BEFORE allocating!
        for (size_t i = 0; i < sections.size(); ++i) {
            if (sections[i].byteSize == 0) continue;
            uint64_t a0 = sections[i].offset;
            uint64_t a1 = a0 + sections[i].byteSize;
            for (size_t j = i + 1; j < sections.size(); ++j) {
                if (sections[j].byteSize == 0) continue;
                uint64_t b0 = sections[j].offset;
                uint64_t b1 = b0 + sections[j].byteSize;
                if (a0 < b1 && b0 < a1) {
                    db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_VERTEX, sections[j].type,
                           static_cast<double>(b0), static_cast<double>(a1), "Overlapping sections in mpmesh binary");
                    db.flush(outDiagnostics);
                    return PG_ERR_MALFORMED_BINARY;
                }
            }
        }

        // Require all 4 core sections
        if (!seenTypes.count(kSecVertices) || !seenTypes.count(kSecEdges) ||
            !seenTypes.count(kSecFaces) || !seenTypes.count(kSecCorners)) {
            db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_VERTEX, 0, "Missing required section in mpmesh binary");
            db.flush(outDiagnostics);
            return PG_ERR_MALFORMED_BINARY;
        }

        // Safe to allocate now!
        auto* candidate = new PGMeshOpaque();
        std::memcpy(candidate->uuid, uuid, 16);
        candidate->nextID = std::max<uint64_t>(1, nextID);

        for (const auto& s : sections) {
            const uint8_t* base = data + s.offset;
            if (s.type == kSecVertices) {
                candidate->vertices.resize(static_cast<size_t>(s.count));
                for (size_t i = 0; i < s.count; ++i) {
                    const uint8_t* p = base + i * kStrideVertex;
                    candidate->vertices[i] = {
                        readU64(p + 0),
                        {readF64(p + 8), readF64(p + 16), readF64(p + 24)},
                        readF32(p + 32)
                    };
                }
            } else if (s.type == kSecEdges) {
                candidate->edges.resize(static_cast<size_t>(s.count));
                for (size_t i = 0; i < s.count; ++i) {
                    const uint8_t* p = base + i * kStrideEdge;
                    candidate->edges[i] = {
                        readU64(p + 0),
                        readU64(p + 8),
                        readU64(p + 16),
                        readU32(p + 24)
                    };
                }
            } else if (s.type == kSecFaces) {
                candidate->faces.resize(static_cast<size_t>(s.count));
                for (size_t i = 0; i < s.count; ++i) {
                    const uint8_t* p = base + i * kStrideFace;
                    candidate->faces[i] = {
                        readU64(p + 0),
                        readU32(p + 8),
                        readU32(p + 12),
                        readU32(p + 16),
                        readU32(p + 20)
                    };
                }
            } else if (s.type == kSecCorners) {
                candidate->corners.resize(static_cast<size_t>(s.count), PGCornerRecord{});
                for (size_t i = 0; i < s.count; ++i) {
                    const uint8_t* p = base + i * kStrideCorner;
                    candidate->corners[i] = {
                        readU64(p + 0),
                        readU64(p + 8),
                        readU64(p + 16),
                        {readF32(p + 24), readF32(p + 28)},
                        {readF32(p + 32), readF32(p + 36), readF32(p + 40)},
                        readU32(p + 44)
                    };
                }
            }
        }

        candidate->rebuildTopology();
        PGStatus st = pg_mesh_validate(candidate, outDiagnostics);
        if (st == PG_OK) {
            *outMesh = candidate;
            return PG_OK;
        }

        if (allowReadOnlyFallback && st == PG_ERR_NON_MANIFOLD && !candidate->faces.empty()) {
            bool allFinite = true;
            for (const auto& v : candidate->vertices) {
                if (!isFinite(v.position)) { allFinite = false; break; }
            }
            if (allFinite) {
                candidate->readOnlyPreview = true;
                *outMesh = candidate;
                return PG_ERR_NON_MANIFOLD;
            }
        }

        pg_mesh_release(candidate);
        *outMesh = nullptr;
        return st;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
