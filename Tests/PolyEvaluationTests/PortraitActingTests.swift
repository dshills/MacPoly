import XCTest
import PolyCore
@testable import PolyEvaluation

final class PortraitActingTests: XCTestCase {
    private func fixture() throws -> (DocumentSnapshot, ObjectID, ObjectID, ObjectID) {
        var (scene, head, body, shirt) = try portraitFitFixture()
        var mesh = try XCTUnwrap(scene.objects[head]?.kind.meshData)
        let rig = try XCTUnwrap(mesh.skinBinding?.skeletonID)
        let walk = try XCTUnwrap(scene.clips.values.first { $0.moves(rig, in: scene) })
        var face = AnimationClip(name: "Study", endFrame: 72)
        for i in mesh.shapeKeys.indices {
            switch mesh.shapeKeys[i].name {
            case "Mouth width": mesh.shapeKeys[i].vertexDeltas = [1: [0.004, 0, 0]]
            case "Lip fullness": mesh.shapeKeys[i].vertexDeltas = [1: [0, 0, 0.002]]
            default: break
            }
        }
        for name in ["Gaze", "Look leftward", "Look down", "Blink", "Smile", "Jaw open",
                     "Corner pull L", "Corner pull R", "Cheek lift L", "Cheek lift R", "Brow lift L", "Brow lift R"] {
            let shape = ShapeKey(name: name, vertexDeltas: [1: [0, 0.001, 0]])
            mesh.shapeKeys.append(shape)
            let keys = [Keyframe(tick: 0, value: .scalar(0)),
                        Keyframe(tick: face.tick(atFrame: 27), value: .scalar(name.hasSuffix("R") ? 0.7 : 0.3)),
                        Keyframe(tick: face.endTick, value: .scalar(0))]
            face.tracks.append(.init(target: .shapeKeyWeight(head, shape.id), keyframes: keys))
        }
        scene.objects[head]?.kind = .mesh(mesh)
        scene.clips[face.id] = face
        let id = try PortraitPerformance.combine(in: &scene, rig: rig, head: head, face: face.id, motion: walk.id)
        scene.renderSettings.activeClipID = id
        let fit = try XCTUnwrap(mesh.shapeKeys.first)
        scene.propertyAnimation = .init(curves: [
            .init(clipID: id, target: AnimatedPath(head.rawValue, .shapeWeight, element: fit.id.rawValue),
                  keys: [.init(tick: 0, value: .scalar(0.3))])
        ])
        return (scene, head, body, shirt)
    }

    private func sample() -> PortraitActing {
        var take = PortraitActing()
        take.glance = 0.625
        take.blink = 1
        take.smile = 0.875
        take.breath = 0.75
        take.speech = SpeechCues.example
        return take
    }

