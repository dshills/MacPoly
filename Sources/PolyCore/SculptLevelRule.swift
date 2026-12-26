import Foundation
import PolyGeometry
import simd

/// Carries values from the points of a cage to the points of its sculpt levels, by the rule that also rounds the surface.
/// A sculpt keeps bone weights, shape offsets and the like only for its cage. Every point between gets a mix of them.
/// The rule depends on how the quads are joined and not on where the points are, so sculpting does not change it.
public struct SculptLevelRule: Sendable {
    /// One level finer: each new point is a sum of old points.
    private struct Step: Sendable {
        var start: [Int32] = [0], source = [Int32](), share = [Double]()

        mutating func add(_ parts: [(Int32, Double)]) {
            let first = source.count
            for (point, amount) in parts {
                if let i = source[first...].firstIndex(of: point) { share[i] += amount } else { source.append(point); share.append(amount) }
            }
            start.append(Int32(source.count))
        }
    }

    private var steps = [Step]()
    /// The points of the cage and of the finest level, in the order of the values.
    public let cageIDs: [UInt64]
    public private(set) var pointIDs: [UInt64]

    /// `meshes` are the levels after the cage, one after the other: quad f becomes the quads 4f to 4f + 3, and old points keep their IDs.
    public init?(cage: MeshHandle, levels meshes: [MeshHandle]) {
        cageIDs = cage.vertices.map(\.id)
        pointIDs = cageIDs
        guard var quads = Self.quads(cage) else { return nil }
        var coarse = cage
        for mesh in meshes {
            guard mesh.faceCount == quads.count * 4, let next = Self.quads(mesh), let step = Self.step(from: quads, coarse, pointIDs, to: next, mesh.vertices.map(\.id)) else { return nil }
            steps.append(step)
            quads = next
            coarse = mesh
            pointIDs = mesh.vertices.map(\.id)
        }
    }

    /// Values for every point of the finest level, from one value for each point of the cage. `add` puts a share of one value onto another.
    public func carry<Value>(_ values: [Value], zero: Value, add: (inout Value, Value, Double) -> Void) -> [Value] {
        precondition(values.count == cageIDs.count, "One value for each point of the cage")
        var now = values
        for step in steps {
            now = (0..<step.start.count - 1).map { i in
                var sum = zero
                for k in Int(step.start[i])..<Int(step.start[i + 1]) { add(&sum, now[Int(step.source[k])], step.share[k]) }
                return sum
            }
        }
        return now
    }

    /// Offsets or places. Points of the cage without a value count as zero, and points that stay at zero are left out.
    public func carry(_ offsets: [UInt64: SIMD3<Double>]) -> [UInt64: SIMD3<Double>] {
        let fine = carry(cageIDs.map { offsets[$0] ?? .zero }, zero: .zero) { $0 += $1 * $2 }
        var result = [UInt64: SIMD3<Double>](minimumCapacity: offsets.count * 4)
        for i in fine.indices where fine[i] != .zero { result[pointIDs[i]] = fine[i] }
        return result
    }

    /// Bone weights. A point keeps its four strongest bones, or eight when the cage has points that use more than four.
    public func carry(_ weights: [UInt64: VertexSkinInfluence]) -> [UInt64: VertexSkinInfluence] {
        let room = VertexSkinInfluence.room(weights.values)
        let fine = carry(cageIDs.map { weights[$0].map(Pull.init) ?? Pull() }, zero: Pull()) { $0.add($1, $2) }
        var result = [UInt64: VertexSkinInfluence](minimumCapacity: fine.count)
        for i in fine.indices { result[pointIDs[i]] = fine[i].influence(room) }
        return result
    }

    private static func quads(_ mesh: MeshHandle) -> [SIMD4<Int32>]? {
        var place = [UInt64: Int32](minimumCapacity: mesh.vertexCount)
        for (i, vertex) in mesh.vertices.enumerated() { place[vertex.id] = Int32(i) }
        let corners = mesh.corners
        var result = [SIMD4<Int32>]()
        result.reserveCapacity(mesh.faceCount)
        for face in mesh.faces {
            guard face.cornerCount == 4 else { return nil }
            var quad = SIMD4<Int32>.zero
            for k in 0..<4 { guard let i = place[corners[Int(face.cornerStart) + k].vertexID] else { return nil }; quad[k] = i }
            result.append(quad)
        }
        return result
    }

