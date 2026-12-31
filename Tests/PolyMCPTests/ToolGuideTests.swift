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
            XCTAssertEqual(MCPToolGuide.search(schema.name).map(\.name), [schema.name])
            XCTAssertEqual(MCPToolGuide.search(schema.name.replacingOccurrences(of: "_", with: " ")).first?.name, schema.name)
        }
        let all = try await ask(MacPolyMCPServer(host: InMemoryMCPDocumentHost(), listsAllTools: true), "tools/list")
        XCTAssertEqual(all["tools"]?.arrayValue?.count, MCPToolRegistry.allSchemas.count)
    }

    func testShortListKeepsEveryInputAndSearchReturnsTheWorkedExample() async throws {
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost())
        let listed = try await ask(server, "tools/list")
        let full = try await ask(MacPolyMCPServer(host: InMemoryMCPDocumentHost(), listsAllTools: true), "tools/list")
        let tools = try XCTUnwrap(listed["tools"]?.arrayValue)
        let catalog = try XCTUnwrap(full["tools"]?.arrayValue)
        for tool in tools {
            let name = try XCTUnwrap(tool["name"]?.stringValue)
            let original = try XCTUnwrap(catalog.first { $0["name"] == .string(name) })
            XCTAssertEqual(tool["inputSchema"], original["inputSchema"], name)
            for key in ["readOnlyHint", "destructiveHint", "openWorldHint"] {
                XCTAssertEqual(tool["annotations"]?[key], original["annotations"]?[key], "\(name) \(key)")
            }
        }
        let brief = try XCTUnwrap(tools.first { $0["name"] == .string("build_steps") }?["description"]?.stringValue)
        let found = try await call(server, "tools_find", ["query": .string("build_steps")])
        XCTAssertFalse(found.isError)
        let expanded = try XCTUnwrap(found.reply["tools"]?.arrayValue?.first?["description"]?.stringValue)
        XCTAssertEqual(expanded, MCPToolGuide.byName["build_steps"]?.description)
        XCTAssertTrue(expanded.contains("material.assign"))
        XCTAssertLessThan(brief.count, expanded.count)
    }

    func testPortraitStartersAreDiscoverableAndUnknownNamesPreserveTheScene() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        let catalog = try await ask(server, "tools/list")
        let tool = try XCTUnwrap(catalog["tools"]?.arrayValue?.first { $0["name"] == .string("scene_new") })
        let names = try XCTUnwrap(tool["inputSchema"]?["properties"]?["template"]?["enum"]?.arrayValue)
        XCTAssertEqual(names.compactMap(\.stringValue), ["default", "empty", "kenji", "evan", "amara", "priya", "iona"])
        for name in ["Kenji", "Evan", "Amara", "Priya"] {
            XCTAssertEqual(MCPToolGuide.search(name).first?.name, "scene_new")
        }
        let full = try XCTUnwrap(MCPToolGuide.byName["scene_new"]?.jsonValue)
        XCTAssertNotNil(full["annotations"]?["title"])
        XCTAssertEqual(tool["inputSchema"], full["inputSchema"])
        for hint in ["readOnlyHint", "destructiveHint", "openWorldHint"] {
            XCTAssertEqual(tool["annotations"]?[hint], full["annotations"]?[hint])
        }
        let before = await host.readSnapshot()
        let result = try await call(server, "scene_new", ["template": .string("unknown")])
        XCTAssertTrue(result.isError)
        let after = await host.readSnapshot()
        XCTAssertEqual(before.documentID, after.documentID)
        XCTAssertEqual(before.semanticHash(), after.semanticHash())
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

    func testDistributedRenderToolsReportScopeAndProtectQueueChanges() async throws {
        let host = InMemoryMCPDocumentHost()
        let server = MacPolyMCPServer(host: host)
        let before = await host.readSnapshot()
        let list = try await call(server, "tools_run", ["tool": .string("render_workers"), "settings": .object(["action": .string("list")])])
        XCTAssertFalse(list.isError)
        XCTAssertNotNil(list.reply["workers"]?.arrayValue)
        let jobs = try await call(server, "render_jobs", ["action": .string("list")])
        XCTAssertFalse(jobs.isError)
        XCTAssertNotNil(jobs.reply["jobs"]?.arrayValue)
        let forged = try await call(server, "render_workers", ["action": .string("list"), "client": .string("script")])
        XCTAssertEqual(forged.reply["code"], .string("UNKNOWN_SETTING"))
        let trust = try await call(server, "render_workers", ["action": .string("pair")])
        XCTAssertEqual(trust.reply["code"], .string("INVALID_ACTION"))
        let missing = try await call(server, "render_dispatch", ["action": .string("submit")])
        XCTAssertEqual(missing.reply["code"], .string("MISSING_PARAM"))
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), before.semanticHash())
        XCTAssertEqual(MCPToolGuide.annotations(for: "render_workers")["readOnlyHint"], .bool(true))
        for tool in ["render_dispatch", "render_jobs"] {
            XCTAssertEqual(MCPToolGuide.annotations(for: tool)["readOnlyHint"], .bool(false))
            XCTAssertEqual(MCPToolGuide.annotations(for: tool)["openWorldHint"], .bool(true))
        }
        for action in ["pause", "resume", "cancel"] {
            XCTAssertTrue(MCPToolGuide.requiresControl("render_jobs", ["action": .string(action)]))
        }
        XCTAssertTrue(MCPToolGuide.requiresControl("render_dispatch", ["action": .string("submit")]))
        XCTAssertFalse(MCPToolGuide.requiresControl("render_jobs", ["action": .string("status")]))
    }

    func testRealismUsesTheSceneToolAndCanBePreviewed() {
        for words in ["make it look realistic", "photorealism", "can you make this look real", "lifelike"] {
            XCTAssertEqual(MCPToolGuide.search(words).first?.name, "make_realistic", words)
        }
        XCTAssertTrue(MCPToolGuide.onlyLooks("make_realistic", ["preview": .bool(true)]))
        XCTAssertFalse(MCPToolGuide.onlyLooks("make_realistic"))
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
                              ("rig this human", "rig_add_human"), ("add a skeleton to a biped", "rig_add_human"),
                              ("idle walk animation cycle", "character_moves"), ("make her wave", "character_moves"), ("nod yes", "character_moves"), ("sit down on a chair", "character_moves"), ("make him dance", "character_moves"), ("talk with hands", "character_moves"), ("cheer", "character_moves"), ("animate with whole poses", "rig_animate"), ("retarget animation to another skeleton", "move_transfer"), ("mocap bvh onto my character", "move_transfer"), ("copy a move from a video", "move_transfer"), ("style theme", "scene_palette_harmonize"),
                              ("make it rain", "weather"), ("snow", "weather"), ("storm", "weather"), ("weather", "weather"), ("wet street", "weather"), ("stop the rain", "weather")] {
            XCTAssertEqual(MCPToolGuide.search(words).first?.name, tool, "\(words): \(MCPToolGuide.search(words).prefix(4).map(\.name))")
        }
    }

    /// Whole sentences, as a person says them to an agent. One of the first three answers has to be the tool that does it.
    /// Every new feature adds a sentence here, and the words a person would use to `sayings` in MCPToolGuide.
    func testWhatPeopleSayFindsTheTool() {
        for (sentence, tool) in [
            ("list paired render devices", "render_workers"),
            ("offload a render to my farm", "render_dispatch"),
            ("pause the render queue", "render_jobs"),
            ("draw a wooden fence", "draw_piece"),
            ("draw a vine on the wall", "draw_piece"),
            ("lay a rope along the surface", "draw_piece"),
            ("make it more realistic", "make_realistic"),
            ("make this look real", "make_realistic"),
            ("can you make it look more photorealistic", "make_realistic"),
            ("wood texture", "asset_library"),
            ("real wood", "asset_library"),
            ("put real materials on the house", "asset_library"),
            ("pinch a card between her fingertips", "character_hands"),
            ("make it rain", "environment_set"),
            ("what's the weather like, make it stormy", "weather"),
            ("make the car red and shiny", "material_create"),
            ("paint it red", "material_create"),
            ("make a girl with long hair and a blue dress", "character_add"),
            ("add a woman", "character_add"),
            ("I need a boy who runs", "character_add"),
            ("make it bigger", "object_transform"),
            ("make the chair a bit smaller", "object_transform"),
            ("move it to the left", "object_transform"),
            ("turn it around", "object_transform"),
            ("make it brighter", "environment_set"),
            ("it is too dark", "environment_set"),
            ("make a video of the camera flying around it", "render_turntable_mp4"),
            ("undo that, I liked it better before", "scene_undo"),
            ("go back", "scene_undo"),
            ("export it for my game", "game_asset_export"),
            ("put it in Unity", "game_asset_export"),
            ("I want to 3D print it", "scene_print_prep_check"),
            ("put a dragon on the roof", "object_add_guardian_dragon"),
            ("show me a picture", "render_frame"),
            ("let me see it from the other side", "camera_frame_subject"),
            ("zoom in on her face", "camera_frame_subject"),
            ("blur the background", "camera_edit"),
            ("make it snow", "weather"),
            ("add some fog", "configure_atmosphere"),
            ("make it look old and rusty", "asset_library"),
            ("make the floor marble", "asset_library"),
            ("delete the tree", "object_delete"),
            ("make ten copies of it", "object_duplicate"),
            ("make a car", "object_add_concept_supercar"),
            ("make a vehicle", "object_add_concept_supercar"),
            ("write my name in 3D letters", "object_add_3d_text"),
            ("make the water look real", "asset_library"),
            ("save it", "scene_save"),
            ("make a sword", "object_add_katana"),
            ("give him a hat", "character_dress"),
            ("sunset at the beach", "environment_set"),
            ("make the edges softer", "mesh_bevel"),
            ("use a photo of my dog as a guide", "scene_reference_picture"),
            ("print", "scene_print_prep_check"),
            ("make a movie", "render_movie"),
            ("build a little castle for my daughter", "object_add_castle_tower"),
            ("I want a spooky forest", "scene_create_pine_forest"),
            ("could you give the knight a cape", "physics_simulate_cloth"),
            ("the stone wall looks fake", "asset_library"),
            ("make the metal shinier", "asset_library"),
            ("make it golden", "material_create"),
            ("please make the lamp glow", "material_create"),
            ("now make it daytime", "environment_set"),
            ("let's make it nighttime with stars", "sky_edit"),
            ("make him walk", "character_moves"),
            ("make the robot jump", "character_moves"),
            ("spin the logo slowly", "animation_create_turntable"),
            ("take a nice picture of it", "render_frame"),
            ("I need a high quality final picture", "render_frame"),
            ("send it to Blender", "export_glb"),
            ("open it on my iPhone", "export_usdz"),
            ("make the character sad", "character_face"),
            ("change her hair to red", "character_hair"),
            ("make her hair shorter", "character_hair"),
            ("fill the room with furniture", "build_steps"),
            ("make the roof higher", "object_transform"),
            ("get rid of the lamp", "object_delete"),
            ("that was wrong, take it back", "scene_undo"),
            ("make the wall look like brick", "asset_library"),
            ("make the ball bounce", "object_physics"),
            ("let the tower fall over", "object_physics"),
            ("make the flag move in the wind", "force_field"),
            ("I want soft leather on the sofa", "asset_library"),
            ("shoot it from above", "camera_frame_subject"),
            ("I want a living room with a fireplace", "object_add_fireplace"),
            ("make the sea calmer", "asset_library"),
            ("the ground should be grass", "scene_scatter_objects"),
            ("make the woman turn her head", "rig_pose_edit"),
            ("is it ready for Unreal", "game_asset_check"),
            ("make the file smaller", "game_asset_textures"),
            ("the picture is grainy", "render_frame"),
            ("make the shadows softer", "light_edit"),
            ("warmer light please", "light_edit"),
            ("throw a stone at the window", "object_physics"),
            ("break the vase into pieces", "object_shatter"),
            ("give me a horse", "animal_add"),
            ("make the horse gallop", "animal_moves"),
            ("build a matching set of game props", "game_set_build"),
            ("make it look realistic", "make_realistic"),
            ("make the coat longer", "character_dress"),
            ("put them in a row", "object_duplicate"),
            ("make a poster of this", "render_frame"),
            ("start over", "scene_new"),
            ("make him look angry", "character_face"),
            ("make the dragon breathe fire", "scene_volume"),
            ("write Happy Birthday on the cake", "object_add_3d_text")
        ] {
            let found = MCPToolGuide.search(sentence).prefix(3).map(\.name)
            XCTAssertTrue(found.contains(tool), "\(sentence): \(tool) is not among \(found)")
        }
    }

    /// The choices of a setting count too, and words that say nothing about a tool do not.
    func testChoicesAreFoundAndFillerIsNot() {
        XCTAssertTrue(MCPToolGuide.search("noir").contains { $0.name == "composite_graph" })
        XCTAssertEqual(MCPToolGuide.search("could you please make me some stairs").map(\.name), MCPToolGuide.search("stairs").map(\.name))
    }

    /// When the search is not sure, the agent gets everything there is and chooses by itself.
    func testTheMapHasEveryToolOnceAndStaysShort() async throws {
        let named = MCPToolGuide.map.flatMap { line in
            line.components(separatedBy: ": ").last!.components(separatedBy: ", ")
        }
        XCTAssertEqual(named.sorted(), MCPToolRegistry.allSchemas.map(\.name).sorted())
        XCTAssertFalse(MCPToolGuide.map.contains { $0.hasPrefix("Other: ") }, "Give the new tool an area in MCPToolGuide: \(MCPToolGuide.map.last ?? "")")
        XCTAssertLessThan(MCPToolGuide.map.joined().count, 13_000)
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty()))
        for words in ["map", "xylophone zebra"] {
            let answer = try await call(server, "tools_find", ["query": .string(words)])
            XCTAssertFalse(answer.isError)
            XCTAssertEqual(answer.reply["map"]?.arrayValue?.count, MCPToolGuide.map.count, words)
        }
        let sure = try await call(server, "tools_find", ["query": .string("spiral staircase")])
        XCTAssertNil(sure.reply["map"])
    }

    /// A search can be sure and wrong, so the first answer to every agent has the map, and later ones stay short.
    func testTheFirstSearchOfAnAgentShowsTheMap() async throws {
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty()))
        for _ in 1...2 {
            let named = try await call(server, "tools_find", ["query": .string("mesh_bevel")])
            XCTAssertNil(named.reply["map"], "Whoever knows the name needs no map.")
            let first = try await call(server, "tools_find", ["query": .string("spiral staircase")])
            XCTAssertEqual(first.reply["map"]?.arrayValue?.count, MCPToolGuide.map.count)
            XCTAssertEqual(first.reply["tools"]?.arrayValue?.first?["name"], .string("object_add_spiral_staircase"))
            let second = try await call(server, "tools_find", ["query": .string("round the edges")])
            XCTAssertNil(second.reply["map"])
            XCTAssertTrue(second.reply["howToCall"]?.stringValue?.contains("Search for map") == true)
            let again = try await call(server, "tools_find", ["query": .string("map")])
            XCTAssertEqual(again.reply["map"]?.arrayValue?.count, MCPToolGuide.map.count)
            // Another agent on the same connection.
            _ = await server.handleJSONRPCMessage(#"{"jsonrpc":"2.0","id":99,"method":"initialize","params":{}}"#)
        }
    }

    func testMapRequestsAndToolNamesAreUnambiguous() async throws {
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty()))
        for words in ["please show me the tool map", "list all available tools", "map of the tools"] {
            let answer = try await call(server, "tools_find", ["query": .string(words)])
            XCTAssertEqual(answer.reply["map"]?.arrayValue?.count, MCPToolGuide.map.count)
            XCTAssertEqual(answer.reply["tools"], .array([]))
        }
        for (query, expected) in [
            ("normal map", "material_relief"),
            ("  SCENE_OPEN ", "scene_open"),
            ("mesh bevel", "mesh_bevel"),
            ("turn the lights down", "light_edit"),
            ("set up three point lighting", "scene_auto_light"),
            ("make a copy of this chair", "object_duplicate"),
            ("please cut a hole through that wall", "mesh_boolean"),
            ("get everything in my shot", "camera_frame_subject"),
            ("light my linked assembly for a product photo", "cad_link_studio")
        ] {
            let found = try await call(server, "tools_find", ["query": .string(query), "limit": .int(1)])
            XCTAssertEqual(found.reply["tools"]?.arrayValue?.count, 1, query)
            XCTAssertEqual(found.reply["tools"]?.arrayValue?.first?["name"], .string(expected), query)
            XCTAssertNil(found.reply["map"], query)
        }
    }

    func testMapCanFocusOnOneTopicWithoutUsingUpTheFirstSearch() async throws {
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty()))
        let scoped = try await call(server, "tools_find", ["query": .string("map: lighting")])
        let matches = try XCTUnwrap(scoped.reply["map"]?.arrayValue)
        XCTAssertLessThan(matches.count, MCPToolGuide.map.count)
        XCTAssertTrue(matches.contains { $0.stringValue?.contains("light_edit") == true })
        let first = try await call(server, "tools_find", ["query": .string("normal map")])
        XCTAssertEqual(first.reply["map"]?.arrayValue?.count, MCPToolGuide.map.count)
        XCTAssertEqual(first.reply["tools"]?.arrayValue?.first?["name"], .string("material_relief"))
    }

    func testPoliteExampleRequestReturnsAnActionableTitle() async throws {
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty()))
        let answer = try await call(server, "tools_find", ["query": .string("Could you please open Chess by Candlelight?")])
        XCTAssertEqual(answer.reply["tools"]?.arrayValue?.first?["name"], .string("scene_open"))
        XCTAssertEqual(answer.reply["examples"], .array([.string("Chess by Candlelight")]))
    }

    func testEverySayingNamesATool() {
        for tool in MCPToolGuide.sayings.keys { XCTAssertNotNil(MCPToolGuide.byName[tool], "\(tool) does not exist.") }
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

extension ToolGuideTests {
    func testGalleryMatchesLibraryAndRejectsInvalidFilter() async throws {
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty()))
        let entries = ExampleGallery.entries()
        let found = try await call(server, "scene_examples", [:])
        XCTAssertFalse(found.isError)
        XCTAssertEqual(found.reply["examples"]?.arrayValue?.compactMap { $0["id"]?.stringValue }, entries.map(\.id))
        let search = try await call(server, "scene_examples", ["collection": .string("learn"), "query": .string("windmill")])
        XCTAssertEqual(search.reply["examples"]?.arrayValue?.compactMap { $0["id"]?.stringValue },
                       entries.filter { $0.shelf == .learn && $0.matches("windmill") }.map(\.id))
        let invalid = try await call(server, "scene_examples", ["collection": .string("retired")])
        XCTAssertTrue(invalid.isError)
        XCTAssertTrue(MCPToolGuide.onlyLooks("scene_examples"))
        XCTAssertTrue(MCPToolGuide.search("browse gallery examples").contains { $0.name == "scene_examples" })
    }
}
