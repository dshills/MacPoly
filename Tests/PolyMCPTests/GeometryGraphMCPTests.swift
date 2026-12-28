import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMCP

extension JSONValue: @retroactive ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
}

final class GeometryGraphMCPTests: XCTestCase {
    private func setUp(_ extra: [DocumentCommand] = []) throws -> (InMemoryMCPDocumentHost, MCPToolRegistry, host: String) {
        let start = DocumentSnapshot.makeDefault()
        let name = try XCTUnwrap(start.objectOrder.compactMap { start.objects[$0] }.first { $0.kind.meshData != nil }?.name)
        let path = SceneObject(name: "Path", collectionID: start.rootCollectionID, kind: .mesh(.init(meshID: MeshID())))
        let mesh = MeshHandle.cube(size: .one)
        let rock = SceneObject(name: "Rock", collectionID: start.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        let scene = try DocumentReducer.apply(command: .batch(commands: [
            .addGeometry(object: path, source: .curve(.init(points: [CurvePoint([0, 0, 0]), CurvePoint([5, 0, 0])]))), .addObject(object: rock, mesh: mesh)] + extra,
            label: "Set up"), to: start, selection: .init()).get().snapshot
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        return (host, MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), name)
    }

    private func step(_ values: [String: JSONValue]) -> JSONValue { .object(values) }

    func testCubeSizeClampsAndMalformedBatchRollsBack() async throws {
        let (host, tools, name) = try setUp()
        func add(_ size: JSONValue) -> JSONValue {
            step(["do": "add", "kind": "primitiveCube", "name": "Box", "settings": .object(["size": size])])
        }
        let before = await host.readSnapshot()
        let refused = await tools.callTool(name: "geo_nodes_edit_graph", arguments: [
            "object": .string(name), "steps": .array([add(.double(8)), add("bad")])])
        XCTAssertTrue(refused.isError)
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(unchanged, before)
        let made = await tools.callTool(name: "geo_nodes_edit_graph", arguments: [
            "object": .string(name), "steps": .array([add(.double(0)),
                step(["do": "connect", "from": "Box", "to": "Group Output"])])])
        XCTAssertFalse(made.isError, "\(made)")
        let after = await host.readSnapshot()
        let graph = try XCTUnwrap(after.objects.values.first { $0.name == name }?.kind.meshData?.geometryGraph)
        XCTAssertEqual(graph.nodes.first { $0.name == "Box" }?.parameters["size"], .float(1e-5))
    }

    func testCubeUsesIndependentSidesAndProtectsExposedInputTypes() async throws {
        let (host, tools, name) = try setUp()
        func setSize(_ value: JSONValue) -> JSONValue {
            step(["do": "set", "node": "Box", "settings": .object(["size": value])])
        }
        func edit(_ steps: [JSONValue]) async -> Bool {
            let result = await tools.callTool(name: "geo_nodes_edit_graph", arguments: [
                "object": .string(name), "steps": .array(steps)])
            return !result.isError
        }
        let vector = JSONValue.array([.double(0.125), .int(1), .double(3.5)])
        let created = await edit([
            step(["do": "add", "kind": "primitiveCube", "name": "Box", "settings": .object(["size": vector])]),
            step(["do": "connect", "from": "Box", "to": "Group Output"])])
        XCTAssertTrue(created)
        let start = await host.readSnapshot()
        let graph = try XCTUnwrap(start.objects.values.first { $0.name == name }?.kind.meshData?.geometryGraph)
        XCTAssertEqual(graph.nodes.first { $0.name == "Box" }?.setting("size"), .vec3([0.125, 1, 3.5]))
        let malformed = await edit([setSize(.int(2)), setSize(.array([.int(1), .int(2)]))])
        XCTAssertFalse(malformed)
        let after = await host.readSnapshot()
        XCTAssertEqual(after, start)
        let uniform = await edit([setSize(.int(2))])
        XCTAssertTrue(uniform)
        let undone = try await host.undo()
        XCTAssertEqual(undone.snapshot.semanticHash(), start.semanticHash())
        let exposed = await edit([step(["do": "showOnObject", "node": "Box", "setting": "size", "name": "Sides"])])
        XCTAssertTrue(exposed)
        let bound = await host.readSnapshot()
        let refuses = await edit([setSize(.int(5))])
        XCTAssertFalse(refuses)
        let preserved = await host.readSnapshot()
        XCTAssertEqual(preserved, bound)
        let info = await tools.callTool(name: "geo_nodes_catalog", arguments: ["search": "Cube"])
        XCTAssertTrue(String(describing: info).contains("[x, y, z]"))
    }

