#pragma once

#include "poly_geometry.h"
#include "pg_math.hpp"
#include <array>
#include <atomic>
#include <bit>
#include <type_traits>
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
#include <optional>
#include <utility>
#include <vector>
#include <span>

#if defined(__APPLE__)
#include <dispatch/dispatch.h>
#include <os/signpost.h>
#endif

// Opt-in Instruments intervals. Every operation has a distinct ID even when
// nested workers evaluate the same modifier in several documents concurrently.
class PGTraceSpan {
#if defined(__APPLE__)
    static os_log_t log() {
        static os_log_t channel = os_log_create("com.macpoly.geometry", OS_LOG_CATEGORY_POINTS_OF_INTEREST);
        return channel;
    }
    os_signpost_id_t id = OS_SIGNPOST_ID_INVALID;
#endif
public:
    explicit PGTraceSpan(const char* label) noexcept {
#if defined(__APPLE__)
        if (os_signpost_enabled(log())) {
            id = os_signpost_id_generate(log());
            os_signpost_interval_begin(log(), id, "Geometry", "%{public}s", label);
        }
#else
        (void)label;
#endif
    }
    PGTraceSpan(const PGTraceSpan&) = delete;
    ~PGTraceSpan() {
#if defined(__APPLE__)
        if (id != OS_SIGNPOST_ID_INVALID) os_signpost_interval_end(log(), id, "Geometry");
#endif
    }
};

// High-speed contiguous open-addressed uint64_t -> uint32_t hash table (zero per-node mallocs!)
class PGFlatIDMap {
public:
    static constexpr uint64_t kEmptyKey = UINT64_MAX;
    struct Entry {
        uint64_t first{kEmptyKey};
        uint32_t second{0};
    };
    struct Lookup {
        Entry value;
        const Entry* operator->() const { return &value; }
        bool operator==(Lookup rhs) const { return value.first == rhs.value.first; }
    };

    // Generated domains occupy an arithmetic ID range per copy. The first
    // block retains the original sparse IDs, held by sharedTopo->prototype.
    void replicate(const PGFlatIDMap& base, uint64_t first, uint64_t stride, uint32_t copies) {
        clear();
        base_ = &base;
        first_ = first;
        stride_ = stride;
        count_ = base.size() * copies;
    }

    void generated(uint64_t first, size_t count, const PGFlatIDMap* prefix = nullptr) {
        clear();
        first_ = first;
        base_ = prefix;
        generated_ = true;
        count_ = (prefix ? prefix->size() : 0) + count;
    }

    void clear() {
        generated_ = false;
        base_ = nullptr;
        table_.clear();
        list_.clear();
        mask_ = 0;
        count_ = 0;
    }

    // Index for records[i].id == ids. New meshes number their records in order, so most need no table, or a plain list with
    // few gaps. A table is left for sparse IDs and for repeated ones, which the validator reports by the smaller size.
    template<class Records>
    void index(const Records& records) {
        clear();
        const size_t n = records.size();
        if (!n) return;
        const uint64_t low = records.front().id, high = records.back().id;
        bool ascending = high != kEmptyKey, run = ascending;
        for (size_t i = 1; ascending && i < n; ++i) {
            ascending = records[i].id > records[i - 1].id;
            run = run && records[i].id == low + i;
        }
        if (ascending && run) return generated(low, n);
        if (ascending && high - low < 4 * static_cast<uint64_t>(n)) {
            first_ = low;
            count_ = n;
            list_.assign(high - low + 1, UINT32_MAX);
            for (size_t i = 0; i < n; ++i) list_[records[i].id - low] = static_cast<uint32_t>(i);
            return;
        }
        reserve(n);
        for (size_t i = 0; i < n; ++i) (*this)[records[i].id] = static_cast<uint32_t>(i);
    }

    void reserve(size_t n) {
        size_t need = 16;
        size_t target = n * 2 + 4;
        while (need < target) need <<= 1;
        if (need > table_.size()) rehash(need);
    }

    size_t size() const { return count_; }
    bool empty() const { return count_ == 0; }

