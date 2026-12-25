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

    public init(host: any MCPDocumentHost, listsAllTools: Bool = false) {
        self.host = host
        self.listsAllTools = listsAllTools
        self.renderEngine = MCPRenderEngine()
        self.toolRegistry = MCPToolRegistry(host: host, renderEngine: renderEngine)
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
            if method == Self.leaving { await (host as? any AgentAwareHost)?.leave() }
            return nil
        }

        let responseID = requestID ?? .null

        switch method {
        case "initialize":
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
                "instructions": .string("MacPoly is a 3D studio on this Mac. A person may be watching you build, and may pause you or change things by hand. Start with scene_inspect. Build in small, named steps, or several at once with build_steps, and say what comes next with session_say. For loops and math, script_run runs a script after the person has read it. Look at your work with render_frame. The listed tools are the everyday ones: tools_find searches several hundred more, and tools_run runs them. If a tool answers PERSON_IN_CONTROL, call session_wait. Keep what the person changed.")
            ])
            return encodeResponse(JSONRPCResponse(id: responseID, result: result))

        case "notifications/initialized":
            return nil

        case "ping":
            return encodeResponse(JSONRPCResponse(id: responseID, result: .object([:])))

        case "tools/list":
            let toolsArray = (listsAllTools ? MCPToolRegistry.allSchemas : MCPToolGuide.everydaySchemas).map(\.jsonValue)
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
            let toolResult = await toolRegistry.serve(toolName, toolArgs)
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
        let reader = POSIXLineReader(fd: STDIN_FILENO)
        while let line = await reader.readNextLine() {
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

    internal static func writeLineToStdout(_ line: String) {
        let payload = Data((line + "\n").utf8)
        payload.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var totalWritten = 0
            while totalWritten < payload.count {
                let n = Darwin.write(STDOUT_FILENO, base.advanced(by: totalWritten), payload.count - totalWritten)
                if n > 0 {
                    totalWritten += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }
    }

    internal static func logStderr(_ message: String) {
        let line = "[MacPolyMCP] \(message)\n"
        if let data = line.data(using: .utf8) {
            try? FileHandle.standardError.write(contentsOf: data)
        }
    }
}

// MARK: - Non-Blocking Cooperative POSIX Line Reader

/// Reads ahead, so that the end of the input is known while a call is still running.
struct LinesAhead {
    let lines: AsyncStream<String>

    init(fd: Int32, atEnd: @escaping @Sendable () -> Void) {
        let (stream, feed) = AsyncStream.makeStream(of: String.self)
        lines = stream
        let thread = Thread {
            var reader = LineReader(fd: fd)
            while let line = try? reader.next() { feed.yield(line) }
            atEnd()
            feed.finish()
        }
        thread.name = "MacPoly agent input"
        thread.start()
    }
}

internal final class POSIXLineReader: @unchecked Sendable {
    private var lines: LineReader
    private let ioQueue = DispatchQueue(label: "com.macpoly.mcp.stdin", qos: .userInitiated)

    init(fd: Int32) {
        lines = LineReader(fd: fd)
    }

    func readNextLine() async -> String? {
        await withCheckedContinuation { continuation in
            ioQueue.async { [self] in
                continuation.resume(returning: try? lines.next())
            }
        }
    }
}
