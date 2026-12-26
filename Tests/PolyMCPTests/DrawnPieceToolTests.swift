import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMCP

final class DrawnPieceToolTests: XCTestCase {
    private func setUp() throws -> (InMemoryMCPDocumentHost, MCPToolRegistry) {
        let start = DocumentSnapshot.makeEmpty(name: "Draw"), mesh = MeshHandle.cube(size: [4, 4, 4])
        let wall = SceneObject(name: "Wall", collectionID: start.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        let host = InMemoryMCPDocumentHost(initialSnapshot: try DocumentReducer.apply(command: .addObject(object: wall, mesh: mesh), to: start, selection: .init()).get().snapshot)
        return (host, MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()))
    }

    private func at(_ x: Double, _ y: Double, _ z: Double) -> JSONValue { .array([.double(x), .double(y), .double(z)]) }

    func testAnAgentDrawsAVineWithTwoPlacesAndAColor() async throws {
        let (host, tools) = try setUp()
        // The places are only roughly on the wall, as an agent gives them.
        let result = await tools.callTool(name: "draw_piece", arguments: ["piece": "vine", "points": .array([at(-1.5, -1, 2.2), at(0, 0.5, 1.9), at(1.5, 1, 2.1)]),
                                                                           "on": .array(["Wall"]), "values": .object(["leafSize": .double(0.2)]), "name": "Ivy"])
        XCTAssertFalse(result.isError, "\(result)")
        let scene = await host.readSnapshot(), ivy = try XCTUnwrap(scene.objects.values.first { $0.name == "Ivy" })
        let curve = try XCTUnwrap(scene.curveSource(for: ivy.id)), world = scene.worldMatrix(objectID: ivy.id)
        for point in curve.path() { XCTAssertEqual(world.transformPoint(point).z, 2, accuracy: 0.05) }
        XCTAssertEqual(ivy.kind.meshData?.geometryGraph?.inputs.first { $0.name == "Leaf Size" }?.value.floatValue, 0.2)
    }

    func testTheBudgetMakesPartsSimplerAndSaysWhenItIsNotEnough() async throws {
        let (_, tools) = try setUp()
        let line: JSONValue = .array([at(-1.8, 0, 2), at(1.8, 0, 2)])
        let kept = await tools.callTool(name: "draw_piece", arguments: ["piece": "rope", "points": line, "maxTriangles": .int(500)])
        XCTAssertFalse(kept.isError, "\(kept)")
        XCTAssertFalse("\(kept)".contains("overBudget"), "\(kept)")
        let tight = await tools.callTool(name: "draw_piece", arguments: ["piece": "rope", "points": line, "maxTriangles": .int(20)])
        XCTAssertTrue("\(tight)".contains("overBudget"), "\(tight)")
    }

    /// A fixed three-meter input for comparing the cost of all three tools across machines.
    /// Timing is diagnostic. The stored curve, visible output and undo are required on every run.
    func testFixedStrokeCostAndUndo() async throws {
        let points = (0...32).map { at(Double($0) * 3 / 32 - 1.5, 2, 0) }
        for ready in [GeometryReadyGroup.rope, .vine, .woodFence] {
            let (host, tools) = try setUp(), before = await host.readSnapshot()
            let start = ContinuousClock.now
            let result = await tools.callTool(name: "draw_piece", arguments: [
                "piece": .string(ready.rawValue), "points": .array(points), "on": .array(["Wall"])
            ])
            let elapsed = start.duration(to: .now)
            guard !result.isError, case .text(let payload)? = result.content.first else {
                return XCTFail("\(ready) failed to draw: \(result)")
            }
            let report = try JSONDecoder().decode([String: JSONValue].self, from: Data(payload.utf8))
            let scene = await host.readSnapshot()
            let item = try XCTUnwrap(scene.objects.values.first { $0.name == ready.title })
            let path = try XCTUnwrap(scene.curveSource(for: item.id))
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full)
            let triangles = packet.triangleCount(of: item.id)
            XCTAssertEqual(report["triangles"]?.intValue, triangles)
            XCTAssertTrue((1...3_000).contains(triangles))
            XCTAssertEqual(report["points"]?.intValue, path.points.count)
            XCTAssertEqual(try XCTUnwrap(report["length"]?.doubleValue), 3, accuracy: 0.001)
            XCTAssertEqual(try path.measuredLength(), 3, accuracy: 0.001)
            let undo = try await host.undo()
            XCTAssertEqual(undo.snapshot.semanticHash(), before.semanticHash())
            let redo = try await host.redo()
            XCTAssertEqual(redo.snapshot.semanticHash(), scene.semanticHash())
            print("DRAW_COST \(ready.rawValue) input=\(points.count) length_m=3 points=\(path.points.count) triangles=\(triangles) elapsed=\(elapsed)")
        }
    }

    func testThickerRopeRestsOnTheSurface() async throws {
        let (host, tools) = try setUp()
        let result = await tools.callTool(name: "draw_piece", arguments: [
            "piece": "rope", "points": .array([at(-1, 2, 0), at(1, 2, 0)]), "values": .object(["thickness": .double(0.1)])
        ])
        XCTAssertFalse(result.isError, "\(result)")
        let scene = await host.readSnapshot()
        let rope = try XCTUnwrap(scene.objects.values.first { $0.name == "Rope" })
        XCTAssertEqual(rope.transform.translation.y, 2.09, accuracy: 0.001)
    }

    func testMistakesSayWhatToDo() async throws {
        let (host, tools) = try setUp(), before = await host.readSnapshot().revision
        let line: JSONValue = .array([at(-1, 0, 2), at(1, 0, 2)])
        for (arguments, words) in [(["piece": "roof", "points": line], "cannot be drawn"), (["piece": "chain", "points": line], "Groups:"),
                                   (["piece": "rope", "points": .array([at(0, 0, 0)])], "2 to 1000"), (["piece": "rope", "points": line, "size": .double(0)], "size"),
                                   (["piece": "rope", "points": .array([at(-1e300, 2, 0), at(1e300, 2, 0)])], "distance"),
                                   (["piece": "rope", "points": line, "values": .int(1)], "values"),
                                   (["piece": "rope", "points": line, "on": .array(["Nobody"])], "Nobody"),
                                   (["piece": "rope", "points": line, "values": .object(["length": .int(1)])], "Settings:")] as [([String: JSONValue], String)] {
            let result = await tools.callTool(name: "draw_piece", arguments: arguments)
            XCTAssertTrue(result.isError)
            XCTAssertTrue("\(result)".contains(words), "\(words): \(result)")
        }
        let after = await host.readSnapshot().revision
        XCTAssertEqual(before, after)
        for schema in MCPToolRegistry.drawnPieceSchemas { XCTAssertLessThanOrEqual(schema.description.count, 200) }
    }
}
