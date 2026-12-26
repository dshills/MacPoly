import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

/// Ready characters: every body moves without sliding, and the check that says so also finds broken motion.
final class CharacterMotionTests: XCTestCase {
    private func made(_ body: CharacterBody = .init(), moves: HumanMoveSettings = .init(), at place: SIMD3<Double> = .zero, turn: Double = 0) throws -> (scene: DocumentSnapshot, rig: SkeletonID, moves: [MadeMove]) {
        let empty = DocumentSnapshot.makeEmpty(), command = try empty.characterCommand(body, name: "Hero", at: place, turn: turn, moves: moves)
        return (try DocumentReducer.apply(command: command.command, to: empty, selection: .init()).get().snapshot, command.skeletonID, command.moves)
    }

    private func check(_ clip: ClipID, _ rig: SkeletonID, _ scene: DocumentSnapshot, speed: Double? = nil) throws -> MotionCheck {
        try MotionCheck(try XCTUnwrap(scene.clips[clip]), of: rig, in: scene, speed: speed)
    }

    func testEveryBodyMovesWellInEveryStyle() throws {
        for build in CharacterBody.Build.allCases { for style in HumanMove.Style.allCases {
            let (scene, rig, moves) = try made(CharacterBody(build), moves: .init(style: style), at: [2, 0, -1], turn: 40)
            XCTAssertEqual(moves.map(\.name), ["Hero Idle", "Hero Walk", "Hero Run", "Hero Jump", "Hero Attack"])
            for move in moves {
                let found = try check(move.clipID, rig, scene), place = "\(build) \(style) \(move.name)"
                XCTAssertEqual(found.findings.map(\.message), [], place)
                XCTAssertEqual(try XCTUnwrap(found.speed), move.motion.speed, accuracy: 0.01, place)
                XCTAssertEqual(found.loops, move.motion.move.loops, place)
                XCTAssertLessThan(found.travel, 1e-6, place)
            }
        } }
    }

    func testOddProportionsAndPacesStillWork() throws {
        for body in [CharacterBody(.hero, height: 0.3), CharacterBody(.tall, height: 6), CharacterBody(.small, head: 0.42, legs: 0.25), CharacterBody(.stocky, width: 1.8), CharacterBody(.realistic, legs: 0.6, width: 0.6)] {
            for speed in [0.6, 1.5] {
                let (scene, rig, moves) = try made(body, moves: .init(speed: speed, fps: speed > 1 ? 60 : 30))
                for move in moves { XCTAssertEqual(try check(move.clipID, rig, scene).findings.map(\.message), [], "\(body.height) \(body.head) \(body.legs) \(body.width) at \(speed): \(move.name)") }
            }
        }
    }

    /// One closed skin. No joint can open, because there is nothing to come apart.
    func testTheBodyIsClosedAndEveryPointFollowsABone() throws {
        for build in CharacterBody.Build.allCases {
            let body = try CharacterBody(build).make(name: "Rig"), mesh = body.mesh
            struct Edge: Hashable { let a, b: UInt64 }
            var uses = [Edge: Int]()
            for face in mesh.faces { let ring = (0..<Int(face.cornerCount)).map { mesh.corners[Int(face.cornerStart) + $0].vertexID }
                for k in ring.indices { uses[Edge(a: ring[k], b: ring[(k + 1) % ring.count]), default: 0] += 1 } }
            XCTAssertTrue(uses.allSatisfy { $0.value == 1 && uses[Edge(a: $0.key.b, b: $0.key.a)] == 1 }, "\(build) has a hole or a face turned inside out")
            for vertex in mesh.vertices { XCTAssertEqual(try XCTUnwrap(body.binding.vertexWeights[vertex.id]).weights.sum(), 1, accuracy: 1e-5) }
            XCTAssertLessThan(mesh.cornerCount - 2 * mesh.faceCount, 850)
            XCTAssertEqual(mesh.vertices.map(\.position.y).min()!, 0, accuracy: 1e-9)
            XCTAssertEqual(mesh.vertices.map(\.position.y).max()!, CharacterBody(build).height, accuracy: 1e-9)
        }
    }

    /// The slimmer body of a drawn figure uses every part and moves as well as the others.
    func testADrawnFigureIsClosedAndMovesWell() throws {
        for preset in FaceShape.Preset.allCases {
            let look = CharacterBody(.hero, detail: .medium, face: preset.face), body = try look.make(name: "Rig"), mesh = body.mesh
            struct Edge: Hashable { let a, b: UInt64 }
            var uses = [Edge: Int]()
            for face in mesh.faces { let ring = (0..<Int(face.cornerCount)).map { mesh.corners[Int(face.cornerStart) + $0].vertexID }
                for k in ring.indices { uses[Edge(a: ring[k], b: ring[(k + 1) % ring.count]), default: 0] += 1 } }
            XCTAssertTrue(uses.allSatisfy { $0.value == 1 && uses[Edge(a: $0.key.b, b: $0.key.a)] == 1 }, "\(preset) has a hole or a face turned inside out")
            XCTAssertEqual(Set(mesh.faces.map { body.slots[Int($0.materialSlot)] }), Set(CharacterBody.Part.allCases))
            guard preset == .fighter else { continue }
            let (scene, rig, moves) = try made(look, moves: .init(moves: [.walk, .run, .twoHandChop]), at: [1, 0, 2], turn: 30)
            for move in moves { XCTAssertEqual(try check(move.clipID, rig, scene).findings.map(\.message), [], move.name) }
        }
    }

