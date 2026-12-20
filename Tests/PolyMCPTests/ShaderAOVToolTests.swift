import XCTest
import PolyCore
@testable import PolyMCP

final class ShaderAOVToolTests: XCTestCase {
    func testListReplaceInvalidEditClearAndUndo() async throws {
        let doc = DocumentSnapshot.makeDefault()
        let material = try XCTUnwrap(doc.materials.values.first)
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        let registry = MCPToolRegistry(host: host,renderEngine:MCPRenderEngine())
        let name = "scene_shader_aovs"
        XCTAssertTrue(MCPToolRegistry.allSchemas.contains { $0.name == name })
        let output: JSONValue = .object(["name":.string("Paint"),"kind":.string("value"),
                                        "source":.string("roughness"),"material":.string(material.name)])
        let accepted = await registry.callTool(name:name,arguments:["outputs":.array([output])])
        XCTAssertFalse(accepted.isError)
        let saved = await host.readSnapshot()
        XCTAssertEqual(saved.shaderAOVs.first?.materialID,material.id)
        let read = await registry.callTool(name:name,arguments:[:])
        guard case .text(let json) = read.content.first else { return XCTFail("No result") }
        XCTAssertTrue(json.contains(material.id.uuidString))
        let refused = await registry.callTool(name:name,arguments:["outputs":.array([output,output])])
        XCTAssertTrue(refused.isError)
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(unchanged.revision,saved.revision)
        let removed = await registry.callTool(name:name,arguments:["outputs":.array([])])
        XCTAssertFalse(removed.isError)
        let cleared = await host.readSnapshot()
        XCTAssertTrue(cleared.shaderAOVs.isEmpty)
        let restored = try await host.undo().snapshot
        XCTAssertEqual(restored.semanticHash(),saved.semanticHash())
    }
}
