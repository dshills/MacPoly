import Foundation
import simd

/// The settings that made a figure, without its colors, so that its face can be shaped again.
public struct FigureShape: Sendable, Hashable, Codable {
    public var height: Double, head: Double, legs: Double, width: Double
    public var detail: CharacterBody.Detail
    public var face: FaceShape

    public init(_ body: CharacterBody) {
        height = body.height
        head = body.head
        legs = body.legs
        width = body.width
        detail = body.detail
        face = body.face
    }

    public var body: CharacterBody { CharacterBody(.hero, height: height, head: head, legs: legs, width: width, detail: detail, face: face) }
    public var problem: String? { body.problem }

    /// The figure as these settings make it. The last few are kept, because one change of a face needs the figure before it and after it.
    func made() throws -> CharacterBody.Made {
        if let known = Self.store.value(self) { return known }
        let made = try body.make(name: "Figure")
        Self.store.keep(made, for: self)
        return made
    }

    private static let store = Store()
    private final class Store: @unchecked Sendable {
        private let lock = NSLock()
        private var all = [(FigureShape, CharacterBody.Made)]()
        func value(_ shape: FigureShape) -> CharacterBody.Made? { lock.withLock { all.first { $0.0 == shape }?.1 } }
        func keep(_ made: CharacterBody.Made, for shape: FigureShape) { lock.withLock { all.removeAll { $0.0 == shape }; all = [(shape, made)] + all.prefix(3) } }
    }
}

public extension DocumentSnapshot {
    /// Shapes the face of a figure that is there already, in one undo step. Everything that was changed by hand stays: each point only moves by what the new settings change.
    func faceCommand(_ face: FaceShape, on id: ObjectID) throws -> DocumentCommand {
        guard let object = objects[id], let data = object.kind.meshData, let mesh = meshes[data.meshID] else { throw PolyCoreError.invalidOperation("Choose a character.") }
        guard let old = object.figure else {
            throw PolyCoreError.invalidOperation("The face of “\(object.name)” cannot be shaped with these settings. Add a detailed character with a fitted face.")
        }
        guard face.style == old.face.style else { throw PolyCoreError.invalidOperation("The style of a face is chosen when the character is added.") }
        var new = old
        new.face = face
        if let problem = new.problem { throw PolyCoreError.invalidOperation(problem) }
        guard new != old else { return .batch(commands: [], label: "Shape Face") }
        let before = try old.made(), after = try new.made()
        guard before.mesh.vertexCount == after.mesh.vertexCount else { throw PolyCoreError.invalidOperation("This face could not be shaped.") }
        func shifts(_ a: [UInt64: SIMD3<Double>], _ b: [UInt64: SIMD3<Double>]) -> [UInt64: SIMD3<Double>] {
            var all = b
            for (id, d) in a { all[id, default: .zero] -= d }
            return all.filter { simd_length_squared($0.value) > 1e-18 }
        }
        var moves = [UInt64: SIMD3<Double>]()
        withExtendedLifetime((before.mesh, after.mesh)) {
            for (a, b) in zip(before.mesh.vertices, after.mesh.vertices) {
                let d = SIMD3(pgVec3d: b.position) - SIMD3(pgVec3d: a.position)
                if simd_length_squared(d) > 1e-18 { moves[a.id] = d }
            }
        }
        var was = Dictionary(uniqueKeysWithValues: before.expressions.map { ($0.expression.rawValue, $0.deltas) })
        var will = Dictionary(uniqueKeysWithValues: after.expressions.map { ($0.expression.rawValue, $0.deltas) })
        if let slot = data.materialSlots.firstIndex(where: { slot in
            slot.flatMap { materials[$0]?.name.hasSuffix(" Teeth Enamel") } == true
        }), var oldJaw = was["jawOpen"], var newJaw = will["jawOpen"] {
            try StudioDentition.refit(mesh, slot: UInt32(slot), before: before.mesh, after: after.mesh,
                                      oldJaw: &oldJaw, newJaw: &newJaw, moves: &moves)
            was["jawOpen"] = oldJaw
            will["jawOpen"] = newJaw
        }
        if face.style == .natural, let binding = data.skinBinding,
           mesh.vertexCount >= before.mesh.vertexCount + 50 * 18 {
            try StudioLashRefit.refit(mesh, binding: binding, before: before.mesh,
                                      moves: &moves, was: &was, will: &will)
        }
        let places = withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3(pgVec3d: $0.position) + (moves[$0.id] ?? .zero) } }
        let moved = try mesh.rebuildingWithPositions(places).get()
        let shaped = try moved.refreshingFacePaint(from: before.mesh, to: after.mesh)
        let present = Set(withExtendedLifetime(mesh) { mesh.vertices.map(\.id) })
        // Expressions belong to the shape of the face, so they change with it.
        let keys = data.shapeKeys.map { key -> ShapeKey in
            guard let a = was[key.name], let b = will[key.name] else { return key }
            var key = key
            for (id, d) in shifts(a, b) where present.contains(id) { key.vertexDeltas[id, default: .zero] += d }
            key.vertexDeltas = key.vertexDeltas.filter { simd_length_squared($0.value) > 1e-18 }
            return key
        }
        var commands: [DocumentCommand] = [.replaceMesh(meshID: data.meshID, newMesh: shaped, label: "Shape Face")]
        if keys != data.shapeKeys { commands.append(.setShapeKeys(objectID: id, keys: keys, label: "Shape Face")) }
        commands.append(.setFigure(objectID: id, new))
        return .batch(commands: commands, label: "Shape Face")
    }

    /// Read the base sliders, including partial expressions. A mixed set of
    /// controls has no single look. Animated overrides belong to the clip.
    func faceExpression(of id: ObjectID) -> (look: FaceLook, amount: Double)? {
        guard let controls = objects[id]?.kind.meshData?.faceControls, FaceLook.allCases.dropFirst().allSatisfy({ look in controls.contains { $0.name == look.title } }) else { return nil }
        let on = controls.filter { $0.value != .zero }
        if on.isEmpty { return (.calm, 0) }
        guard on.count == 1, on[0].value.x == 0, on[0].value.y > 0,
              let look = FaceLook.allCases.dropFirst().first(where: { $0.title == on[0].name }) else { return nil }
        return (look, on[0].value.y)
    }

    /// An exact ready look, without blending.
    func faceLook(of id: ObjectID) -> FaceLook? {
        guard let state = faceExpression(of: id), state.look == .calm || state.amount == 1 else { return nil }
        return state.look
    }

    /// Gives a face a look. The other sliders go back to their middle. `amount` is 0 to 1.
    func faceLookCommand(_ look: FaceLook, amount: Double = 1, on id: ObjectID) throws -> DocumentCommand {
        guard (0...1).contains(amount) else { throw PolyCoreError.invalidOperation("The amount of a look goes from 0 to 1.") }
        guard var controls = objects[id]?.kind.meshData?.faceControls, !controls.isEmpty else { throw PolyCoreError.invalidOperation("This character has no face sliders. Add it with expressions set to true.") }
        for i in controls.indices { controls[i].value = .zero }
        if look != .calm {
            guard let i = controls.firstIndex(where: { $0.name == look.title }) else { throw PolyCoreError.invalidOperation("This face has no slider named “\(look.title)”.") }
            controls[i].value = [0, amount]
        }
        return .setFaceControls(objectID: id, controls: controls, label: "Look \(look.title)")
    }
}

