import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMCP

final class GeometryGroupMCPTests: XCTestCase {
    private func setUp() throws -> (InMemoryMCPDocumentHost, MCPToolRegistry) {
        let start = DocumentSnapshot.makeDefault()
        let commands = ["House", "Barn"].map { name -> DocumentCommand in
            let mesh = MeshHandle.cube(size: .one)
            return .addObject(object: SceneObject(name: name, collectionID: start.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID))), mesh: mesh)
        }
        let scene = try DocumentReducer.apply(command: .batch(commands: commands, label: "Set up"), to: start, selection: .init()).get().snapshot
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        return (host, MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()))
    }

    private func graph(_ name: String, _ host: InMemoryMCPDocumentHost) async throws -> GeometryNodeGraph {
        let scene = await host.readSnapshot()
        return try XCTUnwrap(scene.objects.values.first { $0.name == name }?.kind.meshData?.geometryGraph)
    }

    private func step(_ values: [String: JSONValue]) -> JSONValue { .object(values) }

    /// An agent keeps a group, edits it when no object uses it, puts it on an object and takes it out again.
    func testAnAgentKeepsAGroupInTheLibrary() async throws {
        let (host, tools) = try setUp()
        let marked = await tools.callTool(name: "asset_library", arguments: ["action": "mark", "group": "roof", "catalog": "Houses", "tags": .array(["roof"])])
        XCTAssertFalse(marked.isError, "\(marked)")
        let list = await tools.callTool(name: "geo_group_list", arguments: [:])
        XCTAssertTrue("\(list)".contains("inLibrary"))
        let edited = await tools.callTool(name: "geo_group_edit", arguments: ["group": "Gable Roof", "name": "Barn Roof"])
        XCTAssertFalse(edited.isError, "\(edited)")
        var scene = await host.readSnapshot()
        XCTAssertEqual(scene.nodeGroups.map(\.name), ["Barn Roof"])
        XCTAssertTrue(scene.objects(usingGeometryGroup: scene.nodeGroups[0].id).isEmpty)

        let lost = await tools.callTool(name: "asset_library", arguments: ["action": "use", "asset": "Barn Roof"])
        XCTAssertTrue(lost.isError)
        XCTAssertTrue("\(lost)".contains("needs an object"), "\(lost)")
        let used = await tools.callTool(name: "asset_library", arguments: ["action": "use", "asset": "Barn Roof", "object": "Barn"])
        XCTAssertFalse(used.isError, "\(used)")
        let barn = try await graph("Barn", host)
        XCTAssertEqual(barn.groups.map(\.name), ["Barn Roof"])

        let gone = await tools.callTool(name: "asset_library", arguments: ["action": "unmark", "group": "Barn Roof"])
        XCTAssertFalse(gone.isError, "\(gone)")
        scene = await host.readSnapshot()
        XCTAssertTrue(scene.nodeGroups.isEmpty)
        XCTAssertEqual(scene.geometryGroups.map(\.name), ["Barn Roof"], "The barn still has it.")
    }

    func testOneRoofServesTwoHouses() async throws {
        let (host, tools) = try setUp()
        let list = await tools.callTool(name: "geo_group_list", arguments: [:])
        XCTAssertTrue("\(list)".contains("Gable Roof"))
        let used = await tools.callTool(name: "geo_group_use", arguments: ["objects": .array(["House", "Barn"]), "group": "roof", "values": .object(["Overhang": .double(0.3)])])
        XCTAssertFalse(used.isError, "\(used)")
        let edited = await tools.callTool(name: "geo_group_edit", arguments: ["group": "Gable Roof", "name": "Barn Roof", "steps": .array([
            step(["do": "editInput", "input": "Overhang", "maximum": .double(2)]), step(["do": "setDefault", "input": "Overhang", "value": .double(0.1)]),
            step(["do": "hideFromObject", "input": "Material Slot"]), step(["do": "editInput", "input": "Thickness", "heading": "Edges"]),
            step(["do": "editInput", "input": "Width", "heading": .null])
        ])])
        XCTAssertFalse(edited.isError, "\(edited)")
        for name in ["House", "Barn"] {
            let graph = try await graph(name, host), node = try XCTUnwrap(graph.nodes.first { $0.kind == .group })
            XCTAssertEqual(graph.groups.map(\.name), ["Barn Roof"])
            XCTAssertEqual(graph.groups[0].inputs.first { $0.name == "Overhang" }?.maximum, 2)
            XCTAssertFalse(graph.groups[0].inputs.contains { $0.name == "Material Slot" })
            let overhang = try XCTUnwrap(graph.inputs.first { $0.name == "Overhang" })
            XCTAssertEqual(overhang.targets, [.init(node.id, key: "overhang")])
            XCTAssertEqual(graph.value(of: overhang), .float(0.3))
            XCTAssertFalse(graph.inputs.contains { $0.name == "Material Slot" })
            // The object shows the headings of the group without any of its own.
            XCTAssertEqual(graph.settingPanels().map { [$0.title ?? "-"] + $0.items.map(\.name) }, [
                ["-", "Height", "Overhang", "Closed Ends", "Width"], ["Edges", "Thickness"], ["Size and Place", "Length", "Ridge along the Width", "Place"]])
            XCTAssertTrue(graph.inputs.allSatisfy { $0.panel == nil })
        }
        let read = await tools.callTool(name: "geo_nodes_get", arguments: ["object": "Barn"])
        XCTAssertTrue("\(read)".contains("Edges"))
        let own = await tools.callTool(name: "geo_nodes_set_inputs", arguments: ["object": "Barn", "values": .object(["Height": .double(2)])])
        XCTAssertFalse(own.isError, "\(own)")
        let house = try await graph("House", host), barn = try await graph("Barn", host)
        XCTAssertNotEqual(house.value(of: house.inputs.first { $0.name == "Height" }!), .float(2))
        XCTAssertEqual(barn.value(of: barn.inputs.first { $0.name == "Height" }!), .float(2))
        // A second roof of a renamed group is that same group.
        let again = await tools.callTool(name: "geo_group_list", arguments: [:])
        XCTAssertFalse("\(again)".contains("Gable Roof"))
    }

    func testNodesBecomeAGroupAndComeBack() async throws {
        let (host, tools) = try setUp()
        let built = await tools.callTool(name: "geo_nodes_edit_graph", arguments: ["object": "House", "steps": .array([
            step(["do": "add", "kind": "primitiveCylinder", "name": "Post"]), step(["do": "add", "kind": "transform", "name": "Lean"]),
            step(["do": "connect", "from": "Post", "to": "Lean"]), step(["do": "connect", "from": "Lean", "to": "Group Output"]),
            step(["do": "showOnObject", "node": "Post", "setting": "height", "name": "Height", "minimum": .double(0.1), "maximum": .double(9)])
        ])])
        XCTAssertFalse(built.isError, "\(built)")
        let made = await tools.callTool(name: "geo_group_create", arguments: ["object": "House", "nodes": .array(["Post", "Lean"]), "name": "Leaning Post"])
        XCTAssertFalse(made.isError, "\(made)")
        let read = await tools.callTool(name: "geo_group_get", arguments: ["group": "Leaning Post"])
        XCTAssertTrue("\(read)".contains("Lean") && "\(read)".contains("Height"), "\(read)")
        let added = await tools.callTool(name: "geo_nodes_edit_graph", arguments: ["object": "Barn", "steps": .array([
            step(["do": "add", "kind": "group", "group": "Leaning Post", "name": "Pole", "settings": .object(["height": .double(3)])]),
            step(["do": "connect", "from": "Pole", "to": "Group Output"])
        ])])
        XCTAssertFalse(added.isError, "\(added)")
        let apart = await tools.callTool(name: "geo_group_ungroup", arguments: ["object": "Barn", "node": "Pole"])
        XCTAssertFalse(apart.isError, "\(apart)")
        let barn = try await graph("Barn", host), house = try await graph("House", host)
        XCTAssertEqual(barn.nodes.first { $0.name == "Post" }?.parameters["height"], .float(3))
        XCTAssertEqual(barn.groups.count, 0)
        XCTAssertEqual(house.groups.count, 1)
    }

    func testWhatCannotWorkIsRefusedAndChangesNothing() async throws {
        let (host, tools) = try setUp()
        let before = await host.readSnapshot().revision
        for (name, arguments) in [
            ("geo_group_use", ["objects": .array(["House"]), "group": "Shed"]),
            ("geo_group_use", ["objects": .array(["House"]), "group": "roof", "values": .object(["Overhang": .double(-4)])]),
            ("geo_group_use", ["objects": .array(["House"]), "group": "roof", "placement": "through"]),
            ("geo_group_edit", ["group": "roof", "name": "Mine"]),
            ("geo_group_create", ["object": "House", "nodes": .array(["Post"]), "name": "Post"]),
            ("geo_group_ungroup", ["object": "House", "node": "Post"])
        ] as [(String, [String: JSONValue])] {
            let result = await tools.callTool(name: name, arguments: arguments)
            XCTAssertTrue(result.isError, "\(name) \(arguments)")
        }
        let after = await host.readSnapshot().revision
        XCTAssertEqual(before, after)
    }

    func testAnAgentMakesABuildingAndChangesWhatDiffers() async throws {
        let (host, tools) = try setUp()
        let made = await tools.callTool(name: "geo_nodes_apply_starter", arguments: ["object": "House", "starter": "building"])
        XCTAssertFalse(made.isError, "\(made)")
        let read = await tools.callTool(name: "geo_nodes_get", arguments: ["object": "House"])
        XCTAssertTrue("\(read)".contains("forEach"), "\(read)")
        let edited = await tools.callTool(name: "geo_nodes_edit_graph", arguments: ["object": "House", "steps": .array([
            step(["do": "forEach", "node": "Window for Every Cell", "part": "face", "settings": .object([
                "windowHeight": .object(["from": "random", "low": .double(1), "high": .double(2), "seed": .int(3)]), "light": .null])])
        ])])
        XCTAssertFalse(edited.isError, "\(edited)")
        let now = try await graph("House", host), each = try XCTUnwrap(now.nodes.first { $0.kind == .group }?.each)
        XCTAssertEqual(each.settings["windowHeight"], .init(.random, low: 1, high: 2, seed: 3))
        XCTAssertNil(each.settings["light"])
        XCTAssertTrue(each.placed && each.settings["door"] != nil, "What the step does not name stays")
    }

    func testAWrongPartIsRefusedWithTheChoices() async throws {
        let (host, tools) = try setUp()
        _ = await tools.callTool(name: "geo_nodes_apply_starter", arguments: ["object": "House", "starter": "building"])
        let before = try await graph("House", host)
        for (bad, words) in [(["part": "floor"], "copy, face, piece, value"), (["part": "face", "what": "x"], "no “what”"),
                             (["part": "face", "settings": .object(["door": .object(["from": "place"])])], "needs {from}")] as [([String: JSONValue], String)] {
            let answer = await tools.callTool(name: "geo_nodes_edit_graph", arguments: ["object": "House", "steps": .array([
                step(["do": "forEach", "node": "Window for Every Cell"].merging(bad) { $1 })])])
            XCTAssertTrue(answer.isError && "\(answer)".contains(words), "\(answer)")
        }
        let added = await tools.callTool(name: "geo_nodes_edit_graph", arguments: ["object": "Barn", "steps": .array([step(["do": "addForEach", "name": "Planks"])])])
        XCTAssertFalse(added.isError, "\(added)")
        let after = try await graph("House", host)
        XCTAssertEqual(after, before)
    }

    func testOneStepAddsABuildingWithItsSliders() async throws {
        let (host, tools) = try setUp()
        let made = await tools.callTool(name: "building_add", arguments: ["name": "Town Hall", "floors": .int(3), "wallColor": .array([.double(0.2), .double(0.4), .double(0.6), .double(1)]),
                                                                          "position": .array([.double(20), .double(0), .double(-5)])])
        XCTAssertFalse(made.isError, "\(made)")
        let hall = try await graph("Town Hall", host)
        XCTAssertEqual(hall.inputValues["floors"], .int(3))
        XCTAssertEqual(hall.inputs.first { $0.id == "wallColor" }.map(hall.value(of:)), .color(SIMD4(0.2, 0.4, 0.6, 1)))
        let scene = await host.readSnapshot(), object = try XCTUnwrap(scene.objects.values.first { $0.name == "Town Hall" })
        XCTAssertEqual(object.transform.translation, SIMD3(20, 0, -5))
        XCTAssertEqual(object.kind.meshData?.materialSlots.compactMap { $0.flatMap { scene.materials[$0]?.baseColorFactor } }, [.one], "White keeps the colors as they are")
        for (bad, word) in [(["floors": .int(0)], "1 to 64"), (["windows": .int(3)], "UNKNOWN_SETTING")] as [([String: JSONValue], String)] {
            let answer = await tools.callTool(name: "building_add", arguments: bad)
            XCTAssertTrue(answer.isError && "\(answer)".contains(word), "\(answer)")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.objects.count, scene.objects.count)
        let second = await tools.callTool(name: "building_add", arguments: [:])
        XCTAssertFalse(second.isError, "\(second)")
        let end = await host.readSnapshot()
        XCTAssertEqual(end.materials.count, scene.materials.count, "Buildings share one material")
    }
}
