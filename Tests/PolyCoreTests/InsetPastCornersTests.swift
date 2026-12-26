import XCTest
import simd
@testable import PolyCore

/// An inset goes on after a short side is used up, as long as the inner face stays whole.
final class InsetPastCornersTests: XCTestCase {
    private func shape(_ outline: [SIMD2<Double>], at height: Double = 0) throws -> MeshHandle {
        try MeshHandle.buildFromRaw(positions: outline.map { [$0.x, $0.y, height] }, faceCornerCounts: [UInt32(outline.count)], faceVertexIndices: outline.indices.map(UInt32.init),
                                    cornerUVs: outline.map { SIMD2<Float>($0) }).get().mesh
    }

    private func points(_ id: UInt64, in mesh: MeshHandle) throws -> [SIMD3<Double>] {
        let face = try XCTUnwrap(mesh.faces.first { $0.id == id })
        return try (0..<Int(face.cornerCount)).map { SIMD3(pgVec3d: try XCTUnwrap(mesh.findVertex(id: mesh.corners[Int(face.cornerStart) + $0].vertexID)).position) }
    }

    private func area(_ id: UInt64, in mesh: MeshHandle) throws -> Double {
        let p = try points(id, in: mesh)
        return simd_length((1..<p.count - 1).reduce(SIMD3<Double>.zero) { $0 + simd_cross(p[$1] - p[0], p[$1 + 1] - p[0]) }) / 2
    }

    /// Inner face and ring cover exactly what the old face covered, and everything looks the same way.
    private func assertClean(_ made: MeshEditResult, of old: MeshHandle, faces: [UInt64], line: UInt = #line) throws {
        XCTAssertTrue(made.mesh.validate().isValid, line: line)
        let parts = made.remap.createdFaces + made.remap.selectedResult
        XCTAssertEqual(try parts.reduce(0) { $0 + (try area($1, in: made.mesh)) }, try faces.reduce(0) { $0 + (try area($1, in: old)) }, accuracy: 1e-9, line: line)
        let normal = old.faceNormal(faceID: faces[0])
        for id in parts {
            XCTAssertGreaterThan(try area(id, in: made.mesh), 1e-12, line: line)
            XCTAssertGreaterThan(simd_dot(made.mesh.faceNormal(faceID: id), normal), 0.999, line: line)
        }
    }

    private func beveledCube() throws -> (MeshHandle, bottom: UInt64) {
        let cube = MeshHandle.cube(size: [1, 1, 1])
        let upright = cube.edges.filter { edge in
            guard let a = cube.findVertex(id: edge.v0), let b = cube.findVertex(id: edge.v1) else { return false }
            return abs(a.position.y - b.position.y) > 0.5
        }.map(\.id)
        XCTAssertEqual(upright.count, 4)
        let mesh = try cube.bevelEdges(edgeIDs: upright, width: 0.004).get().mesh
        return (mesh, try XCTUnwrap(mesh.faces.first { mesh.faceNormal(faceID: $0.id).y < -0.9 }).id)
    }

    func testABeveledCubeTakesAWideInset() throws {
        let (mesh, bottom) = try beveledCube()
        XCTAssertEqual(try points(bottom, in: mesh).count, 8)
        let made = try mesh.insetFaces(faceIDs: [bottom], thickness: 0.09).get()
        try assertClean(made, of: mesh, faces: [bottom])
        XCTAssertEqual(made.remap.selectedResult, [bottom])
        let inner = try points(bottom, in: made.mesh)
        XCTAssertEqual(inner.count, 4)
        for p in inner { XCTAssertEqual([abs(p.x), abs(p.z)].map { ($0 * 1e6).rounded() / 1e6 }, [0.41, 0.41]) }
        XCTAssertEqual(try made.remap.createdFaces.map { try points($0, in: made.mesh).count }.sorted(), [3, 3, 3, 3, 4, 4, 4, 4])
        XCTAssertEqual(made.remap.createdVertices.count, 4)
        XCTAssertTrue(try made.mesh.inspect().get().isWatertight)
        // Before the corner sides are used up, everything is as it always was.
        let narrow = try mesh.insetFaces(faceIDs: [bottom], thickness: 0.003).get()
        XCTAssertEqual(try points(bottom, in: narrow.mesh).count, 8)
        XCTAssertEqual(try XCTUnwrap(mesh.widestInset(faceIDs: [bottom], individual: true)), 0.5, accuracy: 0.002)
        // The next step of a crate.
        XCTAssertTrue(try made.mesh.extrudeRegion(faceIDs: [bottom], distance: -0.04).get().mesh.validate().isValid)
    }

