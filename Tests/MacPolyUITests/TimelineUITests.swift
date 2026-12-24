import XCTest

/// Real mouse drags in the timeline. These need the screen, so they run only when nobody uses the Mac.
final class TimelineUITests: XCTestCase {
    private struct Setup { let app: XCUIApplication; let window: XCUIElement }

    /// The default cube with a key at frame 0 and one at frame 24.
    @MainActor private func animatedCube() throws -> Setup {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 12))
        let cube = app.descendants(matching: .any).matching(identifier: "macpoly.sceneTree.object.Cube").firstMatch
        XCTAssertTrue(cube.waitForExistence(timeout: 5))
        cube.click()
        let stage = window.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'workspace.animate' OR identifier == 'macpoly.workspace.animate' OR label == 'Animate'")).firstMatch
        XCTAssertTrue(stage.waitForExistence(timeout: 5))
        stage.click()
        let add = element("macpoly.timeline.insertKey", app)
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        go(to: 24, app)
        add.click()
        return Setup(app: app, window: window)
    }

    @MainActor private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor private func go(to frame: Int, _ app: XCUIApplication) {
        let field = app.textFields["macpoly.timeline.currentFrameField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("\(frame)\r")
    }

    @MainActor private func tab(_ name: String, _ app: XCUIApplication) {
        // Each of the three buttons carries the identifier of the whole control.
        let button = app.buttons.matching(NSPredicate(format: "identifier == 'macpoly.timeline.viewModePicker' AND label == %@", name)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the \(name) tab")
        button.click()
    }

    @MainActor private func part(_ words: String..., app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSCompoundPredicate(andPredicateWithSubpredicates: words.map { NSPredicate(format: "label CONTAINS %@", $0) })).firstMatch
    }

    @MainActor private func count(_ words: String..., app: XCUIApplication) -> Int {
        app.descendants(matching: .any).matching(NSCompoundPredicate(andPredicateWithSubpredicates: words.map { NSPredicate(format: "label CONTAINS %@", $0) })).count
    }

    @MainActor private func drag(_ item: XCUIElement, x: CGFloat, y: CGFloat = 0, from edge: CGVector = CGVector(dx: 0.5, dy: 0.5)) {
        let start = item.coordinate(withNormalizedOffset: edge)
        start.click(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: x, dy: y)))
    }

    @MainActor func testDraggingAKeyMovesItAndUndoBringsItBack() throws {
        let app = try animatedCube().app
        defer { app.terminate() }
        let key = part("Cube, Position", "frame 24", app: app)
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        drag(key, x: 90)
        XCTAssertTrue(key.waitForNonExistence(timeout: 5), "the key left frame 24")
        XCTAssertEqual(count("Cube, Position, frame", app: app), 2, "it is somewhere else now")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(key.waitForExistence(timeout: 5), "one undo brings it back")
    }

    @MainActor func testPlayKeepsGoingAfterAFrameNumberWasTyped() throws {
        let app = try animatedCube().app
        defer { app.terminate() }
        let play = element("macpoly.timeline.playPause", app)
        go(to: 3, app)
        play.click()
        sleep(1)
        XCTAssertEqual(play.label, "Pause animation", "it still plays")
        play.click()
        // The same with a number that Return did not confirm.
        let field = app.textFields["macpoly.timeline.currentFrameField"].firstMatch
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("5")
        play.click()
        sleep(1)
        XCTAssertEqual(play.label, "Pause animation", "it still plays")
    }

    @MainActor func testDraggingAHandleBendsTheCurve() throws {
        let app = try animatedCube().app
        defer { app.terminate() }
        tab("Curves", app)
        let point = part("Cube, Position X", "frame 0", app: app)
        XCTAssertTrue(point.waitForExistence(timeout: 5), "the point at frame 0")
        point.click()
        let easing = element("macpoly.timeline.easing", app)
        XCTAssertTrue(easing.wait(for: \.isEnabled, toEqual: true, timeout: 5), "clicking the point selects it")
        easing.click()
        let smooth = app.buttons["Smooth"].firstMatch
        XCTAssertTrue(smooth.waitForExistence(timeout: 5), "the Easing popover")
        smooth.click()
        let handle = part("Cube, Position X", "frame 0", "right handle", app: app)
        XCTAssertTrue(handle.waitForExistence(timeout: 5), "Smooth gives the point handles")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(smooth.waitForNonExistence(timeout: 5), "Escape closes the popover")
        XCTAssertTrue(handle.exists && easing.isEnabled, "Escape closes only the popover and keeps the point selected")
        let before = handle.frame
        drag(handle, x: 30, y: -40)
        XCTAssertNotEqual(handle.frame.midY, before.midY, accuracy: 5, "the handle follows the pointer")
    }

    @MainActor func testDraggingAStripMovesIt() throws {
        let app = try animatedCube().app
        defer { app.terminate() }
        go(to: 0, app)
        tab("Strips", app)
        let add = element("macpoly.strips.add", app)
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        // The menu does not show up among the elements of the app, so the keyboard picks its first entry: the animation's own keys.
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        let strip = part("frame 0 to", app: app)
        XCTAssertTrue(strip.waitForExistence(timeout: 5), "the animation's own keys as a strip")
        drag(strip, x: 120)
        XCTAssertTrue(strip.waitForNonExistence(timeout: 5), "the strip starts later")
        XCTAssertEqual(count(", frame ", " to ", app: app), 1, "it is somewhere else now")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
    }

    @MainActor func testDraggingAMarkerMovesIt() throws {
        let app = try animatedCube().app
        defer { app.terminate() }
        go(to: 12, app)
        element("macpoly.markers.add", app).click()
        let marker = part("Marker", "frame 12", app: app)
        XCTAssertTrue(marker.waitForExistence(timeout: 5))
        drag(marker, x: 100, from: CGVector(dx: 0.1, dy: 0.5))
        XCTAssertTrue(marker.waitForNonExistence(timeout: 5), "the marker left frame 12")
        XCTAssertTrue(part("Marker ", ", frame ", app: app).exists, "it is somewhere else now")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(marker.waitForExistence(timeout: 5))
    }
}
