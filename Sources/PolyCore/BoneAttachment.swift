import Foundation
import simd

/// A bone that an object can follow.
///
/// With a character, the bone is taken where the character's skin shows it, so an object stays with
/// the skin when the character object itself is moved, turned or scaled.
public struct BoneLink: Sendable, Hashable, Codable {
    public var skeletonID: SkeletonID
    public var jointID: JointID
    /// The skinned object the bone belongs to.
    public var characterID: ObjectID?

    public init(skeletonID: SkeletonID, jointID: JointID, characterID: ObjectID? = nil) {
        self.skeletonID = skeletonID
        self.jointID = jointID
        self.characterID = characterID
    }
}

/// Carries an object with a bone: `bone * offset * local`, where `local` is the object's transform relative to its parent.
/// The offset cancels the bone's place at the moment of attaching, so nothing jumps. The bone takes the place of the parent
/// while it holds the object, so a character and its sword below one parent do not move the sword twice.
public struct BoneAttachment: Sendable, Hashable, Codable {
    public var bone: BoneLink
    public var offset: ChildOfInverse

    public init(bone: BoneLink, offset: ChildOfInverse = .identity) {
        self.bone = bone
        self.offset = offset
    }
}

public extension ObjectConstraintKind {
    var attachment: BoneAttachment? {
        if case .attachToBone(let attachment) = self { return attachment }
        return nil
    }

    /// Constraints that carry the whole object, and whose influence can have keys.
    var carriesObject: Bool {
        switch self {
        case .childOf, .attachToBone: return true
        default: return false
        }
    }
}

public extension ObjectConstraintKind {
    /// Kinds that can follow a bone where they follow an object.
    var canTargetBone: Bool {
        switch self {
        case .trackTo, .copyLocation, .copyRotation, .copyScale, .orbitAround: return true
        case .rule(let rule): return rule.canTargetBone
        default: return false
        }
    }

    /// The same rule with another target object, or with none.
    func targeting(_ id: ObjectID?) -> ObjectConstraintKind {
        switch self {
        case .trackTo(_, let axis, let up): return .trackTo(targetObjectID: id, trackAxis: axis, upAxis: up)
        case .copyLocation(_, let x, let y, let z, let offset): return .copyLocation(targetObjectID: id, useX: x, useY: y, useZ: z, offset: offset)
        case .copyRotation(_, let x, let y, let z): return .copyRotation(targetObjectID: id, useX: x, useY: y, useZ: z)
        case .copyScale(_, let x, let y, let z): return .copyScale(targetObjectID: id, useX: x, useY: y, useZ: z)
        case .orbitAround(_, let radius, let speed, let axis, let phase): return .orbitAround(targetObjectID: id, radius: radius, speedDegreesPerSecond: speed, axis: axis, phaseDegrees: phase)
        case .rule(let rule): return .rule(rule.targeting(id))
        default: return self
        }
    }
}

public extension ObjectConstraint {
    /// The bone that this follows, as a holder or as a target.
    var bone: BoneLink? { kind.attachment?.bone ?? targetBone }
    /// The object that has to be placed first. A bone also needs its skeleton, which is no object.
    var dependency: ObjectID? { kind.dependency ?? targetBone?.characterID }

    /// The same rule with an object as its target, or with none.
    func following(_ id: ObjectID?) -> ObjectConstraint {
        var result = self
        result.kind = kind.targeting(id)
        result.targetBone = nil
        return result
    }

    /// The same rule with a bone as its target.
    func following(_ link: BoneLink) -> ObjectConstraint {
        var result = self
        result.kind = kind.targeting(nil)
        result.targetBone = link
        return result
    }
}

public extension SceneObject {
    var followsBone: Bool { constraints.contains { !$0.links.isEmpty } }
    var isAttachedToBone: Bool { constraints.contains { $0.kind.attachment != nil } }
}

public extension SkeletonResource {
    /// The objects that decide where this skeleton is: what carries it, goals to reach, and what its bones follow.
    var followedObjects: [ObjectID] {
        var result = carrier.map { [$0.objectID] } ?? []
        for goal in ikConstraints where goal.weight != 0 {
            for id in goal.objectIDs where !result.contains(id) { result.append(id) }
        }
        for relation in relations where relation.isActive {
            if let id = relation.kind.objectID, !result.contains(id) { result.append(id) }
        }
        return result
    }
}

