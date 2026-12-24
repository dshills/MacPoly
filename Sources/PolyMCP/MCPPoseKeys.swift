import Foundation
import PolyCore
import PolyEvaluation
import simd

/// A whole animation in one call, with every pose measured from rest.
extension MCPToolRegistry {
    static let poseKeySchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let move = S.object(properties: [
            "bone": S.string("Bone name or UUID."),
            "axis": S.vec3("Turn about this world axis, at the bone's own head."), "degrees": S.number("Angle for axis."),
            "offset": S.vec3("Move by this many meters in world space. For the root bone, or the end of an IK chain such as a foot."),
            "factor": S.vec3("Size along the bone's own axes."),
            "flat": S.boolean("Keep this bone turned as at rest however the leg bends, such as a foot flat on the ground. With axis and degrees, tilted by that much, such as a heel strike. Between two flat keys it stays flat on every frame.")
        ], required: ["bone"])
        return [MCPToolSchema(
            name: "rig_animate",
            description: "Animate an armature with a whole list of poses in one undo step, such as an idle, a walk cycle, a run or an attack. "
                + "Every key is a full pose measured from rest, so keys never add up. A key without moves stands at rest. Moves apply in order, and a turned bone takes its children along. "
                + "The clip is added if the project has none by that name. In one that exists, the new keys replace those of the same bones between your first and last frame. In a walk, mark the foot flat in every key where it stands. For a cycle give loopFrame, and use mirrorOf for the opposite step. "
                + #"Example keys: [{"frame":0,"moves":[{"bone":"Thigh.L","axis":[1,0,0],"degrees":-25},{"bone":"Thigh.R","axis":[1,0,0],"degrees":25}]},{"frame":12,"mirrorOf":0}] with loopFrame 24."#,
            inputSchema: S.object(properties: [
                "skeleton": S.string("Armature name or UUID."),
                "clip": S.string("Clip name, such as Walk."),
                "keys": S.array(items: S.object(properties: [
                    "frame": S.integer("Frame of this pose."),
                    "moves": S.array(items: move, description: "What differs from rest, or from the key named by copyOf or mirrorOf."),
                    "copyOf": S.integer("Begin with the pose of the key at this frame."),
                    "mirrorOf": S.integer("Begin with the pose of the key at this frame, with left and right swapped.")
                ], required: ["frame"]), description: "The poses, 1 to 200."),
                "loopFrame": S.integer("The clip starts again at this frame, where the first pose returns."),
                "smooth": S.boolean("Curve through the keys. Default true. False moves evenly from key to key."),
                "fps": S.integer("Frames per second of a new clip. Default 24.")
            ], required: ["skeleton", "clip", "keys"]))]
    }()

    func handleRigAnimate(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        func fail(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_KEY", message: message + " Nothing was changed.") }
        let rig = try resolveSkeleton(try requireString("skeleton", in: args), in: snapshot), title = try requireString("clip", in: args)
        guard let list = args["keys"]?.arrayValue, (1...200).contains(list.count) else { throw fail("Give 1 to 200 keys.") }
        let found = snapshot.clips.values.filter { $0.id.uuidString == title || $0.name.lowercased() == title.lowercased() }
        guard found.count < 2 else { throw fail("\(found.count) clips are named '\(title)'. Use the UUID of one.") }
        let fps = args["fps"]?.intValue
        if let fps {
            guard (TimeClock.minFPS...TimeClock.maxFPS).contains(Int(fps)) else { throw fail("fps has to be from \(TimeClock.minFPS) to \(TimeClock.maxFPS).") }
            if let old = found.first, old.fps != Int(fps) { throw fail("‘\(old.name)’ already runs at \(old.fps) frames per second. Leave out fps.") }
        }
        let clip = found.first ?? AnimationClip(name: title, fps: fps.map { Int($0) } ?? 24, startFrame: 0, endFrame: 0)
        let rest = rig.atRest(), restGoals = rig.resetting().goals

        let pairs = rig.mirroredBones(), restTurns = rig.restWorldMatrices().mapValues(SkinningEvaluator.extractRotation)
        /// Bones that stay flat in a key, with their tilt in world space.
        var flats = [Int: [JointID: Quatd]]()
        var poses = [Int: PoseChange](), order = [(frame: Int, change: PoseChange)]()
        for (index, raw) in list.enumerated() {
            let place = "Key \(index + 1)"
            guard let key = raw.objectValue, let frame = key["frame"]?.intValue.map({ Int($0) }), abs(frame) <= 10_000_000 else { throw fail("\(place) needs a frame.") }
            let known: Set = ["frame", "moves", "copyOf", "mirrorOf"]
            if let wrong = key.keys.filter({ !known.contains($0) }).min() { throw fail("\(place) has no setting '\(wrong)'. Use frame, moves, copyOf and mirrorOf.") }
            guard poses[frame] == nil else { throw fail("Two keys have frame \(frame).") }
            guard key["copyOf"] == nil || key["mirrorOf"] == nil else { throw fail("\(place): use copyOf or mirrorOf, not both.") }
            var pose = PoseChange(), flat = [JointID: Quatd]()
            for (setting, mirrored) in [("copyOf", false), ("mirrorOf", true)] {
                guard let from = key[setting] else { continue }
                guard let number = from.intValue, let source = poses[Int(number)] else { throw fail("\(place): \(setting) has to be the frame of an earlier key in this list.") }
                pose = mirrored ? try mirror(source, of: rest, goals: restGoals) : source
                for (id, tilt) in flats[Int(number)] ?? [:] {
                    if !mirrored { flat[id] = tilt }
                    else if let other = pairs[id] { flat[other] = Quatd(x: tilt.x, y: -tilt.y, z: -tilt.z, w: tilt.w) }
                }
            }
            for (step, item) in (key["moves"]?.arrayValue ?? []).enumerated() {
                let here = "\(place), move \(step + 1)"
                guard let move = item.objectValue, let name = move["bone"]?.stringValue else { throw fail("\(here) needs a bone.") }
                if let wrong = move.keys.filter({ !["bone", "axis", "degrees", "offset", "factor", "flat"].contains($0) }).min() {
                    throw fail("\(here) has no setting '\(wrong)'. Use bone with axis and degrees, offset, factor or flat.")
                }
                let bone = try resolveJoint(name, in: rig).id
                func vector(_ setting: String) throws -> SIMD3<Double>? {
                    guard let value = move[setting] else { return nil }
                    guard let numbers = value.vec3Value, numbers.isFinite else { throw fail("\(here): \(setting) needs three numbers.") }
                    return numbers
                }
                let isFlat = move["flat"]?.boolValue
                var motions = [PoseDrag.Motion](), tilt = Quatd.identity
                if let axis = try vector("axis") {
                    guard let degrees = move["degrees"]?.doubleValue, degrees.isFinite else { throw fail("\(here): axis needs degrees.") }
                    guard simd_length(axis) > 1e-9 else { throw fail("\(here): the axis has no direction.") }
                    let turn = Quatd(axis: simd_normalize(axis), angleDegrees: degrees)
                    if isFlat == true { tilt = turn } else { motions.append(.rotate(turn)) }
                } else if move["degrees"] != nil { throw fail("\(here): degrees needs an axis, such as [1,0,0].") }
                if let offset = try vector("offset") { motions.append(.move(offset)) }
                if let factor = try vector("factor") { motions.append(.scale(factor)) }
                if isFlat == true { flat[bone] = tilt } else if isFlat == false { flat[bone] = nil }
                guard !motions.isEmpty || isFlat != nil else { throw fail("\(here): say what ‘\(name)’ does, with axis and degrees, offset, factor or flat.") }
                for motion in motions {
                    do {
                        let change = try PoseDrag(skeleton: rest.applying(pose), bones: [bone], curves: snapshot.rigCurves).change(motion)
                        pose.bones.merge(change.bones) { $1 }
                        pose.goals.merge(change.goals) { $1 }
                    } catch let error as PolyCoreError { throw fail("\(here): \(error.localizedDescription)") }
                }
            }
            // Last, when the leg above has found its place.
            for bone in rig.joints { if let tilt = flat[bone.id], let home = restTurns[bone.id] {
                let posed = rest.applying(pose)
                let solved = SkinningEvaluator.evaluateSkeleton(posed, pose: .init(), objectWorldMatrices: [:], curves: snapshot.rigCurves)
                guard let world = solved.jointWorldMatrices[bone.id], var local = PoseDrag.locals(of: posed, pose: .init())[bone.id] else { continue }
                local.rotation = Self.turned(local.rotation, from: SkinningEvaluator.extractRotation(world), to: tilt * home)
                pose.bones[bone.id] = local
            } }
            flats[frame] = flat
            poses[frame] = pose
            order.append((frame, pose))
        }
        // A key at rest means the bones that the other keys move.
        let bones = Set(order.flatMap(\.change.bones.keys)), goals = Set(order.flatMap(\.change.goals.keys))
        guard !bones.isEmpty || !goals.isEmpty else { throw fail("No key moves a bone. Give moves to at least one.") }
        let keys = PoseKeys(poses: order, isSmooth: args["smooth"]?.boolValue ?? true, loopFrame: args["loopFrame"]?.intValue.map { Int($0) })
        var command = try snapshot.poseKeysCommand(keys, skeletonID: rig.id, clip: clip, label: "Animate \(clip.name)")
        var spans = order.sorted { $0.frame < $1.frame }.map { (frame: $0.frame, flat: flats[$0.frame] ?? [:]) }
        if let loop = keys.loopFrame, let first = spans.first { spans.append((loop, first.flat)) }
        let planted = try plantedKeys(spans, command: command, rig: rig, clipID: clip.id, home: restTurns, snapshot: snapshot)
        if !planted.isEmpty { command = .batch(commands: [command] + planted, label: "Animate \(clip.name)") }
        let output = try await applyRigging(command, from: snapshot, label: "Animate \(clip.name)")
        guard let done = output.clips[clip.id] else { throw fail("The clip is missing.") }
        return .json(.object([
            "clip": .string(done.name), "clipID": .string(done.id.uuidString), "isNew": .bool(found.isEmpty),
            "startFrame": .int(Int64(done.startFrame)), "endFrame": .int(Int64(done.endFrame)), "fps": .int(Int64(done.fps)),
            "loops": .bool(done.terminalKeyFrame != nil), "keys": .array(order.map(\.frame).sorted().map { .int(Int64($0)) }),
            "bones": .array(rig.joints.filter { bones.contains($0.id) }.map { .string($0.name) }),
            "next": .string("Look at a few frames with render_frame, or follow a bone with motion_trails.")
        ]))
    }

    /// The same local turn, changed so that the bone ends up at `wanted` in the world instead of `now`.
    private static func turned(_ local: Quatd, from now: Quatd, to wanted: Quatd) -> Quatd {
        (local * now.inverse * wanted).normalized() ?? local
    }

    /// Between two keys the leg bends on its own path, and a foot keyed only at both ends would rock. This adds keys on the frames between.
    private func plantedKeys(_ spans: [(frame: Int, flat: [JointID: Quatd])], command: DocumentCommand, rig: SkeletonResource, clipID: ClipID,
                             home: [JointID: Quatd], snapshot: DocumentSnapshot) throws -> [DocumentCommand] {
        guard zip(spans, spans.dropFirst()).contains(where: { a, b in b.frame - a.frame > 1 && a.flat.keys.contains { b.flat[$0] != nil } }) else { return [] }
        let posed = try DocumentReducer.apply(command: command, to: snapshot, selection: .init()).get().snapshot
        guard let clip = posed.clips[clipID], let armature = posed.skeletons[rig.id] else { return [] }
        var result = [DocumentCommand]()
        for (a, b) in zip(spans, spans.dropFirst()) where b.frame - a.frame > 1 {
            let both = rig.joints.map(\.id).filter { a.flat[$0] != nil && b.flat[$0] != nil }
            guard !both.isEmpty else { continue }
            var found = [JointID: [(tick: Int64, turn: Quatd)]](), worst = [JointID: Double]()
            for frame in a.frame..<b.frame {
                try Task.checkCancellation()
                let tick = clip.tick(atFrame: frame), pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: posed, clipID: clipID, tick: tick).pose
                let objects = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: posed, pose: pose)
                let solved = SkinningEvaluator.evaluateSkeleton(armature, pose: pose, objectWorldMatrices: objects, curves: posed.rigCurves, inOwnSpace: true)
                let locals = PoseDrag.locals(of: armature, pose: pose), share = Double(frame - a.frame) / Double(b.frame - a.frame)
                for id in both {
                    guard let from = a.flat[id], let to = b.flat[id], let still = home[id], let world = solved.jointWorldMatrices[id], let local = locals[id] else { continue }
                    let now = SkinningEvaluator.extractRotation(world), wanted = Quatd.slerp(from, to, t: share) * still
                    worst[id] = max(worst[id] ?? 0, now.angularDistanceRadians(to: wanted))
                    var turn = Self.turned(local.rotation, from: now, to: wanted)
                    if let last = found[id]?.last { turn = turn.ensuredSignContinuity(relativeTo: last.turn) }
                    found[id, default: []].append((tick, turn))
                }
            }
            for id in both where (worst[id] ?? 0) > 0.5 * .pi / 180 {
                result += (found[id] ?? []).map {
                    .insertKeyframe(clipID: clipID, target: .jointRotation(rig.id, id), keyframe: Keyframe(tick: $0.tick, value: .quat($0.turn), interpolation: .linear), replaceExisting: true)
                }
            }
            guard result.count <= 200_000 else { throw MCPToolError(code: "INVALID_KEY", message: "This clip is too long to keep feet flat on every frame. Nothing was changed.") }
        }
        return result
    }

    /// The other side's version of a pose. Bones without a partner, such as the spine, mirror onto themselves.
    private func mirror(_ pose: PoseChange, of rest: SkeletonResource, goals restGoals: [UUID: SIMD3<Double>]) throws -> PoseChange {
        let copied = try rest.applying(pose).copiedPose(nil, current: pose.bones, goals: restGoals.merging(pose.goals) { $1 })
        var result = try rest.pasting(copied, mirrored: true)
        // Leave out what stays at rest, so that untouched bones get no keys.
        let home = Dictionary(uniqueKeysWithValues: rest.joints.map { ($0.id, $0.restLocalTransform) })
        result.bones = result.bones.filter { id, value in
            guard let still = home[id] else { return false }
            return value.rotation.angularDistanceRadians(to: still.rotation) > 1e-9 || simd_distance(value.translation, still.translation) > 1e-9
                || simd_distance(value.scale, still.scale) > 1e-9
        }
        result.goals = result.goals.filter { id, point in restGoals[id].map { simd_distance($0, point) > 1e-9 } ?? false }
        return result
    }
}
