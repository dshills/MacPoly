#pragma once

#include "pg_sculpt_validation.hpp"
#include <cmath>
#include <optional>
#include <tuple>
#include <limits>

// A picture with its smaller copies, so that a coarse surface does not pick single pixels out of a fine picture.
struct PGSculptStampOpaque {
    struct Level { uint32_t width, height; std::vector<float> pixels; };
    std::atomic<uint32_t> refCount{1};
    std::vector<Level> levels;

    // u and v repeat outside 0 to 1. `texels` is the spacing of the samples in pixels of the full picture.
    double sample(double u, double v, double texels) const;
};

struct PGSculptSessionOpaque {
    bool level{false}; // of a multiresolution sculpt
    PGMeshOpaque* original{nullptr};
    PGMeshOpaque* working{nullptr};
    pg::TriangleBVH bvh;
    std::vector<uint8_t> locked;
    std::vector<uint32_t> parent;
    PGAdjacency vertexLeaves;
    std::vector<std::vector<uint32_t>> vertNeighbors;
    std::vector<std::vector<uint32_t>> vertFaces;
    std::vector<PGVec3d> vertNormals;

    // Cached patch for Grab brush within a stroke
    struct GrabItem {
        uint32_t vi;
        double weight;
        bool mirrorSide; // true if controlled by mirrored cursor
        bool onSymPlane;
    };
    // The part that Pose turns, found once at the start of the stroke.
    struct PoseItem {
        uint32_t vi;
        double weight, mirrorWeight;
        PGVec3d start;
    };
    struct Pose {
        std::vector<PoseItem> items;
        PGVec3d pivot{}, mirrorPivot{}, grab{};
        bool onSymPlane{false};
    };
    struct Pass {
        PGSculptStrokeState stroke{};
        bool grabActive{false}, grabOnPlane{false};
        std::vector<GrabItem> grabPatch;
        std::optional<Pose> pose;
    };
    std::vector<Pass> passes{1};
    uint32_t pass{0};
    Pass& now() { return passes[pass]; }
    void restart() { passes[pass] = {}; }

    PGSculptOptions options{};
    bool hasOptions{false};

    // Built when an option or brush first needs them. They describe the surface at the start of the session.
    std::vector<PGVec3d> startNormals;
    bool touched{false};
    void needStartNormals() {
        if (startNormals.empty()) startNormals = touched ? pg::computeVertexNormals(*original) : vertNormals;
    }
    std::vector<float> layer;
    std::vector<uint8_t> border;       // 0 on an open border, 1 next to it, 2 elsewhere
    std::vector<uint64_t> part;        // lowest vertex ID of the connected part
    std::vector<float> crease;         // NaN until measured
    double creaseReach{0};

    // Marks for walking a dirty region without a hash table.
    std::vector<uint32_t> faceMark, vertexMark;
    uint32_t mark{0};
    uint32_t nextMark() {
        if (faceMark.empty()) { faceMark.assign(working->faces.size(), 0); vertexMark.assign(working->vertices.size(), 0); }
        if (++mark == 0) { std::fill(faceMark.begin(), faceMark.end(), 0); std::fill(vertexMark.begin(), vertexMark.end(), 0); mark = 1; }
        return mark;
    }

    void setStamp(PGSculptStampRef stamp) {
        if (stamp) stamp->refCount.fetch_add(1);
        pg_sculpt_stamp_release(options.stamp);
        options.stamp = stamp;
    }

    ~PGSculptSessionOpaque() {
        if (original) pg_mesh_release(original);
        if (working) pg_mesh_release(working);
        pg_sculpt_stamp_release(options.stamp);
    }
};

