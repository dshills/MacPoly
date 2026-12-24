import Foundation
import simd

/// What a bone aims at or stretches to. A point is in world space, as IK targets are.
public enum BoneTarget: Sendable, Codable, Hashable {
    case object(ObjectID)
    /// The head of another bone in the same armature.
    case joint(JointID)
    case point(SIMD3<Double>)
}

/// A live relation between a bone and an object, a curve or another bone.
/// `BoneConstraint` holds a fixed target. These follow theirs.
///
/// Relations are solved after inverse kinematics on the same bone, from parent
/// to child, and always after the bone they read from.
public struct BoneRelation: Sendable, Codable, Identifiable, Hashable {
    public enum Kind: Sendable, Codable, Hashable {
        /// Turn one bone axis toward the target by the shortest way, so the roll stays calm.
        case dampedTrack(target: BoneTarget, axis: TrackAimAxis)
        /// Keep the turn away from rest inside these X, Y and Z angles. ±180 leaves an axis free.
        case limitRotation(minDegrees: SIMD3<Double>, maxDegrees: SIMD3<Double>)
        /// `fromRest` copies how far the source turned from rest. Otherwise its world direction is copied.
        case copyRotation(source: JointID, fromRest: Bool)
        /// Aim the bone at the target and make it exactly long enough to reach it.
        case stretchTo(target: BoneTarget, keepVolume: Bool)
        /// Lay the bone and the ones above it along a curve object. `twistDegrees` is reached at the last tail.
        case splineIK(curve: ObjectID, chainLength: Int, stretch: Bool, twistDegrees: Double)
    }

    public static let maximumPerRig = 512
    public static let maximumChain = 128

    public let id: UUID
    public var name: String
    public var jointID: JointID
    public var kind: Kind
    public var influence: Double
    public var enabled: Bool

    public init(id: UUID = UUID(), name: String? = nil, jointID: JointID, kind: Kind,
                influence: Double = 1, enabled: Bool = true) {
        self.id = id
        self.name = name ?? kind.title
        self.jointID = jointID
        self.kind = kind
        self.influence = influence
        self.enabled = enabled
    }

    public var isActive: Bool { enabled && influence > 0 }
}

public extension BoneRelation.Kind {
    var title: String {
        switch self {
        case .dampedTrack: return "Damped Track"
        case .limitRotation: return "Limit Rotation"
        case .copyRotation: return "Copy Rotation"
        case .stretchTo: return "Stretch To"
        case .splineIK: return "Spline IK"
        }
    }

    /// What people read. Files, tools and scripts keep `title`.
    var shownTitle: String {
        switch self {
        case .dampedTrack: return "Aim At"
        case .limitRotation: return "Limit Rotation"
        case .copyRotation: return "Match Rotation"
        case .stretchTo: return "Stretch To"
        case .splineIK: return "Follow a Curve"
        }
    }

    /// The scene object this relation cannot work without.
    var objectID: ObjectID? {
        switch self {
        case .dampedTrack(.object(let id), _), .stretchTo(.object(let id), _), .splineIK(let id, _, _, _): return id
        default: return nil
        }
    }

    /// The bone that must be solved first.
    var sourceJoint: JointID? {
        switch self {
        case .dampedTrack(.joint(let id), _), .stretchTo(.joint(let id), _), .copyRotation(let id, _): return id
        default: return nil
        }
    }

    var curveID: ObjectID? {
        if case .splineIK(let id, _, _, _) = self { return id }
        return nil
    }
}

public extension SkeletonResource {
    var relations: [BoneRelation] { rigAuthoring?.relations ?? [] }

    /// Replaces the whole list. An empty list leaves no trace in the file.
    mutating func setRelations(_ values: [BoneRelation]) throws {
        var next = self
        var rig = rigAuthoring ?? RigAuthoring(mode: .pose)
        rig.relations = values.isEmpty ? nil : values
        next.rigAuthoring = rig
        try next.validateRig()
        self = next
    }

    mutating func setRelation(_ value: BoneRelation) throws {
        var values = relations
        if let index = values.firstIndex(where: { $0.id == value.id }) { values[index] = value } else { values.append(value) }
        try setRelations(values)
    }

    mutating func removeRelation(_ id: UUID) throws {
        guard relations.contains(where: { $0.id == id }) else {
            throw PolyCoreError.invalidOperation("Choose an existing bone constraint.")
        }
        try setRelations(relations.filter { $0.id != id })
    }

