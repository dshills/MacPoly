import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

final class GeometryInstanceTests: XCTestCase {
    private let terrain = MeshHandle.plane(width: 10, depth: 10, segX: 8, segZ: 8)

    private func forest(_ count: Int = 32, _ density: Double = 1) -> GeometryNodeGraph {
        .makeForestPreset(seed: 421, count: count, coverage: 1, density: density)
    }

    func testSeedReplayDensityAndBoundedRealization() throws {
        let a = try GeometryNodeEvaluator.evaluate(graph: forest(), inputMesh: terrain).get()
        let b = try GeometryNodeEvaluator.evaluate(graph: forest(32, 0.5), inputMesh: terrain).get()
        let set = try XCTUnwrap(a.instanceSets.first)
        XCTAssertEqual(set.placements.count, 32)
        XCTAssertEqual(b.instanceSets.first?.placements.count, 16)
        XCTAssertEqual(Array(set.placements.prefix(16)), b.instanceSets.first?.placements)
        XCTAssertEqual(a.mesh.faceCount, terrain.faceCount)
        XCTAssertEqual(Set(set.placements.map(\.stableID)).count, 32)
        XCTAssertThrowsError(try GeometryInstanceSet.realize([set], count: 1, maxTriangles: 2))
        XCTAssertThrowsError(try GeometryInstanceSet.realize([set], start: 30, count: Int.max))
        var graph = forest()
        try graph.insertRealization(start: 4, count: 3)
        let partial = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        XCTAssertEqual(partial.mesh.faceCount, terrain.faceCount + 3 * set.prototype.faceCount)
        XCTAssertEqual(partial.realizedSources.map(\.stableID), set.placements[4..<7].map(\.stableID))
        XCTAssertEqual(partial.instanceSets.first?.placements, Array(set.placements[..<4] + set.placements[7...]))
        XCTAssertEqual(partial.realizedSources.first?.faces.lowerBound, terrain.faceCount)
    }

    func testNestedReflectedInstancesShareOnePrototype() throws {
        var graph = forest(10)
        let inner = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints })
        let source = try XCTUnwrap(graph.nodes.first { $0.kind == .distributePointsOnFaces })
        let outer = GeometryNode(name: "Grove", kind: .instanceOnPoints)
        let mirror = GeometryNode(name: "Reflection", kind: .transform, parameters: ["scale": .vec3(SIMD3(-1,1,1))])
        graph.nodes += [outer, mirror]
        let edge = try XCTUnwrap(graph.links.firstIndex(where: { $0.fromNodeID == inner.id }))
        graph.links[edge].fromNodeID = outer.id
        graph.links += [
            NodeLink(fromNodeID: inner.id, fromSocket: "Geometry", toNodeID: mirror.id, toSocket: "Geometry"),
            NodeLink(fromNodeID: mirror.id, fromSocket: "Geometry", toNodeID: outer.id, toSocket: "Instance"),
            NodeLink(fromNodeID: source.id, fromSocket: "Points", toNodeID: outer.id, toSocket: "Points")
        ]
        let a = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        XCTAssertEqual(a.instanceSets.count, 1)
        let set = try XCTUnwrap(a.instanceSets.first)
        XCTAssertEqual(set.placements.count, 100)
        XCTAssertEqual(Set(set.placements.map(\.stableID)).count, 100)
        XCTAssertTrue(set.placements.allSatisfy { simd_determinant($0.localMatrix) < 0 })
        let one = try GeometryInstanceSet.realize([set], start: 4, count: 1)
        let matrix = set.placements[4].localMatrix.placementMatrix
        for (raw, baked) in zip(set.prototype.vertices, one.mesh.vertices) {
            let expected = matrix.transformPoint(SIMD3<Double>(pgVec3d: raw.position))
            XCTAssertLessThan(simd_distance(expected, SIMD3<Double>(pgVec3d: baked.position)), 1e-8)
        }
        try graph.editNode(source.id) { $0.parameters["count"] = .int(1001) }
        XCTAssertThrowsError(try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get())
    }

    func testPacketPlacementRangesAndStableSelection() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let oid = ObjectID(), root = doc.rootCollectionID
        let data = MeshObjectData(meshID: terrain.meshID, geometryGraph: forest())
        doc.objects[oid] = SceneObject(id: oid, name: "Pines", collectionID: root, kind: .mesh(data))
        doc.objectOrder = [oid]
        doc.collections[root]?.objectIDs = [oid]
        doc.meshes[terrain.meshID] = terrain
        let evaluator = SceneEvaluator(mode: .differential)
        let packet = evaluator.evaluate(snapshot: doc, frame: 0)
        XCTAssertFalse(packet.hasBlockingErrors)
        XCTAssertEqual(packet.stats.replayDifferences, [])
        XCTAssertEqual(packet.stats.placementCount, 32)
        XCTAssertEqual(packet.meshes.count, 2)
        let batch = try XCTUnwrap(packet.instanceBatches.first)
        let last = try XCTUnwrap(batch.placements.last)
        XCTAssertEqual(packet.objectID(forPickID: last.pickID), oid)
        XCTAssertEqual(packet.placement(forPickID: last.pickID), last)
        XCTAssertNil(packet.placement(forPickID: 0))
        let selection = SelectionState(selectedObjectIDs: [oid], activeObjectID: oid, activePlacementID: last.stableID)
        let selected = evaluator.evaluate(snapshot: doc, frame: 0, selection: selection)
        let next = try XCTUnwrap(selected.instanceBatches.first)
        XCTAssertNotEqual(next.generation, batch.generation)
        XCTAssertEqual(next.placements.filter(\.isSelected).map(\.stableID), [last.stableID])
        XCTAssertEqual(selected.stats.meshEvaluations, 0)
        XCTAssertEqual(selected.stats.replayDifferences, [])
    }
}
