import Darwin
import Foundation
import PolyCore

/// How to start one script file.
public struct ScriptProgram: Sendable, Equatable {
    public var executable: URL
    public var arguments: [String]
    public var environment: [String: String]
    public var folder: URL

    public init(executable: URL, arguments: [String], environment: [String: String], folder: URL) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.folder = folder
    }

    /// The program that runs each kind of file, with the arguments before the file name.
    static let languages: [String: [String]] = ["py": ["python3"], "go": ["go", "run"], "js": ["node"], "rb": ["ruby"], "sh": ["sh"]]
    /// The programs that compile each kind of file. compile.sh runs them. Rust links with Apple's tools.
    static let compilers = ["c": ["clang"], "cpp": ["clang++"], "cc": ["clang++"], "cxx": ["clang++"], "rs": ["rustc", "clang"]]

    /// An executable file runs as it is. Others need a known extension.
    /// `libraries` is the folder with the client code of each language. `python` is
    /// the Python the person chose, which comes before the file's own choice.
    public init(script: URL, arguments: [String] = [], libraries: URL?, python: URL? = nil,
                environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        let script = script.standardizedFileURL
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: script.path, isDirectory: &isFolder), !isFolder.boolValue else {
            throw ScriptRunError.start("There is no script at \(script.path).")
        }
        let places = Self.places(environment)
        var environment = environment
        // An app started from the Finder has a short PATH.
        environment["PATH"] = places.joined(separator: ":")
        folder = script.deletingLastPathComponent()
        let kind = script.pathExtension.lowercased()
        if let libraries {
            if kind == "go" {
                // A project with its own module names the client itself.
                if !Self.hasModule(folder) { environment["GOWORK"] = libraries.appending(path: "Go/go.work").path }
            } else {
                let earlier = environment["PYTHONPATH"].map { ":" + $0 } ?? ""
                environment["PYTHONPATH"] = libraries.appending(path: "Python").path + earlier
                environment["PYTHONDONTWRITEBYTECODE"] = "1"
            }
        }
        // Printed lines show while the script runs.
        environment["PYTHONUNBUFFERED"] = "1"
        self.environment = environment
        if kind == "py", let python {
            guard Self.canStart(python) else {
                throw ScriptRunError.start("The Python you chose is no longer at \(python.path). Choose another one.")
            }
            executable = python
            self.arguments = [script.path] + arguments
            return
        }
        if kind == "ts", let libraries {
            guard let node = Self.locate("node", environment) else { throw ScriptRunError.start(Self.missing("node")) }
            executable = node
            self.arguments = ["--import", libraries.appending(path: "TypeScript/register.mjs").absoluteString, script.path] + arguments
            return
        }
        if let compilers = Self.compilers[kind], let libraries {
            if let absent = compilers.first(where: { Self.locate($0, environment) == nil }) { throw ScriptRunError.start(Self.missing(absent)) }
            executable = URL(filePath: "/bin/sh")
            self.arguments = [libraries.appending(path: "compile.sh").path, script.path] + arguments
            return
        }
        if FileManager.default.isExecutableFile(atPath: script.path) {
            executable = script
            self.arguments = arguments
            return
        }
        guard let command = Self.languages[kind] else {
            throw ScriptRunError.start("MacPoly cannot start a .\(kind) file by itself. Make the file executable, or use a Python (.py), TypeScript (.ts), Go (.go), Rust (.rs), C++ (.cpp) or C (.c) script.")
        }
        guard let program = Self.locate(command[0], environment) else { throw ScriptRunError.start(Self.missing(command[0])) }
        executable = program
        self.arguments = command.dropFirst() + [script.path] + arguments
    }

    /// The program a command name means, or nil when this Mac does not have it.
    static func locate(_ command: String, _ environment: [String: String]) -> URL? {
        places(environment).map { URL(filePath: $0).appending(path: command) }.first(where: canStart)
    }

    static func canStart(_ program: URL) -> Bool {
        FileManager.default.isExecutableFile(atPath: program.path)
            && (hasDeveloperTools || !["/usr/bin/python3", "/usr/bin/clang"].contains { program.path.hasPrefix($0) })
    }

    static func missing(_ command: String) -> String {
        switch command {
        case "python3": "This script needs Python, which is not on this Mac yet. You can get it from python.org."
        case "go": "This script needs Go, which is not on this Mac yet. You can get it from go.dev."
        case "node": "This script needs Node 22.18 or later, which is not on this Mac yet. You can get it from nodejs.org."
        case "rustc": "This script needs Rust, which is not on this Mac yet. You can get it from rust-lang.org."
        case "clang", "clang++": "This script needs Apple's developer tools, which are not on this Mac yet. To install them, run xcode-select --install in Terminal."
        default: "This script needs \(command), which was not found on this Mac."
        }
    }

    /// Without Apple's developer tools, /usr/bin/python3 and clang only offer to install them.
    private static var hasDeveloperTools: Bool {
        ["/Library/Developer/CommandLineTools", "/var/db/xcode_select_link", "/Applications/Xcode.app"]
            .contains { FileManager.default.fileExists(atPath: $0) }
    }

    /// Installed languages come before the older ones that macOS brings.
    static func places(_ environment: [String: String]) -> [String] {
        let path = (environment["PATH"] ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        let system = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let home = environment["HOME"].map { [$0 + "/.cargo/bin"] } ?? []
        var seen = Set<String>()
        return (path.filter { !system.contains($0) } + home + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/local/go/bin"] + system)
            .filter { seen.insert($0).inserted }
    }

    private static func hasModule(_ folder: URL) -> Bool {
        var place = folder
        while place.path != "/" {
            if FileManager.default.fileExists(atPath: place.appending(path: "go.mod").path) { return true }
            place = place.deletingLastPathComponent()
        }
        return false
    }
}

public enum ScriptRunError: LocalizedError, Sendable, Equatable {
    case start(String)

    public var errorDescription: String? {
        switch self { case .start(let message): message }
    }
}

public enum ScriptResult: Sendable {
    /// The script finished. Its outcome still has to be applied.
    case finished(ScriptOutcome)
    /// It ended without an error and without session.finish.
    case nothing
    case failed(status: Int32)
    case stopped
    /// It passed one of its limits. Only confined scripts have them.
    case outOfTime, outOfMemory, outOfSpace
}

/// Runs a script as its own process, connected to one session through a private
/// socket that exists only for this run.
public enum ScriptRunner {
    public enum Stream: Sendable { case output, error }

    /// Blocks until the script and everything it started have ended. Call it
    /// away from the main thread. `output` is called on the same thread.
    public static func run(_ program: ScriptProgram, snapshot: DocumentSnapshot, selection: SelectionState, label: String,
                           services: AutomationServices, tools: (any ScriptTools)? = nil, needs: ScriptNeeds? = nil, approve: ScriptSession.Approval,
                           output: (Stream, Data) -> Void, cancelled: () -> Bool) throws -> ScriptResult {
        try withoutActuallyEscaping(cancelled) { cancelled in
            try run({ _ in program }, snapshot: snapshot, selection: selection, label: label, services: services, tools: tools, needs: needs,
                    approve: approve, output: output, watch: Watch(cancelled: cancelled))
        }
    }

    /// `start` gets the path of the socket.
    static func run(_ start: (String) throws -> ScriptProgram, snapshot: DocumentSnapshot, selection: SelectionState, label: String,
                    services: AutomationServices, tools: (any ScriptTools)?, needs: ScriptNeeds?, approve: ScriptSession.Approval,
                    output: (Stream, Data) -> Void, watch: Watch) throws -> ScriptResult {
        let token = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
        var session = ScriptSession(snapshot: snapshot, selection: selection, label: label, token: token, services: services, tools: tools, needs: needs)
        let socket = try PrivateSocket()
        defer { socket.close() }
        var program = try start(socket.path)
        program.environment["MACPOLY_SOCKET"] = socket.path
        program.environment["MACPOLY_TOKEN"] = token
        let child = try ScriptProcess(program)
        defer { child.end() }
        watch.group = child.group

        var connection: LineConnection?
        defer { connection?.close() }
        var streams: [(fd: Int32, kind: Stream)] = [(child.error, .error), (child.output, .output)]
        var chunk = [UInt8](repeating: 0, count: 65_536)

        func answer(_ link: inout LineConnection) {
            while let line = link.nextLine() {
                watch.waitWhileHeld()
                let changes = session.changeCount
                let reply = session.reply(to: line, approve: { request in
                    defer { watch.forgetWait() }
                    return approve(request)
                }, cancelled: watch.shouldEnd)
                if session.changeCount != changes { watch.progress(session.current.scene, session.current.selection) }
                guard let reply else { continue }
                guard link.send(reply + [10], cancelled: watch.shouldEnd) else { return link.close() }
            }
            if link.overflowed { link.close() }
        }

        while !child.hasEnded {
            if watch.shouldEnd() { return watch.ending ?? .stopped }
            var waits = streams.map { pollfd(fd: $0.fd, events: Int16(POLLIN), revents: 0) }
            let peer = connection.map(\.fd) ?? socket.fd
            // A closed connection has -1 here, which poll skips.
            waits.append(pollfd(fd: peer, events: Int16(POLLIN), revents: 0))
            guard Darwin.poll(&waits, nfds_t(waits.count), 50) > 0 else { continue }
            if waits[waits.count - 1].revents != 0 {
                if connection == nil {
                    connection = socket.accept()
                } else {
                    connection?.read(&chunk)
                    if connection != nil { answer(&connection!) }
                }
            }
            // From the back, so that output comes before an error that waits beside it.
            for index in streams.indices.reversed() where waits[index].revents != 0 {
                let count = Darwin.read(streams[index].fd, &chunk, chunk.count)
                if count > 0 { output(streams[index].kind, Data(chunk[..<count])) }
                else if count == 0 || (errno != EINTR && errno != EAGAIN) { streams.remove(at: index) }
            }
        }

        // The script can send its last message or line just before it ends.
        if connection == nil { connection = socket.accept() }
        if connection != nil {
            while connection!.read(&chunk) {}
            answer(&connection!)
        }
        for stream in streams.reversed() {
            while true {
                let count = Darwin.read(stream.fd, &chunk, chunk.count)
                guard count > 0 else { break }
                output(stream.kind, Data(chunk[..<count]))
            }
        }
        if watch.shouldEnd() { return watch.ending ?? .stopped }
        guard child.status == 0 else { return .failed(status: child.status) }
        return session.outcome().map(ScriptResult.finished) ?? .nothing
    }
}

// MARK: - Socket

private func setNonblocking(_ fd: Int32) { _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) }

