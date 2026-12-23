import XCTest

final class PhysicsCanvasUITests: XCTestCase {
    /// Physics shapes, joints and pins are on at first and have one switch in View Options.
    @MainActor
    func testPhysicsHasASwitchInViewOptions() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        app.buttons["View Options"].firstMatch.click()
        let toggle = app.descendants(matching: .any)["macpoly.viewOptions.physics"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? Int, 1)
        toggle.click()
        XCTAssertEqual(toggle.value as? Int, 0)
        toggle.click()
        XCTAssertEqual(toggle.value as? Int, 1)
    }
}