    /// The bone and the ones above it, from the first to the last. Shorter when the armature ends.
    func chain(endingAt id: JointID, length: Int) -> [JointNode] {
        let table = Dictionary(joints.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result = [JointNode]()
        var cursor: JointID? = id
        while let current = cursor, result.count < length, let bone = table[current] {
            result.append(bone)
            cursor = bone.parentJointID
        }
        return result.reversed()
    }

    /// Parents before children and sources before the bones that read them.
    func relationOrder() throws -> [Int] {
        _ = try jointOrder()
        let lookup = Dictionary(uniqueKeysWithValues: joints.enumerated().map { ($1.id, $0) })
        var followers = [[Int]](repeating: [], count: joints.count)
        var waiting = [Int](repeating: 0, count: joints.count)
        func edge(_ source: JointID, _ bone: Int) throws {
            guard let from = lookup[source] else { throw PolyCoreError.invalidOperation("A bone constraint refers to a missing bone.") }
            followers[from].append(bone)
            waiting[bone] += 1
        }
        for (i, bone) in joints.enumerated() {
            if let parent = bone.parentJointID { try edge(parent, i) }
        }
        for relation in relations {
            guard let bone = lookup[relation.jointID] else {
                throw PolyCoreError.invalidOperation("A bone constraint refers to a missing bone.")
            }
            if let source = relation.kind.sourceJoint { try edge(source, bone) }
        }
        var order = waiting.indices.filter { waiting[$0] == 0 }
        var cursor = 0
        while cursor < order.count {
            for bone in followers[order[cursor]] {
                waiting[bone] -= 1
                if waiting[bone] == 0 { order.append(bone) }
            }
            cursor += 1
        }
        guard order.count == joints.count else {
            throw PolyCoreError.invalidOperation("These bone constraints depend on each other in a circle. A bone cannot follow itself or a bone below it.")
        }
        return order
    }

    /// Connected heads that a Spline IK moves off the parent's tail. A file that
    /// normally leaves out the position of connected bones has to write these.
    var headsMovedByRelations: Set<JointID> {
        var result = Set<JointID>()
        for relation in relations where relation.isActive {
            if case .splineIK(_, let length, _, _) = relation.kind {
                result.formUnion(chain(endingAt: relation.jointID, length: length).map(\.id))
            }
        }
        return result
    }

    internal func validateRelations() throws {
        guard let relations = rigAuthoring?.relations else { return }
        func refuse(_ relation: BoneRelation, _ reason: String) -> PolyCoreError {
            .invalidOperation("“\(relation.shownName)” \(reason)")
        }
        guard !relations.isEmpty, relations.count <= BoneRelation.maximumPerRig,
              Set(relations.map(\.id)).count == relations.count else {
            throw PolyCoreError.invalidOperation("An armature holds up to \(BoneRelation.maximumPerRig) bone constraints with different IDs.")
        }
        var splined = Set<JointID>()
        for relation in relations {
            guard !relation.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, relation.name.utf8.count <= 256 else {
                throw PolyCoreError.invalidOperation("Name each bone constraint with up to 256 UTF-8 bytes.")
            }
            guard (0...1).contains(relation.influence) else { throw refuse(relation, "needs an influence from 0 to 1.") }
            switch relation.kind {
            case .dampedTrack(.point(let point), _), .stretchTo(.point(let point), _):
                guard point.isFinite else { throw refuse(relation, "needs a finite target position.") }
            case .dampedTrack, .stretchTo, .copyRotation: break
            case .limitRotation(let low, let high):
                guard (0..<3).allSatisfy({ (-180...180).contains(low[$0]) && (-180...180).contains(high[$0]) && low[$0] <= high[$0] }) else {
                    throw refuse(relation, "needs angles from -180 to 180 with each smallest angle below its largest.")
                }
            case .splineIK(_, let length, _, let twist):
                guard (1...BoneRelation.maximumChain).contains(length), twist.isFinite, abs(twist) <= 36_000 else {
                    throw refuse(relation, "needs 1 to \(BoneRelation.maximumChain) bones and a twist up to 36000 degrees.")
                }
                let bones = chain(endingAt: relation.jointID, length: length)
                guard bones.count == length else { throw refuse(relation, "asks for more bones than there are above its last one.") }
                guard splined.isDisjoint(with: bones.map(\.id)) else { throw refuse(relation, "shares a bone with another Spline IK.") }
                splined.formUnion(bones.map(\.id))
            }
        }
        _ = try relationOrder()
    }
}

public extension DocumentSnapshot {
    /// Every curve a Spline IK can follow, by name.
    var curveObjects: [SceneObject] { objects.values.filter { curveSource(for: $0.id) != nil }.sorted { ($0.name, $0.id) < ($1.name, $1.id) } }

    /// The curves that armatures follow. Empty, and free, for a scene without Spline IK.
    var rigCurves: [ObjectID: CurveSource] {
        var result = [ObjectID: CurveSource]()
        for rig in skeletons.values {
            for relation in rig.relations {
                if let id = relation.kind.curveID, let curve = curveSource(for: id) { result[id] = curve }
            }
        }
        return result
    }

    func validateRigTargets() throws {
        for rig in skeletons.values {
            for relation in rig.relations {
                if let id = relation.kind.curveID, curveSource(for: id) == nil {
                    throw PolyCoreError.invalidOperation("“\(relation.shownName)” on “\(rig.name)” needs its curve object. Remove the constraint before deleting or converting the curve.")
                }
                if let id = relation.kind.objectID, objects[id] == nil {
                    throw PolyCoreError.invalidOperation("“\(relation.shownName)” on “\(rig.name)” needs its target object. Remove the constraint before deleting the target.")
                }
            }
        }
    }
}

public extension BoneRelation {
    /// The name to show. One that nobody changed reads as in the Add menu, while the project keeps the stored one.
    var shownName: String { name == kind.title ? kind.shownTitle : name }
}
