import Darwin
import Foundation
import os

// MARK: - Live Bridge Errors

public enum MCPLiveBridgeError: Error, Sendable, LocalizedError {
    case socketPathTooLong(String, maxBytes: Int)
    case socketCreationFailed(errno: Int32)
    case bindFailed(path: String, errno: Int32)
    case permissionFailed(path: String, errno: Int32)
    case listenFailed(errno: Int32)
    case connectFailed(path: String, errno: Int32)
    case ioFailed(String)
    case alreadyRunning

    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let path, let maxBytes):
            return "Unix socket path '\(path)' exceeds maximum length of \(maxBytes) bytes."
        case .socketCreationFailed(let code):
            return "Failed to create Unix domain socket (errno \(code): \(String(cString: strerror(code))))."
        case .bindFailed(let path, let code):
            return "Failed to bind Unix socket at '\(path)' (errno \(code): \(String(cString: strerror(code))))."
        case .permissionFailed(let path, let code):
            return "Failed to set 0600 permissions on '\(path)' (errno \(code): \(String(cString: strerror(code))))."
        case .listenFailed(let code):
            return "Failed to listen on Unix socket (errno \(code): \(String(cString: strerror(code))))."
        case .connectFailed(let path, let code):
            return "Failed to connect to live MacPoly MCP socket '\(path)' (errno \(code): \(String(cString: strerror(code))))."
        case .ioFailed(let msg):
            return "Live MCP bridge I/O failure: \(msg)"
        case .alreadyRunning:
            return "Live MCP bridge server is already running."
        }
    }
}

// MARK: - Shared POSIX Socket Helpers

private enum UnixSocketHelpers {
    static func makeSockAddr(path: String) throws -> (addr: sockaddr_un, length: socklen_t) {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < maxLen else {
            throw MCPLiveBridgeError.socketPathTooLong(path, maxBytes: maxLen - 1)
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.initializeMemory(as: UInt8.self, repeating: 0)
            for (i, byte) in pathBytes.enumerated() {
                raw[i] = byte
            }
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        return (addr, len)
    }

    static func disableSigPipe(fd: Int32) {
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    /// The process at the other end, or nil when it belongs to another user.
    static func sameUserProcess(fd: Int32) -> Int32? {
        var user: uid_t = 0, group: gid_t = 0
        guard getpeereid(fd, &user, &group) == 0, user == getuid() else { return nil }
        var process: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &process, &size) == 0 else { return nil }
        return process
    }

    static func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var written = 0
            while written < data.count {
                let n = Darwin.write(fd, base.advanced(by: written), data.count - written)
                if n > 0 {
                    written += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    let code = errno
                    throw MCPLiveBridgeError.ioFailed("write() failed (errno \(code): \(String(cString: strerror(code))))")
                }
            }
        }
    }
}

/// Splits a file descriptor into lines. Each byte is searched once, so long messages stay linear.
struct LineReader {
    private let fd: Int32
    private var buffer: [UInt8] = []
    private var start = 0
    private var searched = 0
    private var chunk = [UInt8](repeating: 0, count: 65_536)

    init(fd: Int32) {
        self.fd = fd
    }

    /// Returns the next line without its terminator, or nil at the end of input.
    mutating func next() throws -> String? {
        while true {
            if let end = buffer[searched...].firstIndex(of: 0x0A) {
                defer {
                    start = end + 1
                    searched = start
                }
                return Self.text(buffer[start..<end])
            }
            // Reclaim consumed lines once per read, not once per line.
            buffer.removeFirst(start)
            start = 0
            searched = buffer.count

            let count = Darwin.read(fd, &chunk, chunk.count)
            if count > 0 {
                buffer.append(contentsOf: chunk[..<count])
            } else if count == 0 {
                guard !buffer.isEmpty else { return nil }
                defer {
                    buffer.removeAll()
                    searched = 0
                }
                return Self.text(buffer[...])
            } else if errno != EINTR {
                let code = errno
                throw MCPLiveBridgeError.ioFailed("read() failed (errno \(code): \(String(cString: strerror(code))))")
            }
        }
    }

    private static func text(_ bytes: ArraySlice<UInt8>) -> String {
        String(decoding: bytes.last == 0x0D ? bytes.dropLast() : bytes, as: UTF8.self)
    }
}

// MARK: - Unix-Domain Socket Live App Bridge Server

