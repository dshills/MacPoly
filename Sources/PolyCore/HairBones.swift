import Foundation
import simd

public extension HairStyle {
    /// How drawn hair swings, or nil when it stays with the head and chest.
    var moving: HairSwing? { layers == nil ? nil : [swing ?? HairSwing()].first { $0.swing > 0 } }
}

extension DocumentSnapshot {
    /// Gives the armature the bones of this hair and takes away those that only the hair before it had, with their keys.
    /// Bones of the same name stay the same ones. A second piece of drawn hair on a figure follows the head instead, because its bones would have the names of the first.
    func layingHairBones(for style: HairStyle, instead old: HairStyle?, hair: ObjectID, on rig: SkeletonResource, place: simd_double4x4, lying skull: HairHead? = nil) throws -> (scene: DocumentSnapshot, chains: [HairSwing.Chain], new: NewHairBones) {
        let body = try HumanBones.found(in: rig)
        func names(_ style: HairStyle) -> Set<String> { Set(HairSwing.chains(for: style.layers ?? [], place: place, head: body.head, in: rig).flatMap { $0.bones.map(\.name) }) }
        /// The bones that a piece of hair has now, which are those of its layers that its skin follows.
        func bones(of id: ObjectID, _ style: HairStyle?) -> Set<JointID> {
            guard let style, style.moving != nil, let binding = objects[id]?.kind.meshData?.skinBinding, binding.skeletonID == rig.id else { return [] }
            let used = binding.vertexWeights.values.reduce(into: Set<Int>()) { all, pull in for k in 0..<4 where pull.weights[k] > 0 { all.insert(Int(pull.jointIndices[k])) } }
            let mine = names(style)
            return used.contains { rig.joints.indices.contains($0) && mine.contains(rig.joints[$0].name) } ? Set(rig.joints.filter { mine.contains($0.name) }.map(\.id)) : []
        }
        let isTaken = objects.values.contains { $0.id != hair && !bones(of: $0.id, $0.hair).isEmpty }
        // Bones that someone took away for a game stay away. Braids and locks that are new get theirs.
        let mine = bones(of: hair, old)
        let missing = old?.moving == nil || isTaken ? [:] : HairSwing.KeptBones.places(in: HairSwing.chains(for: old?.layers ?? [], place: place, head: body.head, in: rig), of: rig)
        let lighter = mine.isEmpty ? [:] : missing
        let chains = style.moving == nil || isTaken ? [] : HairSwing.chains(for: style.layers ?? [], place: place, head: body.head, in: rig, lying: skull, lighter: lighter)
        let fresh = chains.flatMap(\.bones), gone = mine.subtracting(fresh.map(\.id))
        let come = fresh.count { bone in !rig.joints.contains { $0.id == bone.id } } - gone.count
        return (try laying(fresh, insteadOf: gone, under: body.head, for: hair, on: rig), chains, NewHairBones(count: old?.moving == nil ? 0 : max(0, come), wasLighter: !missing.isEmpty))
    }

    /// Gives an armature new bones that hang from `parent`, and takes others away with their keys. The skin of `owner` is made anew by the caller.
    func laying(_ fresh: [JointNode], insteadOf gone: Set<JointID>, under parent: JointID, for owner: ObjectID, on rig: SkeletonResource) throws -> DocumentSnapshot {
        guard !gone.isEmpty || fresh.contains(where: { bone in !rig.joints.contains(bone) }) else { return self }
        var next = self, new = rig
        let worlds = rig.restWorldMatrices(), top = worlds[parent] ?? matrix_identity_double4x4
        // Bones that stay keep their numbers, so that nothing else that follows the armature has to change.
        let laid = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), known = Set(rig.joints.map(\.id))
        new.joints = rig.joints.filter { !gone.contains($0.id) }.map { laid[$0.id] ?? $0 } + fresh.filter { !known.contains($0.id) }
        for i in new.joints.indices where new.joints[i].parentJointID.map(gone.contains) == true {
            // A bone that someone hung on them goes over to the parent, and stays where it is.
            new.joints[i].parentJointID = parent
            new.joints[i].restLocalTransform = Self.parts(top.inverse * (worlds[new.joints[i].id] ?? top))
        }
        new.forget(gone, moved: Set(rig.joints.filter { $0.parentJointID.map(gone.contains) == true }.map(\.id)))
        try new.validateRig()
        next.skeletons[rig.id] = new
        guard !gone.isEmpty else { return next }

