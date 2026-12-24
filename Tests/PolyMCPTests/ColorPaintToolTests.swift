import PolyCore
@testable import PolyMCP
import XCTest

final class ColorPaintToolTests: XCTestCase {
    func testAnAgentFillsPaintsAndInspects() async throws {
        let start = DocumentSnapshot.makeDefault(), cube = try XCTUnwrap(start.objects.values.first { $0.kind.meshData != nil })
        let host = InMemoryMCPDocumentHost(initialSnapshot: start), tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let mesh = try XCTUnwrap(cube.kind.meshData?.meshID), handle = try XCTUnwrap(start.meshes[mesh])
        func call(_ args: [String: JSONValue]) async -> MCPToolCallResult {
            await tools.callTool(name: "mesh_paint_colors", arguments: args.merging(["objects": .array([.string(cube.name)])]) { a, _ in a })
        }
        func colors() async -> Set<SIMD4<Float>> { Set(await host.readSnapshot().meshes[mesh]?.cornerColors() ?? []) }

        let filled = await call(["action": .string("fill"), "color": .array([.double(0), .double(0), .double(1)])])
        XCTAssertNotEqual(filled.isError, true, "\(filled)")
        var now = await colors()
        XCTAssertEqual(now, [[0, 0, 1, 1]])

        let point = start.worldMatrix(objectID: cube.id).transformPoint(BoundingBox3d(points: handle.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }).max)
        let place = JSONValue.array([.double(point.x), .double(point.y), .double(point.z)])
        let painted = await call(["action": .string("stroke"), "color": .array([.double(1), .double(0), .double(0)]), "points": .array([place]), "radius": .double(0.05)])
        XCTAssertNotEqual(painted.isError, true, "\(painted)")
        now = await colors()
        XCTAssertEqual(now, [[0, 0, 1, 1], [1, 0, 0, 1]])
        let report = await call(["action": .string("inspect")])
        XCTAssertTrue("\(report)".contains("share"), "\(report)")
        _ = try await host.undo()
        now = await colors()
        XCTAssertEqual(now, [[0, 0, 1, 1]])

        for (more, words) in [(["action": JSONValue.string("fill")], "Give a color"), (["action": .string("spray")], "fill, stroke or inspect"),
                              (["action": .string("fill"), "radius": .double(1)], "has no setting"),
                              (["action": .string("stroke"), "mode": .string("erase"), "points": .array([place])], "radius"),
                              (["action": .string("stroke"), "mode": .string("erase"), "radius": .double(0.01), "points": .array([.array([.double(90), .double(0), .double(0)])])], "larger radius")] as [([String: JSONValue], String)] {
            let result = await call(more)
            XCTAssertEqual(result.isError, true)
            XCTAssertTrue("\(result)".contains(words), "\(result)")
        }
    }
}
