import XCTest
import PolyCore
@testable import PolyExchange

final class SculptToolsExchangeTests: XCTestCase {
    func testFaceSetsAreNamedAsALossAndHiddenFacesAreWritten() throws {
        var doc = DocumentSnapshot.makeDefault()
        let mesh = try XCTUnwrap(doc.meshes.values.first)
        func names(_ format: ExchangeFormat) -> Bool {
            ExchangeRegistry.preflight(format, snapshot: doc).losses.contains { ($0.affectedEntities + [$0.message]).contains { $0.localizedCaseInsensitiveContains("face sets") } }
        }
        for format in [ExchangeFormat.glb, .fbx, .usda, .obj] { XCTAssertFalse(names(format), format.rawValue) }
        doc.meshes[mesh.meshID] = try mesh.settingFaceSetValues((0..<mesh.faceCount).map { $0 == 0 ? 1 << 8 | 1 << 24 : 1 << 8 })
        for format in [ExchangeFormat.glb, .fbx, .usda, .obj] { XCTAssertTrue(names(format), format.rawValue) }
        XCTAssertTrue(BlendSave.preflight(snapshot: doc).losses.contains { $0.contains("face sets") })
        let glb = ExchangeRegistry.preflight(.glb, snapshot: doc)
        let back = try GLBImporter.importGLB(data: GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: glb.requiredLossCodes)).data).snapshot
        let triangles = mesh.cornerCount - 2 * mesh.faceCount
        XCTAssertEqual(back.meshes.values.map(\.faceCount).max(), triangles)
    }
}
