import XCTest
import PolyCore
import PolyStorage

final class SceneLayoutStorageTests: XCTestCase {
    func testLayoutFeatureReloadAndLegacyOmission() throws {
        var doc = DocumentSnapshot.makeDefault()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("Legacy.macpoly")
        let before = try PackageWriter().write(snapshot: doc, to: legacy)
        XCTAssertFalse(before.manifest.requiredFeatures.contains("scene-layout.v1"))
        XCTAssertNil(try PackageReader().read(at: legacy).snapshot.sceneLayout)
        var layout = doc.editableSceneLayout()
        var second = SceneDefinition(name: "Shared", placements: [
            doc.rootCollectionID: Transform(translation: SIMD3(-5,2,0), scale: SIMD3(2,1,1))
        ])
        second.updateLayer { $0.collections[doc.rootCollectionID] = LayerCollectionState(renderVisible: false) }
        layout.scenes.append(second)
        layout.activeSceneID = second.id
        doc.sceneLayout = layout
        let file = root.appendingPathComponent("Shared.macpoly")
        let written = try PackageWriter().write(snapshot: doc, to: file)
        XCTAssertEqual(written.manifest.requiredFeatures, ["scene-layout.v1"])
        XCTAssertEqual(written.manifest.minimumReaderVersion, "1.3.0")
        let restored = try PackageReader().read(at: file).snapshot
        XCTAssertFalse(restored.isReadOnly)
        XCTAssertEqual(restored.semanticHash(), doc.semanticHash())
        XCTAssertEqual(restored.sceneLayout, layout)
        XCTAssertFalse(restored.effectiveRenderVisible(objectID: doc.objectOrder[0]))
        doc.sceneLayout?.scenes[0].placements.removeAll()
        XCTAssertThrowsError(try PackageWriter().write(snapshot: doc, to: file))
        XCTAssertEqual(try PackageReader().read(at: file).snapshot.semanticHash(), restored.semanticHash())
    }
}
