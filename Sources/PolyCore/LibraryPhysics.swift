import Foundation

/// The parts of a library that belong to no single object. They merge as one record per link.
struct LibraryProperties {
    var animation = PropertyAnimation()
    var joints: [PhysicsJoint]?
    var result: LibraryPhysics.Result?
    var shattered: [ShatterGroup]?

    var isEmpty: Bool { animation.isEmpty && joints == nil && result == nil && shattered == nil }
}

/// Physics of one library, renamed for the shot it goes into.
struct LibraryPhysics {
    /// The last run. Its motion is compared by digest.
    struct Result: Encodable {
        var record: PhysicsResult
        var motions: [ObjectID: MeshMotion]

        private enum CodingKeys: String, CodingKey { case record, motions }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(record, forKey: .record)
            try c.encode(Dictionary(uniqueKeysWithValues: motions.map { ($0.key.uuidString, $0.value.digest) }), forKey: .motions)
        }
    }

    let world: PhysicsWorld?
    let joints: [PhysicsJoint]
    /// What the library offers. Nil when it was never solved, or when the shot already plays another run.
    let result: Result?
    /// What the shot has now, when it came from this library.
    let local: Result?
    private let note: String?

    /// `clips` holds the actions that the link already owns.
    init(source: DocumentSnapshot, ns: LibraryNamespace, clips: Set<UUID>, destination: DocumentSnapshot) throws {
        world = source.physics?.world
        joints = try ns.remap(source.physics?.joints ?? []).map {
            var joint = $0
            joint.id = ns.mapJoint($0.id)
            return joint
        }
        let current = destination.physics?.result
        let owned = current.map { clips.contains($0.clipID.rawValue) } ?? false
        local = owned ? current.map { Result(record: $0, motions: destination.meshMotions) } : nil
        guard let solved = source.physics?.result else { result = nil; note = nil; return }
        guard current == nil || owned else {
            result = nil
            // The keys of rigid bodies still arrive as an ordinary action.
            let names = source.meshMotions.keys.compactMap { source.objects[$0]?.name }.sorted()
            note = names.isEmpty ? nil : "This shot keeps its own physics result. Solved motion of \(names.quotedList) stays in the library. Run physics again to add it."
            return
        }
        result = Result(record: try ns.remap(solved), motions: Dictionary(uniqueKeysWithValues: source.meshMotions.map { (ns.map($0.key), $0.value) }))
        note = nil
    }

    func place(joints: [PhysicsJoint], result: Result?, fresh: Bool, in destination: inout DocumentSnapshot) throws -> [String] {
        guard joints.count <= ScenePhysics.maximumJoints else { throw LibraryError("This shot would have more than 10,000 joints.") }
        var notes = [note].compactMap { $0 }
        if let world {
            if destination.physics == nil {
                if fresh || !joints.isEmpty || result != nil { destination.physics = ScenePhysics(world: world) }
            } else if fresh, destination.physics?.world != world {
                notes.append("This shot keeps its own gravity, wind, floor and physics frames.")
            }
        }
        if destination.physics?.joints != joints { destination.physics?.joints = joints }
        if let result {
            destination.physics?.result = result.record
            destination.meshMotions = result.motions
        } else if local != nil {
            destination.physics?.result = nil
            destination.meshMotions = [:]
        }
        // A shot that plays the old run goes on with the new one, as it does after running physics again.
        if let old = local?.record, destination.renderSettings.activeClipID == old.clipID, destination.clips[old.clipID] == nil {
            destination.renderSettings.activeClipID = [result?.record.clipID, old.sourceClipID].compactMap { $0 }.first { destination.clips[$0] != nil }
        }
        return notes
    }
}

extension DocumentSnapshot {
    /// Drops references to items that the shot does not have, and names every loss.
    mutating func pruneLibraryPhysics() -> [String] {
        guard usesPhysics else { return [] }
        let before = self
        prunePhysics()
        var notes = [String]()
        let kept = Set(physics?.joints.map(\.id) ?? [])
        let joints = (before.physics?.joints ?? []).filter { !kept.contains($0.id) }.map(\.name)
        if !joints.isEmpty { notes.append("Removed joints without their object: \(joints.quotedList).") }
        let pinned = objects.values.filter { $0.physics?.fabric.pinTarget == nil && before.objects[$0.id]?.physics?.fabric.pinTarget != nil }
        if !pinned.isEmpty { notes.append("Pinned points of \(pinned.map(\.name).sorted().quotedList) no longer follow an object, because it is missing.") }
        let still = before.meshMotions.keys.filter { meshMotions[$0] == nil }.compactMap { before.objects[$0]?.name }
        if !still.isEmpty { notes.append("Removed solved motion without its object or action: \(still.sorted().quotedList).") }
        return notes
    }
}

private extension [String] {
    /// Names up to eight items.
    var quotedList: String {
        let shown = prefix(8).map { "‘\($0)’" }.joined(separator: ", ")
        return count > 8 ? shown + " and \(count - 8) more" : shown
    }
}
