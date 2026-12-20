import XCTest
import PolyCore
@testable import PolyMCP

final class ChildOfToolTests: XCTestCase {
    func testChildOfBindRetargetMuteClearSetAndUndo() async throws {
        let host = InMemoryMCPDocumentHost()
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let snapshot = await host.readSnapshot()
        let owner = try XCTUnwrap(snapshot.defaultInitialSelection.activeObjectID)
        let targets = snapshot.objectOrder.filter { $0 != owner }
        let first = try XCTUnwrap(targets.first)
        let last = try XCTUnwrap(targets.last)
        XCTAssertNotEqual(first, last)
        var args: [String: JSONValue] = [
            "object": .string(owner.uuidString), "targetObject": .string(first.uuidString), "kind": .string("childOf")
        ]
        let added = await registry.callTool(name: "constraint_add", arguments: args)
        XCTAssertFalse(added.isError, "\(added.content)")
        let created = await host.readSnapshot()
        let child = try XCTUnwrap(created.objects[owner]?.constraints.first)
        guard case .childOf(let target, let inverse) = child.kind else { return XCTFail("Child Of required") }
        XCTAssertEqual(target, first)
        XCTAssertNotEqual(inverse, .identity)
        args["constraintID"] = .string(child.id.uuidString)
        args["targetObject"] = .string(last.uuidString)
        args["enabled"] = .bool(false)
        args["influence"] = .double(0.25)
        let updated = await registry.callTool(name: "constraint_add", arguments: args)
        XCTAssertFalse(updated.isError)
        let revised = await host.readSnapshot()
        XCTAssertEqual(revised.objects[owner]?.constraints.first?.kind, .childOf(targetObjectID: last, inverse: inverse))
        XCTAssertEqual(revised.objects[owner]?.constraints.first?.enabled, false)
        XCTAssertEqual(revised.objects[owner]?.constraints.first?.influence, 0.25)
        args["targetObject"] = nil
        args["inverse"] = .string("clear")
        let cleared = await registry.callTool(name: "constraint_add", arguments: args)
        XCTAssertFalse(cleared.isError)
        let clearState = await host.readSnapshot()
        XCTAssertEqual(clearState.objects[owner]?.constraints.first?.kind, .childOf(targetObjectID: last))
        args["inverse"] = .string("set")
        args["enabled"] = .bool(true)
        let reset = await registry.callTool(name: "constraint_add", arguments: args)
        XCTAssertFalse(reset.isError)
        let listed = await registry.callTool(name: "constraint_list", arguments: ["object": .string(owner.uuidString)])
        guard case .text(let text) = listed.content.first else { return XCTFail("Expected a constraint list") }
        XCTAssertTrue(text.contains(last.uuidString))
        XCTAssertTrue(text.contains("inverse"))
        args["frame"] = .double(1e50)
        let invalid = await registry.callTool(name: "constraint_add", arguments: args)
        XCTAssertTrue(invalid.isError)
        let restored = try await host.undo().snapshot
        XCTAssertEqual(restored.semanticHash(), clearState.semanticHash())
    }
}
