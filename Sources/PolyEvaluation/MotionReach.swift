import PolyCore
import simd

/// How much room a figure needs while a clip plays.
public enum MotionReach {
    /// The box around all bones through the clip, and around the bones at one frame. Only transforms and bones are worked out, never whole scenes.
    public static func bones(of skeletonID: SkeletonID, clip clipID: ClipID, at frame: Int, in scene: DocumentSnapshot, samples: Int = 24) -> (whole: BoundingBox3d, now: BoundingBox3d)? {
        guard let rig = scene.skeletons[skeletonID], let clip = scene.clips[clipID], clip.endFrame >= clip.startFrame else { return nil }
        let curves = scene.rigCurves
        func box(_ frame: Int) -> BoundingBox3d {
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clipID, tick: clip.tick(atFrame: frame))
            guard !result.hasErrors, let worlds = try? AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: result.pose),
                  let solved = try? SkinningEvaluator.checkedSkeleton(rig, pose: result.pose, objectWorldMatrices: worlds, curves: curves) else { return .empty }
            return BoundingBox3d(points: solved.bones.flatMap { [$0.headWorld, $0.tailWorld] })
        }
        let step = max(1, (clip.endFrame - clip.startFrame + samples - 1) / samples)
        let whole = (Array(stride(from: clip.startFrame, through: clip.endFrame, by: step)) + [clip.endFrame]).reduce(BoundingBox3d.empty) { $0.union(box($1)) }
        let now = box(frame)
        return whole.isValid && now.isValid ? (whole, now) : nil
    }
}
