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

extension SceneLayoutEvaluationTests {
    func testLinkedHostsRetainLayerVisibilityAndPerObjectDiagnostics() throws {
        var scene = DocumentSnapshot.makeDefault()
        let root = scene.rootCollectionID
        let child = CollectionNode(name: "Child", parentID: root)
        scene.collections[child.id] = child
        scene.collections[root]?.childCollectionIDs.append(child.id)
        let cube = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        var data = try XCTUnwrap(scene.objects[cube]?.kind.meshData)
        let left = SceneObject(name: "Left", collectionID: child.id, kind: .mesh(data))
        data.materialSlots = [MaterialID()]
        let right = SceneObject(name: "Right", collectionID: child.id, viewportVisible: false, kind: .mesh(data))
        for host in [left, right] {
            scene.objects[host.id] = host
            scene.objectOrder.append(host.id)
            scene.collections[child.id]?.objectIDs.append(host.id)
        }
        let layer = SceneViewLayer(collections: [root: LayerCollectionState(renderVisible: false, locked: true)],
                                   isolatedCollectionID: child.id)
        scene.sceneLayout = SceneLayout(scene: SceneDefinition(name: "Nested", placements: [root: .identity], layer: layer))
        let evaluator = SceneEvaluator()
        let packet = evaluator.evaluate(snapshot: scene)
        XCTAssertEqual(packet.stats.scheduledBranches, 1)
        XCTAssertEqual(packet.instances.map(\.viewportVisible), [false, true, false])
        XCTAssertTrue(packet.instances.allSatisfy { !$0.renderVisible && $0.locked })
        XCTAssertEqual(packet.diagnostics.filter { $0.code == "EVAL_MISSING_MATERIAL" }.map(\.targetEntity), [right.id.uuidString])
        XCTAssertTrue(packet.differences(from: SceneEvaluator(mode: .reference).evaluate(snapshot: scene)).isEmpty)
        scene.sceneLayout?.updateScene { $0.placements = [child.id: .identity] }
        let subset = evaluator.evaluate(snapshot: scene)
        XCTAssertEqual(subset.instances.map(\.objectID), [left.id, right.id])
        XCTAssertTrue(subset.differences(from: SceneEvaluator(mode: .reference).evaluate(snapshot: scene)).isEmpty)
    }
}
