import Foundation
import PolyCore
import PolyEvaluation
import XCTest
import simd
@testable import PolyExchange

/// Whole lenses in FBX, Alembic and USD: sensor, squeeze, shift, focus, and all of them changing over time.
final class CameraMotionExchangeTests: XCTestCase {
    private struct View {
        var projection, world: simd_double4x4
        var focus: CameraFocus?
        var optics: CameraOptics
    }

    private func view(_ doc: DocumentSnapshot, seconds: Double) throws -> View {
        let object = try XCTUnwrap(doc.objects.values.first { $0.kind.cameraData != nil }), data = try XCTUnwrap(object.kind.cameraData)
        let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: doc.renderSettings.activeClipID, tick: TimeClock.secondsToTicks(seconds))
        let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: pose)
        let optics = CameraOptics.evaluated(data.optics, of: object.id, pose: pose, worldMatrices: worlds)
        var projection = data.projection
        if case .perspective(let rest) = projection { projection = .perspective(focalLengthMM: pose.cameraFocalLengths[object.id] ?? rest) }
        let now = CameraData(projection: projection, nearClip: data.nearClip, farClip: data.farClip, optics: optics)
        return View(projection: now.projectionMatrix(aspectRatio: doc.renderSettings.aspectRatio), world: try XCTUnwrap(worlds[object.id]), focus: optics.focus, optics: optics)
    }

    private func assertSame(_ a: simd_double4x4, _ b: simd_double4x4, _ tolerance: Double, _ message: String, line: UInt = #line) {
        for c in 0..<4 { for r in 0..<4 { XCTAssertEqual(a[c][r], b[c][r], accuracy: tolerance, "\(message) \(c),\(r)", line: line) } }
    }

    private func place(_ name: String, _ doc: DocumentSnapshot, seconds: Double) throws -> simd_double4x4 {
        let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: doc.renderSettings.activeClipID, tick: TimeClock.secondsToTicks(seconds))
        let id = try XCTUnwrap(doc.objects.values.first { $0.name == name }?.id)
        return try XCTUnwrap(AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: pose)[id])
    }

    /// A wide-screen lens on a moving crane, with a lamp housing that hangs from the camera.
    private func shot(_ projection: CameraProjection = .perspective(focalLengthMM: 40), fit: SensorFit = .horizontal, animated: Bool = true) throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeDefault()
        let box = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil }?.id), camera = try XCTUnwrap(doc.objects.values.first { $0.kind.cameraData != nil }?.id)
        let crane = SceneObject(name: "Crane", collectionID: doc.rootCollectionID, transform: .init(translation: [1, 2, 3], rotation: Quatd(axis: [0, 1, 0], angleRadians: 0.4)), kind: .empty)
        doc.objects[crane.id] = crane
        doc.objectOrder.insert(crane.id, at: 0)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(crane.id)
        doc.renderSettings.width = 2390
        doc.renderSettings.height = 1000
        let optics = CameraOptics(sensorWidthMM: 21.95, sensorHeightMM: 18.6, fit: fit, shiftX: 0.05, shiftY: -0.08, squeeze: 1.8, focus: CameraFocus(distance: 4, fStop: 2))
        doc.objects[camera]?.name = "Shot"
        doc.objects[camera]?.parentID = crane.id
        doc.objects[camera]?.transform = .init(translation: [0.5, 0.2, -1], rotation: Quatd(axis: simd_normalize([1, 0.5, 0.2]), angleRadians: -0.6))
        doc.objects[camera]?.kind = .camera(CameraData(projection: projection, nearClip: 0.2, farClip: 300, optics: optics))
        doc.objects[box]?.name = "Housing"
        doc.objects[box]?.parentID = camera
        doc.objects[box]?.transform = .init(translation: [0.3, 0.4, 0.5], rotation: Quatd(axis: [1, 0, 0], angleRadians: 0.7), scale: [0.1, 0.2, 0.3])
        guard animated else { return doc }
        func keys(_ a: Double, _ b: Double) -> [Keyframe] { [.init(tick: 0, value: .scalar(a), interpolation: .linear), .init(tick: TimeClock.secondsToTicks(1), value: .scalar(b), interpolation: .linear)] }
        var clip = AnimationClip(name: "Take", fps: 24, startFrame: 0, endFrame: 24)
        clip.tracks = [.init(target: .objectTranslation(crane.id), keyframes: [.init(tick: 0, value: .vec3([1, 2, 3]), interpolation: .linear), .init(tick: TimeClock.secondsToTicks(1), value: .vec3([4, 1, 0]), interpolation: .linear)]),
                       .init(target: .objectRotation(camera), keyframes: [.init(tick: 0, value: .quat(Quatd(axis: [1, 0, 0], angleRadians: -0.6)), interpolation: .linear),
                                                                           .init(tick: TimeClock.secondsToTicks(1), value: .quat(Quatd(axis: [0, 1, 0], angleRadians: 0.9)), interpolation: .linear)])]
        if case .perspective = projection { clip.tracks.append(.init(target: .cameraFocalLength(camera), keyframes: keys(40, 75))) }
        doc.clips = [clip.id: clip]
        doc.renderSettings.activeClipID = clip.id
        doc.propertyAnimation = PropertyAnimation(curves: [(AnimatedChannel.cameraShiftX, 0.05, 0.2), (.cameraShiftY, -0.08, 0.1), (.cameraFocusDistance, 4, 1.5), (.cameraFStop, 2, 8)].map {
            PropertyCurve(clipID: clip.id, target: .init(camera.rawValue, $0.0), keys: keys($0.1, $0.2))
        })
        return doc
    }

    private func throughFBX(_ doc: DocumentSnapshot, frame: Int? = nil) throws -> (DocumentSnapshot, ExchangeConversionReport) {
        let writer = FBXExporter(doc, options: .init(frame: frame))
        XCTAssertTrue(writer.report.errors.isEmpty, "\(writer.report.errors)")
        var back = try FBXImporter.importFBX(data: writer.scene.encoded(), name: "Back").snapshot
        (back.renderSettings.width, back.renderSettings.height) = (doc.renderSettings.width, doc.renderSettings.height)
        return (back, writer.report)
    }

    func testFBXKeepsAMovingLens() throws {
        for fit in SensorFit.allCases {
            let doc = try shot(fit: fit), (back, report) = try throughFBX(doc)
            XCTAssertFalse(report.losses.contains { $0.message.contains("Cameras omitted") })
            XCTAssertTrue(report.losses.contains { $0.code == .optics && $0.message.contains("f-stop") && $0.affectedEntities == ["Shot"] })
            XCTAssertEqual(back.clips.count, 1)
            try back.propertyAnimation?.validate(in: back)
            for seconds in [0, 0.25, 0.5, 1] {
                let old = try view(doc, seconds: seconds), new = try view(back, seconds: seconds)
                assertSame(old.projection, new.projection, 1e-4, "\(fit) lens at \(seconds)")
                assertSame(old.world, new.world, 1e-4, "\(fit) place at \(seconds)")
                XCTAssertEqual(try XCTUnwrap(new.focus?.distance), try XCTUnwrap(old.focus?.distance), accuracy: 1e-4)
                XCTAssertEqual(try XCTUnwrap(new.focus?.fStop), try XCTUnwrap(old.focus?.fStop), accuracy: 1e-4)
                XCTAssertEqual(new.focus?.isEnabled, true)
                assertSame(try place("Housing", doc, seconds: seconds), try place("Housing", back, seconds: seconds), 1e-4, "housing at \(seconds)")
            }
            let lens = try view(back, seconds: 0).optics
            XCTAssertEqual(lens.sensorWidthMM, 21.95, accuracy: 1e-3)
            XCTAssertEqual(lens.sensorHeightMM, 18.6, accuracy: 1e-3)
            XCTAssertEqual(lens.squeeze, 1.8, accuracy: 1e-6)
        }
    }

    func testFBXKeepsUprightPicturesFlatCamerasAndSingleFrames() throws {
        var upright = try shot(fit: .automatic, animated: false)
        (upright.renderSettings.width, upright.renderSettings.height) = (1080, 1920)
        let flat = try shot(.orthographic(width: 7), animated: false), moving = try shot()
        for (name, doc, frame) in [("upright", upright, nil as Int?), ("flat", flat, nil), ("frame", moving, 12)] {
            let (back, _) = try throughFBX(doc, frame: frame), seconds = Double(frame ?? 0) / 24
            let old = try view(doc, seconds: seconds), new = try view(back, seconds: 0)
            assertSame(old.projection, new.projection, 1e-4, name)
            assertSame(old.world, new.world, 1e-4, name)
            XCTAssertTrue(back.clips.isEmpty)
        }
    }

    func testACameraAloneCanBeExported() throws {
        var doc = try shot()
        let box = try XCTUnwrap(doc.objects.values.first { $0.name == "Housing" }?.id)
        doc.objects[box]?.renderVisible = false
        let (back, _) = try throughFBX(doc)
        assertSame(try view(doc, seconds: 0.5).world, try view(back, seconds: 0.5).world, 1e-4, "place")
    }

    /// Other programs say how far away the focus is, but have no f-stop to give.
    func testFocusFromOtherProgramsNamesTheMissingFStop() throws {
        typealias File = FBXFixture
        var file = FBXFixture()
        file.settings = [File.property("UnitScaleFactor", 1.0), File.property("TimeMode", Int32(11))]
        file.add("Model", 2, "Lens", "Camera")
        file.add("NodeAttribute", 4, "", "Camera", [
            File.property("ApertureMode", Int32(3)), File.property("GateFit", Int32(2)), File.property("FocalLength", 50.0), File.property("FilmWidth", 0.864), File.property("FilmHeight", 0.732),
            File.property("FilmSqueezeRatio", 2.0), File.property("FilmOffsetY", 0.1728), File.property("UseDepthOfField", Int32(1)), File.property("FocusSource", Int32(1)), File.property("FocusDistance", 350.0)])
        file.link(2, 0); file.link(4, 2)
        file.addTake(100, "Pull", stop: File.second)
        file.animate(200, layer: 101, 4, "FocusDistance", ["FocusDistance": [350, 700]])
        let result = try file.imported(), camera = try view(result.snapshot, seconds: 0)
        XCTAssertEqual(camera.optics.sensorWidthMM, 0.864 * 25.4, accuracy: 1e-4)
        XCTAssertEqual(camera.optics.squeeze, 2)
        XCTAssertEqual(camera.optics.horizontalSpanMM(aspectRatio: 2.39), 2 * 0.864 * 25.4, accuracy: 1e-3)
        XCTAssertEqual(camera.optics.shiftY, 0.1, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(camera.focus?.distance), 3.5, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(view(result.snapshot, seconds: 0.5).focus?.distance), 5.25, accuracy: 1e-4)
        XCTAssertTrue(result.report.warnings.contains { $0.message.contains("no f-stop") && $0.message.contains("Lens") })
    }

    func testAlembicKeepsAMovingWideScreenLens() throws {
        let doc = try shot(), folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), url = folder.appendingPathComponent("Shot.abc")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try ExchangeRegistry.write(.abc, snapshot: doc, to: url, approved: ExchangeRegistry.preflight(.abc, snapshot: doc).requiredLossCodes)
        let result = try ExchangeRegistry.read(.abc, from: url)
        var back = result.snapshot
        (back.renderSettings.width, back.renderSettings.height) = (doc.renderSettings.width, doc.renderSettings.height)
        for seconds in [0, 0.25, 0.5, 1] {
            let old = try view(doc, seconds: seconds), new = try view(back, seconds: seconds)
            assertSame(old.projection, new.projection, 1e-4, "lens at \(seconds)")
            assertSame(old.world, new.world, 1e-4, "place at \(seconds)")
            XCTAssertEqual(try XCTUnwrap(new.focus?.distance), try XCTUnwrap(old.focus?.distance), accuracy: 1e-4)
            XCTAssertEqual(try XCTUnwrap(new.focus?.fStop), try XCTUnwrap(old.focus?.fStop), accuracy: 1e-4)
        }
        let lens = try view(back, seconds: 0).optics
        XCTAssertEqual(lens.squeeze, 1.8, accuracy: 1e-6)
        XCTAssertEqual(lens.sensorWidthMM, 21.95, accuracy: 1e-4)
        // The file cannot say that blur was on, so it stays off and the report says so.
        XCTAssertEqual(lens.focus?.isEnabled, false)
        XCTAssertTrue(result.report.warnings.contains { $0.message.contains("depth of field") })
    }

    func testUSDReadsAMovingLens() throws {
        let text = """
        #usda 1.0
        (
            endTimeCode = 24
            metersPerUnit = 0.01
            startTimeCode = 0
            timeCodesPerSecond = 24
        )
        def Camera "Lens"
        {
            float focalLength = 40
            float horizontalAperture = 20
            float verticalAperture = 10
            float horizontalApertureOffset.timeSamples = { 0: 0, 24: 2 }
            float verticalApertureOffset = 1
            float focusDistance.timeSamples = { 0: 400, 24: 100 }
            float fStop.timeSamples = { 0: 2, 24: 4 }
        }
        """
        let result = try USDImporter.importUSD(data: Data(text.utf8), name: "Lens")
        XCTAssertFalse(result.warnings.contains { $0.contains("over time were left out") }, "\(result.warnings)")
        for (seconds, shift, distance, stop) in [(0.0, 0.0, 4.0, 2.0), (0.5, 0.05, 2.5, 3), (1, 0.1, 1, 4)] {
            let lens = try view(result.snapshot, seconds: seconds).optics
            XCTAssertEqual(lens.shiftX, shift, accuracy: 1e-5)
            XCTAssertEqual(lens.shiftY, 0.05, accuracy: 1e-5)
            XCTAssertEqual(try XCTUnwrap(lens.focus?.distance), distance, accuracy: 1e-5)
            XCTAssertEqual(try XCTUnwrap(lens.focus?.fStop), stop, accuracy: 1e-5)
        }
    }

    /// Scripts/Parity/cameras.py wrote these files and measured where four points land in Blender's picture.
    func testBlenderCamerasShowTheSamePicture() throws {
        struct Shot: Decodable { var view: [[Double]]; var focus, fstop: Double }
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/Parity/cameras")
        let expected = try JSONDecoder().decode([String: [String: Shot]].self, from: Data(contentsOf: folder.appendingPathComponent("cameras.json")))
        XCTAssertEqual(expected.count, 5)
        let points: [SIMD3<Double>] = [[0, 0, 0], [1, 0.5, 0], [-1, 1, -0.5], [0.4, 1.5, 0.7]]
        for format in [ExchangeFormat.fbx, .abc] {
            let doc = try ExchangeRegistry.read(format, from: folder.appendingPathComponent("cameras.\(format.rawValue)")).snapshot
            let clip = try XCTUnwrap(doc.clips.values.first)
            for (name, frames) in expected {
                // Blender itself loses the sensor side of an upright fit in both formats, and Alembic has no flat cameras.
                if name == "Tall" || (name == "Flat" && format == .abc) { continue }
                let object = try XCTUnwrap(doc.objects.values.first { $0.kind.cameraData != nil && $0.name.hasPrefix(name) }, "\(format) \(name)"), data = try XCTUnwrap(object.kind.cameraData)
                for (key, shot) in frames {
                    let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, frame: clip.startFrame + (try XCTUnwrap(Int(key))) - 1)
                    let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: pose)
                    let optics = CameraOptics.evaluated(data.optics, of: object.id, pose: pose, worldMatrices: worlds)
                    var projection = data.projection
                    if case .perspective(let rest) = projection { projection = .perspective(focalLengthMM: pose.cameraFocalLengths[object.id] ?? rest) }
                    let matrix = CameraData(projection: projection, nearClip: data.nearClip, farClip: data.farClip, optics: optics).projectionMatrix(aspectRatio: 2.39)
                        * (try XCTUnwrap(worlds[object.id])).inverse
                    for (point, place) in zip(points, shot.view) {
                        let p = matrix * SIMD4(point, 1)
                        XCTAssertEqual(p.x / p.w / 2 + 0.5, place[0], accuracy: 2e-4, "\(format) \(name) at \(key)")
                        XCTAssertEqual(p.y / p.w / 2 + 0.5, place[1], accuracy: 2e-4, "\(format) \(name) at \(key)")
                    }
                    guard ["Wide", "Pull"].contains(name) else { continue }
                    XCTAssertEqual(try XCTUnwrap(optics.focus?.distance), shot.focus, accuracy: 2e-3, "\(format) \(name) at \(key)")
                    if format == .abc { XCTAssertEqual(try XCTUnwrap(optics.focus?.fStop), shot.fstop, accuracy: 1e-3) }
                }
            }
        }
    }

    func testUSDAndGLBKeepTheSqueeze() throws {
        let doc = try shot(animated: false), old = try view(doc, seconds: 0)
        let (text, _, _) = try USDExporter.exportUSDA(snapshot: doc)
        let (data, _) = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: Set(ExchangeLossCode.allCases)))
        for var back in [try USDImporter.importUSD(data: Data(text.utf8), name: "Back").snapshot, try GLBImporter.importGLB(data: data, name: "Back").snapshot] {
            (back.renderSettings.width, back.renderSettings.height) = (doc.renderSettings.width, doc.renderSettings.height)
            let new = try view(back, seconds: 0)
            XCTAssertEqual(new.optics.squeeze, 1.8, accuracy: 1e-5)
            assertSame(old.projection, new.projection, 1e-3, "lens")
        }
    }
}
