import XCTest

/// The answers and buttons of the Scripts window, with a real script.
final class ScriptsUITests: XCTestCase {
    @MainActor
    private func open() -> (XCUIApplication, XCUIElement) {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        app.menuBars.menuBarItems["Edit"].click()
        app.menuBars.menuItems["Scripts…"].click()
        // A floating panel, which is not among the windows.
        let window = app.descendants(matching: .any).matching(NSPredicate(format: "title == %@", "Scripts")).firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        return (app, window)
    }

    /// Replaces the script. Pasting keeps the editor from adding indentation of its own.
    @MainActor
    private func write(_ text: String, _ app: XCUIApplication, _ window: XCUIElement) {
        window.textViews.firstMatch.click()
        app.typeKey("a", modifierFlags: .command)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        app.typeKey("v", modifierFlags: .command)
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
        write("import macpoly, time\nwith macpoly.script('Ball', needs=['document.edit']) as scene:\n    scene.add('Ball', 'sphere')\n", app, window)
        run.click()
        XCTAssertTrue(window.buttons["scripts.allow"].waitForExistence(timeout: 20))
        XCTAssertFalse(run.isEnabled && run.exists)
        window.buttons["Don’t Allow"].click()
        result(window, "not allowed")
        XCTAssertFalse(app.staticTexts["Ball"].exists)

        run.click()
        XCTAssertTrue(window.buttons["scripts.allow"].waitForExistence(timeout: 20))
        window.buttons["scripts.allow"].click()
        result(window, "Added 1 object")
        window.buttons["Undo"].click()

        write("import time\nprint('waiting')\ntime.sleep(300)\n", app, window)
        run.click()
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
    func testSafeModeStopsScripts() throws {
        let (app, window) = open()
        defer { app.terminate() }
        func setSafeMode() {
            app.menuBars.menuBarItems["Edit"].click()
            app.menuBars.menuItems["Extensions…"].click()
            let toggle = app.switches["Safe mode"].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            toggle.click()
            app.buttons["Done"].firstMatch.click()
        }
        // The setting belongs to the project's window, so that one comes forward first.
        setSafeMode()
        defer { setSafeMode() }
        window.buttons["scripts.run"].click()
        result(window, "Safe mode is on")
    }
}
