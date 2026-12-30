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
        app.typeKey("a", modifierFlags: .command)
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
        let field = app.textFields["macpoly.sceneTree.rename"].firstMatch
        func row(_ name: String) -> XCUIElement {
            element("macpoly.sceneTree.object.\(name)", app)
        }
        func begin(_ name: String, _ draft: String) {
            XCTAssertTrue(row(name).waitForExistence(timeout: 5))
            row(name).rightClick()
            app.menuItems["Rename"].firstMatch.click()
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            app.typeKey("a", modifierFlags: .command)
            app.typeText(draft)
            XCTAssertEqual(field.value as? String, draft)
        }
        func expectName(_ name: String) {
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))
            XCTAssertTrue(row(name).waitForExistence(timeout: 5), name)
        }

        begin("Cube", "Discard")
        app.typeKey(.escape, modifierFlags: [])
        expectName("Cube")
        begin("Cube", "Tidy")
        app.typeKey(.return, modifierFlags: [])
        expectName("Tidy")
        begin("Tidy", "Hero")
        canvas.click()
        expectName("Hero")

        // Once the field closes, Undo belongs to the document, one step per rename.
        app.typeKey("z", modifierFlags: .command)
        expectName("Tidy")
        app.typeKey("z", modifierFlags: .command)
        expectName("Cube")
    }

    /// Shift and Command add a row to the selection and take it away again, wherever the row is clicked.
    @MainActor
    func testClicksWithKeysAddAndRemove() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'macpoly.sceneTree.object.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15))
        XCTAssertGreaterThan(rows.count, 1)
        let first = rows.element(boundBy: 0), second = rows.element(boundBy: 1)
        func wait(_ row: XCUIElement, _ value: String, _ note: String) {
            let shown = NSPredicate { _, _ in MainActor.assumeIsolated { row.value as? String == value } }
            XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: shown, object: nil)], timeout: 5), .completed, note)
        }
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).click()
        wait(first, "Selected", "a plain click")
        // From the very start of the row.
        for left in [4.0, 12, 20] {
            for row in [second, first] {
                row.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: left, dy: 0)).click()
                wait(row, "Selected", "a plain click \(left) points from the edge")
            }
        }
        for (key, keys) in [("Shift", XCUIElement.KeyModifierFlags.shift), ("Command", .command)] {
            for place in [0.03, 0.2, 0.4, 0.6] {
                for value in ["Selected", "Not selected"] {
                    XCUIElement.perform(withKeyModifiers: keys) { second.coordinate(withNormalizedOffset: CGVector(dx: place, dy: 0.5)).click() }
                    wait(second, value, "\(key) at \(place)")
                    wait(first, "Selected", "\(key) at \(place) leaves the first row")
                }
            }
        }
    }

    /// A row follows the pointer after a short or a long press, whether the hand is slow or quick.
    @MainActor
    func testWhenADragStarts() throws {
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        let canvas = element("macpoly.viewport.canvas", app)
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'macpoly.sceneTree.object.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        func order() -> [String] { rows.allElementsBoundByIndex.map(\.identifier) }
        func becomes(_ wanted: [String]) -> Bool {
            let end = Date().addingTimeInterval(3)
            while order() != wanted { if Date() > end { return false }; RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
            return true
        }
        let before = order()
        XCTAssertGreaterThan(before.count, 1)
        let lastOnTop = [before[before.count - 1]] + before.dropLast()

        for press in [0.05, 0.15, 0.4] {
            for speed in [120.0, 250, 600] {
                for attempt in 1...3 {
                    canvas.hover()
                    let from = rows.element(boundBy: before.count - 1).coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
                    from.hover()
                    from.click(forDuration: press, thenDragTo: rows.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.05)),
                               withVelocity: XCUIGestureVelocity(speed), thenHoldForDuration: 0.6)
                    let way = "press \(press) s, speed \(Int(speed)), attempt \(attempt)"
                    guard becomes(lastOnTop) else { XCTFail("The drag did nothing: \(way)"); continue }
                    canvas.hover()
                    app.typeKey("z", modifierFlags: .command)
                    XCTAssertTrue(becomes(before), "Undo did not put the row back: \(way)")
                }
            }
        }
    }
}
