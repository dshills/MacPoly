import Foundation
import simd

/// Carries poses and moves from one rest position of a skeleton to another, for bones with the same IDs.
///
/// Keys hold the whole place of a bone below its parent. After arms got longer, old keys would pull the hands back to the old length.
/// Every limb keeps the direction that it had, whether the figure now rests with its arms up or down and whichever way the axes
/// of its bones point. Lengths come from the new rest.
struct RestCarry {
    private struct Bone {
        /// From the axes of the bone, and of its parent, to the axes that they have now.
        var turn = Quatd.identity, above = Quatd.identity
        var old: Transform, new: Transform
        /// How much further the bone moves now. Longer legs take longer steps.
        var reach = 1.0
        var isSame: Bool { old == new && turn == .identity && above == .identity }
    }

    /// Where a limb rests, before and now.
    private struct Limb {
        var from: SIMD3<Double>, to: SIMD3<Double>, swing: Quatd
        /// The way to the next joint now, and how much longer it is than it was.
        var way = SIMD3<Double>.zero, stretch = 1.0
    }

    private var bones = [JointID: Bone](), limbs = [JointID: Limb]()

    /// Whether anything has to be carried at all.
    var isNeeded: Bool { bones.values.contains { !$0.isSame } }

    init(from old: SkeletonResource, to new: SkeletonResource) throws {
        let before = Dictionary(uniqueKeysWithValues: old.joints.map { ($0.id, $0) }), after = Dictionary(uniqueKeysWithValues: new.joints.map { ($0.id, $0) })
        let oldPlaces = old.restWorldMatrices(), newPlaces = new.restWorldMatrices()
        var children = [JointID: [JointID]]()
        for joint in new.joints {
            if let parent = joint.parentJointID, before[joint.id]?.parentJointID == parent { children[parent, default: []].append(joint.id) }
        }
        func place(_ all: [JointID: simd_double4x4], _ id: JointID) -> SIMD3<Double>? { all[id].map { [$0.columns.3.x, $0.columns.3.y, $0.columns.3.z] } }
        var swings = [JointID: Quatd](), oldTurns = [JointID: Quatd](), newTurns = [JointID: Quatd]()
        for i in try old.jointOrder() {
            let joint = old.joints[i]
            oldTurns[joint.id] = ((joint.parentJointID.flatMap { oldTurns[$0] } ?? .identity) * joint.restLocalTransform.rotation).normalized() ?? .identity
        }
        for i in try new.jointOrder() {
            let joint = new.joints[i], id = joint.id
            let turn = ((joint.parentJointID.flatMap { newTurns[$0] } ?? .identity) * joint.restLocalTransform.rotation).normalized() ?? .identity
            newTurns[id] = turn
            // How the limb was turned in the world between the two rests, judged by where its children are.
            var swing = joint.parentJointID.flatMap { swings[$0] } ?? .identity
            guard let was = before[id], let oldTurn = oldTurns[id], let from = place(oldPlaces, id), let to = place(newPlaces, id) else { swings[id] = swing; continue }
            let ways: [(SIMD3<Double>, SIMD3<Double>)] = (children[id] ?? []).compactMap { child in
                guard let a = place(oldPlaces, child).flatMap({ ($0 - from).normalized() }), let b = place(newPlaces, child).flatMap({ ($0 - to).normalized() }) else { return nil }
                return (a, b)
            }
            if !ways.isEmpty {
                for _ in 0..<64 {
                    let step = ways.reduce(SIMD3<Double>.zero) { $0 + simd_cross(swing.rotate($1.0), $1.1) } / Double(ways.count), size = simd_length(step)
                    guard size > 1e-9 else { break }
                    swing = (Quatd(axis: step, angleRadians: asin(min(1, size))) * swing).normalized() ?? swing
                }
            }
            swings[id] = swing
            var limb = Limb(from: from, to: to, swing: swing)
            if let next = children[id], next.count == 1, let a = place(oldPlaces, next[0]), let b = place(newPlaces, next[0]), let way = (b - to).normalized(), simd_distance(a, from) > 1e-6 {
                limb.way = way
                limb.stretch = simd_distance(b, to) / simd_distance(a, from)
            }
            limbs[id] = limb
            var bone = Bone(old: was.restLocalTransform, new: joint.restLocalTransform)
            let fit = (turn.inverse * swing * oldTurn).normalized() ?? .identity
            // Axes are chosen in quarter turns. Less than that comes from other proportions, and the pose says already where the limb points.
            if 2 * acos(min(1, abs(fit.w))) > 25 * .pi / 180 { bone.turn = fit }
            bone.above = joint.parentJointID.flatMap { bones[$0]?.turn } ?? .identity
            let a = simd_length(bone.old.translation), b = simd_length(bone.new.translation)
            if a > 1e-6, b > 1e-6, (0.001...1000).contains(b / a) { bone.reach = b / a }
            bones[id] = bone
        }
    }

