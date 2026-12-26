import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

/// Animals: every body is closed, every move keeps its feet on the ground, and a change of shape keeps everything else.
final class AnimalTests: XCTestCase {
    private func made(_ body: AnimalBody, moves: AnimalMoveSettings = .init(), at place: SIMD3<Double> = .zero, turn: Double = 0) throws -> (scene: DocumentSnapshot, id: ObjectID, rig: SkeletonID, moves: [MadeAnimalMove]) {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID(), rig = SkeletonID()
        let made = try empty.animalCommand(body, name: "Rex", objectID: id, skeletonID: rig, at: place, turn: turn, moves: moves)
        return (try run(made.command, empty), id, rig, made.moves)
    }
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
    private func odd(_ kind: AnimalBody.Kind, height: Double? = nil, _ edit: (inout AnimalBody.Shape) -> Void) -> AnimalBody {
        var body = AnimalBody(kind, height: height)
        edit(&body.shape)
        return body
    }
    private var others: [(String, AnimalBody)] {
        [("fox", odd(.dog, height: 0.38) { $0.snout = 0.6; $0.ears = 0.24; $0.tail = 0.85; $0.tailWidth = 2.4; $0.tailAngle = 25 }),
         ("cow", odd(.horse, height: 1.4) { $0.neck = 0.34; $0.neckAngle = 18; $0.width = 1.6; $0.legs = 0.46; $0.mane = false }),
         ("dachshund", odd(.dog, height: 0.25) { $0.legs = 0.34; $0.length = 1.35 }),
         ("tall", odd(.deer, height: 4) { $0.neck = 0.9; $0.neckAngle = 72; $0.legs = 0.66 })]
    }

    func testEveryAnimalMovesWellWhereverItStands() throws {
        for kind in AnimalBody.Kind.allCases {
            let (scene, _, rig, moves) = try made(AnimalBody(kind), at: [2, 0.5, -1], turn: 40)
            XCTAssertEqual(moves.map(\.name), ["Rex Idle", "Rex Walk", "Rex Trot", "Rex Run", "Rex Turn Left", "Rex Turn Right"])
            for move in moves {
                let found = try MotionCheck(try XCTUnwrap(scene.clips[move.clipID]), of: rig, in: scene)
                XCTAssertEqual(found.findings.map(\.message), [], "\(kind) \(move.name)")
                XCTAssertEqual(found.loops, move.motion.move.loops, "\(kind) \(move.name)")
                if move.motion.move.loops { XCTAssertEqual(try XCTUnwrap(found.speed), move.motion.speed, accuracy: 0.03, "\(kind) \(move.name)") }
            }
        }
    }

    func testOtherAnimalsAndPacesMoveWellToo() throws {
        for (name, body) in others { for speed in [0.7, 1.4] {
            let (scene, rig, moves) = { ($0.scene, $0.rig, $0.moves) }(try made(body, moves: .init(speed: speed, fps: speed > 1 ? 60 : 30)))
            for move in moves { XCTAssertEqual(try MotionCheck(try XCTUnwrap(scene.clips[move.clipID]), of: rig, in: scene).findings.map(\.message), [], "\(name) at \(speed): \(move.name)") }
        } }
    }

