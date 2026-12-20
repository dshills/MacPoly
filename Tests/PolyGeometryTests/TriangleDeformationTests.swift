import PolyGeometry
import XCTest

final class TriangleDeformationTests: XCTestCase {
    private let square = [PGVec3d(x: 0, y: 0, z: 0), PGVec3d(x: 1, y: 0, z: 0),
                          PGVec3d(x: 1, y: 1, z: 0), PGVec3d(x: 0, y: 1, z: 0)]

    private func mesh(quad: Bool = false) throws -> PGMeshRef {
        let sizes: [UInt32] = quad ? [4] : [3, 3]
        let indices: [UInt32] = quad ? [0, 1, 2, 3] : [0, 1, 2, 0, 2, 3]
        var raw: PGMeshRef?
        XCTAssertEqual(pg_mesh_build_from_raw(nil, square, square.count, sizes, sizes.count,
            indices, indices.count, nil, nil, nil, false, &raw, nil), PG_OK)
        return try XCTUnwrap(raw)
    }

    func testDeformationChainKeepsTopologyAndUpdatesBounds() throws {
        let original = try mesh()
        defer { pg_mesh_release(original) }
        var latest = original
        defer { if latest != original { pg_mesh_release(latest) } }
        for frame in 1...12 {
            let positions = square.map { PGVec3d(x: -$0.x, y: $0.y, z: $0.x * Double(frame)) }
            var next: PGMeshRef?
            var diagnostics = PGDiagnosticList()
            XCTAssertEqual(pg_mesh_replace_positions(latest, positions, positions.count, &next, &diagnostics), PG_OK)
            XCTAssertEqual(diagnostics.count, 0)
            pg_diagnostic_list_free(&diagnostics)
            let result = try XCTUnwrap(next)
            if latest != original { pg_mesh_release(latest) }
            latest = result
            XCTAssertEqual(pg_mesh_bounds(latest).max.z, Double(frame))
            XCTAssertEqual(pg_mesh_bounds(latest).min.x, -1)
            for i in 0..<6 {
                XCTAssertEqual(pg_mesh_corners(latest)[i].vertexID, pg_mesh_corners(original)[i].vertexID)
                XCTAssertEqual(pg_mesh_corners(latest)[i].edgeID, pg_mesh_corners(original)[i].edgeID)
                XCTAssertEqual(pg_mesh_corners(latest)[i].id, pg_mesh_corners(original)[i].id)
            }
        }
        XCTAssertEqual(pg_mesh_validate(latest, nil), PG_OK)
        XCTAssertEqual(pg_mesh_bounds(original).max.z, 0)
    }

    func testRejectedDeformationsReportSameElementsAsFullValidation() throws {
        for quad in [false, true] {
            let source = try mesh(quad: quad)
            defer { pg_mesh_release(source) }
            // A raw clone has no certificate and always takes the full validator.
            let reference = try XCTUnwrap(pg_mesh_clone(source))
            defer { pg_mesh_release(reference) }
            var collapsed = square, collinear = square, nan = square, shortEdge = square
            collapsed[1] = collapsed[0]
            collinear[1] = PGVec3d(x: 0.5, y: 0.5, z: 0)
            nan[3].z = .nan
            shortEdge[1].x = 1e-5
            shortEdge[2].y = 1e6
            var crossed = square
            crossed.swapAt(1, 2)
            let rejected = quad ? [crossed] : [collapsed, collinear, nan, shortEdge]
            for positions in rejected {
                var actual: PGMeshRef?, expected: PGMeshRef?
                var a = PGDiagnosticList(), b = PGDiagnosticList()
                defer { pg_diagnostic_list_free(&a); pg_diagnostic_list_free(&b) }
                let status = pg_mesh_replace_positions(source, positions, positions.count, &actual, &a)
                XCTAssertNotEqual(status, PG_OK)
                XCTAssertEqual(status, pg_mesh_replace_positions(reference, positions, positions.count, &expected, &b))
                XCTAssertNil(actual)
                XCTAssertNil(expected)
                XCTAssertGreaterThan(a.count, 0)
                XCTAssertEqual(a.count, b.count)
                for i in 0..<min(a.count, b.count) {
                    XCTAssertEqual(a.items[i].code, b.items[i].code)
                    XCTAssertEqual(a.items[i].domain, b.items[i].domain)
                    XCTAssertEqual(a.items[i].elementID, b.items[i].elementID)
                    XCTAssertEqual(a.items[i].value, b.items[i].value)
                    XCTAssertEqual(a.items[i].limit, b.items[i].limit)
                }
            }
        }
    }
}
