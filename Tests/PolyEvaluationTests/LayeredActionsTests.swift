import XCTest
import PolyCore
import PolyEvaluation

final class LayeredActionsTests: XCTestCase {
    private func source(_ id: ObjectID, from a: Double, to b: Double) -> AnimationClip {
        let keys = [Keyframe(tick: 0, value: .vec3(SIMD3(a, 0, 0))),
                    Keyframe(tick: TimeClock.ticksPerSecond, value: .vec3(SIMD3(b, 0, 0)))]
        return AnimationClip(name: "Source", endFrame: 24, tracks: [.init(target: .objectTranslation(id), keyframes: keys)])
    }

    func testOneHourAbsoluteTimeVideoAndAudio() throws {
        for n in [24_000, 30_000, 60_000] {
            let rate = try RationalRate(n, 1001)
            let audio = try RationalRate(48_000)
            let clip = AnimationClip(name: "Fractional", action: .init(frameRate: rate))
            for frame in -1...Int(rate.value * 3600) {
                let tick = clip.tick(atFrame: frame)
                let sample = rate.convert(Int64(frame), to: audio)
                let base = Int64(frame) * 1001
                guard abs(tick * Int64(n) - base * TimeClock.ticksPerSecond) * 2 <= n,
                      abs(sample * Int64(n) - base * 48_000) * 2 <= n,
                      clip.nearestFrame(atTick: tick) == frame else {
                    return XCTFail("Drift at frame \(frame), rate \(n)/1001.")
                }
            }
        }
        XCTAssertThrowsError(try RationalRate(1, 0))
        XCTAssertEqual(try RationalRate(2).convert(-5, to: RationalRate(1)), -2)
        XCTAssertEqual(try RationalRate(2).convert(7, to: RationalRate(1)), 4)
    }

    func testMigrationMixReverseSeamsAndTweak() throws {
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.objectOrder.first)
        var base = source(id, from: 0, to: 10)
        let reach = source(id, from: 2, to: 6)
        doc.clips[base.id] = base
        doc.clips[reach.id] = reach
        let old = AnimationEvaluator.evaluate(snapshot: doc, clipID: base.id, frame: 12)
        base.action = base.layered()
        doc.clips[base.id] = base
        XCTAssertEqual(AnimationEvaluator.evaluate(snapshot: doc, clipID: base.id, frame: 12), old)
        let strip = ActionStrip(clip: reach, repeats: 2, reversed: true, mix: .add, influence: 0.5)
        base.action?.layers.append(.init(name: "Reach", strips: [strip]))
        func x(_ frame: Int) throws -> Double {
            doc.clips[base.id] = base
            let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: base.id, frame: frame)
            return try XCTUnwrap(pose.objectTransforms[id]?.translation.x)
        }
        XCTAssertEqual(try x(0), 3)
        XCTAssertEqual(try x(6), 4.5)
        XCTAssertEqual(try x(12), 8)
        XCTAssertEqual(try x(24), 11)
        base.action?.layers[1].solo = true
        XCTAssertEqual(try x(12), 3)
        base.action?.layers[1].muted = true
        XCTAssertEqual(try x(12), 5)
        base.action?.tweakStripID = strip.id
        XCTAssertEqual(try x(12), 6)
        base.action?.tweakStripID = nil
        let mid = base.tick(atFrame: 12)
        base.action?.layers[1] = ActionLayer(name: "Two strips", strips: [
            .init(clip: reach, start: 0, end: mid, mix: .add),
            .init(clip: reach, start: mid, end: mid * 2, mix: .add, influenceKeys: [
                .init(offset: 0, value: 1), .init(offset: mid, value: 0)])])
        XCTAssertEqual(try x(12), 7)
        XCTAssertEqual(try x(18), 9.5)
        XCTAssertEqual(try x(24), 10)
        try doc.validateActions()
    }

    func testWeightedCurveSlotPathAndBake() throws {
        var doc = DocumentSnapshot.makeDefault()
        let sourceID = doc.objectOrder[0], targetID = doc.objectOrder[1]
        var action = source(sourceID, from: 0, to: 10)
        action.tracks[0].keyframes[0].interpolation = .cubicHermite
        let track = action.tracks[0]
        let channel = ActionChannel(trackID: track.id, group: "Arm",
            handles: [.init(keyID: track.keyframes[0].id, outgoing: 0.75),
                      .init(keyID: track.keyframes[1].id, incoming: 0.25)],
            modifiers: [.affine(scale: 2, offset: 1), .limit(minimum: 0, maximum: 15)])
        action.action = ActionSettings(channels: [channel])
        let strip = ActionStrip(clip: action, slot: .init(source: sourceID, target: targetID))
        let clip = AnimationClip(name: "Shot", endFrame: 24, action: .init(layers: [.init(name: "Arm", strips: [strip])]))
        doc.clips = [action.id: action, clip.id: clip]
        let path = try AnimationEvaluator.motionPath(snapshot: doc, clipID: clip.id, objectID: targetID)
        XCTAssertEqual(path.count, 25)
        XCTAssertLessThan(path[12].position.x, 10)
        XCTAssertGreaterThan(path[12].position.x, 1)
        XCTAssertEqual(path[24].position.x, 15)
        let baked = try AnimationEvaluator.bakedAction(snapshot: doc, clipID: clip.id)
        XCTAssertFalse(baked.requiresActionBake)
        XCTAssertNotEqual(baked.id, clip.id)
        doc.clips[baked.id] = baked
        XCTAssertEqual(doc.clips[clip.id], clip)
        for frame in 0...24 {
            let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: baked.id, frame: frame)
            XCTAssertEqual(pose.objectTransforms[targetID]?.translation.x, path[frame].position.x)
        }
    }

    func testReducerUndoAndInvalidSource() throws {
        var doc = DocumentSnapshot.makeDefault()
        let source = source(doc.objectOrder[0], from: 0, to: 10)
        let clip = AnimationClip(name: "Shot")
        doc.clips = [source.id: source, clip.id: clip]
        let history = TransactionHistory(initialSnapshot: doc)
        var action = ActionSettings(layers: [.init(name: "Action", strips: [.init(clip: source)])])
        XCTAssertTrue(history.commit(command: .setAction(clipID: clip.id, settings: action)).isCommitted)
        let hash = history.currentSnapshot.semanticHash()
        XCTAssertNotEqual(hash, doc.semanticHash())
        XCTAssertFalse(history.commit(command: .deleteClip(clipID: source.id)).isCommitted)
        action.layers[0].strips[0].repeats = Int.max
        XCTAssertFalse(history.commit(command: .setAction(clipID: clip.id, settings: action)).isCommitted)
        XCTAssertEqual(hash, history.currentSnapshot.semanticHash())
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), doc.semanticHash())
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), hash)
    }
}
