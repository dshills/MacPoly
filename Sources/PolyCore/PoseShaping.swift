import Foundation
import simd

/// Pushing a pose away from its neighbours, relaxing it toward them, and carrying it forward.
/// All of it works on the keys of `targets`, like the in-between.
public extension DocumentSnapshot {
    /// Hair and cloth that swing have a key on every frame. Those are worked out anew from the pose, so they are no poses to compare with.
    private func keyed(_ clipID: ClipID, _ targets: Set<TrackTarget>) -> [AnimationTrack] {
        clips[clipID]?.tracks.filter { targets.contains($0.target) && !$0.keyframes.isEmpty && !$0.isSwing } ?? []
    }

    /// What to say when `keyed` finds nothing.
    private func nothingKeyed(_ clipID: ClipID, _ targets: Set<TrackTarget>) -> String {
        clips[clipID]?.tracks.contains { targets.contains($0.target) && !$0.keyframes.isEmpty } == true
            ? "These bones swing by themselves and follow every pose. Choose the bones of the body instead." : "These bones have no keys yet. Key a pose first."
    }

    /// The bones of hair and cloth that swing by themselves in this animation. Once someone keys one of them by hand, all of them are left to that person.
    func swingingBones(of rig: SkeletonID, clipID: ClipID?) -> Set<JointID> {
        let hanging = ((try? hangingParts(on: rig)) ?? []).reduce(into: Set<JointID>()) { $0.formUnion($1.bones) }
        guard !hanging.isEmpty else { return [] }
        let isTaken = (clipID.flatMap { clips[$0] }?.tracks ?? []).contains { track in
            switch track.target {
            case .jointRotation(rig, let bone), .jointTranslation(rig, let bone), .jointScale(rig, let bone): hanging.contains(bone) && !track.keyframes.isEmpty && !track.isSwing
            default: false
            }
        }
        return isTaken ? [] : hanging
    }

    /// Why Push and Relax have nothing to work with at this moment, or nil.
    func poseShapingRefusal(clipID: ClipID, tick: Int64, targets: Set<TrackTarget>) -> String? {
        let tracks = keyed(clipID, targets)
        if tracks.isEmpty { return nothingKeyed(clipID, targets) }
        return tracks.contains { $0.keyframes.contains { $0.tick != tick } } ? nil : "There is no other key to compare this pose with. Key another pose first."
    }

    /// Minus one is the blend of the keys on both sides, zero the pose as it is, and one just as far away from the blend again.
    /// `current` holds the pose from before the change. With a key on one side only, that key takes the place of the blend.
    func poseShapingCommand(clipID: ClipID, tick: Int64, targets: Set<TrackTarget>, amount: Double, current: [TrackTarget: KeyframeValue]) throws -> DocumentCommand {
        guard (-1...1).contains(amount) else { throw PolyCoreError.invalidOperation("Set Relax and Push from -1 to 1.") }
        if let reason = poseShapingRefusal(clipID: clipID, tick: tick, targets: targets) { throw PolyCoreError.invalidOperation(reason) }
        if let reason = keyEditRefusal(clipID: clipID) { throw PolyCoreError.invalidOperation(reason) }
        guard amount != 0 else { throw PoseUnchanged() }
        var commands = [DocumentCommand]()
        for track in keyed(clipID, targets) {
            guard let now = current[track.target] else { continue }
            let before = track.keyframes.filter { $0.tick < tick }.max { $0.tick < $1.tick }, after = track.keyframes.filter { $0.tick > tick }.min { $0.tick < $1.tick }
            guard var middle = (before ?? after)?.value else { continue }
            if let before, let after { middle = before.value.carried(toward: after.value, Double(tick - before.tick) / Double(after.tick - before.tick)) }
            // The key that is there keeps its easing and its handles.
            var key = track.keyframes.first { $0.tick == tick } ?? Keyframe(tick: tick, value: now, interpolation: before?.interpolation == .step ? .step : .linear)
            key.value = middle.carried(toward: now, 1 + amount, asSize: track.target.isSize)
            commands.append(.insertKeyframe(clipID: clipID, target: track.target, keyframe: key, replaceExisting: true))
        }
        guard !commands.isEmpty else { throw PoseUnchanged() }
        return .batch(commands: commands, label: amount < 0 ? "Relax Pose" : "Push Pose")
    }

