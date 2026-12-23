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

    func testBlendFilesStillSaveWithALens() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).blend")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try BlendSave.write(snapshot: scene(lens), to: url, acceptLosses: true)
        XCTAssertGreaterThan(try Data(contentsOf: url).count, 1000)
    }
}
