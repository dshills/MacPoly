import Foundation
import PolyCore
import simd

/// Lets a foot tilt with the goal that its leg reaches for, so that heel and toes both stay on a slope.
public enum FootTilt {
    public typealias Moment = ObjectRuleSetup.Moment

    /// A leg goal that follows an object, and the armature it belongs to.
    public struct Leg: Sendable {
        public let rig: SkeletonID
        public var goal: IKConstraint
    }

    /// The legs that reach for this object with a foot. Arms reach for things too, but a hand keeps its own turn.
    public static func feet(reachingFor object: ObjectID, in scene: DocumentSnapshot) -> [Leg] {
        scene.skeletons.values.sorted { $0.id < $1.id }.flatMap { rig in
            rig.ikConstraints.filter { $0.targetObjectID == object && $0.weight > 0 && isFoot($0, of: rig) }.map { Leg(rig: rig.id, goal: $0) }
        }
    }

    /// A foot hangs below its hip, near the lowest bones of the armature.
    static func isFoot(_ goal: IKConstraint, of rig: SkeletonResource) -> Bool {
        let chain = rig.chain(endingAt: goal.endEffectorJointID, length: goal.chainLength + 1), rest = rig.restWorldMatrices()
        guard chain.count > 1, let hip = rest[chain[0].id]?.transformPoint(.zero), let ankle = rest[goal.endEffectorJointID]?.transformPoint(.zero) else { return false }
        let heights = rest.values.map { $0.transformPoint(.zero).y }, low = heights.min() ?? 0, high = heights.max() ?? 0
        return hip.y - ankle.y > 0.7 * simd_distance(hip, ankle) && ankle.y <= low + 0.25 * (high - low)
    }

    /// Whether a goal can hand its turn on: it follows an object, and there is a bone above the foot.
    public static func canTilt(_ goal: IKConstraint, of rig: SkeletonResource, in scene: DocumentSnapshot) -> Bool {
        goal.targetObjectID.map { scene.objects[$0] != nil } == true && rig.chain(endingAt: goal.endEffectorJointID, length: goal.chainLength + 1).count > 1
    }

    /// The goal with the tilt switched on. The foot stands flat while its goal is turned as it is now, not counting the slope under it.
    public static func tilting(_ goal: IKConstraint, of id: SkeletonID, in scene: DocumentSnapshot, at moment: Moment) throws -> IKConstraint {
        guard let rig = scene.skeletons[id], canTilt(goal, of: rig, in: scene), let target = goal.targetObjectID else {
            throw PolyCoreError.invalidOperation("A foot can only tilt with an object that its leg reaches for. Give “\(goal.name)” an object as its goal first.")
        }
        var stage = scene
        for i in stage.objects[target]?.constraints.indices ?? 0..<0 {
            guard case .rule(.surface(var rule, let ground)) = stage.objects[target]?.constraints[i].kind else { continue }
            rule.leans = false
            stage.objects[target]?.constraints[i].kind = .rule(.surface(rule, on: ground))
        }
        let shown = try BoneAttachmentMotion.Shown(stage, moment), world = try shown.world(target)
        let own = rig.place(in: shown.plan.matrices).map { $0.inverse * world } ?? world
        var result = goal
        result.flatTurn = SkinningEvaluator.extractRotation(own)
        return result
    }

