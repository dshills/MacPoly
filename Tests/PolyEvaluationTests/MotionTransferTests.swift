import XCTest
import simd
@testable import PolyCore
import PolyAutomation
@testable import PolyEvaluation

/// A move made for one figure plays well on another: other proportions, other names, another rest pose.
final class MotionTransferTests: XCTestCase {
    private func add(_ body: CharacterBody, _ name: String, at place: SIMD3<Double> = .zero, turn: Double = 0, moves: HumanMoveSettings, to scene: DocumentSnapshot = .makeEmpty()) throws -> (scene: DocumentSnapshot, rig: SkeletonID, moves: [MadeMove]) {
        let made = try scene.characterCommand(body, name: name, at: place, turn: turn, moves: moves)
        return (try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot, made.skeletonID, made.moves)
    }

    private func bring(_ clip: ClipID, from source: SkeletonID, to target: SkeletonID, in scene: DocumentSnapshot, _ settings: MotionTransferSettings = .init(), change: (inout BoneMatch) -> Void = { _ in })
        throws -> (scene: DocumentSnapshot, clip: AnimationClip, motion: TransferredMotion) {
        let a = try XCTUnwrap(scene.skeletons[source]), b = try XCTUnwrap(scene.skeletons[target]), old = try XCTUnwrap(scene.clips[clip])
        var match = BoneMatch(from: a, to: b)
        change(&match)
        let motion = try MotionTransfer.transfer(try SkeletonMotion(old, of: source, in: scene), to: b, match: match, size: BodyMeasure(of: b, in: scene), settings: settings)
        let made = try scene.transferCommand(motion, to: target, name: scene.transferredName(old.name, from: a, to: b))
        let after = try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot
        return (after, try XCTUnwrap(after.clips[made.clip.clipID]), motion)
    }

    /// The motion check knows bones by plain names, so foreign ones are given those for the check.
    private func check(_ clip: AnimationClip, _ rig: SkeletonID, _ scene: DocumentSnapshot, speed: Double? = nil) throws -> MotionCheck {
        var plain = scene
        let armature = try XCTUnwrap(scene.skeletons[rig])
        plain.skeletons[rig] = try XCTUnwrap(BodyParts(armature).human(armature)).skeleton
        return try MotionCheck(clip, of: rig, in: plain, speed: speed)
    }

    /// The largest angle between the directions of the same limb in both figures, over the whole clip.
    private func turnedAway(_ pair: (BodyPart, BodyPart), _ a: (AnimationClip, SkeletonID), _ b: (AnimationClip, SkeletonID), _ scene: DocumentSnapshot, turn: Double = 0) throws -> Double {
        func ways(_ clip: AnimationClip, _ id: SkeletonID) throws -> [SIMD3<Double>] {
            let motion = try SkeletonMotion(clip, of: id, in: scene), parts = BodyParts(motion.skeleton)
            let from = try XCTUnwrap(motion.skeleton.joints.firstIndex { $0.id == parts[pair.0] }), to = try XCTUnwrap(motion.skeleton.joints.firstIndex { $0.id == parts[pair.1] })
            return (0...40).map { let p = motion.pose(at: motion.seconds * Double($0) / 40); return simd_normalize(p.places[to] - p.places[from]) }
        }
        let spin = Quatd(axis: [0, 1, 0], angleDegrees: turn)
        return try zip(ways(a.0, a.1), ways(b.0, b.1)).map { acos(min(1, max(-1, simd_dot(spin.rotate($0), $1)))) * 180 / .pi }.max() ?? 0
    }

    private let foreign: [String: [String: String]] = [
        "Mixamo": ["Hips": "mixamorig:Hips", "Spine": "mixamorig:Spine", "Chest": "mixamorig:Spine2", "Neck": "mixamorig:Neck", "Head": "mixamorig:Head", "Shoulder": "mixamorig:*Shoulder", "Upper Arm": "mixamorig:*Arm",
                   "Forearm": "mixamorig:*ForeArm", "Hand": "mixamorig:*Hand", "Thigh": "mixamorig:*UpLeg", "Shin": "mixamorig:*Leg", "Foot": "mixamorig:*Foot", "Toes": "mixamorig:*ToeBase"],
        "Unreal": ["Hips": "pelvis", "Spine": "spine_01", "Chest": "spine_03", "Neck": "neck_01", "Head": "head", "Shoulder": "clavicle_#", "Upper Arm": "upperarm_#", "Forearm": "lowerarm_#", "Hand": "hand_#",
                   "Thigh": "thigh_#", "Shin": "calf_#", "Foot": "foot_#", "Toes": "ball_#"],
        "Nameless": [:],
    ]

    private func renamed(_ rig: SkeletonResource, _ names: [String: String]) -> SkeletonResource {
        var copy = rig
        for i in copy.joints.indices {
            let old = copy.joints[i].name, isLeft = old.hasSuffix(".L"), bare = old.hasSuffix(".L") || old.hasSuffix(".R") ? String(old.dropLast(2)) : old
            copy.joints[i].name = names[bare].map { $0.replacingOccurrences(of: "*", with: isLeft ? "Left" : "Right").replacingOccurrences(of: "#", with: isLeft ? "l" : "r") } ?? "joint\(i)"
        }
        return copy
    }

    func testHeroMovesPlayOnBigBuilds() throws { try playEverywhere(from: .hero, on: [.hero, .tall, .realistic]) }
    func testHeroMovesPlayOnSmallBuilds() throws { try playEverywhere(from: .hero, on: [.small, .stocky]) }
    func testSmallMovesPlayOnBigBuilds() throws { try playEverywhere(from: .small, on: [.hero, .tall, .realistic]) }
    func testSmallMovesPlayOnSmallBuilds() throws { try playEverywhere(from: .small, on: [.small, .stocky]) }
    func testTallMovesPlayOnBigBuilds() throws { try playEverywhere(from: .tall, on: [.hero, .tall, .realistic]) }
    func testTallMovesPlayOnSmallBuilds() throws { try playEverywhere(from: .tall, on: [.small, .stocky]) }

