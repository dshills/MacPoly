import CoreGraphics
import PolyCore
@testable import PolyExchange
import XCTest

final class PortraitLandmarkTests: XCTestCase {
    func testJawInterpolationAndReversedFalloffs() {
        let samples: [SIMD2<Double>] = [[0.2, 70], [0.5, 60], [0.8, 40]]
        XCTAssertEqual(PortraitLandmarks.curve(samples, -1), 70)
        XCTAssertEqual(PortraitLandmarks.curve(samples, 0.5), 60)
        XCTAssertEqual(PortraitLandmarks.curve(samples, 1), 40)
        let at = PortraitLandmarks.curve(samples, 0.67)
        XCTAssertTrue((40...60).contains(at))
        XCTAssertEqual(PortraitLandmarks.ramp(25, 5, 1), 1)
        XCTAssertEqual(PortraitLandmarks.ramp(25, 5, 15), 0.5)
        XCTAssertEqual(PortraitLandmarks.ramp(25, 5, 29), 0)
    }

    func testPhotoSlotsReplaceOnlyTheirOwnOffsetsAndUndo() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube()
        let artist = ShapeKey(name: "Hand sculpt", weight: 0.35)
        let item = SceneObject(name: "Port", collectionID: scene.rootCollectionID, transform: .identity,
                               kind: .mesh(MeshObjectData(meshID: mesh.meshID, shapeKeys: [artist])))
        let id = item.id, root = scene.rootCollectionID
        scene.objects[id] = item
        scene.objectOrder = [id]
        scene.collections[root]?.objectIDs = [id]
        scene.meshes[mesh.meshID] = mesh
        let ids = StudioPhotoFit.ids(id)
        let fit = ids.indices.map { i in
            ShapeKey(id: ids[i], name: StudioPhotoFit.names[i], weight: 1,
                     vertexDeltas: [mesh.vertices[i].id: [0, 0, 0.001]])
        }
        XCTAssertEqual(try StudioPhotoFit.validatedKeys(in: scene, person: id), [])
        let history = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(history.commit(command: StudioPhotoFit.command(fit, for: id, existing: [artist])).isCommitted)
        let first = history.currentSnapshot
        XCTAssertEqual(try StudioPhotoFit.validatedKeys(in: first, person: id), fit)
        var changed = fit
        changed[1].weight = 0.4
        XCTAssertTrue(history.commit(command: StudioPhotoFit.command(changed, for: id, existing: [artist] + fit)).isCommitted)
        XCTAssertEqual(history.currentSnapshot.objects[id]?.kind.meshData?.shapeKeys, [artist] + changed)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), first.semanticHash())
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())

        func refuses(_ keys: [ShapeKey]) {
            var copy = scene
            copy.objects[id]?.kind = .mesh(MeshObjectData(meshID: mesh.meshID, shapeKeys: keys))
            XCTAssertThrowsError(try StudioPhotoFit.validatedKeys(in: copy, person: id))
        }
        refuses([ShapeKey(name: StudioPhotoFit.names[2])])
        refuses([fit[0]])
        refuses(fit + [ShapeKey(name: "Derived", basis: ids[1])])
        var renamed = fit
        renamed[0].name = "Mine"
        refuses(renamed)
        var muted = fit
        muted[3].isMuted = true
        refuses(muted)
        var animated = first
        let clip = AnimationClip(name: "Test", fps: 24, startFrame: 0, endFrame: 24,
                                 tracks: [.init(target: .shapeKeyWeight(id, ids[1]), keyframes: [])])
        animated.clips[clip.id] = clip
        XCTAssertThrowsError(try StudioPhotoFit.validatedKeys(in: animated, person: id))
    }
}