private extension MeshHandle {
    /// Face settings also generate corner colors. A folded quad can split
    /// differently on the new face, so match by vertex and material rather
    /// than corner offset. Leave hand-painted and palette-linked corners alone.
    func refreshingFacePaint(from before: MeshHandle, to after: MeshHandle) throws -> MeshHandle {
        guard let layer = colorLayers.first(where: { $0.name == "Face Paint" }),
              var current = cornerColors(layerID: layer.id),
              let old = before.cornerColors(), let new = after.cornerColors() else { return self }
        struct Key: Hashable {
            let vertex: UInt64
            let slot: UInt32
        }
        func generated(_ mesh: MeshHandle, _ colors: [SIMD4<Float>]) -> [Key: SIMD4<Float>] {
            var result = [Key: SIMD4<Float>]()
            let points = mesh.corners
            for face in mesh.faces {
                let start = Int(face.cornerStart)
                for i in start..<(start + Int(face.cornerCount)) where colors[i] != .one {
                    result[Key(vertex: points[i].vertexID, slot: face.materialSlot)] = colors[i]
                }
            }
            return result
        }
        let source = generated(before, old), target = generated(after, new)
        guard source != target else { return self }
        let keys = paletteKeys(layerID: layer.id), points = corners
        var changed = false
        for face in faces {
            let start = Int(face.cornerStart)
            for i in start..<(start + Int(face.cornerCount)) {
                let key = Key(vertex: points[i].vertexID, slot: face.materialSlot)
                let previous = source[key] ?? .one, next = target[key] ?? .one
                guard previous != next, current[i] == previous,
                      keys == nil || keys?[i] == PaletteKeys.outside else { continue }
                current[i] = next
                changed = true
            }
        }
        return changed ? try replacingLayerColors(layer.id, colors: current) : self
    }
}

