import PolyCore
import PolyEvaluation
@testable import PolyExchange
import XCTest

final class CameraLensExchangeTests: XCTestCase {
    private let lens = CameraOptics(sensorWidthMM: 23.6, sensorHeightMM: 15.7, fit: .vertical, shiftX: 0.1, shiftY: -0.2,
                                    focus: CameraFocus(distance: 3.25, fStop: 2))

    private func scene(_ optics: CameraOptics) throws -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.cameraData != nil }?.id)
        scene.objects[id]?.kind = .camera(CameraData(projection: .perspective(focalLengthMM: 35), optics: optics))
        return scene
    }

    private func check(_ back: DocumentSnapshot, _ source: DocumentSnapshot) throws {
        let camera = try XCTUnwrap(back.objects.values.compactMap(\.kind.cameraData).first)
        guard case .perspective(let focal) = camera.projection else { return XCTFail("No lens") }
        XCTAssertEqual(focal, 35, accuracy: 1e-3)
        XCTAssertEqual(camera.optics.fit, lens.fit)
        XCTAssertEqual(camera.optics.sensorWidthMM, lens.sensorWidthMM, accuracy: 1e-4)
        XCTAssertEqual(camera.optics.sensorHeightMM, lens.sensorHeightMM, accuracy: 1e-4)
        XCTAssertEqual(camera.optics.shiftX, lens.shiftX, accuracy: 1e-4)
        XCTAssertEqual(camera.optics.shiftY, lens.shiftY, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(camera.optics.focus?.distance), 3.25, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(camera.optics.focus?.fStop), 2, accuracy: 1e-4)
        let aspect = source.renderSettings.aspectRatio
        let old = try XCTUnwrap(source.objects.values.compactMap(\.kind.cameraData).first).projectionMatrix(aspectRatio: aspect)
        let new = camera.projectionMatrix(aspectRatio: aspect)
        for i in 0..<4 { XCTAssertLessThan((old[i] - new[i]).max().magnitude + (old[i] - new[i]).min().magnitude, 1e-3) }
    }

    func testGLBKeepsTheLensAndNamesWhatOtherAppsIgnore() throws {
        let source = try scene(lens)
        let (data, report) = try GLBExporter.exportGLB(snapshot: source, options: .init(approvedLosses: Set(ExchangeLossCode.allCases)))
        XCTAssertTrue(report.losses.contains { $0.code == .optics && $0.message.contains("depth of field") })
        try check(GLBImporter.importGLB(data: data, name: "Back").snapshot, source)
        let plain = GLBExporter.preflightGLBExport(snapshot: try scene(.standard))
        XCTAssertFalse(plain.losses.contains { $0.message.contains("depth of field") })
    }

    func testUSDKeepsTheLensInStandardFields() throws {
        let source = try scene(lens)
        let (text, _, _) = try USDExporter.exportUSDA(snapshot: source)
        XCTAssertTrue(text.contains("float fStop = 2"))
        XCTAssertTrue(text.contains("horizontalApertureOffset"))
        try check(USDImporter.importUSD(data: Data(text.utf8), name: "Back").snapshot, source)
        let (plain, _, _) = try USDExporter.exportUSDA(snapshot: scene(.standard))
        XCTAssertTrue(plain.contains("float horizontalAperture = 36\n"))
        XCTAssertFalse(plain.contains("fStop") || plain.contains("ApertureOffset") || plain.contains("macpoly:"))
    }

    /// A zoom belongs to the camera's own sensor, at rest and in every key.
    func testAnimatedUSDZoomUsesTheCamerasOwnSensor() throws {
        let text = """
        #usda 1.0
        (
            endTimeCode = 24
            startTimeCode = 0
            timeCodesPerSecond = 24
        )
        def Camera "Lens"
        {
            float focalLength = 20
            float focalLength.timeSamples = { 0: 20, 24: 40 }
            float horizontalAperture = 24
            float verticalAperture = 16
        }
        """
        let doc = try USDImporter.importUSD(data: Data(text.utf8), name: "Zoom").snapshot
        let lens = try XCTUnwrap(doc.objects.values.first { $0.kind.cameraData != nil })
        XCTAssertEqual(lens.kind.cameraData?.optics.sensorWidthMM, 24)
        for (seconds, focal) in [(0.0, 20.0), (0.5, 30), (1, 40)] {
            let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: doc.renderSettings.activeClipID, tick: TimeClock.secondsToTicks(seconds))
            XCTAssertEqual(try XCTUnwrap(pose.cameraFocalLengths[lens.id]), focal, accuracy: 1e-3)
        }
    }

    func testAlembicKeepsTheViewAndNamesTheFocus() throws {
        let source = try scene(lens), folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let report = ExchangeRegistry.preflight(.abc, snapshot: source), url = folder.appendingPathComponent("Lens.abc")
        XCTAssertTrue(report.losses.contains { $0.code == .optics && $0.message.contains("depth of field") })
        XCTAssertFalse(ExchangeRegistry.preflight(.abc, snapshot: try scene(.standard)).losses.contains { $0.message.contains("depth of field") })
        try ExchangeRegistry.write(.abc, snapshot: source, to: url, approved: report.requiredLossCodes)
        let back = try ExchangeRegistry.read(.abc, from: url).snapshot, aspect = source.renderSettings.aspectRatio
        let old = try XCTUnwrap(source.objects.values.compactMap(\.kind.cameraData).first).projectionMatrix(aspectRatio: aspect)
        let new = try XCTUnwrap(back.objects.values.compactMap(\.kind.cameraData).first).projectionMatrix(aspectRatio: aspect)
        for i in 0..<4 { for j in 0..<4 { XCTAssertEqual(old[i][j], new[i][j], accuracy: 1e-3) } }
    }

    func testBlendFilesStillSaveWithALens() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).blend")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try BlendSave.write(snapshot: scene(lens), to: url, acceptLosses: true)
        XCTAssertGreaterThan(try Data(contentsOf: url).count, 1000)
    }
}
