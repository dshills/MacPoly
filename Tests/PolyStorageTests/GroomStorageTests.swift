import XCTest
import PolyCore
import PolyStorage

final class GroomStorageTests: XCTestCase {
    func testGroomReloadAndMissingHostCannotReplacePackage() throws {
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let meshID = try XCTUnwrap(doc.objects[id]?.kind.meshData?.meshID)
        let mesh = try XCTUnwrap(doc.meshes[meshID])
        doc.grooms[id] = try .bind(to: mesh, count: 10_000, length: 0.2, radius: 0.001, children: 2, clump: 0.4)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: file) }
        let written = try PackageWriter().write(snapshot: doc, to: file)
        XCTAssertEqual(written.manifest.minimumReaderVersion, "1.6.0")
        XCTAssertTrue(written.manifest.requiredFeatures.contains("groom-guides.v1"))
        let reopened = try PackageReader().read(at: file).snapshot
        XCTAssertFalse(reopened.isReadOnly)
        XCTAssertEqual(reopened.grooms[id]?.guides, doc.grooms[id]?.guides)
        XCTAssertEqual(reopened.semanticHash(), doc.semanticHash())
        doc.grooms[ObjectID()] = doc.grooms[id]
        XCTAssertThrowsError(try PackageWriter().write(snapshot: doc, to: file))
        XCTAssertEqual(try PackageReader().read(at: file).snapshot.semanticHash(), reopened.semanticHash())
    }
}
