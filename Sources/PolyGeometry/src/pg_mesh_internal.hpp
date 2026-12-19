#pragma once

#include "poly_geometry.h"
#include "pg_math.hpp"
#include <atomic>
#include <cstdlib>
#include <cstring>
#include <cstdio>
#include <exception>
#include <stdexcept>
#include <map>
#include <set>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <memory>
#include <utility>
#include <vector>

// High-speed contiguous open-addressed uint64_t -> uint32_t hash table (zero per-node mallocs!)
class PGFlatIDMap {
public:
    static constexpr uint64_t kEmptyKey = UINT64_MAX;
    struct Entry {
        uint64_t first{kEmptyKey};
        uint32_t second{0};
    };
    using iterator = Entry*;
    using const_iterator = const Entry*;

    void clear() {
        table_.clear();
        mask_ = 0;
        count_ = 0;
    }

    void reserve(size_t n) {
        size_t need = 16;
        size_t target = n * 2 + 4;
        while (need < target) need <<= 1;
        if (need > table_.size()) rehash(need);
    }

    size_t size() const { return count_; }
    bool empty() const { return count_ == 0; }

    iterator end() { return table_.data() + table_.size(); }
    const_iterator end() const { return table_.data() + table_.size(); }

    iterator find(uint64_t key) {
        if (table_.empty() || key == kEmptyKey) return end();
        size_t idx = hash64(key) & mask_;
        while (true) {
            uint64_t k = table_[idx].first;
            if (k == key) return &table_[idx];
            if (k == kEmptyKey) return end();
            idx = (idx + 1) & mask_;
        }
    }

    const_iterator find(uint64_t key) const {
        if (table_.empty() || key == kEmptyKey) return end();
        size_t idx = hash64(key) & mask_;
        while (true) {
            uint64_t k = table_[idx].first;
            if (k == key) return &table_[idx];
            if (k == kEmptyKey) return end();
            idx = (idx + 1) & mask_;
        }
    }

    size_t count(uint64_t key) const { return find(key) != end() ? 1 : 0; }

    uint32_t& at(uint64_t key) {
        auto it = find(key);
        if (it == end()) throw std::out_of_range("PGFlatIDMap::at missing key");
        return it->second;
    }

    const uint32_t& at(uint64_t key) const {
        auto it = find(key);
        if (it == end()) throw std::out_of_range("PGFlatIDMap::at missing key");
        return it->second;
    }

    uint32_t& operator[](uint64_t key) {
        if ((count_ + 1) * 10 >= table_.size() * 7) {
            rehash(table_.empty() ? 16 : table_.size() * 2);
        }
        size_t idx = hash64(key) & mask_;
        while (true) {
            uint64_t k = table_[idx].first;
            if (k == key) return table_[idx].second;
            if (k == kEmptyKey) {
                table_[idx].first = key;
                table_[idx].second = 0;
                ++count_;
                return table_[idx].second;
            }
            idx = (idx + 1) & mask_;
        }
    }

private:
    static inline uint64_t hash64(uint64_t x) {
        x ^= x >> 30;
        x *= 0xbf58476d1ce4e5b9ULL;
        x ^= x >> 27;
        x *= 0x94d049bb133111ebULL;
        x ^= x >> 31;
        return x;
    }

    void rehash(size_t newCap) {
        std::vector<Entry> old = std::move(table_);
        table_.assign(newCap, Entry{kEmptyKey, 0});
        mask_ = newCap - 1;
        count_ = 0;
        for (const auto& e : old) {
            if (e.first != kEmptyKey) {
                size_t idx = hash64(e.first) & mask_;
                while (table_[idx].first != kEmptyKey) idx = (idx + 1) & mask_;
                table_[idx] = e;
                ++count_;
            }
        }
    }

    std::vector<Entry> table_;
    size_t mask_{0};
    size_t count_{0};
};

struct PGMeshDerivedTopology {
    PGFlatIDMap vertIndex;
    PGFlatIDMap edgeIndex;
    PGFlatIDMap faceIndex;
    PGFlatIDMap cornerIndex;

