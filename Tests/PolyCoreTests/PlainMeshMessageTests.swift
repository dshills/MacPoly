import XCTest
@testable import PolyCore

/// Messages say what to do, and where: the widest inset that fits, and the face or point of a list that is wrong.
final class PlainMeshMessageTests: XCTestCase {
    private func shape(_ positions: [SIMD3<Double>], _ faces: [[UInt32]]) throws -> MeshHandle {
        try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: faces.map { UInt32($0.count) }, faceVertexIndices: faces.flatMap { $0 }).get().mesh
    }

    private func words(_ positions: [SIMD3<Double>], _ faces: [[UInt32]]) throws -> String {
        let counts = faces.map { UInt32($0.count) }, indices = faces.flatMap { $0 }
        guard case .failure(.geometryFailure(_, _, let diagnostics)) = MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: counts, faceVertexIndices: indices)
        else { XCTFail("These lists must be refused."); return "" }
        return try XCTUnwrap(RawMeshProblems.explain(diagnostics, positions: positions, counts: counts, indices: indices))
    }

    func testTheWidestInsetFitsAndALittleMoreDoesNot() throws {
        let shapes: [(String, MeshHandle)] = [
            ("rectangle", try shape([[0, 0, 0], [3, 0, 0], [3, 1, 0], [0, 1, 0]], [[0, 1, 2, 3]])),
            ("tiny", try shape([[0, 0, 0], [0.01, 0, 0], [0.01, 0.01, 0], [0, 0.01, 0]], [[0, 1, 2, 3]])),
            ("triangle", try shape([[0, 0, 0], [2, 0, 0], [0, 1, 0]], [[0, 1, 2]])),
            // The waist of an hourglass meets long before a side is used up.
            ("waist", try shape([[0, 0, 0], [4, 0, 0], [2.2, 2, 0], [4, 4, 0], [0, 4, 0], [1.8, 2, 0]], [[0, 1, 2, 3, 4, 5]]))
        ]
        for (name, mesh) in shapes {
            let faces = mesh.faces.map(\.id), widest = try XCTUnwrap(mesh.widestInset(faceIDs: faces, individual: true), name)
            XCTAssertNoThrow(try mesh.insetFaces(faceIDs: faces, thickness: widest, individual: true).get(), name)
            XCTAssertThrowsError(try mesh.insetFaces(faceIDs: faces, thickness: widest * 1.05, individual: true).get(), name) { error in
                XCTAssertTrue(error.localizedDescription.contains("wider than the face"), error.localizedDescription)
                XCTAssertTrue(error.localizedDescription.contains(String(format: "%.4g m", widest)), error.localizedDescription)
            }
        }
        XCTAssertEqual(try XCTUnwrap(shapes[0].1.widestInset(faceIDs: shapes[0].1.faces.map(\.id), individual: false)), 0.5, accuracy: 0.002)
    }

    func testTheSmallestFaceSetsTheWidestInset() throws {
        let mesh = try shape([[0, 0, 0], [4, 0, 0], [4, 4, 0], [0, 4, 0], [5, 0, 0], [5, 4, 0]], [[0, 1, 2, 3], [1, 4, 5, 2]]), faces = mesh.faces.map(\.id)
        XCTAssertEqual(try XCTUnwrap(mesh.widestInset(faceIDs: faces, individual: true)), 0.5, accuracy: 0.002)
        XCTAssertEqual(try XCTUnwrap(mesh.widestInset(faceIDs: faces, individual: false)), 1.99, accuracy: 1e-9, "Together they are 5 by 4, and the short side may vanish on the way. Three digits, rounded down so that the number works.")
        XCTAssertNil(mesh.widestInset(faceIDs: [], individual: true))
    }

    func testAListWithAMistakeNamesThePlace() throws {
        let square: [SIMD3<Double>] = [[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0], [2, 0, 0], [2, 1, 0], [1, 0, 1]]
        XCTAssertTrue(try words(square, [[0, 2, 1, 3]]).contains("outline of face 0 crosses itself"))
        XCTAssertTrue(try words(square, [[0, 1, 2, 3], [1, 2, 5, 4]]).contains("Faces 0 and 1 share the edge between points 1 and 2 but face opposite ways"))
        XCTAssertTrue(try words(square, [[0, 1, 2, 3], [1, 4, 5, 2], [1, 6, 2]]).contains("Faces 0, 1 and 2 share the edge between points 1 and 2"))
        XCTAssertTrue(try words(square, [[0, 1, 2], [0, 1, 2]]).contains("Faces 0 and 1 use the same points"))
        XCTAssertTrue(try words(square, [[0, 1, 2, 3], [0, 1, 4]]).contains("Face 1 has no area"))
        XCTAssertTrue(try words(square, [[0, 1, 1, 2]]).contains("Face 0 uses point 1 more than once"))
        let bow = try words([[0, 0, 0], [1, 0, 0], [0, 1, 0], [-1, 0, 0], [0, -1, 0]], [[0, 1, 2], [0, 3, 4]])
        XCTAssertTrue(bow.contains("At point 0, face 0 and face 1 touch without sharing an edge"), bow)
        XCTAssertTrue(bow.hasSuffix("Points and faces count from 0."), bow)
        let same = try words([[0, 0, 0], [1, 0, 0], [1, 0, 0], [0, 1, 0]], [[0, 1, 2, 3]])
        XCTAssertTrue(same.contains("Points 1 and 2 are in the same place"), same)
    }

    func testManyMistakesAreCounted() throws {
        var points = [SIMD3<Double>](), faces = [[UInt32]]()
        for i in 0..<8 {
            let x = Double(i) * 3, n = UInt32(points.count)
            points += [[x, 0, 0], [x + 1, 0, 0], [x + 1, 1, 0], [x, 1, 0]]
            faces.append([n, n + 2, n + 1, n + 3])
        }
        let said = try words(points, faces)
        XCTAssertTrue(said.contains("face 4 crosses itself") && !said.contains("face 5 crosses itself"), said)
        XCTAssertTrue(said.contains("There are 3 more problems like these."), said)
    }

    /// Words that only somebody who writes such programs knows.
    func testTheModelingCoreSpeaksPlainly() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/PolyGeometry/src")
        guard FileManager.default.fileExists(atPath: root.path) else { throw XCTSkip("The source is not on this Mac.") }
        let hard = try Regex("(?i)manifold|bow-tie|miter|incident|non-finite|singular|contiguous|inversion|coplanar|topology|perimeter|winding|degenerate")
        for name in ["pg_modeling", "pg_edge_route", "pg_extrude_edges", "pg_extrude_individual", "pg_face_merge", "pg_grid_fill"] {
            let text = try String(contentsOf: root.appending(path: name + ".cpp"), encoding: .utf8)
            for line in text.split(separator: "\n") where line.contains("PG_ERR_") || line.contains("reject(\"") {
                for match in line.matches(of: /"([^"]{12,})"/) { XCTAssertNil(match.1.firstMatch(of: hard), "\(name): \(match.1)") }
            }
        }
    }
}
