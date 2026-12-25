import Foundation
import os
import PolyCore
import PolyGeometry
import simd

/// The emitters and obstacles of a bake as triangles in the cells of its box, frame by frame.
struct VolumeShapes {
    struct Triangles {
        var points: [SIMD3<Double>]
        var indices: [Int32]
        /// Encloses its inside without a gap. Everything else is a thin shell.
        var isClosed: Bool
    }

    /// One source at one frame. Points are in cells from the corner of the box.
    struct Shape {
        var points: [SIMD3<Double>]
        var topology: Int
    }

    struct Frame {
        var shapes: [Shape]
        /// Against gravity, in the axes of the box.
        var up: SIMD3<Float>
        /// Metres along each side of a cell.
        var cell: SIMD3<Double>
    }

    private let setup: VolumeSetup
    private var sampler: PhysicsSampler
    /// Objects whose mesh is the same on every frame.
    private var plain = [ObjectID: Int]()
    /// The scene for everything else: modifiers, bones, shape keys and solved cloth.
    private let bent: [ObjectID]
    private var bentScene: DocumentSnapshot
    private let evaluator = SceneEvaluator()
    /// Triangles that shapes refer to by number. Only those of the last two frames are kept, because a mesh can get new
    /// faces on every frame.
    private(set) var topologies = [Int: Triangles]()
    private var topologyCount = 0
    private var lastUsed = Set<Int>()
    private var known = [ObjectID: (indices: [Int32], topology: Int)]()

    init(_ setup: VolumeSetup) throws {
        self.setup = setup
        let snapshot = setup.snapshot, sources = setup.sources
        sampler = setup.sampler(placing: [setup.id] + sources)
        bent = sources.filter { id in
            guard let object = snapshot.objects[id] else { return false }
            return !PhysicsShapeReader.isPlain(object, in: snapshot) || snapshot.meshMotion(for: id, clipID: setup.clipID) != nil
        }
        bentScene = snapshot
        // Hidden objects give off smoke as well. The evaluator would leave them out.
        for id in sources {
            bentScene.objects[id]?.viewportVisible = true
            bentScene.objects[id]?.renderVisible = true
        }
        for id in snapshot.collections.keys {
            bentScene.collections[id]?.viewportVisible = true
            bentScene.collections[id]?.renderVisible = true
        }
        bentScene.sceneLayout?.updateScene { $0.updateLayer { layer in
            layer.isolatedCollectionID = nil
            for id in Array(layer.collections.keys) {
                layer.collections[id]?.viewportVisible = true
                layer.collections[id]?.renderVisible = true
            }
        } }
        bentScene.volumeBakes = [:]
        for id in snapshot.objects.keys where snapshot.objects[id]?.volume != nil { bentScene.objects[id]?.volume = nil }
        if snapshot.propertyAnimation?.isEmpty != false {
            // Leave out meshes that nothing here needs.
            let needed = setup.scene.closure(bent + snapshot.standingShapes, following: setup.scene.shapers)
            for (id, object) in snapshot.objects where object.kind.meshData != nil && !needed.contains(id) && snapshot.curveSource(for: id) == nil {
                bentScene.objects[id]?.kind = .empty
            }
        }
        for id in sources where !bent.contains(id) {
            guard let object = snapshot.objects[id], let data = object.kind.meshData, let mesh = snapshot.meshes[data.meshID] else { continue }
            var triangles = Triangles(points: [], indices: [], isClosed: false)
            Self.append(mesh, moved: matrix_identity_double4x4, to: &triangles)
            guard !triangles.indices.isEmpty else { throw SimulationCacheError("‘\(object.name)’ has no faces. Add geometry, or pick another object.") }
            triangles.isClosed = Self.isClosed(triangles)
            plain[id] = add(triangles)
        }
    }

    mutating func frame(_ frame: Int) throws -> Frame {
        try Task.checkCancellation()
        let tick = setup.scene.tick(frame), sample = try sampler.sample(tick), box = try setup.box(at: frame, sample)
        let size = setup.volume.size, counts = SIMD3<Double>(Double(setup.dimensions.x), Double(setup.dimensions.y), Double(setup.dimensions.z))
        let perCell = size / counts, sides = SIMD3(simd_length(box.columns.0), simd_length(box.columns.1), simd_length(box.columns.2))
        // World to cells: into the space of the box, from its corner, then divided by the size of a cell.
        var toCells = simd_double4x4(diagonal: SIMD4(1 / perCell, 1))
        toCells.columns.3 = SIMD4(counts / 2, 1)
        toCells *= box.inverse

        var triangles = [ObjectID: Triangles]()
        if !bent.isEmpty {
            let packet = try Self.evaluate(bentScene, with: evaluator, clipID: setup.clipID, tick: tick)
            for id in bent { triangles[id] = try Self.triangles(of: id, in: packet, name: setup.snapshot.objects[id]?.name ?? "?") }
        }
        let shapes = try setup.sources.map { id -> Shape in
            var shape: Shape
            if let topology = plain[id] {
                guard let world = sample.worlds[id] else { throw SimulationCacheError("‘\(setup.snapshot.objects[id]?.name ?? "?")’ has no place at frame \(frame).") }
                let matrix = toCells * world
                shape = Shape(points: topologies[topology]!.points.map { Self.apply(matrix, $0) }, topology: topology)
            } else {
                var new = triangles[id]!
                shape = Shape(points: new.points.map { Self.apply(toCells, $0) }, topology: known[id]?.topology ?? -1)
                if known[id]?.indices != new.indices {
                    new.isClosed = Self.isClosed(new)
                    new.points = []
                    shape.topology = add(new)
                    known[id] = (new.indices, shape.topology)
                }
            }
            guard shape.points.allSatisfy(\.isFinite) else { throw SimulationCacheError("‘\(setup.snapshot.objects[id]?.name ?? "?")’ has no valid place at frame \(frame). Reset its transform.") }
            // Far away is far away. The solver wants numbers that it can count with.
            for index in shape.points.indices { shape.points[index] = simd_clamp(shape.points[index], .init(repeating: -1e9), .init(repeating: 1e9)) }
            return shape
        }
        let used = Set(shapes.map(\.topology))
        topologies = topologies.filter { used.contains($0.key) || lastUsed.contains($0.key) }
        lastUsed = used
        return Frame(shapes: shapes, up: SIMD3<Float>(SIMD3(box.columns.0.y, box.columns.1.y, box.columns.2.y) / sides), cell: perCell * sides)
    }

