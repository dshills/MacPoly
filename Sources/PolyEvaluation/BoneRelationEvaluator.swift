import Foundation
import PolyCore
import simd

/// Bones that follow objects, curves and other bones. A bone is finished in one
/// visit: its parent, inverse kinematics that turns it, any Spline IK it is part
/// of, then its own relations in the order the artist listed them. Sources are
/// always finished first.
extension SkinningEvaluator {
    struct RelationInputs {
        let objects: [ObjectID: simd_double4x4]
        let curves: [ObjectID: CurveSource]
        var pose = EvaluatedPose()
    }

    static func solveRelations(_ skeleton: SkeletonResource, jointByID: [JointID: JointNode], inputs: RelationInputs,
                               locals: inout [JointID: Transform]) throws(WorldEvaluationError) -> [JointID: simd_double4x4] {
        func invalid(_ id: JointID, _ text: String) -> WorldEvaluationError { .init("EVAL_INVALID_RIG", id, text) }
        let order: [Int]
        do { order = try skeleton.relationOrder() } catch {
            throw WorldEvaluationError("EVAL_INVALID_RIG", skeleton.id, error.localizedDescription)
        }
        // Each solver runs when the first bone it turns is reached.
        var reaches = [JointID: [IKConstraint]](), splines = [JointID: [BoneRelation]](), own = [JointID: [BoneRelation]]()
        for item in skeleton.ikConstraints where item.weight != 0 {
            guard let root = buildIKChain(endEffectorID: item.endEffectorJointID, chainLength: max(1, min(32, item.chainLength)),
                                          jointByID: jointByID).first else {
                throw WorldEvaluationError("EVAL_MISSING_DEPENDENCY", skeleton.id, "Missing end effector for '\(item.name)'.")
            }
            reaches[root.id, default: []].append(item)
        }
        for item in skeleton.relations where item.isActive {
            if case .splineIK(_, let length, _, _) = item.kind {
                guard let root = skeleton.chain(endingAt: item.jointID, length: length).first else { continue }
                splines[root.id, default: []].append(item)
            } else { own[item.jointID, default: []].append(item) }
        }
        var worlds = [JointID: simd_double4x4]()
        worlds.reserveCapacity(order.count)
        // Feet that tilt with their goals. They turn when their own turn comes, because the leg above them can still change.
        var feet = [JointID: (turn: Quatd, share: Double)]()
        for index in order {
            let bone = skeleton.joints[index]
            let parent = bone.parentJointID.flatMap { worlds[$0] } ?? matrix_identity_double4x4
            func refresh(_ chain: [JointNode]) {
                var frame = parent
                for link in chain {
                    frame = frame * (locals[link.id] ?? link.restLocalTransform).matrix
                    worlds[link.id] = frame
                }
            }
            for item in reaches[bone.id] ?? [] {
                refresh(buildIKChain(endEffectorID: item.endEffectorJointID, chainLength: item.chainLength, jointByID: jointByID))
                let foot = wantedFoot(item, skeleton, jointByID: jointByID, pose: inputs.pose, objects: inputs.objects, locals: locals, worlds: worlds)
                if let foot { feet[item.endEffectorJointID] = (foot, item.weight) }
                try solveIK(item, skeleton: skeleton, jointByID: jointByID, objectWorldMatrices: inputs.objects,
                            localTransforms: &locals, worldByID: worlds)
            }
            if let foot = feet[bone.id] { locals[bone.id]?.turn(to: foot.turn, below: parent, share: foot.share) }
            for item in splines[bone.id] ?? [] {
                try solveSpline(item, skeleton: skeleton, parent: parent, inputs: inputs, locals: &locals)
            }
            var local = locals[bone.id] ?? bone.restLocalTransform
            for item in own[bone.id] ?? [] {
                let turned = item.kind.sourceJoint.flatMap { id in
                    jointByID[id].flatMap { source in locals[id].map { source.restLocalTransform.rotation.inverse * $0.rotation } }
                }
                try follow(item, bone: bone, parent: parent, worlds: worlds, inputs: inputs, sourceTurn: turned, local: &local)
                guard local.isValid else { throw invalid(bone.id, "'\(item.shownName)' made '\(bone.name)' singular.") }
            }
            locals[bone.id] = local
            worlds[bone.id] = parent * local.matrix
        }
        return worlds
    }

