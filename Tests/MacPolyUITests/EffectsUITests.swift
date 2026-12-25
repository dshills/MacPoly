import XCTest

final class EffectsUITests: XCTestCase {
    @MainActor
    private func launched() -> XCUIApplication {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        return app
    }

    @MainActor
    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// The effects are further down in the Add panel, and tiles out of sight do not exist yet.
    @MainActor
    private func addEffect(_ id: String, in app: XCUIApplication) {
        app.buttons["Add"].firstMatch.click()
        let effects = element("macpoly.add.part.effects", in: app)
        XCTAssertTrue(effects.waitForExistence(timeout: 5))
        effects.click()
        let tile = element(id, in: app)
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        // Wait until the panel has stopped scrolling.
        usleep(600_000)
        tile.click()
    }

    /// One click in the Add panel gives a force with its settings open.
    @MainActor
    func testAddingWindShowsItsSettings() throws {
        let app = launched()
        defer { app.terminate() }
        addEffect("macpoly.add.force.wind", in: app)
        let strength = element("macpoly.force.strength", in: app)
        XCTAssertTrue(strength.waitForExistence(timeout: 5))
        XCTAssertTrue(element("macpoly.force.problem", in: app).exists, "nothing feels it yet")
        element("macpoly.force.kind.vortex", in: app).click()
        XCTAssertTrue(element("macpoly.force.radius", in: app).waitForExistence(timeout: 5))
        app.typeKey("z", modifierFlags: .command)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(strength.waitForNonExistence(timeout: 5))
    }

    /// One click in the Add panel gives sparks, and Remove takes them out.
    @MainActor
    func testAddingSparksShowsParticleSettings() throws {
        let app = launched()
        defer { app.terminate() }
        addEffect("macpoly.add.particles.sparks", in: app)
        XCTAssertTrue(element("macpoly.particles.status", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("macpoly.particles.rate", in: app).exists)
        let remove = element("macpoly.particles.remove", in: app)
        remove.click()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 5))
    }

    @MainActor
    private func canvasCenter(in app: XCUIApplication) -> XCUICoordinate {
        let canvas = element("macpoly.viewport.canvas", in: app)
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        return canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    }

    /// The pointer selects a force by its symbol and drags it by its arrow, in one undo step.
    @MainActor
    func testTheMouseSelectsAndMovesAForce() throws {
        let app = launched()
        defer { app.terminate() }
        addEffect("macpoly.add.force.wind", in: app)
        let strength = element("macpoly.force.strength", in: app)
        XCTAssertTrue(strength.waitForExistence(timeout: 5))
        // Framing puts the force in the middle of the canvas.
        app.typeKey("f", modifierFlags: [])
        let center = canvasCenter(in: app)
        center.withOffset(CGVector(dx: 0, dy: 190)).click()
        XCTAssertTrue(strength.waitForNonExistence(timeout: 5), "a click on nothing deselects it")
        center.click()
        XCTAssertTrue(strength.waitForExistence(timeout: 5), "a click on the symbol selects it")

        // The green arrow points up the screen.
        center.withOffset(CGVector(dx: 0, dy: -60)).click(forDuration: 0.2, thenDragTo: center.withOffset(CGVector(dx: 0, dy: -140)))
        center.withOffset(CGVector(dx: 0, dy: 190)).click()
        XCTAssertTrue(strength.waitForNonExistence(timeout: 5))
        center.withOffset(CGVector(dx: 0, dy: -80)).click()
        XCTAssertTrue(strength.waitForExistence(timeout: 5), "the force is where it was dropped")
    }

    /// The breaking point is set with one click on the object.
    @MainActor
    func testTheMouseSetsTheBreakingPoint() throws {
        let app = launched()
        defer { app.terminate() }
        element("macpoly.sceneTree.object.Cube", in: app).click()
        let title = app.buttons["macpoly.inspector.shatter"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        if title.value as? String == "Closed" { title.click() }
        app.typeKey("f", modifierFlags: [])
        element("macpoly.shatter.point", in: app).click()
        XCTAssertTrue(element("macpoly.shatter.cancelPoint", in: app).waitForExistence(timeout: 5))
        canvasCenter(in: app).click()
        XCTAssertTrue(element("macpoly.shatter.focus", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("macpoly.shatter.choosePoint", in: app).exists)
    }
}
