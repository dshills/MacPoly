import Foundation
import PolyCore

public struct ScriptError: LocalizedError, Sendable, Equatable {
    public enum Code: String, CaseIterable, Sendable {
        case invalidRequest = "invalid_request"
        case unsupportedProtocol = "unsupported_protocol"
        case unknownCommand = "unknown_command"
        case invalidCommand = "invalid_command"
        case notPermitted = "not_permitted"
        case limitExceeded = "limit_exceeded"
        case projectChanged = "project_changed"
        case cancelled
    }
    public let code: Code
    public let message: String
    /// Position of the refused command in its batch.
    public var command: Int?

    public init(_ code: Code, _ message: String, command: Int? = nil) {
        self.code = code
        self.message = message
        self.command = command
    }

    public var errorDescription: String? { message }
}

/// What a finished script asks the project to do. Apply it once.
public struct ScriptOutcome: Sendable {
    public let documentID: DocumentID
    public let revision: UInt64
    public let label: String
    /// Nil when the script changed nothing but the selection, or when `scene` holds its work.
    public let command: DocumentCommand?
    /// The finished scene of a script that used tools. Their edits cannot be
    /// repeated, because a copy of an object, for example, gets a new ID each time.
    public var scene: DocumentSnapshot?
    public let selection: SelectionState

    public var changesProject: Bool { command != nil || scene != nil }

    /// Makes the changes in a history of their own, as one undo step. Nil when only the selection changed.
    public func apply(to history: TransactionHistory) -> HistoryCommitResult? {
        if let scene { return history.adopt(scene, selection: selection, from: revision, label: label) }
        return command.map { history.commit(command: $0) }
    }
}

/// One run of a script against one project. Every command works on a staged
/// copy. The project itself is never touched from here.
///
/// Messages are JSON-RPC 2.0, one object per line. The type does no input or
/// output, so any transport can drive it.
public struct ScriptSession {
    public static let maxCommands = 100_000
    /// These calls use saved jobs and a queue outside the undoable script transaction.
    public static let distributedRenderTools: Set<String> = ["render_workers", "render_dispatch", "render_jobs"]
    static let maxDepth = 12

    /// Asks the owner of the project. Returns false to refuse.
    public typealias Approval = (ScriptRequest) -> Bool

    private enum State { case waiting, open, ready, closed }

    private let original: DocumentSnapshot
    private let originalSelection: SelectionState
    private let token: String
    private let services: AutomationServices
    private let tools: (any ScriptTools)?
    /// Folders that tools may use in this run.
    private var folders = [URL]()
    private var usedTools = false
    /// What the script's text says it needs. A script without a list of its own asks for this.
    private let needs: ScriptNeeds?
    private var state = State.waiting
    private var granted = Set<ExtensionPermission>()
    private var scene: DocumentSnapshot
    private var selection: SelectionState
    private var progress = AutomationProgress()
    private var edits = [DocumentCommand]()
    /// False while the script has only read or selected.
    private var hasEdits = false
    private var commandCount = 0
    private var label: String

    public init(snapshot: DocumentSnapshot, selection: SelectionState, label: String, token: String,
                services: AutomationServices = .init(), tools: (any ScriptTools)? = nil, needs: ScriptNeeds? = nil) {
        self.tools = tools
        self.needs = needs
        original = snapshot
        originalSelection = selection
        scene = snapshot
        self.selection = selection
        self.label = (try? AutomationRegistry.name(label)) ?? "Script"
        self.token = token
        self.services = services
    }

    /// The script's own copy, as it is now.
    public var current: (scene: DocumentSnapshot, selection: SelectionState) { (scene, selection) }
    /// Goes up with every change to the copy.
    public private(set) var changeCount = 0

    /// True once nothing more will be accepted.
    public var isClosed: Bool { state == .closed || state == .ready }

    // MARK: Messages

