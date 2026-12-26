import XCTest
import PolyCore
@testable import PolyMCP

/// The hands of a character, the way an agent uses them.
final class HandToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())

    @discardableResult
    private func call(_ tool: String, _ settings: String, fails: Bool = false, line: UInt = #line) async throws -> String {
        let given = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue), result = await tools.callTool(name: tool, arguments: given)
        XCTAssertEqual(result.isError, fails, "\(tool): \(result.content)", line: line)
        guard case .text(let text) = result.content.first else { throw PolyCoreError.invalidOperation("No reply") }
        return text
    }

    func testAnAgentPosesHandsInOneCall() async throws {
        try await call("character_add", #"{"name":"Mira","build":"realistic","detail":"medium","moves":["idle"],"hands":{"size":0.95,"fingerLength":1.1,"fingerThickness":0.9,"nailLength":0}}"#)
        let before = await host.readSnapshot()
        let reply = try await call("character_hands", #"{"character":"Mira","side":"left","pose":"hip","toward":"relaxed","amount":0.3,"thumb":-0.4}"#)
        XCTAssertTrue(reply.contains("Mira Idle"), reply)
        _ = try await host.undo()
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), before.semanticHash(), "one step back")
        for wrong in [#"{"character":"Mira","pose":"claw"}"#, #"{"character":"Mira","curl":4}"#, #"{"character":"Mira","finger":1}"#, #"{"character":"Mira","frame":3}"#, #"{"character":"Mira","grip":"Mira"}"#, #"{"character":"Nobody"}"#] {
            try await call("character_hands", wrong, fails: true)
        }
    }

    func testInferredDetailIncludesIndividualFingers() async throws {
        let made = try await call("character_add", #"{"name":"Nia","faceStyle":"anime","moves":[],"hair":"none","expressions":false}"#)
        XCTAssertTrue(made.contains("Index 1.L"))
        try await call("character_hands", #"{"character":"Nia","pose":"hold","side":"right"}"#)
    }

    func testGamesCanKeepTheSimpleHand() async throws {
        let simple = try await call("character_add", #"{"name":"Nia","detail":"medium","moves":[],"hands":{"kind":"simple"}}"#)
        XCTAssertFalse(simple.contains("Index 1.L"))
        let refused = try await call("character_hands", #"{"character":"Nia","pose":"fist"}"#, fails: true)
        XCTAssertTrue(refused.contains("simple hands"), refused)
        try await call("character_add", #"{"name":"Low","hands":{"size":1.2}}"#, fails: true)
        try await call("character_add", #"{"name":"Odd","detail":"medium","hands":{"size":9}}"#, fails: true)
        XCTAssertTrue(MCPToolRegistry.allSchemas.contains { $0.name == "character_hands" })
    }
}
