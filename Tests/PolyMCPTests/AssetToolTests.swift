import PolyCore
@testable import PolyMCP
import PolyStorage
import XCTest

final class AssetToolTests: XCTestCase {
    private func call(_ registry: MCPToolRegistry, _ arguments: [String: JSONValue]) async -> MCPToolCallResult {
        await registry.callTool(name: "asset_library", arguments: arguments)
    }

    func testAnAgentOffersAnAssetAndUsesItElsewhere() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let shop = InMemoryMCPDocumentHost(), tools = MCPToolRegistry(host: shop, renderEngine: MCPRenderEngine())
        let marked = await call(tools, ["action": .string("mark"), "object": .string("Cube"), "catalog": .string("Props"), "tags": .array([.string("wood")])])
        XCTAssertFalse(marked.isError, "\(marked)")
        let offered = await shop.readSnapshot()
        XCTAssertEqual(offered.assets.first?.catalog, "Props")
        _ = try PackageWriter().write(snapshot: offered, to: root.appending(path: "Shop.macpoly"))

        let room = InMemoryMCPDocumentHost(), here = MCPToolRegistry(host: room, renderEngine: MCPRenderEngine()), before = await room.readSnapshot()
        let library = JSONValue.string(root.path)
        let listed = await call(here, ["action": .string("list"), "library": library, "search": .string("wood")])
        XCTAssertTrue("\(listed)".contains("Props"))
        let used = await call(here, ["action": .string("use"), "library": library, "asset": .string("cube"), "position": .array([.double(4), .double(2), .double(0)])])
        XCTAssertFalse(used.isError, "\(used)")
        let after = await room.readSnapshot()
        let added = try XCTUnwrap(after.objects.keys.first { before.objects[$0] == nil })
        XCTAssertEqual(after.objects.count, before.objects.count + 1)
        XCTAssertEqual(after.worldMatrix(objectID: added).columns.3.x, 4, accuracy: 1e-9)
        XCTAssertGreaterThan(after.worldMatrix(objectID: added).columns.3.y, 2, "It stands on the point.")
        _ = try await room.undo()
        let undone = await room.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), before.semanticHash())
    }

    func testMistakesSayWhatToDoAndChangeNothing() async {
        let host = InMemoryMCPDocumentHost(), tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), before = await host.readSnapshot()
        let nowhere = JSONValue.string("/nowhere/at all")
        for (arguments, hint) in [
            (["action": .string("mark")], "Give one of object"),
            (["action": .string("mark"), "object": .string("Cube"), "colour": .string("red")], "has no setting"),
            (["action": .string("use"), "asset": .string("Sofa"), "library": nowhere], "nothing at"),
            (["action": .string("unmark"), "object": .string("Cube")], "is not an asset"),
            (["action": .string("sell")], "Use list, use, mark or unmark")
        ] as [([String: JSONValue], String)] {
            let result = await call(tools, arguments)
            XCTAssertTrue(result.isError)
            XCTAssertTrue("\(result)".contains(hint), "\(result)")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, before.revision)
        for schema in MCPToolRegistry.assetSchemas { XCTAssertLessThanOrEqual(schema.description.count, 200) }
    }
}
