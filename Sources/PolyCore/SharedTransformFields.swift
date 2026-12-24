import Foundation
import simd

/// Position, rotation and scale of several objects as nine cells. A cell that differs between them is empty until something is typed,
/// and only cells that were typed in change anything.
public struct SharedTransformFields: Sendable, Equatable {
    public enum Part: Int, CaseIterable, Sendable { case position, rotation, scale }

    public let objectIDs: [ObjectID]
    public let world: Bool
    private let shown: [String]
    public private(set) var cells: [String]
    private var typed: Set<Int> = []

    /// `objects` are the ones to change, the active one first. `frames` holds what the transforms of objects on a bone are relative to.
    public init(scene: DocumentSnapshot, objects: [ObjectID], world: Bool, frames: [ObjectID: simd_double4x4] = [:]) throws {
        objectIDs = objects
        self.world = world
        let all = try objects.compactMap { scene.objects[$0] }.map { Self.texts(try TransformFields(snapshot: scene, object: $0, world: world, frame: frames[$0.id])) }
        guard let first = all.first else { throw PolyCoreError.invalidOperation("Select an object.") }
        shown = first.indices.map { index in all.allSatisfy { $0[index] == first[index] } ? first[index] : "" }
        cells = shown
    }

    private static func texts(_ fields: TransformFields) -> [String] {
        [fields.position, fields.rotation, fields.scale].flatMap { [$0.x, $0.y, $0.z] }
    }

    public func isMixed(_ part: Part, _ axis: Int) -> Bool { shown[part.rawValue * 3 + axis].isEmpty }

    public subscript(_ part: Part, _ axis: Int) -> String {
        get { cells[part.rawValue * 3 + axis] }
        set {
            let index = part.rawValue * 3 + axis
            guard newValue != cells[index] else { return }
            cells[index] = newValue
            // Going back to what was there takes the change back.
            if newValue == shown[index] { typed.remove(index) } else { typed.insert(index) }
        }
    }

    /// Finds the bones that hold objects in a scene, as `init` takes them.
    public typealias BoneFrames = (DocumentSnapshot, [ObjectID]) -> [ObjectID: simd_double4x4]

    /// The new place of every object that moves. Objects may have moved since the cells were filled, and other cells never put them back.
    /// `bones` is asked again after a character has moved, because its hands go along.
    public func transforms(in scene: DocumentSnapshot, bones: BoneFrames = { _, _ in [:] }) throws -> [ObjectID: Transform] {
        guard !typed.isEmpty else { return [:] }
        var scene = scene, result: [ObjectID: Transform] = [:]
        var frames = world ? bones(scene, objectIDs) : [:]
        /// The character that holds an object, or its parent.
        func above(_ id: ObjectID) -> ObjectID? {
            guard frames[id] != nil else { return scene.objects[id]?.parentID }
            return scene.objects[id]?.constraints.last { $0.enabled && $0.kind.attachment != nil }?.kind.attachment?.bone.characterID
        }
        func depth(_ id: ObjectID) -> Int {
            var count = 0, next = above(id)
            while let one = next, count < scene.objects.count { count += 1; next = above(one) }
            return count
        }
        // A child in world space is measured from where its parent ends up, and what a hand holds from where the hand does.
        let steps = world ? Dictionary(grouping: objectIDs, by: depth).sorted { $0.key < $1.key }.map(\.value) : [objectIDs]
        for ids in steps {
            let held = ids.filter { frames[$0] != nil }
            if !held.isEmpty, !result.isEmpty { frames.merge(bones(scene, held)) { $1 } }
            for id in ids {
                guard let object = scene.objects[id] else { continue }
                var fields = try TransformFields(snapshot: scene, object: object, world: world, frame: frames[id])
                for index in typed {
                    let text = cells[index]
                    // An emptied cell is no value. It asks for nothing.
                    guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                    let part: WritableKeyPath<TransformFields, TransformFields.Vector> = [\.position, \.rotation, \.scale][index / 3]
                    let axis: WritableKeyPath<TransformFields.Vector, String> = [\.x, \.y, \.z][index % 3]
                    fields[keyPath: part.appending(path: axis)] = text
                }
                if let transform = try fields.editedTransform() {
                    result[id] = transform
                    if world { scene.objects[id]?.transform = transform }
                }
            }
        }
        return result
    }
}
