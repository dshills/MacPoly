import Foundation
import PolyCore
import simd

public extension SkeletonMotion {
    static let mostSamples = 20_000

    /// Reads a clip as the armature really moves in it, with layers, constraints and IK.
    /// `frames` takes a part of the clip. `loops` says whether it starts again. Without it, the clip and its poses tell.
    init(_ clip: AnimationClip, of skeletonID: SkeletonID, in scene: DocumentSnapshot, frames range: ClosedRange<Int>? = nil,
         loops wanted: Bool? = nil, cancelled: () -> Bool = { false }) throws {
        guard let rig = scene.skeletons[skeletonID], !rig.joints.isEmpty else { throw PolyCoreError.invalidOperation("Choose an armature.") }
        var frames = clip.startFrame...clip.endFrame, isCycle = false
        if let range {
            frames = max(range.lowerBound, clip.startFrame)...max(range.lowerBound, clip.startFrame, min(range.upperBound, clip.endFrame))
            guard range.lowerBound <= clip.endFrame, range.upperBound >= clip.startFrame else {
                throw PolyCoreError.invalidOperation("“\(clip.name)” runs from frame \(clip.startFrame) to \(clip.endFrame).")
            }
        } else if let end = clip.terminalKeyFrame, end > clip.endFrame, wanted != false {
            frames = clip.startFrame...end
            isCycle = true
        }
        guard frames.count <= Self.mostSamples else {
            throw PolyCoreError.invalidOperation("“\(clip.name)” has \(frames.count) frames. Choose a part with at most \(Self.mostSamples).")
        }
        // Only this clip, armature and goals matter, however large the project is.
        var poses = [Pose]()
        poses.reserveCapacity(frames.count)
        for frame in frames {
            if cancelled() { throw CancellationError() }
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: frame)).pose
            let objects = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            poses.append(Self.pose(SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: objects, curves: scene.rigCurves).jointWorldMatrices, of: rig))
        }
        self.init(name: clip.name, skeleton: rig, rate: clip.preciseFPS, poses: poses, loops: false, size: BodyMeasure(of: rig, in: scene))
        loops = poses.count > 2 && (wanted ?? (isCycle || endsAsItBegins))
        // Asked to loop although the ends differ: the way back to the first pose takes one more frame.
        if loops, !isCycle, !endsAsItBegins, var close = poses.first, let last = poses.last {
            var step = last.places[root] - poses[poses.count - 2].places[root], way = last.places[root] - close.places[root]
            step.y = 0
            way.y = 0
            if simd_length(way) > height * 0.05 { close.places = close.places.map { $0 + way + step } }
            self.poses.append(close)
        }
    }

    private var root: Int { skeleton.joints.firstIndex { $0.id == BodyParts(skeleton)[.hips] } ?? skeleton.joints.firstIndex { $0.parentJointID == nil } ?? 0 }
    private var height: Double {
        let first = poses.first?.places ?? []
        guard var low = first.first else { return 0 }
        var high = low
        for p in first { low = simd_min(low, p); high = simd_max(high, p) }
        return (high - low).max()
    }

    /// The last pose is the first one again, and the motion runs through it. A jump that ends as it began is no loop: it comes to rest.
    private var endsAsItBegins: Bool {
        let n = poses.count - 1, tall = height, root = root
        guard n > 5, seconds > 0.3, tall > 1e-6 else { return false }
        func shape(_ i: Int) -> [SIMD3<Double>] {
            let p = poses[i].places
            var base = p[root]
            base.y = 0
            return p.map { $0 - base }
        }
        let first = shape(0), last = shape(n), next = shape(1), before = shape(n - 1)
        guard zip(first, last).allSatisfy({ simd_distance($0, $1) < tall * 0.012 }) else { return false }
        let leaving = zip(next, first).map { $0 - $1 }, coming = zip(last, before).map { $0 - $1 }
        let fast = leaving.map(simd_length).max() ?? 0
        return fast * rate > tall * 0.15 && zip(leaving, coming).allSatisfy { simd_distance($0, $1) < fast * 0.5 }
    }
}

public extension BodyMeasure {
    /// The body on any armature whose legs and arms can be told, whatever its bones are called.
    init?(of rig: SkeletonResource, in scene: DocumentSnapshot) {
        guard let human = BodyParts(rig).human(rig) else { return nil }
        self.init(human, in: scene)
    }
}
