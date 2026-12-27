import Foundation
import XCTest
@testable import PolyCore
import PolyAutomation

/// Real scripts in plain shell. They talk to MacPoly with nothing but printf
/// and nc, as a language without a client package would.
final class ScriptRunnerTests: XCTestCase {
    private let scene = DocumentSnapshot.makeDefault()
    private var folder = URL(filePath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private final class Output {
        var text = "", errors = ""
    }

    private func run(_ script: String, output: Output = Output(), allow: Bool = true, stopAfter: Duration? = nil) throws -> ScriptResult {
        let file = folder.appending(path: "script.sh")
        try Data(script.utf8).write(to: file)
        let program = try ScriptProgram(script: file, arguments: ["one", "two words"], libraries: nil)
        let start = ContinuousClock.now
        return try ScriptRunner.run(program, snapshot: scene, selection: .init(), label: "script", services: .init(),
            approve: { _ in allow },
            output: { stream, data in
                let text = String(decoding: data, as: UTF8.self)
                if stream == .output { output.text += text } else { output.errors += text }
            },
            cancelled: { stopAfter.map { ContinuousClock.now - start > $0 } ?? false })
    }

    private var open: String {
        #"{"jsonrpc":"2.0","id":1,"method":"session.open","params":{"token":"'$MACPOLY_TOKEN'","protocol":1,"permissions":["document.edit"]}}"#
    }
    private var rename: String {
        #"{"jsonrpc":"2.0","id":2,"method":"session.run","params":{"commands":[{"op":"object.rename","id":"\#(scene.objectOrder[0].uuidString)","name":"From shell"}]}}"#
    }
    private let finish = #"{"jsonrpc":"2.0","id":3,"method":"session.finish"}"#

    private func assertChanged(_ result: ScriptResult, file: StaticString = #filePath, line: UInt = #line) throws {
        guard case .finished(let outcome) = result else { return XCTFail("\(result)", file: file, line: line) }
        let history = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(history.commit(command: try XCTUnwrap(outcome.command)).isCommitted, file: file, line: line)
        XCTAssertEqual(history.currentSnapshot.objects[scene.objectOrder[0]]?.name, "From shell", file: file, line: line)
    }

    func testAShellScriptCanChangeAProject() throws {
        let output = Output()
        try assertChanged(try run("printf '%s\\n' '\(open)' '\(rename)' '\(finish)' | nc -U \"$MACPOLY_SOCKET\"\necho \"done $1 $2\"\necho careful >&2",
                                  output: output))
        XCTAssertTrue(output.text.contains(#""version":"#))
        XCTAssertTrue(output.text.hasSuffix("done one two words\n"))
        XCTAssertEqual(output.errors, "careful\n")
    }

    func testAFailingScriptChangesNothing() throws {
        let send = "printf '%s\\n' '\(open)' '\(rename)' '\(finish)' | nc -U \"$MACPOLY_SOCKET\" >/dev/null\n"
        for (end, status) in [("exit 3", Int32(3)), ("kill -SEGV $$", 128 + SIGSEGV)] {
            guard case .failed(let found) = try run(send + end) else { return XCTFail(end) }
            XCTAssertEqual(found, status)
        }
        guard case .nothing = try run("printf '%s\\n' '\(open)' '\(rename)' | nc -U \"$MACPOLY_SOCKET\"") else { return XCTFail("No finish") }
        guard case .nothing = try run("true") else { return XCTFail("No connection") }
    }

    func testStoppingEndsTheScriptAndWhatItStarted() throws {
        let marker = folder.appending(path: "marker").path
        // The child ignores a polite request and would outlive its parent.
        let start = ContinuousClock.now
        let result = try run("(trap '' TERM; sleep 4; touch '\(marker)') &\ntrap '' TERM\nsleep 30", stopAfter: .milliseconds(300))
        guard case .stopped = result else { return XCTFail("\(result)") }
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(3))
        Thread.sleep(forTimeInterval: 4)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker))
    }

    func testOnlyOneClientWithTheTokenIsAccepted() throws {
        let output = Output()
        let guess = open.replacingOccurrences(of: "'$MACPOLY_TOKEN'", with: "guess")
        guard case .nothing = try run("printf '%s\\n' '\(guess)' '\(open)' '\(rename)' '\(finish)' | nc -U \"$MACPOLY_SOCKET\"", output: output) else {
            return XCTFail("A wrong token ends the session")
        }
        XCTAssertTrue(output.text.contains("not_permitted"))
        XCTAssertFalse(output.text.contains("revision"))
        // The first client keeps the only place, and the socket is gone.
        try assertChanged(try run("""
            (printf '%s\\n' '\(open)' '\(rename)'; sleep 1; printf '%s\\n' '\(finish)') | nc -U "$MACPOLY_SOCKET" >/dev/null &
            sleep 0.5
            if [ -e "$MACPOLY_SOCKET" ] || printf '%s\\n' '\(open)' | nc -U "$MACPOLY_SOCKET"; then exit 9; fi
            wait
            """))
    }

    func testTheConnectionIsPrivateAndRemoved() throws {
        let output = Output()
        guard case .nothing = try run("stat -f '%Lp' \"$MACPOLY_SOCKET\" \"$(dirname \"$MACPOLY_SOCKET\")\"\necho \"$MACPOLY_SOCKET\"", output: output) else {
            return XCTFail()
        }
        let lines = output.text.split(separator: "\n")
        XCTAssertEqual(lines.prefix(2), ["600", "700"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: URL(filePath: String(lines[2])).deletingLastPathComponent().path))
    }

