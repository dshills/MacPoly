import Foundation
import XCTest
import PolyCore
import PolyStorage

final class MultiresStorageTests: XCTestCase {
    func testSaveCoarseRestoreFineAndBrush() throws {
        var doc = DocumentSnapshot.makeDefault()
        let cage = try XCTUnwrap(doc.meshes.values.first)
        let original = try MultiresSculpt(cage: cage)
        let brush = MultiresBrush(kind: .inflate, radius: 0.25, strength: 0.3, symmetryX: true)
        let sample = SculptSample(position: original.activeMesh.faceCenter(faceID: original.activeMesh.faces[0].id),
                                  normal: original.activeMesh.faceNormal(faceID: original.activeMesh.faces[0].id))
        let detail = try original.applying(brush, samples: [sample], cage: cage)
            .savingBrush(brush, name: "Round", cage: cage)
        XCTAssertFalse(try XCTUnwrap(detail.current).patches.isEmpty)
        doc.sculpts[cage.meshID] = try detail.switching(to: 1, cage: cage)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let written = try PackageWriter().write(snapshot: doc, to: url)
        XCTAssertEqual(written.manifest.minimumReaderVersion, "1.6.0")
        XCTAssertTrue(written.manifest.requiredFeatures.contains("multires-sculpt.v1"))
        let loaded = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(loaded.isReadOnly)
        XCTAssertEqual(loaded.semanticHash(), doc.semanticHash())
        let restored = try XCTUnwrap(loaded.sculpts[cage.meshID])
        XCTAssertEqual(restored.record.brushes["Round"], brush)
        XCTAssertEqual(restored.activeLevel, 1)
        XCTAssertEqual(try restored.switching(to: 4, cage: cage).activeMesh.contentHashHex, detail.activeMesh.contentHashHex)
    }
}
