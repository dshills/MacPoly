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
    /// A bone or goal that any pose moves gets a key in every pose, so nothing drifts in from another key.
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
        func write(_ target: TrackTarget, _ values: [[Double]], _ make: ([Double]) -> KeyframeValue) {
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
            write(.jointRotation(rig.id, bone.id), turns.map { [$0.x, $0.y, $0.z, $0.w] }) { .quat(Quatd(x: $0[0], y: $0[1], z: $0[2], w: $0[3])) }
            let place = TrackTarget.jointTranslation(rig.id, bone.id), size = TrackTarget.jointScale(rig.id, bone.id)
            if !rig.isConnected(bone.id), animated.contains(place) || values.contains(where: { simd_distance($0.translation, rest.translation) > 1e-12 }) {
                write(place, values.map(\.translation))
            }
            if animated.contains(size) || values.contains(where: { simd_distance($0.scale, rest.scale) > 1e-12 }) { write(size, values.map(\.scale)) }
        }

        let home = rig.resetting().goals
        var armature = rig, taken = Set(objects.values.map(\.name))
        for index in rig.ikConstraints.indices {
            let goal = rig.ikConstraints[index]
            guard let rest = home[goal.id], poses.contains(where: { $0.change.goals[goal.id].map { simd_distance($0, rest) > 1e-9 } ?? false }) else { continue }
            let points = poses.map { $0.change.goals[goal.id] ?? rest }
            if let id = goal.targetObjectID {
                guard let object = objects[id] else { throw PolyCoreError.invalidOperation("The IK goal object is missing.") }
                let toParent = (object.parentID.map { worldMatrix(objectID: $0) } ?? matrix_identity_double4x4).inverse
                write(.objectTranslation(id), points.map(toParent.transformPoint))
            } else {
                // A plain point cannot be keyed. Give the goal an object, as an animator would.
                var name = "\(goal.name) Goal", number = 2
                while !taken.insert(name).inserted { name = "\(goal.name) Goal \(number)"; number += 1 }
                let object = SceneObject(name: name, collectionID: rootCollectionID, transform: Transform(translation: goal.targetWorldPosition), renderVisible: false, kind: .empty)
                commands.append(.addObject(object: object))
                armature.ikConstraints[index].targetObjectID = object.id
                write(.objectTranslation(object.id), points)
            }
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
