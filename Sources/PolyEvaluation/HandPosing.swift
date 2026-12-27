import Foundation
import PolyCore
import simd
import Synchronization

/// Poses for hands with bones in every finger, and a grip that closes around an object of the scene.
public enum HandPosing {
    /// Works out a request as one undo step.
    public static func command(for request: HandRequest, in start: DocumentSnapshot) throws -> HandResult {
        try command(for: request, in: start, carriedMesh: nil)
    }

    static func command(for request: HandRequest, in start: DocumentSnapshot, carriedMesh: MeshHandle?,
                        plainOverride: HandPose? = nil) throws -> HandResult {
        var scene = start
        if let problem = request.problem { throw PolyCoreError.invalidOperation(problem) }
        guard let rig = scene.skeletons[request.skeletonID] else { throw PolyCoreError.invalidOperation("The armature is missing.") }
        var hands = try hands(of: rig, request.side)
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
        let shells = HandObstacle.shells(try request.gripID.map { try triangles(of: $0, in: scene) } ?? [])
        var pinches = [JointID: HandPinch]()
        if let grip = request.gripID, let first = hands.first {
            let size = simd_length(scene.worldMatrix(objectID: grip)[0]), seating = HandSeating(shells, unit: first.unit / max(size, 1e-9))
            for hand in hands { pinches[hand.hand] = try pinch(hand, on: grip, seating, request, targets, rig, scene) }
        }
        if let grip = request.gripID, request.movesWrist, let first = hands.first {
            // The hand that carries the thing goes first, because the thing moves with it. The other one follows.
            func carries(_ hand: HandBones) -> Bool { HandSeating.carrier(of: grip, BoneLink(skeletonID: rig.id, jointID: hand.hand), in: scene) != nil }
            hands = hands.filter(carries) + hands.filter { !carries($0) }
            let size = simd_length(scene.worldMatrix(objectID: grip)[0]), seating = HandSeating(shells, unit: first.unit / max(size, 1e-9))
            for hand in hands {
                let made = try seat(hand, on: grip, seating, pinches[hand.hand], request, targets, rig.id, scene, &notes)
                guard !made.isEmpty else { continue }
                commands += made
                scene = try DocumentReducer.apply(command: .batch(commands: made, label: "Close Hand"), to: scene, selection: SelectionState(), nextRevision: scene.revision).get().snapshot
            }
        }
        // On the hip means that the hand lies there, not only that the fingers look like it.
        let resting = request.gripID == nil && request.movesWrist && request.pose == .hip && request.toward == nil ? try HandResting(rig, in: scene) : nil
        if let resting {
            for hand in hands {
                let made = try lay(hand, resting, request, rig.id, scene, &notes)
                guard !made.isEmpty else { continue }
                commands += made
                scene = try DocumentReducer.apply(command: .batch(commands: made, label: "Pose Hand"), to: scene, selection: SelectionState(), nextRevision: scene.revision).get().snapshot
            }
            if request.clipID == nil, targets.count > 1 { notes.append("The hand rests on the hip in the still pose. Name an animation to rest it there as well.") }
        }
        for hand in hands {
            let rig = scene.skeletons[rig.id] ?? rig
            let side: HandRequest.Side = hand.isLeft ? .left : .right, link = BoneLink(skeletonID: rig.id, jointID: hand.hand, characterID: scene.character(of: rig.id))
            let fitted = request.gripID == nil && resting == nil ? hand : hand.measured(rig, in: scene)
            // A thing that a hand carries lies the same way in every frame, so most grips are worked out once.
            var known = [(place: simd_double4x4, pose: HandPose, touch: Int)](), felt: (obstacle: HandObstacle, place: simd_double4x4, pose: HandPose)?
            var lain: HandPose?
            func hipSurface(_ resting: HandResting, _ clip: ClipID?, _ tick: Int64) throws -> [HandObstacle.Triangle] {
                let shown = try BoneAttachmentMotion.Shown(scene, clipID: clip, tick: tick), bone = try shown.bone(link), rest = rig.restWorldMatrices()[hand.hand] ?? matrix_identity_double4x4
                guard abs(simd_determinant(bone)) > 1e-18, let spot = try resting.spot(for: hand, shown) else { return [] }
                let place = rest * bone.inverse * (rig.place(in: shown.plan.matrices) ?? matrix_identity_double4x4)
                return spot.surface.map { t in
                    let a = fitted.inward(place.transformPoint(t.0)), b = fitted.inward(place.transformPoint(t.1)), c = fitted.inward(place.transformPoint(t.2))
                    return fitted.isLeft ? (a, b, c) : (a, c, b)
                }
            }
            func onHip(_ obstacle: HandObstacle) -> (HandPose, Int) {
                guard !obstacle.isEmpty else { return (request.plain, 0) }
                let grip = HandGrip(fitted.model, opposes: false) { obstacle.distance($0) }, done = grip.closed(from: request.plain, last: lain)
                lain = done
                return (done, grip.touching(done))
            }
            // The gloved hand is thicker than the one that was measured for its place.
            let pinch = pinches[hand.hand].map { HandPinch(fitted.model, isBetween: $0.isBetween, thickness: $0.thickness, curl: request.curl, spread: request.spread) }
            let empty = pinch?.closed() ?? request.plain
            func pose(_ clip: ClipID?, _ tick: Int64) throws -> (HandPose, Int) {
                if let resting, clip == request.clipID {
                    return try onHip(HandObstacle(triangles: hipSurface(resting, clip, tick)))
                }
                guard let grip = request.gripID else { return (plainOverride ?? request.plain, 0) }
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
                    felt = (HandObstacle(shells: shells.map { $0.map { t in
                        let a = fitted.inward(place.transformPoint(t.0)), b = fitted.inward(place.transformPoint(t.1)), c = fitted.inward(place.transformPoint(t.2))
                        // The right hand sees everything mirrored, which would turn the thing inside out.
                        return fitted.isLeft ? (a, b, c) : (a, c, b)
                    } }), place, empty)
                }
                let obstacle = felt!.obstacle, back = felt!.place * place.inverse, isFirst = !isClose
                var found = (empty, 0)
                if !obstacle.isEmpty, let pinch {
                    let feel: @Sendable (SIMD3<Double>) -> Double = { p in isFirst ? obstacle.distance(p) : obstacle.distance(fitted.inward(back.transformPoint(fitted.outward(p)))) }
                    let done = pinch.closed(last: isFirst || felt!.pose == empty ? nil : felt!.pose, distance: feel), touch = pinch.touching(done, feel)
                    if touch > 0 { found = (done, touch); felt!.pose = done }
                } else if !obstacle.isEmpty {
                    let start = request.pose == .relaxed || request.pose == .rest ? HandPose.Ready.hold.pose.adjusted(curl: request.curl, spread: request.spread, thumb: request.thumb) : request.plain
                    let closed = HandGrip(fitted.model, distance: { p in isFirst ? obstacle.distance(p) : obstacle.distance(fitted.inward(back.transformPoint(fitted.outward(p)))) })
                    var done = closed.closed(from: start, last: isFirst || felt!.pose == request.plain ? nil : felt!.pose)
                    let touch = closed.touching(done)
                    if let carriedMesh, touch > 0 {
                        done = try settleGlove(done, hand: fitted, rig: rig, scene: scene, mesh: carriedMesh, place: place)
                    }
                    if touch > 0 { found = (done, touch); felt!.pose = done }
                }
                known.append((place, found.0, found.1))
                return found
            }
            for target in targets {
                if let id = target, let clip = scene.clips[id] {
                    var keys = [(frame: Int, pose: HandPose)]()
                    if let frame = request.frame {
                        let (now, touch) = try pose(id, clip.tick(atFrame: frame))
                        touching[side] = max(touching[side] ?? 0, touch)
                        keys = [(frame, now)]
                    } else {
                        let last = request.gripID == nil && resting == nil ? clip.startFrame : max(clip.startFrame, clip.endFrame)
                        // Eight or more times a second is enough: between its keys a hand turns evenly along with the thing.
                        let step = max(1, clip.fps / 10)
                        let frames = Array(stride(from: clip.startFrame, to: last, by: step)) + [last]
                        if let resting, id == request.clipID, frames.count > 1 {
                            // Each distance field is independent. Only the fingers depend on the
                            // preceding frame, so close them in order. Bound storage even for long clips.
                            for start in stride(from: 0, to: frames.count, by: 4) {
                                try Task.checkCancellation()
                                let batch = frames[start..<min(start + 4, frames.count)]
                                let surfaces = try batch.map { try hipSurface(resting, id, clip.tick(atFrame: $0)) }
                                let fields = Mutex([HandObstacle?](repeating: nil, count: batch.count))
                                DispatchQueue.concurrentPerform(iterations: batch.count) { i in
                                    let field = HandObstacle(triangles: surfaces[i])
                                    fields.withLock { $0[i] = field }
                                }
                                let ordered = fields.withLock { $0 }
                                for (frame, field) in zip(batch, ordered) {
                                    let (now, touch) = onHip(field!)
                                    touching[side] = max(touching[side] ?? 0, touch)
                                    keys.append((frame, now))
                                }
                            }
                        } else {
                            for frame in frames {
                                let (now, touch) = try pose(id, clip.tick(atFrame: frame))
                                touching[side] = max(touching[side] ?? 0, touch)
                                keys.append((frame, now))
                            }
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

    /// Things up to this thick are held between the fingertips unless somebody chooses otherwise, in meters.
    static let thin = 0.011

    /// The fingertips for something thin, or nil for a hand that closes all around.
    private static func pinch(_ hand: HandBones, on grip: ObjectID, _ seating: HandSeating, _ request: HandRequest, _ targets: [ClipID?], _ rig: SkeletonResource, _ scene: DocumentSnapshot) throws -> HandPinch? {
        guard request.grasp != .around else { return nil }
        let clip = request.clipID.flatMap { scene.clips[$0] }, shown = try BoneAttachmentMotion.Shown(scene, clipID: clip?.id, tick: clip.map { $0.tick(atFrame: request.frame ?? $0.startFrame) } ?? 0)
        let bone = try shown.bone(BoneLink(skeletonID: rig.id, jointID: hand.hand, characterID: scene.character(of: rig.id))), rest = rig.restWorldMatrices()[hand.hand] ?? matrix_identity_double4x4
        guard abs(simd_determinant(bone)) > 1e-18 else { return nil }
        let into = HandSeating.frame(hand).inverse * rest * bone.inverse * (try shown.world(grip)), size = hand.model.look.size
        // A handle has to be thin all along the palm. Somebody who asks for the fingertips means the part that is closest, such as the handle of a cup.
        guard let thick = seating.thickness({ into.transformPoint($0) }, size: size, around: request.grasp == .auto ? 2.4 : 0.7), request.grasp != .auto || thick * hand.unit < thin else { return nil }
        return HandPinch(hand.model, isBetween: request.grasp == .between, thickness: thick, curl: request.curl, spread: request.spread)
    }

    /// The initial grip solves for round finger segments. A glove's seams and
    /// shared knuckle vertices need a final fit against the actual handle.
    /// Both the hand and prop stay in the wrist's rest space throughout a carry.
    private static func settleGlove(_ pose: HandPose, hand: HandBones, rig: SkeletonResource,
                                    scene: DocumentSnapshot, mesh: MeshHandle, place: simd_double4x4) throws -> HandPose {
        guard let glove = scene.objectOrder.compactMap({ scene.objects[$0] }).first(where: {
            $0.garment?.kind == .gloves && ($0.garment?.sleeves ?? 0) > 0.95 &&
            $0.kind.meshData?.skinBinding?.skeletonID == rig.id
        }), let data = glove.kind.meshData, let binding = data.skinBinding, !binding.useDualQuaternion,
              let leather = scene.meshes[data.meshID] else { return pose }
        let digit = Dictionary(uniqueKeysWithValues: hand.digits.enumerated().flatMap { f, row in row.map { ($0, f) } })
        let world = scene.matrix(of: glove.id, asSeenBy: rig)
        let surface = try mesh.makeSurfaceIndex(targetToSource: place).get()
        var samples = [(Int, SIMD3<Double>, VertexSkinInfluence)]()
        for vertex in leather.vertices {
            guard let pull = binding.vertexWeights[vertex.id],
                  let strongest = (0..<4).max(by: { pull.weights[$0] < pull.weights[$1] }) else { continue }
            let index = Int(pull.jointIndices[strongest])
            guard rig.joints.indices.contains(index), let finger = digit[rig.joints[index].id] else { continue }
            samples.append((finger, world.transformPoint(SIMD3(pgVec3d: vertex.position)), pull))
        }
        let order = try rig.jointOrder()
        func distances(_ test: HandPose) -> [Double] {
            let locals = hand.locals(test, in: rig)
            var joints = [JointID: simd_double4x4]()
            var skin = [simd_double4x4](repeating: matrix_identity_double4x4, count: rig.joints.count)
            for i in order {
                let joint = rig.joints[i]
                let parent = joint.parentJointID.flatMap { joints[$0] } ?? matrix_identity_double4x4
                let matrix = parent * (locals[joint.id] ?? joint.restLocalTransform).matrix
                joints[joint.id] = matrix
                skin[i] = matrix * joint.inverseBindMatrix
            }
            var minimum = [Double](repeating: 1, count: 5)
            for (finger, point, pull) in samples {
                let q = SkinningEvaluator.applyLBS(point: point, influence: pull, skinMatrices: skin)
                if let hit = surface.nearest(to: q, maxDistance: hand.unit * 0.18) {
                    let d = simd_dot(q - hit.point, hit.normal) < 0 ? -hit.distance : hit.distance
                    minimum[finger] = min(minimum[finger], d / hand.unit)
                }
            }
            return minimum
        }
        func angles(_ p: HandPose, _ i: Int) -> SIMD4<Double> { i == 0 ? p.thumb : p.fingers[i-1] }
        func set(_ p: inout HandPose, _ i: Int, _ value: SIMD4<Double>) {
            if i == 0 { p.thumb = value } else { p.fingers[i-1] = value }
        }
        // Leave roughly half a millimeter at adult hand scale for the edges
        // between samples. Probe the four angle derivatives for all digits at
        // once, then recheck the combined pose because vertices share bones.
        let target = 0.014
        var result = pose, current = distances(pose)
        let initial = current
        for _ in 0..<6 {
            try Task.checkCancellation()
            if current.allSatisfy({ $0 >= target - 0.002 }) { break }
            var gradients = [SIMD4<Double>](repeating: .zero, count: 5)
            for k in 0..<4 {
                var test = result
                for i in 0..<5 {
                    var v = angles(result, i)
                    v[k] -= 0.25
                    set(&test, i, v)
                }
                let d = distances(test)
                for i in 0..<5 { gradients[i][k] = (current[i] - d[i]) / 0.25 }
            }
            var trial = result
            for i in 0..<5 where current[i] < target {
                let g = gradients[i]
                let delta = g * min(5 / max(simd_length(g), 1e-6), (target - current[i]) / max(1e-8, simd_length_squared(g)))
                let next = angles(result, i) + delta
                if simd_length(next - angles(pose, i)) <= 15 { set(&trial, i, next) }
            }
            let d = distances(trial)
            for i in 0..<5 where d[i] <= current[i] || d[i] > 2 * target { set(&trial, i, angles(result, i)) }
            guard trial != result else { break }
            let combined = distances(trial)
            guard (combined.min() ?? 0) >= (current.min() ?? 0) else { break }
            result = trial
            current = combined
        }
        // The capsule estimate can report a gap even when the actual
        // glove is touching. Keep each digit that was already in reach.
        for i in 0..<5 where current[i] > max(initial[i], 2 * target) { return pose }
        return result
    }

    /// Brings one palm and the thing together in the still pose and in each clip.
    private static func seat(_ hand: HandBones, on grip: ObjectID, _ seating: HandSeating, _ pinch: HandPinch?, _ request: HandRequest, _ targets: [ClipID?], _ rigID: SkeletonID,
                             _ scene: DocumentSnapshot, _ notes: inout [String]) throws -> [DocumentCommand] {
        guard let rig = scene.skeletons[rigID] else { return [] }
        let link = BoneLink(skeletonID: rigID, jointID: hand.hand, characterID: scene.character(of: rigID)), rest = rig.restWorldMatrices()[hand.hand] ?? matrix_identity_double4x4
        let size = hand.model.look.size, frame = HandSeating.frame(hand), carried = HandSeating.carrier(of: grip, link, in: scene)
        // A thing in the hand, or one that was named for this clip, may be further off than one that the hand only happens to pass.
        let near = carried != nil || request.clipID != nil ? 8.0 : 3.0
        func settling(_ shown: BoneAttachmentMotion.Shown) throws -> simd_double4x4? {
            let bone = try shown.bone(link)
            guard abs(simd_determinant(bone)) > 1e-18 else { return nil }
            let into = frame.inverse * rest * bone.inverse * (try shown.world(grip))
            let settled = pinch.map { seating.settling({ into.transformPoint($0) }, into: $0, size: size, near: near) } ?? seating.settling({ into.transformPoint($0) }, size: size, near: near)
            return settled.map { rest.inverse * frame * $0 * frame.inverse * rest }
        }
        if let carried, case .attachToBone(var hold) = carried.constraint.kind {
            let clip = request.clipID, shown = try BoneAttachmentMotion.Shown(scene, clipID: clip, tick: clip.flatMap { scene.clips[$0] }.map { $0.tick(atFrame: request.frame ?? $0.startFrame) } ?? 0)
            guard let move = try settling(shown), let object = scene.objects[carried.object] else { return [] }
            hold.offset = try ChildOfInverse(affine: move * hold.offset.matrix)
            var placement = BoneAttachmentChange.Placement(object)
            for i in placement.constraints.indices where placement.constraints[i].id == carried.constraint.id { placement.constraints[i].kind = .attachToBone(hold) }
            let settled = DocumentCommand.changeAttachments(BoneAttachmentChange(label: "Close Hand", placements: [placement], in: scene))
            // Whoever posed the thing chose its direction. So the hand turns to the thing, and the thing only slides into the palm.
            let turn = SkinningEvaluator.extractRotation(move).inverse, degrees = turn.angularDistanceRadians(to: .identity) * 180 / .pi, name = scene.objects[grip]?.name ?? "the object", side = hand.isLeft ? "left" : "right"
            guard degrees > 0.5 else { return [settled] }
            guard degrees <= Self.widestTurn else {
                notes.append("“\(name)” lay across the \(side) hand, so it turned by \(Int(degrees.rounded()))° to fit the palm. With wrist off it keeps its direction, and only the fingers move.")
                return [settled]
            }
            if degrees > 3 { notes.append("The \(side) hand turned by \(Int(degrees.rounded()))° to lie on “\(name)”, which kept its direction.") }
            return [settled] + turning(hand.hand, by: turn, rig, scene)
        }
        var commands = [DocumentCommand](), away = 0.0
        func pose(_ clip: ClipID?, _ tick: Int64, _ always: Bool) throws -> PoseChange? {
            let shown = try BoneAttachmentMotion.Shown(scene, clipID: clip, tick: tick), move = try settling(shown)
            guard move != nil || always else { return nil }
            let found = try HandSeating.reach(hand.hand, rig, shown) { $0 * (move ?? matrix_identity_double4x4).inverse }
            away = max(away, found.left)
            var change = found.change
            // A frame in which nothing has to change still says where the hand is.
            if change.bones[hand.hand] == nil { change.bones[hand.hand] = PoseDrag.locals(of: rig, pose: shown.pose)[hand.hand] }
            return change
        }
        try move(hand, request, targets, rig, scene, &commands, isNear: { id, frames in
            guard let clip = scene.clips[id] else { return false }
            return try frames.contains { try settling(.init(scene, clipID: id, tick: clip.tick(atFrame: $0))) != nil }
        }, pose)
        if away > hand.unit * 0.25 {
            notes.append("The \(hand.isLeft ? "left" : "right") arm is too short to lay its palm on “\(scene.objects[grip]?.name ?? "the object")” everywhere: up to \(Int((away * 100).rounded(.up))) cm are missing.")
        }
        return commands
    }

    /// Lays one hand on the side of the figure's own waist, in the still pose or all through one clip.
    private static func lay(_ hand: HandBones, _ resting: HandResting, _ request: HandRequest, _ rigID: SkeletonID, _ scene: DocumentSnapshot, _ notes: inout [String]) throws -> [DocumentCommand] {
        guard let rig = scene.skeletons[rigID] else { return [] }
        let rest = rig.restWorldMatrices()[hand.hand] ?? matrix_identity_double4x4, frame = HandSeating.frame(hand)
        var commands = [DocumentCommand](), away = 0.0
        try move(hand, request, [request.clipID], rig, scene, &commands, isNear: { _, _ in true }) { clip, tick, _ in
            let shown = try BoneAttachmentMotion.Shown(scene, clipID: clip, tick: tick)
            guard let spot = try resting.spot(for: hand, shown) else { throw PolyCoreError.invalidOperation("“\(rig.name)” has no side of the waist for a hand to rest on. With wrist off, only the fingers take the pose.") }
            let far = spot.hand.columns.3
            // The aim of an elbow gets keys, so it needs a clip.
            let elbow = clip == nil ? nil : SIMD3(far.x, far.y, far.z) + spot.elbow * hand.unit * 60
            let found = try HandSeating.reach(hand.hand, rig, shown, elbow: elbow) { _ in spot.hand * frame.inverse * rest }
            away = max(away, found.left)
            var change = found.change
            if change.bones[hand.hand] == nil { change.bones[hand.hand] = PoseDrag.locals(of: rig, pose: shown.pose)[hand.hand] }
            return change
        }
        if away > hand.unit * 0.25 { notes.append("The \(hand.isLeft ? "left" : "right") arm is too short to rest its hand on the hip: up to \(Int((away * 100).rounded(.up))) cm are missing.") }
        return commands
    }

    /// Poses an arm in the still pose, or with keys in clips. `pose` gives the pose of one moment.
    private static func move(_ hand: HandBones, _ request: HandRequest, _ targets: [ClipID?], _ rig: SkeletonResource, _ scene: DocumentSnapshot, _ commands: inout [DocumentCommand],
                             isNear: (ClipID, [Int]) throws -> Bool, _ pose: (_ clip: ClipID?, _ tick: Int64, _ always: Bool) throws -> PoseChange?) throws {
        let rigID = rig.id
        for target in targets {
            if let id = target, let clip = scene.clips[id] {
                let frames = request.frame.map { [$0] } ?? Array(stride(from: clip.startFrame, to: max(clip.startFrame, clip.endFrame), by: max(1, clip.fps / 10))) + [max(clip.startFrame, clip.endFrame)]
                guard try isNear(id, frames) else { continue }
                var keys = [(frame: Int, change: PoseChange)]()
                for frame in frames { if let change = try pose(id, clip.tick(atFrame: frame), true) { keys.append((frame, change)) } }
                // Every key says the same things.
                let bones = Set(keys.flatMap(\.change.bones.keys)), goals = Set(keys.flatMap(\.change.goals.keys)), label = request.gripID == nil ? "Pose Hand" : "Close Hand"
                for i in keys.indices {
                    let shown = try BoneAttachmentMotion.Shown(scene, clipID: id, tick: clip.tick(atFrame: keys[i].frame)), own = rig.place(in: shown.plan.matrices)?.inverse
                    let locals = PoseDrag.locals(of: rig, pose: shown.pose)
                    for bone in bones where keys[i].change.bones[bone] == nil { keys[i].change.bones[bone] = locals[bone] }
                    for goal in rig.ikConstraints where goals.contains(goal.id) && keys[i].change.goals[goal.id] == nil {
                        let there = goal.targetObjectID.flatMap { shown.plan.matrices[$0] }?.transformPoint(.zero)
                        keys[i].change.goals[goal.id] = there.map { own?.transformPoint($0) ?? $0 } ?? goal.targetWorldPosition
                    }
                }
                let loop = request.frame == nil ? clip.terminalKeyFrame.flatMap { $0 > keys[keys.count - 1].frame ? $0 : nil } : nil
                commands.append(try scene.poseKeysCommand(PoseKeys(poses: HandSeating.thinned(keys, unit: hand.unit), isSmooth: false, loopFrame: loop), skeletonID: rigID, clip: clip, label: label))
            } else if let change = try pose(nil, 0, false) {
                let shown = try BoneAttachmentMotion.Shown(scene, clipID: nil, tick: 0)
                do { commands.append(try scene.poseCommand(change, skeletonID: rigID, objects: shown.plan.matrices, label: request.gripID == nil ? "Pose Hand" : "Close Hand")) } catch is PoseUnchanged {}
            }
        }
    }

    /// A wrist can follow a thing that lies this far from the way a palm holds it, in degrees.
    static let widestTurn = 50.0

    /// Turns a bone by the same amount in the still pose and at each of its keys. The way between two keys turns along, so no motion changes.
    private static func turning(_ bone: JointID, by turn: Quatd, _ rig: SkeletonResource, _ scene: DocumentSnapshot) -> [DocumentCommand] {
        var commands = [DocumentCommand]()
        if var local = rig.poseOverrides[bone] ?? rig.joints.first(where: { $0.id == bone })?.restLocalTransform {
            local.rotation = (local.rotation * turn).normalized() ?? local.rotation
            commands.append(.poseJoint(skeletonID: rig.id, jointID: bone, transform: local))
        }
        for clip in scene.clips.values.sorted(by: { $0.id < $1.id }) {
            for track in clip.tracks where track.target == .jointRotation(rig.id, bone) {
                for var key in track.keyframes {
                    guard case .quat(let old) = key.value else { continue }
                    key.value = .quat(((old * turn).normalized() ?? old))
                    commands.append(.insertKeyframe(clipID: clip.id, target: track.target, keyframe: key, replaceExisting: true))
                }
            }
        }
        return commands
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
