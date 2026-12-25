import Foundation
import PolyCore
import PolyEvaluation
import PolyGeometry
@testable import PolyExchange
import XCTest
import simd

/// A doorway of one mesh: its front and back are single faces with eight corners around the opening.
final class HollowCollisionTests: XCTestCase {
    private func doorway() throws -> (doc: DocumentSnapshot, id: ObjectID) {
        let outline: [SIMD2<Double>] = [[-1.5, 0], [-0.5, 0], [-0.5, 2], [0.5, 2], [0.5, 0], [1.5, 0], [1.5, 3], [-1.5, 3]]
        let n = outline.count
        var corners = [UInt32](), counts = [UInt32(n), UInt32(n)]
        corners += (0..<n).map(UInt32.init) + (0..<n).reversed().map { UInt32(n + $0) }
        for i in 0..<n {
            let j = (i + 1) % n
            counts.append(4)
            corners += [n + i, n + j, j, i].map(UInt32.init)
        }
        let mesh = try MeshHandle.buildFromRaw(positions: outline.map { [$0.x, $0.y, 0.2] } + outline.map { [$0.x, $0.y, -0.2] },
                                               faceCornerCounts: counts, faceVertexIndices: corners).get().mesh
        var doc = GameAssetFixtures.empty("Ruin")
        let id = GameAssetFixtures.add(mesh, name: "Doorway", to: &doc, transform: Transform(translation: [4, 0, 0]))
        return (doc, id)
    }

    private func inside(_ shapes: [CollisionShape], _ p: SIMD3<Double>) throws -> Bool {
        try shapes.contains { shape in
            guard case .fittedHull(let corners) = shape.geometry else { return false }
            let hull = try ConvexHull(of: corners)
            return hull.triangles.allSatisfy { t in
                let a = hull.points[t.x]
                return simd_dot(simd_cross(hull.points[t.y] - a, hull.points[t.z] - a), p - a) <= 1e-9
            }
        }
    }

    func testTheWayThroughStaysFreeInEveryExport() throws {
        var (doc, id) = try doorway()
        let made = try GameAssetRealization.hollowCollision(of: id, in: doc)
        XCTAssertEqual(made.shapes.count, 3)
        XCTAssertEqual(made.blocked, 0, accuracy: 0.01)
        XCTAssertFalse(try inside(made.shapes, [0, 1, 0]))
        for wall in [[-1, 1, 0], [1, 1, 0], [0, 2.5, 0]] as [SIMD3<Double>] { XCTAssertTrue(try inside(made.shapes, wall)) }

        let spec = GameAssetSpec(collisions: made.shapes)
        doc = try DocumentReducer.apply(command: .setGameAsset(objectID: id, spec: spec), to: doc, selection: SelectionState()).get().snapshot
        for (engine, names) in [(GameAssetConvention.unreal, (0..<3).map { "UCX_Doorway_0\($0)" }), (.godot, (0..<3).map { "Doorway_0\($0)-convcolonly" }),
                                (.unity, (0..<3).map { "Doorway_Collider_0\($0)" })] {
            let result = FBXExporter(doc, options: .init(convention: engine))
            XCTAssertFalse(result.report.isBlocked, "\(result.report.errors)")
            XCTAssertEqual(Set(result.scene.nodes.map(\.name)), Set(names + ["Doorway"]))
            XCTAssertFalse(result.report.warnings.contains { $0.message.contains("hollows will be filled") })
            // No corner of a hull lies in the opening or outside the wall.
            for geometry in result.scene.geometries {
                for p in geometry.points { XCTAssertFalse(abs(p.x) < 0.499 && p.y < 1.999, "\(engine) \(p)") }
            }
        }
        let (data, report) = try GLBExporter.exportGLB(snapshot: doc)
        XCTAssertTrue(report.losses.isEmpty, "\(report.losses)")
        let length = data.subdata(in: 12..<16).withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self)) }
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data.subdata(in: 20..<20 + length)) as? [String: Any])
        let shapes = try XCTUnwrap(((root["extensions"] as? [String: Any])?["OMI_physics_shape"] as? [String: Any])?["shapes"] as? [[String: Any]])
        XCTAssertEqual(shapes.map { $0["type"] as? String }, ["convex", "convex", "convex"])
    }

    func testModifiersCountAndDenseMeshesStayQuick() throws {
        var (doc, id) = try doorway()
        guard var data = doc.objects[id]?.kind.meshData else { return XCTFail("No mesh") }
        data.modifiers = [.init(kind: .array(count: 2, offset: [4, 0, 0], rotationDegrees: .zero, scale: .one))]
        doc.objects[id]?.kind = .mesh(data)
        let pair = try GameAssetRealization.hollowCollision(of: id, in: doc)
        XCTAssertEqual(pair.shapes.count, 6)
        XCTAssertFalse(try inside(pair.shapes, [4, 1, 0]))
        XCTAssertTrue(try inside(pair.shapes, [5, 1, 0]))

        let ball = GameAssetFixtures.add(.uvSphere(radius: 1, segments: 256, rings: 128), name: "Ball", to: &doc)
        let start = Date(), solid = try GameAssetRealization.hollowCollision(of: ball, in: doc)
        XCTAssertLessThan(Date().timeIntervalSince(start), 30)
        XCTAssertEqual(solid.shapes.count, 1, "a ball has no hollows")
        XCTAssertThrowsError(try GameAssetRealization.hollowCollision(of: ball, in: doc, limit: 65))
        XCTAssertThrowsError(try GameAssetRealization.hollowCollision(of: ObjectID(), in: doc))
    }
}
