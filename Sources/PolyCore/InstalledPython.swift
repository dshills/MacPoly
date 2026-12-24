import Foundation

/// One Python on this Mac that can run scripts.
public struct InstalledPython: Sendable, Hashable, Identifiable {
    /// The Python library of MacPoly needs this version or a later one.
    public static let oldest = [3, 9]

    public let program: URL
    public let version: String
    /// Who installed it, such as Homebrew. Nil when the path does not say.
    public let source: String?
    public var id: String { program.path }

    /// "Python 3.15.3 (Homebrew)"
    public var title: String { "Python \(version)" + (source.map { " (\($0))" } ?? "") }

    /// Asks a program for its version. Waits up to `limit` seconds, so call it away from the main thread.
    public init(program: URL, limit: Double = 5) throws {
        let name = program.lastPathComponent
        let process = Process(), pipe = Pipe(), ended = DispatchSemaphore(value: 0)
        process.executableURL = program
        process.arguments = ["--version"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in ended.signal() }
        do { try process.run() } catch { throw ScriptRunError.start("\(name) could not be started.") }
        guard ended.wait(timeout: .now() + limit) == .success else {
            kill(process.processIdentifier, SIGKILL)
            throw ScriptRunError.start("\(name) did not answer.")
        }
        // The answer is one short line, which fits in the pipe.
        let answer = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        guard process.terminationStatus == 0, answer.count == 2, answer[0] == "Python" else {
            throw ScriptRunError.start("\(name) is not a Python program.")
        }
        version = String(answer[1])
        let numbers = Self.numbers(version)
        guard numbers.count > 1, !numbers.lexicographicallyPrecedes(Self.oldest) else {
            throw ScriptRunError.start("Scripts need Python 3.9 or later. \(name) is version \(version).")
        }
        // One way to write each path, so equal programs compare equal.
        self.program = URL(filePath: program.path)
        source = Self.source(program)
    }

    /// The one that runs scripts when nobody chose, first. The others follow, newest first.
    public static func all(environment: [String: String] = ProcessInfo.processInfo.environment) -> [InstalledPython] {
        let standard = ScriptProgram.locate("python3", environment)?.path
        var seen = Set<String>(), programs = [URL]()
        for folder in ScriptProgram.places(environment) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            // The plain name first, because python3 and python3.15 are often the same program.
            for name in names.sorted() where name.wholeMatch(of: /python3(\.\d+)?/) != nil {
                let program = URL(filePath: folder).appending(path: name)
                guard ScriptProgram.canStart(program), seen.insert(program.resolvingSymlinksInPath().path).inserted else { continue }
                programs.append(program)
            }
        }
        let found = programs.compactMap { try? InstalledPython(program: $0) }
        return found.filter { $0.program.path == standard }
            + found.filter { $0.program.path != standard }.sorted { numbers($1.version).lexicographicallyPrecedes(numbers($0.version)) }
    }

    private static func numbers(_ version: String) -> [Int] {
        version.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
    }

    private static func source(_ program: URL) -> String? {
        // A virtual environment is named after its folder, and its programs are links to another Python.
        let home = program.deletingLastPathComponent().deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: home.appending(path: "pyvenv.cfg").path) { return home.lastPathComponent }
        let path = program.resolvingSymlinksInPath().path
        if path.contains("/Cellar/") { return "Homebrew" }
        if path.hasPrefix("/usr/bin/") || path.hasPrefix("/Library/Developer/") || path.contains(".app/Contents/Developer/") { return "Apple" }
        if path.hasPrefix("/Library/Frameworks/Python.framework/") { return "python.org" }
        return nil
    }
}
