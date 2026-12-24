import PolyCore
import PolyEvaluation
import XCTest
import simd

final class FaceControlTests: XCTestCase {
    func testASliderAddsToTheKeyAndStaysInItsRange() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Face")
        let mesh = MeshHandle.cube(size: [2, 2, 2]), p = mesh.vertices[0]
        let key = ShapeKey(name: "Jaw", weight: 0.25, vertexDeltas: [p.id: [0, 1, 0]], range: 0...1.5)
        var data = MeshObjectData(meshID: mesh.meshID, materialSlots: [nil])
        data.shapeKeys = [key]
        let control = FaceControl(name: "Jaw", position: .zero, links: [.init(key.id, .up, amount: 2)])
        data.faceControls = [control]
        let object = SceneObject(name: "Head", collectionID: doc.rootCollectionID, kind: .mesh(data))
        doc.meshes[mesh.meshID] = mesh
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        let clip = AnimationClip(name: "Talk", fps: 24, startFrame: 0, endFrame: 24)
        doc.clips[clip.id] = clip
        for (frame, value) in [(0, 0.0), (24, 1.0)] {
            let command = try doc.movingFaceControl(control.id, of: object.id, to: [0, value], key: (clip.id, clip.tick(atFrame: frame)))
            doc = try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
        }
        func height(_ doc: DocumentSnapshot, _ frame: Int) throws -> Double {
            let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip.id, frame: frame, quality: .full)
            let shown = try XCTUnwrap(packet.meshes.values.first?.meshHandle.vertices.first)
            return shown.position.y - p.position.y
        }
        XCTAssertEqual(try height(doc, 0), 0.25, accuracy: 1e-9)
        XCTAssertEqual(try height(doc, 12), 1.25, accuracy: 1e-9)
        XCTAssertEqual(try height(doc, 24), 1.5, accuracy: 1e-9)
        for (muted, solo, expected) in [(true, false, 0.0), (false, true, 1.0)] {
            var changed = doc
            var list = data.shapeKeys
            list[0].isMuted = muted
            list[0].isSolo = solo
            changed = try DocumentReducer.apply(command: .setShapeKeys(objectID: object.id, keys: list, label: "Set"), to: changed, selection: .init()).get().snapshot
            XCTAssertEqual(try height(changed, 24), expected, accuracy: 1e-9)
        }
    }
}
