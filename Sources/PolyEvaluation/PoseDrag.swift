import Foundation
import PolyCore
import simd

/// Turns gizmo motion into a pose. It captures the figure when the drag starts,
/// so every step is computed from the start and errors cannot add up.
///
/// The pose is what the artist sets. Constraints and IK come after it, and so
/// they keep working while a bone is dragged.
public struct PoseDrag: Sendable {
    public enum Motion: Sendable {
        case move(SIMD3<Double>)
        /// Every selected bone turns about its own head, so a selected finger curls.
        case rotate(Quatd)
        /// Along the axes of each bone.
        case scale(SIMD3<Double>)
    }

    public static let chainRange = 1...32

    public let skeletonID: SkeletonID
    /// The middle of the heads that move.
    public let pivot: SIMD3<Double>
    /// The pose on screen before constraints, for deciding which channels change.
    public let start: [JointID: Transform]
    private let skeleton: SkeletonResource
    private let bones: [JointNode]
    /// In the armature's own space, like the start.
    private let evaluated: [JointID: simd_double4x4]
    /// From there to the world, where they differ.
    private let place: simd_double4x4?
    private let objects: [ObjectID: simd_double4x4]
    private let curves: [ObjectID: CurveSource]
    private let pose: EvaluatedPose
    /// Above zero, moving a bone turns this many bones above it instead of pulling it loose.
    private let chain: Int

    /// The local transforms an animator sees as the pose: clip values over pose overrides over rest.
    public static func locals(of skeleton: SkeletonResource, pose: EvaluatedPose) -> [JointID: Transform] {
        Dictionary(uniqueKeysWithValues: skeleton.joints.map { joint in
            var local = skeleton.poseOverrides[joint.id] ?? joint.restLocalTransform
            if skeleton.isConnected(joint.id) { local.translation = joint.restLocalTransform.translation }
            else if let value = pose.jointTranslations[joint.id], value.isFinite { local.translation = value }
            if let value = pose.jointRotations[joint.id]?.normalized() { local.rotation = value }
            if let value = pose.jointScales[joint.id], value.isFinite { local.scale = value }
            return (joint.id, local)
        })
    }

    public init(skeleton: SkeletonResource, bones selected: Set<JointID>, pose: EvaluatedPose = .init(),
                objects: [ObjectID: simd_double4x4] = [:], curves: [ObjectID: CurveSource] = [:], chain: Int = 0) throws {
        let solved = try SkinningEvaluator.checkedSkeleton(skeleton, pose: pose, objectWorldMatrices: objects, curves: curves, inOwnSpace: true)
        bones = skeleton.joints.filter { selected.contains($0.id) }
        guard !bones.isEmpty else { throw PolyCoreError.invalidOperation("Click a bone first.") }
        guard chain == 0 || Self.chainRange.contains(chain) else { throw PolyCoreError.invalidOperation("Follow with 1 to 32 bones.") }
        self.skeleton = skeleton
        self.pose = pose
        self.objects = objects
        self.curves = curves
        self.chain = chain
        skeletonID = skeleton.id
        evaluated = solved.jointWorldMatrices
        start = Self.locals(of: skeleton, pose: pose)
        let heads = bones.compactMap { solved.jointWorldMatrices[$0.id]?.transformPoint(.zero) }
        place = skeleton.place(in: objects)
        let middle = heads.reduce(.zero, +) / Double(heads.count)
        pivot = place?.transformPoint(middle) ?? middle
    }

    /// The bone axes in world space, for a gizmo in local orientation.
    public func axes(of id: JointID) -> simd_double3x3? {
        evaluated[id].map { SkinningEvaluator.extractRotation((place ?? matrix_identity_double4x4) * $0).toMatrix3x3() }
    }

