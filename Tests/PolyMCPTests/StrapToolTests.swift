import XCTest
import PolyCore
@testable import PolyMCP

final class StrapToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())

    @discardableResult
    private func call(_ tool: String, _ settings: String, fails: Bool = false, line: UInt = #line) async throws -> JSONValue {
        let given = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue)
        let result = await tools.callTool(name: tool, arguments: given)
        XCTAssertEqual(result.isError, fails, "\(tool): \(result.content)", line: line)
        guard case .text(let text) = result.content.first else { throw PolyCoreError.invalidOperation("No reply") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    func testABeltInOneCallThenChangedAndUndone() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["idle"]}"#)
        let bare = await host.readSnapshot()
        let made = try await call("character_strap", #"{"character":"Hero","set":"belt"}"#)
        XCTAssertEqual(made["straps"]?.arrayValue?.count, 1)
        XCTAssertEqual(made["straps"]?.arrayValue?.first?["hooks"]?.arrayValue?.count, 4)
        _ = try await host.undo()
        var scene = await host.readSnapshot()
        XCTAssertEqual(scene.semanticHash(), bare.semanticHash(), "one step takes all of it off")
        _ = try await host.redo()
        try await call("character_strap", ##"{"character":"Hero","strap":"Hero Belt","width":0.06,"leather":"#803020"}"##)
        scene = await host.readSnapshot()
        let belt = try XCTUnwrap(scene.objects.values.first { $0.name == "Hero Belt" }?.strap)
        XCTAssertEqual(belt.width, 0.06)
        XCTAssertGreaterThan(belt.fittings.count, 4, "what is left out stays")
        try await call("character_strap", #"{"character":"Hero","strap":"Hero Belt","remove":true}"#)
        scene = await host.readSnapshot()
        XCTAssertFalse(scene.objects.values.contains { $0.strap != nil })
    }

    func testRefusalsChangeNothing() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["idle"]}"#)
        let before = await host.readSnapshot().semanticHash()
        for settings in [#"{"character":"Hero"}"#, #"{"character":"Hero","set":"armor"}"#, #"{"character":"Hero","part":"waist","width":9}"#, #"{"character":"Hero","part":"waist","widht":0.1}"#, #"{"character":"Hero","form":"lacing","part":"left_shin","span":0}"#,
                         #"{"character":"Hero","strap":"Hero","width":0.1}"#, #"{"character":"Hero","part":"waist","leather":"brown"}"#, #"{"character":"Hero","remove":true}"#, #"{"set":"belt"}"#] {
            try await call("character_strap", settings, fails: true)
        }
        let after = await host.readSnapshot().semanticHash()
        XCTAssertEqual(after, before)
    }
}
