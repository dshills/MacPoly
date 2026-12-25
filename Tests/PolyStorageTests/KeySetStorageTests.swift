import PolyCore
@testable import PolyStorage
import XCTest

final class KeySetStorageTests: XCTestCase {
    func testOwnKeySetsAreSavedAndOtherProjectsStayAsTheyWere() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("key-sets-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Sets.macpoly")
        var scene = DocumentSnapshot.makeEmpty()
        let lamp = SceneObject(name: "Lamp", collectionID: scene.rootCollectionID, kind: .empty)
        scene.objects[lamp.id] = lamp
        scene.objectOrder = [lamp.id]
        scene.collections[scene.rootCollectionID]?.objectIDs = [lamp.id]
        XCTAssertFalse(try PackageWriter().write(snapshot: scene, to: url).manifest.requiredFeatures.contains("key-sets.v1"))
        XCTAssertNil(try PackageCodec.encodeScene(from: scene).range(of: Data("keySets".utf8)))

        scene.keySets = [KeySet(name: "Lamp", targets: [.objectTranslation(lamp.id), .objectScale(lamp.id)])]
        let saved = try PackageWriter().write(snapshot: scene, to: url)
        XCTAssertEqual(saved.manifest.minimumReaderVersion, "1.17.0")
        XCTAssertTrue(saved.manifest.requiredFeatures.contains("key-sets.v1"))
        let read = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(read.keySets, scene.keySets)
        XCTAssertEqual(read.semanticHash(), scene.semanticHash())

        var tampered = saved.manifest
        tampered.requiredFeatures.removeAll { $0 == "key-sets.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: tampered, snapshot: scene, limits: .default))
    }
}