    func testAGraphIsBuiltOfferedSetAndShared() async throws {
        let (host, tools, name) = try setUp()
        let built = await tools.callTool(name: "geo_nodes_edit_graph", arguments: ["object": .string(name), "steps": .array([
            step(["do": "add", "kind": "objectCurve", "name": "Path", "settings": .object(["object": "Path"])]),
            step(["do": "add", "kind": "setCurveRadius", "name": "Width", "settings": .object(["radius": .double(0.2)])]),
            step(["do": "add", "kind": "curveToMesh", "name": "Tube"]),
            step(["do": "connect", "from": "Path", "to": "Width"]), step(["do": "connect", "from": "Width", "to": "Tube", "toSocket": "Curve"]),
            step(["do": "connect", "from": "Tube", "to": "Group Output"]),
            step(["do": "showOnObject", "node": "Width", "setting": "radius", "name": "Thickness", "minimum": .double(0.01), "maximum": .double(1)])
        ])])
        XCTAssertFalse(built.isError, "\(built)")
        var scene = await host.readSnapshot()
        let owner = try XCTUnwrap(scene.objects.values.first { $0.name == name })
        XCTAssertEqual(owner.kind.meshData?.geometryGraph?.inputs.map(\.name), ["Thickness"])

        let shared = await tools.callTool(name: "geo_nodes_share", arguments: ["object": .string(name), "targets": .array(["Rock"])])
        XCTAssertFalse(shared.isError, "\(shared)")
        let set = await tools.callTool(name: "geo_nodes_set_inputs", arguments: ["object": "Rock", "values": .object(["Thickness": .double(0.5)])])
        XCTAssertFalse(set.isError, "\(set)")
        scene = await host.readSnapshot()
        let rock = try XCTUnwrap(scene.objects.values.first { $0.name == "Rock" }?.kind.meshData?.geometryGraph)
        XCTAssertEqual(rock.inputValues, ["radius": .float(0.5)])
        XCTAssertEqual(scene.objects[owner.id]?.kind.meshData?.geometryGraph?.inputValues, [:])

        let read = await tools.callTool(name: "geo_nodes_get", arguments: ["object": "Rock"])
        XCTAssertTrue("\(read)".contains("Thickness"))
        let table = await tools.callTool(name: "geo_nodes_spreadsheet", arguments: ["object": .string(name), "node": "Tube", "domain": "instance"])
        XCTAssertFalse(table.isError, "\(table)")
    }

    func testStartersAndTheCatalogue() async throws {
        let (host, tools, name) = try setUp()
        for (starter, source) in [("vine", "Path"), ("fence", "Path"), ("scatterAvoiding", "Rock")] {
            let made = await tools.callTool(name: "geo_nodes_apply_starter", arguments: ["object": .string(name), "starter": .string(starter), "source": .string(source)])
            XCTAssertFalse(made.isError, "\(starter) \(made)")
        }
        let scene = await host.readSnapshot()
        XCTAssertFalse(scene.objects.values.first { $0.name == name }?.kind.meshData?.geometryGraph?.inputs.isEmpty ?? true)
        let all = await tools.callTool(name: "geo_nodes_catalog", arguments: [:])
        for kind in GeometryNodeKind.allCases { XCTAssertTrue("\(all)".contains(kind.rawValue), kind.rawValue) }
        let some = await tools.callTool(name: "geo_nodes_catalog", arguments: ["search": "convex"])
        XCTAssertFalse("\(some)".contains("curveCircle"))
    }

