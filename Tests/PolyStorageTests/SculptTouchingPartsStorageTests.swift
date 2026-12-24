import PolyCore
import PolyStorage
import XCTest

final class SculptTouchingPartsStorageTests: XCTestCase {
    /// Two visible parts that touch in one point survive saving and reopening.
    func testSavingAndReopening() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cage = try XCTUnwrap(scene.meshes.values.first), file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let sculpt = try MultiresSculpt(cage: cage, levels: 2), mesh = sculpt.activeMesh
        func ids(_ face: Int) -> Set<UInt64> { Set((0..<4).map { mesh.corners[Int(mesh.faces[face].cornerStart) + $0].vertexID }) }
        let other = try XCTUnwrap(mesh.faces.indices.first { ids(0).intersection(ids($0)).count == 1 })
        let hidden = try sculpt.settingFaceSet("Rest", indices: mesh.faces.indices.filter { $0 != 0 && $0 != other }.map(UInt32.init), hidden: true, cage: cage)
        scene.sculpts[cage.meshID] = hidden
        try PackageWriter().write(snapshot: scene, to: file)
        let opened = try XCTUnwrap(PackageReader().read(at: file).snapshot.sculpts[cage.meshID])
        XCTAssertEqual(opened.record, hidden.record)
        XCTAssertEqual(opened.visibleMesh.faceCount, 2)
    }
}