    /// A quick step may cross the seam of a loop, but a body that jumps there is still found, on whichever side the jump is.
    func testAJumpAtTheSeamOfALoopIsFound() throws {
        let made = try made(AnimalBody(.dog), moves: .init(moves: [.run])), clip = try XCTUnwrap(made.scene.clips[made.moves[0].clipID]), end = try XCTUnwrap(clip.terminalKeyFrame)
        XCTAssertEqual(try MotionCheck(clip, of: made.rig, in: made.scene).findings.map(\.message), [])
        let hips = try XCTUnwrap(made.scene.skeletons[made.rig]?.joints.first { $0.name == "Hips" }), track = try XCTUnwrap(clip.tracks.first { $0.target == .jointTranslation(made.rig, hips.id) })
        for (frames, found) in [(end / 2...end - 1, [end / 2, end]), (1...end / 2, [1, end / 2 + 1])] {
            var scene = made.scene
            for key in track.keyframes where frames.contains(where: { clip.tick(atFrame: $0) == key.tick }) {
                guard case .vec3(let v) = key.value else { continue }
                scene = try DocumentReducer.apply(command: .insertKeyframe(clipID: clip.id, target: track.target, keyframe: Keyframe(tick: key.tick, value: .vec3(v + SIMD3(0.4, 0, 0)), interpolation: .linear), replaceExisting: true),
                                                  to: scene, selection: .init()).get().snapshot
            }
            let jumps = try MotionCheck(try XCTUnwrap(scene.clips[clip.id]), of: made.rig, in: scene).findings.filter { $0.problem == .suddenJump }
            XCTAssertTrue(jumps.contains { found.contains($0.frame ?? -1) }, "moved in \(frames): \(jumps.map(\.message))")
        }
    }

    func testTheBodyIsClosedAndEveryPointFollowsABone() throws {
        for (name, body) in AnimalBody.Kind.allCases.map({ ($0.rawValue, AnimalBody($0)) }) + others {
            let made = try body.make(name: "Rig"), mesh = made.mesh
            struct Edge: Hashable { let a, b: UInt64 }
            var uses = [Edge: Int]()
            for face in mesh.faces { let ring = (0..<Int(face.cornerCount)).map { mesh.corners[Int(face.cornerStart) + $0].vertexID }
                for k in ring.indices { uses[Edge(a: ring[k], b: ring[(k + 1) % ring.count]), default: 0] += 1 } }
            XCTAssertTrue(uses.allSatisfy { $0.value == 1 && uses[Edge(a: $0.key.b, b: $0.key.a)] == 1 }, "\(name) has a hole or a face turned inside out")
            for vertex in mesh.vertices { XCTAssertEqual(try XCTUnwrap(made.binding.vertexWeights[vertex.id]).weights.sum(), 1, accuracy: 1e-5) }
            XCTAssertLessThan(mesh.cornerCount - 2 * mesh.faceCount, 950, name)
            XCTAssertEqual(mesh.vertices.map(\.position.y).min()!, 0, accuracy: 1e-6 * body.height, name)
            XCTAssertNil(try? HumanBones(made.skeleton), "\(name) is no person")
        }
    }

    func testAnotherShapeKeepsPlaceBonesMaterialsAndClips() throws {
        let (scene, id, rig, moves) = try made(AnimalBody(.dog), moves: .init(speed: 1.2), at: [1, 0, 2], turn: 30)
        let moved = try run(.setTransform(objectID: id, transform: Transform(translation: [4, 0, 0], rotation: Quatd(axis: [0, 1, 0], angleDegrees: -50))), scene)
        let next = try run(moved.animalShapeCommand(AnimalBody(.deer), objectID: id), moved)
        XCTAssertEqual(next.objects[id]?.transform, moved.objects[id]?.transform)
        XCTAssertEqual(next.skeletons[rig]?.joints.map(\.id), moved.skeletons[rig]?.joints.map(\.id))
        XCTAssertEqual(Set(next.clips.keys), Set(moved.clips.keys))
        XCTAssertEqual(next.skeletons.count, 1)
        XCTAssertEqual(next.objects.count, moved.objects.count, "the goals of the feet are used again")
        XCTAssertEqual(next.skeletons[rig]?.animal?.body, AnimalBody(.deer))
        let slots = try XCTUnwrap(next.objects[id]?.kind.meshData?.materialSlots), before = try XCTUnwrap(moved.objects[id]?.kind.meshData?.materialSlots)
        XCTAssertEqual(slots[0], before[0])
        let coat = try XCTUnwrap(next.materials[try XCTUnwrap(slots[0])]).baseColorFactor, wanted = try XCTUnwrap(AnimalBody(.deer).colors[.coat])
        XCTAssertEqual(simd_distance(SIMD3(coat.x, coat.y, coat.z), wanted), 0, accuracy: 1e-9)

        // The same as a deer made at this pace from the start.
        let deer = try made(AnimalBody(.deer), moves: .init(speed: 1.2))
        for move in moves {
            let clip = try XCTUnwrap(next.clips[move.clipID]), same = try XCTUnwrap(deer.scene.clips.values.first { $0.name == clip.name })
            XCTAssertEqual(clip.endFrame, same.endFrame, clip.name)
            XCTAssertEqual(try MotionCheck(clip, of: rig, in: next).findings.map(\.message), [], clip.name)
        }
        // And back again, with one step or with another change.
        let back = try run(next.animalShapeCommand(AnimalBody(.dog), objectID: id), next)
        for move in moves { XCTAssertEqual(back.clips[move.clipID]?.endFrame, moved.clips[move.clipID]?.endFrame, move.name) }
        XCTAssertEqual(back.materials.count, next.materials.count)
    }

