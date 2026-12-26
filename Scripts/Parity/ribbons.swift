import Foundation
import PolyCore
import PolyEvaluation

// Two separate sheets. The lower canvas is held along both short edges.
@main struct RibbonDrop {
    static func main() throws {
        var scene = DocumentSnapshot.makeEmpty()
        scene.physics = ScenePhysics(world: .init(groundHeight: nil, startFrame: 1, endFrame: 19))
        func layer(_ base: Bool) -> ObjectID {
            let mesh = MeshHandle.plane(width: base ? 2.4 : 0.48, depth: base ? 0.28 : 1.8)
            let pins = mesh.vertices.filter { abs($0.position.x) > 0.99 }.map(\.id).sorted()
            let cloth = PhysicsFabric(thickness: 0.01, selfCollision: false, airDrag: 0, pinnedVertexIDs: pins)
            let transform = Transform(translation: [0, base ? 0 : 0.34, 0], rotation: .identity, scale: .one)
            let object = SceneObject(name: base ? "Canvas" : "Silk", collectionID: scene.rootCollectionID, transform: transform,
                                     kind: .mesh(.init(meshID: mesh.meshID)),
                                     physics: .init(kind: .cloth, mass: base ? 1 : 0.27, linearDamping: 0, fabric: cloth))
            scene.meshes[mesh.meshID] = mesh
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
            return object.id
        }
        let base = layer(true), silk = layer(false)

        print("trial ms bottom top centerGap")
        for trial in 0...10 {
            let start = DispatchTime.now().uptimeNanoseconds
            let bake = try PhysicsRun.bake(scene)
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            let canvas = bake.motions[base]!.positions(at: 19)
            let points = bake.motions[silk]!.positions(at: 19).map { $0 + [0, 0.34, 0] }
            precondition(canvas.count == 4 && points.count == 4)
            let gap = (points.map(\.y).reduce(0,+) - canvas.map(\.y).reduce(0,+)) / 4
            print(trial, ms, points.map(\.y).min()!, points.map(\.y).max()!, gap)
        }
    }
}
