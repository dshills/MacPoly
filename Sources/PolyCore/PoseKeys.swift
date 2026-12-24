import Foundation
import simd

public extension SkeletonResource {
    /// The same armature with every bone and every IK goal back at rest.
    func atRest() -> SkeletonResource {
        applying(resetting(), clearing: true)
    }

    /// The armature posed by `change`. IK goals that follow an object become plain points here.
    func applying(_ change: PoseChange, clearing: Bool = false) -> SkeletonResource {
        var result = self
        if clearing { result.poseOverrides = [:] } else { result.poseOverrides.merge(change.bones) { $1 } }
        for index in result.ikConstraints.indices {
            if let pole = change.poles[result.ikConstraints[index].id] {
                result.ikConstraints[index].poleObjectID = nil
                result.ikConstraints[index].poleTargetPosition = pole
            }
            guard let point = change.goals[result.ikConstraints[index].id] else { continue }
            result.ikConstraints[index].targetObjectID = nil
            result.ikConstraints[index].targetWorldPosition = point
        }
        return result
    }
}

/// Whole poses measured from rest, to be written into a clip together.
public struct PoseKeys: Sendable {
    public var poses: [(frame: Int, change: PoseChange)]
    /// Curves run smoothly through every key. Otherwise the motion is even between two keys.
    public var isSmooth: Bool
    /// The clip starts again here, so the first pose returns at this frame.
    public var loopFrame: Int?

    public init(poses: [(frame: Int, change: PoseChange)], isSmooth: Bool = true, loopFrame: Int? = nil) {
        self.poses = poses
        self.isSmooth = isSmooth
        self.loopFrame = loopFrame
    }
}