    std::vector<uint32_t> cornerVert; // flat corner -> vertex index cache (O(1) L1 access)
    std::vector<uint32_t> cornerFace;
    std::vector<uint32_t> cornerNext;
    std::vector<uint32_t> cornerPrev;
    std::vector<uint32_t> cornerTwin; // UINT32_MAX if boundary or non-manifold
    std::vector<std::vector<uint32_t>> edgeCorners;
    std::vector<std::vector<uint32_t>> vertexCorners; // corners whose vertexID == v
    std::vector<std::vector<uint32_t>> vertexEdges;   // edges incident to v
};

struct PGMeshOpaque {
    std::atomic<uint32_t> refCount{1};
    uint8_t uuid[16]{};
    uint64_t nextID{1};
    bool readOnlyPreview{false};

    std::vector<PGVertexRecord> vertices;
    std::vector<PGEdgeRecord> edges;
    std::vector<PGFaceRecord> faces;
    std::vector<PGCornerRecord> corners;

    // Shared immutable derived topology (zero-allocation clone for vertex/UV/flag edits!)
    std::shared_ptr<PGMeshDerivedTopology> sharedTopo;

    PGFlatIDMap& vertIndex;
    PGFlatIDMap& edgeIndex;
    PGFlatIDMap& faceIndex;
    PGFlatIDMap& cornerIndex;

    std::vector<uint32_t>& cornerVert;
    std::vector<uint32_t>& cornerFace;
    std::vector<uint32_t>& cornerNext;
    std::vector<uint32_t>& cornerPrev;
    std::vector<uint32_t>& cornerTwin;
    std::vector<std::vector<uint32_t>>& edgeCorners;
    std::vector<std::vector<uint32_t>>& vertexCorners;
    std::vector<std::vector<uint32_t>>& vertexEdges;

    PGBounds3d cachedBounds{};
    double tolerance{1e-9};

    PGMeshOpaque()
        : PGMeshOpaque(std::make_shared<PGMeshDerivedTopology>()) {}

    explicit PGMeshOpaque(std::shared_ptr<PGMeshDerivedTopology> topo)
        : sharedTopo(std::move(topo)),
          vertIndex(sharedTopo->vertIndex),
          edgeIndex(sharedTopo->edgeIndex),
          faceIndex(sharedTopo->faceIndex),
          cornerIndex(sharedTopo->cornerIndex),
          cornerVert(sharedTopo->cornerVert),
          cornerFace(sharedTopo->cornerFace),
          cornerNext(sharedTopo->cornerNext),
          cornerPrev(sharedTopo->cornerPrev),
          cornerTwin(sharedTopo->cornerTwin),
          edgeCorners(sharedTopo->edgeCorners),
          vertexCorners(sharedTopo->vertexCorners),
          vertexEdges(sharedTopo->vertexEdges) {}

    PGMeshOpaque(const PGMeshOpaque&) = delete;
    PGMeshOpaque& operator=(const PGMeshOpaque&) = delete;

    uint64_t allocID() { return nextID++; }
    void rebuildTopology();
};

struct PGDisplayMeshOpaque {
    std::vector<PGDisplayVertex> vertices;
    std::vector<uint32_t> indices;
    std::vector<PGDisplaySubmesh> submeshes;
    std::vector<uint32_t> wireIndices;
};

namespace pg {

constexpr uint32_t kInvalidIdx = UINT32_MAX;
constexpr uint64_t kDefaultMaxTriangles = 5000000ULL;

// C-compatible heap allocation helpers
template <typename T>
inline T* cAlloc(size_t count) {
    if (count == 0) return nullptr;
    return static_cast<T*>(std::calloc(count, sizeof(T)));
}

inline PGIDList makeIDList(const std::vector<uint64_t>& ids) {
    PGIDList out{nullptr, 0};
    if (ids.empty()) return out;
    out.ids = cAlloc<uint64_t>(ids.size());
    if (out.ids) {
        std::memcpy(out.ids, ids.data(), ids.size() * sizeof(uint64_t));
        out.count = ids.size();
    }
    return out;
}

inline PGIDList makeSortedUniqueIDList(std::vector<uint64_t> ids) {
    std::sort(ids.begin(), ids.end());
    ids.erase(std::unique(ids.begin(), ids.end()), ids.end());
    return makeIDList(ids);
}

struct DiagBuilder {
    std::vector<PGDiagnostic> items;

