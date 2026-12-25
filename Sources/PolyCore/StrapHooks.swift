import Foundation
import simd

extension StrapMesh {
    /// Lets every hanging piece follow the bone at its own hook. As far as legs move the cloth or the skin behind a piece, they move the piece as well,
    /// so that it stays on top of a skirt in a wide stance.
    mutating func hang(on bones: [Int], over surface: StrapSurface) {
        for (hook, bone) in zip(hooks, bones) {
            follow(hook.points, bone: bone)
            let down = hook.end - hook.place, long = simd_length(down), up = surface.body.up
            guard long > 1e-9, let out = (hook.out - up * simd_dot(hook.out, up)).normalized() else { continue }
            var legs = [Int: Double]()
            for share in [0.5, 0.9] {
                let p = hook.place + down * share
                guard let away = surface.outward(from: p, along: out, within: long * 2) else { continue }
                let behind = surface.pull(near: p + out * away)
                for k in 0..<4 where behind.weights[k] > 0 && surface.body.legSides.contains(where: { $0.contains(Int(behind.jointIndices[k])) }) {
                    legs[Int(behind.jointIndices[k]), default: 0] += Double(behind.weights[k]) / 2
                }
            }
            // A point follows four bones at most.
            let most = legs.sorted { $0.value > $1.value }.prefix(3), all = most.reduce(0) { $0 + $1.value }
            guard all > 0.01 else { continue }
            let least = min(1, 0.85 / all)
            for i in hook.points {
                // The hook itself stays at the strap, and the piece below it moves as a whole.
                let t = max(0, min(1, simd_dot(points[i] - hook.place, down) / (long * long) / 0.35)), s = t * t * (3 - 2 * t) * least
                var pull = DetailedBody.Pull()
                pull.add(.init(bones: [bone], shares: [1 - all * s]), 1)
                for (leg, share) in most where s > 0 { pull.add(.init(bones: [leg], shares: [share * s]), 1) }
                pulls[i] = pull.influence
            }
        }
    }
}

extension DocumentSnapshot {
    static let hookPrefix = "Hook "

    /// One bone at each hook, under the bone that moves the strap there, so that a clip can let the piece swing.
    /// Bones that the strap already has keep their identity. New ones go to the end, because the weights of other meshes count on the order.
    func hookBones(_ hooks: [StrapMesh.Hook], of strap: SceneObject?, title: String, on wearer: ObjectID, in rig: SkeletonResource) -> (rig: SkeletonResource, indices: [Int]) {
        guard !hooks.isEmpty else { return (rig, []) }
        var made = rig, indices = [Int](), taken = Set<Int>()
        func used(by object: SceneObject) -> Set<Int> {
            guard let skin = object.kind.meshData?.skinBinding, skin.skeletonID == rig.id else { return [] }
            return skin.vertexWeights.values.reduce(into: []) { all, pull in for k in 0..<4 where pull.weights[k] > 0 { all.insert(Int(pull.jointIndices[k])) } }
        }
        let own = strap.map(used) ?? [], others = objects.values.filter { $0.id != strap?.id }.reduce(into: Set<Int>()) { $0.formUnion(used(by: $1)) }
        let old = rig.joints.indices.filter { rig.joints[$0].name.hasPrefix(Self.hookPrefix) && !others.contains($0) }.sorted { (own.contains($0) ? 0 : 1, $0) < (own.contains($1) ? 0 : 1, $1) }
        let world = matrix(of: wearer, asSeenBy: rig), rest = rig.restWorldMatrices()
        var names = Set(rig.joints.map(\.name))
        for hook in hooks {
            let strongest = (0..<4).max { hook.pull.weights[$0] < hook.pull.weights[$1] } ?? 0, parent = rig.joints[Int(hook.pull.jointIndices[strongest])]
            let base = rest[parent.id] ?? matrix_identity_double4x4, place = world.transformPoint(hook.place), end = world.transformPoint(hook.end)
            // The bone points down along its own Y, as all bones do.
            let inside = base.inverse, y = inside.transformDirection(end - place).normalized() ?? [0, -1, 0]
            let turn = y.y < -0.999999 ? simd_quatd(angle: .pi, axis: [1, 0, 0]) : simd_quatd(from: [0, 1, 0], to: y)
            let local = Transform(translation: inside.transformPoint(place), rotation: Quatd(x: turn.imag.x, y: turn.imag.y, z: turn.imag.z, w: turn.real), scale: [1, 1, 1])
            let own = base * local.matrix, size = simd_length(own.transformDirection([0, 1, 0]))
            func bone(_ id: JointID, _ name: String) -> JointNode {
                JointNode(id: id, name: name, parentJointID: parent.id, restLocalTransform: local, inverseBindMatrix: own.inverse, boneLength: simd_distance(place, end) / max(size, 1e-9))
            }
            if let i = old.first(where: { !taken.contains($0) && rig.joints[$0].name.contains(" \(hook.kind.title)") }) {
                taken.insert(i)
                made.joints[i] = bone(rig.joints[i].id, rig.joints[i].name)
                indices.append(i)
            } else {
                let plain = "\(Self.hookPrefix)\(title) \(hook.kind.title)"
                let name = names.contains(plain) ? (2...).lazy.map { "\(plain) \($0)" }.first { !names.contains($0) } ?? plain : plain
                names.insert(name)
                indices.append(made.joints.count)
                made.joints.append(bone(JointID(), name))
            }
        }
        return (made, indices)
    }
}
