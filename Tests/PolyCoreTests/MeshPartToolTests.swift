import XCTest
import simd
@testable import PolyCore

/// Delete Loop, Wireframe Faces and the results of Intersect.
final class MeshPartToolTests: XCTestCase {
    private func run(_ tool: MeshTool, _ mesh: MeshHandle, _ ids: [UInt64], _ values: [String: Double] = [:]) throws -> MeshEditResult {
        let out = try tool.run(on: mesh, domain: tool.domains[0], ids: ids, values: MeshToolValues(values)).result
        let check = out.mesh.validate()
        XCTAssertTrue(check.isValid, check.diagnostics.first?.message ?? "")
        return out
    }

    private func borders(_ mesh: MeshHandle) -> Int {
        var uses: [UInt64: Int] = [:]
        for corner in mesh.corners { uses[corner.edgeID, default: 0] += 1 }
        return uses.values.filter { $0 == 1 }.count
    }

    private func volume(_ mesh: MeshHandle) -> Double {
        let place = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3($0.position.x, $0.position.y, $0.position.z)) }), corners = mesh.corners
        return mesh.faces.reduce(0) { sum, face in
            let p = corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].compactMap { place[$0.vertexID] }
            return sum + (1..<(p.count - 1)).reduce(0) { $0 + simd_dot(p[0], simd_cross(p[$1], p[$1 + 1])) } / 6
        }
    }

    private func edges(_ mesh: MeshHandle, _ keep: (SIMD3<Double>) -> Bool) -> [UInt64] {
        let place = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3($0.position.x, $0.position.y, $0.position.z)) })
        return mesh.edges.filter { keep(place[$0.v0]!) && keep(place[$0.v1]!) }.map(\.id)
    }

    // MARK: Delete Loop

    func testDeleteLoopUndoesALoopCut() throws {
        let cube = MeshHandle.cube()
        let cut = try cube.loopCut(startEdgeID: cube.edges[0].id, cutCount: 1, slide: 0.3).get().mesh
        XCTAssertEqual(cut.faces.count, 10)
        let known = Set(cube.vertices.map(\.id))
        let loop = cut.edges.filter { !known.contains($0.v0) && !known.contains($0.v1) }.map(\.id)
        XCTAssertEqual(loop.count, 4)
        let one = try run(.deleteLoop, cut, [loop[0]]).mesh
        XCTAssertEqual([one.vertices.count, one.edges.count, one.faces.count], [8, 12, 6])
        XCTAssertEqual(volume(one), volume(cube), accuracy: 1e-12)
        XCTAssertEqual(try run(.deleteLoop, cut, loop, ["whole": 0]).mesh.faces.count, 6)
        // One edge alone joins two faces, and the rest of the loop stays.
        XCTAssertEqual(try run(.deleteLoop, cut, [loop[0]], ["whole": 0]).mesh.faces.count, 9)
    }

    func testDeleteLoopOnOpenMeshesKeepsTheBorderAndUVs() throws {
        let sheet = MeshHandle.plane(segX: 4, segZ: 4)
        let line = edges(sheet) { abs($0.z) < 1e-9 }
        let out = try run(.deleteLoop, sheet, [line[1]])
        XCTAssertEqual(out.mesh.faces.count, 12)
        XCTAssertEqual(out.mesh.vertices.count, 20)
        let uv = Dictionary(sheet.corners.map { ($0.vertexID, $0.uv) }, uniquingKeysWith: { a, _ in a })
        for corner in out.mesh.corners {
            XCTAssertEqual(corner.uv.x, uv[corner.vertexID]!.x)
            XCTAssertEqual(corner.uv.y, uv[corner.vertexID]!.y)
        }
        let rim = edges(sheet) { abs($0.z - 1) < 1e-9 }
        let border = rim.isEmpty ? edges(sheet) { p in abs(p.z - sheet.vertices.map(\.position.z).max()!) < 1e-9 } : rim
        XCTAssertThrowsError(try run(.deleteLoop, sheet, [border[0]])) { XCTAssertTrue($0.localizedDescription.contains("open border")) }
    }

    // MARK: Wireframe Faces

    func testWireframeIsClosedOnClosedOpenAndMixedMeshes() throws {
        let mixed = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [2, 0, 0], [2, 0, -2], [0, 0, -2], [1, 1.5, 0], [4, 0, -1]],
                                                faceCornerCounts: [4, 3], faceVertexIndices: [0, 1, 2, 3, 1, 5, 2]).get().mesh
        for mesh in [MeshHandle.cube(), .plane(segX: 3, segZ: 2), mixed] {
            for thickness in [0.05, -0.05] {
                let out = try run(.wireframeFaces, mesh, mesh.faces.map(\.id), ["width": 0.04, "thickness": thickness])
                XCTAssertEqual(borders(out.mesh), 0)
                XCTAssertGreaterThan(volume(out.mesh), 0)
                XCTAssertEqual(Set(out.remap.selectedResult), Set(out.mesh.faces.map(\.id)))
            }
        }
    }

    func testWireframeVolumeAndRefusals() throws {
        let sheet = MeshHandle.plane(width: 2, depth: 2)
        let out = try run(.wireframeFaces, sheet, sheet.faces.map(\.id), ["width": 0.25, "thickness": 0.1]).mesh
        XCTAssertEqual(volume(out), (4 - 1.5 * 1.5) * 0.1, accuracy: 1e-9)
        XCTAssertThrowsError(try run(.wireframeFaces, sheet, sheet.faces.map(\.id), ["width": 1.2])) { XCTAssertTrue($0.localizedDescription.contains("widest that fit")) }
        // Part of a closed box leaves the other faces alone.
        let cube = MeshHandle.cube(), part = try run(.wireframeFaces, cube, [cube.faces[0].id], ["width": 0.1, "thickness": 0.1]).mesh
        XCTAssertTrue(Set(cube.faces.dropFirst().map(\.id)).isSubset(of: Set(part.faces.map(\.id))))
        XCTAssertEqual(borders(part), 4)
    }

    // MARK: Intersect

    /// Two boxes of 2 by 2 by 2 that share a corner of `shift`.
    private func boxes(_ shift: SIMD3<Double>, size: SIMD3<Double> = [2, 2, 2]) throws -> (MeshHandle, [UInt64]) {
        let first = MeshHandle.cube(size: [2, 2, 2]), known = Set(first.faces.map(\.id))
        let joined = try first.join(secondary: .cube(size: size), secondaryToPrimary: Transform(translation: shift).matrix, materialSlotOffset: 0).get().mesh
        return (joined, joined.faces.map(\.id).filter { !known.contains($0) })
    }

    func testIntersectResultsAreClosedWithTheRightVolume() throws {
        // Corner, a bar right through the middle, and a peg that sticks out of one face.
        let cases: [(SIMD3<Double>, SIMD3<Double>, Double)] = [
            ([1.1, 1.2, 1.3], [2, 2, 2], 0.9 * 0.8 * 0.7), ([0.1, 0, 0.2], [0.5, 4, 0.5], 0.5 * 2 * 0.5), ([0.1, 1, 0.2], [0.5, 1, 0.5], 0.5 * 0.5 * 0.5)
        ]
        for (shift, size, both) in cases {
            let (mesh, cutter) = try boxes(shift, size: size), second = size.x * size.y * size.z
            for (index, expected) in [8 + second - both, 8 - both, both].enumerated() {
                let out = try run(.intersect, mesh, cutter, ["keep": Double(index + 1)])
                XCTAssertEqual(borders(out.mesh), 0, "\(shift) \(index)")
                XCTAssertEqual(volume(out.mesh), expected, accuracy: 1e-9, "\(shift) \(index)")
                XCTAssertFalse(out.remap.selectedResult.isEmpty)
                let now = Set(out.mesh.faces.map(\.id)), was = Set(mesh.faces.map(\.id))
                XCTAssertEqual(Set(out.remap.createdFaces), now.subtracting(was))
                XCTAssertEqual(Set(out.remap.deletedFaces), was.subtracting(now))
            }
        }
    }

    func testIntersectResultsRefuseWhatHasNoInside() throws {
        let floor = MeshHandle.plane(width: 4, depth: 4), known = Set(floor.faces.map(\.id))
        let mesh = try floor.join(secondary: .cube(), secondaryToPrimary: matrix_identity_double4x4, materialSlotOffset: 0).get().mesh
        let box = mesh.faces.map(\.id).filter { !known.contains($0) }
        XCTAssertThrowsError(try run(.intersect, mesh, box, ["keep": 2])) { XCTAssertTrue($0.localizedDescription.contains("open border")) }
        let (closed, cutter) = try boxes([1.1, 1.2, 1.3])
        XCTAssertThrowsError(try run(.intersect, closed, cutter, ["keep": 1, "separate": 1])) { XCTAssertTrue($0.localizedDescription.contains("Cut")) }
        XCTAssertThrowsError(try run(.intersect, closed, Array(cutter.dropLast()), ["keep": 1]))
    }

    /// Boxes with a side in the same plane either give a closed result or a reason.
    func testIntersectNeverLeavesAHole() throws {
        for shift in [SIMD3<Double>(1, 0, 0), [1, 1, 0], [0.5, 0.5, 0], [2, 0.5, 0.5]] {
            let (mesh, cutter) = try boxes(shift)
            for keep in 1...3 {
                do {
                    let made = try run(.intersect, mesh, cutter, ["keep": Double(keep)]).mesh
                    XCTAssertEqual(borders(made), 0, "\(shift) \(keep)")
                } catch { XCTAssertTrue(error.localizedDescription.contains("Move the selected part slightly") || error.localizedDescription.contains("cross") || error.localizedDescription.contains("Nothing"), "\(shift) \(keep) \(error.localizedDescription)") }
            }
        }
    }
}