    /// How high the ankle stands above the sole, how long the foot is, and the height of the floor that it stands on at rest, in the world. Taken from the skin that follows the foot, or from its bones without one.
    public static func sole(of goal: IKConstraint, on id: SkeletonID, in scene: DocumentSnapshot) -> (height: Double, length: Double, floor: Double)? {
        guard let rig = scene.skeletons[id] else { return nil }
        let rest = rig.restWorldMatrices()
        guard let ankle = rest[goal.endEffectorJointID]?.transformPoint(.zero) else { return nil }
        let table = Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0) })
        func belongs(_ joint: JointNode) -> Bool {
            var next: JointNode? = joint, steps = 0
            while let bone = next, steps <= rig.joints.count {
                if bone.id == goal.endEffectorJointID { return true }
                next = bone.parentJointID.flatMap { table[$0] }
                steps += 1
            }
            return false
        }
        let foot = Set(rig.joints.indices.filter { belongs(rig.joints[$0]) })
        var points = [SIMD3<Double>]()
        for object in scene.objects.values {
            guard let data = object.kind.meshData, let skin = data.skinBinding, skin.skeletonID == id, let mesh = scene.meshes[data.meshID] else { continue }
            let seen = scene.matrix(of: object.id, asSeenBy: rig)
            let bones = Dictionary(uniqueKeysWithValues: foot.map { ($0, (rest[rig.joints[$0].id] ?? matrix_identity_double4x4) * rig.joints[$0].inverseBindMatrix * seen) })
            withExtendedLifetime(mesh) {
                for vertex in mesh.vertices {
                    guard let influence = skin.vertexWeights[vertex.id], let most = (0..<4).max(by: { influence.weights[$0] < influence.weights[$1] }),
                          influence.weights[most] > 0, let place = bones[Int(influence.jointIndices[most])] else { continue }
                    points.append(place.transformPoint(SIMD3(vertex.position.x, vertex.position.y, vertex.position.z)))
                }
            }
        }
        if points.isEmpty {
            for index in foot { if let place = rest[rig.joints[index].id] { points += [place.transformPoint(.zero), place.transformPoint([0, rig.joints[index].boneLength, 0])] } }
        }
        guard let first = points.first else { return nil }
        let low = points.reduce(first, simd_min), high = points.reduce(first, simd_max)
        let place = scene.rigPlace(of: rig) ?? matrix_identity_double4x4, size = simd_length(SIMD3(place.columns.1.x, place.columns.1.y, place.columns.1.z))
        return (max(0, ankle.y - low.y) * size, max(high.x - low.x, high.z - low.z) * size, place.transformPoint([ankle.x, min(low.y, ankle.y), ankle.z]).y)
    }

    /// Prepares a new Stay on a Surface for the goal of a foot: the sole touches, the goal leans, and the foot tilts with it.
    /// Nothing changes for other objects. `legs` belong into the same undo step. `ground` is nil for a level floor.
    public static func planting(_ rule: SurfaceRule, _ object: ObjectID, on ground: ObjectID?, in scene: DocumentSnapshot, at moment: Moment) throws -> (rule: SurfaceRule, legs: [Leg]) {
        let feet = feet(reachingFor: object, in: scene)
        guard let first = feet.first else { return (rule, []) }
        var rule = rule
        let way = rule.way
        (rule.way, rule.leans) = (.rest, true)
        if let sole = sole(of: first.goal, on: first.rig, in: scene) {
            let shown = try BoneAttachmentMotion.Shown(scene, moment)
            // A control with a shape of its own is measured from that, although the leg reaches for its pivot.
            let below = try Underside.of(object, in: scene, world: shown.world(object), seconds: 0)?.depth(shown.world(object)) ?? 0
            rule.gap = sole.height - below
            rule.width = max(0.01, sole.length)
        }
        let resting = rule
        rule.way = way
        rule = try keepingHeight(rule, on: ground, after: resting, on: ground, object, in: scene, at: moment)
        return (rule, try feet.map { Leg(rig: $0.rig, goal: try tilting($0.goal, of: $0.rig, in: scene, at: moment)) })
    }

    /// Another way to stay on the ground, or a level floor instead of an object, leaves a standing foot as high as it was above what it stands on.
    /// The keys of a walk hold the goal at the ankle already, so riding must not add the ankle again, however the rule came to ride.
    /// Other objects, and rules that keep both, stay as they are.
    public static func keepingHeight(_ next: SurfaceRule, on ground: ObjectID?, after old: SurfaceRule, on former: ObjectID?, _ object: ObjectID,
                                     in scene: DocumentSnapshot, at moment: Moment) throws -> SurfaceRule {
        let rides = next.way == .ride, rode = old.way == .ride
        guard rides != rode || (ground == nil) != (former == nil), let foot = feet(reachingFor: object, in: scene).first,
              let sole = sole(of: foot.goal, on: foot.rig, in: scene) else { return next }
        let world = try BoneAttachmentMotion.Shown(scene, moment).world(object)
        let low = try Underside.of(object, in: scene, world: world, seconds: 0)?.depth(world) ?? 0
        // The goal of a standing foot in its keys, and its height above the ground with the former rule.
        let home = sole.floor + sole.height, height = rode ? old.gap + home - old.level : old.gap + low
        var result = next
        // For an object, the level is what riding counts from. Without one, it is the floor itself.
        if ground == nil, former != nil { result.level = 0 }
        result.gap = height - low
        if rides {
            if ground == nil { result.gap = height - home + result.level } else { result.level = home - low }
        }
        return result
    }

    /// The same for a whole constraint, after a person or an agent chose another way or another ground.
    public static func keepingHeight(_ next: ObjectConstraint, after old: ObjectConstraint, _ object: ObjectID, in scene: DocumentSnapshot, at moment: Moment) throws -> ObjectConstraint {
        guard case .rule(.surface(let rule, let ground)) = next.kind, case .rule(.surface(let known, let former)) = old.kind else { return next }
        var result = next
        result.kind = .rule(.surface(try keepingHeight(rule, on: ground, after: known, on: former, object, in: scene, at: moment), on: ground))
        return result
    }
}

