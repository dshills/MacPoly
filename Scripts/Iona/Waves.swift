import Foundation
import PolyCore
import simd

// Small lock ribbons and isolated, tapered fibres follow three-dimensional
// Catmull-Rom guides. All coordinates are in the skull's rest frame.
struct Sweep {
    var state: UInt64 = 784642
    mutating func rand() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 40) / 16_777_216
    }
    mutating func signed() -> Double { 2 * rand() - 1 }
    var points = [V](), indices = [UInt32](), slots = [UInt32]()
    mutating func build(
        scene: inout DocumentSnapshot, head: UInt16, binding: MeshSkinBinding, unit: Double, origin: V, count: Int
    ) throws {
        var materials = [MaterialID?]()
        for (i, c) in [
            V(0.086, 0.046, 0.029), [0.215, 0.14, 0.086], [0.35, 0.225, 0.136], [0.462, 0.313, 0.163],
            [0.61, 0.456, 0.254], [0.77, 0.648, 0.462], [0.803, 0.703, 0.523],
        ].enumerated() {
            let m = MaterialResource(
                name: "Flax • \(i+1)", baseColorFactor: SIMD4(c, 1), roughnessFactor: 0.52, doubleSided: true)
            scene.materials[m.id] = m
            materials.append(m.id)
        }
        for side in [-1.0, 1.0] {
            for index in 0..<count {
                let depth = rand()
                let lock = floor(depth * 22)
                let s = (lock + 0.5) / 22
                let a = 0.449 + depth * 2.24 + rand() * 0.025
                let h = 0.625 + 0.371 * sin(a)
                let z = -0.045 + 0.425 * cos(a)
                let front = pow(1 - depth, 1.7)
                let sheet = sin(2.97 * lock + side) * 0.5 + 0.5
                let lift = rand()
                let fly = index % 19 == 0
                let puff = (fly ? 0.072 : 0.011) * rand()
                let veil = (lift - 0.45) * 0.081 + puff
                let phase = 0.55 * side + lock * 4.33
                let flow = sin(phase) * 0.032 + signed() * 0.008
                let shoulder = s < 0.35 ? 0.43 : -0.35
                let back = ease(0.6, 0.95, s)
                let turn = z + 0.036 * front + veil * 0.48
                let edge = 0.212 + 0.102 * (1 - front) + 0.051 * sheet + veil
                let right = 0.336 + 0.06 * sin(.pi * s) + veil + 0.024 * sheet
                let fall = 1.00 + rand() * 0.31 + 0.12 * sheet
                var path = [V]()
                let part = -0.001 + signed() * 0.015
                path.append([part, h - 0.014, z - 0.012])
                path.append([0.043 + part, h + 0.018 + veil * 0.48, z + 0.002 + veil * 0.29])
                path.append([0.120 + veil * 0.3, h + 0.012 + veil * 0.8 + front * 0.012, turn])
                path.append([edge, 0.721 + 0.168 * sin(.pi * depth) + flow + veil, turn * 0.91 + 0.019])
                path.append([right - 0.084 * front, 0.547 + flow + 0.046 * lift, turn * 0.86 + 0.048 * front])
                let curl = 0.50 * side + (sheet - 0.5) * 2.54 + signed() * 0.33
                let wave = 0.029 + 0.031 * lift + 0.024 * sheet
                for i in 0...14 {
                    let t = Double(i) / 14
                    let y = 0.367 - (0.367 + fall) * t
                    let gather = ease(0.36, -0.19, y)
                    let phase = (0.37 - y) * (9.0 + 1.4 * sheet) + curl
                    let shift = sin(phase) * wave
                    let x = right + 0.011 + flow * 0.42 + shift + 0.063 * t
                    let depthZ = (turn * 0.88 + 0.035 * front) * (1 - gather) + shoulder * gather
                    path.append([x, y, depthZ + veil * 0.69 + cos(phase) * 0.032])
                }
                for j in 2..<path.count {
                    path[j].x -= 0.16 * back
                    path[j].z += signed() * 0.007
                    path[j].x += signed() * 0.007
                }
                func curve(_ t: Double) -> V {
                    let at = clamp(t) * Double(path.count - 1)
                    let i = min(path.count - 2, Int(at))
                    let u = at - Double(i)
                    let l = path[max(0, i - 1)]
                    let p = path[i]
                    let q = path[i + 1]
                    let r = path[min(i + 2, path.count - 1)]
                    let start = p * (1 + u * u * (2 * u - 3)) + q * (u * u * (3 - 2 * u))
                    let slopes = ((q - l) * (1 - u) - (r - p) * u) * (u * (1 - u) * 0.5)
                    return start + slopes
                }
                let thickness = (fly ? 0.00045 : 0.0012 + 0.0023 * rand())
                let v = rand() + 0.26 * sheet + 0.28 * lift - 0.17 * depth
                let dye = max(1, min(6, Int(1 + v * 3.95)))
                let twist = signed() * 0.64
                let steps = 76
                for j in 0...steps {
                    let t = Double(j) / Double(steps)
                    let p = curve(t)
                    let d = simd_normalize(curve(t + 0.001) - curve(t - 0.001))
                    let direction = V(0.24 + twist * 0.50, 0.35 + 0.34 * (1 - t), 1.0 - 2.0 * depth)
                    let axis = simd_normalize(simd_cross(d, direction))
                    let r = thickness * (0.1 + 0.9 * ease(1, 0.65, t)) * (0.60 + 0.44 * ease(0, 0.17, t))
                    let b = UInt32(points.count)
                    for sign in [-1.0, 1.0] {
                        let q = p + axis * (sign * r * 0.5)
                        points.append(origin + V(side * q.x, q.y, q.z) * unit)
                    }
                    guard j > 0 else { continue }
                    indices += [b - 2, b - 1, b, b, b - 1, b + 1]
                    let gradient = Double(dye) * ease(0.008, 0.175, t)
                    let slot = UInt32(max(0, min(dye, Int(gradient + rand() * 0.35))))
                    slots += [slot, slot]
                }
            }
        }
        let mesh = try MeshHandle.buildFromRaw(
            positions: points, faceCornerCounts: Array(repeating: 3, count: slots.count),
            faceVertexIndices: indices, faceMaterialSlots: slots
        ).get().mesh
        let influence = VertexSkinInfluence(jointIndices: [head, 0, 0, 0])
        let weights = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, influence) })
        let skin = MeshSkinBinding(
            skeletonID: binding.skeletonID, vertexWeights: weights, useDualQuaternion: binding.useDualQuaternion)
        let style = MeshObjectData(meshID: mesh.meshID, materialSlots: materials, skinBinding: skin)
        scene.meshes[mesh.meshID] = mesh
        let o = SceneObject(
            name: "01   Centre part • Flax", collectionID: scene.rootCollectionID, kind: .mesh(style))
        scene.objects[o.id] = o
        scene.objectOrder.append(o.id)
        scene.collections[scene.rootCollectionID]!.objectIDs.append(o.id)
    }
}
