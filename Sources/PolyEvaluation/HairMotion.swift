import Foundation
import PolyCore
import simd
import Synchronization

/// Writes the swing of drawn hair and of skirts into the clips of a figure, as ordinary keys of its bones.
public enum HairMotion {
    /// Lays the swing into all clips of a figure, or nil when nothing changes. Clips in which someone keyed the bones of the hair by hand stay as they are.
    public static func command(for skeleton: SkeletonID, in scene: DocumentSnapshot) throws -> DocumentCommand? {
        let after = try swinging(skeleton, in: scene) { _ in true }
        return after == scene ? nil : scene.change(to: after, label: "Swing Hair")
    }

    /// The new rig has no user keys or earlier pose. Settle all hanging parts
    /// together without replaying the entire figure command.
    static func onNewFigure(_ id: SkeletonID, in scene: DocumentSnapshot) throws -> DocumentSnapshot {
        var result = try swinging(id, in: scene) { _ in true }
        if let rig = try scene.settlingHair(on: id) { result.skeletons[id] = rig }
        return result
    }

    /// A change of a figure's hair or clips, with the swing that follows from it, as one undo step.
    public static func adding(to command: DocumentCommand, of skeleton: SkeletonID, in scene: DocumentSnapshot) throws -> DocumentCommand {
        guard scene.skeletons[skeleton] != nil else { return command }
        let next = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        // Colors do not change how hair moves.
        func hair(_ scene: DocumentSnapshot) -> [HairStyle] {
            scene.objectOrder.compactMap { id in
                guard scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID == skeleton, var style = scene.objects[id]?.hair else { return nil }
                (style.color, style.ribbonColor) = (HairStyle(.short).color, nil)
                return style
            }
        }
        func skirts(_ scene: DocumentSnapshot) -> [HairSwing?] { scene.wearer(following: skeleton).map { scene.ruffles(on: $0).map { scene.objects[$0]?.ruffle?.moving } } ?? [] }
        // With the same hair, only new and changed clips need work.
        let isSame = scene.skeletons[skeleton] == next.skeletons[skeleton] && hair(scene) == hair(next) && skirts(scene) == skirts(next)
        var after = try swinging(skeleton, in: next) { !isSame || scene.clips[$0.id] != $0 }
        if !isSame, let rig = try next.settlingHair(on: skeleton, from: scene) { after.skeletons[skeleton] = rig }
        return after == next ? command : scene.change(to: after, label: command.undoLabel)
    }

    /// A change of poses or keys, with hair and skirts settled in them, as one undo step. Any other command comes back as it is.
    public static func settling(_ command: DocumentCommand, in scene: DocumentSnapshot) -> DocumentCommand { settled(command, in: scene) ?? command }

