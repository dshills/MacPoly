import Foundation
import PolyCore
import PolyGeometry
import simd

/// The emitting mesh of one frame, in its own space, ready to pick birthplaces from.
struct ParticleSurface: Sendable {
    let points: [SIMD3<Double>]
    let triangles: [SIMD3<Int32>]
    private let normals: [SIMD3<Double>]
    private let volume: ParticleVolume?

    init(_ mesh: MeshHandle, origin: ParticleEmitter.Origin) throws {
        guard !mesh.isReadOnlyPreview else { throw SimulationCacheError("The mesh is only a preview. Load the full mesh first.") }
        var mesh = mesh
        if origin != .points, mesh.faces.contains(where: { $0.cornerCount != 3 }), case .success(let split) = mesh.commitTriangulate() { mesh = split.mesh }
        // Its records are its own memory.
        defer { withExtendedLifetime(mesh) {} }
        points = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        var indices = [UInt64: Int32](minimumCapacity: points.count)
        for (index, vertex) in mesh.vertices.enumerated() { indices[vertex.id] = Int32(index) }
        let corners = mesh.corners
        var triangles = [SIMD3<Int32>]()
        triangles.reserveCapacity(mesh.faceCount)
        for face in mesh.faces where face.cornerCount >= 3 {
            let start = Int(face.cornerStart)
            for next in 1..<Int(face.cornerCount) - 1 {
                guard let a = indices[corners[start].vertexID], let b = indices[corners[start + next].vertexID],
                      let c = indices[corners[start + next + 1].vertexID] else { continue }
                triangles.append([a, b, c])
            }
        }
        self.triangles = triangles
        if origin == .points {
            guard !points.isEmpty else { throw SimulationCacheError("The mesh has no points to give off particles.") }
            var sums = [SIMD3<Double>](repeating: .zero, count: points.count)
            for t in triangles {
                let a = points[Int(t.x)], n = simd_cross(points[Int(t.y)] - a, points[Int(t.z)] - a)
                for i in 0..<3 { sums[Int(t[i])] += n }
            }
            normals = sums
        } else {
            guard !triangles.isEmpty else { throw SimulationCacheError("The mesh has no faces to give off particles. Add faces, or use its points.") }
            normals = []
        }
        volume = origin == .volume ? try ParticleVolume(points, triangles) : nil
    }

    /// Running sums of the triangles' areas once `linear` has scaled them.
    func areas(_ linear: simd_double3x3) throws -> [Double] {
        var sum = 0.0
        let result = triangles.map { t -> Double in
            let a = points[Int(t.x)]
            sum += simd_length(simd_cross(linear * (points[Int(t.y)] - a), linear * (points[Int(t.z)] - a)))
            return sum
        }
        guard sum.isFinite, sum > 0 else { throw SimulationCacheError("The mesh has no surface to give off particles. Check its scale.") }
        return result
    }