    /// Answers one line. Every message gets a reply.
    public mutating func reply(to line: Data, approve: Approval, cancelled: () -> Bool = { false }) -> Data? {
        var id: Any = NSNull()
        let answer: [String: Any]
        do {
            guard line.count <= AutomationRegistry.maxBytes else {
                throw ScriptError(.limitExceeded, "A message can hold at most \(AutomationRegistry.maxBytes >> 20) MiB. Send smaller batches.")
            }
            try Self.requireShallow(line)
            guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  message["jsonrpc"] as? String == "2.0", let method = message["method"] as? String else {
                throw ScriptError(.invalidRequest, "Send one JSON-RPC 2.0 request on each line.")
            }
            // Without an ID a refused edit would go unnoticed.
            guard let requestID = message["id"], requestID is String || requestID is NSNumber else {
                throw ScriptError(.invalidRequest, "Every message needs an 'id', which is text or a number.")
            }
            id = requestID
            let params = message["params"] ?? [String: Any]()
            guard let params = params as? [String: Any] else { throw ScriptError(.invalidRequest, "'params' must be an object.") }
            if cancelled() { throw ScriptError(.cancelled, "The script was stopped.") }
            answer = ["result": try perform(method, params, approve: approve, cancelled: cancelled)]
        } catch {
            let failure = Self.failure(error)
            var data: [String: Any] = ["code": failure.code.rawValue]
            data["command"] = failure.command
            answer = ["error": ["code": -32000, "message": failure.message, "data": data] as [String: Any]]
        }
        let reply = answer.merging(["jsonrpc": "2.0", "id": id]) { first, _ in first }
        // Results come from the registry's own valid JSON.
        return try? JSONSerialization.data(withJSONObject: reply, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private mutating func perform(_ method: String, _ params: [String: Any], approve: Approval,
                                  cancelled: () -> Bool) throws -> [String: Any] {
        func known(_ keys: Set<String>) throws {
            if let extra = Set(params.keys).subtracting(keys).min() {
                throw ScriptError(.invalidRequest, "\(method): unknown field '\(extra.prefix(64))'.")
            }
        }
        switch method {
        case "session.open":
            try known(["token", "protocol", "permissions", "client"])
            return try open(params, approve: approve)
        case "session.run":
            try requireOpen(method)
            try known(["commands"])
            return try run(params["commands"], cancelled: cancelled)
        case "session.tool":
            try requireOpen(method)
            try known(["tool", "settings"])
            return try runTool(params, approve: approve, cancelled: cancelled)
        case "session.finish":
            try requireOpen(method)
            try known(["label"])
            if let text = params["label"] {
                do { label = try AutomationRegistry.name(text as? String) }
                catch { throw ScriptError(.invalidRequest, "'label' must be 1 to 256 bytes of text on one line.") }
            }
            state = .ready
            return ["label": label, "undoSteps": hasEdits ? 1 : 0]
        case "session.discard":
            try requireOpen(method)
            state = .closed
            edits = []
            return [:]
        default:
            throw ScriptError(.invalidRequest, "Unknown method '\(method.prefix(64))'. Use session.open, session.run, session.tool, session.finish or session.discard.")
        }
    }

    private func requireOpen(_ method: String) throws {
        switch state {
        case .open: return
        case .waiting: throw ScriptError(.invalidRequest, "Send session.open before \(method).")
        case .ready, .closed: throw ScriptError(.invalidRequest, "This session has ended.")
        }
    }

    private mutating func open(_ params: [String: Any], approve: Approval) throws -> [String: Any] {
        guard state == .waiting else { throw ScriptError(.invalidRequest, "This session is already open.") }
        // One wrong try ends the session, so a token cannot be guessed.
        state = .closed
        guard params["token"] as? String == token else { throw ScriptError(.notPermitted, "The token does not match this run.") }
        guard params["protocol"] as? Int == ScriptingAPI.protocolVersion else {
            throw ScriptError(.unsupportedProtocol, "This version of MacPoly speaks protocol \(ScriptingAPI.protocolVersion).")
        }
        let names = params["permissions"] ?? (needs?.permissions ?? []).map(\.rawValue)
        guard let names = names as? [String], names.count == Set(names).count else {
            throw ScriptError(.invalidRequest, "'permissions' must be a list of different names.")
        }
        let wanted = try names.map { name in
            guard let permission = ExtensionPermission(rawValue: name), ScriptingAPI.permissions.contains(permission) else {
                throw ScriptError(.notPermitted, "Scripts cannot have the permission '\(name.prefix(64))'.")
            }
            return permission
        }
        guard wanted.isEmpty || approve(.permissions(wanted)) else {
            let more = needs.map { needs in wanted.filter { !needs.permissions.contains($0) } } ?? []
            throw ScriptError(.notPermitted, "This script was not allowed to use: \(names.joined(separator: ", "))."
                + (more.isEmpty ? "" : " Its text does not show that it asks for \(more.map(\.rawValue).joined(separator: ", ")). Write what it needs as a plain list."))
        }
        granted = Set(wanted)
        state = .open
        let commands = ScriptingAPI.commands.filter { $0.permission.map(granted.contains) ?? true }.map(\.name)
        return ["protocol": ScriptingAPI.protocolVersion, "version": PolyCoreModule.version, "permissions": names,
                "commands": commands, "limits": ScriptingAPI.limits,
                "project": ["id": original.documentID.uuidString, "revision": original.revision] as [String: Any]]
    }

    /// Names everything else the script will surely miss, so that one correction is enough and no list grows by a guess.
    private func alsoMissing(_ error: ScriptError) -> ScriptError {
        let others = (needs?.surelyUsed ?? []).filter { !granted.contains($0.permission) && !error.message.contains($0.permission.rawValue + ".") }
        guard error.code == .notPermitted, !others.isEmpty else { return error }
        return ScriptError(.notPermitted, error.message + " It also needs " + others.map { "\($0.permission.rawValue) (line \($0.line))" }.joined(separator: ", ") + ".", command: error.command)
    }

    private mutating func run(_ value: Any?, cancelled: () -> Bool) throws -> [String: Any] {
        guard let commands = value as? [[String: Any]], (1...AutomationRegistry.maxCommands).contains(commands.count) else {
            throw ScriptError(.invalidRequest, "'commands' must hold 1 to \(AutomationRegistry.maxCommands) commands.")
        }
        guard commandCount + commands.count <= Self.maxCommands else {
            throw ScriptError(.limitExceeded, "A script can run at most \(Self.maxCommands) commands.")
        }
        do { try ScriptingAPI.requireAllowed(commands.map { $0["op"] as? String ?? "" }, granted: granted) } catch let error as ScriptError { throw alsoMissing(error) }
        // The next state is kept only if the whole batch is accepted.
        var next = progress
        let batch = try JSONSerialization.data(withJSONObject: ["version": AutomationRegistry.version, "commands": commands] as [String: Any])
        let plan: AutomationPlan, staged: DocumentSnapshot
        do {
            (plan, staged) = try AutomationRegistry.preview(batch, snapshot: scene, selection: selection, services: services,
                                                            progress: &next, cancelled: cancelled)
        } catch {
            var failure = Self.failure(error)
            failure.command = next.index
            throw failure
        }
        guard let reply = try JSONSerialization.jsonObject(with: plan.reply) as? [String: Any] else {
            throw ScriptError(.invalidCommand, "The batch gave no result.")
        }
        // A new selection has no edit of its own, but later edits must see it.
        if next.edits.isEmpty, plan.selection != selection {
            edits.append(.selectObjects(ids: plan.selection.selectedObjectIDs))
        }
        if !next.edits.isEmpty || plan.selection != selection { changeCount += 1 }
        hasEdits = hasEdits || !next.edits.isEmpty
        edits += next.edits
        next.edits = []
        progress = next
        commandCount += commands.count
        scene = staged
        selection = plan.selection
        return ["results": reply["results"] ?? [Any](), "events": reply["events"] ?? [Any](),
                "selection": selection.selectedObjectIDs.map(\.uuidString)]
    }

    // MARK: Tools

    private mutating func runTool(_ params: [String: Any], approve: Approval, cancelled: () -> Bool) throws -> [String: Any] {
        guard let name = params["tool"] as? String, let settings = (params["settings"] ?? [String: Any]()) as? [String: Any] else {
            throw ScriptError(.invalidRequest, "session.tool needs the name of a tool in 'tool' and an object in 'settings'.")
        }
        guard granted.contains(.tools) else {
            throw alsoMissing(ScriptError(.notPermitted, "\(name.prefix(64)) needs the permission \(ExtensionPermission.tools.rawValue). Add it to the permissions the script asks for."))
        }
        guard let tools else { throw ScriptError(.unknownCommand, "MacPoly's tools are not available here.") }
        guard commandCount < Self.maxCommands else {
            throw ScriptError(.limitExceeded, "A script can run at most \(Self.maxCommands) commands.")
        }
        if hasEdits && Self.distributedRenderTools.contains(name) {
            throw ScriptError(.notPermitted, "Finish the edits and start a clean script session before using distributed rendering.")
        }
        let ready = try tools.prepare(name, settings: JSONSerialization.data(withJSONObject: settings))
        for folder in ready.folders where !folders.contains(where: { Self.holds($0, folder) }) {
            guard approve(.folder(folder)) else {
                throw ScriptError(.notPermitted, "This script was not allowed to use files in \(folder.path).")
            }
            folders.append(folder)
        }
        commandCount += 1
        let done = try tools.run(name, settings: ready.settings, scene: scene, selection: selection, cancelled: cancelled)
        guard var reply = try JSONSerialization.jsonObject(with: done.reply) as? [String: Any] else {
            throw ScriptError(.invalidCommand, "\(name) gave no result.")
        }
        if done.changed {
            scene = done.scene
            usedTools = true
            hasEdits = true
            // "result" may no longer mean the same parts.
            progress.authored = .init()
            changeCount += 1
        } else if done.selection != selection {
            edits.append(.selectObjects(ids: done.selection.selectedObjectIDs))
        }
        selection = done.selection
        reply["selection"] = selection.selectedObjectIDs.map(\.uuidString)
        return reply
    }

    /// Whether `place` is this folder or inside it.
    public static func holds(_ folder: URL, _ place: URL) -> Bool {
        let outer = folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        return place.standardizedFileURL.resolvingSymlinksInPath().pathComponents.starts(with: outer)
    }

    // MARK: Outcome

    /// Call after the script has ended without an error. Nil when it never
    /// called session.finish, and then nothing changes.
    public mutating func outcome() -> ScriptOutcome? {
        guard state == .ready else { return nil }
        state = .closed
        if usedTools {
            return .init(documentID: original.documentID, revision: original.revision, label: label, command: nil, scene: scene, selection: selection)
        }
        let command: DocumentCommand? = hasEdits
            ? .batch(commands: [.requireRevision(documentID: original.documentID, revision: original.revision)] + edits, label: label)
            : nil
        return .init(documentID: original.documentID, revision: original.revision, label: label, command: command, selection: selection)
    }

    // MARK: Helpers

    static func failure(_ error: any Error) -> ScriptError {
        switch error {
        case let error as ScriptError: error
        case is CancellationError: .init(.cancelled, "The script was stopped.")
        case let error as AutomationError:
            .init([.unknown: .unknownCommand, .limit: .limitExceeded][error.code] ?? .invalidCommand, error.message)
        default: .init(.invalidCommand, error.localizedDescription)
        }
    }

    /// JSONSerialization recurses, so nesting is bounded before parsing.
    static func requireShallow(_ data: Data) throws {
        var quoted = false, escaped = false, depth = 0, deepest = 0
        for byte in data {
            if escaped { escaped = false; continue }
            if quoted, byte == 92 { escaped = true; continue }
            if byte == 34 { quoted.toggle(); continue }
            guard !quoted else { continue }
            if byte == 91 || byte == 123 { depth += 1; deepest = max(deepest, depth) }
            if byte == 93 || byte == 125 { depth -= 1 }
        }
        guard deepest <= maxDepth else { throw ScriptError(.invalidRequest, "The message is nested too deeply.") }
    }
}

/// A long session beside a person, such as an agent's. Each batch is planned
/// against the project as it is now and becomes its own undo step, so changes
/// show as they happen. The caller applies the steps and owns who may act when.
public struct LiveSession: Sendable {
    public struct Step: Sendable {
        /// Nil when the batch only read. Apply it, then call `applied`.
        public let outcome: ScriptOutcome?
        /// JSON with `results`, `events` and `selection`.
        public let reply: Data
    }

    public let permissions: Set<ExtensionPermission>
    private var progress = AutomationProgress()
    private var revision: UInt64?

    public init(permissions: Set<ExtensionPermission>) { self.permissions = permissions }

    /// `commands` is a JSON array of 1 to 512 commands. A refused batch changes
    /// nothing and throws a `ScriptError`.
    public mutating func plan(_ commands: Data, label: String, snapshot: DocumentSnapshot, selection: SelectionState,
                              services: AutomationServices = .init(), cancelled: () -> Bool = { false }) throws -> Step {
        guard commands.count <= AutomationRegistry.maxBytes else { throw ScriptError(.limitExceeded, "Send smaller batches.") }
        do { try ScriptSession.requireShallow(commands) } catch { throw ScriptSession.failure(error) }
        guard let list = try? JSONSerialization.jsonObject(with: commands) as? [[String: Any]],
              (1...AutomationRegistry.maxCommands).contains(list.count) else {
            throw ScriptError(.invalidRequest, "Send a list of 1 to \(AutomationRegistry.maxCommands) commands.")
        }
        try ScriptingAPI.requireAllowed(list.map { $0["op"] as? String ?? "" }, granted: permissions)
        // A person may have edited the mesh, so "result" no longer means the same parts.
        if snapshot.revision != revision { progress.authored = .init() }
        var next = progress
        next.editBytes = 0
        do {
            let request = try JSONSerialization.data(withJSONObject: ["version": AutomationRegistry.version, "label": label,
                                                                      "commands": list] as [String: Any])
            let plan = try AutomationRegistry.preview(request, snapshot: snapshot, selection: selection, services: services,
                                                      progress: &next, cancelled: cancelled).plan
            let full = try JSONSerialization.jsonObject(with: plan.reply) as? [String: Any] ?? [:]
            let reply = try JSONSerialization.data(withJSONObject: full.filter { ["results", "events", "selection"].contains($0.key) },
                                                   options: [.sortedKeys, .withoutEscapingSlashes])
            next.edits = []
            progress = next
            let idle = plan.command == nil && plan.selection == selection
            return .init(outcome: idle ? nil : .init(documentID: plan.documentID, revision: plan.revision, label: label,
                                                     command: plan.command, selection: plan.selection), reply: reply)
        } catch {
            var failure = ScriptSession.failure(error)
            failure.command = next.index
            throw failure
        }
    }

    /// Call with the project's new revision once a step is applied.
    public mutating func applied(revision: UInt64) { self.revision = revision }
}
