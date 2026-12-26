import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMCP

final class OutfitToolTests: XCTestCase {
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

    func testGloveCoverageChangesTheMeshAndUndoes() async throws {
        try await call("character_add", #"{"name":"Hero","detail":"medium","moves":[],"hands":{"kind":"full"}}"#)
        let short = try await call("character_dress", #"{"character":"Hero","pieces":["gloves"],"sleeves":0}"#)
        let base = await host.readSnapshot()
        let id = try XCTUnwrap(base.objects.values.first { $0.name == "Hero" }).id
        XCTAssertEqual(base.wardrobe(on: id).first?.sleeves, 0)
        let full = try await call("character_dress", #"{"character":"Hero","pieces":["gloves"],"sleeves":1}"#)
        let changed = await host.readSnapshot()
        XCTAssertEqual(changed.wardrobe(on: id).first?.sleeves, 1)
        XCTAssertGreaterThan(try XCTUnwrap(full["triangles"]?.intValue), try XCTUnwrap(short["triangles"]?.intValue))
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), base.semanticHash())
    }

    func testAnOutfitInOneCallThenChangedAndUndone() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["walk","run"]}"#)
        let bare = await host.readSnapshot()
        let made = try await call("character_dress", #"{"character":"Hero","outfit":"explorer"}"#)
        XCTAssertEqual(made["pieces"]?.arrayValue?.count, 5)
        XCTAssertEqual(made["showsThrough"]?.arrayValue?.count, 0)
        var scene = await host.readSnapshot()
        let hero = try XCTUnwrap(scene.objects.values.first { $0.name == "Hero" }), ids = scene.garments(on: hero.id)
        _ = try await host.undo()
        scene = await host.readSnapshot()
        XCTAssertEqual(scene.semanticHash(), bare.semanticHash(), "one step takes all of it off")
        _ = try await host.redo()

        try await call("character_dress", ##"{"character":"Hero Jacket","pieces":["jacket"],"color":"#803020","looseness":0.8}"##)
        scene = await host.readSnapshot()
        XCTAssertEqual(scene.garments(on: hero.id), ids, "the pieces stay the same objects")
        let worn = scene.wardrobe(on: hero.id)
        XCTAssertEqual(worn.first { $0.kind == .jacket }?.looseness, 0.8)
        XCTAssertEqual(worn.first { $0.kind == .shirt }?.looseness, 0.35)
        XCTAssertEqual(try XCTUnwrap(worn.first { $0.kind == .jacket }).color.x, 0.2159, accuracy: 0.001)

        try await call("character_dress", #"{"character":"Hero Rig","takeOff":["hat","jacket"]}"#)
        scene = await host.readSnapshot()
        XCTAssertEqual(scene.wardrobe(on: hero.id).map(\.kind), [.trousers, .shirt, .boots])
        try await call("character_dress", #"{"character":"Hero","pieces":["shirt"],"replace":true}"#)
        scene = await host.readSnapshot()
        XCTAssertEqual(scene.wardrobe(on: hero.id).map(\.kind), [.shirt])
        try await call("character_dress", #"{"character":"Hero","takeOff":["shirt"]}"#)
        scene = await host.readSnapshot()
        XCTAssertEqual(scene.objects[hero.id]?.kind.meshData?.modifiers.count, 0, "the skin comes back")
    }

    func testBootsGetABlockHeel() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["walk"]}"#)
        try await call("character_dress", #"{"character":"Hero","pieces":["boots","shirt"],"bootShape":"heeled"}"#)
        var scene = await host.readSnapshot()
        let hero = try XCTUnwrap(scene.objects.values.first { $0.name == "Hero" }).id
        XCTAssertEqual(scene.wardrobe(on: hero).map(\.bootShape), [.soft, .heeled])
        try await call("character_dress", #"{"character":"Hero","bootShape":"high"}"#, fails: true)
        try await call("character_dress", #"{"character":"Hero","pieces":["shirt"],"bootShape":"soft"}"#, fails: true)
        try await call("character_dress", #"{"character":"Hero","bootShape":"soft"}"#)
        scene = await host.readSnapshot()
        XCTAssertEqual(scene.wardrobe(on: hero).map(\.bootShape), [.soft, .soft])
    }

    func testAnOutfitKeepsToItsTriangles() async throws {
        try await call("character_add", #"{"name":"Hero","detail":"medium","moves":["run"]}"#)
        let made = try await call("character_dress", #"{"character":"Hero","outfit":"explorer","triangles":4000}"#)
        let count = try XCTUnwrap(made["triangles"]?.intValue)
        XCTAssertLessThanOrEqual(count, 4000)
        XCTAssertGreaterThan(count, 3000)
        print("LIMIT", made)
        let small = try await call("character_dress", #"{"character":"Hero","triangles":20}"#, fails: true)
        print("LIMIT refused", small)
        XCTAssertTrue("\(small)".contains("need at least"))
    }

    func testRefusalsChangeNothing() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["idle"]}"#)
        let before = await host.readSnapshot().semanticHash()
        for settings in [#"{"character":"Hero"}"#, #"{"character":"Hero","outfit":"toga"}"#, #"{"character":"Hero","pieces":["cape"]}"#, #"{"character":"Nobody","outfit":"rider"}"#, #"{"character":"Hero","outfit":"rider","looseness":3}"#,
                         #"{"character":"Hero","outfit":"rider","color":"brown"}"#, #"{"character":"Hero","pieces":["hat"],"takeOff":["hat"]}"#, #"{"character":"Hero","outfit":"rider","triangles":2}"#, #"{"outfit":"rider"}"#] {
            try await call("character_dress", settings, fails: true)
        }
        let after = await host.readSnapshot().semanticHash()
        XCTAssertEqual(after, before)
    }
}
