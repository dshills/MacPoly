import Foundation
import simd

/// What a caller may choose about a transfer, besides the clip and the two armatures.
public struct MoveTransferOptions: Sendable {
    /// Source bone by target bone, or nil to leave the target bone out.
    public var corrections: [JointID: JointID?] = [:]
    public var settings = MotionTransferSettings()
    public var frames: ClosedRange<Int>?
    public var loops: Bool?
    public var name: String?
    public var replaces = false
    public init() {}
}

/// A clip made by a transfer.
public struct TransferredClip: Sendable {
    public let clipID: ClipID, name: String, motion: TransferredMotion
}

public extension DocumentSnapshot {
    /// The name a clip gets on another armature: "Hero Walk" becomes "Friend Walk".
    func transferredName(_ clip: String, from source: SkeletonResource?, to rig: SkeletonResource) -> String {
        let owner = figureName(of: rig)
        var move = clip
        if let source {
            for old in [figureName(of: source), source.name] where move.lowercased().hasPrefix(old.lowercased() + " ") { move = String(move.dropFirst(old.count + 1)); break }
        }
        return move.lowercased().hasPrefix(owner.lowercased() + " ") ? move : "\(owner) \(move)"
    }

    /// The figure that follows this armature, or the armature's own name without "Rig".
    func figureName(of rig: SkeletonResource) -> String {
        let followers = objects.values.filter { $0.kind.meshData?.skinBinding?.skeletonID == rig.id }
        if followers.count == 1 { return followers[0].name }
        for ending in [" Rig", " Armature", " Skeleton"] where rig.name.hasSuffix(ending) && rig.name.count > ending.count { return String(rig.name.dropLast(ending.count)) }
        return rig.name
    }

    /// Writes a transferred motion as one clip, in one undo step.
    func transferCommand(_ motion: TransferredMotion, to skeletonID: SkeletonID, name: String, replaces: Bool = false, shows: Bool = true) throws -> (command: DocumentCommand, clip: TransferredClip) {
        guard let rig = skeletons[skeletonID] else { throw PolyCoreError.invalidOperation("Choose an armature.") }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw PolyCoreError.invalidOperation("Give the new clip a name.") }
        var scene = self, commands = [DocumentCommand](), id = ClipID()
        func add(_ command: DocumentCommand) throws {
            scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
            commands.append(command)
        }
        let old = clips.values.filter { $0.name.lowercased() == title.lowercased() }
        if let first = old.first {
            guard replaces else { throw PolyCoreError.invalidOperation("The project already has a clip named “\(first.name)”. Ask to replace it, or give another name.") }
            let goals = Set(rig.ikConstraints.flatMap(\.objectIDs))
            let isOwn = first.action?.layers.isEmpty ?? true && first.tracks.allSatisfy { track in
                switch track.target {
                case .jointRotation(let owner, _), .jointTranslation(let owner, _), .jointScale(let owner, _): owner == rig.id
                case .objectTranslation(let goal): goals.contains(goal)
                default: false
                }
            }
            guard old.count == 1, isOwn else { throw PolyCoreError.invalidOperation("“\(first.name)” also moves other things, so it was not replaced. Give another name.") }
            id = first.id
            try add(.deleteClip(clipID: id))
        }
        let keys = PoseKeys(poses: motion.poses, isSmooth: false, loopFrame: motion.loops ? motion.frames : nil)
        let written = try scene.poseKeysCommand(keys, skeletonID: skeletonID, clip: AnimationClip(id: id, name: title, fps: motion.fps, startFrame: 0, endFrame: 0), label: title)
        // Thousands of single keys make one clip.
        guard case .batch(let steps, _) = written else { throw PolyCoreError.invalidOperation("The motion could not be written.") }
        var clip: AnimationClip?, order = [TrackTarget](), tracks = [TrackTarget: [Keyframe]]()
        for step in steps {
            switch step {
            case .createClip(let made): clip = made
            case .insertKeyframe(_, let target, let key, _):
                if tracks[target] == nil { order.append(target) }
                tracks[target, default: []].append(key)
            default: try add(step)
            }
        }
        guard var made = clip else { throw PolyCoreError.invalidOperation("The motion could not be written.") }
        made.tracks = order.map { AnimationTrack(target: $0, keyframes: Self.thinned(tracks[$0]!)) }
        try add(.createClip(clip: made))
        let show = shows ? id : renderSettings.activeClipID
        if let show, scene.clips[show] != nil, scene.renderSettings.activeClipID != show {
            var render = scene.renderSettings
            render.activeClipID = show
            try add(.updateRenderSettings(render))
        }
        return (.batch(commands: commands, label: "Bring “\(title)”"), TransferredClip(clipID: id, name: title, motion: motion))
    }

    /// Takes out keys in the middle of a rest: they equal both neighbors.
    private static func thinned(_ keys: [Keyframe]) -> [Keyframe] {
        func near(_ a: KeyframeValue, _ b: KeyframeValue) -> Bool {
            switch (a, b) {
            case (.vec3(let a), .vec3(let b)): simd_distance(a, b) < 1e-9
            case (.quat(let a), .quat(let b)): a.angularDistanceRadians(to: b) < 1e-7
            default: false
            }
        }
        guard keys.count > 2 else { return keys }
        var result = [keys[0]]
        for i in 1..<keys.count - 1 where !(near(result.last!.value, keys[i].value) && near(keys[i].value, keys[i + 1].value)) { result.append(keys[i]) }
        return result + [keys[keys.count - 1]]
    }
}
