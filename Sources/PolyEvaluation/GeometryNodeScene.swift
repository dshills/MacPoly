import CryptoKit
import Foundation
import os
import PolyCore
import simd

/// What one graph may read from the scene, prepared before it runs. Sources
/// are finished results, so the graph never evaluates another object itself.
public struct GeometryNodeScene: Sendable {
    public struct Source: Sendable {
        public let name: String
        public let mesh: MeshHandle
        public let instanceSets: [GeometryInstanceSet]
        public let world: simd_double4x4
        /// Finished geometry and its placement in the host's material slots.
        /// Supplied only by resolve. Hand-built scenes still use their scene digest.
        fileprivate var lookupDigest: Data?

        public init(name: String, mesh: MeshHandle, instanceSets: [GeometryInstanceSet] = [], world: simd_double4x4) {
            self.name = name
            self.mesh = mesh
            self.instanceSets = instanceSets
            self.world = world
        }
    }

    public struct Curve: Sendable {
        public let name: String
        public let source: CurveSource
        public let world: simd_double4x4
    }

    public var hostWorld: simd_double4x4
    public var objects: [ObjectID: Source] = [:]
    public var collections: [CollectionID: [Source]] = [:]
    public var curves: [ObjectID: Curve] = [:]
    /// Used by Object Curve when no object is chosen.
    public var ownCurve: CurveSource?
    /// The object's own slots first, then those its sources need.
    public var materialSlots: [MaterialID?]?
    /// Changes whenever anything above changes.
    public var digest = ""

    public init(hostWorld: simd_double4x4 = matrix_identity_double4x4) { self.hostWorld = hostWorld }

    /// One finished object, as the scene evaluator returns it.
    struct Finished {
        let mesh: MeshHandle
        let instanceSets: [GeometryInstanceSet]
        let slots: [MaterialID?]
        /// Names every input of the result.
        let key: String
    }

    /// The objects `host` needs, each after its own sources, so that none of them has to wait inside another.
    static func order(graph: GeometryNodeGraph, host: ObjectID, snapshot: DocumentSnapshot) throws -> [ObjectID] {
        if let loop = snapshot.geometryLoop(from: host, graph: graph) {
            throw PolyCoreError.invalidOperation("Geometry nodes go in a circle: \(loop.joined(separator: " → ")). Remove one of these references.")
        }
        let (objects, depth) = snapshot.geometryOrder(from: host, graph: graph)
        guard depth <= 64 else {
            throw PolyCoreError.invalidOperation("Geometry nodes read through more than 64 objects in a row. Shorten the chain.")
        }
        return objects
    }

