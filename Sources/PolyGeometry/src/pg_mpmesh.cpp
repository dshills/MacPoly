#include "pg_mesh_internal.hpp"
#include <cstring>

using namespace pg;

namespace {

constexpr uint8_t kMagic[4] = {'M', 'P', 'M', 'S'};
constexpr uint32_t kSchemaVersion = 3;
constexpr uint32_t kSecSplits = 6;
constexpr uint32_t kStrideSplit = 96;
constexpr uint32_t kSecLayers = 5;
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

// A v2 file adds one dense little-endian byte section. The active map
// remains inside the v1 corner records, avoiding duplicate UV storage.
size_t layerByteCount(const PGMeshLayers& layers, size_t corners) {
    size_t n = 32;
    for (const auto* list : {&layers.uv, &layers.color}) {
        for (const auto& map : list->maps) {
            n += 8 + map.name.size();
            if (map.data) n += corners * (list == &layers.uv ? 9 : 16);
        }
    }
    return n;
}

void encodeLayers(uint8_t* p, const PGMeshLayers& layers, size_t corners) {
    auto u32 = [&](uint32_t x) { writeU32(p, x); p += 4; };
    auto f32 = [&](float x) { writeF32(p, x); p += 4; };
    for (const auto* list : {&layers.uv, &layers.color}) {
        u32(static_cast<uint32_t>(list->maps.size()));
        u32(list->next); u32(list->active); u32(list->render);
        for (const auto& map : list->maps) {
            u32(map.id); u32(static_cast<uint32_t>(map.name.size()));
            std::memcpy(p, map.name.data(), map.name.size());
            p += map.name.size();
            if (!map.data) continue;
            if (list == &layers.uv) {
                for (size_t i = 0; i < corners; ++i) {
                    f32(map.data->uv[i].x); f32(map.data->uv[i].y);
                    *p++ = map.data->flags[i];
                }
            } else {
                for (const auto& c : map.data->color) {
                    f32(c.x); f32(c.y); f32(c.z); f32(c.w);
                }
            }
        }
    }
}

bool decodeLayers(const uint8_t* p, size_t size, PGMeshOpaque& mesh) {
    if (size > kPGMapBytes + 4096) return false;
    const uint8_t* end = p + size;
    auto left = [&] { return static_cast<size_t>(end - p); };
    auto u32 = [&] { auto v = readU32(p); p += 4; return v; };
    auto f32 = [&] { auto v = readF32(p); p += 4; return v; };
    auto layers = std::make_shared<PGMeshLayers>();
    const size_t n = mesh.corners.size();
    for (auto* list : {&layers->uv, &layers->color}) {
        if (left() < 16) return false;
        const bool color = list == &layers->color;
        const uint32_t count = u32();
        if (count > kPGMaxLayerCount || (!color && count == 0)) return false;
        list->maps.clear();
        list->maps.resize(count);
        if (!layers->withinBudget(n)) return false;
        list->next = u32(); list->active = u32(); list->render = u32();
        for (auto& map : list->maps) {
            if (left() < 8) return false;
            map.id = u32();
            const uint32_t length = u32();
            if (!length || length > 127 || length > left()) return false;
            map.name.assign(reinterpret_cast<const char*>(p), length);
            p += length;
            if (!color && map.id == list->active) continue;
            if (n > left() / (color ? 16 : 9)) return false;
            auto values = std::make_shared<PGMapSample>();
            if (color) {
                values->color.resize(n);
                for (auto& c : values->color) {
                    c = {f32(),f32(),f32(),f32()};
                    if (!std::isfinite(c.x) || !std::isfinite(c.y) || !std::isfinite(c.z) || !std::isfinite(c.w))
                        return false;
                }
            } else {
                values->uv.resize(n);
                values->flags.resize(n);
                for (size_t i = 0; i < n; ++i) {
                    values->uv[i] = {f32(),f32()};
                    values->flags[i] = *p++;
                    if (!isFinite(values->uv[i]) || (values->flags[i] & ~kPGMapFlags)) return false;
                }
            }
            map.data = std::move(values);
        }
    }
    if (p != end || !layers->valid(n)) return false;
    mesh.layers = std::move(layers);
    return true;
}

} // namespace

bool pg_mesh_has_quad_splits(PGMeshRef mesh) {
    return mesh && mesh->quadSplits && !mesh->quadSplits->empty();
}

