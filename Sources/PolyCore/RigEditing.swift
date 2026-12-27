import Foundation
import simd

public enum RigMode: String, Sendable, Codable, CaseIterable { case edit, pose, weight }
public enum BoneSpace: String, Sendable, Codable, CaseIterable { case local, parent, world }

/// A named group of bones. A bone can be in several.
public struct BoneCollection: Sendable, Codable, Identifiable, Hashable {
    public let id: UUID
    public var name: String
    public var joints: [JointID]
    /// Absent until somebody picks one, so older files keep their bytes.
    public var color: BoneGroupColor?
    /// Hidden bones cannot be seen or clicked. They keep moving the body.
    public var isHidden: Bool

    public init(id: UUID = UUID(), name: String, joints: [JointID], color: BoneGroupColor? = nil, isHidden: Bool = false) {
        self.id = id
        self.name = name
        self.joints = joints
        self.color = color
        self.isHidden = isHidden
    }

    private enum CodingKeys: String, CodingKey { case id, name, joints, color, hidden }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        joints = try c.decode([JointID].self, forKey: .joints)
        color = try c.decodeIfPresent(BoneGroupColor.self, forKey: .color)
        isHidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(joints, forKey: .joints)
        try c.encodeIfPresent(color, forKey: .color)
        if isHidden { try c.encode(true, forKey: .hidden) }
    }
}

public struct RigJointPose: Sendable, Codable, Hashable {
    public let jointID: JointID
    public let translation: SIMD3<Double>
    public let rotation: Quatd
    public let scale: SIMD3<Double>

    /// Rest-relative, length-normalized pose in the bone's local axes.
    init(_ tf: Transform, relativeTo joint: JointNode) {
        let rest = joint.restLocalTransform
        jointID = joint.id
        translation = rest.rotation.inverse.rotate(tf.translation-rest.translation) / joint.boneLength
        rotation = rest.rotation.inverse * tf.rotation
        scale = tf.scale / rest.scale
    }

    func applied(to joint: JointNode) -> Transform {
        let rest = joint.restLocalTransform
        return Transform(translation: rest.translation + rest.rotation.rotate(translation * joint.boneLength),
                         rotation: rest.rotation * rotation, scale: rest.scale * scale)
    }
}

public struct RigPose: Sendable, Codable, Identifiable, Hashable {
    public let id: UUID
    public var name: String
    public var joints: [RigJointPose]
    /// Where IK goals stand. Absent on armatures without IK, whose files stay as they were.
    public var goals: [RigGoalPose]?
}

/// An IK goal by the bone it pulls, measured from where that bone rests, so that it fits a mirrored or another armature.
public struct RigGoalPose: Sendable, Codable, Hashable {
    public let jointID: JointID
    public let offset: SIMD3<Double>
}

public struct BoneConstraint: Sendable, Codable, Identifiable, Hashable {
    public enum Channel: String, Codable, Sendable, CaseIterable { case transform, location, rotation, scale }
    public let id: UUID
    public var jointID: JointID
    public var channel: Channel
    public var space: BoneSpace
    public var target: Transform
    public var influence: Double
    public init(id: UUID = UUID(), jointID: JointID, channel: Channel = .transform,
                space: BoneSpace, target: Transform, influence: Double = 1) {
        self.id = id
        self.jointID = jointID
        self.channel = channel
        self.space = space
        self.target = target
        self.influence = influence
    }
}

public struct RigCorrective: Sendable, Codable, Identifiable, Hashable {
    public var id: ShapeKeyID { shapeKeyID }
    public let shapeKeyID: ShapeKeyID
    public var jointID: JointID
    public var rotation: Quatd
    public var falloffDegrees: Double
    public var amplitude: Double
    public init(shapeKeyID: ShapeKeyID, jointID: JointID, rotation: Quatd,
                falloffDegrees: Double = 45, amplitude: Double = 1) {
        self.shapeKeyID = shapeKeyID
        self.jointID = jointID
        self.rotation = rotation
        self.falloffDegrees = falloffDegrees
        self.amplitude = amplitude
    }
}

public struct RigAuthoring: Sendable, Codable, Hashable {
    public var mode: RigMode
    public var bindRevision: UInt64
    public var collections: [BoneCollection]
    public var poses: [RigPose]
    public var lockedJoints: [JointID]
    /// Only explicitly attached heads are pinned. Legacy aligned offsets are
    /// intentionally left unconnected, so old poses and clips play unchanged.
    public var connectedJoints: [JointID]? = nil
    public var constraints: [BoneConstraint]
    /// Absent until a bone follows something, so older files keep their bytes.
    public var relations: [BoneRelation]? = nil
    public var correctives: [RigCorrective]

