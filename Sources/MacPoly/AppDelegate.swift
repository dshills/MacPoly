import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyStorage

// MARK: - MacPolyDocumentController (PLAT-02 / UI-01)

@MainActor
public final class MacPolyDocumentController: NSDocumentController {
    private var forceNextOpenInNewWindow: Bool = false

    private var pendingOpens = 0
    private var isolatedRecents: [URL] = []

    var canOpenStarter: Bool { documents.isEmpty && pendingOpens == 0 }

    // Keep test sessions entirely separate from Launch Services' shared recent document list.
    public override var recentDocumentURLs: [URL] {
        UserPreferences.shared.isIsolated ? isolatedRecents : super.recentDocumentURLs
    }

    public override func noteNewRecentDocument(_ document: NSDocument) {
        guard UserPreferences.shared.isIsolated else { return super.noteNewRecentDocument(document) }
        if let url = document.fileURL { noteNewRecentDocumentURL(url) }
    }

    public override func noteNewRecentDocumentURL(_ url: URL) {
        guard UserPreferences.shared.isIsolated else { return super.noteNewRecentDocumentURL(url) }
        let file = url.standardizedFileURL
        isolatedRecents.removeAll { $0 == file }
        isolatedRecents.insert(file, at: 0)
        if isolatedRecents.count > 10 { isolatedRecents.removeLast() }
    }

    public override func clearRecentDocuments(_ sender: Any?) {
        guard UserPreferences.shared.isIsolated else { return super.clearRecentDocuments(sender) }
        isolatedRecents.removeAll()
    }

    public override var defaultType: String? {
        MacPolyDocument.sceneTypeIdentifier
    }

    public override var documentClassNames: [String] {
        ["MacPolyDocument"]
    }

    public override func documentClass(forType typeName: String) -> AnyClass? {
        MacPolyDocument.self
    }

    public override func typeForContents(of url: URL) throws -> String {
        if url.pathExtension.lowercased() == "macpoly" {
            return MacPolyDocument.sceneTypeIdentifier
        }
        return try super.typeForContents(of: url)
    }

    /// Presents a document's window either as a native macOS Tab inside the active studio window
    /// (default when `UserPreferences.shared.openDocumentsInTabs == true`) or as a separate window.
    public func presentDocument(_ doc: MacPolyDocument, forceNewWindow: Bool = false, behind: Bool = false) {
        // Configure tabbing before the first order-front. makeWindowControllers()
        // immediately shows its window, which would make it a candidate for its own host.
        let useTabs = !forceNewWindow && UserPreferences.shared.openDocumentsInTabs
        let host = NSApp.orderedWindows.first { $0.windowController is StudioWindowController && $0.isVisible }
        let controller = StudioWindowController(document: doc)
        doc.addWindowController(controller)
        guard let window = controller.window else { return }
        window.tabbingMode = useTabs ? .preferred : .disallowed
        if useTabs, let host {
            host.addTabbedWindow(window, ordered: .above)
        }
        // An agent opens its window without taking the keyboard from the program in use.
        if behind { window.orderFrontRegardless() } else { window.makeKeyAndOrderFront(nil) }
    }

    private func showDocument(_ document: MacPolyDocument, newWindow: Bool) {
        if let window = document.windowControllers.first?.window {
            window.tabGroup?.selectedWindow = window
            window.makeKeyAndOrderFront(nil)
        } else {
            presentDocument(document, forceNewWindow: newWindow)
        }
    }

    /// Focuses an existing document window/tab on repeat open of the same URL (`PLAT-02`),
    /// and honors Tabs vs Separate Windows preference for newly opened documents.
    public override func openDocument(
        withContentsOf url: URL,
        display displayDocument: Bool,
        completionHandler: @escaping (NSDocument?, Bool, (any Error)?) -> Void
    ) {
        let openInNewWindow = forceNextOpenInNewWindow
        forceNextOpenInNewWindow = false
        let standardized = url.standardizedFileURL
        if let existing = documents.first(where: { $0.fileURL?.standardizedFileURL == standardized }) as? MacPolyDocument {
            if displayDocument {
                noteNewRecentDocument(existing)
                showDocument(existing, newWindow: openInNewWindow)
            }
            completionHandler(existing, true, nil)
            return
        }

        pendingOpens += 1
        // Defer presentation to select the tab or window before ordering front.
        super.openDocument(withContentsOf: url, display: false) { [self] doc, wasOpen, error in
            pendingOpens -= 1
            if let document = doc as? MacPolyDocument, displayDocument, error == nil {
                noteNewRecentDocument(document)
                showDocument(document, newWindow: openInNewWindow)
            }
            completionHandler(doc, wasOpen, error)
        }
    }