    /// Resolve everything `graph` reads, after checking its `order`. `finished` returns nil when the source
    /// itself cannot be evaluated.
    static func resolve(
        graph: GeometryNodeGraph, host: ObjectID, snapshot: DocumentSnapshot, matrices: [ObjectID: simd_double4x4],
        finished: (ObjectID) throws -> Finished?, remap: (MeshHandle, [Int: UInt32]) throws -> MeshHandle
    ) throws -> Self {
        guard let world = matrices[host] else { throw PolyCoreError.objectNotFound(host) }
        var scene = Self(hostWorld: world)
        let own = snapshot.objects[host]?.kind.meshData?.materialSlots ?? []
        // Faces of an object without slots use slot 0, so its place is kept.
        var slots = own.isEmpty ? [nil] : own
        var hash = SHA256()
        func framed(_ text: String) -> Data { Data("\(text.utf8.count):\(text)".utf8) }
        func feed(_ text: String) { hash.update(data: framed(text)) }
        func feed(_ matrix: simd_double4x4) {
            for c in 0..<4 {
                for r in 0..<4 { withUnsafeBytes(of: (matrix[c][r] == 0 ? 0 : matrix[c][r]).bitPattern.littleEndian) { hash.update(bufferPointer: $0) } }
            }
        }
        func source(_ id: ObjectID, reader: String) throws -> Source {
            if let known = scene.objects[id] { return known }
            guard let object = snapshot.objects[id] else {
                throw PolyCoreError.invalidOperation("The object read by “\(reader)” is no longer in the scene. Choose another object.")
            }
            guard object.kind.meshData != nil else {
                throw PolyCoreError.invalidOperation("“\(reader)” needs an object with geometry. “\(object.name)” has none.")
            }
            guard let matrix = matrices[id], let result = try finished(id) else {
                throw PolyCoreError.invalidOperation("“\(reader)” cannot use “\(object.name)” until its own problem is solved.")
            }
            feed(id.uuidString)
            // Keep the full scene key for graph results and checkpoints. A surface
            // query reads just this finished branch (including instances) and its remap.
            var surface = SHA256()
            func feedSurface(_ text: String) {
                let part = framed(text)
                hash.update(data: part)
                surface.update(data: part)
            }
            feedSurface(result.key)
            func place(_ mesh: MeshHandle) throws -> MeshHandle {
                var moved: [Int: UInt32] = [:]
                for slot in Set(mesh.faces.map { Int($0.materialSlot) }).sorted() {
                    let material = result.slots.indices.contains(slot) ? result.slots[slot] : nil
                    let target: Int
                    if slots.indices.contains(slot), slots[slot] == material { target = slot }
                    else if let known = slots.firstIndex(of: material) { target = known }
                    else { slots.append(material); target = slots.count - 1 }
                    feedSurface("slot \(slot) \(target) \(material?.uuidString ?? "none")")
                    if target != slot { moved[slot] = UInt32(target) }
                }
                return moved.isEmpty ? mesh : try remap(mesh, moved)
            }
            var item = Source(name: object.name, mesh: try place(result.mesh), instanceSets: try result.instanceSets.map { set in
                let mesh = try place(set.prototype)
                if mesh === set.prototype { return set }
                var copy = try GeometryInstanceSet(prototype: mesh, placements: set.placements)
                copy.depth = set.depth
                return copy
            }, world: matrix)
            item.lookupDigest = Data(surface.finalize())
            scene.objects[id] = item
            return item
        }
        let references = graph.references
        for reference in references {
            try Task.checkCancellation()
            switch reference.source {
            case .geometry(let id):
                let item = try source(id, reader: reference.nodeName)
                if reference.relative { feed("at"); feed(world.inverse * item.world) }
            case .collection(let id):
                guard snapshot.collections[id] != nil else {
                    throw PolyCoreError.invalidOperation("The collection read by “\(reference.nodeName)” is no longer in the scene. Choose another collection.")
                }
                feed(id.uuidString)
                let members = snapshot.geometryMembers(of: id)
                guard members.count <= 4096 else {
                    throw PolyCoreError.invalidOperation("“\(reference.nodeName)” reads \(members.count) objects. Use a collection of at most 4096.")
                }
                let items = try members.map { try source($0, reader: reference.nodeName) }
                for item in items { feed(reference.relative ? world.inverse * item.world : item.world) }
                scene.collections[id] = items
            case .curve(let id):
                guard let object = snapshot.objects[id] else {
                    throw PolyCoreError.invalidOperation("The curve read by “\(reference.nodeName)” is no longer in the scene. Choose another curve.")
                }
                guard let curve = snapshot.curveSource(for: id), let matrix = matrices[id] else {
                    throw PolyCoreError.invalidOperation("“\(reference.nodeName)” needs a curve object. “\(object.name)” is not a curve.")
                }
                feed(id.uuidString)
                feed(ModifierStackEvaluator.curveSignature(curve))
                if reference.relative { feed(world.inverse * matrix) }
                scene.curves[id] = Curve(name: object.name, source: curve, world: matrix)
            }
        }
        if graph.nodes.contains(where: { $0.kind == .objectCurve && $0.setting("object") == .string("") }) {
            scene.ownCurve = snapshot.curveSource(for: host)
            feed(ModifierStackEvaluator.curveSignature(scene.ownCurve))
        }
        if slots != own, slots.count > max(1, own.count) { scene.materialSlots = slots }
        feed("own \(own.count)")
        for slot in own { feed(slot?.uuidString ?? "none") }
        scene.digest = hash.finalize().hexText
        return scene
    }

