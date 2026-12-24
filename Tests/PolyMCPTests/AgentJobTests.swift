import XCTest
import PolyCore
@testable import PolyMCP

/// Whole jobs, call by call, the way an agent did them.
final class AgentJobTests: XCTestCase {
    private struct Call: Decodable { let tool: String; let settings: [String: JSONValue] }

    /// The calls Codex made for "build me a small cabin at sunset" on December 23, 2026, without its pictures and messages.
    func testTheCabinThatCodexBuiltStillBuilds() async throws {
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "AgentCabin", withExtension: "json"))
        let calls = try JSONDecoder().decode([Call].self, from: Data(contentsOf: file))
        let host = InMemoryMCPDocumentHost(initialSnapshot: .makeDefault()), before = await host.readSnapshot()
        let tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        var changes = 0
        for (index, call) in calls.enumerated() {
            let result = await tools.callTool(name: call.tool, arguments: call.settings)
            guard case .text(let answer)? = result.content.first else { return XCTFail("\(call.tool) gave no answer") }
            XCTAssertFalse(result.isError, "call \(index), \(call.tool): \(answer.prefix(500))")
            XCTAssertLessThan(answer.utf8.count, 60_000, "call \(index), \(call.tool): too long for an agent to read")
            if !MCPToolGuide.onlyLooks(call.tool) { changes += 1 }
        }
        let scene = await host.readSnapshot(), history = await host.readHistorySummary()
        XCTAssertEqual(scene.objects.count, 247)
        XCTAssertEqual(scene.objects.values.filter { $0.name == "Key Light" }.map(\.viewportVisible), [false])
        XCTAssertEqual(history.undoCount, changes, "one call is one undo step")
        for _ in 0..<changes { _ = try await host.undo() }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), before.semanticHash())
    }
}
