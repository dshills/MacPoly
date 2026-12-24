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

public extension SceneObject {
    var isAttachedToBone: Bool { constraints.contains { $0.kind.attachment != nil } }
}

public extension SkeletonResource {
    /// The objects that decide how this skeleton is solved: goals to reach, and what its bones follow.
    var followedObjects: [ObjectID] {
        var result = [ObjectID]()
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
    var usesBoneAttachments: Bool { objects.values.contains(where: \.isAttachedToBone) }

    func bone(_ link: BoneLink) -> JointNode? { skeletons[link.skeletonID]?.joints.first { $0.id == link.jointID } }

    /// The name a person knows the bone by.
    func boneName(_ link: BoneLink) -> String { bone(link)?.name ?? "Missing Bone" }

    /// The skinned object a bone belongs to: the first visible one, or else the first.
    func character(of id: SkeletonID) -> ObjectID? {
        let skins = objectOrder.filter { objects[$0]?.kind.meshData?.skinBinding?.skeletonID == id }
        return skins.first { effectiveViewportVisible(objectID: $0) } ?? skins.first
    }

    /// Says in words how the members of a circle follow each other. The last node repeats the first.
    func followCycleMessage(_ nodes: [FollowNode]) -> String {
        func name(_ id: ObjectID) -> String { "“\(objects[id]?.name ?? "Missing Object")”" }
        func clause(_ a: FollowNode, _ b: FollowNode) -> String {
            switch (a, b) {
            case (.object(let a), .skeleton(let rig)):
                let link = objects[a]?.constraints.lazy.compactMap(\.kind.attachment).first { $0.bone.skeletonID == rig }?.bone
                return "\(name(a)) follows the bone “\(link.map(boneName) ?? skeletons[rig]?.name ?? "Missing Bone")”"
            case (.skeleton(let rig), .object(let b)):
                guard let skeleton = skeletons[rig] else { return "a skeleton follows \(name(b))" }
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
            guard let object = objects[id], object.isAttachedToBone else { continue }
            for constraint in object.constraints {
                guard let link = constraint.kind.attachment?.bone else { continue }
                guard bone(link) != nil else {
                    throw PolyCoreError.invalidOperation("“\(object.name)” is attached to a bone that is missing. Detach it before removing the bone.")
                }
                if let character = link.characterID, objects[character] == nil || character == id {
                    throw PolyCoreError.invalidOperation(character == id ? "“\(object.name)” cannot be attached to its own skeleton. Choose another character."
                        : "“\(object.name)” is attached to a character that is missing. Detach it before deleting the character.")
                }
                guard (0...1).contains(constraint.influence) else {
                    throw PolyCoreError.invalidOperation("Keep the influence of “\(constraint.name)” on “\(object.name)” between 0 and 1.")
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
                        if let link = constraint.kind.attachment?.bone { steps.append((.skeleton(link.skeletonID), false)) }
                        if let target = constraint.kind.dependency, objects[target] != nil { steps.append((.object(target), false)) }
                    }
                    if let parent = object.parentID, objects[parent] != nil { steps.append((.object(parent), false)) }
                }
            }
        }
    }
}
