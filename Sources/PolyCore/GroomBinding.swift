import Foundation
import simd
import PolyGeometry

/// A local, deformation-aware root frame. Bind to stable identifiers rather
/// than the display triangle index, whose ordering changes with material slots
/// and may change when an interpolated quad becomes non-planar.
struct GroomFrame {
    let origin: SIMD3<Double>
    let basis: simd_double3x3
    let vertices: simd_double3x3

    init(mesh: MeshHandle, guide: GroomGuide) throws {
        let root = guide.root
        var face = PGFaceRecord()
        guard pg_mesh_find_face(mesh.rawRef, root.faceID, &face) else { throw GroomError.invalidRoot(guide.id) }
        var matched = SIMD3<Int>(repeating: -1)
        let corners = mesh.corners
        for i in 0..<Int(face.cornerCount) {
            let corner = corners[Int(face.cornerStart) + i]
            for k in 0..<3 where corner.id == root.cornerIDs[k] && corner.vertexID == root.vertexIDs[k] {
                matched[k] = i
            }
        }
        let n = Int(face.cornerCount)
        guard matched.x >= 0, matched.y >= 0, matched.z >= 0,
              (matched.y + n - matched.x) % n < (matched.z + n - matched.x) % n else {
            throw GroomError.invalidRoot(guide.id)
        }
        let a = try mesh.groomPosition(root.vertexIDs.x)
        let b = try mesh.groomPosition(root.vertexIDs.y)
        let c = try mesh.groomPosition(root.vertexIDs.z)
        let cross = simd_cross(b - a, c - a)
        guard simd_length_squared(cross) > 1e-28 else { throw GroomError.invalidRoot(guide.id) }
        let z = simd_normalize(cross), x = simd_normalize(b - a)
        basis = simd_double3x3(columns: (x, simd_cross(z, x), z))
        vertices = simd_double3x3(columns: (a, b, c))
        origin = vertices * root.barycentric
    }
}

private extension MeshHandle {
    func groomPosition(_ id: UInt64) throws -> SIMD3<Double> {
        var vertex = PGVertexRecord()
        guard pg_mesh_find_vertex(rawRef, id, &vertex) else { throw GroomError.noSurface }
        return SIMD3<Double>(pgVec3d: vertex.position)
    }
}

struct GroomSampler {
    var state: UInt64
    mutating func uniform() -> Double {
        state &+= 0x9E3779B97F4A7C15
        var v = state
        v = (v ^ (v >> 30)) &* 0xBF58476D1CE4E5B9
        v = (v ^ (v >> 27)) &* 0x94D049BB133111EB
        return Double((v ^ (v >> 31)) >> 11) * 0x1p-53
    }
    mutating func barycentric() -> SIMD3<Double> {
        let u = sqrt(uniform()), v = uniform()
        return SIMD3(1 - u, u * (1 - v), u * v)
    }
}

public struct GroomRebind: Sendable {
    public let groom: GroomResource
    public let maximumDistance: Double
    public let meanDistance: Double
}

/// Solver handoff for P12. The first point is the pin, all coordinates are
/// in emitter space. Child identities never depend on evaluation order.
public struct GroomStrand: Sendable, Equatable {
    public let guideID: UInt64
    public let childIndex: Int
    public let points: [SIMD3<Double>]
    public let radius: Double

    public init(guideID: UInt64, childIndex: Int, points: [SIMD3<Double>], radius: Double) {
        self.guideID = guideID
        self.childIndex = childIndex
        self.points = points
        self.radius = radius
    }
}

public extension GroomResource {
    /// An editable layer may exist before its first root is planted. Binding
    /// zero guides by mistake still fails in the existing distributed API.
    static func empty(on mesh: MeshHandle, children: Int = 0, clump: Float = 0,
                      materialSlot: UInt32 = 0) throws -> Self {
        guard mesh.faceCount > 0, !mesh.isReadOnlyPreview else { throw GroomError.noSurface }
        return try Self(guides: [], children: children, clump: clump, materialSlot: materialSlot)
    }

    private func validateAppend(to mesh: MeshHandle, count: Int, length: Double,
                                radius: Double, segments: Int) throws -> UInt64 {
        let last = guides.last?.id ?? 0
        guard count > 0, count <= 100_000 - guides.count, (1...32).contains(segments),
              (1e-6...1e6).contains(length), (1e-7...100).contains(radius),
              UInt64(count) <= UInt64.max - last else { throw GroomError.invalidSettings }
        guard count * segments * (children + 1) <= 500_000 - segmentCount else { throw GroomError.segmentBudget }
        // Do not append to a groom that has lost a previous attachment.
        for guide in guides { _ = try GroomFrame(mesh: mesh, guide: guide) }
        return last
    }

