import AppKit
import Foundation
import UniformTypeIdentifiers
import PolyCore
import PolyStorage
import PolyEvaluation
import PolyMetal

// MARK: - Shared Recovery Coordinator

@MainActor
public final class AppRecoveryCoordinator {
    public static let shared = AppRecoveryCoordinator()
    public let manager: RecoveryManager

    public init() {
        let baseDir: URL
        if let overridePath = ProcessInfo.processInfo.environment["MACPOLY_RECOVERY_DIR"], !overridePath.isEmpty {
            baseDir = URL(fileURLWithPath: overridePath, isDirectory: true)
        } else {
            baseDir = RecoveryManager.defaultBaseDirectory()
        }
        self.manager = RecoveryManager(baseDirectory: baseDir, onProtectionWarningChanged: { documentID, _ in
            Task { @MainActor in await AppRecoveryCoordinator.shared.showProtection(of: documentID) }
        })
    }

    /// Shows the current state instead of the reported one, so updates that arrive out of order still agree.
    private func showProtection(of documentID: DocumentID) async {
        let warning = await manager.protectionWarning(for: documentID)
        for case let document as MacPolyDocument in NSDocumentController.shared.documents
        where document.recoverySession.id == documentID {
            document.editorState.recoveryProtectionWarning = warning
        }
    }
}

// MARK: - MacPolyDocument (NSDocument, PLAT-02 / DOC-01..04)

@objc(MacPolyDocument)
@MainActor
public final class MacPolyDocument: NSDocument {
    public static let sceneTypeIdentifier = "com.macpoly.scene"
    public static let sceneUTType = UTType(exportedAs: "com.macpoly.scene", conformingTo: .package)

    public private(set) var editorState: DocumentEditorState
    public private(set) var saveState: DocumentSaveState
    private var recoveryTimer: Timer?
    private var recoveryOperation: Task<Void, Never>?
    fileprivate var recoverySession = RecoverySession()
    private var closed = false
    private var saveDestination: URL?

    public override init() {
        let initial = DocumentSnapshot.makeDefault(name: "Untitled").asNewScene()
        self.editorState = DocumentEditorState(initialSnapshot: initial)
        self.saveState = DocumentSaveState(currentRevision: initial.revision, lastSavedRevision: initial.revision, lastSavedGeneration: 0)
        super.init()
        editorState.startBeautiful()
        configureEditorStateCallbacks()
    }

    public convenience init(template: TemplateKind) {
        self.init()
        switch template {
        case .defaultScene:
            let snap = DocumentSnapshot.makeDefault(name: "Untitled").asNewScene()
            replaceEditorState(with: snap, generation: 0, fileIdentity: nil, wasMigratedFrom: nil, markDirty: false)
            editorState.frameNewScene()
        case .starter(let look):
            var snap = ((try? StarterScene.make(look: look)) ?? DocumentSnapshot.makeDefault(name: "Untitled")).asNewScene()
            snap.renderSettings.viewLight = true
            replaceEditorState(with: snap, generation: 0, fileIdentity: nil, wasMigratedFrom: nil, markDirty: false)
            editorState.frameNewScene(margin: 0.12)
        case .emptyScene:
            let snap = DocumentSnapshot.makeEmpty(name: "Untitled").asNewScene()
            replaceEditorState(with: snap, generation: 0, fileIdentity: nil, wasMigratedFrom: nil, markDirty: false)
        }
    }

    public convenience init(imported snapshot: DocumentSnapshot) {
        self.init()
        replaceEditorState(with: snapshot, generation: 0, fileIdentity: nil, wasMigratedFrom: nil,
                           markDirty: !snapshot.isReadOnly)
        editorState.adoptOpeningView()
        displayName = snapshot.isReadOnly ? snapshot.name + " (Read-Only Preview)" : snapshot.name
    }