    private static func position(of target: BoneTarget, for item: BoneRelation, worlds: [JointID: simd_double4x4],
                                 inputs: RelationInputs) throws(WorldEvaluationError) -> SIMD3<Double> {
        let point: SIMD3<Double>?
        switch target {
        case .object(let id): point = inputs.objects[id].map(matrixTranslation)
        case .joint(let id): point = worlds[id].map(matrixTranslation)
        case .point(let value): point = value
        }
        guard let point, point.isFinite else {
            throw WorldEvaluationError("EVAL_MISSING_DEPENDENCY", item.jointID, "'\(item.shownName)' has lost its target.")
        }
        return point
    }

    private static func follow(_ item: BoneRelation, bone: JointNode, parent: simd_double4x4,
                               worlds: [JointID: simd_double4x4], inputs: RelationInputs, sourceTurn: Quatd?,
                               local: inout Transform) throws(WorldEvaluationError) {
        let share = item.influence
        let world = parent * local.matrix
        let turn = extractRotation(world), above = extractRotation(parent)
        func setWorldRotation(_ wanted: Quatd) {
            let next = (above.inverse * wanted).normalized() ?? local.rotation
            local.rotation = Quatd.slerp(local.rotation, next, t: share)
        }
        switch item.kind {
        case .dampedTrack(let target, let axis):
            let aim = try position(of: target, for: item, worlds: worlds, inputs: inputs) - matrixTranslation(world)
            // A target on the head gives no direction. Leave the bone as it is.
            guard aim.length > 1e-9 else { return }
            setWorldRotation(quaternionFromTo(turn.rotate(axis.unitVector), aim, fallbackAxis: turn.rotate(axis.sideVector)) * turn)
        case .stretchTo(let target, let keepVolume):
            let aim = try position(of: target, for: item, worlds: worlds, inputs: inputs) - matrixTranslation(world)
            let along = SIMD3(world.columns.1.x, world.columns.1.y, world.columns.1.z)
            let length = along.length * bone.boneLength
            guard aim.length > 1e-9, length > 1e-9 else { return }
            setWorldRotation(quaternionFromTo(along, aim, fallbackAxis: turn.rotate([1, 0, 0])) * turn)
            let ratio = 1 + (min(1000, max(0.001, aim.length / length)) - 1) * share
            local.scale.y *= ratio
            if keepVolume {
                local.scale.x /= ratio.squareRoot()
                local.scale.z /= ratio.squareRoot()
            }
        case .copyRotation(let source, let fromRest):
            guard let matrix = worlds[source] else {
                throw WorldEvaluationError("EVAL_MISSING_DEPENDENCY", item.jointID, "'\(item.shownName)' has lost its source bone.")
            }
            if fromRest { local.rotation = Quatd.slerp(local.rotation, bone.restLocalTransform.rotation * (sourceTurn ?? .identity), t: share) }
            else { setWorldRotation(extractRotation(matrix)) }
        case .limitRotation(let low, let high):
            let rest = bone.restLocalTransform.rotation
            let angles = anglesNearestZero(rest.inverse * local.rotation)
            let limited = simd_clamp(angles, low, high)
            // Untouched angles stay exact instead of passing through Euler and back.
            guard limited != angles else { return }
            local.rotation = Quatd.slerp(local.rotation, rest * Quatd.fromEulerXYZDegrees(limited), t: share)
        case .splineIK: break
        }
    }

    /// Every turn has two readings as X, Y and Z angles: `(x, y, z)` and `(x + 180, 180 - y, z + 180)`.
    /// The smaller one is what an artist means. Reading a 120 degree twist as (180, 60, 180) would limit all three axes.
    static func anglesNearestZero(_ turn: Quatd) -> SIMD3<Double> {
        let first = turn.toEulerXYZDegrees()
        func other(_ angle: Double) -> Double { angle > 0 ? angle - 180 : angle + 180 }
        let second = SIMD3(other(first.x), first.y < 0 ? -180 - first.y : 180 - first.y, other(first.z))
        return simd_length_squared(second) < simd_length_squared(first) ? second : first
    }

