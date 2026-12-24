import AppKit
import Foundation
import Observation
import PolyCore
import PolyMCP
import PolyStorage

// MARK: - Active App Document Host (Routes MCP Calls to Live Frontmost MacPolyDocument)

/// Bridges `PolyMCP` server operations directly onto the frontmost open `MacPolyDocument` on `@MainActor`.
/// Every mutation runs through `DocumentEditorState.executeCommand`, ensuring immediate Metal viewport updates
/// and full native `NSUndoManager` (`Cmd-Z` / `Shift-Cmd-Z`) integration.
public final class ActiveAppMCPDocumentHost: MCPDocumentHost, Sendable {
    public init() {}

    @MainActor
    private func activeDocument() -> MacPolyDocument {
        for window in NSApp.orderedWindows {
            if let doc = window.windowController?.document as? MacPolyDocument {
                return doc
            }
        }
        if let current = NSDocumentController.shared.currentDocument as? MacPolyDocument {
            return current
        }
        if let first = NSDocumentController.shared.documents.compactMap({ $0 as? MacPolyDocument }).first {
            return first
        }

        // Open a fresh untitled default scene if no document window is currently open.
        let fresh = MacPolyDocument(template: .defaultScene)
        NSDocumentController.shared.addDocument(fresh)
        fresh.makeWindowControllers()
        fresh.showWindows()
        return fresh
    }

    public func readSnapshot() async -> DocumentSnapshot {
        await MainActor.run {
            activeDocument().editorState.committedSnapshot
        }
    }

    public func readSelection() async -> SelectionState {
        await MainActor.run {
            activeDocument().editorState.selection
        }
    }

    public func readFileURL() async -> URL? {
        await MainActor.run {
            activeDocument().fileURL
        }
    }

    public func readHistorySummary() async -> MCPHistorySummary {
        await MainActor.run {
            let editor = activeDocument().editorState
            return MCPHistorySummary(
                canUndo: editor.canUndo,
                canRedo: editor.canRedo,
                undoActionName: editor.undoLabel,
                redoActionName: editor.redoLabel,
                undoCount: editor.history.undoCount,
                redoCount: editor.history.redoCount,
                isDirty: editor.isDirty
            )
        }
    }

    public func applyCommand(
        _ command: DocumentCommand,
        label: String?
    ) async throws -> (snapshot: DocumentSnapshot, selection: SelectionState, diagnostics: [DiagnosticItem]) {
        try await MainActor.run {
            let doc = activeDocument()
            return try doc.editorState.executeCommand(command, label: label)
        }
    }

    public func readLastAction() async -> (action: LastAction, canChange: Bool)? {
        await MainActor.run {
            let editor = activeDocument().editorState
            return editor.lastAction.action.map { ($0, editor.adjustableAction != nil) }
        }
    }

    public func changeLastAction(_ values: [(String, Double)]) async throws -> LastAction {
        try await MainActor.run {
            let editor = activeDocument().editorState
            guard let action = editor.adjustableAction, let step = editor.lastAction.step else {
                throw PolyCoreError.invalidOperation("There is nothing to adjust. Something else changed since, or a tool is still running.")
            }
            let next = try values.reduce(action) { try $0.setting($1.0, to: $1.1) }
            try editor.correct(next, step: step)
            return next
        }
    }

    public func repeatLastAction() async throws -> LastAction {
        try await MainActor.run {
            let editor = activeDocument().editorState
            let before = editor.history.newestStep
            try editor.repeatLastActionThrowing()
            guard editor.history.newestStep != before, let action = editor.lastAction.action else {
                throw PolyCoreError.invalidOperation(editor.statusBannerMessage ?? "The action could not be repeated here.")
            }
            return action
        }
    }

    public func readHistorySteps() async -> (undo: [String], redo: [String]) {
        await MainActor.run { activeDocument().editorState.history.stepLabels }
    }

    public func goToHistory(step count: Int) async throws {
        try await MainActor.run {
            let editor = activeDocument().editorState
            guard !editor.hasActivePreview else { throw PolyCoreError.invalidPreviewState("A tool is still running in the app. Try again when it is applied or cancelled.") }
            editor.goToHistory(step: count)
            guard editor.history.undoCount == count else { throw PolyCoreError.invalidOperation("Stopped at step \(editor.history.undoCount).") }
        }
    }

    public func undo() async throws -> (snapshot: DocumentSnapshot, selection: SelectionState) {
        try await MainActor.run {
            let doc = activeDocument()
            return try doc.editorState.performUndoThrowing()
        }
    }

    public func redo() async throws -> (snapshot: DocumentSnapshot, selection: SelectionState) {
        try await MainActor.run {
            let doc = activeDocument()
            return try doc.editorState.performRedoThrowing()
        }
    }

    /// Opens a new or saved project in a window of its own. The project in front keeps its edits and undo steps.
    public func replaceDocument(
        snapshot: DocumentSnapshot,
        selection: SelectionState,
        fileURL: URL?
    ) async throws {
        try await MainActor.run {
            guard let controller = NSDocumentController.shared as? MacPolyDocumentController else { return }
            let front = NSApp.orderedWindows.lazy.compactMap { $0.windowController?.document as? MacPolyDocument }.first
            if let fileURL {
                let file = fileURL.standardizedFileURL
                if let open = controller.documents.first(where: { $0.fileURL?.standardizedFileURL == file }) {
                    open.showWindows()
                    return
                }
                let opened = try controller.makeDocument(withContentsOf: fileURL, ofType: MacPolyDocument.sceneTypeIdentifier)
                guard let document = opened as? MacPolyDocument else { return }
                controller.addDocument(document)
                controller.presentDocument(document)
            } else if let front, front.isUntouchedStarter {
                front.replaceDocumentForMCP(snapshot: snapshot, selection: selection, fileURL: nil)
            } else {
                let document = MacPolyDocument()
                document.replaceDocumentForMCP(snapshot: snapshot, selection: selection, fileURL: nil)
                controller.addDocument(document)
                controller.presentDocument(document)
            }
        }
    }

