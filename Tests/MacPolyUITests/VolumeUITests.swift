import XCTest

/// Smoke, fire and fog with the mouse.
final class VolumeUITests: XCTestCase {
    @MainActor
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        return app
    }

    @MainActor
    private func add(_ kind: String, in app: XCUIApplication) {
        app.descendants(matching: .any)["macpoly.toolbar.quickAddButton"].firstMatch.click()
        let tile = app.descendants(matching: .any)["macpoly.add.\(kind)"].firstMatch
        // The tiles further down are only made once the list is scrolled near them.
        let list = app.popovers.scrollViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        for _ in 0..<12 where !tile.exists || tile.frame.maxY > list.frame.maxY {
            list.scroll(byDeltaX: 0, deltaY: -100)
            usleep(200_000)
        }
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        tile.click()
        XCTAssertTrue(app.descendants(matching: .any)["macpoly.volume.kind.\(kind)"].firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    private func size(_ axis: String, in app: XCUIApplication) throws -> Double {
        let field = app.textFields["macpoly.volume.size.\(axis)"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        return try XCTUnwrap(Double(try XCTUnwrap(field.value as? String)))
    }

    @MainActor
    func testTheAddPanelLeadsToSmoke() throws {
        let app = launch()
        defer { app.terminate() }
        app.descendants(matching: .any)["macpoly.toolbar.quickAddButton"].firstMatch.click()
        let smoke = app.descendants(matching: .any)["macpoly.add.smoke"].firstMatch
        let effects = app.buttons["macpoly.add.part.effects"].firstMatch
        XCTAssertTrue(effects.waitForExistence(timeout: 5))
        effects.click()
        sleep(1)
        XCTAssertTrue(smoke.isHittable, "Effects scrolls to it")
        app.buttons["macpoly.add.part.shapes"].firstMatch.click()
        sleep(1)
        let search = app.textFields["Search shapes, characters, lights and effects"].firstMatch
        search.click()
        for word in ["smoke", "fire", "fog", "fog smoke"] {
            search.typeKey("a", modifierFlags: .command)
            search.typeText(word)
            XCTAssertTrue(smoke.waitForExistence(timeout: 3) && smoke.isHittable, "\(word) finds it")
        }
    }

    @MainActor
    func testAHandleResizesTheBoxInOneUndoStep() throws {
        let app = launch()
        defer { app.terminate() }
        add("smoke", in: app)
        let before = try size("y", in: app)
        let handle = app.descendants(matching: .any)["macpoly.volume.handle.top"].firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        let grip = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grip.click(forDuration: 0.2, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: -50)))
        let after = try size("y", in: app)
        XCTAssertGreaterThan(after, before)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(try size("y", in: app), before, accuracy: 0.001)
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertEqual(try size("y", in: app), after, accuracy: 0.001)
    }

    @MainActor
    func testTheSceneListSelectsFogAndShowsItsHandles() throws {
        let app = launch()
        defer { app.terminate() }
        add("fog", in: app)
        let handles = ["top", "right"].map { app.descendants(matching: .any)["macpoly.volume.handle.\($0)"].firstMatch }
        XCTAssertTrue(handles[0].waitForExistence(timeout: 5) && handles[1].exists)

        app.typeKey(.escape, modifierFlags: [])
        let row = app.descendants(matching: .any)["macpoly.sceneTree.object.Fog"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.click()
        XCTAssertTrue(handles[0].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["macpoly.volume.bake"].exists, "Fog needs no bake.")
    }

    @MainActor
    func testSmokeIsReadyToBakeAfterOneClick() throws {
        let app = launch()
        defer { app.terminate() }
        add("smoke", in: app)
        XCTAssertTrue(app.buttons["macpoly.volume.bake"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["macpoly.volume.estimate"].firstMatch.exists)
        app.descendants(matching: .any)["macpoly.volume.obstacles.pick"].firstMatch.click()
        XCTAssertTrue(app.buttons["macpoly.volume.pick.cancel"].firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertFalse(app.buttons["macpoly.volume.pick.cancel"].firstMatch.exists)
    }
}
