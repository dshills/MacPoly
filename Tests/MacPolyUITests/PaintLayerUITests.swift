import XCTest

final class PaintLayerUITests: XCTestCase {
    /// Turns the brush on, unwraps, paints one stroke on the default cube and takes the paint away again.
    @MainActor
    func testStrokeMakesALayerThatCanBeRemoved() throws {
        continueAfterFailure = false
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 12))
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        let canvas = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        canvas.click()
        let stage = element("macpoly.workspace.uvMaterials")
        XCTAssertTrue(stage.waitForExistence(timeout: 5))
        stage.click()
        app.buttons["Paint"].firstMatch.click()
        XCTAssertTrue(element("macpoly.materials.paintOn3DMeshToggle").waitForExistence(timeout: 5))
        let unwrap = element("macpoly.paint.unwrap")
        if unwrap.waitForExistence(timeout: 5) { unwrap.click() }
        XCTAssertTrue(element("macpoly.paint.tool.brush").waitForExistence(timeout: 10))
        canvas.press(forDuration: 0.1, thenDragTo: canvas.withOffset(CGVector(dx: 60, dy: 20)))
        XCTAssertTrue(element("macpoly.paint.layer.Layer 1").waitForExistence(timeout: 10))
        element("macpoly.paint.removeAll").click()
        XCTAssertTrue(element("macpoly.paint.layer.Layer 1").waitForNonExistence(timeout: 10))
    }
}
