import Foundation
import os
import PolyMCP

// MARK: - macpoly mcp (Headless & Live App MCP Server)

internal enum MCPCommand {
    static func run(_ options: MCPOptions) -> CLIExitCode {
        if options.live {
            let socketPath = options.socketPath ?? MCPLiveBridgeServer.defaultSocketPath
            // Only the app this helper came with, and never for a socket of someone's own.
            let bundle = Bundle.main.executableURL?.resolvingSymlinksInPath()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let app = options.socketPath == nil && bundle?.pathExtension == "app" ? bundle : nil
            guard app != nil || MCPLiveBridgeClient.isServerReachable(socketPath: socketPath) else {
                CLIIO.writeStderr(
                    "error [mcp.bridge_unavailable]: Could not connect to running MacPoly.app MCP bridge at '\(socketPath)'. "
                    + "Launch MacPoly.app or omit --live for headless mode.\n"
                )
                return .ioOrPermission
            }

            let client = MCPLiveBridgeClient(socketPath: socketPath)
            let exitCodeBox = OSAllocatedUnfairLock<Int32>(initialState: 0)
            let semaphore = DispatchSemaphore(value: 0)
            Task.detached(priority: .userInitiated) {
                let code = await client.runStdioProxyLoop(app: app, listsAllTools: options.allTools)
                exitCodeBox.withLock { $0 = code }
                semaphore.signal()
            }
            semaphore.wait()

            let rawCode = exitCodeBox.withLock { $0 }
            if let mapped = CLIExitCode(rawValue: rawCode) {
                return mapped
            }
            return rawCode == 0 ? .ok : .ioOrPermission
        }

        // Headless MCP mode: zero GUI / NSApplication required.
        let initialURL: URL?
        if let rawPath = options.filePath {
            let resolved = URL(fileURLWithPath: rawPath).standardizedFileURL
            guard FileManager.default.fileExists(atPath: resolved.path) else {
                CLIIO.writeStderr(
                    "error [mcp.file_not_found]: Package '\(resolved.path)' does not exist.\n"
                )
                return .ioOrPermission
            }
            initialURL = resolved
        } else {
            initialURL = nil
        }

        let server = MacPolyMCPServer(initialFileURL: initialURL, listsAllTools: options.allTools)
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            await server.runStdioLoop()
            semaphore.signal()
        }
        semaphore.wait()
        return .ok
    }
}
