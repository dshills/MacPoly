import XCTest
import PolyGeometry
import simd

final class ReplicaModifierTests: XCTestCase {
    private func twoSeamedQuads(offset: Double = 0, yOffset: Double = 0) throws -> PGMeshRef {
        let vertices: [PGVec3d] = [
            .init(x: offset + 1, y: yOffset, z: 0), .init(x: offset + 2, y: yOffset, z: 0), .init(x: offset + 3, y: yOffset, z: 0),
            .init(x: offset + 1, y: yOffset + 1, z: 0), .init(x: offset + 2, y: yOffset + 1, z: 0), .init(x: offset + 3, y: yOffset + 1, z: 0)
        ]
        let indices: [UInt32] = [0, 1, 4, 3, 1, 2, 5, 4]
        let uv: [PGVec2f] = (0..<8).map { index in
            let x: Float = [1, 2].contains(index % 4) ? 1 : 0
            return .init(x: x, y: index % 4 > 1 ? 1 : 0)
        }
        let normals = Array(repeating: PGVec3f(x: 0.6, y: 0, z: 0.8), count: 8)
        var raw: PGMeshRef?
        XCTAssertEqual(pg_mesh_build_from_raw(nil, vertices, vertices.count, [4, 4], 2, indices, indices.count,
                                              uv, normals, [2, 7], false, &raw, nil), PG_OK)
        let mesh = try XCTUnwrap(raw)
        defer { pg_mesh_release(mesh) }
        let shared = try XCTUnwrap(pg_mesh_corners(mesh))[1].edgeID
        var marked: PGMeshRef?
        let flags = UInt32(PG_EDGE_SEAM.rawValue | PG_EDGE_SHARP.rawValue)
        XCTAssertEqual(pg_mesh_set_edge_flags(mesh, [shared], 1, flags, 0, &marked, nil), PG_OK)
        return try XCTUnwrap(marked)
    }

    private func preview(_ mesh: PGMeshRef, slide: Double, lift: Double = 0) throws -> PGMeshRef {
        var matrix = PGMat4d()
        matrix.m.0 = 1
        matrix.m.5 = 1
        matrix.m.10 = 1
        matrix.m.15 = 1
        matrix.m.12 = slide
        matrix.m.14 = lift
        let id = try XCTUnwrap(pg_mesh_vertices(mesh))[1].id
        var output: PGMeshRef?
        XCTAssertEqual(pg_mesh_transform_vertices(mesh, [id], 1, matrix, .init(), false, 0, PG_FALLOFF_SMOOTH,
                                                  &output, nil, nil), PG_OK)
        return try XCTUnwrap(output)
    }

    private func stack(_ mesh: PGMeshRef, weld: Bool = false, scale: Double = 1, copies: UInt32 = 2) throws -> PGMeshRef {
        var mirror: PGMeshRef?, subdivided: PGMeshRef?, result: PGMeshRef?
        defer { pg_mesh_release(mirror); pg_mesh_release(subdivided) }
        XCTAssertEqual(pg_modifier_mirror(mesh, PG_AXIS_X, weld, 1e-6, false, 0, &mirror, nil), PG_OK)
        XCTAssertEqual(pg_modifier_subdivide(mirror, 1, true, 0, &subdivided, nil), PG_OK)
        XCTAssertEqual(pg_modifier_array(subdivided, copies, .init(x: 8, y: 0, z: 0), .init(),
                                         .init(x: scale, y: 1, z: 1), 0, &result, nil), PG_OK)
        return try XCTUnwrap(result)
    }

