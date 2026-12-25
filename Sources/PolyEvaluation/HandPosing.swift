import Foundation
import PolyCore
import simd

/// Poses for hands with bones in every finger, and a grip that closes around an object of the scene.
public enum HandPosing {
    /// Works out a request as one undo step.
    public static func command(for request: HandRequest, in scene: DocumentSnapshot) throws -> HandResult {
        if let problem = request.problem { throw PolyCoreError.invalidOperation(problem) }
        guard let rig = scene.skeletons[request.skeletonID] else { throw PolyCoreError.invalidOperation("The armature is missing.") }
        let hands = try hands(of: rig, request.side)
        if let id = request.gripID {
            guard scene.objects[id] != nil else { throw PolyCoreError.objectNotFound(id) }
            guard scene.objectSubtrees(rootedAt: [id]).allSatisfy({ scene.objects[$0]?.kind.meshData?.skinBinding?.skeletonID != rig.id }) else {
                throw PolyCoreError.invalidOperation("“\(scene.objects[id]!.name)” is part of this character. Choose something that the hand holds.")
            }
        }
        var commands = [DocumentCommand](), touching = [HandRequest.Side: Int](), clips = [String](), notes = [String]()
        let targets: [ClipID?]
        if let id = request.clipID {
            guard scene.clips[id] != nil else { throw PolyCoreError.invalidOperation("The animation is missing.") }
            targets = [id]
        } else {
            let fingers = Set(hands.flatMap { $0.digits.flatMap { $0 } + $0.shared })
            targets = [nil] + scene.clips.values.filter { clip in clip.tracks.contains { track in
                if case .jointRotation(rig.id, let bone) = track.target { return fingers.contains(bone) && !track.keyframes.isEmpty }
                return false
            } }.sorted { $0.name < $1.name }.map(\.id)
        }
        let mesh = try request.gripID.map { try triangles(of: $0, in: scene) } ?? []
        for hand in hands {
            let side: HandRequest.Side = hand.isLeft ? .left : .right, link = BoneLink(skeletonID: rig.id, jointID: hand.hand, characterID: scene.character(of: rig.id))
            let fitted = request.gripID == nil ? hand : hand.measured(rig, in: scene)
            // A thing that a hand carries lies the same way in every frame, so most grips are worked out once.
            var known = [(place: simd_double4x4, pose: HandPose, touch: Int)](), felt: (obstacle: HandObstacle, place: simd_double4x4, pose: HandPose)?
            func pose(_ clip: ClipID?, _ tick: Int64) throws -> (HandPose, Int) {
                guard let grip = request.gripID else { return (request.plain, 0) }
                let shown = try BoneAttachmentMotion.Shown(scene, clipID: clip, tick: tick)
                let bone = try shown.bone(link), rest = rig.restWorldMatrices()[hand.hand] ?? matrix_identity_double4x4
                guard abs(simd_determinant(bone)) > 1e-18 else { throw PolyCoreError.invalidOperation("The hand has no size here.") }
                let place = rest * bone.inverse * (try shown.world(grip))
                if let same = known.first(where: { near($0.place, place, hand.unit) }) { return (same.pose, same.touch) }
                // Where the thing was when it was felt all around. While it moves little, that still holds, seen from where it is now.
                let isClose = felt.map { before in [SIMD3<Double>(0, 0, 0), [3, 0, 0], [1.5, -1, 1], [1.5, -1, -1]].allSatisfy { p in
                    simd_distance(p, fitted.inward((before.place * place.inverse).transformPoint(fitted.outward(p)))) < 0.6
                } } ?? false
                if !isClose {
                    felt = (HandObstacle(triangles: mesh.map { t in (fitted.inward(place.transformPoint(t.0)), fitted.inward(place.transformPoint(t.1)), fitted.inward(place.transformPoint(t.2))) }), place, request.plain)
                }
                let obstacle = felt!.obstacle, back = felt!.place * place.inverse, isFirst = !isClose
                var found = (request.plain, 0)
                if !obstacle.isEmpty {
                    let start = request.pose == .relaxed || request.pose == .rest ? HandPose.Ready.hold.pose.adjusted(curl: request.curl, spread: request.spread, thumb: request.thumb) : request.plain
                    let closed = HandGrip(fitted.model, distance: { p in isFirst ? obstacle.distance(p) : obstacle.distance(fitted.inward(back.transformPoint(fitted.outward(p)))) })
                    let done = closed.closed(from: start, last: isFirst || felt!.pose == request.plain ? nil : felt!.pose), touch = closed.touching(done)
                    if touch > 0 { found = (done, touch); felt!.pose = done }
                }
                known.append((place, found.0, found.1))
                return found
            }
            for target in targets {
                if let id = target, let clip = scene.clips[id] {
                    var keys = [(frame: Int, pose: HandPose)]()
                    if let frame = request.frame { keys = [(frame, try pose(id, clip.tick(atFrame: frame)).0)] } else {
                        let last = request.gripID == nil ? clip.startFrame : max(clip.startFrame, clip.endFrame)
                        // Eight or more times a second is enough: between its keys a hand turns evenly along with the thing.
                        let step = max(1, clip.fps / 10)
                        for frame in Array(stride(from: clip.startFrame, to: last, by: step)) + [last] {
                            let (now, touch) = try pose(id, clip.tick(atFrame: frame))
                            touching[side] = max(touching[side] ?? 0, touch)
                            keys.append((frame, now))
                        }
                        // The frames where the hand does something else than an even change.
                        keys = thinned(keys)
                    }
                    commands += write(keys, hand, rig, clip, isWhole: request.frame == nil)
                    if !clips.contains(clip.name) { clips.append(clip.name) }
                } else {
                    let (now, touch) = try pose(nil, 0)
                    touching[side] = max(touching[side] ?? 0, touch)
                    for (bone, local) in hand.locals(now, in: rig).sorted(by: { $0.key < $1.key }) { commands.append(.poseJoint(skeletonID: rig.id, jointID: bone, transform: local)) }
                }
            }
            if let id = request.gripID, touching[side, default: 0] == 0 {
                guard request.side == .both else {
                    throw PolyCoreError.invalidOperation("The \(side.rawValue) hand does not reach “\(scene.objects[id]!.name)”. Move the hand to it, or attach the object to the hand first.")
                }
                notes.append("The \(side.rawValue) hand does not reach “\(scene.objects[id]!.name)”, so it only took the pose.")
            }
        }
        if let id = request.gripID, touching.values.allSatisfy({ $0 == 0 }) {
            throw PolyCoreError.invalidOperation("No hand reaches “\(scene.objects[id]!.name)”. Attach it to a hand first, or move a hand to it.")
        }
        let label = request.gripID == nil ? "Pose Hand" : "Close Hand"
        return HandResult(command: .batch(commands: commands, label: label), touching: touching.filter { $0.value > 0 }, clips: clips, notes: notes)
    }