namespace pg {

constexpr double kSymPlaneEps = 1e-5;

inline PGVec3d mirrorX(const PGVec3d& p) { return {-p.x, p.y, p.z}; }

// Just beside the plane of symmetry, to find what lies on one half.
inline PGVec3d besidePlane(const PGVec3d& p, double side, double radius) { return {side * 0.01 * radius, p.y, p.z}; }

inline double smoothRamp(double low, double high, double x) {
    const double t = std::clamp((x - low) / (high - low), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

// Soft smooth cubic falloff in [0, 1]
inline double brushFalloff(double dist, double radius) {
    if (radius <= 1e-12 || dist >= radius) return 0.0;
    double t = 1.0 - (dist / radius);
    return t * t * (3.0 - 2.0 * t);
}

struct SculptDab {
    PGSculptBrush brush;
    PGVec3d position, previous, normal;
    double radius, strength, pressure;
    bool symmetryX, frontFaceOnly;
    PGVec3d view;
    bool invert;
};

// How strongly a point sits in a hollow (positive) or on a ridge (negative). 1 is a
// bend with a radius of `reach`, whatever the size of the faces.
template<class Neighbors>
double creaseAt(const PGMeshOpaque& mesh, uint32_t vi, const PGVec3d& normal, const Neighbors& neighbors, double reach) {
    if (neighbors.empty()) return 0;
    const auto& p = mesh.vertices[vi].position;
    PGVec3d sum{0, 0, 0};
    double square = 0;
    for (uint32_t n : neighbors) {
        const auto d = sub(mesh.vertices[n].position, p);
        sum = add(sum, d);
        square += lengthSq(d);
    }
    return square > 1e-30 ? 2 * dot(sum, normal) / square * reach : 0;
}
inline double creaseReachOf(const PGMeshOpaque& mesh) {
    const auto& b = mesh.cachedBounds;
    return b.valid ? 0.02 * dist(b.min, b.max) : 0;
}

PGVec3d closestOnTriangle(const PGVec3d& p, const PGVec3d& a, const PGVec3d& b, const PGVec3d& c);

// 0 to 1 for one vertex, from the automatic masks that are switched on.
double autoMaskAt(PGSculptSessionOpaque& session, uint32_t vi, bool mirrorSide, bool onSymPlane);
// Remember what lies under the start of the stroke.
void startStroke(PGSculptSessionOpaque& session, const SculptDab& dab);
// The value of the stamp for one vertex, 1 without a stamp.
struct StampFrame {
    const PGSculptStampOpaque* stamp{nullptr};
    PGVec3d center, right, up;
    double scale{1}, offset{0}, texels{1}, cosine{1}, sine{0};
    double at(const PGVec3d& p, bool mirrored) const {
        if (!stamp) return 1;
        const auto q = sub(mirrored ? mirrorX(p) : p, center);
        const double x = dot(q, right), y = dot(q, up) + offset;
        return stamp->sample(0.5 + 0.5 * (x * cosine + y * sine) / scale, 0.5 - 0.5 * (y * cosine - x * sine) / scale, texels);
    }
};
StampFrame stampFrame(PGSculptSessionOpaque& session, const SculptDab& dab, const PGVec3d& center, const std::vector<uint32_t>& candidates);

// The brushes with their own way of moving the surface. Each appends the vertices it moved.
// Layer takes the weight of the brush and the share of the full height that a vertex may reach.
void layerDab(PGSculptSessionOpaque&, const SculptDab&, const std::vector<std::tuple<uint32_t, double, double>>& weights, std::vector<uint32_t>& dirty);
void slideRelaxDab(PGSculptSessionOpaque&, const SculptDab&, const std::vector<std::tuple<uint32_t, double, bool, bool>>& weights, std::vector<uint32_t>& dirty);
void faceSetDab(PGSculptSessionOpaque&, const SculptDab&);
void poseDab(PGSculptSessionOpaque&, const SculptDab&, std::vector<uint32_t>& dirty);
void findPose(PGSculptSessionOpaque&, const SculptDab&);

struct SculptRefusal : std::runtime_error {
    using std::runtime_error::runtime_error;
};

} // namespace pg
