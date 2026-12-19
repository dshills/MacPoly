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

    static func readLine(fd: Int32, buffer: inout Data) throws -> String? {
        let newline: UInt8 = 0x0A
        var chunk = [UInt8](repeating: 0, count: 4096)

        while true {
            if let idx = buffer.firstIndex(of: newline) {
                let slice = buffer[..<idx]
                buffer.removeSubrange(...idx)
                var line = String(decoding: slice, as: UTF8.self)
                if line.hasSuffix("\r") {
                    line.removeLast()
                }
                return line
            }

            let n = Darwin.read(fd, &chunk, chunk.count)
            if n > 0 {
                buffer.append(contentsOf: chunk[0..<n])
            } else if n == 0 {
                if !buffer.isEmpty {
                    let slice = buffer
                    buffer.removeAll()
                    var line = String(decoding: slice, as: UTF8.self)
                    if line.hasSuffix("\r") {
                        line.removeLast()
                    }
                    return line
                }
                return nil
            } else if errno == EINTR {
                continue
            } else {
                let code = errno
                throw MCPLiveBridgeError.ioFailed("read() failed (errno \(code): \(String(cString: strerror(code))))")
            }
        }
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
    private let handler: @Sendable (String) async -> String?

    private struct State: Sendable {
        var running: Bool = false
        var listenFD: Int32 = -1
        var wakeReadFD: Int32 = -1
        var wakeWriteFD: Int32 = -1
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let acceptQueue: DispatchQueue
    private let clientQueue: DispatchQueue
    private let acceptGroup = DispatchGroup()

    public init(
        socketPath: String = MCPLiveBridgeServer.defaultSocketPath,
        handler: @escaping @Sendable (String) async -> String?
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
        let alreadyRunning = state.withLock { $0.running }
        if alreadyRunning {
            throw MCPLiveBridgeError.alreadyRunning
        }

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

        let sockAddr = try UnixSocketHelpers.makeSockAddr(path: socketPath)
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
        acceptQueue.async { [weak self] in
            defer { self?.acceptGroup.leave() }
            self?.runAcceptLoop(listenFD: listenFD, wakeReadFD: wakeReadFD)
        }
    }

    public func stop() {
        let toWake: (wasRunning: Bool, wakeWriteFD: Int32) = state.withLock { s in
            guard s.running else { return (false, -1) }
            s.running = false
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

    private func runAcceptLoop(listenFD: Int32, wakeReadFD: Int32) {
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
                    let handlerCopy = self.handler
                    clientQueue.async {
                        Self.handleClient(fd: clientFD, handler: handlerCopy)
                    }
                }
            }
        }
    }

    private static func handleClient(fd: Int32, handler: @escaping @Sendable (String) async -> String?) {
        defer { Darwin.close(fd) }
        var readBuffer = Data()

        while true {
            let line: String?
            do {
                line = try UnixSocketHelpers.readLine(fd: fd, buffer: &readBuffer)
            } catch {
                break
            }
            guard let line else { break }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let resultBox = OSAllocatedUnfairLock<String?>(initialState: nil)
            let sem = DispatchSemaphore(value: 0)
            Task {
                let resp = await handler(trimmed)
                resultBox.withLock { $0 = resp }
                sem.signal()
            }
            sem.wait()

            if let response = resultBox.withLock({ $0 }) {
                let payload = Data((response + "\n").utf8)
                do {
                    try UnixSocketHelpers.writeAll(fd: fd, data: payload)
                } catch {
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
        guard FileManager.default.fileExists(atPath: socketPath) else { return false }
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        UnixSocketHelpers.disableSigPipe(fd: fd)

        guard let sockAddr = try? UnixSocketHelpers.makeSockAddr(path: socketPath) else {
            return false
        }
        var addr = sockAddr.addr
        let addrLen = sockAddr.length
        let status: Int32 = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, addrLen)
            }
        }
        return status == 0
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

        var readBuffer = Data()
        return try UnixSocketHelpers.readLine(fd: fd, buffer: &readBuffer)
    }

    public func runStdioProxyLoop() async -> Int32 {
        guard Self.isServerReachable(socketPath: socketPath) else {
            MacPolyMCPServer.logStderr("Live MacPoly app MCP socket not reachable at '\(socketPath)'. Launch MacPoly and enable Live MCP Bridge first.")
            return 1
        }
        MacPolyMCPServer.logStderr("Connected to live MacPoly MCP bridge at '\(socketPath)'.")

        let reader = POSIXLineReader(fd: STDIN_FILENO)
        while let line = await reader.readNextLine() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            do {
                if let response = try sendRequest(trimmed) {
                    MacPolyMCPServer.writeLineToStdout(response)
                }
            } catch {
                MacPolyMCPServer.logStderr("Live bridge error: \(error.localizedDescription)")
                return 2
            }
        }
        return 0
    }
}
