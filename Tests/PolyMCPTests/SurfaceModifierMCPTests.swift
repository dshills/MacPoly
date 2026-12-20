import XCTest
import PolyCore
@testable import PolyMCP

final class SurfaceModifierMCPTests: XCTestCase {
    func testQ11ProjectionApplyAndUndo() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        let hostID = ObjectID(), targetID = ObjectID()
        let cage = MeshHandle.plane(segX: 4, segZ: 4)
        let target = MeshHandle.plane(width: 6, depth: 6)
        let receiver = SceneObject(id: hostID, name: "Grip", collectionID: root,
                                   kind: .mesh(.init(meshID: cage.meshID)))
        let form = SceneObject(id: targetID, name: "Form", collectionID: root,
                               transform: Transform(translation: SIMD3(0,1,0)), viewportVisible: false,
                               renderVisible: false, kind: .mesh(.init(meshID: target.meshID)))
        scene.objects = [hostID: receiver, targetID: form]
        scene.objectOrder = [hostID, targetID]
        scene.collections[root]?.objectIDs = scene.objectOrder
        scene.meshes = [cage.meshID: cage, target.meshID: target]
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let rejected = await registry.callTool(name: "modifier_add", arguments: [
            "object": .string("Grip"), "kind": .string("shrinkwrap"), "targetObject": .string("Grip")
        ])
        XCTAssertTrue(rejected.isError)
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(unchanged.semanticHash(), scene.semanticHash())
        for kind in ["shrinkwrap", "transfer", "lattice", "weightedNormal", "weld"] {
            let response = await registry.callTool(name: "modifier_add", arguments: [
                "object": .string("Grip"), "kind": .string(kind), "targetObject": .string("Form")
            ])
            XCTAssertFalse(response.isError, kind)
        }
        let edited = await host.readSnapshot()
        let stack = try XCTUnwrap(edited.objects[hostID]?.kind.meshData?.modifiers)
        XCTAssertEqual(stack.count, 5)
        let applied = await registry.callTool(name: "modifier_apply_through", arguments: [
            "object": .string("Grip"), "modifierID": .string(try XCTUnwrap(stack.first).id.uuidString)
        ])
        XCTAssertFalse(applied.isError)
        let baked = await host.readSnapshot()
        let data = try XCTUnwrap(baked.objects[hostID]?.kind.meshData)
        XCTAssertEqual(data.modifiers, Array(stack.dropFirst()))
        let projected = try XCTUnwrap(baked.meshes[data.meshID])
        for vertex in projected.vertices { XCTAssertEqual(vertex.position.y, 1, accuracy: 1e-8) }
        XCTAssertEqual(baked.meshes[cage.meshID]?.vertices.first?.position.y, 0)
        let restored = try await host.undo()
        XCTAssertEqual(restored.snapshot.semanticHash(), edited.semanticHash())
    }
}
