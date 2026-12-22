import XCTest
import PolyGeometry

final class SurfaceQueryTests: XCTestCase {
    func testMeshRaysFollowEditedPositionsAcrossUndoAndRelease() throws {
        let original = try XCTUnwrap(pg_mesh_create_plane(nil, 4, 4, 8, 8))
        defer { pg_mesh_release(original) }
        let vertices = UnsafeBufferPointer(start: pg_mesh_vertices(original), count: pg_mesh_vertex_count(original))
        let direction = PGVec3d(x: 0, y: -1, z: 0)
        let origin = PGVec3d(x: 0.71, y: 4, z: -0.18)
        let first = pg_mesh_raycast(original, origin, direction)
        XCTAssertTrue(first.hit)
        // Position edits preserve UUID and connectivity. The new surface
        // lies above the ray origin used to check the previous version.
        for i in 1...24 {
            let height = Double(i) / 10
            let points = vertices.map { PGVec3d(x: $0.position.x, y: height, z: $0.position.z) }
            var ref: PGMeshRef?
            XCTAssertEqual(pg_mesh_replace_positions(original, points, points.count, &ref, nil), PG_OK)
            let mesh = try XCTUnwrap(ref)
            defer { pg_mesh_release(mesh) }
            let low = PGVec3d(x: 0.71, y: height / 2, z: -0.18)
            for _ in 0..<3 {
                let ray = pg_mesh_raycast(mesh, origin, direction)
                XCTAssertEqual(ray.faceID, first.faceID)
                XCTAssertEqual(ray.distance, 4 - height, accuracy: 1e-12)
                XCTAssertFalse(pg_mesh_raycast(mesh, low, direction).hit)
            }
            if i.isMultiple(of: 2) {
                XCTAssertTrue(pg_mesh_raycast(original, low, direction).hit)
            }
        }
        XCTAssertEqual(pg_mesh_raycast(original, origin, direction).triangleIndex, first.triangleIndex)
    }

    private var identity: PGMat4d {
        var m = PGMat4d()
        m.m.0 = 1
        m.m.5 = 1
        m.m.10 = 1
        m.m.15 = 1
        return m
    }

    func testConcaveIndexRetainsTargetWithoutFillingTheNotch() throws {
        let vertices = [PGVec3d(x: 0, y: 0, z: 0), PGVec3d(x: 0, y: 0, z: 2),
                        PGVec3d(x: 1, y: 0, z: 2), PGVec3d(x: 1, y: 0, z: 1),
                        PGVec3d(x: 2, y: 0, z: 1), PGVec3d(x: 2, y: 0, z: 0)]
        var raw: PGMeshRef?
        XCTAssertEqual(pg_mesh_build_from_raw(nil, vertices, 6, [6], 1, [0, 1, 2, 3, 4, 5], 6,
                                              nil, nil, nil, false, &raw, nil), PG_OK)
        let mesh = try XCTUnwrap(raw)
        let expectedFace = try XCTUnwrap(pg_mesh_faces(mesh)).pointee.id
        let expectedCorners = Set(UnsafeBufferPointer(start: pg_mesh_corners(mesh), count: 6).map(\.id))
        var index: PGSurfaceIndexRef?
        XCTAssertEqual(pg_surface_index_create(mesh, identity, &index, nil), PG_OK)
        pg_mesh_release(mesh)
        let target = try XCTUnwrap(index)
        defer { pg_surface_index_release(target) }

        let down = PGVec3d(x: 0, y: -3, z: 0)
        let notch = PGVec3d(x: 1.75, y: 0.4, z: 1.5)
        XCTAssertFalse(pg_surface_raycast(target, notch, down, 0).hit)
        XCTAssertFalse(pg_surface_nearest(target, notch, 0.5).hit)
        let near = pg_surface_nearest(target, notch, 0)
        XCTAssertTrue(near.hit)
        XCTAssertEqual(near.faceID, expectedFace)
        XCTAssertEqual(near.distance, sqrt(0.41), accuracy: 1e-12)
        XCTAssertEqual(near.point.x, 1.75, accuracy: 1e-12)
        XCTAssertEqual(near.point.z, 1, accuracy: 1e-12)
        let sample = PGVec3d(x: 0.25, y: 1, z: 1.75)
        let ray = pg_surface_raycast(target, sample, down, 1)
        XCTAssertTrue(ray.hit)
        XCTAssertEqual(ray.faceID, expectedFace)
        XCTAssertEqual(ray.distance, 1, accuracy: 1e-12)
        XCTAssertEqual(ray.normal.y, 1, accuracy: 1e-12)
        XCTAssertEqual(ray.barycentric.x + ray.barycentric.y + ray.barycentric.z, 1, accuracy: 1e-12)
        let ids = Set([ray.cornerIDs.0, ray.cornerIDs.1, ray.cornerIDs.2])
        XCTAssertEqual(ids.count, 3)
        XCTAssertTrue(ids.isSubset(of: expectedCorners))
        XCTAssertFalse(pg_surface_raycast(target, sample, down, 0.999).hit)
        XCTAssertFalse(pg_surface_raycast(target, sample, PGVec3d(), 0).hit)
        XCTAssertTrue(pg_surface_raycast(target, ray.point, down, 0).hit)
    }

