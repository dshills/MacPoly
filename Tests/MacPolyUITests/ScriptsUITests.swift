import XCTest

/// The answers and buttons of the Scripts window, with a real script.
final class ScriptsUITests: XCTestCase {
    @MainActor
    private func open(safeMode: Bool = false) -> (XCUIApplication, XCUIElement) {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        if safeMode { app.launchEnvironment["MACPOLY_SAFE_MODE"] = "1" }
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        app.menuBars.menuBarItems["Edit"].click()
        app.menuBars.menuItems["Scripts…"].click()
        // A floating panel, which is not among the windows.
        let window = app.descendants(matching: .any).matching(NSPredicate(format: "title == %@", "Scripts")).firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        return (app, window)
    }

    /// Keep the system clipboard untouched. Use short statements without auto-indented blocks.
    @MainActor
    private func write(_ text: String, _ app: XCUIApplication, _ window: XCUIElement) {
        window.textViews.firstMatch.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(text)
        XCTAssertEqual(window.textViews.firstMatch.value as? String, text)
    }

    @MainActor
    private func result(_ window: XCUIElement, _ words: String, line: UInt = #line) {
        let text = window.staticTexts.containing(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", words, words)).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 20), words, line: line)
    }

    @MainActor
    func testAllowRefuseAndStop() throws {
        let (app, window) = open()
        defer { app.terminate() }
        let run = window.buttons["scripts.run"]
        write("import macpoly, time\nwith macpoly.script('Ball', needs=['document.edit']) as scene: scene.add('Ball', 'sphere')", app, window)
        XCTAssertTrue(run.isEnabled)
        app.typeKey("r", modifierFlags: .command)
        XCTAssertTrue(window.buttons["scripts.allow"].waitForExistence(timeout: 20))
        XCTAssertFalse(run.isEnabled, "The question comes first.")
        window.buttons["Don’t Allow"].click()
        result(window, "The script was not run")
        XCTAssertFalse(app.staticTexts["Ball"].exists)

        XCTAssertTrue(run.isEnabled)
        app.typeKey("r", modifierFlags: .command)
        XCTAssertTrue(window.buttons["scripts.allow"].waitForExistence(timeout: 20))
        window.buttons["scripts.allow"].click()
        result(window, "Added 1 object")
        // The keyboard is out of the text, so this is about the ball.
        app.typeKey("z", modifierFlags: .command)
        result(window, "Undone")
        XCTAssertFalse(window.buttons["Undo"].exists)
        XCTAssertTrue((window.textViews.firstMatch.value as? String)?.contains("'Ball'") == true)
        app.typeKey("z", modifierFlags: [.command, .shift])
        result(window, "Added 1 object")
        window.buttons["Undo"].click()
        result(window, "Undone")

        write("import time\nprint('waiting')\ntime.sleep(300)\n", app, window)
        XCTAssertTrue(run.isEnabled)
        app.typeKey("r", modifierFlags: .command)
        let stop = window.buttons["scripts.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        stop.click()
        result(window, "Stopped")
        XCTAssertTrue(run.waitForExistence(timeout: 5))
    }

    @MainActor
    func testEditedScriptIsKeptUntilThePersonDecides() throws {
        let (app, window) = open()
        defer { app.terminate() }
        write("print('mine')\n", app, window)
        let file = window.descendants(matching: .any)["scripts.file"].firstMatch
        file.click()
        app.menuItems["Go Script"].firstMatch.click()
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.click()
        XCTAssertTrue((window.textViews.firstMatch.value as? String)?.contains("mine") == true)
        file.click()
        app.menuItems["Go Script"].firstMatch.click()
        let drop = app.buttons["Don’t Save"].firstMatch
        XCTAssertTrue(drop.waitForExistence(timeout: 5))
        drop.click()
        XCTAssertTrue((window.textViews.firstMatch.value as? String)?.contains("package main") == true)
    }

    @MainActor
    func testTheWindowComesBackWhereThePersonPutIt() throws {
        let (app, window) = open()
        defer { app.terminate() }
        let position = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Position'")).firstMatch
        if position.exists { XCTAssertFalse(window.frame.intersects(position.frame), "The Position fields stay free.") }
        let first = window.frame, title = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: first.width / 2, dy: 10))
        title.click(forDuration: 0.2, thenDragTo: title.withOffset(CGVector(dx: 120, dy: -40)))
        let moved = window.frame
        XCTAssertGreaterThan(abs(moved.minX - first.minX), 60)
        window.buttons[XCUIIdentifierCloseWindow].click()
        XCTAssertTrue(window.waitForNonExistence(timeout: 5))
        app.menuBars.menuBarItems["Edit"].click()
        app.menuBars.menuItems["Scripts…"].click()
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        XCTAssertEqual(window.frame.minX, moved.minX, accuracy: 2)
        XCTAssertEqual(window.frame.minY, moved.minY, accuracy: 2)
    }

    @MainActor
    func testSafeModeStopsScripts() throws {
        // The switch itself is saved for every MacPoly on this Mac, so a test must not touch it.
        let (app, window) = open(safeMode: true)
        defer { app.terminate() }
        window.buttons["scripts.run"].click()
        result(window, "Safe mode is on")
        XCTAssertFalse(window.buttons["scripts.allow"].exists)
    }
}
