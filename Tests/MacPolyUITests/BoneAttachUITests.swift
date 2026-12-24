import XCTest

final class BoneAttachUITests: XCTestCase {
    /// Without a character the command says how to get one instead of doing nothing.
    @MainActor
    func testAttachingWithoutACharacterExplainsItself() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        let cube = app.descendants(matching: .any).matching(identifier: "macpoly.sceneTree.object.Cube").firstMatch
        XCTAssertTrue(cube.waitForExistence(timeout: 5))
        cube.click()
        app.typeKey("p", modifierFlags: [.command, .shift])
        let search = app.textFields["macpoly.commandPalette.searchField"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.typeText("Attach to Bone\r")
        let message = app.descendants(matching: .any)["macpoly.status.message"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue("\(message.label) \(message.value ?? "")".contains("No character here has bones yet"))
        XCTAssertFalse(app.descendants(matching: .any)["macpoly.viewport.boneAttachHUD"].exists)
    }
}