    /// Why a tool cannot move this selection, in words for the artist, or nil when it can.
    public func refusal(for motion: Motion) -> String? {
        let selected = Set(bones.map(\.id))
        switch motion {
        case .move:
            if chain > 0 {
                // These bones do the turning, so nothing else may hold them.
                let turning = Set(movable.filter { goal(of: $0.id) == nil }.flatMap { skeleton.chain(endingAt: $0.id, length: chain + 1).dropLast().map(\.id) })
                guard !turning.isEmpty else { return nil }
                return Self.holder(of: turning, in: skeleton).map { "“\($0.bone)” is turned by “\($0.name)”. Lower its influence, or follow fewer bones." }
            }
            for bone in movable where goal(of: bone.id) == nil && skeleton.isConnected(bone.id) {
                return "“\(bone.name)” is connected to its parent. Turn it with Rotate, or switch on Follow Chain to pull the bones above it along."
            }
            if let (bone, item) = driven(in: Set(movable.map(\.id)), headsOnly: true) { return "“\(bone)” is placed by “\(item)”. Move the target instead." }
        case .rotate:
            for item in skeleton.ikConstraints where item.weight >= 1 {
                let turned = skeleton.chain(endingAt: item.endEffectorJointID, length: item.chainLength + 1).dropLast()
                // A selection that also holds free bones still does something useful.
                if let bone = turned.first(where: { selected.contains($0.id) }), selected.isSubset(of: Set(turned.map(\.id))) {
                    return "“\(bone.name)” is turned by “\(item.name)”. Move the end of the chain instead, or lower the influence of the IK."
                }
            }
            if let (bone, item) = driven(in: selected, headsOnly: false) { return "“\(bone)” is turned by “\(item)”. Change its target or influence instead." }
        case .scale: break
        }
        let channel: BoneConstraint.Channel
        switch motion { case .move: channel = .location; case .rotate: channel = .rotation; case .scale: channel = .scale }
        let held = Set((skeleton.rigAuthoring?.constraints ?? []).filter { $0.influence >= 1 && ($0.channel == .transform || $0.channel == channel) }.map(\.jointID))
        if let bone = bones.first(where: { held.contains($0.id) }), selected.isSubset(of: held), !bones.contains(where: { goal(of: $0.id) != nil }) {
            return "A constraint of “\(bone.name)” holds it in place. Lower its influence in the Armature Workspace first."
        }
        return nil
    }

    /// The first bone in `ids` whose rotation something else decides.
    private static func holder(of ids: Set<JointID>, in rig: SkeletonResource) -> (bone: String, name: String)? {
        var held = [(JointID, String)]()
        for item in rig.ikConstraints where item.weight >= 1 {
            held += rig.chain(endingAt: item.endEffectorJointID, length: item.chainLength + 1).dropLast().map { ($0.id, item.name) }
        }
        for item in rig.relations where item.isActive && item.influence >= 1 {
            if case .splineIK(_, let length, _, _) = item.kind { held += rig.chain(endingAt: item.jointID, length: length).map { ($0.id, item.shownName) } }
        }
        for item in rig.rigAuthoring?.constraints ?? [] where item.influence >= 1 && (item.channel == .rotation || item.channel == .transform) {
            held.append((item.jointID, "a bone constraint"))
        }
        guard let first = held.first(where: { ids.contains($0.0) }) else { return nil }
        return (rig.joints.first { $0.id == first.0 }?.name ?? "", first.1)
    }

    private func driven(in ids: Set<JointID>, headsOnly: Bool) -> (String, String)? {
        for item in skeleton.relations where item.isActive && item.influence >= 1 {
            var owned: [JointNode] = []
            if case .splineIK(_, let length, let stretch, _) = item.kind {
                let bones = skeleton.chain(endingAt: item.jointID, length: length)
                owned = headsOnly && !stretch ? Array(bones.prefix(1)) : bones
            }
            if let bone = owned.first(where: { ids.contains($0.id) }), ids.isSubset(of: Set(owned.map(\.id))) { return (bone.name, item.shownName) }
        }
        return nil
    }

    /// Selected bones without a selected bone above them. The others follow anyway.
    private var movable: [JointNode] {
        let selected = Set(bones.map(\.id)), table = Dictionary(uniqueKeysWithValues: skeleton.joints.map { ($0.id, $0) })
        return bones.filter { bone in
            // A hand with its own goal does not follow the arm.
            if goal(of: bone.id) != nil { return true }
            var parent = bone.parentJointID
            while let id = parent {
                if selected.contains(id) { return false }
                parent = table[id]?.parentJointID
            }
            return true
        }
    }