public extension DocumentSnapshot {
    /// One undo step that writes `keys` into `clip`, which is added when the project does not have it yet.
    /// A bone or goal that any pose moves gets a key in every pose, and its older keys in between go, so nothing drifts in from another key.
    func poseKeysCommand(_ keys: PoseKeys, skeletonID: SkeletonID, clip: AnimationClip, label: String) throws -> DocumentCommand {
        guard let rig = skeletons[skeletonID] else { throw PolyCoreError.invalidOperation("Choose an armature.") }
        var poses = keys.poses.sorted { $0.frame < $1.frame }
        guard let first = poses.first, let last = poses.last else { throw PolyCoreError.invalidOperation("Give at least one key.") }
        guard Set(poses.map(\.frame)).count == poses.count else { throw PolyCoreError.invalidOperation("Two keys have the same frame.") }
        if let loop = keys.loopFrame {
            guard loop > last.frame else { throw PolyCoreError.invalidOperation("The loop has to start again after the last key, at frame \(last.frame + 1) or later.") }
            poses.append((loop, first.change))
        }
        let isNew = clips[clip.id] == nil
        var range = clip
        let end = keys.loopFrame.map { $0 - 1 } ?? last.frame
        if isNew {
            range.startFrame = first.frame
            range.endFrame = max(end, first.frame)
        } else {
            range.startFrame = min(clip.startFrame, first.frame)
            range.endFrame = max(clip.endFrame, end)
        }
        // A longer clip keeps its own end.
        if let loop = keys.loopFrame, range.endFrame == loop - 1 { range.terminalKeyFrame = loop }
        else if range.endFrame != clip.endFrame { range.terminalKeyFrame = nil }
        var commands = [DocumentCommand]()
        if isNew { commands.append(.createClip(clip: range)) }
        else if range != clip {
            commands.append(.updateClipRange(clipID: clip.id, fps: nil, startFrame: range.startFrame, endFrame: range.endFrame,
                                             terminalKeyFrame: range.terminalKeyFrame, name: nil))
        }

        let ticks = poses.map { clip.tick(atFrame: $0.frame) }
        let animated = isNew ? [] : clip.actionTargets(in: self)
        /// Takes out older keys between the new ones, which would pull the bone aside.
        func clear(_ target: TrackTarget, keeping new: [Int64]) {
            let stay = Set(new), old = clips[clip.id]?.tracks.first { $0.target == target }?.keyframes ?? []
            let gone = old.filter { $0.tick > ticks[0] && $0.tick < ticks[ticks.count - 1] && !stay.contains($0.tick) }
            if !gone.isEmpty { commands.append(.deleteKeyframes(clipID: clip.id, keyIDs: Set(gone.map(\.id)))) }
        }
        /// Rotations have no curves of their own, only even turns between keys. Keys are added where an even turn would show.
        func write(_ target: TrackTarget, turns: [Quatd]) {
            var all = Array(zip(ticks, turns))
            if keys.isSmooth, turns.count > 1 {
                let values = turns.map { [$0.x, $0.y, $0.z, $0.w] }, slopes = Self.slopes(values, ticks: ticks, isLoop: keys.loopFrame != nil)
                for index in 1..<turns.count {
                    let from = poses[index - 1].frame, to = poses[index].frame, seconds = TimeClock.ticksToSeconds(ticks[index] - ticks[index - 1])
                    func curve(_ frame: Int) -> Quatd {
                        let t = Double(frame - from) / Double(to - from), t2 = t * t, t3 = t2 * t
                        let sum = (0..<4).map { k in
                            (2 * t3 - 3 * t2 + 1) * values[index - 1][k] + (t3 - 2 * t2 + t) * seconds * slopes[index - 1][k]
                                + (3 * t2 - 2 * t3) * values[index][k] + (t3 - t2) * seconds * slopes[index][k]
                        }
                        return Quatd(x: sum[0], y: sum[1], z: sum[2], w: sum[3]).normalized() ?? turns[index]
                    }
                    func split(_ a: (frame: Int, turn: Quatd), _ b: (frame: Int, turn: Quatd)) {
                        guard b.frame - a.frame > 1 else { return }
                        let off = (a.frame + 1..<b.frame).map { frame in
                            (frame, curve(frame).angularDistanceRadians(to: .slerp(a.turn, b.turn, t: Double(frame - a.frame) / Double(b.frame - a.frame))))
                        }.max { $0.1 < $1.1 }!
                        guard off.1 > 0.25 * .pi / 180 else { return }
                        let middle = (frame: off.0, turn: curve(off.0))
                        split(a, middle)
                        all.append((clip.tick(atFrame: middle.frame), middle.turn))
                        split(middle, b)
                    }
                    split((from, turns[index - 1]), (to, turns[index]))
                }
                all.sort { $0.0 < $1.0 }
            }
            clear(target, keeping: all.map(\.0))
            var last: Quatd?
            for (tick, turn) in all {
                let near = last.map { turn.ensuredSignContinuity(relativeTo: $0) } ?? turn
                commands.append(.insertKeyframe(clipID: clip.id, target: target, keyframe: Keyframe(tick: tick, value: .quat(near), interpolation: .linear), replaceExisting: true))
                last = near
            }
        }
        func write(_ target: TrackTarget, _ values: [[Double]], _ make: ([Double]) -> KeyframeValue) {
            clear(target, keeping: ticks)
            let slopes = Self.slopes(values, ticks: ticks, isLoop: keys.loopFrame != nil)
            for index in values.indices {
                let key = keys.isSmooth
                    ? Keyframe(tick: ticks[index], value: make(values[index]), interpolation: .cubicHermite, inTangent: slopes[index], outTangent: slopes[index])
                    : Keyframe(tick: ticks[index], value: make(values[index]), interpolation: .linear)
                commands.append(.insertKeyframe(clipID: clip.id, target: target, keyframe: key, replaceExisting: true))
            }
        }
        func write(_ target: TrackTarget, _ values: [SIMD3<Double>]) {
            write(target, values.map { [$0.x, $0.y, $0.z] }) { .vec3([$0[0], $0[1], $0[2]]) }
        }

        for bone in rig.joints where poses.contains(where: { $0.change.bones[bone.id] != nil }) {
            let rest = bone.restLocalTransform
            let values = try poses.map { try ($0.change.bones[bone.id] ?? rest).normalized() }
            var turns = [Quatd]()
            for value in values { turns.append(turns.last.map { value.rotation.ensuredSignContinuity(relativeTo: $0) } ?? value.rotation) }
            write(.jointRotation(rig.id, bone.id), turns: turns)
            let place = TrackTarget.jointTranslation(rig.id, bone.id), size = TrackTarget.jointScale(rig.id, bone.id)
            if !rig.isConnected(bone.id), animated.contains(place) || values.contains(where: { simd_distance($0.translation, rest.translation) > 1e-12 }) {
                write(place, values.map(\.translation))
            }
            if animated.contains(size) || values.contains(where: { simd_distance($0.scale, rest.scale) > 1e-12 }) { write(size, values.map(\.scale)) }
        }

        let home = rig.resetting().goals
        // Goals are measured in the armature's own space. Objects stand in the world, or below the figure that carries the armature.
        let place = rigPlace(of: rig), carrier = rig.carrier.flatMap { objects[$0.objectID] == nil ? nil : $0 }
        var armature = rig, taken = Set(objects.values.map(\.name))
        /// Keys an object that a constraint follows. A plain point cannot be keyed, so it gets an object, as an animator would give it.
        func follow(_ id: ObjectID?, _ points: [SIMD3<Double>], from spot: SIMD3<Double>, name base: String) throws -> ObjectID {
            if let id {
                guard let object = objects[id] else { throw PolyCoreError.invalidOperation("The IK goal object is missing.") }
                let parent = (object.parentID.map { worldMatrix(objectID: $0) } ?? matrix_identity_double4x4).inverse
                let toParent = carrier.flatMap { $0.objectID == object.parentID ? $0.inverse.matrix : nil } ?? place.map { parent * $0 } ?? parent
                write(.objectTranslation(id), points.map(toParent.transformPoint))
                return id
            }
            var name = base, number = 2
            while !taken.insert(name).inserted { name = "\(base) \(number)"; number += 1 }
            let object = SceneObject(name: name, collectionID: carrier.flatMap { objects[$0.objectID]?.collectionID } ?? rootCollectionID, parentID: carrier?.objectID,
                                     transform: Transform(translation: carrier.map { $0.inverse.matrix.transformPoint(spot) } ?? spot), renderVisible: false, kind: .empty)
            commands.append(.addObject(object: object))
            write(.objectTranslation(object.id), carrier.map { points.map($0.inverse.matrix.transformPoint) } ?? points)
            return object.id
        }
        for index in rig.ikConstraints.indices {
            let goal = rig.ikConstraints[index]
            // Elbows and knees need a moving aim only where a move turns the body over or lifts the arms past it.
            if let fixed = goal.poleTargetPosition {
                let object = goal.poleObjectID.flatMap { objects[$0] }, aim = object.map { matrix(of: $0.id, asSeenBy: rig).transformPoint(.zero) } ?? fixed
                if poses.contains(where: { $0.change.poles[goal.id].map { simd_distance($0, aim) > 1e-9 } ?? false }) {
                    armature.ikConstraints[index].poleObjectID = try follow(object?.id, poses.map { $0.change.poles[goal.id] ?? aim }, from: fixed, name: "\(goal.name) Pole")
                }
            }
            guard let rest = home[goal.id], poses.contains(where: { $0.change.goals[goal.id].map { simd_distance($0, rest) > 1e-9 } ?? false }) else { continue }
            let points = poses.map { $0.change.goals[goal.id] ?? rest }
            armature.ikConstraints[index].targetObjectID = try follow(goal.targetObjectID, points, from: goal.targetWorldPosition, name: "\(goal.name) Goal")
        }
        if armature != rig { commands.append(.updateSkeleton(skeleton: armature)) }
        guard commands.contains(where: { if case .insertKeyframe = $0 { true } else { false } }) else {
            throw PolyCoreError.invalidOperation("Name at least one bone in the keys.")
        }
        return .batch(commands: commands, label: label)
    }

