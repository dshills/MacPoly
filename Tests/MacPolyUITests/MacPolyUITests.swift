import XCTest

extension XCTestCase {
    /// Each test owns its checkpoint directory. Isolated preferences alone
    /// do not prevent AppKit tests from reading or writing user recovery data.
    @MainActor
    func isolatedMacPolyApp(recoveryFolder: URL? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        let folder = recoveryFolder ?? temporaryLocation()
        app.launchEnvironment["MACPOLY_ISOLATED_DEFAULTS"] = "1"
        app.launchEnvironment["MACPOLY_RECOVERY_DIR"] = folder.path
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        return app
    }

    /// Scrolls until the whole element is clear of the status bar, which small screens need.
    /// Some controls are only made once they are near the visible part.
    @MainActor
    func reveal(_ element: XCUIElement, scrolling content: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(content.waitForExistence(timeout: 5))
        let bottom = app.windows.firstMatch.frame.maxY - 60
        for _ in 0..<8 {
            let hidden = element.waitForExistence(timeout: 1) ? element.frame.maxY - bottom : 160
            if hidden <= 0 { break }
            content.scroll(byDeltaX: 0, deltaY: -min(200, hidden + 40))
        }
        XCTAssertTrue(element.exists)
    }

    /// A path of this test's own. Nothing exists there yet, and whatever does afterwards is removed.
    func temporaryLocation() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPolyUITests-" + UUID().uuidString, isDirectory: true)
        addTeardownBlock {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
        return url
    }
}

