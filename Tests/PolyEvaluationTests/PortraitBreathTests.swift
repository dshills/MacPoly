import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

final class PortraitBreathTests: XCTestCase {
    func testFittedBreathIsIndependentOfSignedSlidersAndLoopsAtRest() throws {
        let (scene, head, body, shirt) = try portraitFitFixture()
        var take = AnimationClip(name: "Breathe", fps: 30, startFrame: 0, endFrame: 77, terminalKeyFrame: 78)
        let plan = try PortraitBreath.prepare(in: scene, portrait: head, clip: take, strength: 0.85)
        XCTAssertEqual(plan.commands.count, 2)
        XCTAssertEqual(Set(plan.tracks.map(\.target)), Set([body, shirt].map {
            TrackTarget.shapeKeyWeight($0, PortraitCut.breathID(on: $0))
        }))
        XCTAssertEqual(Set(plan.tracks.flatMap { $0.keyframes.map(\.id) }).count, 6)
        let end = try XCTUnwrap(take.terminalKeyTick)
        for track in plan.tracks {
            XCTAssertEqual(track.keyframes.map(\.tick), [0, end * 2 / 5, end])
            XCTAssertEqual(track.keyframes.map(\.value), [.scalar(0), .scalar(0.85), .scalar(0)])
            func sample(_ t: Int64) -> Double {
                AnimationEvaluator.sampleScalar(track: track, at: t, defaultValue: -1)
            }
            XCTAssertEqual(sample(end / 5), 0.425, accuracy: 1e-12)
            XCTAssertEqual(sample(end * 7 / 10), 0.425, accuracy: 1e-12)
            XCTAssertEqual(sample(1), 0, accuracy: 1e-12)
            XCTAssertEqual(sample(end - 1), 0, accuracy: 1e-12)
        }

        let history = TransactionHistory(initialSnapshot: scene)
        take.tracks += plan.tracks
        let command = DocumentCommand.batch(commands: plan.commands + [.createClip(clip: take)], label: "Breathe")
        XCTAssertTrue(history.commit(command: command).isCommitted)
        let animated = history.committedSnapshot
        XCTAssertEqual(animated.objects[head], scene.objects[head])
        for id in [body, shirt] {
            let key = try XCTUnwrap(animated.objects[id]?.kind.meshData?.shapeKeys.last)
            XCTAssertTrue(PortraitBreath.isManaged(key.id, on: id))
            XCTAssertFalse(PortraitProportions.isManaged(key.id, on: id))
            XCTAssertEqual(key.weight, 0)
            let peak = try XCTUnwrap(key.vertexDeltas.values.map { simd_length($0) }.max())
            XCTAssertTrue((0.001...0.005).contains(peak))
        }
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.objects, scene.objects)
        XCTAssertEqual(history.committedSnapshot.clips, scene.clips)
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot.objects, animated.objects)

        var proportions = try XCTUnwrap(PortraitProportions(in: animated, portrait: head))
        proportions.chest = 1
        proportions.shoulders = -1
        let edit = try proportions.command(in: animated, portrait: head)
        XCTAssertTrue(history.commit(command: edit).isCommitted)
        let fitted = history.committedSnapshot
        XCTAssertEqual(PortraitProportions(in: fitted, portrait: head), proportions)
        XCTAssertEqual(fitted.clips[take.id]?.tracks, plan.tracks)
        let second = AnimationClip(name: "Long", fps: 24, startFrame: 11, endFrame: 161,
                                   action: .init(frameRate: try RationalRate(24_000, 1_001)))
        let reused = try PortraitBreath.prepare(in: fitted, portrait: head, clip: second, strength: 0.45)
        XCTAssertTrue(reused.commands.isEmpty)
        XCTAssertEqual(reused.tracks.map(\.target), plan.tracks.map(\.target))
        for track in reused.tracks {
            XCTAssertEqual(track.keyframes.map(\.value), [.scalar(0), .scalar(0.45), .scalar(0), .scalar(0.45), .scalar(0)])
            XCTAssertEqual(track.keyframes.first?.tick, second.startTick)
            XCTAssertEqual(track.keyframes.last?.tick, second.endTick)
        }
    }

    func testZeroSkipsInstallationAndConflictingEditsAreRefused() throws {
        let (scene, head, _, shirt) = try portraitFitFixture()
        var clip = AnimationClip(name: "Breath")
        let skipped = try PortraitBreath.prepare(in: scene, portrait: head, clip: clip, strength: 0)
        XCTAssertTrue(skipped.commands.isEmpty)
        XCTAssertTrue(skipped.tracks.isEmpty)
        for strength in [-1.0, 1.001, .nan, .infinity] {
            XCTAssertThrowsError(try PortraitBreath.prepare(in: scene, portrait: head, clip: clip, strength: strength))
        }
        for invalid in [
            AnimationClip(name: "Static", startFrame: 8, endFrame: 8),
            AnimationClip(name: "Clamped", startFrame: Int.max - 100, endFrame: Int.max),
            AnimationClip(name: "Gap", startFrame: 0, endFrame: 60, terminalKeyFrame: 62)
        ] {
            XCTAssertThrowsError(try PortraitBreath.prepare(in: scene, portrait: head, clip: invalid, strength: 1))
        }
        let plan = try PortraitBreath.prepare(in: scene, portrait: head, clip: clip, strength: 1)
        let add = DocumentCommand.batch(commands: plan.commands, label: "Breathe")
        let current = try DocumentReducer.apply(command: add, to: scene, selection: .init()).get().snapshot
        for index in 0...4 {
            var copy = current
            var mesh = try XCTUnwrap(copy.objects[shirt]?.kind.meshData)
            let at = try XCTUnwrap(mesh.shapeKeys.firstIndex { PortraitBreath.isManaged($0.id, on: shirt) })
            switch index {
            case 0: copy.objects[shirt]?.locked = true
            case 1: mesh.shapeKeys[at].isMuted = true
            case 2: mesh.shapeKeys[at].vertexDeltas.removeAll()
            case 3: mesh.shapeKeys[at].weight = 0.1
            default: mesh.shapeKeys.append(ShapeKey(name: "Portrait breath"))
            }
            copy.objects[shirt]?.kind = .mesh(mesh)
            XCTAssertThrowsError(try PortraitBreath.prepare(in: copy, portrait: head, clip: clip, strength: 1))
        }
        clip.tracks = plan.tracks
        XCTAssertThrowsError(try PortraitBreath.prepare(in: current, portrait: head, clip: clip, strength: 1))
    }
}
