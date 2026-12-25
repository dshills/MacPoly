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

/// Looks that a face takes with one click. Each is a slider beside the face, so that it blends with everything else and can be animated.
public enum FaceLook: String, Sendable, CaseIterable, Codable, Identifiable {
    case calm, smirk, fierce
    public var id: String { rawValue }
    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// How far each expression goes. Left and right are the character's own.
    var amounts: [(FaceExpression, Double)] {
        switch self {
        case .calm: []
        case .smirk: [(.mouthSmileLeft, 1), (.mouthSmileRight, 0.25), (.eyeSquintLeft, 0.7), (.eyeSquintRight, 0.5), (.browOuterUpLeft, 0.5)]
        case .fierce: [(.browDownLeft, 1), (.browDownRight, 1), (.eyeSquintLeft, 0.9), (.eyeSquintRight, 0.9), (.mouthFrownLeft, 0.9), (.mouthFrownRight, 0.9)]
        }
    }
}

public extension DocumentSnapshot {
    /// Shapes the face of a figure that is there already, in one undo step. Everything that was changed by hand stays: each point only moves by what the new settings change.
    func faceCommand(_ face: FaceShape, on id: ObjectID) throws -> DocumentCommand {
        guard let object = objects[id], let data = object.kind.meshData, let mesh = meshes[data.meshID] else { throw PolyCoreError.invalidOperation("Choose a character.") }
        guard let old = object.figure else {
            throw PolyCoreError.invalidOperation("The face of “\(object.name)” cannot be shaped with these settings. Add a character with an anime face.")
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
        let places = withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3(pgVec3d: $0.position) + (moves[$0.id] ?? .zero) } }
        let shaped = try mesh.rebuildingWithPositions(places).get(), present = Set(withExtendedLifetime(mesh) { mesh.vertices.map(\.id) })
        // Expressions belong to the shape of the face, so they change with it.
        let was = Dictionary(uniqueKeysWithValues: before.expressions.map { ($0.expression.rawValue, $0.deltas) }), will = Dictionary(uniqueKeysWithValues: after.expressions.map { ($0.expression.rawValue, $0.deltas) })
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

    /// The look that a face has now, if its sliders show exactly one.
    func faceLook(of id: ObjectID) -> FaceLook? {
        guard let controls = objects[id]?.kind.meshData?.faceControls, FaceLook.allCases.dropFirst().allSatisfy({ look in controls.contains { $0.name == look.title } }) else { return nil }
        let on = controls.filter { $0.value != .zero }
        if on.isEmpty { return .calm }
        return on.count == 1 && on[0].value.y == 1 ? FaceLook.allCases.dropFirst().first { $0.title == on[0].name } : nil
    }

    /// Gives a face a look. The other sliders go back to their middle. `amount` is 0 to 1.
    func faceLookCommand(_ look: FaceLook, amount: Double = 1, on id: ObjectID) throws -> DocumentCommand {
        guard (0...1).contains(amount) else { throw PolyCoreError.invalidOperation("The amount of a look goes from 0 to 1.") }
        guard var controls = objects[id]?.kind.meshData?.faceControls, !controls.isEmpty else { throw PolyCoreError.invalidOperation("This character has no face sliders.") }
        for i in controls.indices { controls[i].value = .zero }
        if look != .calm {
            guard let i = controls.firstIndex(where: { $0.name == look.title }) else { throw PolyCoreError.invalidOperation("This face has no slider named “\(look.title)”.") }
            controls[i].value = [0, amount]
        }
        return .setFaceControls(objectID: id, controls: controls, label: "Look \(look.title)")
    }
}
