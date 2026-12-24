import PolyCore
@testable import PolyMCP
import XCTest

final class TriangleBudgetToolTests: XCTestCase {
    private func registry() -> (MCPToolRegistry, InMemoryMCPDocumentHost, DocumentSnapshot) {
        var scene = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.uvSphere(radius: 1, segments: 48, rings: 24)
        let group = VertexGroup(name: "Face", weights: .init(Dictionary(uniqueKeysWithValues: mesh.vertices.filter { $0.position.y > 0.5 }.map { ($0.id, 1) })))
        var data = MeshObjectData(meshID: mesh.meshID)
        data.vertexGroups = [group]
        let object = SceneObject(name: "Ball", collectionID: scene.rootCollectionID, kind: .mesh(data))
        scene.meshes[mesh.meshID] = mesh
        scene.objects[object.id] = object
        scene.objectOrder = [object.id]
        scene.collections[scene.rootCollectionID]?.objectIDs = [object.id]
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        return (MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), host, scene)
    }

    func testReducesInOneStepAndCanOnlyTell() async throws {
        let (tools, host, scene) = registry()
        let told = await tools.callTool(name: "mesh_budget", arguments: ["object": .string("Ball"), "triangles": .int(300), "onlyTell": .bool(true)])
        XCTAssertFalse(told.isError, "\(told)")
        let same = await host.readSnapshot()
        XCTAssertEqual(same.semanticHash(), scene.semanticHash())
        let made = await tools.callTool(name: "mesh_budget", arguments: ["object": .string("Ball"), "triangles": .int(300), "protect": .array([.string("face")])])
        XCTAssertFalse(made.isError, "\(made)")
        let count = await host.readSnapshot().meshes.values.first?.triangleCount ?? 0
        XCTAssertTrue((290...300).contains(count), "\(count)")
        let back = try await host.undo()
        XCTAssertEqual(back.snapshot.semanticHash(), scene.semanticHash())
    }

    func testRefusesWithTheSmallestCount() async {
        let (tools, host, scene) = registry()
        let small = await tools.callTool(name: "mesh_budget", arguments: ["object": .string("Ball"), "triangles": .int(50), "protect": .array([.string("Face")]), "protection": .double(1)])
        XCTAssertTrue(small.isError)
        XCTAssertTrue("\(small)".contains("BUDGET_TOO_SMALL") && "\(small)".contains("smallest"), "\(small)")
        for wrong in [["triangles": .string("many")], ["triangles": .int(100), "protect": .array([.string("Nose")])], ["triangles": .int(100), "share": .double(0.5)], ["triangles": .int(100), "protection": .double(3)]] as [[String: JSONValue]] {
            let refused = await tools.callTool(name: "mesh_budget", arguments: wrong.merging(["object": .string("Ball")]) { a, _ in a })
            XCTAssertTrue(refused.isError, "\(wrong)")
        }
        let same = await host.readSnapshot()
        XCTAssertEqual(same.semanticHash(), scene.semanticHash())
    }

    func testItsDescriptionIsShortAndListedOnce() {
        for schema in MCPToolRegistry.triangleBudgetSchemas {
            XCTAssertLessThanOrEqual(schema.description.count, 200)
            XCTAssertEqual(MCPToolRegistry.allSchemas.filter { $0.name == schema.name }.count, 1)
        }
    }
}
