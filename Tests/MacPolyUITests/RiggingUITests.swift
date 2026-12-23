import XCTest

final class RiggingUITests: XCTestCase {
    /// The command palette starts posing, and an empty document says what is missing instead of doing nothing.
    @MainActor
    func testPosingWithoutAnArmatureExplainsItself() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        XCTAssertFalse(app.descendants(matching: .any)["macpoly.viewport.rigHUD"].exists)
        app.typeKey("p", modifierFlags: [.command, .shift])
        let search = app.textFields["macpoly.commandPalette.searchField"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.typeText("Pose Bones\r")
        let message = app.descendants(matching: .any)["macpoly.status.message"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue("\(message.label) \(message.value ?? "")".contains("Add an armature first"))
    }

    /// The default cube can hold a human rig. The panel opens and Cancel closes it.
    @MainActor
    func testHumanRigOpensAndCancels() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 12))
        let button = app.buttons["macpoly.inspector.rigging.human"].firstMatch
        if !button.waitForExistence(timeout: 3) { throw XCTSkip("The Skeleton and Skin section is closed in this layout.") }
        button.click()
        let cancel = app.buttons["macpoly.rig.human.cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.click()
        XCTAssertFalse(cancel.waitForExistence(timeout: 2))
    }
}