public final class MCPLiveBridgeServer: Sendable {
    public static var defaultSocketPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/MacPoly/live-mcp.sock", isDirectory: false)
            .path
    }

    public let socketPath: String
    /// Gets each message with the process that sent it.
    private let handler: @Sendable (String, Int32) async -> String?

    private struct State: Sendable {
        var running = false
        var clients: Set<Int32> = []
        var listenFD: Int32 = -1
        var wakeReadFD: Int32 = -1
        var wakeWriteFD: Int32 = -1
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    /// Held for the whole of start() and stop(), so neither can see the other's half-finished work.
    private let lifecycle = NSLock()
    private let acceptQueue: DispatchQueue
    private let clientQueue: DispatchQueue
    private let acceptGroup = DispatchGroup()

    public convenience init(
        socketPath: String = MCPLiveBridgeServer.defaultSocketPath,
        handler: @escaping @Sendable (String) async -> String?
    ) {
        self.init(socketPath: socketPath) { message, _ in await handler(message) }
    }

    public init(
        socketPath: String = MCPLiveBridgeServer.defaultSocketPath,
        handler: @escaping @Sendable (String, Int32) async -> String?
    ) {
        self.socketPath = socketPath
        self.handler = handler
        let id = UUID().uuidString.lowercased()
        self.acceptQueue = DispatchQueue(label: "com.macpoly.mcp.live-bridge.accept.\(id)", qos: .userInitiated)
        self.clientQueue = DispatchQueue(label: "com.macpoly.mcp.live-bridge.clients.\(id)", qos: .userInitiated, attributes: .concurrent)
    }

    deinit {
        stop()
    }

    public var isRunning: Bool {
        state.withLock { $0.running }
    }

    public func start() throws {
        lifecycle.lock()
        defer { lifecycle.unlock() }
        guard !isRunning else { throw MCPLiveBridgeError.alreadyRunning }
        let sockAddr = try UnixSocketHelpers.makeSockAddr(path: socketPath)

        // Ensure parent directory exists with owner-only permissions
        let parentDir = URL(fileURLWithPath: socketPath).deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parentDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        // Clean up any stale socket file (only if no active server is listening)
        var st = stat()
        if lstat(socketPath, &st) == 0 {
            if MCPLiveBridgeClient.isServerReachable(socketPath: socketPath) {
                throw MCPLiveBridgeError.bindFailed(path: socketPath, errno: EADDRINUSE)
            }
            _ = unlink(socketPath)
        }

        let listenFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard listenFD >= 0 else {
            throw MCPLiveBridgeError.socketCreationFailed(errno: errno)
        }
        UnixSocketHelpers.disableSigPipe(fd: listenFD)

        var addr = sockAddr.addr
        let addrLen = sockAddr.length
        let bindStatus: Int32 = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(listenFD, sockPtr, addrLen)
            }
        }
        guard bindStatus == 0 else {
            let code = errno
            Darwin.close(listenFD)
            throw MCPLiveBridgeError.bindFailed(path: socketPath, errno: code)
        }

        // Enforce 0600 owner-only permissions before listening (local same-user security)
        guard Darwin.chmod(socketPath, S_IRUSR | S_IWUSR) == 0 else {
            let code = errno
            Darwin.close(listenFD)
            _ = Darwin.unlink(socketPath)
            throw MCPLiveBridgeError.permissionFailed(path: socketPath, errno: code)
        }

        guard Darwin.listen(listenFD, 32) == 0 else {
            let code = errno
            Darwin.close(listenFD)
            _ = Darwin.unlink(socketPath)
            throw MCPLiveBridgeError.listenFailed(errno: code)
        }

        var pipeFDs: [Int32] = [-1, -1]
        guard Darwin.pipe(&pipeFDs) == 0 else {
            let code = errno
            Darwin.close(listenFD)
            _ = Darwin.unlink(socketPath)
            throw MCPLiveBridgeError.socketCreationFailed(errno: code)
        }

        let wakeReadFD = pipeFDs[0]
        let wakeWriteFD = pipeFDs[1]
        state.withLock { s in
            s.running = true
            s.listenFD = listenFD
            s.wakeReadFD = wakeReadFD
            s.wakeWriteFD = wakeWriteFD
        }

        acceptGroup.enter()
        // The loop must not retain the server, or deinit could never stop it.
        acceptQueue.async { [state, clientQueue, handler, acceptGroup] in
            defer { acceptGroup.leave() }
            Self.runAcceptLoop(listenFD: listenFD, wakeReadFD: wakeReadFD, state: state,
                               clientQueue: clientQueue, handler: handler)
        }
    }

    public func stop() {
        lifecycle.lock()
        defer { lifecycle.unlock() }
        let toWake: (wasRunning: Bool, wakeWriteFD: Int32) = state.withLock { s in
            guard s.running else { return (false, -1) }
            s.running = false
            // Handlers close their own descriptors after leaving this set.
            for fd in s.clients { Darwin.shutdown(fd, SHUT_RDWR) }
            return (true, s.wakeWriteFD)
        }

        guard toWake.wasRunning else { return }

        if toWake.wakeWriteFD >= 0 {
            var byte: UInt8 = 1
            _ = Darwin.write(toWake.wakeWriteFD, &byte, 1)
        }

        // Wait deterministically for accept loop to unwind and close sockets
        acceptGroup.wait()

        let fds = state.withLock { s -> (Int32, Int32, Int32) in
            let res = (s.listenFD, s.wakeReadFD, s.wakeWriteFD)
            s.listenFD = -1
            s.wakeReadFD = -1
            s.wakeWriteFD = -1
            return res
        }

        if fds.0 >= 0 { Darwin.close(fds.0) }
        if fds.1 >= 0 { Darwin.close(fds.1) }
        if fds.2 >= 0 { Darwin.close(fds.2) }
        _ = Darwin.unlink(socketPath)
    }

    private static func runAcceptLoop(
        listenFD: Int32, wakeReadFD: Int32, state: OSAllocatedUnfairLock<State>,
        clientQueue: DispatchQueue, handler: @escaping @Sendable (String, Int32) async -> String?
    ) {
        while state.withLock({ $0.running }) {
            var pollFDs: [pollfd] = [
                pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0),
                pollfd(fd: wakeReadFD, events: Int16(POLLIN), revents: 0)
            ]
            let ready = Darwin.poll(&pollFDs, nfds_t(pollFDs.count), -1)
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }

            if (pollFDs[1].revents & Int16(POLLIN)) != 0 || !state.withLock({ $0.running }) {
                break
            }

            if (pollFDs[0].revents & Int16(POLLIN)) != 0 {
                let clientFD = Darwin.accept(listenFD, nil, nil)
                if clientFD >= 0 {
                    UnixSocketHelpers.disableSigPipe(fd: clientFD)
                    // The file's permissions keep others out already. This also holds if they change.
                    guard let process = UnixSocketHelpers.sameUserProcess(fd: clientFD) else {
                        Darwin.close(clientFD)
                        continue
                    }
                    let admitted = state.withLock { s in
                        guard s.running else { return false }
                        s.clients.insert(clientFD)
                        return true
                    }
                    guard admitted else {
                        Darwin.close(clientFD)
                        break
                    }
                    clientQueue.async {
                        handleClient(fd: clientFD, process: process, handler: handler)
                        state.withLock { _ = $0.clients.remove(clientFD) }
                        Darwin.close(clientFD)
                    }
                }
            }
        }
    }

    private static func handleClient(fd: Int32, process: Int32, handler: @escaping @Sendable (String, Int32) async -> String?) {
        var lines = LineReader(fd: fd)

        while true {
            let line: String?
            do {
                line = try lines.next()
            } catch {
                break
            }
            guard let line else { break }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let resultBox = OSAllocatedUnfairLock<String?>(initialState: nil)
            let sem = DispatchSemaphore(value: 0)
            Task {
                let resp = await handler(trimmed, process)
                resultBox.withLock { $0 = resp }
                sem.signal()
            }
            sem.wait()

            if let response = resultBox.withLock({ $0 }) {
                let payload = Data((response + "\n").utf8)
                do {
                    try UnixSocketHelpers.writeAll(fd: fd, data: payload)
                } catch {
                    if let notice = MacPolyMCPServer.unheardNotice(for: trimmed) { Task { _ = await handler(notice, process) } }
                    break
                }
            }
        }
    }
}