    /// Preserve every existing ID and edited point. Consecutive equal-sized
    /// batches get independent deterministic distributions even with one seed.
    func addingGuides(on mesh: MeshHandle, count: Int, length: Double, radius: Double,
                      segments: Int = 4, seed: UInt64 = 1) throws -> Self {
        let last = try validateAppend(to: mesh, count: count, length: length, radius: radius, segments: segments)
        let batch = try Self.bind(to: mesh, count: count, length: length, radius: radius, segments: segments,
            children: children, clump: clump, materialSlot: materialSlot, seed: seed &+ (last &* 0xD1342543DE82EF95))
        if guides.isEmpty, shape == .plain { return batch }
        var updated = guides
        updated.reserveCapacity(guides.count + count)
        for guide in batch.guides {
            updated.append(.init(id: last + guide.id, root: guide.root, points: guide.points,
                                 radius: guide.radius, density: guide.density))
        }
        return try Self(guides: updated, children: children, clump: clump, materialSlot: materialSlot, shape: shape)
    }

    /// Surface hits are local to the evaluated emitter. Reject stale hits rather
    /// than silently pinning them to a different triangle or an earlier pose.
    func planting(on mesh: MeshHandle, hits: [SurfaceHit], length: Double, radius: Double,
                  segments: Int = 4) throws -> Self {
        let last = try validateAppend(to: mesh, count: hits.count, length: length, radius: radius, segments: segments)
        let points = (1...segments).map { SIMD3<Float>(0, 0, Float(length * Double($0) / Double(segments))) }
        var updated = guides
        updated.reserveCapacity(guides.count + hits.count)
        for (i, hit) in hits.enumerated() {
            let id = last + UInt64(i + 1)
            let root = try Self.root(for: hit, on: mesh, id: id)
            let guide = GroomGuide(id: id, root: root, points: points, radius: Float(radius), density: 1)
            let frame = try GroomFrame(mesh: mesh, guide: guide)
            guard simd_distance(frame.origin, hit.point) <= 1e-8 * max(1, simd_length(hit.point)) else {
                throw GroomError.invalidRoot(id)
            }
            updated.append(guide)
        }
        return try Self(guides: updated, children: children, clump: clump, materialSlot: materialSlot, shape: shape)
    }

    internal static func root(for hit: SurfaceHit, on mesh: MeshHandle, id: UInt64) throws -> GroomRoot {
        var face = PGFaceRecord()
        guard pg_mesh_find_face(mesh.rawRef, hit.faceID, &face) else { throw GroomError.invalidRoot(id) }
        var vertices = SIMD3<UInt64>.zero
        for j in 0..<Int(face.cornerCount) {
            let c = mesh.corners[Int(face.cornerStart) + j]
            for k in 0..<3 where hit.cornerIDs[k] == c.id { vertices[k] = c.vertexID }
        }
        return GroomRoot(faceID: hit.faceID, cornerIDs: hit.cornerIDs, vertexIDs: vertices,
                         barycentric: hit.barycentric, restPoint: hit.point)
    }