    static Lookup end() { return Lookup{Entry{}}; }

    Lookup find(uint64_t key) const {
        if (key == kEmptyKey) return end();
        auto map = this;
        while (map->base_ || map->generated_) {
            if (map->generated_) {
                if (key >= map->first_) {
                    const auto skip = map->base_ ? map->base_->size() : 0;
                    const auto offset = key - map->first_;
                    if (offset >= map->count_ - skip) return end();
                    return Lookup{{key, static_cast<uint32_t>(skip + offset)}};
                }
                if (!map->base_) return end();
                map = map->base_;
                continue;
            }
            if (key >= map->first_) {
                if (!map->stride_) return end();
                const auto delta = key - map->first_;
                const auto offset = delta % map->stride_;
                const auto width = map->base_->size();
                if (offset >= width) return end();
                const auto block = delta / map->stride_;
                if (block >= map->count_ / width - 1) return end();
                return Lookup{{key, static_cast<uint32_t>((block + 1) * width + offset)}};
            }
            map = map->base_;
        }
        if (!map->list_.empty()) {
            const auto offset = key - map->first_; // wraps to a large number below the first ID
            if (offset >= map->list_.size() || map->list_[offset] == UINT32_MAX) return end();
            return Lookup{{key, map->list_[offset]}};
        }
        if (map->table_.empty()) return end();
        size_t idx = hash64(key) & map->mask_;
        while (true) {
            const auto& cell = map->table_[idx];
            if (cell.first == key) return Lookup{cell};
            if (cell.first == kEmptyKey) return end();
            idx = (idx + 1) & map->mask_;
        }
    }

    size_t count(uint64_t key) const { return find(key) != end() ? 1 : 0; }

    uint32_t at(uint64_t key) const {
        const auto it = find(key);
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

    bool generated_{false};
    const PGFlatIDMap* base_{nullptr};
    uint64_t first_{0}, stride_{0};
    std::vector<Entry> table_;
    std::vector<uint32_t> list_;
    size_t mask_{0};
    size_t count_{0};
};

// Compressed sparse rows. Construction counts incidence, prefix sums the
// offsets and fills the final contiguous allocation in deterministic order.
struct PGAdjacency {
    std::vector<size_t> offsets;
    std::vector<uint32_t> items;
    size_t size() const { return offsets.empty() ? 0 : offsets.size() - 1; }
    std::span<const uint32_t> operator[](size_t i) const {
        return std::span<const uint32_t>(items).subspan(offsets[i], offsets[i+1] - offsets[i]);
    }

    template<class Enumerate>
    void build(size_t n, Enumerate enumerate) {
        offsets.assign(n + 1, 0);
        enumerate([&](uint32_t row, uint32_t) { ++offsets[row + 1]; });
        for (size_t i = 1; i <= n; ++i) offsets[i] += offsets[i-1];
        items.resize(offsets.back());
        std::vector<size_t> cursor(offsets);
        enumerate([&](uint32_t row, uint32_t item) { items[cursor[row]++] = item; });
    }

    void allocateCopies(const PGAdjacency& source, uint32_t count) {
        offsets.resize(source.size() * count + 1);
        offsets.back() = source.items.size() * count;
        items.resize(offsets.back());
    }
};

struct PGMeshDerivedTopology {
    std::shared_ptr<const PGMeshDerivedTopology> prototype;

    PGFlatIDMap vertIndex;
    PGFlatIDMap edgeIndex;
    PGFlatIDMap faceIndex;
    PGFlatIDMap cornerIndex;

    std::vector<uint32_t> cornerVert; // flat corner -> vertex index cache (O(1) L1 access)
    std::vector<uint32_t> cornerFace;
    std::vector<uint32_t> cornerNext;
    std::vector<uint32_t> cornerPrev;
    std::vector<uint32_t> cornerTwin; // UINT32_MAX if boundary or non-manifold
    PGAdjacency edgeCorners;
    PGAdjacency vertexCorners; // corners whose vertexID == v
    PGAdjacency vertexEdges;   // edges incident to v
};

// Only connectivity and index offsets. Never retain authored attributes or
// transformed output records. The source mesh releases its entry on close.
struct PGReplicaPlan {
    struct Endpoints { uint32_t a, b; };
    std::shared_ptr<PGMeshDerivedTopology> topology;
    std::vector<Endpoints> endpoints;
    std::vector<uint32_t> cornerEdge;
    std::vector<uint8_t> reversed;
    uint64_t nextID = 0;
    size_t retainedBytes = 0;