    func testFlipsPlayOnEveryBuild() throws {
        try playEverywhere(from: .hero, [.frontFlip, .backFlip, .sideFlip])
        try playEverywhere(from: .small, [.frontFlip])
    }
    func testSwordMovesPlayOnEveryBuild() throws { try playEverywhere(from: .hero, [.swordReady, .swordSlash]) }
    func testTwoHandedMovesPlayOnEveryBuild() throws { try playEverywhere(from: .hero, [.twoHandReady, .twoHandChop]) }

    func testBowMovesPlayOnEveryBuild() throws { try playEverywhere(from: .hero, [.bowReady, .bowShot]) }
    func testStaffMovesPlayOnEveryBuild() throws { try playEverywhere(from: .hero, [.staffReady, .staffStrike]) }

    private func playEverywhere(from: CharacterBody.Build, _ list: [HumanMove] = HumanMove.basic, on builds: [CharacterBody.Build] = CharacterBody.Build.allCases) throws {
        do {
            let (scene, source, moves) = try add(CharacterBody(from), "Source", moves: .init(moves: list))
            for to in builds {
                let friend = try add(CharacterBody(to), "Friend", at: [3, 0, 1], turn: 90, moves: .init(moves: []), to: scene)
                for move in moves {
                    let place = "\(from) to \(to): \(move.name)", made = try bring(move.clipID, from: source, to: friend.rig, in: friend.scene)
                    let found = try check(made.clip, friend.rig, made.scene)
                    XCTAssertEqual(found.findings.map(\.message), [], place)
                    XCTAssertEqual(made.clip.name, move.name.replacingOccurrences(of: "Source", with: "Friend"))
                    XCTAssertEqual(found.loops, move.motion.move.loops, place)
                    // The check finds the pace from the few frames in which a foot stands. At the pace given here nothing slides either.
                    XCTAssertEqual(found.speed ?? 0, made.motion.speed, accuracy: 0.05 * max(1, made.motion.speed), place)
                    XCTAssertEqual(try check(made.clip, friend.rig, made.scene, speed: made.motion.speed).findings.map(\.message), [], place)
                    XCTAssertEqual(made.motion.speed, move.motion.speed * made.motion.scale.squareRoot(), accuracy: 0.06 * max(1, made.motion.speed), place)
                }
            }
        }
    }

    /// Where a figure stands, which way it looks and how big somebody made it later must not matter.
    func testMovedTurnedAndResizedFigures() throws {
        for (sourceTurn, targetTurn, size) in [(130.0, 0.0, 1.0), (-60, 75, 1.7), (0, 180, 0.4)] {
            let hero = try add(CharacterBody(.hero), "Hero", at: [2, 0.5, -3], turn: sourceTurn, moves: .init(moves: [.walk, .attack, .jump]))
            let both = try add(CharacterBody(.tall), "Friend", at: [-4, 0, 1], turn: targetTurn, moves: .init(moves: []), to: hero.scene)
            var scene = both.scene, rig = try XCTUnwrap(scene.skeletons[both.rig])
            for i in rig.joints.indices {
                rig.joints[i].restLocalTransform.translation *= size
                rig.joints[i].boneLength *= size
            }
            for i in rig.ikConstraints.indices {
                rig.ikConstraints[i].targetWorldPosition *= size
                rig.ikConstraints[i].poleTargetPosition = rig.ikConstraints[i].poleTargetPosition.map { $0 * size }
            }
            rig.recomputeInverseBindMatrices()
            // An armature from before figures took their bones along.
            rig.carrier = nil
            scene.skeletons[both.rig] = rig
            let body = try XCTUnwrap(scene.objects.values.first { $0.name == "Friend" }).id
            scene.objects[body]?.transform.translation *= size
            scene.objects[body]?.transform.scale = SIMD3(repeating: size)
            for move in hero.moves {
                let place = "\(move.name), size \(size)", made = try bring(move.clipID, from: hero.rig, to: both.rig, in: scene, .init(tempo: .recorded)), found = try check(made.clip, both.rig, made.scene)
                // Gravity does not grow with a figure, so a giant at the pace of a child falls too fast.
                XCTAssertEqual(found.findings.filter { size == 1 || $0.problem != .wrongFall }.map(\.message), [], place)
                for pair in [(BodyPart.leftUpperArm, BodyPart.leftForearm), (.rightForearm, .rightHand), (.neck, .head)] {
                    XCTAssertLessThan(try turnedAway(pair, (try XCTUnwrap(scene.clips[move.clipID]), hero.rig), (made.clip, both.rig), made.scene, turn: targetTurn - sourceTurn), 2, "\(place) \(pair)")
                }
            }
        }
    }

