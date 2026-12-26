import XCTest
import PolyCore
@testable import PolyMCP

final class QuadRemeshToolTests: XCTestCase {
    func testLiveRemeshReportsTheRequestedFrameAndCanBakeInstead() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, id = ObjectID(), cube = MeshHandle.cube()
        let rig = SkeletonResource.makeTwoBoneRig()
        let skin = MeshSkinBinding(skeletonID: rig.id, vertexWeights: Dictionary(uniqueKeysWithValues:
            cube.vertices.map { ($0.id, VertexSkinInfluence()) }))
        scene.skeletons[rig.id] = rig
        scene.objects[id] = SceneObject(id: id, name: "Hand", collectionID: root, kind: .mesh(.init(meshID: cube.meshID, skinBinding: skin)))
        scene.objectOrder = [id]
        scene.collections[root]?.objectIDs = [id]
        scene.meshes[cube.meshID] = cube
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let args: [String: JSONValue] = ["object": .string("Hand"), "targetFaces": .int(120), "inspectFrame": .int(18)]
        let result = await registry.callTool(name: "mesh_quad_remesh", arguments: args)
        XCTAssertFalse(result.isError)
        guard case .text(let text)? = result.content.first,
              case .object(let output) = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)),
              case .object(let report)? = output["rig"] else { return XCTFail("Missing rig report.") }
        let after = await host.readSnapshot()
        let bound = try XCTUnwrap(after.objects.values.first { $0.name == "Hand Retopo" }?.kind.meshData?.skinBinding)
        XCTAssertEqual(bound.skeletonID, rig.id)
        XCTAssertEqual(report["boundVertices"]?.intValue, bound.vertexWeights.count)
        XCTAssertEqual(report["frame"]?.intValue, 18)
        XCTAssertLessThan(try XCTUnwrap(report["maximumSkinGapMeters"]?.doubleValue), 0.001)
        _ = try await host.undo()
        let baked = await registry.callTool(name: "mesh_quad_remesh", arguments: args.merging(["transferRig": .bool(false)]) { _, b in b })
        XCTAssertFalse(baked.isError)
        let still = await host.readSnapshot()
        let unbound = try XCTUnwrap(still.objects.values.first { $0.name == "Hand Retopo" }?.kind.meshData)
        XCTAssertNil(unbound.skinBinding)
    }

    func testRemeshWithPaintAndAnEditableCurve() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, id = ObjectID(), path = ObjectID()
        let plane = MeshHandle.plane(segX: 64, segZ: 64)
        let mesh = try XCTUnwrap(plane.withMask(plane.vertices.map { $0.position.x < 0 ? 1 : 0 }))
        let curve = CurveSource(points: [CurvePoint([-0.85, 0, -0.85]), CurvePoint([0.85, 0, 0.85])])
        let guide = try CurveSweep.mesh(curve, id: MeshID())
        scene.objects[id] = SceneObject(id: id, name: "Panel", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID)))
        scene.objects[path] = SceneObject(id: path, name: "Diagonal", collectionID: root, kind: .mesh(.init(meshID: guide.meshID)))
        scene.objectOrder = [id, path]
        scene.collections[root]?.objectIDs = scene.objectOrder
        scene.meshes = [mesh.meshID: mesh, guide.meshID: guide]
        scene.geometrySources[guide.meshID] = .curve(curve)
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let response = await registry.callTool(name: "mesh_quad_remesh", arguments: [
            "object": .string("Panel"), "targetFaces": .int(800), "maskStrength": .int(1), "flowGuide": .string("Diagonal")
        ])
        XCTAssertFalse(response.isError)
        let after = await host.readSnapshot()
        let target = try XCTUnwrap(after.objects.values.first { $0.name == "Panel Retopo" }?.kind.meshData)
        let made = try XCTUnwrap(after.meshes[target.meshID])
        var settings = QuadRemeshSettings(targetFaces: 800)
        settings.maskStrength = 1
        settings.flowGuide = try curve.evaluatedVertices().map(\.position)
        // A new-object command gives the mesh an independent UUID. Compare
        // the entire serialized mesh after assigning that same identity.
        let expected = try mesh.quadRemesh(settings).mesh.clone(withNewID: made.meshID)
        XCTAssertNotEqual(made.meshID, mesh.meshID)
        XCTAssertEqual(made.contentHashHex, expected.contentHashHex)
        XCTAssertEqual(after.geometrySources[guide.meshID], .curve(curve))
    }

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
        for bad in [["symmetry": JSONValue.string("q")], ["faces": .string("hex")], ["targetFaces": .int(1)],
                    ["flowGuide": .string("Bust")], ["maskStrength": .int(2)],
                    ["inspectFrame": .int(1_000_001)], ["transferRig": .string("no")]] {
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
