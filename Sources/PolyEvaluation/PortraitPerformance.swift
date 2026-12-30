import Foundation
import PolyCore
import simd

/// Combine an editable study's expression take with a freshly generated Studio move.
/// Keep the source clips independent. In particular, the camera orbit belongs to
/// the portrait study and must not turn the camera on a full-body performance.
enum PortraitPerformance {
    static func combine(in scene: inout DocumentSnapshot, rig: SkeletonID, head: ObjectID,
                        face: ClipID, motion: ClipID) throws -> ClipID {
        guard let skeleton = scene.skeletons[rig], let mesh = scene.objects[head]?.kind.meshData,
              mesh.skinBinding?.skeletonID == rig, face != motion,
              let portrait = scene.clips[face], let move = scene.clips[motion], move.moves(rig, in: scene),
              move.startFrame == 0, (1...10_000).contains(move.endFrame),
              portrait.startFrame == 0, (1...10_000).contains(portrait.endFrame),
              move.terminalKeyFrame == nil || move.terminalKeyFrame == move.endFrame + 1,
              portrait.terminalKeyFrame == nil || portrait.terminalKeyFrame == portrait.endFrame + 1,
              move.action == nil, portrait.action == nil, move.blockHeels == nil else {
            throw PolyCoreError.invalidOperation("Choose a bound Studio portrait, its original expression take and a generated body motion.")
        }
        let shapes = Set(mesh.shapeKeys.map(\.id))
        var facial = [AnimationTrack]()
        for track in portrait.tracks {
            guard case .shapeKeyWeight(head, let id) = track.target else { continue }
            guard shapes.contains(id) else { throw PolyCoreError.invalidOperation("A keyed facial shape is missing.") }
            facial.append(track)
        }
        guard !facial.isEmpty else { throw PolyCoreError.invalidOperation("Choose a take with facial keys.") }

        // Keep the gait and foot goals at their authored speed. A one-shot moves
        // once. A loop takes the nearest whole number of cycles to the facial take.
        let looping = move.terminalKeyFrame != nil
        let cycle = move.terminalKeyTick ?? move.endTick
        let span = portrait.terminalKeyTick ?? portrait.endTick
        let repeats = looping ? max(1, Int((Double(span) / Double(cycle)).rounded())) : 1
        let last = (move.terminalKeyFrame ?? move.endFrame) * repeats
        guard last <= 10_000 else { throw PolyCoreError.invalidOperation("Choose a shorter portrait performance.") }
        let title = move.name + " • Portrait"
        var take = AnimationClip(name: title, fps: move.fps, startFrame: 0,
                                 endFrame: looping ? last - 1 : last, terminalKeyFrame: looping ? last : nil)
        let duration = take.tick(atFrame: last)
        let human = try HumanBones(skeleton)
        let rest = skeleton.restWorldMatrices()
        let chain = [human.neck, human.head].compactMap { $0 }
        for track in move.tracks {
            guard scene.objects[track.target.objectID]?.kind.cameraData == nil else { continue }
            var keys = try repeated(track.keyframes, cycle: cycle, count: repeats)
            if case .jointRotation(rig, let joint) = track.target, chain.contains(joint),
               let world = rest[joint] {
                // A short glance follows the eyes. The slower counterturn resolves
                // through the smile. Both offsets and velocities vanish at the seam.
                let up = world.inverse.transformDirection(human.up)
                for i in keys.indices {
                    let phase = Double(keys[i].tick) / Double(duration)
                    guard phase > 0, phase < 1, case .quat(let source) = keys[i].value else { continue }
                    let degrees = 6 * glance(phase, from: 0.07, to: 0.34) - 9 * glance(phase, from: 0.27, to: 0.91)
                    let offset = Quatd(axis: up, angleDegrees: degrees / Double(chain.count))
                    keys[i].value = .quat(source * offset)
                }
            }
            let copy = AnimationTrack(target: track.target, keyframes: keys, extrapolation: track.extrapolation)
            take.tracks.append(track.isDynamicResponse ? copy.markedResponse() : copy)
        }
        for track in facial {
            let keys = try retimed(track.keyframes, from: span, to: duration, looping: looping)
            take.tracks.append(.init(target: track.target, keyframes: keys, extrapolation: track.extrapolation))
        }
        guard Set(take.tracks.map(\.target)).count == take.tracks.count else {
            throw PolyCoreError.invalidOperation("The body and portrait both drive the same control.")
        }
        var result = scene
        result.clips[take.id] = take
        // Fitted garments may carry clip-specific shape curves beside the move.
        if var animation = scene.propertyAnimation {
            for curve in animation.curves where curve.clipID == motion {
                guard curve.channel == nil else { throw PolyCoreError.invalidOperation("Use an unmodified Studio body take.") }
                let keys = try repeated(curve.keys, cycle: cycle, count: repeats)
                animation.curves.append(.init(clipID: take.id, target: curve.target, keys: keys, extrapolation: curve.extrapolation))
            }
            try animation.validate(in: result)
            result.propertyAnimation = animation
        }
        scene = result
        return take.id
    }

    private static func glance(_ phase: Double, from start: Double, to end: Double) -> Double {
        guard phase > start && phase < end else { return 0 }
        return 0.5 - 0.5 * cos(2 * .pi * (phase - start) / (end - start))
    }

    private static func repeated(_ source: [Keyframe], cycle: Int64, count: Int) throws -> [Keyframe] {
        guard let first = source.first, let last = source.last, first.tick >= 0, last.tick <= cycle,
              count == 1 || source.count == 1 || (first.tick == 0 && last.tick == cycle) else {
            throw PolyCoreError.invalidOperation("The body take needs complete cycles.")
        }
        var output = [Keyframe]()
        for i in 0..<(source.count == 1 ? 1 : count) {
            for key in source where i == 0 || key.tick != 0 {
                output.append(.init(tick: key.tick + Int64(i) * cycle, value: key.value,
                                    interpolation: key.interpolation, inTangent: key.inTangent, outTangent: key.outTangent))
            }
        }
        return output
    }

    private static func retimed(_ source: [Keyframe], from span: Int64, to duration: Int64, looping: Bool) throws -> [Keyframe] {
        guard let first = source.first, let last = source.last, first.tick >= 0, last.tick <= span,
              !looping || first.value == last.value else {
            throw PolyCoreError.invalidOperation("Match the start and end of the facial keys before combining them with a looping move.")
        }
        // Slopes are in units per second. Preserve the shape of keyed curves when
        // duration changes, including asymmetric in/out slopes.
        let speed = Double(span) / Double(duration)
        var previous: Int64 = -1
        return try source.map { key in
            let tick = Int64((Int128(key.tick) * Int128(duration) + Int128(span) / 2) / Int128(span))
            guard tick > previous else { throw PolyCoreError.invalidOperation("Two facial keys would land at the same time.") }
            previous = tick
            return Keyframe(tick: tick, value: key.value, interpolation: key.interpolation,
                            inTangent: key.inTangent?.map { $0 * speed }, outTangent: key.outTangent?.map { $0 * speed })
        }
    }
}