PGStatus pg_mesh_encode_mpmesh(PGMeshRef mesh, PGByteBuffer* outBuffer, PGDiagnosticList* outDiagnostics) {
    if (!mesh || !outBuffer) return PG_ERR_INVALID_ARGUMENT;
    outBuffer->data = nullptr;
    outBuffer->size = 0;

    try {
        uint64_t vBytes = static_cast<uint64_t>(mesh->vertices.size()) * kStrideVertex;
        uint64_t eBytes = static_cast<uint64_t>(mesh->edges.size()) * kStrideEdge;
        uint64_t fBytes = static_cast<uint64_t>(mesh->faces.size()) * kStrideFace;
        uint64_t cBytes = static_cast<uint64_t>(mesh->corners.size()) * kStrideCorner;

        if (mesh->layers && !mesh->layers->valid(mesh->corners.size())) return PG_ERR_TOPOLOGY_INVARIANT;
        const size_t layerBytes = mesh->layers ? layerByteCount(*mesh->layers, mesh->corners.size()) : 0;
        const size_t splitCount = pg_mesh_has_quad_splits(mesh) ? mesh->quadSplits->size() : 0;
        const uint32_t sectionCount = 4 + bool(mesh->layers) + bool(splitCount);
        size_t dirEnd = kHeaderSize + sectionCount * kDirEntrySize;

        size_t offV = align8(dirEnd);
        size_t offE = align8(offV + static_cast<size_t>(vBytes));
        size_t offF = align8(offE + static_cast<size_t>(eBytes));
        size_t offC = align8(offF + static_cast<size_t>(fBytes));
        size_t offLayers = align8(offC + static_cast<size_t>(cBytes));
        if (offLayers > SIZE_MAX - layerBytes - 7) return PG_ERR_OVERFLOW;
        const size_t offSplits = align8(offLayers + layerBytes);
        if (splitCount > (SIZE_MAX - offSplits) / kStrideSplit) return PG_ERR_OVERFLOW;
        const size_t totalSize = offSplits + kStrideSplit * splitCount;

        uint8_t* buf = static_cast<uint8_t*>(std::calloc(totalSize, 1));
        if (!buf) {
            DiagBuilder db;
            db.add(PG_ERR_OUT_OF_MEMORY, PG_DOMAIN_VERTEX, 0, "Failed to allocate mpmesh output buffer");
            db.flush(outDiagnostics);
            return PG_ERR_OUT_OF_MEMORY;
        }

        // Write header
        std::memcpy(buf + 0, kMagic, 4);
        writeU32(buf + 4, splitCount ? kSchemaVersion : (mesh->layers ? 2 : 1));
        std::memcpy(buf + 8, mesh->uuid, 16);
        writeU64(buf + 24, mesh->nextID);
        writeU32(buf + 32, sectionCount);
        writeU32(buf + 36, mesh->readOnlyPreview ? 1u : 0u);

        DirEntry entries[6] = {
            {kSecVertices, kStrideVertex, offV, mesh->vertices.size(), vBytes},
            {kSecEdges,    kStrideEdge,   offE, mesh->edges.size(),    eBytes},
            {kSecFaces,    kStrideFace,   offF, mesh->faces.size(),    fBytes},
            {kSecCorners,  kStrideCorner, offC, mesh->corners.size(),  cBytes},
            {kSecLayers, 1, offLayers, layerBytes, layerBytes},
            {kSecSplits, kStrideSplit, offSplits, splitCount, kStrideSplit * splitCount}
        };
        if (!mesh->layers) entries[4] = entries[5];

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

        if (mesh->layers) encodeLayers(buf + offLayers, *mesh->layers, mesh->corners.size());
        outBuffer->data = buf;
        if (splitCount) {
            auto* cursor = buf + offSplits;
            for (const auto& split : *mesh->quadSplits) {
                for (auto word : std::bit_cast<PGQuadSplit::Words>(split)) {
                    writeU64(cursor, word);
                    cursor += 8;
                }
            }
        }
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
        if (version < 1 || version > kSchemaVersion) {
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
                case kSecLayers:   expectedStride = 1; break;
                case kSecSplits:   expectedStride = kStrideSplit; break;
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
            !seenTypes.count(kSecFaces) || !seenTypes.count(kSecCorners) ||
            (version < 3 && bool(seenTypes.count(kSecLayers)) != (version == 2)) ||
            bool(seenTypes.count(kSecSplits)) != (version == 3)) {
            db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_VERTEX, 0, "Missing required section in mpmesh binary");
            db.flush(outDiagnostics);
            return PG_ERR_MALFORMED_BINARY;
        }

        // Safe to allocate now!
        auto owned = std::make_unique<PGMeshOpaque>();
        auto* candidate = owned.get();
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
                    if (!validEdgeWeights(readU32(p + 24))) {
                        db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_EDGE, i, "Invalid edge crease weight");
                        db.flush(outDiagnostics);
                        return PG_ERR_MALFORMED_BINARY;
                    }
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

        for (const auto& section : sections) {
            if (section.type == kSecLayers && !decodeLayers(data + section.offset, section.byteSize, *candidate)) {
                db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_CORNER, 0, "Invalid mesh attributes or layer size");
                db.flush(outDiagnostics);
                return PG_ERR_MALFORMED_BINARY;
            }
        }
        candidate->rebuildTopology();
        PGStatus st = pg_mesh_validate(candidate, outDiagnostics);
        if (st == PG_OK) {
            for (const auto& section : sections) {
                if (section.type != kSecSplits) continue;
                PGQuadSplits splits;
                if (section.count <= UINT32_MAX && section.count <= candidate->faces.size() / 2) {
                    splits.reserve(section.count);
                    const auto* cursor = data + section.offset;
                    for (uint64_t i = 0; i < section.count; ++i) {
                        PGQuadSplit::Words words;
                        for (auto& word : words) {
                            word = readU64(cursor);
                            cursor += 8;
                        }
                        splits.push_back(std::bit_cast<PGQuadSplit>(words));
                    }
                }
                if (!candidate->validSplitHistory(splits)) {
                    db.add(PG_ERR_MALFORMED_BINARY, PG_DOMAIN_FACE, 0, "Invalid transform split history");
                    db.flush(outDiagnostics);
                    return PG_ERR_MALFORMED_BINARY;
                }
                candidate->quadSplits = std::make_shared<const PGQuadHistory>(std::move(splits));
            }
            *outMesh = owned.release();
            return PG_OK;
        }

        if (version < 3 && allowReadOnlyFallback && st == PG_ERR_NON_MANIFOLD && !candidate->faces.empty()) {
            bool allFinite = true;
            for (const auto& v : candidate->vertices) {
                if (!isFinite(v.position)) { allFinite = false; break; }
            }
            if (allFinite) {
                candidate->readOnlyPreview = true;
                *outMesh = owned.release();
                return PG_ERR_NON_MANIFOLD;
            }
        }

        *outMesh = nullptr;
        return st;
    } catch (const std::exception& e) {
        return handleStdException(e, outDiagnostics);
    } catch (...) {
        return handleUnknownException(outDiagnostics);
    }
}