    /// Bevel the upright edges and the top rim, then sink a panel into every side.
    func testACrateWithBeveledEdgesGetsPanelsOnAllSides() throws {
        let crate = try beveledCrate()
        XCTAssertTrue(crate.validate().isValid)
        XCTAssertTrue(try crate.inspect().get().isWatertight)
        XCTAssertEqual(try crate.inspect().get().intersectingFaces.count, 0)
        // Six panels, each a square with sides of 0.82 or a little less, 4 cm deep.
        XCTAssertEqual(crate.signedVolume, 1 - 6 * 0.82 * 0.82 * 0.04, accuracy: 0.003)
    }

    private func beveledCrate() throws -> MeshHandle {
        let cube = MeshHandle.cube(size: [1, 1, 1])
        let edges = cube.edges.filter { edge in
            guard let a = cube.findVertex(id: edge.v0), let b = cube.findVertex(id: edge.v1) else { return false }
            return a.position.y + b.position.y > -0.5
        }.map(\.id)
        XCTAssertEqual(edges.count, 8)
        var mesh = try cube.bevelEdges(edgeIDs: edges, width: 0.004).get().mesh
        let sides = try mesh.faces.map(\.id).filter { try area($0, in: mesh) > 0.5 }
        XCTAssertEqual(sides.count, 6)
        for side in sides {
            mesh = try mesh.insetFaces(faceIDs: [side], thickness: 0.09).get().mesh
            mesh = try mesh.extrudeRegion(faceIDs: [side], distance: -0.04).get().mesh
        }
        return mesh
    }

    func testAnLShapeStopsWhereItsArmsClose() throws {
        // Arms 1 wide, and the tip of one of them is cut off at a corner.
        let mesh = try shape([[0, 0], [4, 0], [4, 0.9], [3.9, 1], [1, 1], [1, 3], [0, 3]]), face = mesh.faces[0].id
        let made = try mesh.insetFaces(faceIDs: [face], thickness: 0.4).get()
        try assertClean(made, of: mesh, faces: [face])
        XCTAssertEqual(try points(face, in: made.mesh).count, 6)
        XCTAssertEqual(try XCTUnwrap(mesh.widestInset(faceIDs: [face], individual: true)), 0.5, accuracy: 0.002)
        XCTAssertThrowsError(try mesh.insetFaces(faceIDs: [face], thickness: 0.6).get()) {
            XCTAssertTrue($0.localizedDescription.contains("wider than the face") && $0.localizedDescription.contains("The widest that fits is 0.49"), $0.localizedDescription)
        }
    }

    func testALongThinFaceNamesItsHalfWidth() throws {
        let mesh = try shape([[0.002, 0], [2.998, 0], [3, 0.002], [3, 0.04], [0, 0.04], [0, 0.002]]), face = mesh.faces[0].id
        try assertClean(try mesh.insetFaces(faceIDs: [face], thickness: 0.015).get(), of: mesh, faces: [face])
        XCTAssertThrowsError(try mesh.insetFaces(faceIDs: [face], thickness: 0.03).get()) {
            XCTAssertTrue($0.localizedDescription.contains("whose sides would meet in the middle. The widest that fits is 0.0199"), $0.localizedDescription)
        }
    }

    func testANarrowPlaceIsNotCutInTwo() throws {
        let mesh = try shape([[0, 0], [4, 0], [2.2, 2], [4, 4], [0, 4], [1.8, 2]]), face = mesh.faces[0].id
        XCTAssertThrowsError(try mesh.insetFaces(faceIDs: [face], thickness: 0.5).get()) {
            XCTAssertTrue($0.localizedDescription.contains("at a narrow place, and would cut it in two"), $0.localizedDescription)
        }
        // One of the two ends is so small that it is long gone at this width. What is left must still not pass for the whole.
        let bottle = try shape([[0, 0], [4, 0], [4, 4], [2.1, 4], [2.1, 4.5], [2.4, 4.5], [2.4, 5], [1.6, 5], [1.6, 4.5], [1.9, 4.5], [1.9, 4], [0, 4]]), body = bottle.faces[0].id
        XCTAssertThrowsError(try bottle.insetFaces(faceIDs: [body], thickness: 1).get())
        XCTAssertEqual(try XCTUnwrap(bottle.widestInset(faceIDs: [body], individual: true)), 0.1, accuracy: 0.001)
    }

    func testFacesAroundAHole() throws {
        // A frame of four faces around a square hole.
        let outer: [SIMD3<Double>] = [[0, 0, 0], [4, 0, 0], [4, 4, 0], [0, 4, 0]], inner: [SIMD3<Double>] = [[1, 1, 0], [3, 1, 0], [3, 3, 0], [1, 3, 0]]
        let mesh = try MeshHandle.buildFromRaw(positions: outer + inner, faceCornerCounts: [4, 4, 4, 4], faceVertexIndices: [0, 1, 5, 4, 1, 2, 6, 5, 2, 3, 7, 6, 3, 0, 4, 7]).get().mesh
        let faces = mesh.faces.map(\.id)
        XCTAssertThrowsError(try mesh.insetFaces(faceIDs: faces, thickness: 0.1).get()) { XCTAssertTrue($0.localizedDescription.contains("surround a hole"), $0.localizedDescription) }
        try assertClean(try mesh.insetFaces(faceIDs: faces, thickness: 0.2, individual: true).get(), of: mesh, faces: faces)
    }