    @objc public func openDocumentAction(_ sender: Any?) {
        if let studio = NSApp.keyWindow?.windowController as? CharacterStudioWindow {
            if !studio.session.busy { studio.session.open() }
            return
        }
        presentOpenPanel(inNewWindow: false)
    }

    @objc public func openDocumentInNewWindowAction(_ sender: Any?) {
        presentOpenPanel(inNewWindow: true)
    }

    private func presentOpenPanel(inNewWindow: Bool) {
        let panel = NSOpenPanel()
        panel.title = inNewWindow ? "Open Scene in New Window" : "Open MacPoly Scene"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        // A lookup by extension only finds flat-file types. For a package it returns a dynamic type that disables every scene.
        panel.allowedContentTypes = [MacPolyDocument.sceneUTType]
        guard panel.runModal() == .OK else { return }
        for (idx, url) in panel.urls.enumerated() {
            forceNextOpenInNewWindow = inNewWindow && (idx == 0)
            openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error {
                    NSAlert(error: error).runModal()
                }
            }
        }
    }

    @objc public func newTabAction(_ sender: Any?) {
        let doc = MacPolyDocument(template: .newProject)
        addDocument(doc)
        presentDocument(doc, forceNewWindow: false)
    }

    @objc public func newWindowAction(_ sender: Any?) {
        let doc = MacPolyDocument(template: .newProject)
        addDocument(doc)
        presentDocument(doc, forceNewWindow: true)
    }

    @objc public func newDefaultDocumentAction(_ sender: Any?) {
        let doc = MacPolyDocument(template: .newProject)
        addDocument(doc)
        presentDocument(doc, forceNewWindow: false)
    }

    @objc public func newEmptyDocumentAction(_ sender: Any?) {
        let doc = MacPolyDocument(template: .emptyScene)
        addDocument(doc)
        presentDocument(doc, forceNewWindow: false)
    }

    public func openRecoveredCopy(from info: RecoverableDocumentInfo) {
        let manager = AppRecoveryCoordinator.shared.manager
        Task {
            do {
                let loaded = try await manager.openRecoveredCopy(from: info)
                await MainActor.run {
                    let doc = MacPolyDocument(recoveredResult: loaded)
                    self.addDocument(doc)
                    self.presentDocument(doc, forceNewWindow: false)
                }
            } catch {
                await MainActor.run {
                    _ = NSAlert(error: error).runModal()
                }
            }
        }
    }

    public func openWindmillExample() {
        let candidates: [URL] = [
            Bundle.main.url(forResource: "Windmill", withExtension: "macpoly", subdirectory: "Examples"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Examples/Windmill.macpoly")
        ].compactMap { $0 }

        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error {
                    NSAlert(error: error).runModal()
                }
            }
            return
        }

        // Fallback: open a default starter scene if Windmill.macpoly has not been generated yet
        newDefaultDocumentAction(nil)
    }
}

// Rebuild on demand so saves, moved files, a second instance, and Clear Menu are reflected.
extension MacPolyDocumentController: NSMenuDelegate {
    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let files = recentDocumentURLs
        if files.isEmpty {
            menu.addItem(withTitle: "No Recent Documents", action: nil, keyEquivalent: "").isEnabled = false
        }
        for url in files {
            var title = url.lastPathComponent
            if files.contains(where: { $0 != url && $0.lastPathComponent == title }) {
                title += " — " + (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            }
            let available = FileManager.default.isReadableFile(atPath: url.path)
            if !available { title += " (Unavailable)" }
            let item = menu.addItem(withTitle: title, action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.toolTip = url.path
            item.isEnabled = available
        }
        menu.addItem(.separator())
        let clear = menu.addItem(withTitle: "Clear Menu", action: #selector(clearRecentDocuments(_:)), keyEquivalent: "")
        clear.target = self
        clear.isEnabled = !files.isEmpty
    }

    @objc private func openRecent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error { NSApp.presentError(error) }
        }
    }
}

