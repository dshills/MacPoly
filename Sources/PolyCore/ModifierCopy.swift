import Foundation

/// Puts modifiers of one object on others in one step.
public struct ModifierCopy: Sendable {
    /// Nil when nothing can be copied. `notes` then says why.
    public private(set) var command: DocumentCommand?
    /// The objects that receive modifiers.
    public private(set) var changed: [ObjectID] = []
    /// What could not come along, in words for the artist.
    public private(set) var notes: [String] = []

    /// - Parameters:
    ///   - modifiers: The ones to copy, or nil for the whole stack.
    ///   - replacing: Removes the modifiers that the other objects have. Otherwise the copies go last.
    public init(from source: ObjectID, modifiers wanted: Set<ModifierID>? = nil, to targets: [ObjectID], replacing: Bool = false,
                in snapshot: DocumentSnapshot) throws {
        guard let object = snapshot.objects[source] else { throw PolyCoreError.objectNotFound(source) }
        guard let data = object.kind.meshData else { throw PolyCoreError.invalidOperation("\(object.name) is not a mesh, so it has no modifiers to copy.") }
        if let missing = wanted?.first(where: { id in !data.modifiers.contains { $0.id == id } }) { throw PolyCoreError.modifierNotFound(missing) }
        let picked = data.modifiers.filter { wanted?.contains($0.id) ?? true }
        guard !picked.isEmpty else { throw PolyCoreError.invalidOperation("\(object.name) has no modifiers to copy. Add one first.") }

        var commands = [DocumentCommand](), seen: Set<ObjectID> = [source]
        for id in targets where seen.insert(id).inserted {
            guard let other = snapshot.objects[id] else { throw PolyCoreError.objectNotFound(id) }
            guard let host = other.kind.meshData else {
                notes.append("\(other.name) is not a mesh, so it was left as it is.")
                continue
            }
            guard !snapshot.effectiveLocked(objectID: id) else {
                notes.append("\(other.name) is locked, so it was left as it is.")
                continue
            }
            var groups = host.vertexGroups, copies = [ModifierSpec]()
            for modifier in picked {
                guard !modifier.kind.targetObjectIDs.contains(id) else {
                    notes.append("\(modifier.name) uses \(other.name) itself, so \(other.name) did not get it.")
                    continue
                }
                var reach = modifier.reach
                switch reach?.source {
                case .group(let groupID)?:
                    guard let group = data.vertexGroups.first(where: { $0.id == groupID }) else { reach = nil; break }
                    if let same = groups.first(where: { $0.name == group.name }) {
                        reach?.source = .group(same.id)
                    } else if host.meshID == data.meshID {
                        let copy = VertexGroup(name: group.name, weights: group.weights)
                        groups.append(copy)
                        reach?.source = .group(copy.id)
                    } else {
                        reach = nil
                        notes.append("\(other.name) has no group named \"\(group.name)\", so \(modifier.name) changes all of it.")
                    }
                case .bone(let joint)?:
                    let rig = host.skinBinding.flatMap { snapshot.skeletons[$0.skeletonID] }
                    if rig?.joints.contains(where: { $0.id == joint }) != true {
                        reach = nil
                        notes.append("The bone that limits \(modifier.name) does not move \(other.name), so \(modifier.name) changes all of it.")
                    }
                case .near(let area)? where area.object == id:
                    reach = nil
                    notes.append("\(modifier.name) was limited to the area near \(other.name), so it changes all of \(other.name).")
                default: break
                }
                var kind = modifier.kind
                if case .follow(var settings)? = kind.shaping, let followed = settings.target {
                    // The other object stands elsewhere, so it needs a fit of its own.
                    settings.fit = FollowSettings.fitted(to: followed, host: id, in: snapshot).fit
                    kind = .shape(.follow(settings))
                }
                copies.append(ModifierSpec(name: modifier.name, enabled: modifier.enabled, kind: kind, reach: reach, hiddenIn: modifier.hiddenIn))
            }
            guard !copies.isEmpty else { continue }
            if replacing { commands += host.modifiers.map { .removeModifier(objectID: id, modifierID: $0.id) } }
            if groups != host.vertexGroups { commands.append(.setVertexGroups(objectID: id, groups: groups)) }
            commands += copies.map { .addModifier(objectID: id, modifier: $0) }
            changed.append(id)
        }
        if !commands.isEmpty { command = .batch(commands: commands, label: picked.count == 1 ? "Copy \(picked[0].name)" : "Copy Modifiers") }
    }
}
