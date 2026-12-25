import Foundation
import simd

extension CADLink {
    /// MacCad geometry is already assembled in world space. Each pose is an
    /// absolute delta from that rest mesh, never a delta from the previous key.
    public static func motion(_ frames: [Frame], objects: [UUID: ObjectID], clipID: ClipID) throws -> AnimationClip? {
        guard !frames.isEmpty else { return nil }
        guard frames.count <= 1_801 else {
            throw PolyCoreError.invalidAnimationParameter("MacCad motion exceeds 1,801 frames.")
        }
        var remaining = 200_000
        var ticks = [Int64]()
        var samples = [ObjectID: [(index: Int, pose: Transform)]]()
        for (index, frame) in frames.enumerated() {
            guard frame.poses.count <= remaining else {
                throw PolyCoreError.invalidAnimationParameter("MacCad motion exceeds 200,000 poses.")
            }
            remaining -= frame.poses.count
            let tick = TimeClock.secondsToTicks(frame.time)
            guard frame.time.isFinite, frame.time >= 0, tick > (ticks.last ?? -1),
                  tick <= TimeClock.frameToTicks(frame: 1_000_000_000, fps: TimeClock.maxFPS) else {
                throw PolyCoreError.invalidAnimationParameter("MacCad motion times must increase and fit the timeline.")
            }
            ticks.append(tick)
            for pose in frame.poses {
                guard let object = objects[pose.id], samples[object]?.last?.index != index else {
                    throw PolyCoreError.invalidAnimationParameter("Unknown or duplicate MacCad part in motion frame \(index).")
                }
                samples[object, default: []].append((index, try rigidPose(pose.matrix)))
            }
        }
        guard let last = ticks.last, !samples.isEmpty else { return nil }
        // Retain exact times even if the source does not use an integral frame rate.
        let fps = [30, 24, 25, 48, 50, 60, 90, 120].first { rate in
            ticks.allSatisfy { TimeClock.frameToTicks(frame: TimeClock.nearestFrame(forTicks: $0, fps: rate), fps: rate) == $0 }
        } ?? 120
        var clip = AnimationClip(id: clipID, name: "MacCad Motion", fps: fps, startFrame: 0,
                                 endFrame: Int(ceil(TimeClock.ticksToFrame(last, fps: fps))))
        for object in samples.keys.sorted() {
            guard let poses = samples[object] else { continue }
            var translations = [Keyframe](), rotations = [Keyframe]()
            func add(_ index: Int, _ transform: Transform) {
                translations.append(Keyframe(tick: ticks[index], value: .vec3(transform.translation)))
                rotations.append(Keyframe(tick: ticks[index], value: .quat(transform.rotation)))
            }
            // An omitted part is at rest. Key both ends of each gap without
            // expanding a sparse sequence into partCount × frameCount records.
            var previous = -1
            for (index, pose) in poses {
                if index > previous + 1 {
                    if previous >= 0 { add(previous + 1, .identity) }
                    if previous < 0 || index > previous + 2 { add(index - 1, .identity) }
                }
                add(index, pose)
                previous = index
            }
            if previous + 1 < ticks.count { add(previous + 1, .identity) }
            clip.tracks.append(AnimationTrack(target: .objectTranslation(object), keyframes: translations))
            clip.tracks.append(AnimationTrack(target: .objectRotation(object), keyframes: rotations))
        }
        return clip
    }

    private static func rigidPose(_ m: [Double]) throws -> Transform {
        guard m.count == 16, m.allSatisfy(\.isFinite),
              abs(m[3]) < 1e-8, abs(m[7]) < 1e-8, abs(m[11]) < 1e-8, abs(m[15] - 1) < 1e-8 else {
            throw PolyCoreError.invalidAnimationParameter("Expected a finite column-major MacCad affine matrix.")
        }
        // Apply B R B⁻¹ and B t / 1000, with B(x,y,z) = (x,z,-y).
        func column(_ i: Int) -> SIMD4<Double> { [m[i], m[i + 2], -m[i + 1], 0] }
        let offset = SIMD4<Double>(m[12] / 1000, m[14] / 1000, -m[13] / 1000, 1)
        let matrix = simd_double4x4(columns: (column(0), column(8), -column(4), offset))
        guard let pose = try? Transform.decompose(matrix: matrix),
              simd_length(pose.scale - SIMD3<Double>.one) < 1e-5 else {
            throw PolyCoreError.invalidAnimationParameter("MacCad motion supports only rotation and translation.")
        }
        return pose
    }
}
