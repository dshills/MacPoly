import Foundation

/// What a deleted object leaves behind on something that used it.
public struct LostObjectLink: Sendable, Hashable {
    public enum Kind: String, Sendable, CaseIterable {
        /// A constraint, modifier or bone goal that can do nothing without the object. It goes with it.
        case constraint, modifier, boneGoal
        /// These work on without the object, so only the link goes.
        case modifierCenter, bonePole, nodes
        /// Nodes that read a curve. An empty field would mean their own object, so they keep the link and show it as missing.
        case curveNodes
        /// A goal of an armature that its figure carries becomes a fixed point where the object was.
        case boneAnchor
    }

    static let code = "OBJECT_LINKS_REMOVED"

    public let kind: Kind
    public let target: ObjectID
    public let targetName: String
    /// The object or rig that held the link.
    public let owner: UUID
    public let ownerName: String
    /// The name of the constraint, modifier, bone goal or node graph.
    public let name: String
    public let element: UUID

    public var isRemoved: Bool { [.constraint, .modifier, .boneGoal].contains(kind) }
}

extension [LostObjectLink] {
    /// The constraint, modifier or bone goal that is removed and that this setting belongs to.
    func removing(_ path: AnimatedPath) -> LostObjectLink? {
        guard let element = path.element else { return nil }
        return first { $0.isRemoved && $0.element == element && $0.owner == path.owner }
    }
}

extension ObjectConstraintKind {
    /// Whether the constraint goes when its object is deleted. Child Of and Follow Curve carry their object, so they refuse the deletion instead.
    var goesWithItsObject: Bool {
        switch self {
        case .trackTo, .copyLocation, .copyRotation, .copyScale, .orbitAround: true
        case .childOf, .followCurve, .limitLocation, .limitRotation, .followPath: false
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

    /// Plain sentences about lost links, such as “3 objects no longer follow ‘Crate’.”
    static func sentences(about links: [LostObjectLink]) -> [String] {
        // A long list of deleted objects is told as one.
        let many = Set(links.map(\.target)).count > 3
        var targets: [ObjectID?] = []
        for link in links where !targets.contains(many ? nil : link.target) { targets.append(many ? nil : link.target) }
        return targets.flatMap { target in
            LostObjectLink.Kind.allCases.compactMap { kind -> String? in
                let all = links.filter { $0.kind == kind && (target == nil || $0.target == target) }
                guard let first = all.first else { return nil }
                let what = target == nil ? "the deleted objects" : "‘\(first.targetName)’"
                let owners = Set(all.map(\.owner)).count, items = Set(all.map(\.element)).count
                switch kind {
                case .constraint: return owners == 1 ? "‘\(first.ownerName)’ no longer follows \(what)." : "\(owners) objects no longer follow \(what)."
                case .modifier:
                    return items == 1 ? "‘\(first.name)’ on ‘\(first.ownerName)’ goes too, because it used \(what)." : "\(items) modifiers go too, because they used \(what)."
                case .boneGoal: return owners == 1 ? "‘\(first.ownerName)’ no longer reaches for \(what)." : "\(owners) rigs no longer reach for \(what)."
                case .boneAnchor:
                    return "\(owners == 1 ? "‘\(first.ownerName)’ keeps" : "\(owners) rigs keep") reaching for the place where \(what) \(target == nil ? "were" : "was")."
                case .modifierCenter:
                    return items == 1 ? "‘\(first.name)’ on ‘\(first.ownerName)’ no longer starts at \(what)." : "\(items) modifiers no longer start at \(what)."
                case .bonePole: return owners == 1 ? "‘\(first.ownerName)’ no longer bends toward \(what)." : "\(owners) rigs no longer bend toward \(what)."
                case .nodes: return "The nodes on \(owners == 1 ? "‘\(first.ownerName)’" : "\(owners) objects") no longer read \(what)."
                case .curveNodes: return "The nodes on \(owners == 1 ? "‘\(first.ownerName)’" : "\(owners) objects") have no effect without \(what)."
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
    /// Not here: parents, focus, markers, game assets, joints, cloth pins and armatures that a figure carries are cleaned up beside their own rules. Smoke sources and the
    /// shape that a material follows keep the name of what is gone. Child Of, Follow Curve, bone constraints, strips and drivers refuse the deletion.
    mutating func removeLinks(to gone: Set<ObjectID>) -> [LostObjectLink] {
        var lost = [LostObjectLink]()
        func note(_ kind: LostObjectLink.Kind, _ target: ObjectID, _ owner: UUID, _ ownerName: String, _ name: String, _ element: UUID) {
            lost.append(.init(kind: kind, target: target, targetName: objects[target]?.name ?? "", owner: owner, ownerName: ownerName, name: name, element: element))
        }
        for id in objectOrder where !gone.contains(id) {
            guard var object = objects[id] else { continue }
            let before = lost.count
            object.constraints.removeAll { constraint in
                guard constraint.kind.goesWithItsObject, let target = constraint.kind.dependency, gone.contains(target) else { return false }
                note(.constraint, target, id.rawValue, object.name, constraint.name, constraint.id)
                return true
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
        for id in skeletons.keys.sorted() {
            guard var rig = skeletons[id], rig.ikConstraints.contains(where: { !gone.isDisjoint(with: $0.objectIDs) }) else { continue }
            if rig.carrier != nil {
                // `releaseRigs` turns these into fixed points. Nobody needs to hear about a figure that goes as a whole.
                let users = objects.values.filter { $0.kind.meshData?.skinBinding?.skeletonID == id }
                guard users.isEmpty || users.contains(where: { !gone.contains($0.id) }) else { continue }
                for goal in rig.ikConstraints {
                    for target in goal.objectIDs where gone.contains(target) { note(.boneAnchor, target, id.rawValue, rig.name, goal.name, goal.id) }
                }
                continue
            }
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
                let how = if case .followCurve = constraint.kind { "moves along" } else { "is carried by" }
                throw PolyCoreError.invalidOperation("\(name(id)) \(how) \(name(target)) through ‘\(constraint.name)’. "
                    + "Choose another object there or remove ‘\(constraint.name)’, then delete \(name(target)).")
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
