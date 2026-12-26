#pragma once

// Cross field and lattice field over a triangle mesh, used by the quad
// remesher. The formulation follows Jakob, Tarini, Panozzo and
// Sorkine-Hornung, "Instant Field-Aligned Meshes" (2015): an extrinsically
// smoothed 4-RoSy orientation field, followed by a 4-PoSy position field with
// optional, spatially varying lattice spacing. Written from the paper.

#include "pg_mesh_internal.hpp"
#include <functional>

namespace pg::quad {

/// Raised when the caller's progress callback asks to stop.
struct Cancelled {};

/// Runs on the calling thread between parallel passes. Throws Cancelled.
using Checkpoint = std::function<void(double fraction)>;

/// What the lattice may do at a vertex.
enum class Lock : uint8_t {
    free,  // anywhere on the surface
    line,  // orientation follows `tangent`, lattice points stay on that line
    point  // a lattice point sits exactly on the vertex
};

struct FieldInput {
    std::vector<PGVec3d> position, normal;
    std::vector<double> area;
    PGAdjacency neighbors;
    std::vector<Lock> lock;
    std::vector<PGVec3d> tangent;    // unit, only read for Lock::line
    std::vector<PGVec3d> guide;      // preferred direction, zero when there is none
    std::vector<double> guideWeight; // relative to one neighbor
    std::vector<double> relativeSize; // local spacing multiplier, empty for uniform density
};

/// Coarse-to-fine solver. Output is identical for any number of workers: each
/// pass updates one independent set of vertices at a time.
class FieldSolver {
public:
    FieldSolver(FieldInput input, const Checkpoint& checkpoint);
    void solveOrientation(const Checkpoint& checkpoint);
    void solvePosition(double spacing, const Checkpoint& checkpoint);

    /// One unit vector per vertex, representing itself and its three quarter turns.
    const std::vector<PGVec3d>& orientation() const { return levels_.front().q; }
    /// The lattice point nearest to each vertex.
    const std::vector<PGVec3d>& latticePoint() const { return levels_.front().o; }
    const std::vector<double>& relativeSize() const { return levels_.front().relativeSize; }

private:
    struct Level {
        std::vector<PGVec3d> p, n, q, o, tangent, anchor, guide;
        std::vector<double> area, guideWeight, relativeSize;
        std::vector<Lock> lock;
        PGAdjacency adjacency;
        std::vector<float> weight;                 // parallel to adjacency.items
        std::vector<std::vector<uint32_t>> passes; // independent sets
        std::vector<uint32_t> parent;              // vertex in the next coarser level
    };
    static Level coarsen(Level& fine);
    static void makePasses(Level& level);
    std::vector<Level> levels_;
};

} // namespace pg::quad
