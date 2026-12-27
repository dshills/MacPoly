import XCTest
import PolyGeometry

final class PolyGeometryTests: XCTestCase {
    func testDenseSelectionUsesOneRingAndIgnoresInvalidIDs() throws {
        var uuid = testUUID
        let mesh = try XCTUnwrap(pg_mesh_create_plane(&uuid, 12, 12, 12, 12))
        defer { pg_mesh_release(mesh) }
        let faces = try XCTUnwrap(pg_mesh_faces(mesh))
        let corners = try XCTUnwrap(pg_mesh_corners(mesh))
        let edges = try XCTUnwrap(pg_mesh_edges(mesh))
        let faceIDs = (0..<pg_mesh_face_count(mesh)).map { faces[$0].id }
        let edgeIDs = (0..<pg_mesh_edge_count(mesh)).map { edges[$0].id }

        for domain in [PG_DOMAIN_FACE, PG_DOMAIN_EDGE] {
            let ids = domain == PG_DOMAIN_FACE ? faceIDs : edgeIDs
            let vertices: [Set<UInt64>] = ids.indices.map { i in
                if domain == PG_DOMAIN_EDGE { return [edges[i].v0, edges[i].v1] }
                let f = faces[i]
                return Set((0..<Int(f.cornerCount)).map { corners[Int(f.cornerStart) + $0].vertexID })
            }
            let middle = (ids.count / 4)..<(3 * ids.count / 4)
            let input = Array(ids[middle].reversed()) + [ids[middle.lowerBound], UInt64.max, 0]
            var selected = Set<UInt64>(), outside = Set<UInt64>()
            for i in ids.indices {
                if middle.contains(i) { selected.formUnion(vertices[i]) }
                else { outside.formUnion(vertices[i]) }
            }
            let grown = ids.indices.filter { !selected.isDisjoint(with: vertices[$0]) }
            let shrunk = middle.filter { outside.isDisjoint(with: vertices[$0]) }
            var grow = PGIDList(), shrink = PGIDList()
            defer { pg_id_list_free(&grow); pg_id_list_free(&shrink) }
            XCTAssertEqual(pg_mesh_select_grow(mesh, domain, input, input.count, &grow), PG_OK)
            XCTAssertEqual(pg_mesh_select_shrink(mesh, domain, input, input.count, &shrink), PG_OK)
            XCTAssertEqual(Array(UnsafeBufferPointer(start: grow.ids, count: grow.count)), grown.map { ids[$0] }.sorted())
            XCTAssertEqual(Array(UnsafeBufferPointer(start: shrink.ids, count: shrink.count)), shrunk.map { ids[$0] }.sorted())

            if domain == PG_DOMAIN_FACE {
                var boundary = Set<UInt64>()
                for i in middle {
                    let f = faces[i]
                    for k in 0..<Int(f.cornerCount) { boundary.insert(corners[Int(f.cornerStart) + k].edgeID) }
                }
                var result = PGIDList()
                defer { pg_id_list_free(&result) }
                XCTAssertEqual(pg_mesh_convert_selection(mesh, domain, input, input.count, PG_DOMAIN_EDGE, &result), PG_OK)
                XCTAssertEqual(Array(UnsafeBufferPointer(start: result.ids, count: result.count)), boundary.sorted())
            }
        }
    }

    func testConnectedSelectionStaysOnSeedIslandInEveryDomain() throws {
        var uuid = testUUID
        let positions: [PGVec3d] = [
            .init(x: 0, y: 0, z: 0), .init(x: 1, y: 0, z: 0), .init(x: 0, y: 1, z: 0),
            .init(x: 2, y: 0, z: 0), .init(x: 3, y: 0, z: 0), .init(x: 2, y: 1, z: 0)
        ]
        var raw: PGMeshRef?
        XCTAssertEqual(pg_mesh_build_from_raw(&uuid, positions, 6, [3, 3], 2, [0, 1, 2, 3, 4, 5], 6,
                                              nil, nil, nil, false, &raw, nil), PG_OK)
        let mesh = try XCTUnwrap(raw)
        defer { pg_mesh_release(mesh) }
        let vertices = try XCTUnwrap(pg_mesh_vertices(mesh))
        let corners = try XCTUnwrap(pg_mesh_corners(mesh))
        let faces = try XCTUnwrap(pg_mesh_faces(mesh))
        let cases: [(PGDomain, [UInt64])] = [
            (PG_DOMAIN_VERTEX, (0..<3).map { vertices[$0].id }),
            (PG_DOMAIN_EDGE, (0..<3).map { corners[$0].edgeID }),
            (PG_DOMAIN_FACE, [faces[0].id]),
            (PG_DOMAIN_CORNER, (0..<3).map { corners[$0].id })
        ]
        for (domain, ids) in cases {
            var result = PGIDList()
            defer { pg_id_list_free(&result) }
            XCTAssertEqual(pg_mesh_select_connected(mesh, domain, [ids[0], ids[0], UInt64.max], 3, &result), PG_OK)
            XCTAssertEqual(Array(UnsafeBufferPointer(start: result.ids, count: result.count)), ids.sorted())
        }
    }

    func testDenseProportionalSelectionMatchesExhaustiveDistances() throws {
        var uuid = testUUID
        let mesh = try XCTUnwrap(pg_mesh_create_sinusoid_grid(&uuid, 36, 25, 8, 5, 0.12, 421))
        defer { pg_mesh_release(mesh) }
        let vertices = try XCTUnwrap(pg_mesh_vertices(mesh))
        let count = pg_mesh_vertex_count(mesh)
        let selected = (0..<137).map { vertices[($0 * 113) % count] }
        let ids = selected.map(\.id) + [selected[0].id, UInt64.max]
        let radius = 0.53
        for mode in [PG_FALLOFF_LINEAR, PG_FALLOFF_SMOOTH, PG_FALLOFF_SHARP, PG_FALLOFF_SPHERE] {
            var edited: PGMeshRef?
            defer { pg_mesh_release(edited) }
            XCTAssertEqual(pg_mesh_transform_vertices(mesh, ids, ids.count, makeTranslation(0, 0.02, 0),
                PGVec3d(), true, radius, mode, &edited, nil, nil), PG_OK)
            let output = try XCTUnwrap(pg_mesh_vertices(edited))
            for i in 0..<count {
                let p = vertices[i].position
                var best = radius * radius
                for v in selected {
                    let x = p.x - v.position.x, y = p.y - v.position.y, z = p.z - v.position.z
                    best = min(best, x * x + y * y + z * z)
                }
                let u = min(1, sqrt(best) / radius)
                let t = 1 - u
                let weight: Double
                switch mode {
                case PG_FALLOFF_SMOOTH: weight = t * t * (3 - 2 * t)
                case PG_FALLOFF_SHARP: weight = t * t
                case PG_FALLOFF_SPHERE: weight = sqrt(1 - u * u)
                default: weight = t
                }
                XCTAssertEqual(output[i].id, vertices[i].id)
                XCTAssertEqual(output[i].position.y, p.y + 0.02 * weight, accuracy: 1e-12)
            }
        }
    }

    func testTriangleAndMixedDisplaysAgreeOnMirroredAndDegenerateUVs() throws {
        var uuid = testUUID
        let positions: [PGVec3d] = [
            .init(x: 0, y: 0, z: 0), .init(x: 1, y: 0, z: 0), .init(x: 1, y: 1, z: 0), .init(x: 0, y: 1, z: 0),
            .init(x: 2, y: 0, z: 0), .init(x: 3, y: 0, z: 0), .init(x: 3, y: 1, z: 0), .init(x: 2, y: 1, z: 0)
        ]
        let uv: [PGVec2f] = [.init(), .init(x: 0, y: 1), .init(x: 1, y: 0)] + Array(repeating: PGVec2f(), count: 7)
        func display(mixed: Bool) throws -> PGDisplayMeshRef {
            var mesh: PGMeshRef?
            defer { pg_mesh_release(mesh) }
            XCTAssertEqual(pg_mesh_build_from_raw(&uuid, positions, mixed ? 8 : 4,
                [3, 3, 4], mixed ? 3 : 2, [0, 1, 2, 0, 2, 3, 4, 5, 6, 7], mixed ? 10 : 6,
                uv, nil, [5, 5, 1], false, &mesh, nil), PG_OK)
            return try XCTUnwrap(pg_mesh_triangulate_display(mesh, nil))
        }
        let packed = try display(mixed: false)
        defer { pg_display_mesh_release(packed) }
        let mixed = try display(mixed: true)
        defer { pg_display_mesh_release(mixed) }
        let a = try XCTUnwrap(pg_display_mesh_vertices(packed))
        let b = try XCTUnwrap(pg_display_mesh_vertices(mixed))
        XCTAssertEqual(pg_display_mesh_submeshes(packed)?[0].materialSlot, 5)
        XCTAssertEqual(pg_display_mesh_submeshes(mixed)?[0].materialSlot, 1)
        XCTAssertEqual(pg_display_mesh_index_count(packed), 6)
        for i in 0..<6 {
            XCTAssertEqual(pg_display_mesh_indices(packed)?[i], UInt32(i))
            XCTAssertEqual(a[i].normal.z, b[i].normal.z)
            XCTAssertEqual(a[i].tangent.x, b[i].tangent.x)
            XCTAssertEqual(a[i].tangent.y, b[i].tangent.y)
            XCTAssertEqual(a[i].tangent.z, b[i].tangent.z)
            XCTAssertEqual(a[i].tangent.w, b[i].tangent.w)
            XCTAssertEqual(a[i].tangent.w, i < 3 ? -1 : 1)
        }
    }

    func testParallelDisplayPreservesEveryCornerAcrossUnevenSlices() throws {
        var uuid = testUUID
        let mesh = try XCTUnwrap(pg_mesh_create_sinusoid_grid(&uuid, 67, 71, 5, 3, 0.1, 421))
        defer { pg_mesh_release(mesh) }
        let display = try XCTUnwrap(pg_mesh_triangulate_display(mesh, nil))
        defer { pg_display_mesh_release(display) }
        let count = pg_display_mesh_vertex_count(display)
        XCTAssertGreaterThan(count, 16_384)
        XCTAssertNotEqual(count % 16, 0)
        let vertices = try XCTUnwrap(pg_display_mesh_vertices(display))
        for _ in 0..<3 {
            let next = try XCTUnwrap(pg_mesh_triangulate_display(mesh, nil))
            defer { pg_display_mesh_release(next) }
            guard pg_display_mesh_vertex_count(next) == count else { return XCTFail("Missing corners") }
            let other = try XCTUnwrap(pg_display_mesh_vertices(next))
            for i in 0..<count {
                let a = vertices[i], b = other[i]
                guard a.vertexID == b.vertexID, a.faceID == b.faceID, a.faceID != 0,
                      a.normal.x == b.normal.x, a.normal.y == b.normal.y, a.normal.z == b.normal.z,
                      a.tangent.x == b.tangent.x, a.tangent.y == b.tangent.y,
                      a.tangent.z == b.tangent.z, a.tangent.w == b.tangent.w else {
                    return XCTFail("Display changed at corner \(i)")
                }
            }
        }
    }

    func testSurfaceColliderDisplacesWaterBesideItWithoutAColumnAboveIt() {
        var step = PGFluidStep()
        step.resolution = 16
        step.cellSize = 0.125
        step.delta = 0.01
        step.iterations = 8
        step.obstacle = (8,8,8,2)
        var cells = [PGFluidCell](repeating: PGFluidCell(), count: 4096)
        for i in cells.indices where i / 16 % 16 < 8 { cells[i].density = 1 }
        var stats = PGFluidStats()
        let result = cells.withUnsafeMutableBufferPointer {
            pg_fluid_step($0.baseAddress, $0.count, &step, &stats)
        }
        XCTAssertEqual(result, PG_OK)
        XCTAssertEqual(stats.densitySum, 2048, accuracy: 0.00001)
        XCTAssertTrue(cells.indices.allSatisfy { $0 / 16 % 16 <= 8 || cells[$0].density == 0 })
    }

    private let testUUID: [UInt8] = [
        0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70, 0x80,
        0x90, 0xA0, 0xB0, 0xC0, 0xD0, 0xE0, 0xF0, 0x01
    ]

