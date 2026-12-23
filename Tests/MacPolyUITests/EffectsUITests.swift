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

    /// One click in the Add panel gives a force with its settings open.
    @MainActor
    func testAddingWindShowsItsSettings() throws {
        let app = launched()
        defer { app.terminate() }
        app.buttons["Add"].firstMatch.click()
        let tile = element("macpoly.add.force.wind", in: app)
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        tile.click()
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
        app.buttons["Add"].firstMatch.click()
        let tile = element("macpoly.add.particles.sparks", in: app)
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        tile.click()
        XCTAssertTrue(element("macpoly.particles.status", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("macpoly.particles.rate", in: app).exists)
        let remove = element("macpoly.particles.remove", in: app)
        remove.click()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 5))
    }
}
