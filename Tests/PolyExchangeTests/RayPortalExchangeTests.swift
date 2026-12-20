import PolyCore
import PolyExchange
import XCTest

final class RayPortalExchangeTests: XCTestCase {
    func testSurfaceProjectionRequiresConsent() throws {
        var doc = DocumentSnapshot.makeDefault()
        for id in doc.materials.keys {
            doc.materials[id]?.shaderGraph = RayPortal.graph()
        }
        for report in [preflightGLBExport(snapshot: doc),USDExporter.preflightUSDExport(snapshot: doc)] {
            XCTAssertTrue(report.requiredLossCodes.contains(.materials))
            XCTAssertTrue(report.losses.contains { $0.message.localizedCaseInsensitiveContains("portal") })
        }
        XCTAssertThrowsError(try exportGLB(snapshot: doc))
        XCTAssertThrowsError(try USDExporter.exportUSDZ(snapshot: doc))
    }
}