    inline static std::atomic<size_t> resident{0};
    static constexpr size_t capacity = 64 * 1024 * 1024;
    ~PGReplicaPlan() { if (retainedBytes) resident.fetch_sub(retainedBytes); }
    bool admit() {
        const auto& t = *topology;
        size_t bytes = sizeof(*this) + sizeof(t) + reversed.capacity() +
            endpoints.capacity() * sizeof(Endpoints) + cornerEdge.capacity() * sizeof(uint32_t);
        for (auto row : {&t.vertexEdges, &t.vertexCorners, &t.edgeCorners}) {
            bytes += row->offsets.capacity() * sizeof(size_t) + row->items.capacity() * sizeof(uint32_t);
        }
        for (auto v : {&t.cornerVert, &t.cornerFace, &t.cornerNext, &t.cornerPrev, &t.cornerTwin})
            bytes += v->capacity() * sizeof(uint32_t);
        size_t used = resident.load();
        while (bytes <= capacity - used) {
            if (resident.compare_exchange_weak(used, used + bytes)) {
                retainedBytes = bytes;
                return true;
            }
        }
        return false;
    }
};

// Replication, subdivision and mpmesh decoding assign every field of each
// resized record before publication. Skip expensive redundant zero fills.
// Pass an explicit value to resize when a path needs cleared records.
template<class T>
struct PGOverwriteAllocator : std::allocator<T> {
    using value_type = T;
    PGOverwriteAllocator() = default;
    template<class U> PGOverwriteAllocator(const PGOverwriteAllocator<U>&) noexcept {}
    template<class U> void construct(U* p) {
        static_assert(std::is_trivially_default_constructible_v<U>);
        ::new (static_cast<void*>(p)) U;
    }
    template<class U, class First, class... Rest>
    void construct(U* p, First&& first, Rest&&... rest) {
        std::construct_at(p, std::forward<First>(first), std::forward<Rest>(rest)...);
    }
};

using PGIndexBuffer = std::vector<uint32_t, PGOverwriteAllocator<uint32_t>>;
using PGEdgeBuffer = std::vector<PGEdgeRecord, PGOverwriteAllocator<PGEdgeRecord>>;
using PGFaceBuffer = std::vector<PGFaceRecord, PGOverwriteAllocator<PGFaceRecord>>;
using PGCornerBuffer = std::vector<PGCornerRecord, PGOverwriteAllocator<PGCornerRecord>>;

// Active map data stays in PGCornerRecord. The other corner streams are
// immutable and shared across topology-preserving edits and history entries.
constexpr uint32_t kPGMapFlags = PG_CORNER_UV_PINNED | PG_CORNER_UNMAPPED_UV;
constexpr size_t kPGMaxLayerCount = 8;
constexpr size_t kPGMapBytes = 256ULL << 20;
struct PGMapSample {
    std::vector<PGVec2f> uv;
    std::vector<uint8_t> flags;
    std::vector<PGVec4f> color;
};
struct PGMeshLayer {
    uint32_t id;
    std::string name;
    std::shared_ptr<const PGMapSample> data;
};
struct PGMapList {
    uint32_t next = 0, active = 0, render = 0;
    std::vector<PGMeshLayer> maps;
    PGMeshLayer* find(uint32_t id) {
        for (auto& m : maps) if (m.id == id) return &m;
        return nullptr;
    }
    const PGMeshLayer* find(uint32_t id) const {
        for (const auto& m : maps) if (m.id == id) return &m;
        return nullptr;
    }
};
struct PGMeshLayers {
    PGMapList uv{1, 0, 0, {{0, "UVMap", nullptr}}};
    PGMapList color;
    bool withinBudget(size_t corners) const {
        if (uv.maps.empty() || uv.maps.size() > kPGMaxLayerCount || color.maps.size() > kPGMaxLayerCount) return false;
        const size_t stride = (uv.maps.size() - 1) * 9 + color.maps.size() * 16;
        return !stride || corners <= kPGMapBytes / stride;
    }
    bool valid(size_t corners) const;
    const PGVec2f* renderUV() const {
        if (uv.active == uv.render) return nullptr;
        const PGMeshLayer* map = uv.find(uv.render);
        return map && map->data ? map->data->uv.data() : nullptr;
    }
};

// Preserve legacy MPMS flags and the 28-byte edge record. Positive
// IEEE Float32 values below 1 occupy less than 30 bits. Reserve codes 0
// and 1 for the original smooth and full-crease bits, respectively.
namespace pg {
constexpr uint32_t kEdgeMarks = PG_EDGE_SEAM | PG_EDGE_SHARP;
inline uint32_t creaseBits(float weight) {
    if (weight == 0) return 0;
    if (weight == 1) return PG_EDGE_CREASE;
    return (std::bit_cast<uint32_t>(weight) + 1u) << 2;
}
// Codes above the largest crease hold a crease and a bevel weight together, in
// steps of 1/2000 and 1/4000. Edges without a bevel weight keep their old code.
constexpr uint32_t kPairCode = 0x3F800002u, kCreaseSteps = 2000, kBevelSteps = 4000;
inline bool validEdgeWeights(uint32_t flags) {
    const uint32_t code = flags >> 2;
    return code <= 0x3F800000u || (code >= kPairCode && code < kPairCode + kBevelSteps * (kCreaseSteps + 1));
}
inline float creaseWeight(uint32_t flags) {
    const uint32_t code = flags >> 2;
    if (code >= kPairCode) return float((code - kPairCode) % (kCreaseSteps + 1)) / float(kCreaseSteps);
    if (code <= 1) return static_cast<float>(code);
    return std::bit_cast<float>(code - 1u);
}
inline float bevelWeight(uint32_t flags) {
    const uint32_t code = flags >> 2;
    return code < kPairCode ? 0 : float(std::min(kBevelSteps, (code - kPairCode) / (kCreaseSteps + 1) + 1)) / float(kBevelSteps);
}
inline uint32_t edgeWeightBits(float crease, float bevel) {
    const uint32_t steps = uint32_t(std::lround(bevel * float(kBevelSteps)));
    if (steps == 0) return creaseBits(crease);
    return (kPairCode + (steps - 1) * (kCreaseSteps + 1) + uint32_t(std::lround(crease * float(kCreaseSteps)))) << 2;
}
inline uint32_t joinEdgeFlags(uint32_t a, uint32_t b) {
    return ((a | b) & kEdgeMarks) | edgeWeightBits(std::max(creaseWeight(a), creaseWeight(b)), std::max(bevelWeight(a), bevelWeight(b)));
}
} // namespace pg

// Only a transform that actually split a control quad can create this record.
// The retired IDs never belong to the editable domains. MPMS stores these
// twelve words in field order, independent of host byte order.
struct PGQuadSplit {
    uint64_t parent, first, second, diagonal;
    std::array<uint64_t, 4> vertices, corners;
    using Words = std::array<uint64_t, 12>;
};
static_assert(sizeof(PGQuadSplit) == sizeof(PGQuadSplit::Words));
using PGQuadSplits = std::vector<PGQuadSplit>;

// Freeze the records once per history. Iteration always uses MPMS/hash order.
// A pose may keep a subset on the same topology, so the lookup belongs here.
class PGQuadHistory {
    PGQuadSplits records;
    std::vector<uint32_t> byDiagonal;
public:
    explicit PGQuadHistory(PGQuadSplits&& splits);
    auto begin() const { return records.begin(); }
    auto end() const { return records.end(); }
    size_t size() const { return records.size(); }
    bool empty() const { return records.empty(); }
    const PGQuadSplit* findDiagonal(uint64_t edgeID) const;
    size_t retainedBytes() const {
        return sizeof(*this) + records.capacity() * sizeof(PGQuadSplit) + byDiagonal.capacity() * sizeof(uint32_t);
    }
    // Replicas assign new edge IDs in edge order, which can differ from history order.
    uint64_t replicatedBytes(uint32_t copies) const {
        return sizeof(*this) + uint64_t(copies) * size() * (sizeof(PGQuadSplit) + sizeof(uint32_t));
    }
};

struct PGMeshOpaque {
    std::shared_ptr<const PGQuadHistory> quadSplits;
    bool splitBoundary(const PGQuadSplit& split, std::array<uint32_t, 4>& boundary) const;
    bool validSplitHistory(const PGQuadSplits& splits) const;

