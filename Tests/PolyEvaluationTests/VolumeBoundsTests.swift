import PolyCore
@testable import PolyEvaluation
import simd
import XCTest

final class VolumeBoundsTests: XCTestCase {
    func testVolumesCountForBoundsAndPacketDifferences() throws {
        var scene = DocumentSnapshot.makeEmpty()
        var fog = SceneObject(name: "Mist", collectionID: scene.rootCollectionID, transform: Transform(translation: [10, 0, 0]), kind: .empty)
        fog.volume = SceneVolume(kind: .fog, size: [4, 2, 6])
        scene.objects[fog.id] = fog
        scene.objectOrder = [fog.id]
        scene.collections[scene.rootCollectionID]?.objectIDs = [fog.id]
        let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: nil, tick: 0, quality: .full)
        XCTAssertEqual(packet.sceneBounds.min, [8, -1, -3])
        XCTAssertEqual(packet.sceneBounds.max, [12, 1, 3])
        XCTAssertEqual(packet.differences(from: SceneEvaluator().evaluate(snapshot: scene, clipID: nil, tick: 0, quality: .full)), [])

        var denser = scene
        denser.objects[fog.id]?.volume?.look.density = 2
        let changed = SceneEvaluator().evaluate(snapshot: denser, clipID: nil, tick: 0, quality: .full)
        XCTAssertEqual(changed.differences(from: packet), ["volumes"])

        // Volumes that a render leaves out do not widen its bounds.
        denser.objects[fog.id]?.renderVisible = false
        XCTAssertNotEqual(SceneEvaluator().evaluate(snapshot: denser, clipID: nil, tick: 0, quality: .full).sceneBounds.max.x, 12)
        XCTAssertEqual(SceneEvaluator().evaluate(snapshot: denser, clipID: nil, tick: 0, quality: .viewport).sceneBounds.max.x, 12)
    }
}