    func testRefusedEditsChangeNothing() async throws {
        let (host, tools, name) = try setUp()
        let before = await host.readSnapshot()
        let rock = try XCTUnwrap(before.objects.values.first { $0.name == "Rock" })
        func refused(_ tool: String, _ arguments: [String: JSONValue], line: UInt = #line) async {
            let result = await tools.callTool(name: tool, arguments: arguments)
            XCTAssertTrue(result.isError, "\(result)", line: line)
            let after = await host.readSnapshot()
            XCTAssertEqual(after.semanticHash(), before.semanticHash(), line: line)
        }
        func edit(_ steps: [JSONValue], line: UInt = #line) async {
            await refused("geo_nodes_edit_graph", ["object": .string(name), "steps": .array(steps)], line: line)
        }
        await edit([])
        await edit([step(["do": "add", "kind": "teapot"])])
        await edit([step(["do": "add", "kind": "curveLine"]), step(["do": "set", "node": "Curve Line", "settings": .object(["wings": .int(2)])])])
        await edit([step(["do": "add", "kind": "curveLine"]), step(["do": "connect", "from": "Curve Line", "to": "Group Output"])])
        await edit([step(["do": "add", "kind": "objectInfo", "settings": .object(["object": "Nobody"])])])
        // An object cannot read itself.
        await edit([step(["do": "add", "kind": "objectInfo", "name": "Me", "settings": .object(["object": .string(name)])]),
                    step(["do": "connect", "from": "Me", "to": "Group Output"])])
        await refused("geo_nodes_set_inputs", ["object": .string(rock.name), "values": .object(["a": .int(1)])])
        await refused("geo_nodes_share", ["object": .string(rock.name)])
        await refused("geo_nodes_apply_starter", ["object": .string(name), "starter": "vine", "source": "Rock"])
    }

    /// A tube along a line on the first object, with its sides and a field value on the object.
    private func tube(_ tools: MCPToolRegistry, _ name: String) async throws {
        let built = await tools.callTool(name: "geo_nodes_edit_graph", arguments: ["object": .string(name), "steps": .array([
            step(["do": "add", "kind": "curveLine", "name": "Line"]), step(["do": "add", "kind": "curveToMesh", "name": "Tube"]),
            step(["do": "connect", "from": "Line", "to": "Tube", "toSocket": "Curve"]), step(["do": "connect", "from": "Tube", "to": "Group Output"]),
            step(["do": "showOnObject", "node": "Tube", "setting": "sides", "name": "Sides"])])])
        XCTAssertFalse(built.isError, "\(built)")
    }

    private func graph(_ host: InMemoryMCPDocumentHost, _ name: String) async throws -> GeometryNodeGraph {
        let scene = await host.readSnapshot()
        return try XCTUnwrap(scene.objects.values.first { $0.name == name }?.kind.meshData?.geometryGraph)
    }

    func testSettingAnOfferedValueChangesTheResult() async throws {
        let (host, tools, name) = try setUp()
        try await tube(tools, name)
        let set = await tools.callTool(name: "geo_nodes_edit_graph", arguments: ["object": .string(name), "steps": .array([
            step(["do": "set", "node": "Tube", "settings": .object(["sides": .int(5)])])])])
        XCTAssertFalse(set.isError, "\(set)")
        var now = try await graph(host, name)
        XCTAssertEqual(now.applyingInputs().nodes.first { $0.name == "Tube" }?.parameters["sides"], .int(5))

        // The same for a socket of a field program.
        let starter = await tools.callTool(name: "geo_nodes_apply_starter", arguments: ["object": .string(name), "starter": "scatterAvoiding", "source": "Rock"])
        XCTAssertFalse(starter.isError, "\(starter)")
        now = try await graph(host, name)
        let offered = try XCTUnwrap(now.inputs.first { $0.targets.contains { $0.place == .field } }), target = offered.targets.first { $0.place == .field }!
        let edited = await tools.callTool(name: "geo_nodes_edit_fields", arguments: ["object": .string(name), "node": .string(target.nodeID.uuidString),
                                                                                     "socket": .string(target.key), "value": .double(0.75)])
        XCTAssertFalse(edited.isError, "\(edited)")
        now = try await graph(host, name)
        XCTAssertEqual(now.applyingInputs().nodes.first { $0.id == target.nodeID }?.fields?.sockets.first { $0.id == target.key }?.value, .float(0.75))
    }