    func testActingTakeCopiesBodyAndSculptureAndReusesSpeechAndBreath() throws {
        let (scene, head, body, shirt) = try fixture()
        let source = try XCTUnwrap(scene.shownClip)
        let take = sample()
        let (command, clip) = try take.command(in: scene, portrait: head)
        let history = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(history.commit(command: command).isCommitted)
        let result = history.committedSnapshot
        XCTAssertEqual(result.shownClip, clip)
        XCTAssertNotEqual(source.id, clip.id)
        XCTAssertEqual(result.clips.filter { $0.key != clip.id }, scene.clips)
        XCTAssertEqual(result.propertyAnimation?.curves.first(where: { $0.clipID == clip.id })?.keys,
                       scene.propertyAnimation?.curves.first?.keys)
        XCTAssertTrue(PortraitActing.supports(in: result, portrait: head))
        XCTAssertTrue(AnimationEvaluator.validateClip(clip).isEmpty)
        let original = try XCTUnwrap(scene.objects[head]?.kind.meshData?.shapeKeys)
        let shapes = try XCTUnwrap(result.objects[head]?.kind.meshData?.shapeKeys)
        XCTAssertEqual(Array(shapes.dropLast(2)), original)
        XCTAssertEqual(shapes.suffix(2).map(\.name), ["Speech spread", "Speech round"])
        XCTAssertEqual(shapes.suffix(2).map(\.weight), [0, 0])
        XCTAssertEqual(shapes.last?.vertexDeltas[1]?.z, 0.0025)
        let end = try XCTUnwrap(clip.terminalKeyTick)
        var peaks = [String: Double]()
        for track in clip.tracks {
            guard case .shapeKeyWeight(let owner, let key) = track.target else {
                XCTAssertTrue(source.tracks.contains(track))
                continue
            }
            let name = try XCTUnwrap(result.objects[owner]?.kind.meshData?.shapeKeys.key(key)?.name)
            XCTAssertEqual(track.keyframes.first?.value, .scalar(0))
            XCTAssertEqual(track.keyframes.last?.value, .scalar(0))
            XCTAssertEqual(track.keyframes.last?.tick, end)
            let peak = track.keyframes.compactMap { key -> Double? in
                if case .scalar(let value) = key.value { return value }
                return nil
            }.max()
            if owner == head {
                peaks[name] = peak
                if name == "Jaw open" {
                    XCTAssertEqual(track.keyframes.first(where: { $0.tick == clip.tick(atFrame: 5) })?.value, .scalar(0.17))
                    XCTAssertEqual(track.keyframes.first(where: { $0.tick == clip.tick(atFrame: 16) })?.value, .scalar(0.21))
                }
            } else if owner == body || owner == shirt {
                XCTAssertEqual(name, "Portrait breath")
                XCTAssertEqual(peak, take.breath)
            }
        }
        XCTAssertEqual(clip.tracks.count, source.tracks.count + 4)
        XCTAssertEqual(peaks["Gaze"], take.glance)
        XCTAssertEqual(peaks["Look leftward"], 0)
        XCTAssertEqual(peaks["Blink"], take.blink)
        XCTAssertEqual(peaks["Smile"], take.smile)
        XCTAssertEqual(peaks["Speech spread"], 0.61)
        XCTAssertEqual(peaks["Speech round"], 1)
        XCTAssertGreaterThan(try XCTUnwrap(peaks["Corner pull R"]), try XCTUnwrap(peaks["Corner pull L"]))
        XCTAssertGreaterThan(try XCTUnwrap(peaks["Cheek lift R"]), try XCTUnwrap(peaks["Cheek lift L"]))
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.objects, scene.objects)
        XCTAssertEqual(history.committedSnapshot.clips, scene.clips)
        XCTAssertEqual(history.committedSnapshot.shownClip, source)
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot.shownClip, clip)
        let second = try take.command(in: result, portrait: head)
        XCTAssertNotEqual(second.clip.name, clip.name)
        XCTAssertTrue(history.commit(command: second.command).isCommitted)
        XCTAssertEqual(history.committedSnapshot.objects, result.objects)
        XCTAssertEqual(history.committedSnapshot.clips[clip.id], clip)
    }

    func testLeftGlanceOnlyPreservesBlinkSmileAndAllBodyKeys() throws {
        let (scene, head, _, _) = try fixture()
        let source = try XCTUnwrap(scene.shownClip)
        var take = PortraitActing()
        take.glance = -1
        let (_, clip) = try take.command(in: scene, portrait: head)
        let changed = clip.tracks.filter { !source.tracks.contains($0) }
        let shapes = try XCTUnwrap(scene.objects[head]?.kind.meshData?.shapeKeys)
        XCTAssertEqual(changed.count, 3)
        let left = try XCTUnwrap(shapes.first { $0.name == "Look leftward" })
        let keys = try XCTUnwrap(changed.first { $0.target == .shapeKeyWeight(head, left.id) }?.keyframes)
        XCTAssertTrue(keys.contains { $0.value == .scalar(1) })
    }

    func testRejectsBadCuesLocksAndIncompatibleSource() throws {
        let (scene, head, body, shirt) = try fixture()
        XCTAssertThrowsError(try PortraitActing().command(in: scene, portrait: head))
        for text in ["2 FOO", "8 M\n2 AA", "12345 UW"] {
            var take = sample()
            take.speech = text
            XCTAssertThrowsError(try take.command(in: scene, portrait: head))
        }
        for path in [\PortraitActing.glance, \.blink, \.smile, \.breath] {
            var take = sample()
            take[keyPath: path] = .nan
            XCTAssertThrowsError(try take.command(in: scene, portrait: head))
        }
        for locked in [body, shirt, head] {
            var copy = scene
            copy.objects[locked]?.locked = true
            XCTAssertThrowsError(try sample().command(in: copy, portrait: head))
        }
        var missing = scene
        let id = try XCTUnwrap(scene.shownClip?.id)
        missing.clips[id]?.tracks.removeAll { if case .shapeKeyWeight = $0.target { true } else { false } }
        XCTAssertFalse(PortraitActing.supports(in: missing, portrait: head))
        XCTAssertThrowsError(try sample().command(in: missing, portrait: head))
        var driven = scene
        let blink = try XCTUnwrap(scene.objects[head]?.kind.meshData?.shapeKeys.first { $0.name == "Blink" })
        driven.propertyAnimation = .init(curves: [
            .init(clipID: id, target: AnimatedPath(head.rawValue, .shapeWeight, element: blink.id.rawValue),
                  keys: [.init(tick: 0, value: .scalar(0.5))])
        ])
        XCTAssertThrowsError(try sample().command(in: driven, portrait: head))
    }
}