    public init(mode: RigMode = .edit, bindRevision: UInt64 = 0, collections: [BoneCollection] = [],
                poses: [RigPose] = [], lockedJoints: [JointID] = [], constraints: [BoneConstraint] = [],
                correctives: [RigCorrective] = []) {
        self.mode = mode
        self.bindRevision = bindRevision
        self.collections = collections
        self.poses = poses
        self.lockedJoints = lockedJoints
        self.constraints = constraints
        self.correctives = correctives
    }
}

public extension SkeletonResource {
    /// Solve hierarchy independently of the persistent skin index order.
    func jointOrder() throws -> [Int] {
        guard joints.count <= 65536 else { throw PolyCoreError.invalidOperation("A skin supports at most 65536 joint indices.") }
        var lookup: [JointID: Int] = [:]
        for (i, joint) in joints.enumerated() {
            guard lookup.updateValue(i, forKey: joint.id) == nil else {
                throw PolyCoreError.invalidOperation("Duplicate joint ID in '\(name)'.")
            }
        }
        var queue: [Int] = []
        var children = [[Int]](repeating: [], count: joints.count)
        for (i,joint) in joints.enumerated() {
            if let parent = joint.parentJointID {
                guard let p = lookup[parent] else { throw PolyCoreError.invalidOperation("Missing parent for '\(joint.name)'.") }
                children[p].append(i)
            } else { queue.append(i) }
        }
        var cursor = 0
        while cursor < queue.count {
            queue.append(contentsOf: children[queue[cursor]])
            cursor += 1
        }
        guard queue.count == joints.count else { throw PolyCoreError.invalidOperation("Joint hierarchy contains a cycle.") }
        return queue
    }

    func validateRig() throws {
        _ = try jointOrder()
        let ids = Set(joints.map(\.id))
        for joint in joints {
            guard joint.restLocalTransform.isValid, joint.inverseBindMatrix.isFinite,
                  joint.boneLength.isFinite, joint.boneLength > 0 else {
                throw PolyCoreError.invalidOperation("Joint '\(joint.name)' has an invalid rest transform or length.")
            }
        }
        for (id, pose) in poseOverrides where !ids.contains(id) || !pose.isValid {
            throw PolyCoreError.invalidOperation("A pose refers to a missing joint or invalid transform.")
        }
        if let dynamics = bodyDynamics {
            let driven = Set(dynamics.map(\.joint))
            guard (1...64).contains(dynamics.count), driven.count == dynamics.count,
                  driven.isSubset(of: ids),
                  dynamics.allSatisfy({ control in
                      control.settings.valid && control.colliders.count <= 64 && control.colliders.allSatisfy {
                          ids.contains($0.start) && ids.contains($0.end) && !driven.contains($0.start)
                              && !driven.contains($0.end) && (0...10).contains($0.radius)
                      }
                  }) else {
                throw PolyCoreError.invalidOperation("Check dynamic bone settings and collider references on “\(name)”.")
            }
        }
        if let animal, let problem = animal.body.problem ?? (animal.paces.values.allSatisfy { (0.25...3).contains($0) } ? nil : "The pace goes from 0.25 to 3.") {
            throw PolyCoreError.invalidOperation("The settings of “\(name)” do not fit an animal. \(problem)")
        }
        guard let rig = rigAuthoring else { return }
        func validIDs(_ values: [JointID]) -> Bool {
            Set(values).count == values.count && values.allSatisfy(ids.contains)
        }
        if let connected = rig.connectedJoints {
            guard !connected.isEmpty, validIDs(connected) else {
                throw PolyCoreError.invalidOperation("Invalid connected bone references.")
            }
            let lengths = Dictionary(uniqueKeysWithValues: joints.map { ($0.id, $0.boneLength) })
            let attached = Set(connected)
            for bone in joints where attached.contains(bone.id) {
                guard let parent = bone.parentJointID, let length = lengths[parent],
                      bone.restLocalTransform.translation == SIMD3<Double>(0, length, 0) else {
                    throw PolyCoreError.invalidOperation("A connected bone head must coincide with its parent’s tail.")
                }
            }
        }
        guard validIDs(rig.lockedJoints),
              Set(rig.collections.map(\.id)).count == rig.collections.count,
              Set(rig.poses.map(\.id)).count == rig.poses.count,
              Set(rig.constraints.map(\.id)).count == rig.constraints.count,
              Set(rig.correctives.map(\.id)).count == rig.correctives.count,
              rig.collections.allSatisfy({ !$0.name.isEmpty && validIDs($0.joints) }),
              rig.poses.allSatisfy({ !$0.name.isEmpty && validIDs(($0.goals ?? []).map(\.jointID)) && ($0.goals ?? []).allSatisfy(\.offset.isFinite) && validIDs($0.joints.map(\.jointID)) &&
                  $0.joints.allSatisfy { $0.rotation.normalized() != nil && $0.translation.isFinite && $0.scale.isFinite } }),
              rig.constraints.allSatisfy({ ids.contains($0.jointID) && $0.target.isValid && (0...1).contains($0.influence) }),
              rig.correctives.allSatisfy({ ids.contains($0.jointID) && $0.rotation.normalized() != nil &&
                  (0.001...180).contains($0.falloffDegrees) && (0...1).contains($0.amplitude) }) else {
            throw PolyCoreError.invalidOperation("Invalid bone collection, lock, pose, corrective or constraint reference.")
        }
        try validateRelations()
    }

