import CryptoKit
import Foundation
import PolyCore
import simd

/// A single immutable timeline solve. Each response table is both the seek cache
/// and the source of the editable bake. No mutable simulation crosses documents.
public struct DynamicMotion: Sendable {
    public typealias Control = DynamicBone.Control

    /// Transient Studio inputs. Read the evaluated chest relative to the
    /// pelvis once per tick. Never synthesize an independent breathing clock.
    struct StudioDrive: Sendable {
        struct Attachment: Sendable {
            var expansion: SIMD3<Double>
            var nearby: [Control.Collider]
            var fade: Double
        }
        let hips, chest: JointID
        let chestUp, hipsForward: SIMD3<Double>
        let mode: UpperBodyDynamics.Breathing
        let style: HumanMove.Style
        var attachments = [JointID: Attachment]()

        func breath(followsIdle: Bool, matrix: (JointID) throws -> simd_double4x4) throws -> Double {
            switch mode {
            case .off: return 0
            case .hold: return 1
            case .followPose:
                guard followsIdle else { return 0 }
                let direction = try matrix(hips).inverse.transformDirection(matrix(chest).transformDirection(chestUp))
                let pitch = asin(min(1, max(-1, simd_dot(simd_normalize(direction), hipsForward)))) * 180 / .pi
                // Calibrate against HumanMoves.ready and idle. The heavy
                // stance already leans forward five degrees. Keep the pose
                // as the only clock, including Bouncy's second inhale.
                let exhaled = style == .heavy ? 6.0 : 2.0
                let excursion = 2.2 * (style == .heavy ? 1.4 : style == .bouncy ? 1.8 : 1.0)
                return min(1, max(0, (exhaled - pitch) / excursion))
            }
        }
    }

    private struct Channel: Sendable {
        let joint: JointNode
        let settings: DynamicBone
        let result: DynamicBone.Response
        let scale: Double
        // XYZ is the local breath offset, W the fraction free of contact.
        let drive: [SIMD4<Double>]

        func local(_ seconds: Double) -> Transform {
            var t = joint.restLocalTransform
            var delta = result.offset(at: seconds) / scale
            if !drive.isEmpty {
                let time = max(0, min(seconds / result.interval, Double(drive.count - 1)))
                let i = Int(time)
                let sample = drive[i] + (drive[min(i+1, drive.count-1)] - drive[i]) * (time - Double(i))
                let limit = settings.travel * (1 - settings.support) / scale
                delta = simd_clamp(delta + SIMD3(sample.x, sample.y, sample.z), -limit, limit) * sample.w
            }
            t.translation += delta
            let lever = t.translation - delta
            let axis = simd_cross(lever, delta)
            if settings.tiltDegrees > 0, simd_length(axis) > 1e-12 {
                let angle = atan2(simd_length(axis), simd_dot(lever, t.translation))
                let turn = Quatd(axis: axis, angleRadians: min(angle, settings.tiltDegrees * .pi / 180))
                t.rotation = turn * t.rotation
            }
            return t
        }
    }
    private let channels: [Channel]
    private let rigID: SkeletonID
    private let origin: DocumentID
    private let revision: UInt64
    private let start: Int64
    private let source: AnimationClip?

    public init(scene: DocumentSnapshot, rigID: SkeletonID, clipID: ClipID?, controls: [Control],
                cuts: Set<Int64> = [], loops: Bool? = nil, seatPlanes: [JointID: Double] = [:],
                cancelled: () -> Bool = { Task.isCancelled }) throws {
        try self.init(scene: scene, rigID: rigID, clipID: clipID, controls: controls,
                      cuts: cuts, loops: loops, seatPlanes: seatPlanes, drive: nil,
                      followsIdle: false, cancelled: cancelled)
    }

