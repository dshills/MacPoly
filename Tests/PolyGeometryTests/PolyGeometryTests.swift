import XCTest
import PolyGeometry

final class PolyGeometryTests: XCTestCase {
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

        // 2. Bevel: 2-edge corner, 3-edge corner, collision maxFeasibleWidth, unsupported >3-edge junction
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

        // Unsupported >3-edge junction at subdivided cube center vertex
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
        XCTAssertEqual(pg_mesh_bevel_edges(subCube, v4Edges, 4, 0.05, 1, &juncFail, nil, &juncDiag), PG_ERR_UNSUPPORTED_JUNCTION)
        XCTAssertNil(juncFail)
        XCTAssertGreaterThan(juncDiag.count, 0)
        XCTAssertNotEqual(juncDiag.items![0].elementID, 0)
        pg_diagnostic_list_free(&juncDiag)
        pg_mesh_release(subCube)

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
}