        for id in next.clips.keys { next.clips[id]?.tracks.removeAll { $0.target.moves(gone, of: rig.id) } }
        let number = Dictionary(uniqueKeysWithValues: new.joints.enumerated().map { ($1.id, UInt16($0)) }), above = number[parent] ?? 0
        let numbers = rig.joints.map { number[$0.id] ?? above }, isShifted = numbers.enumerated().contains { Int($1) != $0 }
        for id in objectOrder {
            guard var object = next.objects[id] else { continue }
            if isShifted, id != owner, case .mesh(var data) = object.kind, var binding = data.skinBinding, binding.skeletonID == rig.id {
                for (vertex, pull) in binding.vertexWeights {
                    var pull = pull
                    for k in 0..<4 where Int(pull.jointIndices[k]) < numbers.count { pull.jointIndices[k] = numbers[Int(pull.jointIndices[k])] }
                    binding.vertexWeights[vertex] = pull
                }
                data.skinBinding = binding
                object.kind = .mesh(data)
            }
            for i in object.constraints.indices {
                guard case .attachToBone(var link) = object.constraints[i].kind, link.bone.skeletonID == rig.id, gone.contains(link.bone.jointID), let was = worlds[link.bone.jointID] else { continue }
                link.offset = try ChildOfInverse(affine: top.inverse * was * link.offset.matrix)
                link.bone.jointID = parent
                object.constraints[i].kind = .attachToBone(link)
            }
            if object != next.objects[id] { next.objects[id] = object }
        }
        return next
    }

    private static func parts(_ m: simd_double4x4) -> Transform {
        let axes = [m.columns.0, m.columns.1, m.columns.2].map { SIMD3($0.x, $0.y, $0.z) }, size = axes.map(simd_length)
        return Transform(translation: SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z), rotation: .fromRotationMatrix(simd_double3x3(axes[0] / size[0], axes[1] / size[1], axes[2] / size[2])), scale: SIMD3(size[0], size[1], size[2]))
    }
}

private extension TrackTarget {
    func moves(_ bones: Set<JointID>, of rig: SkeletonID) -> Bool {
        switch self {
        case .jointTranslation(let id, let bone), .jointRotation(let id, let bone), .jointScale(let id, let bone): id == rig && bones.contains(bone)
        default: false
        }
    }
}

private extension SkeletonResource {
    /// Drops everything that names one of these bones.
    mutating func forget(_ gone: Set<JointID>, moved: Set<JointID>) {
        guard !gone.isEmpty else { return }
        for id in gone { poseOverrides[id] = nil }
        ikConstraints.removeAll { gone.contains($0.endEffectorJointID) }
        guard var own = rigAuthoring else { return }
        for i in own.collections.indices { own.collections[i].joints.removeAll(where: gone.contains) }
        for i in own.poses.indices {
            own.poses[i].joints.removeAll { gone.contains($0.jointID) }
            own.poses[i].goals?.removeAll { gone.contains($0.jointID) }
        }
        own.lockedJoints.removeAll(where: gone.contains)
        own.connectedJoints?.removeAll { gone.contains($0) || moved.contains($0) }
        if own.connectedJoints?.isEmpty == true { own.connectedJoints = nil }
        own.constraints.removeAll { gone.contains($0.jointID) }
        own.relations?.removeAll { relation in gone.contains(relation.jointID) || relation.kind.source.map(gone.contains) == true }
        if own.relations?.isEmpty == true { own.relations = nil }
        own.correctives.removeAll { gone.contains($0.jointID) }
        rigAuthoring = own
    }
}

private extension BoneRelation.Kind {
    /// The bone that it reads from.
    var source: JointID? {
        switch self {
        case .copyRotation(let bone, _), .dampedTrack(.joint(let bone), _), .stretchTo(.joint(let bone), _): bone
        default: nil
        }
    }
}
