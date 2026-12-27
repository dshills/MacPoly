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
        // Legs that never have a key together with their goals cannot tell the block, so they keep the skin on the ground, which reads between keys a little less exactly.
        for (name, scene) in [("stepped", legs { every(1, $0, .step) }), ("every 5th", legs { every(5, $0, .linear) }), ("every 5th, stepped", legs { every(5, $0, .step) }), ("eased", eased), ("feet half a frame later", later), ("legs half a frame later", legs(late)), ("smooth goals", smooth(weighted: false)), ("weighted goals", smooth(weighted: true)), ("cycled", cycled)] {
            let high = try run(scene.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, scene)
            XCTAssertLessThan(try walk.farthest(run(high.dressCommand([Garment(.boots)], on: walk.id).command, high), scene), name.hasPrefix("legs") ? 5e-4 : 5e-5, name)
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

    /// One or two goals for each foot cannot tell what the boots added once they are all moved by hand, so they get what can always be taken off again.
    func testAFewGoalsMovedByHandStayMoved() throws {
        let walk = try Walk(), human = try HumanBones(walk.rig)
        func moved(_ scene: DocumentSnapshot, _ way: SIMD3<Double>) -> DocumentSnapshot {
            var scene = scene
            for i in scene.clips[walk.clip]!.tracks.indices where walk.isGoal(scene.clips[walk.clip]!.tracks[i].target) {
                for k in scene.clips[walk.clip]!.tracks[i].keyframes.indices { if case .vec3(let place) = scene.clips[walk.clip]!.tracks[i].keyframes[k].value { scene.clips[walk.clip]!.tracks[i].keyframes[k].value = .vec3(place + way) } }
            }
            return scene
        }
        for (gap, limit) in [(0, 5e-5), (1000, 5e-5), (8, 0.012)] {
            let few = walk.changed { clip in for i in clip.tracks.indices where walk.isGoal(clip.tracks[i].target) { let keys = clip.tracks[i].keyframes; clip.tracks[i].keyframes = gap == 0 ? [keys[0]] : keys.enumerated().filter { $0.offset % gap == 0 || $0.offset == keys.count - 1 }.map(\.element) } }
            for way in [human.side * 0.024, human.side * 0.01 + human.up * 0.02 - human.forward * 0.015] {
                let high = moved(try run(few.dressCommand([Garment(.boots, boot: .heeled)], on: walk.id).command, few), way)
                // Between keys of a moved goal the leg bends a little differently.
                XCTAssertLessThan(try walk.farthest(run(high.dressCommand([Garment(.boots)], on: walk.id).command, high), moved(few, way)), limit, "every \(gap) \(way)")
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
            // The block turns a little with the foot that was moved, so newer boots give back a few millimeters less.
            for (age, scene, limit) in [("now", moved(now), 0.007), ("older", moved(older), 0.001)] {
                XCTAssertLessThan(try walk.farthest(run(scene.dressCommand([Garment(.boots)], on: walk.id).command, scene), wanted), limit, "\(age) \(way)")
            }
        }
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