extension SkinningEvaluator {
    /// How far the goal of a foot has turned since the foot stood flat, in the armature's own space. Nil when the foot does not tilt.
    static func tilt(_ goal: IKConstraint, objects: [ObjectID: simd_double4x4]) -> Quatd? {
        guard let flat = goal.flatTurn, let target = goal.targetObjectID.flatMap({ objects[$0] }) else { return nil }
        return (extractRotation(target) * flat.inverse).normalized()
    }

    /// The turn of a foot in the armature's own space. Call it before the leg is solved, while `worlds` still shows the keyed pose.
    /// The foot keeps the turn that its keys give it, such as a heel that rolls up, and tilts with the ground on top. A leg without a pose of its own
    /// says nothing about the foot, so then it stands as it does at rest, however the hips sway.
    static func wantedFoot(_ goal: IKConstraint, _ skeleton: SkeletonResource, jointByID: [JointID: JointNode], pose: EvaluatedPose,
                           objects: [ObjectID: simd_double4x4], locals: [JointID: Transform], worlds: [JointID: simd_double4x4]) -> Quatd? {
        guard let tilt = tilt(goal, objects: objects) else { return nil }
        let chain = buildIKChain(endEffectorID: goal.endEffectorJointID, chainLength: goal.chainLength, jointByID: jointByID)
        guard chain.count > 1, let foot = locals[goal.endEffectorJointID] else { return nil }
        let isPosed = chain.dropLast().contains { bone in
            pose.jointRotations[bone.id] != nil || skeleton.poseOverrides[bone.id].map { $0.rotation.angularDistanceRadians(to: bone.restLocalTransform.rotation) > 1e-9 } == true
        }
        var above = Quatd.identity
        if isPosed {
            guard let shin = worlds[chain[chain.count - 2].id] else { return nil }
            above = extractRotation(shin)
        } else {
            var rest = matrix_identity_double4x4, next: JointNode? = chain[chain.count - 2], steps = 0
            while let bone = next, steps <= jointByID.count {
                rest = bone.restLocalTransform.matrix * rest
                next = bone.parentJointID.flatMap { jointByID[$0] }
                steps += 1
            }
            above = extractRotation(rest)
        }
        return (tilt * above * foot.rotation).normalized()
    }
}

extension Transform {
    /// Turns a bone toward a rotation of the armature's space.
    mutating func turn(to wanted: Quatd, below parent: simd_double4x4, share: Double) {
        guard let next = (SkinningEvaluator.extractRotation(parent).inverse * wanted).normalized() else { return }
        rotation = Quatd.slerp(rotation, next, t: share)
    }
}
