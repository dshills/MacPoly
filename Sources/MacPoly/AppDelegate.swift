import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyStorage

// MARK: - MacPolyDocumentController (PLAT-02 / UI-01)

@MainActor
public final class MacPolyDocumentController: NSDocumentController {
    private var forceNextOpenInNewWindow: Bool = false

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
    public func presentDocument(_ doc: MacPolyDocument, forceNewWindow: Bool = false) {
        doc.makeWindowControllers()
        guard let newWin = doc.windowControllers.first?.window else {
            doc.showWindows()
            return
        }
        let useTabs = !forceNewWindow && UserPreferences.shared.openDocumentsInTabs
        if useTabs,
           let hostWin = (NSApp.keyWindow?.windowController is StudioWindowController ? NSApp.keyWindow : nil)
                ?? NSApp.orderedWindows.first(where: { $0.windowController is StudioWindowController && $0 !== newWin && $0.isVisible }) {
            newWin.tabbingMode = .preferred
            hostWin.addTabbedWindow(newWin, ordered: .above)
            newWin.makeKeyAndOrderFront(nil)
        } else {
            newWin.tabbingMode = forceNewWindow ? .disallowed : (UserPreferences.shared.openDocumentsInTabs ? .preferred : .disallowed)
            doc.showWindows()
            newWin.makeKeyAndOrderFront(nil)
        }
    }

    /// Focuses an existing document window/tab on repeat open of the same URL (`PLAT-02`),
    /// and honors Tabs vs Separate Windows preference for newly opened documents.
    public override func openDocument(
        withContentsOf url: URL,
        display displayDocument: Bool,
        completionHandler: @escaping (NSDocument?, Bool, (any Error)?) -> Void
    ) {
        let standardized = url.standardizedFileURL
        if let existing = documents.first(where: { $0.fileURL?.standardizedFileURL == standardized }) {
            if let win = existing.windowControllers.first?.window {
                win.tabGroup?.selectedWindow = win
                win.makeKeyAndOrderFront(nil)
            } else {
                existing.showWindows()
            }
            completionHandler(existing, true, nil)
            return
        }

        let openInNewWindow = forceNextOpenInNewWindow
        forceNextOpenInNewWindow = false

        // Open without auto-showing so we can attach as a native macOS tab cleanly before ordering front
        super.openDocument(withContentsOf: url, display: false) { [weak self] doc, wasOpen, error in
            if let mpDoc = doc as? MacPolyDocument, displayDocument, error == nil {
                if wasOpen {
                    if let win = mpDoc.windowControllers.first?.window {
                        win.tabGroup?.selectedWindow = win
                        win.makeKeyAndOrderFront(nil)
                    }
                } else {
                    self?.presentDocument(mpDoc, forceNewWindow: openInNewWindow)
                }
            } else if let doc, displayDocument, error == nil {
                doc.makeWindowControllers()
                doc.showWindows()
            }
            completionHandler(doc, wasOpen, error)
        }
    }

    @objc public func openDocumentAction(_ sender: Any?) {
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
        let macpolyType = UTType(filenameExtension: "macpoly") ?? MacPolyDocument.sceneUTType
        panel.allowedContentTypes = [macpolyType]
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
        let doc = MacPolyDocument(template: .defaultScene)
        addDocument(doc)
        presentDocument(doc, forceNewWindow: false)
    }

    @objc public func newWindowAction(_ sender: Any?) {
        let doc = MacPolyDocument(template: .defaultScene)
        addDocument(doc)
        presentDocument(doc, forceNewWindow: true)
    }

    @objc public func newDefaultDocumentAction(_ sender: Any?) {
        let doc = MacPolyDocument(template: .defaultScene)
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
        NSApp.activate(ignoringOtherApps: true)

        // Ensure an initial default document window opens if none were restored/opened
        if documentController.documents.isEmpty {
            let launchEmpty = ProcessInfo.processInfo.arguments.contains("--empty")
            if launchEmpty {
                documentController.newEmptyDocumentAction(nil)
            } else {
                documentController.newDefaultDocumentAction(nil)
            }
        }

        // Check for verified crash recovery checkpoints on startup (DOC-04)
        checkStartupRecovery()

        // Start local Unix-domain socket MCP Bridge if enabled (skipped in isolated UI-test sessions)
        LiveMCPBridgeCoordinator.shared.startIfEnabled(preferences: .shared)
    }

    public func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        true
    }

    public func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        if ProcessInfo.processInfo.arguments.contains("--empty") {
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
        LiveMCPBridgeCoordinator.shared.stop()
    }

    // MARK: - Startup Recovery Discovery (DOC-04)

    private func checkStartupRecovery() {
        if ProcessInfo.processInfo.environment["MACPOLY_SKIP_RECOVERY_DIALOG"] == "1" {
            return
        }
        let manager = AppRecoveryCoordinator.shared.manager
        Task {
            guard let items = try? await manager.discoverRecoverableDocuments(), !items.isEmpty else {
                return
            }
            await MainActor.run { [weak self] in
                self?.presentRecoveryDialog(items: items)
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

    private func showHelpWindow(section: HelpTutorialView.SectionKind) {
        let view = HelpTutorialView(
            initialSection: section,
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