    /// A face, clothes and separate fingers, on the same bones and with the same moves.
    func testDetailedBodiesAreClosedAndMoveWell() throws {
        for build in CharacterBody.Build.allCases {
            let plain = try CharacterBody(build).make(name: "Rig"), body = try CharacterBody(build, detail: .medium).make(name: "Rig"), mesh = body.mesh, height = CharacterBody(build).height
            // The bones of the simple figure come first, and the fingers hang below them.
            XCTAssertEqual(Array(body.skeleton.joints.map(\.name).prefix(plain.skeleton.joints.count)), plain.skeleton.joints.map(\.name))
            XCTAssertEqual(body.skeleton.joints.count, plain.skeleton.joints.count + 32)
            struct Edge: Hashable { let a, b: UInt64 }
            var uses = [Edge: Int]()
            for face in mesh.faces { let ring = (0..<Int(face.cornerCount)).map { mesh.corners[Int(face.cornerStart) + $0].vertexID }
                for k in ring.indices { uses[Edge(a: ring[k], b: ring[(k + 1) % ring.count]), default: 0] += 1 } }
            XCTAssertTrue(uses.allSatisfy { $0.value == 1 && uses[Edge(a: $0.key.b, b: $0.key.a)] == 1 }, "\(build) has a hole or a face turned inside out")
            for vertex in mesh.vertices { XCTAssertEqual(try XCTUnwrap(body.binding.vertexWeights[vertex.id]).weights.sum(), 1, accuracy: 1e-5) }
            XCTAssertEqual(mesh.cornerCount - 2 * mesh.faceCount, CharacterBody.Detail.medium.triangles, accuracy: 2_500)
            XCTAssertEqual(mesh.vertices.map(\.position.y).min()!, 0, accuracy: height * 1e-4)
            // Hair stands off the crown a little.
            XCTAssertEqual(mesh.vertices.map(\.position.y).max()!, height, accuracy: height * 0.04)
            let used = Set(mesh.faces.map { body.slots[Int($0.materialSlot)] })
            // Lashes, lines, iris rims and lights belong to drawn faces.
            XCTAssertEqual(used, Set(CharacterBody.Part.allCases).subtracting([.lashes, .lines, .irisRims, .glints]))

            let (scene, rig, moves) = try made(CharacterBody(build, detail: .medium), moves: .init(moves: build == .hero ? [.walk, .run, .frontFlip, .swordSlash] : [.walk, .twoHandChop]), at: [1, 0, 2], turn: 30)
            for move in moves { XCTAssertEqual(try check(move.clipID, rig, scene).findings.map(\.message), [], "\(build) \(move.name)") }
        }
    }

    func testOddDetailedBodiesCanBeMade() throws {
        for body in [CharacterBody(.hero, height: 0.3, detail: .medium), CharacterBody(.small, head: 0.42, legs: 0.25, detail: .medium), CharacterBody(.stocky, width: 1.8, detail: .medium),
                     CharacterBody(.realistic, legs: 0.6, width: 0.6, detail: .medium), CharacterBody(.realistic, height: 20, head: 0.10, detail: .medium), CharacterBody(.hero, detail: .high)] {
            XCTAssertNoThrow(try body.make(name: "Rig"), "\(body.height) \(body.head) \(body.legs) \(body.width)")
        }
    }

    func testFlipsAndWeaponMovesWorkOnEveryBody() throws {
        let extra = HumanMove.allCases.filter { !HumanMove.basic.contains($0) }
        for (build, style) in CharacterBody.Build.allCases.map({ ($0, HumanMove.Style.natural) }) + [(.hero, .bouncy), (.hero, .heavy)] {
            let (scene, rig, moves) = try made(CharacterBody(build), moves: .init(moves: extra, style: style), at: [-1, 0, 2], turn: 70)
            for move in moves {
                let found = try check(move.clipID, rig, scene), place = "\(build) \(style) \(move.name)"
                XCTAssertEqual(found.findings.map(\.message), [], place)
                // A cheer hops, too briefly to count on short legs, and not at all when it is heavy. Its arms move, so its balance point does not fall evenly.
                if move.motion.move == .cheer { if style != .natural { XCTAssertEqual(found.flight != nil, style == .bouncy, place) }; continue }
                XCTAssertEqual(found.flight != nil, move.motion.move.isFlip, place)
                if let flight = found.flight { XCTAssertEqual(flight.gravity, 1, accuracy: 0.05, place) }
            }
        }
    }

