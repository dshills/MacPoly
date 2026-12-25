import Foundation
import PolyCore
import simd

/// Goes through a clip and looks for skin, or an inner piece, that comes through clothes.
public struct OutfitCheck: Sendable {
    public struct Finding: Sendable, Equatable {
        public let clip: String, piece: String, under: String, bone: String
        public let frame: Int
        /// How far it sticks out, in meters.
        public let depth: Double
        /// How many places of all that were looked at stick out in the worst frame.
        public let count: Int, places: Int
    }

    /// The worst moment of each clip that has one. `every` leaves frames out, for a quick look.
    public static func findings(for wearer: ObjectID, clips: [AnimationClip]? = nil, every: Int = 1, in scene: DocumentSnapshot, cancelled: () -> Bool = { false }) throws -> [Finding] {
        guard let probe = OutfitProbe(wearer, in: scene), let rig = scene.objects[wearer]?.kind.meshData?.skinBinding.flatMap({ scene.skeletons[$0.skeletonID] }) else { return [] }
        let rest = rig.restWorldMatrices(), unbind = rig.joints.map { (rest[$0.id] ?? matrix_identity_double4x4).inverse }
        return try (clips ?? MotionCheck.clips(of: rig, in: scene)).compactMap { clip in
            var worst: Finding?
            for frame in stride(from: clip.startFrame, through: max(clip.endFrame, clip.startFrame), by: max(1, every)) {
                if cancelled() { throw CancellationError() }
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: frame)).pose
                let objects = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
                let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: objects, curves: scene.rigCurves, inOwnSpace: true)
                let holes = probe.holes(zip(rig.joints, unbind).map { (solved.jointWorldMatrices[$0.id] ?? matrix_identity_double4x4) * $1 })
                guard let deepest = holes.max(by: { $0.depth < $1.depth }), deepest.depth > worst?.depth ?? 0 else { continue }
                worst = Finding(clip: clip.name, piece: scene.objects[deepest.piece]?.name ?? "", under: scene.objects[deepest.under]?.name ?? "", bone: rig.joints[deepest.bone].name,
                                frame: frame, depth: deepest.depth, count: holes.count, places: probe.count)
            }
            return worst
        }
    }
}
