import PolyCore
@testable import PolyMCP
import XCTest

final class ProjectPaletteToolTests: XCTestCase {
    func testOneCallMakesThePaletteAndAnotherChangesTheLook() async throws {
        let start = DocumentSnapshot.makeDefault(), cube = try XCTUnwrap(start.objects.values.first { $0.kind.meshData != nil })
        let mesh = try XCTUnwrap(cube.kind.meshData?.meshID)
        let host = InMemoryMCPDocumentHost(initialSnapshot: start), tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ json: String, tool: String = "project_palette") async throws -> MCPToolCallResult {
            await tools.callTool(name: tool, arguments: try JSONDecoder().decode([String: JSONValue].self, from: Data(json.utf8)))
        }
        let empty = try await call("{}")
        XCTAssertTrue("\(empty)".contains("hasPalette"), "\(empty)")

        let made = try await call("""
        {"looks":[{"name":"Summer"},{"name":"Winter"}],"look":"Summer",
         "colors":[{"name":"Roof","color":"#b5482a","looks":[{"look":"Winter","color":"#f4f8ff"}]}],
         "fills":[{"object":"\(cube.name)","color":"Roof"}]}
        """)
        XCTAssertNotEqual(made.isError, true, "\(made)")
        let red = await host.readSnapshot().meshes[mesh]?.cornerColors()
        let winter = try await call(#"{"look":"Winter"}"#)
        XCTAssertNotEqual(winter.isError, true, "\(winter)")
        XCTAssertTrue("\(winter)".contains("#f4f8ff"), "\(winter)")
        var now = await host.readSnapshot().meshes[mesh]?.cornerColors()
        XCTAssertNotEqual(now, red)
        _ = try await host.undo()
        now = await host.readSnapshot().meshes[mesh]?.cornerColors()
        XCTAssertEqual(now, red)

        // The paint tool takes a color by its name, and the paint follows.
        let filled = try await call(#"{"objects":["\#(cube.name)"],"action":"fill","paletteColor":"roof"}"#, tool: "mesh_paint_colors")
        XCTAssertNotEqual(filled.isError, true, "\(filled)")
        for (bad, words) in [(#"{"look":"Autumn"}"#, "Summer, Winter"), (#"{"colors":[{"name":"Sky"}]}"#, "Give the new color"), (##"{"colors":[{"name":"Roof","colour":"#000000"}]}"##, "colour"),
                             (#"{"remove":true,"look":"Winter"}"#, "on its own"), (#"{"collect":false}"#, "Say what to change")] {
            let result = try await call(bad)
            XCTAssertEqual(result.isError, true, bad)
            XCTAssertTrue("\(result)".contains(words), "\(result)")
        }
        let unknown = try await call(#"{"objects":["\#(cube.name)"],"action":"fill","paletteColor":"Sky"}"#, tool: "mesh_paint_colors")
        XCTAssertTrue("\(unknown)".contains("Roof"), "\(unknown)")
    }

    func testSwatchesForGamesFollowTheLook() async throws {
        let start = DocumentSnapshot.makeDefault(), host = InMemoryMCPDocumentHost(initialSnapshot: start)
        let tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        _ = try await host.applyCommand(start.collectingPalette().command, label: "Make Palette")
        let scene = await host.readSnapshot(), palette = try XCTUnwrap(scene.palette), slot = try XCTUnwrap(palette.colors.first?.slot)
        XCTAssertFalse(palette.links.isEmpty)
        let names = scene.objectOrder.compactMap { scene.objects[$0] }.filter { $0.kind.meshData != nil }.map { JSONValue.string($0.name) }
        let packed = await tools.callTool(name: "game_asset_palette", arguments: ["objects": .array(names)])
        XCTAssertNotEqual(packed.isError, true, "\(packed)")
        let packedScene = await host.readSnapshot()
        let sheet = try XCTUnwrap(packedScene.palette?.sheets.first)
        XCTAssertTrue(sheet.slots.contains(slot))
        func picture() async -> Data? {
            let now = await host.readSnapshot()
            return now.materials[sheet.material]?.baseColorTexture.flatMap { now.images[$0.imageID]?.encodedBytes }
        }
        let before = await picture()
        let changed = await tools.callTool(name: "project_palette", arguments: ["colors": .array([.object(["name": .string(palette.colors[0].name), "color": .string("#ff00ff")])])])
        XCTAssertNotEqual(changed.isError, true, "\(changed)")
        let after = await picture()
        XCTAssertNotNil(before)
        XCTAssertNotEqual(before, after)
    }

    func testAStreetFollowsTheLook() async throws {
        let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty()), tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ tool: String, _ json: String) async throws -> MCPToolCallResult {
            await tools.callTool(name: tool, arguments: try JSONDecoder().decode([String: JSONValue].self, from: Data(json.utf8)))
        }
        func walls(_ name: String) async -> NodeValue? {
            await host.readSnapshot().objects.values.first { $0.name == name }?.kind.meshData?.geometryGraph?.inputValues["wallColor"]
        }
        _ = try await call("building_add", #"{"name":"Early"}"#)
        let made = try await call("project_palette", ##"{"looks":[{"name":"Summer"},{"name":"Winter"}],"look":"Summer","colors":[{"name":"Walls","color":"#ff0000","looks":[{"look":"Winter","color":"#ffffff"}]}]}"##)
        XCTAssertNotEqual(made.isError, true, "\(made)")
        let set = try await call("geo_nodes_set_inputs", #"{"object":"Early","values":{"Walls":"walls"}}"#)
        XCTAssertNotEqual(set.isError, true, "\(set)")
        // A new building finds the color by its name.
        _ = try await call("building_add", #"{"name":"Late"}"#)
        let report = try await call("geo_nodes_get", #"{"object":"Late"}"#)
        XCTAssertTrue("\(report)".contains("paletteColor"), "\(report)")
        _ = try await call("project_palette", #"{"look":"Winter"}"#)
        for name in ["Early", "Late"] { let now = await walls(name); XCTAssertEqual(now, .color(.one), name) }
        let wrong = try await call("geo_nodes_set_inputs", #"{"object":"Early","values":{"Walls":"Sky"}}"#)
        XCTAssertEqual(wrong.isError, true)
        XCTAssertTrue("\(wrong)".contains("Sky"), "\(wrong)")
    }
}