    /// Source coordinates to the coordinates of the object with the graph.
    func placement(_ world: simd_double4x4, relative: Bool, single: Bool) throws -> simd_double4x4 {
        guard relative else { return single ? matrix_identity_double4x4 : world }
        let matrix = hostWorld.inverse * world
        guard matrix.isFinite, simd_determinant(matrix) != 0 else {
            throw PolyCoreError.invalidOperation("This object or its source has a zero or invalid scale.")
        }
        return matrix
    }
}

/// Recent blocks of lookup rows, so that a change elsewhere in a graph does not search the same surface again.
/// Keys name every input, so an entry never goes stale. The least recently used ones leave first.
final class GeometryLookupMemory: Sendable {
    static let shared = GeometryLookupMemory(maxBytes: 32 << 20)

    private struct State {
        var columns: [Data: (column: FieldColumn, bytes: Int, used: UInt64)] = [:]
        var bytes = 0
        var clock: UInt64 = 0
    }

    private let maxBytes: Int
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(maxBytes: Int) { self.maxBytes = maxBytes }

    var bytes: Int { state.withLock { $0.bytes } }

    func column(_ key: Data) -> FieldColumn? {
        state.withLock { state in
            guard let known = state.columns[key] else { return nil }
            state.clock += 1
            state.columns[key]!.used = state.clock
            return known.column
        }
    }

    func store(_ column: FieldColumn, for key: Data) {
        // Vectors and colors take 32 bytes a row. The rest covers the key and the entry.
        let stride = switch column {
        case .vectors, .colors: 32
        case .bools: 1
        default: 8
        }
        let size = 256 + (column.count ?? 1) * stride
        guard size <= maxBytes else { return }
        state.withLock { state in
            state.clock += 1
            if let old = state.columns.updateValue((column, size, state.clock), forKey: key) { state.bytes -= old.bytes }
            state.bytes += size
            while state.bytes > maxBytes, let oldest = state.columns.min(by: { $0.value.used < $1.value.used }) {
                state.columns[oldest.key] = nil
                state.bytes -= oldest.value.bytes
            }
        }
    }
}

/// Surface queries shared by every field of one evaluation.
final class GeometrySurfaceLookups {
    struct Target {
        let index: MeshSurfaceIndex
        let mesh: MeshHandle
        let toHost: simd_double4x4
        let colors: [SIMD4<Float>]?
        let faces: [UInt64: Int]
    }

    /// The values stored on what the running node works on.
    var stored: (() throws -> StoredValueFlow.Held)?
    private let scene: GeometryNodeScene?
    private let maxTriangles: Int
    private var targets: [ObjectID: Target] = [:]
    var digest: String { scene?.digest ?? "" }

    init(_ scene: GeometryNodeScene?, maxTriangles: Int) {
        self.scene = scene
        self.maxTriangles = maxTriangles
    }

    /// Names everything a lookup depends on besides its points: the source, its place and the question.
    /// Nil when the scene carries no digest to tell its sources apart.
    func memoryBase(_ node: GeometryFieldNode) throws -> SHA256? {
        guard let scene, !scene.digest.isEmpty, let id = node.key.flatMap(ObjectID.init(uuidString:)),
              let source = scene.objects[id] else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var hash = SHA256()
        let identity = source.lookupDigest ?? Data(scene.digest.utf8)
        for part in [identity, Data("\(id.uuidString) \(node.op.rawValue) \(maxTriangles)".utf8), try encoder.encode(node.value)] {
            withUnsafeBytes(of: UInt64(part.count).littleEndian) { hash.update(bufferPointer: $0) }
            hash.update(data: part)
        }
        let matrix = try scene.placement(source.world, relative: true, single: true)
        withUnsafeBytes(of: matrix) { hash.update(bufferPointer: $0) }
        return hash
    }

