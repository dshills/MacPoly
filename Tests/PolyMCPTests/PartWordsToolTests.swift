import PolyCore
@testable import PolyMCP
import XCTest

/// The mesh tools take a part in words, and change nothing when the words are unclear.
final class PartWordsToolTests: XCTestCase {
    private func tools() async throws -> (MCPToolRegistry, InMemoryMCPDocumentHost) {
        let host = InMemoryMCPDocumentHost(), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        _ = try await run(registry, "scene_new", [:])
        _ = try await run(registry, "build_steps", ["label": .string("Crate"), "steps": .array([
            .object(["op": .string("object.add"), "name": .string("Crate"), "primitive": .string("cube"), "size": .array([.double(2), .double(2), .double(2)])])
        ])])
        return (registry, host)
    }

    @discardableResult
    private func run(_ registry: MCPToolRegistry, _ name: String, _ settings: [String: JSONValue], refused: Bool = false, line: UInt = #line) async throws -> JSONValue {
        let result = await registry.callTool(name: name, arguments: settings)
        guard case .text(let text)? = result.content.first else { XCTFail("no text", line: line); return .null }
        XCTAssertEqual(result.isError, refused, text, line: line)
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    private func crate(_ host: InMemoryMCPDocumentHost) async throws -> (id: ObjectID, mesh: MeshHandle) {
        let scene = await host.readSnapshot(), object = try XCTUnwrap(scene.objects.values.first { $0.name == "Crate" })
        return (object.id, try XCTUnwrap(object.kind.meshData.flatMap { scene.meshes[$0.meshID] }))
    }

    func testToolsTakePartsInWords() async throws {
        let (registry, host) = try await tools(), name = JSONValue.string("Crate")
        try await run(registry, "mesh_extrude", ["object": name, "part": .string("top"), "distance": .double(1)])
        var mesh = try await crate(host).mesh
        XCTAssertEqual(mesh.bounds.max.y, 2, accuracy: 1e-6)
        XCTAssertEqual(mesh.bounds.max.x, 1, accuracy: 1e-6)
        let before = mesh.faceCount
        try await run(registry, "mesh_bevel", ["object": name, "part": .string("top rim"), "width": .double(0.1)])
        mesh = try await crate(host).mesh
        XCTAssertGreaterThan(mesh.faceCount, before)
        try await run(registry, "edge_set_values", ["object": name, "part": .string("bottom rim"), "crease": .double(1)])
        try await run(registry, "mesh_reshape", ["object": name, "action": .string("bevel_vertices"), "part": .string("points of bottom"), "width": .double(0.1)])
    }

    func testSelectingAPartShowsItAndTellsItsIDs() async throws {
        let (registry, host) = try await tools(), name = JSONValue.string("Crate")
        let edges = try await run(registry, "mesh_select_faces", ["object": name, "part": .string("vertical edges on the left")])
        XCTAssertEqual(edges["kind"]?.stringValue, "edges")
        XCTAssertEqual(edges["edgeIDs"]?.arrayValue?.count, 2)
        let selection = await host.readSelection(), id = try await crate(host).id
        XCTAssertEqual(selection.domain, .edge)
        XCTAssertEqual(selection.components(for: id)[.edge].count, 2)
        let faces = try await run(registry, "mesh_select_faces", ["object": name, "direction": .string("+Y")])
        XCTAssertEqual(faces["faceIDs"]?.arrayValue?.count, 1)
        try await run(registry, "mesh_select_faces", ["object": name], refused: true)
    }

    func testUnclearWordsChangeNothingAndListTheChoices() async throws {
        let (registry, host) = try await tools(), before = await host.readSnapshot().revision
        let reply = try await run(registry, "mesh_bevel", ["object": .string("Crate"), "part": .string("rim"), "width": .double(0.1)], refused: true)
        XCTAssertEqual(reply["code"]?.stringValue, "UNCLEAR_PART")
        XCTAssertTrue(reply["suggestedAction"]?.stringValue?.contains("\"top rim\" (4 edges)") == true, "\(reply)")
        try await run(registry, "mesh_extrude", ["object": .string("Crate"), "part": .string("lid"), "distance": .double(1)], refused: true)
        try await run(registry, "mesh_extrude", ["object": .string("Crate"), "part": .string("top"), "faceDirection": .string("+Y"), "distance": .double(1)], refused: true)
        let step = JSONValue.object(["op": .string("mesh.edit"), "id": .string("Crate"), "operation": .string("bevel"), "part": .string("rim"), "settings": .object(["width": .double(0.1)])])
        let steps = try await run(registry, "build_steps", ["label": .string("Round"), "steps": .array([step])], refused: true)
        XCTAssertTrue(steps["message"]?.stringValue?.contains("\"top rim\" (4 edges)") == true, "\(steps)")
        let after = await host.readSnapshot().revision
        XCTAssertEqual(after, before)
    }
}
