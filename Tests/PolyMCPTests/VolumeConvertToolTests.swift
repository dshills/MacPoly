import PolyCore
@testable import PolyMCP
import XCTest

final class VolumeConvertToolTests: XCTestCase {
    private func registry() throws -> (MCPToolRegistry, InMemoryMCPDocumentHost, DocumentSnapshot) {
        var scene = DocumentSnapshot.makeEmpty()
        let smoke = SceneObject(name: "Plume", collectionID: scene.rootCollectionID, kind: .empty, volume: SceneVolume(kind: .smoke, size: [2, 2, 2]))
        let raw = SceneObject(name: "Unbaked", collectionID: scene.rootCollectionID, kind: .empty, volume: SceneVolume(kind: .smoke, size: [2, 2, 2]))
        let mesh = MeshHandle.uvSphere(radius: 0.5), ball = SceneObject(name: "Ball", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        let bake = try VolumeBake.synthetic(dimensions: [24, 24, 24], frameCount: 5) { frame, q in (max(0, 0.1 * Double(frame) - ((q - 0.5) * (q - 0.5)).sum().squareRoot()) * 4, 0, 0) }
        for command in [.addObject(object: smoke), .addObject(object: raw), .addObject(object: ball, mesh: mesh), .setVolumeBake(objectID: smoke.id, bake)] as [DocumentCommand] {
            scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        }
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        return (MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), host, scene)
    }

    func testSmokeBecomesAMeshAndAMeshBecomesFog() async throws {
        let (tools, host, scene) = try registry()
        let mesh = await tools.callTool(name: "volume_convert", arguments: ["objects": .array([.string("Plume")]), "detail": .int(40)])
        XCTAssertFalse(mesh.isError, "\(mesh)")
        var now = await host.readSnapshot()
        let made = try XCTUnwrap(now.objects.values.first { $0.name == "Plume Mesh" }?.kind.meshData)
        XCTAssertGreaterThan(now.meshes[made.meshID]?.triangleCount ?? 0, 100)
        _ = try await host.undo()
        now = await host.readSnapshot()
        XCTAssertEqual(now.semanticHash(), scene.semanticHash(), "one step takes it back")

        let fog = await tools.callTool(name: "volume_convert", arguments: ["objects": .array([.string("Ball")]), "softness": .double(0.1), "detail": .int(32), "hideSource": .bool(false)])
        XCTAssertFalse(fog.isError, "\(fog)")
        now = await host.readSnapshot()
        let shape = try XCTUnwrap(now.objects.values.first { $0.name == "Ball Fog" })
        XCTAssertEqual(shape.volume?.fog?.isShaped, true)
        XCTAssertNotNil(now.volumeBakes[shape.id])
        XCTAssertEqual(now.objects.values.first { $0.name == "Ball" }?.viewportVisible, true)
    }

    func testRefusalsChangeNothing() async throws {
        let (tools, host, scene) = try registry()
        let cases: [([String: JSONValue], String)] = [
            (["objects": .array([.string("Unbaked")])], "Bake"), (["objects": .array([.string("Plume"), .string("Ball")])], "one smoke"),
            (["objects": .array([.string("Plume")]), "frame": .int(0)], "no smoke at this frame"), (["objects": .array([.string("Plume")]), "keep": .double(2)], "how much to keep"),
            (["objects": .array([.string("Ball")]), "keep": .double(0.5)], "smoke and fire"), (["objects": .array([.string("Ball"), .string("Ball")])], "twice"),
            (["objects": .array([])], "list"), (["objects": .array([.string("Ball")]), "shape": .string("round")], "shape")]
        for (arguments, part) in cases {
            let refused = await tools.callTool(name: "volume_convert", arguments: arguments)
            XCTAssertTrue(refused.isError && "\(refused)".contains(part), "\(part): \(refused)")
        }
        let same = await host.readSnapshot()
        XCTAssertEqual(same.semanticHash(), scene.semanticHash())
    }

    func testItsDescriptionIsShortAndListedOnce() {
        for schema in MCPToolRegistry.volumeConvertSchemas {
            XCTAssertLessThanOrEqual(schema.description.count, 200)
            XCTAssertEqual(MCPToolRegistry.allSchemas.filter { $0.name == schema.name }.count, 1)
        }
    }
}