    /// The name of one block of rows, or nil when a port holds something other than vectors.
    static func memoryKey(_ base: SHA256, ports: [FieldColumn], rows: Range<Int>) -> Data? {
        var hash = base
        withUnsafeBytes(of: UInt64(rows.count).littleEndian) { hash.update(bufferPointer: $0) }
        for port in ports {
            guard port.type == .vec3 else { return nil }
            // SIMD3 storage has a padding lane. It must not enter the key.
            withUnsafeTemporaryAllocation(of: SIMD4<Double>.self, capacity: rows.count) { block in
                for (i, row) in rows.enumerated() { block[i] = SIMD4(port[row].vec3Value!, 0) }
                hash.update(bufferPointer: UnsafeRawBufferPointer(block))
            }
        }
        return Data(hash.finalize())
    }

    func target(_ key: String?, reader: String) throws -> Target {
        guard let id = key.flatMap(ObjectID.init(uuidString:)) else {
            throw PolyCoreError.invalidOperation("Choose an object for “\(reader)”.")
        }
        if let known = targets[id] { return known }
        guard let scene, let source = scene.objects[id] else {
            throw PolyCoreError.invalidOperation("“\(reader)” reads another object, which is not available here.")
        }
        let matrix = try scene.placement(source.world, relative: true, single: true)
        var mesh = source.mesh
        if !source.instanceSets.isEmpty {
            mesh = try GeometryInstanceSet.realize(source.instanceSets, base: source.mesh.faceCount > 0 ? source.mesh : nil,
                                                   maxTriangles: maxTriangles).mesh
        }
        guard mesh.faceCount > 0 else {
            throw PolyCoreError.invalidOperation("“\(source.name)” has no surface for “\(reader)” to read.")
        }
        let result = Target(index: try mesh.makeSurfaceIndex(targetToSource: matrix).get(), mesh: mesh, toHost: matrix,
                            colors: mesh.cornerColors(),
                            faces: Dictionary(uniqueKeysWithValues: mesh.faces.enumerated().map { ($1.id, $0) }))
        targets[id] = result
        return result
    }
}

extension GeometrySurfaceLookups.Target {
    private func corners(_ hit: SurfaceHit) -> [(Int, Double)] {
        guard let f = faces[hit.faceID] else { return [] }
        let face = mesh.faces[f]
        let range = Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount)
        return (0..<3).compactMap { k in
            range.first { mesh.corners[$0].id == hit.cornerIDs[k] }.map { ($0, hit.barycentric[k]) }
        }
    }

    func sample(_ attribute: FieldSurfaceAttribute, at hit: SurfaceHit) -> NodeValue {
        switch attribute {
        case .position: return .vec3(hit.point)
        case .normal: return .vec3(hit.normal)
        case .materialIndex: return .int(faces[hit.faceID].map { Int(mesh.faces[$0].materialSlot) } ?? 0)
        case .uv:
            var uv = SIMD3<Double>.zero
            for (corner, weight) in corners(hit) {
                uv += SIMD3(Double(mesh.corners[corner].uv.x), Double(mesh.corners[corner].uv.y), 0) * weight
            }
            return .vec3(uv)
        case .mask:
            var mask = 0.0
            for (corner, weight) in corners(hit) {
                if let v = mesh.index(ofVertex: mesh.corners[corner].vertexID) { mask += Double(mesh.vertices[v].mask) * weight }
            }
            return .float(mask)
        case .color:
            guard let colors else { return .color(.one) }
            var color = SIMD4<Double>.zero
            for (corner, weight) in corners(hit) { color += SIMD4<Double>(colors[corner]) * weight }
            return .color(color)
        }
    }
}
