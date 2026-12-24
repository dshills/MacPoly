import XCTest
@testable import PolyCore

final class MotionRecordingTests: XCTestCase {
    private func clip() -> AnimationClip { AnimationClip(name: "Main", fps: 24, startFrame: 0, endFrame: 47, terminalKeyFrame: 48) }

    private func apply(_ command: DocumentCommand, to doc: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    func testTheFirstRecordedMoveIsKeyed() throws {
        let doc = DocumentSnapshot.makeDefault(), id = try XCTUnwrap(doc.objectOrder.first)
        XCTAssertTrue(doc.clips.isEmpty)
        let place = Transform(translation: [1, 2, 3], scale: [2, 2, 2])
        let first = clip()
        let moved = try apply(try doc.recordedMove([id: place], label: "Move", frame: 12, newClip: first), to: doc)
        let made = try XCTUnwrap(moved.playingClip)
        XCTAssertEqual(made.id, first.id)
        XCTAssertEqual(moved.objects[id]?.transform, place)
        XCTAssertEqual(made.tracks.count, 3)
        XCTAssertTrue(made.tracks.allSatisfy { $0.keyframes.map(\.tick) == [made.tick(atFrame: 12)] })
        XCTAssertEqual(made.tracks.first { $0.target == .objectTranslation(id) }?.keyframes.first?.value, .vec3([1, 2, 3]))

        // A second move at the same frame replaces the keys, and one elsewhere adds to them.
        let again = try apply(try moved.recordedMove([id: Transform(translation: [5, 0, 0])], label: "Move", frame: 12, newClip: clip()), to: moved)
        XCTAssertEqual(again.clips.count, 1)
        XCTAssertEqual(again.playingClip?.tracks.first { $0.target == .objectTranslation(id) }?.keyframes.map(\.value), [.vec3([5, 0, 0])])
        let later = try apply(try again.recordedMove([id: Transform(translation: [9, 0, 0])], label: "Move", frame: 20, newClip: clip()), to: again)
        XCTAssertEqual(later.playingClip?.tracks.first { $0.target == .objectTranslation(id) }?.keyframes.map(\.value), [.vec3([5, 0, 0]), .vec3([9, 0, 0])])
    }

    func testAMoveWithoutAKeyIsShownWithoutTheKeysOfThatObjectOnly() throws {
        let doc = DocumentSnapshot.makeDefault(), a = doc.objectOrder[0], b = doc.objectOrder[1]
        let keyed = try apply(try doc.recordedMove([a: .identity, b: .identity], label: "Move", frame: 0, newClip: clip()), to: doc)
        XCTAssertEqual(keyed.showingMoves(of: []).clips, keyed.clips)
        let shown = keyed.showingMoves(of: [a])
        XCTAssertFalse(shown.hasTransformAnimationTracks(for: a))
        XCTAssertTrue(shown.hasTransformAnimationTracks(for: b))
        XCTAssertEqual(shown.objects, keyed.objects)

        // A strip can move an object with the keys of another one.
        var main = clip()
        let source = try XCTUnwrap(keyed.playingClip)
        main.action = ActionSettings()
        main.action?.layers = [ActionLayer(name: "Copy", strips: [ActionStrip(clip: source, slot: .init(source: a, target: b))])]
        var layered = keyed
        layered.clips[main.id] = main
        XCTAssertEqual(layered.showingMoves(of: [b]).clips[main.id]?.action?.layers[0].strips.count, 0)
        XCTAssertEqual(layered.showingMoves(of: [a]).clips[main.id]?.action?.layers[0].strips.count, 1)
    }

    func testKeysGoIntoTheStripBeingTweaked() throws {
        var doc = DocumentSnapshot.makeDefault()
        let source = doc.objectOrder[0], target = doc.objectOrder[1]
        let walk = AnimationClip(name: "Walk", endFrame: 24)
        var main = clip()
        let strip = ActionStrip(clip: walk, start: main.tick(atFrame: 10), slot: .init(source: source, target: target))
        main.action = ActionSettings()
        main.action?.layers = [ActionLayer(name: "Walk", strips: [strip])]
        main.action?.tweakStripID = strip.id
        doc.clips = [walk.id: walk, main.id: main]
        doc.renderSettings.activeClipID = main.id
        let commands = try doc.keyCommands([source: Transform(translation: [7, 0, 0]), target: Transform(translation: [1, 0, 0])], frame: 14, newClip: clip())
        XCTAssertEqual(commands.count, 3, "The strip moves one object only.")
        guard case .insertKeyframe(let clipID, let track, let key, _) = commands[0] else { return XCTFail("\(commands[0])") }
        XCTAssertEqual(clipID, walk.id)
        XCTAssertEqual(track, .objectTranslation(source))
        XCTAssertEqual(key.tick, walk.tick(atFrame: 4))
        XCTAssertEqual(key.value, .vec3([1, 0, 0]))
        XCTAssertThrowsError(try doc.keyCommands([target: .identity], frame: 2, newClip: clip()), "The playhead is outside the strip.")
    }
}
