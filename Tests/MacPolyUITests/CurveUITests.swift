import XCTest

final class CurveUITests: XCTestCase {
    /// A curve from the Add menu opens with its own sections, and a profile is one click and one undo.
    @MainActor
    func testCurveInspectorChangesTheProfile() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        app.menuBars.menuBarItems["Add"].click()
        let entry = app.menuBars.menuItems["Bézier Circle"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 4))
        entry.click()
        XCTAssertTrue(app.descendants(matching: .any)["macpoly.inspector.curve"].firstMatch.waitForExistence(timeout: 5))
        let star = app.buttons["macpoly.curve.profile.star"].firstMatch
        XCTAssertTrue(star.waitForExistence(timeout: 5))
        star.click()
        XCTAssertTrue(app.descendants(matching: .any)["macpoly.curve.pad"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(star.isSelected)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(app.buttons["macpoly.curve.profile.round"].firstMatch.isSelected)
    }

    /// A command that cannot run says what to select first.
    @MainActor
    func testJoinWithoutCurvesExplainsItself() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        app.typeKey("p", modifierFlags: [.command, .shift])
        let search = app.textFields["macpoly.commandPalette.searchField"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.typeText("Join Curves\r")
        let message = app.descendants(matching: .any)["macpoly.status.message"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue("\(message.label) \(message.value ?? "")".contains("Select two curves"))
    }
}
