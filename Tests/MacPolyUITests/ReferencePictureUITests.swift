import XCTest

final class ReferencePictureUITests: XCTestCase {
    /// The File menu and the Add panel both offer pictures, and an empty scene shows no picture list.
    @MainActor
    func testPicturesAreOfferedInTheMenuAndTheAddPanel() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        XCTAssertFalse(app.descendants(matching: .any)["macpoly.reference.list"].exists)
        app.menuBars.menuBarItems["File"].click()
        let command = app.menuItems["Add Reference Pictures…"]
        XCTAssertTrue(command.waitForExistence(timeout: 5))
        XCTAssertTrue(command.isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        app.buttons["Add"].firstMatch.click()
        let shape = app.popovers.buttons["Cube"].firstMatch
        XCTAssertTrue(shape.waitForExistence(timeout: 5))
        for _ in 0..<8 where !app.buttons["Reference Picture"].exists { app.popovers.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).scroll(byDeltaX: 0, deltaY: -160) }
        XCTAssertTrue(app.buttons["Reference Picture"].waitForExistence(timeout: 5))
    }
}
