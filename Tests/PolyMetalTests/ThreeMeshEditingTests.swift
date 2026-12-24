import CoreGraphics
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

/// Edit mode on three objects at once: one rectangle picks points of all of them, and one move takes them along.
final class ThreeMeshEditingTests: XCTestCase {
    @MainActor
    func testOneRectangleAndOneMoveReachThreeMeshes() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let places = [Transform(translation: [-3, 0, 0]),
                      Transform(translation: [0, 0, 0], rotation: Quatd(axis: [0, 0, 1], angleDegrees: 90)),
                      Transform(translation: [3, 0, 0], scale: [1, 1, 2])]
        for (i, place) in places.enumerated() {
            let mesh = MeshHandle.cube(size: [1, 1, 1])
            let object = SceneObject(name: "Block \(i)", collectionID: scene.rootCollectionID, transform: place, kind: .mesh(.init(meshID: mesh.meshID)))
            scene.meshes[mesh.meshID] = mesh
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        var selection = SelectionState(domain: .vertex, selectedObjectIDs: scene.objectOrder, activeObjectID: scene.objectOrder[0])
        try selection.beginMeshEditing(in: scene)
        let camera = CameraOverride.lookAt(eye: [0, 0, 10], target: .zero, projection: .orthographic(width: 10), aspectRatio: 1)
        let packet = SceneEvaluator().evaluate(snapshot: scene, selection: selection, cameraOverride: camera, aspectRatio: 1)
        let view = ViewportMetrics(boundsWidth: 300, boundsHeight: 300, drawableWidth: 600, drawableHeight: 600, origin: .topLeft)
        // The upper half of the picture holds the four upper points of each block.
        for id in scene.objectOrder {
            guard case .hit(let found) = PickService.boxSelectComponents(rect: CGRect(x: 0, y: 0, width: 300, height: 148), viewport: view,
                packet: packet, activeObjectID: id, domain: .vertex, xRay: true) else { return XCTFail("Nothing picked on one of the blocks.") }
            XCTAssertEqual(found.count, 4)
            var points = MeshComponentSelection()
            points.vertices = Set(found)
            selection.setComponents(points, for: id)
        }
        XCTAssertEqual(selection.totalComponentCount, 12)

        func world(_ scene: DocumentSnapshot, _ id: ObjectID) throws -> [UInt64: SIMD3<Double>] {
            let mesh = try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }), matrix = scene.worldMatrix(objectID: id)
            return Dictionary(uniqueKeysWithValues: mesh.vertices.map {
                let p = matrix * SIMD4($0.position.x, $0.position.y, $0.position.z, 1)
                return ($0.id, SIMD3(p.x, p.y, p.z))
            })
        }
        let delta = SIMD3<Double>(0.5, 1, -0.25)
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: selection)
        let edit = try MeshEditOperation.transform(.init(.move(delta), pivot: .zero)).prepare(label: "Move Points", snapshot: scene, selection: selection)
        XCTAssertTrue(history.commit(command: edit.command).isCommitted)
        for id in scene.objectOrder {
            let before = try world(scene, id), after = try world(history.committedSnapshot, id), picked = selection.components(for: id).vertices
            for (point, start) in before {
                let moved = try XCTUnwrap(after[point]) - start
                XCTAssertLessThan(simd_distance(moved, picked.contains(point) ? delta : .zero), 1e-9)
            }
        }
        XCTAssertEqual(try history.undo().get(), "Move Points")
        XCTAssertEqual(history.committedSnapshot, scene)
    }
}