    func testSharingALoopIsRefused() async throws {
        let (host, tools, name) = try setUp()
        let made = await tools.callTool(name: "geo_nodes_apply_starter", arguments: ["object": .string(name), "starter": "scatterAvoiding", "source": "Rock"])
        XCTAssertFalse(made.isError, "\(made)")
        let shared = await tools.callTool(name: "geo_nodes_share", arguments: ["object": .string(name), "targets": .array(["Rock"])])
        XCTAssertTrue(shared.isError, "\(shared)")
        let after = await host.readSnapshot()
        XCTAssertNil(after.objects.values.first { $0.name == "Rock" }?.kind.meshData?.geometryGraph)
    }

    func testSpreadsheetUsesActiveGraphInputsWithoutEditingTheDocument() async throws {
        let active = AnimationClip(name: "Grow", fps: 30, endFrame: 18)
        let (host, tools, name) = try setUp([.createClip(clip: active), .createClip(clip: AnimationClip(name: "Other"))])
        func call(_ tool: String, _ args: [String: JSONValue]) async throws -> JSONValue {
            var args = args
            if args["object"] == nil { args["object"] = .string(name) }
            let result = await tools.callTool(name: tool, arguments: args)
            XCTAssertFalse(result.isError, "\(result)")
            let text = try XCTUnwrap(result.content.first?.jsonValue["text"]?.stringValue)
            return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        }
        _ = try await call("geo_nodes_create_forest", ["count": .int(6), "coverage": .double(1), "density": .double(0.5)])
        _ = try await call("geo_nodes_edit_graph", ["steps": .array([
            step(["do": "showOnObject", "node": "Scatter", "fieldSocket": "density", "name": "Density"]),
            step(["do": "showOnObject", "node": "Scatter", "setting": "count", "name": "Count"])
        ])])
        _ = try await call("geo_nodes_share", ["targets": .array(["Rock"])])
        for (frame, value) in [(3, 0.375), (8, 1.125), (15, 0.625)] {
            _ = try await call("geo_nodes_key_input", ["input": "Density", "clip": "Grow", "frame": .int(Int64(frame)), "value": .double(value)])
        }
        _ = try await call("geo_nodes_key_input", ["input": "Density", "clip": "Other", "frame": .int(8), "value": .double(2)])
        _ = try await call("geo_nodes_key_input", ["input": "Count", "clip": "Grow", "frame": .int(8), "value": .int(8)])
        let before = await host.readSnapshot()
        XCTAssertEqual(before.renderSettings.activeClipID, active.id)
        for (object, frame, expected) in [(name, 8, 1.125), (name, 3, 0.375), (name, 5, 0.675), (name, 15, 0.625), ("Rock", 8, 0.5)] {
            let page = try await call("geo_nodes_spreadsheet", [
                "object": .string(object), "frame": .int(Int64(frame)), "offset": .int(1), "limit": .int(2)
            ])
            let rows = try XCTUnwrap(page["rows"]?.arrayValue)
            XCTAssertEqual(rows.count, 2)
            for row in rows {
                XCTAssertEqual(try XCTUnwrap(row["values"]?["density"]?.doubleValue), expected, accuracy: 1e-10)
            }
            let json = try XCTUnwrap(page["programJSON"]?.stringValue)
            let program = try JSONDecoder().decode(GeometryFieldProgram.self, from: Data(json.utf8))
            let density = try XCTUnwrap(program.sockets.first { $0.id == "density" }?.value.floatValue)
            XCTAssertEqual(density, expected, accuracy: 1e-10)
        }
        // The upstream distribution uses both keyed values, 8 points at density 1.125.
        let instances = try await call("geo_nodes_spreadsheet", ["node": "Forest", "domain": "instance", "frame": .int(8)])
        XCTAssertEqual(instances["total"]?.intValue, 9)
        let after = await host.readSnapshot()
        XCTAssertEqual(after, before)
    }

