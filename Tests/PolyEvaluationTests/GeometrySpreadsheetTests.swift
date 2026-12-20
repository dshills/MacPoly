import XCTest
import PolyCore
import PolyEvaluation

final class GeometrySpreadsheetTests: XCTestCase {
    func testQ13SeededForestReplayAndInspectionAcrossDomains() throws {
        let terrain = MeshHandle.plane(width: 6, depth: 6, segX: 8, segZ: 8)
        let graph = GeometryNodeGraph.makeForestPreset(count: 32)
        let distribution = try XCTUnwrap(graph.nodes.first { $0.kind == .distributePointsOnFaces })
        let first = try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: distribution.id,
                                                    domain: .instance, limit: 8)
        XCTAssertEqual(first.rows.count, 8)
        XCTAssertEqual(first.total, 32)
        XCTAssertEqual(first.rows.map(\.id), first.rows.map(\.id).sorted())
        let same = GeometryNodeGraph.makeForestPreset(count: 32)
        let replay = try GeometrySpreadsheet.inspect(graph: same, input: terrain, nodeID: distribution.id,
                                                     domain: .instance, limit: 8)
        XCTAssertEqual(first.rows, replay.rows)
        let picked = try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: distribution.id,
                                                     domain: .instance, stableID: first.rows[5].id)
        XCTAssertEqual(picked.rows, [first.rows[5]])
        let page = try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: distribution.id,
                                                   domain: .instance, offset: 8, limit: 8)
        XCTAssertTrue(Set(first.rows.map(\.id)).isDisjoint(with: page.rows.map(\.id)))
        for domain in GeometryFieldDomain.allCases {
            let sheet = try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: distribution.id, domain: domain)
            XCTAssertFalse(sheet.rows.isEmpty)
            XCTAssertFalse(sheet.columns.isEmpty)
        }
        XCTAssertThrowsError(try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: distribution.id,
                                                            domain: .instance, limit: 257))
        var colored = graph
        let trees = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints })
        try colored.editNode(trees.id) { $0.fields = .scatter(seed: 457, coverage: 1) }
        let points = try GeometrySpreadsheet.inspect(graph: colored, input: terrain, nodeID: trees.id, domain: .point)
        XCTAssertEqual(points.total, 32)
        XCTAssertNotNil(points.rows.first?.values["field.color"]?.colorValue)
        XCTAssertNotNil(points.rows.first?.values["field.sample"]?.floatValue)
    }

    func testQ13GroupSocketRenamePreservesLinksAndCheckpointReplay() throws {
        let terrain = MeshHandle.plane(width: 6, depth: 6, segX: 8, segZ: 8)
        var graph = GeometryNodeGraph.makeForestPreset(count: 16)
        let id = try XCTUnwrap(graph.nodes.first { $0.kind == .distributePointsOnFaces }?.id)
        var growth = GeometryFieldProgram.growingForest()
        let originalLinks = growth.nodes.map(\.inputs)
        try growth.editSocket(id: "rate", group: "growth", label: "Step increase", value: .float(0.02))
        XCTAssertEqual(growth.nodes.map(\.inputs), originalLinks)
        XCTAssertThrowsError(try growth.editSocket(id: "rate", group: "growth", value: .bool(true)))
        try graph.editNode(id) { $0.fields = growth }
        let first = try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: id, domain: .face, frame: 2)
        let checkpoint = try XCTUnwrap(first.checkpoint)
        let reopened = try JSONDecoder().decode(GeometryNodeGraph.self, from: graph.canonicalData())
        let replay = try GeometrySpreadsheet.inspect(graph: reopened, input: terrain, nodeID: id, domain: .face,
                                                     frame: 7, resume: checkpoint)
        let full = try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: id, domain: .face, frame: 7)
        XCTAssertEqual(replay.rows, full.rows)
        XCTAssertEqual(try XCTUnwrap(full.rows.first?.values["density"]?.floatValue), 1.18, accuracy: 1e-10)
        XCTAssertEqual(full.rows.first?.values["paint"]?.floatValue, 0)
        try growth.editSocket(id: "density", value: .float(0.5))
        try graph.editNode(id) { $0.fields = growth }
        XCTAssertThrowsError(try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: id,
                                                             domain: .face, frame: 7, resume: checkpoint))
        let before = graph
        growth.nodes.append(.init("bad", .add, inputs: ["a": "bad", "b": "rate"]))
        XCTAssertThrowsError(try graph.editNode(id) { $0.fields = growth })
        XCTAssertEqual(graph, before)
    }

    func testQ14InstanceSelectionIdentityMuteAndPartialRealization() throws {
        let host = ObjectID(), other = ObjectID()
        var selection = SelectionState(selectedObjectIDs: [host], activeObjectID: host, activePlacementID: UInt64.max)
        XCTAssertEqual(try JSONDecoder().decode(SelectionState.self, from: JSONEncoder().encode(selection)), selection)
        selection.selectedObjectIDs.append(other)
        XCTAssertNil(selection.activePlacementID)
        selection.activePlacementID = 49
        selection.activeObjectID = other
        XCTAssertNil(selection.activePlacementID)
        selection.activePlacementID = 7
        selection.selectSingleObject(other)
        XCTAssertNil(selection.activePlacementID)
        let terrain = MeshHandle.plane(width: 6, depth: 6, segX: 8, segZ: 8)
        var graph = GeometryNodeGraph.makeForestPreset(count: 16)
        XCTAssertThrowsError(try graph.insertRealization(start: -1))
        try graph.insertRealization(start: 2, count: 3)
        let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        XCTAssertGreaterThan(result.mesh.faceCount, terrain.faceCount)
        XCTAssertEqual(result.instanceSets.reduce(0) { $0 + $1.placements.count }, 13)
        let id = try XCTUnwrap(graph.nodes.first(where: { $0.kind == .realizeInstances })?.id)
        var zero = graph
        try zero.editNode(id) { $0.parameters["count"] = .int(0) }
        let shared = try GeometryNodeEvaluator.evaluate(graph: zero, inputMesh: terrain).get()
        XCTAssertEqual(shared.instanceSets.reduce(0) { $0 + $1.placements.count }, 16)
        XCTAssertEqual(shared.mesh.faceCount, terrain.faceCount)
        try graph.editNode(id) { $0.muted = true }
        let muted = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        XCTAssertEqual(muted.instanceSets.reduce(0) { $0 + $1.placements.count }, 16)
        XCTAssertEqual(muted.mesh.faceCount, terrain.faceCount)
        let half = GeometryNodeGraph.makeForestPreset(count: 16, density: 0.5)
        let sparse = try GeometryNodeEvaluator.evaluate(graph: half, inputMesh: terrain).get()
        XCTAssertEqual(sparse.instanceSets.reduce(0) { $0 + $1.placements.count }, 8)
    }
}
