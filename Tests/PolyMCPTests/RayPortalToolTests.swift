import XCTest
import PolyCore
@testable import PolyMCP

final class RayPortalToolTests: XCTestCase {
    func testToolChecksArgumentsProtectsGraphAndUndoes() async throws {
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.materials.keys.first)
        doc.materials[id]?.shaderGraph = MaterialPreset.metal.graph()
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        let registry = MCPToolRegistry(host: host,renderEngine:MCPRenderEngine())
        let name = "material_ray_portal"
        XCTAssertTrue(MCPToolRegistry.allSchemas.contains { $0.name == name })
        var args: [String:JSONValue] = ["material": .string(id.uuidString),
            "offset": .array([.double(1),.double(2),.double(3)])]
        let protected = await registry.callTool(name: name, arguments: args)
        XCTAssertTrue(protected.isError)
        args["replace"] = .bool(true)
        let accepted = await registry.callTool(name: name, arguments: args)
        XCTAssertFalse(accepted.isError)
        let saved = await host.readSnapshot()
        XCTAssertEqual(try saved.materials[id]?.shaderGraph?.program?.rayPortal()?.offset, [1,2,3])
        args["tint"] = args["offset"]
        let invalid = await registry.callTool(name: name, arguments: args)
        XCTAssertTrue(invalid.isError)
        args["tint"] = .array([])
        let missing = await registry.callTool(name: name, arguments: args)
        XCTAssertTrue(missing.isError)
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision,saved.revision)
        let undone = try await host.undo().snapshot
        XCTAssertEqual(undone.semanticHash(), doc.semanticHash())
    }
}