    public func setSelection(_ selection: SelectionState) async {
        await MainActor.run {
            let doc = activeDocument()
            doc.editorState.setSelectionDirectly(selection)
        }
    }

    public func recordSave(_ result: PackageWriteResult) async {
        await MainActor.run {
            // The front window may have changed while the package was being written.
            NSDocumentController.shared.documents
                .compactMap { $0 as? MacPolyDocument }
                .first { $0.editorState.committedSnapshot.documentID == result.documentID }?
                .recordMCPSave(result)
        }
    }
}

// MARK: - Live App MCP Bridge Coordinator

/// Manages the lifecycle and observable UI state of `MacPoly.app`'s local Unix-domain socket MCP bridge.
@MainActor
@Observable
public final class LiveMCPBridgeCoordinator {
    public static let shared = LiveMCPBridgeCoordinator()

    public private(set) var isListening: Bool = false
    public private(set) var socketPath: String
    public private(set) var requestCount: Int = 0
    public private(set) var lastToolName: String? = nil
    public private(set) var lastError: String? = nil

    private let mcpServer: MacPolyMCPServer
    private var bridgeServer: MCPLiveBridgeServer?

    public init(socketPath: String = MCPLiveBridgeServer.defaultSocketPath) {
        self.socketPath = socketPath
        self.mcpServer = MacPolyMCPServer(host: ActiveAppMCPDocumentHost())
    }

    /// Starts the bridge on app launch when enabled in preferences, skipping isolated UI-test sessions.
    public func startIfEnabled(preferences: UserPreferences = .shared) {
        if ProcessInfo.processInfo.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1" || preferences.isIsolated {
            stop()
            // A test names its own socket, so it never meets the one the person's agents use.
            if let path = ProcessInfo.processInfo.environment["MACPOLY_MCP_SOCKET"], !path.isEmpty {
                socketPath = path
                start()
            }
            return
        }
        guard preferences.mcpBridgeEnabled else {
            stop()
            return
        }
        start()
    }

    /// Starts listening on the owner-only (`0600`) local Unix domain socket.
    public func start() {
        if isListening, bridgeServer?.isRunning == true {
            return
        }
        stop()

        let server = self.mcpServer
        let bridge = MCPLiveBridgeServer(socketPath: socketPath) { [weak self] rawJSON in
            let toolName = LiveMCPBridgeCoordinator.extractToolName(from: rawJSON)
            await MainActor.run {
                guard let self else { return }
                self.requestCount += 1
                if let toolName {
                    self.lastToolName = toolName
                }
            }
            return await server.handleJSONRPCMessage(rawJSON)
        }

        do {
            try bridge.start()
            self.bridgeServer = bridge
            self.socketPath = bridge.socketPath
            self.isListening = bridge.isRunning
            self.lastError = nil
        } catch {
            self.bridgeServer = nil
            self.isListening = false
            self.lastError = error.localizedDescription
        }
    }

    /// Stops the Unix-domain socket server and removes its socket file cleanly.
    public func stop() {
        bridgeServer?.stop()
        bridgeServer = nil
        isListening = false
    }

    /// Updates the user preference and immediately starts or stops the live bridge.
    public func setEnabled(_ enabled: Bool, preferences: UserPreferences = .shared) {
        preferences.mcpBridgeEnabled = enabled
        if enabled {
            start()
        } else {
            stop()
            lastError = nil
        }
    }

    /// Resolves the bundled `MacPoly.app/Contents/Helpers/macpoly` binary path (falling back to `/Applications/MacPoly.app`).
    public nonisolated static func resolvedCLIBinaryPath() -> String {
        let bundled = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/macpoly")
            .standardizedFileURL
        if FileManager.default.isExecutableFile(atPath: bundled.path) {
            return bundled.path
        }
        return "/Applications/MacPoly.app/Contents/Helpers/macpoly"
    }

    /// Generates ready-to-paste MCP client configuration JSON (`mcpServers`) for Claude Desktop, Cursor, and Antigravity.
    public func mcpClientConfigJSON(live: Bool) -> String {
        let cliPath = Self.resolvedCLIBinaryPath()
        var args: [String] = ["mcp"]
        if live {
            args.append("--live")
            if socketPath != MCPLiveBridgeServer.defaultSocketPath {
                args.append("--socket")
                args.append(socketPath)
            }
        }

        let config: [String: Any] = [
            "mcpServers": [
                "macpoly": [
                    "command": cliPath,
                    "args": args
                ]
            ]
        ]

        if let data = try? JSONSerialization.data(
            withJSONObject: config,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ), let json = String(data: data, encoding: .utf8) {
            return json
        }

        let argsText = args.map { "\"\($0)\"" }.joined(separator: ", ")
        return """
        {
          "mcpServers": {
            "macpoly": {
              "args": [\(argsText)],
              "command": "\(cliPath)"
            }
          }
        }
        """
    }

    private nonisolated static func extractToolName(from rawJSON: String) -> String? {
        guard let data = rawJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let method = object["method"] as? String,
              method == "tools/call",
              let params = object["params"] as? [String: Any],
              let name = params["name"] as? String,
              !name.isEmpty else {
            return nil
        }
        return name
    }
}
