import XCTest
import PolyCore
@testable import PolyMCP

final class SettingCheckTests: XCTestCase {
    private func call(_ host: InMemoryMCPDocumentHost, _ tool: String, _ settings: [String: JSONValue]) async throws -> (isError: Bool, text: String) {
        let result = await MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()).callTool(name: tool, arguments: settings)
        guard case .text(let text) = result.content.first else { throw CocoaError(.coderInvalidValue) }
        return (result.isError, text)
    }

    func testWrongNameIsRefusedAndChangesNothing() async throws {
        let host = InMemoryMCPDocumentHost()
        let before = await host.readSnapshot()
        let object = try XCTUnwrap(before.objects.values.first { $0.kind.meshData != nil })
        let place: JSONValue = .array([.int(1), .int(2), .int(3)])
        let reply = try await call(host, "object_transform", ["object": .string(object.name), "position": place])
        XCTAssertTrue(reply.isError)
        XCTAssertTrue(reply.text.contains("UNKNOWN_SETTING"))
        XCTAssertTrue(reply.text.contains("Use 'translation' instead of 'position'."), reply.text)
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, before.revision)

        let moved = try await call(host, "object_transform", ["object": .string(object.name), "translation": place])
        XCTAssertFalse(moved.isError)
        let end = await host.readSnapshot()
        XCTAssertEqual(end.objects[object.id]?.transform.translation, [1, 2, 3])
    }

    func testHintsNameTheRightSetting() {
        for (tool, wrong, right) in [("object_add_primitive", "type", "kind"), ("object_add_primitive", "Translation", "translation"),
                                     ("object_transform", "objectID", "object"), ("object_transform", "rotation", "rotationDegrees"),
                                     ("material_create", "color", "baseColor"), ("material_create", "roughnes", "roughness")] {
            XCTAssertThrowsError(try MCPToolRegistry.checkSettings(of: tool, in: [wrong: .int(1)])) { error in
                let hint = (error as? MCPToolError)?.suggestedAction ?? ""
                XCTAssertTrue(hint.contains("Use '\(right)' instead of '\(wrong)'."), "\(tool): \(hint)")
            }
        }
        XCTAssertThrowsError(try MCPToolRegistry.checkSettings(of: "scene_undo", in: ["steps": .int(2)])) {
            XCTAssertEqual(($0 as? MCPToolError)?.suggestedAction, "scene_undo has no settings.")
        }
    }

    func testDescribedAndEmptySettingsPass() throws {
        for schema in MCPToolRegistry.allSchemas {
            let all = (schema.inputSchema["properties"]?.objectValue ?? [:]).mapValues { _ in JSONValue.int(1) }
            XCTAssertNoThrow(try MCPToolRegistry.checkSettings(of: schema.name, in: all), schema.name)
        }
        XCTAssertNoThrow(try MCPToolRegistry.checkSettings(of: "scene_undo", in: ["steps": .null]))
    }

    func testSettingsThatToolsReadAreDescribed() {
        func has(_ tool: String, _ names: [String]) {
            XCTAssertNoThrow(try MCPToolRegistry.checkSettings(of: tool, in: Dictionary(uniqueKeysWithValues: names.map { ($0, .int(1)) })), tool)
        }
        has("object_add_light", ["width", "height"])
        has("mesh_sculpt_stroke", ["radialSymmetryCount", "radialSymmetryAxis"])
        has("constraint_add", ["useX", "useY", "useZ"])
        has("modifier_add", ["operation", "target"])
        for shape in ["terrain", "gemstone", "archway", "geodesic_dome", "arched_bridge", "boat_hull", "wine_glass", "cliff_island",
                      "ceramic_teapot", "battlement_wall", "lantern_post", "airship", "royal_crown"] { has("object_add_" + shape, ["scale", "rotationDegrees"]) }
    }

    /// A setting that a tool looks at but does not describe is refused, so an agent could never use it.
    func testEverySettingThatIsReadIsDescribed() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/PolyMCP")
        guard FileManager.default.fileExists(atPath: folder.path) else { throw XCTSkip("The source is not on this Mac.") }
        let scan = try HandlerSettings(folder: folder)
        // These share one handler that picks by name, so a setting counts when any of the family describes it.
        let families = ["material_nodes_", "geo_nodes_", "geo_group_", "session_", "script_"]
        // The FBX reader's setting, passed by the import that both formats share.
        // The canvas has a sample count of its own, called samples, which the shared settings know as spp and quality.
        let known: [String: Set<String>] = ["import_usdz": ["staticOnly"], "composite_graph": ["spp", "quality"]]
        func described(_ schema: MCPToolSchema) -> Set<String> { Set((schema.inputSchema["properties"]?.objectValue ?? [:]).keys) }

        var missing = [String: [String]]()
        for schema in MCPToolRegistry.allSchemas where schema.name != "tools_run" {
            guard let reads = scan.tools[schema.name] else { XCTFail("\(schema.name) is listed but nothing runs it."); continue }
            var names = described(schema).union(known[schema.name] ?? [])
            if let family = families.first(where: schema.name.hasPrefix) {
                for other in MCPToolRegistry.allSchemas where other.name.hasPrefix(family) { names.formUnion(described(other)) }
            }
            for setting in reads.subtracting(names) { missing[setting, default: []].append(schema.name) }
        }
        XCTAssertEqual(missing, [:])
        // The scan has to follow settings through helpers, or it would find nothing and always pass.
        XCTAssertTrue(scan.tools["object_add_gear"]?.isSuperset(of: ["scale", "material", "translation"]) == true)
    }
}