    /// Keep rest edits atomic. Existing bindings retain their exact joint indices.
    mutating func repairBindMatrices() throws {
        var next = self
        _ = try next.jointOrder()
        next.recomputeInverseBindMatrices()
        var rig = next.rigAuthoring ?? RigAuthoring()
        guard rig.bindRevision < UInt64.max else { throw PolyCoreError.invalidOperation("Bind revision overflow.") }
        rig.bindRevision += 1
        next.rigAuthoring = rig
        try next.validateRig()
        self = next
    }

    @discardableResult
    mutating func addBone(name: String, parent: JointID?, rest: Transform, length: Double) throws -> JointID {
        try checkBoneName(name)
        guard length.isFinite, length >= 0.01 else { throw PolyCoreError.invalidOperation("A new bone must be at least 0.01 m long.") }
        let joint = JointNode(name: name, parentJointID: parent, restLocalTransform: rest, boneLength: length)
        var next = self
        next.joints.append(joint)
        try next.repairBindMatrices()
        self = next
        return joint.id
    }

    mutating func editBone(_ id: JointID, name: String, parent: JointID?, rest: Transform, length: Double) throws {
        try checkBoneName(name, except: id)
        guard let i = joints.firstIndex(where: { $0.id == id }), length.isFinite, length >= 0.01 else {
            throw PolyCoreError.invalidOperation("Choose a bone and a valid length.")
        }
        var next = self
        let connected = Set(rigAuthoring?.connectedJoints ?? [])
        if connected.contains(id), (parent != joints[i].parentJointID || rest.translation != joints[i].restLocalTransform.translation) {
            throw PolyCoreError.invalidOperation("Disconnect this bone before changing its parent or head position.")
        }
        if length != joints[i].boneLength {
            for child in joints.indices where joints[child].parentJointID == id && connected.contains(joints[child].id) {
                let head = SIMD3<Double>(0, length, 0)
                next.joints[child].restLocalTransform.translation = head
                next.poseOverrides[joints[child].id]?.translation = head
            }
        }
        let pose = poseOverrides[id].map { RigJointPose($0, relativeTo: joints[i]) }
        next.joints[i].name = name
        next.joints[i].parentJointID = parent
        next.joints[i].restLocalTransform = rest
        next.joints[i].boneLength = length
        next.poseOverrides[id] = pose?.applied(to: next.joints[i])
        try next.repairBindMatrices()
        self = next
    }

    mutating func reparentBone(_ id: JointID, to parent: JointID?) throws {
        guard let bone = joints.first(where: { $0.id == id }) else { throw PolyCoreError.invalidOperation("Unknown joint.") }
        let matrices = restWorldMatrices()
        guard let world = matrices[id] else { throw PolyCoreError.invalidOperation("Invalid joint hierarchy.") }
        let parentWorld = parent.flatMap { matrices[$0] } ?? matrix_identity_double4x4
        try editBone(id, name: bone.name, parent: parent, rest: Transform.decompose(matrix: parentWorld.inverse * world),
                     length: bone.boneLength)
    }