    /// The same, or nil when nothing has to settle.
    static func settled(_ command: DocumentCommand, in scene: DocumentSnapshot) -> DocumentCommand? {
        var posed = Set<SkeletonID>(), moved = Set<ObjectID>(), keyed = Set<ClipID>(), isWhole = false
        func look(_ command: DocumentCommand) {
            switch command {
            case .batch(let commands, _): commands.forEach(look)
            case .poseJoint(let id, _, _): posed.insert(id)
            case .setTransform(let object, _): moved.insert(object)
            case .transformObjects(let objects, _): moved.formUnion(objects.keys)
            case .updateSkeleton(let rig) where scene.skeletons[rig.id].map { $0.poseOverrides != rig.poseOverrides || $0.ikConstraints != rig.ikConstraints } ?? false: posed.insert(rig.id)
            case .createClip(let clip): keyed.insert(clip.id)
            case .insertKeyframe(let id, _, _, _), .deleteKeyframes(let id, _), .moveKeyframes(let id, _, _, _), .scaleKeyframes(let id, _, _, _, _), .editCurves(let id, _), .applyTrackEasing(let id, _, _), .setTrackExtrapolation(let id, _, _): keyed.insert(id)
            case .updateKeyframeTangents, .updateClipRange: keyed.formUnion(scene.clips.keys)
            case .applyLibrary: isWhole = true
            default: break
            }
        }
        look(command)
        // Hair is an extra here. Where it cannot settle, the pose itself still goes ahead and gives its own message.
        guard isWhole || !(posed.isEmpty && moved.isEmpty && keyed.isEmpty) else { return nil }
        func hangs(_ scene: DocumentSnapshot) -> Bool { scene.objects.values.contains { ($0.hair?.moving ?? $0.ruffle?.moving) != nil } }
        // Whatever a step adds may hang as well, so without anything yet only a step of several parts is worth a look.
        if !hangs(scene) { guard case .batch(let commands, _) = command, commands.count > 1 else { return nil } }
        guard case .success(let done) = DocumentReducer.apply(command: command, to: scene, selection: .init()) else { return nil }
        var base = done.snapshot
        let hanging = Set(base.objects.values.compactMap { ($0.hair?.moving ?? $0.ruffle?.moving) == nil ? nil : $0.kind.meshData?.skinBinding?.skeletonID }).filter { base.skeletons[$0] != nil }
        guard !hanging.isEmpty else { return nil }
        // Hands and feet follow goals, and a goal can be an object. Moving it poses the figure just the same.
        for rig in base.skeletons.values where rig.ikConstraints.contains(where: { $0.targetObjectID.map(moved.contains) ?? false }) { posed.insert(rig.id) }
        // A change made of many parts brings the swing of its clips along, where whoever made it has thought of it.
        if isWhole { keyed.formUnion(base.clips.values.filter { !$0.tracks.contains(where: \.isSwing) }.map(\.id)) }
        // Keys of the swing itself ask for nothing.
        func own(_ clip: AnimationClip?) -> [AnimationTrack] { (clip?.tracks ?? []).filter { !$0.isSwing } }
        keyed = keyed.filter { id in base.clips[id].map { own($0) != own(scene.clips[id]) || $0.startFrame != scene.clips[id]?.startFrame || $0.endFrame != scene.clips[id]?.endFrame } ?? false }
        posed.formIntersection(hanging)
        guard !posed.isEmpty || !keyed.isEmpty else { return nil }
        let settled = posed.sorted().compactMap { try? base.settlingHair(on: $0, from: scene) }
        for rig in settled { base.skeletons[rig.id] = rig }
        // A clip shows the new pose wherever it has no keys of its own, so what hangs swings anew in it. Otherwise the keys from the old pose would hold it back.
        let after = hanging.sorted().reduce(base) { all, id in (try? swinging(id, in: all) { keyed.contains($0.id) || posed.contains(id) && $0.tracks.contains(where: \.isSwing) }) ?? all }
        if after.clips != base.clips { return scene.change(to: after, label: command.undoLabel) }
        return settled.isEmpty ? nil : .batch(commands: [command] + settled.map { .updateSkeleton(skeleton: $0) }, label: command.undoLabel)
    }

    private static func swinging(_ id: SkeletonID, in scene: DocumentSnapshot, _ isWanted: (AnimationClip) -> Bool) throws -> DocumentSnapshot {
        let parts = try scene.hangingParts(on: id)
        guard let rig = scene.skeletons[id], !parts.isEmpty else { return scene }
        let bones = parts.reduce(into: Set<JointID>()) { $0.formUnion($1.bones) }, rest = rig.restWorldMatrices()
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
            // A clip can also be one single pose, in which everything hangs still.
            let last = max(clip.startFrame, clip.terminalKeyFrame.map { max($0, clip.endFrame) } ?? clip.endFrame)
            let range = clip.startFrame...last
            guard range.count <= SkeletonMotion.mostSamples else {
                throw PolyCoreError.invalidOperation("“\(clip.name)” has \(range.count) frames. Choose a part with at most \(SkeletonMotion.mostSamples).")
            }
            let frames = try range.map { frame in
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: still, clipID: clip.id, tick: clip.tick(atFrame: frame)).pose
                let objects = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: still, pose: pose)
                return SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: objects, curves: still.rigCurves, inOwnSpace: true).jointWorldMatrices
            }
            let loops = SkeletonMotion.isCompleteCycle(own, rig: rig, frames: frames)
            let tracks = parts.mapChains(frames: frames.count) { hanging, chain -> [AnimationTrack] in
                let moved = hanging.swing.motion(of: chain, head: hanging.head, frames: frames, fps: clip.preciseFPS, loops: loops, rest: rest, obstacles: hanging.obstacles, legs: hanging.legs)
                guard moved.turns.count == frames.count else { return [] }
                return HairSwing.tracks(moved, of: chain, skeleton: id, clip: clip)
            }
            var laid = Set<TrackTarget>(), swung = Set<JointID>()
            for (chain, made) in tracks where !made.isEmpty {
                swung.formUnion(chain.bones.map(\.id))
                for track in made {
                    // A track that was there keeps its place and identity, so that the same swing again is no change.
                    if let at = after.clips[clip.id]?.tracks.firstIndex(where: { $0.target == track.target }), let old = after.clips[clip.id]?.tracks[at] {
                        after.clips[clip.id]?.tracks[at] = AnimationTrack(id: old.id, target: track.target, keyframes: track.keyframes, extrapolation: old.extrapolation).markedAsSwing()
                    } else { after.clips[clip.id]?.tracks.append(track.markedAsSwing()) }
                    laid.insert(track.target)
                }
            }
            // Bones that lost the one above them had keys for their place too. Now they sit at its tip again.
            after.clips[clip.id]?.tracks.removeAll { track in
                switch track.target {
                case .jointTranslation(id, let bone), .jointScale(id, let bone): swung.contains(bone) && !laid.contains(track.target)
                default: false
                }
            }
        }
        return after
    }
}

