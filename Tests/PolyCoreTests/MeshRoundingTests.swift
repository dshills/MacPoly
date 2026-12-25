import PolyCore
import PolyGeometry
import XCTest

final class MeshRoundingTests: XCTestCase {
    private func flat(_ mesh: MeshHandle) throws -> MeshHandle { try mesh.setFaceAttributes(faceIDs: mesh.faces.map(\.id), smooth: false).get().mesh }
    private func sharp(_ mesh: MeshHandle) -> Int { mesh.edges.filter { $0.flags & UInt32(PG_EDGE_SHARP.rawValue) != 0 }.count }

    func testOnlySteepAndMarkedEdgesStayHard() throws {
        let tube = try flat(.cylinder(radius: 1, height: 3, segments: 8)), round = try XCTUnwrap(tube.roundingFlatFaces(slots: [0]))
        XCTAssertEqual(sharp(tube), 0)
        XCTAssertEqual(sharp(round), 16, "The rims of the two ends")
        XCTAssertEqual(round.faces.map(\.id), tube.faces.map(\.id))
        XCTAssertEqual(round.vertices.map(\.id), tube.vertices.map(\.id))
        XCTAssertTrue(round.faces.allSatisfy { $0.flags & UInt32(PG_FACE_SMOOTH.rawValue) != 0 })
        XCTAssertNil(round.roundingFlatFaces(slots: [0]), "Nothing is flat any more")
        XCTAssertNil(tube.roundingFlatFaces(slots: [1]), "Another material")
        XCTAssertEqual(sharp(try XCTUnwrap(tube.roundingFlatFaces(slots: [0], marked: [0]))), 0, "Lines follow only the marks of a person")
        let side = try XCTUnwrap(tube.edges.first).id
        let marked = try tube.setEdgeFlags(edgeIDs: [side], setFlags: UInt32(PG_EDGE_SHARP.rawValue)).get().mesh
        XCTAssertEqual(sharp(try XCTUnwrap(marked.roundingFlatFaces(slots: [0], marked: [0]))), 1)
        XCTAssertEqual(sharp(try XCTUnwrap(flat(.cube(size: [1, 1, 1])).roundingFlatFaces(slots: [0]))), 12)
    }

    func testAMeshIsWorkedOutOnce() throws {
        let meshes = RoundedMeshes(), tube = try flat(.cylinder(radius: 1, height: 3, segments: 8))
        let first = meshes.mesh(tube, slots: [0])
        XCTAssertFalse(first === tube)
        XCTAssertTrue(meshes.mesh(tube, slots: [0]) === first)
        XCTAssertTrue(meshes.mesh(first, slots: [0]) === first, "Round already")
    }
}
