import Foundation
import PolyGeometry
@testable import PolyCore
import XCTest
import simd

final class GameAssetTests: XCTestCase {
    private func scene() -> (doc: DocumentSnapshot, prop: ObjectID, low: ObjectID) {
        var doc = DocumentSnapshot.makeEmpty(name: "Asset")
        var ids = [ObjectID]()
        for (name, size) in [("Prop", 2.0), ("Low", 1.0)] {
            let mesh = MeshHandle.cube(size: .init(repeating: size))
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            doc.meshes[mesh.meshID] = mesh
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            ids.append(object.id)
        }
        doc.collections[doc.rootCollectionID]?.objectIDs = ids
        return (doc, ids[0], ids[1])
    }

    private func apply(_ command: DocumentCommand, _ doc: DocumentSnapshot) throws -> TransactionOutcome {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get()
    }

    func testCommandValidatesAndHashChangesOnlyWithASpec() throws {
        let (doc, prop, low) = scene()
        let original = doc.semanticHash()
        let spec = GameAssetSpec(levels: [.init(source: .reduced(ratio: 0.5), screenCoverage: 0.5),
                                          .init(source: .authored(low), screenCoverage: 0.2)], cullCoverage: 0.01,
                                 collisions: [.init(geometry: .box(size: [2, 2, 2]))])
        let next = try apply(.setGameAsset(objectID: prop, spec: spec), doc).snapshot
        XCTAssertEqual(next.objects[prop]?.gameAsset, spec)
        XCTAssertNotEqual(next.semanticHash(), original)
        XCTAssertEqual(try apply(.setGameAsset(objectID: prop, spec: .init()), next).snapshot.semanticHash(), original)

        let bad: [GameAssetSpec] = [
            .init(levels: [.init(source: .authored(prop), screenCoverage: 0.5)]),
            .init(levels: [.init(source: .authored(ObjectID()), screenCoverage: 0.5)]),
            .init(levels: [.init(source: .reduced(ratio: 1.5), screenCoverage: 0.5)]),
            .init(levels: [.init(source: .reduced(ratio: 0.5), screenCoverage: 0.2), .init(source: .reduced(ratio: 0.2), screenCoverage: 0.3)]),
            .init(levels: [.init(source: .authored(low), screenCoverage: 0.5), .init(source: .authored(low), screenCoverage: 0.2)]),
            .init(levels: [.init(source: .reduced(ratio: 0.5), screenCoverage: 0.1)], cullCoverage: 0.2),
            .init(cullCoverage: 0.1, collisions: [.init(geometry: .sphere(radius: 1))]),
            .init(collisions: [.init(geometry: .capsule(radius: 1, height: 1))]),
            .init(collisions: [.init(geometry: .sphere(radius: -1))]),
            .init(collisions: [.init(geometry: .convexHull(), transform: .init(translation: [1, 0, 0]))])
        ]
        for spec in bad { XCTAssertThrowsError(try apply(.setGameAsset(objectID: prop, spec: spec), doc)) }
        XCTAssertThrowsError(try apply(.setGameAsset(objectID: low, spec: .init(levels: [.init(source: .authored(prop), screenCoverage: 0.5)])), next),
                             "A source cannot be an asset itself.")
    }

    func testDeleteAndDuplicateFollowSources() throws {
        let (doc, prop, low) = scene()
        let spec = GameAssetSpec(levels: [.init(source: .authored(low), screenCoverage: 0.5)], cullCoverage: 0.1,
                                 collisions: [.init(geometry: .convexHull(source: low)), .init(geometry: .sphere(radius: 1))])
        let next = try apply(.setGameAsset(objectID: prop, spec: spec), doc).snapshot
        let pair = try apply(.duplicateObjects(objectIDs: [prop, low], linked: true, offset: .zero), next)
        let copies = pair.snapshot.objectOrder.filter { ![prop, low].contains($0) }
        let copied = try XCTUnwrap(copies.first { pair.snapshot.objects[$0]?.gameAsset != nil })
        let other = try XCTUnwrap(copies.first { $0 != copied })
        XCTAssertEqual(pair.snapshot.objects[copied]?.gameAsset?.sourceObjectIDs, [other, other])

        let deleted = try apply(.deleteObjects(objectIDs: [low], keepChildren: false), next)
        XCTAssertEqual(deleted.snapshot.objects[prop]?.gameAsset?.collisions.map(\.geometry), [.sphere(radius: 1)])
        XCTAssertEqual(deleted.snapshot.objects[prop]?.gameAsset?.levels, [])
        XCTAssertEqual(deleted.snapshot.objects[prop]?.gameAsset?.cullCoverage, 0)
        XCTAssertTrue(deleted.inversePatch.affectedObjectIDs.contains(prop))
    }

