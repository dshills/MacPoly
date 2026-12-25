import XCTest
import PolyCore
@testable import PolyMCP

final class ToolGuideTests: XCTestCase {
    private func ask(_ server: MacPolyMCPServer, _ method: String, _ params: [String: JSONValue] = [:]) async throws -> JSONValue {
        let message = JSONValue.object(["jsonrpc": .string("2.0"), "id": .int(1), "method": .string(method), "params": .object(params)])
        let maybe = await server.handleJSONRPCMessage(message.toCompactJSONString())
        return try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(try XCTUnwrap(maybe).utf8))["result"])
    }
    private func call(_ server: MacPolyMCPServer, _ tool: String, _ settings: [String: JSONValue]) async throws -> (isError: Bool, reply: JSONValue) {
        let result = try await ask(server, "tools/call", ["name": .string(tool), "arguments": .object(settings)])
        let text = try XCTUnwrap(result["content"]?.arrayValue?.first?["text"]?.stringValue)
        return (result["isError"]?.boolValue ?? false, try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)))
    }

    func testListIsShortAndEveryToolIsReachable() async throws {
        let listed = try await ask(MacPolyMCPServer(host: InMemoryMCPDocumentHost()), "tools/list")
        let names = try XCTUnwrap(listed["tools"]?.arrayValue).compactMap { $0["name"]?.stringValue }
        XCTAssertEqual(names, MCPToolGuide.everyday, "Every everyday tool has to exist.")
        XCTAssertLessThan(listed.toCompactJSONString().count, 40_000)
        for tool in listed["tools"]?.arrayValue ?? [] { XCTAssertNotNil(tool["annotations"]?["readOnlyHint"]) }
        for schema in MCPToolRegistry.allSchemas {
            XCTAssertTrue(MCPToolGuide.search(schema.name.replacingOccurrences(of: "_", with: " ")).prefix(4).contains { $0.name == schema.name },
                          "\(schema.name) cannot be found by its own name.")
        }
        let all = try await ask(MacPolyMCPServer(host: InMemoryMCPDocumentHost(), listsAllTools: true), "tools/list")
        XCTAssertEqual(all["tools"]?.arrayValue?.count, MCPToolRegistry.allSchemas.count)
    }

    /// Nobody should be asked for permission when an agent only wants to look.
    func testToolsThatOnlyReadSaySo() {
        for tool in ["geo_nodes_catalog", "geo_nodes_get", "geo_group_list", "geo_group_get", "rig_get_weights", "motion_trails", "mesh_points"] {
            XCTAssertEqual(MCPToolGuide.annotations(for: tool)["readOnlyHint"], .bool(true), tool)
        }
        for tool in ["geo_nodes_edit_graph", "geo_group_edit", "rig_set_weights"] {
            XCTAssertEqual(MCPToolGuide.annotations(for: tool)["readOnlyHint"], .bool(false), tool)
        }
    }

    func testPlainWordsFindTheTool() {
        for (words, tool) in [("spiral staircase", "object_add_spiral_staircase"), ("round the edges", "mesh_bevel"), ("make a hole", "mesh_boolean"),
                              ("fog", "configure_atmosphere"), ("cloth", "physics_simulate_cloth"), ("sunset sky", "environment_set"),
                              ("scatter trees on the ground", "scene_scatter_objects")] {
            XCTAssertTrue(MCPToolGuide.search(words).prefix(6).contains { $0.name == tool },
                          "\(words): \(MCPToolGuide.search(words).prefix(6).map(\.name))")
        }
    }

    /// What an AI that built a game character searched for. The best answer has to come first.
    func testGameWordsFindTheToolFirst() {
        for (words, tool) in [("level of detail for games", "game_asset_set"), ("collision for unreal", "game_asset_set"), ("impostor cards for distant trees", "game_asset_far_picture"), ("check game ready", "game_asset_check"),
                              ("export fbx", "game_asset_export"), ("palette texture atlas", "game_asset_palette"), ("import a picture", "image_add"), ("low poly character", "character_add"), ("feet sliding", "motion_check"), ("put bones in a standing person", "rig_add_human"),
                              ("idle walk animation cycle", "character_moves"), ("animate with whole poses", "rig_animate"), ("retarget animation to another skeleton", "move_transfer"), ("mocap bvh onto my character", "move_transfer"), ("copy a move from a video", "move_transfer"), ("style theme", "scene_palette_harmonize")] {
            XCTAssertEqual(MCPToolGuide.search(words).first?.name, tool, "\(words): \(MCPToolGuide.search(words).prefix(4).map(\.name))")
        }
    }

    /// Davin's own words, as an agent passes them on. The tool that replaces sky and light must not come first.
    func testLooksAreFoundByName() async throws {
        for words in ["show the shot in different looks like Cinema and Noir", "cinema noir dreamy look", "make it look like film noir", "a dreamy look for my picture", "cinematic look"] {
            XCTAssertEqual(MCPToolGuide.search(words).first?.name, "composite_graph", "\(words): \(MCPToolGuide.search(words).prefix(4).map(\.name))")
            XCTAssertNil(MCPToolGuide.looseMatches(words), words)
        }
        let replaces = try XCTUnwrap(MCPToolGuide.byName["scene_apply_studio_look"])
        XCTAssertTrue(replaces.description.hasPrefix("Replaces the scene's sky, light"))
    }

    /// Without a good match the reply says so, instead of describing the nearest wrong tool.
    func testASearchWithoutAGoodMatchSaysSo() async throws {
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty()))
        for words in ["order a pizza", "play some music", "record audio", "voice over for the trailer"] {
            let found = try await call(server, "tools_find", ["query": .string(words)])
            XCTAssertEqual(found.reply["tools"]?.arrayValue?.count, 0, words)
            XCTAssertTrue(found.reply["note"]?.stringValue?.contains("No tool clearly") == true, words)
        }
        for words in ["spiral staircase", "round the edges", "make a hole", "fog", "sunset sky", "campfire", "mocap bvh onto my character"] {
            XCTAssertNil(MCPToolGuide.looseMatches(words), words)
        }
        let forge = try await call(server, "tools_find", ["query": .string("open the blacksmith's forge")])
        XCTAssertEqual(forge.reply["examples"], .array([.string("Blacksmith’s Forge")]))
    }

    func testExamplesOpenByName() async throws {
        let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty()), server = MacPolyMCPServer(host: host)
        for words in ["Blacksmith's Forge", "the blacksmith forge", "BlacksmithForge", "blacksmithforge.macpoly"] {
            XCTAssertEqual(ExampleDescriptions.names(for: words.replacingOccurrences(of: ".macpoly", with: "")), ["BlacksmithForge"], words)
        }
        let missing = try await call(server, "scene_open", ["path": .string("a purple submarine")])
        XCTAssertEqual(missing.reply["code"], .string("NO_SUCH_PROJECT"))
        XCTAssertTrue(ExampleDescriptions.names(for: "the").isEmpty)
        let app = URL(fileURLWithPath: "/Applications/MacPoly.app/Contents/Helpers/macpoly")
        XCTAssertEqual(MCPToolRegistry.exampleFolders(of: app, startedIn: "/tmp").map(\.path), ["/Applications/MacPoly.app/Contents/Resources/Examples", "/tmp/Examples"])
    }

    /// An agent that only sees the listed tools can find another, learn its settings and run it.
    func testFindThenRunNeedsNothingElse() async throws {
        let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
        let server = MacPolyMCPServer(host: host)
        let found = try await call(server, "tools_find", ["query": .string("spiral staircase")])
        let tool = try XCTUnwrap(found.reply["tools"]?.arrayValue?.first)
        let name = try XCTUnwrap(tool["name"]?.stringValue)
        XCTAssertNotNil(tool["inputSchema"]?["properties"]?["stepCount"])
        XCTAssertNotNil(tool["description"])
        let made = try await call(server, "tools_run", ["tool": .string(name), "settings": .object(["stepCount": .int(12), "name": .string("Stairs")])])
        XCTAssertFalse(made.isError)
        let scene = await host.readSnapshot()
        XCTAssertEqual(scene.objects.values.map(\.name), ["Stairs"])

        let wrong = try await call(server, "tools_run", ["tool": .string(name), "settings": .object(["steps": .int(12)])])
        XCTAssertTrue(wrong.isError)
        XCTAssertEqual(wrong.reply["code"], .string("UNKNOWN_SETTING"))
        let unknown = try await call(server, "object_add_cube", [:])
        XCTAssertEqual(unknown.reply["code"], .string("UNKNOWN_TOOL"))
        let nested = try await call(server, "tools_run", ["tool": .string("tools_run")])
        XCTAssertTrue(nested.isError)
    }

    func testLinesForThePersonAreReadable() {
        XCTAssertEqual(MCPToolGuide.doing("object_add_primitive", ["kind": .string("cube"), "name": .string("Wall Left")]), "Adding Wall Left")
        XCTAssertEqual(MCPToolGuide.doing("object_add_primitive", ["kind": .string("cube")]), "Adding a cube")
        XCTAssertEqual(MCPToolGuide.doing("object_transform", ["object": .string(UUID().uuidString)]), "Placing an object")
        XCTAssertEqual(MCPToolGuide.doing("render_frame", [:]), "Taking a picture")
        for schema in MCPToolRegistry.allSchemas { XCTAssertFalse(MCPToolGuide.doing(schema.name, [:]).contains("_"), schema.name) }
    }

    func testLargeScenesStayReadable() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        for index in 0..<600 {
            guard case .success(let next) = DocumentReducer.apply(command: .addObject(object: SceneObject(name: "Marker \(index)", collectionID: scene.rootCollectionID, kind: .empty)),
                                                                  to: scene, selection: .init()) else { return XCTFail("No marker") }
            scene = next.snapshot
        }
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost(initialSnapshot: scene))
        let overview = try await call(server, "scene_inspect", [:])
        XCTAssertLessThan(overview.reply.toCompactJSONString().count, 20_000)
        XCTAssertEqual(overview.reply["counts"]?["objects"]?.intValue, 600)
        XCTAssertNotNil(overview.reply["more"])
        let page = try await call(server, "scene_inspect", ["match": .string("marker 59"), "limit": .int(5), "offset": .int(5)])
        XCTAssertEqual(page.reply["objects"]?.arrayValue?.count, 5)
        XCTAssertEqual(page.reply["matching"]?.intValue, 11)
    }
}
