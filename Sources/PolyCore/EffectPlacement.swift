import Foundation
import simd

// What a button in the interface and an MCP tool both do.

/// New objects, as the Add panel and the MCP tools make them.
public enum EffectPlacement {
    public static func force(_ kind: ForceField.Kind, name: String, near target: ObjectID?, in snapshot: DocumentSnapshot) -> SceneObject {
        let box = target.flatMap { snapshot.authoredBounds(of: $0) }.flatMap { $0.extents.isFinite ? $0 : nil }
        let middle = box?.center ?? [0, 1, 0], half = (box?.extents ?? [2, 2, 2]) / 2
        // Beside what it is for, close enough to see both.
        let place: SIMD3<Double> = switch kind {
        case .wind: middle - [half.x + 2, 0, 0]
        case .vortex: middle
        case .attraction, .turbulence: middle + [0, half.y + 1.5, 0]
        }
        // Wind leaves along −Z, so a quarter turn sends it along +X, toward the middle.
        let turn = kind == .wind ? Quatd(axis: [0, 1, 0], angleRadians: -.pi / 2) : .identity
        var object = SceneObject(name: name, collectionID: snapshot.rootCollectionID, transform: Transform(translation: place, rotation: turn), kind: .empty)
        object.forceField = .starting(as: kind)
        return object
    }

    /// A small nozzle, or a wide sheet above the scene for snow, that already gives off particles.
    public static func emitter(_ starter: ParticleStarter, name: String, in snapshot: DocumentSnapshot, frames: ClosedRange<Int>, fps: Double) -> (object: SceneObject, mesh: MeshHandle) {
        let isSnow = starter == .snow
        let mesh: MeshHandle = isSnow ? .plane(width: 6, depth: 6) : .uvSphere(radius: 0.2, segments: 32, rings: 16)
        // Snow leaves the lower side of its sheet.
        let transform = isSnow ? Transform(translation: [0, 5, 0], rotation: Quatd(axis: [1, 0, 0], angleRadians: .pi))
            : Transform(translation: [0, starter == .burst ? 1.2 : 0.2, 0])
        var object = SceneObject(name: name, collectionID: snapshot.rootCollectionID, transform: transform, kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
        var settings = starter.settings(scale: 1, frames: frames, fps: fps)
        settings.showsEmitter = !isSnow
        object.particles = settings
        return (object, mesh)
    }
}

extension ShatterGroup {
    /// The pieces that hold on to each other, in a steady order.
    public var pieces: [ObjectID] { Set(bonds.flatMap { [$0.a, $0.b] }).sorted() }

    /// Deletes the pieces and brings the original back as it was. Shattering hid it and turned its physics off.
    /// The material that shattering made goes with the pieces, unless something else uses it by now.
    public func puttingBack(_ original: SceneObject, in scene: DocumentSnapshot) -> [DocumentCommand] {
        var commands: [DocumentCommand] = [.deleteObjects(objectIDs: pieces, keepChildren: true),
                                           .setVisibility(objectIDs: [original.id], viewportVisible: true),
                                           .setRenderIncluded(objectIDs: [original.id], renderVisible: true)]
        if let before, before.physics != original.physics { commands.append(.setObjectPhysics(settings: [original.id: before.physics])) }
        if let inside = before?.insideMaterial, scene.materials[inside] != nil, !isUsedElsewhere(inside, in: scene) {
            commands.append(.deleteMaterial(materialID: inside))
        }
        return commands + [.selectObjects(ids: [original.id])]
    }

    /// Kilograms of all pieces together.
    public func mass(in scene: DocumentSnapshot) -> Double { pieces.reduce(0) { $0 + (scene.objects[$1]?.physics?.mass ?? 0) } }

    /// Makes all pieces together as heavy as this. Each keeps its share.
    public func weighing(_ mass: Double, in scene: DocumentSnapshot) -> DocumentCommand? {
        let whole = self.mass(in: scene), range = ObjectPhysics.massRange
        guard whole > 0, range.contains(mass) else { return nil }
        return .setObjectPhysics(settings: Dictionary(uniqueKeysWithValues: pieces.compactMap { id in
            guard var physics = scene.objects[id]?.physics else { return nil }
            physics.mass = min(max(physics.mass * (mass / whole), range.lowerBound), range.upperBound)
            return (id, physics)
        }))
    }

    /// By an object that is not a piece, by an animation or driver, or by a shader pass.
    private func isUsedElsewhere(_ material: MaterialID, in scene: DocumentSnapshot) -> Bool {
        if !Set(scene.objectsUsingMaterial(material)).isSubset(of: pieces) { return true }
        if scene.shaderAOVs.contains(where: { $0.materialID == material }) { return true }
        guard let animation = scene.propertyAnimation else { return false }
        return animation.curves.contains { $0.target.owner == material.rawValue }
            || animation.drivers.contains { $0.target.owner == material.rawValue || $0.variables.values.contains { $0.owner == material.rawValue } }
    }
}