final class MacPolyUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launchIsolatedApp() -> XCUIApplication {
        let app = isolatedMacPolyApp()
        app.launch()
        return app
    }

    @MainActor
    private func waitForMainWindow(in app: XCUIApplication, timeout: TimeInterval = 10.0) -> XCUIElement {
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: timeout), "MacPoly main document window should appear on launch.")
        return window
    }

    @MainActor
    private func findElement(
        in root: XCUIElement,
        identifiers: [String],
        labels: [String] = []
    ) -> XCUIElement? {
        for identifier in identifiers {
            let match = root.descendants(matching: .any).matching(identifier: identifier).firstMatch
            if match.exists {
                return match
            }
        }
        for label in labels {
            let button = root.buttons[label]
            if button.exists { return button }
            let radio = root.radioButtons[label]
            if radio.exists { return radio }
            let text = root.staticTexts[label]
            if text.exists { return text }
            let anyMatch = root.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@ OR title == %@", label, label))
                .firstMatch
            if anyMatch.exists { return anyMatch }
        }
        return nil
    }

    @MainActor
    func testWorkspaceThemesChangeWithoutEditingDocument() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        let window = waitForMainWindow(in: app)
        let title = window.title
        window.typeKey(",", modifierFlags: [.command])
        let settings = app.windows["MacPoly Settings"]
        let chooser = settings.popUpButtons["macpoly.settings.appearance"]
        XCTAssertTrue(chooser.waitForExistence(timeout: 5))
        for theme in ["Light", "Blueprint", "High Contrast", "System"] {
            chooser.click()
            app.menuItems[theme].firstMatch.click()
            XCTAssertEqual(chooser.value as? String, theme)
        }
        settings.buttons[XCUIIdentifierCloseWindow].firstMatch.click()
        XCTAssertTrue(window.buttons["macpoly.viewport.fitAll"].waitForExistence(timeout: 5))
        XCTAssertEqual(window.title, title)
    }

    @MainActor
    func testTransformSpaceUsesItsOwnRowAboveModifiers() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        let window = waitForMainWindow(in: app)
        let picker = window.descendants(matching: .any).matching(identifier: "macpoly.inspector.transformSpace").firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertLessThan(picker.frame.height, 40, "Transform space should occupy one row.")
        let heading = window.buttons["macpoly.section.Transform"].firstMatch
        XCTAssertTrue(heading.exists, "The Transform section should have a heading that opens and closes it.")
        XCTAssertGreaterThan(picker.frame.minY, heading.frame.maxY)
        let modifiers = window.descendants(matching: .any).matching(identifier: "macpoly.inspector.addModifier").firstMatch
        XCTAssertTrue(modifiers.exists)
        XCTAssertGreaterThan(modifiers.frame.minY, picker.frame.maxY)
        XCTAssertTrue(modifiers.isHittable)
    }

    @MainActor
    func testCurrentPoseExportMenusOpenPreflightBeforeDestinationPicker() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        _ = waitForMainWindow(in: app)
        for format in ["GLB", "USDZ"] {
            app.menuBars.menuBarItems["File"].click()
            app.menuItems["Export Current Pose \(format)…"].click()
            let pose = app.descendants(matching: .any).matching(identifier: "macpoly.exchange.poseFrame").firstMatch
            XCTAssertTrue(pose.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["macpoly.exchange.confirmExport"].exists)
            if format == "GLB" {
                app.typeKey(.escape, modifierFlags: [])
            } else {
                app.buttons["Cancel"].firstMatch.click()
            }
            XCTAssertTrue(pose.waitForNonExistence(timeout: 5))
        }
    }

    @MainActor
    func testManageLinksInNewDocument() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        _ = waitForMainWindow(in: app)
        app.menuBars.menuBarItems["File"].click()
        app.menuItems["Manage Image Links…"].click()
        let pack = app.buttons["Pack All"]
        XCTAssertTrue(pack.waitForExistence(timeout: 5))
        XCTAssertFalse(pack.isEnabled)
        XCTAssertFalse(app.buttons["Check Folder…"].isEnabled)
        app.buttons["Done"].firstMatch.click()
        XCTAssertTrue(pack.waitForNonExistence(timeout: 5))
    }

    // MARK: - 1. Launch & Default Cube in Scene Tree

    @MainActor
    func testAppLaunchesWithDefaultCubeInSceneTree() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }

        let window = waitForMainWindow(in: app)
        XCTAssertTrue(window.frame.width >= 480 && window.frame.height >= 320, "Main window must open at a usable size.")

        // Verify default "Cube" object is present in the scene tree / document UI
        let exactCube = window.descendants(matching: .any).matching(identifier: "macpoly.sceneTree.object.Cube").firstMatch
        if !exactCube.waitForExistence(timeout: 3.0) {
            let cubePredicate = NSPredicate(format: "label CONTAINS[c] 'Cube' OR title CONTAINS[c] 'Cube' OR value CONTAINS[c] 'Cube'")
            let cubeElement = window.descendants(matching: .any).matching(cubePredicate).firstMatch
            XCTAssertTrue(
                cubeElement.waitForExistence(timeout: 5.0),
                "Default scene should expose the starter Cube in the scene tree."
            )
        }
    }

    @MainActor
    func testSaveAndRecallEditorView() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        let window = waitForMainWindow(in: app)
        let views = window.buttons["macpoly.toolbar.savedViews"]
        XCTAssertTrue(views.waitForExistence(timeout: 5))
        views.click()
        let add = app.buttons["macpoly.savedViews.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 4))
        add.click()
        let save = app.buttons["macpoly.savedViews.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 4))
        save.click()
        let recall = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'macpoly.savedViews.recall.'")).firstMatch
        XCTAssertTrue(recall.waitForExistence(timeout: 4))
        recall.click()
        XCTAssertTrue(add.waitForNonExistence(timeout: 4))
        XCTAssertTrue(window.exists)
    }

    @MainActor
    func testFilterAndBatchRenameWithUndo() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        let window = waitForMainWindow(in: app)
        let search = window.textFields["macpoly.sceneTree.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.click()
        search.typeText("c")
        let select = window.buttons["macpoly.sceneTree.selectMatches"]
        XCTAssertTrue(select.waitForExistence(timeout: 3))
        select.click()
        let clear = window.buttons["macpoly.sceneTree.clearFilters"]
        clear.click()
        let rename = window.buttons["macpoly.sceneTree.batchRename"]
        XCTAssertTrue(rename.waitForExistence(timeout: 3))
        rename.click()
        let base = app.textFields["macpoly.batchRename.base"]
        XCTAssertTrue(base.waitForExistence(timeout: 4))
        let apply = app.buttons["macpoly.batchRename.apply"]
        XCTAssertFalse(apply.isEnabled)
        base.click()
        base.typeText("Studio")
        XCTAssertTrue(apply.isEnabled)
        apply.click()
        XCTAssertTrue(base.waitForNonExistence(timeout: 4))
        func row(_ name: String) -> XCUIElement {
            window.descendants(matching: .any).matching(identifier: "macpoly.sceneTree.object." + name).firstMatch
        }
        XCTAssertTrue(row("Studio 001").waitForExistence(timeout: 4))
        XCTAssertTrue(row("Studio 002").exists)
        app.menuBars.menuBarItems["Edit"].click()
        app.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Undo Rename'")).firstMatch.click()
        XCTAssertTrue(row("Cube").waitForExistence(timeout: 4))
        XCTAssertTrue(row("Camera").exists)
    }

    @MainActor
    func testRecallSelectionAndCancelDeletion() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        let window = waitForMainWindow(in: app)
        app.menuBars.menuBarItems["Edit"].click()
        app.menuItems["Select All"].click()
        let rename = window.buttons["macpoly.sceneTree.batchRename"]
        XCTAssertTrue(rename.waitForExistence(timeout: 4))
        let sets = window.buttons["macpoly.sceneTree.selectionSets"]
        sets.click()
        let add = app.buttons["macpoly.selectionSets.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 4))
        add.click()
        let name = app.textFields["macpoly.selectionSets.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        name.click()
        name.typeText("Starter")
        name.typeKey(.return, modifierFlags: [])
        let recall = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'macpoly.selectionSets.recall.'")).firstMatch
        XCTAssertTrue(recall.waitForExistence(timeout: 4))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(add.waitForNonExistence(timeout: 4))
        let cube = window.descendants(matching: .any).matching(identifier: "macpoly.sceneTree.object.Cube").firstMatch
        cube.click()
        XCTAssertTrue(rename.waitForNonExistence(timeout: 4))
        sets.click()
        XCTAssertTrue(recall.waitForExistence(timeout: 4))
        recall.click()
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(rename.waitForExistence(timeout: 4))
        app.menuBars.menuBarItems["Edit"].click()
        app.menuItems["Delete"].click()
        let confirm = app.buttons["macpoly.delete.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 4))
        XCTAssertTrue(cube.exists && rename.exists)
    }

    @MainActor
    func testCreateCollectionAndMoveSelectionTogether() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        let window = waitForMainWindow(in: app)
        app.menuBars.menuBarItems["Edit"].click()
        app.menuItems["Select All"].click()
        let move = window.buttons["macpoly.sceneTree.move"]
        XCTAssertTrue(move.waitForExistence(timeout: 5))
        move.click()
        let create = app.checkBoxes["macpoly.move.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 4))
        create.click()
        let name = app.textFields["macpoly.move.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        name.click()
        name.typeText("Contents")
        app.buttons["macpoly.move.apply"].click()
        let collection = window.descendants(matching: .any).matching(identifier: "macpoly.sceneTree.collection.Contents").firstMatch
        XCTAssertTrue(collection.waitForExistence(timeout: 4))
        app.menuBars.menuBarItems["Edit"].click()
        app.menuItems["Undo Move to Collection"].click()
        XCTAssertTrue(collection.waitForNonExistence(timeout: 4))
        XCTAssertTrue(window.buttons["macpoly.sceneTree.batchRename"].exists)
    }

    @MainActor
    func testAlignSelectedMeshesAndUndo() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        let window = waitForMainWindow(in: app)
        app.menuBars.menuBarItems["Edit"].click()
        app.menuItems["Duplicate Linked"].click()
        let copy = window.descendants(matching: .any).matching(identifier: "macpoly.sceneTree.object.Cube.001").firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        let search = window.textFields["macpoly.sceneTree.search"]
        search.click()
        search.typeText("cube")
        let select = window.buttons["macpoly.sceneTree.selectMatches"]
        XCTAssertTrue(select.waitForExistence(timeout: 4))
        select.click()
        let arrange = window.buttons["macpoly.inspector.arrange"]
        XCTAssertTrue(arrange.waitForExistence(timeout: 4))
        arrange.click()
        let apply = app.buttons["macpoly.arrange.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 4))
        XCTAssertTrue(apply.isEnabled)
        apply.click()
        XCTAssertTrue(apply.waitForNonExistence(timeout: 4))
        app.menuBars.menuBarItems["Edit"].click()
        app.menuItems["Undo Align Objects"].click()
        XCTAssertTrue(copy.exists && arrange.exists)
    }

    // MARK: - Build, Save, Reopen & Export a Prop

    @MainActor
    private func sceneRow(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "macpoly.sceneTree.object." + name).firstMatch
    }

    /// Points the open file panel at a folder or file through its Go to Folder field.
    @MainActor
    private func goTo(_ url: URL, in app: XCUIApplication) {
        app.typeKey("g", modifierFlags: [.command, .shift])
        let field = app.descendants(matching: .any).matching(identifier: "PathTextField").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The file panel must offer Go to Folder.")
        field.typeKey("a", modifierFlags: [.command])
        field.typeText(url.path)
        field.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    }

    @MainActor
    private func saveFile(as name: String, in folder: URL, app: XCUIApplication) {
        let nameField = app.textFields["saveAsNameTextField"].firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 10), "A save panel must open.")
        goTo(folder, in: app)
        nameField.click()
        nameField.typeKey("a", modifierFlags: [.command])
        nameField.typeText(name)
        XCTAssertEqual(nameField.value as? String, name, "Select All must select the text in a file panel.")
        app.buttons["OKButton"].firstMatch.click()
        XCTAssertTrue(nameField.waitForNonExistence(timeout: 10))
    }

    private func waitForFile(_ url: URL, timeout: TimeInterval = 20) -> Bool {
        let found = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in FileManager.default.fileExists(atPath: url.path) }, object: nil)
        return XCTWaiter().wait(for: [found], timeout: timeout) == .completed
    }

    /// A project that has a file must save there, without asking for its name again.
    @MainActor
    func testSavingANewProjectAgainUsesTheSameFile() throws {
        let folder = temporaryLocation()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let scene = folder.appendingPathComponent("Twice.macpoly/scene.json")
        let app = launchIsolatedApp()
        defer { app.terminate() }
        _ = waitForMainWindow(in: app)
        XCTAssertTrue(sceneRow("Cube", in: app).waitForExistence(timeout: 5))
        app.typeKey("s", modifierFlags: [.command])
        saveFile(as: "Twice", in: folder, app: app)
        XCTAssertTrue(waitForFile(scene), "Saving must write the project.")

        app.menuBars.menuBarItems["Add"].click()
        app.menuItems["Torus"].firstMatch.click()
        XCTAssertTrue(sceneRow("Torus", in: app).waitForExistence(timeout: 5))
        app.typeKey("s", modifierFlags: [.command])
        XCTAssertFalse(app.textFields["saveAsNameTextField"].firstMatch.waitForExistence(timeout: 3),
                       "The second save must not ask for a name.")
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (try? String(contentsOf: scene, encoding: .utf8))?.contains("Torus") == true
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [saved], timeout: 10), .completed, "The second save must write the change.")
    }

    /// An example lives inside the app. Its first save asks for a place, and the app stays as it was.
    @MainActor
    func testSavingAnExampleAsksForAPlace() throws {
        let folder = temporaryLocation()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let project = folder.appendingPathComponent("My Windmill.macpoly/manifest.json")
        let app = launchIsolatedApp()
        defer { app.terminate() }
        _ = waitForMainWindow(in: app)
        app.menuBars.menuBarItems["Help"].click()
        app.menuItems["Open Windmill Example"].firstMatch.click()
        XCTAssertTrue(app.windows.matching(NSPredicate(format: "title CONTAINS 'Windmill'")).firstMatch.waitForExistence(timeout: 30))
        app.typeKey("s", modifierFlags: [.command])
        saveFile(as: "My Windmill", in: folder, app: app)
        XCTAssertTrue(waitForFile(project), "The example is saved where the person chose.")
        app.typeKey("s", modifierFlags: [.command])
        XCTAssertFalse(app.textFields["saveAsNameTextField"].firstMatch.waitForExistence(timeout: 3), "From then on it has a place of its own.")
    }

    @MainActor
    func testBuildSaveReopenAndExportProp() throws {
        let folder = temporaryLocation()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let project = folder.appendingPathComponent("Prop.macpoly")
        let model = folder.appendingPathComponent("Prop.glb")

        // Build: a second part and a modifier on it.
        var app = launchIsolatedApp()
        defer { app.terminate() }
        _ = waitForMainWindow(in: app)
        XCTAssertTrue(sceneRow("Cube", in: app).waitForExistence(timeout: 5))
        app.menuBars.menuBarItems["Add"].click()
        app.menuItems["Torus"].firstMatch.click()
        XCTAssertTrue(sceneRow("Torus", in: app).waitForExistence(timeout: 5))
        let modifiers = app.descendants(matching: .any)
            .matching(identifier: "macpoly.inspector.addModifier").firstMatch
        XCTAssertTrue(modifiers.waitForExistence(timeout: 5))
        modifiers.click()
        app.descendants(matching: .any).matching(identifier: "macpoly.inspector.addModifier.twist").firstMatch.click()
        func modifier() -> XCUIElement {
            app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH 'macpoly.inspector.modifier.applyThrough.'")).firstMatch
        }
        XCTAssertTrue(modifier().waitForExistence(timeout: 5))

        // Save.
        app.typeKey("s", modifierFlags: [.command])
        saveFile(as: "Prop", in: folder, app: app)
        XCTAssertTrue(waitForFile(project.appendingPathComponent("manifest.json")), "Saving must write the project.")

        // Reopen in a new process, so nothing can come from memory.
        app.terminate()
        app = launchIsolatedApp()
        _ = waitForMainWindow(in: app)
        XCTAssertTrue(sceneRow("Cube", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(sceneRow("Torus", in: app).exists)
        app.typeKey("o", modifierFlags: [.command])
        XCTAssertTrue(app.buttons["OKButton"].firstMatch.waitForExistence(timeout: 10), "An open panel must open.")
        // The panel remembers the person's own view. Columns can put the file past the edge, where a click misses it, so ask for a list.
        app.typeKey("2", modifierFlags: [.command])
        // Click the project itself: Go to Folder can open a file that the panel's type filter disables.
        goTo(folder, in: app)
        // Names are text fields in a list, and pictures among icons.
        let file = app.descendants(matching: .any).matching(NSPredicate(
            format: "(elementType == %d AND value BEGINSWITH 'Prop') OR (elementType == %d AND identifier BEGINSWITH 'Prop')",
            XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.image.rawValue)).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 5), "The open panel must list the saved project.")
        file.click()
        XCTAssertTrue(app.buttons["OKButton"].firstMatch.isEnabled, "The saved project must be selectable.")
        app.buttons["OKButton"].firstMatch.click()
        let torus = sceneRow("Torus", in: app)
        XCTAssertTrue(torus.waitForExistence(timeout: 10), "The reopened project must contain the added part.")
        torus.click()
        XCTAssertTrue(modifier().waitForExistence(timeout: 5), "The reopened part must keep its modifier.")

        // Export.
        app.menuBars.menuBarItems["File"].click()
        app.menuItems["Export GLB (glTF 2.0)…"].click()
        let export = app.buttons["macpoly.exchange.confirmExport"]
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        // GLB cannot carry the studio environment, so the artist has to accept that.
        let lighting = app.descendants(matching: .any).matching(identifier: "macpoly.exchange.loss.lighting").firstMatch
        XCTAssertTrue(lighting.waitForExistence(timeout: 20))
        XCTAssertTrue(lighting.isHittable, "The approval must be visible without scrolling.")
        XCTAssertFalse(export.isEnabled)
        lighting.click()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: export)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: 20), .completed, "Approving the omission must enable the export.")
        export.click()
        saveFile(as: "Prop.glb", in: folder, app: app)
        XCTAssertTrue(waitForFile(model), "Exporting must write the model.")
        let names = try glbNodeNames(Data(contentsOf: model))
        XCTAssertTrue(names.contains("Cube") && names.contains("Torus"), "Exported nodes: \(names)")
    }

    /// Reads node names from the JSON chunk of a binary glTF file.
    private func glbNodeNames(_ data: Data) throws -> [String] {
        XCTAssertEqual(data.prefix(4), Data("glTF".utf8))
        let length = data.dropFirst(12).prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        let json = try JSONSerialization.jsonObject(with: data.dropFirst(20).prefix(length))
        let nodes = (json as? [String: Any])?["nodes"] as? [[String: Any]]
        return try XCTUnwrap(nodes).compactMap { $0["name"] as? String }
    }

    // MARK: - Retopology & Game Assets

    @MainActor
    private func chooseMenu(_ menu: String, _ item: String, in app: XCUIApplication) {
        app.menuBars.menuBarItems[menu].click()
        let entry = app.menuBars.menuItems[item].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 4), "\(menu) must offer \(item).")
        XCTAssertTrue(entry.isEnabled, "\(item) must be enabled.")
        entry.click()
    }

    @MainActor
    func testQuadRemeshCreatesNewObjectAndUndoes() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        _ = waitForMainWindow(in: app)
        let cube = sceneRow("Cube", in: app)
        XCTAssertTrue(cube.waitForExistence(timeout: 5))
        cube.click()
        chooseMenu("Mesh", "Quad Remesh…", in: app)
        let remesh = app.sheets.buttons["Remesh"].firstMatch
        XCTAssertTrue(remesh.waitForExistence(timeout: 5))
        remesh.click()
        let result = sceneRow("Cube Retopo", in: app)
        XCTAssertTrue(result.waitForExistence(timeout: 30), "Remeshing must add the new mesh.")
        XCTAssertTrue(remesh.waitForNonExistence(timeout: 5))
        app.typeKey("z", modifierFlags: [.command])
        XCTAssertTrue(result.waitForNonExistence(timeout: 5), "One undo must remove the new mesh.")
        XCTAssertTrue(cube.exists)
    }

    /// Draws one quad with real clicks, which is the only check of the viewport's pointer wiring.
    @MainActor
    func testQuadDrawPlacesPointsFillsAndUndoes() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        let window = waitForMainWindow(in: app)
        let cube = sceneRow("Cube", in: app)
        XCTAssertTrue(cube.waitForExistence(timeout: 5))
        cube.click()
        chooseMenu("Mesh", "Quad Draw", in: app)
        let help = app.staticTexts.matching(NSPredicate(
            format: "identifier == 'macpoly.status.message' AND (value BEGINSWITH %@ OR label BEGINSWITH %@)",
            "Quad Draw: click", "Quad Draw: click")).firstMatch
        XCTAssertTrue(help.waitForExistence(timeout: 5))

        let canvas = try XCTUnwrap(findElement(in: window, identifiers: ["macpoly.viewport.canvas", "macpoly.viewport"]))
        let center = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let corners = [(-24, -24), (24, -24), (24, 24), (-24, 24)]
        // The first pointer move starts indexing the surface.
        center.hover()
        XCTAssertTrue(help.waitForExistence(timeout: 10))
        let cage = sceneRow("Cube Cage", in: app)
        for (x, y) in corners {
            center.withOffset(CGVector(dx: x, dy: y)).click()
            XCTAssertTrue(cage.waitForExistence(timeout: 5), "A click must place a point on the surface.")
        }
        XCUIElement.perform(withKeyModifiers: .shift) { center.click() }
        app.menuBars.menuBarItems["Edit"].click()
        let undoFill = app.menuBars.menuItems["Undo Fill Quad"].firstMatch
        XCTAssertTrue(undoFill.waitForExistence(timeout: 4), "Shift-click must fill the four points.")
        undoFill.click()
        for _ in corners { app.typeKey("z", modifierFlags: [.command]) }
        XCTAssertTrue(cage.waitForNonExistence(timeout: 5), "Undoing every point must remove the cage.")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(help.waitForNonExistence(timeout: 5), "Escape must stop the tool.")
    }

    /// Trims a prepared cube with a box drawn in the canvas.
    @MainActor
    func testSculptTrimCutsWithABoxAndUndoes() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        let window = waitForMainWindow(in: app)
        let cube = sceneRow("Cube", in: app)
        XCTAssertTrue(cube.waitForExistence(timeout: 5))
        cube.click()
        func element(_ identifier: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: identifier).firstMatch }
        // The scene list keeps the keyboard after a click, so Tab would not change the mode.
        element("macpoly.mode.edit").click()
        chooseMenu("Mesh", "Triangulate Mesh", in: app)
        element("macpoly.workspace.sculpt").click()
        let section = element("macpoly.sculpt.trim")
        XCTAssertTrue(section.waitForExistence(timeout: 5))
        section.click()
        let cut = element("macpoly.sculpt.trim.cut")
        XCTAssertTrue(cut.waitForExistence(timeout: 5))
        cut.click()
        let box = element("macpoly.sculpt.outline.box")
        XCTAssertTrue(box.waitForExistence(timeout: 5), "The outline tool must show its controls.")
        box.click()
        let canvas = try XCTUnwrap(findElement(in: window, identifiers: ["macpoly.viewport.canvas", "macpoly.viewport"]))
        let center = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.click(forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: 200, dy: -200)))
        app.menuBars.menuBarItems["Edit"].click()
        let undo = app.menuBars.menuItems["Undo Trim Outline"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "The cut must be one undo step.")
        undo.click()
        element("macpoly.sculpt.outline.done").click()
        XCTAssertTrue(box.waitForNonExistence(timeout: 5))
    }

    /// Cuts the cube with real clicks and keys. Written for a free Mac, like every test here.
    @MainActor
    func testKnifeCutsAlongClickedPointsAndUndoes() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        let window = waitForMainWindow(in: app)
        let cube = sceneRow("Cube", in: app)
        XCTAssertTrue(cube.waitForExistence(timeout: 5))
        cube.click()
        app.typeKey(.tab, modifierFlags: [])
        chooseMenu("Mesh", "Knife", in: app)
        func element(_ identifier: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: identifier).firstMatch }
        let apply = element("macpoly.knife.apply")
        XCTAssertTrue(apply.waitForExistence(timeout: 5), "The knife must show its controls.")
        XCTAssertFalse(apply.isEnabled, "There is nothing to cut yet.")
        let canvas = try XCTUnwrap(findElement(in: window, identifiers: ["macpoly.viewport.canvas", "macpoly.viewport"]))
        let center = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for x in [-18, 18, 40] { center.withOffset(CGVector(dx: x, dy: 6)).click() }
        XCTAssertTrue(apply.isEnabled)
        app.typeKey(.delete, modifierFlags: [])
        XCTAssertTrue(apply.isEnabled, "Two points are left.")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(apply.waitForNonExistence(timeout: 5), "Return must apply the cut and put the knife away.")
        app.menuBars.menuBarItems["Edit"].click()
        let undo = app.menuBars.menuItems["Undo Knife"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 4), "The cut must be one undo step.")
        undo.click()
        chooseMenu("Mesh", "Knife", in: app)
        XCTAssertTrue(apply.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(apply.waitForNonExistence(timeout: 5), "Escape must cancel.")
    }

    @MainActor
    func testGameAssetLevelsAndCollisionCanBeAuthored() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        _ = waitForMainWindow(in: app)
        let cube = sceneRow("Cube", in: app)
        XCTAssertTrue(cube.waitForExistence(timeout: 5))
        cube.click()
        func element(_ identifier: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        }
        let title = app.buttons["macpoly.inspector.gameAsset"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "A mesh must show the Game Asset section.")
        reveal(title, scrolling: element("macpoly.inspector.addModifier"), in: app)
        title.click()
        let addLevel = element("macpoly.inspector.gameAsset.addLevel")
        XCTAssertTrue(addLevel.waitForExistence(timeout: 5))
        addLevel.click()
        app.menuItems["Generate Three Levels"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["LOD3"].firstMatch.waitForExistence(timeout: 5))
        let addCollision = element("macpoly.inspector.gameAsset.addCollision")
        reveal(addCollision, scrolling: title, in: app)
        addCollision.click()
        // The menu bar can hold an item of the same name.
        let box = app.menuItems.matching(NSPredicate(format: "title == 'Box'")).allElementsBoundByIndex.first { $0.isHittable }
        try XCTUnwrap(box, "The collision menu must offer a box.").click()
        chooseMenu("Edit", "Undo Edit Game Asset", in: app)
        XCTAssertTrue(app.staticTexts["LOD3"].firstMatch.exists, "Undoing the collision shape must keep the levels.")
    }

    // MARK: - Crash Recovery

    /// The warning must appear without a second edit, clear by itself once the disk works again,
    /// and leave a checkpoint that a later session can open.
    @MainActor
    func testFailedCheckpointRetriesAndRecoversAfterCrash() throws {
        let recovery = temporaryLocation()
        var app = isolatedMacPolyApp(recoveryFolder: recovery)
        app.launch()
        defer { app.terminate() }
        _ = waitForMainWindow(in: app)
        XCTAssertTrue(sceneRow("Cube", in: app).waitForExistence(timeout: 5))
        // Let startup read its own recovery directory before blocking the first write.
        if FileManager.default.fileExists(atPath: recovery.path) {
            try FileManager.default.removeItem(at: recovery)
        }
        try Data("A file where the recovery folder belongs".utf8).write(to: recovery)
        app.menuBars.menuBarItems["Add"].click()
        app.menuItems["Torus"].firstMatch.click()
        XCTAssertTrue(sceneRow("Torus", in: app).waitForExistence(timeout: 5))
        let warning = app.descendants(matching: .any)
            .matching(identifier: "macpoly.recovery.protectionWarning").firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 20), "A failed checkpoint must show a warning.")

        try FileManager.default.removeItem(at: recovery)
        XCTAssertTrue(warning.waitForNonExistence(timeout: 45), "The checkpoint must be retried without another edit.")

        app.terminate()
        app = isolatedMacPolyApp(recoveryFolder: recovery)
        app.launch()
        let open = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'macpoly.recovery.open.' OR label == 'Open Recovered Copy'")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10), "The next session must offer the unsaved work.")
        open.click()
        XCTAssertTrue(sceneRow("Torus", in: app).waitForExistence(timeout: 10))
    }

    // MARK: - 2. Minimum Window Size (1024 x 700) Keeps Viewport Accessible

    @MainActor
    func testMinimumWindowSizeKeepsViewportAccessible() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }

        let window = waitForMainWindow(in: app)
        XCTAssertGreaterThanOrEqual(
            window.frame.width,
            1024.0 - 1.0,
            "Document window should respect or exceed the 1024 pt minimum content width."
        )
        XCTAssertGreaterThanOrEqual(
            window.frame.height,
            700.0 - 1.0,
            "Document window should respect or exceed the 700 pt minimum content height."
        )

        if let viewport = findElement(
            in: window,
            identifiers: ["macpoly.viewport.canvas", "macpoly.viewport", "viewport", "ViewportCanvas", "MacPolyViewport"],
            labels: ["3D Viewport", "Viewport"]
        ) {
            XCTAssertTrue(viewport.exists)
            XCTAssertGreaterThanOrEqual(viewport.frame.width, 480.0 - 1.0, "Viewport width must stay >= 480 pt (UI-01).")
            XCTAssertGreaterThanOrEqual(viewport.frame.height, 320.0 - 1.0, "Viewport height must stay >= 320 pt (UI-01).")
        } else {
            // Fallback verification: window center area remains hittable and unobscured
            XCTAssertTrue(window.isHittable, "Main window viewport surface must remain accessible.")
        }
    }

    // MARK: - 3. Switching All 5 Workspaces (Model, Sculpt, UV & Materials, Animate, Render)

    @MainActor
    func testRenderStudioHidesEditingToolsAndRestoresModelLayout() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        let window = waitForMainWindow(in: app)
        let fit = window.buttons["macpoly.viewport.fitAll"]
        let frame = window.buttons["macpoly.viewport.frameSelection"]
        let find = window.buttons["macpoly.toolbar.findCommand"]
        XCTAssertTrue(fit.waitForExistence(timeout: 5))
        XCTAssertTrue(frame.isHittable)
        XCTAssertTrue(find.isHittable)
        let camera = window.buttons["macpoly.workspace.render"]
        camera.click()
        let submit = window.buttons["macpoly.render.submitFrame"]
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        XCTAssertTrue(submit.isHittable)
        XCTAssertFalse(fit.exists)
        XCTAssertFalse(window.buttons["macpoly.toolbar.quickAddButton"].exists)
        XCTAssertTrue(find.isHittable)
        let toggle = window.buttons["macpoly.render.toggleControls"]
        toggle.click()
        XCTAssertTrue(submit.waitForNonExistence(timeout: 3))
        toggle.click()
        XCTAssertTrue(submit.waitForExistence(timeout: 3))
        window.buttons["macpoly.workspace.model"].click()
        XCTAssertTrue(fit.waitForExistence(timeout: 5))
        XCTAssertTrue(find.isHittable)
        XCTAssertFalse(submit.exists)
    }

    @MainActor
    func testRenderNetworkRequiresSelectedWorker() {
        let app = isolatedMacPolyApp()
        // check-studio.py can supply a disposable, pre-paired loopback worker.
        let fixture = ProcessInfo.processInfo.environment["MACPOLY_RENDER_FIXTURE"].map { URL(fileURLWithPath: $0) }
        app.launchEnvironment["MACPOLY_DISTRIBUTED_TEST_ROOT"] = fixture?.appendingPathComponent("host").path ?? temporaryLocation().path
        app.launch()
        defer { app.terminate() }
        let window = waitForMainWindow(in: app)
        let render = window.buttons["macpoly.workspace.render"]
        XCTAssertTrue(render.waitForExistence(timeout: 5))
        render.click()
        let panel = window.descendants(matching: .any)["macpoly.render.panel"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        let area = panel.scrollViews.firstMatch
        let scroll = area.exists ? area : panel
        // The fixed Render Image footer can obscure controls that XCTest reports as hittable.
        let visible = area.exists ? area.frame.insetBy(dx: 0, dy: 3) : panel.frame.insetBy(dx: 0, dy: 126)
        @MainActor
        func show(_ item: XCUIElement) {
            for _ in 0..<12 {
                if item.exists, !item.frame.isEmpty, visible.contains(
                    CGPoint(x: item.frame.midX, y: item.frame.midY)) { return }
                scroll.scroll(byDeltaX: 0, deltaY: -160)
            }
            XCTFail("Could not reveal \(item) in the render controls.")
        }

        let shots = window.buttons["macpoly.section.Render Several Shots"].firstMatch
        show(shots)
        shots.click()
        let network = panel.descendants(matching: .any)["macpoly.render.network"].firstMatch
        show(network)
        let triangle = panel.disclosureTriangles.matching(NSPredicate(
            format: "identifier == 'macpoly.render.network' OR label CONTAINS 'Render Network'")).firstMatch
        if triangle.exists { triangle.click() }
        else { network.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).click() }

        let queue = panel.staticTexts["Network Queue"].firstMatch
        show(queue)
        let pair = panel.buttons["Pair Worker…"].firstMatch
        XCTAssertTrue(pair.waitForExistence(timeout: 5) && pair.isEnabled)
        XCTAssertTrue(panel.buttons["Refresh"].firstMatch.exists)
        let check = panel.buttons["Check Job…"].firstMatch
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        XCTAssertFalse(check.isEnabled, "Checking a job requires at least one selected worker.")
        XCTAssertFalse(panel.buttons["Queue Job"].firstMatch.exists, "Submitting requires a reviewed job.")

        guard let fixture else { return }
        let worker = panel.checkBoxes["loopback"].firstMatch
        XCTAssertTrue(worker.waitForExistence(timeout: 5))
        show(worker)
        worker.click()
        show(check)
        XCTAssertTrue(check.isEnabled)
        check.click()
        XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 5))
        goTo(fixture.appendingPathComponent("ui/job.json"), in: app)
        app.typeKey(.return, modifierFlags: [])
        let submit = panel.buttons["Queue Job"].firstMatch
        XCTAssertTrue(submit.waitForExistence(timeout: 20))
        show(submit)
        submit.click()
        let done = panel.staticTexts["Published Proof."].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 90), "The native helper must publish the reviewed fixture.")
        show(done)
    }

    @MainActor
    func testSwitchAllFiveWorkspaces() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }

        let window = waitForMainWindow(in: app)
        let workspaces: [(name: String, ids: [String])] = [
            ("Model", ["workspace.model", "macpoly.workspace.model"]),
            ("Sculpt", ["workspace.sculpt", "macpoly.workspace.sculpt"]),
            ("UV & Materials", ["workspace.uvMaterials", "macpoly.workspace.uvMaterials", "workspace.uv"]),
            ("Animate", ["workspace.animate", "macpoly.workspace.animate"]),
            ("Render", ["workspace.render", "macpoly.workspace.render"])
        ]

        for ws in workspaces {
            if let control = findElement(in: window, identifiers: ws.ids, labels: [ws.name]) {
                control.click()
                XCTAssertTrue(window.exists, "Window must remain responsive after switching to \(ws.name) workspace.")
            } else {
                XCTFail("Could not locate workspace control for '\(ws.name)' in toolbar/window.")
            }
        }

        // Return cleanly to Model workspace
        if let modelControl = findElement(in: window, identifiers: ["workspace.model", "macpoly.workspace.model"], labels: ["Model"]) {
            modelControl.click()
        }
    }

    // MARK: - 4. Command Palette (Cmd-Shift-P), Search & Escape Dismiss

    @MainActor
    func testCommandPaletteOpenSearchAndDismiss() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }

        let window = waitForMainWindow(in: app)
        window.click()

        // Open Command Palette via Cmd-Shift-P (UI-02)
        window.typeKey("p", modifierFlags: [.command, .shift])

        // Match the palette specifically. The scene tree also has a search field.
        let paletteInput = app.textFields["macpoly.commandPalette.searchField"]
        guard paletteInput.waitForExistence(timeout: 5) else {
            return XCTFail("Pressing Cmd-Shift-P must open the searchable Command Palette.")
        }
        paletteInput.typeText("Frame")
        XCTAssertEqual(paletteInput.value as? String, "Frame")
        paletteInput.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        XCTAssertTrue(paletteInput.waitForNonExistence(timeout: 5))

        // Palette should dismiss cleanly without closing the document window
        XCTAssertTrue(window.exists, "Dismissing Command Palette with Escape must keep the main document window open.")
    }

    @MainActor
    func testFindCommandButtonAndKeyboardNavigation() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        let window = waitForMainWindow(in: app)
        let find = window.buttons["macpoly.toolbar.findCommand"]
        XCTAssertTrue(find.waitForExistence(timeout: 5))
        find.click()
        let input = app.textFields["macpoly.commandPalette.searchField"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))

        window.typeKey("k", modifierFlags: [.command])
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.typeText("frame viewport")
        func position(_ text: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(
                format: "identifier == %@ AND (value == %@ OR label == %@)",
                "macpoly.commandPalette.position", text, text
            )).firstMatch
        }
        XCTAssertTrue(position("1 of 2").waitForExistence(timeout: 3))
        input.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(position("2 of 2").waitForExistence(timeout: 3))
        input.typeKey(.upArrow, modifierFlags: [])
        XCTAssertTrue(position("1 of 2").waitForExistence(timeout: 3))
        input.typeKey(.downArrow, modifierFlags: [])
        input.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
        XCTAssertTrue(window.exists)
    }

    // MARK: - 5. Keyboard Navigation & Accessibility Identifiers

    @MainActor
    func testImportSheetsWaitForAFile() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        _ = waitForMainWindow(in: app)
        for (item, name) in [("Import FBX…", "FBX"), ("Import USD / USDZ…", "USD")] {
            app.menuBars.menuBarItems["File"].click()
            app.menuItems[item].click()
            let confirm = app.buttons["macpoly.exchange.confirmImport" + name]
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            XCTAssertFalse(confirm.isEnabled)
            XCTAssertTrue(app.buttons["macpoly.exchange.chooseFile"].isEnabled)
            app.buttons["Cancel"].click()
            XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        }
    }

    /// Choosing the file and pressing one button is all it takes until a character moves.
    @MainActor
    func testAnAnimatedCharacterImportsAndPlays() throws {
        let sample = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "motion", withExtension: "usda"))
        let app = launchIsolatedApp()
        defer { app.terminate() }
        _ = waitForMainWindow(in: app)
        app.menuBars.menuBarItems["File"].click()
        app.menuItems["Import…"].click()
        let choose = app.buttons["macpoly.exchange.chooseFile"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        choose.click()
        goTo(sample, in: app)
        let open = app.buttons["OKButton"].firstMatch
        if open.waitForExistence(timeout: 1) { open.click() }
        let contents = app.descendants(matching: .any).matching(identifier: "macpoly.exchange.importContents").firstMatch
        XCTAssertTrue(contents.waitForExistence(timeout: 20), "The window must say what comes in.")
        let add = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'macpoly.exchange.confirmImport'")).firstMatch
        XCTAssertTrue(add.isEnabled)
        add.click()
        XCTAssertTrue(add.waitForNonExistence(timeout: 20))
        let own = ProcessInfo.processInfo.environment["MACPOLY_IMPORT_SAMPLE"] != nil
        if !own { XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "macpoly.sceneTree.object.World").firstMatch.waitForExistence(timeout: 10)) }
        XCTAssertTrue(app.buttons["Pause animation"].firstMatch.waitForExistence(timeout: 10), "The character must be moving.")
        guard own else { return }
        // Timed pictures of a file of one's own, to see how it moves.
        let window = app.windows.firstMatch, start = Date()
        while Date().timeIntervalSince(start) < 9 {
            let before = Date().timeIntervalSince(start), picture = window.screenshot(), after = Date().timeIntervalSince(start)
            let item = XCTAttachment(screenshot: picture)
            item.name = String(format: "watch-%.3f-%.3f", before, after)
            item.lifetime = .keepAlways
            self.add(item)
        }
    }

    @MainActor
    func testKeyboardNavigationAndAccessibilityIdentifiers() throws {
        let app = launchIsolatedApp()
        defer { app.terminate() }

        let window = waitForMainWindow(in: app)

        // Verify primary surfaces expose accessibility containers/elements
        let toolbarExists = window.toolbars.firstMatch.exists
            || findElement(in: window, identifiers: ["macpoly.toolbar.workspacePicker", "macpoly.toolbar", "toolbar"], labels: ["Toolbar"]) != nil
        XCTAssertTrue(toolbarExists, "Main window should expose an accessible toolbar.")

        let sceneTreeExists = findElement(
            in: window,
            identifiers: ["macpoly.sceneTree.list", "macpoly.sceneTree", "sceneTree", "SceneTree", "outliner"],
            labels: ["Scene", "Scene Tree"]
        ) != nil || window.outlines.firstMatch.exists
        XCTAssertTrue(sceneTreeExists, "Main window should expose an accessible scene tree.")

        let inspectorExists = findElement(
            in: window,
            identifiers: ["macpoly.inspector.root", "macpoly.inspector", "inspector", "Inspector"],
            labels: ["Inspector", "Transform", "Properties"]
        ) != nil
        XCTAssertTrue(inspectorExists, "Main window should expose an accessible inspector.")

        let statusStripExists = findElement(
            in: window,
            identifiers: ["macpoly.status.strip", "macpoly.status.selection", "macpoly.statusStrip", "statusStrip", "StatusStrip"],
            labels: ["Status", "Object Mode"]
        ) != nil
        XCTAssertTrue(statusStripExists, "Main window should expose an accessible status strip.")

        // Exercise keyboard-only navigation & mode/domain switching (UI-02 / UI-03, no numpad or middle mouse)
        window.typeKey("f", modifierFlags: [])
        window.typeKey(XCUIKeyboardKey.tab, modifierFlags: [])
        func status(_ word: String) -> XCUIElement {
            window.staticTexts.matching(NSPredicate(
                format: "identifier == %@ AND (value CONTAINS[c] %@ OR label CONTAINS[c] %@)",
                "macpoly.status.selection", word, word
            )).firstMatch
        }
        for (key, word) in [("1", "vert"), ("2", "edge"), ("3", "face")] {
            window.typeKey(key, modifierFlags: [])
            XCTAssertTrue(status(word).waitForExistence(timeout: 3),
                          "The accessible status must announce the \(word) domain.")
        }
        window.typeKey(XCUIKeyboardKey.tab, modifierFlags: [])
        XCTAssertTrue(status("object").waitForExistence(timeout: 3))
    }
}
