import Darwin
import Foundation
import PolyCore

/// The languages MacPoly has a library for. The raw value is the file extension.
public enum ScriptLanguage: String, CaseIterable, Sendable, Codable {
    case python = "py", typescript = "ts", go, rust = "rs", cpp, c

    public var title: String {
        switch self {
        case .python: "Python"
        case .typescript: "TypeScript"
        case .go: "Go"
        case .rust: "Rust"
        case .cpp: "C++"
        case .c: "C"
        }
    }

    public var fileName: String { "script." + rawValue }
}

public struct ScriptLimits: Sendable {
    /// For building and running together. Time on hold does not count.
    public var seconds: Double
    /// Of what the script prints. The end is kept, and three quarters are reserved for errors when they need them.
    public var outputBytes: Int
    /// Of everything in the script's folder together.
    public var folderBytes: Int
    /// Of the script, or of its compilers together.
    public var memoryBytes: Int

    public init(seconds: Double = 120, outputBytes: Int = 64 << 10, folderBytes: Int = 2 << 30, memoryBytes: Int = 4 << 30) {
        self.seconds = seconds
        self.outputBytes = outputBytes
        self.folderBytes = folderBytes
        self.memoryBytes = memoryBytes
    }
}

public struct ConfinedRun: Sendable {
    public let result: ScriptResult
    /// The end of what the script and its compiler printed, errors included.
    public let output: String
    /// True when earlier output was left out.
    public let isCut: Bool
    /// The line of the script that an error points at.
    public let line: Int?
}

/// One language, as far as this Mac can run it.
public struct ScriptLanguageStatus: Sendable, Equatable {
    public let language: ScriptLanguage
    public let isReady: Bool
    /// What is missing, or which version runs.
    public let note: String?
}

/// Runs text that nobody has saved or read closely, such as a script an AI
/// agent wrote. macOS keeps it in a sandbox: it reaches MacPoly through its
/// private socket and files in a folder of its own, and nothing else.
extension ScriptRunner {
    /// Looks for the languages on this Mac. It starts a few programs, so call it away from the main thread.
    public static func languages(environment: [String: String] = ProcessInfo.processInfo.environment) -> [ScriptLanguageStatus] {
        ScriptLanguage.allCases.map { language in
            do { return .init(language: language, isReady: true, note: try Toolchain(language, environment).version) }
            catch { return .init(language: language, isReady: false, note: error.localizedDescription) }
        }
    }

    /// Blocks until the script has ended and its folder is gone. Call it away from the main thread.
    /// - `progress` gets the script's own copy after every change.
    /// - While `isHeld` is true, the script waits for its next answer. `cancelled` still works.
    public static func runConfined(text: String, language: ScriptLanguage, label: String, snapshot: DocumentSnapshot, selection: SelectionState,
                                   services: AutomationServices, tools: (any ScriptTools)? = nil, limits: ScriptLimits = .init(), libraries: URL,
                                   environment: [String: String] = ProcessInfo.processInfo.environment,
                                   approve: ScriptSession.Approval,
                                   output: (Stream, Data) -> Void = { _, _ in },
                                   progress: @escaping (DocumentSnapshot, SelectionState) -> Void = { _, _ in },
                                   isHeld: @escaping () -> Bool = { false }, cancelled: @escaping () -> Bool = { false }) throws -> ConfinedRun {
        let chain = try Toolchain(language, environment)
        let folder = try ScriptFolder()
        defer { folder.remove() }
        try Data(text.utf8).write(to: folder.url.appending(path: language.fileName))
        let sandbox = Sandbox(folder: folder.url, libraries: Sandbox.real(libraries), roots: chain.roots)

        var log = ScriptLog(limit: limits.outputBytes)
        func note(_ stream: Stream, _ data: Data) {
            output(stream, data)
            log.add(stream, data)
        }
        let watch = Watch(limits: limits, folder: folder.url, isHeld: isHeld, cancelled: cancelled, progress: progress)

        func ended(_ result: ScriptResult) -> ConfinedRun {
            let printed = log.text
            var line: Int?
            if case .failed = result {
                line = ScriptReport.line(in: log.errors, file: language.fileName) ?? ScriptReport.line(in: printed, file: language.fileName)
            }
            return .init(result: result, output: printed, isCut: log.isCut, line: line)
        }

        for step in chain.build(libraries: sandbox.libraries, folder: folder.url) {
            let status = try build(sandbox.program(step, for: .building), output: note, watch: watch)
            if let early = watch.ending { return ended(early) }
            guard status == 0 else { return ended(.failed(status: status)) }
        }
        let start = chain.start(libraries: sandbox.libraries, folder: folder.url)
        let result = try run({ try sandbox.program(start, for: .running(socket: $0)) }, snapshot: snapshot, selection: selection, label: label,
                             services: services, tools: tools, needs: ScriptNeeds(text: text, language: language), approve: approve, output: note, watch: watch)
        return ended(result)
    }