    void add(PGStatus code, PGDomain domain, uint64_t elementID, double value, double limit, const char* msg) {
        PGDiagnostic d{};
        d.code = code;
        d.domain = domain;
        d.elementID = elementID;
        d.value = value;
        d.limit = limit;
        if (msg) {
            std::snprintf(d.message, sizeof(d.message), "%s", msg);
        }
        items.push_back(d);
    }

    void add(PGStatus code, PGDomain domain, uint64_t elementID, const std::string& msg) {
        add(code, domain, elementID, 0.0, 0.0, msg.c_str());
    }

    void flush(PGDiagnosticList* out) const {
        if (!out) return;
        out->items = nullptr;
        out->count = 0;
        if (items.empty()) return;
        out->items = cAlloc<PGDiagnostic>(items.size());
        if (out->items) {
            std::memcpy(out->items, items.data(), items.size() * sizeof(PGDiagnostic));
            out->count = items.size();
        }
    }
};

struct RemapBuilder {
    std::vector<PGRemapEntry> vertexRemaps;
    std::vector<PGRemapEntry> edgeRemaps;
    std::vector<PGRemapEntry> faceRemaps;
    std::vector<uint64_t> createdVertices;
    std::vector<uint64_t> createdEdges;
    std::vector<uint64_t> createdFaces;
    std::vector<uint64_t> deletedVertices;
    std::vector<uint64_t> deletedEdges;
    std::vector<uint64_t> deletedFaces;
    std::vector<uint64_t> selectedResult;
    bool discardedSplitNormals{false};
    double maxFeasibleWidth{0.0};
    size_t mergedCount{0};

    void flush(PGRemapTable* out) const {
        if (!out) return;
        std::memset(out, 0, sizeof(PGRemapTable));
        auto copyRemaps = [](const std::vector<PGRemapEntry>& src, PGRemapEntry*& dst, size_t& count) {
            if (src.empty()) return;
            dst = cAlloc<PGRemapEntry>(src.size());
            if (dst) {
                std::memcpy(dst, src.data(), src.size() * sizeof(PGRemapEntry));
                count = src.size();
            }
        };
        copyRemaps(vertexRemaps, out->vertexRemaps, out->vertexRemapCount);
        copyRemaps(edgeRemaps, out->edgeRemaps, out->edgeRemapCount);
        copyRemaps(faceRemaps, out->faceRemaps, out->faceRemapCount);
        out->createdVertices = makeIDList(createdVertices);
        out->createdEdges = makeIDList(createdEdges);
        out->createdFaces = makeIDList(createdFaces);
        out->deletedVertices = makeIDList(deletedVertices);
        out->deletedEdges = makeIDList(deletedEdges);
        out->deletedFaces = makeIDList(deletedFaces);
        out->selectedResult = makeIDList(selectedResult);
        out->discardedSplitNormals = discardedSplitNormals;
        out->maxFeasibleWidth = maxFeasibleWidth;
        out->mergedCount = mergedCount;
    }
};

// Unordered edge key using vertex IDs
struct EdgeKey {
    uint64_t a, b;
    EdgeKey(uint64_t u, uint64_t v) : a(std::min(u, v)), b(std::max(u, v)) {}
    bool operator==(const EdgeKey& o) const { return a == o.a && b == o.b; }
};

struct EdgeKeyHash {
    size_t operator()(const EdgeKey& k) const noexcept {
        uint64_t h = k.a * 0x9e3779b97f4a7c15ULL;
        h ^= k.b + 0x9e3779b97f4a7c15ULL + (h << 6) + (h >> 2);
        return static_cast<size_t>(h);
    }
};

// Triangulation of a single polygon face into local corner indices (0..n-1)
bool triangulateFaceLocal(
    const std::vector<PGVec3d>& pts,
    const PGVec3d& faceNormal,
    std::vector<std::array<uint32_t, 3>>& outTris
);

// Compute Newell normal of a polygon
PGVec3d computeNewellNormal(const std::vector<PGVec3d>& pts);
double computePolygonArea(const std::vector<PGVec3d>& pts, const PGVec3d& normal);

// Check if a face's vertices are coplanar within tol
bool isFacePlanar(const std::vector<PGVec3d>& pts, const PGVec3d& normal, double tol);

// Check if a polygon outline self-crosses in dominant-axis 2D projection
bool isPolygonSelfCrossing2D(const std::vector<PGVec3d>& pts, const PGVec3d& normal, double tol);

// Fast BVH over mesh triangles
struct TriRef {
    uint32_t faceIdx;
    uint32_t triInFace;
    uint32_t v[3]; // vertex indices into mesh->vertices
    AABB3d bounds;
    PGVec3d centroid;
};

class TriangleBVH {
public:
    struct Node {
        AABB3d bounds;
        uint32_t left{0};
        uint32_t right{0};
        uint32_t firstTri{0};
        uint32_t triCount{0};
        bool isLeaf() const { return triCount > 0; }
    };