    private mutating func add(_ triangles: Triangles) -> Int {
        topologyCount += 1
        topologies[topologyCount] = triangles
        return topologyCount
    }

    private static func apply(_ m: simd_double4x4, _ p: SIMD3<Double>) -> SIMD3<Double> {
        let r = m.columns.0 * p.x + m.columns.1 * p.y + m.columns.2 * p.z + m.columns.3
        return [r.x, r.y, r.z]
    }

    /// The evaluator cannot be stopped halfway, so it works on another thread while this one watches for Cancel.
    private static func evaluate(_ scene: DocumentSnapshot, with evaluator: SceneEvaluator, clipID: ClipID?, tick: Int64) throws -> RenderPacket {
        let result = OSAllocatedUnfairLock<RenderPacket?>(initialState: nil), done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            let packet = evaluator.evaluate(snapshot: scene, clipID: clipID, tick: tick, quality: .full)
            result.withLock { $0 = packet }
            done.signal()
        }
        while done.wait(timeout: .now() + 0.05) == .timedOut { try Task.checkCancellation() }
        return result.withLock { $0! }
    }

    static func triangles(of id: ObjectID, in packet: RenderPacket, name: String) throws -> Triangles {
        var result = Triangles(points: [], indices: [], isClosed: false)
        for instance in packet.instances where instance.objectID == id && !instance.hasInvalidModifier {
            if let mesh = packet.meshes[instance.contentKey]?.meshHandle { append(mesh, moved: instance.worldMatrix, to: &result) }
        }
        for batch in packet.instanceBatches where batch.prototype.objectID == id && !batch.prototype.hasInvalidModifier {
            guard let mesh = packet.meshes[batch.prototype.contentKey]?.meshHandle else { continue }
            guard batch.placements.count <= 4_000_000 / max(1, mesh.vertexCount) else {
                throw SimulationCacheError("‘\(name)’ has too many copies for this. Use fewer copies, or pick another object.")
            }
            for placement in batch.placements {
                let m = placement.localMatrix
                let local = simd_double4x4(SIMD4<Double>(m.columns.0), SIMD4<Double>(m.columns.1), SIMD4<Double>(m.columns.2), SIMD4<Double>(m.columns.3))
                append(mesh, moved: batch.prototype.worldMatrix * local, to: &result)
            }
        }
        guard !result.indices.isEmpty else {
            throw SimulationCacheError("‘\(name)’ has no faces after its modifiers. Repair them, or pick another object.")
        }
        return result
    }

    private static func append(_ source: MeshHandle, moved matrix: simd_double4x4, to result: inout Triangles) {
        var mesh = source
        if mesh.faces.contains(where: { $0.cornerCount != 3 }), case .success(let split) = mesh.commitTriangulate() { mesh = split.mesh }
        // Only this variable owns the triangulated copy, and its records are its own memory.
        defer { withExtendedLifetime(mesh) {} }
        let base = Int32(result.points.count)
        var indices = [UInt64: Int32](minimumCapacity: mesh.vertexCount)
        for (index, vertex) in mesh.vertices.enumerated() {
            indices[vertex.id] = base + Int32(index)
            result.points.append(apply(matrix, SIMD3<Double>(pgVec3d: vertex.position)))
        }
        let corners = mesh.corners
        for face in mesh.faces where face.cornerCount >= 3 {
            let start = Int(face.cornerStart)
            for next in 1..<Int(face.cornerCount) - 1 {
                guard let a = indices[corners[start].vertexID], let b = indices[corners[start + next].vertexID],
                      let c = indices[corners[start + next + 1].vertexID] else { continue }
                result.indices += [a, b, c]
            }
        }
    }

    /// Whether every edge is passed as often one way as the other. Points in the same place count as one, because imported
    /// meshes are often split along their seams.
    static func isClosed(_ mesh: Triangles) -> Bool {
        var places = [SIMD3<Double>: Int32](minimumCapacity: mesh.points.count)
        let welded = mesh.points.enumerated().map { index, point -> Int32 in
            if let known = places[point] { return known }
            places[point] = Int32(index)
            return Int32(index)
        }
        var edges = [SIMD2<Int32>: Int](minimumCapacity: mesh.indices.count)
        for first in stride(from: 0, to: mesh.indices.count, by: 3) {
            let t = (0..<3).map { welded[Int(mesh.indices[first + $0])] }
            for side in 0..<3 {
                let a = t[side], b = t[(side + 1) % 3]
                if a < b { edges[[a, b], default: 0] += 1 } else if b < a { edges[[b, a], default: 0] -= 1 }
            }
        }
        return !mesh.indices.isEmpty && edges.values.allSatisfy { $0 == 0 }
    }
}
