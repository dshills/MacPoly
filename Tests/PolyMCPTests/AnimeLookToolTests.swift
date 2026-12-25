import PolyCore
@testable import PolyMCP
import XCTest

final class AnimeLookToolTests: XCTestCase {
    func testDrawsAWholeCharacterInOneStep() async throws {
        let empty = DocumentSnapshot.makeEmpty()
        let made = try empty.characterCommand(CharacterBody(), name: "Mia")
        let scene = try DocumentReducer.apply(command: made.command, to: empty, selection: .init()).get().snapshot
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ more: [String: JSONValue]) async -> MCPToolCallResult { await registry.callTool(name: "material_anime", arguments: ["figures": .array([.string("Mia")])].merging(more) { $1 }) }
        for more: [String: JSONValue] in [["action": .string("set"), "preset": .string("skin")], ["action": .string("set"), "again": .int(3)], ["action": .string("paint")], ["action": .string("set"), "figures": .array([])]] {
            let refused = await call(more)
            XCTAssertTrue(refused.isError, "\(more)")
        }
        let looked = await call(["action": .string("inspect")])
        XCTAssertFalse(looked.isError)
        var now = await host.readSnapshot()
        XCTAssertEqual(now.semanticHash(), scene.semanticHash())
        let done = await call(["action": .string("set")])
        XCTAssertFalse(done.isError)
        now = await host.readSnapshot()
        XCTAssertTrue(now.materials.values.filter { $0.name.hasPrefix("Mia ") }.allSatisfy { $0.anime != nil })
        XCTAssertEqual(now.materials.values.first { $0.name == "Mia Skin" }?.anime, AnimeLook(.skin))
        _ = try await host.undo()
        now = await host.readSnapshot()
        XCTAssertTrue(now.materials.values.allSatisfy { $0.anime == nil }, "One undo takes it all back.")
    }

    func testSetInspectUndoAndRemove() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        let skin = MaterialResource(name: "Skin"), boots = MaterialResource(name: "Boots")
        scene.materials = [skin.id: skin, boots.id: boots]
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ action: String, _ more: [String: JSONValue] = [:]) async -> MCPToolCallResult {
            await registry.callTool(name: "material_anime", arguments: ["materials": .array([.string("Skin"), .string("Boots")]), "action": .string(action)].merging(more) { $1 })
        }
        func looks() async -> [AnimeLook?] { let now = await host.readSnapshot(); return [skin, boots].map { now.materials[$0.id]?.anime } }
        let refusals: [(String, [String: JSONValue])] = [
            ("paint", [:]), ("set", ["materials": .array([])]), ("set", ["preset": .string("marble")]), ("set", ["tones": .int(4)]), ("set", ["tones": .double(1.5)]),
            ("set", ["line": .double(9)]), ("set", ["line": .string("thick")]), ("set", ["shadowColor": .array([.double(1), .double(2), .double(0)])]),
            ("set", ["inkColor": .array([.double(0)])]), ("set", ["borders": .string("yes")]), ("set", ["seamLines": .int(3)]), ("set", ["shine": .string("glitter")])
        ]
        for (action, more) in refusals {
            let refused = await call(action, more)
            XCTAssertTrue(refused.isError, "\(action) \(more)")
        }
        let untouched = await host.readSnapshot()
        XCTAssertEqual(untouched.semanticHash(), scene.semanticHash())

        let done = await call("set", ["preset": .string("leather"), "line": .double(2), "seamLines": .bool(true), "inkColor": .array([.double(0.1), .double(0), .double(0)])])
        XCTAssertFalse(done.isError)
        var wanted = AnimeLook(.leather)
        (wanted.line, wanted.ink, wanted.seamLines) = (2, [0.1, 0, 0], true)
        var now = await looks()
        XCTAssertEqual(now, [wanted, wanted])
        let more = await call("set", ["tones": .int(2)])
        XCTAssertFalse(more.isError)
        wanted.tones = 2
        now = await looks()
        XCTAssertEqual(now, [wanted, wanted], "Settings that are not passed stay.")
        let looked = await call("inspect")
        XCTAssertFalse(looked.isError)
        _ = try await host.undo()
        now = await looks()
        XCTAssertEqual(now.first??.tones, 3)
        let removed = await call("remove")
        XCTAssertFalse(removed.isError)
        now = await looks()
        XCTAssertEqual(now, [nil, nil])
    }
}
