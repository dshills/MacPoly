import Darwin
import Foundation
import PolyCore
import PolyStorage

// MARK: - MacPoly Native MCP JSON-RPC 2.0 Server

public final class MacPolyMCPServer: Sendable {
    private let host: any MCPDocumentHost
    private let renderEngine: MCPRenderEngine
    private let toolRegistry: MCPToolRegistry
    private let resourcePromptRegistry: MCPResourcePromptRegistry

    /// Lists every tool instead of the everyday ones. Each tool can be called either way.
    private let listsAllTools: Bool
    private let calls = ServedCalls()

    /// Servers that share `kept` know an agent again after its program or connection started anew.
    public init(host: any MCPDocumentHost, listsAllTools: Bool = false, kept: KeptWork = KeptWork()) {
        self.host = host
        self.listsAllTools = listsAllTools
        self.renderEngine = MCPRenderEngine()
        self.toolRegistry = MCPToolRegistry(host: host, renderEngine: renderEngine, kept: kept)
        self.resourcePromptRegistry = MCPResourcePromptRegistry(host: host, tools: toolRegistry)
    }

    public convenience init(initialFileURL: URL? = nil, listsAllTools: Bool = false) {
        if let url = initialFileURL, FileManager.default.fileExists(atPath: url.path) {
            do {
                let loaded = try PackageReader().read(at: url)
                let host = InMemoryMCPDocumentHost(initialSnapshot: loaded.snapshot.carryingFigures(), fileURL: url)
                self.init(host: host, listsAllTools: listsAllTools)
                return
            } catch {
                Self.logStderr("Warning: Failed to open initial file '\(url.path)': \(error.localizedDescription). Starting with an unsaved default scene.")
                // Keep the unreadable file's URL out of the host so a plain save cannot replace it.
                self.init(host: InMemoryMCPDocumentHost(), listsAllTools: listsAllTools)
                return
            }
        }
        let host = InMemoryMCPDocumentHost(initialSnapshot: DocumentSnapshot.makeDefault().asNewScene(), fileURL: initialFileURL)
        self.init(host: host, listsAllTools: listsAllTools)
    }

    /// The helper sends this when the agent closes its input.
    static let leaving = "notifications/macpoly/leaving"
    static let cancelled = "notifications/cancelled"
    /// The answer to a call could not be delivered.
    static let unheard = "notifications/macpoly/unheard"

    static func unheardNotice(for request: String) -> String? {
        guard let id = (try? JSONDecoder().decode(JSONValue.self, from: Data(request.utf8)))?["id"] else { return nil }
        return JSONValue.object(["jsonrpc": .string("2.0"), "method": .string(unheard), "params": .object(["requestId": id])]).toCompactJSONString()
    }

    /// A message that expects no answer.
    public static func isNotice(_ message: String) -> Bool {
        guard message.contains("notifications"), let parsed = try? JSONDecoder().decode(JSONValue.self, from: Data(message.utf8)) else { return false }
        return parsed["method"] != nil && parsed["id"] == nil
    }

    /// The call that a cancel notice is about, or nil for any other message.
    static func cancelledID(in message: String) -> JSONValue? {
        guard message.contains("cancelled"), let notice = try? JSONDecoder().decode(JSONValue.self, from: Data(message.utf8)),
              notice["id"] == nil, notice["method"]?.stringValue == cancelled else { return nil }
        return notice["params"]?["requestId"]
    }

    /// Programs send the same notice for a cancel and for a timeout. Only the words tell them apart.
    /// Work that merely took too long goes on, so that a repeat finds it done.
    static func isTimeout(_ reason: String?) -> Bool {
        guard let reason = reason?.lowercased() else { return false }
        return ["timed out", "timeout", "time out", "-32001", "deadline"].contains { reason.contains($0) }
    }

    private func giveUp(_ params: JSONValue?, stops: Bool) {
        let id: JSONRPCID
        switch params?["requestId"] {
        case .int(let number): id = .int(number)
        case .string(let text): id = .string(text)
        default: return
        }
        calls.giveUp(id, stops: stops && !Self.isTimeout(params?["reason"]?.stringValue))
    }

    /// The program that sent the calls has ended.
    public func callerIsGone() { calls.giveUpAll() }

    // MARK: - JSON-RPC 2.0 Message Handling

