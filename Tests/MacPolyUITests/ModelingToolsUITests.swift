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

    /// The coordinate of a row moves with it and becomes invalid once the row is clipped.
    /// Scroll the stationary inspector instead, and only click controls inside its viewport.
    @MainActor
    private func revealInInspector(_ item: XCUIElement) {
        let panel = element("macpoly.inspector.root").scrollViews.firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        let viewport = panel.frame.insetBy(dx: 0, dy: 12)
        for _ in 0..<20 {
            if item.exists {
                let frame = item.frame
                if !frame.isEmpty, !frame.isInfinite {
                    if viewport.contains(CGPoint(x: frame.midX, y: frame.midY)), item.isHittable { return }
                    if frame.midY < viewport.minY {
                        panel.scroll(byDeltaX: 0, deltaY: 60)
                        continue
                    }
                }
            }
            panel.scroll(byDeltaX: 0, deltaY: -120)
        }
        XCTFail("Could not bring \(item) into the inspector viewport \(viewport).")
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

    @MainActor
    func testAxisSelectionPreviewsCancelAndApply() {
        startEditing()
        defer { app.terminate() }
        pick("1", 7)

        func open(_ name: String) {
            app.menuBars.menuBarItems["Edit"].click()
            app.menuBars.menuItems["Mesh Selection"].firstMatch.hover()
            let item = app.menuBars.menuItems[name].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5))
            XCTAssertTrue(item.isEnabled)
            item.click()
        }
        open("Select Mirror…")
        let keep = app.checkBoxes["Keep original selection"].firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        keep.click()
        XCTAssertTrue(app.staticTexts["1 → 2 selected"].firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(keep.waitForNonExistence(timeout: 5))
        waitForCanvas("1 vertex selected")

        open("Side of Active…")
        let aligned = app.radioButtons["Aligned"].firstMatch
        XCTAssertTrue(aligned.waitForExistence(timeout: 5))
        aligned.click()
        let preview = app.staticTexts["1 → 4 selected"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let picture = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        picture.name = "Side of Active"
        picture.lifetime = .keepAlways
        add(picture)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
        waitForCanvas("4 vertices selected")
    }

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

    /// A ready roof from Add Node, opened with a double-click, with two of its nodes made into a group of their own.
    @MainActor
    func testNodesBecomeAGroupThatOpensAndCloses() throws {
        app = isolatedMacPolyApp()
        app.launch()
        let cube = element("macpoly.sceneTree.object.Cube")
        XCTAssertTrue(cube.waitForExistence(timeout: 12))
        cube.click()
        app.buttons["View Options"].firstMatch.click()
        let toggle = element("macpoly.toolbar.nodesToggle")
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.click()
        app.typeKey(.escape, modifierFlags: [])
        let add = element("macpoly.nodeEditor.addGeometryNode")
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        let search = element("macpoly.nodeEditor.nodeSearch")
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.click()
        search.typeText("roof\r")

        let editor = element("macpoly.nodeEditor.root")
        func title(_ text: String) -> XCUIElement { editor.staticTexts[text].firstMatch }
        XCTAssertTrue(title("Gable Roof").waitForExistence(timeout: 5), "Return must add the ready roof.")
        title("Gable Roof").doubleClick()
        let close = element("macpoly.nodeEditor.group.close")
        XCTAssertTrue(close.waitForExistence(timeout: 5), "A double-click must open the group.")

        XCTAssertTrue(title("Slopes").waitForExistence(timeout: 5))
        // The view moves to show the whole group.
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: title("Comes Out"))
        XCTAssertEqual(XCTWaiter().wait(for: [settled], timeout: 5), .completed, "Opening a group must show all of it.")
        // A rectangle drawn with Shift finds nodes as well.
        let corner = title("Slopes").coordinate(withNormalizedOffset: .zero)
        XCUIElement.perform(withKeyModifiers: .shift) {
            corner.withOffset(CGVector(dx: -12, dy: -14)).click(forDuration: 0.1, thenDragTo: title("Thickness").coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)))
        }
        XCTAssertTrue(title("2 nodes").waitForExistence(timeout: 5), "Shift and a drag must choose what the rectangle touches.")
        title("Slopes").click()
        XCUIElement.perform(withKeyModifiers: .shift) { title("Underside").click() }
        XCTAssertTrue(title("2 nodes").waitForExistence(timeout: 5), "Shift-click must add the second node.")
        element("macpoly.nodeEditor.group.make").click()
        let name = element("macpoly.nodeEditor.group.newName")
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.typeKey("a", modifierFlags: .command)
        name.typeText("Sheet\r")
        XCTAssertTrue(title("Sheet").waitForExistence(timeout: 5), "The two nodes must become one.")
        XCTAssertFalse(title("Underside").exists)

        undo("Make Group")
        XCTAssertTrue(title("Underside").waitForExistence(timeout: 5), "One undo must bring both nodes back, with the group still open.")
        close.click()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(title("Gable Roof").exists)
    }

    /// Command search adds the ready roof, and its settings are under headings that close.
    @MainActor
    func testCommandSearchAddsARoofWithHeadings() throws {
        app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        let cube = element("macpoly.sceneTree.object.Cube")
        XCTAssertTrue(cube.waitForExistence(timeout: 12))
        cube.click()
        app.typeKey("p", modifierFlags: [.command, .shift])
        let search = element("macpoly.commandPalette.searchField")
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.typeText("gable roof\r")
        XCTAssertTrue(search.waitForNonExistence(timeout: 5), "Return must run the command.")
        let message = element("macpoly.status.message")
        let added = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { "\(message.value ?? "") \(message.label)".contains("Gable Roof") }
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [added], timeout: 6), .completed, "The status line must say that the roof was added.")

        let heading = element("macpoly.settingPanel.Size and Place"), width = element("macpoly.inspector.geometryNodes.input.width")
        XCTAssertTrue(element("macpoly.section.Transform").waitForExistence(timeout: 5))
        revealInInspector(heading)
        XCTAssertTrue(heading.waitForExistence(timeout: 5), "The inspector must show the headings of the group.")
        XCTAssertTrue(width.exists)
        heading.click()
        XCTAssertTrue(width.waitForNonExistence(timeout: 5), "A click must close the heading.")
        heading.click()
        XCTAssertTrue(width.waitForExistence(timeout: 5), "Another click must open it again.")
        undo("Use “Gable Roof”")
        XCTAssertTrue(heading.waitForNonExistence(timeout: 5), "One undo must take the roof away.")
    }

    /// Command search adds the ready building as an object of its own, with its sliders in view, and leaves the selected cube alone.
    @MainActor
    func testCommandSearchAddsABuildingWithSliders() throws {
        app = isolatedMacPolyApp()
        app.launch()
        XCTAssertTrue(element("macpoly.sceneTree.object.Cube").waitForExistence(timeout: 12))
        app.typeKey("p", modifierFlags: [.command, .shift])
        let search = element("macpoly.commandPalette.searchField")
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.typeText("building\r")
        XCTAssertTrue(search.waitForNonExistence(timeout: 5), "Return must run the command.")
        let building = element("macpoly.sceneTree.object.Building")
        XCTAssertTrue(building.waitForExistence(timeout: 10), "The building must be an object of its own.")
        XCTAssertTrue(element("macpoly.sceneTree.object.Cube").exists, "The cube must stay as it was.")
        let floors = element("macpoly.inspector.geometryNodes.input.floors")
        XCTAssertTrue(floors.waitForExistence(timeout: 8), "The sliders must be there at once.")
        XCTAssertTrue(floors.isHittable, "The sliders must be in view without scrolling.")
        undo("Add Building")
        XCTAssertTrue(building.waitForNonExistence(timeout: 5), "One undo must take the building away.")
    }

    /// The colors of a building go into the palette from command search, and the button beside a color lets go of it and undoes in one step.
    @MainActor
    func testABuildingColorFollowsThePaletteAndLetsGo() throws {
        app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(element("macpoly.sceneTree.object.Cube").waitForExistence(timeout: 12))
        for words in ["building", "collect palette"] {
            app.typeKey("p", modifierFlags: [.command, .shift])
            let search = element("macpoly.commandPalette.searchField")
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.typeText(words + "\r")
            XCTAssertTrue(search.waitForNonExistence(timeout: 5), "Return must run the command.")
            XCTAssertTrue(element("macpoly.sceneTree.object.Building").waitForExistence(timeout: 10))
        }
        let floors = app.sliders["macpoly.inspector.geometryNodes.input.floors"].firstMatch
        let walls = element("macpoly.inspector.geometryNodes.palette.wallColor")
        XCTAssertTrue(floors.waitForExistence(timeout: 8))
        revealInInspector(walls)
        XCTAssertTrue(walls.waitForExistence(timeout: 5), "A color setting must have the palette button.")
        waitForLabel(walls, "follows")
        // A "…" menu says what it is for, not only "More".
        waitForLabel(element("macpoly.sceneTree.branches"), "Scene panel options")
        walls.click()
        let stop = app.menuItems["Stop Following"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5), "The menu must offer to let go.")
        stop.click()
        waitForLabel(walls, "Palette color for")
        app.typeKey("z", modifierFlags: .command)
        waitForLabel(walls, "follows")
    }

    @MainActor
    private func waitForLabel(_ item: XCUIElement, _ words: String) {
        let said = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { "\(item.label) \(item.title)".contains(words) }
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [said], timeout: 6), .completed, "The button must say \(words), not \(item.label) \(item.title).")
    }

    /// Inset on a whole cube starts with Each Face on, because its faces have no common border, and the switch can be clicked.
    @MainActor
    func testInsetGivesEveryFaceItsOwnBorder() throws {
        startEditing()
        app.typeKey("a", modifierFlags: .command)
        waitForCanvas("6 faces selected")
        app.typeKey("i", modifierFlags: [])
        let each = element("macpoly.modal.inset.eachFace")
        XCTAssertTrue(each.waitForExistence(timeout: 5), "Inset must offer Each Face.")
        XCTAssertEqual("\(each.value ?? "")", "1", "A whole cube can only be inset face by face.")
        // The slider ends at the widest inset that fits, so its far end still makes one.
        let slider = app.sliders.matching(NSPredicate(format: "label BEGINSWITH 'Thickness'")).firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slider.adjust(toNormalizedSliderPosition: 1)
        let message = element("macpoly.status.message")
        XCTAssertFalse(message.exists && message.label.contains("wider than the face"))
        apply()
        waitForParts("3", 30, "Every face must have a border of four.")
        undo("Inset Faces")
        waitForParts("3", 6, "One undo must take all borders away.")
    }
}