    /// How far a pose is carried.
    enum PoseReach: Sendable, Equatable {
        case nextKey, allLater
        case through(tick: Int64)
    }

    /// What carrying the pose forward would replace. Only keys that exist change, so the timing stays.
    struct PoseCarry: Sendable {
        public let command: DocumentCommand
        public let keys: Int
        /// Moments, not keys: one pose usually holds a key for every bone.
        public let poses: Int
    }

    func poseCarry(clipID: ClipID, tick: Int64, targets: Set<TrackTarget>, reach: PoseReach, current: [TrackTarget: KeyframeValue]) throws -> PoseCarry {
        if let reason = keyEditRefusal(clipID: clipID) { throw PolyCoreError.invalidOperation(reason) }
        let tracks = keyed(clipID, targets), later = Set(tracks.flatMap { $0.keyframes.map(\.tick) }.filter { $0 > tick })
        guard !tracks.isEmpty else { throw PolyCoreError.invalidOperation(nothingKeyed(clipID, targets)) }
        guard let next = later.min() else { throw PolyCoreError.invalidOperation("There is no later key of these bones to carry the pose to.") }
        if case .through(let end) = reach, end < next { throw PolyCoreError.invalidOperation("These bones have no later key up to that frame. Choose a later frame.") }
        var commands = [DocumentCommand](), ticks = Set<Int64>()
        for track in tracks {
            guard let value = current[track.target] else { continue }
            for key in track.keyframes where key.tick > tick {
                switch reach {
                case .nextKey where key.tick != next: continue
                case .through(let end) where key.tick > end: continue
                default: break
                }
                guard key.value != value else { continue }
                var key = key
                key.value = value
                commands.append(.insertKeyframe(clipID: clipID, target: track.target, keyframe: key, replaceExisting: true))
                ticks.insert(key.tick)
            }
        }
        guard !commands.isEmpty else { throw PolyCoreError.invalidOperation("The later keys there already hold this pose.") }
        return PoseCarry(command: .batch(commands: commands, label: "Carry Pose Forward"), keys: commands.count, poses: ticks.count)
    }
}

extension TrackTarget {
    var isSize: Bool {
        switch self {
        case .objectScale, .jointScale: true
        default: false
        }
    }
}

extension KeyframeValue {
    /// Part of the way to `other`, or past it. Turns take the short way and stop just before half a turn, so nothing flips.
    /// Sizes go past `other` by the same factor, so they never shrink to nothing or turn inside out.
    func carried(toward other: KeyframeValue, _ t: Double, asSize: Bool = false) -> KeyframeValue {
        switch (self, other) {
        case (.vec3(let a), .vec3(let b)) where asSize && t > 1:
            var result = b
            for axis in 0..<3 where a[axis] * b[axis] > 0 { result[axis] = b[axis] * pow(b[axis] / a[axis], t - 1) }
            return .vec3(result)
        case (.scalar(let a), .scalar(let b)): return .scalar(a + (b - a) * t)
        case (.vec3(let a), .vec3(let b)): return .vec3(a + (b - a) * t)
        case (.quat(let a), .quat(let b)):
            let turn = (a.inverse * b).ensuredSignContinuity(relativeTo: .identity), axis = SIMD3(turn.x, turn.y, turn.z)
            let angle = 2 * atan2(simd_length(axis), turn.w)
            guard angle > 1e-9 else { return other }
            let reached = t > 1 ? max(angle, min(angle * t, .pi * 0.99)) : angle * t
            return .quat((a * Quatd(axis: axis, angleRadians: reached)).normalized() ?? b)
        default: return other
        }
    }
}