    std::atomic<uint32_t> refCount{1};
    uint8_t uuid[16]{};
    uint64_t nextID{1};
    bool readOnlyPreview{false};
    std::atomic<bool> validated{false};
    uint64_t lineEnd{0}; // edges from this id on are not drawn as lines. 0 draws them all. Only moved copies keep it.
    bool folded{false}; // a detail level or a moving surface with folded quads, see pg_folds.hpp. Never validated.
    // The surface moves, so its folded quads are cut from their first corner in every frame. A stroke gets the smaller
    // crease instead, which can change sides from one frame to the next.
    bool steadyCuts{false};
    std::shared_ptr<const PGReplicaPlan> replicaPlan; // atomic_load / atomic_store

    std::vector<PGVertexRecord> vertices;
    // Snapshots that move points or paint face sets share only the immutable
    // edge and corner records. A normal clone always owns its own records.
    struct SurfaceRecords {
        PGEdgeBuffer edges;
        PGCornerBuffer corners;
    };
    const std::shared_ptr<SurfaceRecords> records;
    PGEdgeBuffer& edges;
    PGCornerBuffer& corners;
    PGFaceBuffer faces;
    std::shared_ptr<const PGMeshLayers> layers;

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
    PGAdjacency& edgeCorners;
    PGAdjacency& vertexCorners;
    PGAdjacency& vertexEdges;