    public func handleJSONRPCMessage(_ rawJSON: String) async -> String? {
        let trimmed = rawJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        guard let rawData = trimmed.data(using: .utf8) else {
            return encodeResponse(JSONRPCResponse(
                id: .null,
                error: JSONRPCErrorObject(code: JSONRPCErrorCode.parseError, message: "Parse error: invalid UTF-8 input.")
            ))
        }

        let parsedValue: JSONValue
        do {
            parsedValue = try JSONDecoder().decode(JSONValue.self, from: rawData)
        } catch {
            return encodeResponse(JSONRPCResponse(
                id: .null,
                error: JSONRPCErrorObject(code: JSONRPCErrorCode.parseError, message: "Parse error: \(error.localizedDescription)")
            ))
        }

        guard let obj = parsedValue.objectValue else {
            return encodeResponse(JSONRPCResponse(
                id: .null,
                error: JSONRPCErrorObject(code: JSONRPCErrorCode.invalidRequest, message: "Invalid Request: expected JSON object.")
            ))
        }

        let requestID: JSONRPCID?
        if let rawID = obj["id"] {
            switch rawID {
            case .int(let i): requestID = .int(i)
            case .string(let s): requestID = .string(s)
            case .null: requestID = .null
            default:
                return encodeResponse(JSONRPCResponse(
                    id: .null,
                    error: JSONRPCErrorObject(code: JSONRPCErrorCode.invalidRequest, message: "Invalid Request: 'id' must be string, integer, or null.")
                ))
            }
        } else {
            requestID = nil
        }

        guard obj["jsonrpc"]?.stringValue == "2.0",
              let method = obj["method"]?.stringValue,
              !method.isEmpty else {
            return encodeResponse(JSONRPCResponse(
                id: requestID ?? .null,
                error: JSONRPCErrorObject(code: JSONRPCErrorCode.invalidRequest, message: "Invalid Request: expected jsonrpc '2.0' and non-empty 'method'.")
            ))
        }

        let params = obj["params"]

        // Notifications (no id) never return a JSON-RPC response
        if requestID == nil {
            switch method {
            case Self.leaving: await (host as? any AgentAwareHost)?.leave()
            case Self.cancelled: giveUp(params, stops: true)
            case Self.unheard: giveUp(params, stops: false)
            default: break
            }
            return nil
        }

        let responseID = requestID ?? .null

        switch method {
        case "initialize":
            // A new agent has not seen the map of the tools.
            toolRegistry.mapShown.withLock { $0 = false }
            if let live = host as? any AgentAwareHost, let client = params?["clientInfo"] {
                await live.identify(client["title"]?.stringValue ?? client["name"]?.stringValue ?? "")
            }
            let result: JSONValue = .object([
                "protocolVersion": .string(PolyMCPModule.protocolVersion),
                "capabilities": .object([
                    "tools": .object(["listChanged": .bool(false)]),
                    "resources": .object(["subscribe": .bool(false), "listChanged": .bool(false)]),
                    "prompts": .object(["listChanged": .bool(false)])
                ]),
                "serverInfo": .object([
                    "name": .string("MacPoly"),
                    "version": .string(PolyMCPModule.version)
                ]),
                "instructions": .string("MacPoly is a 3D studio on this Mac. A person may be watching you build, and may pause you or change things by hand. Start with scene_inspect. Build in small, named steps, or several at once with build_steps, and say what comes next with session_say. For loops and math, script_run runs a script after the person has read it. Look at your work with render_frame. For a realistic look, use make_realistic. Pass preview=true to review its changes first. Render the result with the pathtracer engine. The listed tools are the everyday ones: tools_find searches several hundred more, and tools_run runs them. If a tool answers PERSON_IN_CONTROL, call session_wait. Keep what the person changed. If the answer to a call never came, send the same call again: work that was finished is not done twice.")
            ])
            return encodeResponse(JSONRPCResponse(id: responseID, result: result))

        case "notifications/initialized":
            return nil

        case "ping":
            return encodeResponse(JSONRPCResponse(id: responseID, result: .object([:])))

        case "tools/list":
            let tools = listsAllTools ? MCPToolRegistry.allSchemas : MCPToolGuide.everydaySchemas
            let toolsArray = tools.map { $0.listing(includeTitle: listsAllTools) }
            return encodeResponse(JSONRPCResponse(id: responseID, result: .object(["tools": .array(toolsArray)])))

        case "tools/call":
            guard let paramsObj = params?.objectValue,
                  let toolName = paramsObj["name"]?.stringValue,
                  !toolName.isEmpty else {
                return encodeResponse(JSONRPCResponse(
                    id: responseID,
                    error: JSONRPCErrorObject(code: JSONRPCErrorCode.invalidParams, message: "Invalid params: 'tools/call' requires non-empty string 'name'.")
                ))
            }
            let toolArgs = paramsObj["arguments"]?.objectValue ?? [:]
            // A cancelled call gets no answer.
            guard let call = calls.begin(responseID) else { return nil }
            let toolResult = await call.run { [toolRegistry] in await toolRegistry.serve(toolName, toolArgs) }
            calls.end(call)
            guard !call.isGivenUp else { return nil }
            return encodeResponse(JSONRPCResponse(id: responseID, result: toolResult.jsonValue))

        case "resources/list":
            return encodeResponse(JSONRPCResponse(
                id: responseID,
                result: .object(["resources": .array(MCPResourcePromptRegistry.resourceList)])
            ))

        case "resources/read":
            guard let paramsObj = params?.objectValue,
                  let uri = paramsObj["uri"]?.stringValue,
                  !uri.isEmpty else {
                return encodeResponse(JSONRPCResponse(
                    id: responseID,
                    error: JSONRPCErrorObject(code: JSONRPCErrorCode.invalidParams, message: "Invalid params: 'resources/read' requires string 'uri'.")
                ))
            }
            do {
                let res = try await resourcePromptRegistry.readResource(uri: uri)
                return encodeResponse(JSONRPCResponse(id: responseID, result: res))
            } catch let err as MCPToolError {
                return encodeResponse(JSONRPCResponse(
                    id: responseID,
                    error: JSONRPCErrorObject(code: JSONRPCErrorCode.invalidParams, message: err.message)
                ))
            } catch {
                return encodeResponse(JSONRPCResponse(
                    id: responseID,
                    error: JSONRPCErrorObject(code: JSONRPCErrorCode.internalError, message: error.localizedDescription)
                ))
            }

        case "prompts/list":
            return encodeResponse(JSONRPCResponse(
                id: responseID,
                result: .object(["prompts": .array(MCPResourcePromptRegistry.promptList)])
            ))

        case "prompts/get":
            guard let paramsObj = params?.objectValue,
                  let promptName = paramsObj["name"]?.stringValue,
                  !promptName.isEmpty else {
                return encodeResponse(JSONRPCResponse(
                    id: responseID,
                    error: JSONRPCErrorObject(code: JSONRPCErrorCode.invalidParams, message: "Invalid params: 'prompts/get' requires string 'name'.")
                ))
            }
            let promptArgs = paramsObj["arguments"]?.objectValue ?? [:]
            do {
                let res = try resourcePromptRegistry.getPrompt(name: promptName, arguments: promptArgs)
                return encodeResponse(JSONRPCResponse(id: responseID, result: res))
            } catch let err as MCPToolError {
                return encodeResponse(JSONRPCResponse(
                    id: responseID,
                    error: JSONRPCErrorObject(code: JSONRPCErrorCode.invalidParams, message: err.message)
                ))
            } catch {
                return encodeResponse(JSONRPCResponse(
                    id: responseID,
                    error: JSONRPCErrorObject(code: JSONRPCErrorCode.internalError, message: error.localizedDescription)
                ))
            }

        default:
            return encodeResponse(JSONRPCResponse(
                id: responseID,
                error: JSONRPCErrorObject(code: JSONRPCErrorCode.methodNotFound, message: "Method not found: '\(method)'.")
            ))
        }
    }