    void build(const PGMeshOpaque& mesh);
    void buildFromTriangles(const std::vector<PGVertexRecord>& verts, std::vector<TriRef>&& tris);
    void refit(const std::vector<PGVertexRecord>& verts);

    bool raycast(
        const PGMeshOpaque& mesh,
        const PGVec3d& origin,
        const PGVec3d& dir,
        PGRayHit& outHit
    ) const;

    void querySphere(
        const PGVec3d& center,
        double radius,
        std::vector<uint32_t>& outTriIndices
    ) const;

    void findIntersectingFaces(
        const PGMeshOpaque& mesh,
        std::vector<uint64_t>& outFaceIDs
    ) const;

    const std::vector<TriRef>& triangles() const { return tris_; }

private:
    uint32_t buildNode(uint32_t start, uint32_t count);
    void refitNode(uint32_t nodeIdx, const std::vector<PGVertexRecord>& verts);
    void querySphereNode(uint32_t nodeIdx, const PGVec3d& center, double radius, std::vector<uint32_t>& out) const;
    void queryAABBNode(uint32_t nodeIdx, const AABB3d& box, double eps, std::vector<uint32_t>& out) const;

    std::vector<TriRef> tris_;
    std::vector<Node> nodes_;
};

// Helper to build a mesh cleanly from vertices + face definitions while preserving or allocating IDs
struct FaceSpec {
    uint64_t id{0}; // 0 = allocate new
    std::vector<uint64_t> vertexIDs;
    std::vector<PGVec2f> uvs;
    std::vector<PGVec3f> splitNormals;
    std::vector<uint32_t> cornerFlags;
    std::vector<uint64_t> cornerIDs; // optional, 0 = allocate
    uint32_t materialSlot{0};
    uint32_t flags{0};
};

// Reconstructs edges cleanly from FaceSpecs, preserving existing edge IDs and flags where supplied.
PGMeshOpaque* buildMeshFromSpecs(
    const uint8_t uuid[16],
    uint64_t startNextID,
    const std::vector<PGVertexRecord>& vertices,
    const std::vector<FaceSpec>& faceSpecs,
    const std::unordered_map<EdgeKey, std::pair<uint64_t, uint32_t>, EdgeKeyHash>* preservedEdges = nullptr,
    bool pruneUnusedVertices = false
);

// Helper: validate candidate mesh; if valid, publish to *outMesh; else release and return status
PGStatus validateAndPublish(
    PGMeshOpaque* candidate,
    PGMeshRef* outMesh,
    PGDiagnosticList* outDiagnostics
);

// Check if mesh has any authored split normals on corners
bool meshHasSplitNormals(const PGMeshOpaque& mesh);

// Recompute smooth vertex normals (used by solidify, sculpt, etc.)
std::vector<PGVec3d> computeVertexNormals(const PGMeshOpaque& mesh);

// Safe C ABI boundary helpers
inline PGStatus handleUnknownException(PGDiagnosticList* outDiag) {
    DiagBuilder db;
    db.add(PG_ERR_OUT_OF_MEMORY, PG_DOMAIN_VERTEX, 0, "Internal C++ exception caught at C ABI boundary");
    db.flush(outDiag);
    return PG_ERR_OUT_OF_MEMORY;
}

inline PGStatus handleStdException(const std::exception& e, PGDiagnosticList* outDiag) {
    DiagBuilder db;
    PGStatus code = dynamic_cast<const std::bad_alloc*>(&e) ? PG_ERR_OUT_OF_MEMORY : PG_ERR_INVALID_ARGUMENT;
    db.add(code, PG_DOMAIN_VERTEX, 0, e.what());
    db.flush(outDiag);
    return code;
}

} // namespace pg
