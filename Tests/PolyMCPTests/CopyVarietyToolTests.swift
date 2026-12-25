import PolyCore
@testable import PolyMCP
import XCTest

final class CopyVarietyToolTests: XCTestCase {
    func testSetInspectUndoAndRemove() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        let bricks = MaterialResource(name: "Bricks"), planks = MaterialResource(name: "Planks"), glass = MaterialResource(name: "Glass", transmissionFactor: 1)
        for material in [bricks, planks, glass] { scene.materials[material.id] = material }
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ action: String, _ names: [String] = ["Bricks", "Planks"], _ more: [String: JSONValue] = [:]) async -> MCPToolCallResult {
            await registry.callTool(name: "material_vary_copies", arguments: ["materials": .array(names.map { .string($0) }), "action": .string(action)].merging(more) { $1 })
        }
        func now(_ material: MaterialResource) async -> CopyVariety? { await host.readSnapshot().materials[material.id]?.copyVariety }
        let refusals: [(String, [String], [String: JSONValue])] = [
            ("mix", ["Bricks"], [:]), ("set", [], [:]), ("set", ["Nothing"], [:]), ("set", ["Bricks"], ["tone": .double(1.5)]), ("set", ["Bricks"], ["shine": .string("much")]),
            ("set", ["Bricks"], ["shift": .string("yes")]), ("set", ["Bricks", "Glass"], ["shift": .bool(true)])
        ]
        for (action, names, more) in refusals {
            let refused = await call(action, names, more)
            XCTAssertTrue(refused.isError, "\(action) \(names) \(more)")
        }
        let looked = await call("inspect"), untouched = await host.readSnapshot()
        XCTAssertFalse(looked.isError)
        XCTAssertEqual(untouched.semanticHash(), scene.semanticHash())

        let first = await call("set")
        XCTAssertFalse(first.isError)
        var found = await now(planks)
        XCTAssertEqual(found, .gentle)
        let second = await call("set", ["Bricks"], ["tone": .double(0.6), "shift": .bool(true)])
        XCTAssertFalse(second.isError)
        found = await now(bricks)
        XCTAssertEqual(found, CopyVariety(tone: 0.6, shine: 0.35, shift: true), "Settings that are not passed stay.")
        _ = try await host.undo()
        found = await now(bricks)
        XCTAssertEqual(found, .gentle)
        let removed = await call("remove")
        XCTAssertFalse(removed.isError)
        let end = await host.readSnapshot()
        XCTAssertEqual(end.semanticHash(), scene.semanticHash())
    }
}
