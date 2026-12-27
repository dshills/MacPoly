import XCTest
import simd
import PolyStorage
@testable import PolyCore
@testable import PolyEvaluation

final class HeelHeightTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }

    /// The lowest point of the feet, or of what is worn on them, in each pose, and where the wrists are from the hips, as the app shows the clip.
    private func look(_ scene: DocumentSnapshot, _ id: ObjectID, _ clip: ClipID) throws -> (soles: [Double], wrists: [SIMD3<Double>]) {
        let data = try XCTUnwrap(scene.objects[id]?.kind.meshData), skin = try XCTUnwrap(data.skinBinding), rig = try XCTUnwrap(scene.skeletons[skin.skeletonID]), mesh = try XCTUnwrap(scene.meshes[data.meshID])
        let motion = try SkeletonMotion(XCTUnwrap(scene.clips[clip]), of: rig.id, in: scene, loops: false), seen = scene.matrix(of: id, asSeenBy: rig)
        let feet = Set(rig.joints.indices.filter { rig.joints[$0].name.hasPrefix("Foot") || rig.joints[$0].name.hasPrefix("Toes") })
        let points = mesh.vertices.compactMap { vertex -> (SIMD3<Double>, VertexSkinInfluence)? in
            guard let pull = skin.vertexWeights[vertex.id], (0..<4).contains(where: { pull.weights[$0] > 0.3 && feet.contains(Int(pull.jointIndices[$0])) }) else { return nil }
            return (seen.transformPoint(SIMD3(pgVec3d: vertex.position)), pull)
        }
        func bone(_ name: String) throws -> Int { try XCTUnwrap(rig.joints.firstIndex { $0.name == name }) }
        let hips = try bone("Hips"), hands = try [bone("Hand.L"), bone("Hand.R")]
        let soles = try motion.poses.map { pose in
            let moved = rig.joints.indices.map { Transform(translation: pose.places[$0], rotation: pose.turns[$0]).matrix * rig.joints[$0].inverseBindMatrix }
            return try XCTUnwrap(points.map { p, pull in (0..<4).reduce(0.0) { $0 + (pull.weights[$1] > 0 ? Double(pull.weights[$1]) * moved[Int(pull.jointIndices[$1])].transformPoint(p).y : 0) } }.min())
        }
        return (soles, motion.poses.flatMap { pose in hands.map { pose.places[$0] - pose.places[hips] } })
    }

    /// A walk that a figure has already, and one that it gets from another, both stand on the heels.
    func testAWalkStaysOnTheFloorOnHeels() throws {
        let id = ObjectID(), body = CharacterBody(.hero), empty = DocumentSnapshot.makeEmpty()
        let flat = try run(empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [.walk])).command, empty)
        let high = try run(flat.dressCommand([Garment(.boots, boot: .heeled)], on: id).command, flat), walk = try XCTUnwrap(flat.clips.keys.first), limit = body.height * 0.003
        XCTAssertGreaterThan(try high.heelHeight(of: id).height, body.height * 0.01)
        let boots = try XCTUnwrap(high.garments(on: id).first)
        let before = try look(flat, id, walk), after = try look(high, boots, walk)
        for (a, b) in zip(before.soles, after.soles) { XCTAssertEqual(a, b, accuracy: limit) }
        for (a, b) in zip(before.wrists, after.wrists) { XCTAssertLessThan(simd_distance(a, b), limit) }

        let giver = ObjectID(), both = try run(high.characterCommand(CharacterBody(.stocky), name: "Giver", objectID: giver, at: [3, 0, 0], moves: .init(moves: [.walk])).command, high)
        let source = try XCTUnwrap(both.objects[giver]?.kind.meshData?.skinBinding?.skeletonID), target = try XCTUnwrap(both.objects[id]?.kind.meshData?.skinBinding?.skeletonID)
        let clip = try XCTUnwrap(both.clips.values.first { $0.name == "Giver Walk" })
        let taken = try both.bringMove(SkeletonMotion(clip, of: source, in: both), to: target, name: "Taken")
        XCTAssertEqual(taken.findings.map(\.message), [])
        let done = try run(taken.command, both)
        for sole in try look(done, id, XCTUnwrap(done.clips.values.first { $0.name == "Taken" }).id).soles { XCTAssertEqual(sole, 0, accuracy: limit) }
    }

    /// While a foot is on the ground, a heeled boot neither sinks in nor drags: not while it rolls over the heel, not flat, and not over the ball.
    /// Measured in every frame of a walk from before the boots, and of one that is made on heels.
    func testHeeledBootsRollOverTheGround() throws {
        let bodies = [CharacterBody(.hero), CharacterBody(.hero, detail: .medium), CharacterBody(.tall, detail: .medium), CharacterBody(.small, detail: .medium), CharacterBody(.stocky), CharacterBody(.realistic, detail: .medium)]
        for body in bodies {
            let id = ObjectID(), empty = DocumentSnapshot.makeEmpty(), limit = body.height * 0.001
            let bare = try run(empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [.walk])).command, empty), early = try XCTUnwrap(bare.clips.keys.first)
            let flat = try HumanBones(XCTUnwrap(bare.skeletons.values.first)), pace = try flat.motion(.walk, size: BodyMeasure(flat, in: bare)).speed
            let made = try bare.dressCommand([Garment(.boots, boot: .heeled)], on: id)
            var scene = try run(made.command, bare)
            let rig = try XCTUnwrap(scene.skeletons.values.first), human = try HumanBones(rig), size = BodyMeasure(human, in: scene), walk = try human.motion(.walk, size: size)
            let clip = AnimationClip(name: "Walk", fps: walk.fps, startFrame: 0, endFrame: 0)
            scene = try run(scene.poseKeysCommand(PoseKeys(poses: walk.poses, isSmooth: true, loopFrame: walk.frames), skeletonID: rig.id, clip: clip, label: "Walk"), scene)
            let boots = made.pieces[0].id, data = try XCTUnwrap(scene.objects[boots]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[data.meshID]), pulls = try XCTUnwrap(data.skinBinding).vertexWeights
            let world = scene.matrix(of: boots, asSeenBy: rig)
            for (move, speed, side, start) in [(early, pace, 1.0, 0.0), (early, pace, -1.0, 0.5), (clip.id, walk.speed, 1.0, 0.0), (clip.id, walk.speed, -1.0, 0.5)] {
                let motion = try SkeletonMotion(XCTUnwrap(scene.clips[move]), of: rig.id, in: scene, loops: false), frames = walk.frames, step = speed / Double(walk.fps)
                XCTAssertGreaterThanOrEqual(motion.poses.count, frames)
                let sole = try mesh.vertices.map { (place: world.transformPoint(SIMD3(pgVec3d: $0.position)), pull: try XCTUnwrap(pulls[$0.id])) }.filter { $0.place.x * side > 0 && $0.place.y < size.floor + body.height * 0.02 }
                func places(_ frame: Int) -> [SIMD3<Double>] {
                    let pose = motion.poses[(frame + Int(start * Double(frames))) % frames], moved = rig.joints.indices.map { Transform(translation: pose.places[$0], rotation: pose.turns[$0]).matrix * rig.joints[$0].inverseBindMatrix }
                    return sole.map { point in point.pull.shares.reduce(SIMD3<Double>.zero) { $0 + moved[Int($1.bone)].transformPoint(point.place) * Double($1.share) } }
                }
                // From where the heel lands to where the toes leave, at 0.6 of the loop.
                let seen = (0...Int(0.6 * Double(frames))).map(places)
                for (phase, from, to) in [("heel", 0.0, 0.10), ("flat", 0.10, 0.34), ("ball", 0.34, 0.60)] {
                    let name = "\(body.height) m \(body.detail) \(move == early ? "early" : "late") \(side) \(phase)", span = seen.indices.filter { (from...to).contains(Double($0) / Double(frames)) }
                    for frame in span {
                        let low = try XCTUnwrap(seen[frame].map(\.y).min()) - size.floor
                        XCTAssertGreaterThan(low, -limit, "\(name) \(frame) sinks")
                        // The square heel of a simple figure lands a little early.
                        XCTAssertLessThan(low, limit * 2, "\(name) \(frame) floats")
                    }
                    // Each place on the sole passes back with the ground for as long as it touches.
                    var most = 0.0
                    for i in sole.indices {
                        var slip = 0.0
                        for (a, b) in zip(span, span.dropFirst()) {
                            guard seen[a][i].y < size.floor + limit * 0.3, seen[b][i].y < size.floor + limit * 0.3 else { slip = 0; continue }
                            slip += seen[b][i].z - seen[a][i].z + step
                            most = max(most, abs(slip))
                        }
                    }
                    XCTAssertLessThan(most, limit, name)
                }
            }
        }
    }

    /// Moves from before the boots stay on the ground in every way of rolling, hands and hips stay, and all bones come back when the boots come off,
    /// also for boots from before the block of the heel counted. Saving and undoing lose nothing.
    func testMovesComeBackWhenTheBootsComeOff() throws {
        for body in [CharacterBody(.stocky), CharacterBody(.realistic, detail: .medium)] {
            let id = ObjectID(), empty = DocumentSnapshot.makeEmpty(), u = body.height
            let bare = try run(empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [.walk, .run, .jump, .idle])).command, empty), rigID = try XCTUnwrap(bare.skeletons.keys.first)
            func poses(_ scene: DocumentSnapshot, _ clip: ClipID) throws -> [SkeletonMotion.Pose] { try SkeletonMotion(XCTUnwrap(scene.clips[clip]), of: rigID, in: scene, loops: false).poses }
            func expectSame(_ a: DocumentSnapshot, _ b: DocumentSnapshot, _ limit: Double, _ name: String) throws {
                for clip in a.clips.values {
                    let first = try poses(a, clip.id), second = try poses(b, clip.id)
                    XCTAssertEqual(first.count, second.count)
                    var far = 0.0, turned = 0.0
                    for (one, other) in zip(first, second) {
                        for i in one.places.indices {
                            far = max(far, simd_distance(one.places[i], other.places[i]))
                            turned = max(turned, one.turns[i].angularDistanceRadians(to: other.turns[i]))
                        }
                    }
                    XCTAssertLessThan(far, u * limit, "\(body.height) \(clip.name) \(name)")
                    XCTAssertLessThan(turned, limit * 10, "\(body.height) \(clip.name) \(name)")
                }
            }
            let history = TransactionHistory(initialSnapshot: bare)
            XCTAssertTrue(try history.commit(command: bare.dressCommand([Garment(.boots, boot: .heeled)], on: id).command).isCommitted)
            let high = history.currentSnapshot, boots = try XCTUnwrap(high.garments(on: id).first)
            for clip in bare.clips.values {
                let before = try look(bare, id, clip.id), after = try look(high, boots, clip.id)
                // In the air the cap of a boot, longer than the toes in it, comes this close to the ground, also in a walk that is made on heels.
                XCTAssertGreaterThan(try XCTUnwrap(after.soles.min()), -u * 0.002, "\(body.height) \(clip.name)")
                for (a, b) in zip(before.wrists, after.wrists) { XCTAssertLessThan(simd_distance(a, b), u * 1e-5, clip.name) }
            }
            try expectSame(bare, run(high.dressCommand([Garment(.boots)], on: id).command, high), 2e-4, "off")

            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
            defer { try? FileManager.default.removeItem(at: url) }
            _ = try PackageWriter().write(snapshot: high, to: url)
            let opened = try PackageReader().read(at: url).snapshot
            XCTAssertEqual(opened.semanticHash(), high.semanticHash())
            try expectSame(bare, run(opened.dressCommand([Garment(.boots)], on: id).command, opened), 2e-4, "opened and off")
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), bare.semanticHash())

            // Earlier boots only kept the skin on the ground, as raising a bare heel still does.
            let raised = try run(bare.heelHeightCommand(high.heelHeight(of: id).height, on: id), bare), older = try run(raised.dressCommand([Garment(.boots, boot: .heeled)], on: id).command, raised)
            XCTAssertLessThan(try XCTUnwrap(bare.clips.keys.map { try look(older, XCTUnwrap(older.garments(on: id).first), $0).soles.min()! }.min()), -u * 0.01)
            let off = try run(older.dressCommand([Garment(.boots)], on: id).command, older)
            try expectSame(bare, off, 0.003, "older boots off")
            let again = try run(off.dressCommand([Garment(.boots, boot: .heeled)], on: id).command, off)
            for clip in bare.clips.keys { XCTAssertGreaterThan(try XCTUnwrap(look(again, XCTUnwrap(again.garments(on: id).first), clip).soles.min()), -u * 0.002) }
        }
    }

    /// Each move comes back by itself, whichever others are left in the project: for boots from before the block of the heel counted and for those from now,
    /// from memory and from disk, on the frames and between them. A move without keys for the legs has nothing to tell by, and comes back too.
    func testEachMoveComesBackWhateverElseIsThere() throws {
        for body in [CharacterBody(.hero), CharacterBody(.tall)] {
            let id = ObjectID(), empty = DocumentSnapshot.makeEmpty(), u = body.height
            var bare = try run(empty.characterCommand(body, name: "Hero", objectID: id, expressions: false, blinks: false, moves: .init(moves: [.walk, .jump, .idle, .frontFlip])).command, empty)
            let rigID = try XCTUnwrap(bare.skeletons.keys.first), human = try HumanBones(XCTUnwrap(bare.skeletons[rigID]))
            func named(_ name: String) throws -> AnimationClip { try XCTUnwrap(bare.clips.values.first { $0.name.hasSuffix(name) }) }
            let walk = try named("Walk").id, jump = try named("Jump").id, idle = try named("Idle").id, flip = try named("Front Flip").id
            // A jump that only its goals lead.
            var led = AnimationClip(name: "Led", fps: 30, startFrame: 0, endFrame: try named("Jump").endFrame)
            let bones = Set([human.left, human.right].flatMap { [TrackTarget.jointRotation(rigID, $0.thigh), .jointRotation(rigID, $0.shin)] })
            led.tracks = try named("Jump").tracks.filter { !bones.contains($0.target) }.map { AnimationTrack(target: $0.target, keyframes: $0.keyframes) }
            bare = try run(.createClip(clip: led), bare)

            /// Twice the frames, so also between the keys.
            func poses(_ scene: DocumentSnapshot, _ id: ClipID) throws -> [SkeletonMotion.Pose] {
                var clip = try XCTUnwrap(scene.clips[id])
                clip.fps *= 2
                clip.startFrame *= 2
                clip.endFrame *= 2
                clip.terminalKeyFrame = nil
                return try SkeletonMotion(clip, of: rigID, in: scene, loops: false).poses
            }
            func undressed(_ scene: DocumentSnapshot) throws -> DocumentSnapshot { try run(scene.dressCommand([Garment(.boots)], on: id).command, scene) }
            func reopened(_ scene: DocumentSnapshot) throws -> DocumentSnapshot {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
                defer { try? FileManager.default.removeItem(at: url) }
                _ = try PackageWriter().write(snapshot: scene, to: url)
                return try PackageReader().read(at: url).snapshot
            }
            let now = try run(bare.dressCommand([Garment(.boots, boot: .heeled)], on: id).command, bare)
            // Earlier boots only kept the skin on the ground, as raising a bare heel still does. Lowering it is their way back.
            let raised = try run(bare.heelHeightCommand(now.heelHeight(of: id).height, on: id), bare), older = try run(raised.dressCommand([Garment(.boots, boot: .heeled)], on: id).command, raised)
            let olderBare = try run(older.heelHeightCommand(0, on: id), older)
            for (age, dressed, right, limit) in [("now", now, bare, 6e-4), ("older", older, olderBare, 1e-5)] {
                let wanted = try Dictionary(uniqueKeysWithValues: right.clips.keys.map { ($0, try poses(right, $0)) })
                for kept in [[jump], [idle], [walk], [flip], [led.id], [jump, idle], [walk, jump, idle, flip, led.id]] {
                    for late in kept == [jump] || kept.count > 2 ? [false, true] : [false] {
                        var scene = dressed
                        for clip in bare.clips.keys where !kept.contains(clip) { scene = try run(.deleteClip(clipID: clip), scene) }
                        if late {
                            // A walk that is made on the heels says nothing about the others.
                            let high = try HumanBones(XCTUnwrap(scene.skeletons[rigID])), motion = try high.motion(.walk, size: BodyMeasure(high, in: scene))
                            scene = try run(scene.poseKeysCommand(PoseKeys(poses: motion.poses, isSmooth: true, loopFrame: motion.frames), skeletonID: rigID, clip: AnimationClip(name: "Late", fps: motion.fps, startFrame: 0, endFrame: 0), label: "Late"), scene)
                        }
                        for (place, off) in [("memory", try undressed(scene))] + (kept == [jump] || late ? [("disk", try undressed(reopened(scene)))] : []) {
                            for clip in kept {
                                var far = 0.0, turned = 0.0
                                let all = try poses(off, clip)
                                XCTAssertEqual(all.count, wanted[clip]?.count)
                                for (one, other) in zip(all, wanted[clip] ?? []) {
                                    for i in one.places.indices {
                                        far = max(far, simd_distance(one.places[i], other.places[i]))
                                        turned = max(turned, one.turns[i].angularDistanceRadians(to: other.turns[i]))
                                    }
                                }
                                let name = "\(u) m, \(age), \(bare.clips[clip]?.name ?? "") of \(kept.count)\(late ? " and a late walk" : ""), \(place)"
                                XCTAssertLessThan(far, u * (clip == led.id ? max(limit, 1e-3) : limit), name)
                                XCTAssertLessThan(turned, limit * 10, name)
                            }
                        }
                    }
                }
            }
        }
    }

    /// A walk, changed before the boots go on. `poses` also looks between the frames.
    private struct Walk {
        let id = ObjectID(), bare: DocumentSnapshot, clip: ClipID, rig: SkeletonResource, sides: [HumanBones.Side], goals: [ObjectID]
        init() throws {
            let empty = DocumentSnapshot.makeEmpty()
            bare = try DocumentReducer.apply(command: empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: id, expressions: false, blinks: false, moves: .init(moves: [.walk])).command, to: empty, selection: .init()).get().snapshot
            clip = try XCTUnwrap(bare.clips.keys.first)
            rig = try XCTUnwrap(bare.skeletons.values.first)
            let human = try HumanBones(rig), all = rig.ikConstraints
            sides = [human.left, human.right]
            goals = try sides.map { side in try XCTUnwrap(all.first { $0.endEffectorJointID == side.foot }?.targetObjectID) }
        }
        func changed(_ change: (inout AnimationClip) -> Void) -> DocumentSnapshot { var scene = bare; change(&scene.clips[clip]!); return scene }
        func isLeg(_ target: TrackTarget) -> Bool { if case .jointRotation(_, let bone) = target { sides.contains { [$0.thigh, $0.shin, $0.foot, $0.toes!].contains(bone) } } else { false } }
        func isGoal(_ target: TrackTarget) -> Bool { if case .objectTranslation(let id) = target { goals.contains(id) } else { false } }
        func poses(_ scene: DocumentSnapshot) throws -> [SkeletonMotion.Pose] {
            var clip = try XCTUnwrap(scene.clips[clip])
            clip.fps *= 2
            clip.startFrame *= 2
            clip.endFrame *= 2
            clip.terminalKeyFrame = nil
            return try SkeletonMotion(clip, of: rig.id, in: scene, loops: false).poses
        }
        func farthest(_ a: DocumentSnapshot, _ b: DocumentSnapshot) throws -> Double {
            try zip(poses(a), poses(b)).reduce(0) { most, pair in max(most, zip(pair.0.places, pair.1.places).map { simd_distance($0, $1) }.max() ?? 0) }
        }
        func values(_ scene: DocumentSnapshot) -> [[KeyframeValue]] { scene.clips[clip]!.tracks.map { $0.keyframes.map(\.value) } }
    }

    /// Keys that hold, that are eased or weighted, and feet and goals with keys at different moments are read as the clip is shown, so all of it comes back.
    func testSteppedWeightedAndStaggeredKeysComeBack() throws {
        let walk = try Walk()
        func every(_ n: Int, _ keys: [Keyframe], _ mode: InterpolationMode) -> [Keyframe] {
            keys.enumerated().filter { $0.offset % n == 0 || $0.offset == keys.count - 1 }.map { var key = $0.element; key.interpolation = mode; return key }
        }
        func legs(_ change: @escaping ([Keyframe]) -> [Keyframe]) -> DocumentSnapshot { walk.changed { for i in $0.tracks.indices where walk.isLeg($0.tracks[i].target) { $0.tracks[i].keyframes = change($0.tracks[i].keyframes) } } }
        func smooth(weighted: Bool) -> DocumentSnapshot {
            walk.changed { clip in
                for i in clip.tracks.indices where walk.isGoal(clip.tracks[i].target) { clip.tracks[i].keyframes = every(4, clip.tracks[i].keyframes, .cubicHermite).map { var key = $0; key.inTangent = key.inTangent ?? [0, 0, 0]; key.outTangent = key.outTangent ?? [0, 0, 0]; return key } }
                if weighted { clip.action = ActionSettings(channels: clip.tracks.filter { walk.isGoal($0.target) }.map { ActionChannel(trackID: $0.id, handles: $0.keyframes.map { ActionHandle(keyID: $0.id, incoming: 0.8, outgoing: 0.7) }) }) }
            }
        }
        var eased = legs { every(5, $0, .linear) }
        eased.clips[walk.clip]!.action = ActionSettings(channels: eased.clips[walk.clip]!.tracks.filter { walk.isLeg($0.target) }.map { ActionChannel(trackID: $0.id, eases: $0.keyframes.map { KeyEase(keyID: $0.id, curve: KeyEaseCurve(.cubic)) }) })
        func late(_ keys: [Keyframe]) -> [Keyframe] { keys.map { var key = $0; key.tick += TimeClock.ticksPerSecond / 60; return key } }
        let later = walk.changed { clip in for i in clip.tracks.indices { if case .jointRotation(_, let bone) = clip.tracks[i].target, walk.sides.contains(where: { $0.foot == bone }) { clip.tracks[i].keyframes = late(clip.tracks[i].keyframes) } } }
        var cycled = legs { Array($0.prefix($0.count / 2)) }
        for i in cycled.clips[walk.clip]!.tracks.indices where walk.isLeg(cycled.clips[walk.clip]!.tracks[i].target) { cycled.clips[walk.clip]!.tracks[i].extrapolation = .cycle }
        for (name, scene) in [("stepped", legs { every(1, $0, .step) }), ("every 5th", legs { every(5, $0, .linear) }), ("every 5th, stepped", legs { every(5, $0, .step) }), ("eased", eased), ("feet half a frame later", later), ("legs half a frame later", legs(late)), ("smooth goals", smooth(weighted: false)), ("weighted goals", smooth(weighted: true)), ("cycled", cycled)] {
            let high = try run(scene.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, scene)
            XCTAssertLessThan(try walk.farthest(run(high.dressCommand([Garment(.boots)], on: walk.id).command, high), scene), 5e-5, name)
        }
    }

    /// Which of two goals leads a foot can change while the boots are on. Everything comes back all the same, and the same way each time.
    func testAFootWithTwoGoalsComesBackWhicheverLeads() throws {
        let walk = try Walk()
        var scene = walk.bare, rig = walk.rig
        for goal in walk.goals {
            let leads = try XCTUnwrap(rig.ikConstraints.first { $0.targetObjectID == goal }), old = try XCTUnwrap(scene.objects[goal]), new = ObjectID()
            var object = SceneObject(id: new, name: "Second", collectionID: old.collectionID, transform: old.transform, kind: .empty)
            object.parentID = old.parentID
            scene = try run(.addObject(object: object), scene)
            rig.ikConstraints.append(IKConstraint(name: "Second", endEffectorJointID: leads.endEffectorJointID, targetObjectID: new, targetWorldPosition: leads.targetWorldPosition, poleTargetPosition: leads.poleTargetPosition, poleObjectID: leads.poleObjectID))
            let keys = try XCTUnwrap(scene.clips[walk.clip]?.tracks.first { $0.target == .objectTranslation(goal) }?.keyframes)
            scene.clips[walk.clip]!.tracks.append(AnimationTrack(target: .objectTranslation(new), keyframes: keys.enumerated().filter { $0.offset % 2 == 0 || $0.offset == keys.count - 1 }.map { _, key in
                if case .vec3(let place) = key.value { Keyframe(tick: key.tick, value: .vec3(place + [0.012, 0.025, 0])) } else { key }
            }))
        }
        scene.skeletons[rig.id] = rig
        func led(_ scene: DocumentSnapshot, _ first: Double, _ second: Double) -> DocumentSnapshot {
            var scene = scene
            for i in rig.ikConstraints.indices where walk.sides.contains(where: { $0.foot == rig.ikConstraints[i].endEffectorJointID }) { scene.skeletons[rig.id]!.ikConstraints[i].weight = rig.ikConstraints[i].name == "Second" ? second : first }
            return scene
        }
        let ways = [(1.0, 0.0), (0, 1), (1, 1), (1, 0.5), (0, 0)]
        for (first, second) in ways {
            let start = led(scene, first, second), high = try run(start.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, start)
            for _ in 0..<3 { XCTAssertEqual(walk.values(high), try walk.values(run(start.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, start))) }
            for (one, two) in ways {
                let other = led(high, one, two)
                XCTAssertLessThan(try walk.farthest(run(other.dressCommand([Garment(.boots)], on: walk.id).command, other), led(scene, one, two)), 5e-5, "\(first) \(second) then \(one) \(two)")
            }
        }
    }

    /// What is changed around the keys while the boots are on, or was there before and is taken away, leaves nothing of the boots behind.
    func testWhatChangesAroundTheKeysOnHeelsLeavesNothingBehind() throws {
        let walk = try Walk(), goal = TrackTarget.objectTranslation(walk.goals[0]), leg = try XCTUnwrap(walk.rig.ikConstraints.firstIndex { $0.targetObjectID == walk.goals[0] })
        func modified(_ target: TrackTarget) -> (inout DocumentSnapshot) -> Void {
            { scene in
                guard let track = scene.clips[walk.clip]?.tracks.first(where: { $0.target == target }) else { return XCTFail("\(target)") }
                scene.clips[walk.clip]!.action = ActionSettings(channels: [ActionChannel(trackID: track.id, modifiers: [.stepped(ticks: 1)])])
            }
        }
        let changes: [(String, (inout DocumentSnapshot) -> Void)] = [
            ("goal stepped", modified(goal)), ("thigh stepped", modified(.jointRotation(walk.rig.id, walk.sides[0].thigh))),
            ("goal cycled", { scene in for i in scene.clips[walk.clip]!.tracks.indices where scene.clips[walk.clip]!.tracks[i].target == goal { scene.clips[walk.clip]!.tracks[i].extrapolation = .cycle } }),
            ("half led", { $0.skeletons[walk.rig.id]!.ikConstraints[leg].weight = 0.5 }), ("let go", { $0.skeletons[walk.rig.id]!.ikConstraints[leg].weight = 0 }), ("longer chain", { $0.skeletons[walk.rig.id]!.ikConstraints[leg].chainLength = 3 }),
        ]
        let plain = try run(walk.bare.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, walk.bare)
        for (name, change) in changes {
            var wanted = walk.bare, added = plain
            change(&wanted)
            change(&added)
            XCTAssertLessThan(try walk.farthest(run(added.dressCommand([Garment(.boots)], on: walk.id).command, added), wanted), 5e-5, "\(name) on heels")
            var taken = try run(wanted.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, wanted)
            XCTAssertLessThan(try walk.farthest(run(taken.dressCommand([Garment(.boots)], on: walk.id).command, taken), wanted), 5e-5, "\(name) all the time")
            taken.clips[walk.clip]!.action = walk.bare.clips[walk.clip]!.action
            for i in taken.clips[walk.clip]!.tracks.indices { taken.clips[walk.clip]!.tracks[i].extrapolation = walk.bare.clips[walk.clip]!.tracks[i].extrapolation }
            (taken.skeletons[walk.rig.id]!.ikConstraints[leg].weight, taken.skeletons[walk.rig.id]!.ikConstraints[leg].chainLength) = (walk.rig.ikConstraints[leg].weight, walk.rig.ikConstraints[leg].chainLength)
            XCTAssertLessThan(try walk.farthest(run(taken.dressCommand([Garment(.boots)], on: walk.id).command, taken), walk.bare), 5e-5, "\(name) until the boots were on")
        }
    }

    /// Few goals that are all moved by hand keep that, however many are left.
    func testAFewGoalsMovedByHandStayMoved() throws {
        let walk = try Walk(), human = try HumanBones(walk.rig)
        func moved(_ scene: DocumentSnapshot, _ way: SIMD3<Double>) -> DocumentSnapshot {
            var scene = scene
            for i in scene.clips[walk.clip]!.tracks.indices where walk.isGoal(scene.clips[walk.clip]!.tracks[i].target) {
                for k in scene.clips[walk.clip]!.tracks[i].keyframes.indices { if case .vec3(let place) = scene.clips[walk.clip]!.tracks[i].keyframes[k].value { scene.clips[walk.clip]!.tracks[i].keyframes[k].value = .vec3(place + way) } }
            }
            return scene
        }
        for gap in [0, 1000, 8] {
            let few = walk.changed { clip in for i in clip.tracks.indices where walk.isGoal(clip.tracks[i].target) { let keys = clip.tracks[i].keyframes; clip.tracks[i].keyframes = gap == 0 ? [keys[0]] : keys.enumerated().filter { $0.offset % gap == 0 || $0.offset == keys.count - 1 }.map(\.element) } }
            for way in [human.side * 0.024, human.side * 0.01 + human.up * 0.02 - human.forward * 0.015] {
                let high = moved(try run(few.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, few), way)
                XCTAssertLessThan(try walk.farthest(run(high.dressCommand([Garment(.boots)], on: walk.id).command, high), moved(few, way)), 1e-6, "every \(gap) \(way)")
            }
        }
    }

    /// Keys at both ends of time lie further apart than their own numbers can count.
    func testKeysAtTheEndsOfTimeAreRead() throws {
        let walk = try Walk(), thigh = walk.sides[0].thigh, foot = walk.sides[0].foot
        let place = try XCTUnwrap(walk.rig.joints.first { $0.id == thigh }?.restLocalTransform.translation), turn = try XCTUnwrap(walk.rig.joints.first { $0.id == foot }?.restLocalTransform.rotation), goal = try XCTUnwrap(walk.bare.objects[walk.goals[0]]?.transform.translation)
        for (target, value) in [(TrackTarget.jointTranslation(walk.rig.id, thigh), KeyframeValue.vec3(place)), (.objectTranslation(walk.goals[0]), .vec3(goal)), (.jointRotation(walk.rig.id, foot), .quat(turn))] {
            let scene = walk.changed { clip in
                clip.tracks.removeAll { $0.target == target }
                clip.tracks.append(AnimationTrack(target: target, keyframes: [Int64.min + 1, .max - 1].map { Keyframe(tick: $0, value: value) }))
            }
            let high = try run(scene.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, scene), off = try run(high.dressCommand([Garment(.boots)], on: walk.id).command, high)
            for (a, b) in zip(walk.values(scene).joined(), walk.values(off).joined()) {
                switch (a, b) {
                case (.vec3(let a), .vec3(let b)): XCTAssertLessThan(simd_distance(a, b), 5e-5, "\(target)")
                case (.quat(let a), .quat(let b)): XCTAssertLessThan(a.angularDistanceRadians(to: b), 1e-3, "\(target)")
                default: XCTFail("\(target)")
                }
            }
        }
    }

    /// Goals that were all moved by hand, by the same amount, keep that when the boots come off: boots from now, and those from before the block of the heel counted.
    func testGoalsMovedByHandStayMoved() throws {
        let walk = try Walk(), now = try run(walk.bare.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, walk.bare)
        let raised = try run(walk.bare.heelHeightCommand(now.heelHeight(of: walk.id).height, on: walk.id), walk.bare), older = try run(raised.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, raised)
        for way in [SIMD3<Double>(0, 0.004, 0), [0, 0, 0.004], [0, 0.012, 0], [0, 0.024, 0], [0.01, 0.02, -0.015]] {
            func moved(_ scene: DocumentSnapshot) -> DocumentSnapshot {
                var scene = scene
                for i in scene.clips[walk.clip]!.tracks.indices where walk.isGoal(scene.clips[walk.clip]!.tracks[i].target) {
                    for k in scene.clips[walk.clip]!.tracks[i].keyframes.indices { if case .vec3(let place) = scene.clips[walk.clip]!.tracks[i].keyframes[k].value { scene.clips[walk.clip]!.tracks[i].keyframes[k].value = .vec3(place + way) } }
                }
                return scene
            }
            let wanted = moved(walk.bare)
            for (age, scene, limit) in [("now", moved(now), 1e-6), ("older", moved(older), 0.001)] {
                XCTAssertLessThan(try walk.farthest(run(scene.dressCommand([Garment(.boots)], on: walk.id).command, scene), wanted), limit, "\(age) \(way)")
            }
        }
    }

    /// Edits that leave nothing in the keys to tell the boots by: every goal moved by an amount of its own, or every thigh and shin turned. New boots are written down, earlier ones are not.
    func testEditsThatHideTheBootsStay() throws {
        let walk = try Walk(), now = try run(walk.bare.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, walk.bare)
        let raised = try run(walk.bare.heelHeightCommand(now.heelHeight(of: walk.id).height, on: walk.id), walk.bare), older = try run(raised.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, raised)
        XCTAssertEqual(rigs(now.clips[walk.clip]), [walk.rig.id])
        XCTAssertNil(older.clips[walk.clip]?.blockHeels)
        func moved(_ scene: DocumentSnapshot) -> DocumentSnapshot {
            var scene = scene
            for i in scene.clips[walk.clip]!.tracks.indices where walk.isGoal(scene.clips[walk.clip]!.tracks[i].target) {
                for k in scene.clips[walk.clip]!.tracks[i].keyframes.indices {
                    guard case .vec3(let place) = scene.clips[walk.clip]!.tracks[i].keyframes[k].value else { continue }
                    let a = Double(k * 7 + i * 3)
                    scene.clips[walk.clip]!.tracks[i].keyframes[k].value = .vec3(place + 0.015 * SIMD3(sin(a), cos(a * 1.7), sin(a * 2.3)))
                }
            }
            return scene
        }
        func bent(_ scene: DocumentSnapshot) -> DocumentSnapshot {
            var scene = scene
            for i in scene.clips[walk.clip]!.tracks.indices {
                guard case .jointRotation(_, let bone) = scene.clips[walk.clip]!.tracks[i].target, walk.sides.contains(where: { $0.thigh == bone || $0.shin == bone }) else { continue }
                for k in scene.clips[walk.clip]!.tracks[i].keyframes.indices { if case .quat(let q) = scene.clips[walk.clip]!.tracks[i].keyframes[k].value { scene.clips[walk.clip]!.tracks[i].keyframes[k].value = .quat(q * Quatd(axis: [1, 0, 0], angleDegrees: 4)) } }
            }
            return scene
        }
        for (name, edit, limits) in [("goals", moved, (1e-6, 0.001)), ("legs", bent, (1e-6, 0.02))] {
            for (age, scene, limit) in [("now", now, limits.0), ("older", older, limits.1)] {
                let start = edit(scene), off = try run(start.dressCommand([Garment(.boots)], on: walk.id).command, start), wanted = edit(walk.bare)
                XCTAssertNil(off.clips[walk.clip]?.blockHeels)
                for (a, b) in zip(walk.values(off).joined(), walk.values(wanted).joined()) { if case .vec3(let a) = a, case .vec3(let b) = b { XCTAssertLessThan(simd_distance(a, b), limit, "\(name) \(age)") } }
            }
        }
    }

    /// Two figures that walk in one clip put their boots on and take them off by themselves, also from a file. Without block heels a clip is stored as before.
    func testEachArmatureHasItsOwnBlockHeels() throws {
        let ids = [ObjectID(), ObjectID()]
        var bare = DocumentSnapshot.makeEmpty()
        for (id, build) in zip(ids, [CharacterBody.Build.hero, .tall]) { bare = try run(bare.characterCommand(CharacterBody(build), name: build.rawValue, objectID: id, expressions: false, blinks: false, moves: .init(moves: [.walk])).command, bare) }
        let rigs = try ids.map { try XCTUnwrap(bare.objects[$0]?.kind.meshData?.skinBinding?.skeletonID) }, all = bare.clips.values.sorted { $0.name < $1.name }, clip = all[0].id
        bare.clips[clip]!.tracks += all[1].tracks
        bare.clips[clip]!.endFrame = max(all[0].endFrame, all[1].endFrame)
        bare.clips[all[1].id] = nil
        bare.renderSettings.activeClipID = clip
        func dressed(_ scene: DocumentSnapshot, _ i: Int, _ boot: Garment.BootShape) throws -> DocumentSnapshot { try run(scene.dressCommand([Garment(.boots, boot: boot)], on: ids[i]).command, scene) }
        func reopened(_ scene: DocumentSnapshot) throws -> DocumentSnapshot {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
            defer { try? FileManager.default.removeItem(at: url) }
            _ = try PackageWriter().write(snapshot: scene, to: url)
            return try PackageReader().read(at: url).snapshot
        }
        func expect(_ scene: DocumentSnapshot, _ rig: Int, as wanted: DocumentSnapshot, _ name: String) throws {
            let a = try SkeletonMotion(XCTUnwrap(scene.clips[clip]), of: rigs[rig], in: scene, loops: false).poses, b = try SkeletonMotion(XCTUnwrap(wanted.clips[clip]), of: rigs[rig], in: wanted, loops: false).poses
            XCTAssertEqual(a.count, b.count)
            for (p, q) in zip(a, b) { for i in p.places.indices { XCTAssertLessThan(simd_distance(p.places[i], q.places[i]), 5e-5, name) } }
        }
        let one = try dressed(bare, 0, .heeled), both = try dressed(one, 1, .heeled), other = try dressed(dressed(bare, 1, .heeled), 0, .heeled)
        XCTAssertNil(bare.clips[clip]?.blockHeels)
        XCTAssertEqual(self.rigs(one.clips[clip]), [rigs[0]])
        XCTAssertEqual(self.rigs(both.clips[clip]), rigs.sorted())
        try expect(one, 1, as: bare, "the other stays")
        for (name, scene) in [("memory", both), ("disk", try reopened(both)), ("other way round", other)] {
            XCTAssertEqual(self.rigs(scene.clips[clip]), rigs.sorted(), name)
            let first = try dressed(scene, 0, .soft), last = try dressed(first, 1, .soft)
            XCTAssertEqual(self.rigs(first.clips[clip]), [rigs[1]], name)
            try expect(first, 0, as: bare, name)
            try expect(first, 1, as: both, name)
            XCTAssertNil(last.clips[clip]?.blockHeels, name)
            try expect(last, 1, as: bare, name)
        }

        func stored(_ scene: DocumentSnapshot) throws -> String { try XCTUnwrap(String(data: PackageCodec.encodeClip(XCTUnwrap(scene.clips[clip])), encoding: .utf8)) }
        XCTAssertFalse(try stored(bare).contains("blockHeels"))
        XCTAssertFalse(try String(decoding: JSONEncoder().encode(XCTUnwrap(bare.clips[clip])), as: UTF8.self).contains("blockHeels"))
        XCTAssertTrue(try stored(both).contains("blockHeels"))
        XCTAssertEqual(try stored(both), try stored(reopened(both)))
        var shuffled = both
        let heels = try XCTUnwrap(both.clips[clip]?.blockHeels)
        shuffled.clips[clip]!.setBlockHeels(heels.reversed() + heels)
        XCTAssertEqual(try stored(shuffled), try stored(both))
        // A figure that goes is no longer in the note of a clip that stays.
        XCTAssertEqual(self.rigs(try run(.deleteSkeleton(skeletonID: rigs[0]), both).clips[clip]), [rigs[1]])
        // An older version does not know the note and leaves one behind that is gone.
        var stale = bare
        stale.clips[clip]!.setBlockHeels(heels.map { var heel = $0; heel.rig = SkeletonID(); return heel } + heels)
        let again = try dressed(dressed(stale, 0, .heeled), 1, .heeled)
        XCTAssertEqual(self.rigs(again.clips[clip]), rigs.sorted())
        try expect(dressed(dressed(again, 0, .soft), 1, .soft), 0, as: bare, "stale")
        // One figure taken out of the scene leaves nothing of the other one in its file.
        let taken = try AssetExtract(.object(ids[0]), from: both).snapshot, own = try reopened(taken)
        XCTAssertEqual(self.rigs(own.clips.values.first), [rigs[0]])
        XCTAssertEqual(own.clips.values.first?.blockHeels, heels.filter { $0.rig == rigs[0] })
        try expect(dressed(own, 0, .soft), 0, as: bare, "taken out")
    }

    /// The armatures that a clip says stand on block heels.
    private func rigs(_ clip: AnimationClip?) -> [SkeletonID] { Set((clip?.blockHeels ?? []).map(\.rig)).sorted() }

    /// Whatever an artist does to feet and hands on heels, it is as if it had been done on flat feet once the boots are off.
    func testEditsOnHeelsComeOutAsOnFlatFeet() throws {
        let walk = try Walk(), human = try HumanBones(walk.rig), clip = walk.clip, goal = TrackTarget.objectTranslation(walk.goals[0]), foot = TrackTarget.jointRotation(walk.rig.id, walk.sides[0].foot)
        let on = try run(walk.bare.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, walk.bare), way = human.side * 0.02 + human.up * 0.03 - human.forward * 0.015
        let arms = Set([human.left, human.right].flatMap { [$0.upperArm, $0.forearm, $0.hand] }), arm = try XCTUnwrap(on.clips[clip]?.tracks.last { if case .jointRotation(_, let bone) = $0.target { arms.contains(bone) } else { false } }?.target)
        func keys(_ target: TrackTarget, _ scene: DocumentSnapshot) throws -> [Keyframe] { try XCTUnwrap(scene.clips[clip]?.tracks.first { $0.target == target }?.keyframes) }
        func edited(_ target: TrackTarget, _ change: @escaping (inout [Keyframe]) -> Void) -> (DocumentSnapshot) throws -> DocumentSnapshot {
            { scene in var scene = scene; let i = try XCTUnwrap(scene.clips[clip]!.tracks.firstIndex { $0.target == target }); change(&scene.clips[clip]!.tracks[i].keyframes); return scene }
        }
        func put(_ target: TrackTarget, _ i: Int, _ change: @escaping (KeyframeValue) -> KeyframeValue) -> (DocumentSnapshot) throws -> DocumentSnapshot {
            { scene in let old = try keys(target, scene)[i]; return try self.run(.insertKeyframe(clipID: clip, target: target, keyframe: Keyframe(tick: old.tick, value: change(old.value), interpolation: old.interpolation, inTangent: old.inTangent, outTangent: old.outTangent)), scene) }
        }
        func further(_ value: KeyframeValue) -> KeyframeValue { if case .vec3(let v) = value { .vec3(v + way) } else { value } }
        func tipped(_ value: KeyframeValue) -> KeyframeValue { if case .quat(let q) = value { .quat(q * Quatd(axis: [1, 0, 0], angleDegrees: 25)) } else { value } }
        let frame = Int64(TimeClock.ticksPerSecond) / 24
        // The last number says how far off it may be, in meters. A foot that turns after its own tilt turns about axes that the heel tilted.
        let edits: [(String, (DocumentSnapshot) throws -> DocumentSnapshot, Double)] = [
            ("one goal key", put(goal, 3, further), 1e-6), ("first goal key", put(goal, 0, further), 1e-6), ("an arm", put(arm, 3, tipped), 1e-6),
            ("fewer goal keys", edited(goal) { keys in keys = keys.enumerated().filter { $0.offset % 5 == 0 }.map(\.element) }, 1e-6),
            ("fewer foot keys", edited(foot) { keys in keys = keys.enumerated().filter { $0.offset % 5 == 0 }.map(\.element) }, 1e-6),
            ("a goal key later", { scene in let last = try XCTUnwrap(keys(goal, scene).last); return try self.run(.moveKeyframes(clipID: clip, keyIDs: [last.id], deltaTicks: frame), scene) }, 1e-6),
            ("stretched", { scene in try self.run(.editCurves(clipID: clip, edit: .scaleTime(Set(scene.clips[clip]!.tracks.flatMap { track in track.keyframes.map { KeyRef(curve: .track(track.id), key: $0.id) } }), pivot: 0, factor: 1.5)), scene) }, 1e-6),
            ("scale command", { scene in try self.run(.scaleKeyframes(clipID: clip, keyIDs: Set(scene.clips[clip]!.tracks.flatMap(\.keyframes).map(\.id)), pivotTick: 0, factor: 1.5), scene) }, 1e-6),
            // Older files can contain time edits that left the slopes unchanged.
            ("legacy timing", { scene in
                var result = scene, tracks = scene.clips[clip]!.tracks
                for i in tracks.indices {
                    for k in tracks[i].keyframes.indices {
                        let tick = tracks[i].keyframes[k].tick
                        tracks[i].keyframes[k].tick = Int64((Double(tick) * 1.5).rounded(.toNearestOrEven))
                    }
                }
                result.clips[clip]?.tracks = tracks
                return result
            }, 6e-4),
            ("leg control gone", { scene in var scene = scene; scene.skeletons[walk.rig.id]!.ikConstraints.removeAll { $0.targetObjectID == walk.goals[0] }; return scene }, 1e-6),
            ("knee straight", { scene in var scene = scene; for i in scene.clips[clip]!.tracks.indices where scene.clips[clip]!.tracks[i].target == goal { for k in scene.clips[clip]!.tracks[i].keyframes.indices { if case .vec3(let v) = scene.clips[clip]!.tracks[i].keyframes[k].value { scene.clips[clip]!.tracks[i].keyframes[k].value = .vec3(v - human.up * 0.08) } } }; return scene }, 1e-6),
        ]
        for (name, edit, limit) in edits {
            let wanted = try edit(walk.bare), high = try edit(on), off = try run(high.dressCommand([Garment(.boots)], on: walk.id).command, high)
            XCTAssertNil(off.clips[clip]?.blockHeels, name)
            XCTAssertLessThan(try walk.farthest(off, wanted), limit, name)
            for (a, b) in zip(walk.values(off).joined(), walk.values(wanted).joined()) {
                switch (a, b) {
                case (.vec3(let a), .vec3(let b)): XCTAssertLessThan(simd_distance(a, b), limit, name)
                case (.quat(let a), .quat(let b)): XCTAssertLessThan(a.angularDistanceRadians(to: b), 1e-6, name)
                default: XCTAssertEqual(a, b, name)
                }
            }
            // The heels may change in between as well.
            let half = try run(high.heelHeightCommand(high.heelHeight(of: walk.id).height * 0.6, on: walk.id), high)
            XCTAssertLessThan(try walk.farthest(run(half.dressCommand([Garment(.boots)], on: walk.id).command, half), wanted), limit, "\(name), lower heels first")
        }
        // A key between two others lies where the curve was, and moves from there.
        let all = try keys(goal, on), a = all[4], b = all[5]
        func between(_ scene: DocumentSnapshot) throws -> DocumentSnapshot {
            let keys = try keys(goal, scene)
            guard case .vec3(let a) = keys[4].value, case .vec3(let b) = keys[5].value else { return scene }
            return try run(.insertKeyframe(clipID: clip, target: goal, keyframe: Keyframe(tick: (keys[4].tick + keys[5].tick) / 2, value: .vec3((a + b) / 2 + way))), scene)
        }
        XCTAssertGreaterThan(b.tick, a.tick + 1)
        let high = try between(on)
        XCTAssertLessThan(try walk.farthest(run(high.dressCommand([Garment(.boots)], on: walk.id).command, high), between(walk.bare)), 1e-6, "between")
    }

    /// A file that brings new keys for feet that stand on heels takes the old turns away with the old keys. Goals are not in it, so they keep what they got.
    func testAReplacedMoveForgetsTheHeelsOfItsOldKeys() throws {
        let walk = try Walk(), foot = TrackTarget.jointRotation(walk.rig.id, walk.sides[0].foot), high = try run(walk.bare.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, walk.bare)
        func tipped(_ scene: DocumentSnapshot) -> DocumentSnapshot {
            var scene = scene
            for i in scene.clips[walk.clip]!.tracks.indices where scene.clips[walk.clip]!.tracks[i].target == foot {
                for k in scene.clips[walk.clip]!.tracks[i].keyframes.indices { if case .quat(let q) = scene.clips[walk.clip]!.tracks[i].keyframes[k].value { scene.clips[walk.clip]!.tracks[i].keyframes[k].value = .quat(Quatd(axis: [1, 0, 0], angleDegrees: 10) * q) } }
            }
            return scene
        }
        let scene = high.rememberingImport(of: URL(fileURLWithPath: "/Hero.macpoly"))
        for knows in [true, false] {
            var file = tipped(high)
            if !knows { file.clips[walk.clip]!.setBlockHeels([]) }
            let result = try XCTUnwrap(scene.replacingImport(with: file.rememberingImport(of: URL(fileURLWithPath: "/Hero.macpoly")))), next = result.snapshot, clip = try XCTUnwrap(next.clips[walk.clip])
            XCTAssertEqual(result.figures.first?.updatedMoves.count, 1)
            let heels = try XCTUnwrap(clip.blockHeels), old = try XCTUnwrap(high.clips[walk.clip]?.blockHeels)
            XCTAssertEqual(heels.map(\.ways), old.map(\.ways))
            XCTAssertEqual(heels.map(\.turns.isEmpty), old.map { _ in !knows })
            let off = try run(next.dressCommand([Garment(.boots)], on: walk.id).command, next)
            XCTAssertNil(off.clips[walk.clip]?.blockHeels)
            // Where the goals are and, with the note of the file, how the feet stand.
            for goal in walk.goals {
                let a = try XCTUnwrap(off.clips[walk.clip]?.tracks.first { $0.target == .objectTranslation(goal) }), b = try XCTUnwrap(walk.bare.clips[walk.clip]?.tracks.first { $0.target == .objectTranslation(goal) })
                for (a, b) in zip(a.keyframes, b.keyframes) { if case .vec3(let a) = a.value, case .vec3(let b) = b.value { XCTAssertLessThan(simd_distance(a, b), 1e-9) } }
            }
            // Without it the feet keep what the file gave them, less the tilt of the heel.
            for side in walk.sides {
                let target = TrackTarget.jointRotation(walk.rig.id, side.foot), rest = try XCTUnwrap(walk.rig.joints.first { $0.id == side.foot }?.restLocalTransform.rotation), raised = try XCTUnwrap(high.skeletons[walk.rig.id]?.joints.first { $0.id == side.foot }?.restLocalTransform.rotation)
                let a = try XCTUnwrap(off.clips[walk.clip]?.tracks.first { $0.target == target }), b = try XCTUnwrap(file.clips[walk.clip]?.tracks.first { $0.target == target }), turns = heels.first { $0.foot == side.foot }?.turns ?? []
                for (i, (a, b)) in zip(a.keyframes, b.keyframes).enumerated() {
                    guard case .quat(let a) = a.value, case .quat(let b) = b.value else { continue }
                    let still = knows ? Quatd(x: turns[i].change[0], y: turns[i].change[1], z: turns[i].change[2], w: turns[i].change[3]) : .identity
                    XCTAssertLessThan(a.angularDistanceRadians(to: still.inverse * b * raised.inverse * rest), 1e-6)
                }
            }
        }
    }

    /// The note comes and goes with undo and redo, never names an armature that is not there, and lets no wrong timing through.
    func testTheNoteOfBlockHeelsKeepsTheRulesOfClips() throws {
        let walk = try Walk(), rig = walk.rig.id, clip = walk.clip, history = TransactionHistory(initialSnapshot: walk.bare)
        func now() -> AnimationClip? { history.currentSnapshot.clips[clip] }
        XCTAssertTrue(try history.commit(command: walk.bare.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command).isCommitted)
        let high = history.currentSnapshot
        XCTAssertEqual(rigs(now()), [rig])
        let heels = try XCTUnwrap(now()?.blockHeels), gone = heels.map { var heel = $0; heel.rig = SkeletonID(); return heel }
        XCTAssertTrue(try history.commit(command: high.dressCommand([Garment(.boots)], on: walk.id).command).isCommitted)
        let low = history.currentSnapshot
        XCTAssertNil(now()?.blockHeels)
        for wanted in [high, walk.bare] { _ = try history.undo().get(); XCTAssertEqual(now(), wanted.clips[clip]) }
        for wanted in [high, low] { _ = try history.redo().get(); XCTAssertEqual(now(), wanted.clips[clip]) }

        let own = try XCTUnwrap(high.clips[clip])
        XCTAssertEqual(try run(.updateClipRange(clipID: clip, name: "Renamed"), high).clips[clip]?.blockHeels, heels)
        XCTAssertEqual(try run(.updateClipRange(clipID: clip, blockHeels: gone + heels), high).clips[clip]?.blockHeels, heels)
        XCTAssertNil(try run(.updateClipRange(clipID: clip, blockHeels: gone), high).clips[clip]?.blockHeels)
        XCTAssertThrowsError(try run(.updateClipRange(clipID: clip, endFrame: own.startFrame - 1, blockHeels: heels), high))
        XCTAssertThrowsError(try run(.updateClipRange(clipID: clip, terminalKeyFrame: .some(own.startFrame - 1), blockHeels: []), high))
        XCTAssertThrowsError(try run(.updateClipRange(clipID: clip, fps: 0, blockHeels: heels), high))
        XCTAssertThrowsError(try run(.updateClipRange(clipID: clip, name: " ", blockHeels: heels), high))
        var made = AnimationClip(name: "Made", tracks: own.tracks)
        made.setBlockHeels(gone + heels)
        XCTAssertEqual(try run(.createClip(clip: made), high).clips[made.id]?.blockHeels, heels)
        for change in [[], [0, .nan, 0], [0, 0]] {
            var wrong = heels
            wrong[0].ways[0].change = change
            XCTAssertThrowsError(try run(.updateClipRange(clipID: clip, blockHeels: wrong), high))
            made.setBlockHeels(wrong)
            XCTAssertThrowsError(try run(.createClip(clip: made), high))
        }

        // A file can hold a loop that ends too early. Its boots go on and off as before.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try PackageWriter().write(snapshot: walk.changed { $0.terminalKeyFrame = $0.endFrame - 1 }, to: url)
        let odd = try PackageReader().read(at: url).snapshot, up = try run(odd.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, odd)
        XCTAssertEqual(rigs(up.clips[clip]), [rig])
        XCTAssertNil(try run(up.dressCommand([Garment(.boots)], on: walk.id).command, up).clips[clip]?.blockHeels)
    }

    /// A record that says two things about a foot, a key or a time, or that cannot be used, is refused everywhere before it changes anything.
    func testContradictingHeelRecordsAreRefused() throws {
        let walk = try Walk(), clip = walk.clip, high = try run(walk.bare.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, walk.bare)
        let own = try XCTUnwrap(high.clips[clip]), heels = try XCTUnwrap(own.blockHeels), url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        XCTAssertEqual(heels.count, 2)
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try PackageWriter().write(snapshot: high, to: url)
        let plain = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeClip(own), memberName: "clip", limits: .default)
        /// What a file with exactly these records opens as.
        func opened(_ records: [BlockHeel]) throws -> [BlockHeel]? {
            var file = plain, unknown = [String: Data]()
            file["blockHeels"] = .array(try records.map { .object(try CanonicalJSONParser.parseObject(data: JSONEncoder().encode($0), memberName: "clip", limits: .default)) })
            return try PackageCodec.decodeClip(from: file, expectedID: clip, unknownOptionalJSON: &unknown).clip.blockHeels
        }
        func made(_ records: [BlockHeel]) -> AnimationClip { var made = AnimationClip(name: "Made", tracks: own.tracks); made.setBlockHeels(records); return made }
        func changed(_ change: (inout BlockHeel) -> Void) -> BlockHeel { var heel = heels[0]; change(&heel); return heel }
        func holding(_ records: [BlockHeel]) -> DocumentSnapshot { var scene = high; scene.clips[clip]!.setBlockHeels(records); return scene }

        let way = heels[0].ways[3], turn = heels[0].turns[3], other = KeyID()
        let feet: [(String, [BlockHeel])] = [
            ("two ways for one foot", heels + [changed { $0.ways[0].change[1] += 0.01 }]),
            ("the other one first", [changed { $0.ways[0].change[1] += 0.01 }] + heels),
            ("two goals for one foot", heels + [changed { $0.goal = heels[1].goal }]),
        ]
        let shifts: [(String, (inout BlockHeel) -> Void)] = [
            ("two ways for one key", { $0.ways.append(.init(key: way.key, tick: way.tick, change: [0, 1, 0], slope: way.slope)) }),
            ("two times for one key", { $0.ways.append(.init(key: way.key, tick: way.tick + 1, change: way.change, slope: way.slope)) }),
            ("two ways at one time", { $0.ways.append(.init(key: other, tick: way.tick, change: [0, 1, 0], slope: way.slope)) }),
            ("two slopes at one time", { $0.ways.insert(.init(key: other, tick: way.tick, change: way.change, slope: [1, 2, 3]), at: 0) }),
            ("two turns for one key", { $0.turns.append(.init(key: turn.key, tick: turn.tick, change: [1, 0, 0, 0])) }),
            ("two turns at one time", { $0.turns.append(.init(key: other, tick: turn.tick, change: [1, 0, 0, 0])) }),
            ("a short way", { $0.ways[3].change = [0, 1] }), ("a long way", { $0.ways[3].change = [0, 1, 0, 0] }), ("a short slope", { $0.ways[3].slope = [1] }),
            ("no turn", { $0.turns[3].change = [0, 0, 0, 0] }), ("a stretched turn", { $0.turns[3].change = [0, 0, 0, 2] }), ("a turn like a way", { $0.turns[3].change = [0, 0, 1] }),
            ("a turn with a slope", { $0.turns[3].slope = [0, 0, 0] }), ("an endless way", { $0.ways[3].change[0] = .infinity }),
        ]
        let wrong = feet + shifts.map { name, change in (name, [changed(change), heels[1]]) }, history = TransactionHistory(initialSnapshot: high)
        for (name, records) in wrong {
            XCTAssertFalse(try history.commit(command: .updateClipRange(clipID: clip, name: "Renamed", blockHeels: records)).isCommitted, name)
            XCTAssertFalse(try history.commit(command: .createClip(clip: made(records))).isCommitted, name)
            XCTAssertEqual(history.currentSnapshot.clips, high.clips, name)
            XCTAssertThrowsError(try PackageCodec.encodeClip(XCTUnwrap(holding(records).clips[clip])), name)
            XCTAssertThrowsError(try opened(records), name)
        }
        XCTAssertEqual(history.undoCount, 0)
        // The file that was there stays.
        XCTAssertThrowsError(try PackageWriter().write(snapshot: holding(wrong[0].1), to: url))
        XCTAssertEqual(try PackageReader().read(at: url).snapshot.clips[clip], own)

        // The same thing said twice is no contradiction, in any order.
        let twice = heels.reversed().map { heel in var heel = heel; heel.ways = heel.ways.reversed() + heel.ways; heel.turns += heel.turns; return heel } + heels
        XCTAssertEqual(try run(.updateClipRange(clipID: clip, blockHeels: twice), high).clips[clip], own)
        XCTAssertEqual(try run(.createClip(clip: made(twice)), high).clips.values.first { $0.name == "Made" }?.blockHeels, heels)
        XCTAssertEqual(try PackageCodec.encodeClip(XCTUnwrap(holding(twice).clips[clip])), try PackageCodec.encodeClip(own))
        XCTAssertEqual(try opened(twice), heels)
        // Two keys at one time that got the same leave nothing open, and a far time comes back as it was.
        for (key, tick) in [(other, way.tick), (other, Int64.max - 1), (other, Int64.min + 1)] {
            let far = changed { $0.ways.append(.init(key: key, tick: tick, change: way.change, slope: way.slope)) }, scene = try run(.updateClipRange(clipID: clip, blockHeels: [far, heels[1]]), high)
            XCTAssertEqual(scene.clips[clip]?.blockHeels?.first?.ways.count, heels[0].ways.count + 1)
            XCTAssertEqual(try opened([far, heels[1]]), scene.clips[clip]?.blockHeels, "\(tick)")
        }
    }

    /// A record needs its foot, so a foot that goes takes it along, and undo brings both back.
    func testHeelRecordsNeedTheirFoot() throws {
        let walk = try Walk(), clip = walk.clip, high = try run(walk.bare.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, walk.bare)
        let own = try XCTUnwrap(high.clips[clip]), heels = try XCTUnwrap(own.blockHeels)
        var lost = heels
        lost[0].foot = JointID()
        XCTAssertThrowsError(try run(.updateClipRange(clipID: clip, blockHeels: lost), high))
        var made = AnimationClip(name: "Made", tracks: own.tracks)
        made.setBlockHeels(lost)
        XCTAssertThrowsError(try run(.createClip(clip: made), high))
        // A scene that has one all the same goes on, and copies leave it out.
        var odd = high
        odd.clips[clip]!.setBlockHeels(heels + [lost[0]])
        let copy = try run(odd.editableCopyCommand(of: clip).command, odd)
        XCTAssertEqual(copy.clips.values.first { $0.id != clip }?.blockHeels, heels)
        XCTAssertNil(try run(odd.dressCommand([Garment(.boots)], on: walk.id).command, odd).clips[clip]?.blockHeels)

        // The bones without their skins, so that a foot can go.
        var bones = high
        for id in bones.objectOrder { if case .mesh(var data) = bones.objects[id]!.kind { data.skinBinding = nil; bones.objects[id]!.kind = .mesh(data) } }
        let before = try XCTUnwrap(bones.skeletons[walk.rig.id]), side = walk.sides[0], gone = before.bonesBelow([side.foot])
        var after = try before.removingBones(gone)
        after.ikConstraints.removeAll { gone.contains($0.endEffectorJointID) }
        let history = TransactionHistory(initialSnapshot: bones)
        XCTAssertTrue(try history.commit(command: .updateSkeleton(skeleton: after)).isCommitted)
        XCTAssertEqual(history.currentSnapshot.clips[clip]?.blockHeels, heels.filter { $0.foot != side.foot })
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.clips[clip], own)
    }

    /// The hash of a project knows what block heels added, as far as a file keeps it, and that of any other clip stays.
    func testTheHashKnowsBlockHeels() throws {
        let walk = try Walk(), clip = walk.clip, high = try run(walk.bare.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, walk.bare), hash = high.semanticHash()
        let heels = try XCTUnwrap(high.clips[clip]?.blockHeels)
        func hashed(_ records: [BlockHeel]) -> String { var scene = high; scene.clips[clip]!.setBlockHeels(records); return "\(scene.semanticHash())" }
        var seen: Set<String> = ["\(hash)", hashed([])]
        XCTAssertEqual(seen.count, 2)
        let changes: [(inout BlockHeel) -> Void] = [{ $0.ways[0].change[1] += 1e-9 }, { $0.ways[0].slope = nil }, { $0.ways[0].slope?[0] += 1e-9 }, { $0.ways[0].tick -= 1 }, { $0.ways[0].key = KeyID() }, { $0.ways.removeLast() }, { $0.turns[0].change = [0, 0, 0, -1] }, { $0.turns = [] }, { $0.goal = ObjectID() }]
        for (i, change) in changes.enumerated() { var heel = heels[0]; change(&heel); XCTAssertTrue(seen.insert(hashed([heel, heels[1]])).inserted, "\(i)") }
        XCTAssertEqual(hashed(heels.reversed() + heels), "\(hash)")
        XCTAssertEqual(hashed(heels.map { heel in var heel = heel; heel.ways.reverse(); return heel }), "\(hash)")
        // A record of nothing in this clip is not saved either.
        XCTAssertEqual(hashed(heels + [BlockHeel(rig: SkeletonID(), foot: JointID(), goal: ObjectID(), ways: heels[0].ways, turns: [])]), "\(hash)")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try PackageWriter().write(snapshot: high, to: url)
        XCTAssertEqual(try PackageReader().read(at: url).snapshot.semanticHash(), hash)
        let low = try run(high.dressCommand([Garment(.boots)], on: walk.id).command, high)
        XCTAssertNil(low.clips[clip]?.blockHeels)
        var never = low
        never.clips[clip]!.setBlockHeels([])
        XCTAssertEqual(never.semanticHash(), low.semanticHash())
    }

    /// Two keys with one name cannot be told apart, so such a clip stands on its boots as it did before there was a record.
    func testKeysWithOneNameGetNoHeelRecord() throws {
        let walk = try Walk(), scene = walk.changed { clip in
            let t = clip.tracks.firstIndex { walk.isGoal($0.target) }!, key = clip.tracks[t].keyframes[4]
            clip.tracks[t].keyframes[4] = Keyframe(id: clip.tracks[t].keyframes[3].id, tick: key.tick, value: key.value, interpolation: key.interpolation, inTangent: key.inTangent, outTangent: key.outTangent)
        }
        let high = try run(scene.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, scene)
        XCTAssertNil(high.clips[walk.clip]?.blockHeels)
        XCTAssertLessThan(try walk.farthest(run(high.dressCommand([Garment(.boots)], on: walk.id).command, high), scene), 0.004)
    }

    /// A second figure, a pasted one and a copied or baked clip take their boots off like the first.
    func testCopiesTakeTheirBlockHeelsOff() throws {
        let walk = try Walk(), high = try run(walk.bare.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, walk.bare), wanted = try walk.poses(walk.bare)
        /// Everything on heels in this scene goes back, and walks as before.
        func expectBack(_ scene: DocumentSnapshot, _ count: Int, _ name: String) throws {
            var scene = scene
            let heeled = scene.objectOrder.filter { scene.objects[$0]?.garment == nil && scene.wardrobe(on: $0).contains(where: \.isHeeled) }
            XCTAssertEqual(heeled.count, count, name)
            let clips = scene.clips.values.flatMap { clip in rigs(clip).map { (clip.id, $0) } }
            XCTAssertEqual(Set(clips.map(\.1)).count, count, name)
            XCTAssertEqual(Set(clips.map(\.1)), Set(heeled.compactMap { scene.objects[$0]?.kind.meshData?.skinBinding?.skeletonID }), name)
            for id in heeled { scene = try run(scene.dressCommand([Garment(.boots)], on: id).command, scene) }
            for (clip, rig) in clips {
                XCTAssertNil(scene.clips[clip]?.blockHeels, name)
                var own = try XCTUnwrap(scene.clips[clip])
                (own.fps, own.startFrame, own.endFrame, own.terminalKeyFrame) = (own.fps * 2, own.startFrame * 2, own.endFrame * 2, nil)
                let all = try SkeletonMotion(own, of: rig, in: scene, loops: false).poses, start = try XCTUnwrap(all.first), first = try XCTUnwrap(wanted.first)
                XCTAssertEqual(all.count, wanted.count, name)
                // A copy may stand elsewhere.
                let step = start.places[0] - first.places[0]
                for (a, b) in zip(all, wanted) { for i in a.places.indices { XCTAssertLessThan(simd_distance(a.places[i] - step, b.places[i]), 1e-4, name) } }
            }
        }
        try expectBack(high, 1, "first")
        // A linked figure brings its note along, and an update of its file changes it.
        func linked(_ mode: LibraryImport, _ source: DocumentSnapshot, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
            func plan(_ choices: [String: LibraryResolution]) throws -> LibraryPlan { try LibraryService.prepare(mode, source: source, path: "Figure.macpoly", destination: scene, resolutions: choices) }
            // Boots that are gone from the file ask whether they may go here too.
            return try run(plan(Dictionary(uniqueKeysWithValues: plan([:]).conflicts.map { ($0.id, .upstream) })).command(), scene)
        }
        let empty = DocumentSnapshot.makeEmpty(), shot = try linked(.link, high, empty), link = try XCTUnwrap(shot.libraryLinks.first)
        try expectBack(shot, 1, "linked")
        XCTAssertTrue(try linked(.resync(link.id), walk.bare, shot).clips.values.allSatisfy { $0.blockHeels == nil })
        let low = try linked(.link, walk.bare, empty)
        try expectBack(linked(.resync(XCTUnwrap(low.libraryLinks.first).id), high, low), 1, "updated")
        try expectBack(run(.duplicateObjects(objectIDs: high.objectSubtrees(rootedAt: [walk.id]).sorted(), linked: false, offset: [1, 0, 0]), high), 2, "duplicated")
        let copied = try high.copyObjects([walk.id])
        try expectBack(run(high.paste(copied, offset: [1, 0, 0]).command, high), 2, "pasted")
        try expectBack(run(empty.paste(copied).command, empty), 1, "pasted elsewhere")
        try expectBack(run(high.editableCopyCommand(of: walk.clip).command, high), 1, "clip copied")
        XCTAssertEqual(rigs(try AnimationEvaluator.bakedAction(snapshot: high, clipID: walk.clip)), [walk.rig.id])
        let gone = try run(.deleteClip(clipID: walk.clip), high)
        XCTAssertNoThrow(try run(gone.dressCommand([Garment(.boots)], on: walk.id).command, gone))
    }

    /// Two figures that walk in one clip.
    private struct Pair {
        let ids = [ObjectID(), ObjectID()], bare: DocumentSnapshot, clip: ClipID, rigs: [SkeletonID]
        init() throws {
            var scene = DocumentSnapshot.makeEmpty()
            for (id, build) in zip(ids, [CharacterBody.Build.hero, .tall]) {
                scene = try DocumentReducer.apply(command: scene.characterCommand(CharacterBody(build), name: build.rawValue, objectID: id, expressions: false, blinks: false, moves: .init(moves: [.walk])).command, to: scene, selection: .init()).get().snapshot
            }
            let made = scene, all = made.clips.values.sorted { $0.name < $1.name }
            rigs = try ids.map { try XCTUnwrap(made.objects[$0]?.kind.meshData?.skinBinding?.skeletonID) }
            clip = all[0].id
            scene.clips[clip]!.tracks += all[1].tracks
            scene.clips[clip]!.endFrame = max(all[0].endFrame, all[1].endFrame)
            scene.clips[clip]!.terminalKeyFrame = nil
            scene.clips[all[1].id] = nil
            scene.renderSettings.activeClipID = clip
            bare = scene
        }
    }

    private func wearing(_ boot: Garment.BootShape, _ rig: SkeletonID, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        let id = try XCTUnwrap(scene.objectOrder.first { scene.objects[$0]?.garment == nil && scene.objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig })
        return try run(scene.dressCommand([Garment(.boots, boot: boot)], on: id).command, scene)
    }

    private func reopened(_ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try PackageWriter().write(snapshot: scene, to: url)
        return try PackageReader().read(at: url).snapshot
    }

    /// The keys of the bones of a figure and of what leads its feet, in the same order for every copy of it.
    private func keys(_ clip: ClipID, _ rig: SkeletonID, _ scene: DocumentSnapshot) throws -> [[Keyframe]] {
        let bones = try XCTUnwrap(scene.skeletons[rig]), tracks = try XCTUnwrap(scene.clips[clip]).tracks
        let targets = bones.joints.flatMap { [TrackTarget.jointTranslation(rig, $0.id), .jointRotation(rig, $0.id)] } + bones.ikConstraints.flatMap(\.objectIDs).map { .objectTranslation($0) }
        return targets.map { target in tracks.filter { $0.target == target }.flatMap(\.keyframes) }
    }

    /// Every key says the same on both sides.
    private func expectSameKeys(_ a: [[Keyframe]], _ b: [[Keyframe]], _ name: String, limit: Double = 1e-6, line: UInt = #line) {
        XCTAssertEqual(a.map { $0.map(\.tick) }, b.map { $0.map(\.tick) }, name, line: line)
        XCTAssertGreaterThan(a.joined().count, 0, name, line: line)
        var far = 0.0
        for (a, b) in zip(a.joined(), b.joined()) {
            switch (a.value, b.value) {
            case (.vec3(let a), .vec3(let b)): far = max(far, simd_distance(a, b))
            case (.quat(let a), .quat(let b)): far = max(far, a.angularDistanceRadians(to: b))
            default: XCTFail(name, line: line)
            }
        }
        XCTAssertLessThan(far, limit, name, line: line)
    }

    /// Each foot of these figures has one record, which names the goal that leads it and exactly the keys that are there.
    private func expectOwnKeys(_ clip: ClipID, _ rigs: [SkeletonID], _ scene: DocumentSnapshot, _ name: String, line: UInt = #line) throws {
        let own = try XCTUnwrap(scene.clips[clip]), heels = own.blockHeels ?? []
        XCTAssertEqual(heels.map(\.rig).sorted(), rigs.flatMap { [$0, $0] }.sorted(), name, line: line)
        for heel in heels {
            func ids(_ target: TrackTarget) -> [KeyID] { own.tracks.filter { $0.target == target }.flatMap(\.keyframes).map(\.id).sorted() }
            XCTAssertTrue(scene.skeletons[heel.rig]?.ikConstraints.contains { $0.endEffectorJointID == heel.foot && $0.targetObjectID == heel.goal } == true, name, line: line)
            XCTAssertEqual(heel.ways.map(\.key).sorted(), ids(.objectTranslation(heel.goal)), name, line: line)
            XCTAssertEqual(heel.turns.map(\.key).sorted(), ids(.jointRotation(heel.rig, heel.foot)), name, line: line)
            XCTAssertFalse(heel.ways.isEmpty || heel.turns.isEmpty, name, line: line)
        }
    }

    /// A figure that is cut and pasted in its own project gets new goals. What its boots added stays with their keys, and the figure beside it keeps its own.
    func testACutFigureTakesItsHeelsOffAfterPaste() throws {
        let pair = try Pair(), clip = pair.clip, rig = pair.rigs[0], other = pair.rigs[1], high = try wearing(.heeled, other, wearing(.heeled, rig, pair.bare)), beside = try XCTUnwrap(high.clips[clip]?.blockHeels).filter { $0.rig == other }
        func pasted(_ scene: DocumentSnapshot, _ copy: ObjectClip, _ offset: SIMD3<Double> = .zero) throws -> DocumentSnapshot { try run(scene.paste(copy, offset: offset).command, scene) }
        for offset in [SIMD3<Double>.zero, [1, 0, 0.5]] {
            func moved(_ scene: DocumentSnapshot) throws -> DocumentSnapshot { try pasted(run(scene.cutObjects([pair.ids[0]]), scene), scene.copyObjects([pair.ids[0]]), offset) }
            let wanted = try moved(pair.bare), back = try moved(high)
            for (place, scene) in [("memory", back), ("disk", try reopened(back)), ("cut on disk", try pasted(reopened(run(high.cutObjects([pair.ids[0]]), high)), high.copyObjects([pair.ids[0]]), offset))] {
                try expectOwnKeys(clip, pair.rigs, scene, place)
                XCTAssertEqual(scene.clips[clip]?.blockHeels?.filter { $0.rig == other }, beside, place)
                let off = try wearing(.soft, rig, scene)
                try expectSameKeys(keys(clip, rig, off), keys(clip, rig, wanted), "\(place) \(offset)")
                try expectSameKeys(keys(clip, other, off), keys(clip, other, high), "\(place) \(offset), beside")
                try expectOwnKeys(clip, [other], off, place)
                XCTAssertNil(try wearing(.soft, other, off).clips[clip]?.blockHeels, place)
            }
            // A second one is a figure of its own, with keys of its own.
            let copy = try high.copyObjects([pair.ids[0]]), twice = try pasted(back, copy, [2, 0, 0]), second = try XCTUnwrap(twice.skeletons.keys.first { !pair.rigs.contains($0) }), its = try XCTUnwrap(twice.clips.keys.first { $0 != clip })
            XCTAssertEqual(twice.clips[clip], back.clips[clip])
            try expectOwnKeys(its, [second], twice, "second")
        }
        // Undo brings back what was there.
        let history = TransactionHistory(initialSnapshot: high), copy = try high.copyObjects([pair.ids[0]])
        XCTAssertTrue(try history.commit(command: high.cutObjects([pair.ids[0]])).isCommitted)
        XCTAssertTrue(try history.commit(command: history.currentSnapshot.paste(copy).command).isCommitted)
        _ = try history.undo().get()
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.clips, high.clips)
    }

    /// Goals that are cut and pasted without their figure lead no foot any more, and still go down with the boots.
    func testCutGoalsKeepTheirWays() throws {
        let walk = try Walk(), clip = walk.clip, high = try wearing(.heeled, walk.rig.id, walk.bare)
        func moved(_ scene: DocumentSnapshot, _ copied: DocumentSnapshot) throws -> DocumentSnapshot { let gone = try run(scene.cutObjects(walk.goals), scene); return try run(gone.paste(copied.copyObjects(walk.goals)).command, gone) }
        func goals(_ scene: DocumentSnapshot) throws -> [[Keyframe]] {
            try walk.goals.map { old in
                let name = try XCTUnwrap(walk.bare.objects[old]).name, id = try XCTUnwrap(scene.objects.values.first { $0.name == name }).id
                return try XCTUnwrap(scene.clips[clip]?.tracks.first { $0.target == .objectTranslation(id) }).keyframes
            }
        }
        let wanted = try goals(walk.bare)
        // Goals that were copied before the boots went on were never raised.
        for (name, copied) in [("raised", high), ("flat", walk.bare)] {
            let back = try moved(high, copied)
            XCTAssertTrue(try XCTUnwrap(back.clips[clip]?.blockHeels).allSatisfy { back.objects[$0.goal] != nil }, name)
            for scene in [back, try reopened(back)] { try expectSameKeys(goals(wearing(.soft, walk.rig.id, scene)), wanted, name) }
        }
        // A copy beside the goals that are there changes nothing about them.
        let beside = try run(high.paste(high.copyObjects(walk.goals), offset: [1, 0, 0]).command, high)
        XCTAssertEqual(beside.clips[clip]?.blockHeels, high.clips[clip]?.blockHeels)
    }

    /// A detached goal still owns the lift on its keys, even if the cut temporarily left
    /// the clip with neither a goal channel nor a foot rotation channel for that side.
    func testCutGoalLowersAfterReopeningWithoutFootKeys() throws {
        let walk = try Walk(), clip = walk.clip, rig = walk.rig.id, goal = walk.goals[0], foot = walk.sides[0].foot
        let high = try wearing(.heeled, rig, walk.bare)
        func track(_ scene: DocumentSnapshot, _ target: TrackTarget) throws -> AnimationTrack {
            try XCTUnwrap(scene.clips[clip]?.tracks.first { $0.target == target })
        }
        func position(_ key: Keyframe) -> SIMD3<Double> {
            guard case .vec3(let p) = key.value else { XCTFail("Expected a goal position"); return .zero }
            return p
        }
        let bare = try track(walk.bare, .objectTranslation(goal)).keyframes
        let lifted = try track(high, .objectTranslation(goal)).keyframes
        XCTAssertEqual(bare.map(\.id), lifted.map(\.id))
        let pair = try XCTUnwrap(zip(bare, lifted).first { simd_distance(position($0.0), position($0.1)) > 1e-4 })
        let lift = position(pair.1) - position(pair.0)
        // Edit a genuinely raised key. Only the original lift should come off after paste.
        let expected = SIMD3<Double>(0.125, 0.25, -0.375)
        var edited = pair.1
        edited.value = .vec3(expected + lift)
        let on = try run(.insertKeyframe(clipID: clip, target: .objectTranslation(goal), keyframe: edited), high)
        let rotation = TrackTarget.jointRotation(rig, foot)
        let ids = Set(try track(on, rotation).keyframes.map(\.id))
        let without = try run(.deleteKeyframes(clipID: clip, keyIDs: ids), on)
        XCTAssertFalse(try XCTUnwrap(without.clips[clip]).tracks.contains { $0.target == rotation })

        func check(_ scene: DocumentSnapshot, reopen: Bool, _ label: String) throws {
            let copy = try scene.copyObjects([goal])
            let cut = try run(scene.cutObjects([goal]), scene)
            let destination = reopen ? try reopened(cut) : cut
            XCTAssertEqual(destination.documentID, copy.sourceID, label)
            let paste = try destination.paste(copy)
            let newGoal = paste.objects[try XCTUnwrap(copy.objects.firstIndex(of: goal))]
            let back = try run(paste.command, destination)
            func sample(_ snapshot: DocumentSnapshot) throws -> Keyframe {
                let keys = try track(snapshot, .objectTranslation(newGoal)).keyframes
                return try XCTUnwrap(keys.first { $0.id == edited.id }, label)
            }
            XCTAssertEqual(try sample(back), edited, label)
            let lowered = try sample(wearing(.soft, rig, back))
            XCTAssertEqual(lowered.tick, edited.tick, label)
            XCTAssertEqual(simd_distance(position(lowered), expected), 0, accuracy: 1e-8, label)
        }
        try check(without, reopen: false, "paste immediately")
        try check(on, reopen: true, "foot rotation survives the cut")
        try check(without, reopen: true, "reopen between cut and paste without foot keys")

        // A second copy, a figure without its block heels, and one that somebody raised by hand get no record.
        let copy = try without.copyObjects([goal]), gone = try reopened(run(without.cutObjects([goal]), without))
        func pasted(_ scene: DocumentSnapshot) throws -> DocumentSnapshot { try run(scene.paste(copy).command, scene) }
        func records(_ scene: DocumentSnapshot) -> [BlockHeel] { scene.clips[clip]?.blockHeels ?? [] }
        XCTAssertEqual(records(gone).count, 1)
        let first = try pasted(gone), second = try pasted(first)
        XCTAssertEqual(records(first).count, 2)
        XCTAssertTrue(records(first).contains(records(gone)[0]), "The other foot keeps its own.")
        XCTAssertEqual(records(second), records(first))
        let flat = try wearing(.soft, rig, gone)
        XCTAssertEqual(records(try pasted(flat)), [])
        XCTAssertEqual(records(try pasted(run(flat.heelHeightCommand(0.03, on: walk.id), flat))), [])
        let history = TransactionHistory(initialSnapshot: gone)
        XCTAssertTrue(try history.commit(command: gone.paste(copy).command).isCommitted)
        XCTAssertEqual(records(history.currentSnapshot).count, 2)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.clips, gone.clips)
    }

    /// A future field in a shift must survive a writable save or trigger the same
    /// read-only protection as other optional data that the reader cannot preserve.
    func testUnknownHeelShiftFieldCannotDisappearOnSave() throws {
        let walk = try Walk(), goal = walk.goals[0]
        let key = Keyframe(tick: 120, value: .vec3([0.125, 0.25, -0.375]), interpolation: .cubicHermite,
                           inTangent: [1, 2, 3], outTangent: [-1, -2, -3])
        let track = AnimationTrack(target: .objectTranslation(goal), keyframes: [key])
        let way = BlockHeel.Shift(key: key.id, tick: key.tick, change: [0, 0.03125, 0], slope: [0, 0.5, 0])
        let heel = BlockHeel(rig: walk.rig.id, foot: walk.sides[0].foot, goal: goal, ways: [way], turns: [])
        var clip = AnimationClip(name: "Heel field", tracks: [track])
        clip.setBlockHeels([heel])
        let path = "clips/\(clip.id.uuidString).json"
        let marker = CanonicalJSONValue.string("keep-me")
        var scene = try wearing(.heeled, walk.rig.id, walk.bare)
        for hasAction in [false, true] {
            clip.action = hasAction ? ActionSettings() : nil
            scene.clips[clip.id] = clip
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
            defer { try? FileManager.default.removeItem(at: url) }
            var manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
            let index = try XCTUnwrap(manifest.inventory.firstIndex { $0.path == path })
            let member = url.appendingPathComponent(path)
            var fields = try CanonicalJSONParser.parseObject(data: Data(contentsOf: member))
            fields["futureClipField"] = marker
            for nested in [false, true] {
                if nested {
                    var record = try XCTUnwrap(fields["blockHeels"]?.arrayValue?.first?.objectValue)
                    var shift = try XCTUnwrap(record["ways"]?.arrayValue?.first?.objectValue)
                    shift["futureShiftField"] = marker
                    record["ways"] = .array([.object(shift)])
                    fields["blockHeels"] = .array([.object(record)])
                }
                // Change only this clip and its inventory entry so the reader sees a valid package.
                let data = try CanonicalJSONEncoder.encode(.object(fields))
                try data.write(to: member)
                manifest.inventory[index] = InventoryEntry(path: path, bytes: UInt64(data.count), sha256: PackageCodec.sha256Hex(data))
                try PackageCodec.encodeManifest(manifest).write(to: url.appendingPathComponent("manifest.json"))
                let loaded = try PackageReader().read(at: url)
                let opened = try XCTUnwrap(loaded.snapshot.clips[clip.id])
                XCTAssertEqual(opened.tracks, [track])
                XCTAssertEqual(opened.blockHeels, [heel])
                XCTAssertEqual(loaded.snapshot.isReadOnly, nested, "Only what would be lost keeps a project from being saved.")
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
                defer { try? FileManager.default.removeItem(at: copy) }
                let options = PackageWriteOptions(isSaveCopy: true)
                if loaded.snapshot.isReadOnly {
                    XCTAssertTrue(nested, "A top-level clip field can be preserved")
                    XCTAssertTrue(loaded.diagnostics.contains { $0.code == "STORAGE_READ_ONLY_UNKNOWN_FIELDS" })
                    XCTAssertThrowsError(try PackageWriter().write(snapshot: loaded.snapshot, to: copy, options: options))
                    continue
                }
                _ = try PackageWriter().write(snapshot: loaded.snapshot, to: copy, options: options)
                let written = try CanonicalJSONParser.parseObject(data: Data(contentsOf: copy.appendingPathComponent(path)))
                XCTAssertEqual(written["futureClipField"], marker)
                if nested {
                    let record = try XCTUnwrap(written["blockHeels"]?.arrayValue?.first?.objectValue)
                    let shift = try XCTUnwrap(record["ways"]?.arrayValue?.first?.objectValue)
                    XCTAssertEqual(shift["futureShiftField"], marker, "Writable clip lost a shift field, action \(hasAction)")
                }
            }
        }
    }

    /// A replacement IK goal owns the original key IDs before saving. Its old goal and
    /// the foot's rotation channel can both be gone by the time the file is written.
    func testReboundHeelGoalKeepsItsTwoTangentsAcrossSave() throws {
        let pair = try Pair(), rig = pair.rigs[0], other = pair.rigs[1], clip = pair.clip
        let bones = try XCTUnwrap(pair.bare.skeletons[rig]), foot = try HumanBones(bones).left.foot
        let ik = try XCTUnwrap(bones.ikConstraints.first { $0.endEffectorJointID == foot })
        let old = try XCTUnwrap(ik.targetObjectID), fresh = ObjectID()
        func track(_ scene: DocumentSnapshot, _ target: TrackTarget) throws -> AnimationTrack {
            try XCTUnwrap(scene.clips[clip]?.tracks.first { $0.target == target })
        }
        let source = try track(pair.bare, .objectTranslation(old))
        let smooth = try run(.applyTrackEasing(clipID: clip, trackID: source.id, preset: .easeInOut), pair.bare)
        let high = try wearing(.heeled, rig, wearing(.heeled, other, smooth))
        let beside = try XCTUnwrap(high.clips[clip]?.blockHeels).filter { $0.rig == other }
        let keys = try track(high, .objectTranslation(old)).keyframes
        // Ease In-Out starts with zero slopes. Keep two different corrections so
        // a single slope inferred from the new segment cannot undo both.
        var a = try XCTUnwrap(keys.first)
        let first = try XCTUnwrap(a.outTangent)
        var b = try XCTUnwrap(keys.dropFirst().first { key in
            zip(first, key.inTangent ?? []).contains { abs($0.0 - $0.1) > 1e-5 }
        })
        let wanted = [1.0, 2.0, 3.0]
        a.outTangent = zip(first, wanted).map { $0.0 + $0.1 }
        b.inTangent = zip(try XCTUnwrap(b.inTangent), wanted).map { $0.0 + $0.1 }
        let goal = try XCTUnwrap(high.objects[old])
        var scene = try run(.deleteObjects(objectIDs: [old], keepChildren: false), high)
        let replacement = SceneObject(id: fresh, name: "New goal", collectionID: goal.collectionID,
                                      parentID: goal.parentID, transform: goal.transform, kind: goal.kind)
        scene = try run(.addObject(object: replacement), scene)
        var changed = try XCTUnwrap(scene.skeletons[rig])
        let index = try XCTUnwrap(changed.ikConstraints.firstIndex { $0.id == ik.id })
        changed.ikConstraints[index].targetObjectID = fresh
        scene = try run(.updateSkeleton(skeleton: changed), scene)
        for key in [a, b] { scene = try run(.insertKeyframe(clipID: clip, target: .objectTranslation(fresh), keyframe: key), scene) }
        let rotation = try track(scene, .jointRotation(rig, foot))
        let trimmed = try run(.deleteKeyframes(clipID: clip, keyIDs: Set(rotation.keyframes.map(\.id))), scene)
        for (label, input) in [("memory", trimmed), ("rotation retained", try reopened(scene)), ("reopened", try reopened(trimmed))] {
            XCTAssertEqual(try track(input, .objectTranslation(fresh)).keyframes, [a, b], label)
            let low = try wearing(.soft, rig, input)
            let result = try track(low, .objectTranslation(fresh)).keyframes
            XCTAssertEqual(result.map(\.id), [a.id, b.id], label)
            for tangent in [result.first?.outTangent, result.last?.inTangent] {
                let values = try XCTUnwrap(tangent, label)
                XCTAssertEqual(values.count, 3, label)
                for (x, y) in zip(values, wanted) { XCTAssertEqual(x, y, accuracy: 1e-8, label) }
            }
            XCTAssertEqual(low.clips[clip]?.blockHeels, beside, label)
            XCTAssertEqual(try self.keys(clip, other, low), try self.keys(clip, other, high), label)
        }
    }

    func testHeelClipProtectsUnknownChannelAndKeyFields() throws {
        let goal = ObjectID(), key = Keyframe(tick: 120, value: .vec3([0, 1, 0]))
        let track = AnimationTrack(target: .objectTranslation(goal), keyframes: [key])
        let shift = BlockHeel.Shift(key: key.id, tick: key.tick, change: [0, 0.03125, 0])
        var clip = AnimationClip(name: "Walk", tracks: [track])
        clip.setBlockHeels([BlockHeel(rig: SkeletonID(), foot: JointID(), goal: goal, ways: [shift], turns: [])])
        let plain = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeClip(clip))
        for location in ["clip", "channel", "key"] {
            var fields = plain, unknown = [String: Data]()
            var channel = try XCTUnwrap(fields["channels"]?.arrayValue?.first?.objectValue)
            var item = try XCTUnwrap(channel["keys"]?.arrayValue?.first?.objectValue)
            let marker = CanonicalJSONValue.string("keep-me")
            if location == "clip" { fields["future"] = marker }
            if location == "channel" { channel["future"] = marker }
            if location == "key" { item["future"] = marker }
            channel["keys"] = .array([.object(item)])
            fields["channels"] = .array([.object(channel)])
            let read = try PackageCodec.decodeClip(from: fields, expectedID: clip.id, unknownOptionalJSON: &unknown)
            XCTAssertEqual(read.clip, clip)
            if !read.losslessUnknowns {
                XCTAssertNotEqual(location, "clip")
                continue
            }
            let saved = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeClip(read.clip, unknownOptionalJSON: unknown))
            XCTAssertEqual(saved, fields, "Writable \(location) must retain its field")
        }
    }

    func testKnownNullHeelSlopeIsNotAnUnknownField() throws {
        let rig = SkeletonID(), foot = JointID(), key = Keyframe(tick: 0, value: .quat(.identity))
        var clip = AnimationClip(name: "Turn", tracks: [AnimationTrack(target: .jointRotation(rig, foot), keyframes: [key])])
        let turn = BlockHeel.Shift(key: key.id, tick: key.tick, change: [0, 0, 0, 1])
        clip.setBlockHeels([BlockHeel(rig: rig, foot: foot, goal: ObjectID(), ways: [], turns: [turn])])
        var fields = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeClip(clip))
        var heel = try XCTUnwrap(fields["blockHeels"]?.arrayValue?.first?.objectValue)
        let shift = try XCTUnwrap(heel["turns"]?.arrayValue?.first?.objectValue)
        for name in ["slope", "futureSlope"] {
            var item = shift, unknown = [String: Data]()
            item[name] = .null
            heel["turns"] = .array([.object(item)])
            fields["blockHeels"] = .array([.object(heel)])
            let read = try PackageCodec.decodeClip(from: fields, expectedID: clip.id, unknownOptionalJSON: &unknown)
            XCTAssertEqual(read.clip, clip)
            XCTAssertEqual(read.losslessUnknowns, name == "slope", name)
        }
    }

    func testHeelTickMatchesKeyTickAndReadsEarlierIntegers() throws {
        let goal = ObjectID(), tick: Int64 = 9_007_199_254_740_993
        let key = Keyframe(tick: tick, value: .vec3([0, 1, 0]))
        var clip = AnimationClip(name: "Walk", tracks: [AnimationTrack(target: .objectTranslation(goal), keyframes: [key])])
        let way = BlockHeel.Shift(key: key.id, tick: tick, change: [0, 0.03125, 0])
        clip.setBlockHeels([BlockHeel(rig: SkeletonID(), foot: JointID(), goal: goal, ways: [way], turns: [])])
        var fields = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeClip(clip))
        var heel = try XCTUnwrap(fields["blockHeels"]?.arrayValue?.first?.objectValue)
        var item = try XCTUnwrap(heel["ways"]?.arrayValue?.first?.objectValue)
        XCTAssertEqual(item["tick"], .string("9007199254740993"))
        for value in [CanonicalJSONValue.int64(tick), .decimalString(tick)] {
            var unknown = [String: Data]()
            item["tick"] = value
            heel["ways"] = .array([.object(item)])
            fields["blockHeels"] = .array([.object(heel)])
            let read = try PackageCodec.decodeClip(from: fields, expectedID: clip.id, unknownOptionalJSON: &unknown)
            XCTAssertTrue(read.losslessUnknowns)
            XCTAssertEqual(read.clip, clip)
        }
        for value in [CanonicalJSONValue.string("01"), .string("-0"), .string("9223372036854775808"), .double(1.5)] {
            var unknown = [String: Data]()
            item["tick"] = value
            heel["ways"] = .array([.object(item)])
            fields["blockHeels"] = .array([.object(heel)])
            XCTAssertThrowsError(try PackageCodec.decodeClip(from: fields, expectedID: clip.id, unknownOptionalJSON: &unknown))
        }
    }

    func testRecordedWalkDistinguishesEditorsThatCannotRemoveItsHeels() throws {
        let walk = try Walk(), high = try wearing(.heeled, walk.rig.id, walk.bare)
        var plain = high
        plain.clips[walk.clip]!.setBlockHeels([])
        func manifest(_ scene: DocumentSnapshot) throws -> PackageManifest {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
            defer { try? FileManager.default.removeItem(at: url) }
            return try PackageWriter().write(snapshot: scene, to: url).manifest
        }
        let old = try manifest(plain), new = try manifest(high)
        XCTAssertEqual(old.minimumReaderVersion, "1.17.0")
        XCTAssertEqual(new.minimumReaderVersion, old.minimumReaderVersion)
        XCTAssertEqual(Set(new.requiredFeatures).subtracting(old.requiredFeatures), ["block-heels.v1"])
    }

    func testFootKeyEditsEitherFailImmediatelyOrRoundTrip() throws {
        let walk = try Walk(), high = try wearing(.heeled, walk.rig.id, walk.bare)
        let clip = try XCTUnwrap(high.clips[walk.clip])
        let target = TrackTarget.jointRotation(walk.rig.id, walk.sides[0].foot)
        let key = try XCTUnwrap(clip.tracks.first { $0.target == target }?.keyframes.first)
        XCTAssertThrowsError(try run(.updateKeyframeTangents(clipID: clip.id, keyID: key.id, interpolation: .cubicHermite), high))
        XCTAssertThrowsError(try run(.updateKeyframeTangents(clipID: clip.id, keyID: key.id, inTangent: .some([1, 2, 3])), high))
        let edit = DocumentCommand.updateKeyframeTangents(clipID: clip.id, keyID: key.id,
                                                          inTangent: .some([1, 2, 3, 4]), outTangent: .some([-1, 2, 0, 0]))
        let edited = try run(edit, high), copy = try reopened(edited)
        XCTAssertEqual(copy.clips[clip.id], edited.clips[clip.id])
        XCTAssertEqual(copy.semanticHash(), edited.semanticHash())
        let low = try wearing(.soft, walk.rig.id, copy)
        XCTAssertEqual(try reopened(low).clips[clip.id], low.clips[clip.id])
    }

    /// The 0.9 clip migration only. A keyed walk needs neither invented lifts nor new key IDs on each open.
    func testOldWalkWithoutHeelRecordsMigratesItsKeysOnce() throws {
        let walk = try Walk(), clip = try XCTUnwrap(walk.bare.clips[walk.clip])
        let path = "clips/\(clip.id.uuidString).json"
        var old = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeClip(clip))
        let tracks = try XCTUnwrap(old.removeValue(forKey: "channels")?.arrayValue)
        old["action"] = nil
        old["ticksPerSecond"] = nil
        old["tracks"] = .array(try tracks.map { channel in
            var track = try XCTUnwrap(channel.objectValue)
            let keys = try XCTUnwrap(track["keys"]?.arrayValue)
            track["keys"] = .array(try keys.map { raw in
                var key = try XCTUnwrap(raw.objectValue)
                key["id"] = nil
                let text = try XCTUnwrap(key["tick"]?.stringValue)
                key["tick"] = .int64(try XCTUnwrap(Int64(text)))
                return .object(key)
            })
            return .object(track)
        })
        let result = try PackageMigration.migrateToCurrent(manifestDict: [
            "format": .string(PolyStorageModule.packageFormatTag), "major": .int64(0), "minor": .int64(9)
        ], jsonMembers: [path: old])
        XCTAssertTrue(result.wasMigrated)
        var unknown = [String: Data]()
        let read = try PackageCodec.decodeClip(from: XCTUnwrap(result.jsonMembers[path]), expectedID: clip.id, unknownOptionalJSON: &unknown)
        XCTAssertTrue(read.losslessUnknowns)
        XCTAssertNil(read.clip.blockHeels)
        XCTAssertEqual(read.clip.tracks.count, clip.tracks.count)
        for (a, b) in zip(read.clip.tracks, clip.tracks) {
            XCTAssertEqual(a.keyframes.map(\.tick), b.keyframes.map(\.tick))
            XCTAssertEqual(a.keyframes.map(\.value), b.keyframes.map(\.value))
            XCTAssertEqual(a.keyframes.map(\.id), b.keyframes.map { PackageCodec.deterministicKeyID(trackID: b.id, tick: $0.tick) })
        }
        let saved = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeClip(read.clip))
        XCTAssertNil(saved["blockHeels"])
        XCTAssertEqual(try PackageCodec.decodeClip(from: saved, expectedID: clip.id, unknownOptionalJSON: &unknown).clip, read.clip)
    }

    /// A baked clip has a key on every frame. Each one knows what the heels added to it, whatever the layers made of the time.
    func testBakedKeysOwnWhatTheirHeelsAdded() throws {
        let pair = try Pair(), clip = pair.clip, rig = pair.rigs[0], other = pair.rigs[1]
        /// Every third key of one figure, held or as it was.
        func sparse(_ mode: InterpolationMode?) -> DocumentSnapshot {
            var scene = pair.bare
            for t in scene.clips[clip]!.tracks.indices {
                let all = scene.clips[clip]!.tracks[t].keyframes
                scene.clips[clip]!.tracks[t].keyframes = all.indices.filter { $0 % 3 == 0 || $0 == all.count - 1 }.map { var key = all[$0]; if let mode { key.interpolation = mode }; return key }
            }
            return scene
        }
        typealias Layers = (inout ActionSettings, inout AnimationClip) -> Void
        func layered(_ change: @escaping Layers) -> (inout AnimationClip) -> Void { { clip in var action = clip.layered(); change(&action, &clip); clip.action = action } }
        let span = pair.bare.clips[clip]!.endTick - pair.bare.clips[clip]!.startTick, frames = pair.bare.clips[clip]!.endFrame
        let half = TimeClock.ticksPerSecond / 60, twice: Layers = { $0.layers[0].strips[0].end += span; $1.endFrame += frames }
        func late(_ keys: DocumentSnapshot) -> DocumentSnapshot { var scene = keys; for t in scene.clips[clip]!.tracks.indices { for k in scene.clips[clip]!.tracks[t].keyframes.indices { scene.clips[clip]!.tracks[t].keyframes[k].tick += half } }; return scene }
        let cases: [(String, DocumentSnapshot, (inout AnimationClip) -> Void)] = [
            ("plain", pair.bare, { _ in }), ("sparse", sparse(nil), { _ in }), ("held", sparse(.step), { _ in }), ("linear", sparse(.linear), { _ in }), ("late", late(pair.bare), { _ in }),
            ("half speed", pair.bare, layered(twice)), ("reversed", pair.bare, layered { action, _ in action.layers[0].strips[0].reversed = true }),
            ("half speed, sparse", sparse(nil), layered(twice)), ("twice as fast", pair.bare, layered { action, _ in action.layers[0].strips[0].repeats = 2 }),
            ("a part, later", pair.bare, layered { action, _ in action.layers[0].strips[0].sourceStart += span / 4; action.layers[0].strips[0].start += span / 3 }),
            ("half there", pair.bare, layered { action, _ in action.layers[0].strips[0].influence = 0.5 }),
            ("fading", pair.bare, layered { action, _ in action.layers[0].strips[0].blendIn = span / 2; action.layers[0].strips[0].blendOut = span / 4 }),
            ("one over the other", pair.bare, layered { action, clip in
                var strip = ActionStrip(clip: clip, start: clip.startTick + span / 3)
                (strip.reversed, strip.blendIn) = (true, span / 3)
                action.layers.append(ActionLayer(name: "Over", strips: [strip]))
                clip.endFrame += frames / 3
            }),
        ]
        for (name, bare, change) in cases {
            func baked(_ scene: DocumentSnapshot) throws -> (scene: DocumentSnapshot, clip: ClipID) {
                var scene = scene
                change(&scene.clips[clip]!)
                scene.clips[clip]!.terminalKeyFrame = nil
                let made = try AnimationEvaluator.bakedAction(snapshot: scene, clipID: clip)
                return (try run(.createClip(clip: made), scene), made.id)
            }
            let flat = try baked(bare), one = try baked(wearing(.heeled, rig, bare)), both = try baked(wearing(.heeled, other, wearing(.heeled, rig, bare)))
            XCTAssertNil(flat.scene.clips[flat.clip]?.blockHeels, name)
            try expectOwnKeys(one.clip, [rig], one.scene, name)
            try expectOwnKeys(both.clip, pair.rigs, both.scene, name)
            try expectSameKeys(keys(one.clip, other, one.scene), keys(flat.clip, other, flat.scene), name + ", beside")
            for scene in [both.scene, try reopened(both.scene)] {
                let first = try wearing(.soft, rig, scene), last = try wearing(.soft, other, first)
                try expectSameGoals(both.clip, rig, first, flat.clip, flat.scene, name)
                try expectSameKeys(keys(both.clip, other, first), keys(both.clip, other, scene), name + ", other still on heels")
                try expectSameGoals(both.clip, other, last, flat.clip, flat.scene, name)
                XCTAssertNil(last.clips[both.clip]?.blockHeels, name)
            }
            try expectSameGoals(one.clip, rig, wearing(.soft, rig, one.scene), flat.clip, flat.scene, name)
        }
    }

    /// The goals and feet of a figure stand at every key as they do in the clip that never had heels.
    private func expectSameGoals(_ clip: ClipID, _ rig: SkeletonID, _ scene: DocumentSnapshot, _ flatClip: ClipID, _ flat: DocumentSnapshot, _ name: String, line: UInt = #line) throws {
        let targets = try XCTUnwrap(flat.skeletons[rig]).ikConstraints.flatMap { [$0.targetObjectID.map { TrackTarget.objectTranslation($0) }, .jointRotation(rig, $0.endEffectorJointID)].compactMap { $0 } }
        func all(_ clip: ClipID, _ scene: DocumentSnapshot) -> [[Keyframe]] { targets.map { target in scene.clips[clip]!.tracks.filter { $0.target == target }.flatMap(\.keyframes) } }
        expectSameKeys(all(clip, scene), all(flatClip, flat), name, limit: 1e-5, line: line)
    }

    /// A clip that only plays another one has no keys and no record of its own. Its bake has both.
    func testABakeKnowsTheHeelsOfTheClipsItPlays() throws {
        let walk = try Walk(), rig = walk.rig.id
        func baked(_ scene: DocumentSnapshot) throws -> (scene: DocumentSnapshot, clip: ClipID) {
            var scene = scene, strip = ActionStrip(clip: scene.clips[walk.clip]!)
            strip.end += strip.end - strip.start
            let show = AnimationClip(name: "Show", fps: scene.clips[walk.clip]!.fps, startFrame: 0, endFrame: scene.clips[walk.clip]!.endFrame * 2, action: ActionSettings(layers: [ActionLayer(name: "Walk", strips: [strip])]))
            scene = try run(.createClip(clip: show), scene)
            XCTAssertNil(scene.clips[show.id]?.blockHeels)
            let made = try AnimationEvaluator.bakedAction(snapshot: scene, clipID: show.id)
            return (try run(.createClip(clip: made), scene), made.id)
        }
        let flat = try baked(walk.bare), high = try baked(wearing(.heeled, rig, walk.bare))
        try expectOwnKeys(high.clip, [rig], high.scene, "played")
        for scene in [high.scene, try reopened(high.scene)] { try expectSameGoals(high.clip, rig, wearing(.soft, rig, scene), flat.clip, flat.scene, "played") }
        // Feet that lost their goals keep what the heels did to their own keys.
        func loose(_ scene: DocumentSnapshot) throws -> (scene: DocumentSnapshot, clip: ClipID) { try baked(run(.deleteObjects(objectIDs: walk.goals, keepChildren: false), scene)) }
        let alone = try loose(walk.bare), raised = try loose(wearing(.heeled, rig, walk.bare))
        XCTAssertEqual(raised.scene.clips[raised.clip]?.blockHeels?.map(\.ways.count), [0, 0])
        try expectSameKeys(keys(raised.clip, rig, wearing(.soft, rig, raised.scene)), keys(alone.clip, rig, alone.scene), "no goals", limit: 1e-5)
        XCTAssertNil(try AnimationEvaluator.bakedAction(snapshot: high.scene, clipID: walk.clip, inWorld: true).blockHeels)
        // Something that is locked stands in no way, and the scene itself stays as it was.
        var locked = try wearing(.heeled, rig, walk.bare)
        locked.objects[walk.goals[0]]!.locked = true
        let made = try AnimationEvaluator.bakedAction(snapshot: locked, clipID: walk.clip)
        XCTAssertEqual(made.blockHeels?.map(\.ways.count), made.blockHeels?.map(\.turns.count))
        XCTAssertEqual(made.blockHeels?.count, 2)
    }

    /// A move of a file whose keys were moved or taken out in it: each new key owns what the file says about the key it was.
    func testReplacedKeysOwnWhatTheirHeelsAdded() throws {
        let walk = try Walk(), clip = walk.clip, rig = walk.rig.id, url = URL(fileURLWithPath: "/Hero.macpoly")
        func edited(_ scene: DocumentSnapshot) -> DocumentSnapshot {
            var scene = scene
            for t in scene.clips[clip]!.tracks.indices where walk.sides.contains(where: { scene.clips[clip]!.tracks[t].target == .jointRotation(rig, $0.foot) }) {
                scene.clips[clip]!.tracks[t].keyframes.removeSubrange(5...6)
                scene.clips[clip]!.tracks[t].keyframes[4].tick += TimeClock.ticksPerSecond / 15
            }
            return scene
        }
        func replaced(_ scene: DocumentSnapshot) throws -> DocumentSnapshot {
            let result = try XCTUnwrap(scene.rememberingImport(of: url).replacingImport(with: edited(scene).rememberingImport(of: url)))
            XCTAssertEqual(result.figures.first?.updatedMoves.count, 1)
            return result.snapshot
        }
        let high = try wearing(.heeled, rig, walk.bare), next = try replaced(high), file = try XCTUnwrap(edited(high).clips[clip]), made = try XCTUnwrap(next.clips[clip])
        for heel in try XCTUnwrap(made.blockHeels) {
            let target = TrackTarget.jointRotation(rig, heel.foot), were = try XCTUnwrap(file.tracks.first { $0.target == target }).keyframes, are = try XCTUnwrap(made.tracks.first { $0.target == target }).keyframes
            let said = Dictionary(uniqueKeysWithValues: try XCTUnwrap(file.blockHeels?.first { $0.foot == heel.foot }).turns.map { ($0.key, $0) }), says = Dictionary(uniqueKeysWithValues: heel.turns.map { ($0.key, $0) })
            XCTAssertTrue(Set(were.map(\.id)).isDisjoint(with: are.map(\.id)))
            for (old, new) in zip(were, are) { XCTAssertEqual(says[new.id]?.change, try XCTUnwrap(said[old.id]).change) }
            XCTAssertEqual(heel.turns.count, said.count)
        }
        let wanted = try keys(clip, rig, replaced(walk.bare))
        for scene in [next, try reopened(next)] { try expectSameKeys(keys(clip, rig, wearing(.soft, rig, scene)), wanted, "replaced") }
    }

    /// A file whose bones use other axes changes how the shin sees its foot. What heels turned the foot back by goes along, whichever side keeps its body.
    func testReplacedAxesKeepWhatHeelsTurned() throws {
        let pair = try Pair(), clip = pair.clip, rig = pair.rigs[0], other = pair.rigs[1], figure = pair.ids[0], url = URL(fileURLWithPath: "/Hero.macpoly"), human = try HumanBones(XCTUnwrap(pair.bare.skeletons[rig]))
        let feet = [human.left, human.right], own = ClipID(), over = ClipID()
        /// The same figure and the same motion with some bones on other axes.
        func reaxed(_ scene: DocumentSnapshot, _ axes: [JointID: Quatd]) throws -> DocumentSnapshot {
            var scene = scene, bones = try XCTUnwrap(scene.skeletons[rig])
            let above = Dictionary(uniqueKeysWithValues: bones.joints.map { ($0.id, $0.parentJointID.flatMap { axes[$0] } ?? .identity) })
            for i in bones.joints.indices {
                let id = bones.joints[i].id, rest = bones.joints[i].restLocalTransform
                bones.joints[i].restLocalTransform = Transform(translation: above[id]!.inverse.rotate(rest.translation), rotation: above[id]!.inverse * rest.rotation * (axes[id] ?? .identity), scale: rest.scale)
            }
            bones.recomputeInverseBindMatrices()
            // A bone whose tail points elsewhere now is not connected to the next one any more.
            bones.rigAuthoring?.connectedJoints?.removeAll { id in bones.joints.first { $0.id == id }?.parentJointID.flatMap { axes[$0] }.map { simd_distance($0.rotate([0, 1, 0]), [0, 1, 0]) > 1e-9 } ?? false }
            scene.skeletons[rig] = bones
            for (id, var clip) in scene.clips {
                for t in clip.tracks.indices {
                    for k in clip.tracks[t].keyframes.indices {
                        switch (clip.tracks[t].target, clip.tracks[t].keyframes[k].value) {
                        case (.jointTranslation(rig, let bone), .vec3(let v)): clip.tracks[t].keyframes[k].value = .vec3(above[bone]!.inverse.rotate(v))
                        case (.jointRotation(rig, let bone), .quat(let q)): clip.tracks[t].keyframes[k].value = .quat(above[bone]!.inverse * q * (axes[bone] ?? .identity))
                        default: break
                        }
                    }
                }
                clip.setBlockHeels((clip.blockHeels ?? []).map { heel in
                    guard heel.rig == rig, let shin = above[heel.foot] else { return heel }
                    var heel = heel
                    for i in heel.turns.indices {
                        let was = heel.turns[i].change, q = shin.inverse * Quatd(x: was[0], y: was[1], z: was[2], w: was[3]) * shin
                        heel.turns[i].change = [q.x, q.y, q.z, q.w]
                    }
                    return heel
                })
                scene.clips[id] = clip
            }
            return scene
        }
        /// A thigh that swings further makes the walk of the file a new one.
        func swung(_ scene: DocumentSnapshot, _ clip: ClipID, by degrees: Double) throws -> DocumentSnapshot {
            var scene = scene
            let t = try XCTUnwrap(scene.clips[clip]?.tracks.firstIndex { $0.target == .jointRotation(rig, feet[0].thigh) })
            for k in scene.clips[clip]!.tracks[t].keyframes.indices {
                if case .quat(let q) = scene.clips[clip]!.tracks[t].keyframes[k].value { scene.clips[clip]!.tracks[t].keyframes[k].value = .quat(Quatd(axis: human.side, angleDegrees: degrees) * q) }
            }
            return scene
        }
        /// The scene has a move of its own beside that of the file, which `isLaid` also lays over another one.
        func withOwn(_ scene: DocumentSnapshot, isLaid: Bool) throws -> DocumentSnapshot {
            var scene = scene
            let walk = try XCTUnwrap(scene.clips[clip])
            var mine = AnimationClip(id: own, name: "Own", fps: walk.fps, startFrame: walk.startFrame, endFrame: walk.endFrame, terminalKeyFrame: walk.terminalKeyFrame, tracks: walk.tracks)
            mine.setBlockHeels(walk.blockHeels ?? [])
            scene.clips[own] = mine
            scene = try swung(scene, own, by: 5)
            guard isLaid else { return scene }
            var strip = ActionStrip(clip: scene.clips[own]!)
            strip.mix = .add
            return try run(.createClip(clip: AnimationClip(id: over, name: "Over", fps: walk.fps, startFrame: walk.startFrame, endFrame: walk.endFrame, action: ActionSettings(layers: [ActionLayer(name: "Own", strips: [strip])]))), scene)
        }
        /// The top of the head was shaped here after the import.
        func shaped(_ scene: DocumentSnapshot) throws -> DocumentSnapshot {
            var scene = scene
            let id = try XCTUnwrap(scene.objects[figure]?.kind.meshData?.meshID), mesh = try XCTUnwrap(scene.meshes[id])
            var points = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
            let top = try XCTUnwrap(points.indices.max { points[$0].y < points[$1].y })
            points[top].y += 0.01
            scene.meshes[id] = try XCTUnwrap(mesh.bent(to: points))
            return scene
        }
        func feetKeys(_ id: ClipID, _ scene: DocumentSnapshot) throws -> [[Int64: Quatd]] {
            try feet.map { side in Dictionary(uniqueKeysWithValues: try XCTUnwrap(scene.clips[id]?.tracks.first { $0.target == .jointRotation(rig, side.foot) }).keyframes.compactMap { key in if case .quat(let q) = key.value { (key.tick, q) } else { nil } }) }
        }
        func turns(_ id: ClipID, _ scene: DocumentSnapshot) throws -> [[Int64: Quatd]] {
            try feet.map { side in Dictionary(uniqueKeysWithValues: try XCTUnwrap(scene.clips[id]?.blockHeels?.first { $0.rig == rig && $0.foot == side.foot }).turns.map { ($0.tick, Quatd(x: $0.change[0], y: $0.change[1], z: $0.change[2], w: $0.change[3])) }) }
        }
        func expectSame(_ a: [[Int64: Quatd]], _ b: [[Int64: Quatd]], _ name: String, line: UInt = #line) {
            XCTAssertEqual(a.map { $0.keys.sorted() }, b.map { $0.keys.sorted() }, name, line: line)
            XCTAssertFalse(a.contains(where: \.isEmpty), name, line: line)
            XCTAssertLessThan(zip(a, b).flatMap { a, b in a.map { $1.angularDistanceRadians(to: b[$0] ?? .identity) } }.max() ?? .infinity, 1e-6, name, line: line)
        }
        let high = try wearing(.heeled, other, wearing(.heeled, rig, pair.bare)), y = Quatd(axis: [0, 1, 0], angleDegrees: 90), z = Quatd(axis: [0, 0, 1], angleDegrees: 90)
        let shins = Dictionary(uniqueKeysWithValues: feet.map { ($0.shin, y) }), mixed = Dictionary(uniqueKeysWithValues: feet.flatMap { [($0.shin, y), ($0.foot, z)] })
        for (axesName, axes) in [("same axes", [:]), ("shins", shins), ("shins and feet", mixed)] as [(String, [JointID: Quatd])] {
            for (way, from, to) in [("there", [:], axes), ("back", axes, [:])] as [(String, [JointID: Quatd], [JointID: Quatd])] where way == "there" || !axes.isEmpty {
                for (body, isKept, isLaid) in [("new body", false, false), ("own body", true, false), ("laid over", false, true)] where !isLaid || axes.count == mixed.count {
                    let name = "\(axesName), \(way), \(body)"
                    func scene(_ start: DocumentSnapshot) throws -> DocumentSnapshot { let made = try withOwn(reaxed(start, from), isLaid: isLaid).rememberingImport(of: url); return isKept ? try shaped(made) : made }
                    func file(_ start: DocumentSnapshot) throws -> DocumentSnapshot { let made = try reaxed(swung(start, clip, by: 3), to); return (isKept || axes.isEmpty ? try shaped(shaped(made)) : made).rememberingImport(of: url) }
                    func replaced(_ scene: DocumentSnapshot, by start: DocumentSnapshot) throws -> ImportReplacement { try XCTUnwrap(scene.replacingImport(with: file(start), edited: isKept ? .keep : .replace)) }
                    let before = try scene(high), result = try replaced(before, by: high), flat = try replaced(scene(pair.bare), by: pair.bare).snapshot, report = try XCTUnwrap(result.figures.first { $0.id == figure })
                    XCTAssertEqual(report.hasNewBody, !isKept, name)
                    XCTAssertEqual(report.hasNewRest, !isKept && !axes.isEmpty, name)
                    XCTAssertEqual(report.updatedMoves.count, 1, name)
                    let next = result.snapshot, target = try withOwn(reaxed(high, isKept ? from : to), isLaid: false)
                    if !isLaid {
                        // The keys of the feet and their records stand on the same axes.
                        for id in [clip, own] {
                            expectSame(try feetKeys(id, next), try feetKeys(id, target), name)
                            expectSame(try turns(id, next), try turns(id, target), name + ", record")
                        }
                    }
                    if isKept || axes.isEmpty { XCTAssertEqual(next.clips[own], before.clips[own], name) }
                    for scene in [next, try reopened(next)] {
                        let off = try wearing(.soft, rig, scene)
                        for id in [clip, own] {
                            // Toes of a move that holds only differences do not come back from heels, whatever its axes.
                            if isLaid { expectSame(try feetKeys(id, off), try feetKeys(id, flat), name) } else { try expectSameKeys(keys(id, rig, off), keys(id, rig, flat), name) }
                            // The figure beside it keeps its bones, its keys and its records.
                            XCTAssertEqual(try keys(id, other, off), try keys(id, other, before), name)
                            XCTAssertEqual(off.clips[id]?.blockHeels, before.clips[id]?.blockHeels?.filter { $0.rig == other }, name)
                        }
                        XCTAssertEqual(off.skeletons[other], before.skeletons[other], name)
                    }
                    let history = TransactionHistory(initialSnapshot: before)
                    XCTAssertTrue(try history.commit(command: result.command()).isCommitted, name)
                    XCTAssertEqual(history.currentSnapshot.clips, next.clips, name)
                    _ = try history.undo().get()
                    XCTAssertEqual(history.currentSnapshot.clips, before.clips, name)
                    XCTAssertEqual(history.currentSnapshot.skeletons, before.skeletons, name)
                    _ = try history.redo().get()
                    XCTAssertEqual(history.currentSnapshot.clips, next.clips, name)
                }
            }
        }
    }

    /// A bare figure that walks. It can be larger, with longer legs, and its shins and feet can have other axes.
    private func walker(_ id: ObjectID, isLarge: Bool = false, isTurned: Bool = false, in scene: DocumentSnapshot, name: String = "Hero") throws -> DocumentSnapshot {
        var body = CharacterBody(.hero, detail: .lowPoly)
        if isLarge { (body.height, body.legs, body.width) = (1.9, 0.52, 1.1) }
        var scene = try run(scene.characterCommand(body, name: name, objectID: id, expressions: false, blinks: false, moves: .init(moves: [.walk])).command, scene)
        guard isTurned else { return scene }
        let rig = try XCTUnwrap(scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID), human = try HumanBones(XCTUnwrap(scene.skeletons[rig]))
        let axes = Dictionary(uniqueKeysWithValues: [human.left, human.right].flatMap { [($0.shin, Quatd(axis: [0, 1, 0], angleDegrees: 90)), ($0.foot, Quatd(axis: [0, 0, 1], angleDegrees: 90))] })
        var bones = human.skeleton
        let above = Dictionary(uniqueKeysWithValues: bones.joints.map { ($0.id, $0.parentJointID.flatMap { axes[$0] } ?? .identity) })
        for i in bones.joints.indices {
            let id = bones.joints[i].id, rest = bones.joints[i].restLocalTransform
            bones.joints[i].restLocalTransform = Transform(translation: above[id]!.inverse.rotate(rest.translation), rotation: above[id]!.inverse * rest.rotation * (axes[id] ?? .identity), scale: rest.scale)
        }
        bones.recomputeInverseBindMatrices()
        // The toes are no longer at the tail of a foot that lies on its side.
        bones.rigAuthoring?.connectedJoints?.removeAll { id in bones.joints.first { $0.id == id }?.parentJointID.flatMap { axes[$0] }.map { simd_distance($0.rotate([0, 1, 0]), [0, 1, 0]) > 1e-9 } ?? false }
        scene.skeletons[rig] = bones
        for (id, var clip) in scene.clips {
            for t in clip.tracks.indices {
                guard case .jointRotation(rig, let bone) = clip.tracks[t].target else { continue }
                for k in clip.tracks[t].keyframes.indices { if case .quat(let q) = clip.tracks[t].keyframes[k].value { clip.tracks[t].keyframes[k].value = .quat(above[bone]!.inverse * q * (axes[bone] ?? .identity)) } }
            }
            scene.clips[id] = clip
        }
        return scene
    }

    /// A figure on block heels gets a changed body from a file, whose feet are flat as ever. It stands on its heels again, and without boots it is where it would be if it had never worn them.
    func testABodyWithFlatFeetStandsOnItsHeels() throws {
        let figure = ObjectID(), beside = ObjectID(), own = ClipID(), url = URL(fileURLWithPath: "/Hero.macpoly"), empty = DocumentSnapshot.makeEmpty()
        func rig(_ scene: DocumentSnapshot, _ id: ObjectID) throws -> SkeletonID { try XCTUnwrap(scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID) }
        func dressed(_ scene: DocumentSnapshot, _ boot: Garment.BootShape, _ id: ObjectID? = nil) throws -> DocumentSnapshot {
            try run(scene.dressCommand([Garment(.shirt), Garment(.trousers), Garment(.boots, boot: boot)], on: id ?? figure).command, scene)
        }
        func piece(_ kind: Garment.Kind, _ scene: DocumentSnapshot) throws -> ObjectID { try XCTUnwrap(scene.garments(on: figure).first { scene.objects[$0]?.garment?.kind == kind }) }
        func mesh(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> MeshHandle { try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }) }
        /// Meters between the points of two shapes.
        func drift(_ a: MeshHandle, _ b: MeshHandle) -> Double { a.vertexCount == b.vertexCount ? zip(a.vertices, b.vertices).map { simd_distance(SIMD3<Double>(pgVec3d: $0.position), SIMD3<Double>(pgVec3d: $1.position)) }.max() ?? 0 : .infinity }
        /// Meters between the joints of two figures over a whole clip, as they stand in the world.
        func far(_ a: DocumentSnapshot, _ b: DocumentSnapshot, _ clip: ClipID, _ id: ObjectID) throws -> Double {
            let a = try SkeletonMotion(XCTUnwrap(a.clips[clip]), of: rig(a, id), in: a, loops: false).poses, b = try SkeletonMotion(XCTUnwrap(b.clips[clip]), of: rig(b, id), in: b, loops: false).poses
            XCTAssertEqual(a.count, b.count)
            return zip(a, b).flatMap { a, b in zip(a.places, b.places).map { simd_distance($0, $1) } }.max() ?? .infinity
        }
        func replaced(_ scene: DocumentSnapshot, by file: DocumentSnapshot) throws -> ImportReplacement { try XCTUnwrap(scene.replacingImport(with: file, edited: .replace)) }
        for (name, isOther) in [("there", false), ("back", true)] {
            let bare = try walker(beside, in: walker(figure, isLarge: isOther, isTurned: isOther, in: empty).rememberingImport(of: url), name: "Beside"), file = try walker(ObjectID(), isLarge: !isOther, isTurned: !isOther, in: empty).rememberingImport(of: url)
            /// A move that was made here, on heels or not. Afterwards somebody puts one foot further in it.
            func start(_ boot: Garment.BootShape) throws -> DocumentSnapshot {
                var scene = try dressed(dressed(bare, boot), .heeled, beside)
                let walk = try XCTUnwrap(scene.clips.values.first { $0.name.hasPrefix("Hero") }), goal = try XCTUnwrap(scene.skeletons[rig(scene, figure)]?.ikConstraints.first { $0.endEffectorJointID == (try? HumanBones(scene.skeletons[rig(scene, figure)]!))?.left.foot }?.targetObjectID)
                var mine = AnimationClip(id: own, name: "Own", fps: walk.fps, startFrame: walk.startFrame, endFrame: walk.endFrame, terminalKeyFrame: walk.terminalKeyFrame, tracks: walk.tracks)
                mine.setBlockHeels(walk.blockHeels ?? [])
                let t = try XCTUnwrap(mine.tracks.firstIndex { $0.target == .objectTranslation(goal) })
                for k in 4...7 { if case .vec3(let place) = mine.tracks[t].keyframes[k].value { mine.tracks[t].keyframes[k].value = .vec3(place + [0.02, 0.01, 0]) } }
                scene.clips[own] = mine
                return scene
            }
            let on = try start(.heeled), flat = try start(.soft), other = try XCTUnwrap(on.clips.values.first { $0.name.hasPrefix("Beside") }).id
            let result = try replaced(on, by: file), next = result.snapshot, plain = try replaced(flat, by: file).snapshot, fresh = try dressed(plain, .heeled)
            XCTAssertEqual(result.figures.first { $0.id == figure }?.refitted.count, 3, name)
            XCTAssertGreaterThan(try next.heelHeight(of: figure).height, 0.02, name)
            XCTAssertEqual(try next.heelHeight(of: figure).height, try fresh.heelHeight(of: figure).height, accuracy: 1e-6, name)
            for (place, scene) in [("memory", next), ("disk", try reopened(next))] {
                XCTAssertLessThan(try far(scene, fresh, own, figure), 1e-5, "\(name), \(place), on heels")
                let off = try dressed(scene, .soft)
                XCTAssertLessThan(try far(off, plain, own, figure), 1e-5, "\(name), \(place), boots off")
                XCTAssertEqual(try off.heelHeight(of: figure).height, 0, name)
                for clip in off.clips.values { XCTAssertFalse(try clip.blockHeels?.contains { $0.rig == (try rig(off, figure)) } ?? false, "\(name), \(clip.name)") }
                for (a, b) in [(scene, fresh), (off, plain)] {
                    XCTAssertLessThan(try drift(mesh(figure, a), mesh(figure, b)), 1e-6, name)
                    for kind in [Garment.Kind.shirt, .trousers, .boots] { XCTAssertLessThan(try drift(mesh(piece(kind, a), a), mesh(piece(kind, b), b)), 1e-6, "\(name), \(place), \(kind)") }
                }
                // The figure beside it stays on its own heels.
                let theirs = try rig(on, beside)
                for scene in [scene, off] {
                    XCTAssertEqual(scene.skeletons[theirs], on.skeletons[theirs], name)
                    XCTAssertEqual(scene.clips[other], on.clips[other], name)
                    for id in [beside] + on.garments(on: beside) { XCTAssertEqual(scene.objects[id], on.objects[id], name); XCTAssertEqual(try mesh(id, scene).importHash, try mesh(id, on).importHash, name) }
                }
            }
            let history = TransactionHistory(initialSnapshot: on)
            XCTAssertTrue(try history.commit(command: result.command()).isCommitted, name)
            XCTAssertEqual(history.currentSnapshot.clips, next.clips, name)
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.clips, on.clips, name)
            XCTAssertEqual(history.currentSnapshot.skeletons, on.skeletons, name)
            XCTAssertEqual(history.currentSnapshot.objects, on.objects, name)
            XCTAssertEqual(history.currentSnapshot.meshes.mapValues(\.importHash), on.meshes.mapValues(\.importHash), name)
        }

        // The body of the file is as large as ever, only the axes of its feet are others. So nothing worn may change its shape, whether settings, a hand or somebody else made it.
        let file = try walker(ObjectID(), isTurned: true, in: empty).rememberingImport(of: url)
        var body = try walker(figure, in: empty).rememberingImport(of: url)
        body = try dressed(body, .heeled)
        // Boots that somebody widened, and cloth on the same bones that no setting knows.
        let boots = try piece(.boots, body), shirt = try piece(.shirt, body), cloth = ObjectID(), wide = try mesh(boots, body)
        body = try run(.replaceMesh(meshID: wide.meshID, newMesh: XCTUnwrap(wide.bent(to: wide.vertices.map { SIMD3<Double>(pgVec3d: $0.position) * SIMD3(1.04, 1, 1) })), label: "Widen"), body)
        var strange = try XCTUnwrap(body.objects[shirt])
        let copy = try mesh(shirt, body).clone(withNewID: MeshID())
        guard case .mesh(var data) = strange.kind else { return XCTFail("The shirt is no mesh.") }
        data.meshID = copy.meshID
        strange = SceneObject(id: cloth, name: "Cloth from elsewhere", collectionID: strange.collectionID, parentID: strange.parentID, transform: strange.transform, kind: .mesh(data))
        body = try run(.addObject(object: strange, mesh: copy, meshName: "Cloth"), body)
        let before = Dictionary(uniqueKeysWithValues: try body.objectOrder.filter { body.objects[$0]?.kind.meshData != nil }.map { ($0, try mesh($0, body).importHash) })
        // A height that somebody chose after the boots went on stays, too.
        for height in [nil, 0.045] {
            let scene = try height.map { try run(body.heelHeightCommand($0, on: figure), body) } ?? body, result = try replaced(scene, by: file), next = result.snapshot, name = "\(height ?? 0)"
            XCTAssertTrue(result.figures.first?.movedAlong.contains("Cloth from elsewhere") == true, name)
            XCTAssertEqual(try next.heelHeight(of: figure).height, try scene.heelHeight(of: figure).height, accuracy: 1e-4, name)
            for id in scene.objectOrder where id != figure && scene.objects[id]?.kind.meshData != nil {
                XCTAssertLessThan(try drift(mesh(id, next), mesh(id, scene)), 1e-4, "\(name), \(scene.objects[id]!.name)")
                XCTAssertEqual(next.objects[id]?.garment, scene.objects[id]?.garment, name)
                XCTAssertEqual(next.objects[id]?.kind.meshData?.skinBinding, scene.objects[id]?.kind.meshData?.skinBinding, name)
            }
            XCTAssertEqual(try reopened(next).clips, next.clips, name)
        }
        for (id, hash) in before { XCTAssertEqual(try mesh(id, body).importHash, hash, "The scene before is not touched.") }
    }

    /// Two figures of one file share a clip here. Each gets its own heels back, and a clip that moves neither stays as it is. A locked goal stops it all with a reason.
    func testTwoFiguresWithFlatFeetStandOnTheirHeels() throws {
        let ids = [ObjectID(), ObjectID()], both = ClipID(), url = URL(fileURLWithPath: "/Two.macpoly"), prop = ObjectID()
        func two(_ ids: [ObjectID], isLarge: Bool) throws -> DocumentSnapshot { try walker(ids[1], isLarge: !isLarge, isTurned: isLarge, in: walker(ids[0], isLarge: isLarge, isTurned: isLarge, in: .makeEmpty(), name: "One"), name: "Two").rememberingImport(of: url) }
        var bare = try two(ids, isLarge: false)
        let file = try two([ObjectID(), ObjectID()], isLarge: true), rigs = try ids.map { try XCTUnwrap(bare.objects[$0]?.kind.meshData?.skinBinding?.skeletonID) }
        let home = try XCTUnwrap(bare.objects[ids[0]]).collectionID
        bare = try run(.addObject(object: SceneObject(id: prop, name: "Lamp", collectionID: home, kind: .empty)), bare)
        let sway = AnimationClip(name: "Sway", fps: 30, startFrame: 0, endFrame: 30, tracks: [AnimationTrack(target: .objectTranslation(prop), keyframes: [Keyframe(tick: 0, value: .vec3([1, 2, 3])), Keyframe(tick: TimeClock.frameToTicks(frame: 30, fps: 30), value: .vec3([2, 2, 3]))])])
        bare = try run(.createClip(clip: sway), bare)
        /// `boots` says what each figure wears.
        func start(_ boots: [Garment.BootShape]) throws -> DocumentSnapshot {
            var scene = try wearing(boots[1], rigs[1], wearing(boots[0], rigs[0], bare))
            let walks = try rigs.map { rig in try XCTUnwrap(scene.clips.values.first { $0.tracks.contains { $0.target.objectID.rawValue == rig.rawValue } }) }
            var clip = AnimationClip(id: both, name: "Together", fps: walks[0].fps, startFrame: 0, endFrame: walks.map(\.endFrame).max()!, tracks: walks.flatMap(\.tracks))
            clip.setBlockHeels(walks.flatMap { $0.blockHeels ?? [] })
            scene.clips[both] = clip
            return scene
        }
        func replaced(_ scene: DocumentSnapshot) throws -> ImportReplacement { try XCTUnwrap(scene.replacingImport(with: file, edited: .replace)) }
        let flat = try start([.soft, .soft]), plain = try replaced(flat).snapshot
        for boots in [[.heeled, .heeled], [.heeled, .soft], [.soft, .heeled]] as [[Garment.BootShape]] {
            let name = "\(boots)", on = try start(boots), result = try replaced(on), next = result.snapshot
            XCTAssertEqual(result.figures.filter(\.hasNewBody).count, 2, name)
            XCTAssertEqual(next.clips[sway.id], sway, name)
            var off = try reopened(next)
            for (i, boot) in boots.enumerated() {
                let height = try next.heelHeight(of: ids[i]).height
                if boot == .heeled { XCTAssertGreaterThan(height, 0.02, name) } else { XCTAssertEqual(height, 0, name) }
                XCTAssertEqual(next.clips[both]?.blockHeels?.filter { $0.rig == rigs[i] }.count ?? 0, boot == .heeled ? 2 : 0, name)
                off = try wearing(.soft, rigs[i], off)
            }
            XCTAssertNil(off.clips[both]?.blockHeels, name)
            XCTAssertEqual(off.clips[sway.id], sway, name)
            for rig in rigs { try expectSameKeys(keys(both, rig, off), keys(both, rig, plain), name) }
        }

        // Nothing is half done when a goal cannot move.
        let on = try start([.heeled, .soft]), goal = try XCTUnwrap(on.clips[both]?.blockHeels?.first { $0.rig == rigs[0] }).goal
        let locked = try run(.setLocked(objectIDs: [goal], locked: true), on), title = try XCTUnwrap(on.objects[goal]).name
        XCTAssertThrowsError(try locked.replacingImport(with: file, edited: .replace)) { XCTAssertTrue("\($0)".contains(title) && "\($0)".contains("locked"), "\($0)") }
        XCTAssertEqual(try replaced(run(.setLocked(objectIDs: [goal], locked: false), locked)).snapshot.clips[both]?.blockHeels?.count, 2)
        // A figure in flat boots does not care about that lock.
        XCTAssertNoThrow(try replaced(run(.setLocked(objectIDs: [goal], locked: true), flat)))

        // Boots that somebody widened come along to a larger body, and those with heels end as near the floor as flat ones do.
        func lowest(_ scene: DocumentSnapshot) throws -> Double {
            let boots = try XCTUnwrap(scene.garments(on: ids[0]).first), shape = try XCTUnwrap(scene.objects[boots]?.kind.meshData.flatMap { scene.meshes[$0.meshID] })
            let wide = try run(.replaceMesh(meshID: shape.meshID, newMesh: XCTUnwrap(shape.bent(to: shape.vertices.map { SIMD3<Double>(pgVec3d: $0.position) * SIMD3(1.04, 1, 1) })), label: "Widen"), scene), result = try replaced(wide), next = result.snapshot
            XCTAssertEqual(result.figures.first { $0.id == ids[0] }?.movedAlong, [try XCTUnwrap(scene.objects[boots]).name])
            XCTAssertEqual(next.objects[boots]?.garment, wide.objects[boots]?.garment)
            let mesh = try XCTUnwrap(next.objects[boots]?.kind.meshData.flatMap { next.meshes[$0.meshID] }), world = next.worldMatrix(objectID: boots)
            return try XCTUnwrap(mesh.vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)).y }.min())
        }
        XCTAssertEqual(try lowest(on), try lowest(flat), accuracy: 1e-4)
    }

    func testBootChangesKeepAHandShapedShirtUntilAnExplicitRefit() throws {
        let id = ObjectID(), bare = try walker(id, in: .makeEmpty())
        let flat = [Garment(.shirt), Garment(.boots)], high = [Garment(.shirt), Garment(.boots, boot: .heeled)]
        let dressed = try run(bare.dressCommand(flat, on: id).command, bare)
        let shirt = try XCTUnwrap(dressed.garments(on: id).first { dressed.objects[$0]?.garment?.kind == .shirt })
        func mesh(_ scene: DocumentSnapshot) throws -> MeshHandle {
            try XCTUnwrap(scene.objects[shirt]?.kind.meshData.flatMap { scene.meshes[$0.meshID] })
        }
        let original = try mesh(dressed)
        let shaped = try XCTUnwrap(original.bent(to: original.vertices.map { SIMD3<Double>(pgVec3d: $0.position) * SIMD3(1.03, 1, 1.03) }))
        let edited = try run(.replaceMesh(meshID: original.meshID, newMesh: shaped, label: "Shape Shirt"), dressed)
        func check(_ scene: DocumentSnapshot, against expected: MeshHandle) throws {
            let actual = try mesh(scene)
            XCTAssertEqual(actual.meshID, original.meshID)
            XCTAssertEqual(actual.vertices.map(\.id), expected.vertices.map(\.id))
            let error = zip(actual.vertices, expected.vertices).map { simd_distance(SIMD3<Double>(pgVec3d: $0.position), SIMD3<Double>(pgVec3d: $1.position)) }.max()
            XCTAssertLessThan(try XCTUnwrap(error), 1e-8)
            XCTAssertEqual(scene.objects[shirt]?.kind.meshData?.skinBinding, edited.objects[shirt]?.kind.meshData?.skinBinding)
        }
        let same = try run(edited.dressCommand(edited.wardrobe(on: id), on: id).command, edited)
        try check(same, against: shaped)
        let without = try run(edited.dressCommand([Garment(.shirt)], on: id).command, edited)
        try check(without, against: shaped)
        try check(run(without.dressCommand(flat, on: id).command, without), against: shaped)
        let history = TransactionHistory(initialSnapshot: edited)
        XCTAssertTrue(try history.commit(command: edited.dressCommand(high, on: id).command).isCommitted)
        let raised = try reopened(history.currentSnapshot)
        let height = try raised.heelHeight(of: id).height
        XCTAssertGreaterThan(height, 0.02)
        try check(raised, against: mesh(run(edited.heelHeightCommand(height, on: id), edited)))
        _ = try history.undo().get()
        try check(history.currentSnapshot, against: shaped)
        let lowered = try run(raised.dressCommand(flat, on: id).command, raised)
        try check(lowered, against: shaped)

        let locked = try run(.setLocked(objectIDs: [shirt], locked: true), edited)
        XCTAssertThrowsError(try run(locked.dressCommand(high, on: id).command, locked)) { error in
            guard case PolyCoreError.objectLocked(shirt) = error else { return XCTFail("Unexpected error \(error)") }
        }
        let refitted = try run(edited.dressCommand(flat, on: id, refit: true).command, edited)
        try check(refitted, against: original)
        let short = [Garment(.shirt, sleeves: 0.3), Garment(.boots)]
        let recut = try run(edited.dressCommand(short, on: id).command, edited)
        XCTAssertLessThan(try mesh(recut).vertexCount, original.vertexCount)
        let layered = try run(edited.dressCommand(flat + [Garment(.jacket)], on: id).command, edited)
        XCTAssertLessThan(try mesh(layered).triangleCount, original.triangleCount)
        let total = try edited.garments(on: id).reduce(0) { count, piece in
            count + (try XCTUnwrap(edited.objects[piece]?.kind.meshData.flatMap { edited.meshes[$0.meshID] })).triangleCount
        }
        let limited = try edited.dressCommand(flat, on: id, triangles: total / 2)
        let reduced = try run(limited.command, edited)
        XCTAssertLessThanOrEqual(limited.pieces.reduce(0) { $0 + $1.triangles }, total / 2)
        XCTAssertEqual(try mesh(reduced).triangleCount, limited.pieces.first { $0.id == shirt }?.triangles)
        XCTAssertLessThan(try mesh(reduced).triangleCount, original.triangleCount)
    }

    func testGeneratedHairRefitsAfterHeelChangesAndReopen() throws {
        let figure = ObjectID(), url = URL(fileURLWithPath: "/Hero.macpoly")
        let source = try walker(figure, in: .makeEmpty()).rememberingImport(of: url)
        let file = try walker(ObjectID(), isLarge: true, in: .makeEmpty()).rememberingImport(of: url)
        func mesh(_ id: ObjectID, in scene: DocumentSnapshot) throws -> MeshHandle {
            try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] })
        }
        for cut in [HairStyle.Cut.short, .long] {
            let style = HairStyle(cut), id = ObjectID()
            let hair = try reopened(run(source.hairCommand(style, on: figure, objectID: id).command, source))
            let locked = try run(.setLocked(objectIDs: [id], locked: true), hair)
            XCTAssertThrowsError(try run(locked.dressCommand([Garment(.boots, boot: .heeled)], on: figure).command, locked)) { error in
                guard case PolyCoreError.objectLocked(id) = error else { return XCTFail("Unexpected error \(error)") }
            }
            let original = try mesh(id, in: hair)
            let shaped = try XCTUnwrap(original.bent(to: original.vertices.map { SIMD3<Double>(pgVec3d: $0.position) + [0.01, 0, 0] }))
            let edited = try run(.replaceMesh(meshID: original.meshID, newMesh: shaped, label: "Shape Hair"), hair)
            for hand in [false, true] {
                let start = hand ? edited : hair
                let high = try reopened(run(start.dressCommand([Garment(.boots, boot: .heeled)], on: figure).command, start))
                let low = try reopened(run(high.dressCommand([Garment(.boots)], on: figure).command, high))
                for scene in [high, low] {
                    let result = try XCTUnwrap(scene.replacingImport(with: file, edited: .replace))
                    let next = try reopened(run(result.command(), scene))
                    let expected = try run(next.hairCommand(style, on: figure, replacing: id).command, next)
                    let name = try XCTUnwrap(next.objects[id]?.name)
                    XCTAssertEqual(result.figures.first?.refitted.contains(name), !hand, cut.rawValue)
                    let actual = try mesh(id, in: next), generated = try mesh(id, in: expected)
                    XCTAssertEqual(actual.contentHashHex == generated.contentHashHex, !hand, cut.rawValue)
                }
            }
        }
    }

    /// Straps are laid on a new body together with the clothes and stay there. One that somebody shaped goes along once, with the bones of its hooks. Flat boots, block heels, and a second figure.
    func testStrapsMoveOnce() throws {
        let figure = ObjectID(), url = URL(fileURLWithPath: "/Hero.macpoly"), file = try walker(ObjectID(), isLarge: true, in: .makeEmpty()).rememberingImport(of: url)
        func points(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> [SIMD3<Double>] {
            let mesh = try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }), world = scene.worldMatrix(objectID: id)
            return mesh.vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) }
        }
        func far(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> Double { a.count == b.count ? zip(a, b).map { simd_distance($0, $1) }.max() ?? 0 : .infinity }
        func rig(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> SkeletonResource { try XCTUnwrap(scene.objects[id]?.kind.meshData?.skinBinding.flatMap { scene.skeletons[$0.skeletonID] }) }
        /// How far down the thigh a strap sits, from 0 at the hip to 1 at the knee.
        func share(_ strap: ObjectID, _ id: ObjectID, _ scene: DocumentSnapshot) throws -> Double {
            let bones = try rig(id, scene), human = try HumanBones(bones), rest = bones.restWorldMatrices(), all = try points(strap, scene)
            let hip = try XCTUnwrap(rest[human.left.thigh]).transformPoint(.zero).y, knee = try XCTUnwrap(rest[human.left.shin]).transformPoint(.zero).y
            return (hip - all.map(\.y).reduce(0, +) / Double(all.count)) / (hip - knee)
        }
        /// The farthest that a hook bone lies from its strap, for the size of the body.
        func hooks(_ strap: ObjectID, _ id: ObjectID, _ scene: DocumentSnapshot) throws -> Double {
            let bones = try rig(id, scene), rest = bones.restWorldMatrices(), all = try points(strap, scene), used = Set(try XCTUnwrap(scene.objects[strap]?.kind.meshData?.skinBinding).vertexWeights.values.flatMap { $0.shares.map { Int($0.bone) } })
            return try used.filter { bones.joints[$0].name.hasPrefix("Hook ") }.map { i in let place = try XCTUnwrap(rest[bones.joints[i].id]).transformPoint(.zero); return all.map { simd_distance($0, place) }.min() ?? 0 }.max() ?? 0
        }
        for pieces in [[], [Garment(.trousers)], [Garment(.trousers), Garment(.boots)], [Garment(.trousers), Garment(.boots, boot: .heeled)]] {
            var scene = try walker(figure, in: .makeEmpty()).rememberingImport(of: url)
            if !pieces.isEmpty { scene = try run(scene.dressCommand(pieces, on: figure).command, scene) }
            for set in [StrapSet.thigh, .belt] { scene = try run(scene.strapSetCommand(set, on: figure).command, scene) }
            let bodies = scene.objectOrder.filter { scene.objects[$0]?.kind.meshData?.skinBinding != nil }
            for isShaped in [false, true] {
                let name = "\(pieces.map(\.kind)) \(pieces.contains(where: \.isHeeled) ? "heeled" : "flat") \(isShaped ? "shaped" : "as made")", straps = scene.straps(on: figure)
                let thigh = try XCTUnwrap(straps.first { scene.objects[$0]?.strap?.route.part == .leftThigh }), belt = try XCTUnwrap(straps.first { scene.objects[$0]?.strap?.route.part == .hips })
                var before = scene
                // Somebody made both a little thicker, and put another strap a little further out.
                let moved = try XCTUnwrap(straps.last { ![thigh, belt].contains($0) || $0 == straps.last }), out = SIMD3<Double>(0.004, 0, 0)
                if isShaped {
                    for id in [thigh, belt] {
                        let mesh = try XCTUnwrap(before.objects[id]?.kind.meshData.flatMap { before.meshes[$0.meshID] })
                        before = try run(.replaceMesh(meshID: mesh.meshID, newMesh: XCTUnwrap(mesh.bent(to: mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) * SIMD3(1.03, 1, 1.03) })), label: "Shape"), before)
                    }
                } else {
                    var place = try XCTUnwrap(before.objects[moved]).transform
                    place.translation += out
                    before = try run(.setTransform(objectID: moved, transform: place), before)
                }
                // The copy came from the same file, so both get the new body.
                let known = Set(before.objects.keys), offset = SIMD3<Double>(1.5, 0, 0.5)
                before = try reopened(run(.duplicateObjects(objectIDs: Array(Set(bodies.flatMap { before.objectSubtrees(rootedAt: [$0]) })).sorted(), linked: false, offset: offset), before))
                let twin = try XCTUnwrap(before.objectOrder.first { !known.contains($0) && before.wearer(following: before.objects[$0]?.kind.meshData?.skinBinding?.skeletonID ?? SkeletonID()) == $0 })
                let result = try XCTUnwrap(before.replacingImport(with: file, edited: .replace)), next = try reopened(run(result.command(), before))
                XCTAssertEqual(result.figures.count, 2, name)
                XCTAssertEqual(Set(next.objects.keys), Set(before.objects.keys), name)
                for id in [figure, twin] {
                    let all = before.straps(on: id), again = try next.layingStraps(on: id, after: []).reduce(next) { try run($1, $0) }
                    XCTAssertEqual(next.straps(on: id), all, name)
                    for strap in all {
                        let old = try XCTUnwrap(before.objects[strap]), new = try XCTUnwrap(next.objects[strap]), title = "\(name), \(old.name)"
                        XCTAssertEqual([new.name], [old.name])
                        XCTAssertEqual(new.transform, old.transform, title)
                        XCTAssertEqual(new.parentID, old.parentID, title)
                        XCTAssertEqual(new.strap, old.strap, title)
                        XCTAssertEqual(new.kind.meshData?.materialSlots, old.kind.meshData?.materialSlots, title)
                        XCTAssertEqual(new.kind.meshData?.meshID, old.kind.meshData?.meshID, title)
                        if !isShaped { XCTAssertLessThan(try far(points(strap, next), points(strap, again)), 1e-6, title) }
                        guard old.strap?.route.part == .leftThigh || old.strap?.route.part == .hips else { continue }
                        // The hips of the larger body are not as high above its thighs.
                        XCTAssertEqual(try share(strap, id, next), try share(strap, id, before), accuracy: old.strap?.route.part == .hips ? 0.08 : 0.04, title)
                        // A shape made by hand keeps its points, and is as much thicker as it was.
                        if isShaped, [thigh, belt].contains(strap) || [thigh, belt].contains(where: { old.name == (before.objects[$0]?.name ?? "") + ".001" }) {
                            let mine = try XCTUnwrap(next.objects[strap]?.kind.meshData.flatMap { next.meshes[$0.meshID] }), theirs = try XCTUnwrap(before.objects[strap]?.kind.meshData.flatMap { before.meshes[$0.meshID] })
                            XCTAssertEqual(mine.vertices.map(\.id), theirs.vertices.map(\.id), title)
                            XCTAssertGreaterThan(try far(points(strap, next), points(strap, again)), 1e-3, title)
                        }
                        XCTAssertLessThan(try hooks(strap, id, next), try hooks(strap, id, before) * 1.4 + 0.003, title)
                    }
                    XCTAssertEqual(try rig(id, next).joints.map(\.id), try rig(id, before).joints.map(\.id), name)
                }
                for a in before.straps(on: figure) {
                    let title = try XCTUnwrap(before.objects[a]).name + ".001", b = try XCTUnwrap(before.straps(on: twin).first { before.objects[$0]?.name == title }, title)
                    XCTAssertLessThan(try far(points(a, next).map { $0 + offset }, points(b, next)), 1e-6, "\(name), \(title)")
                }
            }
        }
    }

    /// One figure taken out of a clip that moves two brings only its own heels, also before it is saved.
    func testATakenFigureBringsOnlyItsOwnHeels() throws {
        let pair = try Pair(), clip = pair.clip, one = try wearing(.heeled, pair.rigs[0], pair.bare), both = try wearing(.heeled, pair.rigs[1], one)
        for (i, id) in pair.ids.enumerated() {
            let taken = try AssetExtract(.object(id), from: both).snapshot
            try expectOwnKeys(clip, [pair.rigs[i]], taken, "\(i)")
            XCTAssertEqual(try reopened(taken).clips, taken.clips)
            try expectSameKeys(keys(clip, pair.rigs[i], wearing(.soft, pair.rigs[i], taken)), keys(clip, pair.rigs[i], AssetExtract(.object(id), from: pair.bare).snapshot), "\(i)")
        }
        // What the other one wears changes nothing about it.
        XCTAssertEqual(try AssetExtract(.object(pair.ids[0]), from: both).snapshot.clips, try AssetExtract(.object(pair.ids[0]), from: one).snapshot.clips)
        XCTAssertNil(try AssetExtract(.object(pair.ids[1]), from: one).snapshot.clips[clip]?.blockHeels)
        let empty = DocumentSnapshot.makeEmpty(), linked = try run(LibraryService.prepare(.link, source: AssetExtract(.object(pair.ids[0]), from: both).snapshot, path: "Figure.macpoly", destination: empty, resolutions: [:]).command(), empty)
        XCTAssertEqual(Set(linked.clips.values.flatMap { $0.blockHeels ?? [] }.map(\.rig)), Set(linked.skeletons.keys))
        XCTAssertEqual(both.clips[clip]?.blockHeels?.count, 4)
    }

    /// A record whose foot is not there, as an older version can leave one, stays until somebody edits what it is about. A foot that goes takes only its own.
    func testARecordWithoutItsFootStaysWhenOthersChange() throws {
        let pair = try Pair(), clip = pair.clip, rig = pair.rigs[0], other = pair.rigs[1]
        var high = try wearing(.heeled, other, wearing(.heeled, rig, pair.bare))
        var odd = try XCTUnwrap(high.clips[clip]?.blockHeels?.first { $0.rig == other })
        odd.foot = JointID()
        high.clips[clip]!.setBlockHeels(high.clips[clip]!.blockHeels! + [odd])
        high = try reopened(high)
        let all = try XCTUnwrap(high.clips[clip]?.blockHeels)
        XCTAssertTrue(all.contains(odd))
        for id in pair.rigs {
            var bones = try XCTUnwrap(high.skeletons[id])
            bones.name = "Renamed"
            XCTAssertEqual(try run(.updateSkeleton(skeleton: bones), high).clips, high.clips)
        }
        // The other figure takes its boots off, or gets another heel.
        let off = try wearing(.soft, rig, high), figure = pair.ids[0], raised = try run(high.heelHeightCommand(0.03, on: figure), high)
        XCTAssertEqual(off.clips[clip]?.blockHeels, all.filter { $0.rig == other })
        XCTAssertEqual(raised.clips[clip]?.blockHeels?.filter { $0.rig == other }, all.filter { $0.rig == other })
        XCTAssertEqual(try reopened(off).clips, off.clips)
        // Its own figure keeps it on heels, and has nothing left to say on flat feet.
        XCTAssertTrue(try XCTUnwrap(run(high.heelHeightCommand(0.03, on: pair.ids[1]), high).clips[clip]?.blockHeels).contains(odd))
        XCTAssertEqual(try wearing(.soft, other, high).clips[clip]?.blockHeels, all.filter { $0.rig == rig })
        // A new one is still refused, also beside one that is there.
        var second = odd
        second.foot = JointID()
        XCTAssertThrowsError(try run(.updateClipRange(clipID: clip, blockHeels: all + [second]), high))
        var changed = odd
        changed.ways[0].change[1] += 0.01
        XCTAssertThrowsError(try run(.updateClipRange(clipID: clip, blockHeels: all.filter { $0 != odd } + [changed]), high))
        XCTAssertEqual(try run(.updateClipRange(clipID: clip, blockHeels: all), high).clips, high.clips)
    }

    /// A foot whose goal was deleted gets another one. Keys that came along give back exactly what they got, and those made on heels go down with the foot.
    func testAFootWithANewGoalTakesItsHeelsOff() throws {
        let pair = try Pair(), clip = pair.clip, rig = pair.rigs[0], other = pair.rigs[1], figure = pair.ids[0]
        let bare = try XCTUnwrap(pair.bare.skeletons[rig]), left = try HumanBones(bare).left.foot, foot = try XCTUnwrap(bare.ikConstraints.first { $0.endEffectorJointID == left }), old = try XCTUnwrap(foot.targetObjectID), fresh = ObjectID()
        /// Deletes the goal and lets a new one lead the foot. `renamed` gives its keys new identities, `way` moves some of them.
        func led(_ scene: DocumentSnapshot, renamed: Bool, by way: SIMD3<Double> = .zero) throws -> DocumentSnapshot {
            let goal = try XCTUnwrap(scene.objects[old]), keys = try XCTUnwrap(scene.clips[clip]?.tracks.first { $0.target == .objectTranslation(old) }).keyframes
            var next = try run(.deleteObjects(objectIDs: [old], keepChildren: false), scene)
            next = try run(.addObject(object: SceneObject(id: fresh, name: "New goal", collectionID: goal.collectionID, parentID: goal.parentID, transform: goal.transform, kind: goal.kind)), next)
            var bones = try XCTUnwrap(next.skeletons[rig])
            let i = try XCTUnwrap(bones.ikConstraints.firstIndex { $0.id == foot.id })
            bones.ikConstraints[i].targetObjectID = fresh
            next = try run(.updateSkeleton(skeleton: bones), next)
            for (i, key) in keys.enumerated() {
                guard case .vec3(let place) = key.value else { continue }
                let made = Keyframe(id: renamed ? KeyID() : key.id, tick: key.tick, value: .vec3((4...9).contains(i) ? place + way : place), interpolation: key.interpolation, inTangent: key.inTangent, outTangent: key.outTangent)
                next = try run(.insertKeyframe(clipID: clip, target: .objectTranslation(fresh), keyframe: made), next)
            }
            return next
        }
        let high = try wearing(.heeled, other, wearing(.heeled, rig, pair.bare)), beside = try XCTUnwrap(high.clips[clip]?.blockHeels).filter { $0.rig == other }
        for (name, renamed, way, limit) in [("its keys", false, SIMD3<Double>.zero, 1e-6), ("its keys, moved", false, [0.01, 0.02, -0.03], 1e-6), ("new keys", true, .zero, 1e-3)] {
            let wanted = try keys(clip, rig, led(pair.bare, renamed: renamed, by: way)), on = try led(high, renamed: renamed, by: way)
            for heights in [[], [0.03], [0.03, 0.09]] as [[Double]] {
                var scene = on
                for height in heights { scene = try run(scene.heelHeightCommand(height, on: figure), scene) }
                for (place, scene) in [("memory", scene), ("disk", try reopened(scene))] {
                    let off = try wearing(.soft, rig, scene), text = "\(name), \(heights), \(place)"
                    try expectSameKeys(keys(clip, rig, off), wanted, text, limit: limit)
                    XCTAssertEqual(off.clips[clip]?.blockHeels, beside, text)
                    try expectSameKeys(keys(clip, other, off), keys(clip, other, high), text + ", beside")
                }
            }
        }
        let on = try led(high, renamed: false), history = TransactionHistory(initialSnapshot: on)
        XCTAssertTrue(try history.commit(command: on.dressCommand([Garment(.boots)], on: figure).command).isCommitted)
        XCTAssertNotEqual(history.currentSnapshot.clips, on.clips)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.clips, on.clips)
    }

    /// Heels that change while a foot has no goal say nothing new about the keys that are gone. They fit again when they come back.
    func testKeysOfALostGoalKeepTheirWays() throws {
        let walk = try Walk(), clip = walk.clip, goal = walk.goals[0], high = try wearing(.heeled, walk.rig.id, walk.bare), before = try XCTUnwrap(high.clips[clip]?.blockHeels?.first { $0.goal == goal })
        let gone = try run(.deleteObjects(objectIDs: [goal], keepChildren: false), high), next = try run(gone.heelHeightCommand(0.03, on: walk.id), gone)
        XCTAssertEqual(next.clips[clip]?.blockHeels?.first { $0.foot == before.foot }?.ways, before.ways)
        XCTAssertNil(try wearing(.soft, walk.rig.id, next).clips[clip]?.blockHeels)
    }

    /// An armature that is written where it stands takes what its heels added along: into its new space, and onto the keys of a clip that had to be sampled.
    func testASettledFigureTakesItsHeelsOff() throws {
        let pair = try Pair(), clip = pair.clip, rig = pair.rigs[0], other = pair.rigs[1]
        /// The first figure stands elsewhere, turned and larger. `slow` plays the clip through a layer at half speed.
        func placed(_ scene: DocumentSnapshot, slow: Bool, axis: SIMD3<Double> = [0, 1, 0]) throws -> DocumentSnapshot {
            var next = try run(.setTransform(objectID: pair.ids[0], transform: Transform(translation: [2, 0.5, -1], rotation: Quatd(axis: axis, angleDegrees: 70), scale: [1.5, 1.5, 1.5])), scene)
            guard slow else { return next }
            var own = next.clips[clip]!, action = own.layered()
            action.layers[0].strips[0].end += own.endTick - own.startTick
            own.endFrame *= 2
            own.action = action
            next.clips[clip] = own
            return next
        }
        for slow in [false, true] {
            let name = slow ? "layers" : "keys", flat = try placed(pair.bare, slow: slow).settlingRigs(), scene = try placed(wearing(.heeled, other, wearing(.heeled, rig, pair.bare)), slow: slow), settled = try scene.settlingRigs()
            XCTAssertNil(flat.clips[clip]?.blockHeels, name)
            try expectOwnKeys(clip, pair.rigs, settled, name)
            if !slow { XCTAssertEqual(settled.clips[clip]?.blockHeels?.filter { $0.rig == other }, scene.clips[clip]?.blockHeels?.filter { $0.rig == other }) }
            for next in [settled, try reopened(settled)] {
                let first = try wearing(.soft, rig, next), last = try wearing(.soft, other, first)
                try expectSameGoals(clip, rig, first, clip, flat, name)
                try expectSameKeys(keys(clip, other, first), keys(clip, other, next), name + ", beside")
                try expectSameGoals(clip, other, last, clip, flat, name)
                XCTAssertNil(last.clips[clip]?.blockHeels, name)
            }
            // The heels of a figure that leans are not measured well once it is settled, with or without a record. What the record says is right all the same.
            let lean: SIMD3<Double> = [0.2, 1, 0.1], straight = try placed(pair.bare, slow: slow, axis: lean).settlingRigs(), leaning = try placed(wearing(.heeled, rig, pair.bare), slow: slow, axis: lean).settlingRigs()
            try expectOwnKeys(clip, [rig], leaning, name)
            for heel in leaning.clips[clip]?.blockHeels ?? [] {
                func goals(_ scene: DocumentSnapshot) throws -> [Keyframe] { try XCTUnwrap(scene.clips[clip]?.tracks.first { $0.target == .objectTranslation(heel.goal) }).keyframes }
                // The record speaks of the armature, the keys of what the goal hangs on.
                let above = try XCTUnwrap(leaning.objects[heel.goal]).parentID.map { leaning.worldMatrix(objectID: $0) } ?? matrix_identity_double4x4, ways = Dictionary(uniqueKeysWithValues: heel.ways.map { ($0.key, $0) })
                let lowered = try goals(leaning).map { key in
                    guard case .vec3(let place) = key.value, let way = ways[key.id]?.change else { return key }
                    return Keyframe(id: key.id, tick: key.tick, value: .vec3(place - above.inverse.transformDirection([way[0], way[1], way[2]])))
                }
                try expectSameKeys([lowered], [goals(straight)], name + ", leaning")
            }
        }
        // A clip of another figure stays as it is, and one where nothing was moved as well.
        var scene = try placed(wearing(.heeled, rig, pair.bare), slow: false)
        var alone = AnimationClip(name: "Alone", fps: 30, startFrame: 0, endFrame: 24, tracks: scene.clips[clip]!.tracks.filter { $0.target.objectID.rawValue == other.rawValue })
        alone.setBlockHeels([])
        scene.clips[alone.id] = alone
        XCTAssertEqual(try scene.settlingRigs().clips[alone.id], alone)
        let still = try wearing(.heeled, rig, pair.bare)
        XCTAssertEqual(try still.settlingRigs().clips, still.clips)
    }

    /// Feet that cannot bend are not raised, and nothing about their walk changes.
    func testFeetWithoutToesKeepTheirWalk() throws {
        let id = ObjectID(), empty = DocumentSnapshot.makeEmpty()
        var bare = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: id, moves: .init(moves: [.walk])).command, empty)
        let rigID = try XCTUnwrap(bare.skeletons.keys.first), clip = try XCTUnwrap(bare.clips.keys.first)
        var rig = try XCTUnwrap(bare.skeletons[rigID])
        for i in rig.joints.indices where rig.joints[i].name.hasPrefix("Toes") { rig.joints[i].name = rig.joints[i].name.replacingOccurrences(of: "Toes", with: "Extra") }
        bare = try run(.updateSkeleton(skeleton: rig), bare)
        XCTAssertNil(try HumanBones(XCTUnwrap(bare.skeletons[rigID])).left.toes)
        let high = try run(bare.dressCommand([Garment(.boots, boot: .heeled)], on: id).command, bare)
        XCTAssertEqual(high.skeletons[rigID], bare.skeletons[rigID])
        XCTAssertEqual(high.clips[clip], bare.clips[clip])
    }

    /// A pose that was saved on flat feet turns the feet the same way on heels.
    func testASavedPoseFitsAfterwards() throws {
        let id = ObjectID(), empty = DocumentSnapshot.makeEmpty()
        var flat = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
        let rigID = try XCTUnwrap(flat.skeletons.keys.first)
        var rig = try XCTUnwrap(flat.skeletons[rigID])
        let foot = try XCTUnwrap(rig.joints.first { $0.name == "Foot.L" }), toes = try XCTUnwrap(rig.joints.first { $0.name == "Toes.L" })
        var bent = foot.restLocalTransform
        bent.rotation = bent.rotation * Quatd(axis: [0, 0, 1], angleDegrees: 25) * Quatd(axis: [1, 0, 0], angleDegrees: 10)
        rig.poseOverrides[foot.id] = bent
        let pose = try rig.capturePose(name: "Bent")
        rig.poseOverrides = [:]
        flat = try run(.updateSkeleton(skeleton: rig), flat)
        func toesTurn(_ scene: DocumentSnapshot) throws -> Quatd {
            var rig = try XCTUnwrap(scene.skeletons[rigID])
            try rig.applyPose(pose)
            rig.ikConstraints = []
            let world = try XCTUnwrap(SkinningEvaluator.evaluateSkeleton(rig, inOwnSpace: true).jointWorldMatrices[toes.id]), rest = try XCTUnwrap(rig.restWorldMatrices()[toes.id])
            return SkinningEvaluator.extractRotation(world) * SkinningEvaluator.extractRotation(rest).inverse
        }
        let high = try run(flat.dressCommand([Garment(.boots, boot: .heeled)], on: id).command, flat)
        XCTAssertLessThan(try toesTurn(flat).angularDistanceRadians(to: toesTurn(high)), 0.001)
        XCTAssertGreaterThan(try toesTurn(high).angularDistanceRadians(to: .identity), 0.3)
    }
}
