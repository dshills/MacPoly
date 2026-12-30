import XCTest
import PolyCore
@testable import PolyEvaluation

final class PortraitPerformanceTests: XCTestCase {
    private func fixture(_ motion: HumanMove) throws -> (DocumentSnapshot, SkeletonID, ObjectID, AnimationClip, AnimationClip) {
        let base = DocumentSnapshot.makeDefault(), head = ObjectID()
        let figure = try base.characterCommand(.init(.realistic), name: "Study", objectID: head,
                                              expressions: false, blinks: false, moves: .init(moves: [motion]))
        var scene = try DocumentReducer.apply(command: figure.command, to: base, selection: .init()).get().snapshot
        let move = try XCTUnwrap(scene.clips[try XCTUnwrap(figure.moves.first).clipID])
        let camera = try XCTUnwrap(scene.objectOrder.first { scene.objects[$0]?.kind.cameraData != nil })
        var mesh = try XCTUnwrap(scene.objects[head]?.kind.meshData)
        let names = ["Blink", "Smile", "Gaze"]
        let fit = ShapeKey(name: "Fit")
        mesh.shapeKeys = names.map { ShapeKey(name: $0) } + [fit]
        scene.objects[head]?.kind = .mesh(mesh)
        var face = AnimationClip(name: "Portrait", fps: 24, endFrame: 72)
        for (i, shape) in mesh.shapeKeys.prefix(3).enumerated() {
            let keys = [Keyframe(tick: 0, value: .scalar(0)),
                        Keyframe(tick: face.tick(atFrame: 18 + i * 12), value: .scalar(1)),
                        Keyframe(tick: face.endTick, value: .scalar(0))]
            face.tracks.append(.init(target: .shapeKeyWeight(head, shape.id), keyframes: keys))
        }
        face.tracks.append(.init(target: .objectRotation(camera), keyframes: [.init(tick: 0, value: .quat(.identity))]))
        scene.clips[face.id] = face
        scene.propertyAnimation = .init(curves: [
            .init(clipID: move.id, target: AnimatedPath(head.rawValue, .shapeWeight, element: fit.id.rawValue),
                  keys: [0, move.terminalKeyTick ?? move.endTick].map { Keyframe(tick: $0, value: .scalar(1)) })
        ])
        return (scene, figure.skeletonID, head, face, move)
    }

    func testWalkCyclesKeepFootGoalsAndOneFacialTakeWithoutCamera() throws {
        let (original, rig, head, face, move) = try fixture(.walk)
        var scene = original
        let before = scene.clips
        let id = try PortraitPerformance.combine(in: &scene, rig: rig, head: head, face: face.id, motion: move.id)
        let combined = try XCTUnwrap(scene.clips[id])
        XCTAssertEqual(scene.clips.filter { $0.key != id }, before)
        XCTAssertEqual(combined.fps, move.fps)
        let end = try XCTUnwrap(combined.terminalKeyTick), cycle = try XCTUnwrap(move.terminalKeyTick)
        XCTAssertGreaterThan(end, cycle)
        XCTAssertEqual(end % cycle, 0)
        XCTAssertEqual(combined.terminalKeyFrame, combined.endFrame + 1)
        XCTAssertEqual(combined.tracks.count, move.tracks.count + 3)
        let originals = Set((face.tracks + move.tracks).flatMap { $0.keyframes.map(\.id) })
        XCTAssertTrue(originals.isDisjoint(with: combined.tracks.flatMap { $0.keyframes.map(\.id) }))
        let body = try HumanBones(XCTUnwrap(scene.skeletons[rig]))
        var checkedGoals = 0
        for t in combined.tracks {
            XCTAssertEqual(t.keyframes.first?.value, t.keyframes.last?.value)
            XCTAssertEqual(t.keyframes.last?.tick, end)
            XCTAssertTrue(zip(t.keyframes, t.keyframes.dropFirst()).allSatisfy { $0.tick < $1.tick })
            if case .shapeKeyWeight = t.target {
                let source = try XCTUnwrap(face.tracks.first { $0.target == t.target })
                XCTAssertEqual(t.keyframes.map(\.value), source.keyframes.map(\.value))
                XCTAssertEqual(Double(t.keyframes[1].tick) / Double(end),
                               Double(source.keyframes[1].tick) / Double(face.endTick), accuracy: 1e-7)
                continue
            }
            let source = try XCTUnwrap(move.tracks.first { $0.target == t.target })
            if case .objectTranslation = t.target { checkedGoals += 1 }
            if t.target == .jointRotation(rig, body.head) {
                XCTAssertNotEqual(t.keyframes[10].value, source.keyframes[10].value)
            } else if t.target != body.neck.map({ .jointRotation(rig, $0) }) {
                for i in t.keyframes.indices {
                    let key = source.keyframes[i % (source.keyframes.count - 1)]
                    XCTAssertEqual(t.keyframes[i].value, key.value)
                    XCTAssertEqual(t.keyframes[i].tick % cycle, key.tick)
                }
            }
        }
        XCTAssertGreaterThan(checkedGoals, 0)
        let fit = try XCTUnwrap(scene.propertyAnimation?.curves.first { $0.clipID == id })
        XCTAssertEqual(fit.keys.last?.tick, end)
        XCTAssertTrue(fit.keys.allSatisfy { $0.value == .scalar(1) })
        XCTAssertTrue(AnimationEvaluator.validateClip(combined).isEmpty)
    }

    func testOneShotAndConflictingFacialTiming() throws {
        let (original, rig, head, source, move) = try fixture(.jump)
        var scene = original, face = source
        let id = try PortraitPerformance.combine(in: &scene, rig: rig, head: head, face: face.id, motion: move.id)
        let jump = try XCTUnwrap(scene.clips[id])
        XCTAssertNil(jump.terminalKeyFrame)
        XCTAssertEqual(jump.endFrame, move.endFrame)
        XCTAssertEqual(jump.tracks.first { $0.target == face.tracks[0].target }?.keyframes.last?.tick, move.endTick)

        face.tracks[0].keyframes[1].tick = 1
        scene.clips[face.id] = face
        let before = scene
        XCTAssertThrowsError(try PortraitPerformance.combine(in: &scene, rig: rig, head: head, face: face.id, motion: move.id))
        XCTAssertTrue(scene == before)
    }
}