    public convenience init(recoveredResult: PackageLoadResult) {
        self.init()
        replaceEditorState(
            with: recoveredResult.snapshot,
            generation: 0,
            fileIdentity: nil,
            wasMigratedFrom: recoveredResult.wasMigrated ? recoveredResult.migratedFromVersion : nil,
            markDirty: true
        )
        editorState.showLoadWarnings(recoveredResult.diagnostics)
    }

    public enum TemplateKind: Sendable {
        case defaultScene
        case emptyScene
        /// A few finished shapes on the stage.
        case starter(StageLook)

        /// What New Project makes: the starter shapes once a look is chosen, and the cube until then.
        @MainActor static var newProject: Self { BeautifulView.shared.look.map(Self.starter) ?? .defaultScene }
    }

    public override class var autosavesInPlace: Bool { false }

    private let steps = UndoManager()
    /// NSDocument watches the undo manager that it makes itself. While it asks about closing a project that was never
    /// saved, it takes back every step that ends, and with it the last edits. This one it does not watch.
    /// Unsaved changes are counted by revision, see `configureEditorStateCallbacks`.
    public override var undoManager: UndoManager? {
        get { steps }
        set {}
    }

    /// Without a type the panel keeps a name typed without an extension, and the package becomes a plain folder.
    public override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        savePanel.allowedContentTypes = [Self.sceneUTType]
        startOutsideTheApp(savePanel)
        return super.prepareSavePanel(savePanel)
    }

    /// An example that comes with the app is opened from inside it, and the panel would start there.
    private func startOutsideTheApp(_ panel: NSSavePanel) {
        guard fileURL?.isProtectedExample == true else { return }
        panel.directoryURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    }

    public override var isDocumentEdited: Bool {
        // Counts edits that are still being worked out, so that quitting waits for them as well.
        hasUnsavedChanges || editorState.materialNodes.hasUnfinished || editorState.volumes.loss(in: editorState.committedSnapshot) != nil
            || characterDrafts.contains { $0.busy || $0.isEdited }
    }

    private var characterDrafts: [CharacterStudioSession] {
        windowControllers.compactMap { ($0 as? StudioWindowController)?.characterStudio?.session }
    }

    /// Changes that a save would write.
    private var hasUnsavedChanges: Bool { editorState.isDirty || editorState.compositing.hasDraft || super.isDocumentEdited }

    public override func makeWindowControllers() {
        let controller = StudioWindowController(document: self)
        addWindowController(controller)
        controller.showWindow(nil)
    }

    // MARK: - Reading .macpoly Packages (DOC-02)

    private nonisolated func runOnMainActorSync<T: Sendable>(_ work: @MainActor () throws -> T) throws -> T {
        if Thread.isMainThread {
            return try MainActor.assumeIsolated(work)
        }
        return try DispatchQueue.main.sync {
            try MainActor.assumeIsolated(work)
        }
    }

    public nonisolated override func read(from url: URL, ofType typeName: String) throws {
        let reader = PackageReader()
        let loadResult = try reader.read(at: url, recoveryAvailable: false)
        try runOnMainActorSync {
            // Reverting to the saved version keeps the view the artist is working in.
            let view = self.windowControllers.isEmpty ? nil : self.editorState.editorCamera
            defer {
                if let view {
                    self.editorState.editorCamera = view
                    self.editorState.reevaluateScene()
                } else if !url.isProtectedExample, let view = LastViews.camera(of: loadResult.snapshot.documentID) {
                    // The examples in the app always open on their own shot.
                    self.editorState.resume(view)
                } else { self.editorState.adoptOpeningView() }
            }
            // Only a successful reload supersedes the previous edit history.
            self.beginRecoveryHistory(retirePrevious: true)
            self.replaceEditorState(
                // Characters imported before 2026-12-25 left their skeleton behind when they were moved.
                with: loadResult.snapshot.carryingFigures(),
                generation: loadResult.manifest.generation,
                fileIdentity: loadResult.fileIdentity,
                wasMigratedFrom: loadResult.wasMigrated ? (loadResult.migratedFromVersion ?? "0.9") : nil,
                markDirty: false
            )
            self.editorState.showLoadWarnings(loadResult.diagnostics)
            if loadResult.wasMigrated {
                let fromVer = loadResult.migratedFromVersion ?? "older"
                Task { @MainActor [weak self] in
                    self?.presentMigrationOffer(fromVersion: fromVer)
                }
            }
        }
    }

    // MARK: - Durable Atomic Writing (DOC-03)

    private struct WriteSnapshotPayload: Sendable {
        let recoverySessionID: DocumentID
        let saveRequest: UInt64
        let hadPreview: Bool
        let committed: DocumentSnapshot
        let source: URL?
        let destination: URL
        let requiresRepair: Bool
        let expectedGeneration: UInt64?
        let expectedFileIdentity: FileIdentity?
        let previewPNGData: Data?
    }

    public nonisolated override func write(
        to url: URL,
        ofType typeName: String,
        for saveOperation: NSDocument.SaveOperationType,
        originalContentsURL absoluteOriginalContentsURL: URL?
    ) throws {
        let isSaveCopy = (saveOperation == .saveToOperation)
        let isSaveAs = (saveOperation == .saveAsOperation)

        // Save always consumes the last committed revision and discloses excluded preview (UI-01 / DOC-03)
        let payload: WriteSnapshotPayload = try runOnMainActorSync {
            if self.editorState.wasMigratedFromVersion != nil {
                throw StorageError.readOnlyDocument(reason: "Use Save Migrated Copy to preserve the older package.")
            }
            self.editorState.paint.finish()
            let committed = self.editorState.committedSnapshot
            let expGen: UInt64? = (isSaveCopy || isSaveAs || self.saveState.lastSavedGeneration == 0)
                ? nil
                : self.saveState.lastSavedGeneration
            let expId: FileIdentity? = (isSaveCopy || isSaveAs) ? nil : self.saveState.lastSavedFileIdentity
            return WriteSnapshotPayload(
                recoverySessionID: self.recoverySession.id,
                saveRequest: self.editorState.history.beginSave(),
                hadPreview: self.editorState.hasActivePreview,
                committed: committed,
                source: self.fileURL ?? committed.packageURL,
                destination: self.saveDestination ?? url,
                requiresRepair: self.editorState.requiresRepair,
                expectedGeneration: expGen,
                expectedFileIdentity: expId,
                previewPNGData: self.renderOptionalPreviewPNG(for: committed, replacing: saveOperation == .saveOperation ? absoluteOriginalContentsURL : nil)
            )
        }

        if payload.requiresRepair {
            throw StorageError.repairRequired(
                issueCount: max(1, payload.committed.repairIssues.count),
                detail: "Relink or replace missing/corrupt images before saving."
            )
        }

        let options = PackageWriteOptions(
            isSaveCopy: isSaveCopy,
            sourcePackageURL: payload.source,
            finalPackageURL: payload.destination,
            expectedGeneration: payload.expectedGeneration,
            expectedFileIdentity: payload.expectedFileIdentity,
            previewPNGData: payload.previewPNGData,
            includeSavedAtTimestamp: true
        )

        let writer = PackageWriter()
        do {
            let result = try writer.write(snapshot: payload.committed, to: url, options: options)
            try runOnMainActorSync {
                // A replacement history can have the same revision as this outstanding save.
                guard self.recoverySession.id == payload.recoverySessionID else { return }
                if !isSaveCopy {
                    guard self.editorState.history.markSaved(revision: result.writtenRevision, newGeneration: result.generation,
                                                            packageURL: payload.destination, request: payload.saveRequest) else { return }
                    self.saveState.recordSaveCompletion(result)
                    self.editorState.wasMigratedFromVersion = nil
                    self.recordSaveForRecovery(result)
                    if !self.saveState.isDirty { self.updateChangeCount(.changeCleared) }
                    self.syncWindowDirtyState()
                }
                if payload.hadPreview {
                    self.editorState.statusBannerMessage = "Saved last committed revision (active live preview was excluded)."
                }
            }
        } catch let storageErr as StorageError {
            if case .externalConflict = storageErr {
                try runOnMainActorSync {
                    self.presentExternalConflictAlert(targetURL: url, error: storageErr)
                }
                throw NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
            }
            throw storageErr
        }
    }

    /// Tells the Library about a finished save. Only here is the final place of the file known.
    public override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                              completionHandler: @escaping ((any Error)?) -> Void) {
        // AppKit may write to a replacement directory before publishing the package.
        saveDestination = url
        super.save(to: url, ofType: typeName, for: saveOperation) { [weak self] error in
            self?.saveDestination = nil
            completionHandler(error)
            guard error == nil, saveOperation != .autosaveElsewhereOperation, let self else { return }
            AssetShelf.shared.projectWasSaved(url, hasAssets: !editorState.committedSnapshot.assets.isEmpty)
        }
    }

    /// Saves a standalone copy with a distinct `DocumentID` (`DOC-01` / `PLAT-01` / `EDIT-01`).
    @discardableResult
    public func runSaveCopyPanel() -> Bool {
        let panel = NSSavePanel()
        let migrating = editorState.wasMigratedFromVersion != nil
        panel.title = migrating ? "Save Migrated Copy" : "Save Copy"
        panel.prompt = panel.title
        panel.allowedContentTypes = [Self.sceneUTType]
        panel.nameFieldStringValue = "\(editorState.committedSnapshot.name) Copy.macpoly"
        panel.canCreateDirectories = true
        startOutsideTheApp(panel)

        guard panel.runModal() == .OK, let destURL = panel.url else {
            return false
        }

        let committed = editorState.committedSnapshot
        let options = PackageWriteOptions(
            isSaveCopy: true,
            sourcePackageURL: fileURL,
            previewPNGData: renderOptionalPreviewPNG(for: committed),
            includeSavedAtTimestamp: true
        )
        do {
            if migrating, let source = fileURL {
                try PackageMigration.saveMigratedCopy(snapshot: committed, from: source, to: destURL, options: options)
            } else {
                _ = try PackageWriter().write(snapshot: committed, to: destURL, options: options)
            }
            editorState.statusBannerMessage = "Saved copy to \(destURL.lastPathComponent)."
            return true
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
            return false
        }
    }

    public override func revert(toContentsOf url: URL, ofType typeName: String) throws {
        try super.revert(toContentsOf: url, ofType: typeName)
        for wc in windowControllers {
            (wc as? StudioWindowController)?.rebindEditorState()
        }
    }

    // MARK: - Close & Pending Preview Resolution (UI-01 / DOC-04)

    private var hasWaitedForNodes = false

    private var afterClosingSave: ((Bool) -> Void)?
    /// Asks the person. Only checks without a screen change it.
    var ask: @MainActor (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }

    private func refuseToClose(_ delegate: Any, _ selector: Selector?, _ contextInfo: UnsafeMutableRawPointer?) {
        answerClose(false, delegate, selector, contextInfo)
    }

    private func answerClose(_ closes: Bool, _ delegate: Any, _ selector: Selector?, _ contextInfo: UnsafeMutableRawPointer?) {
        guard let obj = delegate as? NSObject, let sel = selector else { return }
        typealias CloseCallback = @convention(c) (AnyObject, Selector, NSDocument, Bool, UnsafeMutableRawPointer?) -> Void
        unsafeBitCast(obj.method(for: sel), to: CloseCallback.self)(obj, sel, self, closes, contextInfo)
    }

    /// Smoke or fire that is not in the project yet would be lost. One question covers it together with whatever else is unsaved.
    private func askAboutVolumes(_ loss: VolumeLoss, materials: [String], _ delegate: Any, _ selector: Selector?, _ contextInfo: UnsafeMutableRawPointer?) {
        let alert = NSAlert(), savesFirst = hasUnsavedChanges
        alert.alertStyle = .warning
        var text = loss.text
        if !materials.isEmpty { text += "\n\n" + Self.lostMaterials(materials) }
        func leave() {
            editorState.volumes.abandon()
            editorState.materialNodes.discardAll()
        }
        guard savesFirst else {
            alert.messageText = materials.isEmpty ? loss.title : "Some work is not in the project yet"
            alert.informativeText = text
            alert.addButton(withTitle: "Keep Open")
            alert.addButton(withTitle: "Close Without It")
            guard ask(alert) == .alertSecondButtonReturn else { return refuseToClose(delegate, selector, contextInfo) }
            leave()
            // A bake may have been stored while the question was open. Then it asks about saving.
            return super.canClose(withDelegate: delegate, shouldClose: selector, contextInfo: contextInfo)
        }
        alert.messageText = "Do you want to save the changes to “\(displayName ?? "Untitled")” before closing?"
        alert.informativeText = text + "\n\nSaving keeps your other changes."
        alert.addButton(withTitle: "Save and Close")
        alert.addButton(withTitle: "Keep Open").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Close Without Saving").hasDestructiveAction = true
        switch ask(alert) {
        case .alertFirstButtonReturn:
            afterClosingSave = { [weak self] isSaved in
                guard let self else { return }
                guard isSaved else { return refuseToClose(delegate, selector, contextInfo) }
                // Something new arrived during the save, such as the end of the bake or another one.
                let left = editorState.volumes.loss(in: editorState.committedSnapshot)
                let isNew = hasUnsavedChanges || left != nil && left != loss || editorState.materialNodes.unfinishedNames != materials
                if isNew, let selector { return canClose(withDelegate: delegate, shouldClose: selector, contextInfo: contextInfo) }
                leave()
                answerClose(true, delegate, selector, contextInfo)
            }
            super.save(withDelegate: self, didSave: #selector(closingSave(_:didSave:contextInfo:)), contextInfo: nil)
        case .alertThirdButtonReturn:
            leave()
            answerClose(true, delegate, selector, contextInfo)
        default: refuseToClose(delegate, selector, contextInfo)
        }
    }

    @objc private func closingSave(_ document: NSDocument, didSave: Bool, contextInfo: UnsafeMutableRawPointer?) {
        let next = afterClosingSave
        afterClosingSave = nil
        next?(didSave)
    }

    private static func lostMaterials(_ names: [String]) -> String {
        "The last change to the nodes of \(names.map { "‘\($0)’" }.formatted(.list(type: .and))) could not be applied. Closing now loses it."
    }

    // MARK: - Saving with a material edit on its way

    /// Waits for the last material edits before a save or an export. Inside AppKit's save it would be too late:
    /// a second Save would then wait on the main thread, which these edits need to finish.
    func afterMaterialEdits(_ save: @escaping @MainActor () -> Void) {
        editorState.compositing.finish()
        let nodes = editorState.materialNodes
        guard nodes.hasUnfinished else { return save() }
        Task {
            // An open preview holds edits back until it is applied, and saving leaves previews out anyway.
            await nodes.settled(within: .seconds(editorState.hasActivePreview ? 1 : 60))
            save()
            let left = nodes.unfinishedNames
            if !left.isEmpty {
                editorState.statusBannerMessage = "The last change to the nodes of \(left.map { "‘\($0)’" }.formatted(.list(type: .and))) is not in the project yet, so it was left out."
            }
        }
    }

    public override func save(withDelegate delegate: Any?, didSave didSaveSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        afterMaterialEdits {
            // An example gets a place of its own the first time, also when Save comes from closing its window.
            if self.fileURL?.isProtectedExample == true {
                self.runModalSavePanel(for: .saveAsOperation, delegate: delegate, didSave: didSaveSelector, contextInfo: contextInfo)
            } else {
                super.save(withDelegate: delegate, didSave: didSaveSelector, contextInfo: contextInfo)
            }
        }
    }

    public override func saveAs(_ sender: Any?) {
        afterMaterialEdits { super.saveAs(sender) }
    }

    public override func canClose(
        withDelegate delegate: Any,
        shouldClose shouldCloseSelector: Selector?,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        for draft in characterDrafts {
            guard !draft.busy, draft.mayDiscard() else {
                return refuseToClose(delegate, shouldCloseSelector, contextInfo)
            }
        }
        // Resolve any pending live preview BEFORE the dirty-document prompt (UI-01)!
        if editorState.hasActivePreview {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Active Live Preview Pending"
            alert.informativeText = "Apply or cancel '\(editorState.modalSession?.title ?? "Preview")' before closing '\(displayName ?? "Untitled")'."
            alert.addButton(withTitle: "Apply Preview")
            alert.addButton(withTitle: "Discard Preview")
            alert.addButton(withTitle: "Cancel Close")
            let resp = alert.runModal()
            switch resp {
            case .alertFirstButtonReturn:
                _ = editorState.commitModalSession()
            case .alertSecondButtonReturn:
                editorState.cancelModalSession()
            default:
                // User cancelled close — do not invoke delegate with true
                refuseToClose(delegate, shouldCloseSelector, contextInfo)
                return
            }
        }
        editorState.compositing.finish()
        if editorState.materialNodes.isBusy, !hasWaitedForNodes {
            // The last edit of a material is a moment away from being in the document.
            Task {
                await editorState.materialNodes.settled(within: .seconds(20))
                hasWaitedForNodes = true
                canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
                hasWaitedForNodes = false
            }
            return
        }
        let lost = editorState.materialNodes.unfinishedNames
        if let loss = editorState.volumes.loss(in: editorState.committedSnapshot) {
            return askAboutVolumes(loss, materials: lost, delegate, shouldCloseSelector, contextInfo)
        }
        if !lost.isEmpty {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "A material change is not in the project yet"
            alert.informativeText = Self.lostMaterials(lost)
            alert.addButton(withTitle: "Keep Open")
            alert.addButton(withTitle: "Close Without It")
            guard ask(alert) == .alertSecondButtonReturn else { return refuseToClose(delegate, shouldCloseSelector, contextInfo) }
            editorState.materialNodes.discardAll()
        }
        // The draft already had its own prompt. Saving the scene cannot save it.
        if !hasUnsavedChanges, !characterDrafts.isEmpty {
            return answerClose(true, delegate, shouldCloseSelector, contextInfo)
        }
        super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
    }

    public override func close() {
        LastViews.remember(self)
        editorState.closeEvaluation()
        if !closed {
            closed = true
            beginRecoveryHistory(retirePrevious: true)
        }
        super.close()
    }

    // MARK: - Recovery Checkpointing (DOC-04)

    /// Submit checkpoints, saves and retirement in editor order. The recovery
    /// actor still coalesces writes and performs the actual disk I/O separately.
    private func submitRecovery(_ operation: @escaping @Sendable (RecoveryManager) async -> Void) {
        let manager = AppRecoveryCoordinator.shared.manager
        let previous = recoveryOperation
        recoveryOperation = Task {
            await previous?.value
            await operation(manager)
        }
    }

    private func beginRecoveryHistory(retirePrevious: Bool) {
        recoveryTimer?.invalidate()
        recoveryTimer = nil
        let previous = recoverySession.beginNewHistory()
        if retirePrevious, let previous {
            submitRecovery { manager in try? await manager.retireCheckpoints(for: previous) }
        }
    }

    public func triggerImmediateRecoveryCheckpointIfDirty() {
        guard !closed, editorState.isDirty,
              let snap = recoverySession.requestCheckpoint(editorState.committedSnapshot) else { return }
        let isUntitled = (fileURL == nil)
        submitRecovery { manager in
            await manager.scheduleCheckpoint(for: snap, isUntitled: isUntitled)
        }
    }

    private func recordSaveForRecovery(_ result: PackageWriteResult) {
        let id = recoverySession.id
        let written = result.writtenRevision
        let current = recoverySession.recordSave(writtenRevision: written, currentRevision: editorState.committedSnapshot.revision)
        submitRecovery { manager in
            await manager.recordSave(of: id, revision: written, isCurrentRevision: current)
        }
    }

    private func scheduleRecoveryCheckpointSoon() {
        guard !closed, recoveryTimer == nil else { return }
        let sessionID = recoverySession.id
        // Schedule within 30s of the first unprotected commit (using 10s so it's reliably well inside 30s).
        recoveryTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.recoverySession.id == sessionID else { return }
                self.recoveryTimer = nil
                self.triggerImmediateRecoveryCheckpointIfDirty()
            }
        }
    }

    // MARK: - Conflict & Migration Alerts (DOC-02 / DOC-03)

    private func presentExternalConflictAlert(targetURL: URL, error: StorageError) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "File Changed on Disk"
        alert.informativeText = "\(error.localizedDescription)\n\nMacPoly will never silently overwrite external changes. Choose how to proceed:"
        alert.addButton(withTitle: "Reload from Disk")
        alert.addButton(withTitle: "Save Copy…")
        alert.addButton(withTitle: "Cancel")

        let resp = alert.runModal()
        switch resp {
        case .alertFirstButtonReturn:
            do {
                try read(from: targetURL, ofType: Self.sceneTypeIdentifier)
                for wc in windowControllers {
                    (wc as? StudioWindowController)?.rebindEditorState()
                }
            } catch {
                NSAlert(error: error).runModal()
            }
        case .alertSecondButtonReturn:
            _ = runSaveCopyPanel()
        default:
            break
        }
    }

    private func presentMigrationOffer(fromVersion: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Project Migrated in Memory (v\(fromVersion) → v1.0)"
        alert.informativeText = "The original file on disk has not been modified. Save a migrated copy first to preserve the original package."
        alert.addButton(withTitle: "Save Migrated Copy…")
        alert.addButton(withTitle: "Continue in Memory")
        if alert.runModal() == .alertFirstButtonReturn {
            _ = runSaveCopyPanel()
        }
    }

    // MARK: - Internal Wiring

    /// A new project that nobody has worked in, so opening another in its place loses nothing.
    var isUntouchedStarter: Bool {
        fileURL == nil && !isDocumentEdited && !editorState.canUndo && !editorState.canRedo && !editorState.hasActivePreview
    }

    /// Replaces the live document snapshot and selection from an MCP document-lifecycle operation
    /// (`new_document`, `open_document`, `save_document`), rebinding open studio windows cleanly.
    public func replaceDocumentForMCP(
        snapshot: DocumentSnapshot,
        selection: SelectionState,
        fileURL: URL?
    ) {
        // This cannot be undone, so leave unsaved work where recovery can find it.
        triggerImmediateRecoveryCheckpointIfDirty()
        beginRecoveryHistory(retirePrevious: !editorState.isDirty)
        undoManager?.removeAllActions()
        replaceEditorState(
            with: snapshot,
            generation: snapshot.generation,
            fileIdentity: nil,
            wasMigratedFrom: nil,
            markDirty: false
        )
        editorState.history.updateSelection(selection)
        editorState.reevaluateScene()
        self.fileURL = fileURL
        if fileURL == nil {
            self.displayName = snapshot.name
        }
        for wc in windowControllers {
            (wc as? StudioWindowController)?.rebindEditorState()
            wc.synchronizeWindowTitleWithDocumentName()
        }
        syncWindowDirtyState()
    }

    /// Adopts a package that an MCP client wrote for this document, as if the user had saved it.
    func recordMCPSave(_ result: PackageWriteResult, request: UInt64? = nil) {
        guard editorState.history.markSaved(revision: result.writtenRevision, newGeneration: result.generation,
                                            packageURL: result.url, request: request) else { return }
        saveState.recordSaveCompletion(result)
        editorState.wasMigratedFromVersion = nil
        recordSaveForRecovery(result)
        fileURL = result.url
        fileType = Self.sceneTypeIdentifier
        // Otherwise NSDocument reports that another application changed the file.
        fileModificationDate = (try? FileManager.default.attributesOfItem(atPath: result.url.path))?[.modificationDate] as? Date
        if !saveState.isDirty { updateChangeCount(.changeCleared) }
        for wc in windowControllers { wc.synchronizeWindowTitleWithDocumentName() }
        syncWindowDirtyState()
    }

    private func replaceEditorState(
        with snapshot: DocumentSnapshot,
        generation: UInt64,
        fileIdentity: FileIdentity?,
        wasMigratedFrom: String?,
        markDirty: Bool
    ) {
        editorState.closeEvaluation()
        steps.removeAllActions()
        let freshState = DocumentEditorState(initialSnapshot: snapshot)
        freshState.wasMigratedFromVersion = wasMigratedFrom
        freshState.startBeautiful()
        self.editorState = freshState
        self.saveState = DocumentSaveState(
            currentRevision: snapshot.revision,
            lastSavedRevision: markDirty ? nil : snapshot.revision,
            lastSavedGeneration: generation,
            lastSavedFileIdentity: fileIdentity
        )
        if markDirty {
            updateChangeCount(.changeDone)
        } else {
            updateChangeCount(.changeCleared)
        }
        configureEditorStateCallbacks()
        syncWindowDirtyState()
    }

    private func configureEditorStateCallbacks() {
        editorState.undoManager = undoManager
        editorState.mediaDirectory = { [weak self] in self?.fileURL?.deletingLastPathComponent() }
        editorState.onCommittedRevisionChanged = { [weak self] committedSnap in
            guard let self else { return }
            self.saveState.recordCommit(revision: committedSnap.revision)
            self.scheduleRecoveryCheckpointSoon()
            self.syncWindowDirtyState()
        }
        editorState.onRequestSaveCopy = { [weak self] in
            self?.runSaveCopyPanel() ?? false
        }
        editorState.onDirtyStateChanged = { [weak self] dirty in
            guard let self else { return }
            if dirty {
                self.updateChangeCount(.changeDone)
            } else {
                self.updateChangeCount(.changeCleared)
            }
            self.syncWindowDirtyState()
        }
    }

    private func syncWindowDirtyState() {
        let dirty = editorState.isDirty
        for wc in windowControllers {
            wc.window?.isDocumentEdited = dirty
        }
    }

    /// Saving never waits for a picture. While the shaders still compile, the project keeps the one it has until the next save.
    private func renderOptionalPreviewPNG(for snapshot: DocumentSnapshot, replacing old: URL? = nil) -> Data? {
        guard editorState.isMetalAvailable else { return nil }
        guard MetalViewportRenderer.canDrawNow() else {
            return old.flatMap { try? Data(contentsOf: $0.appendingPathComponent("preview.png", isDirectory: false)) }
        }
        guard let renderer = try? OffscreenRenderer() else { return nil }
        let packet = editorState.evaluator.evaluate(
            snapshot: snapshot,
            frame: editorState.currentFrame,
            quality: .viewport,
            aspectRatio: 16.0 / 9.0
        )
        let settings = RenderSettings(width: 256, height: 144, samplesPerPixel: 1, transparentBackground: false)
        return try? renderer.renderFrame(packet: packet, settings: settings, shadingMode: .materialPreview, rejectBlockingErrors: false).pngData
    }
}
