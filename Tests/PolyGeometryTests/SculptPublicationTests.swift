import PolyGeometry
import XCTest

final class SculptPublicationTests: XCTestCase {
    private func digest(_ mesh: PGMeshRef) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 32)
        pg_mesh_compute_hash(mesh, &bytes)
        return bytes
    }

    func testRestorationMatchesFullValidationAndDiagnostics() throws {
        let plane = try XCTUnwrap(pg_mesh_create_plane(nil, 2, 2, 1, 1))
        defer { pg_mesh_release(plane) }
        XCTAssertEqual(pg_mesh_validate(plane, nil), PG_OK)
        let original = digest(plane)
        let clone = try XCTUnwrap(pg_mesh_clone(plane)) // no validation certificate
        defer { pg_mesh_release(clone) }
        // A mask-only edit, valid displacement, collapsed edge, crossing quad (allowed
        // on a detail level when it splits into two sound triangles) and a distant displacement that invalidates untouched edges by scale.
        for (delta, ok, folds) in [(PGVec3d(), true, false), (PGVec3d(x: 0, y: 0, z: 0.25), true, false),
                                   (PGVec3d(x: 0, y: 2, z: 0), false, false), (PGVec3d(x: 0, y: 3, z: 0), true, true),
                                   (PGVec3d(x: 0, y: 0, z: 1e12), false, false)] {
            var patch = PGMultiresPatch(vertex: 0, delta: delta, maskDelta: 0.5)
            var a = PGDiagnosticList(), b = PGDiagnosticList()
            var actual: PGMeshRef?, expected: PGMeshRef?
            defer {
                pg_diagnostic_list_free(&a)
                pg_diagnostic_list_free(&b)
                if let actual { pg_mesh_release(actual) }
                if let expected { pg_mesh_release(expected) }
            }
            let status = pg_multires_restore(plane, &patch, 1, &actual, &a)
            XCTAssertEqual(status, pg_multires_restore(clone, &patch, 1, &expected, &b))
            XCTAssertEqual(status == PG_OK, ok)
            if ok {
                let mesh = try XCTUnwrap(actual)
                XCTAssertEqual(digest(mesh), digest(try XCTUnwrap(expected)))
                XCTAssertEqual(pg_mesh_has_folds(mesh), folds)
                XCTAssertEqual(pg_mesh_has_folds(try XCTUnwrap(expected)), folds)
                // The ordinary check still refuses the fold, and accepts the split surface.
                XCTAssertEqual(pg_mesh_validate(mesh, nil), folds ? PG_ERR_DEGENERATE_GEOMETRY : PG_OK)
                var split: PGMeshRef?
                XCTAssertEqual(pg_mesh_split_folds(mesh, &split, nil), PG_OK)
                let surface = try XCTUnwrap(split)
                defer { pg_mesh_release(surface) }
                XCTAssertEqual(pg_mesh_validate(surface, nil), PG_OK)
                XCTAssertEqual(pg_mesh_face_count(surface), folds ? 2 : 1)
                XCTAssertEqual(pg_mesh_vertices(mesh)[0].mask, 0.5)
            } else {
                XCTAssertNil(actual)
                XCTAssertGreaterThan(a.count, 0)
                XCTAssertEqual(a.count, b.count)
                for i in 0..<min(a.count, b.count) {
                    XCTAssertEqual(a.items[i].code, b.items[i].code)
                    XCTAssertEqual(a.items[i].elementID, b.items[i].elementID)
                    XCTAssertEqual(a.items[i].value, b.items[i].value)
                    XCTAssertEqual(a.items[i].limit, b.items[i].limit)
                }
            }
            XCTAssertEqual(digest(plane), original)
        }
    }

    func testFinishPreservesSnapshotsAndBothSymmetricBrushFootprints() throws {
        let plane = try XCTUnwrap(pg_mesh_create_plane(nil, 4, 4, 16, 16))
        defer { pg_mesh_release(plane) }
        XCTAssertEqual(pg_mesh_validate(plane, nil), PG_OK)
        let original = digest(plane)
        var raw: PGSculptSessionRef?
        XCTAssertEqual(pg_multires_session_begin(plane, nil, 0, &raw, nil), PG_OK)
        let session = try XCTUnwrap(raw)
        let p = PGVec3d(x: 1, y: 0, z: 0)
        let before = try XCTUnwrap(pg_sculpt_session_snapshot(session))
        defer { pg_mesh_release(before) }
        XCTAssertEqual(pg_sculpt_session_dab(session, PG_BRUSH_DRAW, p, p, PGVec3d(x: 0, y: 1, z: 0),
                                             0.5, 0.2, 0.8, true, false, PGVec3d(x: 0, y: -1, z: 0), false, nil), PG_OK)
        let after = try XCTUnwrap(pg_sculpt_session_snapshot(session))
        defer { pg_mesh_release(after) }
        XCTAssertEqual(pg_mesh_edges(plane), pg_mesh_edges(after))
        XCTAssertEqual(pg_mesh_corners(before), pg_mesh_corners(after))
        XCTAssertNotEqual(pg_mesh_vertices(before), pg_mesh_vertices(after))
        XCTAssertNotEqual(pg_mesh_faces(before), pg_mesh_faces(after))
        var output: PGMeshRef?
        XCTAssertEqual(pg_sculpt_session_finish(session, &output, nil), PG_OK)
        let finished = try XCTUnwrap(output)
        defer { pg_mesh_release(finished) }
        XCTAssertEqual(digest(plane), original)
        XCTAssertEqual(digest(before), original)
        XCTAssertNotEqual(digest(finished), original)
        XCTAssertEqual(digest(finished), digest(after))
        XCTAssertEqual(pg_mesh_validate(finished, nil), PG_OK)
        let vertices = try XCTUnwrap(pg_mesh_vertices(finished))
        XCTAssertGreaterThan(vertices[8 * 17 + 12].position.y, 0)
        XCTAssertEqual(vertices[8 * 17 + 12].position.y, vertices[8 * 17 + 4].position.y)
    }
}
