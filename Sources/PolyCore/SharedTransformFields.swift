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

    /// The new place of every object that moves. Objects may have moved since the cells were filled, and other cells never put them back.
    public func transforms(in scene: DocumentSnapshot, frames: [ObjectID: simd_double4x4] = [:]) throws -> [ObjectID: Transform] {
        guard !typed.isEmpty else { return [:] }
        let start = scene
        var scene = scene, result: [ObjectID: Transform] = [:]
        /// The character that holds an object, or its parent.
        func above(_ id: ObjectID) -> ObjectID? {
            guard frames[id] != nil else { return start.objects[id]?.parentID }
            return start.objects[id]?.constraints.last { $0.enabled && $0.kind.attachment != nil }?.kind.attachment?.bone.characterID
        }
        /// The bone's place after what is above it has moved. The hand goes with its character.
        func frame(_ id: ObjectID) -> simd_double4x4? {
            guard let own = frames[id] else { return nil }
            var next = above(id), count = 0, isMoved = false
            while let one = next, !isMoved, count < start.objects.count { isMoved = result[one] != nil; next = above(one); count += 1 }
            guard isMoved, let holder = above(id) else { return own }
            let back = place(holder, start) { frames[$0] }.inverse
            return back.isFinite ? place(holder, scene, frame) * back * own : own
        }
        func place(_ id: ObjectID, _ scene: DocumentSnapshot, _ frame: (ObjectID) -> simd_double4x4?) -> simd_double4x4 {
            guard let object = scene.objects[id] else { return matrix_identity_double4x4 }
            if let frame = frame(id) { return frame * object.transform.matrix }
            guard let parent = object.parentID else { return scene.worldMatrix(objectID: id) }
            return place(parent, scene, frame) * object.transform.matrix
        }
        func depth(_ id: ObjectID) -> Int {
            var count = 0, next = above(id)
            while let one = next, count < start.objects.count { count += 1; next = above(one) }
            return count
        }
        // A child in world space is measured from where its parent ends up.
        let ids = world ? objectIDs.map { ($0, depth($0)) }.sorted { $0.1 < $1.1 }.map(\.0) : objectIDs
        for id in ids {
            guard let object = scene.objects[id] else { continue }
            var fields = try TransformFields(snapshot: scene, object: object, world: world, frame: frame(id))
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
        return result
    }
}