    /// Runs a compiler and returns its exit status.
    private static func build(_ program: ScriptProgram, output: (Stream, Data) -> Void, watch: Watch) throws -> Int32 {
        let child = try ScriptProcess(program)
        defer { child.end() }
        watch.group = child.group
        var streams: [(fd: Int32, kind: Stream)] = [(child.error, .error), (child.output, .output)]
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while !child.hasEnded, !watch.shouldEnd() {
            var waits = streams.map { pollfd(fd: $0.fd, events: Int16(POLLIN), revents: 0) }
            guard Darwin.poll(&waits, nfds_t(waits.count), 50) > 0 else { continue }
            for index in streams.indices.reversed() where waits[index].revents != 0 {
                let count = Darwin.read(streams[index].fd, &chunk, chunk.count)
                if count > 0 { output(streams[index].kind, Data(chunk[..<count])) }
                else if count == 0 || (errno != EINTR && errno != EAGAIN) { streams.remove(at: index) }
            }
        }
        for stream in streams.reversed() {
            while case let count = Darwin.read(stream.fd, &chunk, chunk.count), count > 0 { output(stream.kind, Data(chunk[..<count])) }
        }
        return child.status
    }
}

/// Decides when a run has to end, and keeps it waiting while it is on hold.
final class Watch {
    /// The process group whose memory counts.
    var group: pid_t?
    private let limits: ScriptLimits?
    private let folder: URL?
    private var nextMeasure = ContinuousClock.now
    private let isHeld: () -> Bool
    private let cancelled: () -> Bool
    let progress: (DocumentSnapshot, SelectionState) -> Void
    private var used = Duration.zero
    private var last = ContinuousClock.now
    private(set) var ending: ScriptResult?

    init(limits: ScriptLimits? = nil, folder: URL? = nil, isHeld: @escaping () -> Bool = { false }, cancelled: @escaping () -> Bool,
         progress: @escaping (DocumentSnapshot, SelectionState) -> Void = { _, _ in }) {
        self.limits = limits
        self.folder = folder
        self.isHeld = isHeld
        self.cancelled = cancelled
        self.progress = progress
    }

    func shouldEnd() -> Bool {
        guard ending == nil else { return true }
        let now = ContinuousClock.now
        if !isHeld() { used += now - last }
        last = now
        if cancelled() { ending = .stopped } else if let limits {
            if used > .seconds(min(limits.seconds, 1e6)) { ending = .outOfTime } else if now >= nextMeasure {
                if memory > limits.memoryBytes { ending = .outOfMemory } else if folderSize > limits.folderBytes { ending = .outOfSpace }
                nextMeasure = .now + .milliseconds(250)
            }
        }
        return ending != nil
    }

    private var memory: Int {
        guard let group else { return 0 }
        var members = [pid_t](repeating: 0, count: 256)
        let count = proc_listpgrppids(group, &members, Int32(members.count * MemoryLayout<pid_t>.size))
        return members.prefix(max(0, Int(count))).reduce(0) { sum, member in
            var usage = rusage_info_v4()
            let answer = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(member, RUSAGE_INFO_V4, $0) }
            }
            return sum + (answer == 0 ? Int(clamping: usage.ri_phys_footprint) : 0)
        }
    }

    private var folderSize: Int {
        guard let folder, let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        return files.reduce(0) { $0 + ((try? ($1 as? URL)?.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0) }
    }

    /// Returns when the script may go on, or has to end.
    func waitWhileHeld() {
        while isHeld(), !shouldEnd() { usleep(20_000) }
    }

    /// The time a person takes to answer is not the script's.
    func forgetWait() { last = .now }
}

// MARK: - Folder

/// The only place a confined script can write.
private struct ScriptFolder {
    let url: URL

    init() throws {
        // The sandbox compares real paths, and the temporary folder is behind a link.
        guard let base = realpath(FileManager.default.temporaryDirectory.path, nil) else { throw Sandbox.unavailable }
        defer { free(base) }
        var template = Array((String(cString: base) + "/macpoly-script-XXXXXX").utf8CString)
        guard mkdtemp(&template) != nil else { throw Sandbox.unavailable }
        url = URL(filePath: String(decoding: template.dropLast().map(UInt8.init(bitPattern:)), as: UTF8.self), directoryHint: .isDirectory)
    }

