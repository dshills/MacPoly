import XCTest
import PolyCore
@testable import PolyMCP

final class BoneExtrusionToolTests: XCTestCase {
    func testExtrudeFromSelectedJointByNameAndUUID() async throws {
        var doc = DocumentSnapshot.makeEmpty()
        let rig = SkeletonResource.makeTwoBoneRig()
        doc.skeletons[rig.id] = rig
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        XCTAssertTrue(MCPToolRegistry.allSchemas.contains { $0.name == "rig_extrude_bone" })
        var args: [String: JSONValue] = [
            "skeleton": .string(rig.name), "joint": .string("Lower"), "endpoint": .string("tail"),
            "delta": .array([.int(1),.int(0),.int(0)]), "rollDegrees": .double(35)
        ]
        let response = await registry.callTool(name: "rig_extrude_bone", arguments: args)
        XCTAssertFalse(response.isError, "\(response.content)")
        guard case .text(let text) = response.content.first else { return XCTFail("Missing payload") }
        let output = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        XCTAssertEqual(output["connected"]?.boolValue, true)
        XCTAssertEqual(output["head"]?.vec3Value, [0,2,0])
        XCTAssertEqual(try XCTUnwrap(output["tail"]?.vec3Value).x, 1, accuracy: 1e-10)
        args["joint"] = output["jointID"]
        args["endpoint"] = .string("head")
        args["name"] = .string("Branch")
        let sibling = await registry.callTool(name: "rig_extrude_bone", arguments: args)
        XCTAssertFalse(sibling.isError)
        let after = await host.readSnapshot()
        let branch = try XCTUnwrap(after.skeletons[rig.id]?.joints.last)
        XCTAssertEqual(branch.name, "Branch")
        XCTAssertEqual(branch.parentJointID, rig.joints[1].id)
        let duplicate = await registry.callTool(name: "rig_extrude_bone", arguments: args)
        XCTAssertTrue(duplicate.isError)
        let restored = try await host.undo().snapshot
        XCTAssertEqual(restored.skeletons[rig.id]?.joints.count, 4)
        let repeated = try await host.redo().snapshot
        XCTAssertEqual(repeated.semanticHash(), after.semanticHash())
    }
}
