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
                let (scene, rig, moves) = try made(body, moves: .init(speed: speed))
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
            XCTAssertLessThan(mesh.cornerCount - 2 * mesh.faceCount, 800)
            XCTAssertEqual(mesh.vertices.map(\.position.y).min()!, 0, accuracy: 1e-9)
            XCTAssertEqual(mesh.vertices.map(\.position.y).max()!, CharacterBody(build).height, accuracy: 1e-9)
        }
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

    func testTheCheckFindsAGapBetweenPartsAndAFootInTheFloor() throws {
        // A head of its own that stays behind when the chest leans, and shoes through the floor.
        let (scene, rig, moves) = try made(moves: .init(moves: [.attack]))
        let armature = try XCTUnwrap(scene.skeletons[rig]), hips = UInt16(try XCTUnwrap(armature.joints.firstIndex { $0.name == "Hips" }))
        let hat = MeshHandle.cube(), object = SceneObject(name: "Hat", collectionID: scene.rootCollectionID, transform: Transform(translation: [0, 1.52, 0], scale: [0.15, 0.03, 0.15]), kind: .mesh(.init(meshID: hat.meshID, materialSlots: [])))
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
