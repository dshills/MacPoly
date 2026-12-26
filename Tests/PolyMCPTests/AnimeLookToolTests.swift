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

    /// The lace of a skirt is drawn along with its cloth. One with a look of its own keeps it, and other objects are left alone.
    func testLaceAndStitchesAreDrawnWithTheirCloth() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        var cloth = MaterialResource(name: "Cloth"), lace = MaterialResource(name: "Lace"), stitches = MaterialResource(name: "Stitches")
        let buckle = MaterialResource(name: "Buckle")
        stitches.anime = AnimeLook(.flat)
        scene.materials = [cloth.id: cloth, lace.id: lace, stitches.id: stitches, buckle.id: buckle]
        let mesh = MeshHandle.cube(size: .one)
        scene.meshes[mesh.meshID] = mesh
        func add(_ name: String, _ slots: [MaterialID?], ruffle: Bool) {
            var object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: slots)))
            if ruffle { object.ruffle = Ruffle(.waist) }
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        add("Skirt", [cloth.id, lace.id, stitches.id], ruffle: true)
        add("Belt", [cloth.id, buckle.id], ruffle: false)
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ action: String) async -> MCPToolCallResult {
            await registry.callTool(name: "material_anime", arguments: ["materials": .array([.string("Cloth")]), "action": .string(action), "rim": .double(0.7)])
        }
        let done = await call("set")
        XCTAssertFalse(done.isError)
        XCTAssertTrue("\(done)".contains("alsoDrawn"))
        XCTAssertFalse("\(done)".contains("Buckle"))
        let now = await host.readSnapshot()
        cloth = try XCTUnwrap(now.materials[cloth.id])
        lace = try XCTUnwrap(now.materials[lace.id])
        XCTAssertEqual(cloth.anime?.rim, 0.7)
        XCTAssertEqual(lace.anime, cloth.anime)
        XCTAssertEqual(now.materials[stitches.id]?.anime, AnimeLook(.flat), "A look that is there stays.")
        XCTAssertNil(now.materials[buckle.id]?.anime)
        XCTAssertTrue(now.undrawnTrim(of: [cloth.id]).isEmpty, "Nothing is left to draw.")
        _ = try await host.undo()
        let back = await host.readSnapshot()
        XCTAssertNil(back.materials[cloth.id]?.anime)
        XCTAssertNil(back.materials[lace.id]?.anime, "One undo takes back both.")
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
        let more = await call("set", ["tones": .int(2), "illustrated": .bool(true)])
        XCTAssertFalse(more.isError)
        wanted.tones = 2
        wanted.illustrated = true
        now = await looks()
        XCTAssertEqual(now, [wanted, wanted], "Settings that are not passed stay.")
        let looked = await call("inspect")
        XCTAssertFalse(looked.isError)
        _ = try await host.undo()
        now = await looks()
        XCTAssertEqual(now.first??.tones, 3)
        XCTAssertEqual(now.first??.illustrated, false)
        let removed = await call("remove")
        XCTAssertFalse(removed.isError)
        now = await looks()
        XCTAssertEqual(now, [nil, nil])
    }
}