    /// The speed through each key, per second, so that a curve runs evenly between its neighbors.
    /// A loop leaves as it arrives. Other ends start and stop at rest.
    private static func slopes(_ values: [[Double]], ticks: [Int64], isLoop: Bool) -> [[Double]] {
        let last = values.count - 1
        func slope(_ before: Int, _ after: Int, _ span: Int64) -> [Double] {
            let seconds = TimeClock.ticksToSeconds(span)
            return zip(values[before], values[after]).map { seconds > 0 ? ($1 - $0) / seconds : 0 }
        }
        return values.indices.map { index in
            if index > 0, index < last { return slope(index - 1, index + 1, ticks[index + 1] - ticks[index - 1]) }
            guard isLoop, last > 1 else { return values[index].map { _ in 0 } }
            // The last key repeats the first, but a rotation may have come back with the other sign.
            let flip = zip(values[0], values[last]).reduce(0) { $0 + $1.0 * $1.1 } < 0 && values[0].count == 4 ? -1.0 : 1
            let seconds = TimeClock.ticksToSeconds(ticks[1] - ticks[0] + ticks[last] - ticks[last - 1])
            let through = zip(values[last - 1], values[1]).map { seconds > 0 ? ($1 - flip * $0) / seconds : 0 }
            return index == 0 ? through : through.map { $0 * flip }
        }
    }
}
