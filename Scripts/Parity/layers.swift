import Foundation
import PolyCore
import PolyEvaluation

// Two separate sheets. The lower canvas is held along both short edges.
@main struct Layers {
    static func main() throws {
        var scene = DocumentSnapshot.makeEmpty()
        scene.physics = ScenePhysics(world: .init(groundHeight: nil, startFrame: 1, endFrame: 19))
        func layer(_ base: Bool) -> ObjectID {
            let mesh = MeshHandle.plane(width: base ? 2 : 0.9, depth: base ? 1.5 : 0.9, segX: base ? 20 : 12, segZ: base ? 16 : 12)
            let pins = mesh.vertices.filter { abs($0.position.x) > 0.99 }.map(\.id).sorted()
            let cloth = PhysicsFabric(thickness: 0.01, selfCollision: false, airDrag: 0, pinnedVertexIDs: pins)
            let transform = Transform(translation: [0, base ? 0 : 0.45, 0], rotation: .identity, scale: .one)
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
        // Count penetration at the actual support directly below each point.
        let mesh = scene.meshes[scene.objects[base]!.kind.meshData!.meshID]!
        let ids = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($0.element.id, $0.offset) })
        let corners = mesh.corners
        let faces = mesh.faces.map { face in
            (0..<4).map { ids[corners[Int(face.cornerStart) + $0].vertexID]! }
        }
        print("trial ms canvasMin silkMin belowSupport vertices minClearance")
        for trial in 0...5 {
            let start = DispatchTime.now().uptimeNanoseconds
            let bake = try PhysicsRun.bake(scene)
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            let canvas = bake.motions[base]!.positions(at: 19)
            let points = bake.motions[silk]!.positions(at: 19).map { $0 + [0, 0.45, 0] }
            func clearance(_ p: SIMD3<Double>) -> Double {
                for f in faces {
                    let a = canvas[f[0]], q = p - a
                    for k in 1...2 {
                        let b = canvas[f[k]] - a, c = canvas[f[k + 1]] - a
                        let det = b.x * c.z - c.x * b.z
                        let u = (q.x * c.z - c.x * q.z) / det, v = (b.x * q.z - q.x * b.z) / det
                        if u >= -1e-8, v >= -1e-8, u + v <= 1.00000001 { return q.y - u*b.y - v*c.y }
                    }
                }
                fatalError("Silk moved beyond canvas")
            }
            let gaps = points.map(clearance)
            print(trial, ms, canvas.map(\.y).min()!, points.map(\.y).min()!, gaps.filter { $0 < 0 }.count, points.count, gaps.min()!)
        }
    }
}
