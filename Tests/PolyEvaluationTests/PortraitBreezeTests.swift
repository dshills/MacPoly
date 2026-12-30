import XCTest
import PolyCore
import simd
@testable import PolyEvaluation

final class PortraitBreezeTests: XCTestCase {
    func testSoftBendPinsTheRootAndPreservesLengths() {
        let points: [SIMD3<Double>] = (0...6).map { [0.1, 1.7 - Double($0) * 0.02, 0.05] }
        let guide = GroomStrand(guideID: 1, childIndex: 0, points: points, radius: 0.0001)
        XCTAssertEqual(PortraitBreeze.bent(guide, wind: .zero), points)
        for direction in [-1.0, 1.0] {
            let moved = PortraitBreeze.bent(guide, wind: [direction, 0, 0])
            XCTAssertEqual(moved.first, points.first)
            var last = 0.0
            for i in 1..<points.count {
                let segment = moved[i] - moved[i - 1]
                XCTAssertEqual(simd_length(segment), 0.02, accuracy: 1e-14)
                XCTAssertGreaterThan(direction * segment.x, last)
                last = direction * segment.x
            }
            XCTAssertGreaterThan(direction * (moved[6].x - points[6].x), 0.01)
        }
    }

    func testBreezeOnEveryLayerPreservesOtherTakesAndCachesByWind() throws {
        var (scene, head, body, _) = try portraitHairFixture()
        let source = try XCTUnwrap(scene.shownClip)
        let hosts = try XCTUnwrap(PortraitHair(in: scene, portrait: head)?.hosts)
        let artist = CustomProperty(objectID: head, key: "Artist", value: 0.1)
        let curve = PropertyCurve(clipID: source.id, target: artist.path,
                                  keys: [.init(tick: source.startTick, value: .scalar(0.75))])
        scene.propertyAnimation = .init(curves: [curve], custom: [artist])
        let history = TransactionHistory(initialSnapshot: scene)
        let (command, clip) = try PortraitBreeze.command(in: scene, portrait: head, strength: 0.8)
        XCTAssertTrue(history.commit(command: command).isCommitted)
        let next = history.committedSnapshot
        XCTAssertEqual(next.shownClip, clip)
        XCTAssertEqual(clip.tracks, source.tracks)
        XCTAssertEqual(next.objects, scene.objects)
        XCTAssertEqual(next.grooms, scene.grooms)
        XCTAssertEqual(next.clips.filter { $0.key != clip.id }, scene.clips)
        let curves = try XCTUnwrap(next.propertyAnimation?.curves)
        XCTAssertTrue(curves.contains(curve))
        XCTAssertEqual(curves.first { $0.clipID == clip.id && $0.target == artist.path }?.keys, curve.keys)
        let wind = AnimatedPath(body.rawValue, .custom, key: "studio.portrait.breeze.v1")
        let gust = try XCTUnwrap(curves.first { $0.target == wind })
        XCTAssertEqual(gust.clipID, clip.id)
        XCTAssertEqual(gust.keys.first?.value, .scalar(0))
        XCTAssertEqual(gust.keys.last?.value, .scalar(0))
        XCTAssertEqual(gust.keys.last?.tick, source.terminalKeyTick ?? source.endTick)
        let peak = try XCTUnwrap(gust.keys.first { $0.value == .scalar(0.8) }?.tick)
        let evaluator = SceneEvaluator()
        func layers(_ engine: SceneEvaluator, _ take: ClipID, _ tick: Int64, _ quality: EvaluationQuality) throws -> [String] {
            let packet = engine.evaluate(snapshot: next, clipID: take, tick: tick, quality: quality)
            XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)")
            return try hosts.map { host in
                let batch = try XCTUnwrap(packet.instanceBatches.first { $0.prototype.objectID == host })
                return try XCTUnwrap(packet.meshes[batch.prototype.contentKey]?.evaluatedMeshHash)
            }
        }
        for quality in [EvaluationQuality.viewport, .full] {
            XCTAssertEqual(try layers(evaluator, source.id, source.startTick, quality),
                           try layers(evaluator, clip.id, source.startTick, quality))
            let calm = try layers(evaluator, source.id, peak, quality)
            let windy = try layers(evaluator, clip.id, peak, quality)
            XCTAssertTrue(zip(calm, windy).allSatisfy { $0 != $1 })
            XCTAssertEqual(try layers(SceneEvaluator(mode: .reference), clip.id, peak, quality), windy)
            XCTAssertEqual(try layers(evaluator, source.id, peak, quality), calm)
            XCTAssertEqual(try layers(evaluator, clip.id, peak, quality), windy)
        }

        let second = try PortraitBreeze.command(in: next, portrait: head, strength: -0.5)
        let again = try DocumentReducer.apply(command: second.command, to: next, selection: .init()).get().snapshot
        let breezes = try XCTUnwrap(again.propertyAnimation?.curves.filter { $0.target == wind })
        XCTAssertEqual(breezes.count, 2)
        XCTAssertTrue(breezes.contains(gust))
        XCTAssertEqual(breezes.first { $0.clipID == second.clip.id }?.keys.first { $0.tick == peak }?.value, .scalar(-0.5))
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.semanticHash(), scene.semanticHash())
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot.semanticHash(), next.semanticHash())
    }

    func testRefusesOneLockedLayerAndInvalidSettings() throws {
        var (scene, head, _, _) = try portraitHairFixture()
        for strength in [0, -1.1, 1.1, .nan] {
            XCTAssertThrowsError(try PortraitBreeze.command(in: scene, portrait: head, strength: strength))
        }
        let last = try XCTUnwrap(PortraitHair(in: scene, portrait: head)?.hosts.last)
        scene.objects[last]?.locked = true
        XCTAssertThrowsError(try PortraitBreeze.command(in: scene, portrait: head, strength: 0.7))
    }
}
