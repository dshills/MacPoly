import Foundation

/// What a deleted object leaves behind on something that used it.
public struct LostObjectLink: Sendable, Hashable {
    public enum Kind: String, Sendable, CaseIterable {
        /// A bone of the object holds it. It lets go first and stays where it is.
        case hold
        /// A constraint, modifier or bone goal that can do nothing without the object. It goes with it.
        case constraint, modifier, boneGoal
        /// One of several things in a mix. The others carry on.
        case mixMember
        /// These work on without the object, so only the link goes.
        case modifierCenter, bonePole, nodes
        /// Particles that look like the object. They keep the other looks, and become balls when none is left.
        case particleLook
        /// Nodes that read a curve. An empty field would mean their own object, so they keep the link and show it as missing.
        case curveNodes
        /// A goal of an armature that its figure carries becomes a fixed point where the object was.
        case boneAnchor
    }

    public static let code = "OBJECT_LINKS_REMOVED"

    public let kind: Kind
    public let target: ObjectID
    public let targetName: String
    /// The object or rig that held the link.
    public let owner: UUID
    public let ownerName: String
    /// The name of the constraint, modifier, bone goal or node graph, or “Particles”.
    public let name: String
    public let element: UUID

    public var isRemoved: Bool { [.hold, .constraint, .modifier, .boneGoal].contains(kind) }
}

extension [LostObjectLink] {
    /// The constraint, modifier or bone goal that is removed and that this setting belongs to.
    func removing(_ path: AnimatedPath) -> LostObjectLink? {
        guard let element = path.element else { return nil }
        return first { $0.isRemoved && $0.element == element && $0.owner == path.owner }
    }
}

public extension ObjectConstraintKind {
    /// Whether the constraint goes when its object, or the character of its bone, is deleted. Child Of, Follow Curve and Attach to Bone carry
    /// their object, so they refuse the deletion instead. `BoneAttachmentMotion.releasing` takes objects off their bones before that.
    var goesWithItsObject: Bool {
        switch self {
        case .trackTo, .copyLocation, .copyRotation, .copyScale, .orbitAround, .rule: true
        case .childOf, .attachToBone, .followCurve, .limitLocation, .limitRotation, .followPath: false
        }
    }
}

public extension ModifierSpec {
    /// Whether the modifier can do nothing once these objects are gone, because it uses one or one marks its area.
    func isUseless(without isGone: (ObjectID) -> Bool) -> Bool {
        if case .near(let area)? = reach?.source, isGone(area.object) { return true }
        // Ripples without their center spread from the middle of the object.
        if case .waves? = kind.shaping { return false }
        return kind.targetObjectIDs.contains(where: isGone)
    }
}

extension GeometryNodeGraph {
    /// Empties every field that holds one of the objects. Fields for a curve stay, because an empty one reads the object itself.
    func clearingObjects(_ isGone: (ObjectID) -> Bool) -> GeometryNodeGraph {
        followingReferences(object: { text, reference in
            reference != .curve && ObjectID(uuidString: text).map(isGone) == true ? "" : text
        }, collection: { $0 })
    }

    /// Objects named anywhere in the graph, also in muted nodes and in groups.
    func namedObjects() -> (curves: Set<ObjectID>, others: Set<ObjectID>) {
        var curves = Set<ObjectID>(), others = Set<ObjectID>()
        _ = followingReferences(object: { text, reference in
            if let id = ObjectID(uuidString: text) { if reference == .curve { curves.insert(id) } else { others.insert(id) } }
            return text
        }, collection: { $0 })
        return (curves, others)
    }
}

public extension DocumentSnapshot {
    /// What deleting these objects changes on everything that stays.
    func linksLost(deleting gone: Set<ObjectID>) -> [LostObjectLink] {
        var copy = self
        return copy.removeLinks(to: gone)
    }

