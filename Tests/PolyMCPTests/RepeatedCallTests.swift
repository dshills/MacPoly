import Darwin
import os
import PolyCore
@testable import PolyMCP
import PolyStorage
import XCTest

/// Calls the agent gave up on, and what a repeat of them does.
final class RepeatedCallTests: XCTestCase {
    /// A scene whose edits wait for the test, before or after they land.
    private actor SlowHost: MCPDocumentHost {
        enum Wait { case never, before, after }
        private let scene = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
        private var wait = Wait.never, isOpen = true
        private(set) var isWaiting = false

        func hold(_ wait: Wait) { (self.wait, isOpen) = (wait, false) }
        func release() { (wait, isOpen) = (.never, true) }
        private func pause() async {
            isWaiting = true
            // Not cancellable, like a tool that never looks whether it should stop.
            while !isOpen { await withCheckedContinuation { next in DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) { next.resume() } } }
            isWaiting = false
        }

        var count: Int { get async { await scene.readSnapshot().objects.count } }
        func readSnapshot() async -> DocumentSnapshot { await scene.readSnapshot() }
        func readSelection() async -> SelectionState { await scene.readSelection() }
        func readFileURL() async -> URL? { nil }
        func readHistorySummary() async -> MCPHistorySummary { await scene.readHistorySummary() }
        func applyCommand(_ command: DocumentCommand, label: String?) async throws -> (snapshot: DocumentSnapshot, selection: SelectionState, diagnostics: [DiagnosticItem]) {
            let now = wait
            if now == .before { await pause() }
            let result = try await scene.applyCommand(command, label: label)
            if now == .after { await pause() }
            return result
        }
        func undo() async throws -> (snapshot: DocumentSnapshot, selection: SelectionState) { try await scene.undo() }
        func redo() async throws -> (snapshot: DocumentSnapshot, selection: SelectionState) { try await scene.redo() }
        func replaceDocument(snapshot: DocumentSnapshot, selection: SelectionState, fileURL: URL?) async throws {
            try await scene.replaceDocument(snapshot: snapshot, selection: selection, fileURL: fileURL)
        }
        func setSelection(_ selection: SelectionState) async { await scene.setSelection(selection) }
        func recordSave(_ result: PackageWriteResult) async { await scene.recordSave(result) }
    }

    private func add(_ id: Int, _ name: String = "Rock") -> String {
        #"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"object_add_primitive","arguments":{"kind":"cube","name":"\#(name)"}}}"#
    }
    private func cancel(_ id: Int, _ reason: String = "The user pressed Stop") -> String {
        #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":\#(id),"reason":"\#(reason)"}}"#
    }
    private static var mayApply: Bool { (try? ServedCall.current?.mayApply()) != nil }
    private let timeout = "McpError: MCP error -32001: Request timed out"

    private func until(_ what: String, _ isTrue: () async -> Bool) async throws {
        for _ in 0..<1000 {
            if await isTrue() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Waited too long: \(what)")
    }

    /// Sends a call that waits at the given place, gives up on it, and lets it end.
    private func giveUp(_ notice: String, at wait: SlowHost.Wait, on host: SlowHost, _ server: MacPolyMCPServer) async throws -> String? {
        await host.hold(wait)
        let firstCall = add(1)
        async let first = server.handleJSONRPCMessage(firstCall)
        try await until("the call begins") { await host.isWaiting }
        let silence = await server.handleJSONRPCMessage(notice)
        XCTAssertNil(silence)
        await host.release()
        return await first
    }

    func testACancelBeforeTheChangeLeavesNothingAndARepeatWorks() async throws {
        let host = SlowHost(), server = MacPolyMCPServer(host: host)
        let first = try await giveUp(cancel(1), at: .before, on: host, server)
        XCTAssertNil(first, "A cancelled call gets no answer.")
        let after = await host.count
        XCTAssertEqual(after, 0)
        let again = await server.handleJSONRPCMessage(add(2)), count = await host.count
        XCTAssertEqual(count, 1)
        XCTAssertFalse(try XCTUnwrap(again).contains("already done"))
    }

    func testACancelAfterTheChangeKeepsTheAnswer() async throws {
        let host = SlowHost(), server = MacPolyMCPServer(host: host)
        _ = try await giveUp(cancel(1), at: .after, on: host, server)
        let again = await server.handleJSONRPCMessage(add(2)), count = await host.count
        XCTAssertEqual(count, 1)
        XCTAssertTrue(try XCTUnwrap(again).contains("already done"))
    }

    func testATimeoutLetsTheWorkEndAndARepeatGetsItsAnswer() async throws {
        let host = SlowHost(), server = MacPolyMCPServer(host: host)
        let first = try await giveUp(cancel(1, timeout), at: .before, on: host, server)
        XCTAssertNil(first)
        let again = await server.handleJSONRPCMessage(add(2)), count = await host.count
        XCTAssertEqual(count, 1)
        XCTAssertTrue(try XCTUnwrap(again).contains("already done"))
        // The answer was heard this time, so the same call is a wish for one more.
        _ = await server.handleJSONRPCMessage(add(3))
        let more = await host.count
        XCTAssertEqual(more, 2)
    }

    func testAnAnswerMissedTwiceIsStillKept() async throws {
        let host = SlowHost(), server = MacPolyMCPServer(host: host)
        _ = try await giveUp(cancel(1, timeout), at: .before, on: host, server)
        _ = await server.handleJSONRPCMessage(add(2))
        _ = await server.handleJSONRPCMessage(#"{"jsonrpc":"2.0","method":"\#(MacPolyMCPServer.unheard)","params":{"requestId":2}}"#)
        let third = await server.handleJSONRPCMessage(add(3)), count = await host.count
        XCTAssertEqual(count, 1)
        XCTAssertTrue(try XCTUnwrap(third).contains("already done"))
    }

    func testARepeatFromANewProgramWaitsWhileTheFirstStillRuns() async throws {
        let host = SlowHost(), kept = KeptWork()
        let before = MacPolyMCPServer(host: host, kept: kept), after = MacPolyMCPServer(host: host, kept: kept)
        await host.hold(.before)
        let firstCall = add(1)
        async let first = before.handleJSONRPCMessage(firstCall)
        try await until("the call begins") { await host.isWaiting }
        before.callerIsGone()
        let againCall = add(1)
        async let again = after.handleJSONRPCMessage(againCall)
        try await Task.sleep(for: .milliseconds(200))
        await host.release()
        let (_, answer) = await (first, again), count = await host.count
        XCTAssertEqual(count, 1)
        XCTAssertTrue(try XCTUnwrap(answer).contains("already done"))
    }

    func testAClosedConnectionKeepsTheAnswer() async throws {
        let host = SlowHost(), server = MacPolyMCPServer(host: host), missed = OSAllocatedUnfairLock(initialState: false)
        let path = "/tmp/mp-mcp-\(UUID().uuidString.prefix(8).lowercased()).sock"
        let bridge = MCPLiveBridgeServer(socketPath: path) { (message: String) in
            let reply = await server.handleJSONRPCMessage(message)
            if message.contains(MacPolyMCPServer.unheard) { missed.withLock { $0 = true } }
            return reply
        }
        try bridge.start()
        defer { bridge.stop() }
        await host.hold(.before)
        let line = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        var place = sockaddr_un()
        place.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &place.sun_path) { $0.copyBytes(from: path.utf8) }
        let status = withUnsafePointer(to: &place) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(line, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        XCTAssertEqual(status, 0)
        try FileHandle(fileDescriptor: line, closeOnDealloc: false).write(contentsOf: Data((add(1) + "\n").utf8))
        try await until("the call begins") { await host.isWaiting }
        Darwin.close(line)
        await host.release()
        try await until("the bridge notices") { missed.withLock { $0 } }
        let again = try MCPLiveBridgeClient(socketPath: path).sendRequest(add(1)), count = await host.count
        XCTAssertEqual(count, 1)
        XCTAssertTrue(try XCTUnwrap(again).contains("already done"))
    }

    func testAnIntendedSecondCopyIsMade() async throws {
        let host = SlowHost(), server = MacPolyMCPServer(host: host)
        for id in 1...2 {
            let answer = await server.handleJSONRPCMessage(add(id))
            XCTAssertFalse(try XCTUnwrap(answer).contains("already done"))
        }
        let count = await host.count
        XCTAssertEqual(count, 2)
    }

    func testAKeptAnswerIsOnlyForTheSameCallInAnUnchangedProjectForAWhile() async throws {
        let other = SlowHost(), first = MacPolyMCPServer(host: other)
        _ = try await giveUp(cancel(1, timeout), at: .before, on: other, first)
        _ = await first.handleJSONRPCMessage(add(2, "Tree"))
        _ = await first.handleJSONRPCMessage(add(3))
        let three = await other.count
        XCTAssertEqual(three, 3, "Another change came between.")

        let changed = SlowHost(), second = MacPolyMCPServer(host: changed)
        _ = try await giveUp(cancel(1, timeout), at: .before, on: changed, second)
        _ = try await changed.undo()
        _ = await second.handleJSONRPCMessage(add(2))
        let one = await changed.count
        XCTAssertEqual(one, 1, "The person took it back, so it is made again.")

        let late = SlowHost(), third = MacPolyMCPServer(host: late, kept: KeptWork(lifetime: .zero))
        _ = try await giveUp(cancel(1, timeout), at: .before, on: late, third)
        _ = await third.handleJSONRPCMessage(add(2))
        let two = await late.count
        XCTAssertEqual(two, 2, "The answer is too old.")
    }

    func testACancelThatArrivesFirstMeansTheCallNeverBegins() async throws {
        let host = SlowHost(), server = MacPolyMCPServer(host: host)
        _ = await server.handleJSONRPCMessage(cancel(7))
        let answer = await server.handleJSONRPCMessage(add(7)), count = await host.count
        XCTAssertNil(answer)
        XCTAssertEqual(count, 0)
    }

    func testAChangeOfSeveralEditsIsWholeOrNotThere() async throws {
        let begun = ServedCall()
        _ = await begun.run {
            XCTAssertTrue(Self.mayApply)
            begun.giveUp(stops: true)
            XCTAssertFalse(Task.isCancelled, "The rest of the edits must follow.")
            XCTAssertTrue(Self.mayApply)
            return .json(.null)
        }
        XCTAssertTrue(begun.isGivenUp && !begun.isStopped)
        let early = ServedCall()
        _ = await early.run {
            early.giveUp(stops: true)
            XCTAssertTrue(Task.isCancelled)
            XCTAssertFalse(Self.mayApply)
            XCTAssertFalse(Self.mayApply)
            return .json(.null)
        }
        XCTAssertTrue(early.isStopped && !early.hasApplied)
    }

    func testThePersonSeesACancelledCallAsStopped() throws {
        var session = AgentSession(name: "Agent", control: .watching)
        session.begin("Breaking the rock")
        session.didStop()
        _ = session.end(failed: true)
        let step = try XCTUnwrap(session.steps.last)
        XCTAssertEqual(step.state, .stopped)
        XCTAssertEqual(step.line, "Stopped: Breaking the rock")
        session.begin("Adding a tree")
        _ = session.end(failed: true)
        XCTAssertEqual(session.steps.last?.state, .failed)
    }

    /// The helper reads ahead, so a cancel reaches the app while the call runs, and a call cancelled in line is never sent.
    func testTheHelperPassesACancelOnAtOnce() async throws {
        let path = "/tmp/mp-mcp-\(UUID().uuidString.prefix(8).lowercased()).sock"
        let heard = OSAllocatedUnfairLock(initialState: (calls: 0, cancels: 0, answers: [String]()))
        let app = MCPLiveBridgeServer(socketPath: path) { (message: String) in
            if message.contains(MacPolyMCPServer.cancelled) { heard.withLock { $0.cancels += 1 }; return nil }
            guard message.contains("tools/call") else { return nil }
            heard.withLock { $0.calls += 1 }
            for _ in 0..<600 where heard.withLock({ $0.cancels == 0 }) { try? await Task.sleep(for: .milliseconds(20)) }
            return #"{"jsonrpc":"2.0","id":0,"result":"late"}"#
        }
        try app.start()
        defer { app.stop() }
        var ends: [Int32] = [0, 0]
        XCTAssertEqual(Darwin.pipe(&ends), 0)
        let input = FileHandle(fileDescriptor: ends[0], closeOnDealloc: true), agent = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
        async let code = MCPLiveBridgeClient(socketPath: path).pass(from: input.fileDescriptor) { answer in heard.withLock { $0.answers.append(answer) }; return true }
        try agent.write(contentsOf: Data((add(1) + "\n" + add(2) + "\n").utf8))
        try await until("the call arrives") { heard.withLock { $0.calls == 1 } }
        try agent.write(contentsOf: Data((cancel(2) + "\n" + cancel(1) + "\n" + add(3) + "\n").utf8))
        try agent.close()
        let result = await code, end = heard.withLock { $0 }
        XCTAssertEqual(result, 0)
        XCTAssertEqual(end.calls, 2, "The second call was cancelled in line.")
        XCTAssertEqual(end.cancels, 1)
        XCTAssertEqual(end.answers.count, 1)
        withExtendedLifetime(input) {}
    }
}
