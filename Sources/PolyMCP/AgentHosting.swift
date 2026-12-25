import Foundation
import PolyCore

/// One tool call, as the person watching should see it.
public struct AgentCall: Sendable {
    public let tool: String
    /// False for calls that leave the project as it is. Those go on while the person has control.
    public let changesProject: Bool
    public let text: String
}

/// Where an agent stands, in answer to session_status and session_wait.
public struct AgentStatus: Sendable {
    public var mayBuild: Bool
    public var control: AgentControl
    public var project: String?
    public var personChanged: [String]

    public init(mayBuild: Bool, control: AgentControl, project: String?, personChanged: [String] = []) {
        self.mayBuild = mayBuild
        self.control = control
        self.project = project
        self.personChanged = personChanged
    }
}

/// A host where a person can watch, stop and join an agent. Without one, tools simply run.
public protocol AgentAwareHost: MCPDocumentHost {
    /// The name the agent gave when it connected.
    func identify(_ name: String) async
    /// The agent closed its connection and will not hear an answer. A call it made before may still be running.
    func leave() async
    /// The name the person sees.
    func agentName() async -> String
    /// The running call was cancelled before it changed anything.
    func didStop() async
    /// Waits while the person has control. Throws when the call may not go ahead.
    func begin(_ call: AgentCall) async throws
    /// Returns what the person changed since the agent last looked.
    func end(failed: Bool) async -> [String]
    /// Returns whether a person can see it.
    func say(_ text: String) async -> Bool
    func status() async -> AgentStatus
    /// Answers as soon as the agent may build, or after the given time.
    func waitForControl(seconds: Double) async -> AgentStatus

    /// Nil where nobody could read a script first.
    var scripts: AgentScripts? { get }
    /// Off until the person turns it on.
    func allowsScripts() async -> Bool
    /// Shows a script to the person. It runs only after they say yes.
    func runScript(_ script: AgentScript) async throws
    /// Answers when the script is over, or after the given time. Nil without a script.
    func scriptReport(within seconds: Double) async -> AgentScriptReport?
}

extension AgentSession {
    /// A name people know, from the technical one a program sends.
    public static func friendlyName(_ given: String) -> String {
        let plain = given.lowercased()
        for (part, name) in [("claude", "Claude"), ("codex", "Codex"), ("antigravity", "Antigravity"), ("cursor", "Cursor"),
                             ("gemini", "Gemini"), ("windsurf", "Windsurf"), ("copilot", "Copilot"), ("visual studio code", "VS Code"),
                             ("vscode", "VS Code"), ("zed", "Zed")] where plain.contains(part) { return name }
        let trimmed = String(given.filter { !$0.isNewline }.prefix(30)).trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "Your agent" : trimmed
    }
}

extension MCPToolRegistry {
    static let sessionSchemas: [MCPToolSchema] = [
        MCPToolSchema(
            name: "session_status",
            description: "Tells your project, whether you may build now, and what the person changed since you last looked.",
            inputSchema: MCPSchemaBuilder.object(properties: [:])
        ),
        MCPToolSchema(
            name: "session_say",
            description: "Show the person watching one short line in your own words, such as \"Next, the roof\". Use it when you start a new part.",
            inputSchema: MCPSchemaBuilder.object(properties: ["text": MCPSchemaBuilder.string("One line, at most 120 characters.")], required: ["text"])
        ),
        MCPToolSchema(
            name: "session_wait",
            description: "After PERSON_IN_CONTROL, wait until you may build again. Answers with what the person changed. If mayBuild is still false, call it again.",
            inputSchema: MCPSchemaBuilder.object(properties: ["seconds": MCPSchemaBuilder.number("Longest wait (1-50, default 45).")])
        )
    ]

