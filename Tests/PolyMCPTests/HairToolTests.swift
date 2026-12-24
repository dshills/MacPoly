import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMCP

final class HairToolTests: XCTestCase {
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

    func testHairInOneCallThenChangedAndTheMotionStaysGood() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["walk","run"]}"#)
        let before = try await call("motion_check", #"{"skeleton":"Hero"}"#)
        let made = try await call("character_hair", ##"{"character":"Hero","style":"ponytail","color":"#a0522d"}"##)
        XCTAssertEqual(made["object"]?.stringValue, "Hero Hair")
        XCTAssertGreaterThan(try XCTUnwrap(made["triangles"]?.intValue), 900)
        let after = try await call("motion_check", #"{"skeleton":"Hero Rig"}"#)
        XCTAssertEqual(after["ok"], before["ok"])
        let again = try await call("character_hair", #"{"character":"Hero Rig","length":1.5}"#)
        XCTAssertEqual(again["objectID"], made["objectID"])
        var scene = await host.readSnapshot()
        let hair = try XCTUnwrap(scene.objects.values.first { $0.hair != nil })
        XCTAssertEqual(hair.hair?.cut, .ponytail)
        XCTAssertEqual(hair.hair?.length, 1.5)
        XCTAssertEqual(scene.objects.values.filter { $0.hair != nil }.count, 1)
        _ = try await host.undo()
        scene = await host.readSnapshot()
        XCTAssertEqual(scene.objects.values.first { $0.hair != nil }?.hair?.length, 1)
        let fine = try await call("character_hair", #"{"character":"Hero Hair","finish":"strands"}"#)
        XCTAssertNotNil(fine["note"]?.stringValue)
    }

    func testRefusalsChangeNothing() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["idle"]}"#)
        let before = await host.readSnapshot().semanticHash()
        for settings in [#"{"character":"Hero","style":"mullet"}"#, #"{"character":"Hero","length":12}"#, #"{"character":"Nobody"}"#, #"{"character":"Hero","color":"brown"}"#, #"{"character":"Hero","seed":-1}"#, #"{"style":"bob"}"#] {
            try await call("character_hair", settings, fails: true)
        }
        let after = await host.readSnapshot().semanticHash()
        XCTAssertEqual(after, before)
    }
}