    private func goal(of id: JointID) -> IKConstraint? {
        skeleton.ikConstraints.last { $0.endEffectorJointID == id && $0.weight > 0 }
    }

    /// The pose after this motion, always measured from the start of the drag.
    public func change(_ motion: Motion) throws -> PoseChange {
        if let refusal = refusal(for: motion) { throw PolyCoreError.invalidOperation(refusal) }
        var change = PoseChange()
        switch motion {
        case .rotate(let turn):
            guard var turn = turn.normalized() else { throw PolyCoreError.invalidOperation("The rotation is not finite.") }
            // The gizmo turns in the world. The pose is kept in the armature's own space.
            if let own = place.map(SkinningEvaluator.extractRotation) { turn = (own.inverse * turn * own).normalized() ?? turn }
            for bone in bones {
                guard let world = evaluated[bone.id], var local = start[bone.id] else { continue }
                // In the bone's own axes, which holds for any parent and any later constraint.
                let own = SkinningEvaluator.extractRotation(world)
                local.rotation = (local.rotation * own.inverse * turn * own).normalized() ?? local.rotation
                change.bones[bone.id] = local
            }
        case .scale(let factor):
            guard factor.isFinite else { throw PolyCoreError.invalidOperation("The scale is not finite.") }
            for bone in bones {
                guard var local = start[bone.id] else { continue }
                for k in 0..<3 {
                    let value = local.scale[k] * factor[k]
                    local.scale[k] = abs(value) < 1e-3 ? (value < 0 ? -1e-3 : 1e-3) : value
                }
                change.bones[bone.id] = local
            }
        case .move(let offset):
            guard offset.isFinite else { throw PolyCoreError.invalidOperation("The offset is not finite.") }
            let toRig = place?.inverse, offset = toRig?.transformDirection(offset) ?? offset
            var temporary = skeleton
            temporary.ikConstraints = []
            for bone in movable {
                guard let world = evaluated[bone.id] else { continue }
                let head = SkinningEvaluator.matrixTranslation(world)
                if let goal = goal(of: bone.id) {
                    // The goal can lie out of reach. Start from the goal, so the hand follows the pointer back at once.
                    let from = goal.targetObjectID.flatMap { objects[$0].map(SkinningEvaluator.matrixTranslation) }.map { toRig?.transformPoint($0) ?? $0 } ?? goal.targetWorldPosition
                    change.goals[goal.id] = from + offset
                } else if chain > 0, bone.parentJointID != nil {
                    let ancestors = skeleton.chain(endingAt: bone.id, length: chain + 1).count - 1
                    temporary.ikConstraints.append(IKConstraint(name: "Follow Chain", endEffectorJointID: bone.id, chainLength: ancestors,
                                                                targetWorldPosition: head + offset, maxIterations: 64))
                } else {
                    guard var local = start[bone.id] else { continue }
                    let parent = bone.parentJointID.flatMap { evaluated[$0] } ?? matrix_identity_double4x4
                    local.translation += parent.inverse.transformDirection(offset)
                    change.bones[bone.id] = local
                }
            }
            if !temporary.ikConstraints.isEmpty {
                for (id, local) in try followed(temporary) { change.bones[id] = local }
            }
        }
        return change
    }

    /// Solves the temporary chains on top of the pose and reads back the turned bones.
    private func followed(_ rig: SkeletonResource) throws -> [JointID: Transform] {
        let table = Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0) }), order = try rig.jointOrder()
        var locals = start, result = [JointID: Transform]()
        for item in rig.ikConstraints {
            let worlds = SkinningEvaluator.computeWorldMatrices(orderedIndices: order, joints: rig.joints, localTransforms: locals)
            let chain = SkinningEvaluator.buildIKChain(endEffectorID: item.endEffectorJointID, chainLength: item.chainLength, jointByID: table)
            try SkinningEvaluator.solveIK(item, skeleton: rig, jointByID: table, objectWorldMatrices: objects,
                                          localTransforms: &locals, worldByID: worlds)
            for bone in chain.dropLast() { result[bone.id] = locals[bone.id] }
        }
        return result
    }
}
