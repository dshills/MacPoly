import PolyCore
@testable import PolyMCP
import XCTest

final class PaintToolTests: XCTestCase {
    func testPaintsInLayersAndRestoresTheOriginal() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, id = ObjectID(), mesh = MeshHandle.cube(), clay = MaterialResource(name: "Clay")
        scene.objects = [id: SceneObject(id: id, name: "Crate", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [clay.id])))]
        scene.objectOrder = [id]
        scene.collections[root]?.objectIDs = [id]
        scene.meshes = [mesh.meshID: mesh]
        scene.materials = [clay.id: clay]
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ action: String, _ more: [String: JSONValue] = [:]) async -> MCPToolCallResult {
            await registry.callTool(name: "object_paint", arguments: more.merging(["object": .string("Crate"), "action": .string(action)]) { a, _ in a })
        }
        func point(_ x: Double, _ y: Double) -> JSONValue { .array([.double(x), .double(y)]) }
        let red = JSONValue.array([.double(1), .double(0), .double(0)]), line = JSONValue.array([point(0.3, 0.5), point(0.7, 0.5)])
        let refusals: [(String, [String: JSONValue])] = [
            ("polish", [:]), ("flatten", [:]), ("remove", [:]), ("change_layer", ["opacity": .double(0.5)]), ("stroke", ["points": line]),
            ("stroke", ["color": red]), ("stroke", ["color": red, "points": .array([point(3, 3)])]), ("stroke", ["color": red, "points": line, "radius": .double(-1)]),
            ("stroke", ["color": red, "points": line, "tip": .string("feather")]), ("stroke", ["color": red, "points": line, "tool": .string("clone")]),
            ("stroke", ["color": red, "points": line, "view": .string("camera")]), ("fill", ["color": red, "region": .string("faces")]),
            ("gradient", ["color": red, "points": .array([point(0.5, 0.5)])]), ("setup", ["size": .int(300)]), ("fill", ["color": red, "slot": .int(9)])
        ]
        for (action, more) in refusals {
            let refused = await call(action, more)
            XCTAssertTrue(refused.isError, "\(action) \(more)")
        }
        let untouched = await host.readSnapshot()
        XCTAssertEqual(untouched.semanticHash(), scene.semanticHash())

        let ready = await call("setup", ["unwrap": .bool(true), "size": .int(256), "name": .string("Base")])
        XCTAssertFalse(ready.isError, "\(ready)")
        let start = await host.readSnapshot()
        XCTAssertEqual(start.paintStacks[clay.id]?.layers.map(\.name), ["Base"])
        let undone = try await host.undo()
        XCTAssertEqual(undone.snapshot.semanticHash(), scene.semanticHash(), "Unwrap and the first layer are one step.")
        _ = try await host.redo()

        let steps: [(String, [String: JSONValue])] = [
            ("fill", ["color": .array([.double(0), .double(0), .double(1)]), "roughness": .double(0.3)]),
            ("add_layer", ["name": .string("Stripe"), "blend": .string("multiply")]),
            ("stroke", ["color": red, "height": .double(1), "points": line, "tip": .string("chalk"), "mirror": .bool(true)]),
            ("mask", ["mask": .string("reveal")]), ("gradient", ["maskValue": .double(0), "points": line]),
            ("change_layer", ["opacity": .double(0.5), "name": .string("Band")]), ("bump", ["bump": .double(0.03)]),
            ("fill", ["layer": .string("Base"), "color": red, "region": .string("island"), "view": .string("top"), "points": .array([point(0.5, 0.5)])]),
            ("move_layer", ["layer": .string("Band"), "position": .int(0)]), ("inspect", [:])
        ]
        for (action, more) in steps {
            let done = await call(action, more)
            XCTAssertFalse(done.isError, "\(action): \(done)")
        }
        let painted = await host.readSnapshot(), stack = try XCTUnwrap(painted.paintStacks[clay.id])
        XCTAssertEqual(stack.layers.map(\.name), ["Band", "Base"])
        XCTAssertEqual(stack.layers[0].blend, .multiply)
        XCTAssertTrue(stack.layers[0].hasMask)
        XCTAssertEqual(stack.maps.count, 3)
        XCTAssertNotNil(painted.materials[clay.id]?.normalTexture)
        let removed = await call("remove")
        XCTAssertFalse(removed.isError)
        let last = await host.readSnapshot()
        XCTAssertEqual(last.materials, [clay.id: clay])
        XCTAssertTrue(last.images.isEmpty)
        XCTAssertTrue(last.paintStacks.isEmpty)
    }
}
