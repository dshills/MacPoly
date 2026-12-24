import PolyCore
@testable import PolyMCP
import XCTest

final class RealSizeToolTests: XCTestCase {
    func testSetInspectUndoAndRemove() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        let made = try XCTUnwrap(RealMaterial.all.first { $0.id == "brick-old" }).make(pixels: 64), plain = MaterialResource(name: "Plain")
        var bricks = made.material
        bricks.name = "Bricks"
        scene.materials = [bricks.id: bricks, plain.id: plain]
        for image in made.images { scene.images[image.id] = image }
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ action: String, _ more: [String: JSONValue] = [:]) async -> MCPToolCallResult {
            await registry.callTool(name: "material_real_size", arguments: ["material": .string("Bricks"), "action": .string(action)].merging(more) { $1 })
        }
        func size() async -> RealSize? { await host.readSnapshot().materials[bricks.id]?.realSize }
        let before = try XCTUnwrap(bricks.realSize)
        let refusals: [(String, [String: JSONValue])] = [
            ("set", ["material": .string("Plain")]), ("remove", ["material": .string("Plain")]), ("stretch", [:]),
            ("set", ["meters": .double(0)]), ("set", ["meters": .string("wide")]), ("set", ["count": .int(3)]), ("set", ["count": .double(2.5)]),
            ("set", ["spread": .string("spiral")]), ("set", ["turn": .double(361)]), ("set", ["followsLength": .string("yes")]),
            ("set", ["movesWithShape": .bool(false), "uvMeters": .double(2)])
        ]
        for (action, more) in refusals {
            let refused = await call(action, more)
            XCTAssertTrue(refused.isError, "\(action) \(more)")
        }
        let looked = await call("inspect"), untouched = await host.readSnapshot()
        XCTAssertFalse(looked.isError)
        XCTAssertEqual(untouched.semanticHash(), scene.semanticHash())

        let done = await call("set", ["meters": .double(0.75), "uvMeters": .double(2)])
        XCTAssertFalse(done.isError)
        var wanted = before
        wanted.meters = 0.75
        wanted.unwrapped = 2
        var now = await size()
        XCTAssertEqual(now, wanted, "Settings that are not passed stay.")
        _ = try await host.undo()
        now = await size()
        XCTAssertEqual(now, before)
        let removed = await call("remove")
        XCTAssertFalse(removed.isError)
        now = await size()
        XCTAssertNil(now)
    }
}
