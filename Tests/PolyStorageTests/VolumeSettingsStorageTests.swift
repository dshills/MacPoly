import PolyCore
@testable import PolyStorage
import XCTest

final class VolumeSettingsStorageTests: XCTestCase {
    func testSettingsSurviveAndNeedTheNewReader() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let id = ObjectID()
        var volume = SceneVolume(kind: .fire, size: [1.5, 2, 1])
        volume.simulation!.openSides = [.top, .left]
        doc.objects[id] = SceneObject(id: id, name: "Fire", collectionID: doc.rootCollectionID, kind: .empty, volume: volume)
        doc.objectOrder.append(id)
        doc.collections[doc.rootCollectionID]!.objectIDs.append(id)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Fire.macpoly")
        let manifest = try PackageWriter().write(snapshot: doc, to: url).manifest
        XCTAssertEqual(manifest.requiredFeatures, ["scene-volumes.v1"])
        XCTAssertEqual(manifest.minimumReaderVersion, "1.16.0")
        let opened = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(opened.isReadOnly)
        XCTAssertEqual(opened.objects[id]?.volume, volume)
        XCTAssertEqual(opened.semanticHash(), doc.semanticHash())
    }
}
