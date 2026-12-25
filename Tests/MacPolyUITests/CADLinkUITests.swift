import XCTest

/// The MacCad Live Link panel, by hand: link, edit, save, reopen, return, watch and photograph.
/// Links a made-up box with a dial and a pad: Before.cadlink and Teal.cadlink, a later revision of the same assembly.
/// Scripts/Parity/cad_link_box.py writes both.
final class CADLinkUITests: XCTestCase {
    private let box = "Box", pad = "Pad"
    private let boxID = "B0C5B0C5-0000-4000-8000-00000000000A"
    private let padID = "B0C5B0C5-0000-4000-8000-00000000000C"

    // MARK: - Steps

    /// A folder of this test's own with a copy of the first snapshot, called test.cadlink.
    @MainActor
    private func prepare() throws -> (app: XCUIApplication, folder: URL, later: URL) {
        continueAfterFailure = false
        let bundle = Bundle(for: Self.self), folder = temporaryLocation()
        let before = try XCTUnwrap(bundle.url(forResource: "Before", withExtension: "cadlink"))
        let later = try XCTUnwrap(bundle.url(forResource: "Teal", withExtension: "cadlink"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: before, to: folder.appendingPathComponent("test.cadlink"))
        let app = isolatedMacPolyApp()
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        return (app, folder, later)
    }

    @MainActor
    private func menu(_ bar: String, _ item: String, in app: XCUIApplication) {
        app.menuBars.menuBarItems[bar].click()
        let found = app.menuBars.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", item)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 5), "\(bar) > \(item)")
        found.click()
    }

    /// Points the open file panel at a folder or file through its Go to Folder field.
    @MainActor
    private func goTo(_ url: URL, in app: XCUIApplication) {
        app.typeKey("g", modifierFlags: [.command, .shift])
        let field = app.descendants(matching: .any).matching(identifier: "PathTextField").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8), "The file panel must offer Go to Folder.")
        field.typeKey("a", modifierFlags: [.command])
        field.typeText(url.path)
        field.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    }

    @MainActor
    private func choose(_ url: URL, in app: XCUIApplication) {
        goTo(url, in: app)
        let open = app.buttons["OKButton"].firstMatch
        if open.waitForExistence(timeout: 1) { open.click() }
    }

    @MainActor
    private func save(as name: String, in folder: URL, app: XCUIApplication) {
        let field = app.textFields["saveAsNameTextField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "A save panel must open.")
        goTo(folder, in: app)
        field.click()
        field.typeKey("a", modifierFlags: [.command])
        field.typeText(name)
        app.buttons["OKButton"].firstMatch.click()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10))
    }

    /// A floating panel, which is not among the windows. Menu items and buttons can have the same title, but no close button.
    @MainActor
    private func panel(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "title == %@", title))
            .containing(.button, identifier: XCUIIdentifierCloseWindow).firstMatch
    }

    @MainActor
    private func link(_ file: URL, in app: XCUIApplication) -> XCUIElement {
        menu("File", "MacCad Live Link", in: app)
        choose(file, in: app)
        let desk = panel("MacCad Live Link", in: app)
        XCTAssertTrue(desk.waitForExistence(timeout: 20))
        expect("3 parts", in: desk, timeout: 90)
        return desk
    }

    @MainActor
    private func words(_ text: String, in desk: XCUIElement) -> XCUIElement {
        desk.staticTexts.containing(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", text, text)).firstMatch
    }

    @MainActor
    private func expect(_ text: String, in desk: XCUIElement, timeout: TimeInterval = 20, line: UInt = #line) {
        XCTAssertTrue(words(text, in: desk).waitForExistence(timeout: timeout), text, line: line)
    }

    @MainActor
    private func enabled(_ element: XCUIElement, _ wanted: Bool = true, _ why: String, line: UInt = #line) {
        let change = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isEnabled == %d", wanted ? 1 : 0), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [change], timeout: 20), .completed, why, line: line)
    }

    /// Opens the list of parts and types the name, as one does in a long menu.
    @MainActor
    private func pick(_ name: String, in desk: XCUIElement, app: XCUIApplication, line: UInt = #line) {
        let list = desk.popUpButtons["macpoly.cadlink.part"].firstMatch
        enabled(list, true, "The list of parts must be ready.", line: line)
        list.click()
        app.typeText(name)
        app.typeKey(.return, modifierFlags: [])
        let chosen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", name), object: list)
        XCTAssertEqual(XCTWaiter().wait(for: [chosen], timeout: 10), .completed, "The list must show \(name).", line: line)
    }

    /// The panel can be taller than its window.
    @MainActor
    private func bring(_ element: XCUIElement, in desk: XCUIElement) {
        let area = desk.scrollViews.firstMatch
        for _ in 0..<8 where !element.exists || !area.frame.insetBy(dx: 0, dy: 6).contains(CGPoint(x: element.frame.midX, y: element.frame.midY)) {
            area.scroll(byDeltaX: 0, deltaY: element.exists && element.frame.midY < area.frame.minY + 6 ? 90 : -90)
        }
        XCTAssertTrue(element.exists)
    }

    @MainActor
    private func picture(_ name: String, _ app: XCUIApplication) {
        let item = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        item.name = name
        item.lifetime = .keepAlways
        add(item)
    }

    private func file(_ url: URL, contains text: String, timeout: TimeInterval = 40) -> Bool {
        let found = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (try? Data(contentsOf: url))?.range(of: Data(text.utf8)) != nil
        }, object: nil)
        return XCTWaiter().wait(for: [found], timeout: timeout) == .completed
    }

    // MARK: - Tests

    /// Motion, finish with preview, undo and redo, sculpt and back, saving, reopening and the return for MacCad.
    @MainActor
    func testEditSaveReopenAndReturn() throws {
        let (app, folder, _) = try prepare()
        defer { app.terminate() }
        let source = folder.appendingPathComponent("test.cadlink"), original = try Data(contentsOf: source)
        var desk = link(source, in: app)
        picture("1 linked", app)

        desk.buttons["Play Motion"].firstMatch.click()
        XCTAssertTrue(desk.buttons["Pause Motion"].firstMatch.waitForExistence(timeout: 10))
        picture("2 in motion", app)
        desk.buttons["Pause Motion"].firstMatch.click()
        XCTAssertTrue(desk.buttons["Play Motion"].firstMatch.waitForExistence(timeout: 10))

        pick(box, in: desk, app: app)
        let roughness = desk.sliders["Roughness"].firstMatch, finish = desk.buttons["macpoly.cadlink.finish"].firstMatch
        let restore = desk.buttons["Restore CAD Finish"].firstMatch
        bring(restore, in: desk)
        enabled(finish, false, "Nothing has changed yet.")
        roughness.adjust(toNormalizedSliderPosition: 0.9)
        expect("Previewing changes", in: desk)
        picture("3 preview", app)
        desk.buttons["Reset"].firstMatch.click()
        XCTAssertTrue(words("Previewing changes", in: desk).waitForNonExistence(timeout: 10))
        enabled(finish, false, "Reset must bring back the finish.")
        roughness.adjust(toNormalizedSliderPosition: 0.9)
        enabled(finish, true, "A changed finish can be applied.")
        finish.click()
        expect("Updated the finish on \(box).", in: desk)
        enabled(restore, true, "The finish is a local change now.")
        menu("Edit", "Undo", in: app)
        enabled(restore, false, "Undo must bring back MacCad's finish.")
        menu("Edit", "Redo", in: app)
        enabled(restore, true, "Redo must bring back the local finish.")

        pick(pad, in: desk, app: app)
        let offset = desk.sliders["Offset in millimeters"].firstMatch, sculpt = desk.buttons["macpoly.cadlink.sculpt"].firstMatch
        bring(sculpt, in: desk)
        offset.adjust(toNormalizedSliderPosition: 0.8)
        enabled(sculpt, true, "A changed offset can be applied.")
        sculpt.click()
        expect("Updated the selected region on \(pad).", in: desk)
        picture("4 sculpted", app)
        let sculpted = folder.appendingPathComponent("Sculpted.cadreturn")
        desk.buttons["macpoly.cadlink.return"].firstMatch.click()
        save(as: "Sculpted", in: folder, app: app)
        XCTAssertTrue(file(sculpted, contains: padID), "The return must hold the new shape.")
        desk.buttons["Zero"].firstMatch.click()
        enabled(sculpt, true, "Zero is a change too.")
        sculpt.click()
        enabled(sculpt, false, "The original shape is the new start.")

        app.typeKey("s", modifierFlags: [.command])
        save(as: "Linked", in: folder, app: app)
        let project = folder.appendingPathComponent("Linked.macpoly")
        XCTAssertTrue(file(project.appendingPathComponent("scene.json"), contains: "cadBinding"), "Saving must keep the link.")
        app.terminate()

        let again = isolatedMacPolyApp()
        defer { again.terminate() }
        again.launch()
        XCTAssertTrue(again.windows.firstMatch.waitForExistence(timeout: 12))
        menu("File", "Open…", in: again)
        choose(project, in: again)
        XCTAssertTrue(again.windows.matching(NSPredicate(format: "title CONTAINS 'Linked'")).firstMatch.waitForExistence(timeout: 60))
        menu("File", "MacCad Live Link", in: again)
        desk = panel("MacCad Live Link", in: again)
        XCTAssertTrue(desk.waitForExistence(timeout: 20), "A linked project must show its panel without asking for a file.")
        expect("3 parts", in: desk)
        XCTAssertTrue(desk.buttons["Choose Snapshot…"].firstMatch.exists, "The project must not remember the path.")
        pick(box, in: desk, app: again)
        enabled(desk.buttons["Restore CAD Finish"].firstMatch, true, "The finish must survive saving and opening.")
        picture("5 reopened", again)

        let back = folder.appendingPathComponent("Back.cadreturn")
        desk.buttons["macpoly.cadlink.return"].firstMatch.click()
        save(as: "Back", in: folder, app: again)
        XCTAssertTrue(file(back, contains: boxID), "The return must hold the finish.")
        XCTAssertNil(try Data(contentsOf: back).range(of: Data(padID.utf8)), "A shape set back to zero is no change.")
        XCTAssertEqual(try Data(contentsOf: source), original, "MacCad's file must stay as it was.")
    }

    /// A new revision written over the file must arrive by itself.
    @MainActor
    func testWatchingBringsInANewRevision() throws {
        let (app, folder, later) = try prepare()
        defer { app.terminate() }
        let source = folder.appendingPathComponent("test.cadlink")
        let desk = link(source, in: app)
        expect("Revision BEF0BEF0", in: desk)
        desk.switches.firstMatch.click()
        try Data(contentsOf: later).write(to: source, options: .atomic)
        expect("Revision 7EA17EA1", in: desk, timeout: 60)
        pick(box, in: desk, app: app)
        expect("67%", in: desk)
        picture("6 new revision", app)
    }

    /// The studio comes in one step, opens the render preview and leaves with one Undo.
    @MainActor
    func testStudioOpensThePreviewAndUndoRemovesIt() throws {
        let (app, folder, _) = try prepare()
        defer { app.terminate() }
        let desk = link(folder.appendingPathComponent("test.cadlink"), in: app)
        let studio = desk.descendants(matching: .any)["macpoly.cadlink.studio"].firstMatch
        XCTAssertTrue(studio.waitForExistence(timeout: 5))
        studio.click()
        let landscape = app.menuItems["Landscape"].firstMatch
        XCTAssertTrue(landscape.waitForExistence(timeout: 5))
        landscape.click()
        let preview = panel("Render Preview", in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 40))
        Thread.sleep(forTimeInterval: 12) // Long enough for a first picture, short enough for the graphics chip.
        let item = XCTAttachment(screenshot: preview.screenshot())
        item.name = "7 studio"
        item.lifetime = .keepAlways
        add(item)
        preview.buttons[XCUIIdentifierCloseWindow].click()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 10))
        XCTAssertFalse(studio.exists, "The studio is still set up.")
        menu("Edit", "Undo", in: app)
        XCTAssertTrue(studio.waitForExistence(timeout: 20), "Undo must remove the whole studio.")
    }

    /// A file that is no snapshot is refused in plain words, and no empty window stays behind.
    @MainActor
    func testABrokenFileOpensNoWindow() throws {
        let (app, folder, _) = try prepare()
        defer { app.terminate() }
        let broken = folder.appendingPathComponent("broken.cadlink"), windows = app.windows.count
        try Data("{\"version\":1}".utf8).write(to: broken)
        menu("File", "MacCad Live Link", in: app)
        choose(broken, in: app)
        XCTAssertTrue(words("isn’t a MacCad snapshot", in: app).waitForExistence(timeout: 20))
        app.buttons["OK"].firstMatch.click()
        XCTAssertTrue(words("isn’t a MacCad snapshot", in: app).waitForNonExistence(timeout: 10))
        XCTAssertFalse(panel("MacCad Live Link", in: app).waitForExistence(timeout: 2))
        XCTAssertEqual(app.windows.count, windows, "No window may open for a broken file.")
    }
}