/// One step on the way from an object to what decides its place.
public enum FollowNode: Hashable, Sendable {
    case object(ObjectID), skeleton(SkeletonID)
}

public extension DocumentSnapshot {
    var usesBoneAttachments: Bool { objects.values.contains(where: \.followsBone) }

    func bone(_ link: BoneLink) -> JointNode? { skeletons[link.skeletonID]?.joints.first { $0.id == link.jointID } }

    /// The name a person knows the bone by.
    func boneName(_ link: BoneLink) -> String { bone(link)?.name ?? "Missing Bone" }

    /// The skinned object a bone belongs to: the one that carries the bones, or else the first visible one, or else the first.
    func character(of id: SkeletonID) -> ObjectID? {
        let skins = objectOrder.filter { objects[$0]?.kind.meshData?.skinBinding?.skeletonID == id }
        if let carrier = skeletons[id]?.carrier?.objectID, skins.contains(carrier) { return carrier }
        return skins.first { effectiveViewportVisible(objectID: $0) } ?? skins.first
    }

    /// Says in words how the members of a circle follow each other. The last node repeats the first.
    func followCycleMessage(_ nodes: [FollowNode]) -> String {
        func name(_ id: ObjectID) -> String { "“\(objects[id]?.name ?? "Missing Object")”" }
        func clause(_ a: FollowNode, _ b: FollowNode) -> String {
            switch (a, b) {
            case (.object(let a), .skeleton(let rig)):
                let link = objects[a]?.constraints.lazy.compactMap(\.bone).first { $0.skeletonID == rig }
                return "\(name(a)) follows the bone “\(link.map(boneName) ?? skeletons[rig]?.name ?? "Missing Bone")”"
            case (.skeleton(let rig), .object(let b)):
                guard let skeleton = skeletons[rig] else { return "a skeleton follows \(name(b))" }
                if skeleton.carrier?.objectID == b { return "\(name(b)) carries that bone" }
                func bone(_ id: JointID) -> String { "“\(skeleton.joints.first { $0.id == id }?.name ?? "Missing Bone")”" }
                if let goal = skeleton.ikConstraints.first(where: { $0.weight != 0 && $0.targetObjectID == b }) {
                    return "\(bone(goal.endEffectorJointID)) reaches for \(name(b))"
                }
                if let goal = skeleton.ikConstraints.first(where: { $0.weight != 0 && $0.poleObjectID == b }) {
                    return "\(bone(goal.endEffectorJointID)) bends toward \(name(b))"
                }
                if let relation = skeleton.relations.first(where: { $0.isActive && $0.kind.objectID == b }) {
                    return "\(bone(relation.jointID)) follows \(name(b))"
                }
                return "“\(skeleton.name)” follows \(name(b))"
            case (.object(let a), .object(let b)):
                if objects[a]?.parentID == b { return "\(name(a)) belongs to \(name(b))" }
                if objects[a]?.constraints.contains(where: { $0.enabled && $0.influence > 0 && $0.links.contains { $0.characterID == b } }) == true { return "\(name(a)) follows a bone of \(name(b))" }
                return "\(name(a)) follows \(name(b))"
            case (.skeleton, .skeleton): return "a skeleton follows itself"
            }
        }
        let clauses = zip(nodes, nodes.dropFirst()).map(clause)
        let text = clauses.count > 1 ? clauses.dropLast().joined(separator: ", ") + ", and " + clauses.last! : clauses.first ?? "An object follows itself"
        return text.prefix(1).uppercased() + text.dropFirst() + ". Nothing can go first, so change one of them."
    }

