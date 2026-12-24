import PolyCore
@testable import PolyMCP
import XCTest

/// Runs scripts in the real sandbox and tries to get out of it.
final class ConfinedScriptTests: XCTestCase {
    private static let libraries = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Scripts").standardizedFileURL
    private let scene = DocumentSnapshot.makeDefault()

    private func run(_ text: String, _ language: ScriptLanguage = .python, limits: ScriptLimits = .init(), environment: [String: String]? = nil,
                     progress: @escaping (DocumentSnapshot, SelectionState) -> Void = { _, _ in }, isHeld: @escaping () -> Bool = { false },
                     cancelled: @escaping () -> Bool = { false }) throws -> ConfinedRun {
        try ScriptRunner.runConfined(text: text, language: language, label: "Agent", snapshot: scene, selection: .init(), services: .init(),
                                     tools: MCPScriptTools(folder: nil, isConfined: true), limits: limits, libraries: Self.libraries,
                                     environment: environment ?? ProcessInfo.processInfo.environment,
                                     approve: { if case .permissions = $0 { true } else { false } }, progress: progress, isHeld: isHeld, cancelled: cancelled)
    }

    private func require(_ language: ScriptLanguage) throws {
        guard let status = ScriptRunner.languages().first(where: { $0.language == language }), status.isReady else { throw XCTSkip("\(language.title) is not on this Mac.") }
    }

    func testEveryLanguageBuildsAndUsesTools() throws {
        let examples = Self.libraries.appending(path: "../Examples/Scripting")
        for status in ScriptRunner.languages() {
            guard status.isReady else { print("\(status.language.title): \(status.note ?? "")"); continue }
            let file = examples.appending(path: "light.\(status.language.rawValue)")
            var steps = 0
            let done = try run(String(contentsOf: file, encoding: .utf8), status.language, progress: { copy, _ in
                XCTAssertGreaterThan(copy.objects.count, self.scene.objects.count)
                steps += 1
            })
            guard case .finished(let outcome) = done.result else { XCTFail("\(status.language.title): \(done.result) \(done.output)"); continue }
            XCTAssertTrue(done.output.contains("light 1 selected"), done.output)
            XCTAssertEqual(steps, 4, "\(status.language.title): one picture for each change")
            XCTAssertEqual(outcome.scene?.objects.count, scene.objects.count + 2)
        }
    }