    /// The hands that the request means. Only a full hand can be posed.
    public static func hands(of rig: SkeletonResource, _ side: HandRequest.Side = .both) throws -> [HandBones] {
        let body = try HumanBones(rig), all = [body.left.fullHand, body.right.fullHand], wanted = side == .both ? all : [side == .left ? all[0] : all[1]]
        let found = wanted.compactMap { $0 }
        guard found.count == wanted.count else {
            throw PolyCoreError.invalidOperation("“\(rig.name)” has simple hands, where all fingers share their bones. Add a character with more detail than low-poly to get a bone for every finger joint.")
        }
        return found
    }

    /// The triangles of an object and of what hangs below it, in the object's own space.
    static func triangles(of id: ObjectID, in scene: DocumentSnapshot) throws -> [(SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)] {
        var result = [(SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)]()
        let home = scene.worldMatrix(objectID: id).inverse, evaluator = SceneEvaluator()
        for part in scene.objectSubtrees(rootedAt: [id]) where scene.objects[part]?.kind.meshData != nil {
            let mesh = try evaluator.evaluatedMesh(objectID: part, in: scene), place = home * scene.worldMatrix(objectID: part), turned = simd_determinant(place) < 0
            var at = [UInt64: SIMD3<Double>](minimumCapacity: mesh.vertices.count)
            for vertex in mesh.vertices { at[vertex.id] = place.transformPoint(SIMD3(pgVec3d: vertex.position)) }
            for face in mesh.faces {
                let ring = (0..<Int(face.cornerCount)).compactMap { at[mesh.corners[Int(face.cornerStart) + $0].vertexID] }
                guard ring.count > 2 else { continue }
                for k in 1..<(ring.count - 1) { result.append(turned ? (ring[0], ring[k + 1], ring[k]) : (ring[0], ring[k], ring[k + 1])) }
            }
        }
        guard !result.isEmpty else { throw PolyCoreError.invalidOperation("“\(scene.objects[id]?.name ?? "This")” has no surface to hold.") }
        return result
    }