/// Listens for one connection from this user, in a folder only this user can open.
private final class PrivateSocket {
    private(set) var fd: Int32
    let path: String
    private let folder: String

    init() throws {
        func refuse(_ step: String) -> ScriptRunError {
            .start("Could not prepare the script's connection: \(step), \(String(cString: strerror(errno))).")
        }
        var address = sockaddr_un()
        let room = MemoryLayout.size(ofValue: address.sun_path)
        // A long temporary folder would not fit in a socket address.
        let base = FileManager.default.temporaryDirectory.path
        var template = Array(((base.utf8.count < room - 24 ? base : "/tmp") + "/macpoly-XXXXXX").utf8CString)
        guard mkdtemp(&template) != nil else { throw refuse("folder") }
        folder = String(decoding: template.dropLast().map(UInt8.init(bitPattern:)), as: UTF8.self)
        path = folder + "/run"
        fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard fd >= 0, bound == 0, chmod(path, 0o600) == 0, listen(fd, 1) == 0 else {
            let error = refuse("socket")
            close()
            throw error
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        setNonblocking(fd)
    }

    /// After one connection nobody else can join.
    func accept() -> LineConnection? {
        guard fd >= 0 else { return nil }
        let peer = Darwin.accept(fd, nil, nil)
        guard peer >= 0 else { return nil }
        var user = uid_t.max, group = gid_t.max
        guard getpeereid(peer, &user, &group) == 0, user == getuid() else {
            Darwin.close(peer)
            return nil
        }
        close()
        return LineConnection(fd: peer)
    }

    func close() {
        if fd >= 0 { Darwin.close(fd) }
        fd = -1
        unlink(path)
        rmdir(folder)
    }
}

/// Lines over a socket that never blocks for longer than a moment.
private struct LineConnection {
    private(set) var fd: Int32
    private var buffer = Data()
    private var searched = 0
    var overflowed: Bool { buffer.count > AutomationRegistry.maxBytes + 1024 }