    private func assertValid(_ mesh: PGMeshRef?, file: StaticString = #filePath, line: UInt = #line) {
        guard let mesh else {
            XCTFail("Expected non-nil mesh", file: file, line: line)
            return
        }
        var diag = PGDiagnosticList()
        let status = pg_mesh_validate(mesh, &diag)
        defer { pg_diagnostic_list_free(&diag) }
        if status != PG_OK {
            var msg = "status=\(status.rawValue)"
            if diag.count > 0, let items = diag.items {
                let cMsg = withUnsafePointer(to: items[0].message) {
                    $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) }
                }
                msg += " elem=\(items[0].elementID) msg=\(cMsg)"
            }
            XCTFail("Mesh validation failed: \(msg)", file: file, line: line)
        }
    }

    private func meshHash(_ mesh: PGMeshRef) -> [UInt8] {
        var h = [UInt8](repeating: 0, count: 32)
        pg_mesh_compute_hash(mesh, &h)
        return h
    }

    private func makeTranslation(_ x: Double, _ y: Double, _ z: Double) -> PGMat4d {
        var m = PGMat4d()
        m.m.0 = 1; m.m.5 = 1; m.m.10 = 1; m.m.15 = 1
        m.m.12 = x; m.m.13 = y; m.m.14 = z
        return m
    }

    private func makeScale(_ sx: Double, _ sy: Double, _ sz: Double) -> PGMat4d {
        var m = PGMat4d()
        m.m.0 = sx; m.m.5 = sy; m.m.10 = sz; m.m.15 = 1
        return m
    }

    private func faceIDWithNormal(_ mesh: PGMeshRef, nx: Double, ny: Double, nz: Double) -> UInt64 {
        let count = pg_mesh_face_count(mesh)
        guard let faces = pg_mesh_faces(mesh) else { return 0 }
        for i in 0..<count {
            let fid = faces[i].id
            let n = pg_mesh_face_normal(mesh, fid)
            if n.x * nx + n.y * ny + n.z * nz > 0.9 {
                return fid
            }
        }
        return 0
    }

    // =========================================================================
    // T06: Core Mesh, Invariants, Triangulation, Raycast, Validation & Fallback
    // =========================================================================

    func testQ07SteepWarpedQuadIsNotSelfCrossing() throws {
        // Lift each corner of one W01 128² grid cell high enough for a projected edge to vanish.
        let side = 2.0 / 128
        for lift in [-0.043, 0.043] {
            for corner in 0..<4 {
                var pts = [PGVec3d(x: 2, y: 0, z: 0), PGVec3d(x: 2, y: 0, z: side),
                           PGVec3d(x: 2 + side, y: 0, z: side), PGVec3d(x: 2 + side, y: 0, z: 0)]
                pts[corner].y = lift
                var raw: PGMeshRef?
                XCTAssertEqual(pg_mesh_build_from_raw(nil, pts, 4, [4], 1, [0, 1, 2, 3], 4,
                                                      nil, nil, nil, false, &raw, nil), PG_OK)
                let mesh = try XCTUnwrap(raw)
                defer { pg_mesh_release(mesh) }
                assertValid(mesh)
                let display = try XCTUnwrap(pg_mesh_triangulate_display(mesh, nil))
                defer { pg_display_mesh_release(display) }
                XCTAssertEqual(pg_display_mesh_index_count(display), 6)
            }
        }

        // A genuine crossing still fails even when the two lobes have unequal signed areas.
        let crossed = [PGVec3d(x: 0, y: 0, z: 0), PGVec3d(x: 1, y: 0, z: 1),
                       PGVec3d(x: 0, y: 0, z: 1), PGVec3d(x: 2, y: 0, z: 0)]
        var rejected: PGMeshRef?
        XCTAssertEqual(pg_mesh_build_from_raw(nil, crossed, 4, [4], 1, [0, 1, 2, 3], 4,
                                              nil, nil, nil, false, &rejected, nil), PG_ERR_DEGENERATE_GEOMETRY)
        XCTAssertNil(rejected)
    }

    func testT06CoreMeshAndValidation() {
        var uuid = testUUID
        guard let cube = pg_mesh_create_cube(&uuid, 2.0, 2.0, 2.0) else {
            return XCTFail("Failed to create cube")
        }
        defer { pg_mesh_release(cube) }

        assertValid(cube)
        XCTAssertEqual(pg_mesh_vertex_count(cube), 8)
        XCTAssertEqual(pg_mesh_edge_count(cube), 12)
        XCTAssertEqual(pg_mesh_face_count(cube), 6)
        XCTAssertEqual(pg_mesh_corner_count(cube), 24)
        XCTAssertEqual(pg_mesh_signed_volume(cube), 8.0, accuracy: 1e-6)

        // Bounds & edge/face measurements
        let bounds = pg_mesh_bounds(cube)
        XCTAssertTrue(bounds.valid)
        XCTAssertEqual(bounds.max.x - bounds.min.x, 2.0, accuracy: 1e-6)
        let firstEdge = pg_mesh_edges(cube)![0].id
        XCTAssertEqual(pg_mesh_edge_length(cube, firstEdge), 2.0, accuracy: 1e-6)
        let firstFace = pg_mesh_faces(cube)![0].id
        XCTAssertEqual(pg_mesh_face_area(cube, firstFace), 4.0, accuracy: 1e-6)

        // Display triangulation: 12 triangles, 12 wire edges, valid parity tangents
        var dispDiag = PGDiagnosticList()
        guard let dm = pg_mesh_triangulate_display(cube, &dispDiag) else {
            return XCTFail("Display triangulation failed")
        }
        defer {
            pg_display_mesh_release(dm)
            pg_diagnostic_list_free(&dispDiag)
        }
        XCTAssertEqual(pg_display_mesh_index_count(dm), 36)
        XCTAssertEqual(pg_display_mesh_wire_index_count(dm), 24)
        XCTAssertEqual(pg_display_mesh_submesh_count(dm), 1)
        if let verts = pg_display_mesh_vertices(dm) {
            for i in 0..<pg_display_mesh_vertex_count(dm) {
                let w = verts[i].tangent.w
                XCTAssertTrue(w == 1.0 || w == -1.0, "Tangent parity must be +/-1")
            }
        }

        // Raycast hits front +Z face at distance 4.0 from Z=+5 looking -Z
        let hit = pg_mesh_raycast(cube, PGVec3d(x: 0, y: 0, z: 5), PGVec3d(x: 0, y: 0, z: -1))
        XCTAssertTrue(hit.hit)
        XCTAssertEqual(hit.distance, 4.0, accuracy: 1e-6)
        XCTAssertEqual(hit.normal.z, 1.0, accuracy: 1e-6)
        XCTAssertNotEqual(hit.faceID, 0)
        XCTAssertNotEqual(hit.nearestVertexID, 0)
        XCTAssertNotEqual(hit.nearestEdgeID, 0)

        // Open sheet
        guard let sheet = pg_mesh_create_plane(&uuid, 2.0, 2.0, 2, 2) else {
            return XCTFail("Plane failed")
        }
        defer { pg_mesh_release(sheet) }
        assertValid(sheet)
        var rep = PGInspectionReport()
        XCTAssertEqual(pg_mesh_inspect(sheet, &rep), PG_OK)
        XCTAssertTrue(rep.isValid)
        XCTAssertFalse(rep.isWatertight)
        XCTAssertEqual(rep.boundaryEdges.count, 8)
        pg_inspection_report_free(&rep)

        // Concave L-shape face
        let concavePos: [PGVec3d] = [
            PGVec3d(x: 0, y: 0, z: 0), PGVec3d(x: 2, y: 0, z: 0),
            PGVec3d(x: 2, y: 0, z: 1), PGVec3d(x: 1, y: 0, z: 1),
            PGVec3d(x: 1, y: 0, z: 2), PGVec3d(x: 0, y: 0, z: 2)
        ]
        let concaveCounts: [UInt32] = [6]
        let concaveIdx: [UInt32] = [0, 5, 4, 3, 2, 1]
        var concaveMesh: PGMeshRef?
        XCTAssertEqual(
            pg_mesh_build_from_raw(&uuid, concavePos, concavePos.count, concaveCounts, 1, concaveIdx, concaveIdx.count, nil, nil, nil, false, &concaveMesh, nil),
            PG_OK
        )
        assertValid(concaveMesh)
        XCTAssertEqual(pg_mesh_face_area(concaveMesh, pg_mesh_faces(concaveMesh)![0].id), 3.0, accuracy: 1e-6)
        pg_mesh_release(concaveMesh)

        // Disconnected shells & intersecting faces report
        var twoShells: PGMeshRef?
        XCTAssertEqual(pg_mesh_join_meshes(cube, cube, makeTranslation(1.0, 0, 0), 0, &twoShells, nil, nil), PG_OK)
        assertValid(twoShells)
        var interRep = PGInspectionReport()
        XCTAssertEqual(pg_mesh_inspect(twoShells, &interRep), PG_OK)
        XCTAssertGreaterThan(interRep.intersectingFaces.count, 0, "Overlapping cubes must report intersecting faces")
        pg_inspection_report_free(&interRep)
        pg_mesh_release(twoShells)

        // Warped quad automatically splits into 2 triangles with UV preservation & face remap
        guard let singleQuad = pg_mesh_create_plane(&uuid, 2.0, 2.0, 1, 1) else {
            return XCTFail("Single quad failed")
        }
        defer { pg_mesh_release(singleQuad) }
        var v0 = pg_mesh_vertices(singleQuad)![0].id
        var warped: PGMeshRef?
        var warpRemap = PGRemapTable()
        XCTAssertEqual(
            pg_mesh_transform_vertices(singleQuad, &v0, 1, makeTranslation(0, 0.5, 0), PGVec3d(x: 0, y: 0, z: 0), false, 0, PG_FALLOFF_SMOOTH, &warped, &warpRemap, nil),
            PG_OK
        )
        assertValid(warped)
        XCTAssertEqual(pg_mesh_face_count(warped), 2)
        XCTAssertEqual(warpRemap.faceRemapCount, 2)
        pg_remap_table_free(&warpRemap)
        pg_mesh_release(warped)

        // Invalid: zero-length edge
        let zeroPos: [PGVec3d] = [PGVec3d(x: 0, y: 0, z: 0), PGVec3d(x: 0, y: 0, z: 0), PGVec3d(x: 1, y: 0, z: 0)]
        let triCnt: [UInt32] = [3]
        let triIdx: [UInt32] = [0, 1, 2]
        var zeroMesh: PGMeshRef?
        var zeroDiag = PGDiagnosticList()
        XCTAssertNotEqual(pg_mesh_build_from_raw(&uuid, zeroPos, 3, triCnt, 1, triIdx, 3, nil, nil, nil, false, &zeroMesh, &zeroDiag), PG_OK)
        XCTAssertNil(zeroMesh)
        XCTAssertGreaterThan(zeroDiag.count, 0)
        pg_diagnostic_list_free(&zeroDiag)

        // Invalid: repeated corner vertex in face
        let repPos: [PGVec3d] = [PGVec3d(x: 0, y: 0, z: 0), PGVec3d(x: 1, y: 0, z: 0), PGVec3d(x: 0, y: 1, z: 0)]
        let repIdx: [UInt32] = [0, 1, 0]
        var repMesh: PGMeshRef?
        var repDiag = PGDiagnosticList()
        XCTAssertNotEqual(pg_mesh_build_from_raw(&uuid, repPos, 3, triCnt, 1, repIdx, 3, nil, nil, nil, false, &repMesh, &repDiag), PG_OK)
        XCTAssertNil(repMesh)
        XCTAssertGreaterThan(repDiag.count, 0)
        pg_diagnostic_list_free(&repDiag)

        // Invalid: bow-tie vertex (2 triangles sharing only 1 vertex)
        let btPos: [PGVec3d] = [
            PGVec3d(x: 0, y: 0, z: 0), PGVec3d(x: 1, y: 0, z: 0), PGVec3d(x: 0, y: 1, z: 0),
            PGVec3d(x: -1, y: 0, z: 0), PGVec3d(x: 0, y: -1, z: 0)
        ]
        let btCnt: [UInt32] = [3, 3]
        let btIdx: [UInt32] = [0, 1, 2, 0, 3, 4]
        var btMesh: PGMeshRef?
        var btDiag = PGDiagnosticList()
        XCTAssertEqual(pg_mesh_build_from_raw(&uuid, btPos, 5, btCnt, 2, btIdx, 6, nil, nil, nil, false, &btMesh, &btDiag), PG_ERR_NON_MANIFOLD)
        XCTAssertNil(btMesh)
        XCTAssertGreaterThan(btDiag.count, 0)
        XCTAssertNotEqual(btDiag.items![0].elementID, 0)
        pg_diagnostic_list_free(&btDiag)

        // Invalid: 3-face non-manifold edge with read-only preview fallback
        let nmPos: [PGVec3d] = [
            PGVec3d(x: 0, y: 0, z: 0), PGVec3d(x: 1, y: 0, z: 0),
            PGVec3d(x: 0, y: 1, z: 0), PGVec3d(x: 0, y: 0, z: 1), PGVec3d(x: 0, y: -1, z: 0)
        ]
        let nmCnt: [UInt32] = [3, 3, 3]
        let nmIdx: [UInt32] = [0, 1, 2, 1, 0, 3, 0, 1, 4]
        var previewMesh: PGMeshRef?
        var nmDiag = PGDiagnosticList()
        let nmStatus = pg_mesh_build_from_raw(&uuid, nmPos, 5, nmCnt, 3, nmIdx, 9, nil, nil, nil, true, &previewMesh, &nmDiag)
        XCTAssertEqual(nmStatus, PG_ERR_NON_MANIFOLD)
        XCTAssertNotNil(previewMesh)
        XCTAssertTrue(pg_mesh_is_read_only_preview(previewMesh))
        XCTAssertGreaterThan(nmDiag.count, 0)
        XCTAssertNotEqual(nmDiag.items![0].elementID, 0)
        // Display triangulation still works for preview, while editing is rejected
        if let pm = previewMesh {
            let pdm = pg_mesh_triangulate_display(pm, nil)
            XCTAssertNotNil(pdm)
            XCTAssertEqual(pg_display_mesh_index_count(pdm), 9)
            pg_display_mesh_release(pdm)

            var dummyOut: PGMeshRef?
            XCTAssertEqual(pg_mesh_flip_normals(pm, nil, 0, &dummyOut, nil), PG_ERR_UNSUPPORTED_OPERATION)
            XCTAssertNil(dummyOut)
            pg_mesh_release(pm)
        }
        pg_diagnostic_list_free(&nmDiag)
    }

    // =========================================================================
    // T07: Primitives (Min + Ordinary), Extrude Top/Adjacent, Inset Validation
    // =========================================================================

    func testT07PrimitivesExtrudeAndInset() {
        var uuid = testUUID
        let prims: [PGMeshRef?] = [
            pg_mesh_create_plane(&uuid, 2, 2, 1, 1),
            pg_mesh_create_plane(&uuid, 4, 3, 4, 3),
            pg_mesh_create_cube(&uuid, 2, 2, 2),
            pg_mesh_create_uv_sphere(&uuid, 1, 3, 2),
            pg_mesh_create_uv_sphere(&uuid, 1, 16, 8),
            pg_mesh_create_cylinder(&uuid, 1, 2, 3, true),
            pg_mesh_create_cylinder(&uuid, 1, 2, 12, false),
            pg_mesh_create_cone(&uuid, 1, 0, 2, 3, true),
            pg_mesh_create_cone(&uuid, 1, 0.5, 2, 12, true),
            pg_mesh_create_torus(&uuid, 2, 0.5, 3, 3),
            pg_mesh_create_torus(&uuid, 2, 0.5, 16, 8)
        ]
        for p in prims {
            assertValid(p)
            if let m = p {
                var uva = PGUVAnalysis()
                XCTAssertEqual(pg_uv_analyze(m, &uva), PG_OK)
                XCTAssertEqual(uva.flippedFaces.count, 0)
                pg_uv_analysis_free(&uva)
            }
        }
        defer { for p in prims { if let m = p { pg_mesh_release(m) } } }

        guard let cube = prims[2] else { return XCTFail("Missing cube") }
        let topFace = faceIDWithNormal(cube, nx: 0, ny: 1, nz: 0)
        let frontFace = faceIDWithNormal(cube, nx: 0, ny: 0, nz: 1)
        XCTAssertNotEqual(topFace, 0)
        XCTAssertNotEqual(frontFace, 0)

        // Extrude top face of 2m cube outward 1m -> 12v, 20e, 10f, 12 m³ volume, selected cap
        var fTop = topFace
        var ext1: PGMeshRef?
        var extRemap = PGRemapTable()
        XCTAssertEqual(
            pg_mesh_extrude_region(cube, &fTop, 1, 1.0, PGVec3d(x: 0, y: 0, z: 0), false, &ext1, &extRemap, nil),
            PG_OK
        )
        assertValid(ext1)
        XCTAssertEqual(pg_mesh_vertex_count(ext1), 12)
        XCTAssertEqual(pg_mesh_edge_count(ext1), 20)
        XCTAssertEqual(pg_mesh_face_count(ext1), 10)
        XCTAssertEqual(pg_mesh_signed_volume(ext1), 12.0, accuracy: 1e-6)
        XCTAssertEqual(extRemap.selectedResult.count, 1)
        pg_remap_table_free(&extRemap)
        pg_mesh_release(ext1)

        // Extrude 2 adjacent faces -> NO interior wall (6 original + 6 perimeter walls = 12 faces)
        let adjFaces: [UInt64] = [topFace, frontFace]
        var ext2: PGMeshRef?
        XCTAssertEqual(
            pg_mesh_extrude_region(cube, adjFaces, 2, 0.5, PGVec3d(x: 0, y: 0, z: 0), false, &ext2, nil, nil),
            PG_OK
        )
        assertValid(ext2)
        XCTAssertEqual(pg_mesh_face_count(ext2), 12)
        pg_mesh_release(ext2)

        // Reject zero extrude distance and closed selection without perimeter
        var badExt: PGMeshRef?
        XCTAssertNotEqual(pg_mesh_extrude_region(cube, &fTop, 1, 0.0, PGVec3d(x: 0, y: 0, z: 0), false, &badExt, nil, nil), PG_OK)
        XCTAssertNil(badExt)

        let allCubeFaces = (0..<6).map { pg_mesh_faces(cube)![$0].id }
        XCTAssertEqual(
            pg_mesh_extrude_region(cube, allCubeFaces, allCubeFaces.count, 0.5, PGVec3d(x: 0, y: 0, z: 0), false, &badExt, nil, nil),
            PG_ERR_UNSUPPORTED_OPERATION
        )

        // Valid inset + reject collapsing inset
        var goodInset: PGMeshRef?
        XCTAssertEqual(pg_mesh_inset_faces(cube, &fTop, 1, 0.25, 0.1, &goodInset, nil, nil), PG_OK)
        assertValid(goodInset)
        XCTAssertEqual(pg_mesh_face_count(goodInset), 10)
        pg_mesh_release(goodInset)

        var badInset: PGMeshRef?
        XCTAssertNotEqual(pg_mesh_inset_faces(cube, &fTop, 1, 1.5, 0.0, &badInset, nil, nil), PG_OK)
        XCTAssertNil(badInset)
    }

    // =========================================================================
    // T08: Modeling Table Tools + 100 Seeded Sequences of 100 Operations
    // =========================================================================

    func testT08ModelingToolsAndSeededFuzz() {
        var uuid = testUUID
        guard let cube = pg_mesh_create_cube(&uuid, 2.0, 2.0, 2.0) else {
            return XCTFail("Cube failed")
        }
        defer { pg_mesh_release(cube) }

        // 1. Loop cut (with seam propagation) + stopping at pole on UV sphere
        var seamEdge = pg_mesh_edges(cube)![0].id
        var seamedCube: PGMeshRef?
        XCTAssertEqual(pg_mesh_set_edge_flags(cube, &seamEdge, 1, UInt32(PG_EDGE_SEAM.rawValue), 0, &seamedCube, nil), PG_OK)
        var cutCube: PGMeshRef?
        var cutRemap = PGRemapTable()
        XCTAssertEqual(pg_mesh_loop_cut(seamedCube, seamEdge, 2, 0.25, &cutCube, &cutRemap, nil), PG_OK)
        assertValid(cutCube)
        XCTAssertEqual(pg_mesh_face_count(cutCube), 14)
        // Verify seam flag propagated to child edges
        var seamCount = 0
        for i in 0..<pg_mesh_edge_count(cutCube) {
            if (pg_mesh_edges(cutCube)![i].flags & UInt32(PG_EDGE_SEAM.rawValue)) != 0 {
                seamCount += 1
            }
        }
        XCTAssertEqual(seamCount, 3, "2 cuts split seam edge into 3 seam sub-edges")
        pg_remap_table_free(&cutRemap)
        pg_mesh_release(cutCube)
        pg_mesh_release(seamedCube)

        // Loop cut stopping at pole on UV sphere
        guard let sphere = pg_mesh_create_uv_sphere(&uuid, 1.0, 8, 4) else { return XCTFail("Sphere failed") }
        defer { pg_mesh_release(sphere) }
        // Find an equatorial quad edge
        var eqEdge: UInt64 = 0
        for i in 0..<pg_mesh_edge_count(sphere) {
            let e = pg_mesh_edges(sphere)![i]
            var v0 = PGVertexRecord(), v1 = PGVertexRecord()
            pg_mesh_find_vertex(sphere, e.v0, &v0)
            pg_mesh_find_vertex(sphere, e.v1, &v1)
            if abs(v0.position.y) < 0.1 && abs(v1.position.y) < 0.1 {
                eqEdge = e.id
                break
            }
        }
        XCTAssertNotEqual(eqEdge, 0)
        var sphereCut: PGMeshRef?
        XCTAssertEqual(pg_mesh_loop_cut(sphere, eqEdge, 1, 0.0, &sphereCut, nil, nil), PG_OK)
        assertValid(sphereCut)
        pg_mesh_release(sphereCut)

        // 2. Bevel: 2-edge corner, 3-edge corner, collision maxFeasibleWidth, 4-edge junction, unsupported border edge
        let v0 = pg_mesh_vertices(cube)![0].id
        let v0Edges = (0..<pg_mesh_edge_count(cube)).compactMap { i -> UInt64? in
            let e = pg_mesh_edges(cube)![i]
            return (e.v0 == v0 || e.v1 == v0) ? e.id : nil
        }
        XCTAssertEqual(v0Edges.count, 3)

        var bev2: PGMeshRef?, bev3: PGMeshRef?
        XCTAssertEqual(pg_mesh_bevel_edges(cube, v0Edges, 2, 0.2, 2, &bev2, nil, nil), PG_OK)
        assertValid(bev2)
        XCTAssertEqual(pg_mesh_bevel_edges(cube, v0Edges, 3, 0.2, 3, &bev3, nil, nil), PG_OK)
        assertValid(bev3)
        pg_mesh_release(bev2)
        pg_mesh_release(bev3)

        // Collision reports maxFeasibleWidth
        let allEdges = (0..<pg_mesh_edge_count(cube)).map { pg_mesh_edges(cube)![$0].id }
        var bevFail: PGMeshRef?
        var colRemap = PGRemapTable()
        XCTAssertEqual(pg_mesh_bevel_edges(cube, allEdges, allEdges.count, 1.5, 1, &bevFail, &colRemap, nil), PG_ERR_COLLISION)
        XCTAssertNil(bevFail)
        XCTAssertGreaterThan(colRemap.maxFeasibleWidth, 0.5)
        XCTAssertLessThan(colRemap.maxFeasibleWidth, 1.0)
        pg_remap_table_free(&colRemap)

        // 4-edge junction at subdivided cube center vertex
        var subCube: PGMeshRef?
        XCTAssertEqual(pg_modifier_subdivide(cube, 1, true, 0, &subCube, nil), PG_OK)
        // Find a valence-4 vertex and bevel all 4 of its incident edges
        var v4Edges: [UInt64] = []
        for vi in 0..<pg_mesh_vertex_count(subCube) {
            let vid = pg_mesh_vertices(subCube)![vi].id
            let inc = (0..<pg_mesh_edge_count(subCube)).compactMap { ei -> UInt64? in
                let e = pg_mesh_edges(subCube)![ei]
                return (e.v0 == vid || e.v1 == vid) ? e.id : nil
            }
            if inc.count == 4 { v4Edges = inc; break }
        }
        XCTAssertEqual(v4Edges.count, 4)
        var juncFail: PGMeshRef?
        var juncDiag = PGDiagnosticList()
        XCTAssertEqual(pg_mesh_bevel_edges(subCube, v4Edges, 4, 0.05, 1, &juncFail, nil, &juncDiag), PG_OK)
        assertValid(juncFail)
        pg_mesh_release(juncFail)
        juncFail = nil
        pg_mesh_release(subCube)
        // A border edge has one face and cannot be beveled.
        guard let sheet = pg_mesh_create_plane(&uuid, 2.0, 2.0, 1, 1) else { return XCTFail("Plane failed") }
        var borderEdge = pg_mesh_edges(sheet)![0].id
        XCTAssertEqual(pg_mesh_bevel_edges(sheet, &borderEdge, 1, 0.05, 1, &juncFail, nil, &juncDiag), PG_ERR_UNSUPPORTED_JUNCTION)
        XCTAssertNil(juncFail)
        XCTAssertGreaterThan(juncDiag.count, 0)
        XCTAssertNotEqual(juncDiag.items![0].elementID, 0)
        pg_diagnostic_list_free(&juncDiag)
        pg_mesh_release(sheet)

        // 3. Delete, Fill, Bridge (valid + unequal loop rejection)
        var topF = faceIDWithNormal(cube, nx: 0, ny: 1, nz: 0)
        var openBox: PGMeshRef?
        XCTAssertEqual(pg_mesh_delete_elements(cube, PG_DOMAIN_FACE, &topF, 1, &openBox, nil, nil), PG_OK)
        assertValid(openBox)
        var orep = PGInspectionReport()
        pg_mesh_inspect(openBox, &orep)
        XCTAssertEqual(orep.boundaryEdges.count, 4)

        var filled: PGMeshRef?
        XCTAssertEqual(pg_mesh_fill_loop(openBox, orep.boundaryEdges.ids, orep.boundaryEdges.count, &filled, nil, nil), PG_OK)
        assertValid(filled)
        XCTAssertEqual(pg_mesh_signed_volume(filled), 8.0, accuracy: 1e-6)
        pg_mesh_release(filled)

        var flipShift = PGMat4d()
        flipShift.m.0 = 1; flipShift.m.5 = -1; flipShift.m.10 = -1; flipShift.m.15 = 1
        flipShift.m.13 = 4.0
        var twoOpen: PGMeshRef?
        XCTAssertEqual(pg_mesh_join_meshes(openBox, openBox, flipShift, 1, &twoOpen, nil, nil), PG_OK)
        var trep = PGInspectionReport()
        pg_mesh_inspect(twoOpen, &trep)
        var loopA: [UInt64] = [], loopB: [UInt64] = []
        for i in 0..<trep.boundaryEdges.count {
            var er = PGEdgeRecord(), vr = PGVertexRecord()
            pg_mesh_find_edge(twoOpen, trep.boundaryEdges.ids![i], &er)
            pg_mesh_find_vertex(twoOpen, er.v0, &vr)
            if vr.position.y < 2.0 { loopA.append(er.id) } else { loopB.append(er.id) }
        }
        var bridged: PGMeshRef?
        XCTAssertEqual(pg_mesh_bridge_loops(twoOpen, loopA, loopA.count, loopB, loopB.count, 1, &bridged, nil, nil), PG_OK)
        assertValid(bridged)
        pg_mesh_release(bridged)

        // Unequal loop count rejected
        var badBridge: PGMeshRef?
        XCTAssertNotEqual(pg_mesh_bridge_loops(twoOpen, loopA, 3, loopB, 4, 0, &badBridge, nil, nil), PG_OK)
        XCTAssertNil(badBridge)
        pg_inspection_report_free(&orep)
        pg_inspection_report_free(&trep)
        pg_mesh_release(twoOpen)
        pg_mesh_release(openBox)

        // 4. Split edges + Weld by distance preserving seam flags
        guard let plane2 = pg_mesh_create_plane(&uuid, 2.0, 2.0, 2, 1) else { return XCTFail("Plane2 failed") }
        defer { pg_mesh_release(plane2) }
        // Find interior edge between the 2 quads
        var midEdge: UInt64 = 0
        for i in 0..<pg_mesh_edge_count(plane2) {
            let e = pg_mesh_edges(plane2)![i]
            var v0r = PGVertexRecord(), v1r = PGVertexRecord()
            pg_mesh_find_vertex(plane2, e.v0, &v0r)
            pg_mesh_find_vertex(plane2, e.v1, &v1r)
            if abs(v0r.position.x) < 1e-6 && abs(v1r.position.x) < 1e-6 {
                midEdge = e.id
                break
            }
        }
        XCTAssertNotEqual(midEdge, 0)
        var markedPlane: PGMeshRef?
        XCTAssertEqual(pg_mesh_set_edge_flags(plane2, &midEdge, 1, UInt32(PG_EDGE_SEAM.rawValue), 0, &markedPlane, nil), PG_OK)
        var splitPlane: PGMeshRef?
        XCTAssertEqual(pg_mesh_split_edges(markedPlane, &midEdge, 1, &splitPlane, nil, nil), PG_OK)
        assertValid(splitPlane)
        XCTAssertEqual(pg_mesh_vertex_count(splitPlane), 8)

        var weldedPlane: PGMeshRef?
        var weldRemap = PGRemapTable()
        XCTAssertEqual(pg_mesh_weld_by_distance(splitPlane, nil, 0, 1e-4, &weldedPlane, &weldRemap, nil), PG_OK)
        assertValid(weldedPlane)
        XCTAssertEqual(weldRemap.mergedCount, 2)
        XCTAssertEqual(pg_mesh_vertex_count(weldedPlane), 6)
        // Seam preserved on welded edge!
        var preservedSeam = false
        for i in 0..<pg_mesh_edge_count(weldedPlane) {
            if (pg_mesh_edges(weldedPlane)![i].flags & UInt32(PG_EDGE_SEAM.rawValue)) != 0 {
                preservedSeam = true
            }
        }
        XCTAssertTrue(preservedSeam)
        pg_remap_table_free(&weldRemap)

        // Dissolve coplanar middle edge merges 2 quads into 1 quad
        var dissolved: PGMeshRef?
        var weldMidEdge: UInt64 = 0
        for i in 0..<pg_mesh_edge_count(weldedPlane) {
            if (pg_mesh_edges(weldedPlane)![i].flags & UInt32(PG_EDGE_SEAM.rawValue)) != 0 {
                weldMidEdge = pg_mesh_edges(weldedPlane)![i].id
                break
            }
        }
        XCTAssertEqual(pg_mesh_dissolve_edges(weldedPlane, &weldMidEdge, 1, &dissolved, nil, nil), PG_OK)
        assertValid(dissolved)
        XCTAssertEqual(pg_mesh_face_count(dissolved), 1)
        pg_mesh_release(dissolved)
        pg_mesh_release(weldedPlane)
        pg_mesh_release(splitPlane)
        pg_mesh_release(markedPlane)

        // 5. Separate faces + Join with negative determinant + Flip/Recalc normals
        var remM: PGMeshRef?, sepM: PGMeshRef?
        XCTAssertEqual(pg_mesh_separate_faces(cube, &topF, 1, &uuid, &remM, &sepM, nil), PG_OK)
        assertValid(remM)
        assertValid(sepM)
        XCTAssertEqual(pg_mesh_face_count(remM), 5)
        XCTAssertEqual(pg_mesh_face_count(sepM), 1)
        pg_mesh_release(remM)
        pg_mesh_release(sepM)

        var negM = makeScale(-1, 1, 1)
        negM.m.12 = 5.0
        var joinedNeg: PGMeshRef?
        XCTAssertEqual(pg_mesh_join_meshes(cube, cube, negM, 2, &joinedNeg, nil, nil), PG_OK)
        assertValid(joinedNeg)
        XCTAssertEqual(pg_mesh_signed_volume(joinedNeg), 16.0, accuracy: 1e-5)
        // Verify material slot offset applied to secondary faces
        var mat2Faces = PGIDList()
        XCTAssertEqual(pg_mesh_select_by_material(joinedNeg, 2, &mat2Faces), PG_OK)
        XCTAssertEqual(mat2Faces.count, 6)
        pg_id_list_free(&mat2Faces)
        pg_mesh_release(joinedNeg)

        var flipped: PGMeshRef?, recalc: PGMeshRef?
        XCTAssertEqual(pg_mesh_flip_normals(cube, nil, 0, &flipped, nil), PG_OK)
        XCTAssertEqual(pg_mesh_signed_volume(flipped), -8.0, accuracy: 1e-6)
        XCTAssertEqual(pg_mesh_recalculate_normals(flipped, true, &recalc, nil), PG_OK)
        XCTAssertEqual(pg_mesh_signed_volume(recalc), 8.0, accuracy: 1e-6)
        pg_mesh_release(flipped)
        pg_mesh_release(recalc)

        // 6. 100 seeded sequences of 100 valid random operations validating invariants after EVERY commit!
        var totalCommits = 0
        for seed in UInt64(1)...100 {
            var state = seed &* 6364136223846793005 &+ 1442695040888963407
            func nextRand() -> UInt64 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return state >> 33
            }

            var cur: PGMeshRef = pg_mesh_create_cube(&uuid, 2.0, 2.0, 2.0)!
            for _ in 0..<100 {
                if pg_mesh_face_count(cur) == 0 || pg_mesh_face_count(cur) > 400 {
                    pg_mesh_release(cur)
                    cur = pg_mesh_create_cube(&uuid, 2.0, 2.0, 2.0)!
                }
                let nv = pg_mesh_vertex_count(cur)
                let ne = pg_mesh_edge_count(cur)
                let nf = pg_mesh_face_count(cur)
                var nextMesh: PGMeshRef?
                var rm = PGRemapTable()
                var dg = PGDiagnosticList()
                var st = PG_ERR_INVALID_ARGUMENT

                switch nextRand() % 8 {
                case 0:
                    var fid = pg_mesh_faces(cur)![Int(nextRand() % UInt64(nf))].id
                    st = pg_mesh_extrude_region(cur, &fid, 1, 0.15, PGVec3d(x: 0, y: 0, z: 0), false, &nextMesh, &rm, &dg)
                case 1:
                    var fid = pg_mesh_faces(cur)![Int(nextRand() % UInt64(nf))].id
                    st = pg_mesh_inset_faces(cur, &fid, 1, 0.06, 0.01, &nextMesh, &rm, &dg)
                case 2:
                    let eid = pg_mesh_edges(cur)![Int(nextRand() % UInt64(ne))].id
                    st = pg_mesh_loop_cut(cur, eid, 1, 0.0, &nextMesh, &rm, &dg)
                case 3:
                    var eid = pg_mesh_edges(cur)![Int(nextRand() % UInt64(ne))].id
                    st = pg_mesh_bevel_edges(cur, &eid, 1, 0.04, 1, &nextMesh, &rm, &dg)
                case 4:
                    var vid = pg_mesh_vertices(cur)![Int(nextRand() % UInt64(nv))].id
                    let dx = Double(Int(nextRand() % 11) - 5) * 0.004
                    let dy = Double(Int(nextRand() % 11) - 5) * 0.004
                    st = pg_mesh_transform_vertices(cur, &vid, 1, makeTranslation(dx, dy, 0), PGVec3d(x: 0, y: 0, z: 0), false, 0, PG_FALLOFF_SMOOTH, &nextMesh, &rm, &dg)
                case 5:
                    st = pg_mesh_recalculate_normals(cur, true, &nextMesh, &dg)
                case 6:
                    var eid = pg_mesh_edges(cur)![Int(nextRand() % UInt64(ne))].id
                    st = pg_mesh_set_edge_flags(cur, &eid, 1, UInt32(PG_EDGE_SHARP.rawValue), 0, &nextMesh, &dg)
                default:
                    st = pg_uv_project_box(cur, nil, 0, 1.0, &nextMesh, &dg)
                }

                pg_remap_table_free(&rm)
                pg_diagnostic_list_free(&dg)
                if st == PG_OK, let nm = nextMesh {
                    assertValid(nm)
                    pg_mesh_release(cur)
                    cur = nm
                    totalCommits += 1
                } else {
                    XCTAssertNil(nextMesh)
                }
            }
            pg_mesh_release(cur)
        }
        XCTAssertGreaterThan(totalCommits, 3000)
    }

    // =========================================================================
    // T10: Modifiers (Mirror, Array, Bevel, Solidify, Catmull-Clark, Preflight)
    // =========================================================================

    func testT10ModifiersAndPreflight() {
        var uuid = testUUID
        guard let cube = pg_mesh_create_cube(&uuid, 2.0, 2.0, 2.0) else { return XCTFail("Cube failed") }
        defer { pg_mesh_release(cube) }

        // Mirror with center weld (shift +1 X so left face lies on X=0 -> 4x2x2 watertight box vol 16)
        var shifted: PGMeshRef?
        XCTAssertEqual(pg_mesh_apply_transform(cube, makeTranslation(1.0, 0, 0), &shifted, nil), PG_OK)
        var mirrored: PGMeshRef?
        XCTAssertEqual(pg_modifier_mirror(shifted, PG_AXIS_X, true, 1e-4, false, 0, &mirrored, nil), PG_OK)
        assertValid(mirrored)
        XCTAssertEqual(pg_mesh_signed_volume(mirrored), 16.0, accuracy: 1e-5)
        pg_mesh_release(mirrored)
        pg_mesh_release(shifted)

        // Array count 4 + >256 rejection
        var arrayed: PGMeshRef?
        XCTAssertEqual(
            pg_modifier_array(cube, 4, PGVec3d(x: 3, y: 0, z: 0), PGVec3d(x: 0, y: 0, z: 0), PGVec3d(x: 1, y: 1, z: 1), 0, &arrayed, nil),
            PG_OK
        )
        assertValid(arrayed)
        XCTAssertEqual(pg_mesh_face_count(arrayed), 24)
        pg_mesh_release(arrayed)

        var arrOver: PGMeshRef?
        XCTAssertEqual(
            pg_modifier_array(cube, 257, PGVec3d(x: 3, y: 0, z: 0), PGVec3d(x: 0, y: 0, z: 0), PGVec3d(x: 1, y: 1, z: 1), 0, &arrOver, nil),
            PG_ERR_LIMIT_EXCEEDED
        )
        XCTAssertNil(arrOver)

        // Bevel modifier with angle filter
        var modBevel: PGMeshRef?
        XCTAssertEqual(pg_modifier_bevel(cube, 0.15, 2, PG_BEVEL_FILTER_ANGLE, 0.5, 0, &modBevel, nil), PG_OK)
        assertValid(modBevel)
        pg_mesh_release(modBevel)

        // Solidify on open plane with rim -> watertight box vol 2.0
        guard let plane = pg_mesh_create_plane(&uuid, 2.0, 2.0, 1, 1) else { return XCTFail("Plane failed") }
        defer { pg_mesh_release(plane) }
        var solidified: PGMeshRef?
        XCTAssertEqual(pg_modifier_solidify(plane, 0.5, 0.0, true, 0, &solidified, nil), PG_OK)
        assertValid(solidified)
        XCTAssertEqual(pg_mesh_signed_volume(solidified), 2.0, accuracy: 1e-5)
        pg_mesh_release(solidified)

        // Catmull-Clark subdivide cube level 1 -> exact 24 quads, 26 verts, 48 edges
        var sub1: PGMeshRef?
        XCTAssertEqual(pg_modifier_subdivide(cube, 1, true, 0, &sub1, nil), PG_OK)
        assertValid(sub1)
        XCTAssertEqual(pg_mesh_face_count(sub1), 24)
        XCTAssertEqual(pg_mesh_vertex_count(sub1), 26)
        XCTAssertEqual(pg_mesh_edge_count(sub1), 48)
        pg_mesh_release(sub1)

        // Over-5M-triangle preflight rejection BEFORE allocation
        guard let bigGrid = pg_mesh_create_sinusoid_grid(&uuid, 100, 100, 10, 10, 0.1, 1) else {
            return XCTFail("Grid failed")
        }
        defer { pg_mesh_release(bigGrid) }
        let pfSub = pg_modifier_preflight_subdivide(bigGrid, 3, 5_000_000)
        // 20,000 tris = 60,000 corners -> level 1: 60k quads -> level 2: 240k -> level 3: 960k quads = 1.92M tris (under 5M);
        // test tight limit & array > 5M:
        XCTAssertEqual(pfSub.status, PG_OK)
        let pfOver = pg_modifier_preflight_array(bigGrid, 256, 5_000_000) // 256 * 20,000 = 5,120,000 > 5M!
        XCTAssertEqual(pfOver.status, PG_ERR_LIMIT_EXCEEDED)
        var arrOver5M: PGMeshRef?
        XCTAssertEqual(
            pg_modifier_array(bigGrid, 256, PGVec3d(x: 11, y: 0, z: 0), PGVec3d(x: 0, y: 0, z: 0), PGVec3d(x: 1, y: 1, z: 1), 5_000_000, &arrOver5M, nil),
            PG_ERR_LIMIT_EXCEEDED
        )
        XCTAssertNil(arrOver5M)
    }

    // =========================================================================
    // T12: UV Projections, Seam-based LSCM, Pinned Packing (2048² / 4px)
    // =========================================================================

    func testT12UVAuthoringUnwrapAndPacking() {
        var uuid = testUUID
        guard let cube = pg_mesh_create_cube(&uuid, 2.0, 2.0, 2.0) else { return XCTFail("Cube failed") }
        defer { pg_mesh_release(cube) }

        // Planar, Box, Cylindrical projections
        var projP: PGMeshRef?, projB: PGMeshRef?, projC: PGMeshRef?
        XCTAssertEqual(pg_uv_project_planar(cube, nil, 0, PG_AXIS_Y, 1.0, &projP, nil), PG_OK)
        XCTAssertEqual(pg_uv_project_box(cube, nil, 0, 1.0, &projB, nil), PG_OK)
        XCTAssertEqual(pg_uv_project_cylindrical(cube, nil, 0, PG_AXIS_Y, 1.0, &projC, nil), PG_OK)
        pg_mesh_release(projP)
        pg_mesh_release(projB)
        pg_mesh_release(projC)

        // Closed uncut chart MUST fail LSCM with PG_ERR_CLOSED_CHART
        var badLSCM: PGMeshRef?
        XCTAssertEqual(pg_uv_unwrap_lscm(cube, nil, 0, &badLSCM, nil), PG_ERR_CLOSED_CHART)
        XCTAssertNil(badLSCM)

        // Mark 4 top edges as seams -> 2 charts (top face + 5-face open cup)
        let topFace = faceIDWithNormal(cube, nx: 0, ny: 1, nz: 0)
        var fr = PGFaceRecord()
        XCTAssertTrue(pg_mesh_find_face(cube, topFace, &fr))
        let seamEdges = (0..<Int(fr.cornerCount)).map { pg_mesh_corners(cube)![Int(fr.cornerStart) + $0].edgeID }
        var seamed: PGMeshRef?
        XCTAssertEqual(pg_mesh_set_edge_flags(cube, seamEdges, seamEdges.count, UInt32(PG_EDGE_SEAM.rawValue), 0, &seamed, nil), PG_OK)

        var unwrapped: PGMeshRef?
        XCTAssertEqual(pg_uv_unwrap_lscm(seamed, nil, 0, &unwrapped, nil), PG_OK)

        // Pack at 2048² with 4px gutter
        var packed: PGMeshRef?
        XCTAssertEqual(pg_uv_pack_islands(unwrapped, 2048, 4, &packed, nil), PG_OK)

        var islands = PGUVIslandList()
        XCTAssertEqual(pg_uv_get_islands(packed, &islands), PG_OK)
        XCTAssertEqual(islands.count, 2)

        // Verify exact >= 4/2048 gutter between the two islands
        let i0 = islands.islands![0]
        let i1 = islands.islands![1]
        let gapX = max(Double(i0.minUV.x - i1.maxUV.x), Double(i1.minUV.x - i0.maxUV.x))
        let gapY = max(Double(i0.minUV.y - i1.maxUV.y), Double(i1.minUV.y - i0.maxUV.y))
        let expectedGutter = 4.0 / 2048.0
        XCTAssertGreaterThanOrEqual(max(gapX, gapY), expectedGutter - 1e-5)

        var analysis = PGUVAnalysis()
        XCTAssertEqual(pg_uv_analyze(packed, &analysis), PG_OK)
        XCTAssertEqual(analysis.overlappingFaces.count, 0)
        XCTAssertEqual(analysis.collapsedFaces.count, 0)
        pg_uv_analysis_free(&analysis)

        // Pin island 0 and verify it stays strictly fixed during repack!
        var pinned: PGMeshRef?
        XCTAssertEqual(pg_uv_set_pins(packed, i0.cornerIDs.ids, i0.cornerIDs.count, true, &pinned, nil), PG_OK)
        var repacked: PGMeshRef?
        XCTAssertEqual(pg_uv_pack_islands(pinned, 2048, 4, &repacked, nil), PG_OK)
        for k in 0..<i0.cornerIDs.count {
            let cid = i0.cornerIDs.ids![k]
            // Find matching corner in pinned & repacked
            var uvBefore = PGVec2f(), uvAfter = PGVec2f()
            for ci in 0..<pg_mesh_corner_count(pinned) {
                if pg_mesh_corners(pinned)![ci].id == cid { uvBefore = pg_mesh_corners(pinned)![ci].uv }
                if pg_mesh_corners(repacked)![ci].id == cid { uvAfter = pg_mesh_corners(repacked)![ci].uv }
            }
            XCTAssertEqual(uvBefore.x, uvAfter.x, accuracy: 1e-6)
            XCTAssertEqual(uvBefore.y, uvAfter.y, accuracy: 1e-6)
        }

        // Impossible pinned packing (island 0 scaled to occupy full [0,1]^2) -> PG_ERR_INSUFFICIENT_UV_ROOM
        let sx = 1.0 / max(Float(0.01), i0.maxUV.x - i0.minUV.x)
        let sy = 1.0 / max(Float(0.01), i0.maxUV.y - i0.minUV.y)
        var fullCover: PGMeshRef?
        XCTAssertEqual(
            pg_uv_transform_corners(pinned, i0.cornerIDs.ids, i0.cornerIDs.count,
                                    PGVec2f(x: -i0.minUV.x * sx, y: -i0.minUV.y * sy),
                                    0, PGVec2f(x: sx, y: sy), PGVec2f(x: 0, y: 0), &fullCover, nil),
            PG_OK
        )
        let hashBeforeFail = meshHash(fullCover!)
        var failedPack: PGMeshRef?
        XCTAssertEqual(pg_uv_pack_islands(fullCover, 2048, 4, &failedPack, nil), PG_ERR_INSUFFICIENT_UV_ROOM)
        XCTAssertNil(failedPack)
        XCTAssertEqual(meshHash(fullCover!), hashBeforeFail)

        pg_uv_island_list_free(&islands)
        pg_mesh_release(fullCover)
        pg_mesh_release(repacked)
        pg_mesh_release(pinned)
        pg_mesh_release(packed)
        pg_mesh_release(unwrapped)
        pg_mesh_release(seamed)
    }

    // =========================================================================
    // T14: Sculpt Engine on 50,000-Triangle Grid
    // =========================================================================

    func testT14SculptEngineOn50kGrid() {
        var uuid = testUUID

        // Non-triangulated cube must be rejected by sculpt_session_begin
        guard let cube = pg_mesh_create_cube(&uuid, 2, 2, 2) else { return XCTFail("Cube failed") }
        defer { pg_mesh_release(cube) }
        var badSess: PGSculptSessionRef?
        XCTAssertEqual(pg_sculpt_session_begin(cube, &badSess, nil), PG_ERR_UNSUPPORTED_OPERATION)
        XCTAssertNil(badSess)

        // Create 50,000-triangle sinusoid grid (250 x 100 quads * 2 tris)
        guard let grid = pg_mesh_create_sinusoid_grid(&uuid, 250, 100, 10.0, 4.0, 0.05, 421) else {
            return XCTFail("50k grid failed")
        }
        defer { pg_mesh_release(grid) }
        XCTAssertEqual(pg_mesh_face_count(grid), 50_000)
        let origHash = meshHash(grid)

        // Cancel test: strokes then cancel leaves original mesh bytes identical
        var cancelSess: PGSculptSessionRef?
        XCTAssertEqual(pg_sculpt_session_begin(grid, &cancelSess, nil), PG_OK)
        let cancelPts = [PGVec3d(x: 0, y: 0, z: -0.5), PGVec3d(x: 0, y: 0, z: 0.5)]
        let cancelNrm = [PGVec3d(x: 0, y: 1, z: 0), PGVec3d(x: 0, y: 1, z: 0)]
        let cancelPrs = [1.0, 1.0]
        XCTAssertEqual(
            pg_sculpt_session_stroke(cancelSess, PG_BRUSH_DRAW, cancelPts, cancelNrm, cancelPrs, 2, 0.5, 0.5, true, false, PGVec3d(x: 0, y: -1, z: 0), false, nil),
            PG_OK
        )
        pg_sculpt_session_cancel(cancelSess)
        XCTAssertEqual(meshHash(grid), origHash)

        // Full 5-brush session with X symmetry & symmetry-plane double-displacement check
        var sess: PGSculptSessionRef?
        XCTAssertEqual(pg_sculpt_session_begin(grid, &sess, nil), PG_OK)

        // Draw stroke centered on X=0 with symmetryX=true
        XCTAssertEqual(
            pg_sculpt_session_stroke(sess, PG_BRUSH_DRAW, cancelPts, cancelNrm, cancelPrs, 2, 0.5, 0.5, true, false, PGVec3d(x: 0, y: -1, z: 0), false, nil),
            PG_OK
        )
        guard let snapDraw = pg_sculpt_session_snapshot(sess) else { return XCTFail("Snapshot failed") }
        var maxCenterDY = -1e9
        var maxNearDY = -1e9
        let vOrig = pg_mesh_vertices(grid)!
        let vSnap = pg_mesh_vertices(snapDraw)!
        for i in 0..<pg_mesh_vertex_count(snapDraw) {
            if abs(vSnap[i].position.z) < 0.05 {
                let dy = vSnap[i].position.y - vOrig[i].position.y
                if abs(vSnap[i].position.x) < 1e-5 {
                    maxCenterDY = max(maxCenterDY, dy)
                } else if abs(vSnap[i].position.x) < 0.06 {
                    maxNearDY = max(maxNearDY, dy)
                }
            }
        }
        XCTAssertGreaterThan(maxCenterDY, 0.01)
        XCTAssertLessThan(maxCenterDY, maxNearDY * 1.15, "Symmetry plane vertices must not be double-displaced")
        pg_mesh_release(snapDraw)

        // Mask brush protects masked region from subsequent Draw
        // Place dab directly on an actual grid vertex near (2, y, 0) so center weight == 1.0 -> mask == 1.0
        let vGridPtr = pg_mesh_vertices(grid)!
        var maskCenter = PGVec3d(x: 2.0, y: 0, z: 0)
        var bestDistSq = Double.greatestFiniteMagnitude
        for i in 0..<pg_mesh_vertex_count(grid) {
            let p = vGridPtr[i].position
            let d2 = (p.x - 2.0) * (p.x - 2.0) + p.z * p.z
            if d2 < bestDistSq {
                bestDistSq = d2
                maskCenter = p
            }
        }
        let maskPts = [maskCenter]
        let maskNrm = [PGVec3d(x: 0, y: 1, z: 0)]
        let maskPrs = [1.0]
        XCTAssertEqual(
            pg_sculpt_session_stroke(sess, PG_BRUSH_MASK, maskPts, maskNrm, maskPrs, 1, 0.5, 1.0, false, false, PGVec3d(x: 0, y: -1, z: 0), false, nil),
            PG_OK
        )
        guard let afterMask = pg_sculpt_session_snapshot(sess) else { return XCTFail("Mask snap failed") }
        XCTAssertEqual(
            pg_sculpt_session_stroke(sess, PG_BRUSH_DRAW, maskPts, maskNrm, maskPrs, 1, 0.5, 0.8, false, false, PGVec3d(x: 0, y: -1, z: 0), false, nil),
            PG_OK
        )
        guard let afterMaskedDraw = pg_sculpt_session_snapshot(sess) else { return XCTFail("After mask draw snap failed") }
        // Vertex closest to (2,0,0) has mask == 1.0 and must NOT move!
        let mV0 = pg_mesh_vertices(afterMask)!
        let mV1 = pg_mesh_vertices(afterMaskedDraw)!
        var foundFullyMasked = false
        for i in 0..<pg_mesh_vertex_count(afterMask) {
            if mV0[i].mask >= 1.0 - 1e-6 {
                foundFullyMasked = true
                XCTAssertEqual(mV0[i].position.y, mV1[i].position.y, accuracy: 1e-9)
            }
        }
        XCTAssertTrue(foundFullyMasked)
        pg_mesh_release(afterMask)
        pg_mesh_release(afterMaskedDraw)

        // Smooth, Inflate, Grab brushes
        XCTAssertEqual(pg_sculpt_session_stroke(sess, PG_BRUSH_SMOOTH, cancelPts, cancelNrm, cancelPrs, 2, 0.5, 0.5, true, false, PGVec3d(x: 0, y: -1, z: 0), false, nil), PG_OK)
        XCTAssertEqual(pg_sculpt_session_stroke(sess, PG_BRUSH_INFLATE, cancelPts, cancelNrm, cancelPrs, 2, 0.5, 0.3, true, false, PGVec3d(x: 0, y: -1, z: 0), false, nil), PG_OK)
        let grabPts = [PGVec3d(x: -2.0, y: 0.0, z: 0.0), PGVec3d(x: -2.0, y: 0.25, z: 0.0)]
        XCTAssertEqual(pg_sculpt_session_stroke(sess, PG_BRUSH_GRAB, grabPts, cancelNrm, cancelPrs, 2, 0.5, 0.5, true, false, PGVec3d(x: 0, y: -1, z: 0), false, nil), PG_OK)

        var sculpted: PGMeshRef?
        XCTAssertEqual(pg_sculpt_session_finish(sess, &sculpted, nil), PG_OK)
        assertValid(sculpted)
        XCTAssertEqual(pg_mesh_vertex_count(sculpted), pg_mesh_vertex_count(grid))
        XCTAssertEqual(pg_mesh_edge_count(sculpted), pg_mesh_edge_count(grid))
        XCTAssertEqual(pg_mesh_face_count(sculpted), pg_mesh_face_count(grid))

        // Mask invert & clear
        var invMask: PGMeshRef?, clrMask: PGMeshRef?
        XCTAssertEqual(pg_mesh_mask_invert(sculpted, &invMask), PG_OK)
        XCTAssertEqual(pg_mesh_mask_clear(invMask, &clrMask), PG_OK)
        XCTAssertEqual(pg_mesh_vertices(clrMask)![0].mask, 0.0)
        pg_mesh_release(clrMask)
        pg_mesh_release(invMask)
        pg_mesh_release(sculpted)
    }

    // =========================================================================
    // DOC-01 / DOC-02: Binary .mpmesh Round-Trip & Fuzz Hardening
    // =========================================================================

    func testMPMeshCodecAndFuzz() {
        var uuid = testUUID
        guard let cube = pg_mesh_create_cube(&uuid, 2.0, 3.0, 4.0) else { return XCTFail("Cube failed") }
        defer { pg_mesh_release(cube) }

        var buf = PGByteBuffer()
        XCTAssertEqual(pg_mesh_encode_mpmesh(cube, &buf, nil), PG_OK)
        defer { pg_byte_buffer_free(&buf) }
        XCTAssertGreaterThan(buf.size, 40)

        // Round-trip identical hash & UUID & nextElementID
        var decoded: PGMeshRef?
        XCTAssertEqual(pg_mesh_decode_mpmesh(buf.data, buf.size, false, &decoded, nil), PG_OK)
        assertValid(decoded)
        XCTAssertEqual(meshHash(decoded!), meshHash(cube))
        var decUUID = [UInt8](repeating: 0, count: 16)
        pg_mesh_get_uuid(decoded, &decUUID)
        XCTAssertEqual(decUUID, testUUID)
        XCTAssertEqual(pg_mesh_get_next_element_id(decoded), pg_mesh_get_next_element_id(cube))
        pg_mesh_release(decoded)

        let rawBytes = Array(UnsafeBufferPointer(start: buf.data, count: buf.size))
        var badMesh: PGMeshRef?

        // 1. Truncated header
        XCTAssertEqual(pg_mesh_decode_mpmesh(rawBytes, 16, false, &badMesh, nil), PG_ERR_MALFORMED_BINARY)
        XCTAssertNil(badMesh)

        // 2. Bad magic
        var badMagic = rawBytes
        badMagic[0] = 0x00
        XCTAssertEqual(pg_mesh_decode_mpmesh(badMagic, badMagic.count, false, &badMesh, nil), PG_ERR_MALFORMED_BINARY)

        // 3. Unsupported schema version
        var badVer = rawBytes
        badVer[4] = 99
        XCTAssertEqual(pg_mesh_decode_mpmesh(badVer, badVer.count, false, &badMesh, nil), PG_ERR_MALFORMED_BINARY)

        // 4. Integer overflow in count * stride (section 0 count = UINT64_MAX at offset 40 + 16)
        var overflowBuf = rawBytes
        for i in 0..<8 { overflowBuf[40 + 16 + i] = 0xFF }
        XCTAssertEqual(pg_mesh_decode_mpmesh(overflowBuf, overflowBuf.count, false, &badMesh, nil), PG_ERR_OVERFLOW)

        // 5. Overlapping sections (copy section 0 offset into section 1 offset)
        var overlapBuf = rawBytes
        for i in 0..<8 { overlapBuf[40 + 32 + 8 + i] = overlapBuf[40 + 8 + i] }
        XCTAssertEqual(pg_mesh_decode_mpmesh(overlapBuf, overlapBuf.count, false, &badMesh, nil), PG_ERR_MALFORMED_BINARY)

        // 6. Unaligned section offset
        var unaligned = rawBytes
        unaligned[40 + 8] |= 1
        XCTAssertEqual(pg_mesh_decode_mpmesh(unaligned, unaligned.count, false, &badMesh, nil), PG_ERR_MALFORMED_BINARY)

        // 7. Truncated payload
        XCTAssertEqual(pg_mesh_decode_mpmesh(rawBytes, rawBytes.count - 12, false, &badMesh, nil), PG_ERR_MALFORMED_BINARY)
    }

    // =========================================================================
    // V1.3: Booleans & Bisect
    // =========================================================================

    func testQ08BooleanTriangulationDoesNotChangePlanarBevelWidth() throws {
        let box = try XCTUnwrap(pg_mesh_create_cube(nil, 2, 2, 2))
        defer { pg_mesh_release(box) }
        let cutter = try XCTUnwrap(pg_mesh_create_cube(nil, 1, 1, 1))
        defer { pg_mesh_release(cutter) }
        var cut: PGMeshRef?
        XCTAssertEqual(pg_mesh_boolean(box, cutter, makeTranslation(1, 0, 0), PG_BOOL_DIFFERENCE, &cut, nil), PG_OK)
        let recess = try XCTUnwrap(cut)
        defer { pg_mesh_release(recess) }
        var chamfer: PGMeshRef?
        XCTAssertEqual(pg_modifier_bevel(recess, 0.05, 1, PG_BEVEL_FILTER_ANGLE, .pi / 6,
                                         100_000, &chamfer, nil), PG_OK)
        let result = try XCTUnwrap(chamfer)
        defer { pg_mesh_release(result) }
        assertValid(result)
        XCTAssertEqual(pg_mesh_signed_volume(recess), 7.5, accuracy: 1e-8)
        XCTAssertEqual(pg_mesh_signed_volume(result), 7.4725, accuracy: 1e-8)
        let vertices = UnsafeBufferPointer(start: pg_mesh_vertices(result), count: pg_mesh_vertex_count(result))
        // Each concave corner of the recess has both in-plane offsets of exactly 50 mm.
        let corners = vertices.filter {
            abs($0.position.x - 1) < 1e-8 && abs(abs($0.position.y) - 0.55) < 1e-8 &&
            abs(abs($0.position.z) - 0.55) < 1e-8
        }
        XCTAssertEqual(corners.count, 4)
    }

    func testV13BooleansAndBisect() {
        var uuid = testUUID
        guard let cube2 = pg_mesh_create_cube(&uuid, 2.0, 2.0, 2.0),
              let cube1 = pg_mesh_create_cube(&uuid, 1.0, 1.0, 1.0) else {
            return XCTFail("Failed to create test cubes")
        }
        defer {
            pg_mesh_release(cube2)
            pg_mesh_release(cube1)
        }

        // Offset 1m cube to +X face of 2m cube -> overlap box is [0.5, 1.0] x [-0.5, 0.5]^2 => vol = 0.5 m^3
        let offsetX = makeTranslation(1.0, 0.0, 0.0)

        // 1. Difference: 2m cube minus offset 1m cube -> recess carved into +X face, volume = 8.0 - 0.5 = 7.5 m^3
        var diffMesh: PGMeshRef?
        var diffDiag = PGDiagnosticList()
        XCTAssertEqual(pg_mesh_boolean(cube2, cube1, offsetX, PG_BOOL_DIFFERENCE, &diffMesh, &diffDiag), PG_OK)
        pg_diagnostic_list_free(&diffDiag)
        assertValid(diffMesh)
        if let diffMesh {
            var rep = PGInspectionReport()
            XCTAssertEqual(pg_mesh_inspect(diffMesh, &rep), PG_OK)
            XCTAssertTrue(rep.isWatertight, "Boolean Difference must be watertight")
            XCTAssertEqual(rep.signedVolume, 7.5, accuracy: 0.05)
            pg_inspection_report_free(&rep)
            pg_mesh_release(diffMesh)
        }

        // 2. Union: 8.0 + 1.0 - 0.5 = 8.5 m^3
        var unionMesh: PGMeshRef?
        var unionDiag = PGDiagnosticList()
        XCTAssertEqual(pg_mesh_boolean(cube2, cube1, offsetX, PG_BOOL_UNION, &unionMesh, &unionDiag), PG_OK)
        pg_diagnostic_list_free(&unionDiag)
        assertValid(unionMesh)
        if let unionMesh {
            var rep = PGInspectionReport()
            XCTAssertEqual(pg_mesh_inspect(unionMesh, &rep), PG_OK)
            XCTAssertTrue(rep.isWatertight, "Boolean Union must be watertight")
            XCTAssertEqual(rep.signedVolume, 8.5, accuracy: 0.05)
            pg_inspection_report_free(&rep)
            pg_mesh_release(unionMesh)
        }

        // 3. Intersection: 0.5 m^3
        var interMesh: PGMeshRef?
        var interDiag = PGDiagnosticList()
        XCTAssertEqual(pg_mesh_boolean(cube2, cube1, offsetX, PG_BOOL_INTERSECTION, &interMesh, &interDiag), PG_OK)
        pg_diagnostic_list_free(&interDiag)
        assertValid(interMesh)
        if let interMesh {
            var rep = PGInspectionReport()
            XCTAssertEqual(pg_mesh_inspect(interMesh, &rep), PG_OK)
            XCTAssertTrue(rep.isWatertight, "Boolean Intersection must be watertight")
            XCTAssertEqual(rep.signedVolume, 0.5, accuracy: 0.05)
            pg_inspection_report_free(&rep)
            pg_mesh_release(interMesh)
        }

        // 4. Coplanar-face stress test: two overlapping 2m cubes offset by (1, 0, 0) sharing y=+-1 and z=+-1 faces
        var coplUnion: PGMeshRef?
        XCTAssertEqual(pg_mesh_boolean(cube2, cube2, offsetX, PG_BOOL_UNION, &coplUnion, nil), PG_OK)
        assertValid(coplUnion)
        if let coplUnion {
            var rep = PGInspectionReport()
            XCTAssertEqual(pg_mesh_inspect(coplUnion, &rep), PG_OK)
            XCTAssertTrue(rep.isWatertight, "Coplanar Boolean Union must be watertight")
            XCTAssertEqual(rep.signedVolume, 12.0, accuracy: 0.05)
            pg_inspection_report_free(&rep)
            pg_mesh_release(coplUnion)
        }
        var coplDiff: PGMeshRef?
        XCTAssertEqual(pg_mesh_boolean(cube2, cube2, offsetX, PG_BOOL_DIFFERENCE, &coplDiff, nil), PG_OK)
        assertValid(coplDiff)
        if let coplDiff {
            var rep = PGInspectionReport()
            XCTAssertEqual(pg_mesh_inspect(coplDiff, &rep), PG_OK)
            XCTAssertTrue(rep.isWatertight, "Coplanar Boolean Difference must be watertight")
            XCTAssertEqual(rep.signedVolume, 4.0, accuracy: 0.05)
            pg_inspection_report_free(&rep)
            pg_mesh_release(coplDiff)
        }
        var coplInter: PGMeshRef?
        XCTAssertEqual(pg_mesh_boolean(cube2, cube2, offsetX, PG_BOOL_INTERSECTION, &coplInter, nil), PG_OK)
        assertValid(coplInter)
        if let coplInter {
            var rep = PGInspectionReport()
            XCTAssertEqual(pg_mesh_inspect(coplInter, &rep), PG_OK)
            XCTAssertTrue(rep.isWatertight, "Coplanar Boolean Intersection must be watertight")
            XCTAssertEqual(rep.signedVolume, 4.0, accuracy: 0.05)
            pg_inspection_report_free(&rep)
            pg_mesh_release(coplInter)
        }

        // Cube minus UV sphere (curved non-planar intersection)
        if let cutterSphere = pg_mesh_create_uv_sphere(&uuid, 0.75, 16, 8) {
            defer { pg_mesh_release(cutterSphere) }
            var carvedCube: PGMeshRef?
            XCTAssertEqual(pg_mesh_boolean(cube2, cutterSphere, makeTranslation(0.9, 0.0, 0.0), PG_BOOL_DIFFERENCE, &carvedCube, nil), PG_OK)
            assertValid(carvedCube)
            if let carvedCube {
                var rep = PGInspectionReport()
                XCTAssertEqual(pg_mesh_inspect(carvedCube, &rep), PG_OK)
                XCTAssertTrue(rep.isWatertight, "Cube minus sphere must be watertight")
                XCTAssertLessThan(rep.signedVolume, 7.6)
                XCTAssertGreaterThan(rep.signedVolume, 6.5)
                pg_inspection_report_free(&rep)
                pg_mesh_release(carvedCube)
            }
        }

        // 5. Bisect: cut 2m cube in half along x = 0 with fillCap = true -> exact 4.0 m^3 signed volume
        var halfCube: PGMeshRef?
        var bisectDiag = PGDiagnosticList()
        XCTAssertEqual(
            pg_mesh_bisect(
                cube2,
                PGVec3d(x: 0, y: 0, z: 0),
                PGVec3d(x: 1, y: 0, z: 0),
                true,   // clearInner (x < 0)
                false,  // clearOuter (keep x >= 0)
                true,   // fillCap
                &halfCube,
                &bisectDiag
            ),
            PG_OK
        )
        pg_diagnostic_list_free(&bisectDiag)
        assertValid(halfCube)
        if let halfCube {
            var rep = PGInspectionReport()
            XCTAssertEqual(pg_mesh_inspect(halfCube, &rep), PG_OK)
            XCTAssertTrue(rep.isWatertight, "Capped bisected cube must be watertight")
            XCTAssertEqual(rep.signedVolume, 4.0, accuracy: 1e-4)
            pg_inspection_report_free(&rep)
            pg_mesh_release(halfCube)
        }

        // 6. Bisect knife-only (keep both sides, no clear) -> preserves 8.0 m^3 volume & adds split faces
        var knifedCube: PGMeshRef?
        XCTAssertEqual(
            pg_mesh_bisect(
                cube2,
                PGVec3d(x: 0, y: 0, z: 0),
                PGVec3d(x: 0, y: 1, z: 0),
                false,
                false,
                false,
                &knifedCube,
                nil
            ),
            PG_OK
        )
        assertValid(knifedCube)
        if let knifedCube {
            XCTAssertGreaterThan(pg_mesh_face_count(knifedCube), pg_mesh_face_count(cube2))
            XCTAssertEqual(pg_mesh_signed_volume(knifedCube), 8.0, accuracy: 1e-4)
            pg_mesh_release(knifedCube)
        }
    }

    // =========================================================================
    // V1.3: Curve Sweep, Lathe & 2D Polygon Extrusion
    // =========================================================================

    func testV13CurvesLatheAnd2DExtrude() {
        var uuid = testUUID

        // 1. Curve Sweep along a 3D S-curve with circular profile & capped ends
        var sCurve: [PGVec3d] = []
        for i in 0...16 {
            let t = Double(i) / 16.0
            let x = (t - 0.5) * 4.0
            let y = sin(t * 2.0 * Double.pi) * 0.6
            let z = cos(t * Double.pi) * 0.4
            sCurve.append(PGVec3d(x: x, y: y, z: z))
        }
        guard let sweepMesh = pg_mesh_create_curve_sweep(&uuid, sCurve, sCurve.count, false, nil, 0, 0.15, 12, true) else {
            return XCTFail("Curve sweep failed")
        }
        defer { pg_mesh_release(sweepMesh) }
        assertValid(sweepMesh)
        var sweepRep = PGInspectionReport()
        XCTAssertEqual(pg_mesh_inspect(sweepMesh, &sweepRep), PG_OK)
        XCTAssertTrue(sweepRep.isWatertight, "Capped curve sweep must be watertight")
        XCTAssertGreaterThan(sweepRep.signedVolume, 0.1)
        pg_inspection_report_free(&sweepRep)

        // Closed curve sweep with custom square profile
        var loopPath: [PGVec3d] = []
        for i in 0..<24 {
            let a = Double(i) * 2.0 * Double.pi / 24.0
            loopPath.append(PGVec3d(x: cos(a) * 1.2, y: sin(a * 2.0) * 0.15, z: sin(a) * 1.2))
        }
        let sqProfile: [PGVec2f] = [
            PGVec2f(x: -0.1, y: -0.1), PGVec2f(x: 0.1, y: -0.1),
            PGVec2f(x: 0.1, y: 0.1),  PGVec2f(x: -0.1, y: 0.1)
        ]
        guard let closedSweep = pg_mesh_create_curve_sweep(&uuid, loopPath, loopPath.count, true, sqProfile, sqProfile.count, 0.1, 8, false) else {
            return XCTFail("Closed curve sweep failed")
        }
        defer { pg_mesh_release(closedSweep) }
        assertValid(closedSweep)
        XCTAssertGreaterThan(pg_mesh_signed_volume(closedSweep), 0.1)

        // 2. Rotational Lathe chalice / vase with r=0 pole closure at bottom & top
        let vaseProfile: [PGVec2f] = [
            PGVec2f(x: 0.0,  y: 0.0),
            PGVec2f(x: 0.45, y: 0.0),
            PGVec2f(x: 0.18, y: 0.35),
            PGVec2f(x: 0.55, y: 0.95),
            PGVec2f(x: 0.40, y: 1.5),
            PGVec2f(x: 0.0,  y: 1.5)
        ]
        guard let latheMesh = pg_mesh_create_lathe(&uuid, vaseProfile, vaseProfile.count, 24, 2.0 * Double.pi, true) else {
            return XCTFail("Lathe failed")
        }
        defer { pg_mesh_release(latheMesh) }
        assertValid(latheMesh)
        var latheRep = PGInspectionReport()
        XCTAssertEqual(pg_mesh_inspect(latheMesh, &latheRep), PG_OK)
        XCTAssertTrue(latheRep.isWatertight, "Closed pole lathe must be watertight")
        let fullLatheVol = latheRep.signedVolume
        XCTAssertGreaterThan(fullLatheVol, 0.2)
        pg_inspection_report_free(&latheRep)

        // Partial lathe (180 degrees with caps)
        guard let partialLathe = pg_mesh_create_lathe(&uuid, vaseProfile, vaseProfile.count, 16, Double.pi, true) else {
            return XCTFail("Partial lathe failed")
        }
        defer { pg_mesh_release(partialLathe) }
        assertValid(partialLathe)
        XCTAssertEqual(pg_mesh_signed_volume(partialLathe), fullLatheVol * 0.5, accuracy: 0.05)

        // 3. 2D Polygon Extrusion with Bevel (letter 'L' + letter 'O' with hole)
        let letterL: [PGVec2f] = [
            PGVec2f(x: 0.0, y: 0.0), PGVec2f(x: 1.0, y: 0.0),
            PGVec2f(x: 1.0, y: 0.3), PGVec2f(x: 0.3, y: 0.3),
            PGVec2f(x: 0.3, y: 1.4), PGVec2f(x: 0.0, y: 1.4)
        ]
        let lCounts: [UInt32] = [UInt32(letterL.count)]
        var extrudedL: PGMeshRef?
        var extDiag = PGDiagnosticList()
        XCTAssertEqual(pg_mesh_extrude_2d_polygons(&uuid, letterL, letterL.count, lCounts, 1, 0.4, 0.05, &extrudedL, &extDiag), PG_OK)
        pg_diagnostic_list_free(&extDiag)
        assertValid(extrudedL)
        if let extrudedL {
            var rep = PGInspectionReport()
            XCTAssertEqual(pg_mesh_inspect(extrudedL, &rep), PG_OK)
            XCTAssertTrue(rep.isWatertight, "Extruded beveled letter must be watertight")
            XCTAssertGreaterThan(rep.signedVolume, 0.15)
            pg_inspection_report_free(&rep)
            pg_mesh_release(extrudedL)
        }

        // Letter 'O' (outer CCW square + inner CW hole square) with bevel
        let letterO: [PGVec2f] = [
            // Outer
            PGVec2f(x: 0.0, y: 0.0), PGVec2f(x: 1.2, y: 0.0),
            PGVec2f(x: 1.2, y: 1.2), PGVec2f(x: 0.0, y: 1.2),
            // Inner hole
            PGVec2f(x: 0.35, y: 0.35), PGVec2f(x: 0.35, y: 0.85),
            PGVec2f(x: 0.85, y: 0.85), PGVec2f(x: 0.85, y: 0.35)
        ]
        let oCounts: [UInt32] = [4, 4]
        var extrudedO: PGMeshRef?
        XCTAssertEqual(pg_mesh_extrude_2d_polygons(&uuid, letterO, letterO.count, oCounts, 2, 0.5, 0.04, &extrudedO, nil), PG_OK)
        assertValid(extrudedO)
        if let extrudedO {
            var rep = PGInspectionReport()
            XCTAssertEqual(pg_mesh_inspect(extrudedO, &rep), PG_OK)
            XCTAssertTrue(rep.isWatertight, "Extruded holed glyph must be watertight")
            // Expected area ~ (1.44 - 0.25) = 1.19, depth 0.5 -> ~0.55..0.60 with bevel
            XCTAssertGreaterThan(rep.signedVolume, 0.45)
            XCTAssertLessThan(rep.signedVolume, 0.65)
            pg_inspection_report_free(&rep)
            pg_mesh_release(extrudedO)
        }
    }

    // =========================================================================
    // V1.3: SDF Voxel Remesh & Garland-Heckbert QEM Decimation
    // =========================================================================

    func testV13VoxelRemeshAndQEMDecimate() {
        var uuid = testUUID

        // 1. Voxel Remesh of a 2m cube -> watertight manifold Surface Nets mesh with accurate volume
        guard let cube = pg_mesh_create_cube(&uuid, 2.0, 2.0, 2.0) else {
            return XCTFail("Cube failed")
        }
        defer { pg_mesh_release(cube) }

        var remeshedCube: PGMeshRef?
        var remeshDiag = PGDiagnosticList()
        XCTAssertEqual(pg_mesh_voxel_remesh(cube, 0.15, 64, &remeshedCube, &remeshDiag), PG_OK)
        pg_diagnostic_list_free(&remeshDiag)
        assertValid(remeshedCube)
        if let remeshedCube {
            var rep = PGInspectionReport()
            XCTAssertEqual(pg_mesh_inspect(remeshedCube, &rep), PG_OK)
            XCTAssertTrue(rep.isWatertight, "Voxel-remeshed cube must be watertight")
            XCTAssertGreaterThan(pg_mesh_face_count(remeshedCube), 50)
            XCTAssertEqual(rep.signedVolume, 8.0, accuracy: 0.6)
            pg_inspection_report_free(&rep)
            pg_mesh_release(remeshedCube)
        }

        // Voxel Remesh of a UV sphere
        guard let sphere = pg_mesh_create_uv_sphere(&uuid, 1.0, 32, 16) else {
            return XCTFail("Sphere failed")
        }
        defer { pg_mesh_release(sphere) }
        let origSphereVol = pg_mesh_signed_volume(sphere)

        var remeshedSphere: PGMeshRef?
        XCTAssertEqual(pg_mesh_voxel_remesh(sphere, 0.14, 64, &remeshedSphere, nil), PG_OK)
        assertValid(remeshedSphere)
        if let remeshedSphere {
            var rep = PGInspectionReport()
            XCTAssertEqual(pg_mesh_inspect(remeshedSphere, &rep), PG_OK)
            XCTAssertTrue(rep.isWatertight, "Voxel-remeshed sphere must be watertight")
            XCTAssertEqual(rep.signedVolume, origSphereVol, accuracy: origSphereVol * 0.12)
            pg_inspection_report_free(&rep)
            pg_mesh_release(remeshedSphere)
        }

        // 2. QEM Decimation of 32x16 UV sphere at targetRatio = 0.25
        // Original UV sphere has 32*16 = 512 polygons -> 960 triangles
        let origDisp = pg_mesh_triangulate_display(sphere, nil)
        let origTriCount = pg_display_mesh_index_count(origDisp) / 3
        pg_display_mesh_release(origDisp)

        var decimated: PGMeshRef?
        var decDiag = PGDiagnosticList()
        XCTAssertEqual(pg_mesh_decimate_qem(sphere, 0.25, true, &decimated, &decDiag), PG_OK)
        pg_diagnostic_list_free(&decDiag)
        assertValid(decimated)
        if let decimated {
            let decFaceCount = pg_mesh_face_count(decimated)
            // Face count reduced by ~75%
            XCTAssertLessThanOrEqual(decFaceCount, Int(Double(origTriCount) * 0.30))
            XCTAssertGreaterThanOrEqual(decFaceCount, Int(Double(origTriCount) * 0.20))

            var rep = PGInspectionReport()
            XCTAssertEqual(pg_mesh_inspect(decimated, &rep), PG_OK)
            XCTAssertTrue(rep.isWatertight, "Decimated closed sphere must remain watertight")
            XCTAssertEqual(rep.signedVolume, origSphereVol, accuracy: origSphereVol * 0.05)
            pg_inspection_report_free(&rep)
            pg_mesh_release(decimated)
        }

        // QEM Decimation on open subdivided plane with preserveBoundaries = true
        guard let plane = pg_mesh_create_plane(&uuid, 4.0, 4.0, 12, 12) else {
            return XCTFail("Plane failed")
        }
        defer { pg_mesh_release(plane) }
        var decPlane: PGMeshRef?
        XCTAssertEqual(pg_mesh_decimate_qem(plane, 0.30, true, &decPlane, nil), PG_OK)
        assertValid(decPlane)
        if let decPlane {
            XCTAssertLessThan(pg_mesh_face_count(decPlane), 120)
            let b = pg_mesh_bounds(decPlane)
            XCTAssertEqual(b.max.x - b.min.x, 4.0, accuracy: 1e-4)
            XCTAssertEqual(b.max.z - b.min.z, 4.0, accuracy: 1e-4)
            pg_mesh_release(decPlane)
        }
    }

    // =========================================================================
    // V1.3: High-to-Low Texture Baking (Normal, AO, Curvature, Height)
    // =========================================================================

    func testV13HighToLowBakeMaps() {
        var uuid = testUUID

        // Low-poly target: clean UV sphere (16x8) of radius 1.0
        guard let lowSphere = pg_mesh_create_uv_sphere(&uuid, 1.0, 16, 8) else {
            return XCTFail("Low sphere failed")
        }
        defer { pg_mesh_release(lowSphere) }

        // High-poly source: 48x24 UV sphere with sinusoidal radial bumps/crevices!
        guard let baseHigh = pg_mesh_create_uv_sphere(&uuid, 1.0, 48, 24) else {
            return XCTFail("High sphere failed")
        }
        defer { pg_mesh_release(baseHigh) }

        // Displace high-poly vertices into bumps/grooves by building from raw
        let hvCount = pg_mesh_vertex_count(baseHigh)
        let hvPtr = pg_mesh_vertices(baseHigh)!
        var vIDToIdx: [UInt64: UInt32] = [:]
        vIDToIdx.reserveCapacity(hvCount)
        var bumpedPos: [PGVec3d] = []
        bumpedPos.reserveCapacity(hvCount)
        for i in 0..<hvCount {
            let v = hvPtr[i]
            vIDToIdx[v.id] = UInt32(i)
            let p = v.position
            let len = max(1e-9, sqrt(p.x * p.x + p.y * p.y + p.z * p.z))
            let nx = p.x / len, ny = p.y / len, nz = p.z / len
            let bump = 0.12 * sin(nx * 10.0) * cos(ny * 10.0) + 0.06 * sin(nz * 12.0)
            let r = 1.0 + bump
            bumpedPos.append(PGVec3d(x: nx * r, y: ny * r, z: nz * r))
        }
        let hfCount = pg_mesh_face_count(baseHigh)
        let hfPtr = pg_mesh_faces(baseHigh)!
        let hcPtr = pg_mesh_corners(baseHigh)!
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        faceCounts.reserveCapacity(hfCount)
        for fi in 0..<hfCount {
            let f = hfPtr[fi]
            faceCounts.append(f.cornerCount)
            for k in 0..<Int(f.cornerCount) {
                let c = hcPtr[Int(f.cornerStart) + k]
                faceIndices.append(vIDToIdx[c.vertexID]!)
            }
        }
        var highBumped: PGMeshRef?
        XCTAssertEqual(
            pg_mesh_build_from_raw(
                &uuid, bumpedPos, bumpedPos.count, faceCounts, faceCounts.count,
                faceIndices, faceIndices.count, nil, nil, nil, false, &highBumped, nil
            ),
            PG_OK
        )
        assertValid(highBumped)
        guard let highBumped else { return }
        defer { pg_mesh_release(highBumped) }

        let identity = makeTranslation(0, 0, 0)
        let width: UInt32 = 256
        let height: UInt32 = 256
        let expectedBytes = Int(width * height * 4)

        // 1. Tangent-Space Normal Map
        var normalBuf = PGByteBuffer()
        XCTAssertEqual(
            pg_bake_high_to_low(lowSphere, highBumped, identity, PG_BAKE_TANGENT_NORMAL, width, height, 0.5, 16, 8, &normalBuf, nil),
            PG_OK
        )
        defer { pg_byte_buffer_free(&normalBuf) }
        XCTAssertEqual(normalBuf.size, expectedBytes)
        if let px = normalBuf.data {
            var minR: UInt8 = 255, maxR: UInt8 = 0
            var minG: UInt8 = 255, maxG: UInt8 = 0
            var blueAbove128Count = 0
            let totalPx = Int(width * height)
            for i in 0..<totalPx {
                let r = px[i * 4 + 0]
                let g = px[i * 4 + 1]
                let b = px[i * 4 + 2]
                let a = px[i * 4 + 3]
                XCTAssertEqual(a, 255)
                if r < minR { minR = r }
                if r > maxR { maxR = r }
                if g < minG { minG = g }
                if g > maxG { maxG = g }
                if b > 128 { blueAbove128Count += 1 }
            }
            XCTAssertGreaterThan(Int(maxR) - Int(minR), 25, "Normal map R channel must capture bumped detail")
            XCTAssertGreaterThan(Int(maxG) - Int(minG), 25, "Normal map G channel must capture bumped detail")
            XCTAssertGreaterThan(blueAbove128Count, Int(Double(totalPx) * 0.90), "Tangent-space normals must point mostly +Z (B > 128)")
        }

        // 2. Ambient Occlusion Map
        var aoBuf = PGByteBuffer()
        XCTAssertEqual(
            pg_bake_high_to_low(lowSphere, highBumped, identity, PG_BAKE_AMBIENT_OCCLUSION, width, height, 0.5, 16, 8, &aoBuf, nil),
            PG_OK
        )
        defer { pg_byte_buffer_free(&aoBuf) }
        XCTAssertEqual(aoBuf.size, expectedBytes)
        if let px = aoBuf.data {
            var minAO: UInt8 = 255, maxAO: UInt8 = 0
            for i in 0..<Int(width * height) {
                let v = px[i * 4 + 0]
                if v < minAO { minAO = v }
                if v > maxAO { maxAO = v }
            }
            XCTAssertLessThan(minAO, 240, "AO map should show occlusion in bumped crevices")
            XCTAssertGreaterThan(maxAO, 240, "AO map should be bright on exposed peaks")
        }

        // 3. Curvature Map
        var curvBuf = PGByteBuffer()
        XCTAssertEqual(
            pg_bake_high_to_low(lowSphere, highBumped, identity, PG_BAKE_CURVATURE, width, height, 0.5, 16, 8, &curvBuf, nil),
            PG_OK
        )
        defer { pg_byte_buffer_free(&curvBuf) }
        XCTAssertEqual(curvBuf.size, expectedBytes)
        if let px = curvBuf.data {
            var minC: UInt8 = 255, maxC: UInt8 = 0
            for i in 0..<Int(width * height) {
                let v = px[i * 4 + 0]
                if v < minC { minC = v }
                if v > maxC { maxC = v }
            }
            XCTAssertGreaterThan(Int(maxC) - Int(minC), 30, "Curvature map must show bump/valley contrast")
        }

        // 4. Height Map + Margin Dilation check (bake onto cube with small packed UV island so margins exist!)
        guard let lowPlane = pg_mesh_create_plane(&uuid, 1.0, 1.0, 2, 2) else {
            return XCTFail("Low plane failed")
        }
        defer { pg_mesh_release(lowPlane) }
        // Shrink plane UVs to [0.25, 0.75]^2 so border pixels rely on margin dilation
        let cCount = pg_mesh_corner_count(lowPlane)
        let cPtr = pg_mesh_corners(lowPlane)!
        var allCorners: [UInt64] = (0..<cCount).map { cPtr[$0].id }
        var shrunkPlane: PGMeshRef?
        XCTAssertEqual(
            pg_uv_transform_corners(lowPlane, &allCorners, allCorners.count, PGVec2f(x: 0, y: 0), 0, PGVec2f(x: 0.5, y: 0.5), PGVec2f(x: 0.5, y: 0.5), &shrunkPlane, nil),
            PG_OK
        )
        guard let shrunkPlane else { return }
        defer { pg_mesh_release(shrunkPlane) }

        var heightBuf = PGByteBuffer()
        XCTAssertEqual(
            pg_bake_high_to_low(lowSphere, highBumped, identity, PG_BAKE_HEIGHT, width, height, 0.5, 16, 8, &heightBuf, nil),
            PG_OK
        )
        defer { pg_byte_buffer_free(&heightBuf) }
        XCTAssertEqual(heightBuf.size, expectedBytes)
        if let px = heightBuf.data {
            var minH: UInt8 = 255, maxH: UInt8 = 0
            for i in 0..<Int(width * height) {
                let v = px[i * 4 + 0]
                if v < minH { minH = v }
                if v > maxH { maxH = v }
            }
            XCTAssertGreaterThan(Int(maxH) - Int(minH), 25, "Height map must capture radial bump displacement")
        }

        // Verify margin dilation spreads baked height pixels outside the [0.25, 0.75] UV island!
        var dilateBuf = PGByteBuffer()
        XCTAssertEqual(
            pg_bake_high_to_low(shrunkPlane, highBumped, makeTranslation(0, -0.8, 0), PG_BAKE_HEIGHT, 128, 128, 0.5, 8, 8, &dilateBuf, nil),
            PG_OK
        )
        defer { pg_byte_buffer_free(&dilateBuf) }
        if let px = dilateBuf.data {
            // Pixel (30, 64) is 2px outside UV=0.25 (px=32) -> must be dilated away from neutral 128!
            let dilatedVal = px[(64 * 128 + 30) * 4 + 0]
            // Pixel (4, 64) is 28px outside -> must remain neutral background 128!
            let bgVal = px[(64 * 128 + 4) * 4 + 0]
            XCTAssertEqual(bgVal, 128)
            XCTAssertNotEqual(dilatedVal, 128, "Margin dilation must extend island edge colors outward")
        }
    }

    // MARK: - V1.9 Pro Sculpt Brushes & One-Click Mesh Auto-Repair

    func testV19_ProSculptBrushesCreasePinchClayStripsAndFlatten() throws {
        var uid = testUUID
        let plane = pg_mesh_create_plane(&uid, 4.0, 4.0, 20, 20)!
        defer { pg_mesh_release(plane) }

        var triPlane: PGMeshRef?
        XCTAssertEqual(pg_mesh_commit_triangulate(plane, &triPlane, nil, nil), PG_OK)
        guard let baseGrid = triPlane else { return XCTFail("Failed to triangulate grid") }
        defer { pg_mesh_release(baseGrid) }

        let baseVertCount = pg_mesh_vertex_count(baseGrid)
        let pts = [PGVec3d(x: 0.0, y: 0.0, z: 0.0)]
        let nrms = [PGVec3d(x: 0.0, y: 1.0, z: 0.0)]
        let prs = [1.0]

        func runBrush(_ input: PGMeshRef, brush: PGSculptBrush, radius: Double = 0.8, strength: Double = 0.7) -> PGMeshRef? {
            var sess: PGSculptSessionRef?
            XCTAssertEqual(pg_sculpt_session_begin(input, &sess, nil), PG_OK)
            guard let s = sess else { return nil }
            XCTAssertEqual(
                pg_sculpt_session_stroke(s, brush, pts, nrms, prs, 1, radius, strength, false, false, PGVec3d(x: 0, y: -1, z: 0), false, nil),
                PG_OK
            )
            var out: PGMeshRef?
            XCTAssertEqual(pg_sculpt_session_finish(s, &out, nil), PG_OK)
            return out
        }

        // 1. Crease: carves downward (-Y) while preserving connectivity
        guard let creased = runBrush(baseGrid, brush: PG_BRUSH_CREASE) else { return XCTFail("Crease failed") }
        defer { pg_mesh_release(creased) }
        XCTAssertEqual(pg_mesh_vertex_count(creased), baseVertCount)
        XCTAssertLessThan(pg_mesh_bounds(creased).min.y, -0.02, "Crease must carve downward along -normal")

        // 2. Clay Strips: raises vertices upward (+Y) into a plateau
        guard let clay = runBrush(baseGrid, brush: PG_BRUSH_CLAY_STRIPS) else { return XCTFail("ClayStrips failed") }
        defer { pg_mesh_release(clay) }
        XCTAssertGreaterThan(pg_mesh_bounds(clay).max.y, 0.02, "ClayStrips must raise vertices upward")

        // 3. Pinch: draws nearby vertices closer to dab center horizontally
        guard let pinched = runBrush(baseGrid, brush: PG_BRUSH_PINCH, radius: 1.0, strength: 0.8) else { return XCTFail("Pinch failed") }
        defer { pg_mesh_release(pinched) }
        func meanRadialDist(_ m: PGMeshRef) -> Double {
            let count = pg_mesh_vertex_count(m)
            guard let ptr = pg_mesh_vertices(m) else { return 0.0 }
            var sum = 0.0
            var cnt = 0
            for i in 0..<count {
                let p = ptr[i].position
                let r = sqrt(p.x * p.x + p.z * p.z)
                if r > 0.05 && r < 0.9 {
                    sum += r
                    cnt += 1
                }
            }
            return cnt > 0 ? sum / Double(cnt) : 0.0
        }
        XCTAssertLessThan(meanRadialDist(pinched), meanRadialDist(baseGrid) - 0.02, "Pinch must pull vertices closer to brush center")

        // 4. Flatten: reduces vertical height range on a bumpy grid
        let bumpyGrid = pg_mesh_create_sinusoid_grid(&uid, 20, 20, 4.0, 4.0, 0.35, 77)!
        defer { pg_mesh_release(bumpyGrid) }

        guard let flattened = runBrush(bumpyGrid, brush: PG_BRUSH_FLATTEN, radius: 1.5, strength: 0.9) else { return XCTFail("Flatten failed") }
        defer { pg_mesh_release(flattened) }
        func centralYRange(_ m: PGMeshRef) -> Double {
            let count = pg_mesh_vertex_count(m)
            guard let ptr = pg_mesh_vertices(m) else { return 0.0 }
            var lo = 1e9, hi = -1e9
            for i in 0..<count {
                let p = ptr[i].position
                if hypot(p.x, p.z) < 0.8 {
                    lo = min(lo, p.y); hi = max(hi, p.y)
                }
            }
            return hi - lo
        }
        XCTAssertLessThan(centralYRange(flattened), centralYRange(bumpyGrid) * 0.75, "Flatten brush must significantly reduce height variation")
    }

    func testV19_OneClickAutoRepairFillsHolesWeldsAndOrientsOutward() throws {
        var uid = testUUID
        let cube = pg_mesh_create_cube(&uid, 2.0, 2.0, 2.0)!
        defer { pg_mesh_release(cube) }

        // Delete 1 face to create a 4-edge open hole
        guard let facePtr = pg_mesh_faces(cube), pg_mesh_face_count(cube) == 6 else {
            return XCTFail("Expected 6 cube faces")
        }
        let removedFaceID = facePtr[0].id

        var openCube: PGMeshRef?
        var delRemap = PGRemapTable()
        XCTAssertEqual(pg_mesh_delete_elements(cube, PG_DOMAIN_FACE, [removedFaceID], 1, &openCube, &delRemap, nil), PG_OK)
        pg_remap_table_free(&delRemap)
        guard let holed = openCube else { return XCTFail("Failed to open hole on cube") }
        defer { pg_mesh_release(holed) }

        // Run one-click auto-repair
        var repaired: PGMeshRef?
        var rep = PGMeshRepairReport(
            weldedVertices: 0,
            removedDegenerateFaces: 0,
            removedDuplicateFaces: 0,
            filledHoles: 0,
            flippedFaces: 0,
            openBoundaryEdgesAfter: 0,
            isManifoldAfter: false,
            isWatertightAfter: false
        )
        XCTAssertEqual(pg_mesh_auto_repair(holed, 1e-5, true, 32, true, &repaired, &rep, nil), PG_OK)
        guard let fixed = repaired else { return XCTFail("Auto-repair returned nil mesh") }
        defer { pg_mesh_release(fixed) }

        XCTAssertEqual(rep.filledHoles, 1, "Auto-repair must cap the 4-edge open hole")
        XCTAssertEqual(rep.openBoundaryEdgesAfter, 0, "Repaired cube must have zero open boundary edges")
        XCTAssertTrue(rep.isManifoldAfter)
        XCTAssertTrue(rep.isWatertightAfter)
        XCTAssertEqual(pg_mesh_signed_volume(fixed), 8.0, accuracy: 0.05, "Repaired cube must preserve positive 8 m³ outward volume")
    }
}