    func testInputsAreKeyedRenamedAndTakenAway() async throws {
        let (host, tools, name) = try setUp([.createClip(clip: AnimationClip(name: "Turn", endFrame: 20))])
        try await tube(tools, name)
        func call(_ tool: String, _ arguments: [String: JSONValue]) async -> MCPToolCallResult {
            await tools.callTool(name: tool, arguments: arguments.merging(["object": .string(name)]) { a, _ in a })
        }
        for (frame, sides) in [(0, 4), (10, 9), (10, 12)] {
            let keyed = await call("geo_nodes_key_input", ["input": "Sides", "clip": "Turn", "frame": .int(Int64(frame)), "value": .int(Int64(sides))])
            XCTAssertFalse(keyed.isError, "\(keyed)")
        }
        var scene = await host.readSnapshot()
        XCTAssertEqual(scene.propertyAnimation?.curves.map(\.keys.count), [2])
        XCTAssertEqual(scene.propertyAnimation?.curves.first?.keys.last?.value, .scalar(12))
        for bad in [["input": "Sides", "clip": "Turn", "frame": .int(0), "value": .int(-5)], ["input": "Nobody", "clip": "Turn", "frame": .int(0)],
                    ["input": "Sides", "clip": "Turn", "frame": .double(0.5)]] as [[String: JSONValue]] {
            let refused = await call("geo_nodes_key_input", bad)
            XCTAssertTrue(refused.isError, "\(refused)")
        }
        let renamed = await call("geo_nodes_edit_graph", ["steps": .array([step(["do": "editInput", "input": "Sides", "name": "Corners", "minimum": .int(-10), "maximum": .int(6)])])])
        XCTAssertFalse(renamed.isError, "\(renamed)")
        var now = try await graph(host, name)
        XCTAssertEqual(now.inputs.map(\.name), ["Corners"])
        XCTAssertEqual(now.value(of: now.inputs[0]), .int(6))
        // The input asks for less than the node can take, and the node still decides.
        let wide = await call("geo_nodes_set_inputs", ["values": .object(["Corners": .int(-5)])])
        XCTAssertTrue(wide.isError)
        XCTAssertTrue("\(wide)".contains("3 to 6"), "\(wide)")
        let past = await call("geo_nodes_edit_graph", ["steps": .array([step(["do": "set", "node": "Tube", "settings": .object(["sides": .int(7)])])])])
        XCTAssertTrue(past.isError, "\(past)")

        let hide = JSONValue.array([step(["do": "hideFromObject", "input": "Corners"])])
        let refused = await call("geo_nodes_edit_graph", ["steps": hide])
        XCTAssertTrue(refused.isError)
        XCTAssertTrue("\(refused)".contains("Corners on"), "\(refused)")
        let hidden = await call("geo_nodes_edit_graph", ["steps": hide, "removeKeys": .bool(true)])
        XCTAssertFalse(hidden.isError, "\(hidden)")
        scene = await host.readSnapshot()
        XCTAssertNil(scene.propertyAnimation)
        now = try await graph(host, name)
        XCTAssertEqual(now.inputs, [])
    }
}