    /// A figure that was moved, turned or resized after it was made gives and gets the same moves.
    func testFiguresThatWentElsewhereAfterTheyWereMade() throws {
        let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [.walk, .backFlip, .twoHandChop])), both = try add(CharacterBody(.small), "Friend", at: [2, 0, 0], turn: 30, moves: .init(moves: [.idle]), to: hero.scene)
        let ids = try ["Hero", "Friend"].map { name in try XCTUnwrap(both.scene.objects.values.first { $0.name == name }).id }
        let away = [Transform(translation: [-3, 1.5, 2], rotation: Quatd(axis: simd_normalize([0.2, 1, -0.1]), angleDegrees: -70), scale: SIMD3(repeating: 0.5)),
                    Transform(translation: [4, 0, -2], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 115), scale: SIMD3(repeating: 1.6))]
        func placed(_ list: [(ObjectID, Transform)]) throws -> DocumentSnapshot {
            try DocumentReducer.apply(command: .transformObjects(transforms: Dictionary(uniqueKeysWithValues: list), label: "Move"), to: both.scene, selection: .init()).get().snapshot
        }
        func bones(_ scene: DocumentSnapshot, _ clip: ClipID, _ frame: Int) throws -> [SIMD3<Double>] {
            try XCTUnwrap(SceneEvaluator().evaluate(snapshot: scene, clipID: clip, frame: frame, quality: .full).skeletons.first { $0.id == both.rig }).bones.map(\.headWorld)
        }
        for move in hero.moves {
            func run(_ scene: DocumentSnapshot) throws -> (BroughtMove, DocumentSnapshot) {
                let made = try scene.bringMove(try SkeletonMotion(try XCTUnwrap(scene.clips[move.clipID]), of: hero.rig, in: scene), to: both.rig)
                return (made, try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot)
            }
            let (still, home) = try run(both.scene)
            for (what, list) in [("source", [(ids[0], away[0])]), ("target", [(ids[1], away[1])]), ("both", [(ids[0], away[1]), (ids[1], away[0])])] {
                let scene = try placed(list), (made, after) = try run(scene), rig = try XCTUnwrap(after.skeletons[both.rig]), place = after.rigPlace(of: rig) ?? matrix_identity_double4x4, name = "\(move.name), moved \(what)"
                XCTAssertEqual(made.concerns, [], name)
                XCTAssertEqual(made.clip.motion.frames, still.clip.motion.frames, name)
                XCTAssertEqual(made.size, list.first { $0.0 == ids[1] }?.1.scale.x ?? 1, accuracy: 1e-9, name)
                XCTAssertEqual(made.speed, still.speed * made.size, accuracy: 1e-6, name)
                for frame in [0, 5, 13] {
                    let old = try bones(home, still.clip.clipID, frame).map(place.transformPoint), new = try bones(after, made.clip.clipID, frame)
                    XCTAssertEqual(old.count, new.count)
                    XCTAssertLessThan(zip(old, new).map { simd_distance($0, $1) }.max() ?? .infinity, 1e-4, "\(name), frame \(frame)")
                }
            }
        }
    }

    /// A preview comes without the long look at every frame. The look finds the same as when both are done at once.
    func testAMoveCanBeLookedAtLater() throws {
        let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [.walk])), both = try add(CharacterBody(.small), "Friend", at: [2, 0, 0], moves: .init(moves: []), to: hero.scene), scene = both.scene
        let motion = try SkeletonMotion(try XCTUnwrap(scene.clips[hero.moves[0].clipID]), of: hero.rig, in: scene), hand = try XCTUnwrap(BodyParts(try XCTUnwrap(scene.skeletons[both.rig]))[.leftHand])
        let quick = try scene.bringMove(motion, to: both.rig, corrections: [hand: JointID?.none], checks: false), whole = try scene.bringMove(motion, to: both.rig, corrections: [hand: JointID?.none])
        XCTAssertNil(quick.check)
        XCTAssertEqual(quick.concerns, ["No match for the left hand, so it does not follow the move."])
        let later = try quick.checked(in: scene), look = try XCTUnwrap(later.check), other = try XCTUnwrap(whole.check)
        XCTAssertEqual(later.concerns, whole.concerns)
        XCTAssertEqual(look.findings.map(\.message), other.findings.map(\.message))
        XCTAssertEqual(later.notes, whole.notes)
        XCTAssertEqual(later.clip.clipID, quick.clip.clipID)
        XCTAssertThrowsError(try quick.checked(in: scene, cancelled: { true })) { XCTAssertTrue($0 is CancellationError) }
    }

    /// A duplicated character has bones of its own, so a move reaches the chosen figure and nobody else.
    func testAMoveReachesOnlyTheChosenFigureAmongDuplicates() throws {
        let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [.walk, .twoHandChop])), both = try add(CharacterBody(.small), "Friend", at: [3, 0, 0], moves: .init(moves: []), to: hero.scene)
        let id = try XCTUnwrap(both.scene.objects.values.first { $0.name == "Hero" }).id
        let scene = try DocumentReducer.apply(command: .duplicateObjects(objectIDs: [id], linked: false, offset: [-3, 0, 0]), to: both.scene, selection: .init()).get().snapshot
        let copy = try XCTUnwrap(scene.skeletons.keys.first { $0 != hero.rig && $0 != both.rig }), rigs = [hero.rig, copy, both.rig]
        XCTAssertEqual(scene.skeletons.count, 3)
        func bones(_ scene: DocumentSnapshot, _ clip: ClipID?, _ frame: Int) throws -> [SkeletonID: [SIMD3<Double>]] {
            let packet = SceneEvaluator().evaluate(snapshot: scene.withoutCompanions(), clipID: clip, frame: frame, quality: .full)
            XCTAssertEqual(packet.diagnostics.filter { $0.severity == .error }.map(\.message), [])
            return Dictionary(uniqueKeysWithValues: packet.skeletons.map { ($0.id, $0.bones.map(\.headWorld)) })
        }
        func clip(_ rig: SkeletonID, _ move: String) throws -> AnimationClip {
            let bones = Set(try XCTUnwrap(scene.skeletons[rig]).joints.map(\.id))
            return try XCTUnwrap(scene.clips.values.first { $0.name.hasSuffix(move) && $0.tracks.contains { if case .jointRotation(rig, let bone) = $0.target { bones.contains(bone) } else { false } } })
        }
        for move in hero.moves.map({ String($0.name.dropFirst("Hero ".count)) }) {
            for (source, target) in [(hero.rig, copy), (hero.rig, both.rig), (copy, hero.rig), (copy, both.rig)] {
                let made = try scene.bringMove(try SkeletonMotion(try clip(source, move), of: source, in: scene), to: target, name: "Brought")
                let after = try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot, what = "\(move) to \(after.skeletons[target]!.name)"
                XCTAssertEqual(made.concerns, [], what)
                XCTAssertEqual(after.clips.count, scene.clips.count + 1, what)
                XCTAssertEqual(after.clips.filter { $0.key != made.clip.clipID }, scene.clips, what)
                for rig in rigs where rig != target { XCTAssertEqual(after.skeletons[rig], scene.skeletons[rig], what) }
                let rest = try bones(after, nil, 0)
                var most = 0.0
                for frame in stride(from: 0, through: made.clip.motion.frames, by: 6) {
                    let now = try bones(after, made.clip.clipID, frame)
                    for rig in rigs {
                        let off = zip(try XCTUnwrap(now[rig]), try XCTUnwrap(rest[rig])).map { simd_distance($0, $1) }.max() ?? .infinity
                        if rig == target { most = max(most, off) } else { XCTAssertLessThan(off, 1e-9, "\(what) also moves \(after.skeletons[rig]!.name), frame \(frame)") }
                    }
                }
                XCTAssertGreaterThan(most, 0.1, what)
            }
        }
    }

    func testMissingPartsAreNotCalledGood() throws {
        let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [.walk])), both = try add(CharacterBody(.small), "Friend", at: [2, 0, 0], moves: .init(moves: []), to: hero.scene)
        let parts = BodyParts(try XCTUnwrap(both.scene.skeletons[both.rig])), motion = try SkeletonMotion(try XCTUnwrap(both.scene.clips[hero.moves[0].clipID]), of: hero.rig, in: both.scene)
        XCTAssertEqual(try both.scene.bringMove(motion, to: both.rig).concerns, [])
        let arm = try XCTUnwrap(parts[.leftUpperArm]), one = try both.scene.bringMove(motion, to: both.rig, corrections: [arm: JointID?.none])
        XCTAssertEqual(one.concerns.first, "No match for the left upper arm, so it does not follow the move.")
        let many = try both.scene.bringMove(motion, to: both.rig, corrections: Dictionary(uniqueKeysWithValues: [BodyPart.head, .leftUpperArm, .leftForearm, .leftHand].map { (parts[$0]!, JointID?.none) }))
        XCTAssertTrue(try XCTUnwrap(many.concerns.first).hasPrefix("4 parts of the body have no match"), many.concerns.joined(separator: " "))
    }

    func testForeignNamesAndRestPosesKeepDirections() throws {
        for (tool, names) in foreign {
            let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [.walk, .attack])), both = try add(CharacterBody(.realistic), "Guest", moves: .init(moves: []), to: hero.scene)
            var scene = both.scene, rig = renamed(try XCTUnwrap(scene.skeletons[both.rig]), names)
            let match = BoneMatch(from: try XCTUnwrap(scene.skeletons[hero.rig]), to: rig)
            for part in BodyPart.allCases where match.sourceParts[part] != nil && match.targetParts.part(of: rig.joints[0].id) != nil {
                let source = scene.skeletons[hero.rig]!.joints.firstIndex { $0.id == match.source(of: part) }, target = rig.joints.firstIndex { $0.id == match.targetParts[part] }
                XCTAssertEqual(source, target, "\(tool) \(part)")
            }
            // Arms out to a T.
            let parts = BodyParts(rig)
            for (upper, side) in [(BodyPart.leftUpperArm, 1.0), (.rightUpperArm, -1.0)] {
                let i = try XCTUnwrap(rig.joints.firstIndex { $0.id == parts[upper] }), worlds = rig.restWorldMatrices()
                let hand = try XCTUnwrap(parts[side > 0 ? .leftHand : .rightHand])
                let way = worlds[hand]!.transformPoint(.zero) - worlds[rig.joints[i].id]!.transformPoint(.zero), over = SkeletonMotion.turn(worlds[rig.joints[i].parentJointID!]!)
                rig.joints[i].restLocalTransform.rotation = (over.inverse * MotionTransfer.arc(way, [side, 0, 0]) * over * rig.joints[i].restLocalTransform.rotation).normalized()!
            }
            rig.ikConstraints = []
            rig.recomputeInverseBindMatrices()
            scene.skeletons[both.rig] = rig
            for move in hero.moves {
                let made = try bring(move.clipID, from: hero.rig, to: both.rig, in: scene, .init(tempo: .recorded)), found = try check(made.clip, both.rig, made.scene)
                XCTAssertEqual(found.findings.filter { ![.gap, .stretched].contains($0.problem) }.map(\.message), [], "\(tool) \(move.name)")
                let old = (try XCTUnwrap(scene.clips[move.clipID]), hero.rig), new = (made.clip, both.rig)
                for pair in [(BodyPart.leftUpperArm, BodyPart.leftForearm), (.rightForearm, .rightHand), (.neck, .head)] {
                    XCTAssertLessThan(try turnedAway(pair, old, new, made.scene), 2, "\(tool) \(move.name) \(pair)")
                }
            }
        }
    }

    /// Takes the thigh and shin keys out of a walk, and checks that IK alone then moves those bones.
    private func guidedByIK(_ clip: ClipID, of rig: SkeletonID, in scene: DocumentSnapshot) throws -> (scene: DocumentSnapshot, motion: SkeletonMotion) {
        var scene = scene, walk = try XCTUnwrap(scene.clips[clip])
        let source = try HumanBones(XCTUnwrap(scene.skeletons[rig])), joints = source.skeleton.joints
        for side in [source.left, source.right] {
            for bone in [side.thigh, side.shin] {
                let track = try XCTUnwrap(walk.tracks.firstIndex { $0.target == .jointRotation(rig, bone) })
                walk.tracks.remove(at: track)
            }
            let ik = try XCTUnwrap(source.skeleton.ikConstraints.first { $0.endEffectorJointID == side.foot && $0.weight > 0 })
            let goal = try XCTUnwrap(ik.targetObjectID)
            let keys = try XCTUnwrap(walk.tracks.first { $0.target == .objectTranslation(goal) }).keyframes
            XCTAssertGreaterThan(Set(keys.map(\.value)).count, 2)
        }
        scene.clips[walk.id] = walk
        var disabled = scene
        disabled.skeletons[rig]?.ikConstraints = []
        let motion = try SkeletonMotion(walk, of: rig, in: scene), withoutIK = try SkeletonMotion(walk, of: rig, in: disabled)
        for side in [source.left, source.right] {
            let ankle = try XCTUnwrap(joints.firstIndex { $0.id == side.foot })
            let shifts = zip(motion.poses, withoutIK.poses).map { simd_distance($0.places[ankle], $1.places[ankle]) }
            XCTAssertGreaterThan(try XCTUnwrap(shifts.max()), 0.2)
            for bone in [side.thigh, side.shin] {
                let i = try XCTUnwrap(joints.firstIndex { $0.id == bone }), above = try XCTUnwrap(joints.firstIndex { $0.id == joints[i].parentJointID })
                /// How far the bone turns against its parent over the clip, in radians.
                func swing(_ motion: SkeletonMotion) throws -> Double {
                    let turns = motion.poses.map { $0.turns[above].inverse * $0.turns[i] }
                    return try XCTUnwrap(turns.map { $0.angularDistanceRadians(to: turns[0]) }.max())
                }
                XCTAssertGreaterThan(try swing(motion), 0.3, joints[i].name)
                XCTAssertLessThan(try swing(withoutIK), 1e-6, joints[i].name)
            }
        }
        return (scene, motion)
    }

    /// The two bones reaching each ankle have only IK to guide them. Foot and toe keys still roll the sole.
    func testKeyedIKWalkTransfersAcrossRolledLegAxesWithoutTargetIK() throws {
        let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [.walk]))
        let both = try add(CharacterBody(.small), "Friend", moves: .init(moves: []), to: hero.scene)
        let (scene, sampled) = try guidedByIK(hero.moves[0].clipID, of: hero.rig, in: both.scene)

        var target = try XCTUnwrap(scene.skeletons[both.rig])
        target.ikConstraints = []
        let body = try HumanBones(target)
        func transfer(_ rig: SkeletonResource) throws -> SkeletonMotion {
            var input = scene
            input.skeletons[rig.id] = rig
            let made = try input.bringMove(sampled, to: rig.id)
            let after = try DocumentReducer.apply(command: made.command, to: input, selection: .init()).get().snapshot
            let clip = try XCTUnwrap(after.clips[made.clip.clipID])
            XCTAssertTrue(try XCTUnwrap(after.skeletons[rig.id]).ikConstraints.isEmpty)
            XCTAssertTrue(made.clip.motion.plantsFeet)
            XCTAssertEqual(made.concerns, [])
            let report = try MotionCheck(clip, of: rig.id, in: after, speed: made.speed)
            XCTAssertEqual(report.findings.map(\.message), [])
            XCTAssertLessThan(try XCTUnwrap(report.slide), 0.02)
            let output = try SkeletonMotion(clip, of: rig.id, in: after)
            XCTAssertTrue(output.loops)
            XCTAssertEqual(output.poses.count, made.clip.motion.frames + 1)

            // Replace a thigh key and verify the edited pose moves the ankle.
            let track = try XCTUnwrap(clip.tracks.first { $0.target == .jointRotation(rig.id, body.left.thigh) })
            let first = try XCTUnwrap(track.keyframes.first { $0.tick == clip.startTick })
            guard case .quat(let turn) = first.value else { throw PolyCoreError.invalidOperation("Expected a rotation key.") }
            let key = Keyframe(tick: first.tick, value: .quat(turn * Quatd(axis: [1, 0, 0], angleDegrees: 15)))
            let edit = DocumentCommand.insertKeyframe(clipID: clip.id, target: track.target, keyframe: key, replaceExisting: true)
            let edited = try DocumentReducer.apply(command: edit, to: after, selection: .init()).get().snapshot
            let changed = try SkeletonMotion(XCTUnwrap(edited.clips[clip.id]), of: rig.id, in: edited, frames: clip.startFrame...clip.startFrame)
            let ankle = try XCTUnwrap(rig.joints.firstIndex { $0.id == body.left.foot })
            XCTAssertGreaterThan(simd_distance(output.poses[0].places[ankle], changed.poses[0].places[ankle]), 0.05)
            return output
        }
        let plain = try transfer(target)
        let rest = target.restWorldMatrices()
        // Roll around each bone's local Y and compensate its children in the new basis.
        for side in [body.left, body.right] {
            for (id, angle) in [(side.thigh, 55.0), (side.shin, -75.0), (side.foot, 40.0)] {
                let roll = Quatd(axis: [0, 1, 0], angleDegrees: angle)
                let i = try XCTUnwrap(target.joints.firstIndex { $0.id == id })
                target.joints[i].restLocalTransform.rotation = target.joints[i].restLocalTransform.rotation * roll
                for child in target.joints.indices where target.joints[child].parentJointID == id {
                    let local = target.joints[child].restLocalTransform
                    target.joints[child].restLocalTransform.translation = roll.inverse.rotate(local.translation)
                    target.joints[child].restLocalTransform.rotation = roll.inverse * local.rotation
                }
            }
        }
        target.recomputeInverseBindMatrices()
        let rolledRest = target.restWorldMatrices()
        for (id, matrix) in rest {
            XCTAssertLessThan(simd_distance(matrix.transformPoint(.zero), try XCTUnwrap(rolledRest[id]).transformPoint(.zero)), 1e-10)
        }
        for side in [body.left, body.right] {
            for id in [side.thigh, side.shin, side.foot] {
                let old = SkeletonMotion.turn(try XCTUnwrap(rest[id]))
                let new = SkeletonMotion.turn(try XCTUnwrap(rolledRest[id]))
                XCTAssertGreaterThan(old.angularDistanceRadians(to: new), 0.5)
            }
        }
        let rolled = try transfer(target)
        XCTAssertEqual(plain.poses.count, rolled.poses.count)
        XCTAssertEqual(plain.rate, rolled.rate)
        for side in [body.left, body.right] {
            for id in [side.foot, try XCTUnwrap(side.toes)] {
                let i = try XCTUnwrap(target.joints.firstIndex { $0.id == id })
                let path = plain.poses.map { $0.places[i] }
                let errors = zip(path, rolled.poses).map { simd_distance($0, $1.places[i]) }
                // The walk starts each foot's stride half a cycle apart.
                let strike = side.foot == body.left.foot ? 0 : (path.count - 1) / 2
                let excursion = try XCTUnwrap(path.map { simd_distance($0, path[strike]) }.max())
                let forward = path.map { simd_dot($0, body.forward) }
                let span = try XCTUnwrap(forward.max()) - XCTUnwrap(forward.min())
                XCTAssertGreaterThan(excursion, 0.2)
                XCTAssertGreaterThan(span, 0.2)
                XCTAssertLessThan(try XCTUnwrap(errors.max()), 1e-5, target.joints[i].name)
            }
        }
    }

    /// The ground below a walk on the spot goes by as fast whichever way the target was made to face.
    func testKeyedIKWalkKeepsItsSpeedWhicheverWayTheTargetFaces() throws {
        for tempo in MotionTransferSettings.Tempo.allCases {
            var straight: (motion: TransferredMotion, film: SkeletonMotion, slide: Double)?
            for turn in [0.0, 75] {
                let note = "\(tempo) \(turn)"
                let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [.walk]))
                let both = try add(CharacterBody(.small), "Friend", turn: turn, moves: .init(moves: []), to: hero.scene)
                var scene = try guidedByIK(hero.moves[0].clipID, of: hero.rig, in: both.scene).scene
                scene.skeletons[both.rig]?.ikConstraints = []
                let made = try bring(hero.moves[0].clipID, from: hero.rig, to: both.rig, in: scene, .init(tempo: tempo))
                let report = try MotionCheck(made.clip, of: both.rig, in: made.scene, speed: made.motion.speed)
                XCTAssertEqual(report.findings.map(\.message), [], note)
                XCTAssertTrue(made.motion.plantsFeet, note)
                let film = try SkeletonMotion(made.clip, of: both.rig, in: made.scene), slide = try XCTUnwrap(report.slide)
                guard let first = straight else { straight = (made.motion, film, slide); continue }
                XCTAssertGreaterThan(first.motion.speed, 0.5, note)
                XCTAssertEqual(made.motion.speed, first.motion.speed, accuracy: 1e-9, note)
                XCTAssertEqual(made.motion.duration, first.motion.duration, note)
                XCTAssertEqual(slide, first.slide, accuracy: 1e-6, note)
                // Turned back, every bone takes the same way, up and down as well.
                XCTAssertEqual(film.poses.count, first.film.poses.count, note)
                let back = Quatd(axis: [0, 1, 0], angleDegrees: -turn)
                let errors = zip(film.poses, first.film.poses).flatMap { zip($0.places, $1.places).map { simd_distance(back.rotate($0), $1) } }
                XCTAssertLessThan(try XCTUnwrap(errors.max()), 1e-6, note)
            }
        }
    }

    /// A target that rests on its belly has no front to tell its heading. The motion keeps its own one, and its speed.
    func testKeyedIKWalkKeepsItsSpeedOnATargetThatRestsLying() throws {
        let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [.walk]))
        let both = try add(CharacterBody(.small), "Friend", moves: .init(moves: []), to: hero.scene)
        let (scene, walk) = try guidedByIK(hero.moves[0].clipID, of: hero.rig, in: both.scene)
        let source = try XCTUnwrap(scene.skeletons[hero.rig])
        let speeds = try [0.0, 45, 75].map { turn in
            var target = try XCTUnwrap(scene.skeletons[both.rig])
            let lie = Quatd(axis: [0, 1, 0], angleDegrees: turn) * Quatd(axis: [1, 0, 0], angleDegrees: 90)
            for i in target.joints.indices where target.joints[i].parentJointID == nil {
                target.joints[i].restLocalTransform.translation = lie.rotate(target.joints[i].restLocalTransform.translation)
                target.joints[i].restLocalTransform.rotation = lie * target.joints[i].restLocalTransform.rotation
            }
            target.recomputeInverseBindMatrices()
            return try MotionTransfer.transfer(walk, to: target, match: BoneMatch(from: source, to: target)).speed
        }
        XCTAssertGreaterThan(speeds[0], 0.5)
        for speed in speeds { XCTAssertEqual(speed, speeds[0], accuracy: 1e-9) }
    }

    func testItIsOneUndoStepAndLeavesTheRestAlone() throws {
        let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [.walk])), both = try add(CharacterBody(.small), "Friend", moves: .init(moves: [.walk]), to: hero.scene)
        XCTAssertThrowsError(try bring(hero.moves[0].clipID, from: hero.rig, to: both.rig, in: both.scene)) { XCTAssertTrue($0.localizedDescription.contains("Friend Walk")) }
        let rig = try XCTUnwrap(both.scene.skeletons[both.rig]), source = try XCTUnwrap(both.scene.skeletons[hero.rig])
        let motion = try MotionTransfer.transfer(try SkeletonMotion(both.scene.clips[hero.moves[0].clipID]!, of: hero.rig, in: both.scene), to: rig, match: BoneMatch(from: source, to: rig), size: BodyMeasure(of: rig, in: both.scene))
        let made = try both.scene.transferCommand(motion, to: both.rig, name: "Friend Walk", replaces: true)
        let after = try DocumentReducer.apply(command: made.command, to: both.scene, selection: .init()).get().snapshot
        XCTAssertEqual(made.clip.clipID, both.moves[0].clipID)
        XCTAssertEqual(after.clips.count, both.scene.clips.count)
        XCTAssertEqual(after.objects.filter { both.scene.objects[$0.key] != nil }, both.scene.objects)
        XCTAssertTrue(after.objects.values.allSatisfy { both.scene.objects[$0.id] != nil || $0.name.contains(" Pole") || $0.name.contains(" Goal") })
        XCTAssertEqual(after.clips[hero.moves[0].clipID], both.scene.clips[hero.moves[0].clipID])
        XCTAssertEqual(after.renderSettings.activeClipID, made.clip.clipID)
    }

    func testTravelTempoAndRate() throws {
        let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [.walk])), both = try add(CharacterBody(.small, height: 0.9), "Friend", moves: .init(moves: []), to: hero.scene), id = hero.moves[0].clipID
        let still = try bring(id, from: hero.rig, to: both.rig, in: both.scene), over = try bring(id, from: hero.rig, to: both.rig, in: both.scene, .init(travel: .overGround))
        let ahead = try check(over.clip, both.rig, over.scene)
        XCTAssertEqual(ahead.findings.map(\.message), [])
        XCTAssertFalse(over.motion.loops)
        XCTAssertEqual(ahead.travel, still.motion.speed * ahead.seconds, accuracy: 0.03)
        XCTAssertEqual(try XCTUnwrap(ahead.speed), 0, accuracy: 0.01)
        // And back on the spot.
        let third = try add(CharacterBody(.hero), "Third", moves: .init(moves: []), to: over.scene)
        let back = try bring(over.clip.id, from: both.rig, to: third.rig, in: third.scene, .init(travel: .onTheSpot))
        XCTAssertLessThan(try check(back.clip, third.rig, back.scene).travel, 0.03)
        let slow = try bring(id, from: hero.rig, to: both.rig, in: both.scene, .init(tempo: .recorded, fps: 24))
        XCTAssertEqual(slow.motion.duration, 1)
        XCTAssertEqual(slow.clip.fps, 24)
        XCTAssertGreaterThan(slow.clip.frameCount * 30 / 24, still.clip.frameCount)
    }

    func testACorrectionIsFollowed() throws {
        let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [.attack])), both = try add(CharacterBody(.tall), "Friend", moves: .init(moves: []), to: hero.scene)
        let rig = try XCTUnwrap(both.scene.skeletons[both.rig]), head = try XCTUnwrap(BodyParts(rig)[.head])
        let made = try bring(hero.moves[0].clipID, from: hero.rig, to: both.rig, in: both.scene) { $0.set(nil, for: head) }
        XCTAssertFalse(made.clip.tracks.contains { $0.target == .jointRotation(rig.id, head) })
    }

    /// Both hands on one staff, swung from the shoulder to the ground: the hold stays the same on longer and on shorter arms.
    /// The joints of a person who lies on the floor are close to it. A thicker figure lies on the floor too, and not in it.
    func testAFigureLiesOnTheFloor() throws {
        let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [.idle])), clip = try XCTUnwrap(hero.scene.clips[hero.moves[0].clipID])
        for tip in [-90.0, 90] {
            var fall = try SkeletonMotion(clip, of: hero.rig, in: hero.scene)
            let home = fall.poses[0], parts = BodyParts(fall.skeleton), foot = home.places[try XCTUnwrap(fall.skeleton.joints.firstIndex { $0.id == parts[.leftFoot] })], pivot = SIMD3(0, 0, foot.z)
            fall.poses = (0...60).map { f in
                var p = home
                let turn = Quatd(axis: [1, 0, 0], angleDegrees: tip * MotionTransfer.ease(Double(f - 10) / 30))
                p.places = home.places.map { pivot + turn.rotate($0 - pivot) }
                p.turns = home.turns.map { turn * $0 }
                let up = max(0, 0.03 - p.places.map(\.y).min()!)
                p.places = p.places.map { $0 + [0, up, 0] }
                return p
            }
            fall.loops = false
            fall.size = nil
            for build in [CharacterBody.Build.hero, .small, .tall] {
                let guest = try add(CharacterBody(build), "Guest", moves: .init(moves: [])), made = try guest.scene.bringMove(fall, to: guest.rig), place = "\(build), \(tip)"
                let check = try XCTUnwrap(made.check)
                XCTAssertEqual(check.findings.filter { [.bodyBelowFloor, .footBelowFloor, .suddenJump, .stretched, .gap].contains($0.problem) }.map(\.message), [], place)
                // It really lies there.
                let after = try DocumentReducer.apply(command: made.command, to: guest.scene, selection: .init()).get().snapshot, rig = try XCTUnwrap(after.skeletons[guest.rig])
                let end = try XCTUnwrap(SkeletonMotion(XCTUnwrap(after.clips[made.clip.clipID]), of: rig.id, in: after).poses.last), size = try XCTUnwrap(BodyMeasure(of: rig, in: after))
                for part in [BodyPart.hips, .chest] { XCTAssertLessThan(end.places[try XCTUnwrap(rig.joints.firstIndex { $0.id == BodyParts(rig)[part] })].y, size.floor + size.leg * 0.6, place) }
            }
        }
    }

    /// Somebody who crawls on the belly through the room faces forward too, whichever way the belly tips.
    func testAFigureOnTheBellyFacesForward() throws {
        let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [.idle])), clip = try XCTUnwrap(hero.scene.clips[hero.moves[0].clipID])
        for (tip, way) in [(85.0, -90.0), (95, -90), (85, 90), (95, 180), (95, 0)] {
            var crawl = try SkeletonMotion(clip, of: hero.rig, in: hero.scene)
            let turn = Quatd(axis: [0, 1, 0], angleDegrees: way) * Quatd(axis: [1, 0, 0], angleDegrees: tip)
            crawl.poses = crawl.poses.map { pose in
                var p = pose
                p.places = pose.places.map { turn.rotate($0) + [0, 0.15, 0] }
                p.turns = pose.turns.map { turn * $0 }
                return p
            }
            crawl.size = nil
            let guest = try add(CharacterBody(.hero), "Guest", moves: .init(moves: [])), made = try guest.scene.bringMove(crawl, to: guest.rig)
            let after = try DocumentReducer.apply(command: made.command, to: guest.scene, selection: .init()).get().snapshot
            let rig = try XCTUnwrap(after.skeletons[guest.rig]), first = try XCTUnwrap(SkeletonMotion(XCTUnwrap(after.clips[made.clip.clipID]), of: rig.id, in: after).poses.first)
            func at(_ part: BodyPart) throws -> SIMD3<Double> { first.places[try XCTUnwrap(rig.joints.firstIndex { $0.id == BodyParts(rig)[part] })] }
            XCTAssertGreaterThan(simd_normalize(try at(.head) - at(.hips)).z, 0.85, "\(tip), \(way)")
        }
    }

    func testTwoHandsKeepTheirHold() throws {
        let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [.attack])), clip = try XCTUnwrap(hero.scene.clips[hero.moves[0].clipID])
        var swing = try SkeletonMotion(clip, of: hero.rig, in: hero.scene)
        let rig = swing.skeleton, parts = BodyParts(rig), home = swing.poses[0]
        func at(_ part: BodyPart) -> Int { rig.joints.firstIndex { $0.id == parts[part] }! }
        // The left arm mirrors the reach of a right arm that swings down in front.
        swing.poses = (0...30).map { f in
            var p = home
            let angle = -150 + 110 * Double(f) / 30, reach = Quatd(axis: [1, 0, 0], angleDegrees: angle)
            for (upper, lower, hand, x) in [(BodyPart.rightUpperArm, BodyPart.rightForearm, BodyPart.rightHand, 0.0), (.leftUpperArm, .leftForearm, .leftHand, 0.05)] {
                let i = at(upper), j = at(lower), k = at(hand), shoulder = home.places[i], long = simd_distance(home.places[i], home.places[j]), low = simd_distance(home.places[j], home.places[k])
                let goal = SIMD3(x, shoulder.y, home.places[i].z) + reach.rotate([0, -0.36, x * 2]), way = goal - shoulder, d = simd_length(way), c = (long * long + d * d - low * low) / (2 * long * d)
                let dir = way / d, side = simd_normalize(simd_cross(dir, simd_cross(SIMD3(upper == .leftUpperArm ? 1 : -1, -0.3, 0), dir)))
                p.places[j] = shoulder + dir * long * c + side * long * (1 - c * c).squareRoot()
                p.places[k] = goal
                p.turns[i] = MotionTransfer.arc(home.places[j] - home.places[i], p.places[j] - shoulder) * home.turns[i]
                p.turns[j] = MotionTransfer.arc(home.places[k] - home.places[j], goal - p.places[j]) * home.turns[j]
                p.turns[k] = reach * home.turns[k]
            }
            return p
        }
        swing.loops = false
        func spots(_ m: SkeletonMotion, _ q: BodyParts) -> [SIMD3<Double>] {
            let l = m.skeleton.joints.firstIndex { $0.id == q[.leftHand] }!, r = m.skeleton.joints.firstIndex { $0.id == q[.rightHand] }!
            return m.poses.map { $0.turns[r].inverse.rotate($0.places[l] - $0.places[r]) }
        }
        let before = spots(swing, parts)
        XCTAssertLessThan(before.map { simd_distance($0, before[0]) }.max()!, 0.002)
        for build in CharacterBody.Build.allCases {
            let friend = try add(CharacterBody(build), "Friend", moves: .init(moves: []), to: hero.scene), target = try XCTUnwrap(friend.scene.skeletons[friend.rig]), size = BodyMeasure(of: target, in: friend.scene)
            let motion = try MotionTransfer.transfer(swing, to: target, match: BoneMatch(from: rig, to: target), size: size)
            let made = try friend.scene.transferCommand(motion, to: target.id, name: "Friend Swing"), scene = try DocumentReducer.apply(command: made.command, to: friend.scene, selection: .init()).get().snapshot
            let after = spots(try SkeletonMotion(scene.clips[made.clip.clipID]!, of: target.id, in: scene), BodyParts(target)), arm = size!.arm
            XCTAssertLessThan(after.map { simd_distance($0, after[0]) }.max()!, 0.02 * arm, "\(build)")
            XCTAssertEqual(simd_length(after[0]) / arm, simd_length(before[0]) / swing.size!.arm, accuracy: 0.02, "\(build)")
        }
    }

    /// FBX files of older versions call a bone "Hips.001" when a part of the body has its name.
    func testNumberedNamesAreMatched() throws {
        let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [])), rig = try XCTUnwrap(hero.scene.skeletons[hero.rig])
        var old = rig
        for i in old.joints.indices { old.joints[i].name += ".001" }
        XCTAssertEqual(BoneMatch(from: old, to: rig).sources, Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0.id) }))
    }

    func testAScriptBringsAMove() throws {
        let hero = try add(CharacterBody(.hero), "Hero", moves: .init(moves: [.walk])), both = try add(CharacterBody(.small), "Friend", moves: .init(moves: []), to: hero.scene)
        let rig = try XCTUnwrap(both.scene.skeletons[both.rig]), source = try XCTUnwrap(both.scene.skeletons[hero.rig]), head = try XCTUnwrap(BodyParts(rig)[.head]), neck = try XCTUnwrap(BodyParts(rig)[.neck])
        func run(_ more: [String: Any]) throws -> (DocumentSnapshot, [String: Any]) {
            let command = ["op": "motion.transfer", "skeletonID": both.rig.uuidString, "sourceSkeletonID": hero.rig.uuidString, "clipID": hero.moves[0].clipID.uuidString].merging(more) { $1 }
            let plan = try AutomationRegistry.prepare(try JSONSerialization.data(withJSONObject: ["version": 1, "commands": [command]]), snapshot: both.scene, services: .evaluated())
            let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? [String: Any]), result = try XCTUnwrap((reply["results"] as? [[String: Any]])?.first)
            return (try DocumentReducer.apply(command: try XCTUnwrap(plan.command), to: both.scene, selection: .init()).get().snapshot, result)
        }
        let (after, result) = try run(["tempo": "recorded", "stillBones": [head.uuidString], "bones": [neck.uuidString], "sourceBones": [try XCTUnwrap(BodyParts(source)[.head]).uuidString]])
        XCTAssertEqual(result["name"] as? String, "Friend Walk")
        XCTAssertEqual(result["findings"] as? [String], [])
        XCTAssertEqual(result["feetPlanted"] as? Bool, true)
        XCTAssertEqual((result["matches"] as? [Any])?.count, rig.joints.count - 1)
        XCTAssertEqual(after.clips.count, 2)
        for wrong: [String: Any] in [["tempo": "quick"], ["bones": [neck.uuidString]], ["stillBones": [UUID().uuidString]], ["startFrame": 9, "endFrame": 2], ["name": "Hero Walk"]] { XCTAssertThrowsError(try run(wrong), "\(wrong)") }
    }
}