    init(fd: Int32) {
        self.fd = fd
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        setNonblocking(fd)
    }

    /// False when there is nothing more to read now.
    @discardableResult
    mutating func read(_ chunk: inout [UInt8]) -> Bool {
        guard fd >= 0, !overflowed else { return false }
        let count = Darwin.read(fd, &chunk, chunk.count)
        if count > 0 {
            buffer.append(contentsOf: chunk[..<count])
            return true
        }
        if count == 0 || (errno != EINTR && errno != EAGAIN) { close() }
        return false
    }

    mutating func nextLine() -> Data? {
        guard let end = buffer[(buffer.startIndex + searched)...].firstIndex(of: 10) else {
            searched = buffer.count
            return nil
        }
        let line = Data(buffer[buffer.startIndex..<end])
        buffer = Data(buffer[(end + 1)...])
        searched = 0
        return line
    }

    func send(_ data: Data, cancelled: () -> Bool) -> Bool {
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                guard fd >= 0, !cancelled() else { return false }
                let count = Darwin.write(fd, bytes.baseAddress! + sent, bytes.count - sent)
                if count > 0 { sent += count; continue }
                guard errno == EAGAIN || errno == EINTR else { return false }
                var wait = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                Darwin.poll(&wait, 1, 50)
            }
            return true
        }
    }

    mutating func close() {
        if fd >= 0 { Darwin.close(fd) }
        fd = -1
    }
}

