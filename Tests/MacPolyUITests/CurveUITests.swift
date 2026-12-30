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
        let entry = app.menuBars.menuBarItems["Add"].menuItems["Bézier Circle"].firstMatch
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

    // MARK: - Real mouse drags on the canvas

    /// Three points drawn by clicking, the last one pulled to give it a handle. Edit mode shows them.
    @MainActor
    private func drawnCurve(_ app: XCUIApplication) throws -> (middle: XCUICoordinate, spots: [CGVector]) {
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 12))
        choose("Curve", "Draw Curve", in: app)
        XCTAssertTrue(element("macpoly.curve.draw.finish", in: app).waitForExistence(timeout: 5), "Drawing must show its controls.")
        let canvas = ["macpoly.viewport.canvas", "macpoly.viewport"].map { element($0, in: app) }.first { $0.exists }
        let middle = try XCTUnwrap(canvas, "No canvas").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let spots = [CGVector(dx: -170, dy: 100), CGVector(dx: 0, dy: 60), CGVector(dx: 150, dy: 110)]
        middle.withOffset(spots[0]).click()
        middle.withOffset(spots[1]).click()
        drag(middle, from: spots[2], by: CGVector(dx: 60, dy: 0))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertEqual(undoTitle(app), "Undo Draw Curve")
        XCTAssertTrue(says(app, "3 points"), "Every click must place a point.")
        XCTAssertTrue(element("macpoly.curve.hud.done", in: app).waitForExistence(timeout: 5), "A curve drawn point by point must open with its points.")
        return (middle, spots)
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    private func choose(_ menu: String, _ item: String, in app: XCUIApplication) {
        let bar = app.menuBars.menuBarItems[menu]
        bar.click()
        // "Draw Curve" also stands in the Add menu, so look only inside the menu that is open.
        let entry = bar.menuItems[item].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 4), "\(menu) must offer \(item).")
        entry.click()
    }

    @MainActor
    private func drag(_ middle: XCUICoordinate, from start: CGVector, by way: CGVector) {
        let end = CGVector(dx: start.dx + way.dx, dy: start.dy + way.dy)
        // press(forDuration:thenDragTo:) does not reach a Mac app as a mouse drag.
        middle.withOffset(start).click(forDuration: 0.15, thenDragTo: middle.withOffset(end))
    }

    @MainActor
    private func says(_ app: XCUIApplication, _ words: String) -> Bool {
        let summary = element("macpoly.curve.summary", in: app)
        return summary.waitForExistence(timeout: 5) && "\(summary.label) \(summary.value ?? "")".contains(words)
    }

    /// The Edit menu names the last step, so it shows which drag was stored.
    @MainActor
    private func undoTitle(_ app: XCUIApplication) -> String {
        app.menuBars.menuBarItems["Edit"].click()
        let entry = app.menuBars.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Undo'")).firstMatch
        let title = entry.waitForExistence(timeout: 4) ? entry.title : ""
        app.typeKey(.escape, modifierFlags: [])
        return title
    }

    @MainActor
    func testMouseDrawsMovesPointsAndHandlesAndChangesTheRadius() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        defer { app.terminate() }
        let (middle, spots) = try drawnCurve(app)
        app.buttons["Select"].firstMatch.click()
        middle.withOffset(spots[1]).click()

        // The ring around a thin tube is 30 points wide. Down to the right it is clear of the path.
        drag(middle, from: CGVector(dx: spots[1].dx + 21, dy: spots[1].dy + 21), by: CGVector(dx: 30, dy: 30))
        XCTAssertEqual(undoTitle(app), "Undo Change Point Radius")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(undoTitle(app), "Undo Draw Curve", "A drag of the ring must be one step.")

        drag(middle, from: spots[1], by: CGVector(dx: 0, dy: -50))
        XCTAssertEqual(undoTitle(app), "Undo Move Curve Points")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(undoTitle(app), "Undo Draw Curve", "A drag of a point must be one step.")

        // The handle ends where the pointer let go while drawing.
        middle.withOffset(spots[2]).click()
        drag(middle, from: CGVector(dx: spots[2].dx + 60, dy: spots[2].dy), by: CGVector(dx: 0, dy: -50))
        XCTAssertEqual(undoTitle(app), "Undo Move Curve Points")
        XCTAssertTrue(says(app, "3 points"))
    }

    @MainActor
    func testMouseDrawsFreehand() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        choose("Curve", "Draw Curve", in: app)
        let freehand = element("macpoly.curve.draw.freehand", in: app)
        XCTAssertTrue(freehand.waitForExistence(timeout: 5))
        freehand.click()
        let canvas = ["macpoly.viewport.canvas", "macpoly.viewport"].map { element($0, in: app) }.first { $0.exists }
        let middle = try XCTUnwrap(canvas, "No canvas").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        drag(middle, from: CGVector(dx: -150, dy: 120), by: CGVector(dx: 300, dy: -30))
        XCTAssertEqual(undoTitle(app), "Undo Draw Curve", "Letting go must store the line.")
        element("macpoly.curve.draw.done", in: app).click()
        XCTAssertTrue(freehand.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testMouseMovesALatticePoint() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        let cube = element("macpoly.sceneTree.object.Cube", in: app)
        XCTAssertTrue(cube.waitForExistence(timeout: 5))
        cube.click()
        choose("View", "Front (+Z)", in: app)
        choose("View", "Frame Selection (F)", in: app)
        let add = element("macpoly.inspector.addModifier", in: app)
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        // The lattice is the Cage tile in the searchable modifier popover.
        let search = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Search, for example round'")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.click()
        app.typeText("lattice")
        let cage = element("macpoly.inspector.addModifier.lattice", in: app)
        XCTAssertTrue(cage.waitForExistence(timeout: 5))
        cage.click()
        let edit = element("macpoly.inspector.lattice.editPoints", in: app)
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.click()
        app.buttons["Select"].firstMatch.click()
        let canvas = ["macpoly.viewport.canvas", "macpoly.viewport"].map { element($0, in: app) }.first { $0.exists }
        let middle = try XCTUnwrap(canvas, "No canvas").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // Seen from the front, a corner lies on the diagonal. How far out depends on the window, so press along it.
        // A press beside the corner only draws a selection box.
        for step in stride(from: 40.0, through: 320, by: 9) {
            drag(middle, from: CGVector(dx: step, dy: step), by: CGVector(dx: 24, dy: -6))
        }
        XCTAssertEqual(undoTitle(app), "Undo Move Lattice Points", "Dragging a corner must move it.")
        // A lattice is edited in Object mode, where R otherwise selects the scale gizmo.
        app.typeKey("a", modifierFlags: .command)
        app.typeKey("r", modifierFlags: [])
        app.typeKey("3", modifierFlags: [])
        app.typeKey("0", modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        XCTAssertEqual(undoTitle(app), "Undo Rotate Lattice Points")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(undoTitle(app), "Undo Move Lattice Points")
    }
}
