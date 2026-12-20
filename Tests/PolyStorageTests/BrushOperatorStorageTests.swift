import XCTest
import PolyCore
@testable import PolyStorage

final class BrushOperatorStorageTests: XCTestCase {
    func testEmptyLayerSurvivesReopenAndReturnsToOldReaderWhenPopulated() throws {
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let meshID = try XCTUnwrap(doc.objects[id]?.kind.meshData?.meshID)
        let mesh = try XCTUnwrap(doc.meshes[meshID])
        let empty = try GroomResource.empty(on: mesh, children: 3, clump: 0.2)
        XCTAssertEqual(empty.encoded().count, 20)
        XCTAssertThrowsError(try GroomResource(encoded: empty.encoded().dropLast()))
        XCTAssertThrowsError(try GroomResource(encoded: empty.encoded() + Data([0])))
        doc.grooms[id] = empty
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: file) }
        var manifest = try PackageWriter().write(snapshot: doc, to: file).manifest
        XCTAssertEqual(manifest.minimumReaderVersion, "1.12.0")
        XCTAssertEqual(manifest.requiredFeatures, ["empty-groom.v1", "groom-guides.v1"])
        manifest.requiredFeatures = ["groom-guides.v1"]
        XCTAssertThrowsError(try PackageFeature.validate(manifest: manifest, snapshot: doc, limits: .default))
        var reopened = try PackageReader().read(at: file).snapshot
        XCTAssertFalse(reopened.isReadOnly)
        XCTAssertEqual(reopened.semanticHash(), doc.semanticHash())
        let layer = try XCTUnwrap(reopened.grooms[id])
        XCTAssertTrue(layer.guides.isEmpty)
        XCTAssertEqual(layer.encoded(), empty.encoded())
        let populated = try layer.addingGuides(on: mesh, count: 50, length: 0.2, radius: 0.001)
        reopened.grooms[id] = populated
        let written = try PackageWriter().write(snapshot: reopened, to: file)
        XCTAssertEqual(written.manifest.minimumReaderVersion, "1.6.0")
        XCTAssertEqual(written.manifest.requiredFeatures, ["groom-guides.v1"])
        let restored = try PackageReader().read(at: file).snapshot
        XCTAssertEqual(restored.grooms[id]?.guides, populated.guides)
        XCTAssertEqual(restored.semanticHash(), reopened.semanticHash())
    }

    func testDetailedLevelAppendRoundTrip() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cage = try XCTUnwrap(scene.meshes.values.first)
        let original = try MultiresSculpt(cage: cage, levels: 2)
        let brush = MultiresBrush(kind: .draw, radius: 0.5, strength: 0.2)
        let point = try XCTUnwrap(original.activeMesh.vertices.first)
        let sample = SculptSample(position: .init(pgVec3d: point.position), normal: [0,1,0])
        let detail = try original.applying(brush, samples: [sample], cage: cage)
            .settingFaceSet("Hidden", indices: [1], hidden: true, cage: cage)
        XCTAssertFalse(try XCTUnwrap(detail.current).patches.isEmpty)
        let extended = try detail.subdivided(cage: cage)
        scene.sculpts[cage.meshID] = extended
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: file) }
        let written = try PackageWriter().write(snapshot: scene, to: file)
        XCTAssertEqual(written.manifest.minimumReaderVersion, "1.6.0")
        let reopened = try PackageReader().read(at: file).snapshot
        let restored = try XCTUnwrap(reopened.sculpts[cage.meshID])
        XCTAssertEqual(restored.record, extended.record)
        XCTAssertEqual(restored.visibleMesh.contentHashHex, extended.visibleMesh.contentHashHex)
        XCTAssertEqual(restored.activeMesh.contentHashHex, extended.activeMesh.contentHashHex)
        XCTAssertEqual(try restored.switching(to: 2, cage: cage).activeMesh.contentHashHex, detail.activeMesh.contentHashHex)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
    }
}