    private func checkBoneName(_ value: String, except id: JointID? = nil) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !joints.contains(where: { $0.name == value && $0.id != id }) else {
            throw PolyCoreError.invalidOperation("Choose an unused bone name.")
        }
    }

    static func mirroredName(_ value: String) -> String {
        for (a,b) in [(".L",".R"), ("_L","_R"), ("-L","-R"), (".l",".r"), (" Left"," Right")] {
            if value.hasSuffix(a) { return String(value.dropLast(a.count)) + b }
            if value.hasSuffix(b) { return String(value.dropLast(b.count)) + a }
        }
        return value + ".R"
    }

    /// Reflect transforms across the skeleton X plane with a proper rotation
    /// on the reflected side, retaining the existing hierarchy and skin indices.
    @discardableResult
    mutating func mirrorBranch(_ jointID: JointID) throws -> [JointID: JointID] {
        try validateRig()
        let worlds = restWorldMatrices()
        var reflection = matrix_identity_double4x4
        reflection.columns.0.x = -1
        var next = self
        var mapping: [JointID: JointID] = [:]
        let connected = Set(rigAuthoring?.connectedJoints ?? [])
        for i in try jointOrder() {
            let source = joints[i]
            let mirroredParent = source.parentJointID.flatMap { mapping[$0] }
            guard source.id == jointID || mirroredParent != nil else { continue }
            let reflected = reflection * worlds[source.id]! * reflection
            var parentWorld = source.parentJointID.flatMap { worlds[$0] } ?? matrix_identity_double4x4
            if mirroredParent != nil { parentWorld = reflection * parentWorld * reflection }
            var rest = try Transform.decompose(matrix: parentWorld.inverse * reflected)
            let attached = connected.contains(source.id)
            if attached {
                guard mirroredParent != nil || simd_distance(rest.translation, source.restLocalTransform.translation) < 1e-9 else {
                    throw PolyCoreError.invalidOperation("Mirror the connected parent as well, or disconnect this branch first.")
                }
                rest.translation = source.restLocalTransform.translation
            }
            let name = Self.mirroredName(source.name)
            try next.checkBoneName(name)
            let copy = JointNode(name: name, parentJointID: mirroredParent ?? source.parentJointID,
                                 restLocalTransform: rest, boneLength: source.boneLength)
            next.joints.append(copy)
            mapping[source.id] = copy.id
            if attached { next.rigAuthoring?.connectedJoints?.append(copy.id) }
        }
        guard !mapping.isEmpty else { throw PolyCoreError.invalidOperation("Select a branch to mirror.") }
        if var rig = next.rigAuthoring {
            for i in rig.collections.indices {
                let copies = rig.collections[i].joints.compactMap { mapping[$0] }
                rig.collections[i].joints.append(contentsOf: copies)
            }
            next.rigAuthoring = rig
        }
        try next.repairBindMatrices()
        self = next
        return mapping
    }

    @discardableResult
    mutating func capturePose(name: String) throws -> UUID {
        try validateRig()
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PolyCoreError.invalidOperation("Name this pose.")
        }
        var rig = rigAuthoring ?? RigAuthoring(mode: .pose)
        let values = joints.map { RigJointPose(poseOverrides[$0.id] ?? $0.restLocalTransform, relativeTo: $0) }
        let pose = RigPose(id: UUID(), name: name, joints: values)
        rig.poses.append(pose)
        rigAuthoring = rig
        return pose.id
    }

    mutating func applyPose(_ id: UUID) throws {
        try validateRig()
        guard let pose = rigAuthoring?.poses.first(where: { $0.id == id }) else {
            throw PolyCoreError.invalidOperation("Choose a saved pose.")
        }
        let targets = Dictionary(uniqueKeysWithValues: joints.map { ($0.id,$0) })
        var next = self
        for item in pose.joints {
            if let target = targets[item.jointID] { next.poseOverrides[target.id] = item.applied(to: target) }
        }
        for (goal, point) in goalPlaces(of: pose) {
            if let i = next.ikConstraints.firstIndex(where: { $0.id == goal && $0.targetObjectID == nil }) { next.ikConstraints[i].targetWorldPosition = point }
        }
        try next.validateRig()
        self = next
    }

    /// Explicit mapping goes from source to destination. Without one, match
    /// unique bone names and reject an empty or ambiguous mapping.
    mutating func retargetPose(from source: SkeletonResource, mapping: [JointID: JointID] = [:]) throws {
        try source.validateRig()
        try validateRig()
        var table = mapping
        if table.isEmpty {
            let byName = Dictionary(grouping: joints, by: \.name)
            for bone in source.joints {
                if let candidates = byName[bone.name] {
                    guard candidates.count == 1 else { throw PolyCoreError.invalidOperation("Ambiguous bone '\(bone.name)'.") }
                    table[bone.id] = candidates[0].id
                }
            }
        }
        let targets = Dictionary(uniqueKeysWithValues: joints.map { ($0.id,$0) })
        guard !table.isEmpty, Set(table.values).count == table.count,
              Set(table.keys).isSubset(of: Set(source.joints.map(\.id))), table.values.allSatisfy({ targets[$0] != nil }) else {
            throw PolyCoreError.invalidOperation("Retargeting needs a one-to-one mapping between existing bones.")
        }
        var next = self
        for bone in source.joints {
            guard let id = table[bone.id], let target = targets[id] else { continue }
            let tf = source.poseOverrides[bone.id] ?? bone.restLocalTransform
            next.poseOverrides[id] = RigJointPose(tf, relativeTo: bone).applied(to: target)
        }
        try next.validateRig()
        self = next
    }
}

