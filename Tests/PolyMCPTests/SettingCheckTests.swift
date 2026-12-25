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
        let reply = try await call(host, "object_transform", ["object": .string(object.name), "moveTo": place])
        XCTAssertTrue(reply.isError)
        XCTAssertTrue(reply.text.contains("UNKNOWN_SETTING"))
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, before.revision)

        let moved = try await call(host, "object_transform", ["object": .string(object.name), "translation": place])
        XCTAssertFalse(moved.isError)
        let end = await host.readSnapshot()
        XCTAssertEqual(end.objects[object.id]?.transform.translation, [1, 2, 3])
    }

    /// An agent that learned one tool can use the same words with the others.
    func testTheSameThingMayHaveItsOtherName() async throws {
        let host = InMemoryMCPDocumentHost()
        let start = await host.readSnapshot()
        let object = try XCTUnwrap(start.objects.values.first { $0.kind.meshData != nil })
        let place: JSONValue = .array([.int(1), .int(2), .int(3)])
        let moved = try await call(host, "object_transform", ["objectName": .string(object.name), "position": place])
        XCTAssertFalse(moved.isError, moved.text)
        let end = await host.readSnapshot()
        XCTAssertEqual(end.objects[object.id]?.transform.translation, [1, 2, 3])
        for (tool, settings) in [("object_add_light", ["kind": .string("point"), "translation": place]), ("camera_frame_subject", ["object": .string(object.name)])] as [(String, [String: JSONValue])] {
            let reply = try await call(host, tool, settings)
            XCTAssertFalse(reply.isError, reply.text)
        }
        let light = await host.readSnapshot().objects.values.first { if case .light = $0.kind { $0.transform.translation == [1, 2, 3] } else { false } }
        XCTAssertNotNil(light)
        XCTAssertEqual(MCPToolRegistry.inOwnWords("asset_library", ["action": .string("list"), "query": .string("oak")])["search"], .string("oak"))
        // Two values for one setting, several objects for a single place and turns without a unit stay as they are, and are refused.
        for (tool, settings) in [("object_transform", ["translation": place, "position": place]), ("object_transform", ["objects": .array([.string("A"), .string("B")])]),
                                 ("object_transform", ["rotation": place])] as [(String, [String: JSONValue])] {
            XCTAssertEqual(MCPToolRegistry.inOwnWords(tool, settings), settings)
            XCTAssertThrowsError(try MCPToolRegistry.checkSettings(of: tool, in: settings))
        }
    }

    func testUndoTakesBackAWholeWishOrNothing() async throws {
        let host = InMemoryMCPDocumentHost(), start = await host.readSnapshot()
        for name in ["Wall", "Roof", "Door"] {
            let made = try await call(host, "object_add_primitive", ["kind": .string("cube"), "name": .string(name)])
            XCTAssertFalse(made.isError, made.text)
        }
        let tooMany = try await call(host, "scene_undo", ["steps": .int(9)])
        XCTAssertTrue(tooMany.text.contains("TOO_MANY_STEPS"), tooMany.text)
        let still = await host.readSnapshot()
        XCTAssertEqual(still.objects.count, start.objects.count + 3)
        let one = try await call(host, "scene_undo", [:])
        XCTAssertFalse(one.isError, one.text)
        let two = try await call(host, "scene_undo", ["steps": .int(2)])
        XCTAssertFalse(two.isError, two.text)
        let end = await host.readSnapshot()
        XCTAssertEqual(end.semanticHash(), start.semanticHash())
        let wrong = try await call(host, "scene_undo", ["steps": .int(0)])
        XCTAssertTrue(wrong.isError)
    }

    /// Nothing is lost without a yes. The refusal leaves an earlier file alone and names what to allow, and the export then says what stayed behind.
    func testExportAsksBeforeItLosesAndThenTellsWhatIsLost() async throws {
        let host = InMemoryMCPDocumentHost(), folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let object = try await { try XCTUnwrap($0.objects.values.first { $0.kind.meshData != nil }) }(host.readSnapshot())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let earlier = Data("earlier".utf8)
        let all: JSONValue = .array(["lighting", "optics", "materials"].map { .string($0) })
        for (tool, name, given) in [("export_glb", "cube.glb", [:]),
                                    ("game_asset_export", "cube.fbx", ["engine": .string("unity"), "objects": .array([.string(object.name)]), "overwrite": .bool(true)])] as [(String, String, [String: JSONValue])] {
            let file = folder.appendingPathComponent(name), settings = given.merging(["outputPath": .string(file.path)]) { $1 }
            try earlier.write(to: file)
            for allowed in [nil, .null, .array([])] as [JSONValue?] {
                var asked = settings
                asked["allowLoss"] = allowed
                let refused = try await call(host, tool, asked)
                XCTAssertTrue(refused.isError, refused.text)
                XCTAssertTrue(refused.text.contains("allowLoss"), refused.text)
                XCTAssertEqual(try Data(contentsOf: file), earlier, tool)
            }
            let reply = try await call(host, tool, settings.merging(["allowLoss": all]) { $1 })
            XCTAssertFalse(reply.isError, reply.text)
            let lost = try JSONDecoder().decode(JSONValue.self, from: Data(reply.text.utf8))["lost"]?.arrayValue ?? []
            XCTAssertFalse(lost.isEmpty, reply.text)
            XCTAssertNotEqual(try Data(contentsOf: file), earlier, tool)
        }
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
        XCTAssertThrowsError(try MCPToolRegistry.checkSettings(of: "scene_redo", in: ["steps": .int(2)])) {
            XCTAssertEqual(($0 as? MCPToolError)?.suggestedAction, "scene_redo has no settings.")
        }
    }

    func testDescribedAndEmptySettingsPass() throws {
        for schema in MCPToolRegistry.allSchemas {
            let all = (schema.inputSchema["properties"]?.objectValue ?? [:]).mapValues { _ in JSONValue.int(1) }
            XCTAssertNoThrow(try MCPToolRegistry.checkSettings(of: schema.name, in: all), schema.name)
        }
        XCTAssertNoThrow(try MCPToolRegistry.checkSettings(of: "scene_redo", in: ["steps": .null]))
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
        let known: [String: Set<String>] = ["import_usdz": ["staticOnly"]]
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