    private static func step(from quads: [SIMD4<Int32>], _ coarse: MeshHandle, _ ids: [UInt64], to next: [SIMD4<Int32>], _ newIDs: [UInt64]) -> Step? {
        var old = [UInt64: Int32](minimumCapacity: ids.count)
        for (i, id) in ids.enumerated() { old[id] = Int32(i) }
        let before = newIDs.map { old[$0] ?? -1 }
        // What each new point is: an old point, the middle of a face, or the middle of an edge between two old points.
        var face = [Int32](repeating: -1, count: newIDs.count), ends = [SIMD2<Int32>](repeating: [-1, -1], count: newIDs.count)
        var beside = [[Int32]](repeating: [], count: newIDs.count), edges = [[Int32]](repeating: [], count: ids.count), around = [[Int32]](repeating: [], count: ids.count)
        for f in quads.indices {
            for k in 0..<4 { around[Int(quads[f][k])].append(Int32(f)) }
            for child in 4 * f..<4 * f + 4 {
                // A new quad holds one old point, the middle of an edge, the middle of the face and the middle of another edge.
                let quad = next[child]
                guard let own = (0..<4).first(where: { before[Int(quad[$0])] >= 0 }) else { return nil }
                let corner = before[Int(quad[own])], center = Int(quad[(own + 2) % 4])
                guard before[center] < 0, face[center] < 0 || face[center] == f else { return nil }
                face[center] = Int32(f)
                for side in [1, 3] {
                    let e = Int(quad[(own + side) % 4])
                    guard before[e] < 0 else { return nil }
                    if ends[e].x < 0 { ends[e].x = corner } else if ends[e].x != corner { guard ends[e].y < 0 || ends[e].y == corner else { return nil }; ends[e].y = corner }
                    if beside[e].last != Int32(f), !beside[e].contains(Int32(f)) { beside[e].append(Int32(f)) }
                }
            }
        }
        for e in newIDs.indices where before[e] < 0 && face[e] < 0 {
            guard ends[e].x >= 0, ends[e].y >= 0 else { return nil }
            edges[Int(ends[e].x)].append(Int32(e)); edges[Int(ends[e].y)].append(Int32(e))
        }
        // Creases, from 0 for smooth to 1 for sharp.
        var marks = [SIMD2<Int32>: Double]()
        for edge in coarse.edges {
            let code = edge.flags >> 2, weight = code <= 1 ? Double(code) : Double(Float(bitPattern: code - 1))
            if weight > 0, let a = old[edge.v0], let b = old[edge.v1] { marks[[min(a, b), max(a, b)]] = weight }
        }
        func sharpness(_ e: Int) -> (weight: Double, isMarked: Bool) {
            let mark = marks.isEmpty ? 0 : marks[[min(ends[e].x, ends[e].y), max(ends[e].x, ends[e].y)]] ?? 0
            return (beside[e].count == 2 ? mark : 1, mark > 0)
        }
        var step = Step()
        step.start.reserveCapacity(newIDs.count + 1); step.source.reserveCapacity(newIDs.count * 7); step.share.reserveCapacity(newIDs.count * 7)
        func corners(_ f: Int32, _ share: Double) -> [(Int32, Double)] { (0..<4).map { (quads[Int(f)][$0], share) } }
        for i in newIDs.indices {
            if face[i] >= 0 { step.add(corners(face[i], 0.25)); continue }
            if before[i] < 0 {
                // Half from the ends and half from the faces beside the edge. On a rim or a sharp edge only the ends count.
                let sharp = sharpness(i).weight, end = 0.25 + 0.25 * sharp
                step.add([(ends[i].x, end), (ends[i].y, end)] + (sharp < 1 ? beside[i].flatMap { corners($0, 0.0625 * (1 - sharp)) } : []))
                continue
            }
            let v = before[i], own = edges[Int(v)], faces = around[Int(v)], n = Double(faces.count)
            func other(_ e: Int32) -> Int32 { ends[Int(e)].x == v ? ends[Int(e)].y : ends[Int(e)].x }
            // The three sharpest edges here decide: up to one is smooth, two make a ridge, and more hold the point.
            var top: [(weight: Double, end: Int32)] = [], isMarked = false
            for e in own { let s = sharpness(Int(e)); isMarked = isMarked || s.isMarked; if s.weight > 0 { top.append((s.weight, other(e))) } }
            let count = top.count
            top.sort { $0.weight > $1.weight }
            let second = count > 1 ? top[1].weight : 0, third = count > 2 ? top[2].weight : 0
            var smooth: [(Int32, Double)] = [(v, 1)]
            if second < 1, !faces.isEmpty, !own.isEmpty {
                let edge = 1 / (n * Double(own.count))
                smooth = [(v, (n - 3) / n + 1 / n)] + own.map { (other($0), edge) } + faces.flatMap { corners($0, 0.25 / (n * n)) }
            }
            func scaled(_ parts: [(Int32, Double)], _ by: Double) -> [(Int32, Double)] { parts.map { ($0.0, $0.1 * by) } }
            if second > third, isMarked || count == 2 {
                let ridge: [(Int32, Double)] = faces.count == 1 ? [(v, 1)] : [(v, 0.75), (top[0].end, 0.125), (top[1].end, 0.125)]
                step.add(second == 1 && third == 0 ? ridge : scaled(smooth, 1 - second) + scaled(ridge, second - third) + [(v, third)])
            } else if third > 0, third < 1 { step.add(scaled(smooth, 1 - third) + [(v, third)]) }
            else { step.add(smooth) }
        }
        return step
    }