    private static func near(_ a: simd_double4x4, _ b: simd_double4x4, _ unit: Double) -> Bool {
        (0..<3).allSatisfy { simd_distance(a[$0], b[$0]) < 6e-3 } && simd_distance(a[3], b[3]) < unit * 0.03
    }

    /// Leaves out the keys that lie on the way between others.
    static func thinned(_ keys: [(frame: Int, pose: HandPose)]) -> [(frame: Int, pose: HandPose)] {
        guard keys.count > 2 else { return keys.count == 2 && gap(keys[0].pose, keys[1].pose) < 0.5 ? [keys[0]] : keys }
        func split(_ a: Int, _ b: Int) -> [Int] {
            guard b - a > 1 else { return [] }
            let worst = (a + 1..<b).map { i in (i, gap(keys[i].pose, keys[a].pose.blended(keys[b].pose, Double(i - a) / Double(b - a)))) }.max { $0.1 < $1.1 }!
            return worst.1 > 1.5 ? split(a, worst.0) + [worst.0] + split(worst.0, b) : []
        }
        let inner = split(0, keys.count - 1)
        if inner.isEmpty, gap(keys[0].pose, keys[keys.count - 1].pose) < 0.5 { return [keys[0]] }
        return ([0] + inner + [keys.count - 1]).map { keys[$0] }
    }

    private static func gap(_ a: HandPose, _ b: HandPose) -> Double { (zip(a.fingers, b.fingers).map { simd_abs($0 - $1).max() } + [simd_abs(a.thumb - b.thumb).max()]).max()! }

    /// Keys for all finger bones. A whole clip loses its older finger keys first.
    private static func write(_ keys: [(frame: Int, pose: HandPose)], _ hand: HandBones, _ rig: SkeletonResource, _ clip: AnimationClip, isWhole: Bool) -> [DocumentCommand] {
        var commands = [DocumentCommand](), last = [JointID: Quatd]()
        let bones = Set(hand.digits.flatMap { $0 } + hand.shared)
        if isWhole {
            let old = clip.tracks.filter { track in switch track.target {
            case .jointRotation(rig.id, let bone), .jointTranslation(rig.id, let bone), .jointScale(rig.id, let bone): bones.contains(bone)
            default: false
            } }.flatMap { $0.keyframes.map(\.id) }
            if !old.isEmpty { commands.append(.deleteKeyframes(clipID: clip.id, keyIDs: Set(old))) }
        }
        for key in keys {
            for (bone, local) in hand.locals(key.pose, in: rig).sorted(by: { $0.key < $1.key }) {
                let turn = last[bone].map { local.rotation.ensuredSignContinuity(relativeTo: $0) } ?? local.rotation
                last[bone] = turn
                commands.append(.insertKeyframe(clipID: clip.id, target: .jointRotation(rig.id, bone), keyframe: Keyframe(tick: clip.tick(atFrame: key.frame), value: .quat(turn), interpolation: .linear), replaceExisting: true))
            }
        }
        return commands
    }
}