// MARK: - Triangles of large faces

extension PolyGeometryTests {
    private struct Ring {
        var name: String
        /// Whole numbers keep every product exact, so equal ears really tie and the order is decided by the rule alone.
        var points: [SIMD3<Int>]
    }

    /// The rule written plainly: look at every ear again after each cut, and take the best shaped one.
    private func plainTriangles(_ points: [SIMD3<Int>]) -> [[Int]] {
        var area = 0
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            area += a.x * b.y - b.x * a.y
        }
        let flat = points.map { SIMD2<Double>(Double(area < 0 ? -$0.x : $0.x), Double($0.y)) }
        func cross(_ a: Int, _ b: Int, _ c: Int) -> Double {
            let u = flat[b] - flat[a], v = flat[c] - flat[a]
            return u.x * v.y - u.y * v.x
        }
        func length(_ a: Int, _ b: Int) -> Double {
            let d = flat[b] - flat[a]
            return (d.x * d.x + d.y * d.y).squareRoot()
        }
        var left = Array(points.indices), result = [[Int]]()
        while left.count > 3 {
            let m = left.count
            var best: Int?, bestScore = -1.0
            for i in 0..<m {
                let a = left[(i + m - 1) % m], b = left[i], c = left[(i + 1) % m]
                let double = cross(a, b, c)
                if double <= 0 || left.contains(where: {
                    $0 != a && $0 != b && $0 != c && cross(a, b, $0) >= 0 && cross(b, c, $0) >= 0 && cross(c, a, $0) >= 0
                }) { continue }
                let around = length(a, b) + length(b, c) + length(c, a)
                let score = double / (around * around)
                if best == nil || score > bestScore + 1e-14 { (best, bestScore) = (i, score) }
            }
            // Folded outlines can run out of clean ears. Then a flat one will do, and at last a fan.
            guard let i = best ?? left.indices.first(where: { cross(left[($0 + m - 1) % m], left[$0], left[($0 + 1) % m]) >= 0 }) else {
                return result + (1..<(m - 1)).map { [left[0], left[$0], left[$0 + 1]] }
            }
            result.append([left[(i + m - 1) % m], left[i], left[(i + 1) % m]])
            left.remove(at: i)
        }
        return result + [left]
    }

    private func rings() -> [Ring] {
        var random = RepeatableRandom(seed: 20261226), rings = [Ring]()
        // Not 4: the display cuts quads by a rule of its own.
        for count in [5, 8, 11, 12, 13, 16, 24, 48, 96] {
            for (name, inner) in [("convex", 1.0), ("concave", 0.25), ("barely concave", 0.97)] {
                rings.append(Ring(name: "\(name) \(count)", points: (0..<count).map { i in
                    let angle = 2 * Double.pi * Double(i) / Double(count), r = 100_000 * random.next(in: inner...1)
                    return SIMD3(Int((r * cos(angle)).rounded()), Int((r * sin(angle)).rounded()), 0)
                }))
            }
        }
        // Many equal ears, and corners that lie exactly on straight sides.
        let side = 9
        var square = [SIMD3<Int>]()
        for i in 0..<side { square.append(SIMD3(i, 0, 0)) }
        for i in 0..<side { square.append(SIMD3(side, i, 0)) }
        for i in 0..<side { square.append(SIMD3(side - i, side, 0)) }
        for i in 0..<side { square.append(SIMD3(0, side - i, 0)) }
        rings.append(Ring(name: "square with straight corners", points: square))
        // Deep teeth: ears stay blocked for a long time and open up one by one.
        var comb = [SIMD3<Int>(0, 0, 0), SIMD3<Int>(200, 0, 0)]
        for tooth in (0..<20).reversed() {
            let x = tooth * 10
            comb.append(SIMD3(x + 8, 300, 0))
            comb.append(SIMD3(x + 5, 20, 0))
            comb.append(SIMD3(x + 2, 300, 0))
        }
        rings.append(Ring(name: "comb", points: comb))
        var stairs = [SIMD3<Int>(0, 0, 0), SIMD3<Int>(20, 0, 0)]
        for step in 1...20 {
            stairs.append(SIMD3(21 - step, step, 0))
            stairs.append(SIMD3(20 - step, step, 0))
        }
        rings.append(Ring(name: "stairs", points: stairs))
        return rings
    }

    func testLargeFacesKeepTheirExactTriangles() throws {
        var random = RepeatableRandom(seed: 5)
        for ring in rings() {
            for variant in 0..<4 {
                var points = ring.points
                if variant & 1 == 1 { points.reverse() }
                if variant & 2 == 2 {
                    // Another first corner, and a face that is not quite flat.
                    let start = Int(random.next(in: 0...Double(points.count - 1)))
                    points = Array(points[start...] + points[..<start])
                    let top = ring.name.contains { $0.isNumber } ? 500.0 : 0
                    for i in points.indices { points[i].z = Int(random.next(in: 0...top)) }
                }
                let label = "\(ring.name), variant \(variant)", count = points.count
                let expected = plainTriangles(points)
                XCTAssertEqual(expected.count, count - 2, label)

                var mesh: PGMeshRef?
                defer { pg_mesh_release(mesh) }
                let positions = points.map { PGVec3d(x: Double($0.x), y: Double($0.y), z: Double($0.z)) }
                let order = Array(0..<UInt32(count))
                let uvs = order.map { PGVec2f(x: Float($0), y: -Float($0)) }
                let status = pg_mesh_build_from_raw(nil, positions, count, [UInt32(count)], 1, order, count,
                                                    uvs, nil, [7], false, &mesh, nil)
                XCTAssertEqual(status, PG_OK, label)
                var winding = 0.0
                for _ in 0..<2 {
                    let display = try XCTUnwrap(pg_mesh_triangulate_display(mesh, nil), label)
                    defer { pg_display_mesh_release(display) }
                    let vertices = try XCTUnwrap(pg_display_mesh_vertices(display)), indices = try XCTUnwrap(pg_display_mesh_indices(display))
                    XCTAssertEqual(pg_display_mesh_submeshes(display)?[0].materialSlot, 7, label)
                    let corners = (0..<pg_display_mesh_index_count(display)).map { vertices[Int(indices[$0])] }
                    // The coordinates of the picture name the corner, so this also checks what each corner carries.
                    let names = corners.map { Int($0.uv.x) }
                    let made = stride(from: 0, to: names.count, by: 3).map { Array(names[$0..<($0 + 3)]) }
                    XCTAssertEqual(made, expected, label)
                    for corner in corners {
                        let point = points[Int(corner.uv.x)]
                        XCTAssertEqual(corner.uv.y, -corner.uv.x, label)
                        XCTAssertTrue(corner.position.x == Float(point.x) && corner.position.y == Float(point.y) && corner.position.z == Float(point.z), label)
                    }
                    winding = Double(try XCTUnwrap(corners.first).normal.z)
                }
                // Every triangle faces the way of its polygon.
                for t in expected {
                    let u = points[t[1]] &- points[t[0]], v = points[t[2]] &- points[t[0]]
                    XCTAssertGreaterThan(Double(u.x * v.y - u.y * v.x) * winding, 0, label)
                }
            }
        }
    }

    /// An import with a damaged outline is still shown, for reading only.
    func testFoldedLargeFacesInPreviewsKeepTheirExactTriangles() throws {
        var random = RepeatableRandom(seed: 99)
        for ring in 0..<40 {
            let count = 12 + ring % 20
            // A small grid, so that corners often touch the edges of an ear exactly.
            var points = [SIMD3<Int>]()
            while points.count < count {
                let x = Int(random.next(in: 0...9)), y = Int(random.next(in: 0...9))
                let point = SIMD3(x, y, 0)
                if points.last == point || (points.count == count - 1 && points[0] == point) { continue }
                points.append(point)
            }
            var mesh: PGMeshRef?
            defer { pg_mesh_release(mesh) }
            let positions = points.map { PGVec3d(x: Double($0.x), y: Double($0.y), z: 0) }
            let order = Array(0..<UInt32(count))
            let uvs = order.map { PGVec2f(x: Float($0), y: 0) }
            XCTAssertNotEqual(pg_mesh_build_from_raw(nil, positions, count, [UInt32(count)], 1, order, count,
                                                     uvs, nil, nil, true, &mesh, nil), PG_OK, "\(ring)")
            let display = try XCTUnwrap(pg_mesh_triangulate_display(mesh, nil), "\(ring)")
            defer { pg_display_mesh_release(display) }
            let vertices = try XCTUnwrap(pg_display_mesh_vertices(display)), indices = try XCTUnwrap(pg_display_mesh_indices(display))
            let names = (0..<pg_display_mesh_index_count(display)).map { Int(vertices[Int(indices[$0])].uv.x) }
            let made = stride(from: 0, to: names.count, by: 3).map { Array(names[$0..<($0 + 3)]) }
            XCTAssertEqual(made, plainTriangles(points), "\(ring)")
        }
    }

    func testLargeFacesThatCannotBeCutAreStillRefused() {
        func build(_ points: [PGVec3d]) -> PGStatus {
            var mesh: PGMeshRef?
            defer { pg_mesh_release(mesh) }
            let order = Array(0..<UInt32(points.count))
            return pg_mesh_build_from_raw(nil, points, points.count, [UInt32(points.count)], 1,
                                          order, order.count, nil, nil, nil, false, &mesh, nil)
        }
        let circle = (0..<24).map { i in
            PGVec3d(x: cos(Double(i) * .pi / 12), y: sin(Double(i) * .pi / 12), z: 0)
        }
        XCTAssertEqual(build(circle), PG_OK)
        var crossed = circle
        crossed.swapAt(3, 15)
        XCTAssertNotEqual(build(crossed), PG_OK)
        XCTAssertNotEqual(build((0..<24).map { PGVec3d(x: Double($0), y: 0, z: 0) }), PG_OK)
        var broken = circle
        broken[5].x = .nan
        XCTAssertNotEqual(build(broken), PG_OK)
    }
}

/// The same numbers in every run.
private struct RepeatableRandom {
    var seed: UInt64
    mutating func next(in range: ClosedRange<Double>) -> Double {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return range.lowerBound + (range.upperBound - range.lowerBound) * Double(seed >> 32) / Double(UInt32.max)
    }
}
