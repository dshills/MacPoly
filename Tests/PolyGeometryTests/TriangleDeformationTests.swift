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

    func testPositionEditSharesOnlyReadOnlyRecords() throws {
        let normals = Array(repeating: PGVec3f(x: 0, y: 0, z: 1), count: 4)
        var source: PGMeshRef?
        XCTAssertEqual(pg_mesh_build_from_raw(nil, square, 4, [4], 1, [0, 1, 2, 3], 4,
                                               nil, normals, nil, false, &source, nil), PG_OK)
        let original = try XCTUnwrap(source)
        defer { pg_mesh_release(original) }
        var positions = square
        positions[0].x = 0.25
        var moved: PGMeshRef?
        XCTAssertEqual(pg_mesh_deform_positions(original, positions, 4, &moved), PG_OK)
        let pose = try XCTUnwrap(moved)
        defer { pg_mesh_release(pose) }
        XCTAssertEqual(pg_mesh_edges(original), pg_mesh_edges(pose))
        XCTAssertEqual(pg_mesh_corners(original), pg_mesh_corners(pose))
        XCTAssertNotEqual(pg_mesh_vertices(original), pg_mesh_vertices(pose))
        XCTAssertEqual(pg_mesh_vertices(original)[0].position.x, 0)
        XCTAssertEqual(pg_mesh_vertices(pose)[0].position.x, 0.25)

        let copy = try XCTUnwrap(pg_mesh_clone(pose))
        defer { pg_mesh_release(copy) }
        XCTAssertNotEqual(pg_mesh_edges(pose), pg_mesh_edges(copy))
        XCTAssertNotEqual(pg_mesh_corners(pose), pg_mesh_corners(copy))

        var edited: PGMeshRef?
        let turned = Array(repeating: PGVec3f(x: 1, y: 0, z: 0), count: 4)
        XCTAssertEqual(pg_mesh_replace_positions_and_normals(pose, positions, 4, turned, 4, &edited, nil), PG_OK)
        let shaded = try XCTUnwrap(edited)
        defer { pg_mesh_release(shaded) }
        XCTAssertEqual(pg_mesh_corners(shaded)[0].splitNormal.x, 1)
        XCTAssertEqual(pg_mesh_corners(pose)[0].splitNormal.z, 1)
        XCTAssertEqual(pg_mesh_corners(original)[0].splitNormal.z, 1)
    }

    func testLocalizedAndDensePosesStillRejectBrokenGeometry() throws {
        let original = try mesh(quad: true)
        defer { pg_mesh_release(original) }
        var edge = square, crossing = square, nonfinite = square
        edge[0] = edge[1]
        crossing.swapAt(1, 2)
        nonfinite[2].x = .nan
        for positions in [edge, crossing, nonfinite] {
            var output: PGMeshRef?
            XCTAssertEqual(pg_mesh_deform_positions(original, positions, positions.count, &output), PG_ERR_DEGENERATE_GEOMETRY)
            XCTAssertNil(output)
        }

        // The tiny edge is untouched. Moving a distant point increases the
        // tolerance, so the previous validation no longer proves that edge.
        var tiny = square
        tiny[1].x = 1e-5
        var raw: PGMeshRef?
        XCTAssertEqual(pg_mesh_replace_positions(original, tiny, 4, &raw, nil), PG_OK)
        let base = try XCTUnwrap(raw)
        defer { pg_mesh_release(base) }
        tiny[3].y = 1e6
        var output: PGMeshRef?
        XCTAssertEqual(pg_mesh_deform_positions(base, tiny, 4, &output), PG_ERR_DEGENERATE_GEOMETRY)
        XCTAssertNil(output)

        let plane = try XCTUnwrap(pg_mesh_create_plane(nil, 4, 4, 16, 16))
        defer { pg_mesh_release(plane) }
        var points = UnsafeBufferPointer(start: pg_mesh_vertices(plane), count: pg_mesh_vertex_count(plane)).map {
            PGVec3d(x: $0.position.x + 2, y: $0.position.y, z: $0.position.z)
        }
        points[points.count - 1].y = .nan
        XCTAssertEqual(pg_mesh_deform_positions(plane, points, points.count, &output), PG_ERR_DEGENERATE_GEOMETRY)
        XCTAssertNil(output)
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