    init(scene: DocumentSnapshot, rigID: SkeletonID, clipID: ClipID?, controls: [Control],
         cuts: Set<Int64> = [], loops: Bool? = nil, seatPlanes: [JointID: Double],
         drive: StudioDrive?, followsIdle: Bool, cancelled: () -> Bool = { Task.isCancelled }) throws {
        func fail(_ s: String) -> PolyCoreError { .invalidOperation(s) }
        guard let rig = scene.skeletons[rigID] else { throw fail("Choose an armature for body dynamics.") }
        _ = try rig.jointOrder()
        let clip = clipID.flatMap { scene.clips[$0] }
        if let clipID, clip == nil { throw PolyCoreError.clipNotFound(clipID) }
        let targets = clip?.actionTargets(in: scene) ?? []
        let ids = Set(controls.map(\.joint))
        guard ids.count == controls.count, (1...64).contains(controls.count) else {
            throw fail("Choose one to 64 distinct dynamic controls.")
        }
        guard seatPlanes.allSatisfy({ ids.contains($0.key) && $0.value.isFinite }) else {
            throw fail("Check the seat planes and their dynamic controls.")
        }
        let rest = rig.restWorldMatrices()
        let driven = try controls.map { item -> JointNode in
            guard let j = rig.joints.first(where: { $0.id == item.joint }), let parent = j.parentJointID,
                  rest[parent] != nil, !ids.contains(parent), item.settings.valid,
                  abs(j.inverseBindMatrix.determinant) > 1e-12,
                  !rig.joints.contains(where: { $0.parentJointID == j.id }),
                  rig.rigAuthoring?.lockedJoints.contains(j.id) != true,
                  rig.rigAuthoring?.connectedJoints?.contains(j.id) != true,
                  rig.rigAuthoring?.constraints.contains(where: { $0.jointID == j.id }) != true,
                  !rig.relations.contains(where: { $0.jointID == j.id }),
                  !rig.ikConstraints.contains(where: { $0.endEffectorJointID == j.id }),
                  rig.poseOverrides[j.id] == nil else {
                throw fail("Choose a free, disconnected, unposed leaf joint with a valid parent and bind transform.")
            }
            for target: TrackTarget in [.jointTranslation(rigID, j.id), .jointRotation(rigID, j.id), .jointScale(rigID, j.id)] {
                if targets.contains(target) || clip?.tracks.contains(where: { $0.target == target }) == true {
                    throw fail("‘\(j.name)’ already has keys. Choose another joint or the original clip.")
                }
            }
            guard item.colliders.allSatisfy({ !ids.contains($0.start) && !ids.contains($0.end)
                && rest[$0.start] != nil && rest[$0.end] != nil && (0...10).contains($0.radius) })
            else { throw fail("Check the collider joints and radii on ‘\(j.name)’.") }
            return j
        }
        let first = clip?.startTick ?? 0, end = clip?.terminalKeyTick ?? clip?.endTick ?? first
        let duration = TimeClock.ticksToSeconds(Int64(clamping: Int128(end) - Int128(first)))
        guard duration >= 0, duration <= 300 else { throw fail("Select a clip of at most five minutes.") }
        let steps = Int(ceil(duration * Double(DynamicBone.rate)))
        let interval = steps == 0 ? 1.0 / 240 : duration / Double(steps)
        let size = controls.reduce((drive?.attachments.count ?? 0) * 32) { $0 + 128 + $1.colliders.count * 80 }
        guard (steps + 1) * size <= 96 * 1024 * 1024 else { throw fail("Shorten this dynamics solve or reduce its colliders.") }
        var anchors = Array(repeating: [DynamicBone.Anchor](), count: driven.count)
        var scales = Array(repeating: 1.0, count: driven.count)
        var inputs = Array(repeating: [SIMD4<Double>](), count: driven.count)
        let curves = scene.rigCurves
        var prior = first
        for k in 0...steps {
            if cancelled() { throw CancellationError() }
            let tick = first + TimeClock.secondsToTicks(Double(k) * interval)
            let animation = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clipID, tick: tick)
            guard !animation.hasErrors else { throw fail("Repair animation errors before baking body dynamics.") }
            let objects = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: animation.pose)
            let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: animation.pose, objectWorldMatrices: objects, curves: curves)
            func matrix(_ id: JointID) throws -> simd_double4x4 {
                guard let m = solved.jointWorldMatrices[id] else { throw fail("The dynamic attachment is missing from the pose.") }
                return m
            }
            let breath = try drive?.breath(followsIdle: followsIdle, matrix: matrix) ?? 0
            for i in driven.indices {
                let j = driven[i], m = try matrix(j.parentJointID!)
                let x = m.transformDirection([1,0,0]), y = m.transformDirection([0,1,0]), z = m.transformDirection([0,0,1])
                let scale = simd_length(x)
                if k == 0 { scales[i] = scale }
                guard scale > 1e-8, abs(scale - scales[i]) < 1e-6,
                      abs(simd_length(y) - scale) < 1e-6, abs(simd_length(z) - scale) < 1e-6,
                      abs(m.determinant / (scale * scale * scale) - 1) < 1e-6 else {
                    throw fail("Apply mirrored, varying or nonuniform scale on ‘\(j.name)’ before solving.")
                }
                let axes = simd_quatd(simd_double3x3(columns: (x / scale, y / scale, z / scale))).normalized
                var p = m.transformPoint(j.restLocalTransform.translation)
                if let attachment = drive?.attachments[j.id] {
                    // A nearby arm can restrain a patch, but it must never
                    // push a keyed limb or force an infeasible hard contact.
                    var room = 1.0
                    for c in attachment.nearby {
                        let a = try matrix(c.start).transformPoint(.zero)
                        let ab = try matrix(c.end).transformPoint(.zero) - a
                        let t = min(1, max(0, simd_dot(p-a, ab) / max(1e-16, simd_length_squared(ab))))
                        let gap = simd_distance(p, a + ab*t) / scale - c.radius
                        room = min(room, max(0, gap / attachment.fade))
                    }
                    room = room*room*(3 - 2*room)
                    let shift = attachment.expansion * breath
                    p += m.transformDirection(shift * room)
                    inputs[i].append(SIMD4(shift, room))
                }
                var proxies = try controls[i].colliders.map { c in
                    try DynamicBone.Capsule(matrix(c.start).transformPoint(.zero), matrix(c.end).transformPoint(.zero),
                                            radius: c.radius * scale)
                }
                // Reuse the solver's contact envelope. This tangent sphere
                // follows the control in X/Z. Cap its height at the anchor
                // so a pre-existing penetration can never force a pose change.
                if let plane = seatPlanes[j.id] {
                    let below = SIMD3(p.x, min(p.y, plane) - scale, p.z)
                    proxies.append(.init(below, below, radius: scale))
                }
                let cut = cuts.contains { $0 > prior && $0 <= tick }
                    || (anchors[i].last.map { simd_distance($0.point, p) > 0.5 * scale } ?? false)
                anchors[i].append(.init(p, axes: axes, contacts: proxies, cut: cut))
            }
            prior = tick
        }
        var solved = [Channel]()
        for i in driven.indices {
            let joint = driven[i], parent = rest[joint.parentJointID!]!
            let neutral = simd_quatd(parent).normalized
            let result: DynamicBone.Response
            do {
                result = try controls[i].settings.solve(anchors[i], neutral: neutral,
                                                       looping: loops ?? (clip?.terminalKeyFrame != nil),
                                                       interval: interval, cancelled: cancelled)
            } catch DynamicBone.Failure.impossibleContact(let sample, let collider) {
                let tick = first + TimeClock.secondsToTicks(Double(sample) * interval)
                let frame = String(format: "%.3f", clip?.frame(atTick: tick) ?? 0)
                throw fail("‘\(joint.name)’ cannot clear collider \(collider + 1) at frame \(frame). Check travel and radius.")
            }
            solved.append(Channel(joint: joint, settings: controls[i].settings, result: result, scale: scales[i], drive: inputs[i]))
        }
        origin = scene.documentID
        revision = scene.revision
        self.rigID = rigID
        source = clip
        start = first
        channels = solved
    }

    public func transforms(at tick: Int64) -> [JointID: Transform] {
        let seconds = TimeClock.ticksToSeconds(Int64(clamping: Int128(tick) - Int128(start)))
        return Dictionary(uniqueKeysWithValues: channels.map { ($0.joint.id, $0.local(seconds)) })
    }

    /// Every solve outputs ordinary, independent local keys. The source never receives edits.
    public func tracks() -> [AnimationTrack] {
        guard let clip = source else { return [] }
        let last = clip.terminalKeyFrame ?? clip.endFrame
        var ticks = [Int64]()
        for frame in clip.startFrame...last {
            let at = clip.tick(atFrame: frame)
            ticks.append(at)
            if frame < last { ticks.append(at + (clip.tick(atFrame: frame + 1) - at) / 2) }
        }
        return channels.flatMap { channel -> [AnimationTrack] in
            let local = ticks.map { channel.local(TimeClock.ticksToSeconds($0 - start)) }
            let joint = channel.joint.id
            let translation = AnimationTrack(target: .jointTranslation(rigID, joint), keyframes: zip(ticks, local).map {
                Keyframe(tick: $0, value: .vec3($1.translation), interpolation: .linear)
            })
            let rotation = AnimationTrack(target: .jointRotation(rigID, joint), keyframes: zip(ticks, local).map {
                Keyframe(tick: $0, value: .quat($1.rotation), interpolation: .linear)
            })
            return [translation.markedResponse(), rotation.markedResponse()]
        }
    }

    public func baked(in scene: DocumentSnapshot) throws -> DocumentCommand {
        guard origin == scene.documentID, revision == scene.revision, let source, source == scene.clips[source.id] else {
            throw PolyCoreError.invalidOperation("The source clip changed. Run body dynamics again.")
        }
        let copy = try scene.editableCopyCommand(of: source.id)
        guard case .batch(var commands, _) = copy.command else { throw PolyCoreError.invalidOperation("Cannot copy clip.") }
        var output = copy.clip
        if var action = output.action, !action.layers.isEmpty {
            // Keep all original strips. Put new keys in a dedicated action, sampled
            // once in scene time even when the underlying strips repeat or reverse.
            let keys = AnimationClip(name: source.name + " Dynamics", fps: source.fps, startFrame: source.startFrame,
                                     endFrame: source.endFrame, terminalKeyFrame: source.terminalKeyFrame,
                                     tracks: tracks(), action: .init(frameRate: action.frameRate))
            action.layers.append(.init(name: "Dynamics", solo: action.layers.contains { $0.solo && !$0.muted },
                                       strips: [.init(clip: keys)]))
            output.action = action
            commands.insert(.createClip(clip: keys), at: 0)
        } else {
            output.tracks += tracks()
        }
        for i in commands.indices {
            if case .createClip(let made) = commands[i], made.id == output.id { commands[i] = .createClip(clip: output) }
        }
        commands.insert(.requireRevision(documentID: scene.documentID, revision: scene.revision), at: 0)
        return .batch(commands: commands, label: "Bake Body Dynamics")
    }
}

