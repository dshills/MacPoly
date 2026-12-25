import AppKit
import Foundation
import Observation
import PolyCore
import PolyMCP
import PolyStorage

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

    private var bridgeServer: MCPLiveBridgeServer?

    public init(socketPath: String = MCPLiveBridgeServer.defaultSocketPath) {
        self.socketPath = socketPath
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

        let bridge = MCPLiveBridgeServer(socketPath: socketPath) { [weak self] (rawJSON: String, process: Int32) in
            // News about an earlier call may come after the program has ended, and must not bring its agent back.
            if MacPolyMCPServer.isNotice(rawJSON) { return await LiveAgents.shared.known(process)?.answer(rawJSON) }
            let toolName = LiveMCPBridgeCoordinator.extractToolName(from: rawJSON)
            let agent = await MainActor.run {
                let agent = LiveAgents.shared.agent(for: process)
                guard let self else { return agent }
                self.requestCount += 1
                if let toolName {
                    self.lastToolName = toolName
                }
                return agent
            }
            return await agent.answer(rawJSON)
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
        LiveAgents.shared.disconnectAll()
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