    /// Runs a call for an agent: finds the tool behind tools_run, checks its settings, waits for the person and passes on their changes.
    func serve(_ name: String, _ settings: [String: JSONValue]) async -> MCPToolCallResult {
        let call: (tool: String, settings: [String: JSONValue])
        do {
            let given = try MCPToolGuide.unwrap(name, settings)
            call = (given.tool, Self.inOwnWords(given.tool, given.settings))
            guard MCPToolGuide.byName[call.tool] != nil else { throw MCPToolGuide.unknownTool(call.tool) }
            try Self.checkSettings(of: call.tool, in: call.settings)
        } catch { return Self.refusal(error) }
        guard call.tool != "tools_find", !["session_", "script_"].contains(where: call.tool.hasPrefix) else {
            return await callTool(name: call.tool, arguments: call.settings)
        }
        let changes = !MCPToolGuide.onlyLooks(call.tool, call.settings)
        guard let host = host as? any AgentAwareHost else {
            guard changes else { return await callTool(name: call.tool, arguments: call.settings) }
            return await once(call.tool, call.settings, from: "") { $0 }
        }
        do {
            try await host.begin(AgentCall(tool: call.tool, changesProject: changes,
                                           text: MCPToolGuide.doing(call.tool, call.settings)))
        } catch { return Self.refusal(error) }
        let finish: @Sendable (MCPToolCallResult) async -> MCPToolCallResult = { result in
            if ServedCall.current?.isStopped == true { await host.didStop() }
            let news = await host.end(failed: result.isError)
            guard !news.isEmpty else { return result }
            let note = "The person changed the project since you last looked: \(news.joined(separator: ". ")). Keep their changes unless they ask otherwise."
            return MCPToolCallResult(content: result.content + [.text(note)], isError: result.isError)
        }
        guard changes else { return await finish(await callTool(name: call.tool, arguments: call.settings)) }
        return await once(call.tool, call.settings, from: await host.agentName(), finish)
    }

    /// Makes a change, or hands on the answer when the same agent asked for the same thing before and never heard that it was done.
    private func once(_ tool: String, _ settings: [String: JSONValue], from agent: String,
                      _ finish: @Sendable (MCPToolCallResult) async -> MCPToolCallResult) async -> MCPToolCallResult {
        guard let served = ServedCall.current else { return await finish(await callTool(name: tool, arguments: settings)) }
        let request = tool + JSONValue.object(settings).toCompactJSONString(), host = host
        if let known = await kept.answer(to: request, from: agent, for: served, scene: { await host.sceneMark() }) { return await finish(known) }
        let before = await host.sceneMark()
        let work = kept.begin(request, from: agent, by: served, in: before?.project)
        let result = await finish(await callTool(name: tool, arguments: settings))
        if served.hasApplied, let after = await host.sceneMark(), after != before { work.ended(result, scene: after) }
        return result
    }

    private static func refusal(_ error: any Error) -> MCPToolCallResult {
        guard let known = error as? MCPToolError else { return .error(code: "TOOL_ERROR", message: error.localizedDescription) }
        return .error(code: known.code, message: known.message, suggestedAction: known.suggestedAction, diagnostics: known.diagnostics)
    }

    func handleSession(_ tool: String, _ settings: [String: JSONValue]) async throws -> MCPToolCallResult {
        let live = host as? any AgentAwareHost
        switch tool {
        case "session_say":
            let text = try requireString("text", in: settings).split(whereSeparator: \.isNewline).joined(separator: " ")
            let shown = await live?.say(String(text.prefix(120))) ?? false
            guard live != nil, !shown else { return .json(.object(["shown": .bool(shown)])) }
            return .json(.object(["shown": .bool(false), "note": .string("No project of yours is open in MacPoly, so nobody saw it. scene_new or scene_open shows one.")]))
        case "session_wait":
            let seconds = min(50, max(1, settings["seconds"]?.doubleValue ?? 45))
            if let live { return Self.describe(await live.waitForControl(seconds: seconds)) }
        default:
            if let live { return Self.describe(await live.status()) }
        }
        // No window, so nobody to share the project with.
        let scene = await host.readSnapshot()
        return .json(.object(["mayBuild": .bool(true), "project": .string(scene.name), "watched": .bool(false)]))
    }

    private static func describe(_ status: AgentStatus) -> MCPToolCallResult {
        let control = if status.project == nil { "The person closed your project." } else { switch status.control {
        case .watching: "You are building and the person is watching."
        case .together: "You and the person are both building."
        case .paused: "The person paused you."
        case .yours: "The person is editing by hand."
        } }
        var reply: [String: JSONValue] = [
            "mayBuild": .bool(status.mayBuild), "watched": .bool(true),
            "project": status.project.map { .string($0) } ?? .null,
            "control": .string(control)
        ]
        if !status.personChanged.isEmpty { reply["personChanged"] = .array(status.personChanged.map { .string($0) }) }
        if status.project == nil {
            reply["next"] = .string("Ask the person what they want next. scene_new starts a project and scene_open opens a saved one, also one that is open in MacPoly already.")
        } else if !status.mayBuild { reply["next"] = .string("Call session_wait again, or stop and tell the person you are ready to go on.") }
        return .json(.object(reply))
    }
}
