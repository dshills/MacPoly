import Foundation
import os
import PolyCore
import PolyAutomation
import PolyEvaluation
import PolyStorage

/// Runs the tools that agents use for one script, on the script's own copy of the project.
public final class MCPScriptTools: ScriptTools {
    /// They belong to an agent's session, or open, save or step through projects.
    static let leftOut: Set<String> = [
        "session_status", "session_say", "session_wait", "tools_find", "tools_run", "build_steps", "build_commands", "automation_run",
        "script_run", "script_wait", "script_guide",
        // Character Studio reviews belong to one MCP connection and its live undo history.
        "character_studio_review_bake", "character_studio_review_add", "character_studio_review", "character_studio_apply",
        "scene_new", "scene_open", "scene_save", "scene_undo", "scene_redo", "scene_history", "history_go", "action_adjust"
    ]
    static let schemas = MCPToolRegistry.allSchemas.filter { !leftOut.contains($0.name) } + MCPToolRegistry.studioCopySchemas
    private static let byName = Dictionary(schemas.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })

    /// Settings that name a file, and settings that name a folder.
    static let fileSettings: Set<String> = ["path", "paths", "destination", "outputPath", "inputPath", "stampPath", "profilePath", "picturePath"]
    static let folderSettings: Set<String> = ["outputDirectory", "aovDir", "root", "library", "libraryRoot"]
    /// Settings that become part of a file name.
    static let nameSettings: Set<String> = ["baseName", "bundleName", "assetName", "usdzFilename", "version", "filename"]

    static func isScriptHost(_ host: any MCPDocumentHost) -> Bool { host is ScriptToolHost }

    private let host = ScriptToolHost()
    private let registry: MCPToolRegistry
    private let folder: URL?
    private let isConfined: Bool
    private let preview: Bool

    /// `folder` is where short paths start, usually beside the script. Nil for a script without a file.
    /// A confined script gets no tool that touches files.
    public init(folder: URL?, isConfined: Bool = false, preview: Bool = false) {
        self.preview = preview
        self.folder = folder
        self.isConfined = isConfined
        registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
    }

    private func checkRenderAccess(_ tool: String, _ settings: [String: JSONValue]) throws {
        guard ScriptSession.distributedRenderTools.contains(tool) else { return }
        guard !preview, !isConfined else {
            throw ScriptError(.notPermitted, "Distributed rendering requires a regular script run outside the sandbox.")
        }
        if tool == "render_dispatch" || (tool == "render_jobs" && settings["action"]?.stringValue != "list") {
            guard let path = settings["path"]?.stringValue, !path.isEmpty else {
                throw ScriptError(.notPermitted, "Provide the path to job.json so MacPoly can check folder access.")
            }
        }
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
        given = MCPToolRegistry.inOwnWords(tool, given)
        do { try MCPToolRegistry.checkSettings(of: tool, in: given) } catch let error as MCPToolError { throw ScriptError(.invalidCommand, Self.words(error)) }
        try checkRenderAccess(tool, given)
        if preview, tool == "convert_blend" || (tool.hasPrefix("export_") && given["outputPath"] != nil) {
            throw ScriptError(.notPermitted, "A preview cannot export files. Run with --output to write a copy.")
        }
        // The script's copy of the project is gone when it ends, and a bake in the background with it.
        if tool == "volume_bake", given["wait"]?.boolValue == false {
            throw ScriptError(.invalidCommand, "A script waits for its bake, so leave out 'wait'.")
        }
        try Self.refuseUnlistedPlaces(in: given, of: schema)
        let known = schema.inputSchema["properties"]?.objectValue ?? [:]
        var folders = [URL]()
        for (name, value) in given.sorted(by: { $0.key < $1.key }) {
            // Another tool may use the same word for a list of points.
            guard known[name].map(Self.holdsText) == true else { continue }
            // Go by what was given: a tool may take one text where it describes a list.
            let isList = value.arrayValue != nil
            let texts = (value.arrayValue ?? [value]).compactMap(\.stringValue).filter { !$0.isEmpty }
            guard !texts.isEmpty else { continue }
            if Self.nameSettings.contains(name) {
                guard texts.allSatisfy({ !$0.contains("/") && $0 != ".." }) else { throw ScriptError(.invalidCommand, "'\(name)' is a name, so it cannot hold '/'.") }
            } else if Self.fileSettings.contains(name) || Self.folderSettings.contains(name) {
                guard !isConfined else { throw ScriptError(.notPermitted, "A script in the sandbox cannot use files, so leave out '\(name)'.") }
                let places = try texts.map { text in
                    let url = try place(text)
                    return tool == "convert_blend" && name == "destination" ? MCPToolRegistry.blendDestination(url) : url
                }
                given[name] = isList ? .array(places.map { .string($0.path) }) : .string(places[0].path)
                // A link can lead to another folder.
                folders += places.map { Self.folderSettings.contains(name) ? $0 : $0.resolvingSymlinksInPath().deletingLastPathComponent() }
            }
        }
        return (try JSONEncoder().encode(JSONValue.object(given)), folders)
    }

    // MARK: Places

    /// These speak of files but hold a name or a word.
    private static let harmless: Set<String> = ["asset_library.catalog", "image_add.name"]
    private static let placeWords: Set<String> = ["path", "paths", "file", "files", "filename", "dir", "directory", "folder", "folders", "url", "urls"]
    private static let placeText = #"\bfiles?\b|\bfile ?names?\b|\bfolders?\b|\bdirector(y|ies)\b|\bon disk\b|\bpath to\b|\burls?\b|\.(png|jpe?g|heic|tiff?|exr|hdr|ies|obj|stl|ply|usd[acz]?|glb|gltf|fbx|abc|vdb|json|csv|mp4|mov|wav|html)\b"#

    /// The type of a setting. One that also takes null is still a text.
    static func kind(_ setting: JSONValue) -> String? {
        setting["type"]?.stringValue ?? setting["type"]?.arrayValue?.compactMap(\.stringValue).first { $0 != "null" }
    }

    /// Whether a setting can hold a text or a list of texts, in any of the ways a schema can say so.
    static func holdsText(_ setting: JSONValue) -> Bool {
        let choices = (setting["anyOf"]?.arrayValue ?? []) + (setting["oneOf"]?.arrayValue ?? [])
        return kind(setting) == "string" || kind(setting) == "array" && setting["items"].flatMap(kind) == "string" || choices.contains(where: holdsText)
    }

    /// Settings that look like a file or folder but are in none of the lists above, and those inside another setting, which nothing here checks.
    static func unlistedPlaces(of schema: MCPToolSchema) -> (settings: Set<String>, inside: Set<String>) {
        let listed = fileSettings.union(folderSettings).union(nameSettings)
        func isPlace(_ name: String, _ setting: JSONValue) -> Bool {
            guard holdsText(setting), setting["enum"] == nil, !harmless.contains("\(schema.name).\(name)") else { return false }
            let last = name.replacing(#/([a-z0-9])([A-Z])/#) { "\($0.1) \($0.2)" }.lowercased().split { !$0.isLetter }.last.map(String.init) ?? ""
            return placeWords.contains(last) || (setting["description"]?.stringValue ?? "").range(of: placeText, options: [.regularExpression, .caseInsensitive]) != nil
        }
        func properties(_ setting: JSONValue) -> [String: JSONValue] { setting["properties"]?.objectValue ?? [:] }
        var settings = Set<String>(), inside = Set<String>()
        func look(into setting: JSONValue) {
            for (name, value) in properties(setting) {
                if listed.contains(name) && holdsText(value) || isPlace(name, value) { inside.insert(name) }
                look(into: value)
            }
            for part in [setting["items"]].compactMap({ $0 }) + (setting["anyOf"]?.arrayValue ?? []) + (setting["oneOf"]?.arrayValue ?? []) { look(into: part) }
        }
        for (name, value) in properties(schema.inputSchema) {
            if !listed.contains(name), isPlace(name, value) { settings.insert(name) }
            look(into: value)
        }
        return (settings, inside)
    }

    private static let unlisted = Dictionary(schemas.map { ($0.name, unlistedPlaces(of: $0)) }, uniquingKeysWith: { first, _ in first })

    /// Nobody has decided yet what a script may do with these, so it may do nothing.
    static func refuseUnlistedPlaces(in given: [String: JSONValue], of schema: MCPToolSchema) throws {
        let places = unlisted[schema.name] ?? unlistedPlaces(of: schema)
        guard !places.settings.isEmpty || !places.inside.isEmpty else { return }
        func holds(_ value: JSONValue) -> String? {
            if let object = value.objectValue {
                return object.sorted { $0.key < $1.key }.lazy.compactMap { places.inside.contains($0.key) && !$0.value.isNull ? $0.key : holds($0.value) }.first
            }
            return value.arrayValue?.lazy.compactMap(holds).first
        }
        for (name, value) in given.sorted(by: { $0.key < $1.key }) where !value.isNull {
            guard let place = places.settings.contains(name) ? name : holds(value) else { continue }
            throw ScriptError(.notPermitted, "'\(place)' of \(schema.name) may name a file, and scripts cannot use it yet. Leave it out.")
        }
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
        try checkRenderAccess(tool, given)
        let ended = DispatchSemaphore(value: 0)
        let box = OSAllocatedUnfairLock<(MCPToolCallResult, DocumentSnapshot, SelectionState)?>(initialState: nil)
        let work = Task.detached { [host, registry] in
            await host.start(scene, selection)
            let result: MCPToolCallResult
            if MCPToolRegistry.studioCopySchemas.contains(where: { $0.name == tool }) {
                result = await registry.runStudioCopyTool(tool, arguments: given)
            } else {
                result = await registry.callTool(name: tool, arguments: given)
            }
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
        switch history.commit(command: HairMotion.settling(command, in: history.committedSnapshot), policy: .allowWithoutUndo) {
        case .committed(_, _, let outcome): return (outcome.snapshot, outcome.selection, outcome.diagnostics)
        case .requiresConfirmation(let warning): throw PolyCoreError.invalidOperation(warning.message)
        case .failed(let error): throw error
        }
    }

    func undo() throws -> (snapshot: DocumentSnapshot, selection: SelectionState) { throw Self.notHere }
    func redo() throws -> (snapshot: DocumentSnapshot, selection: SelectionState) { throw Self.notHere }
    func replaceDocument(snapshot: DocumentSnapshot, selection: SelectionState, fileURL: URL?) throws { throw Self.notHere }

    private static let notHere = MCPToolError(code: "NOT_FOR_SCRIPTS", message: "A script works in one project and cannot replace it or step through its history.",
                                              suggestedAction: "Add to the project instead.")
}