    func testACopyChangesByItself() throws {
        let (scene, id, _, _) = try made(AnimalBody(.horse), moves: .init(moves: [.walk]))
        let done = try DocumentReducer.apply(command: .duplicateObjects(objectIDs: [id], linked: true, offset: [2, 0, 0]), to: scene, selection: .init()).get()
        let copy = try XCTUnwrap(done.snapshot.objects.values.first { $0.id != id && $0.kind.meshData != nil })
        var body = AnimalBody(.horse, height: 1.2)
        body.colors[.coat] = [0.8, 0.8, 0.8]
        let next = try run(done.snapshot.animalShapeCommand(body, objectID: copy.id), done.snapshot)
        XCTAssertEqual(next.animal(id)?.record.body, AnimalBody(.horse))
        XCTAssertEqual(next.animal(copy.id)?.record.body, body)
        XCTAssertEqual(next.meshes[try XCTUnwrap(next.objects[id]?.kind.meshData?.meshID)]?.vertices.map(\.position.y).max(), scene.meshes.values.first?.vertices.map(\.position.y).max())
        let own = try XCTUnwrap(next.objects[id]?.kind.meshData?.materialSlots.first ?? nil)
        XCTAssertEqual(next.materials[own]?.baseColorFactor, scene.materials[own]?.baseColorFactor)
    }

    func testClipsOfOneMoveCanHaveTheirOwnPace() throws {
        let (scene, id, rig, _) = try made(AnimalBody(.dog), moves: .init(moves: [.walk]))
        let slow = try scene.animalMovesCommand(.init(moves: [.walk], speed: 0.6), skeletonID: rig, name: "Rex Slow"), both = try run(slow.command, scene)
        var body = AnimalBody(.dog)
        body.shape.legs = 0.6
        let next = try run(both.animalShapeCommand(body, objectID: id), both)
        func frames(_ name: String) throws -> Int { try XCTUnwrap(next.clips.values.first { $0.name == name }).endFrame }
        XCTAssertGreaterThan(try frames("Rex Slow Walk"), try frames("Rex Walk") + 5)
    }

    func testWrongSettingsAreRefusedInPlainWords() throws {
        XCTAssertThrowsError(try AnimalBody(.dog, height: 0.01).make(name: "Rig")) { XCTAssertTrue($0.localizedDescription.contains("0.12 to 20")) }
        let empty = DocumentSnapshot.makeEmpty(), hero = try empty.characterCommand(.init(), name: "Hero", moves: .init(moves: [])), scene = try run(hero.command, empty)
        XCTAssertThrowsError(try scene.animalMovesCommand(.init(), skeletonID: hero.skeletonID))
        XCTAssertThrowsError(try scene.animalShapeCommand(AnimalBody(.dog), objectID: try XCTUnwrap(scene.objects.values.first { $0.name == "Hero" }).id))
    }
}
