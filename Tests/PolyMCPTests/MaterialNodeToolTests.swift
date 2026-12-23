import PolyCore
import PolyEvaluation
@testable import PolyMCP
import XCTest

final class MaterialNodeToolTests: XCTestCase {
    private func setup() throws -> (host: InMemoryMCPDocumentHost, registry: MCPToolRegistry, scene: DocumentSnapshot, material: MaterialID, image: ImageID) {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, id = ObjectID(), mesh = MeshHandle.cube(), paint = MaterialResource(name: "Paint")
        let picture = ImageResource(name: "Scratches", format: .png, width: 1, height: 1,
            encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([90, 90, 90, 255]), width: 1, height: 1).get())
        scene.objects = [id: SceneObject(id: id, name: "Crate", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [paint.id])))]
        scene.objectOrder = [id]
        scene.collections[root]?.objectIDs = [id]
        scene.meshes = [mesh.meshID: mesh]
        scene.materials = [paint.id: paint]
        scene.images = [picture.id: picture]
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        return (host, MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), scene, paint.id, picture.id)
    }

    private func json(_ text: String) throws -> [String: JSONValue] {
        try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).objectValue)
    }

    private func value(_ result: MCPToolCallResult) throws -> JSONValue {
        for item in result.content { if case .text(let text) = item { return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) } }
        throw XCTSkip("The result has no text.")
    }

    private let rust = """
        {"material": "Paint", "resolution": 256, "nodes": [
          {"id": "noise", "kind": "noiseTexture", "settings": {"scale": 12, "type": "ridged"}},
          {"id": "ramp", "kind": "colorRamp", "ramp": [{"position": 0, "color": [0.1, 0.02, 0.01]}, {"position": 0.4, "color": [0.5, 0.2, 0.05]}, {"position": 1, "color": [0.6, 0.6, 0.6]}]},
          {"id": "photo", "kind": "imageTexture", "name": "Marks", "image": "Scratches", "wrap": "mirroredRepeat", "settings": {"colorSpace": "data"}},
          {"id": "out", "kind": "principledOutput", "settings": {"metallic": 0.5}}],
         "links": [{"from": "noise.Fac", "to": "ramp.Fac"}, {"from": "ramp.Color", "to": "out.BaseColor"}, {"from": "photo.Color", "to": "out.Roughness"}]}
        """

    func testCatalogueComesFromTheNodesThemselves() async throws {
        let (_, registry, _, _, _) = try setup()
        let all = try value(await registry.callTool(name: "material_nodes_catalog", arguments: [:]))
        XCTAssertEqual(all["nodes"]?.arrayValue?.compactMap { $0["kind"]?.stringValue }, ShaderNodeKind.allCases.map(\.rawValue))
        let bricks = try value(await registry.callTool(name: "material_nodes_catalog", arguments: ["search": .string("mortar rows")]))
        let item = try XCTUnwrap(bricks["nodes"]?.arrayValue?.first)
        XCTAssertEqual(item["kind"], .string("brickTexture"))
        XCTAssertEqual(item["settings"]?.arrayValue?.count, ShaderNodeKind.brickTexture.settings.count)
    }

    func testEveryToolIsListedOnceAndDispatched() async throws {
        let (_, registry, _, _, _) = try setup()
        let names = MCPToolRegistry.allSchemas.map(\.name)
        XCTAssertEqual(Set(names).count, names.count)
        for schema in MCPToolRegistry.materialNodeSchemas {
            XCTAssertTrue(names.contains(schema.name))
            let result = await registry.callTool(name: schema.name, arguments: ["material": .string("Nothing")])
            XCTAssertFalse("\(result)".contains("UNKNOWN_TOOL"), schema.name)
        }
    }

    func testRefusalsNameTheProblemAndChangeNothing() async throws {
        let (host, registry, scene, _, _) = try setup()
        func surface(_ more: String, _ links: String = "[]") -> String {
            "{\"material\": \"Paint\", \"nodes\": [{\"id\": \"out\", \"kind\": \"principledOutput\"}\(more)], \"links\": \(links)}"
        }
        let refusals: [(String, String, String)] = [
            ("material_nodes_get", #"{"material": "Paint"}"#, "NO_MATERIAL_NODES"),
            ("material_nodes_edit", #"{"material": "Paint", "steps": [{"do": "remove", "node": "x"}]}"#, "NO_MATERIAL_NODES"),
            ("material_nodes_remove", #"{"material": "Paint"}"#, "NO_MATERIAL_NODES"),
            ("material_nodes_set", #"{"material": "Lava", "nodes": []}"#, "MATERIAL_NOT_FOUND"),
            ("material_nodes_set", #"{"material": "Paint", "nodes": []}"#, "1 to 512"),
            ("material_nodes_set", #"{"material": "Paint", "nodes": [{"id": "a", "kind": "value"}]}"#, "exactly one Surface"),
            ("material_nodes_set", surface(#", {"id": "a", "kind": "lava"}"#), "Unknown node kind"),
            ("material_nodes_set", surface(#", {"kind": "value"}"#), "needs an id"),
            ("material_nodes_set", surface(#", {"id": "out", "kind": "value"}"#), "different short id"),
            ("material_nodes_set", surface(#", {"id": "a", "kind": "noiseTexture", "settings": {"size": 3}}"#), "no setting"),
            ("material_nodes_set", surface(#", {"id": "a", "kind": "noiseTexture", "settings": {"scale": -4}}"#), "takes 0 to"),
            ("material_nodes_set", surface(#", {"id": "a", "kind": "noiseTexture", "settings": {"detail": 2.5}}"#), "whole number"),
            ("material_nodes_set", surface(#", {"id": "a", "kind": "noiseTexture", "settings": {"type": "lumpy"}}"#), "turbulence"),
            ("material_nodes_set", surface(#", {"id": "a", "kind": "colorRamp", "ramp": []}"#), "1 to 32"),
            ("material_nodes_set", surface(#", {"id": "a", "kind": "colorCurves", "curves": {"all": [[0, 0]]}}"#), "2 to 16"),
            ("material_nodes_set", surface(#", {"id": "a", "kind": "imageTexture", "image": "Lost"}"#), "IMAGE_NOT_FOUND"),
            ("material_nodes_set", surface(#", {"id": "a", "kind": "value", "image": "Scratches"}"#), "Only an imageTexture"),
            ("material_nodes_set", surface(#", {"id": "a", "kind": "value"}"#, #"[{"from": "a.Lava", "to": "out.Alpha"}]"#), "no such output"),
            ("material_nodes_set", surface(#", {"id": "a", "kind": "value"}"#, #"[{"from": "b.Value", "to": "out.Alpha"}]"#), "no node called"),
            ("material_nodes_set", surface(#", {"id": "a", "kind": "gamma"}"#, #"[{"from": "a.Color", "to": "a.Color"}]"#), "loop"),
            ("material_nodes_set", #"{"material": "Paint", "resolution": 300, "nodes": [{"id": "out", "kind": "principledOutput"}]}"#, "INVALID_RESOLUTION"),
            ("material_nodes_set", #"{"material": "Paint", "followObject": "Ghost", "nodes": [{"id": "out", "kind": "principledOutput"}]}"#, "OBJECT_NOT_FOUND"),
            ("material_nodes_apply_ready", #"{"material": "Paint", "ready": "cheese"}"#, "Ready materials are")
        ]
        for (tool, text, reason) in refusals {
            let result = await registry.callTool(name: tool, arguments: try json(text))
            XCTAssertTrue(result.isError, "\(tool) \(text)")
            XCTAssertTrue("\(result)".contains(reason), "Expected “\(reason)” for \(text), got \(result)")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), scene.semanticHash())
    }

    // The tests below make images, so they need the finished engine.

    func testBuildReadEditUndoAndRemove() async throws {
        let (host, registry, scene, id, picture) = try setup()
        let made = try await registry.callTool(name: "material_nodes_set", arguments: json(rust))
        XCTAssertFalse(made.isError, "\(made)")
        let first = await host.readSnapshot(), material = try XCTUnwrap(first.materials[id]), graph = try XCTUnwrap(material.shaderGraph)
        XCTAssertEqual(graph.maps?.resolution, 256)
        XCTAssertEqual(graph.links.count, 3)
        XCTAssertEqual(graph.nodes.first { $0.kind == .colorRamp }?.ramp.stops.count, 3)
        XCTAssertEqual(graph.nodes.first { $0.name == "Marks" }?.texture?.imageID, picture)
        XCTAssertNotNil(material.baseColorTexture)
        XCTAssertNotNil(material.metallicRoughnessTexture)

        let steps = """
            {"material": "Paint", "resolution": 512, "steps": [
              {"do": "add", "id": "b", "kind": "bump", "settings": {"strength": 0.8}}, {"do": "connect", "from": "Noise.Fac", "to": "b.Height"},
              {"do": "connect", "from": "b.Normal", "to": "Surface.Normal"}, {"do": "disconnect", "to": "Surface.Roughness"},
              {"do": "remove", "node": "Marks"}, {"do": "set", "node": "Noise", "settings": {"scale": 3}}]}
            """
        let edited = try await registry.callTool(name: "material_nodes_edit", arguments: json(steps))
        XCTAssertFalse(edited.isError, "\(edited)")
        let second = await host.readSnapshot(), next = try XCTUnwrap(second.materials[id])
        XCTAssertNotNil(next.normalTexture)
        XCTAssertEqual(next.shaderGraph?.maps?.resolution, 512)
        XCTAssertEqual(next.shaderGraph?.nodes.count, 4)
        XCTAssertNotNil(second.images[picture], "The person's own picture stays.")
        let report = try value(await registry.callTool(name: "material_nodes_get", arguments: ["material": .string("Paint")]))
        XCTAssertEqual(report["upToDate"], .bool(true))
        XCTAssertEqual(report["problems"], .array([]))

        let bad = try await registry.callTool(name: "material_nodes_edit",
            arguments: json(#"{"material": "Paint", "steps": [{"do": "remove", "node": "Noise"}, {"do": "remove", "node": "Ghost"}]}"#))
        XCTAssertTrue(bad.isError && "\(bad)".contains("Step 2"), "\(bad)")
        let same = await host.readSnapshot()
        XCTAssertEqual(same.semanticHash(), second.semanticHash())

        let undone = try await host.undo().snapshot
        XCTAssertEqual(undone.semanticHash(), first.semanticHash(), "All steps are one undo step.")
        let gone = await registry.callTool(name: "material_nodes_remove", arguments: ["material": .string("Paint")])
        XCTAssertFalse(gone.isError, "\(gone)")
        let plain = await host.readSnapshot()
        XCTAssertNil(plain.materials[id]?.shaderGraph)
        XCTAssertNotNil(plain.materials[id]?.baseColorTexture, "The look stays.")
        _ = try await host.undo()
        let start = try await host.undo().snapshot
        XCTAssertEqual(start.semanticHash(), scene.semanticHash())
    }

    func testFollowingAShapeNeedsPermissionToUnwrapAndReportsChanges() async throws {
        let (host, registry, _, id, _) = try setup()
        var args = try json(rust)
        args["followObject"] = .string("Crate")
        let refused = await registry.callTool(name: "material_nodes_set", arguments: args)
        XCTAssertTrue(refused.isError && "\(refused)".contains("NEEDS_UNWRAP"), "\(refused)")
        args["unwrap"] = .bool(true)
        let made = await registry.callTool(name: "material_nodes_set", arguments: args)
        XCTAssertFalse(made.isError, "\(made)")
        let scene = await host.readSnapshot(), crate = try XCTUnwrap(scene.objects.values.first)
        XCTAssertEqual(scene.materials[id]?.shaderGraph?.maps?.surface?.objectID, crate.id)
        _ = try await host.applyCommand(.addModifier(objectID: crate.id, modifier: ModifierSpec(name: "Smooth", kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true))), label: "Smooth")
        let stale = try value(await registry.callTool(name: "material_nodes_get", arguments: ["material": .string("Paint")]))
        XCTAssertEqual(stale["upToDate"], .bool(false))
        let updated = await registry.callTool(name: "material_nodes_update", arguments: ["material": .string("Paint"), "unwrap": .bool(true)])
        XCTAssertFalse(updated.isError, "\(updated)")
        XCTAssertEqual(try value(updated)["upToDate"], .bool(true))
        let flat = try await registry.callTool(name: "material_nodes_edit", arguments: json(#"{"material": "Paint", "followObject": ""}"#))
        XCTAssertEqual(try value(flat)["followObject"], .null)
    }

    func testEveryReadyMaterialApplies() async throws {
        let (host, registry, _, id, _) = try setup()
        for ready in MaterialNodeStarter.allCases {
            let result = await registry.callTool(name: "material_nodes_apply_ready",
                arguments: ["material": .string("Paint"), "ready": .string(ready.rawValue), "resolution": .int(256)])
            XCTAssertFalse(result.isError, "\(ready) \(result)")
            let graph = await host.readSnapshot().materials[id]?.shaderGraph
            XCTAssertEqual(graph?.nodes.count, ready.graph().nodes.count)
        }
    }
}