    /// Plain sentences about lost links, such as “3 objects no longer follow ‘Crate’.” Each object comes once for each thing that changes on it.
    static func sentences(about links: [LostObjectLink]) -> [String] {
        // A long list of deleted objects is told as one.
        let isMany = Set(links.map(\.target)).count > 3
        let holds = links.filter { $0.kind == .hold }
        func isLetGo(_ link: LostObjectLink) -> Bool { holds.contains { $0.owner == link.owner && $0.target == link.target } }
        return LostObjectLink.Kind.allCases.flatMap { kind -> [String] in
            // What a character lets go of does not follow it either. That is said already.
            let all = links.filter { $0.kind == kind && !(kind == .constraint && isLetGo($0)) }
            let isItem = kind == .modifier || kind == .modifierCenter
            var order = [UUID](), targets = [UUID: [ObjectID]]()
            for link in all {
                let key = isItem ? link.element : link.owner
                if targets[key] == nil { order.append(key) }
                if targets[key]?.contains(link.target) != true { targets[key, default: []].append(link.target) }
            }
            // Those that lose the same objects share a sentence.
            var groups = [(targets: Set<ObjectID>, keys: [UUID])]()
            for key in order {
                let lost = isMany ? [] : Set(targets[key] ?? [])
                if let at = groups.firstIndex(where: { $0.targets == lost }) { groups[at].keys.append(key) } else { groups.append((lost, [key])) }
            }
            return groups.compactMap { group in
                guard let key = group.keys.first, let first = all.first(where: { (isItem ? $0.element : $0.owner) == key }) else { return nil }
                let names = (targets[key] ?? []).compactMap { id in all.first { $0.target == id }.map { "‘\($0.targetName)’" } }
                let what = isMany ? "the deleted objects" : names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
                let count = group.keys.count, owner = "‘\(first.ownerName)’"
                switch kind {
                case .hold: return count == 1 ? "\(owner) lets go of \(what) and stays where it is." : "\(count) objects let go of \(what) and stay where they are."
                case .constraint, .mixMember: return count == 1 ? "\(owner) no longer follows \(what)." : "\(count) objects no longer follow \(what)."
                case .modifier: return count == 1 ? "‘\(first.name)’ on \(owner) goes too, because it used \(what)." : "\(count) modifiers go too, because they used \(what)."
                case .boneGoal: return count == 1 ? "\(owner) no longer reaches for \(what)." : "\(count) rigs no longer reach for \(what)."
                case .modifierCenter: return count == 1 ? "‘\(first.name)’ on \(owner) no longer starts at \(what)." : "\(count) modifiers no longer start at \(what)."
                case .bonePole: return count == 1 ? "\(owner) no longer bends toward \(what)." : "\(count) rigs no longer bend toward \(what)."
                case .nodes: return "The nodes on \(count == 1 ? owner : "\(count) objects") no longer read \(what)."
                case .particleLook: return "The particles of \(count == 1 ? owner : "\(count) objects") no longer look like \(what)."
                case .curveNodes: return "The nodes on \(count == 1 ? owner : "\(count) objects") have no effect without \(what)."
                case .boneAnchor:
                    return "\(count == 1 ? "\(owner) keeps" : "\(count) rigs keep") reaching for the place where \(what) \(isMany || names.count > 1 ? "were" : "was")."
                }
            }
        }
    }

    /// True when keys, strips or drivers place the object, so that its place cannot be carried over to another parent.
    func isPlacedByAnimation(_ id: ObjectID) -> Bool {
        let channels: Set<AnimatedChannel> = [.locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ]
        func places(_ path: AnimatedPath) -> Bool { path.owner == id.rawValue && channels.contains(path.channel) }
        return hasTransformAnimationTracks(for: id)
            || propertyAnimation.map { all in all.curves.contains { places($0.target) } || all.drivers.contains { places($0.target) } } == true
    }
}

