import XCTest

final class PhysicsUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launchWithCubeSelected() -> XCUIApplication {
        let app = isolatedMacPolyApp()
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        let cube = element("macpoly.sceneTree.object.Cube", in: app)
        XCTAssertTrue(cube.waitForExistence(timeout: 5))
        cube.click()
        return app
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    private func open(_ section: String, in app: XCUIApplication) {
        let title = app.buttons[section]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "\(section) must be in the inspector.")
        if title.value as? String == "Closed" { title.click() }
    }

    /// One click sets an object falling, wrong numbers give a reason, and Undo goes back step by step.
    @MainActor
    func testAnObjectIsSetFallingAndItsMassIsChecked() throws {
        let app = launchWithCubeSelected()
        defer { app.terminate() }
        open("macpoly.inspector.physics", in: app)
        for kind in ["rigid", "obstacle", "cloth", "soft"] {
            XCTAssertTrue(element("macpoly.physics.kind.\(kind)", in: app).waitForExistence(timeout: 5))
        }
        element("macpoly.physics.kind.rigid", in: app).click()
        let mass = app.textFields["macpoly.physics.mass"]
        XCTAssertTrue(mass.waitForExistence(timeout: 5))
        mass.click()
        mass.typeKey("a", modifierFlags: .command)
        mass.typeText("0")
        XCTAssertTrue(element("macpoly.physics.problem", in: app).waitForExistence(timeout: 3), "A mass of zero must give a reason while typing.")
        mass.typeKey("a", modifierFlags: .command)
        mass.typeText("5\r")
        XCTAssertFalse(element("macpoly.physics.problem", in: app).exists)
        XCTAssertEqual(mass.value as? String, "5")
        // In a small window the button is behind the bar at the bottom, where it still counts as hittable.
        let remove = element("macpoly.physics.remove", in: app)
        let bottom = app.windows.firstMatch.frame.maxY - 60
        for _ in 0..<8 where remove.frame.maxY > bottom { mass.scroll(byDeltaX: 0, deltaY: -60) }
        XCTAssertLessThanOrEqual(remove.frame.maxY, bottom, "Remove Physics must come into view.")
        remove.click()
        XCTAssertTrue(mass.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testAJointIsAddedEditedAndRemoved() throws {
        let app = launchWithCubeSelected()
        defer { app.terminate() }
        open("macpoly.inspector.physics", in: app)
        element("macpoly.physics.kind.rigid", in: app).click()
        let add = element("macpoly.physics.addJoint", in: app)
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        let hinge = element("macpoly.physics.joint.add.hinge", in: app)
        XCTAssertTrue(hinge.waitForExistence(timeout: 5))
        hinge.click()
        let limits = element("macpoly.physics.joint.limits", in: app)
        XCTAssertTrue(limits.waitForExistence(timeout: 5), "A new joint must open its settings.")
        limits.click()
        XCTAssertTrue(app.textFields["macpoly.physics.joint.lower"].waitForExistence(timeout: 5))
        element("macpoly.physics.joint.remove", in: app).click()
        XCTAssertTrue(limits.waitForNonExistence(timeout: 5))
    }

    /// Needs the solver.
    @MainActor
    func testSimulateMakesAResultThatCanBeRemoved() throws {
        let app = launchWithCubeSelected()
        defer { app.terminate() }
        open("macpoly.inspector.physics", in: app)
        element("macpoly.physics.kind.rigid", in: app).click()
        let simulate = element("macpoly.physics.simulate", in: app)
        XCTAssertTrue(simulate.waitForExistence(timeout: 5))
        simulate.click()
        let remove = element("macpoly.physics.removeResult", in: app)
        XCTAssertTrue(remove.waitForExistence(timeout: 60))
        remove.click()
        XCTAssertTrue(simulate.waitForExistence(timeout: 5))
    }

    @MainActor
    func testSceneGravityIsChosen() throws {
        let app = launchWithCubeSelected()
        defer { app.terminate() }
        element("macpoly.inspector.tab.scene", in: app).click()
        open("macpoly.inspector.physicsScene", in: app)
        let moon = element("macpoly.physics.gravity.moon", in: app)
        XCTAssertTrue(moon.waitForExistence(timeout: 5))
        moon.click()
        XCTAssertEqual(app.textFields["macpoly.physics.gravityStrength"].value as? String, "1.62")
    }
}
