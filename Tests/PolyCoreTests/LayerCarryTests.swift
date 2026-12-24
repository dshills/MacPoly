@testable import PolyCore
import simd
import XCTest

/// Point colors and extra UV maps have to follow every edit that makes new points.
/// Both depend on the position here, so each corner of a result can be checked by itself.
final class LayerCarryTests: XCTestCase {
    private func tint(_ p: SIMD3<Double>, _ slot: UInt32) -> SIMD4<Float> { [Float(p.x) / 4, Float(p.z) / 4, Float(slot) / 4, 1] }
    private func decal(_ p: SIMD3<Double>, _ slot: UInt32) -> SIMD2<Float> { [Float(p.x) + 10 * Float(slot), Float(p.z)] }

    private func painted(_ positions: [SIMD3<Double>], _ faces: [[UInt32]], slots: [UInt32],
                         at place: (SIMD3<Double>) -> SIMD3<Double> = { $0 }) throws -> MeshHandle {
        let base = try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: faces.map { UInt32($0.count) },
                                               faceVertexIndices: faces.flatMap { $0 }, faceMaterialSlots: slots).get().mesh
        let loops = zip(faces, slots).flatMap { face, slot in face.map { (place(positions[Int($0)]), slot) } }
        return try base.addingUVLayer(name: "Decal", coordinates: loops.map { decal($0.0, $0.1) })
            .addingColorLayer(name: "Paint", colors: loops.map { tint($0.0, $0.1) })
    }

    /// Two squares side by side. They meet in different colors.
    private func sheet() throws -> MeshHandle {
        try painted([[-0.5, 0, 0], [0.5, 0, 0], [1.5, 0, 0], [-0.5, 0, 1], [0.5, 0, 1], [1.5, 0, 1]],
                    [[0, 3, 4, 1], [1, 4, 5, 2]], slots: [1, 2])
    }

    private static let boxFaces: [[UInt32]] = [[0, 3, 2, 1], [4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]]

    private func corners(from low: SIMD3<Double>) -> [SIMD3<Double>] {
        [[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0], [0, 0, 1], [1, 0, 1], [1, 1, 1], [0, 1, 1]].map { low + $0 }
    }

    private func box(from low: SIMD3<Double> = .zero, slot: UInt32 = 0) throws -> MeshHandle {
        try painted(corners(from: low), Self.boxFaces, slots: Array(repeating: slot, count: 6))
    }

    private func check(_ mesh: MeshHandle, faces: Int? = nil, checksUV: Bool = true, _ name: String, line: UInt = #line,
                       at place: (SIMD3<Double>) -> SIMD3<Double> = { $0 }) throws {
        try withExtendedLifetime(mesh) {
            XCTAssertTrue(mesh.validate().isValid, name, line: line)
            if let faces { XCTAssertEqual(mesh.faceCount, faces, name, line: line) }
            let paint = try XCTUnwrap(mesh.colorLayers.first { $0.name == "Paint" }, name, line: line)
            let map = try XCTUnwrap(mesh.uvLayers.first { $0.name == "Decal" }, name, line: line)
            let colors = try XCTUnwrap(mesh.cornerColors(layerID: paint.id), name, line: line)
            let uvs = try XCTUnwrap(mesh.uvCoordinates(layerID: map.id), name, line: line)
            XCTAssertEqual(colors.count, mesh.cornerCount, name, line: line)
            XCTAssertEqual(uvs.count, mesh.cornerCount, name, line: line)
            for face in mesh.faces {
                for k in Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount) {
                    let vertex = try XCTUnwrap(mesh.findVertex(id: mesh.corners[k].vertexID))
                    let p = place(SIMD3<Double>(pgVec3d: vertex.position))
                    let wanted = tint(p, face.materialSlot), uv = decal(p, face.materialSlot)
                    XCTAssertLessThan((0..<4).map { abs(colors[k][$0] - wanted[$0]) }.max()!, 1e-5, "\(name): color at \(p)", line: line)
                    if checksUV { XCTAssertLessThan(max(abs(uvs[k].x - uv.x), abs(uvs[k].y - uv.y)), 1e-5, "\(name): UV at \(p)", line: line) }
                }
            }
        }
    }

    func testSubdividingAndPoking() throws {
        let mesh = try sheet()
        try check(mesh, faces: 2, "start")
        for cuts in 1...4 {
            try check(try mesh.subdivideFaces(faceIDs: nil, cuts: cuts).get(), faces: 2 * (cuts + 1) * (cuts + 1), "\(cuts) cuts")
        }
        // The neighbor gets the new points on the shared edge, in its own color.
        try check(try mesh.subdivideFaces(faceIDs: [mesh.faces[0].id], cuts: 2).get(), faces: 10, "one face")
        try check(try mesh.pokeFaces(faceIDs: nil).get(), faces: 8, "poke")
        let triangles = try mesh.commitTriangulate().get().mesh
        try check(triangles, faces: 4, "triangles")
        for cuts in 1...3 { try check(try triangles.subdivideFaces(faceIDs: nil, cuts: cuts).get(), "triangles, \(cuts) cuts") }
        try check(mesh, faces: 2, "the source stays as it is")
    }

    func testKnifeAndConnect() throws {
        let mesh = try sheet()
        let ring = mesh.corners.prefix(4).map { ($0.edgeID, $0.vertexID) }
        try check(try mesh.cutFace(domain: .edge, firstID: ring[0].0, secondID: ring[2].0, firstFraction: 0.3, secondFraction: 0.6).get().mesh, faces: 3, "knife")
        // One of these edges is shared, so the other square is touched too.
        try check(try mesh.cutFace(domain: .edge, firstID: ring[1].0, secondID: ring[2].0, firstFraction: 0.3, secondFraction: 0.6).get().mesh, faces: 3, "knife at the seam")
        try check(try mesh.cutFace(domain: .vertex, firstID: ring[0].1, secondID: ring[2].1).get().mesh, faces: 3, "connect")
    }

    func testDissolvingAndFilling() throws {
        let fine = try sheet().subdivideFaces(faceIDs: nil, cuts: 1).get()
        let slot = Dictionary(uniqueKeysWithValues: fine.faces.map { ($0.id, $0.materialSlot) })
        let inner = fine.edges.map(\.id).first { id in
            let sides = fine.faces.filter { face in (Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)).contains { fine.corners[$0].edgeID == id } }
            return sides.count == 2 && slot[sides[0].id] == slot[sides[1].id]
        }
        try check(try fine.dissolveEdges(edgeIDs: [XCTUnwrap(inner)]).get().mesh, faces: 7, "dissolve")

        let box = try box(), lid = box.faces[4]
        let rim = (Int(lid.cornerStart)..<Int(lid.cornerStart + lid.cornerCount)).map { box.corners[$0].edgeID }
        let open = try box.deleteElements(domain: .face, elementIDs: [lid.id]).get().mesh
        let filled = try open.fillLoop(edgeIDs: rim).get().mesh
        // The lid has a UV layout of its own.
        try check(filled, faces: 6, checksUV: false, "fill")
    }

    func testSlicing() throws {
        let mesh = try sheet()
        try check(try mesh.bisect(planeOrigin: [0.2, 0, 0], planeNormal: [1, 0, 0.4], clearInner: false, clearOuter: false, fillCap: false).get(), "slice")
        try check(try mesh.bisect(planeOrigin: [0.2, 0, 0], planeNormal: [1, 0, 0], clearInner: true, clearOuter: false, fillCap: false).get(), faces: 2, "keep one side")
        try check(try box().bisect(planeOrigin: [0.4, 0, 0], planeNormal: [1, 0, 0], clearInner: true, clearOuter: false, fillCap: true).get(), checksUV: false, "slice with a lid")
    }

    func testMirrorAndThickness() throws {
        let mesh = try sheet()
        let mirrored = try mesh.applyMirror(axis: .x, weldCenter: true, weldTolerance: 1e-4, bisect: true).get().mesh
        try check(mirrored, faces: 4, "mirror") { [abs($0.x), $0.y, $0.z] }
        let thick = try mesh.applySolidify(thickness: 0.2, offset: 0, createRim: true).get().mesh
        try check(thick, faces: 10, "thickness")
        let some = mesh.vertices.map { Float($0.position.x > 1 ? 1 : 0) }
        try check(try mesh.applySolidify(thickness: 0.2, offset: 0, createRim: true, within: some).get().mesh, "thickness in one place")
    }

    /// The sides of a gutter that gets narrow cross over at that end when they are thick, so its floor crosses over too.
    func testThicknessThatFoldsAFace() throws {
        let positions: [SIMD3<Double>] = [[-1, 1, 0], [-0.05, 0, 0], [0.05, 0, 0], [1, 1, 0], [-1, 1, 1], [-0.5, 0, 1], [0.5, 0, 1], [1, 1, 1]]
        let mesh = try painted(positions, [[0, 4, 5, 1], [1, 5, 6, 2], [2, 6, 7, 3]], slots: [1, 2, 3])
        let near = mesh.vertices.map { Float($0.position.z < 0.5 ? 1 : 0) }
        for (name, weights, faces) in [("whole", nil, 14), ("a part", near, 11)] as [(String, [Float]?, Int)] {
            func thick(_ size: Double) throws -> MeshHandle {
                guard let weights else { return try mesh.applySolidify(thickness: size, offset: 1, createRim: true).get().mesh }
                return try mesh.applySolidify(thickness: size, offset: 1, createRim: true, within: weights).get().mesh
            }
            // The same points, still next to where they come from.
            let thin = try thick(0.001), folded = try thick(0.4)
            XCTAssertEqual(thin.faceCount, faces, name)
            XCTAssertEqual(thin.vertexCount, folded.vertexCount, name)
            var origin: [SIMD3<Double>: SIMD3<Double>] = [:]
            try withExtendedLifetime((thin, folded)) {
                for vertex in folded.vertices {
                    let start = SIMD3<Double>(pgVec3d: try XCTUnwrap(thin.findVertex(id: vertex.id)).position)
                    origin[SIMD3<Double>(pgVec3d: vertex.position)] = positions.min { simd_distance($0, start) < simd_distance($1, start) }
                }
            }
            // The floor and the end face below it are split.
            try check(folded, faces: faces + 2, "folded, \(name)") { origin[$0] ?? $0 }
        }
    }

    /// Both shapes keep their own paint, also inside a cut.
    func testCuttingAndCombining() throws {
        let one = try box(), other = try box(from: [0.4, 0.3, 0.2], slot: 1)
        for op in [BooleanOperation.union, .difference, .intersection] {
            let made = try one.boolean(with: other, op: op).get()
            try check(made, "\(op)")
            XCTAssertEqual(Set(made.faces.map(\.materialSlot)), [0, 1], "\(op)")
        }
        // A cutter that is mirrored into place, painted by where it ends up.
        let flip = simd_double4x4(diagonal: [-1, 1, 1, 1])
        let turned = try painted(corners(from: [0.4, 0.3, 0.2]).map { [-$0.x, $0.y, $0.z] }, Self.boxFaces.map { $0.reversed() },
                                 slots: Array(repeating: 1, count: 6)) { [-$0.x, $0.y, $0.z] }
        try check(try one.boolean(with: turned, otherToSelf: flip, op: .difference).get(), "mirrored cutter")

        // Only the cutter is painted: the rest stays white.
        let plain = try MeshHandle.buildFromRaw(positions: corners(from: .zero), faceCornerCounts: Array(repeating: 4, count: 6),
                                                faceVertexIndices: Self.boxFaces.flatMap { $0 }).get().mesh
        let cut = try plain.boolean(with: other, op: .difference).get()
        let colors = try XCTUnwrap(cut.cornerColors(layerID: XCTUnwrap(cut.colorLayers.first).id))
        for face in cut.faces {
            let first = colors[Int(face.cornerStart)]
            XCTAssertEqual(first == [1, 1, 1, 1], face.materialSlot == 0)
        }
    }

    /// The document refuses a mesh that lost its colors, so this is what the app sees.
    func testThePaintedResultIsAccepted() throws {
        let mesh = try sheet()
        XCTAssertNoThrow(try mesh.subdivideFaces(faceIDs: nil, cuts: 2).get().requireLayerTransfer(from: mesh))
        let plain = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [0, 0, 1], [1, 0, 1]], faceCornerCounts: [3], faceVertexIndices: [0, 1, 2]).get().mesh
        XCTAssertFalse(try plain.subdivideFaces(faceIDs: nil, cuts: 2).get().hasCustomLayers)
    }
}
