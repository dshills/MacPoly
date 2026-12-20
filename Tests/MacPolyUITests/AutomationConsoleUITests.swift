import XCTest

final class AutomationConsoleUITests: XCTestCase {
    @MainActor
    func testReviewApplyAndOneUndoGroup() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MACPOLY_ISOLATED_DEFAULTS"] = "1"
        app.launchArguments = ["-ApplePersistenceIgnoreState","YES"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        app.menuBars.menuBarItems["Edit"].click()
        app.menuItems["Automation Console…"].click()
        let apply = app.buttons["automation.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 5))
        XCTAssertFalse(apply.isEnabled)
        app.buttons["Insert Example"].click()
        app.buttons["Review"].click()
        let ready = expectation(for: NSPredicate(format:"enabled == YES"), evaluatedWith: apply)
        wait(for: [ready], timeout: 10)
        apply.click()
        XCTAssertTrue(apply.waitForNonExistence(timeout: 5))
        app.menuBars.menuBarItems["Edit"].click()
        app.menuItems["Undo Build panel"].click()
        app.menuBars.menuBarItems["Edit"].click()
        XCTAssertTrue(app.menuItems["Redo Build panel"].exists)
        app.menuItems["Redo Build panel"].click()
    }
}
