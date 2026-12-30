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

    /// Two groups are hidden one after the other with the list open. Then one click on the canvas is enough to let go of the bones.
    @MainActor
    func testHidingBoneGroupsKeepsTheListOpen() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        app.descendants(matching: .any)["macpoly.toolbar.quickAddButton"].firstMatch.click()
        let search = app.textFields["Search shapes, characters, lights and effects"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.click()
        search.typeText("Hero")
        let hero = app.descendants(matching: .any)["macpoly.add.character.hero"].firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 5))
        hero.click()
        app.typeKey("p", modifierFlags: [.command, .shift])
        let palette = app.textFields["macpoly.commandPalette.searchField"]
        XCTAssertTrue(palette.waitForExistence(timeout: 5))
        palette.typeText("Pose Bones\r")

        let button = app.buttons["macpoly.rig.groups"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        XCTAssertEqual(button.label, "Bone groups")
        button.click()
        func changeVisibility(_ name: String, hide: Bool, hiddenCount: Int) {
            let before = hide ? "Hide \(name)" : "Show \(name)"
            let after = hide ? "Show \(name)" : "Hide \(name)"
            let eye = app.buttons.matching(NSPredicate(format: "label == %@", before)).firstMatch
            XCTAssertTrue(eye.waitForExistence(timeout: 5), "The list must stay open for \(before).")
            let id = eye.identifier
            XCTAssertTrue(id.hasPrefix("macpoly.rig.groups.visibility."))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: eye)
            XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: 5), .completed, "The eye must be clickable.")
            eye.click()

            let count = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Bone groups, \(hiddenCount) hidden"), object: button)
            XCTAssertEqual(XCTWaiter().wait(for: [count], timeout: 5), .completed, "The HUD must reflect \(before).")
            // The same eye must reverse its action and the row must stop accepting selections while hidden.
            let updated = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", id, after)).firstMatch
            XCTAssertTrue(updated.waitForExistence(timeout: 5), "Expected \(after) in the still-open list after clicking \(before).")
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name + ", ")).firstMatch
            XCTAssertTrue(row.exists)
            XCTAssertEqual(row.isEnabled, !hide)
        }
        changeVisibility("Left Arm", hide: true, hiddenCount: 1)
        changeVisibility("Right Arm", hide: true, hiddenCount: 2)
        changeVisibility("Left Arm", hide: false, hiddenCount: 1)
        changeVisibility("Left Arm", hide: true, hiddenCount: 2)
        app.buttons["Body, 5 bones"].firstMatch.click()
        let summary = app.descendants(matching: .any)["macpoly.rig.summary"].firstMatch
        func says(_ text: String) -> Bool {
            XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@ OR value == %@", text, text), object: summary)], timeout: 4) == .completed
        }
        XCTAssertTrue(says("5 bones"))
        // Beside the figure.
        app.descendants(matching: .any)["macpoly.viewport.canvas"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.8)).click()
        XCTAssertTrue(says("Click a bone"), "The first click on the canvas counts.")
    }
}
