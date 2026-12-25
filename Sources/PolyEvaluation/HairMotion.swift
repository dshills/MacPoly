import Foundation
import PolyCore
import simd

/// Writes the swing of drawn hair into the clips of a figure, as ordinary keys of its bones.
public enum HairMotion {
    /// Lays the swing into all clips of a figure, or nil when nothing changes. Clips in which someone keyed the bones of the hair by hand stay as they are.
    public static func command(for skeleton: SkeletonID, in scene: DocumentSnapshot) throws -> DocumentCommand? {
        let after = try swinging(skeleton, in: scene) { _ in true }
        return after == scene ? nil : scene.change(to: after, label: "Swing Hair")
    }

    /// A change of a figure's hair or clips, with the swing that follows from it, as one undo step.
    public static func adding(to command: DocumentCommand, of skeleton: SkeletonID, in scene: DocumentSnapshot) throws -> DocumentCommand {
        guard scene.skeletons[skeleton] != nil else { return command }
        let next = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        func hair(_ scene: DocumentSnapshot) -> [HairStyle] { scene.objectOrder.compactMap { scene.objects[$0]?.kind.meshData?.skinBinding?.skeletonID == skeleton ? scene.objects[$0]?.hair : nil } }
        // With the same hair, only new and changed clips need work.
        let isSame = scene.skeletons[skeleton] == next.skeletons[skeleton] && hair(scene) == hair(next)
        let after = try swinging(skeleton, in: next) { !isSame || scene.clips[$0.id] != $0 }
        return after == next ? command : scene.change(to: after, label: command.undoLabel)
    }

    private static func swinging(_ id: SkeletonID, in scene: DocumentSnapshot, _ isWanted: (AnimationClip) -> Bool) throws -> DocumentSnapshot {
        guard let rig = scene.skeletons[id], let hanging = try scene.hangingHair(on: id) else { return scene }
        let bones = hanging.bones, rest = rig.restWorldMatrices()
        var after = scene
        // A clip that puts other clips together takes the hair from them.
        for clip in MotionCheck.clips(of: rig, in: scene) where clip.action?.layers.isEmpty ?? true && isWanted(clip) {
            func isHair(_ track: AnimationTrack) -> Bool {
                switch track.target {
                case .jointRotation(id, let bone), .jointTranslation(id, let bone), .jointScale(id, let bone): bones.contains(bone)
                default: false
                }
            }
            guard clip.tracks.allSatisfy({ !isHair($0) || $0.isSwing }) else { continue }
            var still = scene
            still.clips[clip.id]?.tracks.removeAll(where: isHair)
            guard let own = still.clips[clip.id], !own.tracks.isEmpty else { continue }
            let motion = try SkeletonMotion(own, of: id, in: still)
            let last = clip.terminalKeyFrame.map { max($0, clip.endFrame) } ?? clip.endFrame
            guard last > clip.startFrame else {
                after.clips[clip.id] = own
                continue
            }
            let frames = try (clip.startFrame...last).map { frame in
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: still, clipID: clip.id, tick: clip.tick(atFrame: frame)).pose
                let objects = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: still, pose: pose)
                return SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: objects, curves: still.rigCurves, inOwnSpace: true).jointWorldMatrices
            }
            // A clip that only comes near its first pose gets a frame more there, so that is no round of these frames.
            let loops = motion.loops && motion.poses.count == frames.count
            for chain in hanging.chains {
                let moved = hanging.swing.motion(of: chain, head: hanging.head, frames: frames, fps: clip.preciseFPS, loops: loops, rest: rest, obstacles: hanging.obstacles)
                guard moved.turns.count == frames.count else { continue }
                for track in HairSwing.tracks(moved, of: chain, skeleton: id, clip: clip) {
                    // A track that was there keeps its place and identity, so that the same swing again is no change.
                    if let at = after.clips[clip.id]?.tracks.firstIndex(where: { $0.target == track.target }), let old = after.clips[clip.id]?.tracks[at] {
                        after.clips[clip.id]?.tracks[at] = AnimationTrack(id: old.id, target: track.target, keyframes: track.keyframes, extrapolation: old.extrapolation).markedAsSwing()
                    } else { after.clips[clip.id]?.tracks.append(track.markedAsSwing()) }
                }
            }
        }
        return after
    }
}