extension DocumentSnapshot {
    /// Takes every link to these objects off what stays, so that the picture is the one without them. Call it while they are still there.
    ///
    /// Not here: parents, focus, markers, game assets, joints, cloth pins, bonds of shattered pieces and armatures that a figure carries are cleaned up beside their own rules. Smoke sources and the
    /// shape that a material follows keep the name of what is gone. Child Of, Follow Curve, bone constraints, strips and drivers refuse the deletion,
    /// and so does what a bone still holds, so holds are only found here when somebody asks beforehand.
    mutating func removeLinks(to gone: Set<ObjectID>) -> [LostObjectLink] {
        var lost = [LostObjectLink]()
        func note(_ kind: LostObjectLink.Kind, _ target: ObjectID, _ owner: UUID, _ ownerName: String, _ name: String, _ element: UUID) {
            lost.append(.init(kind: kind, target: target, targetName: objects[target]?.name ?? "", owner: owner, ownerName: ownerName, name: name, element: element))
        }
        for id in objectOrder where !gone.contains(id) {
            guard var object = objects[id] else { continue }
            let before = lost.count
            object.constraints = object.constraints.compactMap { constraint in
                let targets = Set(constraint.kind.rule?.members.compactMap(\.dependency) ?? []).intersection(gone)
                guard !targets.isEmpty else { return constraint }
                let left = constraint.keepingMembers { !($0.dependency.map(targets.contains) ?? false) }
                for target in objectOrder where targets.contains(target) { note(left == nil ? .constraint : .mixMember, target, id.rawValue, object.name, constraint.shownName, constraint.id) }
                return left
            }
            object.constraints.removeAll { constraint in
                guard let target = constraint.dependency, gone.contains(target) else { return false }
                if constraint.kind.attachment != nil {
                    note(.hold, target, id.rawValue, object.name, constraint.shownName, constraint.id)
                    return true
                }
                guard constraint.kind.goesWithItsObject else { return false }
                note(.constraint, target, id.rawValue, object.name, constraint.shownName, constraint.id)
                return true
            }
            if case .objects(let looks)? = object.particles?.look, looks.contains(where: gone.contains) {
                for target in looks where gone.contains(target) { note(.particleLook, target, id.rawValue, object.name, "Particles", id.rawValue) }
                let left = looks.filter { !gone.contains($0) }
                object.particles?.look = left.isEmpty ? .ball : .objects(left)
            }
            if var data = object.kind.meshData {
                data.modifiers.removeAll { modifier in
                    guard modifier.isUseless(without: gone.contains) else { return false }
                    for target in modifier.targetObjectIDs where gone.contains(target) {
                        note(.modifier, target, id.rawValue, object.name, modifier.name, modifier.id.rawValue)
                    }
                    return true
                }
                for i in data.modifiers.indices {
                    guard case .waves(var waves)? = data.modifiers[i].kind.shaping, let center = waves.center, gone.contains(center) else { continue }
                    waves.center = nil
                    data.modifiers[i].kind = .surface(.shape(.waves(waves)))
                    note(.modifierCenter, center, id.rawValue, object.name, data.modifiers[i].name, data.modifiers[i].id.rawValue)
                }
                if let graph = data.geometryGraph {
                    let named = graph.namedObjects()
                    for target in objectOrder where gone.contains(target) {
                        if named.others.contains(target) { note(.nodes, target, id.rawValue, object.name, graph.name, graph.id.rawValue) }
                        if named.curves.contains(target) { note(.curveNodes, target, id.rawValue, object.name, graph.name, graph.id.rawValue) }
                    }
                    if !named.others.isDisjoint(with: gone) { data.geometryGraph = graph.clearingObjects(gone.contains) }
                }
                if lost.count > before { object.kind = .mesh(data) }
            }
            if lost.count > before { objects[id] = object }
        }
        if !nodeGroups.isEmpty {
            let library = groupLibrary, named = library.namedObjects()
            for group in nodeGroups {
                let own = GeometryNodeGraph(groups: [group]).namedObjects()
                for target in objectOrder where gone.contains(target) {
                    if own.others.contains(target) { note(.nodes, target, group.id.rawValue, group.name, group.name, group.id.rawValue) }
                    if own.curves.contains(target) { note(.curveNodes, target, group.id.rawValue, group.name, group.name, group.id.rawValue) }
                }
            }
            if !named.others.isDisjoint(with: gone) { nodeGroups = library.clearingObjects(gone.contains).groups }
        }
        for id in skeletons.keys.sorted() {
            guard var rig = skeletons[id] else { continue }
            // Nobody needs to hear about the bones of a figure that goes as a whole, and their own rules hold nobody back.
            let wearers = objects.values.filter { $0.kind.meshData?.skinBinding?.skeletonID == id }
            let goesWhole = !wearers.isEmpty && wearers.allSatisfy { gone.contains($0.id) }
            let relations = goesWhole ? rig.relations.filter { $0.kind.objectID.map(gone.contains) == true } : []
            guard !relations.isEmpty || rig.ikConstraints.contains(where: { !gone.isDisjoint(with: $0.objectIDs) }) else { continue }
            let known = lost.count
            if !relations.isEmpty {
                let left = rig.relations.filter { !relations.contains($0) }
                rig.rigAuthoring?.relations = left.isEmpty ? nil : left
            }
            if rig.carrier != nil {
                // `releaseRigs` turns these into fixed points.
                for goal in rig.ikConstraints {
                    for target in goal.objectIDs where gone.contains(target) { note(.boneAnchor, target, id.rawValue, rig.name, goal.name, goal.id) }
                }
            } else {
                rig.ikConstraints.removeAll { goal in
                    guard let target = goal.targetObjectID, gone.contains(target) else { return false }
                    note(.boneGoal, target, id.rawValue, rig.name, goal.name, goal.id)
                    return true
                }
                for i in rig.ikConstraints.indices {
                    guard let pole = rig.ikConstraints[i].poleObjectID, gone.contains(pole) else { continue }
                    rig.ikConstraints[i].poleObjectID = nil
                    note(.bonePole, pole, id.rawValue, rig.name, rig.ikConstraints[i].name, rig.ikConstraints[i].id)
                }
            }
            if goesWhole { lost.removeSubrange(known...) }
            skeletons[id] = rig
        }
        return lost
    }

