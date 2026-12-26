import PolyCore
@testable import PolyMCP
import XCTest

final class RealisticToolTests: XCTestCase {
    func testPreviewChangesNothingAndApplyIsOneUndo() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, id = ObjectID(), mesh = MeshHandle.cube(), wood = MaterialResource(name: "Oak")
        scene.objects = [id: SceneObject(id: id, name: "Crate", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [wood.id])))]
        scene.objectOrder = [id]
        scene.collections[root]?.objectIDs = [id]
        scene.meshes = [mesh.meshID: mesh]
        scene.materials = [wood.id: wood]
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let report = await registry.callTool(name: "make_realistic", arguments: ["preview": .bool(true)])
        XCTAssertNotEqual(report.isError, true)
        var now = await host.readSnapshot()
        XCTAssertEqual(now.materials[wood.id], wood)
        let applied = await registry.callTool(name: "make_realistic", arguments: ["objects": .array([.string("Crate")]), "leaveOut": .array([.string("edges"), .string("grain")])])
        XCTAssertNotEqual(applied.isError, true)
        now = await host.readSnapshot()
        XCTAssertNotNil(now.materials[wood.id]?.normalTexture)
        XCTAssertNil(now.materials[wood.id]?.baseColorTexture)
        let history = await host.readHistorySummary()
        XCTAssertEqual(history.undoCount, 1)
        _ = try await host.undo()
        let rain = await registry.callTool(name: "make_realistic", arguments: ["weather": .string("rain"), "leaveOut": .array([.string("edges")])])
        XCTAssertNotEqual(rain.isError, true)
        now = await host.readSnapshot()
        XCTAssertEqual(now.environment.weather?.kind, .rain)
        XCTAssertNotNil(now.materials[wood.id]?.normalTexture)
        _ = try await host.undo()
        now = await host.readSnapshot()
        XCTAssertEqual(now.environment, scene.environment)
        XCTAssertEqual(now.objects, scene.objects)
        XCTAssertEqual(now.materials, scene.materials)
        XCTAssertEqual(now.renderSettings, scene.renderSettings)
        let wrong = await registry.callTool(name: "make_realistic", arguments: ["surface": .string("cheese")])
        XCTAssertEqual(wrong.isError, true)
        let unknown = await registry.callTool(name: "make_realistic", arguments: ["leaveOut": .array([.string("magic")])])
        XCTAssertEqual(unknown.isError, true)
    }
}
