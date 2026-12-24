import AppKit
import XCTest

/// Drags a file from a Finder window, the way most people bring something in.
final class SceneDropUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testAFileFromFinderDropsOnTheImportWindow() throws {
        let folder = temporaryLocation(), sample = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "motion", withExtension: "usda"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: folder.appendingPathComponent("motion.usda"))

        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
        app.menuBars.menuBarItems["File"].click()
        app.menuItems["Import…"].click()
        let choose = app.buttons["macpoly.exchange.chooseFile"].firstMatch, cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        // The empty area reaches far to both sides of its button. Its right end lies above Cancel.
        let landing = CGPoint(x: cancel.frame.midX, y: choose.frame.midY)

        XCTAssertTrue(NSWorkspace.shared.open(folder))
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        let window = finder.windows.matching(NSPredicate(format: "title == %@ OR identifier CONTAINS %@", folder.lastPathComponent, folder.lastPathComponent)).firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10), "Finder must show the folder.")
        // Only the window that this test opened.
        defer { if window.exists { finder.activate(); window.buttons[XCUIIdentifierCloseWindow].firstMatch.click() } }
        // Measured from the elements themselves. Screen points of Finder as a whole are off on a Mac with several displays.
        let target = cancel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: choose.frame.midY - cancel.frame.midY))
        if window.frame.insetBy(dx: -20, dy: -20).contains(landing) {
            let bar = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 8))
            bar.click(forDuration: 0.2, thenDragTo: bar.withOffset(CGVector(dx: landing.x - window.frame.maxX - 60, dy: 0)))
        }
        XCTAssertFalse(window.frame.contains(landing), "The Finder window must leave the import window free.")

        let named = NSPredicate(format: "label BEGINSWITH 'motion' OR value BEGINSWITH 'motion' OR title BEGINSWITH 'motion'")
        let file = window.descendants(matching: .any).matching(named).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 10), "Finder must show the file.")
        file.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click(forDuration: 0.6, thenDragTo: target, withVelocity: .default, thenHoldForDuration: 1)

        let contents = app.descendants(matching: .any).matching(identifier: "macpoly.exchange.importContents").firstMatch
        XCTAssertTrue(contents.waitForExistence(timeout: 20), "The window must say what the dropped file holds.")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'macpoly.exchange.confirmImport'")).firstMatch.isEnabled)
    }
}
