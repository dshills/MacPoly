import XCTest
import PolyCore
@testable import PolyMCP

final class BrushOperatorToolTests: XCTestCase {
    func testEmptyInspectPlantAtomicMissAndAppend() async throws {
        let scene = DocumentSnapshot.makeDefault()
        let owner = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func send(_ action: String, _ options: [String: JSONValue] = [:]) async -> MCPToolCallResult {
            var args = options
            args["object"] = .string(owner.uuidString)
            args["action"] = .string(action)
            return await registry.callTool(name: "mesh_groom", arguments: args)
        }
        let made = await send("empty")
        XCTAssertFalse(made.isError)
        let repeated = await send("empty")
        XCTAssertTrue(repeated.isError)
        let info = await send("inspect")
        XCTAssertFalse(info.isError)
        guard case .text(let body) = info.content.first else { return XCTFail("Expected JSON") }
        let values = try JSONDecoder().decode(JSONValue.self, from: Data(body.utf8))
        XCTAssertEqual(values["count"]?.intValue, 0)
        XCTAssertEqual(values["firstRoot"], .null)
        let empty = await host.readSnapshot()
        let point = JSONValue.array([.int(0), .int(1), .int(0)])
        let far = JSONValue.array([.int(0), .int(100), .int(0)])
        let miss = await send("plant", ["points": .array([point,far]), "maxDistance": .double(0.01)])
        XCTAssertTrue(miss.isError)
        let malformed = await send("append", ["count": .double(Double(Int.max))])
        XCTAssertTrue(malformed.isError)
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(unchanged.revision, empty.revision)
        let planted = await send("plant", ["points": .array([point]), "maxDistance": .double(0.01)])
        XCTAssertFalse(planted.isError, "\(planted.content)")
        let added = await send("append", ["count": .int(5)])
        XCTAssertFalse(added.isError)
        let result = await host.readSnapshot()
        XCTAssertEqual(result.grooms[owner]?.guides.count, 6)
        let undone = try await host.undo().snapshot
        XCTAssertEqual(undone.grooms[owner]?.guides.count, 1)
        let restored = try await host.redo().snapshot
        XCTAssertEqual(restored.grooms[owner], result.grooms[owner])
    }

    func testSubdivideUndoAndRetry() async throws {
        let scene = DocumentSnapshot.makeDefault()
        let owner = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        let mesh = try XCTUnwrap(scene.objects[owner]?.kind.meshData?.meshID)
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let args: [String: JSONValue] = ["action": .string("subdivide"), "object": .string(owner.uuidString)]
        let absent = await registry.callTool(name: "mesh_multires", arguments: args)
        XCTAssertTrue(absent.isError)
        let created = await registry.callTool(name: "mesh_multires", arguments: [
            "action": .string("create"), "object": .string(owner.uuidString), "levels": .int(1)
        ])
        XCTAssertFalse(created.isError)
        let before = await host.readSnapshot()
        let added = await registry.callTool(name: "mesh_multires", arguments: args)
        XCTAssertFalse(added.isError)
        let after = await host.readSnapshot()
        XCTAssertEqual(after.sculpts[mesh]?.levels, 2)
        XCTAssertEqual(after.sculpts[mesh]?.activeMesh.faceCount, 96)
        let restored = try await host.undo().snapshot
        XCTAssertEqual(restored.sculpts[mesh], before.sculpts[mesh])
        let retry = await registry.callTool(name: "mesh_multires", arguments: args)
        XCTAssertFalse(retry.isError)
        let repeated = await host.readSnapshot()
        XCTAssertEqual(after.sculpts[mesh], repeated.sculpts[mesh])
    }
}
