import Foundation
import simd
import PolyCore

/// Stable identity follows the nested emitter path. Pick IDs are transient per packet.
public struct RenderPlacement: Sendable, Equatable {
    public let localMatrix: simd_float4x4
    public let stableID: UInt64
    public let color: SIMD4<Float>
    public internal(set) var isSelected: Bool
    public internal(set) var pickID: UInt32
    /// Parity of reflected Relative Object Info boundaries only. Other
    /// reflections keep the ordinary mesh transform's winding correction.
    var reflectedObjectInfo = false

    public init(localMatrix: simd_float4x4, stableID: UInt64, color: SIMD4<Float> = .one,
                isSelected: Bool = false, pickID: UInt32 = 0) {
        self.localMatrix = localMatrix
        self.stableID = stableID
        self.color = color
        self.isSelected = isSelected
        self.pickID = pickID
    }

    func replacing(matrix: simd_float4x4, id: UInt64? = nil) -> Self {
        var result = Self(localMatrix: matrix, stableID: id ?? stableID, color: color)
        result.reflectedObjectInfo = reflectedObjectInfo
        return result
    }

    func nested(in parent: Self) -> Self {
        var result = Self(localMatrix: parent.localMatrix * localMatrix,
                          stableID: Self.child(stableID, of: parent.stableID), color: parent.color * color)
        result.reflectedObjectInfo = parent.reflectedObjectInfo != reflectedObjectInfo
        return result
    }

    func realize(_ prototype: MeshHandle, preciseMatrix: simd_double4x4? = nil) throws -> MeshHandle {
        let mesh = try prototype.applyTransform(preciseMatrix ?? localMatrix.placementMatrix).get().mesh
        guard reflectedObjectInfo, mesh.faceCount > 0 else { return mesh }
        // Restore the authored loops after the validated kernel transform.
        // Flip also carries corner layers and reorients transformed split normals.
        return try mesh.flipNormals().get().mesh
    }

    /// SplitMix finalizer. The namespace includes the owning socket and the
    /// outer emitter so that nested copies of a shared prototype stay distinct.
    static func child(_ element: UInt64, of parent: UInt64) -> UInt64 {
        var x = parent &+ 0x9e3779b97f4a7c15 &+ (element &* 0xd6e8feb86659fd93)
        x = (x ^ (x >> 30)) &* 0xbf58476d1ce4e5b9
        x = (x ^ (x >> 27)) &* 0x94d049bb133111eb
        return x ^ (x >> 31)
    }

    static func namespace(_ id: NodeID) -> UInt64 {
        withUnsafeBytes(of: id.rawValue.uuid) { bytes in
            bytes.reduce(0xcbf29ce484222325) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        }
    }
}

public struct GeometryInstanceSet: Sendable {
    public static let limit = 1_000_000
    static let realizationByteLimit = 1_073_741_824
    public let prototype: MeshHandle
    public let placements: [RenderPlacement]
    /// Number of Instance on Points boundaries remaining above this prototype.
    /// Placement transforms already include all ancestors for rendering.
    public internal(set) var depth: Int = 1
    public let bounds: BoundingBox3d
    public let generation: UInt64

    public init(prototype: MeshHandle, placements: [RenderPlacement]) throws {
        guard placements.count <= Self.limit else { throw PolyCoreError.invalidOperation("Placement limit exceeded.") }
        self.prototype = prototype
        self.placements = placements
        let box = prototype.bounds
        guard box.isValid else { throw PolyCoreError.invalidOperation("Empty instance prototype.") }
        let c = SIMD4<Float>(SIMD3<Float>(box.center), 1)
        let e = SIMD3<Float>(box.extents) * 0.5
        var low = SIMD3<Float>(repeating: .infinity)
        var high = -low
        var content = Hasher()
        content.combine(prototype.contentHashHex)
        for placement in placements {
            let m = placement.localMatrix
            let center = m * c
            let span = abs(m.columns.0) * e.x + abs(m.columns.1) * e.y + abs(m.columns.2) * e.z
            let a = center - span
            let b = center + span
            guard a.min().isFinite, b.max().isFinite, a.max().isFinite, b.min().isFinite,
                  m.columns.0.w == 0, m.columns.1.w == 0, m.columns.2.w == 0, m.columns.3.w == 1,
                  simd_determinant(m).isFinite, simd_determinant(m) != 0,
                  placement.color.x.isFinite, placement.color.y.isFinite,
                  placement.color.z.isFinite, placement.color.w.isFinite else {
                throw PolyCoreError.invalidOperation("Invalid or singular placement.")
            }
            low = simd_min(low, SIMD3(a.x,a.y,a.z))
            high = simd_max(high, SIMD3(b.x,b.y,b.z))
            content.combine(placement.stableID)
            if placement.reflectedObjectInfo { content.combine(true) }
            content.combine(placement.color)
            content.combine(m.columns.0)
            content.combine(m.columns.1)
            content.combine(m.columns.2)
            content.combine(m.columns.3)
        }
        bounds = BoundingBox3d(min: SIMD3<Double>(low), max: SIMD3<Double>(high))
        generation = UInt64(truncatingIfNeeded: content.finalize())
    }

    public var placementBytes: Int { placements.count * MemoryLayout<RenderPlacement>.stride }