// MARK: - AppDelegate (Lifecycle, Startup Recovery, Quit Confirmation, Auxiliary Windows)

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let documentController: MacPolyDocumentController
    private let settingsNavigationState = SettingsNavigationState()
    private var settingsWindow: NSWindow?
    private var helpWindow: NSWindow?
    private var shortcutsWindow: NSWindow?
    private var recoveryWindow: NSWindow?

    public override init() {
        // Creating NSDocumentController subclass first makes it `NSDocumentController.shared`.
        NSWindow.allowsAutomaticWindowTabbing = true
        self.documentController = MacPolyDocumentController()
        super.init()
    }

    public func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = true
        if let icnsURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: icnsURL) {
            NSApp.applicationIconImage = icon
        } else if let named = NSImage(named: "AppIcon") {
            NSApp.applicationIconImage = named
        }
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        UserPreferences.shared.appearance.apply()
        NSApp.mainMenu = MainMenuBuilder.buildMainMenu(appDelegate: self)
        #if DEBUG
        precondition(MacPolyDocument.writableTypes.contains(MacPolyDocument.sceneTypeIdentifier), "Save is off: NSDocumentClass in Info.plist does not name MacPolyDocument.")
        if InterfaceSnapshots.isRunning { return InterfaceSnapshots.start() }
        if InterfaceSnapshots.isOffScreen {
            InterfaceSnapshots.keepWindowsOffScreen()
            NSApp.setActivationPolicy(.accessory)
            InterfaceSnapshots.answerChecks()
        } else { comeForward() }
        #else
        comeForward()
        #endif

        if ProcessInfo.processInfo.arguments.contains("--character-studio") {
            documentController.openCharacterStudio(nil)
        } else if needsStartupDocument(notification) {
            _ = applicationOpenUntitledFile(NSApp)
        }

        // Check for verified crash recovery checkpoints on startup (DOC-04)
        checkStartupRecovery()

        // Start local Unix-domain socket MCP Bridge if enabled (skipped in isolated UI-test sessions)
        LiveMCPBridgeCoordinator.shared.startIfEnabled(preferences: .shared)
    }

    /// An agent that opens MacPoly leaves the person where they are.
    private func comeForward() {
        if !ProcessInfo.processInfo.arguments.contains("--for-agent") { NSApp.activate(ignoringOtherApps: true) }
    }

    func needsStartupDocument(_ notification: Notification) -> Bool {
        // AppKit reports false for a document launch, restoration, printing or a service,
        // even when the corresponding documents have not reached addDocument yet.
        notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool == true
            && documentController.canOpenStarter
    }

    public func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        documentController.canOpenStarter
    }

    public func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        #if DEBUG
        if InterfaceSnapshots.isRunning { return true }
        #endif
        guard documentController.canOpenStarter else { return true }
        if ProcessInfo.processInfo.arguments.contains("--empty") || ProcessInfo.processInfo.arguments.contains("--character-studio") {
            documentController.newEmptyDocumentAction(nil)
        } else {
            documentController.newDefaultDocumentAction(nil)
        }
        return true
    }

    public func applicationWillResignActive(_ notification: Notification) {
        // Immediately schedule recovery checkpoints on backgrounding (DOC-04)
        for doc in documentController.documents {
            (doc as? MacPolyDocument)?.triggerImmediateRecoveryCheckpointIfDirty()
        }
    }

    /// Confirms quitting if any render jobs remain unfinished in the global queue (`REND-03`).
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if RenderJobManager.shared.hasActiveJobs {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Render Jobs Are Still Running"
            alert.informativeText = "Quitting MacPoly now will cancel unfinished render jobs. Completed frames are preserved on disk."
            alert.addButton(withTitle: "Keep Running")
            alert.addButton(withTitle: "Cancel Jobs and Quit")
            if alert.runModal() == .alertSecondButtonReturn {
                RenderJobManager.shared.cancelAll()
                return .terminateNow
            }
            return .terminateCancel
        }
        return .terminateNow
    }

    public func applicationWillTerminate(_ notification: Notification) {
        NSDocumentController.shared.documents.compactMap { $0 as? MacPolyDocument }.forEach(LastViews.remember)
        LiveMCPBridgeCoordinator.shared.stop()
    }

    // MARK: - Startup Recovery Discovery (DOC-04)

    private func checkStartupRecovery() {
        if ProcessInfo.processInfo.environment["MACPOLY_SKIP_RECOVERY_DIALOG"] == "1" {
            return
        }
        let manager = AppRecoveryCoordinator.shared.manager
        Task { [weak self] in
            while let self {
                let items: [RecoverableDocumentInfo]
                let problem: String?
                do {
                    let scan = try await manager.scanRecoverableDocuments()
                    items = scan.documents
                    problem = scan.failures.first?.localizedDescription ?? items.compactMap(\.newerCheckpointUnavailable).first
                } catch {
                    items = []
                    problem = error.localizedDescription
                }
                if let problem {
                    let alert = NSAlert()
                    alert.messageText = "Some recovery checkpoints could not be read"
                    alert.informativeText = problem + "\n\nMacPoly has kept the checkpoints. Check access to the recovery folder and try again."
                    alert.addButton(withTitle: "Retry")
                    alert.addButton(withTitle: items.isEmpty ? "Close" : "Show Verified Copies")
                    if alert.runModal() == .alertFirstButtonReturn { continue }
                }
                if !items.isEmpty { self.presentRecoveryDialog(items: items) }
                break
            }
        }
    }

    private func presentRecoveryDialog(items: [RecoverableDocumentInfo]) {
        let dialog = RecoveryDialogView(
            recoverableItems: items,
            onOpenRecoveredCopy: { [weak self] info in
                self?.documentController.openRecoveredCopy(from: info)
            },
            onDiscard: { info in
                let manager = AppRecoveryCoordinator.shared.manager
                Task {
                    try? await manager.retireCheckpoints(for: info.documentID)
                }
            },
            onDismiss: { [weak self] in
                self?.recoveryWindow?.close()
                self?.recoveryWindow = nil
            }
        )
        let hc = NSHostingController(rootView: dialog)
        let win = NSWindow(contentViewController: hc)
        win.title = "Recover Unsaved Work"
        win.styleMask = [.titled, .closable]
        win.center()
        self.recoveryWindow = win
        win.makeKeyAndOrderFront(nil)
    }

    // MARK: - Auxiliary Windows (Settings, Help, Shortcuts, Example)

    @objc public func openSettingsWindow(_ sender: Any?) {
        openSettingsWindow(tab: .general)
    }

    public func openSettingsWindow(tab: SettingsTab) {
        settingsNavigationState.selectedTab = tab
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let view = SettingsView(
            preferences: .shared,
            navigationState: settingsNavigationState,
            mcpBridge: .shared
        )
        let hc = NSHostingController(rootView: view)
        let win = NSWindow(contentViewController: hc)
        win.title = "MacPoly Settings"
        win.styleMask = [.titled, .closable]
        win.center()
        self.settingsWindow = win
        win.makeKeyAndOrderFront(nil)
    }

    @objc public func openHelpTutorialWindow(_ sender: Any?) {
        showHelpWindow(section: .tutorial)
    }

    @objc public func openRecoveryGuideWindow(_ sender: Any?) {
        showHelpWindow(section: .recovery)
    }

    @objc func openToolGuide(_ sender: Any?) {
        showHelpWindow(section: .context)
    }

    private func showHelpWindow(section: HelpTutorialView.SectionKind) {
        let state = (documentController.currentDocument as? MacPolyDocument)?.editorState
        let context = HelpManual.context(workspace: state?.workspace.rawValue ?? "model",
                                         tool: state?.activeTool.rawValue ?? "Select")
        let view = HelpTutorialView(
            initialSection: section,
            contextPage: context,
            openExample: { [weak self] file in
                guard let self else { return }
                if file.pathExtension == "cadlink" {
                    do { documentController.showCADLink(try CADLinkDesk.File(file)) }
                    catch { NSAlert(error: error).runModal() }
                } else {
                    documentController.openDocument(withContentsOf: file, display: true) { _, _, error in
                        if let error { NSAlert(error: error).runModal() }
                    }
                }
            },
            onOpenWindmillExample: { [weak self] in
                self?.documentController.openWindmillExample()
            },
            onOpenShortcuts: { [weak self] in
                self?.openShortcutOverlayWindow(nil)
            }
        )
        let hc = NSHostingController(rootView: view)
        let win = NSWindow(contentViewController: hc)
        win.title = "MacPoly Help"
        win.setContentSize(NSSize(width: 1000, height: 720))
        win.styleMask = [.titled, .closable, .resizable]
        win.center()
        self.helpWindow = win
        win.makeKeyAndOrderFront(nil)
    }

    @objc public func openShortcutOverlayWindow(_ sender: Any?) {
        if let existing = shortcutsWindow {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let hc = NSHostingController(rootView: ShortcutOverlayView(preferences: .shared))
        let win = NSWindow(contentViewController: hc)
        win.title = "Keyboard Shortcuts"
        win.styleMask = [.titled, .closable]
        win.center()
        self.shortcutsWindow = win
        win.makeKeyAndOrderFront(nil)
    }

    @objc public func openWindmillExampleAction(_ sender: Any?) {
        documentController.openWindmillExample()
    }

    @objc public func togglePreferTabsAction(_ sender: Any?) {
        UserPreferences.shared.openDocumentsInTabs.toggle()
    }
}

extension AppDelegate: NSMenuItemValidation {
    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(togglePreferTabsAction(_:)) {
            menuItem.state = UserPreferences.shared.openDocumentsInTabs ? .on : .off
            return true
        }
        return true
    }
}