    PGBounds3d cachedBounds{};
    double tolerance{1e-9};

    PGMeshOpaque()
        : PGMeshOpaque(std::make_shared<PGMeshDerivedTopology>()) {}

    explicit PGMeshOpaque(std::shared_ptr<PGMeshDerivedTopology> topo,
                          std::shared_ptr<SurfaceRecords> surface = std::make_shared<SurfaceRecords>())
        : records(std::move(surface)), edges(records->edges), corners(records->corners),
          sharedTopo(std::move(topo)),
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

    // Only for paths that never write edges or corners. UV, normal and
    // connectivity edits must continue to use pg_mesh_clone or a new mesh.
    std::unique_ptr<PGMeshOpaque> copyForVertexEdit(std::vector<PGVertexRecord> points) const;
    void copyVertexStateTo(PGMeshOpaque& out, std::vector<PGVertexRecord> points) const;

    PGMeshOpaque(const PGMeshOpaque&) = delete;
    PGMeshOpaque& operator=(const PGMeshOpaque&) = delete;

    uint64_t allocID() { return nextID++; }
    void rebuildTopology();
    void refreshBounds();
    void setBounds(const pg::AABB3d& box);
    void rebuildReplicatedTopology(const PGMeshOpaque& source, uint32_t copies,
                                   const std::vector<uint8_t>& reverseFlags, const pg::AABB3d& box);
};

struct PGDisplayMeshOpaque {
    std::vector<PGDisplayVertex, PGOverwriteAllocator<PGDisplayVertex>> vertices;
    PGIndexBuffer indices;
    std::vector<PGDisplaySubmesh> submeshes;
    PGIndexBuffer wireIndices;
};

namespace pg {

bool usableQuad(const PGMeshOpaque& mesh, const PGQuadSplit& split, std::array<uint32_t, 4>& loop);
std::shared_ptr<const PGQuadHistory> splitsForPose(const PGMeshOpaque& rest);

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

// Finds the edge between two vertices while a mesh is built. It holds positions in the mesh's own edge list, four bytes each.
class EdgeFinder {
public:
    explicit EdgeFinder(size_t most) : slots_(std::bit_ceil(most + most / 2 + 16), UINT32_MAX) {}