    static func bind(to mesh: MeshHandle, count: Int, length: Double, radius: Double, segments: Int = 4,
                     children: Int = 0, clump: Float = 0, materialSlot: UInt32 = 0, seed: UInt64 = 1) throws -> Self {
        guard (1...100_000).contains(count), (1...32).contains(segments), (0...16).contains(children),
              (1e-6...1e6).contains(length), (1e-7...100).contains(radius) else { throw GroomError.invalidSettings }
        guard count * (children + 1) * segments <= 500_000 else { throw GroomError.segmentBudget }
        let display = try mesh.triangulateDisplay().get().displayMesh
        let corners = mesh.corners
        let indices = display.indices
        let lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: indices.count * 8 + corners.count * 8))
        defer { withExtendedLifetime((lease, display, mesh)) {} }
        var faceIDs = Array(repeating: UInt64(0), count: corners.count)
        for face in mesh.faces {
            for i in 0..<Int(face.cornerCount) { faceIDs[Int(face.cornerStart) + i] = face.id }
        }
        var area = 0.0
        var cdf: [(Double, Int)] = []
        cdf.reserveCapacity(indices.count / 3)
        func positions(_ i: Int) throws -> simd_double3x3 {
            let a = try mesh.groomPosition(corners[Int(indices[i])].vertexID)
            let b = try mesh.groomPosition(corners[Int(indices[i+1])].vertexID)
            let c = try mesh.groomPosition(corners[Int(indices[i+2])].vertexID)
            return simd_double3x3(columns: (a, b, c))
        }
        for i in stride(from: 0, to: indices.count, by: 3) {
            let (a, b, c) = try positions(i).columns
            let twiceArea = simd_length(simd_cross(b - a, c - a))
            if twiceArea > 1e-14 {
                area += twiceArea
                cdf.append((area, i))
            }
        }
        guard area.isFinite, area > 0 else { throw GroomError.noSurface }
        let points = (1...segments).map { SIMD3<Float>(0, 0, Float(length * Double($0) / Double(segments))) }
        var sampler = GroomSampler(state: seed)
        var guides = [GroomGuide]()
        guides.reserveCapacity(count)
        var cursor = 0
        for k in 0..<count {
            let target = area * (Double(k) + sampler.uniform()) / Double(count)
            while cursor + 1 < cdf.count && cdf[cursor].0 < target { cursor += 1 }
            let i = cdf[cursor].1
            let a = corners[Int(indices[i])], b = corners[Int(indices[i+1])], c = corners[Int(indices[i+2])]
            let bary = sampler.barycentric()
            let root = GroomRoot(faceID: faceIDs[Int(indices[i])], cornerIDs: SIMD3(a.id, b.id, c.id),
                                 vertexIDs: SIMD3(a.vertexID, b.vertexID, c.vertexID), barycentric: bary,
                                 restPoint: try positions(i) * bary)
            guides.append(GroomGuide(id: UInt64(k + 1), root: root, points: points,
                                     radius: Float(radius), density: 1))
        }
        return try Self(guides: guides, children: children, clump: clump, materialSlot: materialSlot)
    }

    /// Explicit and atomic. Use an optional posed mesh to project the last
    /// valid roots instead of projecting from their original rest positions.
    func rebound(to mesh: MeshHandle, maxDistance: Double, from source: MeshHandle? = nil) throws -> GroomRebind {
        guard !guides.isEmpty else { throw GroomError.noGuides }
        guard maxDistance.isFinite, maxDistance > 0 else { throw GroomError.invalidSettings }
        let index = try mesh.makeSurfaceIndex().get()
        var next = guides
        var sum = 0.0, maximum = 0.0
        for i in guides.indices {
            let guide = guides[i]
            let query = try source.map { try GroomFrame(mesh: $0, guide: guide).origin } ?? guide.root.restPoint
            guard let hit = index.nearest(to: query, maxDistance: maxDistance) else {
                throw GroomError.rebindFailed(guide.id, maxDistance)
            }
            next[i].root = try Self.root(for: hit, on: mesh, id: guide.id)
            _ = try GroomFrame(mesh: mesh, guide: next[i])
            sum += hit.distance
            maximum = max(maximum, hit.distance)
        }
        return GroomRebind(groom: try Self(guides: next, children: children, clump: clump, materialSlot: materialSlot, shape: shape),
                           maximumDistance: maximum, meanDistance: sum / Double(guides.count))
    }

    func deformed(on mesh: MeshHandle, includeChildren: Bool = true) throws -> [GroomStrand] {
        let frames = try guides.map { try GroomFrame(mesh: mesh, guide: $0) }
        let copies = includeChildren ? children : 0
        // Brushes and the solver work on the guides as they were combed.
        func bent(_ points: [SIMD3<Double>], _ line: [SIMD3<Double>], _ strand: Int, _ id: UInt64) -> [SIMD3<Double>] {
            guard includeChildren, shape != .plain else { return points }
            var sampler = GroomSampler(state: id &* 0x9E37_79B9 &+ UInt64(strand) &+ 5)
            return shape.bend(points, around: line, strand: strand, sampler: &sampler)
        }
        var strands = [GroomStrand]()
        strands.reserveCapacity(guides.count * (copies + 1))
        for (i, guide) in guides.enumerated() {
            let frame = frames[i]
            let parent = [frame.origin] + guide.points.map { frame.origin + frame.basis * SIMD3<Double>($0) }
            var sampler = GroomSampler(state: guide.id)
            if sampler.uniform() < Double(guide.density) || !includeChildren {
                strands.append(.init(guideID: guide.id, childIndex: 0, points: bent(parent, parent, 0, guide.id), radius: Double(guide.radius)))
            }
            guard copies > 0 else { continue }
            // The stratified sampler emits guides in triangle order. Seek
            // nearby guides on that triangle without an all-pairs search.
            let neighbors = (max(0, i-8)..<min(i+9, guides.count)).filter {
                $0 != i && guides[$0].root.cornerIDs == guide.root.cornerIDs &&
                    guides[$0].points.count == guide.points.count
            }
            for child in 1...copies {
                let density = sampler.uniform(), weight = 0.05 + 0.4 * sampler.uniform()
                let neighbor = neighbors.isEmpty ? i : neighbors[(child - 1) % neighbors.count]
                let other = neighbor == i ? sampler.barycentric() : guides[neighbor].root.barycentric
                guard density < Double(guide.density) else { continue }
                let origin = frame.vertices * (guide.root.barycentric * (1 - weight) + other * weight)
                var points = [origin]
                for j in guide.points.indices {
                    let t = Double(j+1) / Double(guide.points.count)
                    let delta = SIMD3<Double>(guides[neighbor].points[j] - guide.points[j])
                    let shift = origin - frame.origin + frame.basis * delta * weight
                    points.append(parent[j+1] + shift * (1 - Double(clump) * t))
                }
                strands.append(.init(guideID: guide.id, childIndex: child, points: bent(points, parent, child, guide.id), radius: Double(guide.radius) * 0.7))
            }
        }
        return strands
    }
}