    func testRefusedPermissionsAndNoise() throws {
        let output = Output()
        guard case .nothing = try run("printf '%s\\n' '\(open)' '\(rename)' '\(finish)' | nc -U \"$MACPOLY_SOCKET\"", output: output, allow: false) else {
            return XCTFail()
        }
        XCTAssertTrue(output.text.contains("not_permitted"))
        // Much output and a flood on the connection neither block nor crash.
        let noise = Output()
        guard case .nothing = try run("yes line | head -c 3000000\nhead -c 30000000 /dev/zero | nc -U \"$MACPOLY_SOCKET\" || true", output: noise) else {
            return XCTFail()
        }
        XCTAssertEqual(noise.text.utf8.count, 3_000_000)
    }

    /// A stand-in that answers like a Python program.
    private func fake(_ name: String, _ body: String) throws -> URL {
        let file = folder.appending(path: name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file
    }

    func testFindsEveryPython() throws {
        let first = try fake("bin/python3", "echo Python 3.12.1")
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "bin/python3.12"), withDestinationURL: first)
        for (name, version) in [("3.10", "3.10.2"), ("3.14", "3.14.0rc1"), ("3.8", "3.8.9")] { _ = try fake("bin/python\(name)", "echo Python \(version)") }
        for name in ["python3-config", "python3.12-intel64"] { _ = try fake("bin/\(name)", "echo Python 3.13.0") }
        let all = InstalledPython.all(environment: ["PATH": folder.appending(path: "bin").path])
        let mine = all.filter { $0.program.path.hasPrefix(folder.path) }
        // The usual one leads. The rest are newest first, and links and old versions are left out.
        XCTAssertEqual(all.first?.version, "3.12.1")
        XCTAssertEqual(mine.map(\.version), ["3.12.1", "3.14.0rc1", "3.10.2"])
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertEqual(mine[0].title, "Python 3.12.1")
    }

    func testChecksAChosenPython() throws {
        for (body, word) in [("echo Python 3.8.1", "3.9 or later"), ("echo hello", "not a Python"), ("exit 1", "not a Python"), ("sleep 20", "did not answer")] {
            let program = try fake("odd", body)
            XCTAssertThrowsError(try InstalledPython(program: program, limit: 1)) { XCTAssertTrue($0.localizedDescription.contains(word), "\($0)") }
        }
        let program = try fake("studio/bin/python3", "echo Python 3.13.2")
        try Data().write(to: folder.appending(path: "studio/pyvenv.cfg"))
        XCTAssertEqual(try InstalledPython(program: program).title, "Python 3.13.2 (studio)")
        // The choice wins over the file's own first line, and only for Python files.
        let script = try fake("tool.py", "true"), shell = try fake("tool.sh", "true")
        let run = try ScriptProgram(script: script, arguments: ["a"], libraries: nil, python: program)
        XCTAssertEqual(run.executable.path, program.path)
        XCTAssertEqual(run.arguments, [script.path, "a"])
        XCTAssertEqual(try ScriptProgram(script: shell, libraries: nil, python: program).executable.path, shell.path)
        try FileManager.default.removeItem(at: program)
        XCTAssertThrowsError(try ScriptProgram(script: script, libraries: nil, python: program)) {
            XCTAssertTrue($0.localizedDescription.contains("no longer"))
        }
    }

    func testStartingFiles() throws {
        let file = folder.appending(path: "tool.py"), odd = folder.appending(path: "tool.xyz")
        for url in [file, odd] { try Data("x".utf8).write(to: url) }
        let home = ["PATH": "/usr/bin:/bin", "HOME": "/"]
        let libraries = URL(filePath: "/Library/Scripting")
        XCTAssertThrowsError(try ScriptProgram(script: odd, libraries: nil, environment: home)) {
            XCTAssertTrue($0.localizedDescription.contains(".xyz"))
        }
        XCTAssertThrowsError(try ScriptProgram(script: folder.appending(path: "missing.py"), libraries: nil))
        XCTAssertThrowsError(try ScriptProgram(script: folder, libraries: nil))
        let python = try ScriptProgram(script: file, arguments: ["a"], libraries: libraries, environment: home)
        XCTAssertEqual(python.executable.lastPathComponent, "python3")
        XCTAssertEqual(python.arguments, [file.path, "a"])
        XCTAssertEqual(python.environment["PYTHONPATH"], "/Library/Scripting/Python")
        XCTAssertTrue(python.environment["PATH"]?.hasSuffix("/usr/bin:/bin:/usr/sbin:/sbin") == true)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: odd.path)
        XCTAssertEqual(try ScriptProgram(script: odd, libraries: nil, environment: home).executable.lastPathComponent, "tool.xyz")
        // Compiled files never run as they are, even on a disk where every file is executable.
        let source = try fake("tool.c", "")
        let compiled = try ScriptProgram(script: source, arguments: ["a"], libraries: libraries, environment: home)
        XCTAssertEqual(compiled.executable.path, "/bin/sh")
        XCTAssertEqual(compiled.arguments, ["/Library/Scripting/compile.sh", source.path, "a"])
        // The file is executable but names no program.
        XCTAssertThrowsError(try ScriptRunner.run(ScriptProgram(script: odd, libraries: nil), snapshot: scene, selection: .init(), label: "x",
            services: .init(), approve: { _ in true }, output: { _, _ in }, cancelled: { false }))
    }
}