    func remove() { try? FileManager.default.removeItem(at: url) }
}

// MARK: - Languages

/// A program and its arguments.
private struct Step {
    var program: URL
    var arguments: [String]
    var environment = [String: String]()
}

/// The installation of one language: what to start, and what it has to read.
private struct Toolchain {
    let language: ScriptLanguage
    let version: String
    /// Folders the language reads from. They hold nothing personal.
    let roots: [URL]
    private let program: URL
    private let sdk: URL?

    init(_ language: ScriptLanguage, _ environment: [String: String]) throws {
        self.language = language
        func locate(_ command: String) throws -> URL {
            guard let found = ScriptProgram.locate(command, environment) else { throw ScriptRunError.start(ScriptProgram.missing(command)) }
            return found.resolvingSymlinksInPath()
        }
        var sdk: URL?, apple = [URL]()
        if [.rust, .cpp, .c].contains(language) {
            _ = try locate("clang")
            let developer = URL(filePath: try Self.ask(URL(filePath: "/usr/bin/xcode-select"), ["-p"])).resolvingSymlinksInPath()
            let clang = ["Toolchains/XcodeDefault.xctoolchain/usr/bin/clang", "usr/bin/clang"].map { developer.appending(path: $0) }
            let kits = ["Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk", "SDKs/MacOSX.sdk"].map { developer.appending(path: $0) }
            guard let compiler = clang.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }),
                  let kit = kits.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
                throw ScriptRunError.start(ScriptProgram.missing("clang"))
            }
            (sdk, apple) = (kit, [developer])
            if language != .rust {
                program = compiler
                version = "Apple's developer tools"
                roots = apple
                self.sdk = sdk
                return
            }
        }
        self.sdk = sdk
        switch language {
        case .python:
            let python = try InstalledPython(program: locate("python3"))
            // Apple's python3 starts another program, which the sandbox would refuse to look up.
            let real = python.program.path == "/usr/bin/python3"
                ? URL(filePath: try Self.ask(URL(filePath: "/usr/bin/xcrun"), ["-f", "python3"])).resolvingSymlinksInPath() : python.program
            (program, version) = (real, python.version)
        case .typescript:
            program = try locate("node")
            version = String(try Self.ask(program, ["--version"]).drop { $0 == "v" })
            guard !Self.numbers(version).lexicographicallyPrecedes([22, 18]) else {
                throw ScriptRunError.start("TypeScript needs Node 22.18 or later. This Mac has \(version).")
            }
        case .go:
            program = try locate("go")
            version = String(try Self.ask(program, ["env", "GOVERSION"]).drop { !$0.isNumber })
            guard !Self.numbers(version).lexicographicallyPrecedes([1, 22]) else {
                throw ScriptRunError.start("Scripts need Go 1.22 or later. This Mac has \(version).")
            }
        default:
            // rustup puts a small program in front of the real compiler. It goes by the name it is called with, so the link stays.
            guard let rustc = ScriptProgram.locate("rustc", environment) else { throw ScriptRunError.start(ScriptProgram.missing("rustc")) }
            program = URL(filePath: try Self.ask(rustc, ["--print", "sysroot"])).appending(path: "bin/rustc").resolvingSymlinksInPath()
            version = Self.numbers(try Self.ask(program, ["--version"]).split(separator: " ").dropFirst().first.map(String.init) ?? "")
                .map(String.init).joined(separator: ".")
            guard !Self.numbers(version).lexicographicallyPrecedes([1, 88]) else {
                throw ScriptRunError.start("Scripts need Rust 1.88 or later. This Mac has \(version).")
            }
        }
        roots = try Self.roots(of: program, home: environment["HOME"]) + apple
    }

    /// The installation around a program, without the rest of a folder it shares with other things.
    private static func roots(of program: URL, home: String?) throws -> [URL] {
        for shared in ["/opt/homebrew", "/usr/local"] where program.path.hasPrefix(shared + "/") {
            return ["Cellar", "opt", "lib", "Frameworks"].map { URL(filePath: shared).appending(path: $0) } + (shared == "/usr/local" ? [prefix(program)] : [])
        }
        let root = prefix(program)
        let homes = [home, NSHomeDirectory()].compactMap { $0 }.map { URL(filePath: $0).resolvingSymlinksInPath() }
        // Never a folder that holds more than the language, such as the home folder.
        guard root.pathComponents.count > 2, !homes.contains(where: { ScriptSession.holds(root, $0) }) else {
            throw ScriptRunError.start("\(program.lastPathComponent) in \(program.deletingLastPathComponent().path) cannot be kept apart from your own files.")
        }
        return [root]
    }

    /// /somewhere/node/bin/node -> /somewhere/node
    private static func prefix(_ program: URL) -> URL { program.deletingLastPathComponent().deletingLastPathComponent() }

    private static func numbers(_ version: String) -> [Int] { version.split(separator: ".").prefix(3).map { Int($0.prefix { $0.isNumber }) ?? 0 } }

    /// The first line a trusted program prints.
    private static func ask(_ program: URL, _ arguments: [String]) throws -> String {
        let process = Process(), pipe = Pipe(), ended = DispatchSemaphore(value: 0)
        process.executableURL = program
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in ended.signal() }
        do { try process.run() } catch { throw ScriptRunError.start("\(program.lastPathComponent) could not be started.") }
        guard ended.wait(timeout: .now() + 10) == .success else {
            kill(process.processIdentifier, SIGKILL)
            throw ScriptRunError.start("\(program.lastPathComponent) did not answer.")
        }
        let answer = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self).split(separator: "\n").first.map(String.init)
        guard process.terminationStatus == 0, let answer else { throw ScriptRunError.start("\(program.lastPathComponent) does not work.") }
        return answer
    }

    /// The steps that turn the script into a program. None of them runs the script.
    func build(libraries: URL, folder: URL) -> [Step] {
        func library(_ path: String) -> String { libraries.appending(path: path).path }
        let file = language.fileName, c = ["-O1", "-isysroot", sdk?.path ?? "/", "-I", library("C")]
        let parts = [library("C/macpoly.c"), library("C/macpoly_commands.c")]
        switch language {
        case .python, .typescript: return []
        case .go:
            // Without cgo, building a Go program runs only Go's own tools.
            return [Step(program: program, arguments: ["build", "-o", "program", file], environment: [
                "GOROOT": Self.prefix(program).path, "GOWORK": library("Go/go.work"), "GOCACHE": folder.path + "/cache", "GOPATH": folder.path + "/go",
                "GOPROXY": "off", "GOTOOLCHAIN": "local", "GOTELEMETRY": "off", "CGO_ENABLED": "0", "GOENV": "off"])]
        case .rust:
            let linker = sdk.map { $0.path.contains(".platform/") ? "Toolchains/XcodeDefault.xctoolchain/usr/bin/clang" : "usr/bin/clang" } ?? ""
            let tools = roots.last!.appending(path: linker)
            let common = ["--edition", "2021", "-C", "opt-level=1", "-C", "linker=" + tools.path]
            let place = ["PATH": tools.deletingLastPathComponent().path + ":/usr/bin:/bin", "SDKROOT": sdk?.path ?? ""]
            return [Step(program: program, arguments: common + ["--crate-type", "rlib", "--crate-name", "macpoly", library("Rust/src/lib.rs"), "--out-dir", "."], environment: place),
                    Step(program: program, arguments: common + ["--error-format=short", "--crate-name", "script", "--extern", "macpoly=libmacpoly.rlib", file, "-o", "program"],
                         environment: place)]
        case .cpp:
            return [Step(program: program, arguments: ["-std=c17", "-c"] + c + parts),
                    Step(program: program.deletingLastPathComponent().appending(path: "clang++"),
                         arguments: ["-std=c++20", "-Wall", "-I", library("Cpp")] + c + [file, "macpoly.o", "macpoly_commands.o", "-o", "program"])]
        case .c:
            return [Step(program: program, arguments: ["-std=c17", "-Wall"] + c + [file] + parts + ["-o", "program"])]
        }
    }

    func start(libraries: URL, folder: URL) -> Step {
        let file = folder.appending(path: language.fileName).path
        switch language {
        case .python:
            // -s leaves out packages from the home folder, which it cannot read anyway.
            return Step(program: program, arguments: ["-s", file], environment: [
                "PYTHONPATH": libraries.appending(path: "Python").path, "PYTHONDONTWRITEBYTECODE": "1", "PYTHONUNBUFFERED": "1", "PYTHONUTF8": "1"])
        case .typescript:
            return Step(program: program, arguments: ["--import", libraries.appending(path: "TypeScript/register.mjs").absoluteString, file])
        default: return Step(program: folder.appending(path: "program"), arguments: [])
        }
    }
}

