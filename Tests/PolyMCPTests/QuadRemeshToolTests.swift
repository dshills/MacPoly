import XCTest
import PolyCore
@testable import PolyMCP

final class QuadRemeshToolTests: XCTestCase {
    func testRemeshToNewObjectUsesModifiersAndUndoes() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, id = ObjectID(), mesh = MeshHandle.cube()
        scene.objects = [id: SceneObject(id: id, name: "Bust", collectionID: root, kind: .mesh(.init(
            meshID: mesh.meshID, modifiers: [ModifierSpec(name: "Subdivide", kind: .subdivide(levels: 4, viewportLevels: 1, preserveBoundaries: true))])))]
        scene.objectOrder = [id]
        scene.collections[root]?.objectIDs = [id]
        scene.meshes = [mesh.meshID: mesh]
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        for bad in [["symmetry": JSONValue.string("q")], ["faces": .string("hex")], ["targetFaces": .int(1)]] {
            let refused = await registry.callTool(name: "mesh_quad_remesh", arguments: bad.merging(["object": .string("Bust")]) { a, _ in a })
            XCTAssertTrue(refused.isError)
        }
        let result = await registry.callTool(name: "mesh_quad_remesh", arguments: [
            "object": .string("Bust"), "targetFaces": .int(600), "symmetry": .string("x"),
        ])
        XCTAssertFalse(result.isError)
        let edited = await host.readSnapshot()
        let made = try XCTUnwrap(edited.objects.values.first { $0.name == "Bust Retopo" })
        let output = try XCTUnwrap(made.kind.meshData.flatMap { edited.meshes[$0.meshID] })
        XCTAssertTrue(output.faces.allSatisfy { $0.cornerCount == 4 })
        // The subdivided cube is rounded. Its bare cage reaches 1 at the corners.
        XCTAssertLessThan(output.vertices.map { abs($0.position.x) + abs($0.position.y) + abs($0.position.z) }.max()!, 2.6)
        XCTAssertEqual(edited.objects[id]?.viewportVisible, false)
        let restored = try await host.undo()
        XCTAssertEqual(restored.snapshot.semanticHash(), scene.semanticHash())
    }
}
