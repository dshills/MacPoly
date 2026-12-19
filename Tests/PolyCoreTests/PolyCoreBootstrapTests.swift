import XCTest
import PolyCore
final class PolyCoreBootstrapTests: XCTestCase {
    func testVersion() { XCTAssertEqual(PolyCoreModule.version, "1.0.0") }
}
