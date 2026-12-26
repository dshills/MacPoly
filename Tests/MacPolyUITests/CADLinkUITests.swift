import XCTest

/// Only decode the metadata needed to locate parts and verify the UI. The camera
/// snapshots stay outside the repository and are never passed to the app directly.
private struct LinkPair {
    struct Snapshot: Decodable {
        struct Part: Decodable {
            struct Finish: Decodable { let metallic, roughness: Double }
            let id: UUID
            let name: String
            let editable: Bool
            let finish: Finish
        }
        let linkID, revision: UUID
        let parts: [Part]

        var summary: String { "\(parts.count) parts  ·  Revision \(revision.uuidString.prefix(8))" }

        func part(_ name: String) throws -> Part {
            let matches = parts.filter { $0.name == name }
            return try XCTUnwrap(matches.count == 1 ? matches.first : nil, "Expected one part named \(name)")
        }
    }

    let before, later: Data
    let first, next: Snapshot
    let fixed, sculptable: Snapshot.Part
    let originalMetallic, updatedMetallic: String

    init(camera: Bool) throws {
        let folder: URL
        if camera {
            guard let path = ProcessInfo.processInfo.environment["MACPOLY_CADLINK_FOLDER"], !path.isEmpty else {
                throw XCTSkip("Set TEST_RUNNER_MACPOLY_CADLINK_FOLDER to the private Argento II snapshots.")
            }
            folder = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            folder = try XCTUnwrap(Bundle(for: CADLinkUITests.self).resourceURL)
        }
        before = try Data(contentsOf: folder.appendingPathComponent("Before.cadlink"))
        later = try Data(contentsOf: folder.appendingPathComponent("Teal.cadlink"))
        first = try JSONDecoder().decode(Snapshot.self, from: before)
        next = try JSONDecoder().decode(Snapshot.self, from: later)
        fixed = try first.part(camera ? "Magnesium deck" : "Box")
        sculptable = try first.part(camera ? "Palm rest" : "Pad")
        let updated = try next.part(fixed.name)
        let percent = FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(0))
        originalMetallic = fixed.finish.metallic.formatted(percent)
        updatedMetallic = updated.finish.metallic.formatted(percent)
        XCTAssertEqual(first.linkID, next.linkID, "Use two revisions of the same assembly.")
        XCTAssertNotEqual(first.revision.uuidString.prefix(8), next.revision.uuidString.prefix(8))
        XCTAssertFalse(fixed.editable)
        XCTAssertTrue(sculptable.editable)
        XCTAssertEqual(fixed.id, updated.id)
        XCTAssertEqual(sculptable.id, try next.part(sculptable.name).id)
        XCTAssertNotEqual(originalMetallic, updatedMetallic)
    }
}

/// Run the same steps on the bundled box and, when supplied, a real camera.
final class CADLinkUITests: XCTestCase {
    // MARK: - Steps

