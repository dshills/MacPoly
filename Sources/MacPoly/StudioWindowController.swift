import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyAutomation
import PolyExchange

// MARK: - Studio Window Controller (PLAT-02 / UI-01 / UI-02 Menu Action Routing)

@MainActor
public final class StudioWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    public unowned let macPolyDocument: MacPolyDocument
    private(set) var previewPanel: NSPanel?
    var scriptWindow: ScriptWindow?
    var cadLinkWindow: CADLinkWindow?
    var characterStudio: CharacterStudioWindow?
    private(set) var previewSession: QuickRenderSession?
    private(set) var chrome: StudioChrome
    private var hostingController: NSHostingController<StudioRootView>
    /// Work from a drop that waits for the sheet before it to close.
    var dropSteps: [DropStep] = []

    public init(document: MacPolyDocument) {
        self.macPolyDocument = document
        let chrome = StudioChrome(editor: document.editorState)
        self.chrome = chrome
        let rootView = StudioRootView(editorState: document.editorState, chrome: chrome)
        self.hostingController = NSHostingController(rootView: rootView)
        hostingController.sceneBridgingOptions = [.toolbars]

        let window = NSWindow(contentViewController: hostingController)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.titleVisibility = .visible
        window.isMovableByWindowBackground = false
        window.tabbingIdentifier = "MacPolyDocumentTabGroup"
        window.tabbingMode = UserPreferences.shared.openDocumentsInTabs ? .preferred : .disallowed
        window.contentMinSize = NSSize(width: 1024, height: 700)
        window.setContentSize(NSSize(width: 1440, height: 900))
        window.title = document.displayName ?? "Untitled"
        window.collectionBehavior = [.fullScreenPrimary]
        window.isRestorable = true
        // AppKit stores frames in the user's own preferences, which an isolated session must not touch.
        if !UserPreferences.shared.isIsolated { window.setFrameAutosaveName("MacPolyStudioWindow") }

        super.init(window: window)
        window.delegate = self
        connectDrops()
        connectImports()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func rebindEditorState() {
        connectImports()
        previewPanel?.close()
        scriptWindow?.close()
        scriptWindow = nil
        cadLinkWindow?.close()
        cadLinkWindow = nil
        // The independent recipe survives a revert. Insert resolves the current
        // editor through its owner and rejects a command made for the old one.
        // Panels act on the document they were opened for, so a reverted document gets a fresh set.
        chrome = StudioChrome(editor: macPolyDocument.editorState)
        hostingController.rootView = StudioRootView(editorState: macPolyDocument.editorState, chrome: chrome)
        dropSteps = []
        connectDrops()
    }

    private func connectImports() {
        macPolyDocument.editorState.presentImport = { [weak self] in self?.presentExchange($0, files: $1) }
    }

    /// Powers the native macOS `+` button in the window tab bar!
    @objc override public func newWindowForTab(_ sender: Any?) {
        (NSDocumentController.shared as? MacPolyDocumentController)?.newTabAction(sender)
    }

    var state: DocumentEditorState { macPolyDocument.editorState }

    // MARK: - NSWindowDelegate (Suspend Live Preview on Document Switch per UI-01)

    public func windowDidResignKey(_ notification: Notification) {
        // Persist editor camera layout separately from authored cameras (UI-01)
        state.persistEditorCamera()
    }

    public func windowDidEndSheet(_ notification: Notification) {
        guard !dropSteps.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in self?.continueDrop() }
    }

    // MARK: - Menu Validation (Never Route to Background Document, PLAT-02)

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(quickRenderPreview(_:)) { return state.isMetalAvailable }
        // Dynamic named Undo/Redo labels (UI-02 / PLAT-02)
        if menuItem.action == #selector(performStudioUndo(_:)) {
            if let label = state.undoLabel {
                menuItem.title = "Undo \(label)"
            } else {
                menuItem.title = "Undo"
            }
            return state.canUndo
        }
        if menuItem.action == #selector(performStudioRedo(_:)) {
            if let label = state.redoLabel {
                menuItem.title = "Redo \(label)"
            } else {
                menuItem.title = "Redo"
            }
            return state.canRedo
        }

        // A sheet covers the scene, so nothing behind it may change.
        if menuItem.action == #selector(selectAllAction(_:)) { return window?.attachedSheet == nil }
        if let known = validateClipboardItem(menuItem) { return known }
        if menuItem.action == #selector(lastActionMenuAction(_:)) { return validateLastActionItem(menuItem) }
        if menuItem.action == #selector(precisionMenuAction(_:)) { return validatePrecisionItem(menuItem) }
        if menuItem.action == #selector(changeVisibilityAction(_:)) { return validateVisibilityItem(menuItem) }
        if menuItem.action == #selector(chooseSelectShapeAction(_:)) { return validateSelectShapeItem(menuItem) }
        if menuItem.action == #selector(moveToCollectionAction(_:)) { return state.canMoveSelection }
        if menuItem.action == #selector(arrangeObjectsAction(_:)) { return state.canArrangeObjects }
        if menuItem.action == #selector(batchRenameAction(_:)) { return state.canBatchRename }
        if menuItem.action == #selector(curveCommandAction(_:)) {
            guard let id = menuItem.representedObject as? String, let command = CurveCommand(rawValue: id) else { return false }
            let now = state.preferences.commandRegistry.evaluateAvailability(commandID: id, context: state.currentCommandContext)
            // The tooltip says what to do before the command can run.
            menuItem.toolTip = now.disabledReason ?? command.tooltip
            return now.isEnabled && window?.attachedSheet == nil
        }
        if menuItem.action == #selector(assetCommand(_:)) || menuItem.action == #selector(compositingAction(_:)) {
            guard let id = menuItem.representedObject as? String, window?.attachedSheet == nil else { return false }
            return state.preferences.commandRegistry.evaluateAvailability(commandID: id, context: state.currentCommandContext).isEnabled
        }
        if menuItem.action == #selector(meshEdgeRoute(_:)) {
            guard let id = menuItem.representedObject as? String, MeshEdgeRoute(rawValue: id) != nil else { return false }
            return state.preferences.commandRegistry.evaluateAvailability(commandID: id, context: state.currentCommandContext).isEnabled
        }
        if menuItem.action == #selector(meshMergeFaces(_:)) {
            guard let id = menuItem.representedObject as? String, FaceMergeMode(rawValue: id) != nil else { return false }
            return state.preferences.commandRegistry.evaluateAvailability(commandID: id, context: state.currentCommandContext).isEnabled
        }
        if menuItem.action == #selector(meshToolAction(_:)) {
            guard let id = menuItem.representedObject as? String, MeshTool(commandID: id) != nil else { return false }
            return state.preferences.commandRegistry.evaluateAvailability(commandID: id, context: state.currentCommandContext).isEnabled
        }
        if menuItem.action == #selector(meshShading(_:)) {
            guard let id = menuItem.representedObject as? String, MeshShadingAction(rawValue: id) != nil else { return false }
            return state.preferences.commandRegistry.evaluateAvailability(commandID: id, context: state.currentCommandContext).isEnabled
        }

        if menuItem.action == #selector(meshQuadDraw(_:)) {
            menuItem.state = state.quadDraw.isActive ? .on : .off
            return state.quadDraw.isActive ||
                state.preferences.commandRegistry.evaluateAvailability(commandID: "model.quadDraw", context: state.currentCommandContext).isEnabled
        }
        if menuItem.action == #selector(meshKnifePath(_:)) { menuItem.state = state.knife.owns(state) ? .on : .off }
        if menuItem.action == #selector(meshQuadRemesh(_:)) {
            return state.preferences.commandRegistry.evaluateAvailability(commandID: "model.quadRemesh", context: state.currentCommandContext).isEnabled
        }
        if menuItem.action == #selector(meshVertexSlide(_:)) {
            return state.preferences.commandRegistry.evaluateAvailability(commandID: "model.vertexSlide", context: state.currentCommandContext).isEnabled
        }
        if menuItem.action == #selector(meshExtrudeEdges(_:)) {
            return state.preferences.commandRegistry.evaluateAvailability(commandID: "model.extrudeEdges", context: state.currentCommandContext).isEnabled
        }
        if menuItem.action == #selector(meshSpinProfile(_:)) {
            let selection = state.selection
            return selection.mode == .edit && selection.domain == .edge && selection.selectedObjectIDs.count == 1 &&
                selection.componentCount(in: .edge) > 0 && state.isMetalAvailable && !state.hasActivePreview
        }
        if menuItem.action == #selector(meshExtrudeIndividual(_:)) {
            return state.selection.componentCount(in: .face) > 0 && state.selection.mode == .edit &&
                state.isMetalAvailable && !state.hasActivePreview
        }

        let editOnlyActions: Set<Selector> = [
            #selector(domainVertex(_:)),
            #selector(domainEdge(_:)),
            #selector(domainFace(_:)),
            #selector(meshExtrude(_:)),
            #selector(meshInset(_:)),
            #selector(meshBevel(_:)),
            #selector(meshLoopCut(_:)),
            #selector(toggleProportionalEditingAction(_:)),
            #selector(meshPokeFaces(_:)),
            #selector(meshShrinkFatten(_:)),
            #selector(meshSmoothVertices(_:)),
            #selector(meshToSphere(_:)),
            #selector(meshSubdivideFaces(_:)),
            #selector(meshSymmetrize(_:)),
            #selector(meshSpinFaces(_:)),
            #selector(meshConnect(_:)),
            #selector(meshKnife(_:)),
            #selector(meshKnifePath(_:)),
            #selector(meshSlide(_:)),
            #selector(meshFillLoop(_:)),
            #selector(meshGridFill(_:)),
            #selector(meshBridgeLoops(_:)),
            #selector(meshMergeCenter(_:)),
            #selector(meshMergeActive(_:)),
            #selector(meshWeldByDistance(_:)),
            #selector(meshDeleteLoose(_:)),
            #selector(meshSplitEdges(_:)),
            #selector(meshDissolveEdges(_:)),
            #selector(meshSeparateFaces(_:)),
            #selector(meshFlipNormals(_:)),
            #selector(meshRecalculateNormals(_:)),
            #selector(meshTriangulate(_:))
        ]
        if menuItem.action == #selector(meshDissolveVertices(_:)) {
            return state.isMetalAvailable && !state.hasActivePreview &&
                state.preferences.commandRegistry.evaluateAvailability(
                    commandID: "model.dissolveVertices", context: state.currentCommandContext).isEnabled
        }
        if menuItem.action == #selector(selectMeshTopology(_:)) {
            let selection = state.selection
            guard selection.mode == .edit, !state.hasActivePreview else { return false }
            if menuItem.tag == 15 || menuItem.tag == 16 {
                return state.preferences.commandRegistry.evaluateAvailability(
                    commandID: menuItem.tag == 15 ? "select.mirror" : "select.sideOfActive",
                    context: state.currentCommandContext).isEnabled
            }
            if menuItem.tag == 14 { return selection.domain == .face && selection.componentCount(in: .face) > 0 }
            if menuItem.tag == 13 { return selection.componentCount(in: selection.domain) > 0 }
            if menuItem.tag >= 10 {
                return selection.totalComponentCount > 0 && selection.domain == (menuItem.tag == 10 ? .face : .edge)
            }
            if menuItem.tag == 8 { return selection.totalComponentCount >= 2 }
            if menuItem.tag == 4 {
                return selection.domain == .edge && !selection.selectedEdgeIDs.isEmpty
            }
            return menuItem.tag < 5 || selection.totalComponentCount > 0
        }
        if let action = menuItem.action, editOnlyActions.contains(action) {
            return state.selection.mode == .edit && state.isMetalAvailable && !state.hasActivePreview
        }
        return true
    }

    // MARK: - File / Exchange Actions

    @objc public func saveCopyAction(_ sender: Any?) {
        macPolyDocument.afterMaterialEdits { [weak self] in _ = self?.macPolyDocument.runSaveCopyPanel() }
    }

    @objc public func motionCaptureAction(_ sender: Any?) {
        presentMotionCapture()
    }

    func presentMotionCapture(source: URL? = nil) {
        guard let window, window.attachedSheet == nil else { return }
        let sheet = NSWindow()
        sheet.title = "Motion Capture (BVH)"
        sheet.styleMask = [.titled]
        sheet.contentViewController = NSHostingController(rootView: BVHMotionView(editor: state, source: source, bring: { [weak self, weak sheet, weak window] url in
            if let sheet { window?.endSheet(sheet) }
            DispatchQueue.main.async { self?.presentMoveTransfer(source: url) }
        }) { [weak sheet, weak window] in
            if let sheet { window?.endSheet(sheet) }
        })
        window.beginSheet(sheet)
    }

    @objc public func bringMoveAction(_ sender: Any?) {
        presentMoveTransfer()
    }

    func presentMoveTransfer(source: URL? = nil) {
        guard let window, window.attachedSheet == nil else { return }
        let sheet = NSWindow(), model = MoveTransferModel(state)
        if let source { model.read(source) }
        sheet.title = "Bring a Move"
        sheet.styleMask = [.titled]
        sheet.contentViewController = NSHostingController(rootView: MoveTransferView(model: model) { [weak sheet, weak window] in
            if let sheet { window?.endSheet(sheet) }
        })
        window.beginSheet(sheet)
    }

    @objc public func matchVideoAction(_ sender: Any?) {
        presentMatchVideo()
    }

    func presentMatchVideo(source: URL? = nil) {
        guard let window, window.attachedSheet == nil else { return }
        let sheet = NSWindow(), model = FootageMatchModel(state)
        if let source { model.read(source) }
        sheet.title = "Match Video"
        sheet.styleMask = [.titled]
        sheet.contentViewController = NSHostingController(rootView: FootageMatchView(model: model) { [weak sheet, weak window] in
            // Not when the view disappears: that also happens while the sheet opens, and it would stop a video that was dropped.
            model.stop()
            if let sheet { window?.endSheet(sheet) }
        })
        window.beginSheet(sheet)
    }

    @objc public func fewerBonesAction(_ sender: Any?) {
        guard let window, window.attachedSheet == nil else { return }
        let sheet = NSWindow()
        sheet.title = "Fewer Bones for a Game"
        sheet.styleMask = [.titled]
        sheet.contentViewController = NSHostingController(rootView: FewerBonesView(model: FewerBonesModel(state)) { [weak sheet, weak window] in
            if let sheet { window?.endSheet(sheet) }
        })
        window.beginSheet(sheet)
    }

    @objc public func exchangeProfilesAction(_ sender: Any?) {
        macPolyDocument.afterMaterialEdits { [weak self] in self?.presentExchangeProfiles() }
    }

    func presentExchangeProfiles(source: (format: ExchangeFormat, url: URL)? = nil) {
        guard let window, window.attachedSheet == nil else { return }
        let sheet = NSWindow()
        sheet.title = "Exchange Profiles"
        sheet.styleMask = [.titled]
        let content = ExchangeStudioView(snapshot: state.committedSnapshot, selection: state.selection,
                                        frame: state.currentFrame, source: source) { [weak window, weak sheet] in
            if let sheet { window?.endSheet(sheet) }
        }
        sheet.contentViewController = NSHostingController(rootView: content)
        window.beginSheet(sheet)
    }

    @objc public func extensionManagerAction(_ sender: Any?) {
        guard let window, window.attachedSheet == nil else { return }
        let sheet = NSWindow()
        sheet.title = "Extensions"
        sheet.styleMask = [.titled]
        sheet.contentViewController = NSHostingController(rootView: ExtensionManagerView(editor: state) { [weak sheet,weak window] in
            if let sheet { window?.endSheet(sheet) }
        })
        window.beginSheet(sheet)
    }

    @objc public func textStudioAction(_ sender: Any?) {
        guard let window, window.attachedSheet == nil else { return }
        let sheet = NSWindow()
        sheet.title = "Text Editor"
        sheet.styleMask = [.titled]
        sheet.contentViewController = NSHostingController(rootView: TextStudioView(editor: state) { [weak sheet,weak window] in
            if let sheet { window?.endSheet(sheet) }
        })
        window.beginSheet(sheet)
    }

    @objc public func automationConsoleAction(_ sender: Any?) {
        guard let window, window.attachedSheet == nil else { return }
        let sheet = NSWindow()
        sheet.title = "Automation Console"
        sheet.styleMask = [.titled]
        sheet.contentViewController = NSHostingController(rootView: AutomationConsoleView(editor: state) { [weak sheet,weak window] in
            if let sheet { window?.endSheet(sheet) }
        })
        window.beginSheet(sheet)
    }

    // Attach preflight to the document that handled the File menu action.
    // The save panel remains a separate step after explicit loss approval.
    func presentExchange(_ kind: DocumentEditorState.ExchangeSheetKind, files: [URL] = []) {
        guard let window, window.attachedSheet == nil else { return }
        let sheet = NSWindow()
        sheet.styleMask = [.titled]
        sheet.title = "Exchange Preflight"
        let content = ExchangeSheetContainerView(editorState: state, kind: kind, files: files) { [weak sheet, weak window] in
            guard let sheet, window?.attachedSheet === sheet else { return }
            window?.endSheet(sheet)
        }
        sheet.contentViewController = NSHostingController(rootView: content)
        window.beginSheet(sheet)
    }

    @objc public func importGLBAction(_ sender: Any?) {
        state.beginImportGLB()
    }

    @objc public func importOBJAction(_ sender: Any?) {
        state.beginImportOBJ()
    }

    @objc public func exportGLBAction(_ sender: Any?) {
        presentExchange(.exportGLB(currentPose: false))
    }

    @objc public func exportCurrentPoseGLBAction(_ sender: Any?) {
        presentExchange(.exportGLB(currentPose: true))
    }

    @objc public func exportOBJAction(_ sender: Any?) {
        presentExchange(.exportOBJ)
    }

    @objc public func exportUSDZAction(_ sender: Any?) {
        presentExchange(.exportUSDZ(currentPose: false))
    }

    @objc public func projectSettingsAction(_ sender: Any?) {
        guard window?.attachedSheet == nil else { return }
        state.showProjectSettings = true
    }

    @objc public func manageImageLinksAction(_ sender: Any?) {
        state.showImageLinks = true
    }

    @objc public func exportCurrentPoseUSDZAction(_ sender: Any?) {
        presentExchange(.exportUSDZ(currentPose: true))
    }

    @objc public func importFBXAction(_ sender: Any?) {
        state.beginImportFBX()
    }

    @objc public func importUSDZAction(_ sender: Any?) {
        state.beginImportUSD()
    }

    @objc public func importSTLAction(_ sender: Any?) {
        presentExchange(.importScene)
    }

    @objc public func importSceneAction(_ sender: Any?) {
        presentExchange(.importScene)
    }

    @objc public func exportSTLAction(_ sender: Any?) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(state.snapshot.name).stl"
        panel.title = "Export Binary STL for 3D Printing (mm)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snapshot = state.committedSnapshot
        ExportProgress("Export STL").run({ progress in
            var options = STLExportOptions(overwrite: true)
            let report = STLExchange.preflight(snapshot: snapshot, options: options)
            try await progress.approve([("STL", report)])
            options.approvedLosses = report.requiredLossCodes
            await progress.update("Checking print readiness…")
            let prep = STLExchange.analyze3DPrintReadiness(snapshot: snapshot)
            try Task.checkCancellation()
            await progress.update("Writing STL…")
            let res = try STLExchange.exportSTL(snapshot: snapshot, to: url, options: options)
            return String(format: "Exported STL '%@' (%d tris, %.1f cm³, est %.1fg PLA)",
                          url.lastPathComponent, res.triangleCount, prep.totalVolumeCubicCM, prep.estimatedPLAMassGrams)
        }) { [weak state] message in state?.statusBannerMessage = message }
    }

    @objc public func deliverAssetPackageAction(_ sender: Any?) {
        macPolyDocument.afterMaterialEdits { [weak self] in self?.deliverAssetPackage() }
    }

    private func deliverAssetPackage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Deliver Here"
        panel.title = "Deliver Multi-Platform Asset Package (GLB + USDZ + OBJ)"
        panel.message = "Creates a new delivery folder here. Existing packages are never replaced."
        guard panel.runModal() == .OK, let dirURL = panel.url else { return }
        ExportProgress.deliver(state.committedSnapshot, to: dirURL) { [weak state] message in
            state?.statusBannerMessage = message
        }
    }

    // MARK: - Edit Actions

    @objc public func performStudioUndo(_ sender: Any?) { state.performUndo() }
    @objc public func performStudioRedo(_ sender: Any?) { state.performRedo() }

    @objc public func moveToCollectionAction(_ sender: Any?) { state.beginCollectionMove() }

    @objc public func arrangeObjectsAction(_ sender: Any?) { state.beginArrangeObjects() }

    @objc public func batchRenameAction(_ sender: Any?) { state.beginBatchRename() }
    @objc func assetCommand(_ sender: NSMenuItem) { (sender.representedObject as? String).map { state.executeCommand(id: $0) } }

    @objc public func duplicateObjectsAction(_ sender: Any?) {
        if state.references.duplicateSelected(in: state) { return }
        guard !state.selection.selectedObjectIDs.isEmpty else { return }
        state.duplicate(state.selection.selectedObjectIDs, linked: false)
    }

    @objc public func duplicateLinkedObjectsAction(_ sender: Any?) {
        guard !state.selection.selectedObjectIDs.isEmpty else { return }
        state.duplicate(state.selection.selectedObjectIDs, linked: true)
    }

    @objc public func deleteSelectionAction(_ sender: Any?) { state.deleteSelection() }
    @objc public func selectAllAction(_ sender: Any?) { state.selectAll() }
    @objc public func selectMeshTopology(_ item: NSMenuItem) {
        guard validateMenuItem(item) else { return }
        let query: MeshTopologyQuery
        var extend = false
        switch item.tag {
        case 0: query = .nonManifold(state.selection.domain == .vertex ? .vertex : .edge)
        case 1: query = .loose(state.selection.domain)
        case 2, 3:
            let sides = item.tag == 2
            let dialog = NSAlert()
            dialog.messageText = sides ? "Select Faces by Sides" : "Select Sharp Edges"
            dialog.informativeText = sides ? "Compare each polygon’s side count to an integer of at least 3."
                : "Select edges between two faces with a bend greater than this angle in degrees (0–180)."
            let value = NSTextField(string: sides ? "4" : "30")
            value.setAccessibilityLabel(sides ? "Number of sides" : "Angle in degrees")
            let comparison = NSPopUpButton()
            comparison.addItems(withTitles: ["Equal to", "Not equal to", "Less than", "Greater than"])
            comparison.setAccessibilityLabel("Compare sides")
            let add = NSButton(checkboxWithTitle:"Extend current selection",target:nil,action:nil)
            add.isEnabled = state.selection.domain == (sides ? .face : .edge)
            let options = NSStackView(views: sides ? [comparison, value, add] : [value, add])
            options.orientation = .vertical
            options.alignment = .leading
            options.frame = NSRect(x:0,y:0,width:280,height:sides ? 94 : 60)
            value.widthAnchor.constraint(equalToConstant: 160).isActive = true
            dialog.accessoryView = options
            dialog.window.initialFirstResponder = value
            dialog.addButton(withTitle:"Select")
            dialog.addButton(withTitle:"Cancel")
            guard dialog.runModal() == .alertFirstButtonReturn else { return }
            extend = add.state == .on
            let input = value.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
            if sides {
                guard let n = UInt32(input), n >= 3 else {
                    state.reportTransientError("Enter a whole number of sides, at least 3.")
                    return
                }
                query = .faceSides(MeshTopologyQuery.Comparison.allCases[comparison.indexOfSelectedItem],Int(n))
            } else {
                guard let angle = Double(input), (0...180).contains(angle) else {
                    state.reportTransientError("Enter an angle between 0 and 180 degrees.")
                    return
                }
                query = .sharpEdges(radians:angle * .pi / 180)
            }
        case 4:
            let edges = state.selection.selectedEdgeIDs
            if let edge = state.selection.activeElementID.flatMap({ edges.contains($0) ? $0 : nil }) ?? edges.min() {
                state.selectEdgeRing(startEdgeID:edge)
            }
            return
        case 5: state.selectConnectedComponents(); return
        case 6, 7: state.growOrShrinkSelection(grow:item.tag == 6); return
        case 8: selectShortestPath(); return
        case 9: state.executeCommand(id: "select.similar"); return
        case 10: state.executeCommand(id: "select.boundary"); return
        case 11: state.executeCommand(id: "select.smallerRegion"); return
        case 12: state.executeCommand(id: "select.largerRegion"); return
        case 13: state.executeCommand(id: "select.checkerDeselect"); return
        case 14: state.executeCommand(id: "select.linkedFlat"); return
        case 15: state.executeCommand(id: "select.mirror"); return
        case 16: state.executeCommand(id: "select.sideOfActive"); return
        default: return
        }
        var next = state.selection
        do {
            try next.selectTopology(query,in:state.committedSnapshot,extend:extend)
            state.updateSelection { $0 = next }
        } catch { state.reportTransientError(error.localizedDescription) }
    }

    private func selectShortestPath() {
        let dialog = NSAlert()
        dialog.messageText = "Select Shortest Path"
        dialog.informativeText = "Choose two endpoints per mesh. Repeats start at the active element. A path with only the two endpoints clears the pair unless a checker pattern keeps one or both. Fill ignores the other options and depends on the active edge in edge mode."
        let route = NSPopUpButton()
        route.addItems(withTitles: ["Local Distance", "Fewest Steps", "Fill Shortest Region"])
        route.setAccessibilityLabel("Path calculation")
        let faceStep = NSButton(checkboxWithTitle: "Face stepping (diagonals and edge rings)", target: nil, action: nil)
        func field(_ label: String, _ initial: String) -> NSTextField {
            let value = NSTextField(string: initial)
            value.setAccessibilityLabel(label)
            value.widthAnchor.constraint(equalToConstant: 62).isActive = true
            return value
        }
        let selected = field("Number selected", "1")
        let skipped = field("Number skipped", "0")
        let offset = field("Pattern offset", "0")
        let pattern = NSStackView(views: [NSTextField(labelWithString: "Select"), selected,
            NSTextField(labelWithString: "Skip"), skipped, NSTextField(labelWithString: "Offset"), offset])
        let controls = NSStackView(views: [route, faceStep, pattern])
        controls.orientation = .vertical
        controls.alignment = .leading
        controls.frame = NSRect(x: 0, y: 0, width: 360, height: 94)
        dialog.accessoryView = controls
        dialog.window.initialFirstResponder = route
        dialog.addButton(withTitle: "Select")
        dialog.addButton(withTitle: "Cancel")
        guard dialog.runModal() == .alertFirstButtonReturn,
              let method = MeshPathOptions.Route(rawValue: route.indexOfSelectedItem) else { return }
        var options = MeshPathOptions(route: method, faceStep: faceStep.state == .on)
        if method != .fill {
            guard let n = Int(selected.stringValue), let skip = Int(skipped.stringValue),
                  let shift = Int(offset.stringValue) else {
                state.reportTransientError("Enter whole numbers for Select, Skip and Offset.")
                return
            }
            options.selected = n
            options.skipped = skip
            options.offset = shift
        }
        var next = state.selection
        do {
            try next.selectShortestPath(in: state.committedSnapshot, options: options)
            state.updateSelection { $0 = next }
        } catch { state.reportTransientError(error.localizedDescription) }
    }

    @objc public func invertSelectionAction(_ sender: Any?) { state.invertSelection() }
    @objc public func openCommandPaletteAction(_ sender: Any?) { state.isCommandPalettePresented = true }

    // MARK: - Add Menu Actions

    private func addPrimitive(_ kind: PrimitiveKind) {
        _ = state.addShape(state.fitting(kind))
    }

    @objc public func addCircleAction(_ sender: Any?) { addPrimitive(.circle()) }
    @objc public func addGeoSphereAction(_ sender: Any?) { addPrimitive(.geoSphere()) }
    @objc public func addCubeAction(_ sender: Any?) { addPrimitive(.cube()) }
    @objc public func addPlaneAction(_ sender: Any?) { addPrimitive(.plane()) }
    @objc public func addUVSphereAction(_ sender: Any?) { addPrimitive(.uvSphere()) }
    @objc public func addCylinderAction(_ sender: Any?) { addPrimitive(.cylinder()) }
    @objc public func addConeAction(_ sender: Any?) { addPrimitive(.cone()) }
    @objc public func addTorusAction(_ sender: Any?) { addPrimitive(.torus()) }

    @objc public func add3DTextAction(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Add 3D Text"
        alert.informativeText = "Enter text to extrude into beveled 3D typography using CoreText."
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.frame = NSRect(x: 0, y: 0, width: 280, height: 112)

        let textField = NSTextField(string: "MacPoly")
        textField.placeholderString = "Text"
        textField.frame = NSRect(x: 0, y: 0, width: 280, height: 22)

        let fontField = NSTextField(string: "Helvetica Neue Bold")
        fontField.placeholderString = "Font Name"
        fontField.frame = NSRect(x: 0, y: 0, width: 280, height: 22)

        let metricsRow = NSStackView()
        metricsRow.orientation = .horizontal
        metricsRow.spacing = 6
        let heightField = NSTextField(string: "1.0")
        heightField.placeholderString = "Height (m)"
        let depthField = NSTextField(string: "0.2")
        depthField.placeholderString = "Depth (m)"
        let bevelField = NSTextField(string: "0.02")
        bevelField.placeholderString = "Bevel (m)"
        metricsRow.addArrangedSubview(NSTextField(labelWithString: "H:"))
        metricsRow.addArrangedSubview(heightField)
        metricsRow.addArrangedSubview(NSTextField(labelWithString: "D:"))
        metricsRow.addArrangedSubview(depthField)
        metricsRow.addArrangedSubview(NSTextField(labelWithString: "B:"))
        metricsRow.addArrangedSubview(bevelField)

        stack.addArrangedSubview(NSTextField(labelWithString: "Text:"))
        stack.addArrangedSubview(textField)
        stack.addArrangedSubview(NSTextField(labelWithString: "Font:"))
        stack.addArrangedSubview(fontField)
        stack.addArrangedSubview(metricsRow)
        alert.accessoryView = stack

        let resp = alert.runModal()
        guard resp == .alertFirstButtonReturn else { return }
        let text = textField.stringValue
        let fontName = fontField.stringValue.isEmpty ? "Helvetica Neue Bold" : fontField.stringValue
        let heightM = Double(heightField.stringValue) ?? 1.0
        let depthM = Double(depthField.stringValue) ?? 0.2
        let bevelM = Double(bevelField.stringValue) ?? 0.02
        state.add3DText(text: text, fontName: fontName, heightMeters: heightM, depth: depthM, bevelSize: bevelM)
    }

    @objc public func addCurveSweepAction(_ sender: Any?) {
        state.addDefaultCurveSweep()
    }

    @objc public func curveCommandAction(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { state.executeCommand(id: id) }
    }

    @objc public func addCurveCircleAction(_ sender: Any?) {
        state.addGeometry(.curve(.circle()), name: "Bézier Circle")
    }

    @objc public func addMetaballsAction(_ sender: Any?) {
        let field = MetaballSource(elements: [.init(center: .zero), .init(center: SIMD3(1, 0, 0))])
        state.addGeometry(.metaballs(field), name: "Metaballs")
    }

    @objc public func addVolumeAction(_ sender: Any?) {
        state.addGeometry(.volume(.sphere()), name: "Density Volume")
    }

    @objc public func addLatheVaseAction(_ sender: Any?) {
        state.addDefaultLatheVase()
    }

    @objc public func addTwoBoneArmatureAction(_ sender: Any?) {
        _ = state.createTwoBoneArmature()
    }

    @objc func addSmokeAction(_ sender: Any?) {
        guard let name = (sender as? NSMenuItem)?.representedObject as? String, let kind = SceneVolume.Kind(rawValue: name) else { return }
        state.addVolume(kind)
    }

    @objc public func addEmptyAction(_ sender: Any?) {
        let obj = SceneObject(name: state.makeUniqueName("Empty"), collectionID: state.snapshot.rootCollectionID, kind: .empty)
        _ = state.commit(.addObject(object: obj))
    }

    @objc public func addCameraAction(_ sender: Any?) {
        state.addCameraHere()
    }

    @objc public func addDirectionalLightAction(_ sender: Any?) {
        let obj = SceneObject(
            name: state.makeUniqueName("Directional Light"),
            collectionID: state.snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(4, 6, 4), rotation: Quatd.fromEulerXYZDegrees(SIMD3<Double>(-45, 35, 0))),
            kind: .light(state.snapshot.asNewLight(LightData(kind: .directional, intensity: 5.0)))
        )
        _ = state.commit(.addObject(object: obj))
    }

    @objc public func addPointLightAction(_ sender: Any?) {
        let obj = SceneObject(
            name: state.makeUniqueName("Point Light"),
            collectionID: state.snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(2, 3, 2)),
            kind: .light(state.snapshot.asNewLight(LightData(kind: .point, intensity: 40.0, range: 15.0)))
        )
        _ = state.commit(.addObject(object: obj))
    }

    @objc public func addSpotLightAction(_ sender: Any?) {
        let obj = SceneObject(
            name: state.makeUniqueName("Spot Light"),
            collectionID: state.snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(3, 4, 3), rotation: Quatd.fromEulerXYZDegrees(SIMD3<Double>(-45, 45, 0))),
            kind: .light(state.snapshot.asNewLight(LightData(kind: .spot(innerConeDegrees: 20, outerConeDegrees: 35), intensity: 60.0, range: 20.0)))
        )
        _ = state.commit(.addObject(object: obj))
    }

    @objc public func addAreaLightAction(_ sender: Any?) {
        let obj = SceneObject(
            name: state.makeUniqueName("Area Softbox"),
            collectionID: state.snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(3.0, 3.8, 3.0), rotation: Quatd.fromEulerXYZDegrees(SIMD3<Double>(-42, 42, 0))),
            kind: .light(LightData(kind: .area(width: 2.4, height: 1.6), color: SIMD3<Double>(1.0, 0.97, 0.94), intensity: 18.0, range: 25.0))
        )
        _ = state.commit(.addObject(object: obj))
    }

    @objc public func addCollectionAction(_ sender: Any?) {
        let name = "Collection \(state.snapshot.collections.count + 1)"
        _ = state.commit(.createCollection(name: name, parentID: state.snapshot.rootCollectionID))
    }

    @objc public func addRoundedBoxAction(_ sender: Any?) { state.addRoundedBox() }
    @objc public func addGearAction(_ sender: Any?) { state.addMechanicalGear() }
    @objc public func addHelixAction(_ sender: Any?) { state.addHelixSpring() }
    @objc public func addFlutedColumnAction(_ sender: Any?) { state.addFlutedColumn() }
    @objc public func addSpiralStaircaseAction(_ sender: Any?) { state.addSpiralStaircase() }
    @objc public func addProceduralTreeAction(_ sender: Any?) { state.addProceduralTree() }
    @objc public func addAlpineTerrainAction(_ sender: Any?) { state.addProceduralTerrain(style: .alpinePeaks) }
    @objc public func addArticulatedRobotAction(_ sender: Any?) { state.addArticulatedCharacter(pose: .heroWave) }
    @objc public func applyStudioStageBrightAction(_ sender: Any?) { state.applyAutoStudioStage(style: .brightProduct) }
    @objc public func applyStudioStageDarkAction(_ sender: Any?) { state.applyAutoStudioStage(style: .darkDramatic) }
    @objc public func createTurntableOrbitAction(_ sender: Any?) { state.createTurntableAnimation(mode: .orbitCamera) }
    @objc public func createTurntableSpinAction(_ sender: Any?) { state.createTurntableAnimation(mode: .spinObject) }

    // MARK: - Object / Mesh Actions

    @objc public func toggleEditModeAction(_ sender: Any?) { state.toggleEditMode() }
    @objc public func domainVertex(_ sender: Any?) { state.setComponentDomain(.vertex) }
    @objc public func domainEdge(_ sender: Any?) { state.setComponentDomain(.edge) }
    @objc public func domainFace(_ sender: Any?) { state.setComponentDomain(.face) }
    @objc public func meshExtrudeEdges(_ sender: Any?) { state.beginModalTransform(.extrudeEdges) }
    @objc public func meshExtrudeIndividual(_ sender: Any?) { state.beginExtrudePreview(individual: true) }
    @objc public func meshExtrude(_ sender: Any?) { state.beginExtrudePreview() }
    @objc public func meshInset(_ sender: Any?) { state.beginInsetPreview() }
    @objc public func meshBevel(_ sender: Any?) { state.beginBevelPreview() }
    @objc public func meshLoopCut(_ sender: Any?) { state.beginLoopCutPreview() }
    @objc public func toggleProportionalEditingAction(_ sender: Any?) { state.toggleProportionalEditing() }
    @objc public func meshPokeFaces(_ sender: Any?) { state.pokeSelectedFaces(offset: 0.0) }
    @objc public func meshShrinkFatten(_ sender: Any?) { state.shrinkFattenSelectedVertices(distance: 0.08) }
    @objc public func meshSmoothVertices(_ sender: Any?) { state.smoothSelectedVertices(factor: 0.5, iterations: 4) }
    @objc public func meshToSphere(_ sender: Any?) { state.toSphereSelectedVertices(factor: 1.0) }
    @objc public func meshSubdivideFaces(_ sender: Any?) { state.subdivideSelectedFaces(cuts: 1) }
    @objc public func meshSymmetrize(_ sender: Any?) { state.symmetrizeActiveMesh(axis: .x, positiveToNegative: true) }
    @objc public func meshSpinProfile(_ sender: Any?) { state.spinSelectedProfile() }
    @objc public func meshSpinFaces(_ sender: Any?) { state.spinSelectedFaces(axis: .y, angleDegrees: 360.0, steps: 8) }

    @objc public func meshEdgeRoute(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, MeshEdgeRoute(rawValue: id) != nil else { return }
        state.executeCommand(id: id)
    }

    @objc public func meshConnect(_ sender: Any?) {
        state.applyMeshOperation(.connect, label: "Connect Vertices")
    }

    @objc public func meshKnife(_ sender: Any?) { state.beginKnifePreview() }
    @objc public func meshKnifePath(_ sender: Any?) { state.executeCommand(id: "model.knifePath") }
    @objc public func meshVertexSlide(_ sender: Any?) { state.beginVertexSlidePreview() }
    @objc public func meshSlide(_ sender: Any?) { state.beginEdgeSlidePreview() }

    @objc public func meshGridFill(_ sender: Any?) {
        state.showGridFill()
    }

    @objc public func meshFillLoop(_ sender: Any?) {
        state.applyMeshOperation(.fill, label: "Fill Boundary Loop")
    }

    @objc public func meshBridgeLoops(_ sender: Any?) {
        state.executeCommand(id: "model.bridge")
    }

    @objc public func meshMergeCenter(_ sender: Any?) {
        state.applyMeshOperation(.merge(toActive: false), label: "Merge Vertices to Center")
    }

    @objc public func meshMergeActive(_ sender: Any?) {
        state.applyMeshOperation(.merge(toActive: true), label: "Merge Vertices to Active")
    }

    @objc public func meshWeldByDistance(_ sender: Any?) {
        state.executeCommand(id: "model.weld")
    }

    @objc public func meshDeleteLoose(_ sender: Any?) {
        state.applyMeshOperation(.deleteLoose, label:"Delete Loose Selected")
    }

    @objc public func meshSplitEdges(_ sender: Any?) {
        state.applyMeshOperation(.split, label: "Split Edges")
    }

    @objc public func meshDissolveVertices(_ sender: Any?) {
        state.executeCommand(id: "model.dissolveVertices")
    }

    @objc public func meshDissolveEdges(_ sender: Any?) {
        state.applyMeshOperation(.dissolve, label: "Dissolve Edges")
    }

    @objc public func meshSeparateFaces(_ sender: Any?) { state.separateSelectedFaces() }
    @objc public func objectJoinAction(_ sender: Any?) { state.joinSelectedObjects() }

    @objc public func meshMergeFaces(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, FaceMergeMode(rawValue: id) != nil else { return }
        state.executeCommand(id: id)
    }

    @objc public func meshToolAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, MeshTool(commandID: id) != nil else { return }
        state.executeCommand(id: id)
    }

    @objc public func meshShading(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, MeshShadingAction(rawValue: id) != nil else { return }
        state.executeCommand(id: id)
    }

    @objc public func meshFlipNormals(_ sender: Any?) {
        state.applyMeshOperation(.flipNormals, label: "Flip Normals")
    }

    @objc public func meshRecalculateNormals(_ sender: Any?) {
        state.applyMeshOperation(.recalculateNormals, label: "Recalculate Normals")
    }

    @objc public func objectSetOriginGeometry(_ sender: Any?) {
        guard let oid = state.selection.activeObjectID else { return }
        let b = state.evaluatedBounds([oid])
        if b.isValid { _ = state.commit(.setOrigin(objectID: oid, newWorldOrigin: b.center)) }
    }

    @objc public func objectApplyScale(_ sender: Any?) {
        guard let oid = state.selection.activeObjectID else { return }
        _ = state.commit(.applyObjectTransform(objectID: oid, rotation: false, scale: true))
    }

    @objc public func objectApplyRotation(_ sender: Any?) {
        guard let oid = state.selection.activeObjectID else { return }
        _ = state.commit(.applyObjectTransform(objectID: oid, rotation: true, scale: false))
    }

    @objc public func objectMakeUnique(_ sender: Any?) {
        guard let oid = state.selection.activeObjectID else { return }
        _ = state.commit(.makeMeshUnique(objectID: oid))
    }

    @objc public func meshQuadRemesh(_ sender: Any?) { state.executeCommand(id: "model.quadRemesh") }
    @objc public func meshQuadDraw(_ sender: Any?) { state.executeCommand(id: "model.quadDraw") }

    @objc public func meshTriangulate(_ sender: Any?) {
        state.triangulateActiveForSculpt()
    }

    // MARK: - View Menu Actions

    @objc public func frameSelectionAction(_ sender: Any?) { state.frameSelection() }
    @objc public func frameSceneAction(_ sender: Any?) { state.frameVisibleScene() }
    @objc public func viewFrontAction(_ sender: Any?) { state.alignCamera(to: .front) }
    @objc public func viewBackAction(_ sender: Any?) { state.alignCamera(to: .back) }
    @objc public func viewLeftAction(_ sender: Any?) { state.alignCamera(to: .left) }
    @objc public func viewRightAction(_ sender: Any?) { state.alignCamera(to: .right) }
    @objc public func viewTopAction(_ sender: Any?) { state.alignCamera(to: .top) }
    @objc public func viewBottomAction(_ sender: Any?) { state.alignCamera(to: .bottom) }
    @objc public func toggleProjectionAction(_ sender: Any?) { state.toggleCameraProjection() }
    @objc public func toggleActiveCameraAction(_ sender: Any?) { state.toggleActiveSceneCameraView() }
    @objc public func shadingWireframeAction(_ sender: Any?) { state.shadingMode = .wireframe; state.reevaluateScene() }
    @objc public func shadingSolidAction(_ sender: Any?) { state.shadingMode = .solid; state.reevaluateScene() }
    @objc public func shadingMaterialAction(_ sender: Any?) { state.shadingMode = .materialPreview; state.reevaluateScene() }
    @objc public func shadingLitAction(_ sender: Any?) { state.shadingMode = .sceneLit; state.reevaluateScene() }
    @objc public func compositingAction(_ sender: Any?) { state.executeCommand(id: "render.compositing") }
    @objc public func quickRenderPreview(_ sender: Any?) {
        guard let window, state.isMetalAvailable else { return }
        if let previewPanel {
            previewPanel.orderFront(nil)
            return
        }
        let session = QuickRenderSession(editor: state)
        let view = QuickRenderPreview(editor: state, session: session)
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Render Preview"
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.fullScreenAuxiliary]
        panel.contentViewController = NSHostingController(rootView: view)
        panel.contentMinSize = NSSize(width: 500, height: 320)
        let width = min(860, max(540, window.frame.width * 0.48))
        let height = min(window.frame.height * 0.78, max(360, width / state.snapshot.renderSettings.aspectRatio + 94))
        panel.setContentSize(NSSize(width: width, height: height))
        panel.setFrameTopLeftPoint(NSPoint(x: window.frame.maxX - width - 16, y: window.frame.maxY - 92))
        if !UserPreferences.shared.isIsolated { panel.setFrameAutosaveName("MacPolyRenderPreview") }
        panel.delegate = self
        previewSession = session
        previewPanel = panel
        window.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === window {
            previewPanel?.close()
            scriptWindow?.close()
            cadLinkWindow?.close()
            cadLinkWindow = nil
            characterStudio?.close()
            characterStudio = nil
        }
        if closing === previewPanel {
            previewSession?.stop()
            closing.parent?.removeChildWindow(closing)
            previewPanel = nil
            previewSession = nil
        }
    }

    @objc public func shadingPathTracedAction(_ sender: Any?) { state.shadingMode = .pathTraced; state.reevaluateScene() }
    @objc public func toggleXRayAction(_ sender: Any?) { state.xRayEnabled.toggle(); state.reevaluateScene() }
    @objc public func toggleViewportOnlyAction(_ sender: Any?) { state.viewportOnly.toggle() }
    @objc public func splitRightAction(_ sender: Any?) { state.executeCommand(id: "view.splitRight") }
    @objc public func splitBelowAction(_ sender: Any?) { state.executeCommand(id: "view.splitBelow") }
    @objc public func joinAreaAction(_ sender: Any?) { state.executeCommand(id: "view.joinArea") }
    @objc public func infoReportsAction(_ sender: Any?) {
        state.executeCommand(id: "view.infoReports")
    }

    @objc public func toggleDiagnosticsPanelAction(_ sender: Any?) {
        state.showDiagnosticsPanel.toggle()
        state.preferences.showDiagnosticsPanel = state.showDiagnosticsPanel
    }
}

// MARK: - Select All in Text and File Panels

// Select All goes to the first of these in the responder chain, and to the scene only when neither has focus.

extension NSTextView {
    @objc func selectAllAction(_ sender: Any?) { selectAll(sender) }
}

extension NSSavePanel {
    /// The panel's fields live in another process, which understands only the standard action.
    @objc func selectAllAction(_ sender: Any?) {
        NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: sender)
    }
}