public extension SkeletonResource {
    /// Copy static FK rotations across different rest axes (including bone roll).
    /// Only the target's selected branch participates when branch is present.
    /// Remains a pure edit so dragging a mix slider always starts from the original pose.
    func matchingPoseAxes(from source: SkeletonResource, amount: Double = 1, branch: JointID? = nil,
                          mapping: [JointID: JointID] = [:]) throws -> (rig: SkeletonResource, matched: Set<JointID>) {
        guard (0...1).contains(amount) else {
            throw PolyCoreError.invalidOperation("Choose a pose strength between 0 and 100%.")
        }
        try source.validateRig()
        try validateRig()
        let sources = Dictionary(uniqueKeysWithValues: source.joints.map { ($0.id, $0) })
        let targets = Dictionary(uniqueKeysWithValues: joints.map { ($0.id, $0) })
        guard branch.map({ targets[$0] != nil }) ?? true else {
            throw PolyCoreError.invalidOperation("Choose an existing bone to start the branch.")
        }
        let order = try jointOrder()
        var scope = Set<JointID>()
        for i in order {
            let joint = joints[i]
            if branch == nil || joint.id == branch || joint.parentJointID.map(scope.contains) == true {
                scope.insert(joint.id)
            }
        }
        var table = mapping
        if table.isEmpty {
            let byName = Dictionary(grouping: joints.filter { scope.contains($0.id) }, by: \.name)
            for joint in source.joints {
                guard let candidates = byName[joint.name] else { continue }
                guard candidates.count == 1 else { throw PolyCoreError.invalidOperation("Ambiguous bone ‘\(joint.name)’.") }
                table[joint.id] = candidates[0].id
            }
        }
        guard Set(table.values).count == table.count, table.keys.allSatisfy({ sources[$0] != nil }),
              table.values.allSatisfy({ targets[$0] != nil }) else {
            throw PolyCoreError.invalidOperation("Each rotation needs a unique source and destination bone.")
        }
        let matched = Set(table.values).intersection(scope)
        guard !matched.isEmpty else { throw PolyCoreError.invalidOperation("No matching bones in the chosen scope.") }
        guard amount > 0 else { return (self, matched) }

        // Orientations, not inverse binds, define the rest bases. Include all ancestors
        // even when the branch begins in the middle of an arm or a leg.
        func axes(_ rig: SkeletonResource, order: [Int]) -> [JointID: Quatd] {
            var result: [JointID: Quatd] = [:]
            for i in order {
                let joint = rig.joints[i]
                let parent = joint.parentJointID.flatMap { result[$0] } ?? .identity
                result[joint.id] = (parent * joint.restLocalTransform.rotation).normalized()
            }
            return result
        }
        let ownAxes = axes(self, order: order)
        let theirAxes = axes(source, order: try source.jointOrder())
        var next = self
        for (from, to) in table where matched.contains(to) {
            guard let a = sources[from], let b = targets[to], let input = theirAxes[from], let output = ownAxes[to] else {
                throw PolyCoreError.invalidOperation("The rest axes of this bone cannot be matched.")
            }
            let local = source.poseOverrides[from] ?? a.restLocalTransform
            let delta = a.restLocalTransform.rotation.inverse * local.rotation
            let basis = output.inverse * input
            let goal = b.restLocalTransform.rotation * (basis * delta * basis.inverse)
            var pose = poseOverrides[to] ?? b.restLocalTransform
            pose.rotation = Quatd.slerp(pose.rotation, goal, t: amount)
            next.poseOverrides[to] = pose
        }
        try next.validateRig()
        return (next, matched)
    }
}