    // The edge's slot, or a free one (UINT32_MAX) for its position.
    template<class Edges>
    uint32_t* find(uint64_t a, uint64_t b, const Edges& edges) {
        uint64_t h = (a * 0x9e3779b97f4a7c15ULL) ^ (b * 0xbf58476d1ce4e5b9ULL);
        h ^= h >> 32;
        for (size_t i = h & (slots_.size() - 1);; i = (i + 1) & (slots_.size() - 1)) {
            const uint32_t e = slots_[i];
            if (e == UINT32_MAX || (edges[e].v0 == a && edges[e].v1 == b)) return &slots_[i];
        }
    }

private:
    std::vector<uint32_t> slots_;
};

// Triangulation of a single polygon face into local corner indices (0..n-1)
bool triangulateFaceLocal(
    const std::vector<PGVec3d>& pts,
    const PGVec3d& faceNormal,
    std::vector<std::array<uint32_t, 3>>& outTris
);

// Split a face warped by a vertex edit. The source loop supplies stable tie breakers.
void triangulateWarpedFace(const std::vector<PGVec3d>& pts, const PGVec3d& faceNormal,
                           const PGMeshOpaque& mesh, uint32_t start, double lenTol,
                           std::vector<std::array<uint32_t, 3>>& outTris);

// Compute Newell normal of a polygon
PGVec3d computeNewellNormal(const std::vector<PGVec3d>& pts);
double computePolygonArea(const std::vector<PGVec3d>& pts, const PGVec3d& normal);

// Check if a face's vertices are coplanar within tol
bool isFacePlanar(const std::vector<PGVec3d>& pts, const PGVec3d& normal, double tol);

// Check if a polygon outline self-crosses in dominant-axis 2D projection
bool isPolygonSelfCrossing2D(const std::vector<PGVec3d>& pts, const PGVec3d& normal, double tol);

/// What the validator objects to in the shape of one face, or nothing.
struct FaceFault { double value, limit; const char* message; };
std::optional<FaceFault> findFaceFault(const std::vector<PGVec3d>& points, double tol, std::vector<std::array<uint32_t, 3>>& triangles);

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
    // Indices are in reverse build order, with children before their parents.
    void refitDirty(const std::vector<PGVertexRecord>& verts, const std::vector<uint32_t>& indices) {
        for (uint32_t i : indices) {
            auto& node = nodes_[i];
            if (node.isLeaf()) {
                refitNode(i, verts);
            } else {
                node.bounds = nodes_[node.left].bounds;
                node.bounds.expand(nodes_[node.right].bounds);
            }
        }
    }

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
    const std::vector<Node>& nodes() const { return nodes_; }

private:
    uint32_t buildNode(uint32_t start, uint32_t count);
    void refitNode(uint32_t nodeIdx, const std::vector<PGVertexRecord>& verts);
    void querySphereNode(uint32_t nodeIdx, const PGVec3d& center, double radius, std::vector<uint32_t>& out) const;
    void queryAABBNode(uint32_t nodeIdx, const AABB3d& box, double eps, std::vector<uint32_t>& out) const;

