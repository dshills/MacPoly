import XCTest

/// Hides, corrects and repeats with real keys, menus and the controls on the canvas.
final class EverydayCommandsUITests: XCTestCase {
    @MainActor
    private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    @MainActor
    private func choose(_ item: String, in menu: String, _ app: XCUIApplication) {
        app.menuBars.menuBarItems[menu].click()
        let found = app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", item)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 3), item)
        found.click()
    }

    @MainActor
    func testANewUserHidesFindsAndCorrects() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        let canvas = element("macpoly.viewport.canvas", app)
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        let hidden = element("macpoly.viewport.hiddenPartsBadge", app)

        // By key, and back with a click on the note.
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        app.typeKey("h", modifierFlags: [])
        XCTAssertTrue(hidden.waitForExistence(timeout: 5))
        hidden.click()
        XCTAssertTrue(hidden.waitForNonExistence(timeout: 5))
        // By menu.
        choose("Hide Selected", in: "View", app)
        XCTAssertTrue(hidden.waitForExistence(timeout: 5))
        choose("Reveal Hidden", in: "View", app)
        XCTAssertTrue(hidden.waitForNonExistence(timeout: 5))

        // Move by typed numbers and correct the value on the card.
        app.typeKey("g", modifierFlags: [])
        app.typeKey("x", modifierFlags: [])
        app.typeText("2\r")
        let field = app.textFields["macpoly.adjust.moveX"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue((field.value as? String)?.hasPrefix("2") == true)
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("1\r")
        XCTAssertTrue((field.value as? String)?.hasPrefix("1") == true, "\(field.value ?? "")")

        // The keyboard is back on the canvas, so the same move can be repeated at once.
        app.typeKey(".", modifierFlags: [])
        choose("History", in: "Edit", app)
        XCTAssertTrue(element("macpoly.history.step.6", app).waitForExistence(timeout: 5))
        element("macpoly.history.step.0", app).click()
        app.typeKey(.escape, modifierFlags: [])
        app.menuBars.menuBarItems["Edit"].click()
        XCTAssertTrue(app.menuItems["Redo Hide Selected"].waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
    }
}
