import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMCP

final class GameSetToolTests: XCTestCase {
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

    func testOneSentenceMakesASetThatIsReadyForAGame() async throws {
        let made = try await call("game_set_build", #"{"game":"a cozy pirate island","look":"tale"}"#)
        XCTAssertEqual(made["objects"]?.arrayValue?.count, 5)
        XCTAssertEqual(made["allFit"], .bool(true), "\(made["fit"] ?? .null)")
        XCTAssertEqual(made["gameCheck"]?["ready"], .bool(true), "\(made["gameCheck"] ?? .null)")
        XCTAssertEqual(made["gameCheck"]?["problems"]?.arrayValue?.count, 0)
        XCTAssertEqual(made["look"]?["name"]?.stringValue, "Old Tale")
        XCTAssertGreaterThan(made["look"]?["rules"]?.arrayValue?.count ?? 0, 5)
        let first = await host.readSnapshot()

        // Another look for all, then two more pieces, each one step.
        let again = try await call("game_set_build", #"{"look":"clean"}"#)
        XCTAssertEqual(again["look"]?["name"]?.stringValue, "Clean Cut")
        var scene = await host.readSnapshot()
        XCTAssertEqual(scene.gameSetPieces, first.gameSetPieces)
        try await call("game_set_build", #"{"pieces":["barrel","crate"],"seed":7}"#)
        scene = await host.readSnapshot()
        XCTAssertEqual(scene.gameSetPieces.count, 7)
        XCTAssertEqual(scene.gameSetStyle?.name, "Clean Cut")
        XCTAssertEqual(Set(scene.gameSetPieces.compactMap { scene.objects[$0]?.gameSet?.theme }), [.pirate])
        _ = try await host.undo(); _ = try await host.undo()
        scene = await host.readSnapshot()
        XCTAssertEqual(scene.semanticHash(), first.semanticHash())
    }

    func testAnAgentReadsTheRulesAndItsOwnPieceIsChecked() async throws {
        try await call("game_set_check", "{}", fails: true)
        let made = try await call("game_set_build", ##"{"game":"a candy kingdom","theme":"magic","style":{"name":"Candy","chunk":2,"soft":2,"colors":{"leaves":"#ff77cc"}}}"##)
        XCTAssertEqual(made["look"]?["name"]?.stringValue, "Candy")
        let materials = try XCTUnwrap(made["materials"]?.arrayValue)
        XCTAssertEqual(materials.first { $0["for"]?.stringValue == "leaves" }?["color"]?.stringValue, "#ff77cc")
        try await call("object_add_primitive", #"{"kind":"cube","name":"Sugar Box","translation":[0,3,0]}"#)
        let found = try await call("game_set_check", #"{"objects":["Sugar Box"]}"#)
        XCTAssertEqual(found["allFit"], .bool(false))
        XCTAssertGreaterThan(found["fit"]?.arrayValue?.first?["problems"]?.arrayValue?.count ?? 0, 1)
    }

    func testAnAgentFindsTheTools() {
        for words in ["matching game set", "assets for a pirate game", "low poly forest kit"] {
            XCTAssertTrue(MCPToolGuide.search(words).prefix(4).contains { $0.name == "game_set_looks" }, "\(words): \(MCPToolGuide.search(words).prefix(4).map(\.name))")
        }
    }

    func testUnclearRequestsAreRefusedOrExplained() async throws {
        for bad in ["{}", #"{"look":"clean"}"#, #"{"game":"a forest","look":"nice"}"#, #"{"game":"a forest","pieces":["dragon"]}"#, #"{"game":"a forest","style":{"chunk":9}}"#,
                    #"{"game":"a forest","style":{"colors":{"leaves":"greenish"}}}"#, #"{"game":3}"#] { try await call("game_set_build", bad, fails: true) }
        let scene = await host.readSnapshot()
        XCTAssertTrue(scene.gameSetPieces.isEmpty)
        let guess = try await call("game_set_build", #"{"game":"a noir detective office"}"#)
        XCTAssertTrue(guess["notes"]?.arrayValue?.first?.stringValue?.contains("no place") == true)
    }

    func testThreePicturesToChooseFrom() async throws {
        let result = await tools.callTool(name: "game_set_looks", arguments: ["game": .string("an underwater city"), "width": .int(160)])
        XCTAssertFalse(result.isError, "\(result.content.first.map { "\($0)" } ?? "")")
        XCTAssertEqual(result.content.filter { if case .image = $0 { return true } else { return false } }.count, 3)
        let scene = await host.readSnapshot()
        XCTAssertTrue(scene.gameSetPieces.isEmpty)
    }
}