    std::vector<TriRef> tris_;
    std::vector<Node> nodes_;
};

void transferMapLayers(const PGMeshOpaque& src, PGMeshOpaque& dst, std::span<const uint32_t> source, bool subdivision = false);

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

// Knife endpoints on distinct faces use the same section solver as ordered vertex paths.
PGStatus cutEdgePath(PGMeshRef mesh, uint64_t firstID, uint64_t secondID,
                     double firstFraction, double secondFraction, PGMeshRef* outMesh,
                     PGRemapTable* outRemap, PGDiagnosticList* diagnostics);

// Bevel for the edit command (strict) and the modifier. Without `strict`, corners
// supported since the first version keep their result even where a face folds.
// The defaults give the bevel that saved scenes and recorded results rely on.
// A fully square profile would lay the curves of neighboring faces on top of each
// other along the edges of a beveled vertex.
constexpr double kSquarestPointProfile = 0.9;
struct BevelShape {
    double profile = 0.5;
    PGBevelCorner corner = PG_BEVEL_CORNER_SMOOTH;
    bool vertices = false; // the IDs name vertices
    bool carry = false;    // keep textures, seams and creases in place
    std::vector<PGVertexSource>* sources = nullptr;
    bool weighted = false; // each edge uses the width times its bevel weight
    bool exact = true;     // strips of different widths cross where they really do
    const std::unordered_map<uint64_t, float>* shares = nullptr; // used in place of the bevel weights, by edge ID
    bool custom(uint32_t segments) const { return vertices || profile != 0.5 || corner != PG_BEVEL_CORNER_SMOOTH || segments > 8; }
};
// The closed surface where a grid of values changes sign, inside being negative. Every edge has two faces.
PGStatus surfaceFromGrid(const uint8_t uuid[16], const std::vector<double>& phi, uint32_t nx, uint32_t ny, uint32_t nz, PGVec3d origin, double cell,
                         PGVec3d uvOrigin, double uvSpan, PGMeshRef* outMesh, PGDiagnosticList* outDiagnostics);
PGStatus bevelMeshEdges(PGMeshRef mesh, const uint64_t* edgeIDs, size_t edgeCount, double width, uint32_t segments,
                        bool strict, PGMeshRef* outMesh, PGRemapTable* outRemap, PGDiagnosticList* outDiagnostics, const BevelShape& shape = {});

// Affine matrices assembled via inverse(sourceWorld) * targetWorld can
// accumulate roundoff in their final row. Reject genuine perspective.
inline bool normalizeAffineRow(PGMat4d& m) {
    if (!isFinite(m) || std::abs(m.m[3]) > 1e-12 || std::abs(m.m[7]) > 1e-12 ||
        std::abs(m.m[11]) > 1e-12 || std::abs(m.m[15]-1) > 1e-12) return false;
    m.m[3] = m.m[7] = m.m[11] = 0;
    m.m[15] = 1;
    return true;
}

// Sampling only the deformation gradient at vertices misses folds between
// them. Compare actual wound faces before publishing the edited mesh.
inline PGStatus checkDeformedFaces(PGMeshRef source, PGMeshRef result, PGDiagnosticList* diagnostics) {
    for (const auto& face : source->faces) {
        if (dot(pg_mesh_face_normal(source, face.id), pg_mesh_face_normal(result, face.id)) < 0) {
            DiagBuilder errors;
            errors.add(PG_ERR_COLLISION, PG_DOMAIN_FACE, face.id, "Deformation would reverse a face. Reduce strength.");
            errors.flush(diagnostics);
            return PG_ERR_COLLISION;
        }
    }
    return PG_OK;
}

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

// Workers process disjoint ranges. Never unwind through libdispatch. Once
// all workers have joined, propagate the first failing slice to the C API.
template <size_t slices = 16, class Function>
void runGeometryRanges(uint32_t count, uint32_t threshold, Function&& function) {
#if defined(__APPLE__)
    if (count >= threshold) {
        using Fn = std::remove_reference_t<Function>;
        struct Context {
            Fn& work;
            uint32_t count;
            std::array<std::exception_ptr, slices> errors;
        } context{function, count, {}};
        dispatch_apply_f(slices, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0),
                         &context, [](void* raw, size_t slice) noexcept {
            auto& ctx = *static_cast<Context*>(raw);
            const uint64_t n = ctx.count;
            try {
                ctx.work(uint32_t(n * slice / slices), uint32_t(n * (slice + 1) / slices));
            } catch (...) {
                ctx.errors[slice] = std::current_exception();
            }
        });
        for (const auto& error : context.errors) {
            if (error) std::rethrow_exception(error);
        }
        return;
    }
#endif
    function(0, count);
}

} // namespace pg