    func testSingularDegenerateAndDeletedTargetsDoNotPublish() throws {
        var invalid: PGMeshRef?
        let line = [PGVec3d(x: 0, y: 0, z: 0), PGVec3d(x: 1, y: 0, z: 0), PGVec3d(x: 2, y: 0, z: 0)]
        XCTAssertEqual(pg_mesh_build_from_raw(nil, line, 3, [3], 1, [0, 1, 2], 3,
                                              nil, nil, nil, false, &invalid, nil), PG_ERR_DEGENERATE_GEOMETRY)
        XCTAssertNil(invalid)
        var index: PGSurfaceIndexRef?
        XCTAssertEqual(pg_surface_index_create(nil, identity, &index, nil), PG_ERR_INVALID_ARGUMENT)
        let grid = try XCTUnwrap(pg_mesh_create_plane(nil, 2, 2, 1, 1))
        defer { pg_mesh_release(grid) }
        var flat = identity
        flat.m.0 = 0
        XCTAssertEqual(pg_surface_index_create(grid, flat, &index, nil), PG_ERR_SINGULAR_SOLVE)
        XCTAssertNil(index)
        // A theoretically invertible transform can collapse every edge in floating point.
        var huge = identity
        huge.m.12 = 1e24
        XCTAssertEqual(pg_surface_index_create(grid, huge, &index, nil), PG_ERR_DEGENERATE_GEOMETRY)
        XCTAssertNil(index)
        var output: PGMeshRef?
        XCTAssertEqual(pg_mesh_shrinkwrap(grid, nil, nil, false, 0, 0, 1, nil, 0, nil, &output, nil),
                       PG_ERR_INVALID_ARGUMENT)
        XCTAssertNil(output)
        XCTAssertEqual(pg_mesh_transfer_attributes(grid, nil, 1, 0, nil, &output, nil), PG_ERR_INVALID_ARGUMENT)
        XCTAssertNil(output)
        XCTAssertEqual(pg_mesh_validate(grid, nil), PG_OK)
    }

    func testBVHRaysAgreeWithIndependentAnalyticPlane() throws {
        let grid = try XCTUnwrap(pg_mesh_create_plane(nil, 4, 4, 32, 32))
        defer { pg_mesh_release(grid) }
        var index: PGSurfaceIndexRef?
        XCTAssertEqual(pg_surface_index_create(grid, identity, &index, nil), PG_OK)
        defer { pg_surface_index_release(index) }
        for i in -30...30 {
            let x = Double(i) / 10
            for j in -30...30 {
                let z = Double(j) / 10
                let origin = PGVec3d(x: x, y: 3, z: z)
                let near = pg_surface_nearest(index, origin, 0)
                XCTAssertTrue(near.hit)
                XCTAssertEqual(near.point.x, min(2, max(-2, x)), accuracy: 1e-10)
                XCTAssertEqual(near.point.z, min(2, max(-2, z)), accuracy: 1e-10)
                let ray = pg_surface_raycast(index, origin, PGVec3d(x: 0, y: -2, z: 0), 0)
                XCTAssertEqual(ray.hit, abs(x) <= 2 && abs(z) <= 2)
                if ray.hit { XCTAssertEqual(ray.distance, 3, accuracy: 1e-10) }
            }
        }
    }
}
