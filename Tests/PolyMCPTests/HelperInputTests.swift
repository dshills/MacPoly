import Darwin
import os
import PolyCore
@testable import PolyMCP
import XCTest

/// The helper between an agent and MacPoly, when the agent closes its end.
final class HelperInputTests: XCTestCase {
    private struct Heard { var asked = false, left = 0, answers = [String]() }

    /// Runs the helper against an app whose `script_run` answers only after 30 seconds or when the agent leaves.
    private func helper(sends lines: [String], closesAfterAsking: Bool) async throws -> (heard: Heard, seconds: Double) {
        let path = "/tmp/mp-mcp-\(UUID().uuidString.prefix(8).lowercased()).sock", heard = OSAllocatedUnfairLock(initialState: Heard())
        let app = MCPLiveBridgeServer(socketPath: path) { message in
            if message.contains(MacPolyMCPServer.leaving) {
                heard.withLock { $0.left += 1 }
                return nil
            }
            guard message.contains("script_run") else { return #"{"jsonrpc":"2.0","id":1,"result":"seen"}"# }
            heard.withLock { $0.asked = true }
            for _ in 0..<600 where heard.withLock({ $0.left == 0 }) { try? await Task.sleep(for: .milliseconds(50)) }
            return #"{"jsonrpc":"2.0","id":2,"result":"stopped"}"#
        }
        try app.start()
        defer { app.stop() }
        var ends: [Int32] = [0, 0]
        XCTAssertEqual(Darwin.pipe(&ends), 0)
        let input = FileHandle(fileDescriptor: ends[0], closeOnDealloc: true), agent = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
        try agent.write(contentsOf: Data((lines.joined(separator: "\n") + "\n").utf8))
        if !closesAfterAsking { try agent.close() }
        async let code = MCPLiveBridgeClient(socketPath: path).pass(from: input.fileDescriptor) { answer in heard.withLock { $0.answers.append(answer) }; return true }
        if closesAfterAsking {
            for _ in 0..<200 where !heard.withLock({ $0.asked }) { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertTrue(heard.withLock { $0.asked && $0.left == 0 })
            try agent.close()
        }
        let start = ContinuousClock.now, result = await code
        XCTAssertEqual(result, 0)
        let passed = ContinuousClock.now - start
        withExtendedLifetime(input) {}
        return (heard.withLock { $0 }, Double(passed.components.seconds) + Double(passed.components.attoseconds) / 1e18)
    }

    private let look = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"scene_inspect","arguments":{}}}"#
    private let ask = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"script_run","arguments":{}}}"#

    func testAClosedInputIsToldWhileACallStillWaits() async throws {
        let (heard, seconds) = try await helper(sends: [look, ask], closesAfterAsking: true)
        XCTAssertEqual(heard.left, 1)
        XCTAssertEqual(heard.answers.count, 2, "The answer still comes, for a program that only closed its input.")
        XCTAssertLessThan(seconds, 5)
    }

    func testMessagesSentBeforeTheEndAreAllAnswered() async throws {
        let (heard, seconds) = try await helper(sends: [look, look, ask], closesAfterAsking: false)
        XCTAssertEqual(heard.answers.count, 3)
        XCTAssertEqual(heard.left, 1)
        XCTAssertLessThan(seconds, 5)
    }

    func testAnAppThatWasNeverAskedHearsNothing() async throws {
        let (heard, _) = try await helper(sends: [#"{"jsonrpc":"2.0","id":3,"method":"ping"}"#], closesAfterAsking: false)
        XCTAssertEqual(heard.left, 0)
        XCTAssertEqual(heard.answers.count, 1)
    }
}