    /// Up to eight bones for one point while levels are added up.
    private struct Pull {
        var bones = SIMD8<Int32>(repeating: -1), shares = SIMD8<Double>.zero

        init() {}
        init(_ given: VertexSkinInfluence) {
            for k in given.slots where given.share(k) > 0 { var one = Pull(); one.bones[0] = Int32(given.joint(k)); one.shares[0] = Double(given.share(k)); add(one, 1) }
        }

        mutating func add(_ other: Pull, _ scale: Double) {
            for i in 0..<8 where other.bones[i] >= 0 {
                let bone = other.bones[i], share = other.shares[i] * scale
                var slot = -1, least = 0
                for k in 0..<8 {
                    if bones[k] == bone { slot = k; break }
                    if slot < 0, bones[k] < 0 { slot = k }
                    if shares[k] < shares[least] { least = k }
                }
                if slot >= 0 { bones[slot] = bone; shares[slot] += share }
                else if shares[least] < share { bones[least] = bone; shares[least] = share }
            }
        }

        func influence(_ room: Int) -> VertexSkinInfluence? {
            if room > 4 {
                let used = (0..<8).filter { shares[$0] > 1e-5 }
                if used.count > 4 { return VertexSkinInfluence(shares: used.map { (UInt16(bones[$0]), Float(shares[$0])) }, limit: room) }
            }
            var kept = SIMD4<UInt16>.zero, weights = SIMD4<Float>.zero, rest = shares, sum = 0.0
            for k in 0..<4 {
                var best = 0
                for i in 1..<8 where rest[i] > rest[best] { best = i }
                guard rest[best] > 1e-5 else { break }
                kept[k] = UInt16(bones[best]); weights[k] = Float(rest[best]); sum += rest[best]; rest[best] = 0
            }
            return sum > 1e-5 ? VertexSkinInfluence(jointIndices: kept, weights: weights / Float(sum)) : nil
        }
    }
}

extension MultiresSculpt {
    /// The rule for the level that is active now, or nil when the cage is active or does not fit.
    public func levelRule(cage: MeshHandle) -> SculptLevelRule? {
        guard activeLevel > 0 else { return nil }
        return Self.rules.value(for: "\(cageHash):\(activeLevel)", keeping: 2) {
            var levels = [MeshHandle](), mesh = cage
            for _ in 0..<activeLevel {
                guard let next = try? Self.subdivide(mesh) else { return nil }
                levels.append(next)
                mesh = next
            }
            return SculptLevelRule(cage: cage, levels: levels)
        }
    }

    /// Bone weights for every point of `mesh`, which is one of the surfaces of this sculpt.
    public func carrying(_ binding: MeshSkinBinding, cage: MeshHandle, onto mesh: MeshHandle) -> MeshSkinBinding {
        guard activeLevel > 0, !binding.vertexWeights.isEmpty else { return binding }
        return Self.skins.value(for: SkinKey(mesh: mesh.contentHashHex, cage: cageHash, binding: binding), keeping: 4) {
            guard let rule = levelRule(cage: cage) else { return nil }
            var result = binding
            let weights = rule.carry(binding.vertexWeights)
            if mesh === activeMesh { result.vertexWeights = weights; return result }
            // A surface with hidden or folded faces numbers its points anew, so there a point goes by its place.
            var places = [SIMD3<Double>: VertexSkinInfluence](minimumCapacity: weights.count)
            for vertex in activeMesh.vertices { places[SIMD3(pgVec3d: vertex.position)] = weights[vertex.id] }
            result.vertexWeights = [:]
            for vertex in mesh.vertices { result.vertexWeights[vertex.id] = places[SIMD3(pgVec3d: vertex.position)] }
            return result
        } ?? binding
    }