    /// Carries each bone's frame along its old chain and along the curve by the
    /// shortest turns. Roll depends on neither world up nor the curve's own
    /// orientation, so it cannot flip while the curve moves.
    private static func solveSpline(_ item: BoneRelation, skeleton: SkeletonResource, parent: simd_double4x4,
                                    inputs: RelationInputs, locals: inout [JointID: Transform]) throws(WorldEvaluationError) {
        guard case .splineIK(let id, let count, let stretch, let twist) = item.kind else { return }
        let chain = skeleton.chain(endingAt: item.jointID, length: count)
        guard let curve = inputs.curves[id], let placement = inputs.objects[id] else {
            throw WorldEvaluationError("EVAL_MISSING_DEPENDENCY", item.jointID, "'\(item.shownName)' has lost its curve.")
        }
        func invalid(_ text: String) -> WorldEvaluationError { .init("EVAL_INVALID_RIG", item.jointID, "'\(item.shownName)': \(text)") }
        let path: CurvePath
        do { path = try CurvePath(curve, transform: placement) } catch { throw invalid(error.localizedDescription) }

        var before = [simd_double4x4](), frame = parent
        for bone in chain {
            frame = frame * (locals[bone.id] ?? bone.restLocalTransform).matrix
            before.append(frame)
        }
        var heads = before.map(matrixTranslation)
        heads.append(before[chain.count - 1].transformPoint([0, chain[chain.count - 1].boneLength, 0]))
        let lengths = (0..<chain.count).map { simd_distance(heads[$0], heads[$0 + 1]) }
        let total = lengths.reduce(0, +)
        guard total.isFinite, lengths.allSatisfy({ $0 > 1e-9 }) else { throw invalid("Two bones of the chain start at the same place.") }

        var points = [path.frame(at: 0).position]
        if stretch {
            var passed = 0.0
            for length in lengths {
                passed += length
                points.append(path.frame(at: path.closed ? min(passed / total, 1 - 1e-9) * path.length : passed / total * path.length).position)
            }
        } else {
            var distance = 0.0
            for length in lengths {
                distance = reach(path, from: distance, chord: length)
                points.append(path.frame(at: distance).position)
            }
        }
        var oldFrame = Quatd.identity, newFrame = Quatd.identity
        var oldPrior: SIMD3<Double>?, newPrior = SIMD3<Double>.zero
        var above = parent, passed = 0.0
        for (i, bone) in chain.enumerated() {
            guard let old = (heads[i + 1] - heads[i]).normalized(), let new = (points[i + 1] - points[i]).normalized() else {
                throw invalid("The curve is too short for its bones.")
            }
            let rolled = extractRotation(before[i])
            if let oldPrior {
                oldFrame = quaternionFromTo(oldPrior, old, fallbackAxis: rolled.rotate([1, 0, 0])) * oldFrame
                newFrame = quaternionFromTo(newPrior, new, fallbackAxis: newFrame.rotate([1, 0, 0])) * newFrame
            } else { newFrame = quaternionFromTo(old, new, fallbackAxis: rolled.rotate([1, 0, 0])) }
            oldPrior = old
            newPrior = new
            passed += lengths[i]
            let spin = Quatd(axis: new, angleDegrees: twist * passed / total)
            let wanted = spin * newFrame * oldFrame.inverse * rolled
            var local = locals[bone.id] ?? bone.restLocalTransform
            local.rotation = Quatd.slerp(local.rotation, (extractRotation(above).inverse * wanted).normalized() ?? local.rotation, t: item.influence)
            if i == 0 || stretch {
                let spot = above.inverse.transformPoint(points[i])
                local.translation += (spot - local.translation) * item.influence
            }
            guard local.isValid else { throw invalid("The result is not finite.") }
            locals[bone.id] = local
            above = above * local.matrix
        }
    }

    /// The first distance along the path whose straight line from `start` has this length.
    private static func reach(_ path: CurvePath, from start: Double, chord: Double) -> Double {
        let origin = path.frame(at: start).position
        func gap(_ distance: Double) -> Double { simd_distance(path.frame(at: distance).position, origin) - chord }
        // A straight line is never longer than the path below it.
        var low = start, high = start + chord
        var steps = 0
        while gap(high) < 0, steps < 256 {
            low = high
            high += chord / 8
            steps += 1
        }
        // A closed curve smaller than the bone never gets there.
        guard gap(high) >= 0 else { return start + chord }
        for _ in 0..<48 {
            let middle = (low + high) / 2
            if gap(middle) < 0 { low = middle } else { high = middle }
        }
        return (low + high) / 2
    }
}

extension TrackAimAxis {
    var unitVector: SIMD3<Double> {
        switch self {
        case .posX: return [1, 0, 0]
        case .negX: return [-1, 0, 0]
        case .posY: return [0, 1, 0]
        case .negY: return [0, -1, 0]
        case .posZ: return [0, 0, 1]
        case .negZ: return [0, 0, -1]
        }
    }
    var sideVector: SIMD3<Double> { self == .posX || self == .negX ? [0, 1, 0] : [1, 0, 0] }
}