    /// Refuses a deletion that would leave something hanging: constraints that carry their object, and strips that play one object on another.
    func checkStillCarried(deleting gone: Set<ObjectID>) throws {
        func name(_ id: ObjectID) -> String { "‘\(objects[id]?.name ?? "the object")’" }
        for id in objectOrder where !gone.contains(id) {
            for constraint in objects[id]?.constraints ?? [] {
                guard !constraint.kind.goesWithItsObject, let target = constraint.kind.dependency, gone.contains(target) else { continue }
                if constraint.kind.attachment != nil {
                    throw PolyCoreError.invalidOperation("A bone of \(name(target)) holds \(name(id)). Detach \(name(id)) first, then delete \(name(target)).")
                }
                let how = if case .followCurve = constraint.kind { "moves along" } else { "is carried by" }
                throw PolyCoreError.invalidOperation("\(name(id)) \(how) \(name(target)) through ‘\(constraint.shownName)’. "
                    + "Choose another object there or remove ‘\(constraint.shownName)’, then delete \(name(target)).")
            }
        }
        for clip in clips.values.sorted(by: { $0.id < $1.id }) {
            for layer in clip.action?.layers ?? [] {
                for slot in layer.strips.compactMap(\.slot) where gone.contains(slot.source) || gone.contains(slot.target) {
                    let target = gone.contains(slot.source) ? slot.source : slot.target
                    throw PolyCoreError.invalidOperation("A strip in ‘\(layer.name)’ of ‘\(clip.name)’ plays the motion of \(name(slot.source)) on \(name(slot.target)). "
                        + "Remove that strip first, then delete \(name(target)).")
                }
            }
        }
    }
}