public extension DocumentSnapshot {
    /// The armature with its hair settled in the pose that it shows without a clip, or nil when nothing changes.
    ///
    /// A strand that someone posed by hand stays: its pose is neither the form of the hair nor what settling gave it in `before`, the scene before this change.
    func settlingHair(on id: SkeletonID, from before: DocumentSnapshot? = nil) throws -> SkeletonResource? {
        guard var rig = skeletons[id], case let parts = try hangingParts(on: id), !parts.isEmpty else { return nil }
        let old = rig, now = hairAtRest(rig, parts)
        var earlier: [JointID: Transform]?
        func isOurs(_ bones: [JointNode]) throws -> Bool {
            guard bones.contains(where: { rig.poseOverrides[$0.id] != nil }) else { return true }
            guard let before, let last = before.skeletons[id] else { return false }
            if earlier == nil { earlier = try before.hairAtRest(last, before.hangingParts(on: id)) }
            return bones.allSatisfy { bone in
                let a = rig.poseOverrides[bone.id] ?? bone.restLocalTransform, b = earlier?[bone.id] ?? bone.restLocalTransform
                return a.rotation.angularDistanceRadians(to: b.rotation) < 1e-3 && simd_distance(a.translation, b.translation) < 1e-6 && simd_distance(a.scale, b.scale) < 1e-6
            }
        }
        for chain in parts.flatMap(\.chains) where try isOurs(chain.bones) {
            for bone in chain.bones { rig.poseOverrides[bone.id] = now[bone.id] }
        }
        return rig == old ? nil : rig
    }

    /// The pose of every hair bone that does not simply keep its form.
    private func hairAtRest(_ rig: SkeletonResource, _ parts: [HangingHair]) -> [JointID: Transform] {
        var still = self, bare = rig
        for bone in parts.flatMap(\.bones) { bare.poseOverrides[bone] = nil }
        still.skeletons[rig.id] = bare
        let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: still, clipID: nil, tick: 0).pose
        let objects = (try? AnimationEvaluator.evaluatedWorldMatrices(snapshot: still, pose: pose)) ?? [:]
        let worlds = SkinningEvaluator.evaluateSkeleton(bare, pose: pose, objectWorldMatrices: objects, curves: rigCurves, inOwnSpace: true).jointWorldMatrices, rest = bare.restWorldMatrices()
        let settled = parts.mapChains(frames: 1) { hanging, chain in
            hanging.swing.motion(of: chain, head: hanging.head, frames: [worlds], fps: 30, loops: false, rest: rest, obstacles: hanging.obstacles, legs: hanging.legs).turns.first ?? []
        }
        var out: [JointID: Transform] = [:]
        for (chain, turns) in settled {
            for (bone, turn) in zip(chain.bones, turns) where turn.angularDistanceRadians(to: bone.restLocalTransform.rotation) > 1e-3 {
                var place = bone.restLocalTransform
                place.rotation = turn
                out[bone.id] = place
            }
        }
        return out
    }
}

private extension Array where Element == HangingHair {
    /// A strand or skirt panel only reads the body. Keep its time steps serial
    /// but solve independent chains together, then publish in original rig order.
    func mapChains<T: Sendable>(frames: Int, _ solve: @Sendable (HangingHair, HairSwing.Chain) -> T) -> [(HairSwing.Chain, T)] {
        let jobs = flatMap { part in part.chains.map { (part, $0) } }
        // Longer clips hold more positions and rotations per worker.
        let workers = Swift.min(jobs.count, 8, SkeletonMotion.mostSamples / frames)
        guard workers > 1 else { return jobs.map { ($0.1, solve($0.0, $0.1)) } }
        // Braids have loose ends to simulate, and some contacts take many
        // passes to settle. Start the larger chains early and let each worker
        // take the next available job instead of waiting behind one braid.
        let order = jobs.indices.sorted { jobs[$0].1.bones.count > jobs[$1].1.bones.count }
        let cursor = Mutex(0)
        let results = Mutex([T?](repeating: nil, count: jobs.count))
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            while true {
                let slot = cursor.withLock { index in
                    let next = index
                    index += 1
                    return next
                }
                guard slot < order.count else { return }
                let i = order[slot]
                let value = solve(jobs[i].0, jobs[i].1)
                results.withLock { $0[i] = value }
            }
        }
        // concurrentPerform has joined every worker and each slot was written exactly once.
        return results.withLock { values in jobs.indices.map { (jobs[$0].1, values[$0]!) } }
    }
}