    /// The graph emits an ordered list of prototypes. Bounds and budgets are
    /// evaluated for just the requested slice, before copying any mesh.
    public static func realize(_ sets: [Self], start: Int = 0, count: Int? = nil,
                               base: MeshHandle? = nil, maxTriangles: Int = MeshBudget.triangles) throws -> RealizedGeometry {
        let total = sets.reduce(0) { $0 + $1.placements.count }
        guard start >= 0, start <= total, count.map({ $0 >= 0 && $0 <= total - start }) ?? true else {
            throw PolyCoreError.invalidOperation("Realization range is outside the available placements.")
        }
        let stop = start + (count ?? total - start)
        let limit = min(maxTriangles, MeshBudget.triangles)
        // A previous pass may have realized only loose vertices or edges.
        // Keep the same nonempty base for budgeting and for the actual join.
        let base = base.flatMap { $0.vertexCount > 0 ? $0 : nil }
        var triangles = base.map(ModifierStackEvaluator.derivedTriangleCount(of:)) ?? 0
        var bytes = base?.estimatedMemoryBytes ?? 0
        var slices: [(Self, Range<Int>)] = []
        var offset = 0
        for set in sets {
            let end = offset + set.placements.count
            let lower = max(offset, start), upper = min(end, stop)
            defer { offset = end }
            guard lower < upper else { continue }
            let n = upper - lower
            let tris = ModifierStackEvaluator.derivedTriangleCount(of: set.prototype)
            guard triangles <= limit, tris <= (limit - triangles) / n,
                  set.prototype.estimatedMemoryBytes <= (Self.realizationByteLimit - bytes) / n else {
                throw PolyCoreError.geometryFailure(status: .limitExceeded,
                    message: "Realization exceeds the triangle or memory limit. Choose fewer placements.", diagnostics: [])
            }
            triangles += n * tris
            bytes += n * set.prototype.estimatedMemoryBytes
            slices.append((set, (lower-offset)..<(upper-offset)))
        }
        // A mesh can contain only loose vertices or edges. The byte budget
        // above still charges each copy even when it contributes no triangles.
        guard limit > 0, triangles <= limit, bytes <= Self.realizationByteLimit,
              base != nil || !slices.isEmpty else {
            throw PolyCoreError.invalidOperation("Invalid realized mesh size.")
        }
        let lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: bytes * 3), priority: .foreground)
        defer { lease.release() }
        var mapping: [RealizedGeometry.Source] = []
        // Binary carry avoids quadratic pairwise appends. Each level owns
        // at most one immutable intermediate and preserves emission order.
        var levels: [MeshHandle?] = []
        var faceOffset = 0
        func append(_ mesh: MeshHandle) throws {
            var pending = mesh
            var level = 0
            while level < levels.count, let previous = levels[level] {
                pending = try previous.join(secondary: pending).get().mesh
                levels[level] = nil
                level += 1
            }
            if level == levels.count { levels.append(pending) } else { levels[level] = pending }
        }
        if let base { try append(base); faceOffset = base.faceCount }
        for (set, range) in slices {
            for p in set.placements[range] {
                try Task.checkCancellation()
                let transformed = try p.realize(set.prototype)
                try append(transformed)
                mapping.append(.init(stableID: p.stableID, faces: faceOffset..<(faceOffset + transformed.faceCount), color: p.color))
                faceOffset += transformed.faceCount
            }
        }
        var merged: MeshHandle?
        for item in levels.reversed().compactMap({ $0 }) {
            if let prior = merged { merged = try prior.join(secondary: item).get().mesh }
            else { merged = item }
        }
        guard let result = merged else { throw PolyCoreError.invalidOperation("Select a nonempty realization range.") }
        return RealizedGeometry(mesh: result, sources: mapping)
    }
}

public struct RealizedGeometry: Sendable {
    public struct Source: Sendable, Equatable {
        public let stableID: UInt64
        public let faces: Range<Int>
        public let color: SIMD4<Float>
    }
    public let mesh: MeshHandle
    public let sources: [Source]
}

public struct RenderInstanceBatch: Sendable, Equatable {
    public let prototype: RenderInstance
    public let placements: [RenderPlacement]
    public let generation: UInt64
    /// Only evaluated sets with contiguous pick IDs and at most one focused copy
    /// can separate selection from the immutable placement records.
    public struct SharedPlacements: Sendable, Equatable {
        public let generation: UInt64
        public let selectedIndex: Int?
    }
    public internal(set) var sharedPlacements: SharedPlacements?

    /// Placed by a particle emitter, so there can be very many that touch by chance.
    public let isParticles: Bool

    public init(prototype: RenderInstance, placements: [RenderPlacement], generation: UInt64, isParticles: Bool = false) {
        self.prototype = prototype
        self.placements = placements
        self.generation = generation
        self.isParticles = isParticles
    }
}

extension simd_float4x4 {
    init(placement m: simd_double4x4) {
        self.init(SIMD4<Float>(m.columns.0), SIMD4<Float>(m.columns.1),
                  SIMD4<Float>(m.columns.2), SIMD4<Float>(m.columns.3))
    }

    public var placementMatrix: simd_double4x4 {
        simd_double4x4(SIMD4<Double>(columns.0), SIMD4<Double>(columns.1),
                      SIMD4<Double>(columns.2), SIMD4<Double>(columns.3))
    }
}