    /// Gestures say what they mean on every body: hands get where they should be, and the feet stay where they stand.
    func testFriendlyGesturesReadOnEveryBody() throws {
        XCTAssertEqual(HumanMove(word: "Hello"), .wave)
        XCTAssertEqual(HumanMove(word: "sit"), .sitDown)
        XCTAssertEqual(HumanMove(word: "shake head"), .shakeHead)
        XCTAssertNil(HumanMove(word: "teleport"))
        for (build, detail) in CharacterBody.Build.allCases.map({ ($0, CharacterBody.Detail.lowPoly) }) + [(.realistic, .medium)] {
            let (scene, id, moves) = try made(CharacterBody(build, detail: detail), moves: .init(moves: HumanMove.friendly))
            let rig = try XCTUnwrap(scene.skeletons[id]), body = try HumanBones(rig), size = BodyMeasure(body, in: scene), rest = rig.restWorldMatrices()
            func place(_ bone: JointID, _ worlds: [JointID: simd_double4x4]) -> SIMD3<Double> { worlds[bone]!.transformPoint(.zero) }
            for made in moves {
                let move = made.motion.move, name = "\(build) \(detail) \(made.name)"
                let frames = try (0...(move.loops ? made.motion.frames - 1 : made.motion.frames)).map { frame -> [JointID: simd_double4x4] in
                    let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: made.clipID, frame: frame).pose
                    return SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)).jointWorldMatrices
                }
                func turned(_ bone: JointID, _ v: SIMD3<Double>, _ f: Int) -> SIMD3<Double> { (frames[f][bone]! * rest[bone]!.inverse).transformDirection(v) }
                // No arm snaps from one frame to the next, and a loop closes.
                for bone in [body.left.upperArm, body.left.forearm, body.right.upperArm, body.right.forearm] {
                    for f in frames.indices where f > 0 || move.loops {
                        let a = simd_quatd(frames[f == 0 ? frames.count - 1 : f - 1][bone]!), b = simd_quatd(frames[f][bone]!)
                        XCTAssertLessThan(2 * acos(min(1, abs(simd_dot(a, b)))) * 180 / .pi, 30, "\(name) frame \(f)")
                    }
                }
                if move != .dance, move != .cheer { for foot in [body.left.foot, body.right.foot] { for f in frames { XCTAssertLessThan(simd_distance(place(foot, f), place(foot, frames[0])), size.leg * 0.004, name) } } }
                let hold = try body.handle(size), middle = frames.count / 2
                switch move {
                case .wave:
                    XCTAssertGreaterThan(place(body.right.hand, frames[middle]).y, place(body.right.upperArm, frames[middle]).y + size.arm * 0.25, name)
                    XCTAssertGreaterThan(turned(body.right.hand, hold.palm, middle).z, 0.8, "\(name): the palm faces the person greeted")
                case .nod: XCTAssertLessThan(frames.indices.map { turned(body.head, body.forward, $0).y }.min()!, -0.4, name)
                case .shakeHead:
                    let turns = frames.indices.map { turned(body.head, body.forward, $0).x }
                    XCTAssertLessThan(turns.min()!, -0.45, name); XCTAssertGreaterThan(turns.max()!, 0.45, name)
                case .point: XCTAssertGreaterThan(turned(body.right.hand, hold.fingers, middle).z, 0.95, name)
                case .cheer: for hand in [body.left.hand, body.right.hand] { XCTAssertGreaterThan(frames.map { place(hand, $0).y - place(body.head, $0).y }.max()!, size.arm * 0.3, name) }
                case .sitDown:
                    let seat = try XCTUnwrap(made.motion.seat), last = try XCTUnwrap(frames.last), hip = place(body.left.thigh, last), knee = place(body.left.shin, last)
                    XCTAssertEqual(hip.y, knee.y, accuracy: size.leg * 0.08, "\(name): the thighs lie flat")
                    XCTAssertEqual(seat.height, hip.y - size.thighBack - size.floor, accuracy: size.leg * 0.02, name)
                    XCTAssertTrue((hip.z...knee.z).contains(-seat.behind), "\(name): the seat is under the thighs")
                default: XCTAssertTrue(move.loops, name)
                }
            }
        }
    }

    /// A flip that hangs in the air or drops like a stone is told apart from a real one.
    func testTheCheckMeasuresGravity() throws {
        for (stretch, right) in [(1.0, true), (2.0, false), (0.5, false)] {
            let (scene, rig, _) = try made(moves: .init(moves: [])), armature = try XCTUnwrap(scene.skeletons[rig]), body = try HumanBones(armature)
            let motion = try body.motion(.backFlip, size: BodyMeasure(body, in: scene), fps: 60), clip = AnimationClip(name: "Flip", fps: Int(60 / stretch), startFrame: 0, endFrame: 0)
            let command = try scene.poseKeysCommand(PoseKeys(poses: motion.poses), skeletonID: rig, clip: clip, label: "Flip")
            let after = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot, found = try check(clip.id, rig, after)
            XCTAssertEqual(!found.findings.contains { $0.problem == .wrongFall }, right, "time × \(stretch): \(found.findings.map(\.message))")
            XCTAssertEqual(try XCTUnwrap(found.flight).gravity, 1 / (stretch * stretch), accuracy: 0.1 / (stretch * stretch))
        }
    }

    func testShoulderCarryBalancesTheHandleBehindTheNeckThroughoutEachLoop() throws {
        let builds = CharacterBody.Build.allCases.map { CharacterBody($0) } +
            [CharacterBody(.realistic, detail: .medium, face: FaceShape.Preset.resolute.face)]
        for build in builds {
            let (scene, id, moves) = try made(build, moves: .init(moves: [.shoulderCarry, .carryWalk]))
            let rig = try XCTUnwrap(scene.skeletons[id]), body = try HumanBones(rig), size = BodyMeasure(body, in: scene)
            let rest = rig.restWorldMatrices(), grip = try body.handle(size)
            for move in moves {
                let label = "\(build.height) \(move.name)"
                XCTAssertEqual(move.motion.move.handsOnWeapon, 1)
                XCTAssertTrue(move.motion.move.loops)
                XCTAssertEqual(move.motion.speed > 0, move.motion.move == .carryWalk)
                XCTAssertEqual(try check(move.clipID, id, scene).findings.map(\.message), [], label)
                var clearance = Double.infinity, lowest = Double.infinity, highest = -Double.infinity
                for frame in stride(from: 0, through: move.motion.frames, by: 3) {
                    let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: move.clipID, frame: frame).pose
                    let worlds = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)).jointWorldMatrices
                    func point(_ id: JointID) throws -> SIMD3<Double> { try XCTUnwrap(worlds[id]).transformPoint(.zero) }
                    let hand = try XCTUnwrap(worlds[body.right.hand]) * (try XCTUnwrap(rest[body.right.hand])).inverse
                    let along = simd_normalize(hand.transformDirection(grip.blade))
                    let palm = hand.transformPoint(grip.place)
                    let center = try (point(body.left.upperArm) + point(body.right.upperArm)) / 2
                    let across = simd_dot(along, body.side)
                    XCTAssertGreaterThan(across, 0.65, label)
                    let offset = (palm + along * (simd_dot(center - palm, body.side) / across) - center) / size.arm
                    let up = simd_dot(offset, body.up)
                    clearance = min(clearance, -simd_dot(offset, body.forward))
                    lowest = min(lowest, up)
                    highest = max(highest, up)
                }
                XCTAssertGreaterThan(clearance, 0.12, label)
                XCTAssertGreaterThan(lowest, 0.08, label)
                XCTAssertLessThan(highest, 0.52, label)
            }
        }
    }

    /// Both hands stay on one handle, and what follows the right hand from the grip stays in the fist.
    func testBothHandsStayOnTheHandle() throws {
        for build in CharacterBody.Build.allCases {
            let (scene, id, moves) = try made(CharacterBody(build), moves: .init(moves: [.twoHandReady, .twoHandChop, .staffReady, .staffStrike]))
            let rig = try XCTUnwrap(scene.skeletons[id]), body = try HumanBones(rig), size = BodyMeasure(body, in: scene), rest = rig.restWorldMatrices()
            let right = try body.handle(size), left = try body.handle(size, isLeft: true), grip = try XCTUnwrap(scene.weaponGrip(skeletonID: id))
            XCTAssertEqual(grip.bone, "Hand.R")
            XCTAssertEqual(simd_distance(grip.position, right.place), 0, accuracy: 1e-9)
            for move in moves { for frame in stride(from: 0, through: move.motion.frames, by: 3) {
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: move.clipID, frame: frame).pose
                let worlds = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)).jointWorldMatrices
                func now(_ bone: JointID) throws -> simd_double4x4 { try XCTUnwrap(worlds[bone]) * (try XCTUnwrap(rest[bone])).inverse }
                let hold = try now(body.right.hand), middle = hold.transformPoint(right.place), blade = simd_normalize(hold.transformDirection(right.blade))
                let other = try now(body.left.hand).transformPoint(left.place) - middle
                XCTAssertLessThan(simd_length(other - blade * simd_dot(other, blade)), size.arm * 0.035, "\(build) \(move.name) frame \(frame)")
            } }
        }
    }

    /// The points that hands and feet follow stay out of sight. One that a person took for something else does not.
    func testHelpersAreKnownAsSuch() throws {
        var (scene, id, _) = try made(moves: .init(moves: [.walk, .frontFlip]))
        let hero = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData?.skinBinding?.skeletonID == id }), helpers = scene.quietHelpers
        XCTAssertEqual(helpers.count, scene.objects.count - 1)
        XCTAssertGreaterThanOrEqual(helpers.count, 4)
        XCTAssertTrue(helpers.values.allSatisfy { $0 == hero.id })
        let one = try XCTUnwrap(helpers.keys.first)
        scene.objects[one]?.name = "Lantern"
        XCTAssertNil(scene.quietHelpers[one])
        XCTAssertEqual(scene.quietHelpers.count, helpers.count - 1)
    }

    /// A drawn string hand ends beside the chin, in line with the bow, and the arrow leaves straight ahead.
    func testABowIsDrawnToTheChin() throws {
        for (build, detail) in CharacterBody.Build.allCases.map({ ($0, CharacterBody.Detail.lowPoly) }) + [(.realistic, .medium)] {
            let (scene, id, moves) = try made(CharacterBody(build, detail: detail), moves: .init(moves: [.bowShot])), shot = try XCTUnwrap(moves.first)
            let rig = try XCTUnwrap(scene.skeletons[id]), body = try HumanBones(rig), size = BodyMeasure(body, in: scene), rest = rig.restWorldMatrices()
            let grip = try XCTUnwrap(scene.weaponGrip(skeletonID: id, isBow: true))
            XCTAssertEqual(grip.bone, "Hand.L")
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: shot.clipID, frame: try XCTUnwrap(shot.motion.hitFrame)).pose
            let worlds = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)).jointWorldMatrices
            func place(_ bone: JointID) throws -> SIMD3<Double> { try XCTUnwrap(worlds[bone]).transformPoint(.zero) }
            let bow = try place(body.left.hand), string = try place(body.right.hand), head = try place(body.head), flight = simd_normalize(bow - string)
            XCTAssertLessThan(simd_distance(string, head), size.arm * 0.45, "\(build): the hand is not at the chin")
            XCTAssertGreaterThan(simd_dot(flight, body.forward), 0.93, "\(build): the arrow misses the target")
            let hold = try XCTUnwrap(worlds[body.left.hand]) * (try XCTUnwrap(rest[body.left.hand])).inverse
            XCTAssertGreaterThan(simd_dot(simd_normalize(hold.transformDirection(grip.fingers)), flight), 0.85, "\(build): the bow is turned away")
            XCTAssertGreaterThan(simd_dot(simd_normalize(hold.transformDirection(grip.direction)), body.up), 0.85, "\(build): the bow does not stand up")
        }
    }

    /// An armature from before keeps every clip as it was when it learns to flip.
    func testOldClipsStayTheSameWhenARigLearnsToFlip() throws {
        let (scene, id, moves) = try made(moves: .init(moves: [.idle, .walk, .run]))
        XCTAssertTrue(try XCTUnwrap(scene.skeletons[id]).ikConstraints.allSatisfy { $0.poleObjectID == nil }, "Plain moves need no moving aim.")
        let after = try DocumentReducer.apply(command: scene.humanMovesCommand(.init(moves: [.backFlip, .swordReady]), skeletonID: id).command, to: scene, selection: .init()).get().snapshot
        XCTAssertTrue(try XCTUnwrap(after.skeletons[id]).ikConstraints.allSatisfy { $0.poleObjectID != nil })
        func pose(_ scene: DocumentSnapshot, _ clip: ClipID, _ frame: Int) throws -> [JointID: simd_double4x4] {
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip, frame: frame).pose
            return SkinningEvaluator.evaluateSkeleton(try XCTUnwrap(scene.skeletons[id]), pose: pose, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)).jointWorldMatrices
        }
        for move in moves { for frame in 0...move.motion.frames {
            let a = try pose(scene, move.clipID, frame), b = try pose(after, move.clipID, frame)
            for (bone, world) in a { for k in 0..<4 { XCTAssertLessThan(simd_distance(world[k], try XCTUnwrap(b[bone])[k]), 1e-9, "\(move.name) \(frame)") } }
        } }
    }

    /// An elbow follows its object, and goes back to the fixed point when the object is gone.
    func testAnElbowFollowsItsAim() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        let tip = rig.joints[2].id, middle = rig.joints[1].id, aim = ObjectID()
        rig.ikConstraints = [.init(endEffectorJointID: tip, targetWorldPosition: [0, 1, 0], poleTargetPosition: [0, 0.5, 5])]
        func elbow(_ objects: [ObjectID: simd_double4x4]) throws -> SIMD3<Double> { try XCTUnwrap(SkinningEvaluator.evaluateSkeleton(rig, objectWorldMatrices: objects).jointWorldMatrices[middle]).transformPoint(.zero) }
        let fixed = try elbow([:])
        XCTAssertGreaterThan(fixed.z, 0.1)
        rig.ikConstraints[0].poleObjectID = aim
        XCTAssertLessThan(try elbow([aim: Transform(translation: [0, 0.5, -5]).matrix]).z, -0.1)
        XCTAssertEqual(simd_distance(try elbow([:]), fixed), 0, accuracy: 1e-12)
    }

    func testTheCheckFindsSlidingFeet() throws {
        let (scene, rig, moves) = try made(moves: .init(moves: [.walk])), pace = moves[0].motion.speed
        XCTAssertTrue(try check(moves[0].clipID, rig, scene, speed: pace).findings.isEmpty)
        let slow = try check(moves[0].clipID, rig, scene, speed: pace * 0.6)
        XCTAssertEqual(slow.findings.map(\.problem), [.slidingFoot])
        XCTAssertGreaterThan(try XCTUnwrap(slow.slide), 0.1)
    }

    func testTheCheckFindsAJumpingLoopAndASuddenJump() throws {
        var (scene, rig, moves) = try made(moves: .init(moves: [.idle])), id = moves[0].clipID
        let hips = try XCTUnwrap(scene.skeletons[rig]?.joints.first { $0.name == "Hips" })
        func shift(_ frames: ClosedRange<Int>, in scene: DocumentSnapshot) throws -> DocumentSnapshot {
            var out = scene
            let clip = try XCTUnwrap(scene.clips[id])
            let track = try XCTUnwrap(clip.tracks.first { $0.target == .jointTranslation(rig, hips.id) })
            for key in track.keyframes where frames.contains(where: { clip.tick(atFrame: $0) == key.tick }) {
                guard case .vec3(let v) = key.value else { continue }
                out = try DocumentReducer.apply(command: .insertKeyframe(clipID: id, target: track.target, keyframe: Keyframe(tick: key.tick, value: .vec3(v + SIMD3(0.2, 0, 0)), interpolation: .linear), replaceExisting: true),
                                                to: out, selection: .init()).get().snapshot
            }
            return out
        }
        let end = try XCTUnwrap(scene.clips[id]?.terminalKeyFrame)
        XCTAssertTrue(try check(id, rig, try shift(end...end, in: scene)).findings.contains { $0.problem == .loopJumps && $0.frame == end })
        XCTAssertTrue(try check(id, rig, try shift(20...30, in: scene)).findings.contains { $0.problem == .suddenJump && ($0.frame == 20 || $0.frame == 31) })
        _ = (moves, id); moves = []; scene = .makeEmpty()
    }

    /// A run of an earlier version took the upper arm almost level behind the back.
    func testTheCheckFindsAnArmTooFarBack() throws {
        let (first, rig, moves) = try made(moves: .init(moves: [.run])), id = moves[0].clipID
        var scene = first
        XCTAssertEqual(try check(id, rig, scene).findings.map(\.message), [])
        // The arms follow their hands, which now go farther up and back.
        for goal in try XCTUnwrap(scene.skeletons[rig]).ikConstraints where goal.name.hasPrefix("Hand") {
            let target = TrackTarget.objectTranslation(try XCTUnwrap(goal.targetObjectID))
            for key in try XCTUnwrap(scene.clips[id]?.tracks.first { $0.target == target }).keyframes {
                guard case .vec3(let v) = key.value else { continue }
                scene = try DocumentReducer.apply(command: .insertKeyframe(clipID: id, target: target, keyframe: Keyframe(tick: key.tick, value: .vec3(v + SIMD3(0, 0.15, -0.15)), interpolation: .linear), replaceExisting: true), to: scene, selection: .init()).get().snapshot
            }
        }
        let found = try check(id, rig, scene).findings
        XCTAssertEqual(found.map(\.problem), [.armTooFarBack], "\(found.map(\.message))")
        XCTAssertGreaterThan(try XCTUnwrap(found.first).amount, 62)
    }

    /// The check asks a body only for its legs, floor, forward direction and weight, so it takes any number of legs.
    func testTheCheckTakesAnyNumberOfLegs() throws {
        let (scene, rig, moves) = try made(moves: .init(moves: [.walk])), clip = try XCTUnwrap(scene.clips[moves[0].clipID]), pace = moves[0].motion.speed
        let armature = try XCTUnwrap(scene.skeletons[rig]), bones = try HumanBones(armature), person = try XCTUnwrap(StandingBody(armature, in: scene))
        XCTAssertEqual(person.legs.map(\.name), ["left foot", "right foot"])
        func body(_ legs: [StandingBody.Leg]) -> StandingBody {
            StandingBody(legs: legs, hips: person.hips, forward: person.forward, floor: person.floor, legLength: person.legLength, balance: person.balance)
        }
        // Two feet that are listed twice, as the four hooves of a pantomime horse.
        let hooves = zip(["front left hoof", "front right hoof", "hind left hoof", "hind right hoof"], person.legs + person.legs).map { StandingBody.Leg(name: $0, bones: $1.bones) }
        let four = try MotionCheck.Figure(rig, in: scene, body: body(hooves)), good = try MotionCheck(clip, of: four, in: scene, speed: pace), slow = try MotionCheck(clip, of: four, in: scene, speed: pace * 0.6)
        XCTAssertEqual(good.findings.map(\.message), [])
        XCTAssertEqual(slow.findings.map(\.problem), [.slidingFoot])
        XCTAssertTrue(try XCTUnwrap(slow.findings.first).message.contains(" hoof slides"), slow.findings[0].message)
        XCTAssertEqual(slow.slide, try MotionCheck(clip, of: rig, in: scene, speed: pace * 0.6).slide)
        // One foot alone is enough to find the pace.
        let one = try MotionCheck(clip, of: MotionCheck.Figure(rig, in: scene, body: body([.init(name: "wheel", bones: [bones.left.foot])])), in: scene)
        XCTAssertEqual(try XCTUnwrap(one.speed), pace, accuracy: pace * 0.05)
    }

    func testTheCheckFindsAGapBetweenPartsAndAFootInTheFloor() throws {
        // A head of its own that stays behind when the chest leans, and shoes through the floor.
        let (scene, rig, moves) = try made(moves: .init(moves: [.attack]))
        let armature = try XCTUnwrap(scene.skeletons[rig]), hips = UInt16(try XCTUnwrap(armature.joints.firstIndex { $0.name == "Hips" }))
        // A small hat with few corners, whose middle lies on the crown.
        let hat = MeshHandle.cube(), object = SceneObject(name: "Hat", collectionID: scene.rootCollectionID, transform: Transform(translation: [0, 1.52, 0], scale: [0.04, 0.03, 0.04]), kind: .mesh(.init(meshID: hat.meshID, materialSlots: [])))
        let weights = Dictionary(uniqueKeysWithValues: hat.vertices.map { ($0.id, VertexSkinInfluence(jointIndices: [hips, 0, 0, 0], weights: [1, 0, 0, 0])) })
        let worn = try DocumentReducer.apply(command: .batch(commands: [.addObject(object: object, mesh: hat), .bindMeshToSkeleton(objectID: object.id, binding: MeshSkinBinding(skeletonID: rig, vertexWeights: weights))], label: ""),
                                             to: scene, selection: .init()).get().snapshot
        let gap = try XCTUnwrap(check(moves[0].clipID, rig, worn).findings.first { $0.problem == .gap })
        XCTAssertTrue(gap.message.contains("Hat"), gap.message)

        var sunk = scene
        for i in armature.ikConstraints.indices where armature.ikConstraints[i].name.contains("Foot") {
            let goal = try XCTUnwrap(armature.ikConstraints[i].targetObjectID), target = TrackTarget.objectTranslation(goal)
            for key in try XCTUnwrap(sunk.clips[moves[0].clipID]?.tracks.first { $0.target == target }).keyframes {
                guard case .vec3(let v) = key.value else { continue }
                sunk = try DocumentReducer.apply(command: .insertKeyframe(clipID: moves[0].clipID, target: target, keyframe: Keyframe(tick: key.tick, value: .vec3(v - SIMD3(0, 0.05, 0)), interpolation: .linear), replaceExisting: true), to: sunk, selection: .init()).get().snapshot
            }
        }
        XCTAssertTrue(try check(moves[0].clipID, rig, sunk).findings.contains { $0.problem == .footBelowFloor })
    }

    func testTheCheckSeesEverySoleOfADetailedFigure() throws {
        let (scene, rig, moves) = try made(moves: .init(moves: [.walk]))
        let armature = try XCTUnwrap(scene.skeletons[rig]), rests = armature.restWorldMatrices(), human = try HumanBones(armature)
        func number(_ id: JointID) throws -> UInt16 { UInt16(try XCTUnwrap(armature.joints.firstIndex { $0.id == id })) }
        /// 6,000 points at the head, and among them three below each foot. A sample of every fourth meets only those on the left.
        func findings(rightFootStands: Bool) throws -> [MotionCheck.Finding] {
            let head = try number(human.head), top = try XCTUnwrap(rests[human.head]).transformPoint(.zero)
            var points = [SIMD3<Double>](), bones = [UInt16](repeating: head, count: 6000)
            for i in 0..<3000 { for x in [0.0, 0.001] { points.append(top + SIMD3<Double>(x, Double(i) * 1e-5, 0)) } }
            // The soles are parts of their own, and the rest is one strip.
            var corners: [UInt32] = [0, 4, 8, 1, 2, 3, 5, 7, 6, 6, 7, 9]
            for i in 5..<2999 { corners += [i * 2, i * 2 + 1, i * 2 + 3, i * 2 + 2].map(UInt32.init) }
            for (side, places) in [(human.left, [0, 4, 8]), (human.right, [1, 2, 3])] where rightFootStands || places[0] == 0 {
                let toes = try XCTUnwrap(side.toes), ball = try XCTUnwrap(rests[toes]), heel = try XCTUnwrap(rests[side.foot]).transformPoint(.zero)
                let tip = ball.transformPoint(SIMD3<Double>(0, armature.joints[Int(try number(toes))].boneLength, 0))
                let marks: [(SIMD3<Double>, JointID)] = [(heel, side.foot), (ball.transformPoint(SIMD3<Double>(0.02, 0, 0)), side.foot), (tip, toes)]
                for (at, (point, bone)) in zip(places, marks) {
                    points[at] = [point.x, 0, point.z]
                    bones[at] = try number(bone)
                }
            }
            let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [3, 3, 3, 3] + Array(repeating: 4, count: 2994), faceVertexIndices: corners, allowReadOnlyFallback: true).get().mesh
            let weights = Dictionary(uniqueKeysWithValues: zip(mesh.vertices, bones).map { ($0.id, VertexSkinInfluence(jointIndices: [$1, 0, 0, 0], weights: [1, 0, 0, 0])) })
            var next = scene
            for (id, object) in scene.objects { if object.kind.meshData?.skinBinding?.skeletonID == rig { next.objects[id]?.kind = .mesh(.init(meshID: mesh.meshID, skinBinding: MeshSkinBinding(skeletonID: rig, vertexWeights: weights))) } }
            next.meshes[mesh.meshID] = mesh
            return try check(moves[0].clipID, rig, next).findings
        }
        XCTAssertTrue(try findings(rightFootStands: false).contains { $0.problem == .wrongFall })
        XCTAssertEqual(try findings(rightFootStands: true).filter { $0.problem == .wrongFall }.map(\.message), [])
    }

    func testMovesReplaceOnlyWhenAskedAndOnlyTheirOwnClips() throws {
        let (scene, rig, moves) = try made(moves: .init(moves: [.idle, .walk]))
        XCTAssertThrowsError(try scene.humanMovesCommand(.init(moves: [.walk]), skeletonID: rig)) { XCTAssertTrue($0.localizedDescription.contains("Hero Walk")) }
        let again = try scene.humanMovesCommand(.init(moves: [.walk], style: .bouncy, replaces: true), skeletonID: rig)
        XCTAssertEqual(again.moves.map(\.clipID), [moves[1].clipID])
        let changed = try DocumentReducer.apply(command: again.command, to: scene, selection: .init()).get().snapshot
        XCTAssertEqual(changed.clips.count, 2)
        XCTAssertEqual(changed.renderSettings.activeClipID, scene.renderSettings.activeClipID)
        // The goals of the feet are used again, and not added a second time.
        XCTAssertEqual(changed.objects.count, scene.objects.count)
        let clip = moves[1].clipID, body = try XCTUnwrap(scene.objects.values.first { $0.name == "Hero" })
        let shared = try DocumentReducer.apply(command: .insertKeyframe(clipID: clip, target: .objectTranslation(body.id), keyframe: Keyframe(tick: 0, value: .vec3(.zero)), replaceExisting: true), to: scene, selection: .init()).get().snapshot
        XCTAssertThrowsError(try shared.humanMovesCommand(.init(moves: [.walk], replaces: true), skeletonID: rig))
    }

    /// Two figures in one project move on their own.
    func testASecondCharacterHasItsOwnClips() throws {
        let (scene, _, _) = try made()
        let next = try scene.characterCommand(CharacterBody(.small), name: "Friend", at: [1.5, 0, 0])
        let both = try DocumentReducer.apply(command: next.command, to: scene, selection: .init()).get().snapshot
        XCTAssertEqual(both.clips.count, 10)
        for move in next.moves { XCTAssertEqual(try check(move.clipID, next.skeletonID, both).findings.map(\.message), []) }
        XCTAssertThrowsError(try both.characterCommand(CharacterBody(), name: "hero"))
    }

    /// Projects that exist keep their own poles, so a posed limb of an older rig bends as it always did.
    func testAnOlderRigKeepsItsPoles() throws {
        let (scene, id, _) = try made(moves: .init(moves: []))
        var old = try XCTUnwrap(scene.skeletons[id])
        for i in old.ikConstraints.indices { old.ikConstraints[i].poleTargetPosition = [0.4, 0.9, i % 2 == 0 ? 0.6 : -0.6] }
        let read = try JSONDecoder().decode(SkeletonResource.self, from: JSONEncoder().encode(old))
        XCTAssertEqual(read, old)
        XCTAssertEqual(read.ikConstraints.map(\.poleTargetPosition), old.ikConstraints.map(\.poleTargetPosition))
    }
}