    private func digest(_ mesh: PGMeshRef) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 32)
        pg_mesh_compute_hash(mesh, &bytes)
        return bytes
    }

    // Round-tripping creates unrelated topology with the same IDs and attributes.
    // Compare against a cold stack, including all records and the next element ID.
    private func checkCold(_ mesh: PGMeshRef, weld: Bool = false, scale: Double = 1, copies: UInt32 = 2) throws {
        var buffer = PGByteBuffer(), decoded: PGMeshRef?
        defer { pg_byte_buffer_free(&buffer); pg_mesh_release(decoded) }
        XCTAssertEqual(pg_mesh_encode_mpmesh(mesh, &buffer, nil), PG_OK)
        XCTAssertEqual(pg_mesh_decode_mpmesh(buffer.data, buffer.size, false, &decoded, nil), PG_OK)
        let warm = try stack(mesh, weld: weld, scale: scale, copies: copies)
        defer { pg_mesh_release(warm) }
        let cold = try stack(XCTUnwrap(decoded), weld: weld, scale: scale, copies: copies)
        defer { pg_mesh_release(cold) }
        XCTAssertEqual(pg_mesh_validate(warm, nil), PG_OK)
        XCTAssertEqual(digest(warm), digest(cold))

        // The record hash alone cannot detect stale cached corner and edge indices.
        var warmChild: PGMeshRef?, coldChild: PGMeshRef?
        defer { pg_mesh_release(warmChild); pg_mesh_release(coldChild) }
        XCTAssertEqual(pg_modifier_subdivide(warm, 1, true, 0, &warmChild, nil), PG_OK)
        XCTAssertEqual(pg_modifier_subdivide(cold, 1, true, 0, &coldChild, nil), PG_OK)
        XCTAssertEqual(digest(try XCTUnwrap(warmChild)), digest(try XCTUnwrap(coldChild)))
    }

    func testSiblingSlidesRefreshSurfaceAndAllowUndoAfterIntermediateRelease() throws {
        let base = try twoSeamedQuads()
        defer { pg_mesh_release(base) }
        let held: PGMeshRef
        do {
            let first = try preview(base, slide: 0.1)
            defer { pg_mesh_release(first) }
            held = try stack(first)
        }
        defer { pg_mesh_release(held) }
        let original = digest(held)
        let next = try preview(base, slide: -0.2)
        defer { pg_mesh_release(next) }
        let moved = try stack(next)
        defer { pg_mesh_release(moved) }
        XCTAssertNotEqual(digest(moved), original)
        try checkCold(next)

        let corner = try XCTUnwrap(pg_mesh_corners(next))[1]
        var marked: PGMeshRef?, shifted: PGMeshRef?, masked: PGMeshRef?
        defer { pg_mesh_release(marked); pg_mesh_release(shifted); pg_mesh_release(masked) }
        XCTAssertEqual(pg_mesh_set_edge_flags(next, [corner.edgeID], 1, 0, UInt32(PG_EDGE_SEAM.rawValue), &marked, nil), PG_OK)
        XCTAssertEqual(pg_uv_transform_corners(marked, [corner.id], 1, .init(x: 0.25, y: 0), 0,
                                               .init(x: 1, y: 1), .init(), &shifted, nil), PG_OK)
        XCTAssertEqual(pg_mesh_mask_invert(shifted, &masked), PG_OK)
        try checkCold(XCTUnwrap(masked))

        let undo = try preview(base, slide: 0.1)
        defer { pg_mesh_release(undo) }
        let restored = try stack(undo)
        defer { pg_mesh_release(restored) }
        XCTAssertEqual(digest(restored), original)
        XCTAssertEqual(digest(held), original)
    }

    private func encoded(_ mesh: PGMeshRef) throws -> [UInt8] {
        var buffer = PGByteBuffer()
        defer { pg_byte_buffer_free(&buffer) }
        XCTAssertEqual(pg_mesh_encode_mpmesh(mesh, &buffer, nil), PG_OK)
        return Array(UnsafeBufferPointer(start: try XCTUnwrap(buffer.data), count: buffer.size))
    }

    private func roundTrip(_ mesh: PGMeshRef, version: UInt8) throws -> PGMeshRef {
        let bytes = try encoded(mesh)
        XCTAssertEqual(bytes[4], version)
        var output: PGMeshRef?
        XCTAssertEqual(pg_mesh_decode_mpmesh(bytes, bytes.count, false, &output, nil), PG_OK)
        let decoded = try XCTUnwrap(output)
        XCTAssertEqual(try encoded(decoded), bytes)
        XCTAssertEqual(digest(decoded), digest(mesh))
        return decoded
    }

    func testTransformSplitHistoryRoundTripsAndExplicitTriangulationClearsIt() throws {
        let base = try twoSeamedQuads()
        defer { pg_mesh_release(base) }
        var layered: PGMeshRef?
        defer { pg_mesh_release(layered) }
        XCTAssertEqual(pg_mesh_edit_layer(base, false, PG_LAYER_ADD, 0, 0, "Detail", nil, nil, 0, &layered), PG_OK)
        for source in [base, try XCTUnwrap(layered)] {
            let legacy: UInt8 = source == base ? 1 : 2
            let original = try roundTrip(source, version: legacy)
            defer { pg_mesh_release(original) }
            let split = try preview(original, slide: 0, lift: 0.2)
            defer { pg_mesh_release(split) }
            XCTAssertEqual(pg_mesh_face_count(split), 4)
            let decoded = try roundTrip(split, version: 3)
            defer { pg_mesh_release(decoded) }
            let moved = try preview(decoded, slide: 0.1)
            defer { pg_mesh_release(moved) }
            let copy = try XCTUnwrap(pg_mesh_clone(moved))
            defer { pg_mesh_release(copy) }
            XCTAssertEqual(try encoded(copy), try encoded(moved))
            XCTAssertEqual(try encoded(copy)[4], 3)
            var explicit: PGMeshRef?
            defer { pg_mesh_release(explicit) }
            XCTAssertEqual(pg_mesh_commit_triangulate(decoded, &explicit, nil, nil), PG_OK)
            let triangles = try XCTUnwrap(explicit)
            XCTAssertEqual(pg_mesh_face_count(triangles), 4)
            XCTAssertEqual(try encoded(triangles)[4], legacy)
            XCTAssertNotEqual(digest(triangles), digest(decoded))
            XCTAssertEqual(try encoded(decoded), try encoded(split))

            // Two records at the end. Reject retired/live ID collisions,
            // missing children, corrupt loops and duplicate claims even in preview mode.
            let bytes = try encoded(split), start = bytes.count - 192
            for offset in [0, 8, 16, 24, 32, 64, 96] {
                var corrupt = bytes
                let field = start + offset
                let replacement = offset == 96 ? start : start + 8
                corrupt.replaceSubrange(field..<(field + 8), with: bytes[replacement..<(replacement + 8)])
                if offset == 8 { corrupt[field] = 0 }
                var refused: PGMeshRef?
                XCTAssertEqual(pg_mesh_decode_mpmesh(corrupt, corrupt.count, true, &refused, nil), PG_ERR_MALFORMED_BINARY)
                XCTAssertNil(refused)
            }
        }
    }

    func testSplitLookupPreservesShuffledRecordsAndRejectsBadDiagonals() throws {
        let base = try twoSeamedQuads()
        defer { pg_mesh_release(base) }
        let cut = try preview(base, slide: 0, lift: 0.25)
        defer { pg_mesh_release(cut) }
        let original = try encoded(cut)
        // This fixture has no extra layers. Its last section contains two 96-byte splits.
        let start = original.count - 192
        func swapped(_ bytes: [UInt8]) -> [UInt8] {
            var result = bytes
            for i in start..<(start + 96) { result.swapAt(i, i + 96) }
            return result
        }
        let shuffled = swapped(original)
        var decoded: PGMeshRef?
        defer { pg_mesh_release(decoded) }
        XCTAssertEqual(pg_mesh_decode_mpmesh(shuffled, shuffled.count, false, &decoded, nil), PG_OK)
        let reopened = try XCTUnwrap(decoded)
        XCTAssertEqual(try encoded(reopened), shuffled)
        XCTAssertNotEqual(digest(reopened), digest(cut))
        let ordered = try roundTrip(cut, version: 3)
        defer { pg_mesh_release(ordered) }
        XCTAssertGreaterThanOrEqual(pg_mesh_estimated_memory_bytes(reopened),
                                    pg_mesh_estimated_memory_bytes(ordered) + 2 * MemoryLayout<UInt32>.stride)
        let direct = try preview(ordered, slide: 0.125, lift: 0.0625)
        defer { pg_mesh_release(direct) }
        let moved = try preview(reopened, slide: 0.125, lift: 0.0625)
        defer { pg_mesh_release(moved) }
        XCTAssertEqual(try encoded(moved), swapped(try encoded(direct)))
        XCTAssertEqual(try encoded(reopened), shuffled)
        XCTAssertEqual(try encoded(cut), original)

        var zero = shuffled, duplicate = shuffled, missing = shuffled, empty = shuffled
        let diagonal = start + 24
        zero.replaceSubrange(diagonal..<(diagonal + 8), with: [UInt8](repeating: 0, count: 8))
        duplicate.replaceSubrange(diagonal..<(diagonal + 8), with: shuffled[(diagonal + 96)..<(diagonal + 104)])
        // The next unassigned element ID cannot identify a live diagonal.
        missing.replaceSubrange(diagonal..<(diagonal + 8), with: shuffled[24..<32])
        // Zero the count and byte length of the fifth directory entry.
        let count = 40 + 4 * 32 + 16
        empty.replaceSubrange(count..<(count + 16), with: [UInt8](repeating: 0, count: 16))
        empty.removeLast(192)
        for bad in [zero, duplicate, missing, empty] {
            for fallback in [false, true] {
                var result: PGMeshRef?
                defer { pg_mesh_release(result) }
                XCTAssertEqual(pg_mesh_decode_mpmesh(bad, bad.count, fallback, &result, nil), PG_ERR_MALFORMED_BINARY)
                XCTAssertNil(result)
            }
        }
    }

    func testReplicaBudgetsIncludeSplitLookupStorage() throws {
        let base = try twoSeamedQuads()
        defer { pg_mesh_release(base) }
        let cut = try preview(base, slide: 0, lift: 0.25)
        defer { pg_mesh_release(cut) }
        let source = try roundTrip(cut, version: 3)
        defer { pg_mesh_release(source) }
        var triangles: PGMeshRef?
        defer { pg_mesh_release(triangles) }
        XCTAssertEqual(pg_mesh_commit_triangulate(source, &triangles, nil, nil), PG_OK)
        let plain = try XCTUnwrap(triangles)
        // Identical topology. The ordered source owns a header and two 96-byte records.
        let history = UInt64(pg_mesh_estimated_memory_bytes(source) - pg_mesh_estimated_memory_bytes(plain))
        XCTAssertGreaterThan(history, 192)
        let mirror = pg_modifier_preflight_mirror(source, PG_AXIS_X, false, 8)
        let array = pg_modifier_preflight_array(source, 3, 12)
        XCTAssertEqual(mirror.status, PG_OK)
        XCTAssertEqual(array.status, PG_OK)
        // Replicas may require a UInt32 slot for every original and copied split.
        let indexBytes = UInt64(MemoryLayout<UInt32>.stride)
        let plainMirror = pg_modifier_preflight_mirror(plain, PG_AXIS_X, false, 8)
        let plainArray = pg_modifier_preflight_array(plain, 3, 12)
        XCTAssertGreaterThanOrEqual(mirror.estimatedBytes, plainMirror.estimatedBytes + history + 192 + 4 * indexBytes)
        XCTAssertGreaterThanOrEqual(array.estimatedBytes, plainArray.estimatedBytes + history + 384 + 6 * indexBytes)
        XCTAssertEqual(pg_modifier_preflight_array(source, 1, 4).estimatedBytes,
                       pg_modifier_preflight_array(plain, 1, 4).estimatedBytes)
        XCTAssertEqual(pg_modifier_preflight_mirror(source, PG_AXIS_X, true, 8).estimatedBytes,
                       pg_modifier_preflight_mirror(plain, PG_AXIS_X, true, 8).estimatedBytes)
    }

    func testSplitLookupRechecksLiveDiagonalSeamsAcrossSiblingEdits() throws {
        let base = try twoSeamedQuads()
        defer { pg_mesh_release(base) }
        let cut = try preview(base, slide: 0, lift: 0.25)
        defer { pg_mesh_release(cut) }
        let saved = try encoded(cut)
        let old = Set(UnsafeBufferPointer(start: pg_mesh_edges(base), count: pg_mesh_edge_count(base)).map(\.id))
        let diagonals = UnsafeBufferPointer(start: pg_mesh_edges(cut), count: pg_mesh_edge_count(cut))
            .map(\.id).filter { !old.contains($0) }
        XCTAssertEqual(diagonals.count, 2)
        var marked: PGMeshRef?, explicit: PGMeshRef?
        defer { pg_mesh_release(marked); pg_mesh_release(explicit) }
        XCTAssertEqual(pg_mesh_set_edge_flags(cut, diagonals, diagonals.count, UInt32(PG_EDGE_SEAM.rawValue),
                                              0, &marked, nil), PG_OK)
        XCTAssertEqual(pg_mesh_commit_triangulate(marked, &explicit, nil, nil), PG_OK)
        func movedNormals(_ source: PGMeshRef) throws -> [SIMD3<Float>] {
            let moved = try preview(source, slide: 0.125, lift: 0.0625)
            defer { pg_mesh_release(moved) }
            return UnsafeBufferPointer(start: pg_mesh_corners(moved), count: pg_mesh_corner_count(moved))
                .map { SIMD3($0.splitNormal.x, $0.splitNormal.y, $0.splitNormal.z) }
        }
        let initial = try movedNormals(cut)
        let broken = try movedNormals(XCTUnwrap(marked))
        XCTAssertEqual(broken, try movedNormals(XCTUnwrap(explicit)))
        XCTAssertNotEqual(broken, initial)
        XCTAssertEqual(try movedNormals(cut), initial)
        XCTAssertEqual(try encoded(cut), saved)
    }

    func testWideSplitEditMatchesIndependentLocalEdits() throws {
        let base = try twoSeamedQuads()
        defer { pg_mesh_release(base) }
        let cut = try preview(base, slide: 0, lift: 0.25)
        defer { pg_mesh_release(cut) }
        var array: PGMeshRef?
        defer { pg_mesh_release(array) }
        XCTAssertEqual(pg_modifier_array(cut, 32, .init(x: 4, y: 0, z: 0), .init(),
                                         .init(x: 1, y: 1, z: 1), 128, &array, nil), PG_OK)
        let mesh = try XCTUnwrap(array)
        let before = try encoded(mesh)
        let vertices = try XCTUnwrap(pg_mesh_vertices(mesh))
        let ids = (0..<32).map { vertices[6 * $0 + 1].id }
        func lifted(_ source: PGMeshRef, _ selection: [UInt64]) throws -> PGMeshRef {
            var matrix = PGMat4d()
            matrix.m.0 = 1
            matrix.m.5 = 1
            matrix.m.10 = 1
            matrix.m.15 = 1
            matrix.m.14 = 0.0625
            var output: PGMeshRef?
            XCTAssertEqual(pg_mesh_transform_vertices(source, selection, selection.count, matrix, .init(),
                                                      false, 0, PG_FALLOFF_SMOOTH, &output, nil, nil), PG_OK)
            return try XCTUnwrap(output)
        }
        let wide = try lifted(mesh, ids)
        defer { pg_mesh_release(wide) }
        var local = try XCTUnwrap(pg_mesh_clone(mesh))
        defer { pg_mesh_release(local) }
        // Each replica is disjoint, so the edit order cannot change its fan.
        for id in ids.reversed() {
            let next = try lifted(local, [id])
            pg_mesh_release(local)
            local = next
        }
        XCTAssertEqual(try encoded(wide), try encoded(local))
        XCTAssertEqual(try encoded(mesh), before)
    }

    func testDisjointReplicasCarryOnlyRealTransformDescendants() throws {
        let base = try twoSeamedQuads()
        defer { pg_mesh_release(base) }
        let split = try preview(base, slide: 0, lift: 0.2)
        defer { pg_mesh_release(split) }
        var mirror: PGMeshRef?, array: PGMeshRef?, welded: PGMeshRef?
        defer { pg_mesh_release(mirror); pg_mesh_release(array); pg_mesh_release(welded) }
        XCTAssertEqual(pg_modifier_mirror(split, PG_AXIS_X, false, 0, false, 8, &mirror, nil), PG_OK)
        let reflection = try roundTrip(XCTUnwrap(mirror), version: 3)
        defer { pg_mesh_release(reflection) }
        XCTAssertEqual(pg_mesh_face_count(reflection), 8)
        XCTAssertEqual(pg_modifier_array(reflection, 3, .init(x: 8, y: 0, z: 0), .init(),
                                         .init(x: -1, y: 1, z: 1), 24, &array, nil), PG_OK)
        let copies = try roundTrip(XCTUnwrap(array), version: 3)
        defer { pg_mesh_release(copies) }
        XCTAssertEqual(pg_mesh_face_count(copies), 24)
        XCTAssertEqual(pg_modifier_mirror(split, PG_AXIS_X, true, 1e-6, false, 8, &welded, nil), PG_OK)
        XCTAssertEqual(try encoded(XCTUnwrap(welded))[4], 1)
        XCTAssertEqual(pg_mesh_face_count(split), 4)
    }

    func testSubdivisionUsesOnlyContinuousSplitPairsAndExactBudget() throws {
        let base = try twoSeamedQuads()
        defer { pg_mesh_release(base) }
        let split = try preview(base, slide: 0, lift: 0.2)
        defer { pg_mesh_release(split) }
        let source = try roundTrip(split, version: 3)
        defer { pg_mesh_release(source) }
        let before = try encoded(source)
        func check(_ mesh: PGMeshRef?, _ faces: Int) throws {
            let pre = pg_modifier_preflight_subdivide(mesh, 1, UInt64(2 * faces))
            XCTAssertEqual(pre.status, PG_OK)
            XCTAssertEqual(pre.estimatedTriangles, UInt64(2 * faces))
            var smooth: PGMeshRef?
            defer { pg_mesh_release(smooth) }
            XCTAssertEqual(pg_modifier_subdivide(mesh, 1, true, UInt64(2 * faces - 1), &smooth, nil), PG_ERR_LIMIT_EXCEEDED)
            XCTAssertNil(smooth)
            XCTAssertEqual(pg_modifier_subdivide(mesh, 1, true, UInt64(2 * faces), &smooth, nil), PG_OK)
            XCTAssertEqual(pg_mesh_face_count(smooth), faces)
            XCTAssertEqual(pg_mesh_validate(smooth, nil), PG_OK)
        }
        try check(source, 8)
        XCTAssertEqual(pg_modifier_preflight_subdivide_faces(source, 1, 24).estimatedTriangles, 24)
        var explicit: PGMeshRef?, zero: PGMeshRef?, mirror: PGMeshRef?
        defer { pg_mesh_release(explicit); pg_mesh_release(zero); pg_mesh_release(mirror) }
        XCTAssertEqual(pg_modifier_subdivide(source, 0, true, 4, &zero, nil), PG_OK)
        XCTAssertEqual(try encoded(XCTUnwrap(zero)), before)
        XCTAssertEqual(pg_mesh_commit_triangulate(source, &explicit, nil, nil), PG_OK)
        try check(explicit, 12)
        XCTAssertEqual(pg_modifier_mirror(source, PG_AXIS_X, false, 0, false, 8, &mirror, nil), PG_OK)
        try check(mirror, 16)
        for x in [-1.0, 1.0] {
            var matrix = PGMat4d(), transformed: PGMeshRef?
            matrix.m.0 = x
            matrix.m.5 = 1
            matrix.m.10 = 1
            matrix.m.15 = 1
            defer { pg_mesh_release(transformed) }
            XCTAssertEqual(pg_mesh_apply_transform(source, matrix, &transformed, nil), PG_OK)
            let reloaded = try roundTrip(XCTUnwrap(transformed), version: 3)
            defer { pg_mesh_release(reloaded) }
            try check(reloaded, 8)
        }

        let oldEdges = Set(UnsafeBufferPointer(start: pg_mesh_edges(base), count: pg_mesh_edge_count(base)).map(\.id))
        let corners = UnsafeBufferPointer(start: pg_mesh_corners(source), count: pg_mesh_corner_count(source))
        let i = try XCTUnwrap(corners.firstIndex { !oldEdges.contains($0.edgeID) })
        let c = corners[i]
        for flag in [UInt32(PG_EDGE_SEAM.rawValue), UInt32(PG_EDGE_SHARP.rawValue), UInt32(PG_EDGE_CREASE.rawValue)] {
            var marked: PGMeshRef?
            defer { pg_mesh_release(marked) }
            XCTAssertEqual(pg_mesh_set_edge_flags(source, [c.edgeID], 1, flag, 0, &marked, nil), PG_OK)
            try check(marked, 10)
        }
        var pinned: PGMeshRef?, uv: PGMeshRef?, colored: PGMeshRef?, changed: PGMeshRef?, hidden: PGMeshRef?
        defer {
            pg_mesh_release(pinned); pg_mesh_release(uv); pg_mesh_release(colored)
            pg_mesh_release(changed); pg_mesh_release(hidden)
        }
        XCTAssertEqual(pg_uv_set_pins(source, [c.id], 1, true, &pinned, nil), PG_OK)
        try check(pinned, 10)
        var active: PGMeshRef?
        defer { pg_mesh_release(active) }
        XCTAssertEqual(pg_uv_transform_corners(source, [c.id], 1, .init(x: 0.125, y: 0), 0,
                                               .init(x: 1, y: 1), .init(), &active, nil), PG_OK)
        try check(active, 10)
        var coords = corners.map(\.uv)
        coords[i].x += 0.5
        XCTAssertEqual(pg_mesh_edit_layer(source, false, PG_LAYER_ADD, 0, 0, "Back", coords, nil, coords.count, &uv), PG_OK)
        try check(uv, 10)
        var colors = Array(repeating: PGVec4f(x: 1, y: 0, z: 0, w: 1), count: corners.count)
        colors[i].y = 1
        XCTAssertEqual(pg_mesh_edit_layer(source, true, PG_LAYER_ADD, 0, 0, "Paint", nil, colors, colors.count, &colored), PG_OK)
        try check(colored, 10)
        let points = UnsafeBufferPointer(start: pg_mesh_vertices(source), count: pg_mesh_vertex_count(source)).map(\.position)
        var normals = corners.map(\.splitNormal)
        normals[i] = .init(x: 0, y: 1, z: 0)
        XCTAssertEqual(pg_mesh_replace_positions_and_normals(source, points, points.count, normals, normals.count, &changed, nil), PG_OK)
        try check(changed, 10)
        XCTAssertEqual(pg_mesh_set_face_sets(source, [UInt32(PG_FACE_SCULPT_HIDDEN.rawValue), 0, 0, 0], 4, &hidden), PG_OK)
        try check(hidden, 10)
        XCTAssertEqual(try encoded(source), before)
        try check(source, 8)
    }

    // Analytic reference for twoSeamedQuads. The sharp shared edge gives each
    // corner a single-face fan. Both unit squares start with +Z normals and
    // a quarter-turn wedge, with the authored tilt pointing along +X.
    private func liftedQuadNormals(_ points: [PGVec3d]) -> [PGVec3f] {
        let tilt = atan2(Double(Float(0.6)), Double(Float(0.8)))
        var result: [PGVec3f] = []
        for indices in [[0, 1, 4, 3], [1, 2, 5, 4]] {
            let p = indices.map { SIMD3<Double>(points[$0].x, points[$0].y, points[$0].z) }
            let n = simd_normalize(simd_cross(p[2] - p[0], p[3] - p[1]))
            for i in 0..<4 {
                let a = simd_normalize(p[(i + 1) % 4] - p[i])
                let b = simd_normalize(p[(i + 3) % 4] - p[i])
                let u = simd_normalize(a - simd_dot(a, n) * n)
                let v = simd_normalize(b - simd_dot(b, n) * n)
                let wedge = acos(simd_dot(u, v))
                // +X starts on the first ray at corner 0 and the last ray
                // at corner 3. Corners 1 and 2 divide the outside arc in thirds.
                let third = (2 * Double.pi - wedge) / 3
                let azimuth = [0, wedge + 2 * third, wedge + third, wedge][i]
                let tangent = cos(azimuth) * u + sin(azimuth) * simd_cross(n, u)
                // The original mean angle to the two rays was pi/2.
                let polar = tilt * (acos(simd_dot(a, n)) + acos(simd_dot(b, n))) / Double.pi
                let direction = cos(polar) * n + sin(polar) * tangent
                result.append(.init(x: Float(direction.x), y: Float(direction.y), z: Float(direction.z)))
            }
        }
        return result
    }

    func testLiftMatchesIntactQuadSamplesAfterReload() throws {
        let base = try twoSeamedQuads()
        defer { pg_mesh_release(base) }
        var pinned: PGMeshRef?, colored: PGMeshRef?, layered: PGMeshRef?, intact: PGMeshRef?
        defer { pg_mesh_release(pinned); pg_mesh_release(colored); pg_mesh_release(layered); pg_mesh_release(intact) }
        let ids = try XCTUnwrap(pg_mesh_corners(base))
        XCTAssertEqual(pg_uv_set_pins(base, [ids[1].id, ids[6].id], 2, true, &pinned, nil), PG_OK)
        let colors = (0..<8).map { PGVec4f(x: Float($0) / 8, y: 0, z: 1, w: 1) }
        XCTAssertEqual(pg_mesh_edit_layer(pinned, true, PG_LAYER_ADD, 0, 0, "Paint", nil, colors, 8, &colored), PG_OK)
        XCTAssertEqual(pg_mesh_edit_layer(colored, false, PG_LAYER_ADD, 0, 0, "Back", nil, nil, 0, &layered), PG_OK)
        let source = try XCTUnwrap(layered)
        let originalBytes = try encoded(source)
        guard pg_mesh_vertex_count(source) == 6, pg_mesh_corner_count(source) == 8 else {
            return XCTFail("Expected two quads sharing one edge")
        }
        var points = UnsafeBufferPointer(start: pg_mesh_vertices(source), count: 6).map(\.position)
        points[1].z += 0.2
        let directions = liftedQuadNormals(points)
        let split = try preview(source, slide: 0, lift: 0.2)
        defer { pg_mesh_release(split) }
        let reloaded = try roundTrip(split, version: 3)
        defer { pg_mesh_release(reloaded) }
        // Reverse both siblings and reload before undoing the reversal.
        // This includes authored normals, the second UV layer, pins and color.
        var reversed: PGMeshRef?, restored: PGMeshRef?
        defer { pg_mesh_release(reversed); pg_mesh_release(restored) }
        XCTAssertEqual(pg_mesh_recalculate_normals(reloaded, false, &reversed, nil), PG_OK)
        let flipped = try roundTrip(XCTUnwrap(reversed), version: 3)
        defer { pg_mesh_release(flipped) }
        XCTAssertEqual(pg_modifier_preflight_subdivide(flipped, 1, 16).status, PG_OK)
        XCTAssertEqual(pg_mesh_flip_normals(flipped, nil, 0, &restored, nil), PG_OK)
        XCTAssertEqual(try encoded(XCTUnwrap(restored)), try encoded(reloaded))
        guard pg_mesh_vertex_count(split) == points.count, pg_mesh_corner_count(split) == 12 else {
            return XCTFail("Expected four triangles on the six input vertices")
        }
        let moved = try XCTUnwrap(pg_mesh_vertices(split))
        for (i, p) in points.enumerated() {
            let actual = moved[i].position
            XCTAssertEqual([actual.x, actual.y, actual.z], [p.x, p.y, p.z])
        }
        // The same vertex can have distinct normals on opposite sides of the seam.
        let original = UnsafeBufferPointer(start: pg_mesh_corners(source), count: pg_mesh_corner_count(source))
        let edited = UnsafeBufferPointer(start: pg_mesh_corners(split), count: pg_mesh_corner_count(split))
        for (i, corner) in original.enumerated() {
            let authored = corner.splitNormal
            XCTAssertEqual([authored.x, authored.y, authored.z], [0.6, 0, 0.8])
            let samples = edited.filter {
                $0.vertexID == corner.vertexID && $0.uv.x == corner.uv.x && $0.uv.y == corner.uv.y
            }
            XCTAssertFalse(samples.isEmpty)
            let expected = directions[i]
            for sample in samples {
                let value = sample.splitNormal
                XCTAssertEqual([value.x, value.y, value.z], [expected.x, expected.y, expected.z])
            }
        }
        XCTAssertTrue(directions.prefix(4).allSatisfy { $0.x < 0.6 && $0.y > 0 })
        XCTAssertTrue(directions.suffix(4).allSatisfy { $0.x > 0.6 && $0.y > 0 })
        XCTAssertEqual(pg_mesh_replace_positions_and_normals(layered, points, 6, directions, directions.count,
                                                             &intact, nil), PG_OK)
        XCTAssertEqual(pg_mesh_face_count(intact), 2)
        var actual: PGMeshRef?, control: PGMeshRef?
        defer { pg_mesh_release(actual); pg_mesh_release(control) }
        XCTAssertEqual(pg_modifier_subdivide(reloaded, 1, true, 16, &actual, nil), PG_OK)
        XCTAssertEqual(pg_modifier_subdivide(intact, 1, true, 16, &control, nil), PG_OK)
        let a = try XCTUnwrap(pg_mesh_corners(actual)), b = try XCTUnwrap(pg_mesh_corners(control))
        let u = try XCTUnwrap(pg_mesh_inactive_uv_layer(actual, 1)), v = try XCTUnwrap(pg_mesh_inactive_uv_layer(control, 1))
        var paint = PGLayerInfo()
        XCTAssertTrue(pg_mesh_layer_info(colored, true, 0, &paint))
        let ca = try XCTUnwrap(pg_mesh_color_layer(actual, paint.id))
        let cb = try XCTUnwrap(pg_mesh_color_layer(control, paint.id))
        guard pg_mesh_corner_count(actual) == 32, pg_mesh_corner_count(control) == 32 else {
            return XCTFail("Expected two refined quads")
        }
        for i in 0..<32 {
            XCTAssertEqual(a[i].flags, b[i].flags)
            XCTAssertEqual([a[i].uv.x, a[i].uv.y, u[i].x, u[i].y], [b[i].uv.x, b[i].uv.y, v[i].x, v[i].y])
            XCTAssertEqual([ca[i].x, ca[i].y, ca[i].z, ca[i].w], [cb[i].x, cb[i].y, cb[i].z, cb[i].w])
            let x = a[i].splitNormal, y = b[i].splitNormal
            XCTAssertEqual([x.x, x.y, x.z], [y.x, y.y, y.z])
        }
        XCTAssertEqual(try encoded(source), originalBytes)
    }

    func testSplitHistoryRechecksConcaveFoldedAndCollapsedOutlines() throws {
        let base = try twoSeamedQuads()
        defer { pg_mesh_release(base) }
        let split = try preview(base, slide: 0, lift: 0.2)
        defer { pg_mesh_release(split) }
        var points = UnsafeBufferPointer(start: pg_mesh_vertices(base), count: 6).map(\.position)
        for y in [0.8, 1.5] {
            // Move one corner into the first quad, then across its opposite
            // edge. Both triangles remain valid but their union is unsafe.
            points[0] = .init(x: 1.8, y: y, z: 0)
            var bent: PGMeshRef?
            defer { pg_mesh_release(bent) }
            XCTAssertEqual(pg_mesh_replace_positions_and_normals(split, points, 6, nil, 0, &bent, nil), PG_OK)
            XCTAssertEqual(pg_modifier_preflight_subdivide(bent, 1, 20).estimatedTriangles, 20)
        }
        points[0] = points[1]
        var collapsed: PGMeshRef?
        XCTAssertNotEqual(pg_mesh_replace_positions_and_normals(split, points, 6, nil, 0, &collapsed, nil), PG_OK)
        XCTAssertNil(collapsed)
        XCTAssertEqual(pg_modifier_preflight_subdivide(split, 1, 16).status, PG_OK)
    }

    func testReplicaChangesRecheckWindingWeldSplitsAndBudgets() throws {
        let base = try twoSeamedQuads(offset: -1)
        defer { pg_mesh_release(base) }
        let held = try stack(base)
        defer { pg_mesh_release(held) }
        let moved = try preview(base, slide: 0.1)
        defer { pg_mesh_release(moved) }
        try checkCold(moved, scale: 2)
        try checkCold(moved, scale: -1)
        try checkCold(moved, scale: -1, copies: 3)
        try checkCold(moved, weld: true)
        let split = try preview(base, slide: 0, lift: 0.2)
        defer { pg_mesh_release(split) }
        XCTAssertGreaterThan(pg_mesh_face_count(split), pg_mesh_face_count(base))
        try checkCold(split)
        var rejected: PGMeshRef?
        XCTAssertEqual(pg_modifier_mirror(moved, PG_AXIS_X, false, 0, false, 7, &rejected, nil), PG_ERR_LIMIT_EXCEEDED)
        XCTAssertNil(rejected)
        try checkCold(moved)
    }

    func testQ08ReplicaWindingEdgesNormalsUVsMaterialsAndTangentSigns() throws {
        let source = try twoSeamedQuads()
        defer { pg_mesh_release(source) }
        let originalVertices = try XCTUnwrap(pg_mesh_vertices(source))
        let originalCorners = try XCTUnwrap(pg_mesh_corners(source))
        let originalEdges = try XCTUnwrap(pg_mesh_edges(source))
        let originalFaces = try XCTUnwrap(pg_mesh_faces(source))
        let firstID = pg_mesh_get_next_element_id(source)
        let edges = pg_mesh_edge_count(source)
        for mirrored in [true, false] {
            var output: PGMeshRef?
            if mirrored {
                XCTAssertEqual(pg_modifier_mirror(source, PG_AXIS_X, false, 0, false, 0, &output, nil), PG_OK)
            } else {
                XCTAssertEqual(pg_modifier_array(source, 2, .init(x: 5, y: 6, z: 2), .init(x: 0, y: 0, z: .pi / 2),
                                                  .init(x: -2, y: 3, z: 1), 0, &output, nil), PG_OK)
            }
            let mesh = try XCTUnwrap(output)
            defer { pg_mesh_release(mesh) }
            XCTAssertEqual(pg_mesh_validate(mesh, nil), PG_OK)
            XCTAssertEqual(pg_mesh_vertex_count(mesh), 12)
            XCTAssertEqual(pg_mesh_face_count(mesh), 4)
            XCTAssertEqual(pg_mesh_edge_count(mesh), edges * 2)
            XCTAssertEqual(pg_mesh_corner_count(mesh), 16)
            let vertices = try XCTUnwrap(pg_mesh_vertices(mesh))
            let corners = try XCTUnwrap(pg_mesh_corners(mesh))
            let faces = try XCTUnwrap(pg_mesh_faces(mesh))
            let outEdges = try XCTUnwrap(pg_mesh_edges(mesh))
            for i in 0..<6 {
                let p = originalVertices[i].position
                XCTAssertEqual(vertices[i].id, originalVertices[i].id)
                XCTAssertEqual(vertices[i + 6].position.x, mirrored ? -p.x : 5 - 3 * p.y, accuracy: 1e-12)
                XCTAssertEqual(vertices[i + 6].position.y, mirrored ? p.y : 6 - 2 * p.x, accuracy: 1e-12)
                XCTAssertEqual(vertices[i + 6].position.z, mirrored ? 0 : 2, accuracy: 1e-12)
            }
            for i in 0..<edges {
                XCTAssertEqual(outEdges[i].id, originalEdges[i].id)
                XCTAssertEqual(outEdges[i + edges].flags, originalEdges[i].flags)
            }
            let display = try XCTUnwrap(pg_mesh_triangulate_display(mesh, nil))
            defer { pg_display_mesh_release(display) }
            let rendered = try XCTUnwrap(pg_display_mesh_vertices(display))
            let normal: SIMD3<Float> = mirrored ? SIMD3(-0.6, 0, 0.8) : simd_normalize(SIMD3(0, -0.3, 0.8))
            for f in 0..<2 {
                XCTAssertEqual(faces[f].id, originalFaces[f].id)
                XCTAssertEqual(faces[f + 2].materialSlot, originalFaces[f].materialSlot)
                XCTAssertEqual(faces[f + 2].flags, originalFaces[f].flags)
                XCTAssertEqual(pg_mesh_face_normal(mesh, faces[f + 2].id).z, 1, accuracy: 1e-12)
                for k in 0..<4 {
                    let slot = 4 * f + k
                    let src = 4 * f + 3 - k
                    let dst = slot + 8
                    let c = corners[dst]
                    XCTAssertEqual(corners[slot].id, originalCorners[slot].id)
                    XCTAssertEqual(c.flags, originalCorners[src].flags)
                    XCTAssertEqual(c.uv.x, originalCorners[src].uv.x)
                    XCTAssertEqual(c.uv.y, originalCorners[src].uv.y)
                    let index = try XCTUnwrap((0..<6).first { originalVertices[$0].id == originalCorners[src].vertexID })
                    XCTAssertEqual(c.vertexID, firstID + UInt64(index))
                    let previous = 4 * f + (2 - k + 4) % 4
                    let edge = try XCTUnwrap((0..<edges).first { originalEdges[$0].id == originalCorners[previous].edgeID })
                    XCTAssertEqual(c.edgeID, outEdges[edges + edge].id)
                    XCTAssertEqual(c.splitNormal.x, normal.x, accuracy: 1e-6)
                    XCTAssertEqual(c.splitNormal.y, normal.y, accuracy: 1e-6)
                    XCTAssertEqual(c.splitNormal.z, normal.z, accuracy: 1e-6)
                    XCTAssertEqual(rendered[dst].tangent.w, -rendered[src].tangent.w)
                }
            }
        }
    }

    func testQ08ArrayRechecksOriginalWhenOnlyItsEdgesFallBelowNewTolerance() throws {
        let mesh = try XCTUnwrap(pg_mesh_create_plane(nil, 1, 1, 8, 8))
        defer { pg_mesh_release(mesh) }
        var output: PGMeshRef?
        // Warm the topology plan with a nearby copy. The wider array raises
        // the tolerance to 0.2. Only the original 0.125 m edges become invalid.
        let scale = PGVec3d(x: 8, y: 8, z: 8)
        XCTAssertEqual(pg_modifier_array(mesh, 2, .init(x: 2, y: 0, z: 0), .init(), scale,
                                         0, &output, nil), PG_OK)
        pg_mesh_release(try XCTUnwrap(output))
        output = nil
        XCTAssertEqual(pg_modifier_array(mesh, 2, .init(x: 2e9, y: 0, z: 0), .init(), scale,
                                         0, &output, nil), PG_ERR_DEGENERATE_GEOMETRY)
        XCTAssertNil(output)
        XCTAssertEqual(pg_mesh_validate(mesh, nil), PG_OK)
    }

    /// An L outline, a dented quad and a quad with one lifted corner. The quick test for copies judges none of them.
    private func oddFaces(onlyLifted: Bool = false) throws -> PGMeshRef {
        let l = [(0.0, 0.0), (2, 0), (2, 1), (1, 1), (1, 2), (0, 2)].map { PGVec3d(x: $0.0, y: $0.1, z: 0) }
        let dented = [(4.0, 0.0), (6, 0), (4.5, 0.5), (4, 2)].map { PGVec3d(x: $0.0, y: $0.1, z: 0) }
        let lifted = [PGVec3d(x: 8, y: 0, z: 0), .init(x: 9, y: 0, z: 0), .init(x: 9, y: 1, z: 6), .init(x: 8, y: 1, z: 0)]
        let points = onlyLifted ? lifted : l + dented + lifted, counts: [UInt32] = onlyLifted ? [4] : [6, 4, 4]
        var mesh: PGMeshRef?
        XCTAssertEqual(pg_mesh_build_from_raw(nil, points, points.count, counts, counts.count, (0..<points.count).map { UInt32($0) }, points.count,
                                              nil, nil, nil, false, &mesh, nil), PG_OK)
        return try XCTUnwrap(mesh)
    }

    func testCopiesOfOddFacesFollowTheValidator() throws {
        let source = try oddFaces(), lifted = try oddFaces(onlyLifted: true)
        defer { pg_mesh_release(source); pg_mesh_release(lifted) }
        var outputs = [PGMeshRef?](repeating: nil, count: 3)
        XCTAssertEqual(pg_modifier_array(source, 5, .init(x: 10, y: 1, z: 0), .init(x: 0.3, y: 0.2, z: 0.1), .init(x: 1, y: 0.8, z: 1.2),
                                         0, &outputs[0], nil), PG_OK)
        XCTAssertEqual(pg_modifier_mirror(source, PG_AXIS_X, false, 0, false, 0, &outputs[1], nil), PG_OK)
        XCTAssertEqual(pg_modifier_subdivide(lifted, 1, true, 0, &outputs[2], nil), PG_OK)
        for (output, faces) in zip(outputs, [15, 6, 4]) {
            let mesh = try XCTUnwrap(output)
            defer { pg_mesh_release(mesh) }
            XCTAssertEqual(pg_mesh_face_count(mesh), faces)
            XCTAssertTrue(pg_mesh_has_validation_certificate(mesh))
            XCTAssertEqual(pg_mesh_validate(mesh, nil), PG_OK)
        }
        // Copies this far apart raise the tolerance above the size of a face. The validator still gives the reason.
        var output: PGMeshRef?, problems = PGDiagnosticList()
        XCTAssertEqual(pg_modifier_array(source, 2, .init(x: 1e11, y: 0, z: 0), .init(), .init(x: 1, y: 1, z: 1), 0, &output, &problems),
                       PG_ERR_DEGENERATE_GEOMETRY)
        XCTAssertNil(output)
        XCTAssertGreaterThan(problems.count, 0)
        pg_diagnostic_list_free(&problems)
    }

    func testLargeDisplayMeshKeepsFaceOrderInEverySlot() throws {
        let n = 90, faces = n * n
        var points: [PGVec3d] = [], indices: [UInt32] = [], counts: [UInt32] = []
        for y in 0...n { for x in 0...n { points.append(.init(x: Double(x), y: Double(y), z: 0)) } }
        for y in 0..<n {
            for x in 0..<n {
                let v = UInt32(y * (n + 1) + x)
                indices += [v, v + 1, v + UInt32(n) + 2, v + UInt32(n) + 1]
                counts.append(4)
            }
        }
        let slots = (0..<faces).map { UInt32([0, 5, 2, 2][($0 / 7) % 4]) }
        var raw: PGMeshRef?
        XCTAssertEqual(pg_mesh_build_from_raw(nil, points, points.count, counts, faces, indices, indices.count, nil, nil, slots, false, &raw, nil), PG_OK)
        let mesh = try XCTUnwrap(raw)
        defer { pg_mesh_release(mesh) }
        let display = try XCTUnwrap(pg_mesh_triangulate_display(mesh, nil))
        defer { pg_display_mesh_release(display) }
        var expected: [UInt32] = [], parts: [[UInt32]] = []
        for slot: UInt32 in [0, 2, 5] {
            let start = expected.count
            for face in 0..<faces where slots[face] == slot { let c = UInt32(face * 4); expected += [c, c + 1, c + 2, c, c + 2, c + 3] }
            parts.append([slot, UInt32(start), UInt32(expected.count - start)])
        }
        XCTAssertEqual(Array(UnsafeBufferPointer(start: pg_display_mesh_indices(display), count: pg_display_mesh_index_count(display))), expected)
        let found = UnsafeBufferPointer(start: pg_display_mesh_submeshes(display), count: pg_display_mesh_submesh_count(display))
        XCTAssertEqual(found.map { [$0.materialSlot, $0.indexOffset, $0.indexCount] }, parts)
        let vertices = try XCTUnwrap(pg_display_mesh_vertices(display)), corners = try XCTUnwrap(pg_mesh_corners(mesh))
        XCTAssertEqual(pg_display_mesh_vertex_count(display), faces * 4)
        XCTAssertTrue((0..<faces * 4).allSatisfy { vertices[$0].vertexID == corners[$0].vertexID && vertices[$0].normal.z == 1 && vertices[$0].materialSlot == slots[$0 / 4] })
        let lines = try XCTUnwrap(pg_display_mesh_wire_indices(display)), edges = try XCTUnwrap(pg_mesh_edges(mesh)), count = pg_mesh_edge_count(mesh)
        XCTAssertEqual(pg_display_mesh_wire_index_count(display), count * 2)
        XCTAssertTrue((0..<count).allSatisfy { i in
            Set([vertices[Int(lines[2 * i])].vertexID, vertices[Int(lines[2 * i + 1])].vertexID]) == [edges[i].v0, edges[i].v1]
        })
    }

    func testQ08ReplicaBudgetsAndToleranceProtectInput() throws {
        let mesh = try twoSeamedQuads()
        defer { pg_mesh_release(mesh) }
        var before = [UInt8](repeating: 0, count: 32)
        pg_mesh_compute_hash(mesh, &before)
        let unit = PGVec3d(x: 1, y: 1, z: 1)
        var output: PGMeshRef?
        XCTAssertEqual(pg_modifier_preflight_array(mesh, 257, 0).status, PG_ERR_LIMIT_EXCEEDED)
        let estimate = pg_modifier_preflight_array(mesh, 257, 1_027)
        XCTAssertEqual(estimate.status, PG_ERR_LIMIT_EXCEEDED)
        XCTAssertEqual(estimate.estimatedTriangles, 1_028)
        XCTAssertGreaterThan(estimate.estimatedBytes, 0)
        XCTAssertEqual(pg_modifier_preflight_array(mesh, .max, .max).status, PG_ERR_OVERFLOW)
        XCTAssertEqual(pg_modifier_array(mesh, 2, .init(x: 1e12, y: 0, z: 0), .init(), unit, 0, &output, nil),
                       PG_ERR_DEGENERATE_GEOMETRY)
        XCTAssertNil(output)
        XCTAssertEqual(pg_modifier_array(mesh, 257, .init(x: 3, y: 0, z: 0), .init(), unit, 1_028, &output, nil), PG_OK)
        let replicas = try XCTUnwrap(output)
        defer { pg_mesh_release(replicas) }
        XCTAssertEqual(pg_mesh_validate(replicas, nil), PG_OK)
        XCTAssertEqual(pg_mesh_face_count(replicas), 514)
        var after = [UInt8](repeating: 0, count: 32)
        pg_mesh_compute_hash(mesh, &after)
        XCTAssertEqual(before, after)
    }

    func testQ08WeldAndBisectKeepSeamPinsMasksAndSplitNormals() throws {
        for (offset, weld, bisect, v, e, slots, marks) in [
            (-1.0, true, false, 10, 13, [2, 7, 2, 7], 2),
            (-1.5, true, true, 10, 13, [2, 7, 2, 7], 2),
            (-2.0, true, true, 6, 7, [7, 7], 1),
            (-2.0, false, true, 8, 8, [7, 7], 2)
        ] {
            let source = try twoSeamedQuads(offset: offset)
            defer { pg_mesh_release(source) }
            let oldCorners = try XCTUnwrap(pg_mesh_corners(source))
            let markedID = oldCorners[1].edgeID
            var masked: PGMeshRef?
            XCTAssertEqual(pg_mesh_mask_invert(source, &masked), PG_OK)
            defer { pg_mesh_release(masked) }
            var pinned: PGMeshRef?
            XCTAssertEqual(pg_uv_set_pins(masked, [oldCorners[4].id], 1, true, &pinned, nil), PG_OK)
            defer { pg_mesh_release(pinned) }
            var mirrored: PGMeshRef?
            XCTAssertEqual(pg_modifier_mirror(pinned, PG_AXIS_X, weld, 1e-6, bisect, UInt64(slots.count * 2), &mirrored, nil), PG_OK)
            let mesh = try XCTUnwrap(mirrored)
            defer { pg_mesh_release(mesh) }
            XCTAssertEqual(pg_mesh_validate(mesh, nil), PG_OK)
            XCTAssertEqual(pg_mesh_vertex_count(mesh), v)
            XCTAssertEqual(pg_mesh_edge_count(mesh), e)
            XCTAssertEqual(pg_mesh_face_count(mesh), slots.count)
            XCTAssertEqual(pg_mesh_corner_count(mesh), 4 * slots.count)
            let vertices = UnsafeBufferPointer(start: pg_mesh_vertices(mesh), count: pg_mesh_vertex_count(mesh))
            let edges = UnsafeBufferPointer(start: pg_mesh_edges(mesh), count: pg_mesh_edge_count(mesh))
            let faces = UnsafeBufferPointer(start: pg_mesh_faces(mesh), count: pg_mesh_face_count(mesh))
            let corners = UnsafeBufferPointer(start: pg_mesh_corners(mesh), count: pg_mesh_corner_count(mesh))
            XCTAssertTrue(vertices.allSatisfy { $0.mask == 1 })
            XCTAssertEqual(vertices.filter { $0.position.x == 0 }.count, weld ? 2 : 4)
            let flags = UInt32(PG_EDGE_SEAM.rawValue | PG_EDGE_SHARP.rawValue)
            let marked = edges.filter { $0.flags & flags == flags }
            XCTAssertEqual(marked.count, marks)
            XCTAssertTrue(marked.contains { $0.id == markedID })
            let pins = corners.filter { $0.flags & UInt32(PG_CORNER_UV_PINNED.rawValue) != 0 }
            XCTAssertEqual(pins.count, 2)
            XCTAssertTrue(pins.contains { $0.id == oldCorners[4].id })
            XCTAssertEqual(faces.map { Int($0.materialSlot) }, slots)
            for (index, face) in faces.enumerated() {
                XCTAssertEqual(pg_mesh_face_normal(mesh, face.id).z, 1, accuracy: 1e-12)
                let start = Int(face.cornerStart)
                for c in corners[start..<(start + Int(face.cornerCount))] {
                    let p = try XCTUnwrap(vertices.first { $0.id == c.vertexID }).position
                    let u = abs(p.x) - offset - (face.materialSlot == 2 ? 1 : 2)
                    XCTAssertEqual(Double(c.uv.x), u, accuracy: 1e-6)
                    XCTAssertEqual(Double(c.uv.y), p.y, accuracy: 1e-6)
                    XCTAssertNotEqual(c.flags & UInt32(PG_CORNER_HAS_SPLIT_NORMAL.rawValue), 0)
                    XCTAssertEqual(c.splitNormal.x, index < slots.count / 2 ? 0.6 : -0.6, accuracy: 1e-6)
                    XCTAssertEqual(c.splitNormal.z, 0.8, accuracy: 1e-6)
                }
            }
        }
    }

    func testQ08ClippedTriangleChecksActualBudgetAndInterpolatesNormals() throws {
        let vertices: [PGVec3d] = [.init(x: -1, y: 0, z: 0), .init(x: 1, y: 0, z: 0), .init(x: 1, y: 1, z: 0)]
        let normals: [PGVec3f] = [.init(x: 0.6, y: 0, z: 0.8), .init(x: -0.6, y: 0, z: 0.8), .init(x: -0.6, y: 0, z: 0.8)]
        var source: PGMeshRef?
        XCTAssertEqual(pg_mesh_build_from_raw(nil, vertices, 3, [3], 1, [0, 1, 2], 3, nil, normals, [5], false, &source, nil), PG_OK)
        defer { pg_mesh_release(source) }
        var before = [UInt8](repeating: 0, count: 32)
        pg_mesh_compute_hash(source, &before)
        var output: PGMeshRef?
        XCTAssertEqual(pg_modifier_mirror(source, PG_AXIS_X, true, 0, true, 2, &output, nil), PG_ERR_LIMIT_EXCEEDED)
        XCTAssertNil(output)
        XCTAssertEqual(pg_modifier_mirror(source, PG_AXIS_X, true, 0, true, 4, &output, nil), PG_OK)
        let mesh = try XCTUnwrap(output)
        defer { pg_mesh_release(mesh) }
        XCTAssertEqual(pg_mesh_validate(mesh, nil), PG_OK)
        XCTAssertEqual(pg_mesh_vertex_count(mesh), 6)
        XCTAssertEqual(pg_mesh_corner_count(mesh), 8)
        let points = UnsafeBufferPointer(start: pg_mesh_vertices(mesh), count: pg_mesh_vertex_count(mesh))
        let corners = UnsafeBufferPointer(start: pg_mesh_corners(mesh), count: pg_mesh_corner_count(mesh))
        let center = Set(points.filter { $0.position.x == 0 }.map(\.id))
        XCTAssertEqual(center.count, 2)
        for c in corners where center.contains(c.vertexID) {
            XCTAssertEqual(c.splitNormal.x, 0, accuracy: 1e-6)
            XCTAssertEqual(c.splitNormal.z, 1, accuracy: 1e-6)
        }
        var after = [UInt8](repeating: 0, count: 32)
        pg_mesh_compute_hash(source, &after)
        XCTAssertEqual(before, after)
    }

    func testQ08SharedSeamCutCreatesOneVertexWithTwoUVsAndSupportsFurtherArrays() throws {
        let source = try twoSeamedQuads(yOffset: -0.5)
        defer { pg_mesh_release(source) }
        let seam = try XCTUnwrap(pg_mesh_corners(source))[1].edgeID
        var output: PGMeshRef?
        XCTAssertEqual(pg_modifier_mirror(source, PG_AXIS_Y, true, 0, true, 8, &output, nil), PG_OK)
        let mesh = try XCTUnwrap(output)
        defer { pg_mesh_release(mesh) }
        XCTAssertEqual(pg_mesh_validate(mesh, nil), PG_OK)
        XCTAssertEqual(pg_mesh_vertex_count(mesh), 9)
        XCTAssertEqual(pg_mesh_edge_count(mesh), 12)
        let points = UnsafeBufferPointer(start: pg_mesh_vertices(mesh), count: pg_mesh_vertex_count(mesh))
        let shared = points.filter { $0.position.x == 2 && $0.position.y == 0 }
        XCTAssertEqual(shared.count, 1)
        let center = try XCTUnwrap(shared.first).id
        let corners = UnsafeBufferPointer(start: pg_mesh_corners(mesh), count: pg_mesh_corner_count(mesh))
        let crossing = corners.filter { $0.vertexID == center }
        XCTAssertEqual(crossing.map(\.uv.x).sorted(), [0, 0, 1, 1])
        XCTAssertTrue(crossing.allSatisfy { $0.uv.y == 0.5 })
        let edges = UnsafeBufferPointer(start: pg_mesh_edges(mesh), count: pg_mesh_edge_count(mesh))
        let flags = UInt32(PG_EDGE_SEAM.rawValue | PG_EDGE_SHARP.rawValue)
        let marked = edges.filter { $0.flags & flags == flags }
        XCTAssertEqual(marked.count, 2)
        XCTAssertTrue(marked.contains { $0.id == seam })
        XCTAssertTrue(marked.allSatisfy { $0.v0 == center || $0.v1 == center })

        // A clipped mesh has sparse, non-monotonic IDs. Replicate it through
        // both orientation changes and exercise the resulting lookup tables.
        var signatures: [[UInt8]] = []
        for _ in 0..<2 {
            var array: PGMeshRef?
            XCTAssertEqual(pg_modifier_array(mesh, 3, .init(x: 0, y: 0, z: 2), .init(),
                                             .init(x: -1, y: 1, z: 1), 24, &array, nil), PG_OK)
            defer { pg_mesh_release(array) }
            XCTAssertEqual(pg_mesh_validate(array, nil), PG_OK)
            let faces = UnsafeBufferPointer(start: pg_mesh_faces(array), count: pg_mesh_face_count(array))
            XCTAssertEqual(faces.count, 12)
            for face in faces {
                XCTAssertEqual(pg_mesh_face_normal(array, face.id).z, 1, accuracy: 1e-12)
            }
            var hash = [UInt8](repeating: 0, count: 32)
            pg_mesh_compute_hash(array, &hash)
            signatures.append(hash)
        }
        XCTAssertEqual(signatures[0], signatures[1])
    }

    func testQ08IdentityAndReflectedCappedNgonSurviveSourceRelease() throws {
        let prism = try XCTUnwrap(pg_mesh_create_cylinder(nil, 1, 3, 7, true))
        var before = [UInt8](repeating: 0, count: 32)
        pg_mesh_compute_hash(prism, &before)
        let volume = pg_mesh_signed_volume(prism)
        var identity: PGMeshRef?
        XCTAssertEqual(pg_modifier_array(prism, 1, .init(), .init(), .init(x: -1, y: 1, z: 1),
                                         0, &identity, nil), PG_OK)
        pg_mesh_release(prism)
        var after = [UInt8](repeating: 0, count: 32)
        pg_mesh_compute_hash(identity, &after)
        XCTAssertEqual(before, after)
        var reflected: PGMeshRef?
        XCTAssertEqual(pg_modifier_array(identity, 2, .init(x: 5, y: 0, z: 0), .init(),
                                         .init(x: -1, y: 1, z: 1), 0, &reflected, nil), PG_OK)
        pg_mesh_release(identity)
        let mesh = try XCTUnwrap(reflected)
        defer { pg_mesh_release(mesh) }
        XCTAssertEqual(pg_mesh_validate(mesh, nil), PG_OK)
        let faces = UnsafeBufferPointer(start: pg_mesh_faces(mesh), count: pg_mesh_face_count(mesh))
        XCTAssertEqual(faces.filter { $0.cornerCount == 7 }.count, 4)
        XCTAssertEqual(pg_mesh_signed_volume(mesh), volume * 2, accuracy: 1e-8)
        for face in faces {
            let normal = pg_mesh_face_normal(mesh, face.id)
            XCTAssertEqual(normal.x * normal.x + normal.y * normal.y + normal.z * normal.z, 1, accuracy: 1e-8)
        }
    }
}