    @MainActor
    private func prepare(_ pair: LinkPair) throws -> (app: XCUIApplication, folder: URL) {
        continueAfterFailure = false
        let folder = temporaryLocation()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try pair.before.write(to: folder.appendingPathComponent("test.cadlink"), options: .withoutOverwriting)
        let app = isolatedMacPolyApp()
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 12))
        return (app, folder)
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
    private func link(_ file: URL, pair: LinkPair, in app: XCUIApplication) -> XCUIElement {
        menu("File", "MacCad Live Link", in: app)
        choose(file, in: app)
        let desk = panel("MacCad Live Link", in: app)
        XCTAssertTrue(desk.waitForExistence(timeout: 20))
        expect(pair.first.summary, in: desk, timeout: 90)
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

    private struct Review: Decodable {
        struct Edit: Decodable {
            struct Finish: Decodable { let roughness: Double }
            let id: UUID
            let finish: Finish?
            let positions: [Double]?
        }
        let linkID, revision: UUID
        let edits: [Edit]
    }

    private func checkReturn(_ url: URL, pair: LinkPair, sculpted: Bool) throws {
        XCTAssertTrue(file(url, contains: "edits"), "Expected a CAD review file")
        let review = try JSONDecoder().decode(Review.self, from: Data(contentsOf: url))
        XCTAssertEqual(review.linkID, pair.first.linkID)
        XCTAssertEqual(review.revision, pair.first.revision)
        XCTAssertEqual(review.edits.count, sculpted ? 2 : 1)
        let fixed = try XCTUnwrap(review.edits.first { $0.id == pair.fixed.id })
        XCTAssertNotEqual(try XCTUnwrap(fixed.finish).roughness, pair.fixed.finish.roughness, accuracy: 0.001)
        XCTAssertNil(fixed.positions, "A protected part can only change finish.")
        if sculpted {
            let pad = try XCTUnwrap(review.edits.first { $0.id == pair.sculptable.id })
            XCTAssertFalse(try XCTUnwrap(pad.positions).isEmpty)
            XCTAssertNil(pad.finish)
        }
    }

    // MARK: - Tests

    @MainActor func testEditSaveReopenAndReturn() throws { try edit(LinkPair(camera: false)) }
    @MainActor func testWatchingBringsInANewRevision() throws { try watch(LinkPair(camera: false)) }
    @MainActor func testStudioOpensThePreviewAndUndoRemovesIt() throws { try studioPreview(LinkPair(camera: false)) }

    @MainActor func testCameraEditSaveReopenAndReturn() throws { try edit(LinkPair(camera: true)) }
    @MainActor func testCameraWatchingBringsInANewRevision() throws { try watch(LinkPair(camera: true)) }
    @MainActor func testCameraStudioPreviewAndUndo() throws { try studioPreview(LinkPair(camera: true)) }

    /// Motion, finish with preview, undo and redo, sculpt and back, saving, reopening and the return for MacCad.
    @MainActor
    private func edit(_ pair: LinkPair) throws {
        let (app, folder) = try prepare(pair)
        defer { app.terminate() }
        let source = folder.appendingPathComponent("test.cadlink")
        var desk = link(source, pair: pair, in: app)
        picture("1 linked", app)

        desk.buttons["Play Motion"].firstMatch.click()
        XCTAssertTrue(desk.buttons["Pause Motion"].firstMatch.waitForExistence(timeout: 10))
        picture("2 in motion", app)
        desk.buttons["Pause Motion"].firstMatch.click()
        XCTAssertTrue(desk.buttons["Play Motion"].firstMatch.waitForExistence(timeout: 10))

        pick(pair.fixed.name, in: desk, app: app)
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
        expect("Updated the finish on \(pair.fixed.name).", in: desk)
        enabled(restore, true, "The finish is a local change now.")
        menu("Edit", "Undo", in: app)
        enabled(restore, false, "Undo must bring back MacCad's finish.")
        menu("Edit", "Redo", in: app)
        enabled(restore, true, "Redo must bring back the local finish.")

        pick(pair.sculptable.name, in: desk, app: app)
        let offset = desk.sliders["Offset in millimeters"].firstMatch, sculpt = desk.buttons["macpoly.cadlink.sculpt"].firstMatch
        bring(sculpt, in: desk)
        offset.adjust(toNormalizedSliderPosition: 0.8)
        enabled(sculpt, true, "A changed offset can be applied.")
        sculpt.click()
        expect("Updated the selected region on \(pair.sculptable.name).", in: desk)
        picture("4 sculpted", app)
        let sculpted = folder.appendingPathComponent("Sculpted.cadreturn")
        desk.buttons["macpoly.cadlink.return"].firstMatch.click()
        save(as: "Sculpted", in: folder, app: app)
        try checkReturn(sculpted, pair: pair, sculpted: true)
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
        expect(pair.first.summary, in: desk)
        XCTAssertTrue(desk.buttons["Choose Snapshot…"].firstMatch.exists, "The project must not remember the path.")
        pick(pair.fixed.name, in: desk, app: again)
        enabled(desk.buttons["Restore CAD Finish"].firstMatch, true, "The finish must survive saving and opening.")
        picture("5 reopened", again)

        let back = folder.appendingPathComponent("Back.cadreturn")
        desk.buttons["macpoly.cadlink.return"].firstMatch.click()
        save(as: "Back", in: folder, app: again)
        try checkReturn(back, pair: pair, sculpted: false)
        XCTAssertEqual(try Data(contentsOf: source), pair.before, "MacCad's file must stay as it was.")
    }

    /// A new revision written over the file must arrive by itself.
    @MainActor
    private func watch(_ pair: LinkPair) throws {
        let (app, folder) = try prepare(pair)
        defer { app.terminate() }
        let source = folder.appendingPathComponent("test.cadlink")
        let desk = link(source, pair: pair, in: app)
        // Watch a part already on screen. The incoming revision must update its
        // finish in place, without reselecting it while the menu is rebuilding.
        let selected = desk.popUpButtons["macpoly.cadlink.part"].firstMatch
        enabled(selected, true, "The list of parts must be ready.")
        selected.click()
        // Typing into a very large menu can exceed AppKit's type-ahead interval.
        let item = app.menuItems[pair.fixed.name].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 20), pair.fixed.name)
        item.click()
        expect(pair.originalMetallic, in: desk)
        XCTAssertEqual(selected.value as? String, pair.fixed.name)
        desk.switches.firstMatch.click()
        try pair.later.write(to: source, options: .atomic)
        expect(pair.next.summary, in: desk, timeout: 60)
        expect(pair.updatedMetallic, in: desk)
        XCTAssertEqual(selected.value as? String, pair.fixed.name)
        picture("6 new revision", app)
    }

    /// The studio comes in one step, opens the render preview and leaves with one Undo.
    @MainActor
    private func studioPreview(_ pair: LinkPair) throws {
        let (app, folder) = try prepare(pair)
        defer { app.terminate() }
        let desk = link(folder.appendingPathComponent("test.cadlink"), pair: pair, in: app)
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
        let (app, folder) = try prepare(LinkPair(camera: false))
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
