import PolyCore
import XCTest

final class KeyframeAdjustmentTests: XCTestCase {
    func testSubframeAdjustmentIsOneUndoableCommand() throws {
        var doc = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let key = Keyframe(tick: 37, value: .vec3([1, 2, 3]))
        let track = AnimationTrack(target: .objectTranslation(object), keyframes: [key])
        var clip = AnimationClip(name: "Move", tracks: [track])
        clip.action = ActionSettings()
        clip.action?.frameRate = try RationalRate(24_000, 1001)
        doc.clips[clip.id] = clip
        var edit = KeyframeAdjustment(key)
        XCTAssertNil(try KeyframeAdjustment.command(clip: clip, trackID: track.id, ids: [key.id], offsetFrames: 0, edit: edit))
        edit.interpolation = .cubicHermite
        edit.components[1] = "-1.75"
        edit.incoming = ["0.125", "0", "-3"]
        let command = try XCTUnwrap(KeyframeAdjustment.command(clip: clip, trackID: track.id, ids: [key.id], offsetFrames: 3, edit: edit))
        let result = try DocumentReducer.apply(command: command, to: doc, selection: doc.defaultInitialSelection).get()
        let updated = try XCTUnwrap(result.snapshot.clips[clip.id]?.tracks.first?.keyframes.first)
        XCTAssertEqual(updated.tick, 37 + clip.tick(atFrame: 3))
        XCTAssertEqual(updated.id, key.id)
        XCTAssertEqual(updated.value, .vec3([1, -1.75, 3]))
        XCTAssertEqual(updated.inTangent, [0.125, 0, -3])
        XCTAssertNil(updated.outTangent)
        XCTAssertEqual(result.inversePatch.previousSnapshot.clips[clip.id], clip)
    }

    func testCollisionAndSelectionValidation() throws {
        var doc = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let key = Keyframe(tick: 0, value: .vec3(.zero))
        let next = Keyframe(tick: TimeClock.frameToTicks(frame: 1, fps: 24), value: .vec3(.one))
        let track = AnimationTrack(target: .objectTranslation(object), keyframes: [key, next])
        let clip = AnimationClip(name: "Move", tracks: [track])
        doc.clips[clip.id] = clip
        func move(_ ids: Set<KeyID>, by delta: Int, edit: KeyframeAdjustment? = nil) throws -> DocumentCommand? {
            try KeyframeAdjustment.command(clip: clip, trackID: track.id, ids: ids, offsetFrames: delta, edit: edit)
        }
        var edit = KeyframeAdjustment(key)
        edit.components[0] = "7"
        let command = try XCTUnwrap(move([key.id], by: 1, edit: edit))
        XCTAssertThrowsError(try DocumentReducer.apply(command: command, to: doc, selection: doc.defaultInitialSelection).get())
        XCTAssertThrowsError(try move([key.id, next.id], by: 1, edit: edit))
        XCTAssertThrowsError(try move([key.id, KeyID()], by: 1))
        XCTAssertThrowsError(try move([key.id], by: Int.min))
        let command2 = try XCTUnwrap(move([key.id, next.id], by: 1))
        let moved = try DocumentReducer.apply(command: command2, to: doc, selection: doc.defaultInitialSelection).get()
        XCTAssertEqual(moved.snapshot.clips[clip.id]?.tracks.first?.keyframes.map(\.tick), [next.tick, next.tick * 2])
    }

    func testRejectsInvalidRotationsAndNumbers() throws {
        let key = Keyframe(tick: 0, value: .quat(.identity))
        for target in [TrackTarget.objectRotation(ObjectID()), .jointRotation(SkeletonID(), JointID())] {
            let track = AnimationTrack(target: target, keyframes: [key])
            let clip = AnimationClip(name: "Turn", tracks: [track])
            var edit = KeyframeAdjustment(key)
            func prepare() throws -> DocumentCommand? {
                try KeyframeAdjustment.command(clip: clip, trackID: track.id, ids: [key.id], offsetFrames: 0, edit: edit)
            }
            edit.interpolation = .cubicHermite
            XCTAssertThrowsError(try prepare())
            edit.interpolation = .linear
            for text in ["nan", "inf", "0", "", "two"] {
                edit.components[3] = text
                XCTAssertThrowsError(try prepare())
            }
        }
    }
}
