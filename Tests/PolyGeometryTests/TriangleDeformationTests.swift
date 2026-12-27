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

    func testDenseFoldsMatchSparsePoseInFaceOrder() throws {
        // Cross the parallel face threshold, with one fold in the first and last slices.
        let source = try XCTUnwrap(pg_mesh_create_plane(nil, 96, 96, 96, 96))
        defer { pg_mesh_release(source) }
        XCTAssertEqual(pg_mesh_validate(source, nil), PG_OK)
        var points = UnsafeBufferPointer(start: pg_mesh_vertices(source), count: pg_mesh_vertex_count(source)).map {
            PGVec3d(x: $0.position.x, y: 1, z: $0.position.z)
        }
        var raw: PGMeshRef?
        XCTAssertEqual(pg_mesh_deform_positions(source, points, points.count, &raw), PG_OK)
        let translated = try XCTUnwrap(raw)
        defer { pg_mesh_release(translated) }
        points[0].z += 1.2
        points[points.count - 1].z -= 1.2
        XCTAssertEqual(pg_mesh_deform_positions(source, points, points.count, &raw), PG_ERR_DEGENERATE_GEOMETRY)
        XCTAssertNil(raw)

        func pose(_ base: PGMeshRef) throws -> [UInt8] {
            var output: PGMeshRef?, split: PGMeshRef?
            XCTAssertEqual(pg_mesh_deform_positions_keeping_folds(base, points, points.count, &output), PG_OK)
            let folded = try XCTUnwrap(output)
            defer { pg_mesh_release(folded) }
            XCTAssertTrue(pg_mesh_has_folds(folded))
            XCTAssertFalse(pg_mesh_has_validation_certificate(folded))
            func faceIDs(_ mesh: PGMeshRef) -> [UInt64] {
                UnsafeBufferPointer(start: pg_mesh_faces(mesh), count: pg_mesh_face_count(mesh)).map(\.id)
            }
            XCTAssertEqual(faceIDs(folded), faceIDs(source))
            XCTAssertEqual(pg_mesh_split_folds(folded, &split, nil), PG_OK)
            let surface = try XCTUnwrap(split)
            defer { pg_mesh_release(surface) }
            XCTAssertEqual(pg_mesh_validate(surface, nil), PG_OK)
            XCTAssertEqual(pg_mesh_face_count(surface), pg_mesh_face_count(source) + 2)
            var digest = [UInt8](repeating: 0, count: 32)
            pg_mesh_compute_hash(surface, &digest)
            return digest
        }
        XCTAssertEqual(try pose(source), try pose(translated))
        for bad in [points[1], PGVec3d(x: .nan, y: 1, z: 0)] {
            points[0] = bad
            XCTAssertEqual(pg_mesh_deform_positions_keeping_folds(source, points, points.count, &raw), PG_ERR_DEGENERATE_GEOMETRY)
            XCTAssertNil(raw)
        }
    }

    func testDenseFoldsAtAndBeyondBoundPreserveNormalsAndRejectCollapsedFace() throws {
        var rest = [PGVec3d]()
        for i in 0..<65 {
            rest += square.map { PGVec3d(x: $0.x + 2 * Double(i), y: $0.y, z: 0) }
        }
        let normals = Array(repeating: PGVec3f(x: 0, y: 0, z: 1), count: rest.count)
        let indices = rest.indices.map { UInt32($0) }
        var raw: PGMeshRef?
        XCTAssertEqual(pg_mesh_build_from_raw(nil, rest, rest.count, Array(repeating: 4, count: 65), 65,
                                              indices, indices.count, nil, normals, nil, false, &raw, nil), PG_OK)
        let source = try XCTUnwrap(raw)
        defer { pg_mesh_release(source) }
        var points = rest.map { PGVec3d(x: $0.x, y: $0.y, z: 1) }
        for i in 0..<65 {
            points.swapAt(i * 4 + 1, i * 4 + 2)
            if i < 63 { continue }
            var output: PGMeshRef?, split: PGMeshRef?
            XCTAssertEqual(pg_mesh_deform_positions_keeping_folds(source, points, points.count, &output), PG_OK)
            let folded = try XCTUnwrap(output)
            defer { pg_mesh_release(folded) }
            XCTAssertTrue(pg_mesh_has_folds(folded))
            XCTAssertEqual(pg_mesh_corners(folded), pg_mesh_corners(source))
            XCTAssertEqual(pg_mesh_split_folds(folded, &split, nil), PG_OK)
            let surface = try XCTUnwrap(split)
            defer { pg_mesh_release(surface) }
            XCTAssertEqual(pg_mesh_validate(surface, nil), PG_OK)
            XCTAssertEqual(pg_mesh_face_count(surface), 65 + i + 1)
            XCTAssertTrue(UnsafeBufferPointer(start: pg_mesh_corners(surface), count: pg_mesh_corner_count(surface))
                .allSatisfy { $0.splitNormal.z == 1 })

            // All boundary edges still have length, but neither diagonal makes two sound triangles.
            var collapsed = points
            for j in 0..<4 { collapsed[j] = PGVec3d(x: Double(j), y: 0, z: 1) }
            var rejected: PGMeshRef?
            XCTAssertEqual(pg_mesh_deform_positions_keeping_folds(source, collapsed, collapsed.count, &rejected),
                           PG_ERR_DEGENERATE_GEOMETRY)
            XCTAssertNil(rejected)
        }
    }

    func testSparseFoldsRespectFaceOrderAcrossDenseThreshold() throws {
        // Both quads want the 1–3 diagonal. Vertex 0 visits the second face first,
        // but only the first face can use its alternate cut in the exact pose.
        var rest = [PGVec3d(x: 0, y: -1, z: 0.5), PGVec3d(x: -1, y: 0, z: 0), PGVec3d(x: 0, y: 1, z: 0),
                    PGVec3d(x: 1, y: 0, z: 0), PGVec3d(x: 0, y: -1, z: -0.5)]
        // Two fixed extrema keep the tolerance unchanged as loose points move.
        rest += [PGVec3d(x: -2, y: -2, z: -2), PGVec3d(x: 2, y: 2, z: 2)]
        rest += (0..<126).map { PGVec3d(x: Double($0 - 63) / 64, y: -1.25, z: 1.25) }
        let first: [UInt32] = [1, 2, 3, 4], second: [UInt32] = [3, 2, 1, 0]
        for reversed in [false, true] {
            let indices = reversed ? second + first : first + second
            var raw: PGMeshRef?
            XCTAssertEqual(pg_mesh_build_from_raw(nil, rest, rest.count, [4, 4], 2, indices, indices.count,
                                                  nil, nil, nil, false, &raw, nil), PG_OK)
            let source = try XCTUnwrap(raw)
            defer { pg_mesh_release(source) }
            for edits in [2, 127, 128] {
                var positions = rest
                positions[4] = PGVec3d(x: 1, y: 1, z: 0)
                for i in 0..<(edits - 2) { positions[7 + i].y += 0.125 }
                for (z, alternateIsSound) in [(0.0, false), (1e-21, false), (1e-10, true)] {
                    positions[0] = PGVec3d(x: -0.5, y: 1.5, z: z)
                    let context = "reversed=\(reversed) edits=\(edits) z=\(z)"
                    var output: PGMeshRef?
                    let status = pg_mesh_deform_positions_keeping_folds(source, positions, positions.count, &output)
                    defer { if let output { pg_mesh_release(output) } }
                    // Lifting the tip enough makes the second diagonal usable too.
                    if !reversed && !alternateIsSound {
                        XCTAssertEqual(status, PG_ERR_DEGENERATE_GEOMETRY, context)
                        XCTAssertNil(output, context)
                        continue
                    }
                    XCTAssertEqual(status, PG_OK, context)
                    let folded = try XCTUnwrap(output, context)
                    XCTAssertTrue(pg_mesh_has_folds(folded), context)
                    XCTAssertFalse(pg_mesh_has_validation_certificate(folded), context)
                    var split: PGMeshRef?
                    XCTAssertEqual(pg_mesh_split_folds(folded, &split, nil), PG_OK, context)
                    let surface = try XCTUnwrap(split, context)
                    defer { pg_mesh_release(surface) }
                    XCTAssertEqual(pg_mesh_face_count(surface), 4, context)
                    XCTAssertEqual(pg_mesh_validate(surface, nil), PG_OK, context)
                }
            }
        }
    }

    func testDenseFoldsCannotReuseADiagonal() throws {
        // Three quads around two poles. All three request the same first diagonal (0, 1).
        // Moving the loose points forces a dense edit.
        let loose = (0..<128).map { PGVec3d(x: Double($0), y: 3, z: 0) }
        let rest = [PGVec3d(x: 0, y: 0, z: 1), PGVec3d(x: 0, y: 0, z: -1), PGVec3d(x: 1, y: 0, z: 0),
                    PGVec3d(x: -1, y: 1, z: 0), PGVec3d(x: -1, y: -1, z: 0)] + loose
        var raw: PGMeshRef?
        XCTAssertEqual(pg_mesh_build_from_raw(nil, rest, rest.count, [4, 4, 4], 3,
            [0, 2, 1, 3, 0, 3, 1, 4, 0, 4, 1, 2], 12, nil, nil, nil, false, &raw, nil), PG_OK)
        let source = try XCTUnwrap(raw)
        defer { pg_mesh_release(source) }
        var points = square + [PGVec3d(x: 0.75, y: 1, z: 0)]
        points += loose.map { PGVec3d(x: $0.x, y: 4, z: 0) }
        var output: PGMeshRef?, split: PGMeshRef?
        XCTAssertEqual(pg_mesh_deform_positions_keeping_folds(source, points, points.count, &output), PG_OK)
        let folded = try XCTUnwrap(output)
        defer { pg_mesh_release(folded) }
        XCTAssertEqual(pg_mesh_split_folds(folded, &split, nil), PG_OK)
        let surface = try XCTUnwrap(split)
        defer { pg_mesh_release(surface) }
        XCTAssertEqual(pg_mesh_face_count(surface), 6)
        XCTAssertEqual(pg_mesh_validate(surface, nil), PG_OK)

        // The second quad's alternate cut now has a collinear triangle.
        points[4] = PGVec3d(x: 0, y: 2, z: 0)
        XCTAssertEqual(pg_mesh_deform_positions_keeping_folds(source, points, points.count, &raw), PG_ERR_DEGENERATE_GEOMETRY)
        XCTAssertNil(raw)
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
