import XCTest
import PolyCore
import PolyEvaluation

final class SceneLayoutEvaluationTests: XCTestCase {
    func testSwitchSceneRefreshesWorldAndPickStateAndSharesEvaluatedMeshes() throws {
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let child = SceneObject(name: "Shared child", collectionID: doc.rootCollectionID, parentID: id,
                                transform: Transform(translation: SIMD3(1,0,0)), kind: try XCTUnwrap(doc.objects[id]?.kind))
        doc.objectOrder.append(child.id)
        doc.objects[child.id] = child
        doc.collections[doc.rootCollectionID]?.objectIDs.append(child.id)
        let evaluator = SceneEvaluator()
        let first = evaluator.evaluate(snapshot: doc)
        var layout = doc.editableSceneLayout()
        let placed = SceneDefinition(name: "Offset", placements: [
            doc.rootCollectionID: Transform(translation: SIMD3(5,0,0))
        ])
        layout.scenes.append(placed)
        layout.activeSceneID = placed.id
        doc.sceneLayout = layout
        let second = evaluator.evaluate(snapshot: doc)
        XCTAssertEqual(second.meshes.count, 1)
        XCTAssertEqual(second.stats.meshCacheHits, 2)
        XCTAssertEqual(first.worldMatrices[child.id]?.columns.3.x, 1)
        XCTAssertEqual(second.worldMatrices[child.id]?.columns.3.x, 6)
        XCTAssertTrue(second.differences(from: SceneEvaluator(mode: .reference).evaluate(snapshot: doc)).isEmpty)
        layout.updateScene { scene in
            scene.updateLayer { $0.collections[doc.rootCollectionID] = LayerCollectionState(viewportVisible: false) }
        }
        doc.sceneLayout = layout
        let hidden = evaluator.evaluate(snapshot: doc)
        XCTAssertTrue(hidden.pickIDToObjectID.isEmpty)
        XCTAssertTrue(hidden.instances.allSatisfy { !$0.viewportVisible && $0.renderVisible })
        let isolated = CollectionNode(name: "Empty", parentID: doc.rootCollectionID)
        doc.collections[isolated.id] = isolated
        doc.collections[doc.rootCollectionID]?.childCollectionIDs.append(isolated.id)
        layout.updateScene {
            $0.updateLayer { $0.collections = [:] }
            $0.placements = [isolated.id: .identity]
        }
        doc.sceneLayout = layout
        XCTAssertTrue(evaluator.evaluate(snapshot: doc).instances.isEmpty)
    }
}