extension ScriptRunner {
    /// Everything a confined script may do, as one text. When a later MacPoly allows more, it reads differently.
    public static func confinedReach(_ limits: ScriptLimits = .init()) -> String {
        let nowhere = Sandbox(folder: URL(filePath: "/"), libraries: URL(filePath: "/"), roots: [])
        return [nowhere.rules(.building), nowhere.rules(.running(socket: "")), "\(limits.seconds) \(limits.outputBytes) \(limits.folderBytes) \(limits.memoryBytes)"]
            .joined(separator: "\n")
    }
}

// MARK: - Sandbox

/// What macOS lets a confined program do. Everything that is not named is refused.
private struct Sandbox {
    enum Purpose { case building, running(socket: String) }

    static let unavailable = ScriptRunError.start("macOS could not set up the script's sandbox, so it did not run.")
    private static let tool = "/usr/bin/sandbox-exec"

    let folder: URL
    let libraries: URL
    let roots: [URL]

    /// macOS compares the real path, such as /private/var, and Foundation can leave out /private.
    static func real(_ place: URL) -> URL {
        guard let path = realpath(place.path, nil) else { return place }
        defer { free(path) }
        return URL(filePath: String(cString: path))
    }

    /// The environment starts empty, because MacPoly's own can hold keys.
    func program(_ step: Step, for purpose: Purpose) throws -> ScriptProgram {
        guard FileManager.default.isExecutableFile(atPath: Self.tool) else { throw Self.unavailable }
        // Paths go in as parameters, so that no name can change the rules.
        var named = ["FOLDER": folder.path, "LIBRARIES": libraries.path]
        for (index, root) in roots.enumerated() { named["ROOT\(index)"] = root.path }
        var environment = ["HOME": folder.path, "TMPDIR": folder.path, "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8",
                           // Homebrew's Node stops when it cannot read its own settings for OpenSSL.
                           "OPENSSL_CONF": "/dev/null"]
        if case .running(let socket) = purpose {
            guard let path = realpath(socket, nil) else { throw Self.unavailable }
            defer { free(path) }
            named["SOCKET"] = String(cString: path)
        }
        environment.merge(step.environment) { _, new in new }
        let parameters = named.sorted { $0.key < $1.key }.flatMap { ["-D", "\($0.key)=\($0.value)"] }
        // No core files, and no single file above a gigabyte.
        let limited = ["-c", "ulimit -c 0; ulimit -f 2097152; exec \"$@\"", "sh", Self.tool]
        return .init(executable: URL(filePath: "/bin/sh"), arguments: limited + parameters + ["-p", rules(purpose), step.program.path] + step.arguments,
                     environment: environment, folder: folder)
    }

