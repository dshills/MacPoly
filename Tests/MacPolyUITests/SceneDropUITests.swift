import AppKit
import XCTest

extension XCTestCase {
    /// Reveal one disposable file in Finder. A filename field can extend far beyond
    /// the actual name in list view. Start on the icon, or on the name itself.
    @MainActor
    func dragFinderFile(_ source: URL, to destinations: [CGPoint], in app: XCUIApplication) throws {
        let folder = temporaryLocation()
        let staged = folder.appendingPathComponent(source.lastPathComponent)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: staged)
        NSWorkspace.shared.activateFileViewerSelecting([staged])
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        let window = finder.windows.matching(NSPredicate(format: "title == %@ OR identifier CONTAINS %@",
                                                         folder.lastPathComponent, folder.lastPathComponent)).firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10), "Finder must show the fixture folder.")
        defer {
            if window.exists {
                finder.activate()
                window.buttons[XCUIIdentifierCloseWindow].firstMatch.click()
            }
            app.activate()
        }

        // Move only our own Finder window if it obscures every proposed landing.
        func exposedPoint() -> CGPoint? {
            let covered = window.frame.insetBy(dx: -20, dy: -20)
            return destinations.first { !covered.contains($0) }
        }
        if exposedPoint() == nil, let right = destinations.max(by: { $0.x < $1.x }) {
            let bar = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 8))
            bar.click(forDuration: 0.2, thenDragTo: bar.withOffset(CGVector(dx: right.x - window.frame.maxX - 60, dy: 0)))
        }
        let target = try XCTUnwrap(exposedPoint(), "Finder must leave the drop destination free.")
        let stem = staged.deletingPathExtension().lastPathComponent
        let named = NSPredicate(format: "identifier BEGINSWITH %@ OR label BEGINSWITH %@ OR value BEGINSWITH %@ OR title BEGINSWITH %@",
                                stem, stem, stem, stem)
        // Column view also exposes the filename in its preview and path bar.
        // Those static labels cannot start a drag, even when they are hittable.
        let name = window.textFields.matching(named).firstMatch
        let hasName = name.waitForExistence(timeout: 5) && name.isHittable
        let file = hasName ? name : window.images.matching(named).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 5) && file.isHittable,
                      "Finder must expose a draggable filename or file icon for \(source.lastPathComponent).")
        let frame = file.frame
        let dx = hasName ? min(frame.width / 2, 12) : frame.width / 2
        let bounds = window.frame
        XCTAssertTrue(bounds.contains(CGPoint(x: frame.minX + dx, y: frame.midY)))
        // Resolve both points against the same window. Re-querying the file
        // during the gesture also walks the full preview hierarchy each time.
        let origin = window.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: frame.minX + dx - bounds.minX, dy: frame.midY - bounds.minY))
        let end = origin.withOffset(CGVector(dx: target.x - bounds.minX, dy: target.y - bounds.minY))
        print("Dragging \(staged.lastPathComponent) from Finder \(file.elementType) \(frame) to \(target), window \(bounds)")
        start.hover()
        start.click(forDuration: 0.12, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
    }
}

/// Drags a file from a Finder window, the way most people bring something in.
final class SceneDropUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testAFileFromFinderDropsOnTheImportWindow() throws {
        let sample = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "motion", withExtension: "usda"))
        let app = isolatedMacPolyApp()
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
        app.menuBars.menuBarItems["File"].click()
        app.menuItems["Import…"].click()
        let choose = app.buttons["macpoly.exchange.chooseFile"].firstMatch, cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        // Aim into the empty drop area on either side of Choose Files.
        let middle = choose.frame.midX, right = cancel.frame.midX
        try dragFinderFile(sample, to: [right, 2 * middle - right].map { CGPoint(x: $0, y: choose.frame.midY) }, in: app)

        let contents = app.descendants(matching: .any).matching(identifier: "macpoly.exchange.importContents").firstMatch
        XCTAssertTrue(contents.waitForExistence(timeout: 20), "The window must say what the dropped file holds.")
        let confirm = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'macpoly.exchange.confirmImport'")).firstMatch
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: confirm)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: 10), .completed, "The dropped file must be ready to import.")
    }
}
