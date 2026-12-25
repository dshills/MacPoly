import PolyCore
import PolyExchange
import PolyStorage
import XCTest

final class TintDepthExchangeTests: XCTestCase {
    private func scene(_ depth: Double) throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeDefault()
        for id in doc.materials.keys {
            doc.materials[id]?.baseColorFactor = [0.86, 0.4, 0.03, 1]
            (doc.materials[id]!.transmissionFactor, doc.materials[id]!.ior, doc.materials[id]!.tintDepth) = (0.92, 1.49, depth)
        }
        return doc
    }

    func testDepthSurvivesSavingAndOnlyItNeedsTheNewReader() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let doc = try scene(0.05), plain = try scene(0)
        let features = try PackageWriter().write(snapshot: doc, to: root.appending(path: "Honey.macpoly")).manifest.requiredFeatures
        XCTAssertTrue(features.contains("tint-depth.v1"))
        let back = try PackageReader().read(at: root.appending(path: "Honey.macpoly")).snapshot
        XCTAssertEqual(back.materials, doc.materials)
        XCTAssertEqual(back.semanticHash(), doc.semanticHash())
        XCTAssertNotEqual(plain.semanticHash(), doc.semanticHash())
        XCTAssertFalse(try PackageWriter().write(snapshot: plain, to: root.appending(path: "Plain.macpoly")).manifest.requiredFeatures.contains("tint-depth.v1"))
    }

    func testDepthTravelsThroughGLB() throws {
        for depth in [0.05, 0] {
            let doc = try scene(depth), report = GLBExporter.preflightGLBExport(snapshot: doc)
            let data = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: report.requiredLossCodes)).data
            XCTAssertEqual(String(decoding: data, as: UTF8.self).contains("KHR_materials_volume"), depth > 0)
            let back = try XCTUnwrap(GLBImporter.importGLB(data: data).snapshot.materials.values.first { $0.transmissionFactor > 0 })
            XCTAssertEqual(back.tintDepth, depth, accuracy: 1e-9)
            for i in 0..<4 { XCTAssertEqual(back.baseColorFactor[i], [0.86, 0.4, 0.03, 1][i], accuracy: 1e-6) }
        }
    }
}