    /// Where a particle is born, how fast the surface moves there, and which way is out. `other` is the same mesh at the end of the
    /// frame, `share` how much of the frame has passed and `seconds` how long it lasts.
    func place(_ birth: UInt32, seed: UInt64, origin: ParticleEmitter.Origin, areas: [Double], from world: simd_double4x4, to later: simd_double4x4,
               other: ParticleSurface?, share: Double, seconds: Double) -> (position: SIMD3<Double>, velocity: SIMD3<Double>, normal: SIMD3<Double>) {
        func at(_ index: Int32) -> (SIMD3<Double>, SIMD3<Double>) {
            let p = points[Int(index)]
            return (p.transformed(world), (other?.points[Int(index)] ?? p).transformed(later))
        }
        func result(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ normal: SIMD3<Double>, up: Bool = false) -> (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>) {
            let length = simd_length(normal)
            return (a + (b - a) * share, seconds > 0 ? (b - a) / seconds : .zero, length > 1e-300 && length.isFinite ? normal / length : [0, 1, 0])
        }
        let turn = world.upperLeft3x3
        func mix(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> { a + (b - a) * share }
        switch origin {
        case .points:
            let index = Int32(min(points.count - 1, Int(ParticleRandom.unit(seed, birth, .face) * Double(points.count))))
            let (a, b) = at(index)
            // Normals turn with the inverse transpose. The cofactors do without a division, and mirroring turns them back.
            func out(_ n: SIMD3<Double>, _ m: simd_double3x3) -> SIMD3<Double> {
                let c = m.columns
                return (simd_cross(c.1, c.2) * n.x + simd_cross(c.2, c.0) * n.y + simd_cross(c.0, c.1) * n.z) * (simd_determinant(m) < 0 ? -1 : 1)
            }
            let n = normals[Int(index)]
            return result(a, b, mix(out(n, turn), out(other?.normals[Int(index)] ?? n, later.upperLeft3x3)))
        case .faces:
            let pick = ParticleRandom.unit(seed, birth, .face) * areas[areas.count - 1]
            var low = 0, high = areas.count - 1
            while low < high { let middle = (low + high) / 2; if areas[middle] > pick { high = middle } else { low = middle + 1 } }
            let t = triangles[low], root = ParticleRandom.unit(seed, birth, .across).squareRoot(), v = ParticleRandom.unit(seed, birth, .along)
            let w = SIMD3(1 - root, root * (1 - v), root * v), (a0, a1) = at(t.x), (b0, b1) = at(t.y), (c0, c1) = at(t.z)
            func corner(_ p: SIMD3<Double>, _ q: SIMD3<Double>) -> SIMD3<Double> { p + (q - p) * share }
            let a = corner(a0, a1), normal = simd_cross(corner(b0, b1) - a, corner(c0, c1) - a) * (simd_determinant(turn) < 0 ? -1 : 1)
            return result(a0 * w.x + b0 * w.y + c0 * w.z, a1 * w.x + b1 * w.y + c1 * w.z, normal)
        case .volume:
            let p = volume!.point(birth, seed: seed)
            return result(p.transformed(world), p.transformed(later), mix(turn.columns.1, later.upperLeft3x3.columns.1))
        }
    }
}

/// Picks points evenly from the inside of a closed mesh.
struct ParticleVolume: Sendable {
    private let collider: PhysicsMeshCollider
    private let lower: SIMD3<Double>, cell: SIMD3<Double>
    /// Cells that reach inside.
    private let cells: [SIMD3<Int32>]
    private let middle: SIMD3<Double>

    init(_ points: [SIMD3<Double>], _ triangles: [SIMD3<Int32>]) throws {
        collider = try PhysicsMeshCollider(points: points, triangles: triangles, prefersHull: false)
        guard collider.isClosed else { throw SimulationCacheError("Only a closed mesh has an inside. Close its holes, or give off particles from the faces.") }
        let low = points.reduce(points[0], simd_min), high = points.reduce(points[0], simd_max), count = 24
        lower = low
        cell = (high - low) / Double(count)
        let reach = simd_length(cell) / 2, size = cell, shape = collider
        var found = [Bool](repeating: false, count: count * count * count)
        found.withUnsafeMutableBufferPointer { buffer in
            let out = ParticleBuffer(pointer: buffer)
            DispatchQueue.concurrentPerform(iterations: count) { z in
                for y in 0..<count { for x in 0..<count {
                    let p = low + (SIMD3(Double(x), Double(y), Double(z)) + 0.5) * size
                    // Far inside there is no surface within reach.
                    let near = shape.closest(to: p, PhysicsPose(), limit: .greatestFiniteMagnitude.squareRoot())
                    out.pointer[(z * count + y) * count + x] = (near?.distance ?? .infinity) < reach
                } }
            }
        }
        cells = found.indices.filter { found[$0] }.map { SIMD3(Int32($0 % count), Int32($0 / count % count), Int32($0 / count / count)) }
        middle = points[Int(triangles[0].x)]
    }

    func point(_ birth: UInt32, seed: UInt64) -> SIMD3<Double> {
        guard !cells.isEmpty else { return middle }
        for attempt in 0..<256 as Range<UInt64> {
            let pick = cells[min(cells.count - 1, Int(ParticleRandom.unit(seed, birth, .cell, attempt) * Double(cells.count)))]
            let inside = SIMD3(ParticleRandom.unit(seed, birth, .across, attempt), ParticleRandom.unit(seed, birth, .along, attempt),
                               ParticleRandom.unit(seed, birth, .depth, attempt))
            let p = lower + (SIMD3<Double>(pick) + inside) * cell
            if let near = collider.closest(to: p, PhysicsPose(), limit: .greatestFiniteMagnitude.squareRoot()), near.distance <= 0 { return p }
        }
        return middle
    }
}