    /// Nil when this bone does not change, or is not in both.
    private func changing(_ id: JointID) -> Bone? { bones[id].flatMap { $0.isSame ? nil : $0 } }

    func turn(_ id: JointID) -> Quatd { bones[id]?.turn ?? .identity }

    func pose(_ pose: Transform, of id: JointID) -> Transform {
        guard let bone = changing(id) else { return pose }
        return Transform(translation: Self.translation(pose.translation, bone), rotation: rotation(pose.rotation, of: id), scale: pose.scale * (bone.new.scale / bone.old.scale))
    }

    func rotation(_ value: Quatd, of id: JointID) -> Quatd {
        guard let bone = changing(id) else { return value }
        return (bone.above * value * bone.turn.inverse).normalized() ?? value
    }

    private static func translation(_ value: SIMD3<Double>, _ bone: Bone) -> SIMD3<Double> {
        bone.new.translation + bone.above.rotate(value - bone.old.translation) * bone.reach
    }

    /// Where a point of the old figure at rest belongs on the new one, if only this bone holds it.
    func point(_ point: SIMD3<Double>, on id: JointID) -> SIMD3<Double> {
        guard let limb = limbs[id] else { return point }
        var way = limb.swing.rotate(point - limb.from)
        let along = simd_dot(way, limb.way)
        if along > 0 { way += limb.way * along * (limb.stretch - 1) }
        return limb.to + way
    }

    /// Something that hangs on a bone.
    func offset(_ offset: ChildOfInverse, on id: JointID) throws -> ChildOfInverse {
        guard let turn = bones[id]?.turn, turn != .identity else { return offset }
        return try ChildOfInverse(affine: Transform(rotation: turn).matrix * offset.matrix)
    }

    /// `isAdded` is for moves that are laid over others and hold only differences.
    func track(_ track: AnimationTrack, isAdded: Bool = false) -> AnimationTrack {
        let id: JointID
        switch track.target {
        case .jointTranslation(_, let joint), .jointRotation(_, let joint), .jointScale(_, let joint): id = joint
        default: return track
        }
        guard let bone = changing(id) else { return track }
        var result = track
        for i in result.keyframes.indices {
            var key = result.keyframes[i]
            switch (track.target, key.value) {
            case (.jointTranslation, .vec3(let value)):
                key.value = .vec3(isAdded ? bone.above.rotate(value) * bone.reach : Self.translation(value, bone))
                func slope(_ list: [Double]?) -> [Double]? {
                    guard let list, list.count == 3 else { return list }
                    let v = bone.above.rotate([list[0], list[1], list[2]]) * bone.reach
                    return [v.x, v.y, v.z]
                }
                key.inTangent = slope(key.inTangent)
                key.outTangent = slope(key.outTangent)
            case (.jointRotation, .quat(let value)):
                let before = isAdded ? bone.turn : bone.above, after = bone.turn.inverse
                key.value = .quat((before * value * after).normalized() ?? value)
                func slope(_ list: [Double]?) -> [Double]? {
                    guard let list, list.count == 4 else { return list }
                    let v = before * Quatd(x: list[0], y: list[1], z: list[2], w: list[3]) * after
                    return [v.x, v.y, v.z, v.w]
                }
                key.inTangent = slope(key.inTangent)
                key.outTangent = slope(key.outTangent)
            case (.jointScale, .vec3(let value)) where !isAdded:
                let ratio = bone.new.scale / bone.old.scale
                key.value = .vec3(value * ratio)
                func slope(_ list: [Double]?) -> [Double]? { list.map { $0.count == 3 ? [$0[0] * ratio.x, $0[1] * ratio.y, $0[2] * ratio.z] : $0 } }
                key.inTangent = slope(key.inTangent)
                key.outTangent = slope(key.outTangent)
            default: break
            }
            result.keyframes[i] = key
        }
        return result
    }
}
