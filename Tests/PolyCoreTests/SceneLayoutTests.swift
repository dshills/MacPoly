import XCTest
import PolyCore
import simd

final class SceneLayoutTests: XCTestCase {
    func testSharedHierarchySelectionVisibilityIsolationAndUndo() throws {
        let doc = DocumentSnapshot.makeDefault()
        let meshObject = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let display = CollectionID(), sign = CollectionID()
        let history = TransactionHistory(initialSnapshot: doc)
        XCTAssertTrue(history.commit(command: .createCollection(name: "Display", id: display)).isCommitted)
        XCTAssertTrue(history.commit(command: .createCollection(name: "Sign", parentID: display, id: sign)).isCommitted)
        XCTAssertTrue(history.commit(command: .moveObjectToCollection(objectIDs: [meshObject], targetCollectionID: sign)).isCommitted)
        let initial = history.currentSnapshot.semanticHash()
        var layout = history.currentSnapshot.editableSceneLayout()
        let studio = SceneDefinition(name: "Studio", placements: [display: Transform(translation: SIMD3(4,0,0))])
        layout.scenes.append(studio)
        layout.activeSceneID = studio.id
        XCTAssertTrue(history.commit(command: .setSceneLayout(layout)).isCommitted)
        let placed = history.currentSnapshot
        XCTAssertTrue(placed.belongsToSelectedScene(meshObject))
        XCTAssertEqual(placed.worldMatrix(objectID: meshObject).columns.3.x, 4)
        XCTAssertEqual(placed.objects.count, doc.objects.count)
        XCTAssertEqual(placed.meshes.count, 1)
        XCTAssertEqual(placed.objectOrder.filter(placed.belongsToSelectedScene), [meshObject])
        XCTAssertTrue(history.lastChanges?.domains.isSuperset(of: [.visibility, .transforms, .hierarchy]) == true)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), initial)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), placed.semanticHash())

        let renderOnly = SceneViewLayer(name: "Render only", collections: [
            display: LayerCollectionState(viewportVisible: false, locked: true)
        ])
        layout.updateScene {
            $0.layers.append(renderOnly)
            $0.activeLayerID = renderOnly.id
        }
        history.updateSelection(doc.defaultInitialSelection)
        guard case .committed(_, _, let change) = history.commit(command: .setSceneLayout(layout)) else {
            return XCTFail("Could not switch layer")
        }
        XCTAssertFalse(change.snapshot.effectiveViewportVisible(objectID: meshObject))
        XCTAssertTrue(change.snapshot.effectiveRenderVisible(objectID: meshObject))
        XCTAssertTrue(change.snapshot.effectiveLocked(objectID: meshObject))
        XCTAssertNil(change.selection.activeObjectID)
        XCTAssertFalse(history.commit(command: .setTransform(objectID: meshObject, transform: .identity)).isCommitted)
        XCTAssertFalse(history.commit(command: .moveObjectToCollection(objectIDs: [meshObject], targetCollectionID: doc.rootCollectionID)).isCommitted)
        XCTAssertFalse(history.commit(command: .renameCollection(collectionID: sign, name: "Moved")).isCommitted)
        XCTAssertFalse(history.commit(command: .createCollection(name: "Child")).isCommitted)
        XCTAssertEqual(history.currentSnapshot, change.snapshot)

        layout.activeSceneID = layout.scenes[0].id
        layout.updateScene { $0.updateLayer { $0.isolatedCollectionID = sign } }
        XCTAssertTrue(history.commit(command: .setSceneLayout(layout)).isCommitted)
        let local = history.currentSnapshot
        XCTAssertFalse(local.effectiveLocked(objectID: meshObject))
        XCTAssertEqual(local.worldMatrix(objectID: meshObject).columns.3.x, 0)
        XCTAssertEqual(local.objectOrder.filter { local.effectiveViewportVisible(objectID: $0) }, [meshObject])
        XCTAssertEqual(local.objectOrder.filter { local.effectiveRenderVisible(objectID: $0) }, doc.objectOrder)
    }

    func testMalformedPlacementsAndCyclesAreRejectedAtomically() throws {
        let doc = DocumentSnapshot.makeDefault()
        let history = TransactionHistory(initialSnapshot: doc)
        let a = CollectionID(), b = CollectionID()
        XCTAssertTrue(history.commit(command: .createCollection(name: "A", id: a)).isCommitted)
        XCTAssertTrue(history.commit(command: .createCollection(name: "B", id: b)).isCommitted)
        XCTAssertTrue(history.commit(command: .renameCollection(collectionID: b, name: "Lettering")).isCommitted)
        XCTAssertTrue(history.commit(command: .reparentCollection(collectionID: b, parentID: a)).isCommitted)
        let before = history.currentSnapshot
        XCTAssertEqual(before.collections[a]?.childCollectionIDs, [b])
        XCTAssertEqual(before.collections[b]?.name, "Lettering")
        XCTAssertFalse(history.commit(command: .reparentCollection(collectionID: a, parentID: b)).isCommitted)
        XCTAssertFalse(history.commit(command: .reparentCollection(collectionID: doc.rootCollectionID, parentID: b)).isCommitted)
        let edits: [(inout SceneLayout) -> Void] = [
            { $0.activeSceneID = SceneID() },
            { $0.scenes.append($0.scenes[0]) },
            { $0.scenes[0].activeLayerID = ViewLayerID() },
            { $0.scenes[0].placements[b] = .identity },
            { $0.scenes[0].placements = [CollectionID(): .identity] },
            { $0.scenes[0].placements = [a: Transform(scale: .zero)] },
            { $0.scenes[0].layers[0].isolatedCollectionID = CollectionID() }
        ]
        for edit in edits {
            var bad = before.editableSceneLayout()
            edit(&bad)
            XCTAssertFalse(history.commit(command: .setSceneLayout(bad)).isCommitted)
            XCTAssertEqual(history.currentSnapshot, before)
        }
    }
}
