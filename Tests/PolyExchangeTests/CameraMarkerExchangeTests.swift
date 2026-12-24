import PolyCore
import PolyEvaluation
@testable import PolyExchange
import XCTest

/// ANIM-10. Markers and the newer curve settings in files for other apps.
final class CameraMarkerExchangeTests: XCTestCase {
    private func tick(_ frame: Int) -> Int64 { TimeClock.frameToTicks(frame: frame, fps: 24) }

    private struct Scene {
        var doc = DocumentSnapshot.makeDefault()
        let box: ObjectID, camera: ObjectID, clip = ClipID()
    }

    /// A box that slides from 0 to 2 in 24 frames.
    private func scene() throws -> Scene {
        let doc = DocumentSnapshot.makeDefault()
        var scene = Scene(doc: doc, box: try XCTUnwrap(doc.defaultInitialSelection.activeObjectID),
                          camera: try XCTUnwrap(doc.objectOrder.first { doc.objects[$0]?.kind.cameraData != nil }))
        scene.doc.clips[scene.clip] = AnimationClip(id: scene.clip, name: "Slide", fps: 24, startFrame: 0, endFrame: 24, tracks: [
            .init(target: .objectTranslation(scene.box), keyframes: [.init(tick: 0, value: .vec3(.zero)), .init(tick: tick(24), value: .vec3([2, 0, 0]))])])
        scene.doc.renderSettings.activeClipID = scene.clip
        return scene
    }

    private func marked(_ scene: Scene, camera: Bool) throws -> DocumentSnapshot {
        try scene.doc.settingMarkers([.init(name: "Beat", tick: tick(6)), .init(name: "Cut", tick: tick(12), camera: camera ? scene.camera : nil)], clipID: scene.clip)
    }

    func testBlendKeepsKeysOfClipsWithMarkers() throws {
        let scene = try scene()
        let plain = BlendSavePlan(scene.doc)
        let bytes = try BlendWriter(plan: plain).encode()
        XCTAssertEqual(try BlendWriter(plan: BlendSavePlan(scene.doc)).encode(), bytes, "Saving twice gives the same file")
        for camera in [false, true] {
            let doc = try marked(scene, camera: camera), plan = BlendSavePlan(doc)
            XCTAssertFalse(plan.report.isBlocked)
            XCTAssertEqual(try BlendMotion(doc, clip: XCTUnwrap(doc.clips[scene.clip])).needs, [:], "Nothing is sampled")
            XCTAssertEqual(try BlendWriter(plan: plan).encode(), bytes)
            let told = plan.report.losses.map { "\($0)" }.joined()
            XCTAssertTrue(told.contains("markers stay in MacPoly"))
            XCTAssertEqual(told.contains("camera changes at markers"), camera)
        }
        // Layers still have to be sampled.
        var layered = scene.doc
        layered.clips[scene.clip]?.action = scene.doc.clips[scene.clip]?.layered()
        XCTAssertFalse(try BlendMotion(layered, clip: XCTUnwrap(layered.clips[scene.clip])).needs.isEmpty)
    }

    func testOtherFilesNameLostCameraChanges() throws {
        let scene = try scene()
        func losses(_ doc: DocumentSnapshot, frame: Int? = nil) -> [String: [ExchangeLossItem]] {
            ["GLB": GLBExporter.preflightGLBExport(snapshot: doc, options: .init(currentPoseFrame: frame)).losses,
             "USD": USDExporter.preflightUSDExport(snapshot: doc, options: .init(currentPoseFrame: frame)).losses,
             "FBX": FBXExporter(doc, options: .init(frame: frame)).report.losses].mapValues { $0.filter { $0.message.contains("Camera changes") } }
        }
        for (format, items) in losses(try marked(scene, camera: true)) {
            XCTAssertEqual(items.map(\.affectedEntities), [["Slide"]], format)
            XCTAssertEqual(items.first?.code, .animation, format)
        }
        for doc in [scene.doc, try marked(scene, camera: false)] { XCTAssertTrue(losses(doc).values.allSatisfy(\.isEmpty)) }
        XCTAssertTrue(losses(try marked(scene, camera: true), frame: 3).values.allSatisfy(\.isEmpty), "One pose has one camera")
    }

    /// The box in the file, read at a time, against MacPoly's own motion.
    private func assertBaked(_ change: (inout AnimationClip) -> Void, file: StaticString = #filePath, line: UInt = #line) throws {
        var scene = try scene()
        var clip = try XCTUnwrap(scene.doc.clips[scene.clip])
        change(&clip)
        scene.doc.clips[scene.clip] = clip
        try scene.doc.validateActions()
        let samples = try XCTUnwrap(ConstrainedMotion.sample(snapshot: scene.doc, clip: clip, objectIDs: [scene.box])[scene.box])
        for step in 0...(24 * 8) {
            let at = Int64(step) * tick(1) / 8
            let i = try XCTUnwrap(samples.lastIndex { $0.0 <= at }), a = samples[i], b = samples[min(i + 1, samples.count - 1)]
            let u = b.0 > a.0 ? Double(at - a.0) / Double(b.0 - a.0) : 0
            let x = a.1.translation.x + (b.1.translation.x - a.1.translation.x) * u
            let exact = try XCTUnwrap(AnimationEvaluator.evaluate(snapshot: scene.doc, clipID: scene.clip, tick: at).objectTransforms[scene.box]).translation.x
            XCTAssertEqual(x, exact, accuracy: 1e-4, "Eighth \(step)", file: file, line: line)
        }
        XCTAssertTrue(GLBExporter.preflightGLBExport(snapshot: scene.doc).errors.isEmpty, file: file, line: line)
        XCTAssertTrue(FBXExporter(scene.doc, options: .init()).report.errors.isEmpty, file: file, line: line)
        XCTAssertTrue(USDExporter.preflightUSDExport(snapshot: scene.doc).errors.isEmpty, file: file, line: line)
    }

    func testMotionOfNewCurvesReachesFiles() throws {
        try assertBaked { $0.action = ActionSettings(channels: [.init(trackID: $0.tracks[0].id, modifiers: [.noise(amplitude: 0.2, hertz: 5, seed: 3)])]) }
        try assertBaked { $0.action = ActionSettings(channels: [.init(trackID: $0.tracks[0].id, modifiers: [.stepped(ticks: self.tick(1) * 5 / 2)])]) }
        try assertBaked { $0.action = ActionSettings(channels: [.init(trackID: $0.tracks[0].id, eases: [
            .init(keyID: $0.tracks[0].keyframes[0].id, curve: KeyEaseCurve(.bounce, .easeOut))])]) }
        try assertBaked { clip in
            clip.tracks[0].keyframes[1].tick = self.tick(7)
            clip.tracks[0].extrapolation = .cycleOffset
        }
        try assertBaked { clip in
            clip.action = ActionSettings(channels: [.init(trackID: clip.tracks[0].id, modifiers: [.stepped(ticks: self.tick(4))])])
            var strip = ActionStrip(clip: clip)
            strip.repeats = 2
            clip.action?.layers = [ActionLayer(name: "Base", strips: [strip])]
        }
    }
}
