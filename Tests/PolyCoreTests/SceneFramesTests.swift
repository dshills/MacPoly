@testable import PolyCore
import simd
import XCTest

/// New smoke and fire and the timeline fit each other, whoever adds them.
final class SceneFramesTests: XCTestCase {
    private func adding(_ kind: SceneVolume.Kind = .fire, to scene: DocumentSnapshot) -> (addition: VolumeAddition, history: TransactionHistory) {
        let addition = VolumeAddition(kind, selected: [], bounds: [:], in: scene) { $0 }, history = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(history.commit(command: addition.command).isCommitted)
        return (addition, history)
    }

    private func scene(_ clip: AnimationClip) -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault()
        scene.clips = [clip.id: clip]
        scene.renderSettings.activeClipID = clip.id
        return scene
    }

    private func keyed(_ frames: ClosedRange<Int>) -> AnimationClip {
        AnimationClip(name: "Walk", startFrame: frames.lowerBound, endFrame: frames.upperBound,
                      tracks: [AnimationTrack(target: .objectTranslation(ObjectID()), keyframes: [Keyframe(tick: 0, value: .vec3([1, 2, 3]))])])
    }

    func testTheTimelineOfANewSceneGrowsWithTheFire() throws {
        let start = DocumentSnapshot.makeDefault()
        XCTAssertEqual(start.shownFrames, 0...47)
        let (addition, history) = adding(to: start), scene = history.currentSnapshot
        XCTAssertEqual(scene.shownFrames, 0...119, "Before a bake as well.")
        XCTAssertTrue(addition.message.contains("frame 119"), addition.message)
        XCTAssertEqual((0..<240).map { scene.frameWithoutClip($0, from: 0) }.max(), 119, "Playback and the timeline agree.")
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.shownFrames, 0...47)
        XCTAssertEqual(history.currentSnapshot.semanticHash(), start.semanticHash())
        XCTAssertEqual(adding(.fog, to: start).history.currentSnapshot.shownFrames, 0...47, "Fog has no bake to play.")
    }

    func testAnUntouchedClipGrowsInTheSameUndoStep() throws {
        let clip = DocumentSnapshot.makeDefault().newClip()
        XCTAssertEqual([clip.startFrame, clip.endFrame, clip.terminalKeyFrame], [0, 47, 48])
        let start = scene(clip), history = adding(to: start).history
        XCTAssertEqual(history.currentSnapshot.shownFrames, 0...119)
        XCTAssertEqual(history.currentSnapshot.clips[clip.id]?.terminalKeyFrame, 120)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), start.semanticHash())
        XCTAssertFalse(history.canUndo, "One step.")
    }

    func testAnAnimationStaysAsItIsAndTheBakeFits() throws {
        var marked = AnimationClip(name: "Marked", endFrame: 47)
        marked.action = ActionSettings(markers: [ActionMarker(name: "Here", tick: 0)])
        for (clip, bake) in [(keyed(0...47), 0...47), (keyed(10...30), 10...30), (keyed(0...500), 0...119), (keyed(200...500), 200...319), (marked, 0...47),
                             (AnimationClip(name: "By hand", endFrame: 80), 0...80)] {
            let start = scene(clip), (addition, history) = adding(to: start), now = history.currentSnapshot, gas = now.objects[addition.id]?.volume?.simulation
            XCTAssertEqual(now.clips[clip.id], clip, clip.name)
            XCTAssertEqual([gas?.startFrame, gas?.endFrame], [bake.lowerBound, bake.upperBound], "\(clip.name) \(clip.startFrame) to \(clip.endFrame)")
            if clip.endFrame < 119 { XCTAssertTrue(addition.message.contains("frame \(bake.upperBound)"), addition.message) }
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), start.semanticHash())
        }
    }

    func testAFirstKeyAfterTheFireDoesNotCutItOff() {
        let clip = adding(to: .makeDefault()).history.currentSnapshot.newClip()
        XCTAssertEqual([clip.startFrame, clip.endFrame, clip.terminalKeyFrame], [0, 119, 120])
    }

    func testScriptsGetTheSameFramesAndAreTold() throws {
        func run(_ scene: DocumentSnapshot, _ settings: [String: Any] = [:]) throws -> (output: String, scene: DocumentSnapshot, gas: GasSettings) {
            let id = ObjectID(), request: [String: Any] = ["version": 1, "commands": [["op": "volume.add", "id": id.uuidString, "name": "Fire", "kind": "fire", "settings": settings]]]
            let plan = try AutomationRegistry.prepare(JSONSerialization.data(withJSONObject: request), snapshot: scene), history = TransactionHistory(initialSnapshot: scene)
            XCTAssertTrue(history.commit(command: try XCTUnwrap(plan.command)).isCommitted)
            return (String(decoding: plan.reply, as: UTF8.self), history.currentSnapshot, try XCTUnwrap(history.currentSnapshot.objects[id]?.volume?.simulation))
        }
        let fresh = try run(.makeDefault())
        XCTAssertEqual(fresh.scene.shownFrames, 0...119)
        XCTAssertTrue(fresh.output.contains("0 to 119"), fresh.output)
        let animated = try run(scene(keyed(0...47)))
        XCTAssertEqual(animated.gas.endFrame, 47)
        XCTAssertTrue(animated.output.contains("ends with your animation"), animated.output)
        let chosen = try run(scene(keyed(0...47)), ["endFrame": 90])
        XCTAssertEqual(chosen.gas.endFrame, 90, "Frames that someone names stay.")
        XCTAssertEqual(chosen.scene.shownFrames, 0...47)
        XCTAssertTrue(chosen.output.contains("does not play"), chosen.output)
    }
}
