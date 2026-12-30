import PolyCore
import PolyAutomation
@testable import PolyMCP
import XCTest

/// Runs scripts in the real sandbox and tries to get out of it.
final class ConfinedScriptTests: XCTestCase {
    fileprivate static let libraries = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Scripts").standardizedFileURL
    private let scene = DocumentSnapshot.makeDefault()

    private func run(_ text: String, _ language: ScriptLanguage = .python, limits: ScriptLimits = .init(), environment: [String: String]? = nil, libraries: URL = ConfinedScriptTests.libraries,
                     progress: @escaping (DocumentSnapshot, SelectionState) -> Void = { _, _ in }, isHeld: @escaping () -> Bool = { false },
                     cancelled: @escaping () -> Bool = { false }) throws -> ConfinedRun {
        try ScriptRunner.runConfined(text: text, language: language, label: "Agent", snapshot: scene, selection: .init(), services: .init(),
                                     tools: MCPScriptTools(folder: nil, isConfined: true), limits: limits, libraries: libraries,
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
                XCTAssertEqual(Darwin.bind(server, $0, length), 0)
                XCTAssertEqual(getsockname(server, $0, &length), 0)
            }
        }
        XCTAssertEqual(listen(server, 4), 0)
        // Another program with a key in its environment. macOS hides those of its own programs, so the marker is read from here first.
        let marker = "marker-\(UUID().uuidString)", other = Process()
        other.executableURL = URL(filePath: "/usr/bin/env")
        other.arguments = ["python3", "-c", "import time; print(1, flush=True); time.sleep(60)"]
        other.environment = ["PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin", "MACPOLY_TEST_KEY": marker]
        let ready = Pipe()
        other.standardOutput = ready
        try other.run()
        defer { other.terminate() }
        _ = ready.fileHandleForReading.availableData
        var name = [CTL_KERN, KERN_PROCARGS2, other.processIdentifier], size = 1 << 20
        var bytes = [UInt8](repeating: 0, count: size)
        XCTAssertEqual(sysctl(&name, 3, &bytes, &size, nil, 0), 0)
        XCTAssertNotNil(Data(bytes.prefix(size)).range(of: Data(marker.utf8)), "Without the sandbox the marker can be read")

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
            c = ctypes.CDLL(None)
            def kernel(*name):
                size = ctypes.c_size_t(1 << 20)
                if c.sysctl((ctypes.c_int * len(name))(*name), len(name), ctypes.create_string_buffer(size.value), ctypes.byref(size), None, 0):
                    raise OSError("refused")
            def ask(work, *settings):
                if work(*settings) <= 0:
                    raise OSError("refused")
            other, text = \(other.processIdentifier), ctypes.create_string_buffer(4096)
            secret = \(String(reflecting: secret.path))
            attempt("another program's environment", lambda: kernel(1, 49, other))
            attempt("MacPoly's environment", lambda: kernel(1, 49, os.getppid()))
            attempt("list of programs", lambda: kernel(1, 14, 0))
            attempt("program numbers", lambda: ask(c.proc_listallpids, (ctypes.c_int * 9999)(), 39996))
            attempt("where a program is", lambda: ask(c.proc_pidpath, other, text, 4096))
            attempt("list disks", lambda: os.listdir("/Volumes"))
            attempt("list the data disk", lambda: os.listdir("/System/Volumes/Data"))
            attempt("read home another way", lambda: open("/System/Volumes/Data" + secret).read())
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
        XCTAssertEqual(done.output.components(separatedBy: "closed ").count - 1, 27, done.output)
        XCTAssertTrue(done.output.contains("own fine"), done.output)
        XCTAssertTrue(done.output.contains("keys ['MACPOLY_TOKEN'] []"), done.output)
        XCTAssertEqual(try String(contentsOf: secret, encoding: .utf8), "secret")
    }

    /// macOS runs an app straight from a download out of a place like this, whose real path starts with /private.
    func testLibraryInATemporaryPlaceIsFound() throws {
        try require(.python)
        let place = FileManager.default.temporaryDirectory.appending(path: "libraries-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: place) }
        try FileManager.default.copyItem(at: Self.libraries.appending(path: "Python"), to: place.appending(path: "Python"))
        let done = try run("import macpoly\nprint('found it')\n", libraries: place)
        XCTAssertTrue(done.output.contains("found it"), done.output)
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
        // The error comes first here, and a flood of other output after it.
        done = try run("import sys, traceback\ntry: nothing()\nexcept NameError: traceback.print_exc()\nsys.stderr.flush()\n"
                       + "for i in range(5000): print('line', i)\nsys.exit(1)\n", limits: .init(outputBytes: 1000))
        guard case .failed = done.result else { return XCTFail("\(done.result)") }
        XCTAssertEqual(done.line, 2, done.output)
        XCTAssertTrue(done.output.contains("NameError"), done.output)
        XCTAssertTrue(done.output.contains("line 4999"), done.output)
        // Nothing is left behind.
        done = try run("import os\nprint(os.getcwd(), end='')")
        XCTAssertTrue(done.output.contains("/macpoly-script-"), done.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: done.output), done.output)
    }

    func testStudioPhotoSettingsKeepScenePictureNames() throws {
        let settings = Data(#"{"character":"Study","frontPhoto":"Front view","profilePhoto":"Side view"}"#.utf8)
        let prepared = try MCPScriptTools(folder: nil).prepare("character_studio_edit", settings: settings)
        let result = try JSONDecoder().decode(JSONValue.self, from: prepared.settings)
        XCTAssertEqual(result["profilePhoto"], .string("Side view"))
        XCTAssertEqual(result["frontPhoto"], .string("Front view"))
        XCTAssertTrue(prepared.folders.isEmpty)
    }

    /// A setting that names a file must be known, or a confined script could use it.
    func testEverySettingThatNamesAFileIsKnown() {
        let known = MCPScriptTools.fileSettings.union(MCPScriptTools.folderSettings).union(MCPScriptTools.nameSettings)
        // The outline of a lathe, and the shape of a wire or spline.
        let others: Set<String> = ["profile", "profileSegments", "profileSides", "profileObject", "profilePoints", "profileOpen", "profileScale"]
        func check(_ value: JSONValue, _ tool: String, depth: Int) {
            if case .array(let parts) = value { return parts.forEach { check($0, tool, depth: depth) } }
            guard let parts = value.objectValue else { return }
            for (name, setting) in parts["properties"]?.objectValue ?? [:] {
                let word = name.lowercased(), kind = setting["type"]?.stringValue
                let isText = kind == "string" || (kind == "array" && setting["items"]?["type"]?.stringValue == "string")
                // "profilePhoto" contains "file" but selects a scene picture by name or ID.
                let picture = tool == "character_studio_edit" && depth == 0 && name == "profilePhoto"
                if !picture, ["path", "file", "folder", "directory"].contains(where: word.contains), !others.contains(name), kind != "array" || word != "path" {
                    XCTAssertTrue(depth == 0 && isText && known.contains(name), "\(tool) has '\(name)', which MCPScriptTools does not check")
                }
                check(setting, tool, depth: depth + 1)
            }
            for (key, part) in parts where key != "properties" { check(part, tool, depth: depth + 1) }
        }
        for schema in MCPScriptTools.schemas { check(schema.inputSchema, schema.name, depth: 0) }
    }
}
