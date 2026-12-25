import XCTest
import PolyCore
@testable import PolyMCP

/// The points of one part, and the export of one part.
final class MeshPointToolTests: XCTestCase {
    private func answer(_ tools: MCPToolRegistry, _ name: String, _ args: [String: JSONValue], fails: Bool = false, line: UInt = #line) async throws -> JSONValue {
        let response = await tools.callTool(name: name, arguments: args)
        XCTAssertEqual(response.isError, fails, "\(response.content)", line: line)
        guard case .text(let text) = response.content.first else { throw PolyCoreError.invalidOperation("No payload") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    /// An arm with a glove below it.
    private func scene() -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube(size: [2, 2, 2])
        doc.meshes[mesh.meshID] = mesh
        let arm = SceneObject(name: "Arm", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 5, 0]), kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil])))
        let glove = SceneObject(name: "Glove", collectionID: doc.rootCollectionID, parentID: arm.id, transform: Transform(translation: [10, 0, 0]), kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil])))
        for object in [arm, glove] { doc.objects[object.id] = object }
        doc.objectOrder = [arm.id, glove.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [arm.id, glove.id]
        return doc
    }

    private func heights(_ reply: JSONValue) -> Set<Double> { Set((reply["points"]?.arrayValue ?? []).compactMap { $0["position"]?.vec3Value?.y }) }

    func testPointsOfOnePart() async throws {
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene()), tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let before = await host.readSnapshot().revision
        let world = try await answer(tools, "mesh_points", ["object": .string("Glove")])
        XCTAssertEqual(world["vertexCount"]?.intValue, 8)
        XCTAssertEqual(heights(world), [4, 6])
        XCTAssertEqual(Set((world["points"]?.arrayValue ?? []).compactMap { $0["position"]?.vec3Value?.x }), [9, 11])
        let own = try await answer(tools, "mesh_points", ["object": .string("Glove"), "space": .string("object")])
        XCTAssertEqual(heights(own), [-1, 1])
        let shown = try await answer(tools, "mesh_points", ["object": .string("Glove"), "frame": .int(0)])
        XCTAssertEqual(shown["points"], world["points"])

        let first = try await answer(tools, "mesh_points", ["object": .string("Arm"), "limit": .int(3)])
        XCTAssertEqual(first["continueAfter"]?.intValue, 3)
        let rest = try await answer(tools, "mesh_points", ["object": .string("Arm"), "after": .int(3)])
        XCTAssertEqual(rest["points"]?.arrayValue?.count, 5)
        XCTAssertNil(rest["continueAfter"])
        let some = try await answer(tools, "mesh_points", ["object": .string("Arm"), "vertexIDs": .array([.int(2), .int(7)])])
        XCTAssertEqual(some["points"]?.arrayValue?.compactMap { $0["vertexID"]?.intValue }, [2, 7])
        for wrong: [String: JSONValue] in [["limit": .int(0)], ["limit": .int(5001)], ["vertexIDs": .array([.int(9)])], ["space": .string("moon")]] {
            _ = try await answer(tools, "mesh_points", wrong.merging(["object": .string("Arm")]) { a, _ in a }, fails: true)
        }
        let after = await host.readSnapshot().revision
        XCTAssertEqual(before, after)
        XCTAssertTrue(MCPToolGuide.onlyLooks("mesh_points"))
    }

    func testPointsAtAFrameHaveModifiers() async throws {
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene()), tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        _ = try await answer(tools, "modifier_add", ["object": .string("Glove"), "kind": .string("subdivide")])
        let edited = try await answer(tools, "mesh_points", ["object": .string("Glove")])
        XCTAssertEqual(edited["vertexCount"]?.intValue, 8)
        let shown = try await answer(tools, "mesh_points", ["object": .string("Glove"), "frame": .int(0)])
        XCTAssertGreaterThan(shown["vertexCount"]?.intValue ?? 0, 8)
        XCTAssertNotNil(shown["note"])
    }

    func testPointsFollowThePose() async throws {
        var doc = scene()
        let rig = SkeletonResource.makeTwoBoneRig()
        doc.skeletons[rig.id] = rig
        let tools = MCPToolRegistry(host: InMemoryMCPDocumentHost(initialSnapshot: doc), renderEngine: MCPRenderEngine())
        _ = try await answer(tools, "rig_set_weights", ["object": .string("Glove"), "skeleton": .string(rig.name), "weights": .array([.object(["bones": .object([rig.joints[0].name: .int(1)])])])])
        let asked: [String: JSONValue] = ["object": .string("Glove"), "frame": .int(0)], before = try await answer(tools, "mesh_points", asked)
        _ = try await answer(tools, "rig_pose_joint", ["skeleton": .string(rig.name), "joint": .string(rig.joints[0].name), "rotationDegrees": .array([.int(0), .int(0), .int(90)])])
        let after = try await answer(tools, "mesh_points", asked)
        XCTAssertEqual(after["vertexCount"]?.intValue, 8)
        XCTAssertNotEqual(heights(after), heights(before))
    }

    func testMaterialsOfOneObject() async throws {
        var doc = scene()
        let oak = MaterialResource(id: MaterialID(), name: "Oak"), steel = MaterialResource(id: MaterialID(), name: "Steel"), spare = MaterialResource(id: MaterialID(), name: "Spare")
        for material in [oak, steel, spare] { doc.materials[material.id] = material }
        for (id, material) in zip(doc.objectOrder, [oak, steel]) {
            guard case .mesh(var data) = doc.objects[id]?.kind else { return XCTFail("No mesh") }
            data.materialSlots = [material.id, material.id]
            doc.objects[id]?.kind = .mesh(data)
        }
        let tools = MCPToolRegistry(host: InMemoryMCPDocumentHost(initialSnapshot: doc), renderEngine: MCPRenderEngine())
        func names(_ settings: [String: JSONValue]) async throws -> [String] {
            try await answer(tools, "scene_inspect_material_usage", settings)["materials"]?.arrayValue?.compactMap { $0["name"]?.stringValue } ?? []
        }
        let every = try await answer(tools, "scene_inspect_material_usage", [:]), first = every["materials"]?.arrayValue?.first
        XCTAssertEqual(first?["id"]?.stringValue, oak.id.uuidString)
        XCTAssertEqual(first?["objects"], .array([.string("Arm")]))
        XCTAssertEqual(first?["referenceCount"]?.intValue, 2)
        XCTAssertTrue(every["unusedMaterials"]?.arrayValue?.contains(.string("Spare")) == true)
        let arm = try await names(["object": .string("Arm")]), glove = try await names(["object": .string("Glove")]), found = try await names(["match": .string("STE")])
        XCTAssertEqual([arm, glove, found], [["Oak", "Steel"], ["Steel"], ["Steel"]])
        let page = try await answer(tools, "scene_inspect_material_usage", ["limit": .int(1)])
        XCTAssertNotNil(page["more"])
        _ = try await answer(tools, "scene_inspect_material_usage", ["limit": .int(0)], fails: true)
    }

    func testExportOfOnePartAlone() async throws {
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene()), tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let folder = FileManager.default.temporaryDirectory.appending(path: "points-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        func points(_ settings: [String: JSONValue]) async throws -> Int {
            let file = folder.appending(path: "part.obj")
            _ = try await answer(tools, "export_obj", settings.merging(["outputPath": .string(file.path), "allowLoss": .array([.string("all")])]) { a, _ in a })
            // Different places, because the file may write a point once for every corner.
            return Set(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").filter { $0.hasPrefix("v ") }).count
        }
        let both = try await points(["object": .string("Arm")]), arm = try await points(["object": .string("Arm"), "children": .bool(false)]), glove = try await points(["object": .string("Glove")])
        XCTAssertEqual([both, arm, glove], [16, 8, 8])
        _ = try await answer(tools, "export_obj", ["outputPath": .string(folder.path + "/x.obj"), "children": .bool(false)], fails: true)
    }
}