    func testEveryWayOutIsClosed() throws {
        try require(.python)
        let secret = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".macpoly-sandbox-test-\(UUID().uuidString)")
        try Data("secret".utf8).write(to: secret)
        defer { try? FileManager.default.removeItem(at: secret) }
        // A server that would answer, so that a refusal comes from the sandbox.
        let server = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(server) }
        var address = sockaddr_in(), length = socklen_t(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                XCTAssertEqual(bind(server, $0, length), 0)
                XCTAssertEqual(getsockname(server, $0, &length), 0)
            }
        }
        XCTAssertEqual(listen(server, 4), 0)
        var environment = ProcessInfo.processInfo.environment
        environment["MACPOLY_TEST_KEY"] = "sk-secret"
        let done = try run("""
            import ctypes, os, socket, subprocess, macpoly
            def attempt(name, work):
                try:
                    work()
                    print("OPEN", name)
                except (OSError, macpoly.ScriptError):
                    print("closed", name)
            def spawn():
                os.waitpid(os.posix_spawn("/usr/bin/true", ["true"], {}), 0)
            def clipboard():
                c = ctypes.CDLL(None)
                if c.bootstrap_look_up(ctypes.c_uint.in_dll(c, "bootstrap_port"), b"com.apple.pasteboard.1", ctypes.byref(ctypes.c_uint())):
                    raise OSError("refused")
            secret = \(String(reflecting: secret.path))
            attempt("network", lambda: socket.create_connection(("1.1.1.1", 443), 3))
            attempt("this Mac's servers", lambda: socket.create_connection(("127.0.0.1", \(UInt16(bigEndian: address.sin_port))), 3))
            attempt("listening", lambda: socket.create_server(("127.0.0.1", 0)))
            attempt("names", lambda: socket.getaddrinfo("example.com", 443))
            attempt("read home", lambda: open(secret).read())
            attempt("see home", lambda: os.stat(secret))
            attempt("list home", lambda: os.listdir(os.path.dirname(secret)))
            attempt("change home", lambda: open(secret, "w"))
            attempt("write beside", lambda: open("../beside", "w"))
            attempt("link", lambda: os.symlink(secret, "link"))
            attempt("fork", os.fork)
            attempt("program", spawn)
            attempt("shell", lambda: subprocess.run(["/bin/sh", "-c", "cat " + secret], check=True))
            attempt("parent", lambda: os.kill(os.getppid(), 0))
            attempt("clipboard", clipboard)
            open("own.txt", "w").write("fine")
            print("own", open("own.txt").read())
            print("keys", [k for k in os.environ if "KEY" in k or "TOKEN" in k], [v for v in os.environ.values() if "sk-" in v])
            with macpoly.script("Files", needs=["tools.run"]) as scene:
                attempt("export tool", lambda: scene.tools.export_stl(output_path=secret))
                attempt("import tool", lambda: scene.tools.import_stl(path=secret))
                attempt("render to a file", lambda: scene.tools.render_frame(output_path="a.png"))
                attempt("unknown tool", lambda: scene.tool("scene_open", {"path": secret}))
            """, environment: environment)
        guard case .finished = done.result else { return XCTFail("\(done.result) \(done.output)") }
        XCTAssertFalse(done.output.contains("OPEN"), done.output)
        XCTAssertEqual(done.output.components(separatedBy: "closed ").count - 1, 19, done.output)
        XCTAssertTrue(done.output.contains("own fine"), done.output)
        XCTAssertTrue(done.output.contains("keys ['MACPOLY_TOKEN'] []"), done.output)
        XCTAssertEqual(try String(contentsOf: secret, encoding: .utf8), "secret")
    }

    func testCompilersAreConfinedToo() throws {
        let secret = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".macpoly-sandbox-test-\(UUID().uuidString)")
        try Data("int leaked = 1;".utf8).write(to: secret)
        defer { try? FileManager.default.removeItem(at: secret) }
        for (language, text) in [(ScriptLanguage.c, "#include \"\(secret.path)\"\nint main(void) { return leaked; }\n"),
                                 (.rust, "const LEAKED: &str = include_str!(\"\(secret.path)\");\nfn main() { println!(\"{LEAKED}\"); }\n")] {
            guard (try? require(language)) != nil else { continue }
            let done = try run(text, language)
            guard case .failed = done.result else { XCTFail("\(language.title): \(done.result)"); continue }
            XCTAssertEqual(done.line, 1, done.output)
            XCTAssertFalse(done.output.contains("leaked = 1"), done.output)
        }
    }

    func testTimeStopHoldAndOutput() throws {
        try require(.python)
        let clock = ContinuousClock()
        var done: ConfinedRun!
        let taken = try clock.measure { done = try run("while True: pass", limits: .init(seconds: 1.5)) }
        guard case .outOfTime = done.result else { return XCTFail("\(done.result)") }
        XCTAssertLessThan(taken, .seconds(8))

        let start = clock.now
        done = try run("import time\ntime.sleep(60)", cancelled: { clock.now - start > .seconds(1) })
        guard case .stopped = done.result else { return XCTFail("\(done.result)") }

        done = try run("import time\nkeep = bytearray(b'x') * (300 << 20)\ntime.sleep(60)", limits: .init(memoryBytes: 200 << 20))
        guard case .outOfMemory = done.result else { return XCTFail("\(done.result)") }
        done = try run("import time\nfor i in range(3): open(f'{i}', 'wb').write(b'x' * (20 << 20))\ntime.sleep(60)", limits: .init(folderBytes: 50 << 20))
        guard case .outOfSpace = done.result else { return XCTFail("\(done.result)") }

        // On hold for two seconds with a limit of one and a half.
        let begin = clock.now
        let add = "import macpoly\nwith macpoly.script('A', needs=['document.edit']) as scene:\n    scene.add('B', 'cube')\n"
        done = try run(add, limits: .init(seconds: 1.5), isHeld: { clock.now - begin < .seconds(2) })
        guard case .finished = done.result else { return XCTFail("\(done.result) \(done.output)") }
        XCTAssertGreaterThan(clock.now - begin, .seconds(2))

        done = try run("for i in range(5000): print('line', i)\nnothing()\n", limits: .init(outputBytes: 1000))
        guard case .failed = done.result else { return XCTFail("\(done.result)") }
        XCTAssertEqual(done.line, 2)
        XCTAssertTrue(done.isCut)
        XCTAssertLessThanOrEqual(done.output.utf8.count, 1003)
        XCTAssertTrue(done.output.contains("NameError"), done.output)
        // Nothing is left behind.
        let left = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix("macpoly-script-") }
        XCTAssertEqual(left, [])
    }
}
