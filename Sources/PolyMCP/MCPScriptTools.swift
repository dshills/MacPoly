import Foundation
import os
import PolyCore
import PolyStorage

/// Runs the tools that agents use for one script, on the script's own copy of the project.
public final class MCPScriptTools: ScriptTools {
    /// They belong to an agent's session, or open, save or step through projects.
    static let leftOut: Set<String> = [
        "session_status", "session_say", "session_wait", "tools_find", "tools_run", "build_steps", "build_commands", "automation_run",
        "scene_new", "scene_open", "scene_save", "scene_undo", "scene_redo", "scene_history", "history_go", "action_adjust"
    ]
    static let schemas = MCPToolRegistry.allSchemas.filter { !leftOut.contains($0.name) }
    private static let byName = Dictionary(schemas.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })

    /// Settings that name a file, and settings that name a folder.
    static let fileSettings: Set<String> = ["path", "paths", "outputPath", "inputPath", "stampPath"]
    static let folderSettings: Set<String> = ["outputDirectory", "aovDir", "root", "library"]
    /// Settings that become part of a file name.
    static let nameSettings: Set<String> = ["baseName", "bundleName", "assetName", "usdzFilename"]

    private let host = ScriptToolHost()
    private let registry: MCPToolRegistry
    private let folder: URL?
    private let isConfined: Bool

    /// `folder` is where short paths start, usually beside the script. Nil for a script without a file.
    /// A confined script gets no tool that touches files.
    public init(folder: URL?, isConfined: Bool = false) {
        self.folder = folder
        self.isConfined = isConfined
        registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
    }

    public func prepare(_ tool: String, settings: Data) throws -> (settings: Data, folders: [URL]) {
        guard let schema = Self.byName[tool] else {
            throw ScriptError(.unknownCommand, Self.leftOut.contains(tool) ? "Scripts cannot use \(tool)." : Self.words(MCPToolGuide.unknownTool(tool)))
        }
        guard !isConfined || ConfinedTools.allowed.contains(tool) else {
            throw ScriptError(.notPermitted, "\(tool) can reach files or other projects, so a script in the sandbox cannot run it.")
        }
        guard var given = try JSONDecoder().decode(JSONValue.self, from: settings).objectValue else {
            throw ScriptError(.invalidRequest, "'settings' must be an object.")
        }
        do { try MCPToolRegistry.checkSettings(of: tool, in: given) } catch let error as MCPToolError { throw ScriptError(.invalidCommand, Self.words(error)) }
        // The script's copy of the project is gone when it ends, and a bake in the background with it.
        if tool == "volume_bake", given["wait"]?.boolValue == false {
            throw ScriptError(.invalidCommand, "A script waits for its bake, so leave out 'wait'.")
        }
        let known = schema.inputSchema["properties"]?.objectValue ?? [:]
        var folders = [URL]()
        for (name, value) in given.sorted(by: { $0.key < $1.key }) {
            // Another tool may use the same word for a list of points.
            let kind = known[name]?["type"]?.stringValue, isList = kind == "array" && known[name]?["items"]?["type"]?.stringValue == "string"
            guard kind == "string" || isList else { continue }
            let texts = (isList ? value.arrayValue ?? [] : [value]).compactMap(\.stringValue).filter { !$0.isEmpty }
            guard !texts.isEmpty else { continue }
            if Self.nameSettings.contains(name) {
                guard texts.allSatisfy({ !$0.contains("/") && $0 != ".." }) else { throw ScriptError(.invalidCommand, "'\(name)' is a name, so it cannot hold '/'.") }
            } else if Self.fileSettings.contains(name) || Self.folderSettings.contains(name) {
                guard !isConfined else { throw ScriptError(.notPermitted, "A script in the sandbox cannot use files, so leave out '\(name)'.") }
                let places = try texts.map(place)
                given[name] = isList ? .array(places.map { .string($0.path) }) : .string(places[0].path)
                // A link can lead to another folder.
                folders += places.map { Self.folderSettings.contains(name) ? $0 : $0.resolvingSymlinksInPath().deletingLastPathComponent() }
            }
        }
        return (try JSONEncoder().encode(JSONValue.object(given)), folders)
    }

    private func place(_ path: String) throws -> URL {
        let path = (path as NSString).expandingTildeInPath
        if path.hasPrefix("/") { return URL(fileURLWithPath: path).standardizedFileURL }
        guard let folder else {
            throw ScriptError(.invalidCommand, "This script has no file yet, so '\(path)' has no folder to start from. Save the script, or write the full path.")
        }
        return folder.appending(path: path).standardizedFileURL
    }

    public func run(_ tool: String, settings: Data, scene: DocumentSnapshot, selection: SelectionState,
                    cancelled: () -> Bool) throws -> ScriptToolResult {
        let given = try JSONDecoder().decode(JSONValue.self, from: settings).objectValue ?? [:]
        let ended = DispatchSemaphore(value: 0)
        let box = OSAllocatedUnfairLock<(MCPToolCallResult, DocumentSnapshot, SelectionState)?>(initialState: nil)
        let work = Task.detached { [host, registry] in
            await host.start(scene, selection)
            let result = await registry.callTool(name: tool, arguments: given)
            let after = (result, await host.readSnapshot(), await host.readSelection())
            box.withLock { $0 = after }
            ended.signal()
        }
        // The script waits on a thread of its own, so Stop has to be noticed here.
        while ended.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
            guard !cancelled() else {
                work.cancel()
                throw CancellationError()
            }
        }
        guard let (result, after, chosen) = box.withLock({ $0 }) else { throw CancellationError() }
        // A tool that failed half way leaves the copy as it was.
        guard !result.isError else { throw Self.failure(result) }
        return .init(scene: after, selection: chosen, changed: after.revision != scene.revision, reply: try Self.reply(result))
    }

    // MARK: Replies

    /// The tool's own JSON as `result`, any other text as `notes`, and pictures with their kind.
    private static func reply(_ result: MCPToolCallResult) throws -> Data {
        var value = JSONValue.null, notes = [JSONValue](), pictures = [JSONValue]()
        for (index, part) in result.content.enumerated() {
            switch part {
            case .text(let text):
                if index == 0, let json = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) { value = json } else { notes.append(.string(text)) }
            case .image(let data, let kind): pictures.append(.object(["type": .string(kind), "data": .string(data)]))
            }
        }
        return try JSONEncoder().encode(JSONValue.object(["result": value, "notes": .array(notes), "pictures": .array(pictures)]))
    }

    private static func failure(_ result: MCPToolCallResult) -> ScriptError {
        guard case .text(let text)? = result.content.first else { return .init(.invalidCommand, "The tool failed.") }
        let details = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        return .init(.invalidCommand, words(details?["message"]?.stringValue ?? text, details?["suggestedAction"]?.stringValue))
    }

    private static func words(_ error: MCPToolError) -> String { words(error.message, error.suggestedAction) }
    private static func words(_ message: String, _ advice: String?) -> String { advice.map { "\(message) \($0)" } ?? message }

    // MARK: Description

    /// Every tool a script can use, for the generated client code. The checked-in copy is `Schemas/tools-v1.json`.
    public static func description() -> Data {
        let tools = schemas.map { schema in
            JSONValue.object(["name": .string(schema.name), "summary": .string(schema.description), "settings": schema.inputSchema,
                              "changes": .bool(!MCPToolGuide.onlyLooks(schema.name))])
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return ((try? encoder.encode(JSONValue.object(["permission": .string(ExtensionPermission.tools.rawValue), "tools": .array(tools)]))) ?? Data()) + Data("\n".utf8)
    }
}

