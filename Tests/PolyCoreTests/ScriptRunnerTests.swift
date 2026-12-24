import Foundation
import XCTest
@testable import PolyCore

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
        // The file is executable but names no program.
        XCTAssertThrowsError(try ScriptRunner.run(ScriptProgram(script: odd, libraries: nil), snapshot: scene, selection: .init(), label: "x",
            services: .init(), approve: { _ in true }, output: { _, _ in }, cancelled: { false }))
    }
}