    /// Refuses attachments without a bone, and circles through skeletons. Influence with keys can still close a circle
    /// during playback, so evaluation checks every pose as well.
    func validateBoneAttachments() throws {
        var pending = [ObjectID]()
        for id in objects.keys.sorted() {
            guard let object = objects[id], object.followsBone || object.hasRules else { continue }
            for constraint in object.constraints {
                do { try constraint.kind.rule?.validate() } catch { throw PolyCoreError.invalidOperation("“\(constraint.shownName)” on “\(object.name)”: \(error.localizedDescription)") }
                for link in constraint.links {
                    guard constraint.targetBone == nil || constraint.kind.canTargetBone && constraint.kind.dependency == nil else {
                        throw PolyCoreError.invalidOperation("“\(constraint.shownName)” on “\(object.name)” cannot follow a bone. Choose an object as its target.")
                    }
                    let isHeld = constraint.kind.attachment != nil
                    guard bone(link) != nil else {
                        throw PolyCoreError.invalidOperation(isHeld ? "“\(object.name)” is attached to a bone that is missing. Detach it before removing the bone."
                            : "“\(object.name)” follows a bone that is missing. Choose another target before removing the bone.")
                    }
                    if let character = link.characterID, objects[character] == nil || character == id {
                        throw PolyCoreError.invalidOperation(character == id ? "“\(object.name)” cannot \(isHeld ? "be attached to" : "follow") its own skeleton. Choose another character."
                            : isHeld ? "“\(object.name)” is attached to a character that is missing. Detach it before deleting the character."
                            : "“\(object.name)” follows a bone of a character that is missing. Choose another target before deleting the character.")
                    }
                    guard (0...1).contains(constraint.influence) else {
                        throw PolyCoreError.invalidOperation("Keep the influence of “\(constraint.shownName)” on “\(object.name)” between 0 and 1.")
                    }
                }
            }
            guard Set(object.constraints.map(\.id)).count == object.constraints.count else {
                throw PolyCoreError.invalidOperation("Two constraints on “\(object.name)” share an ID.")
            }
            pending.append(id)
        }
        var done = Set<FollowNode>(), visiting = [FollowNode: Int](), path = [FollowNode]()
        for root in pending where !done.contains(.object(root)) {
            var steps: [(node: FollowNode, leaves: Bool)] = [(.object(root), false)]
            while let (node, leaves) = steps.popLast() {
                if leaves {
                    done.insert(node)
                    visiting[node] = nil
                    path.removeLast()
                    continue
                }
                if done.contains(node) { continue }
                if let first = visiting[node] { throw PolyCoreError.invalidOperation(followCycleMessage(Array(path[first...]) + [node])) }
                visiting[node] = path.count
                path.append(node)
                steps.append((node, true))
                switch node {
                case .skeleton(let id):
                    for target in (skeletons[id]?.followedObjects ?? []).reversed() where objects[target] != nil { steps.append((.object(target), false)) }
                case .object(let id):
                    guard let object = objects[id] else { continue }
                    for constraint in object.constraints.reversed() where constraint.enabled && constraint.influence > 0 {
                        for link in constraint.links { steps.append((.skeleton(link.skeletonID), false)) }
                        for target in constraint.dependencies where objects[target] != nil { steps.append((.object(target), false)) }
                    }
                    if let parent = object.parentID, objects[parent] != nil { steps.append((.object(parent), false)) }
                }
            }
        }
    }
}

extension DocumentSnapshot {
    /// How far a character's skin shows its bones from where they were bound, in the armature's own space.
    private func shift(_ link: BoneLink) -> simd_double4x4? {
        guard let id = link.characterID else { return matrix_identity_double4x4 }
        guard let rig = skeletons[link.skeletonID], objects[id] != nil else { return nil }
        guard let carrier = rig.carrier else { return worldMatrix(objectID: id) }
        if carrier.objectID == id { return matrix_identity_double4x4 }
        let shown = worldMatrix(objectID: id) * carrier.inverse.matrix
        return rigPlace(of: rig).map { $0.inverse * shown } ?? shown
    }

    /// Keeps held objects in place after an edit that moved nothing gave a character new axes, or its armature to another skin.
    mutating func keepAttachments(on touched: Set<ObjectID>, before: DocumentSnapshot) throws {
        for (id, object) in objects where object.isAttachedToBone {
            for index in object.constraints.indices {
                guard case .attachToBone(var attachment) = object.constraints[index].kind, let joint = bone(attachment.bone) else { continue }
                let rig = attachment.bone.skeletonID, carriers = [before.skeletons[rig]?.carrier, skeletons[rig]?.carrier]
                guard (carriers.map(\.?.objectID) + [attachment.bone.characterID]).contains(where: { $0.map(touched.contains) == true }),
                      (carriers[0] == nil) == (carriers[1] == nil), let old = before.shift(attachment.bone), let new = shift(attachment.bone), old != new else { continue }
                let bind = joint.inverseBindMatrix
                attachment.offset = try ChildOfInverse(affine: bind * new.inverse * old * bind.inverse * attachment.offset.matrix)
                objects[id]?.constraints[index].kind = .attachToBone(attachment)
            }
        }
    }
}
