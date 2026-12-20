import XCTest
import PolyCore
@testable import PolyMCP

final class GroomMCPTests: XCTestCase {
    func testBindStrokeInspectAndAtomicConflict() async throws {
        let doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let object = JSONValue.string(id.uuidString)
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let bind = await registry.callTool(name: "mesh_groom", arguments: [
            "object": object, "action": .string("bind"), "count": .int(32)])
        XCTAssertFalse(bind.isError)
        let before = await host.readSnapshot()
        XCTAssertEqual(before.grooms[id]?.guides.count, 32)
        let samples: JSONValue = .array([.array([.int(0), .int(1), .int(0)])])
        let stroke = await registry.callTool(name: "mesh_groom", arguments: [
            "object": object, "action": .string("stroke"), "brush": .string("trim"),
            "points": samples, "radius": .int(5), "pressures": .array([.double(0.5)])])
        XCTAssertFalse(stroke.isError)
        let after = await host.readSnapshot()
        XCTAssertNotEqual(before.grooms[id], after.grooms[id])
        let inspect = await registry.callTool(name: "mesh_groom", arguments: [
            "object": object, "action": .string("inspect")])
        XCTAssertFalse(inspect.isError)
        let conflict = await registry.callTool(name: "mesh_sculpt_stroke", arguments: [
            "object": object, "brush": .string("remesh"), "points": samples, "detailSize": .double(0.1)])
        XCTAssertTrue(conflict.isError)
        let restored = try await host.undo()
        XCTAssertEqual(restored.snapshot.grooms[id], before.grooms[id])
    }

    func testMultiresStrokeRouting() async throws {
        let doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let mesh = try XCTUnwrap(doc.objects[id]?.kind.meshData?.meshID)
        let object = JSONValue.string(id.uuidString)
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let create = await registry.callTool(name: "mesh_multires", arguments: [
            "object": object, "action": .string("create"), "levels": .int(2)])
        XCTAssertFalse(create.isError)
        let before = await host.readSnapshot()
        XCTAssertEqual(before.sculpts[mesh]?.activeLevel, 2)
        let stroke = await registry.callTool(name: "mesh_sculpt_stroke", arguments: [
            "object": object, "brush": .string("draw"), "radius": .int(1), "strength": .double(0.3),
            "points": .array([.array([.int(0), .int(1), .int(0)])])])
        XCTAssertFalse(stroke.isError)
        let after = await host.readSnapshot()
        XCTAssertNotEqual(before.sculpts[mesh], after.sculpts[mesh])
        XCTAssertEqual(before.meshes[mesh]?.contentHashHex, after.meshes[mesh]?.contentHashHex)
    }
}
