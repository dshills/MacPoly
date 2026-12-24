import PolyCore
@testable import PolyMCP
import XCTest

final class SurfaceWearToolTests: XCTestCase {
    func testApplyInspectUndoAndRemove() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, id = ObjectID(), mesh = MeshHandle.cube(), paint = MaterialResource(name: "Paint")
        scene.objects = [id: SceneObject(id: id, name: "Crate", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [paint.id])))]
        scene.objectOrder = [id]
        scene.collections[root]?.objectIDs = [id]
        scene.meshes = [mesh.meshID: mesh]
        scene.materials = [paint.id: paint]
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ action: String, _ more: [String: JSONValue] = [:]) async -> MCPToolCallResult {
            await registry.callTool(name: "object_wear", arguments: more.merging(["object": .string("Crate"), "action": .string(action)]) { a, _ in a })
        }
        let refusals: [(String, [String: JSONValue])] = [
            ("apply", ["resolution": .int(256)]), // Needs an unwrap that nobody allowed.
            ("apply", ["preset": .string("rust"), "unwrap": .bool(true)]), ("apply", ["resolution": .int(300), "unwrap": .bool(true)]),
            ("apply", ["seed": .int(-1), "unwrap": .bool(true)]), ("apply", ["edgeWidth": .string("wide"), "unwrap": .bool(true)]),
            ("apply", ["edges": .bool(false), "dirt": .bool(false), "unwrap": .bool(true)]), ("remove", [:]), ("polish", [:])
        ]
        for (action, more) in refusals {
            let refused = await call(action, more)
            XCTAssertTrue(refused.isError, "\(action) \(more)")
        }
        let untouched = await host.readSnapshot()
        XCTAssertEqual(untouched.semanticHash(), scene.semanticHash())

        let applied = await call("apply", ["preset": .string("wood"), "resolution": .int(256), "edgeWidth": .double(0.1), "unwrap": .bool(true)])
        XCTAssertFalse(applied.isError)
        let worn = await host.readSnapshot(), recipe = try XCTUnwrap(worn.objects[id]?.surfaceWear?.recipe)
        XCTAssertEqual(recipe.edges?.width, 0.1)
        XCTAssertEqual(recipe.edges?.color, SurfaceWearPreset.wood.recipe(size: 2).edges?.color)
        let undone = try await host.undo()
        XCTAssertEqual(undone.snapshot.semanticHash(), scene.semanticHash(), "Unwrap and wear are one step.")
        _ = try await host.redo()
        let changed = await call("apply", ["dirt": .bool(false), "seed": .int(5)])
        XCTAssertFalse(changed.isError)
        let next = await host.readSnapshot().objects[id]?.surfaceWear?.recipe
        XCTAssertNil(next?.dirt)
        XCTAssertEqual(next?.seed, 5)
        XCTAssertEqual(next?.edges, recipe.edges, "Only what was passed changes.")
        let inspected = await call("inspect")
        XCTAssertFalse(inspected.isError)
        let aged = await call("apply", ["dust": .double(0.5), "wetness": .double(0.2), "edges": .bool(false)])
        XCTAssertFalse(aged.isError)
        let weathered = await host.readSnapshot().objects[id]?.surfaceWear?.recipe
        XCTAssertEqual(weathered?.dust, 0.5)
        XCTAssertEqual(weathered?.wetness, 0.2)
        XCTAssertNil(weathered?.edges)
        let tooMuch = await call("apply", ["drips": .double(3)])
        XCTAssertTrue(tooMuch.isError)
        let dried = await call("apply", ["wetness": .double(0)])
        XCTAssertFalse(dried.isError)
        let dry = await host.readSnapshot().objects[id]?.surfaceWear?.recipe
        XCTAssertNil(dry?.wetness)
        XCTAssertEqual(dry?.dust, 0.5)
        let removed = await call("remove")
        XCTAssertFalse(removed.isError)
        let last = await host.readSnapshot()
        XCTAssertEqual(last.objects[id]?.kind.meshData?.materialSlots, [paint.id])
        XCTAssertEqual(last.materials, [paint.id: paint])
        XCTAssertTrue(last.images.isEmpty)
    }
}
