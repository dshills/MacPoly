import AppKit
import XCTest

/// Real clicks and Finder drags through wear and dirt, curve modifiers, reference pictures and file import.
final class FeatureClickThroughUITests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures", isDirectory: true)
    }

    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = isolatedMacPolyApp()
        app.launch()
        XCTAssertTrue(element("macpoly.sceneTree.object.Cube", in: app).waitForExistence(timeout: 12))
        return app
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Menu bar items can share a title with an item of the open menu.
    @MainActor
    private func openMenuItem(_ title: String, in app: XCUIApplication) throws -> XCUIElement {
        let items = app.menuItems.matching(NSPredicate(format: "title == %@", title))
        // A busy Mac can take a moment to open the menu.
        for _ in 0..<10 {
            if let item = items.allElementsBoundByIndex.first(where: { $0.isHittable }) { return item }
            usleep(300_000)
        }
        return try XCTUnwrap(nil, "The open menu must offer \(title).")
    }

    @MainActor
    private func undoTitle(in app: XCUIApplication) -> String {
        app.menuBars.menuBarItems["Edit"].click()
        let title = app.menuBars.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Undo'")).firstMatch.title
        app.typeKey(.escape, modifierFlags: [])
        return title
    }

    @MainActor
    func testTabEntersEditModeAfterChoosingInTheSceneList() throws {
        let app = launch()
        defer { app.terminate() }
        let canvas = element("macpoly.viewport.canvas", in: app)
        element("macpoly.sceneTree.object.Cube", in: app).click()
        app.typeKey(.tab, modifierFlags: [])
        let editing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS 'faces selected'"), object: canvas)
        XCTAssertEqual(XCTWaiter().wait(for: [editing], timeout: 5), .completed, "One Tab must enter Edit mode: \(canvas.value ?? "")")
    }

    @MainActor
    func testWearPresetCanBeAppliedAndRemoved() throws {
        let app = launch()
        defer { app.terminate() }
        element("macpoly.sceneTree.object.Cube", in: app).click()
        element("macpoly.workspace.uvMaterials", in: app).click()
        let section = app.buttons["macpoly.materials.wear"].firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 8), "Materials must show Wear and Dirt.")
        reveal(section, scrolling: element("macpoly.materials.panel", in: app), in: app)
        section.click()
        let preset = element("macpoly.materials.wear.preset.paintedMetal", in: app)
        reveal(preset, scrolling: section, in: app)
        preset.click()
        let apply = element("macpoly.materials.wear.apply", in: app)
        let remove = element("macpoly.materials.wear.remove", in: app)
        if !remove.waitForExistence(timeout: 15) {
            reveal(apply, scrolling: preset, in: app)
            apply.click()
        }
        XCTAssertTrue(remove.waitForExistence(timeout: 30), "The preset must put wear on the object.")
        reveal(remove, scrolling: preset, in: app)
        remove.click()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 10), "Remove must take the wear off.")
    }

    @MainActor
    func testRipplesAreFoundBySearchAndMoreOpensAndCloses() throws {
        let app = launch()
        defer { app.terminate() }
        element("macpoly.sceneTree.object.Cube", in: app).click()
        let add = element("macpoly.inspector.addModifier", in: app)
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        let search = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Search, for example round'")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.click()
        search.typeText("ripples")
        let ripples = element("macpoly.inspector.addModifier.ripples", in: app)
        XCTAssertTrue(ripples.waitForExistence(timeout: 5))
        sleep(1)
        ripples.click()
        let more = element("macpoly.modifier.shaping.more", in: app)
        reveal(more, scrolling: add, in: app)
        more.click()
        for key in ["shift", "angle", "fade"] {
            XCTAssertTrue(element("macpoly.modifier.number.\(key)", in: app).waitForExistence(timeout: 4), key)
        }
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = "ripples-more"
        shot.lifetime = .keepAlways
        self.add(shot)
        more.click()
        XCTAssertTrue(element("macpoly.modifier.number.shift", in: app).waitForNonExistence(timeout: 4), "More must close again.")
    }

    @MainActor
    func testCurveModifierAndArrayFollowACurve() throws {
        let app = launch()
        defer { app.terminate() }
        element("macpoly.sceneTree.object.Cube", in: app).click()
        let add = element("macpoly.inspector.addModifier", in: app)
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        element("macpoly.inspector.addModifier.curve", in: app).click()
        let addCurve = element("macpoly.inspector.modifier.curve.add", in: app)
        reveal(addCurve, scrolling: add, in: app)
        addCurve.click()
        XCTAssertTrue(element("macpoly.inspector.modifier.curve.target", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(addCurve.waitForNonExistence(timeout: 5), "The new curve must be chosen.")
        XCTAssertFalse(element("macpoly.inspector.modifier.curve.problem", in: app).exists)

        app.typeKey("z", modifierFlags: [.command])
        app.typeKey("z", modifierFlags: [.command])
        XCTAssertTrue(element("macpoly.inspector.modifier.curve.target", in: app).waitForNonExistence(timeout: 5), "Undo must remove the modifier.")

        element("macpoly.sceneTree.object.Cube", in: app).click()
        add.click()
        element("macpoly.inspector.addModifier.array", in: app).click()
        let along = app.radioButtons["Along a curve"].firstMatch
        reveal(along, scrolling: add, in: app)
        along.click()
        reveal(addCurve, scrolling: add, in: app)
        addCurve.click()
        let count = element("macpoly.inspector.modifier.curve.count", in: app)
        XCTAssertTrue(count.waitForExistence(timeout: 5), "An array along a curve must offer the number of copies.")
        XCTAssertFalse(element("macpoly.inspector.modifier.curve.problem", in: app).exists)
    }

    /// Drags one file from a Finder window onto the 3D view.
    @MainActor
    private func dragFromFinder(_ source: URL, onto app: XCUIApplication) throws {
        let folder = temporaryLocation()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(source.lastPathComponent))
        XCTAssertTrue(NSWorkspace.shared.open(folder))
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        let window = finder.windows[folder.lastPathComponent].firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10), "Finder must show the folder.")
        addTeardownBlock { @MainActor in
            window.buttons[XCUIIdentifierCloseWindow].firstMatch.click()
        }
        let name = source.deletingPathExtension().lastPathComponent
        let file = window.descendants(matching: .any).matching(NSPredicate(
            format: "(elementType == %d AND value BEGINSWITH %@) OR (elementType == %d AND identifier BEGINSWITH %@)",
            XCUIElement.ElementType.textField.rawValue, name, XCUIElement.ElementType.image.rawValue, name)).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 5), "Finder must list the file.")
        // Any part of the 3D view that the Finder window does not cover.
        let canvas = element("macpoly.viewport.canvas", in: app).frame
        let spots = [0.1, 0.9, 0.5].flatMap { x in [0.85, 0.5, 0.2].map { y in
            CGPoint(x: canvas.minX + canvas.width * x, y: canvas.minY + canvas.height * y) } }
        let spot = try XCTUnwrap(spots.first { !window.frame.insetBy(dx: -12, dy: -12).contains($0) }, "The 3D view is covered.")
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        let start = app.windows.firstMatch.frame.origin
        let target = origin.withOffset(CGVector(dx: spot.x - start.x, dy: spot.y - start.y))
        file.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .click(forDuration: 0.6, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.8)
        app.activate()
    }

    @MainActor
    func testPictureDroppedFromFinderBecomesAReference() throws {
        let app = launch()
        defer { app.terminate() }
        try dragFromFinder(fixtures.appendingPathComponent("textures/blade_quadrants.png"), onto: app)
        let list = element("macpoly.reference.list", in: app)
        XCTAssertTrue(list.waitForExistence(timeout: 10), "The dropped picture must be listed.")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'macpoly.reference.row.'")).firstMatch
        row.click()
        XCTAssertTrue(element("macpoly.reference.inspector", in: app).waitForExistence(timeout: 5), "Its settings must show.")
        app.typeKey(.delete, modifierFlags: [])
        XCTAssertTrue(list.waitForNonExistence(timeout: 5), "Delete must remove the chosen picture.")
    }

    @MainActor
    func testFBXDroppedFromFinderIsReviewedAndImported() throws {
        let app = launch()
        defer { app.terminate() }
        try dragFromFinder(fixtures.appendingPathComponent("Parity/fbx/objects.fbx"), onto: app)
        try importReviewedFile("FBX", in: app)
    }

    @MainActor
    func testUSDZDroppedFromFinderIsReviewedAndImported() throws {
        let app = launch()
        defer { app.terminate() }
        try dragFromFinder(fixtures.appendingPathComponent("Parity/usd/layers.usdz"), onto: app)
        try importReviewedFile("USD", in: app)
    }

    @MainActor
    private func importReviewedFile(_ format: String, in app: XCUIApplication) throws {
        let confirm = app.buttons["macpoly.exchange.confirmImport"].firstMatch // a dropped file opens the window for every format
        XCTAssertTrue(confirm.waitForExistence(timeout: 15), "The drop must open the \(format) review.")
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: confirm)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: 30), .completed, "The file must be read.")
        XCTAssertFalse(element("macpoly.exchange.importFailure", in: app).exists)
        let addToScene = element("macpoly.exchange.addToScene", in: app)
        XCTAssertTrue(addToScene.exists)
        if "\(addToScene.value ?? "0")" == "0" { addToScene.click() }
        confirm.click()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 30))
        XCTAssertTrue(element("macpoly.sceneTree.object.Cube", in: app).exists, "Adding must keep the open scene.")
        let undo = undoTitle(in: app)
        XCTAssertTrue(undo.contains("Import"), "Adding must be one undo step, not \(undo).")
    }

    /// Bevels one edge picked on the canvas, then every edge of the cube, by typing the width as a person would.
    @MainActor
    func testBevelOneEdgeThenEveryEdge() throws {
        let app = launch()
        defer { app.terminate() }
        let count = app.staticTexts.matching(NSPredicate(format: "value CONTAINS 'objects, ' OR label CONTAINS 'objects, '")).firstMatch
        func faces() -> Int {
            let text = "\(count.value ?? "") \(count.label)"
            return text.firstMatch(of: /([0-9]+) faces/).flatMap { Int($0.1) } ?? -1
        }
        func waitForFaces(_ message: String, _ passes: @escaping (Int) -> Bool) {
            let done = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in passes(faces()) }, object: nil)
            XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 8), .completed, "\(message) Now \(faces()).")
        }
        let canvas = element("macpoly.viewport.canvas", in: app)
        element("macpoly.sceneTree.object.Cube", in: app).click()
        app.typeKey(.tab, modifierFlags: [])
        func waitForCanvas(_ text: String) {
            let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", text), object: canvas)
            XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 5), .completed, "The canvas must say \(text): \(canvas.value ?? "")")
        }
        waitForCanvas("faces selected")
        app.typeKey("2", modifierFlags: [])
        waitForCanvas("0 edges selected")
        // The cube's nearest upright edge in the view a new document opens with.
        // The canvas ignores clicks until it has drawn the new mode, which takes longer while the Mac is busy.
        for _ in 0..<6 where !"\(canvas.value ?? "")".contains("1 edge selected") {
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5315, dy: 0.572)).click()
            usleep(700_000)
        }
        waitForCanvas("1 edge selected")
        app.typeKey("b", modifierFlags: [.command])
        app.typeText("0.3")
        app.typeText("]")
        app.typeKey(.return, modifierFlags: [])
        waitForFaces("One beveled edge must add faces.") { $0 > 6 && $0 < 12 }
        XCTAssertEqual(undoTitle(in: app), "Undo Bevel Edges")
        app.typeKey("z", modifierFlags: [.command])
        waitForFaces("One undo must take the bevel back.") { $0 == 6 }

        app.typeKey("a", modifierFlags: [.command])
        waitForCanvas("12 edges selected")
        app.typeKey("b", modifierFlags: [.command])
        app.typeText("0.2")
        app.typeKey(.return, modifierFlags: [])
        waitForFaces("Every edge and corner must be beveled.") { $0 >= 26 }
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = "bevel"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