// MARK: - Process

/// A child in its own process group, so stopping it also stops what it started.
/// `go run`, for example, starts the built program as a second process.
final class ScriptProcess {
    let output: Int32
    let error: Int32
    private let pid: pid_t
    var group: pid_t { pid }
    private var reaped = false
    private(set) var status: Int32 = 0

    init(_ program: ScriptProgram) throws {
        var out: [Int32] = [-1, -1], err: [Int32] = [-1, -1]
        guard pipe(&out) == 0 else { throw ScriptRunError.start("Could not start the script.") }
        guard pipe(&err) == 0 else {
            out.forEach { Darwin.close($0) }
            throw ScriptRunError.start("Could not start the script.")
        }
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        var signals = sigset_t(), none = sigset_t()
        sigfillset(&signals)
        sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attributes, &signals)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP
            | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, out[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, err[1], STDERR_FILENO)
        posix_spawn_file_actions_addchdir_np(&actions, program.folder.path)
        var arguments = ([program.executable.path] + program.arguments).map { strdup($0) } + [nil]
        var environment = program.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (arguments + environment).forEach { free($0) } }
        var child = pid_t(0)
        let failure = posix_spawn(&child, program.executable.path, &actions, &attributes, &arguments, &environment)
        Darwin.close(out[1])
        Darwin.close(err[1])
        guard failure == 0 else {
            Darwin.close(out[0])
            Darwin.close(err[0])
            let reason = failure == ENOEXEC ? "Its first line must name the program that runs it, such as #!/usr/bin/env python3."
                : String(cString: strerror(failure)) + "."
            throw ScriptRunError.start("Could not start \(program.executable.lastPathComponent). \(reason)")
        }
        pid = child
        output = out[0]
        error = err[0]
        for fd in [output, error] {
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
            setNonblocking(fd)
        }
    }

    /// Collects the exit status once. A signal counts as 128 plus its number, as in a shell.
    var hasEnded: Bool {
        guard !reaped else { return true }
        var raw: Int32 = 0
        let result = waitpid(pid, &raw, WNOHANG)
        guard result == pid || (result == -1 && errno != EINTR) else { return false }
        reaped = true
        status = result == -1 ? 1 : (raw & 0x7f == 0 ? (raw >> 8) & 0xff : 128 + (raw & 0x7f))
        return true
    }

    /// Asks the group to stop, then insists after a second.
    func end() {
        killpg(pid, SIGTERM)
        let deadline = ContinuousClock.now + .seconds(1)
        while !hasEnded, ContinuousClock.now < deadline { usleep(10_000) }
        killpg(pid, SIGKILL)
        while !hasEnded { usleep(1_000) }
        Darwin.close(output)
        Darwin.close(error)
    }
}
