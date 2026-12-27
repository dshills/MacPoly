import PolyCore
import PolyAutomation
@testable import PolyMCP
import XCTest

/// Follows an agent's script from the question to the project, in the real sandbox.
@MainActor
final class AgentScriptTests: XCTestCase {
    private static let libraries = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Scripts").standardizedFileURL
    private let scene = DocumentSnapshot.makeDefault()
    private var applied: ScriptOutcome?

    private static func python(_ body: String) -> AgentScript {
        AgentScript(text: "import macpoly, time\nwith macpoly.script(\"Balls\", needs=[\"document.edit\"]) as scene:\n    \(body)\n", language: .python, label: "Balls")
    }

    private func start(_ run: AgentScriptRun) throws {
        guard ScriptRunner.languages().contains(where: { $0.language == .python && $0.isReady }) else { throw XCTSkip("There is no Python on this Mac.") }
        run.start(on: scene, selection: .init(), services: .init(), libraries: Self.libraries) { outcome in
            self.applied = outcome
            return ("Added 1 object.", ["Moved Cube"])
        }
    }

    private func end(_ run: AgentScriptRun) async throws -> AgentScriptReport {
        for _ in 0..<600 where !run.report.isOver { try await Task.sleep(for: .milliseconds(50)) }
        return run.report
    }

    func testNothingRunsBeforeTheAnswer() async throws {
        let run = AgentScriptRun(Self.python("scene.add('Ball', 'sphere')"))
        XCTAssertEqual(run.report.state, .asking)
        run.decline()
        XCTAssertEqual(run.report.state, .declined)
        // A late yes changes nothing.
        try start(run)
        XCTAssertEqual(run.report.state, .declined)
        XCTAssertNil(applied)
    }

    func testAQuestionThatWasTakenBackCannotStart() async throws {
        let run = AgentScriptRun(Self.python("scene.add('Ball', 'sphere')"))
        run.stop()
        XCTAssertEqual(run.report.state, .stopped)
        try start(run)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(run.report.state, .stopped)
        XCTAssertNil(applied)
    }

    func testTheCopyIsShownAndThenApplied() async throws {
        let run = AgentScriptRun(Self.python("for i in range(4):\n        scene.add(f'Ball {i}', 'sphere')\n        time.sleep(0.2)\n    print('made 4')"))
        var shown = [Int?]()
        run.draftChanged = { [unowned run] in shown.append(run.draft?.objects.count) }
        try start(run)
        let report = try await end(run)
        XCTAssertEqual(report.state, .done, "\(report)")
        XCTAssertEqual(report.personChanged, ["Moved Cube"])
        XCTAssertTrue(report.output.contains("made 4"))
        XCTAssertGreaterThan(shown.count, 2)
        XCTAssertEqual(shown.last, .some(nil), "The copy has to leave the canvas at the end.")
        XCTAssertNotNil(applied)
    }

    func testHoldingAndStopping() async throws {
        let run = AgentScriptRun(Self.python("for i in range(200):\n        scene.add(f'Ball {i}', 'sphere')\n        time.sleep(0.05)"))
        var count = 0
        run.draftChanged = { [unowned run] in count = run.draft?.objects.count ?? count }
        try start(run)
        for _ in 0..<200 where count == 0 { try await Task.sleep(for: .milliseconds(50)) }
        run.isHeld = true
        try await Task.sleep(for: .milliseconds(500))
        let held = count
        XCTAssertEqual(run.report.state, .held)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(count, held, "Nothing may change while the script is held.")
        run.stop()
        let report = try await end(run)
        XCTAssertEqual(report.state, .stopped)
        XCTAssertNil(applied)
        XCTAssertNil(run.draft)
    }

    func testAFinishedScriptWaitsWhileItIsHeld() async throws {
        let run = AgentScriptRun(Self.python("scene.add('Ball', 'sphere')"))
        run.isHeld = true
        try start(run)
        try await Task.sleep(for: .seconds(2))
        XCTAssertNil(applied)
        run.isHeld = false
        let report = try await end(run)
        XCTAssertEqual(report.state, .done, "\(report)")
    }

    func testAScriptGetsNothingBeyondTheYes() async throws {
        let more = AgentScript(text: "import macpoly\nwith macpoly.script(\"T\", needs=[\"document.edit\", \"material.edit\"]) as scene:\n    scene.add('Ball', 'sphere')\n", language: .python, label: "T")
        let run = AgentScriptRun(more, approved: [.edit])
        try start(run)
        let report = try await end(run)
        XCTAssertEqual(report.state, .failed, "\(report)")
        XCTAssertTrue(report.output.contains("not allowed to use") && report.output.contains("material.edit"), report.output)
        XCTAssertNil(applied)
    }

    func testAProjectThatMovedOnIsLeftAlone() async throws {
        let run = AgentScriptRun(Self.python("scene.add('Ball', 'sphere')"))
        guard ScriptRunner.languages().contains(where: { $0.language == .python && $0.isReady }) else { throw XCTSkip("There is no Python on this Mac.") }
        run.start(on: scene, selection: .init(), services: .init(), libraries: Self.libraries) { _ in throw ScriptError(.projectChanged, "The project changed.") }
        let report = try await end(run)
        XCTAssertEqual(report.state, .failed)
        XCTAssertTrue(report.message.contains("The project changed."), report.message)
    }

    func testHiddenLettersAreFound() {
        XCTAssertNil(AgentScript.hidden(in: "x = 1\n\t# Grüße, 椅子 ❤️\r\n"))
        for bad in ["a\u{202E}b", "a\u{200B}b", "a\u{0}b", "a\u{3164}b", "a\u{2028}b", "a\u{E0041}b"] {
            XCTAssertNotNil(AgentScript.hidden(in: bad), bad.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " "))
        }
    }

    func testWithoutAWindowScriptsAreRefused() async {
        let registry = MCPToolRegistry(host: InMemoryMCPDocumentHost(initialSnapshot: scene), renderEngine: MCPRenderEngine())
        let reply = await registry.callTool(name: "script_run", arguments: ["script": .string("print(1)"), "language": .string("py"), "label": .string("Print")])
        XCTAssertTrue(reply.isError)
    }

    func testTheAgentsOwnScriptIsNoNews() throws {
        var session = AgentSession(name: "Claude", control: .together)
        session.begin("Looking")
        session.didRead(scene)
        _ = session.end(failed: false)
        let history = TransactionHistory(initialSnapshot: scene)
        _ = history.commit(command: .createCollection(name: "Mine"))
        let after = history.committedSnapshot
        XCTAssertEqual(session.didRunScript(from: scene, to: after, text: "Balls"), [])
        session.begin("Looking")
        session.didRead(after)
        XCTAssertEqual(session.end(failed: false), [])
        XCTAssertEqual(session.steps.last?.text, "Balls")
    }
}
