import XCTest

/// Drags rows of the scene list with the pointer and changes a value of several objects.
final class EditManyUITests: XCTestCase {
    @MainActor
    private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    @MainActor
    func testRowsAreDraggedAndValuesShared() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        let canvas = element("macpoly.viewport.canvas", app)
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'macpoly.sceneTree.object.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(rows.count, 1)
        let first = rows.element(boundBy: 0), last = rows.element(boundBy: rows.count - 1), name = last.identifier

        // To the top of the list.
        last.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
            .click(forDuration: 0.4, thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.05)))
        let onTop = NSPredicate { _, _ in MainActor.assumeIsolated { rows.element(boundBy: 0).identifier == name } }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: onTop, object: nil)], timeout: 5), .completed)
        app.typeKey("z", modifierFlags: .command)

        // Into a new collection, whose name is open for typing.
        rows.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
            .click(forDuration: 0.4, thenDragTo: element("macpoly.sceneTree.addCollection", app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        let made = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'macpoly.sceneTree.collection.'"))
        XCTAssertTrue(made.element(boundBy: 1).waitForExistence(timeout: 5))
        app.typeText("Props\r")
        XCTAssertTrue(element("macpoly.sceneTree.collection.Props", app).waitForExistence(timeout: 5))

        // Everything moves to the same height.
        canvas.click()
        app.typeKey("a", modifierFlags: [])
        XCTAssertTrue(element("macpoly.inspector.shareEdits", app).waitForExistence(timeout: 5))
        let height = element("macpoly.inspector.shared.position.Y", app)
        XCTAssertTrue(height.waitForExistence(timeout: 5))
        height.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("3\r")
        XCTAssertTrue((height.value as? String)?.hasPrefix("3") == true, "\(height.value ?? "")")
    }

    /// A name is kept when the person goes on somewhere else, and later keys do not land in it.
    @MainActor
    func testRenamingEndsWhenTheKeyboardGoesElsewhere() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        let canvas = element("macpoly.viewport.canvas", app)
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'macpoly.sceneTree.object.'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.rightClick()
        app.menuItems["Rename"].firstMatch.click()
        let field = element("macpoly.sceneTree.rename", app)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.typeKey("a", modifierFlags: .command)
        app.typeText("Tidy")
        canvas.click()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Tidy"].firstMatch.waitForExistence(timeout: 5))
    }
}