// MARK: - Unix-Domain Socket Live App Bridge Client

public final class MCPLiveBridgeClient: Sendable {
    public let socketPath: String

    public init(socketPath: String = MCPLiveBridgeServer.defaultSocketPath) {
        self.socketPath = socketPath
    }

    public static func isServerReachable(socketPath: String = MCPLiveBridgeServer.defaultSocketPath) -> Bool {
        server(at: socketPath) != nil
    }

    /// The process that answers at this socket.
    private static func server(at socketPath: String) -> Int32? {
        guard FileManager.default.fileExists(atPath: socketPath) else { return nil }
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        UnixSocketHelpers.disableSigPipe(fd: fd)

        guard let sockAddr = try? UnixSocketHelpers.makeSockAddr(path: socketPath) else {
            return nil
        }
        var addr = sockAddr.addr
        let addrLen = sockAddr.length
        let status: Int32 = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, addrLen)
            }
        }
        return status == 0 ? UnixSocketHelpers.sameUserProcess(fd: fd) : nil
    }

    public func sendRequest(_ jsonLine: String) throws -> String? {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw MCPLiveBridgeError.socketCreationFailed(errno: errno)
        }
        defer { Darwin.close(fd) }
        UnixSocketHelpers.disableSigPipe(fd: fd)

        let sockAddr = try UnixSocketHelpers.makeSockAddr(path: socketPath)
        var addr = sockAddr.addr
        let addrLen = sockAddr.length
        let status: Int32 = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, addrLen)
            }
        }
        guard status == 0 else {
            throw MCPLiveBridgeError.connectFailed(path: socketPath, errno: errno)
        }

        let cleanLine = jsonLine.trimmingCharacters(in: .newlines)
        try UnixSocketHelpers.writeAll(fd: fd, data: Data((cleanLine + "\n").utf8))

        // Half-close write side so the server finishes processing (even for notifications returning nil) and closes cleanly
        _ = Darwin.shutdown(fd, SHUT_WR)

        var lines = LineReader(fd: fd)
        return try lines.next()
    }

    /// Passes an agent's messages to the app. What the helper knows itself, such as the tool list, it answers without the app,
    /// so an agent can start before MacPoly runs. The first tool call opens MacPoly.
    public func runStdioProxyLoop(app: URL? = nil, listsAllTools: Bool = false) async -> Int32 {
        // An agent that has ended must not end the helper before the app knows that nobody heard the answer.
        signal(SIGPIPE, SIG_IGN)
        return await pass(from: STDIN_FILENO, app: app, listsAllTools: listsAllTools) { MacPolyMCPServer.writeLineToStdout($0) }
    }

    /// Tells the app once that the agent closed its input. The app learns of the helper's end by itself, but the helper
    /// may still be waiting for a call, such as one that asks the person about a script.
    private final class Farewell: Sendable {
        private let state = OSAllocatedUnfairLock(initialState: (isOver: false, isKnown: false, isSaid: false))
        private let client: MCPLiveBridgeClient
        init(_ client: MCPLiveBridgeClient) { self.client = client }

        func inputEnded() { say { $0.isOver = true } }
        /// Called before a message goes to the app. An agent the app never heard of needs no farewell.
        func willSend() { say { $0.isKnown = true } }

        private func say(_ change: @Sendable (inout (isOver: Bool, isKnown: Bool, isSaid: Bool)) -> Void) {
            let isDue = state.withLock { state in
                change(&state)
                guard state.isOver, state.isKnown, !state.isSaid else { return false }
                state.isSaid = true
                return true
            }
            if isDue { _ = try? client.sendRequest(#"{"jsonrpc":"2.0","method":"\#(MacPolyMCPServer.leaving)"}"#) }
        }
    }

    func pass(from input: Int32, app: URL? = nil, listsAllTools: Bool = false, answer: @escaping @Sendable (String) -> Bool) async -> Int32 {
        guard app != nil || Self.isServerReachable(socketPath: socketPath) else {
            MacPolyMCPServer.logStderr("Live MacPoly app MCP socket not reachable at '\(socketPath)'. Launch MacPoly and enable Live MCP Bridge first.")
            return 1
        }
        let helper = MacPolyMCPServer(host: InMemoryMCPDocumentHost(), listsAllTools: listsAllTools)
        let farewell = Farewell(self)
        // On a thread of its own, so that a busy app does not hold up the reading.
        let calls = HelperCalls { notice in DispatchQueue.global(qos: .userInitiated).async { _ = try? self.sendRequest(notice) } }
        let reader = LinesAhead(fd: input, hears: calls.hears) { farewell.inputEnded() }
        var greeting: String?, greeted = false
        // The app that has the agent's project. Another start of MacPoly knows nothing of it.
        var home: Int32?
        for await line in reader.lines {
            let message = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !message.isEmpty else { continue }
            let parsed = try? JSONDecoder().decode(JSONValue.self, from: Data(message.utf8))
            let method = parsed?["method"]?.stringValue
            if method == "initialize" { (greeting, greeted) = (message, false) }
            guard method == "tools/call" || method == "resources/read" else {
                if let reply = await helper.handleJSONRPCMessage(message) { _ = answer(reply) }
                continue
            }
            let id = parsed?["id"]
            guard calls.willSend(id) else { continue }
            /// Nothing for a call the agent gave up on.
            func tell(_ reply: String) { if !calls.isGivenUp(id) { _ = answer(reply) } }
            do {
                var now = Self.server(at: socketPath)
                if let known = home, known != now {
                    let tool = Self.tool(in: parsed)
                    if tool == "tools_find" || tool == "build_commands" {
                        if let reply = await helper.handleJSONRPCMessage(message) { tell(reply) }
                        continue
                    }
                    // The agent hears that its project is gone, and picks the next one itself.
                    guard tool == "scene_new" || tool == "scene_open" else {
                        if let reply = Self.closedReply(to: parsed) { tell(reply) }
                        continue
                    }
                    greeted = false
                }
                if now == nil {
                    try await openApp(app)
                    now = Self.server(at: socketPath)
                    greeted = false
                }
                // The app learns the agent's name before its first call.
                if !greeted, let greeting { _ = try sendRequest(greeting) }
                greeted = true
                home = now
                farewell.willSend()
                guard let reply = try sendRequest(message) else {
                    if calls.isGivenUp(id) { continue }
                    throw MCPLiveBridgeError.ioFailed("MacPoly closed before it answered. Look at the scene before you repeat this call.")
                }
                // The app keeps the answer when the agent is gone.
                if !calls.isGivenUp(id), !answer(reply), let notice = MacPolyMCPServer.unheardNotice(for: message) { _ = try? sendRequest(notice) }
            } catch {
                // Never sent twice: the app may have done the work before the connection ended.
                MacPolyMCPServer.logStderr("Live bridge error: \(error.localizedDescription)")
                if let reply = Self.errorReply(to: message, message: error.localizedDescription) { tell(reply) }
            }
        }
        return 0
    }

    private static func tool(in message: JSONValue?) -> String? {
        let call = message?["params"], name = call?["name"]?.stringValue
        return name == "tools_run" ? call?["arguments"]?["tool"]?.stringValue : name
    }

    /// The answer to every call after MacPoly closed, until the agent starts or opens a project.
    static func closedReply(to message: JSONValue?) -> String? {
        guard let message, let id = message["id"] else { return nil }
        let text = "MacPoly was closed, so the project you were working in is no longer open. Nothing was changed."
        guard message["method"]?.stringValue == "tools/call" else { return errorReply(to: message.toCompactJSONString(), message: text) }
        let result = MCPToolCallResult.error(code: "APP_CLOSED", message: text,
            suggestedAction: "Ask the person before you go on. scene_open opens a saved project and scene_new starts one, and both open MacPoly again if needed. Work that was not saved may be offered to the person when MacPoly opens.")
        return JSONValue.object(["jsonrpc": .string("2.0"), "id": id, "result": result.jsonValue]).toCompactJSONString()
    }

    /// Opens MacPoly behind the program the person is using.
    private func openApp(_ app: URL?) async throws {
        guard let app else { throw MCPLiveBridgeError.connectFailed(path: socketPath, errno: ENOENT) }
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-g", app.path, "--args", "--for-agent"]
        open.standardOutput = FileHandle.nullDevice
        try open.run()
        let limit = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < limit {
            if Self.isServerReachable(socketPath: socketPath) { return }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw MCPLiveBridgeError.ioFailed("MacPoly did not answer. Ask the person to open MacPoly and turn on agents in Settings, Agents.")
    }

    /// A JSON-RPC error for a request that never reached the app, or nil for notifications.
    static func errorReply(to request: String, message: String) -> String? {
        guard let id = (try? JSONDecoder().decode(JSONValue.self, from: Data(request.utf8)))?["id"] else { return nil }
        return JSONValue.object([
            "jsonrpc": .string("2.0"),
            "id": id,
            "error": .object(["code": .int(Int64(JSONRPCErrorCode.internalError)), "message": .string(message)])
        ]).toCompactJSONString()
    }
}
