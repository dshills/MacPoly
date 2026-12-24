import XCTest

final class PaintLayerUITests: XCTestCase {
    /// Turns the brush on, unwraps, paints one stroke and one fill on the default cube, and takes the paint away again.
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
        // Unwrap makes Layer 1 by itself, so only the undo step proves that something was painted.
        func expectUndo(_ name: String) {
            let step = app.menuBars.menuItems["Undo " + name].firstMatch
            app.menuBars.menuBarItems["Edit"].click()
            XCTAssertTrue(step.waitForExistence(timeout: 5), "\(name) must be one undo step.")
            app.typeKey(.escape, modifierFlags: [])
        }
        let ready = app.descendants(matching: .any)["Preparing the surface"].firstMatch
        XCTAssertTrue(ready.waitForNonExistence(timeout: 10))
<<<<<<< HEAD
        // press(forDuration:thenDragTo:) does not reach a Mac app as a mouse drag.
=======
>>>>>>> claude/curve-tool
        canvas.click(forDuration: 0.1, thenDragTo: canvas.withOffset(CGVector(dx: 60, dy: 20)))
        XCTAssertTrue(element("macpoly.paint.layer.Layer 1").waitForExistence(timeout: 10))
        expectUndo("Paint")
        element("macpoly.paint.tool.fill").click()
        canvas.click()
        expectUndo("Fill")
        element("macpoly.paint.removeAll").click()
        XCTAssertTrue(element("macpoly.paint.layer.Layer 1").waitForNonExistence(timeout: 10))
    }
}