    /// Shape keys for every point of `mesh`, which is one of the surfaces of this sculpt.
    public func carrying(_ keys: [ShapeKey], cage: MeshHandle, onto mesh: MeshHandle) -> [ShapeKey] {
        guard activeLevel > 0, keys.contains(where: { !$0.vertexDeltas.isEmpty }) else { return keys }
        let asked = ShapesKey(mesh: mesh.contentHashHex, cage: cageHash, offsets: keys.map(\.vertexDeltas))
        let fine = Self.shapes.value(for: asked, keeping: 4) { () -> [[UInt64: SIMD3<Double>]]? in
            guard let rule = levelRule(cage: cage) else { return nil }
            let all = keys.map { rule.carry($0.vertexDeltas) }
            if mesh === activeMesh { return all }
            // As for the bones, a point of a surface with hidden or folded faces goes by its place.
            var places = [SIMD3<Double>: UInt64](minimumCapacity: activeMesh.vertexCount)
            for vertex in activeMesh.vertices { places[SIMD3(pgVec3d: vertex.position)] = vertex.id }
            let same = mesh.vertices.compactMap { vertex in places[SIMD3(pgVec3d: vertex.position)].map { (vertex.id, $0) } }
            return all.map { offsets in Dictionary(uniqueKeysWithValues: same.compactMap { new, old in offsets[old].map { (new, $0) } }) }
        }
        guard let fine else { return keys }
        return zip(keys, fine).map { key, offsets in
            var key = key
            key.vertexDeltas = offsets
            return key
        }
    }

    private struct ShapesKey: Hashable {
        let mesh: String, cage: String, offsets: [[UInt64: SIMD3<Double>]]
        func hash(into hasher: inout Hasher) { hasher.combine(mesh); hasher.combine(cage) }
    }
    private static let shapes = Recent<ShapesKey, [[UInt64: SIMD3<Double>]]>()

    private struct SkinKey: Hashable {
        let mesh: String, cage: String, binding: MeshSkinBinding
        func hash(into hasher: inout Hasher) { hasher.combine(mesh); hasher.combine(cage) }
    }
    private static let rules = Recent<String, SculptLevelRule>(), skins = Recent<SkinKey, MeshSkinBinding>()

    /// The last few results, because a clip asks for the same ones in every frame.
    private final class Recent<Key: Hashable & Sendable, Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var kept = [(key: Key, value: Value)]()

        func value(for key: Key, keeping count: Int, make: () -> Value?) -> Value? {
            lock.lock()
            if let i = kept.firstIndex(where: { $0.key == key }) {
                let found = kept.remove(at: i)
                kept.append(found)
                lock.unlock()
                return found.value
            }
            lock.unlock()
            guard let value = make() else { return nil }
            lock.lock()
            defer { lock.unlock() }
            kept.append((key, value))
            if kept.count > count { kept.removeFirst(kept.count - count) }
            return value
        }
    }
}

public extension DocumentSnapshot {
    /// The same scene for a file: each sculpt with bones or shape keys becomes one plain fine mesh with weights and shapes of its own. Other sculpts stay as they are.
    func bakingRiggedSculpts() -> DocumentSnapshot {
        guard !sculpts.isEmpty else { return self }
        var result = self
        for (id, object) in objects {
            guard var data = object.kind.meshData, data.skinBinding != nil || !data.shapeKeys.isEmpty, let sculpt = sculpts[data.meshID], let cage = meshes[data.meshID] else { continue }
            data.skinBinding = data.skinBinding.map { sculpt.carrying($0, cage: cage, onto: sculpt.surface) }
            data.shapeKeys = sculpt.carrying(data.shownShapeKeys(), cage: cage, onto: sculpt.surface)
            result.objects[id]?.kind = .mesh(data)
            result.meshes[data.meshID] = sculpt.surface
            result.sculpts[data.meshID] = nil
        }
        return result
    }

    /// Whether bones move a surface with sculpt levels.
    var hasRiggedSculpts: Bool {
        !sculpts.isEmpty && objects.values.contains { object in object.kind.meshData.map { $0.skinBinding != nil && sculpts[$0.meshID] != nil } ?? false }
    }
}