/// Holds the script's copy while a tool works on it.
private actor ScriptToolHost: MCPDocumentHost {
    private var history = TransactionHistory(initialSnapshot: .makeDefault())

    func start(_ scene: DocumentSnapshot, _ selection: SelectionState) {
        history = TransactionHistory(initialSnapshot: scene, initialSelection: selection)
    }

    func readSnapshot() -> DocumentSnapshot { history.committedSnapshot }
    func readSelection() -> SelectionState { history.currentSelection }
    func readFileURL() -> URL? { nil }
    func setSelection(_ selection: SelectionState) { history.updateSelection(selection) }
    func recordSave(_ result: PackageWriteResult) {}

    func readHistorySummary() -> MCPHistorySummary {
        .init(canUndo: false, canRedo: false, undoActionName: nil, redoActionName: nil, undoCount: 0, redoCount: 0, isDirty: history.isDirty)
    }

    func applyCommand(_ command: DocumentCommand, label: String?) throws
        -> (snapshot: DocumentSnapshot, selection: SelectionState, diagnostics: [DiagnosticItem]) {
        // The copy needs no undo of its own. The project's history has the last word on size.
        switch history.commit(command: command, policy: .allowWithoutUndo) {
        case .committed(_, _, let outcome): return (outcome.snapshot, outcome.selection, outcome.diagnostics)
        case .requiresConfirmation(let warning): throw PolyCoreError.invalidOperation(warning.message)
        case .failed(let error): throw error
        }
    }

    func undo() throws -> (snapshot: DocumentSnapshot, selection: SelectionState) { throw Self.notHere }
    func redo() throws -> (snapshot: DocumentSnapshot, selection: SelectionState) { throw Self.notHere }
    func replaceDocument(snapshot: DocumentSnapshot, selection: SelectionState, fileURL: URL?) throws { throw Self.notHere }
    func readLastAction() -> (action: LastAction, canChange: Bool)? { nil }
    func changeLastAction(_ values: [(String, Double)]) throws -> LastAction { throw Self.notHere }
    func repeatLastAction() throws -> LastAction { throw Self.notHere }
    func readHistorySteps() -> (undo: [String], redo: [String]) { ([], []) }
    func goToHistory(step count: Int) throws { throw Self.notHere }

    private static let notHere = MCPToolError(code: "NOT_FOR_SCRIPTS", message: "A script works in one project and cannot replace it or step through its history.",
                                              suggestedAction: "Add to the project instead.")
}
