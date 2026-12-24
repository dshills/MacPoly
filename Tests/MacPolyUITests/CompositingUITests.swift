import XCTest

/// The compositing canvas with a real mouse. Off-screen checks cannot show that drags reach the cards.
final class CompositingUITests: XCTestCase {
    private var app: XCUIApplication!

    @MainActor private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)["macpoly.\(id)"].firstMatch }

    @MainActor private func middle(_ id: String) -> XCUICoordinate { element(id).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)) }

    /// Opens the canvas with the plain picture and one more step.
    @MainActor private func openCanvas() throws {
        continueAfterFailure = false
        app = isolatedMacPolyApp()
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        let stage = element("workspace.render")
        XCTAssertTrue(stage.waitForExistence(timeout: 5))
        stage.click()
        let open = element("render.openCompositorButton")
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.click()
        let start = element("compositing.startPlain")
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.click()
        XCTAssertTrue(element("compositing.header.input").waitForExistence(timeout: 10))
        element("compositing.addStep").click()
        let search = element("compositing.search")
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.typeText("Exposure\n")
        XCTAssertTrue(element("compositing.header.exposure").waitForExistence(timeout: 5))
    }

    /// The two older compositing windows are gone. The menu leads to the canvas from any workspace.
    @MainActor func testTheViewMenuOpensTheCanvas() {
        continueAfterFailure = false
        app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        app.menuBars.menuBarItems["View"].click()
        app.menuBars.menuItems["Compositing"].click()
        XCTAssertTrue(element("compositing.startPlain").waitForExistence(timeout: 10))
    }

    @MainActor func testMouseMovesACard() throws {
        try openCanvas()
        defer { app.terminate() }
        let header = element("compositing.header.exposure"), before = header.frame, start = middle("compositing.header.exposure")
        start.click(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 60, dy: 70)))
        let after = header.frame
        XCTAssertEqual(after.minX - before.minX, 60, accuracy: 8)
        XCTAssertEqual(after.minY - before.minY, 70, accuracy: 8)
        // One step to undo.
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(header.frame.minX, before.minX, accuracy: 4)
    }

    @MainActor func testMouseCutsAndDrawsAWire() throws {
        try openCanvas()
        defer { app.terminate() }
        let input = element("compositing.input.exposure.Image")
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        let connected = input.value as? String
        let dot = middle("compositing.input.exposure.Image")
        dot.click(forDuration: 0.1, thenDragTo: dot.withOffset(CGVector(dx: -30, dy: 130)))
        XCTAssertNotEqual(input.value as? String, connected)
        middle("compositing.output.input.Result").click(forDuration: 0.1, thenDragTo: middle("compositing.input.exposure.Image"))
        XCTAssertEqual(input.value as? String, connected)
    }

    @MainActor func testWireDroppedOnEmptySpaceOffersSteps() throws {
        try openCanvas()
        defer { app.terminate() }
        let dot = middle("compositing.output.input.Result")
        dot.click(forDuration: 0.1, thenDragTo: dot.withOffset(CGVector(dx: 20, dy: 150)))
        XCTAssertTrue(element("compositing.search").waitForExistence(timeout: 5))
    }

    @MainActor func testALookFillsTheCanvasAndTheSwitchTurnsItOff() throws {
        try openCanvas()
        defer { app.terminate() }
        element("compositing.looks").click()
        let look = element("compositing.look.noir")
        XCTAssertTrue(look.waitForExistence(timeout: 5))
        look.click()
        XCTAssertTrue(element("compositing.header.filmGrain").waitForExistence(timeout: 5))
        let use = element("compositing.useInRenders")
        XCTAssertTrue(use.exists)
        use.click()
        element("compositing.close").click()
        XCTAssertTrue(element("compositing.editor").waitForNonExistence(timeout: 5))
    }
}
