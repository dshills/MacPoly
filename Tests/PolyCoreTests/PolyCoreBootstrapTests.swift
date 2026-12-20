import XCTest
import PolyCore
final class PolyCoreBootstrapTests: XCTestCase {
    func testVersion() {
        let parts = PolyCoreModule.version.split(separator: ".")
        XCTAssertEqual(parts.count, 3)
        XCTAssertTrue(parts.allSatisfy { UInt($0) != nil })
        XCTAssertNotNil(UInt(PolyCoreModule.build))
    }
}