    func testFittedPrimitivesEncloseTheirPoints() throws {
        var generator = SystemRandomNumberGenerator()
        for stretch in [SIMD3<Double>(1, 3, 1), [4, 1, 1], [1, 1, 5], [1, 0, 1]] {
            let points = (0..<200).map { _ in
                SIMD3<Double>.random(in: -1...1, using: &generator) * stretch + [7, -2, 3]
            }
            for kind in [CollisionShape.Fit.box, .sphere, .capsule] {
                let shape = try CollisionShape.fitting(kind, to: points)
                try shape.validate()
                let inverse = shape.transform.matrix.inverse
                for p in points {
                    let h = inverse * SIMD4(p, 1), q = SIMD3(h.x, h.y, h.z)
                    switch shape.geometry {
                    case .box(let size): XCTAssertLessThanOrEqual(simd_reduce_max(simd_abs(q) - size / 2), 1e-9)
                    case .sphere(let radius): XCTAssertLessThanOrEqual(simd_length(q), radius + 1e-9)
                    case .capsule(let radius, let height):
                        let y = min(max(q.y, radius - height / 2), height / 2 - radius)
                        XCTAssertLessThanOrEqual(simd_distance(q, [0, y, 0]), radius + 1e-9)
                    default: XCTFail("Unexpected shape")
                    }
                }
                let mesh = try shape.polygons { throw PolyCoreError.invalidOperation("Primitives need no source.") }
                let points = withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }
                XCTAssertGreaterThan(try ConvexHull(of: points).volume, 0)
                XCTAssertGreaterThan(signedVolume(mesh), 0, "\(kind) must face outward")
            }
        }
    }

    private func signedVolume(_ mesh: MeshHandle) -> Double {
        let position = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3(pgVec3d: $0.position)) })
        var total = 0.0
        for face in mesh.faces {
            let ring = (0..<Int(face.cornerCount)).compactMap { position[mesh.corners[Int(face.cornerStart) + $0].vertexID] }
            for i in 1..<(ring.count - 1) { total += simd_dot(ring[0], simd_cross(ring[i], ring[i + 1])) / 6 }
        }
        return total
    }

    func testConvexHull() throws {
        var cloud = [SIMD3<Double>]()
        for x in 0...4 { for y in 0...4 { for z in 0...4 { cloud.append([Double(x), Double(y), Double(z)]) } } }
        let cube = try ConvexHull(of: cloud)
        XCTAssertEqual(cube.volume, 64, accuracy: 1e-9)
        XCTAssertEqual(cube.points.count, 8, "Coplanar and interior points are not hull corners.")
        XCTAssertEqual(cube.triangles.count, 12)

        let ball = (0..<4000).map { i -> SIMD3<Double> in
            let y = 1 - 2 * (Double(i) + 0.5) / 4000, a = Double(i) * 2.399963
            let r = (1 - y * y).squareRoot()
            return [r * cos(a), y, r * sin(a)]
        }
        let hull = try ConvexHull(of: ball)
        XCTAssertEqual(hull.points.count, 64)
        XCTAssertGreaterThan(hull.volume, 0.8 * 4 / 3 * .pi)
        // Euler characteristic of a closed triangulated sphere.
        XCTAssertEqual(hull.triangles.count, 2 * hull.points.count - 4)
        XCTAssertThrowsError(try ConvexHull(of: [[0, 0, 0], [1, 0, 0], [0, 1, 0], [1, 1, 0]]))
        XCTAssertThrowsError(try ConvexHull(of: Array(repeating: [1, 1, 1], count: 9)))
    }
}