extension GeometryGraphMCPTests {
    func testRealizationPresetFromCatalogControlsEditableCopies() async throws {
        let (_, tools, object) = try setUp()
        func call(_ name: String, _ args: [String: JSONValue]) async throws -> JSONValue {
            let result = await tools.callTool(name: name, arguments: args)
            XCTAssertFalse(result.isError, "\(result)")
            let text = try XCTUnwrap(result.content.first?.jsonValue.objectValue?["text"]?.stringValue)
            return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        }
        let points = try await call("geo_nodes_catalog", ["search": "instance on points"])
        let scatter = try XCTUnwrap(points["nodes"]?.arrayValue?.first { $0["kind"]?.stringValue == "instanceOnPoints" })
        XCTAssertNotNil(scatter["fields"]?["rotation"])
        XCTAssertNotNil(scatter["fields"]?["axes"])
        let blades = try XCTUnwrap(scatter["fieldStarters"]?.arrayValue?.first { $0["title"]?.stringValue == "Twisting Blades" })
        XCTAssertNotNil(blades["programJSON"]?.stringValue)
        let translations = try await call("geo_nodes_catalog", ["search": "translate"])
        let move = try XCTUnwrap(translations["nodes"]?.arrayValue?.first { $0["kind"]?.stringValue == "translateInstances" })
        XCTAssertNotNil(move["fields"]?["local"])
        let alternating = try XCTUnwrap(move["fieldStarters"]?.arrayValue?.first { $0["title"]?.stringValue == "Alternate Local Space" })
        XCTAssertNotNil(alternating["programJSON"]?.stringValue)
        let pivots = try await call("geo_nodes_catalog", ["search": "pivot"])
        for (kind, title) in [("scaleInstances", "Stepped Heights"), ("rotateInstances", "Fan at the Base")] {
            let info = try XCTUnwrap(pivots["nodes"]?.arrayValue?.first { $0["kind"]?.stringValue == kind })
            let preset = try XCTUnwrap(info["fieldStarters"]?.arrayValue?.first { $0["title"]?.stringValue == title })
            XCTAssertNotNil(preset["programJSON"]?.stringValue)
            XCTAssertNotNil(info["fields"]?["pivot"])
        }
        let catalog = try await call("geo_nodes_catalog", ["search": "realize"])
        let realization = try XCTUnwrap(catalog["nodes"]?.arrayValue?.first { $0["kind"]?.stringValue == "realizeInstances" })
        let starter = try XCTUnwrap(realization["fieldStarters"]?.arrayValue?.first { $0["title"]?.stringValue == "Every Nth Copy" })
        let program = try XCTUnwrap(starter["programJSON"])
        _ = try await call("geo_nodes_create_forest", ["object": .string(object), "count": .int(16), "coverage": .double(1)])
        let transformed = try await call("geo_nodes_edit_fields", [
            "object": .string(object), "node": "Forest", "programJSON": try XCTUnwrap(blades["programJSON"]),
            "socket": "angle", "value": .double(9)
        ])
        XCTAssertEqual(transformed["instanceCount"]?.intValue, 16)
        let inspected = try await call("geo_nodes_spreadsheet", [
            "object": .string(object), "node": "Forest", "domain": "point"
        ])
        let values = try XCTUnwrap(inspected["rows"]?.arrayValue?.first?["values"])
        XCTAssertEqual(values["field.axes"]?.arrayValue?.count, 3)
        XCTAssertEqual(values["field.rotation"]?.arrayValue?.count, 3)
        _ = try await call("geo_nodes_realize", ["object": .string(object)])
        let changed = try await call("geo_nodes_edit_fields", [
            "object": .string(object), "node": "Realize Instances", "programJSON": program, "socket": "step", "value": .int(4)
        ])
        XCTAssertEqual(changed["instanceCount"]?.intValue, 12)
        let page = try await call("geo_nodes_spreadsheet", ["object": .string(object), "node": "Realize Instances", "domain": "instance"])
        XCTAssertEqual(page["total"]?.intValue, 16)
        XCTAssertEqual(page["rows"]?.arrayValue?.filter { $0["values"]?["realized"]?.boolValue == true }.count, 4)
    }
}
