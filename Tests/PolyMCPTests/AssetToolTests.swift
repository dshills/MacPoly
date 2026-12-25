import Metal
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

    func testAMarkedAssetGetsAPicture() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("There is no graphics chip.") }
        let host = InMemoryMCPDocumentHost(), tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), before = await host.readSnapshot()
        let cube: [String: JSONValue] = ["action": .string("mark"), "object": .string("Cube")]
        let first = await call(tools, cube)
        XCTAssertFalse(first.isError, "\(first)")
        var scene = await host.readSnapshot()
        let drawn = try XCTUnwrap(scene.assets.first?.previewID)
        XCTAssertEqual(scene.images[drawn]?.width, 384)
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), before.semanticHash(), "The mark and its picture are one step.")

        // A picture that the artist took away stays away until someone asks for it.
        _ = await call(tools, cube)
        scene = await host.readSnapshot()
        var mark = try XCTUnwrap(scene.assets.first)
        mark.previewID = nil
        _ = try await host.applyCommand(AssetMark.set(mark, in: scene), label: nil)
        _ = await call(tools, cube.merging(["tags": .array([.string("wood")])]) { $1 })
        scene = await host.readSnapshot()
        XCTAssertEqual(scene.assets.first?.tags, ["wood"])
        XCTAssertNil(scene.assets.first?.previewID)
        _ = await call(tools, cube.merging(["picture": .bool(true)]) { $1 })
        scene = await host.readSnapshot()
        XCTAssertNotNil(scene.assets.first?.previewID)
        XCTAssertEqual(scene.assets.first?.tags, ["wood"])
    }

    func testAnAgentUsesNodesAndPoses() async throws {
        let host = InMemoryMCPDocumentHost(), tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), start = await host.readSnapshot()
        let cube = try XCTUnwrap(start.objects.values.first { $0.name == "Cube" })
        let input = GeometryNode(name: "Input", kind: .groupInput), output = GeometryNode(name: "Output", kind: .groupOutput)
        let graph = GeometryNodeGraph(name: "Pattern", nodes: [input, output],
                                      links: [NodeLink(fromNodeID: input.id, fromSocket: "Geometry", toNodeID: output.id, toSocket: "Geometry")])
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.poseOverrides[rig.joints[1].id] = Transform(rotation: .init(axis: [0, 0, 1], angleDegrees: 80))
        _ = try rig.capturePose(name: "Bent")
        rig.poseOverrides = [:]
        var other = cube
        other = SceneObject(name: "Second", collectionID: cube.collectionID, kind: other.kind)
        _ = try await host.applyCommand(.batch(commands: [.addObject(object: other, mesh: nil), .setGeometryGraph(objectID: cube.id, graph: graph),
                                                          .createSkeleton(skeleton: rig)], label: "Set up"), label: nil)
        for thing in [["nodes": JSONValue.string("Cube")], ["pose": .string("Bent")]] {
            let marked = await call(tools, thing.merging(["action": .string("mark")]) { $1 })
            XCTAssertFalse(marked.isError, "\(marked)")
        }
        let lost = await call(tools, ["action": .string("use"), "asset": .string("Bent")])
        XCTAssertTrue("\(lost)".contains("needs an armature"), "\(lost)")
        let given = await call(tools, ["action": .string("use"), "asset": .string("Pattern"), "object": .string("Second")])
        XCTAssertFalse(given.isError, "\(given)")
        let posed = await call(tools, ["action": .string("use"), "asset": .string("Bent"), "skeleton": .string(rig.name)])
        XCTAssertFalse(posed.isError, "\(posed)")
        let after = await host.readSnapshot()
        XCTAssertEqual(after.objects[other.id]?.kind.meshData?.geometryGraph?.name, "Pattern")
        XCTAssertNotNil(after.skeletons[rig.id]?.poseOverrides[rig.joints[1].id])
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
