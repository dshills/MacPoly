import XCTest

/// Real drags, clicks and keys through the tools of the More panel.
/// The numbers are those of docs/TRY_MODELING_TOOLS.md, which MeshToolHandCheckTests keeps true.
final class ModelingToolsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws { continueAfterFailure = false }

    // MARK: - Steps

    @MainActor
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// A new project with the cube in Edit mode, showing the faces.
    @MainActor
    private func startEditing() {
        app = isolatedMacPolyApp()
        app.launch()
        let cube = element("macpoly.sceneTree.object.Cube")
        XCTAssertTrue(cube.waitForExistence(timeout: 12))
        cube.click()
        app.typeKey(.tab, modifierFlags: [])
        waitForCanvas("faces selected")
    }

    @MainActor
    private func waitForCanvas(_ text: String) {
        let canvas = element("macpoly.viewport.canvas")
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", text), object: canvas)
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 6), .completed, "The canvas must say \(text): \(canvas.value ?? "")")
    }

    @MainActor
    private func choose(_ tool: String) {
        element("macpoly.toolbar.gizmoPicker").buttons["More"].firstMatch.click()
        let tile = element("macpoly.meshTools." + tool)
        // Tiles below the visible part of the panel are not made until it is scrolled.
        XCTAssertTrue(element("macpoly.meshTools.knife").waitForExistence(timeout: 5))
        for _ in 0..<6 where !tile.exists { element("macpoly.meshTools.knife").scroll(byDeltaX: 0, deltaY: -160) }
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "More must offer \(tool).")
        // The last groups are below the visible part of the panel.
        for _ in 0..<4 where !tile.isHittable { element("macpoly.meshTools.knife").scroll(byDeltaX: 0, deltaY: -160) }
        tile.click()
    }

    /// The last number of the list below the scene, such as 26 in "1–26 of 26".
    @MainActor
    private func waitForParts(_ domainKey: String, _ expected: Int, _ message: String) {
        app.typeKey(domainKey, modifierFlags: [])
        openNumbers()
        let range = element("macpoly.componentList.range")
        let done = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { "\(range.value ?? "") \(range.label)".contains("of \(expected)") }
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 8), .completed, "\(message) The list says \(range.value ?? range.label), not \(expected).")
    }

    @MainActor
    private func openNumbers() {
        let search = element("macpoly.componentList.search")
        if search.exists { return }
        let triangle = app.disclosureTriangles.matching(NSPredicate(format: "identifier == 'macpoly.componentList' OR label CONTAINS 'by Number'")).firstMatch
        if triangle.exists { triangle.click() } else { element("macpoly.componentList").coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).click() }
        XCTAssertTrue(search.waitForExistence(timeout: 5), "The list of numbers must open.")
    }

    /// Picks one part by its number, and leaves the keyboard with the canvas for the tool that follows.
    @MainActor
    private func pick(_ domainKey: String, _ number: Int) {
        app.typeKey(domainKey, modifierFlags: [])
        openNumbers()
        let search = element("macpoly.componentList.search")
        search.click()
        search.typeKey("a", modifierFlags: .command)
        search.typeText("\(number)")
        let item = element("macpoly.componentList.item.\(number)")
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Number \(number) must be listed.")
        item.click()
        waitForCanvas("1 ")
        search.click()
        search.typeKey("a", modifierFlags: .command)
        search.typeKey(.delete, modifierFlags: [])
    }

    @MainActor
    private func value(_ name: String) -> Double {
        let field = app.textFields["macpoly.meshTool.\(name).value"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The tool must show \(name).")
        return Double("\(field.value ?? "")".replacingOccurrences(of: ",", with: "")) ?? .nan
    }

    @MainActor
    private func dragAcrossCanvas(_ dx: CGFloat, _ dy: CGFloat = 0) {
        let start = element("macpoly.viewport.canvas").coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.72))
        // press(forDuration:thenDragTo:) does not reach a Mac app as a mouse drag.
        start.click(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: dx, dy: dy)))
    }

    @MainActor
    private func apply() {
        let button = element("macpoly.modal.apply")
        XCTAssertTrue(button.exists, "A running tool must show Apply.")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(button.waitForNonExistence(timeout: 5), "Return must apply the tool. The guide line says: \(element("macpoly.status.message").label)")
    }

    @MainActor
    private func undo(_ title: String) {
        app.menuBars.menuBarItems["Edit"].click()
        let item = app.menuBars.menuItems["Undo " + title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "\(title) must be one undo step.")
        item.click()
    }

    @MainActor
    private func divideEveryFace() {
        app.typeKey("a", modifierFlags: .command)
        waitForCanvas("6 faces selected")
        choose("divide2")
        waitForCanvas("24 faces selected")
    }

    // MARK: - Tests

    /// The value follows the drag, Escape takes everything back, a typed value is exact, and one Undo removes it.
    @MainActor
    func testPushPullDragsTypesCancelsAndUndoes() throws {
        startEditing()
        defer { app.terminate() }
        pick("3", 13)
        choose("pushPull")
        let before = value("distance")
        dragAcrossCanvas(160)
        let after = value("distance")
        XCTAssertGreaterThan(after, before + 0.01, "Dragging right must push outward.")
        dragAcrossCanvas(-120)
        XCTAssertLessThan(value("distance"), after, "Dragging left must pull back.")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("macpoly.modal.apply").waitForNonExistence(timeout: 5), "Escape must stop the tool.")

        choose("pushPull")
        XCTAssertTrue(element("macpoly.modal.apply").waitForExistence(timeout: 5))
        // No click in the canvas first: the keys belong to the tool as soon as it starts.
        app.typeText("0.5")
        XCTAssertEqual(value("distance"), 0.5, accuracy: 1e-6)
        apply()
        undo("Push/Pull")
    }

    /// A torn point becomes two points, and the gap follows the pointer.
    @MainActor
    func testRipOpensAPointWithADrag() throws {
        startEditing()
        defer { app.terminate() }
        divideEveryFace()
        pick("1", 91)
        choose("rip")
        let before = abs(value("distance"))
        dragAcrossCanvas(50, 14) // Short: a gap wider than the faces beside it is refused.
        XCTAssertNotEqual(abs(value("distance")), before, accuracy: 1e-4, "The gap must follow the drag.")
        apply()
        waitForParts("1", 27, "The torn point must become two.")
        undo("Rip")
        waitForParts("1", 26, "One undo must close the gap.")
    }

    @MainActor
    func testBevelPointsRoundsACorner() throws {
        startEditing()
        defer { app.terminate() }
        pick("1", 7)
        choose("bevelVertices")
        let before = value("width")
        dragAcrossCanvas(120)
        XCTAssertGreaterThan(value("width"), before, "Dragging right must widen the bevel.")
        app.typeText("0.5")
        XCTAssertEqual(value("width"), 0.5, accuracy: 1e-6)
        for _ in 0..<3 { app.typeText("]") }
        apply()
        waitForParts("3", 30, "Four segments must round the corner.")
        undo("Bevel Points")
        waitForParts("3", 6, "One undo must bring the corner back.")
    }

    /// A field of the side panel must not keep the keyboard once its tool is done.
    @MainActor
    func testKeysWorkAfterTypingInTheSidePanel() throws {
        startEditing()
        defer { app.terminate() }
        func bevel(_ field: String) {
            app.typeKey("2", modifierFlags: [])
            app.typeKey("a", modifierFlags: .command)
            waitForCanvas("edges selected")
            app.menuBars.menuBarItems["Mesh"].click()
            app.menuBars.menuItems["Bevel Edges"].firstMatch.click()
            XCTAssertTrue(app.textFields[field].firstMatch.waitForExistence(timeout: 5), "The bevel must show \(field).")
        }
        bevel("Profile")
        let profile = app.textFields["Profile"].firstMatch
        profile.click()
        profile.typeKey("a", modifierFlags: .command)
        profile.typeText("0.7\t")
        element("macpoly.modal.apply").click()
        XCTAssertTrue(element("macpoly.modal.apply").waitForNonExistence(timeout: 5))
        app.typeKey("3", modifierFlags: [])
        waitForCanvas("faces selected")

        undo("Bevel Edges")
        bevel("Width (m)")
        app.typeText("0.25")
        XCTAssertEqual(Double("\(app.textFields["Width (m)"].firstMatch.value ?? "")") ?? .nan, 0.25, accuracy: 1e-6, "Typed numbers must set the width.")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("macpoly.modal.apply").waitForNonExistence(timeout: 5))
        app.typeKey(.tab, modifierFlags: [])
        waitForCanvas("Object: Cube")
    }

    @MainActor
    func testSolidifyAndCollapseOneFace() throws {
        startEditing()
        defer { app.terminate() }
        pick("3", 13)
        choose("solidifyFaces")
        app.typeText("0.2")
        XCTAssertEqual(value("thickness"), 0.2, accuracy: 1e-6)
        apply()
        waitForParts("3", 11, "The face must become a panel.")
        undo("Solidify Faces")
        pick("3", 13)
        choose("collapse")
        XCTAssertTrue(element("macpoly.modal.apply").waitForExistence(timeout: 5))
        apply()
        waitForParts("3", 5, "The face must shrink to one point.")
        undo("Collapse")
        waitForParts("3", 6, "One undo must bring the face back.")
    }

    /// Both tools give the plain cube back from one whose faces were divided.
    @MainActor
    func testCoarserAndFlatAreasSimplify() throws {
        startEditing()
        defer { app.terminate() }
        divideEveryFace()
        for (tool, title) in [("reduceSubdivision", "Reduce Subdivision"), ("dissolveFlat", "Dissolve Flat Areas")] {
            choose(tool)
            XCTAssertTrue(element("macpoly.modal.apply").waitForExistence(timeout: 5))
            apply()
            waitForParts("3", 6, "\(title) must leave the six sides.")
            undo(title)
            waitForParts("3", 24, "One undo must bring the parts back.")
            app.typeKey("a", modifierFlags: .command)
            waitForCanvas("24 faces selected")
        }
    }

    /// Choosing a tool too early says what to click instead of doing nothing.
    @MainActor
    func testAToolWithoutASelectionSaysWhatToDo() throws {
        startEditing()
        defer { app.terminate() }
        choose("bevelVertices")
        let message = element("macpoly.status.message")
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue("\(message.label) \(message.value ?? "")".contains("Select the points to bevel"), "\(message.label)")
        XCTAssertFalse(element("macpoly.modal.apply").exists)
    }
}