    // MARK: - Stdio JSON-RPC Loop

    public func runStdioLoop() async {
        Self.logStderr("MacPoly MCP server v\(PolyMCPModule.version) (protocol \(PolyMCPModule.protocolVersion)) ready on stdio.")
        let reader = LinesAhead(fd: STDIN_FILENO, hears: { line in
            guard Self.cancelledID(in: line) != nil, let notice = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)) else { return false }
            self.giveUp(notice["params"], stops: true)
            return true
        })
        for await line in reader.lines {
            if let response = await handleJSONRPCMessage(line) {
                Self.writeLineToStdout(response)
            }
        }
        Self.logStderr("MacPoly MCP server stdio EOF; shutting down.")
    }

    // MARK: - Encoding & Stdio Helpers

    private func encodeResponse(_ response: JSONRPCResponse) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(response),
              let str = String(data: data, encoding: .utf8) else {
            return #"{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"Failed to encode JSON-RPC response"}}"#
        }
        return str
    }

    /// False when nobody reads any more.
    @discardableResult
    internal static func writeLineToStdout(_ line: String) -> Bool {
        let payload = Data((line + "\n").utf8)
        return payload.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return true }
            var totalWritten = 0
            while totalWritten < payload.count {
                let n = Darwin.write(STDOUT_FILENO, base.advanced(by: totalWritten), payload.count - totalWritten)
                if n > 0 {
                    totalWritten += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }

    internal static func logStderr(_ message: String) {
        let line = "[MacPolyMCP] \(message)\n"
        if let data = line.data(using: .utf8) {
            try? FileHandle.standardError.write(contentsOf: data)
        }
    }
}

// MARK: - Reading Ahead

/// Reads ahead, so that a cancel and the end of the input are known while a call is still running.
struct LinesAhead {
    let lines: AsyncStream<String>

    /// `hears` gets each line as soon as it arrives and returns true for one that is not to be passed on.
    init(fd: Int32, hears: @escaping @Sendable (String) -> Bool, atEnd: @escaping @Sendable () -> Void = {}) {
        let (stream, feed) = AsyncStream.makeStream(of: String.self)
        lines = stream
        let thread = Thread {
            var reader = LineReader(fd: fd)
            while let line = try? reader.next() { if !hears(line) { feed.yield(line) } }
            atEnd()
            feed.finish()
        }
        thread.name = "MacPoly agent input"
        thread.start()
    }
}
