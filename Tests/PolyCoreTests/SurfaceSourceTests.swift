@testable import PolyCore
import simd
import XCTest

final class SurfaceSourceTests: XCTestCase {
    private func largestGap(_ a: SurfaceSource, _ b: SurfaceSource) -> Double {
        // Row insertion keeps the values, so the same place has the same value on both.
        var gap = 0.0
        for i in 0...20 { for j in 0...20 {
            let s = a.u.start + (a.u.end - a.u.start) * Double(i) / 20, t = a.v.start + (a.v.end - a.v.start) * Double(j) / 20
            gap = max(gap, simd_distance(a.position(u: s, v: t), b.position(u: s, v: t)))
        } }
        return gap
    }

    /// Closes without a seam in both directions.
    private var seamless: SurfaceSource {
        let points = (0..<6).flatMap { j in (0..<7).map { i -> SurfacePoint in
            let a = Double(i) / 7 * 2 * .pi, b = Double(j) / 6 * 2 * .pi, r = 2 + cos(b) * 0.6
            return SurfacePoint([sin(a) * r, sin(b) * 0.6, cos(a) * r], weight: 1 + Double((i + j) % 3) * 0.2)
        } }
        return SurfaceSource(u: .init(count: 7, degree: 3, wrap: 3), v: .init(count: 6, degree: 2, wrap: 2), points: points, detail: 5)
    }

    func testStartingShapesAreExactClosedAndFaceOutward() throws {
        let ball = try SurfaceSource(.sphere).generateMesh()
        for vertex in ball.vertices { XCTAssertEqual(simd_length(SIMD3(pgVec3d: vertex.position)), 1, accuracy: 1e-12) }
        XCTAssertEqual(ball.vertexCount - ball.edgeCount + ball.faceCount, 2)
        XCTAssertEqual(ball.surfaceVolume, 4.0 / 3 * .pi, accuracy: 0.08)
        for closed in [try SurfaceSource(.torus).generateMesh(), try seamless.generateMesh()] {
            XCTAssertEqual(closed.vertexCount - closed.edgeCount + closed.faceCount, 0)
            XCTAssertGreaterThan(closed.surfaceVolume, 1)
            XCTAssertTrue(closed.validate().isValid)
        }
        let barrel = try SurfaceSource(.cylinder).generateMesh(), patch = try SurfaceSource(.patch).generateMesh()
        XCTAssertEqual(barrel.vertexCount - barrel.edgeCount + barrel.faceCount, 0)
        XCTAssertGreaterThan(barrel.surfaceVolume, 1)
        XCTAssertTrue(patch.faces.allSatisfy { patch.faceNormal(faceID: $0.id).y > 0 })
        XCTAssertTrue(patch.faces.allSatisfy { $0.flags & 1 == 1 })
        var turned = SurfaceSource(.patch)
        turned.flipped = true
        let below = try turned.generateMesh()
        XCTAssertTrue(below.faces.allSatisfy { below.faceNormal(faceID: $0.id).y < 0 })
        XCTAssertGreaterThan(try SurfaceSource(.sphere).transformed(by: simd_double4x4(diagonal: [-1, 1, 1, 1])).generateMesh().surfaceVolume, 4)
    }

    func testAddingRowsKeepsTheShape() throws {
        var uneven = SurfaceSource(.patch)
        for (k, i) in uneven.points.indices.enumerated() { uneven.points[i].weight = 1 + Double(k % 4) * 0.3 }
        for start in SurfaceSource.Start.allCases.map(SurfaceSource.init(_:)) + [uneven, seamless] {
            for axis in SurfaceDirection.allCases { for row in 0..<start[axis].count {
                var now = start
                for _ in 0..<3 {
                    let count = now[axis].count, added = try now.insertingRow(after: row, along: axis)
                    now = added.surface
                    XCTAssertEqual(now[axis].count, count + 1)
                    XCTAssertTrue((0...count).contains(added.row))
                }
                XCTAssertEqual(now[axis].wrap, start[axis].wrap)
                XCTAssertEqual(now[axis].start, start[axis].start, accuracy: 1e-12)
                XCTAssertLessThan(largestGap(start, now), 1e-9, "\(axis) \(row)")
            } }
        }
    }

    func testRowsCanBeRemovedAndSmoothnessChanged() throws {
        for start in SurfaceSource.Start.allCases.map(SurfaceSource.init(_:)) + [seamless] {
            for axis in SurfaceDirection.allCases {
                let more = try start.insertingRow(after: 1, along: axis).surface
                for row in 0..<more[axis].count {
                    let fewer = try more.removingRow(row, along: axis)
                    XCTAssertEqual(fewer[axis].count, start[axis].count)
                    XCTAssertTrue(try fewer.generateMesh().validate().isValid)
                }
                for degree in 1...3 { XCTAssertTrue(try start.smoothness(degree, along: axis).generateMesh().validate().isValid) }
            }
        }
        XCTAssertThrowsError(try SurfaceSource(.patch).removingRow(0, along: .u)) { XCTAssertTrue($0.localizedDescription.contains("smoothness")) }
        XCTAssertThrowsError(try SurfaceSource(.patch).smoothness(4, along: .v))
    }

    func testBadSurfacesAreRefused() {
        var cases = [SurfaceSource]()
        func bad(_ change: (inout SurfaceSource) -> Void) { var s = SurfaceSource(.patch); change(&s); cases.append(s) }
        bad { $0.points.removeLast() }
        bad { $0.points[0].weight = 0 }
        bad { $0.points[0].position.x = .nan }
        bad { $0.u.knots.removeLast() }
        bad { $0.u.knots[2] = 9 }
        bad { $0.v.degree = 0 }
        bad { $0.v.wrap = 7 }
        bad { $0.detail = 0 }
        bad { for i in $0.points.indices { $0.points[i].position = .zero } }
        for surface in cases { XCTAssertThrowsError(try surface.generateMesh()) }
    }

    func testASurfaceIsStoredEditedAndConverted() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let object = SceneObject(name: "Hood", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: MeshID())))
        func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: SelectionState()).get().snapshot }
        try run(.addGeometry(object: object, source: .surface(.init(.patch))))
        let id = object.kind.meshData!.meshID
        XCTAssertEqual(try JSONDecoder().decode(GeometrySource.self, from: scene.geometrySources[id]!.encoded()), scene.geometrySources[id])
        var changed = SurfaceSource(.patch)
        changed.points[5].position.y = 3
        try run(.reviseGeometry(objectID: object.id, source: .surface(changed)))
        XCTAssertGreaterThan(scene.meshes[id]!.bounds.max.y, 0.6)
        try run(.convertGeometry(objectID: object.id, duplicate: false))
        XCTAssertTrue(scene.geometrySources.isEmpty)
        XCTAssertGreaterThan(scene.meshes[scene.objects[object.id]!.kind.meshData!.meshID]!.faceCount, 0)
    }
}
