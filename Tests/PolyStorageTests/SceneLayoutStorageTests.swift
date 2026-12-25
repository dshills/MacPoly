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

extension SceneLayoutStorageTests {
    /// Projects from before say nothing about their surfaces, so they keep the older look.
    func testRealisticSurfacesAreForNewScenesAndCanBeUndone() throws {
        let old = DocumentSnapshot.makeDefault()
        var doc = old
        doc.realisticSurfaces = true
        XCTAssertFalse(old.realisticSurfaces)
        XCTAssertTrue(doc.realisticSurfaces)
        XCTAssertNotEqual(old.semanticHash(), doc.semanticHash())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try PackageWriter().write(snapshot: old, to: file).manifest.requiredFeatures, [])
        XCTAssertFalse(try String(contentsOf: file.appendingPathComponent("scene.json"), encoding: .utf8).contains("realisticSurfaces"))
        XCTAssertFalse(try PackageReader().read(at: file).snapshot.realisticSurfaces)
        try FileManager.default.removeItem(at: file)
        let saved = try PackageWriter().write(snapshot: doc, to: file)
        XCTAssertEqual(saved.manifest.requiredFeatures, ["realistic-surfaces.v1"])
        XCTAssertEqual(saved.manifest.minimumReaderVersion, "1.17.0")
        let read = try PackageReader().read(at: file).snapshot
        XCTAssertTrue(read.realisticSurfaces)
        XCTAssertEqual(read.semanticHash(), doc.semanticHash())
        let history = TransactionHistory(initialSnapshot: read)
        XCTAssertTrue(history.commit(command: .setRealisticSurfaces(false)).isCommitted)
        XCTAssertTrue(history.lastChanges?.domains.contains(.shading) == true)
        XCTAssertEqual(history.currentSnapshot.semanticHash(), old.semanticHash())
        _ = try history.undo().get()
        XCTAssertTrue(history.currentSnapshot.realisticSurfaces)
    }

    func testPhysicalLightingOptInAndUndo() throws {
        let doc = DocumentSnapshot.makeDefault()
        XCTAssertFalse(doc.calibratedLighting)
        XCTAssertNil(doc.filmColor)
        let history = TransactionHistory(initialSnapshot:doc)
        XCTAssertTrue(history.commit(command:.setCalibratedLighting(true)).isCommitted)
        XCTAssertTrue(history.lastChanges?.domains.contains(.shading) == true)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".macpoly")
        defer { try? FileManager.default.removeItem(at:file) }
        let current = history.currentSnapshot
        let saved = try PackageWriter().write(snapshot:current,to:file)
        XCTAssertEqual(saved.manifest.minimumReaderVersion,"1.8.0")
        XCTAssertEqual(saved.manifest.requiredFeatures,["calibrated-lighting.v1"])
        let reloaded = try PackageReader().read(at:file).snapshot
        XCTAssertTrue(reloaded.calibratedLighting)
        XCTAssertEqual(reloaded.semanticHash(),current.semanticHash())
        _ = try history.undo().get()
        XCTAssertFalse(history.currentSnapshot.calibratedLighting)
        XCTAssertEqual(history.currentSnapshot.semanticHash(),doc.semanticHash())
    }
}
