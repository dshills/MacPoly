import XCTest
@testable import PolyCore

final class SpeechCueTests: XCTestCase {
    private func person(_ id: ObjectID, illustrated: Bool = false) throws -> DocumentSnapshot {
        let scene = DocumentSnapshot.makeEmpty(name: "Dialogue")
        let body = CharacterBody(.realistic, detail: illustrated ? .medium : .lowPoly,
                                 face: illustrated ? .init(.anime) : .init())
        let add = try scene.characterCommand(body, name: "Speaker", objectID: id, moves: .init(moves: []))
        return try DocumentReducer.apply(command: add.command, to: scene, selection: .init()).get().snapshot
    }

    func testVoicedSoundsCreateEditableTracksAndUndoIncludingPucker() throws {
        let id = ObjectID(), scene = try person(id, illustrated: true)
        let cues = try SpeechCues("0 M\n3 AA\n7 IY\n12 OW\n16 REST")
        let command = try scene.lipSyncCommand(cues, on: id)
        let step = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get()
        XCTAssertEqual(step.label, "Lip Sync")
        XCTAssertEqual(step.inversePatch.previousSnapshot.semanticHash(), scene.semanticHash())
        let result = step.snapshot
        let clip = try XCTUnwrap(result.shownClip)
        let keys = try XCTUnwrap(result.objects[id]?.kind.meshData?.shapeKeys)
        XCTAssertEqual(clip.tracks.count, 4)
        XCTAssertEqual(clip.endFrame, 18)
        XCTAssertEqual(result.animationCurves(clipID: clip.id).count, 4)
        XCTAssertFalse(try XCTUnwrap(keys.first { $0.name == "mouthPucker" }).vertexDeltas.isEmpty)
        func check(_ name: String, _ frame: Int, _ value: Double) throws {
            let shape = try XCTUnwrap(keys.first { $0.name == name })
            let track = try XCTUnwrap(clip.tracks.first { $0.target == .shapeKeyWeight(id, shape.id) })
            let key = try XCTUnwrap(track.keyframes.first { $0.tick == clip.tick(atFrame: frame) })
            XCTAssertEqual(key.value, .scalar(value))
            XCTAssertEqual(key.interpolation, .linear)
        }
        try check("jawOpen", 3, 0.82)
        try check("mouthSmileRight", 7, 0.61)
        try check("mouthPucker", 12, 0.90)
        try check("jawOpen", 16, 0)
        XCTAssertThrowsError(try result.lipSyncCommand(cues, on: id, clipID: clip.id))
        let again = try result.lipSyncCommand(cues, on: id)
        let other = try DocumentReducer.apply(command: again, to: result, selection: .init()).get().snapshot
        XCTAssertEqual(other.objects[id]?.kind.meshData?.shapeKeys.count, keys.count)
        XCTAssertEqual(other.clips[clip.id], clip)
    }

    func testUsesPreciseFrameRateAndKeepsNonMouthAnimation() throws {
        let id = ObjectID()
        var scene = try person(id)
        let track = AnimationTrack(target: .objectScale(id), keyframes: [.init(tick: 0, value: .vec3(.one))])
        let clip = AnimationClip(name: "Step", fps: 30, startFrame: 0, endFrame: 18, terminalKeyFrame: 19,
                                 tracks: [track], action: .init(frameRate: try RationalRate(30_000, 1001)))
        scene.clips[clip.id] = clip
        let cues = try SpeechCues("# syllable\n2,ah0,0.5\n10 REST")
        let command = try scene.lipSyncCommand(cues, on: id, clipID: clip.id)
        let result = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        let tracks = try XCTUnwrap(result.clips[clip.id]?.tracks)
        XCTAssertTrue(tracks.contains(track))
        let jaw = try XCTUnwrap(tracks.first { $0.target != track.target })
        XCTAssertEqual(jaw.keyframes.map(\.tick), [0, 2, 8, 10, 19].map(clip.tick(atFrame:)))
        XCTAssertEqual(jaw.keyframes.map(\.value), [0, 0.265, 0.265, 0, 0].map(KeyframeValue.scalar))
        XCTAssertThrowsError(try scene.lipSyncCommand(SpeechCues("19 open"), on: id, clipID: clip.id))
        scene.objects[id]?.locked = true
        XCTAssertThrowsError(try scene.lipSyncCommand(cues, on: id))
    }

    func testBadOrSilentCuesAreRejected() {
        for input in ["", "2 NA", "0 B\n3 P", "1 AA\n1 IY", "5 IY\n3 AA", "0 OPEN nan",
                      "1 AA 1.01", "0 AA 0", "9999999999999999999 AA", "0 AA 0.1 0.2"] {
            XCTAssertThrowsError(try SpeechCues(input))
        }
    }
}