public extension DynamicMotion {
    /// Author a new take. Only untouched generated controls are eligible for
    /// replacement. A hand key, curve modifier or pose override blocks the edit.
    static func bakeCommand(in scene: DocumentSnapshot, rigID: SkeletonID, clipID: ClipID,
                            joint: JointID, settings: DynamicBone) throws -> DocumentCommand {
        guard var rig = scene.skeletons[rigID], var source = scene.clips[clipID] else {
            throw PolyCoreError.invalidOperation("Select a clip and a deform joint.")
        }
        var controls = rig.bodyDynamics ?? []
        var control = controls.first { $0.joint == joint } ?? .init(joint)
        control.settings = settings
        if let i = controls.firstIndex(where: { $0.joint == joint }) { controls[i] = control }
        else { controls.append(control) }
        rig.bodyDynamics = controls
        try rig.validateRig()
        let modified = Set(source.action?.channels.map(\.trackID) ?? [])
        source.tracks.removeAll { track in
            (track.target == .jointTranslation(rigID, joint) || track.target == .jointRotation(rigID, joint))
                && !modified.contains(track.id) && track.isDynamicResponse
        }
        var input = scene
        input.clips[clipID] = source
        let solve = try DynamicMotion(scene: input, rigID: rigID, clipID: clipID, controls: [control])
        let command = try solve.baked(in: input)
        return .batch(commands: [.requireRevision(documentID: scene.documentID, revision: scene.revision),
                                 command, .updateSkeleton(skeleton: rig)], label: "Bake Body Dynamics")
    }
}

extension AnimationTrack {
    /// Count the keys and verify each sample so deleting a key or changing
    /// a tangent releases ownership. Keep these marks separate from HairMotion.
    func markedResponse() -> AnimationTrack {
        var marked = self
        marked.keyframes = keyframes.map { key in
            let vector: [Double]
            switch key.value {
            case .quat(let q): vector = [q.x, q.y, q.z, q.w]
            case .vec3(let p): vector = [p.x, p.y, p.z]
            case .scalar(let s): vector = [s]
            }
            let numbers = vector.map { String(($0 * 1e9).rounded()) }.joined(separator: ",")
            let payload = "body.v1 \(id.uuidString) \(keyframes.count) \(key.tick) \(numbers)"
            let tag = KeyID(bytes16: Array(SHA256.hash(data: Data(payload.utf8)).prefix(16)))
            return Keyframe(id: tag, tick: key.tick, value: key.value, interpolation: key.interpolation)
        }
        return marked
    }

    var isDynamicResponse: Bool {
        !keyframes.isEmpty && extrapolation == .constant &&
            keyframes.allSatisfy { $0.interpolation == .linear && $0.inTangent == nil && $0.outTangent == nil } &&
            markedResponse() == self
    }
}