    func testSeveralFacesAtOnce() throws {
        let (mesh, _) = try beveledCube()
        let wide = try mesh.faces.map(\.id).filter { try area($0, in: mesh) > 0.5 }, all = mesh.faces.map(\.id)
        XCTAssertEqual(wide.count, 6)
        let made = try mesh.insetFaces(faceIDs: wide, thickness: 0.09, depth: -0.04, individual: true).get()
        XCTAssertTrue(made.mesh.validate().isValid)
        XCTAssertTrue(try made.mesh.inspect().get().isWatertight)
        XCTAssertEqual(try wide.map { try points($0, in: made.mesh).count }, [Int](repeating: 4, count: 6))
        XCTAssertEqual(made.remap.createdFaces.count, 4 * 4 + 2 * 8)
        XCTAssertThrowsError(try mesh.insetFaces(faceIDs: all, thickness: 0.09, individual: true).get()) {
            XCTAssertTrue($0.localizedDescription.contains("wider than one of the selected faces"), $0.localizedDescription)
        }
    }

    /// Two faces share one border, and it moves right across the smaller one.
    func testASmallFaceOfAPatchMayVanish() throws {
        let mesh = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [4, 0, 0], [4, 4, 0], [0, 4, 0], [5, 0, 0], [5, 4, 0]], faceCornerCounts: [4, 4], faceVertexIndices: [0, 1, 2, 3, 1, 4, 5, 2]).get().mesh
        let faces = mesh.faces.map(\.id), made = try mesh.insetFaces(faceIDs: faces, thickness: 1.5).get()
        try assertClean(made, of: mesh, faces: faces)
        XCTAssertEqual(made.remap.selectedResult, [faces[0]])
        XCTAssertEqual(made.remap.deletedFaces, [faces[1]])
        XCTAssertEqual(try area(faces[0], in: made.mesh), 2 * 1, accuracy: 1e-9)
    }

    func testPicturesColorsAndMaterialsStayInPlace() throws {
        let outline: [SIMD2<Double>] = [[0.01, 0], [0.99, 0], [1, 0.01], [1, 0.99], [0.99, 1], [0.01, 1], [0, 0.99], [0, 0.01]]
        let mesh = try shape(outline), face = mesh.faces[0].id, made = try mesh.insetFaces(faceIDs: [face], thickness: 0.2).get().mesh
        let record = try XCTUnwrap(made.faces.first { $0.id == face })
        let uvs = (0..<Int(record.cornerCount)).map { made.corners[Int(record.cornerStart) + $0].uv }
        // The two corners that met had 0.01 and 0, or 0.99 and 1.
        XCTAssertEqual(uvs.map { [$0.x, $0.y].map { min($0, 1 - $0) } }.flatMap { $0 }.max() ?? 1, 0.005, accuracy: 1e-5)
        for ring in made.faces where ring.id != face {
            XCTAssertEqual(ring.materialSlot, record.materialSlot)
            let uv = (0..<Int(ring.cornerCount)).map { made.corners[Int(ring.cornerStart) + $0].uv }
            let twice = (1..<uv.count - 1).reduce(Float(0)) { $0 + (uv[$1].x - uv[0].x) * (uv[$1 + 1].y - uv[0].y) - (uv[$1 + 1].x - uv[0].x) * (uv[$1].y - uv[0].y) }
            XCTAssertGreaterThan(twice, 1e-6, "No part of the ring may lose its picture.")
        }
    }

    /// Everything the inset says fits also has to work, on many odd outlines.
    func testManyOutlinesHoldTheirPromise() throws {
        var random = SystemRandomNumberGenerator(), tried = 0
        for round in 0..<300 {
            let count = Int.random(in: 3...14, using: &random)
            let outline = (0..<count).map { i -> SIMD2<Double> in
                let turn = (Double(i) + Double.random(in: -0.35...0.35, using: &random)) / Double(count) * 2 * .pi, far = Double.random(in: 0.3...1, using: &random)
                return [cos(turn) * far, sin(turn) * far]
            }
            guard let mesh = try? shape(outline), mesh.validate().isValid, mesh.faceCount == 1 else { continue }
            let face = mesh.faces[0].id
            guard let widest = mesh.widestInset(faceIDs: [face], individual: true) else { continue }
            tried += 1
            for share in [0.3, 0.7, 1] {
                switch mesh.insetFaces(faceIDs: [face], thickness: widest * share) {
                case .success(let made): try assertClean(made, of: mesh, faces: [face])
                case .failure(let error): XCTFail("Round \(round), \(share) of \(widest): \(error.localizedDescription) \(outline)")
                }
            }
        }
        XCTAssertGreaterThan(tried, 200)
    }
}
