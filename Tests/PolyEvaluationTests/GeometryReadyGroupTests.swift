import simd
import XCTest
import PolyCore
@testable import PolyEvaluation

final class GeometryReadyGroupTests: XCTestCase {
    private func scene(_ mesh: MeshHandle) throws -> (DocumentSnapshot, ObjectID) {
        let start = DocumentSnapshot.makeDefault()
        let object = SceneObject(name: "House", collectionID: start.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        return (try DocumentReducer.apply(command: .addObject(object: object, mesh: mesh), to: start, selection: .init()).get().snapshot, object.id)
    }

    func testTheReadyGroupsAreTheSameEveryTime() throws {
        for ready in GeometryReadyGroup.allCases {
            let group = try ready.group()
            XCTAssertEqual(group, try ready.group())
            XCTAssertEqual(group.id, ready.groupID)
            XCTAssertFalse(group.inputs.isEmpty)
        }
        XCTAssertEqual(try GeometryReadyGroup.fence.group().incoming.map(\.type), [.curve])
        XCTAssertEqual(try GeometryReadyGroup.roof.group().incoming.map(\.type), [])
    }

    func testARoofIsClosedAndSitsOnItsHouse() throws {
        let box = MeshHandle.cube(size: .one), size = box.bounds.max - box.bounds.min
        var volumes: [Double] = []
        let (snapshot, house) = try scene(box)
        for (along, ends) in [(false, false), (true, false), (false, true), (true, true)] {
            let graph = try snapshot.addingGeometryGroup(GeometryReadyGroup.roof.groupID, to: house, placement: .replace,
                                                         values: ["along": .bool(along), "ends": .bool(ends), "length": .float(size.z * 2)])
            let mesh = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: box).get().mesh
            withExtendedLifetime(mesh) {
                let bounds = mesh.bounds, points = mesh.vertices.map { SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) }
                XCTAssertGreaterThan(mesh.faceCount, 4)
                XCTAssertGreaterThan(bounds.max.y, box.bounds.max.y + 0.3 * size.x)
                XCTAssertLessThan(bounds.min.x, box.bounds.min.x)
                XCTAssertGreaterThan(bounds.max.x, box.bounds.max.x)
                // Every edge has a face on both sides, and the faces look outward.
                var uses: [Set<Int>: Int] = [:], volume = 0.0
                let row = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
                for face in mesh.faces {
                    let ring = (0..<Int(face.cornerCount)).map { row[mesh.corners[Int(face.cornerStart) + $0].vertexID]! }
                    for i in ring.indices { let edge: Set<Int> = [ring[i], ring[(i + 1) % ring.count]]; uses[edge, default: 0] += 1 }
                    for i in 1..<(ring.count - 1) {
                        let a: SIMD3<Double> = points[ring[0]], b: SIMD3<Double> = points[ring[i]], c: SIMD3<Double> = points[ring[i + 1]]
                        volume += simd_dot(a, simd_cross(b, c)) / 6
                    }
                }
                XCTAssertTrue(uses.values.allSatisfy { $0 == 2 }, "along \(along)")
                // The walls add half a box under the ridge.
                volumes.append(volume)
                XCTAssertGreaterThan(volume, 0, "along \(along)")
            }
        }
        let wall = size.x * size.z * 2 * size.x * 0.45 / 2
        XCTAssertEqual(volumes[2] - volumes[0], wall, accuracy: 0.001)
        XCTAssertEqual(volumes[3] - volumes[1], wall, accuracy: 0.001)
        // By default the house stays, with the roof on top.
        let both = try GeometryNodeEvaluator.evaluate(graph: try snapshot.addingGeometryGroup(GeometryReadyGroup.roof.groupID, to: house), inputMesh: box).get().mesh
        XCTAssertEqual(both.bounds.min.y, box.bounds.min.y, accuracy: 1e-9)
        XCTAssertGreaterThan(both.faceCount, box.faceCount)
    }

    func testAFenceShowsAtOnceWithoutACurve() throws {
        let box = MeshHandle.cube(size: .one), (snapshot, house) = try scene(box)
        let graph = try snapshot.addingGeometryGroup(GeometryReadyGroup.fence.groupID, to: house, placement: .replace)
        let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: box).get()
        XCTAssertGreaterThan(result.mesh.faceCount + result.instanceSets.reduce(0) { $0 + $1.placements.count }, 10)
        XCTAssertThrowsError(try snapshot.addingGeometryGroup(GeometryReadyGroup.fence.groupID, to: house, placement: .through))
    }
}
