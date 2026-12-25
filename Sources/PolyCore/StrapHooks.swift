import Foundation
import simd

extension StrapMesh {
    /// The leg that moves the cloth or the skin behind a hanging piece, and by which share. The piece turns along with it, so that it stays on top of a skirt in a wide stance.
    func swings(over surface: StrapSurface) -> [(leg: Int, share: Double)?] {
        hooks.map { hook in
            let down = hook.end - hook.place, long = simd_length(down), up = surface.body.up, legs = surface.body.legSides.reduce(into: Set<Int>()) { $0.formUnion($1) }
            // What hangs from a strap around a leg goes with that leg anyway.
            let held = (0..<4).reduce(0.0) { legs.contains(Int(hook.pull.jointIndices[$1])) ? $0 + Double(hook.pull.weights[$1]) : $0 }
            guard long > 1e-9, held < 0.9, let out = (hook.out - up * simd_dot(hook.out, up)).normalized() else { return nil }
            var shares = [Int: Double]()
            for share in [0.5, 0.9] {
                let p = hook.place + down * share
                guard let away = surface.outward(from: p, along: out, within: long * 2) else { continue }
                let behind = surface.pull(near: p + out * away)
                for k in 0..<4 where behind.weights[k] > 0 && legs.contains(Int(behind.jointIndices[k])) { shares[Int(behind.jointIndices[k]), default: 0] += Double(behind.weights[k]) / 2 }
            }
            guard let most = shares.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), most.value > 0.02 else { return nil }
            return (most.key, most.value)
        }
    }

    static func share(of bone: Int, in pull: VertexSkinInfluence) -> Double { (0..<4).reduce(0.0) { Int(pull.jointIndices[$1]) == bone ? $0 + Double(pull.weights[$1]) : $0 } }

    /// Lets every hanging piece follow the bone at its own hook as one stiff thing. Where a leg moves the strap at the hook, the piece goes the same way. `above` gives the bone above each leg.
    mutating func hang(on bones: [Int], with swings: [(leg: Int, share: Double)?], above: [Int: Int]) {
        for ((hook, bone), swing) in zip(zip(hooks, bones), swings) {
            follow(hook.points, bone: bone)
            guard let swing else { continue }
            let share = Self.share(of: swing.leg, in: hook.pull)
            guard share > 0.001 else { continue }
            var pull = DetailedBody.Pull()
            // The bone of a bag goes with the leg itself, so there the hips take the rest.
            let isHeavy = hook.kind == .pouch && share > 0.42, still = above[swing.leg] ?? bone
            pull.add(isHeavy ? .init(bones: [bone, still], shares: [share, 1 - share]) : .init(bones: [bone, swing.leg], shares: [1 - share, share]), 1)
            for i in hook.points { pulls[i] = pull.influence }
        }
    }
}

extension DocumentSnapshot {
    static let hookPrefix = "Hook "

    /// One bone at each hook, under the bone that moves the strap there, so that a clip can let the piece swing.
    /// Bones that the strap already has keep their identity. New ones go to the end, because the weights of other meshes count on the order.
    func hookBones(_ hooks: [StrapMesh.Hook], swings: [(leg: Int, share: Double)?], of strap: SceneObject?, title: String, on wearer: ObjectID, in rig: SkeletonResource) throws -> (rig: SkeletonResource, indices: [Int]) {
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
        /// A bag that sits where the strap goes with a leg for a good part.
        func isHeavy(_ hook: StrapMesh.Hook, _ swing: (leg: Int, share: Double)?) -> Bool { hook.kind == .pouch && swing.map { StrapMesh.share(of: $0.leg, in: hook.pull) > 0.42 } == true }
        var relations = rig.relations
        for (hook, swing) in zip(hooks, swings) {
            let strongest = (0..<4).max { hook.pull.weights[$0] < hook.pull.weights[$1] } ?? 0
            let leg = swing.map { rig.joints[$0.leg] }, above = leg?.parentJointID.flatMap { id in rig.joints.first { $0.id == id } }
            let parent = above ?? rig.joints[Int(hook.pull.jointIndices[strongest])]
            let base = rest[parent.id] ?? matrix_identity_double4x4, place = world.transformPoint(hook.place), end = world.transformPoint(hook.end)
            // The bone points down along its own Y, as all bones do.
            let inside = base.inverse, y = inside.transformDirection(end - place).normalized() ?? [0, -1, 0]
            let turn = y.y < -0.999999 ? simd_quatd(angle: .pi, axis: [1, 0, 0]) : simd_quatd(from: [0, 1, 0], to: y)
            // A piece that turns with a leg has the same axes as that leg at rest, so that the same turn means the same for both.
            let free = Quatd(x: turn.imag.x, y: turn.imag.y, z: turn.imag.z, w: turn.real)
            var local = Transform(translation: inside.transformPoint(place), rotation: above == nil ? free : leg?.restLocalTransform.rotation ?? free, scale: [1, 1, 1])
            var under = parent, own = base * local.matrix
            if let leg, above != nil, isHeavy(hook, swing), let thigh = rest[leg.id] {
                // A bag goes where the leg takes it, and keeps more of the turn of the hips.
                under = leg
                local = Transform(translation: thigh.inverse.transformPoint(place), rotation: leg.restLocalTransform.rotation.inverse, scale: [1, 1, 1])
                own = thigh * local.matrix
            }
            let size = simd_length(own.transformDirection([0, 1, 0]))
            func bone(_ id: JointID, _ name: String) -> JointNode {
                JointNode(id: id, name: name, parentJointID: under.id, restLocalTransform: local, inverseBindMatrix: own.inverse, boneLength: simd_distance(place, end) / max(size, 1e-9))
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
        relations.removeAll { relation in indices.contains { made.joints[$0].id == relation.jointID } }
        for ((i, hook), swing) in zip(zip(indices, hooks), swings) {
            guard let swing, relations.count < BoneRelation.maximumPerRig else { continue }
            if isHeavy(hook, swing), let above = rig.joints[swing.leg].parentJointID {
                // Together with the share of the hips it turns less than half as far as the leg.
                let share = StrapMesh.share(of: swing.leg, in: hook.pull)
                relations.append(BoneRelation(name: "Hang Down", jointID: made.joints[i].id, kind: .copyRotation(source: above, fromRest: false), influence: max(0, 1 - 0.42 / share)))
                continue
            }
            relations.append(BoneRelation(name: "Lie on the Cloth", jointID: made.joints[i].id, kind: .copyRotation(source: rig.joints[swing.leg].id, fromRest: true), influence: hook.kind == .pouch ? 0.42 : min(1, swing.share + 0.45)))
        }
        if relations != rig.relations { try made.setRelations(relations) }
        return (made, indices)
    }
}
