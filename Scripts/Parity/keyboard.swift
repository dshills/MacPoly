import AppKit
import SwiftUI
import PolyCore
import PolyStorage
@testable import MacPoly

/// In-process smoke only. Never request AX trust, post to the system event
/// queue, activate the app, or send an event to another process.
@main @MainActor
struct KeyboardSmoke {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ message: String) { description = message }
    }

    static func require(_ condition: Bool, _ message: String) throws {
        guard condition else { throw Failure(message) }
    }

    static func pump(_ seconds: Double = 0.06) {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
        }
    }

    static func wait(_ message: String, until ready: () -> Bool) throws {
        let deadline = ContinuousClock.now + .seconds(2)
        repeat {
            pump(0.02)
            if ready() { return }
        } while ContinuousClock.now < deadline
        throw Failure(message)
    }

    static func host<V: View>(_ view: V) throws -> NSPanel {
        let rect = CGRect(x: -20000, y: -20000, width: 1100, height: 620)
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = false
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.level = .init(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        let root = NSHostingView(rootView: view)
        root.frame = CGRect(origin: .zero, size: rect.size)
        panel.contentView = root
        // Do not order this panel onto the screen or activate the application.
        root.layoutSubtreeIfNeeded()
        pump()
        try require(!panel.isVisible && !panel.isKeyWindow && !panel.isMainWindow && !NSApp.isActive, "Unexpected activation")
        return panel
    }

    static func find<T: NSView>(_ root: NSView?, _ kind: T.Type) -> T? {
        guard let root else { return nil }
        if let hit = root as? T { return hit }
        for child in root.subviews {
            if let hit = find(child, kind) { return hit }
        }
        return nil
    }

    static func keyboard(_ panel: NSPanel, code: UInt16, text: String, flags: NSEvent.ModifierFlags = [],
                         shortcut: Bool = false) throws {
        guard !panel.isVisible, panel.alphaValue == 0, panel.ignoresMouseEvents, !NSApp.isActive,
              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else {
            throw Failure("Expected an invisible, nonactivating local test panel")
        }
        if shortcut {
            try require(panel.performKeyEquivalent(with: event), "Unhandled key equivalent \(code)")
        } else {
            panel.sendEvent(event)
        }
        pump()
    }

    static func outline(_ panel: NSPanel, count: Int, selected: [Int]) throws -> NSTableView {
        try wait("Missing native list") { find(panel.contentView, NSTableView.self)?.numberOfRows == count }
        guard let table = find(panel.contentView, NSTableView.self) else { throw Failure("List disappeared") }
        // Ask the general AppKit protocol for the row proxies. The more
        // specific NSTableView API force-casts some legacy outline proxies.
        let ax: any NSAccessibilityProtocol = table
        try require(ax.accessibilityRole() == .outline || ax.accessibilityRole() == .table, "Missing list role")
        try wait("Native selection and accessibility selection must both be \(selected)") {
            guard let rows = ax.accessibilityRows() as? [NSObject],
                  let marked = ax.accessibilitySelectedRows() as? [NSObject] else { return false }
            return rows.count == count && marked.count == selected.count &&
                marked.compactMap { rows.firstIndex(of: $0) }.sorted() == selected &&
                Array(table.selectedRowIndexes) == selected
        }
        return table
    }

    static func selectNext(_ panel: NSPanel, in table: NSTableView, extend: Bool = false) throws {
        try require(panel.makeFirstResponder(table), "Could not focus the local list")
        var flags: NSEvent.ModifierFlags = [.numericPad, .function]
        if extend { flags.insert(.shift) }
        try keyboard(panel, code: 125, text: "\u{f701}", flags: flags)
    }

    static func enterOffset(_ panel: NSPanel, digits: [UInt16]) throws {
        try keyboard(panel, code: 14, text: "e", flags: [.command, .option], shortcut: true)
        try wait("Offset field did not receive focus") {
            guard let field = find(panel.contentView, NSTextField.self), let editor = field.currentEditor() else { return false }
            return panel.firstResponder === editor && field.stringValue == "0"
        }
        guard let field = find(panel.contentView, NSTextField.self), let editor = field.currentEditor() else {
            throw Failure("Offset field disappeared")
        }
        try require(editor.accessibilityRole() == .textArea || editor.accessibilityRole() == .textField,
                    "Missing accessibility role for focused text editor")
        editor.selectAll(nil)
        var input = ""
        for digit in digits {
            let text = String(digit)
            let codes: [UInt16] = [29,18,19,20,21,23,22,26,28,25]
            try keyboard(panel, code: codes[Int(digit)], text: text)
            input += text
        }
        try require(editor.string == input && field.stringValue == input, "Typed offset mismatch")
    }

    private struct SplitHost: View {
        let chrome: StudioChrome
        @Bindable var editor: DocumentEditorState
        var body: some View {
            HStack(spacing: 0) {
                ViewportContainerView(editorState: editor, chrome: chrome)
                if editor.workspaceSplit.edge == .right {
                    WorkspaceArea(editor: editor, edge: .right, size: 342, available: 620)
                }
            }
        }
    }

    static func checkAreas(_ scene: DocumentSnapshot) throws {
        let editor = DocumentEditorState(initialSnapshot: scene)
        let other = DocumentEditorState(initialSnapshot: scene)
        editor.executeCommand(id: "view.splitRight")
        try require(editor.workspaceSplit.edge == .right && editor.workspaceSplit.content == .blank,
                    "Area command did not open a blank editor")
        let panel = try host(SplitHost(chrome: StudioChrome(editor: editor), editor: editor))
        defer { panel.orderOut(nil) }
        guard let viewport = find(panel.contentView, ViewportMTKView.self) else {
            throw Failure("Missing Metal viewport for area focus smoke")
        }
        editor.workspaceSplit.content = .scene
        try wait("Outliner did not replace the empty area") { find(panel.contentView, NSTextField.self) != nil }
        guard let search = find(panel.contentView, NSTextField.self), panel.makeFirstResponder(search) else {
            throw Failure("Could not focus the Outliner search field")
        }
        pump()
        try require(panel.firstResponder !== viewport, "Outliner did not take focus")
        editor.executeCommand(id: "view.joinArea")
        try wait("Join failed to restore viewport focus") {
            panel.firstResponder === viewport && editor.workspaceSplit.edge == nil
        }
        editor.executeCommand(id: "view.splitBelow")
        try require(editor.workspaceSplit.edge == .below && editor.workspaceSplit.content == .blank,
                    "Split below reused the previous editor")
        editor.executeCommand(id: "view.joinArea")
        try require(editor.snapshot == scene && !editor.canUndo && other.workspaceSplit == WorkspaceSplit(),
                    "Window layout crossed sessions or wrote document data")
    }

    static func checkProject(_ scene: DocumentSnapshot) throws {
        let editor = DocumentEditorState(initialSnapshot: scene)
        let other = DocumentEditorState(initialSnapshot: scene)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Gallery.macproject")
        editor.activeProject = try ProjectFile.create(ProjectSettings(name: "Gallery"), at: file)
        let panel = try host(ProjectSettingsView(editor: editor))
        defer { panel.orderOut(nil) }
        guard let input = find(panel.contentView, NSTextField.self), input.stringValue == "Gallery",
              panel.makeFirstResponder(input), let field = input.currentEditor() else {
            throw Failure("Missing project name field")
        }
        field.selectAll(nil)
        try keyboard(panel, code: 4, text: "h")
        try keyboard(panel, code: 0, text: "a")
        try keyboard(panel, code: 37, text: "l")
        try keyboard(panel, code: 37, text: "l")
        try require(input.stringValue == "hall" && editor.activeProject?.settings.name == "Gallery",
                    "Project draft did not remain local")
        try keyboard(panel, code: 1, text: "s", flags: [.command], shortcut: true)
        try wait("Save Project did not apply the draft") { editor.activeProject?.settings.name == "hall" }
        let persisted = try ProjectFile.open(file)
        try require(persisted == editor.activeProject && editor.snapshot == scene && !editor.canUndo &&
                    other.activeProject == nil, "Project save crossed windows or changed scene history")
    }

    static func checkStudios(_ scene: DocumentSnapshot) throws {
        let editor = DocumentEditorState(initialSnapshot: scene)
        let other = DocumentEditorState(initialSnapshot: scene)
        let panels = try [
            host(SimulationBakeView(editor: editor)),
            host(CollectionExportSheet(snapshot: scene, selection: scene.defaultInitialSelection, frame: 0)),
            host(ExchangeStudioView(snapshot: scene, selection: scene.defaultInitialSelection, frame: 0, close: {}))
        ]
        defer { panels.forEach { $0.orderOut(nil) } }
        try require(editor.snapshot == scene && !editor.canUndo, "Opening studios changed the scene")
        let reports = try host(InfoReportsView(editor: editor, showDiagnostic: {}))
        defer { reports.orderOut(nil) }
        let passes = try host(ShaderAOVPanel(editor: editor))
        defer { passes.orderOut(nil) }
        try keyboard(passes, code: 36, text: "\r", shortcut: true)
        try wait("Shader pass did not reach the document and reports") {
            editor.snapshot.shaderAOVs == [ShaderAOV(name: "Paint", kind: .color, source: .baseColor)] &&
            editor.sessionReports.entries.contains { $0.title == "Change Separate Layers" }
        }
        _ = try editor.performUndoThrowing()
        try require(editor.snapshot.shaderAOVs.isEmpty && !editor.canUndo, "Shader pass undo failed")
        let drawing = try host(DrawingStudioView(editor: editor))
        defer { drawing.orderOut(nil) }
        try keyboard(drawing, code: 36, text: "\r", shortcut: true)
        try wait("Apply to Document did not commit the drawing") { editor.snapshot.drawing != nil }
        _ = try editor.performUndoThrowing()
        try require(editor.snapshot.drawing == nil && !editor.canUndo, "Drawing undo failed")
        try require(other.snapshot == scene && other.sessionReports.entries.allSatisfy { $0.kind != .operation } &&
                    !other.canUndo && !NSApp.isActive, "Editor session leaked or activated")
    }

    struct ConsoleHost: View {
        let editor: DocumentEditorState
        @State private var session = PythonConsolePane.Session()
        var body: some View { PythonConsolePane(editor: editor, session: $session, close: {}) }
    }

    static func checkDocumentText() throws {
        var scene = DocumentSnapshot.makeEmpty()
        scene.textBlocks = [.init(name: "Local.py", language: .python, body: "# Initial")]
        let editor = DocumentEditorState(initialSnapshot: scene)
        let panel = try host(TextStudioView(editor: editor, close: {}))
        defer { panel.orderOut(nil) }
        guard let input = find(panel.contentView, NSTextView.self),
              input.accessibilityIdentifier() == "textStudio.source", panel.makeFirstResponder(input),
              input.usesFindBar, input.enclosingScrollView?.rulersVisible == true else {
            throw Failure("Missing document text area, Find bar support or line numbers")
        }
        func replace(_ body: String) {
            input.insertText(body, replacementRange: NSRange(location: 0, length: input.string.utf16.count))
            pump()
        }
        replace("# Note 📐\nimport os")
        try keyboard(panel, code: 36, text: "\r", flags: .command, shortcut: true)
        try wait("Expected line two to be selected for unsupported input") {
            input.accessibilityHelp()?.hasPrefix("Line 2") == true &&
            input.selectedRange() == (input.string as NSString).range(of: "import os")
        }
        let body = "import bpy\nbpy.ops.mesh.primitive_cube_add()"
        replace(body)
        try require(editor.snapshot == scene && !editor.canUndo, "Local edit changed the document")
        try keyboard(panel, code: 1, text: "s", flags: .command, shortcut: true)
        try wait("Document text was not committed") { editor.snapshot.textBlocks.first?.body == body }
        try require(editor.snapshot.objects.isEmpty, "Text was executed on apply")
        try keyboard(panel, code: 36, text: "\r", flags: .command, shortcut: true)
        try wait("Text review did not finish") { input.accessibilityHelp()?.hasPrefix("Review ready") == true }
        try require(editor.snapshot.objects.isEmpty, "Text review executed the code")
        try keyboard(panel, code: 15, text: "r", flags: [.command, .option], shortcut: true)
        try wait("Text execution did not apply the reviewed request") { editor.snapshot.objects.count == 1 }
        _ = try editor.performUndoThrowing()
        try require(editor.snapshot.objects.isEmpty && editor.snapshot.textBlocks.first?.body == body,
                    "Undo mixed the text and automation transactions")
        _ = try editor.performUndoThrowing()
        try require(editor.snapshot.textBlocks == scene.textBlocks && !editor.canUndo && !NSApp.isActive,
                    "Text undo did not restore the original buffer or activated the host")
    }

    static func checkConsole() throws {
        let scene = DocumentSnapshot.makeEmpty()
        let editor = DocumentEditorState(initialSnapshot: scene)
        let panel = try host(ConsoleHost(editor: editor))
        defer { panel.orderOut(nil) }
        guard let input = find(panel.contentView, NSTextView.self),
              input.accessibilityIdentifier() == "console.source", panel.makeFirstResponder(input) else {
            throw Failure("No keyboard-accessible Python subset prompt")
        }
        let code = "bpy.ops.mesh.primitive_cube_add()\nbpy.context.object.name = 'Panel'"
        input.insertText(code, replacementRange: NSRange(location: 0, length: input.string.utf16.count))
        pump()
        try require(editor.snapshot == scene && !editor.canUndo, "Console input executed before review")
        try keyboard(panel, code: 36, text: "\r", flags: .command, shortcut: true)
        try wait("Console review did not finish") { input.accessibilityHelp()?.hasPrefix("Review ready") == true }
        try require(editor.snapshot == scene && !editor.canUndo, "Review modified the scene")
        try keyboard(panel, code: 15, text: "r", flags: [.command, .option], shortcut: true)
        try wait("Console edits were not applied") {
            editor.snapshot.objects.values.first?.name == "Panel" && input.string.isEmpty
        }
        try require(editor.undoLabel == "Console", "Expected one Console undo group")
        _ = try editor.performUndoThrowing()
        try require(editor.snapshot.objects.isEmpty && !editor.canUndo, "Console undo did not remove all edits")
        try keyboard(panel, code: 33, text: "[", flags: .command, shortcut: true)
        try wait("Prompt recall failed") { input.string == code }
        try require(!editor.canUndo && !NSApp.isActive, "History recall executed code or activated the host")
    }

    static func checkMeshMenu(_ delegate: AppDelegate) throws {
        let document = MacPolyDocument()
        let controller = StudioWindowController(document:document)
        let state = document.editorState
        let initial = state.committedSnapshot
        let menu = MainMenuBuilder.buildMainMenu(appDelegate:delegate)
        func find(_ name:String, under menu:NSMenu) -> NSMenuItem? {
            for item in menu.items {
                if item.title == name { return item }
                if let sub = item.submenu, let result = find(name,under:sub) { return result }
            }
            return nil
        }
        func command(_ name:String) throws -> NSMenuItem {
            guard let item = find(name,under:menu), item.action != nil else { throw Failure("Missing menu action "+name) }
            return item
        }
        let smooth = try command("Shade Smooth")
        let sharp = try command("Mark Sharp")
        let sides = try command("Faces by Sides…")
        let extrude = try command("Extrude Individual Faces")
        try require(!controller.validateMenuItem(smooth) && !controller.validateMenuItem(sides),
                    "Mesh controls available in Object mode")
        state.setInteractionMode(.edit)
        state.setComponentDomain(.face)
        state.selectAll()
        try require(controller.validateMenuItem(smooth) && controller.validateMenuItem(extrude)
                    && !controller.validateMenuItem(sharp), "Face menu scope failed")
        controller.meshShading(smooth)
        try require(state.canUndo && state.activeMeshHandle?.faces.allSatisfy { $0.flags & 1 != 0 } == true,
                    "Shading action did not update all selected faces")
        _ = try state.performUndoThrowing()
        try require(state.committedSnapshot.semanticHash() == initial.semanticHash(),"Shading undo changed the model")
        controller.meshExtrudeIndividual(extrude)
        try require(state.hasActivePreview && !controller.validateMenuItem(smooth),"Preview lost modal ownership")
        state.cancelModalSession()
        state.setComponentDomain(.edge)
        state.selectAll()
        try require(controller.validateMenuItem(sharp) && !controller.validateMenuItem(smooth),"Edge menu scope failed")
        controller.meshShading(sharp)
        try require(state.activeMeshHandle?.edges.allSatisfy { $0.flags & 1 != 0 } == true,"Sharp edge command failed")
        _ = try state.performUndoThrowing()
        controller.selectMeshTopology(try command("Non-Manifold"))
        try require(state.selection.totalComponentCount == 0 && !state.canUndo &&
                    state.committedSnapshot.semanticHash() == initial.semanticHash(),"Cube selection or undo failed")
        guard let oid = state.selection.activeObjectID, let cube = state.activeMeshHandle else {
            throw Failure("Missing edit cage")
        }
        func select(_ domain: ComponentDomain, _ ids: [UInt64]) {
            var selection = state.selection
            var group = MeshComponentSelection()
            group[domain] = Set(ids)
            group.active = ids.last
            selection.domain = domain
            selection.setComponents(group, for: oid)
            state.setSelectionDirectly(selection)
        }
        select(.edge, cube.edges.map(\.id))
        controller.meshBevel(try command("Bevel Edges"))
        for c in "2c" { state.typeBevelWidth(c) }
        try require(!state.commitModalSession(), "Incomplete dimension committed a stale bevel")
        state.typeBevelWidth("m")
        guard case .bevel(_, _, let width, _) = state.modalSession else { throw Failure("Missing bevel preview") }
        try require(abs(width - 0.02) < 1e-9 && state.commitModalSession(), "Failed to bevel by 2 cm")
        _ = try state.performUndoThrowing()
        try require(state.committedSnapshot.semanticHash() == initial.semanticHash(), "Bevel undo failed")

        let strip = try MeshHandle.buildFromRaw(id: cube.meshID,
            positions: [[0,0,0],[1,0,0],[2,0,0],[0,1,0],[1,1,0],[2,1,0]],
            faceCornerCounts: [4,4], faceVertexIndices: [0,1,4,3,1,2,5,4]).get().mesh
        try require(state.commit(.replaceMesh(meshID: cube.meshID, newMesh: strip, label: "Strip", newSelection: nil)),
                    "Could not create a strip")
        // These are separate user actions. Let AppKit close its automatic
        // event group before invoking the next tool and undo.
        pump()
        let base = state.committedSnapshot.semanticHash()
        select(.edge, [strip.corners[3].edgeID, strip.corners[5].edgeID])
        controller.meshKnife(try command("Knife Between Edges"))
        state.updateKnifePreview(first: 0.25, active: 0.6)
        try require(state.commitModalSession() && state.activeMeshHandle?.faceCount == 4,
                    "Knife did not cross both quads")
        _ = try state.performUndoThrowing()
        try require(state.committedSnapshot.semanticHash() == base, "Knife undo changed the strip")
        select(.vertex, [strip.vertices[0].id])
        controller.meshVertexSlide(try command("Vertex Slide"))
        state.updateVertexSlidePreview(factor: 0.4, neighbor: 1)
        try require(state.commitModalSession() && state.selection.totalComponentCount == 1, "Slide failed")
        _ = try state.performUndoThrowing()
        select(.edge, [strip.corners[0].edgeID, strip.corners[4].edgeID])
        controller.meshExtrudeEdges(try command("Extrude Boundary Edges and Move (E)"))
        state.setModalAxisConstraint(.axis(.z))
        for c in "12mm" { state.appendModalNumericCharacter(c) }
        try require(state.commitModalSession(), "Boundary extrusion failed \(state.statusBannerMessage ?? "no status")")
        try require(state.activeMeshHandle?.vertexCount == 9 && state.selection.totalComponentCount == 2,
                    "Extruded \(state.activeMeshHandle?.vertexCount ?? 0) vertices with \(state.selection.totalComponentCount) selected")
        _ = try state.performUndoThrowing()
        try require(state.committedSnapshot.semanticHash() == base, "Modeling undo changed the strip")
        try require(!NSApp.isActive,"Modeling smoke activated application")
    }

    static func checkStudioLayout(_ source: DocumentSnapshot) throws {
        let floor = BoundingBox3d(min: SIMD3(-400, -0.1, -400), max: SIMD3(400, 0, 400))
        for ortho in [false, true] {
            var camera = EditorCameraState(isOrthographic: ortho)
            camera.frame(bounds: floor, aspectRatio: 1.5)
            let restored = EditorCameraState(persisted: camera.persisted)
            try require(restored.cameraOverride(aspectRatio: 1.5).far > camera.distance + floor.diagonal / 2,
                        "Fit All clipped a large studio floor")
        }
        var scene = source
        scene.renderSettings.activeClipID = nil
        let editor = DocumentEditorState(initialSnapshot: scene)
        editor.viewportAspectRatio = 0.75
        editor.shadingMode = .wireframe
        let camera = editor.editorCamera
        let selection = editor.selection
        editor.setWorkspace(.render)
        try require(editor.currentPacket?.activeCamera.aspectRatio == scene.renderSettings.aspectRatio &&
                    editor.currentPacket?.activeCamera.objectID != nil && editor.currentPacket?.clipID == nil,
                    "Render Studio must preview the output camera, aspect ratio and rest pose")
        try require(editor.displayedShading == .sceneLit && editor.buildOverlayContext().options == .none,
                    "The raster preview must use scene lights without modeling aids")
        editor.usesDraftRenderPreview = true
        try require(editor.displayedShading == .materialPreview && editor.buildOverlayContext().options == .none,
                    "The preview retained modeling aids")
        editor.setWorkspace(.model)
        try require(editor.editorCamera == camera && editor.selection == selection && editor.displayedShading == .wireframe &&
                    editor.snapshot == scene && !editor.canUndo, "Render Studio changed editing state")
    }

    // Instantiate the delegate before app.finishLaunching(), as MacPolyApp does.
    // Do not assign it to app.delegate in the keyboard test, which must never activate.
    static func checkOpenRecent(_ delegate: AppDelegate) throws {
        try require(UserPreferences.shared.isIsolated, "Recent document test requires isolated preferences")
        guard let controller = NSDocumentController.shared as? MacPolyDocumentController else {
            throw Failure("Initialize the document controller before finishing launch")
        }
        let launch = NSApplication.didFinishLaunchingNotification
        let key = NSApplication.launchIsDefaultUserInfoKey
        let ordinary = Notification(name: launch, userInfo: [key: true])
        try require(delegate.needsStartupDocument(ordinary), "Default launch needs a starter scene")
        try require(!delegate.needsStartupDocument(Notification(name: launch, userInfo: [key: false])),
                    "Opening or restoring a scene must not create a starter document")
        let document = MacPolyDocument()
        controller.addDocument(document)
        defer { controller.removeDocument(document) }
        try require(!delegate.needsStartupDocument(ordinary) && !delegate.applicationShouldOpenUntitledFile(NSApp),
                    "An existing document must suppress the startup scene")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("A/Scene.macpoly", isDirectory: true)
        let other = folder.appendingPathComponent("B/Scene.macpoly", isDirectory: true)
        for url in [first, other] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        let menu = MainMenuBuilder.buildMainMenu(appDelegate: delegate)
        guard let file = menu.items.compactMap(\.submenu).first(where: { $0.title == "File" }),
              let recent = file.item(withTitle: "Open Recent")?.submenu else {
            throw Failure("Missing File > Open Recent")
        }
        try require(controller.recentDocumentURLs.isEmpty, "Leaked user recents into isolated session")
        for url in [first, other, first] { controller.noteNewRecentDocumentURL(url) }
        recent.delegate?.menuNeedsUpdate?(recent)
        let entries = recent.items.filter { $0.representedObject is URL }
        try require(entries.compactMap { $0.representedObject as? URL } == [first, other] &&
                    entries[0].title != entries[1].title &&
                    entries.allSatisfy { $0.target === controller && $0.action != nil && $0.isEnabled },
                    "Open Recent lost order, duplicate-name context or actions")
        try FileManager.default.removeItem(at: other)
        recent.delegate?.menuNeedsUpdate?(recent)
        try require(recent.items.first(where: { $0.representedObject as? URL == other })?.isEnabled == false,
                    "Unavailable file remained enabled")
        guard let clear = recent.item(withTitle: "Clear Menu"), clear.isEnabled, clear.target === controller else {
            throw Failure("Clear Menu must target the isolated controller")
        }
        recent.performActionForItem(at: recent.index(of: clear))
        recent.delegate?.menuNeedsUpdate?(recent)
        try require(controller.recentDocumentURLs.isEmpty && recent.item(withTitle: "Clear Menu")?.isEnabled == false
                    && !NSApp.isActive, "Clear Menu left entries or activated the application")
    }

    static func checkSavedViews(_ source: DocumentSnapshot) throws {
        guard UserPreferences.shared.isIsolated else { throw Failure("Saved-view checks require isolated preferences") }
        let editor = DocumentEditorState(initialSnapshot: source)
        let before = editor.snapshot
        let selection = editor.selection
        let initialCamera = editor.editorCamera
        let views = editor.savedViews
        let id = try views.save(initialCamera, named: "  Inspection  ", slot: 2)
        try require(views.entries.first?.name == "Inspection", "Saved view name was not trimmed")
        let moved = EditorCameraState(target: SIMD3(1, 2, 3), yaw: 2, pitch: 0.25,
                                      distance: 5, isOrthographic: true, focalLengthMM: 50, orthoWidth: 4)
        try views.update(id, from: moved)
        try views.rename(id, to: "Detail")
        try require(editor.editorCamera == initialCamera, "Saving changed the editor camera")
        let reopened = DocumentEditorState(initialSnapshot: source)
        try require(reopened.savedViews.entries.first?.slot == 2, "Lost quick slot")
        reopened.editorCamera.activeSceneCameraID = ObjectID()
        try reopened.recallSavedView(id)
        try require(reopened.editorCamera == moved && reopened.editorCamera.activeSceneCameraID == nil,
                    "Recall did not restore the editor view independently of the old camera")
        try require(reopened.snapshot == before && reopened.selection == selection && !reopened.canUndo &&
                    editor.snapshot == before && !editor.canUndo, "Saved views edited the document")
        var copy = source
        copy.documentID = DocumentID()
        let other = DocumentEditorState(initialSnapshot: copy)
        try require(other.savedViews.entries.isEmpty, "Saved views leaked between document UUIDs")

        func reject(_ action: () throws -> Void) throws {
            do { try action(); throw Failure("Invalid view mutation was accepted") }
            catch is SavedEditorViews.InvalidView {}
        }
        try reject { try other.recallSavedView(id) }
        try reject { try views.save(moved, named: "detail") }
        try reject { try views.rename(id, to: " \n ") }
        try reject { try views.rename(id, to: String(repeating: "x", count: 65)) }
        try reject { try views.save(moved, named: "Occupied", slot: 2) }
        try reject { try views.save(moved, named: "Outside", slot: 5) }
        var invalid = moved
        invalid.distance = .infinity
        try reject { try views.update(id, from: invalid) }
        invalid = moved
        invalid.activeSceneCameraID = source.renderSettings.activeCameraID
        try reject { try views.save(invalid, named: "Authored camera") }
        let restored = try views.camera(for: id)
        try require(restored == moved && views.entries.count == 1, "Invalid edit changed the saved views")
        try views.delete(id)
        try reject { try editor.recallSavedView(id) }
        try require(reopened.savedViews.entries.isEmpty, "Deleted view still available")
        editor.preferences.lastEditorCamera = initialCamera.persisted

        let suite = "com.macpoly.MacPoly.views-test.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { throw Failure("Missing isolated defaults suite") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let stored = SavedEditorViews(documentID: source.documentID, defaults: defaults)
        for i in 1...SavedEditorViews.limit { try stored.save(moved, named: "View \(i)") }
        try reject { try stored.save(moved, named: "Overflow") }
        let reload = SavedEditorViews(documentID: source.documentID, defaults: defaults)
        try require(reload.entries == stored.entries, "Preferences did not restore named views from disk")
        let key = "macpoly.viewport.savedViews.v1.\(source.documentID.rawValue.uuidString)"
        var malformed = stored.entries
        malformed[0].camera.orthoWidth = -1
        defaults.set(try JSONEncoder().encode(malformed), forKey: key)
        try require(SavedEditorViews(documentID: source.documentID, defaults: defaults).entries.isEmpty,
                    "Malformed camera settings were restored")
    }

    static func checkSceneTree() throws {
        var scene = DocumentSnapshot.makeDefault()
        guard let cube = scene.objects.values.first(where: { $0.name == "Cube" }) else {
            throw Failure("Missing sample mesh")
        }
        let root = scene.rootCollectionID
        var branch = CollectionNode(name: "Mechanism", parentID: root, viewportVisible: false)
        let pivot = SceneObject(name: "Hinge", collectionID: branch.id, kind: .empty)
        let leaf = SceneObject(name: "Spring", collectionID: branch.id, parentID: pivot.id, kind: cube.kind)
        let other = SceneObject(name: "Pin", collectionID: branch.id, parentID: pivot.id, childOrder: 1, kind: .empty)
        branch.objectIDs = [pivot.id, other.id, leaf.id]
        scene.collections[root]?.childCollectionIDs.append(branch.id)
        scene.collections[branch.id] = branch
        for object in [pivot, other, leaf] {
            scene.objectOrder.append(object.id)
            scene.objects[object.id] = object
        }
        let all = SceneTreeIndex(scene, filter: SceneTreeFilter(), selected: [])
        try require(all.total == scene.objects.count && all.matched == all.total &&
                    all.rows.suffix(3).map(\.id) == [.object(pivot.id), .object(leaf.id), .object(other.id)],
                    "Scene tree lost objects or ignored child order")
        let folded = all.visibleRows(collapsed: [.object(pivot.id)])
        try require(folded.count == all.rows.count - 2 && folded.last?.id == .object(pivot.id),
                    "Object disclosure did not hide just its descendants")
        var filter = SceneTreeFilter(query: "MECHANISM hinge spring", kind: .mesh, visibility: .hidden, selectedOnly: true)
        let result = SceneTreeIndex(scene, filter: filter, selected: [leaf.id, cube.id])
        try require(result.matched == 1 && result.rows.map(\.id) == [
            .collection(root), .collection(branch.id), .object(pivot.id), .object(leaf.id)
        ] && result.rows.map(\.matches) == [false, false, false, true],
                    "Search must keep nonmatching ancestors, count only direct hits and honor inherited visibility")
        try require(result.selectableMatches(in: scene) == [leaf.id], "Context parent included in match selection")
        var locked = scene
        locked.collections[branch.id]?.locked = true
        try require(result.selectableMatches(in: locked).isEmpty, "Selected an object under a locked collection")
        try require(result.visibleRows(collapsed: [.collection(branch.id)]).count == 2 &&
                    result.visibleRows(collapsed: []).count == 4, "Search branch did not reopen")
        filter.visibility = .visible
        try require(SceneTreeIndex(scene, filter: filter, selected: [leaf.id]).rows.isEmpty,
                    "Visible filter ignored hidden collection")
        filter.visibility = .all
        try require(SceneTreeIndex(scene, filter: filter, selected: [cube.id]).rows.isEmpty,
                    "Selected-only search included unselected descendants")
        scene.sceneLayout = SceneLayout(scene: SceneDefinition(name: "Detail", placements: [branch.id: .identity]))
        let detail = SceneTreeIndex(scene, filter: SceneTreeFilter(), selected: [])
        try require(detail.total == 3 && detail.rows.first?.id == .collection(branch.id),
                    "An object outside the active scene leaked into counts")

        let ids = (1...500).map { UInt64($0) }
        let last = ComponentIDPage(ids, query: "", page: 2)
        try require(last.ids.first == 401 && last.ids.last == 500 && !last.hasNext, "Component paging lost IDs beyond 200")
        let partial = ComponentIDPage((1...2000).map { UInt64($0) }, query: "1", page: 1)
        try require(partial.start == 200 && partial.ids.count == 200 && partial.hasNext,
                    "Search results are still limited to the first 200 components")
        let exact = ComponentIDPage(ids + [0], query: "0", page: 0)
        try require(exact.ids.first == 0, "Exact ID did not precede substring hits")
    }

    static func checkBatchRename() throws {
        let scene = DocumentSnapshot.makeDefault()
        let editor = DocumentEditorState(initialSnapshot: scene)
        try require(!editor.canBatchRename, "Enabled batch rename for a single object")
        let ids = Array(scene.objectOrder.prefix(2))
        editor.updateSelection {
            $0.selectedObjectIDs = ids.reversed()
            $0.activeObjectID = ids[0]
        }
        let selected = editor.selection
        editor.beginBatchRename()
        guard let target = editor.renameSelection else { throw Failure("Batch rename did not open") }
        var operation = BatchRename()
        func preview() -> BatchRename.Preview {
            operation.preview(target, in: editor.snapshot, selection: editor.selection)
        }
        try require(preview().command == nil, "Empty base name accepted")
        operation.base = "Part"
        operation.start = String(Int.max)
        try require(preview().command == nil, "Overflowing number range accepted")
        operation.start = "9"
        operation.digits = 2
        let plan = preview()
        try require(plan.rows.map(\.after) == ["Part 09", "Part 10"] && plan.rows.map(\.id) == ids,
                    "Numbering did not use document order")
        var conflict = scene
        conflict.objects[scene.objectOrder[2]]?.name = "part 09"
        try require(operation.preview(target, in: conflict, selection: selected).command == nil,
                    "Name conflicts with an unselected object")
        var locked = scene
        locked.collections[scene.rootCollectionID]?.locked = true
        try require(operation.preview(target, in: locked, selection: selected).command == nil,
                    "Renamed a locked collection member")
        var other = operation
        other.mode = .affix
        other.prefix = "Left "
        other.suffix = " A"
        try require(other.preview(target, in: scene, selection: selected).rows.first?.after == "Left Cube A",
                    "Prefix and suffix not applied")
        other.mode = .replace
        other.find = "Cube"
        try require(other.preview(target, in: scene, selection: selected).command == nil, "Blank name accepted")
        other.replacement = "Camera"
        try require(other.preview(target, in: scene, selection: selected).command == nil, "Duplicate name accepted")
        other.replacement = "Block"
        try require(other.preview(target, in: scene, selection: selected).changes.count == 1,
                    "Replace changed nonmatching objects")
        try require(!editor.applyBatchRename(other, target: target, preview: plan) && !editor.canUndo,
                    "Accepted a stale preview")
        editor.renameSelection = nil
        try require(!editor.applyBatchRename(operation, target: target, preview: plan)
                    && editor.snapshot == scene && !editor.canUndo, "Cancel mutated the document")
        editor.beginBatchRename()
        guard let reopened = editor.renameSelection else { throw Failure("Could not reopen batch rename") }
        try require(editor.applyBatchRename(operation, target: reopened, preview: plan), "Could not commit batch rename")
        let after = editor.snapshot
        try require(after.objectOrder == scene.objectOrder && after.objects[ids[0]]?.name == "Part 09"
                    && after.objects[ids[1]]?.name == "Part 10" && editor.selection == selected
                    && after.revision == scene.revision + 1, "Rename changed IDs, order or selection")
        _ = try editor.performUndoThrowing()
        try require(editor.snapshot.objects == scene.objects && editor.selection == selected && !editor.canUndo,
                    "Rename failed to undo as one operation")
        _ = try editor.performRedoThrowing()
        try require(editor.snapshot.objects == after.objects, "Redo lost names")
    }

    static func checkObjectDeletion() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cube = scene.objectOrder[0]
        let camera = scene.objectOrder[1]
        let light = scene.objectOrder[2]
        scene.objects[cube]?.transform.translation.x = 2.25
        scene.objects[camera]?.parentID = cube
        scene.objects[light]?.parentID = camera
        scene.objects[light]?.viewportVisible = false
        let original = scene.worldMatrix(objectID: camera)
        let editor = DocumentEditorState(initialSnapshot: scene)
        editor.requestObjectDeletion([cube])
        guard let first = editor.deletionReview else { throw Failure("No parent review") }
        try require(first.descendants == [camera, light] && first.hidden == [light] && first.camera == camera,
                    "Subtree review missed affected objects")
        editor.deletionReview = nil
        try require(!editor.confirmDeletion(first, includeDescendants: true) && !editor.canUndo, "Cancel deleted objects")
        editor.deleteSelection()
        guard let second = editor.deletionReview else { throw Failure("No keyboard review") }
        editor.updateSelection { $0.selectSingleObject(camera) }
        try require(!editor.confirmDeletion(second, includeDescendants: true) && !editor.canUndo, "Stale delete applied")
        editor.requestObjectDeletion([cube])
        guard let third = editor.deletionReview else { throw Failure("No keep review") }
        try require(editor.confirmDeletion(third, includeDescendants: false), "Keep children failed")
        let after = editor.snapshot.worldMatrix(objectID: camera)
        try require(editor.snapshot.objects[cube] == nil && editor.snapshot.objects.count == 2
                    && editor.snapshot.objects[camera]?.parentID == nil && editor.snapshot.objects[light]?.parentID == camera
                    && after.columns.3 == original.columns.3, "Child moved or was removed")
        _ = try editor.performUndoThrowing()
        try require(editor.snapshot.objects == scene.objects && !editor.canUndo, "Hierarchy undo failed")
        editor.requestObjectDeletion([cube, camera])
        guard let all = editor.deletionReview else { throw Failure("No multi-object review") }
        try require(all.descendants == [light], "Overlapping subtrees were counted twice")
        try require(editor.confirmDeletion(all, includeDescendants: true) && editor.snapshot.objects.isEmpty,
                    "Explicit subtree delete failed")
        _ = try editor.performUndoThrowing()
        scene.objects[light]?.locked = true
        let locked = DocumentEditorState(initialSnapshot: scene)
        locked.requestObjectDeletion([cube])
        guard let plan = locked.deletionReview else { throw Failure("No lock review") }
        try require(!locked.confirmDeletion(plan, includeDescendants: true) && !locked.canUndo, "Locked descendant lost")
        let hidden = DocumentEditorState(initialSnapshot: scene)
        hidden.requestObjectDeletion([light])
        try require(hidden.deletionReview?.hidden == [light], "Hidden leaf bypassed review")
        let single = DocumentEditorState(initialSnapshot: .makeDefault())
        single.deleteSelection()
        try require(single.deletionReview == nil && single.snapshot.objects.count == 2, "Visible leaf deletion regressed")
    }

    static func checkInspectorTransforms() throws {
        var scene = DocumentSnapshot.makeDefault()
        guard let id = scene.defaultInitialSelection.activeObjectID, var object = scene.objects[id] else {
            throw Failure("Missing inspector object")
        }
        scene.displayUnit = .centimeters
        let authored = Transform(translation: [0.123456789, -2.345678901, 1e-10],
                                 rotation: Quatd.fromEulerXYZDegrees([13.1234567, -8.9876543, 21.567891]).negated,
                                 scale: [1.123456789, -2.3456789, 0.000011])
        object.transform = authored
        scene.objects[id] = object
        let placement = Transform(translation: [4, 5, 6], rotation: Quatd(axis: [0, 0, 1], angleDegrees: 90),
                                  scale: [2, 2, 2])
        let root = scene.rootCollectionID
        scene.sceneLayout = SceneLayout(scene: SceneDefinition(name: "Placed", placements: [root: placement]))
        let editor = DocumentEditorState(initialSnapshot: scene)
        var local = try TransformFields(snapshot: scene, object: object, world: false)
        var world = try TransformFields(snapshot: scene, object: object, world: true)
        try require(try !local.commit(to: editor), "Return rewrote abbreviated local values")
        try require(try !world.commit(to: editor), "Return recomposed the world transform")
        try require(!editor.isDirty && !editor.canUndo && editor.snapshot == scene, "No-op changed history")

        var invalid = local
        invalid.position.y = "10px"
        do { _ = try invalid.commit(to: editor); throw Failure("Accepted invalid units") }
        catch PolyCoreError.invalidOperation {}
        invalid = local
        invalid.scale.z = "0"
        do { _ = try invalid.commit(to: editor); throw Failure("Accepted singular scale") }
        catch TransformError.degenerateScale {}
        try require(!editor.isDirty && !editor.canUndo, "Rejected input changed history")

        local.position.x = "-125 mm"
        var expected = authored
        expected.translation.x = -0.125
        try require(try local.editedTransform() == expected, "Position edit rounded another channel")
        local.rotation.y = "32"
        guard let rotated = try local.editedTransform() else { throw Failure("Ignored rotation edit") }
        let degrees = rotated.rotation.toEulerXYZDegrees()
        try require(abs(degrees.x - 13.1234567) < 1e-10 && abs(degrees.y - 32) < 1e-10 &&
                    abs(degrees.z - 21.567891) < 1e-10, "Rotation edit used rounded neighbors")

        let prior = try scene.worldTransform(objectID: id)
        world.position.x = "750"
        guard let proposed = try world.editedTransform() else { throw Failure("Ignored world edit") }
        try require(proposed.rotation == authored.rotation && proposed.scale == authored.scale,
                    "World position edit changed local rotation or reflected scale")
        try require(try world.commit(to: editor), "World position edit did not commit")
        try require(editor.snapshot.objects[id]?.transform == proposed, "Reducer perturbed untouched channels")
        let placed = try editor.snapshot.worldTransform(objectID: id)
        try require(abs(placed.translation.x - 7.5) < 1e-12 &&
                    abs(placed.translation.y - prior.translation.y) < 1e-12 &&
                    abs(placed.translation.z - prior.translation.z) < 1e-12, "World edit ignored placement")
        _ = try editor.performUndoThrowing()
        try require(editor.snapshot.objects[id]?.transform == authored && !editor.canUndo, "Undo lost precision")

        scene.sceneLayout?.updateScene { $0.placements[root] = Transform(scale: [2, 1, 1]) }
        do {
            _ = try TransformFields(snapshot: scene, object: object, world: true)
            throw Failure("Sheared world transform silently fell back to local")
        } catch TransformError.unrepresentableShear {}
        object.transform = .identity
        scene.objects[id] = object
        var impossible = try TransformFields(snapshot: scene, object: object, world: true)
        impossible.rotation.z = "45"
        do { _ = try impossible.editedTransform(); throw Failure("Accepted world edit requiring local shear") }
        catch TransformError.unrepresentableShear {}
    }

    static func checkSelectionSets() throws {
        guard UserPreferences.shared.isIsolated,
              let defaults = UserDefaults(suiteName: "com.macpoly.MacPoly.isolated.\(ProcessInfo.processInfo.processIdentifier)") else {
            throw Failure("Selection set tests require isolated defaults")
        }
        func reject(_ operation: () throws -> Void) throws {
            do { try operation(); throw Failure("Invalid selection-set operation succeeded") }
            catch is SelectionSetError {}
        }

        var scene = DocumentSnapshot.makeDefault()
        let root = scene.rootCollectionID
        let branch = CollectionNode(name: "Tools", parentID: root)
        let hidden = CollectionNode(name: "Hidden", parentID: branch.id)
        let locked = CollectionNode(name: "Locked", parentID: branch.id)
        scene.collections[root]?.childCollectionIDs.append(branch.id)
        for group in [branch, hidden, locked] { scene.collections[group.id] = group }
        scene.collections[branch.id]?.childCollectionIDs = [hidden.id, locked.id]
        let objects = [branch.id, branch.id, hidden.id, locked.id, branch.id, branch.id].enumerated().map { i, group in
            SceneObject(name: "Tool \(i)", collectionID: group, childOrder: i, kind: .empty)
        }
        for object in objects {
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[object.collectionID]?.objectIDs.append(object.id)
        }
        let ids = objects.map(\.id)
        let order = [ids[1], ids[2], ids[3], ids[4], scene.objectOrder[0], ids[0]]
        let editor = DocumentEditorState(initialSnapshot: scene)
        editor.updateSelection {
            $0.selectedObjectIDs = order
            $0.activeObjectID = ids[2]
        }
        let set = try editor.saveSelectionSet(named: "  Tools  ")
        let original = editor.selectionSets.entries
        try require(original.first?.name == "Tools" && original.first?.objects == order, "Set name or order lost")
        let reloaded = SavedSelectionSets(documentID: scene.documentID, defaults: defaults)
        try require(reloaded.entries == original, "Selection set did not persist")
        try reject { try editor.saveSelectionSet(named: "TOOLS") }
        try reject { try editor.renameSelectionSet(set, to: "  ") }
        try reject { try editor.renameSelectionSet(set, to: String(repeating: "x", count: 65)) }
        try require(editor.selectionSets.entries == original, "Failed save or rename changed the list")
        var copy = scene
        copy.documentID = DocumentID()
        let other = DocumentEditorState(initialSnapshot: copy)
        try require(other.selectionSets.entries.isEmpty, "Selection set leaked to another document")
        try reject { try other.recallSelectionSet(set) }

        editor.clearSelection()
        try reject { try editor.updateSelectionSet(set) }
        editor.updateSelection { $0.cursor3D = SIMD3(1, 2, 3) }
        try editor.recallSelectionSet(set)
        try require(editor.selection.selectedObjectIDs == order && editor.selection.activeObjectID == ids[2]
                    && editor.selection.cursor3D == SIMD3(1, 2, 3), "Recall lost ordering, active object or cursor")
        try editor.history.beginPreview(label: "Selection guard").get()
        try reject { try editor.recallSelectionSet(set) }
        try reject { try editor.deleteSelectionSet(set) }
        try require(editor.hasActivePreview, "Recall discarded a preview")
        editor.history.cancelPreview()
        editor.updateSelection { $0.selectSingleObject(scene.objectOrder[0]); $0.mode = .edit }
        try reject { try editor.recallSelectionSet(set) }
        try reject { try editor.updateSelectionSet(set) }
        editor.updateSelection { $0.mode = .object }

        var detail = scene
        detail.objects[ids[1]]?.name = "Renamed"
        detail.objects.removeValue(forKey: ids[4])
        detail.objects[ids[5]]?.name = objects[4].name
        detail.objectOrder.removeAll { $0 == ids[4] }
        detail.collections[branch.id]?.objectIDs.removeAll { $0 == ids[4] }
        let layer = SceneViewLayer(collections: [hidden.id: .init(viewportVisible: false), locked.id: .init(locked: true)])
        detail.sceneLayout = SceneLayout(scene: SceneDefinition(name: "Detail", placements: [branch.id: .identity], layer: layer))
        let partial = DocumentEditorState(initialSnapshot: detail)
        let result = try partial.recallSelectionSet(set)
        try require(partial.selection.selectedObjectIDs == [ids[1], ids[0]] && partial.selection.activeObjectID == ids[0]
                    && result.hidden == 1 && result.locked == 1 && result.outside == 1 && result.removed == 1
                    && partial.statusBannerMessage == result.message, "Failed to skip unavailable members or report why")
        try require(partial.snapshot == detail && !partial.isDirty && !partial.canUndo, "Partial recall dirtied the scene")
        detail.objects[ids[0]]?.viewportVisible = false
        detail.objects[ids[1]]?.locked = true
        let blocked = DocumentEditorState(initialSnapshot: detail)
        blocked.updateSelection { $0.selectSingleObject(ids[5]) }
        let before = blocked.selection
        let skipped = try blocked.recallSelectionSet(set)
        try require(skipped.members.isEmpty && blocked.selection == before && editor.selectionSets.entries == original,
                    "Unavailable set cleared the current selection or pruned saved membership")

        try editor.renameSelectionSet(set, to: "Main")
        try editor.updateSelectionSet(set)
        let updated = SavedSelectionSets(documentID: scene.documentID, defaults: defaults)
        try require(updated.entries.first?.name == "Main" && updated.entries.first?.objects == [scene.objectOrder[0]]
                    && updated.entries.first?.id == set, "Updating a set lost identity or changed the wrong fields")
        try editor.deleteSelectionSet(set)
        try reject { try editor.recallSelectionSet(set) }
        try require(SavedSelectionSets(documentID: scene.documentID, defaults: defaults).entries.isEmpty
                    && editor.snapshot == scene && !editor.isDirty && !editor.canUndo, "Delete failed or changed the scene")
    }

    static func checkCollectionMoves() throws {
        try require(NSImage(systemSymbolName: "folder", accessibilityDescription: nil) != nil, "Missing move symbol")
        var scene = DocumentSnapshot.makeDefault()
        let ids = Array(scene.objectOrder.prefix(2))
        let root = scene.rootCollectionID
        scene.objects[ids[1]]?.parentID = ids[0]
        let destination = CollectionNode(name: "Assembly", parentID: root)
        scene.collections[destination.id] = destination
        scene.collections[root]?.childCollectionIDs.append(destination.id)
        let editor = DocumentEditorState(initialSnapshot: scene)
        editor.updateSelection { $0.selectedObjectIDs = ids.reversed(); $0.activeObjectID = ids[0] }
        let selection = editor.selection
        editor.beginCollectionMove()
        guard let move = editor.collectionMove else { throw Failure("Missing move request") }
        func reject(_ operation: () throws -> Void) throws {
            do { try operation(); throw Failure("Invalid collection move allowed") }
            catch PolyCoreError.invalidOperation {}
        }
        try reject { _ = try move.plan(in: scene, destination: root, newName: nil) }
        try reject { _ = try move.plan(in: scene, destination: root, newName: "  ") }
        try reject { _ = try move.plan(in: scene, destination: root, newName: "assembly") }
        var unavailable = scene
        unavailable.collections[destination.id]?.locked = true
        try reject { _ = try move.plan(in: unavailable, destination: destination.id, newName: nil) }
        unavailable = scene
        unavailable.objects[ids[0]]?.locked = true
        try reject { _ = try move.plan(in: unavailable, destination: destination.id, newName: nil) }
        unavailable = scene
        unavailable.collections[destination.id]?.renderVisible = false
        let warning = try move.plan(in: unavailable, destination: destination.id, newName: nil)
        try require(warning.visibilityChanges == 2, "Render visibility changes not reported")
        var shared = scene
        var layout = shared.editableSceneLayout()
        layout.scenes.append(SceneDefinition(name: "Close-up", placements: [destination.id: .identity]))
        shared.sceneLayout = layout
        try reject { _ = try move.plan(in: shared, destination: destination.id, newName: nil) }
        try require(!editor.isDirty && !editor.canUndo, "Planning edited the scene")
        try require(try editor.applyCollectionMove(move, destination: destination.id, newName: nil), "Move rejected")
        try require(editor.snapshot.collections[destination.id]?.objectIDs == ids && editor.snapshot.objectOrder == scene.objectOrder &&
                    editor.snapshot.worldMatrix(objectID: ids[1]) == scene.worldMatrix(objectID: ids[1]) &&
                    editor.selection == selection, "Lost membership, parent, order, pose or selection")
        _ = try editor.performUndoThrowing()
        try require(editor.snapshot.collections == scene.collections && !editor.canUndo, "Move did not undo together")
        try reject { _ = try editor.applyCollectionMove(move, destination: root, newName: "Stale") }
        editor.beginCollectionMove()
        guard let new = editor.collectionMove else { throw Failure("Missing request for a new collection") }
        try require(try editor.applyCollectionMove(new, destination: destination.id, newName: "  Parts "),
                    "Could not create nested collection")
        guard let child = editor.snapshot.collections[destination.id]?.childCollectionIDs.first else {
            throw Failure("Collection created at wrong level")
        }
        try require(editor.snapshot.collections[child]?.name == "Parts" && editor.snapshot.collections[child]?.objectIDs == ids,
                    "New collection missed selected objects")
        _ = try editor.performUndoThrowing()
        try require(editor.snapshot.collections == scene.collections && editor.snapshot.objects == scene.objects &&
                    !editor.canUndo, "Undo did not restore membership and remove new collection together")
        _ = try editor.performRedoThrowing()
        try require(editor.snapshot.collections[child]?.objectIDs == ids, "Redo lost collection identity")
    }

    static func checkArrangeObjects() throws {
        var scene = DocumentSnapshot.makeDefault()
        guard let base = scene.defaultInitialSelection.activeObjectID,
              var mesh = scene.objects[base]?.kind.meshData else { throw Failure("Missing starter cube") }
        let root = scene.rootCollectionID
        let middle = SceneObject(name: "Middle", collectionID: root, childOrder: 3,
            transform: Transform(translation: [6, 2, 3], scale: [2, 1, 1]), kind: .mesh(mesh))
        let last = SceneObject(name: "Last", collectionID: root, childOrder: 4,
            transform: Transform(translation: [16, 8, 6]), kind: .mesh(mesh))
        for object in [middle, last] {
            scene.objects[object.id] = object
            scene.collections[root]?.objectIDs.append(object.id)
            scene.objectOrder.append(object.id)
        }
        mesh.modifiers = [.init(kind: .array(count: 2, offset: [2, 0, 0], rotationDegrees: .zero, scale: [1, 1, 1]))]
        scene.objects[base]?.kind = .mesh(mesh)

        func editorFor(_ scene: DocumentSnapshot) -> DocumentEditorState {
            let editor = DocumentEditorState(initialSnapshot: scene)
            editor.updateSelection {
                $0.selectedObjectIDs = [middle.id, base, last.id]
                $0.activeObjectID = last.id
            }
            return editor
        }
        let editor = editorFor(scene)
        let selection = editor.selection
        editor.beginArrangeObjects()
        guard let target = editor.arrangeSelection else { throw Failure("Arrange did not open") }
        var settings = ArrangeObjects()
        settings.edge = .maximum
        let align = settings.preview(target)
        try require(align.rows.map(\.offset) == [14, 9, 0], "Active maximum ignored evaluated array bounds")
        settings.reference = .selection
        settings.edge = .minimum
        try require(settings.preview(target).rows.map(\.offset) == [0, -5, -16], "Selection minimum used origins")
        settings.axis = .y
        settings.edge = .center
        try require(settings.preview(target).rows.map(\.offset) == [4, 2, -4], "Selection center was not the union center")
        settings.reference = .active
        settings.axis = .z
        try require(settings.preview(target).rows.map(\.offset) == [6, 3, 0], "Wrong Z alignment")
        settings.mode = .centers
        settings.axis = .x
        try require(settings.preview(target).rows.map(\.offset) == [0, 2.5, 0], "Centers must keep the endpoints fixed")
        settings.mode = .gaps
        let gaps = settings.preview(target)
        try require(gaps.rows.map(\.offset) == [0, 3, 0], "Equal gaps must account for different object widths")
        try require(!editor.applyArrangeObjects(settings, target: target, preview: align) && !editor.canUndo,
                    "Applied a stale arrangement preview")
        try require(editor.applyArrangeObjects(settings, target: target, preview: gaps), "Equal gaps failed")
        try require(editor.snapshot.objects[middle.id]?.transform.translation == [9, 2, 3] &&
                    editor.snapshot.objects[middle.id]?.transform.scale == [2, 1, 1] &&
                    editor.snapshot.revision == scene.revision + 1 && editor.selection == selection,
                    "Distribution changed unrelated axes, scale, history or selection")
        _ = try editor.performUndoThrowing()
        try require(editor.snapshot.objects == scene.objects && editor.selection == selection && !editor.canUndo,
                    "Distribution did not undo in one step")
        try require(!editor.applyArrangeObjects(settings, target: target, preview: gaps),
                    "Accepted a target from a previous history generation")

        editor.beginArrangeObjects()
        guard let reopened = editor.arrangeSelection else { throw Failure("Could not reopen arrange") }
        editor.updateSelection { $0.activeObjectID = middle.id }
        try require(!editor.applyArrangeObjects(settings, target: reopened, preview: gaps), "Active selection changed")
        editor.updateSelection { $0.activeObjectID = last.id }
        _ = editor.history.beginPreview(label: "Preview")
        try require(!editor.canArrangeObjects && !editor.applyArrangeObjects(settings, target: reopened, preview: gaps),
                    "Arrange accepted an active preview")
        editor.history.cancelPreview()

        var placed = scene
        let parent = SceneObject(name: "Parent", collectionID: root, childOrder: 5,
            transform: Transform(rotation: Quatd(axis: [0, 0, 1], angleDegrees: 90), scale: [2, 3, 1]), kind: .empty)
        placed.collections[root]?.objectIDs.append(parent.id)
        placed.objectOrder.append(parent.id)
        placed.objects[parent.id] = parent
        placed.objects[middle.id]?.parentID = parent.id
        let placement = Transform(translation: [8, 9, 0], rotation: Quatd(axis: [0, 0, 1], angleDegrees: 90), scale: [2, 1, 1])
        placed.sceneLayout = SceneLayout(scene: SceneDefinition(name: "Rotated", placements: [root: placement]))
        let nested = editorFor(placed)
        nested.beginArrangeObjects()
        guard let placedTarget = nested.arrangeSelection else { throw Failure("Static transformed parent rejected") }
        settings = ArrangeObjects()
        settings.axis = .y
        let plan = settings.preview(placedTarget)
        try require(plan.changes.count == 2 && nested.applyArrangeObjects(settings, target: placedTarget, preview: plan),
                    "Failed to convert world offsets through placement and scaled parent")
        let expectedY = nested.evaluatedBounds([last.id]).center.y
        for id in [base, middle.id] {
            try require(abs(nested.evaluatedBounds([id]).center.y - expectedY) < 1e-7, "World positions differ after alignment")
        }
        _ = try nested.performUndoThrowing()
        try require(nested.snapshot.objects == placed.objects && !nested.canUndo, "Multi-object alignment was not atomic")

        func rejected(_ source: DocumentSnapshot) -> Bool {
            let candidate = editorFor(source)
            return (try? ArrangeSelection(editor: candidate)) == nil && !candidate.canUndo
        }
        var invalid = scene
        invalid.collections[root]?.locked = true
        try require(rejected(invalid), "Accepted a locked collection")
        invalid = scene
        invalid.objects[middle.id]?.parentID = base
        try require(rejected(invalid), "Accepted selected parent and child")
        invalid = scene
        invalid.objects[middle.id]?.constraints = [.init(kind: .orbitAround(
            targetObjectID: nil, radius: 1, speedDegreesPerSecond: 45, axis: .y, phaseDegrees: 0))]
        try require(rejected(invalid), "Accepted constrained transforms")
        invalid = scene
        let clip = AnimationClip(name: "Motion", tracks: [AnimationTrack(target: .objectTranslation(middle.id),
            keyframes: [.init(tick: 0, value: .vec3([2, 1, 0]))])])
        invalid.clips[clip.id] = clip
        try require(rejected(invalid), "Accepted an animated mesh")
        invalid = scene
        invalid.propertyAnimation = PropertyAnimation(drivers: [.init(target: .init(base.rawValue, .locationZ), expression: "1")])
        try require(rejected(invalid), "Accepted a driven transform")
    }

    static func run() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1" else {
            throw Failure("Use the keyboard smoke runner with isolated defaults")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        try require(app.activationPolicy() == .prohibited, "Cannot prohibit activation")
        let launchDelegate = AppDelegate()
        app.finishLaunching()
        var scene = DocumentSnapshot.makeDefault()
        guard let id = scene.defaultInitialSelection.activeObjectID else { throw Failure("Missing active object") }
        let keys = [0, 8, 24].map { frame in
            Keyframe(tick: TimeClock.frameToTicks(frame: frame, fps: 24),
                     value: .vec3(SIMD3<Double>(Double(frame), 1, 2)))
        }
        let clip = AnimationClip(name: "Route", tracks: [AnimationTrack(target: .objectTranslation(id), keyframes: keys)])
        scene.clips[clip.id] = clip
        scene.renderSettings.activeClipID = clip.id
        try checkOpenRecent(launchDelegate)
        try checkSavedViews(scene)
        try checkSceneTree()
        try checkBatchRename()
        try checkObjectDeletion()
        try checkInspectorTransforms()
        try checkSelectionSets()
        try checkCollectionMoves()
        try checkArrangeObjects()
        try checkStudioLayout(scene)
        try checkMeshMenu(launchDelegate)
        try checkProject(scene)
        try checkConsole()
        try checkDocumentText()
        try checkAreas(scene)
        try checkStudios(scene)
        let a = DocumentEditorState(initialSnapshot: scene)
        let b = DocumentEditorState(initialSnapshot: scene)
        try require(a.preferences.isIsolated && b.preferences.isIsolated, "Expected isolated defaults")
        let first = try host(KeyframeBrowser(editor: a, clip: clip))
        defer { first.orderOut(nil) }
        let second = try host(KeyframeBrowser(editor: b, clip: clip))
        defer { second.orderOut(nil) }
        try selectNext(first, in: outline(first, count: 3, selected: [0]))
        _ = try outline(first, count: 3, selected: [1])
        try enterOffset(first, digits: [3])
        try keyboard(first, code: 53, text: "\u{1b}", shortcut: true)
        _ = try outline(first, count: 3, selected: [1])
        try require(a.snapshot == scene && !a.canUndo && a.currentFrame == 0, "Escape changed document state")
        // Exercise local draft validation. Avoid the standard app alert sound
        // used for failed reducer commands, such as a key collision.
        try enterOffset(first, digits: [1, 0, 0, 0, 0, 0, 1])
        try keyboard(first, code: 36, text: "\r", shortcut: true)
        try require(a.snapshot == scene && !a.canUndo && find(first.contentView, NSTextField.self) != nil,
                    "Out-of-range frame offset was not rejected in place")
        try keyboard(first, code: 53, text: "\u{1b}", shortcut: true)
        _ = try outline(first, count: 3, selected: [1])
        try enterOffset(first, digits: [3])
        try keyboard(first, code: 36, text: "\r", shortcut: true)
        try wait("Apply did not move the selected key from frame 8 to frame 11") {
            a.currentFrame == 11 && a.selectedKeyIDs == [keys[1].id] &&
                a.activeClip?.tracks.first?.keyframes.first(where: { $0.id == keys[1].id })?.tick == clip.tick(atFrame: 11)
        }
        try require(a.canUndo && b.snapshot == scene && !b.canUndo && b.currentFrame == 0, "Edit crossed windows")
        _ = try a.performUndoThrowing()
        try require(a.activeClip == clip && !a.canUndo, "Undo did not restore the clip in one step")
        try selectNext(second, in: outline(second, count: 3, selected: [0]))
        try selectNext(second, in: outline(second, count: 3, selected: [1]), extend: true)
        _ = try outline(second, count: 3, selected: [1, 2])
        try keyboard(second, code: 36, text: "\r", shortcut: true)
        try require(b.currentFrame == 8 && b.selectedKeyIDs == [keys[1].id, keys[2].id] && !b.canUndo,
                    "Select and Go changed the clip or selected incorrect keys")
        let c = DocumentEditorState(initialSnapshot: scene)
        let graph = GeometryNodeGraph.makeNoiseDisplacePreset()
        c.applyGeometryNodePreset(graph)
        let before = c.snapshot
        let nodes = try host(NodeGraphEditorView(editorState: c))
        defer { nodes.orderOut(nil) }
        try require(find(nodes.contentView, NSTableView.self) == nil, "Expected graph canvas")
        try keyboard(nodes, code: 37, text: "l", flags: [.command, .option], shortcut: true)
        try selectNext(nodes, in: outline(nodes, count: graph.nodes.count, selected: [0]))
        _ = try outline(nodes, count: graph.nodes.count, selected: [1])
        try keyboard(nodes, code: 37, text: "l", flags: [.command, .option], shortcut: true)
        try wait("Failed to return to canvas") { find(nodes.contentView, NSTableView.self) == nil }
        try require(c.snapshot == before && !app.isActive, "Browsing nodes changed the scene or activated the host")
    }

    static func main() {
        do {
            try run()
            print(#"{"keyboardSmoke":"pass","localOnly":true,"delete":true,"inspector":true,"sets":true,"collections":true,"arrange":true,"openRecent":true,"savedViews":true,"sceneTree":true,"batchRename":true,"axRows":true,"escape":true,"invalidOffset":true,"undo":true,"multiSelect":true,"nodeList":true,"shaderPass":true,"drawing":true,"sessionReports":true,"areaFocus":true,"console":true,"documentText":true,"projectSave":true,"meshMenu":true,"multiFaceKnife":true,"vertexSlide":true,"bevelUnits":true,"boundaryExtrusion":true,"voiceOver":"unverified"}"#)
        } catch {
            FileHandle.standardError.write(Data(("Keyboard smoke failed: " + String(describing: error) + "\n").utf8))
            exit(1)
        }
    }
}