/// Identify the generated tapered tubes by their full connectivity, skin
/// and attachment to the eyelids. Material names are editable.
private enum StudioLashRefit {
    typealias Point = SIMD3<Double>
    typealias Deltas = [UInt64: Point]

    static func refit(_ mesh: MeshHandle, binding: MeshSkinBinding, before: MeshHandle,
                      moves: inout Deltas, was: inout [String: Deltas], will: inout [String: Deltas]) throws {
        defer { withExtendedLifetime((mesh, before)) {} }
        let original = Set(before.vertices.map(\.id))
        let faces = mesh.faces, corners = mesh.corners
        let bySlot = Dictionary(grouping: faces.indices, by: { faces[$0].materialSlot })
        for indices in bySlot.values {
            // Between 25 and 56 guides per eye. Each has six triangular
            // rings with two triangles per side between successive rings.
            guard (50...112).contains(indices.count / 30), indices.count.isMultiple(of: 30),
                  indices.allSatisfy({ faces[$0].cornerCount == 3 }) else { continue }
            var ids = Set<UInt64>()
            for index in indices {
                let start = Int(faces[index].cornerStart)
                for i in 0..<3 { ids.insert(corners[start + i].vertexID) }
            }
            guard ids.count == indices.count / 30 * 18, ids.isDisjoint(with: original) else { continue }
            let ordered = mesh.vertices.map(\.id).filter { ids.contains($0) }
            guard indices.enumerated().allSatisfy({ offset, index in
                let ring = (offset / 30) * 18 + (offset % 30 / 6) * 3
                let side = offset / 2 % 3
                let a = ring + side, b = ring + (side + 1) % 3
                let start = Int(faces[index].cornerStart)
                let triangle = offset.isMultiple(of: 2) ? [a, b, b + 3] : [a, b + 3, a + 3]
                return (0..<3).allSatisfy { corners[start + $0].vertexID == ordered[triangle[$0]] }
            }) else { continue }
            try followLids(mesh, ordered: ordered, binding: binding, before: before,
                           moves: &moves, was: &was, will: &will)
        }
    }

    private static func followLids(_ mesh: MeshHandle, ordered: [UInt64], binding: MeshSkinBinding,
                                   before: MeshHandle, moves: inout Deltas,
                                   was: inout [String: Deltas], will: inout [String: Deltas]) throws {
        let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, Point(pgVec3d: $0.position)) })
        // Search the actual edited lid, excluding lash triangles and teeth.
        let positions = before.vertices.compactMap { points[$0.id] }
        guard positions.count == before.vertexCount, let lid = before.deformedKeepingFolds(to: positions) else {
            return
        }
        let index = try lid.makeSurfaceIndex().get()
        let vertices = Dictionary(uniqueKeysWithValues: lid.corners.map { ($0.id, $0.vertexID) })
        let names = Set(was.keys).intersection(will.keys)
        // Validate every root before moving any. Keep the artist's own tip
        // offsets and curl by transferring only the change at each root.
        var roots = [([UInt64], Point)]()
        for start in stride(from: 0, to: ordered.count, by: 18) {
            let group = ordered[start..<(start + 18)]
            let center = group.prefix(3).reduce(Point.zero) { $0 + points[$1]! } / 3
            guard let hit = index.nearest(to: center, maxDistance: 0.0001) else { return }
            let anchors = (0..<3).compactMap { vertices[hit.cornerIDs[$0]] }
            guard anchors.count == 3, let pull = binding.vertexWeights[anchors[0]],
                  anchors.allSatisfy({ binding.vertexWeights[$0] == pull }),
                  group.allSatisfy({ binding.vertexWeights[$0] == pull }),
                  anchors.contains(where: { was["eyeBlinkLeft"]?[$0] != nil || was["eyeBlinkRight"]?[$0] != nil })
            else { return }
            roots.append((anchors, hit.barycentric))
        }
        for (strand, (anchors, barycentric)) in roots.enumerated() {
            let start = strand * 18
            let group = ordered[start..<(start + 18)]
            func sample(_ field: Deltas) -> Point {
                var value = Point.zero
                for j in 0..<3 { value += (field[anchors[j]] ?? .zero) * barycentric[j] }
                return value
            }
            let shift = sample(moves)
            for id in group { moves[id] = shift }
            for name in names {
                let a = sample(was[name]!)
                let b = sample(will[name]!)
                guard a != b else { continue }
                for id in group {
                    was[name]![id] = a
                    will[name]![id] = b
                }
            }
        }
    }
}