    /// Neither sysctl nor process-info is open, because each shows the environment of other programs, and keys often live there.
    fileprivate func rules(_ purpose: Purpose) -> String {
        let installed = roots.indices.map { "(subpath (param \"ROOT\($0)\"))" }.joined(separator: " ")
        let places = (["FOLDER", "LIBRARIES"] + roots.indices.map { "ROOT\($0)" }).map { "(path-ancestors (param \"\($0)\"))" }.joined(separator: " ")
        let common = """
            (version 1)
            (deny default)
            (import "dyld-support.sb")
            (allow sysctl-read (sysctl-name-prefix "hw.") (sysctl-name-prefix "machdep.cpu.") (sysctl-name-prefix "kern.os")
                (sysctl-name "kern.version" "kern.hostname" "kern.ngroups" "kern.argmax" "kern.maxfilesperproc" "kern.secure_kernel" "kern.usrstack64"
                    "vm.loadavg" "sysctl.proc_translated" "sysctl.name2oid"))
            (deny process-info*)
            (allow process-info* (target self))
            (allow file-read* (literal "/") (require-all (subpath "/System") (require-not (subpath "/System/Volumes"))) (subpath "/usr/lib") (subpath "/usr/share") (literal "/dev/null") (literal "/dev/urandom")
                (literal "/dev/random") (subpath "/private/var/db/timezone") (subpath "/private/etc/ssl") (subpath (param "FOLDER")) (subpath (param "LIBRARIES")) \(installed))
            (allow file-read-metadata (literal "/tmp") (literal "/var") (literal "/etc") \(places))
            (allow file-write* (subpath (param "FOLDER")) (literal "/dev/null"))
            (deny file-write-create (vnode-type SYMLINK))
            (deny file-link)

            """
        switch purpose {
        case .building:
            // Compilers start their own parts. A script cannot, so nothing outlives it.
            return common + """
                (allow process-fork)
                (allow signal (target same-sandbox))
                (allow process-exec* file-read* (subpath "/usr/bin") (subpath "/bin") \(installed))
                """
        case .running:
            return common + """
                (allow signal (target self))
                (allow process-exec* (subpath (param "FOLDER")) \(installed))
                (allow network-outbound (literal (param "SOCKET")))
                """
        }
    }
}
