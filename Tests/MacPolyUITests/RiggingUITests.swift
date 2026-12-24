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
        let cube = app.descendants(matching: .any).matching(identifier: "macpoly.sceneTree.object.Cube").firstMatch
        XCTAssertTrue(cube.waitForExistence(timeout: 5))
        cube.click()
        let section = app.buttons.matching(NSPredicate(format: "label == 'Skeleton and Skin'")).firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 5))
        if section.value as? String == "Closed" { section.click() }
        let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add Human Rig'")).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.click()
        let cancel = app.buttons["macpoly.rig.human.cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.click()
        XCTAssertFalse(cancel.waitForExistence(timeout: 2))
    }
}
