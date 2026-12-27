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

    private func rotated(_ p: PGVec3d, yaw: Double, pitch: Double) -> PGVec3d {
        let x = cos(yaw) * p.x - sin(yaw) * p.y, y = sin(yaw) * p.x + cos(yaw) * p.y
        return PGVec3d(x: x, y: cos(pitch) * y - sin(pitch) * p.z, z: sin(pitch) * y + cos(pitch) * p.z)
    }

    private func translation(_ delta: PGVec3d) -> PGMat4d {
        var matrix = PGMat4d()
        matrix.m.0 = 1
        matrix.m.5 = 1
        matrix.m.10 = 1
        matrix.m.15 = 1
        matrix.m.12 = delta.x
        matrix.m.13 = delta.y
        matrix.m.14 = delta.z
        return matrix
    }

    // Return the physical diagonal, independent of loop start and winding.
    private func cutQuad(_ points: [PGVec3d], order: [UInt32], delta: PGVec3d?,
                         normal: PGVec3d = .init(x: 0, y: 0, z: 1)) throws -> [UInt64] {
        let uv = order.map { PGVec2f(x: Float($0) / 4, y: 1 - Float($0) / 8) }
        let authored = PGVec3f(x: Float(normal.x), y: Float(normal.y), z: Float(normal.z))
        var raw: PGMeshRef?
        XCTAssertEqual(pg_mesh_build_from_raw(nil, points, 4, [4], 1, order, 4, uv,
            Array(repeating: authored, count: 4), [7], false, &raw, nil), PG_OK)
        let source = try XCTUnwrap(raw)
        defer { pg_mesh_release(source) }
        var output: PGMeshRef?
        if let delta {
            XCTAssertEqual(pg_mesh_transform_vertices(source, [1], 1, translation(delta), .init(), false, 0, PG_FALLOFF_SMOOTH,
                                                      &output, nil, nil), PG_OK)
        } else {
            XCTAssertEqual(pg_mesh_commit_triangulate(source, &output, nil, nil), PG_OK)
        }
        let result = try XCTUnwrap(output)
        defer { pg_mesh_release(result) }
        XCTAssertEqual(pg_mesh_validate(result, nil), PG_OK)
        if pg_mesh_face_count(result) == 1 {
            XCTAssertFalse(pg_mesh_has_quad_splits(result))
            return []
        }
        XCTAssertEqual(pg_mesh_face_count(result), 2)
        XCTAssertEqual(pg_mesh_has_quad_splits(result), delta != nil)
        let faces = UnsafeBufferPointer(start: pg_mesh_faces(result), count: pg_mesh_face_count(result))
        var seen = [UInt64: PGVec3f](), shared = [UInt64]()
        for face in faces {
            XCTAssertEqual(face.materialSlot, 7)
            XCTAssertEqual(face.cornerCount, 3)
            var loop = [Int]()
            for i in 0..<Int(face.cornerCount) {
                let c = pg_mesh_corners(result)[Int(face.cornerStart) + i]
                let j = try XCTUnwrap(order.firstIndex(of: UInt32(c.vertexID - 1)))
                loop.append(j)
                XCTAssertEqual(c.uv.x, uv[j].x)
                XCTAssertEqual(c.uv.y, uv[j].y)
                XCTAssertEqual(c.flags, pg_mesh_corners(source)[j].flags)
                let n = c.splitNormal
                XCTAssertEqual(n.x * n.x + n.y * n.y + n.z * n.z, 1, accuracy: 1e-5)
                if let first = seen.updateValue(n, forKey: c.vertexID) {
                    shared.append(c.vertexID)
                    XCTAssertEqual(n.x, first.x)
                    XCTAssertEqual(n.y, first.y)
                    XCTAssertEqual(n.z, first.z)
                }
            }
            // Each triangle must visit its three source corners in cyclic order.
            let turns = loop.indices.map { (loop[($0 + 1) % loop.count] - loop[$0] + 4) % 4 }
            XCTAssertEqual(turns.reduce(0, +), 4)
        }
        return shared.sorted()
    }

    func testWarpedQuadDiagonalSurvivesRigidRotation() throws {
        // The right quad of the two-face lift. The two middle angles straddle
        // the old projected score switch while the projection still drops Z.
        for skew in [-0.03, 0.0, 0.03] {
            let points = [PGVec3d(x: 1.2, y: 0.1, z: 0), PGVec3d(x: 2.8, y: -0.14, z: 0),
                          PGVec3d(x: 2.71 + skew, y: 1.28, z: 0), PGVec3d(x: 1.38, y: 1.42, z: 0)]
            for t in [0.0, 0.4914899051189422, 0.4914899054914712, 1.0] {
                func rotate(_ p: PGVec3d) -> PGVec3d { rotated(p, yaw: -0.37 * t, pitch: 0.69 * t) }
                let delta = rotate(PGVec3d(x: 0.04, y: -0.08, z: 0.29))
                let normal = rotate(PGVec3d(x: -0.48, y: 0.36, z: 0.8))
                for order: [UInt32] in [[0, 1, 2, 3], [2, 1, 0, 3]] {
                    XCTAssertEqual(try cutQuad(points.map(rotate), order: order, delta: delta, normal: normal),
                                   [1, 3], "skew=\(skew) t=\(t)")
                }
            }
        }
    }

    func testWarpedQuadTiesUseVertexIDsAndRespectPlanarity() throws {
        var saddle = square
        saddle[2].z = 0.2
        for start in 0..<4 {
            for step in [1, -1] {
                let order = (0..<4).map { UInt32((start + step * $0 + 4) % 4) }
                // Four equal ears. Stable vertex 1 is the tip, opposite diagonal 2–4.
                XCTAssertEqual(try cutQuad(saddle, order: order, delta: .init(x: 0, y: 0, z: 0.2)), [2, 4])
                XCTAssertEqual(try cutQuad(square, order: order, delta: .init(x: 0, y: 0, z: 3.9e-7)), [])
                XCTAssertEqual(try cutQuad(square, order: order, delta: .init(x: 0, y: 0, z: 4.1e-7)), [2, 4])
            }
        }
    }

    func testWarpedQuadKeepsDiagonalWhenOtherEdgeAlreadyExists() throws {
        let points = [PGVec3d(x: 1.2, y: 0.1, z: 0), PGVec3d(x: 2.8, y: -0.14, z: 0),
                      PGVec3d(x: 2.71, y: 1.28, z: 0), PGVec3d(x: 1.38, y: 1.42, z: 0)]
        func turn(_ p: PGVec3d) -> PGVec3d { rotated(p, yaw: -0.37, pitch: 0.69) }
        // The neighboring triangle closes over 1–3. Cutting there would put
        // three faces on one edge. The original 2–4 split remains available.
        var raw: PGMeshRef?
        XCTAssertEqual(pg_mesh_build_from_raw(nil, points.map(turn), 4, [4, 3], 2,
            [0, 1, 2, 3, 2, 1, 0], 7, nil, nil, nil, false, &raw, nil), PG_OK)
        let source = try XCTUnwrap(raw)
        defer { pg_mesh_release(source) }
        var output: PGMeshRef?
        let delta = turn(PGVec3d(x: 0.04, y: -0.08, z: 0.29))
        XCTAssertEqual(pg_mesh_transform_vertices(source, [1], 1, translation(delta), .init(), false, 0,
                                                   PG_FALLOFF_SMOOTH, &output, nil, nil), PG_OK)
        let result = try XCTUnwrap(output)
        defer { pg_mesh_release(result) }
        XCTAssertEqual(pg_mesh_validate(result, nil), PG_OK)
        XCTAssertEqual(pg_mesh_face_count(result), 3)
        let edges = UnsafeBufferPointer(start: pg_mesh_edges(result), count: pg_mesh_edge_count(result))
        XCTAssertEqual(edges.count, pg_mesh_edge_count(source) + 1)
        XCTAssertTrue(edges.contains { [$0.v0, $0.v1].sorted() == [2, 4] })
    }

    func testWarpedQuadRejectsReversedTriangleAndKeepsExplicitCut() throws {
        // All four projected ears pass, but 2–3–4 faces away from the parent.
        let concave = [PGVec3d(), PGVec3d(x: 2, y: 0, z: 0), PGVec3d(x: 0.46, y: 0.37, z: 0),
                       PGVec3d(x: 0, y: 1, z: 0)]
        func turn(_ p: PGVec3d) -> PGVec3d { rotated(p, yaw: 0.74, pitch: 0.02) }
        XCTAssertEqual(try cutQuad(concave.map(turn), order: [0, 1, 2, 3],
                                   delta: turn(.init(x: 0, y: 0, z: 0.8))), [1, 3])

        // Committing the oblique right quad explicitly retains the projected winner.
        let warped = [PGVec3d(x: 1.24, y: 0.02, z: 0.29), PGVec3d(x: 2.8, y: -0.14, z: 0),
                      PGVec3d(x: 2.71, y: 1.28, z: 0), PGVec3d(x: 1.38, y: 1.42, z: 0)]
        let points = warped.map { rotated($0, yaw: -0.37, pitch: 0.69) }
        XCTAssertEqual(try cutQuad(points, order: [0, 1, 2, 3], delta: nil), [2, 4])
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

        func pose(_ base: PGMeshRef, cuts: Int) throws -> [UInt8] {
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
            XCTAssertEqual(pg_mesh_face_count(surface), pg_mesh_face_count(source) + cuts)
            var digest = [UInt8](repeating: 0, count: 32)
            pg_mesh_compute_hash(surface, &digest)
            return digest
        }
        func compare(cuts: Int) throws {
            XCTAssertEqual(try pose(source, cuts: cuts), try pose(translated, cuts: cuts))
            for bad in [points[1], PGVec3d(x: .nan, y: 1, z: 0)] {
                var invalid = points
                invalid[0] = bad
                XCTAssertEqual(pg_mesh_deform_positions_keeping_folds(source, invalid, invalid.count, &raw),
                               PG_ERR_DEGENERATE_GEOMETRY)
                XCTAssertNil(raw)
            }
        }
        try compare(cuts: 2)
        // Each additional interior edit crosses two quads. Spread 66 total
        // failures across worker slices, including the first and last faces.
        for row in stride(from: 1, through: 94, by: 3) { points[row * 97 + 48].z += 1.2 }
        try compare(cuts: 66)

        // A connected grid beyond the old 4096-fold limit. One boundary
        // corner plus 2048 isolated interior edits cross every worker slice.
        points = UnsafeBufferPointer(start: pg_mesh_vertices(translated), count: points.count).map(\.position)
        points[0].z += 1.2
        for i in 0..<2048 {
            let row = 2 + 2 * (i % 46), column = 1 + 2 * (i / 46)
            points[row * 97 + column].z += 1.2
        }
        try compare(cuts: 4097)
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

    func testFoldOverflowKeepsExactSplitsAcrossSparseAndDensePoses() throws {
        func digest(_ mesh: PGMeshRef) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 32)
            pg_mesh_compute_hash(mesh, &bytes)
            return bytes
        }

        // One moved hub folds a fan of up to 64 quads. Alternate winding
        // between fans and move a spoke too, to revisit failed faces.
        for count in [63, 64, 65, 511, 512, 513, 4095, 4096, 4097] {
            var rest = [PGVec3d](), indices = [UInt32](), hubs = [Int]()
            for start in stride(from: 0, to: count, by: 64) {
                let hub = rest.count, n = min(count - start, 64)
                let y = Double(hubs.count) / 32
                hubs.append(hub)
                rest.append(PGVec3d(x: 0, y: y, z: 0))
                for i in 0...n { rest.append(PGVec3d(x: 1, y: y, z: Double(i + 1) / 128)) }
                for i in 0..<n {
                    let a = UInt32(hub + i + 1), tip = UInt32(rest.count)
                    rest.append(PGVec3d(x: 2, y: y, z: Double(2 * i + 3) / 128))
                    indices += hubs.count.isMultiple(of: 2) ? [UInt32(hub), a + 1, tip, a] : [UInt32(hub), a, tip, a + 1]
                }
            }
            rest += [PGVec3d(x: -4, y: -4, z: -4), PGVec3d(x: 4, y: 4, z: 4)]
            var points = rest
            for i in hubs { points[i] = PGVec3d(x: 2, y: rest[i].y, z: -1) }
            let lastHub = try XCTUnwrap(hubs.last)
            points[lastHub + 2].z += 0.0001
            let uv = indices.indices.map { PGVec2f(x: Float($0 % 7), y: Float($0 / 4)) }
            let normals = indices.indices.map { PGVec3f(x: $0.isMultiple(of: 2) ? 0.6 : -0.6, y: 0.8, z: 0) }
            func pose(dense: Bool) throws -> [UInt8] {
                // Both paths end at identical absolute positions.
                let base = dense ? rest.map { PGVec3d(x: $0.x, y: $0.y - 1, z: $0.z) } : rest
                var raw: PGMeshRef?
                XCTAssertEqual(pg_mesh_build_from_raw(nil, base, base.count, Array(repeating: 4, count: count), count,
                    indices, indices.count, uv, normals, nil, false, &raw, nil), PG_OK)
                let source = try XCTUnwrap(raw)
                defer { pg_mesh_release(source) }
                let before = digest(source)
                var identity: PGMeshRef?
                XCTAssertEqual(pg_mesh_deform_positions_keeping_folds(source, rest, rest.count, &identity), PG_OK)
                let unchanged = try XCTUnwrap(identity)
                defer { pg_mesh_release(unchanged) }
                XCTAssertFalse(pg_mesh_has_folds(unchanged))
                XCTAssertTrue(pg_mesh_has_validation_certificate(unchanged))
                if !dense { XCTAssertEqual(digest(unchanged), before) }
                var output: PGMeshRef?, opened: PGMeshRef?
                XCTAssertEqual(pg_mesh_deform_positions(source, points, points.count, &output), PG_ERR_DEGENERATE_GEOMETRY)
                XCTAssertNil(output)
                XCTAssertEqual(pg_mesh_deform_positions_keeping_folds(source, points, points.count, &output), PG_OK)
                let folded = try XCTUnwrap(output)
                defer { pg_mesh_release(folded) }
                XCTAssertTrue(pg_mesh_has_folds(folded))
                XCTAssertFalse(pg_mesh_has_validation_certificate(folded))
                XCTAssertEqual(pg_mesh_corners(folded), pg_mesh_corners(source))
                XCTAssertEqual(pg_mesh_face_count(folded), count)
                XCTAssertEqual(pg_mesh_split_folds(folded, &opened, nil), PG_OK)
                let split = try XCTUnwrap(opened)
                defer { pg_mesh_release(split) }
                XCTAssertEqual(pg_mesh_validate(split, nil), PG_OK)
                XCTAssertEqual(pg_mesh_face_count(split), 2 * count)
                XCTAssertEqual(pg_mesh_edge_count(split), pg_mesh_edge_count(source) + count)
                XCTAssertEqual(pg_mesh_corner_count(split), 6 * count)
                let firstID = pg_mesh_get_next_element_id(source)
                XCTAssertEqual(pg_mesh_get_next_element_id(split), firstID + UInt64(4 * count))
                guard pg_mesh_face_count(split) == 2 * count, pg_mesh_corner_count(split) == 6 * count else { return [] }
                for i in 0..<count {
                    XCTAssertEqual(pg_mesh_faces(split)[2 * i].id, pg_mesh_faces(source)[i].id)
                    XCTAssertEqual(pg_mesh_faces(split)[2 * i + 1].id, firstID + UInt64(4 * i + 2))
                    for (j, k) in [0, 1, 2, 0, 2, 3].enumerated() {
                        let a = pg_mesh_corners(source)[4 * i + k], b = pg_mesh_corners(split)[6 * i + j]
                        XCTAssertEqual(a.vertexID, b.vertexID)
                        XCTAssertEqual(a.flags, b.flags)
                        XCTAssertEqual(a.uv.x, b.uv.x)
                        XCTAssertEqual(a.uv.y, b.uv.y)
                        XCTAssertEqual(a.splitNormal.x, b.splitNormal.x)
                        XCTAssertEqual(a.splitNormal.y, b.splitNormal.y)
                        XCTAssertEqual(a.splitNormal.z, b.splitNormal.z)
                    }
                }
                var bad = points
                bad[lastHub + 1] = bad[lastHub]
                var rejected: PGMeshRef?
                XCTAssertEqual(pg_mesh_deform_positions_keeping_folds(source, bad, bad.count, &rejected),
                               PG_ERR_DEGENERATE_GEOMETRY)
                XCTAssertNil(rejected)
                XCTAssertEqual(digest(source), before)
                return digest(unchanged) + digest(folded) + digest(split)
            }
            XCTAssertEqual(try pose(dense: false), try pose(dense: true), "folds=\(count)")
        }
    }

    func testSparseFoldsRespectFaceOrderAcrossDenseThreshold() throws {
        try checkConflictingFolds(between: 0)
        try checkConflictingFolds(between: 65)
        // The competing pair must also be detected in separate parallel ranges.
        try checkConflictingFolds(between: 8192)
    }

    private func checkConflictingFolds(between: Int) throws {
        // Both quads want the 1–3 diagonal. Vertex 0 visits the second face first,
        // but only the first face can use its alternate cut in the exact pose.
        var rest = [PGVec3d(x: 0, y: -1, z: 0.5), PGVec3d(x: -1, y: 0, z: 0), PGVec3d(x: 0, y: 1, z: 0),
                    PGVec3d(x: 1, y: 0, z: 0)]
        // Separate the conflicting faces in both face and moved-vertex order.
        var middle = [UInt32]()
        for i in 0..<between {
            let start = UInt32(rest.count)
            middle += [start, start + 1, start + 2, start + 3]
            rest += square.map { PGVec3d(x: (Double(i * 2) + $0.x) / 128, y: $0.y / 128, z: 1.5) }
        }
        let tip = rest.count
        rest.append(PGVec3d(x: 0, y: -1, z: -0.5))
        // Two fixed extrema keep the tolerance unchanged as loose points move.
        rest += [PGVec3d(x: -2, y: -2, z: -2), PGVec3d(x: 2, y: 2, z: 2)]
        let loose = rest.count
        rest += (0..<126).map { PGVec3d(x: Double($0 - 63) / 64, y: -1.25, z: 1.25) }
        let first: [UInt32] = [1, 2, 3, UInt32(tip)], second: [UInt32] = [3, 2, 1, 0]
        let sizes = [UInt32](repeating: 4, count: 2 + between)
        for reversed in [false, true] {
            let indices = reversed ? second + middle + first : first + middle + second
            var raw: PGMeshRef?
            XCTAssertEqual(pg_mesh_build_from_raw(nil, rest, rest.count, sizes, sizes.count, indices, indices.count,
                                                  nil, nil, nil, false, &raw, nil), PG_OK)
            let source = try XCTUnwrap(raw)
            defer { pg_mesh_release(source) }
            for edits in (sizes.count < 127 ? [sizes.count, 127, 128] : [sizes.count]) {
                var positions = rest
                positions[tip] = PGVec3d(x: 1, y: 1, z: 0)
                for i in stride(from: 4, to: tip, by: 4) {
                    positions[i].x += 1.25 / 128
                    positions[i].y += 0.5 / 128
                }
                for i in 0..<(edits - sizes.count) { positions[loose + i].y += 0.125 }
                for (z, alternateIsSound) in [(0.0, false), (1e-21, false), (1e-10, true)] {
                    positions[0] = PGVec3d(x: -0.5, y: 1.5, z: z)
                    let context = "between=\(between) reversed=\(reversed) edits=\(edits) z=\(z)"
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
                    XCTAssertEqual(pg_mesh_face_count(surface), 2 * sizes.count, context)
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
