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
            .addGeometry(object: path, source: .curve(.init(points: [CurvePoint([0, 0, 0]), CurvePoint([5, 0, 0])]))), .addObject(object: rock, mesh: mesh)],
            label: "Set up"), to: start, selection: .init()).get().snapshot
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        return (host, MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), name)
    }

    private func step(_ values: [String: JSONValue]) -> JSONValue { .object(values) }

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
}
