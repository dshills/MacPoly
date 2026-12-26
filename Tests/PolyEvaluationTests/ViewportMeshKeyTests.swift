import PolyCore
import PolyEvaluation
import XCTest

final class ViewportMeshKeyTests: XCTestCase {
    func testFullEvaluationKeepsCanonicalKeyAfterViewportReuse() throws {
        let evaluator = SceneEvaluator()
        var scene = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.plane(segX: 128, segZ: 128)
        let object = SceneObject(name: "Grid", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        scene.meshes[mesh.meshID] = mesh
        scene.objects[object.id] = object
        scene.objectOrder = [object.id]
        scene.collections[scene.rootCollectionID]?.objectIDs = [object.id]
        func rendered(_ quality: EvaluationQuality) throws -> EvaluatedRenderMesh {
            try XCTUnwrap(evaluator.evaluate(snapshot: scene, clipID: nil, tick: 0, quality: quality, aspectRatio: 1).meshes.values.first)
        }
        let viewport = try rendered(.viewport)
        XCTAssertTrue(viewport.renderCacheKey.hasPrefix(MeshHandle.liveNamespace))
        XCTAssertEqual(viewport.renderCacheKey, mesh.liveKey)
        let full = try rendered(.full)
        XCTAssertEqual(full.renderCacheKey, mesh.contentHashHex)
        XCTAssertEqual(full.evaluatedMeshHash, viewport.evaluatedMeshHash)
        XCTAssertEqual(viewport.canonicalContentKey, full.contentKey)
        XCTAssertEqual(try rendered(.interactive).renderCacheKey, mesh.liveKey)
    }
}
