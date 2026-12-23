import XCTest
import PolyCore
@testable import PolyMCP

final class CurveModifierMCPTests: XCTestCase {
    func testCurveKindsAreAddedAndBadTargetsRefused() async throws {
        let start = DocumentSnapshot.makeDefault()
        let hostID = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil })
        let name = try XCTUnwrap(start.objects[hostID]?.name)
        let path = SceneObject(name: "Path", collectionID: start.rootCollectionID, kind: .mesh(.init(meshID: MeshID())))
        let curve = CurveSource(points: [CurvePoint([0, 0, 0]), CurvePoint([20, 0, 0])])
        let scene = try DocumentReducer.apply(command: .addGeometry(object: path, source: .curve(curve)), to: start, selection: .init()).get().snapshot
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func add(_ kind: String, _ settings: [String: JSONValue]) async -> Bool {
            var arguments = settings
            arguments["object"] = .string(name)
            arguments["kind"] = .string(kind)
            return await registry.callTool(name: "modifier_add", arguments: arguments).isError
        }
        for (kind, settings) in [
            ("curve", ["targetObject": .string(name)]), ("curve", [:]), ("curveArray", ["targetObject": .string("Path"), "spacing": .string("random")]),
            ("curve", ["targetObject": .string("Path"), "axis": .string("w")]), ("curveArray", ["targetObject": .string("Path"), "count": .int(0)]),
            ("curveArray", ["targetObject": .string("Path"), "distance": .double(-1)])
        ] as [(String, [String: JSONValue])] {
            let refused = await add(kind, settings)
            XCTAssertTrue(refused, "\(kind) \(settings)")
        }
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(unchanged.semanticHash(), scene.semanticHash())
        var refused = await add("curve", ["targetObject": .string("Path"), "axis": .string("z"), "curveOffset": .double(1.5),
                                          "rollDegrees": .int(45), "stretch": .bool(true)])
        XCTAssertFalse(refused)
        refused = await add("curveArray", ["targetObject": .string("Path"), "spacing": .string("fit"), "gap": .double(0.25)])
        XCTAssertFalse(refused)
        let edited = await host.readSnapshot()
        XCTAssertEqual(edited.objects[hostID]?.kind.meshData?.modifiers.map(\.kind), [
            .surface(.curve(.init(target: path.id, axis: .z, offset: 1.5, rollDegrees: 45, stretch: true))),
            .surface(.curveArray(.init(target: path.id, spacing: .fit, gap: 0.25)))])
    }
}
