import Foundation
import simd

/// Which bones a game version of a figure does without.
public struct BoneReduction: Sendable, Hashable {
    /// At most so many of these bones stay. MacPoly chooses the ones that show the least.
    public struct Limit: Sendable, Hashable {
        public var bones: Set<JointID>
        public var atMost: Int
        public init(_ bones: Set<JointID>, atMost: Int) {
            self.bones = bones
            self.atMost = atMost
        }
    }

    /// These bones go, whatever it looks like.
    public var remove: Set<JointID>
    public var limits: [Limit]

    public init(remove: Set<JointID> = [], limits: [Limit] = []) {
        self.remove = remove
        self.limits = limits
    }
}

/// Bones that belong together by their names, such as all those of a skirt.
public struct BoneFamily: Sendable, Identifiable, Hashable {
    public var id: String { name }
    public let name: String
    public let bones: [JointID]
}

/// An armature with fewer bones, with everything that follows it. Made by `BoneReducer`.
public struct BoneRemoval: Sendable {
    let before: SkeletonResource
    let after: SkeletonResource
    let bindings: [ObjectID: MeshSkinBinding]
    let clips: [AnimationClip]
    let sourceClips: [ClipID: AnimationClip]

    public init(before: SkeletonResource, after: SkeletonResource, bindings: [ObjectID: MeshSkinBinding], clips: [AnimationClip], in scene: DocumentSnapshot) {
        self.before = before
        self.after = after
        self.bindings = bindings
        self.clips = clips
        sourceClips = scene.clips.filter { id, _ in clips.contains { $0.id == id } }
    }

    /// Takes the place of the armature, the weights and the keys at once: any one of them alone would not fit the others.
    func apply(to scene: inout DocumentSnapshot) throws {
        let left = Set(after.joints.map(\.id)), gone = Set(before.joints.map(\.id)).subtracting(left)
        guard scene.skeletons[before.id] == before, clips.allSatisfy({ scene.clips[$0.id] == sourceClips[$0.id] }) else {
            throw PolyCoreError.invalidOperation("The armature or its clips changed meanwhile. Try again.")
        }
        try after.validateRig()
        let bound = scene.objects.values.filter { $0.kind.meshData?.skinBinding?.skeletonID == before.id }
        guard Set(bound.map(\.id)) == Set(bindings.keys) else { throw PolyCoreError.invalidOperation("Another mesh follows “\(before.name)” now. Try again.") }
        if let reason = scene.bonesInUse(by: before).first(where: { gone.contains($0.key) }) { throw PolyCoreError.invalidOperation(reason.value) }
        for clip in clips { if let reason = scene.keyEditRefusal(clipID: clip.id) { throw PolyCoreError.invalidOperation(reason) } }
        for (id, binding) in bindings {
            guard binding.skeletonID == after.id, binding.vertexWeights.values.allSatisfy({ one in (0..<4).allSatisfy { Int(one.jointIndices[$0]) < after.joints.count } }) else {
                throw PolyCoreError.invalidOperation("The weights do not fit the bones that stay.")
            }
            guard var object = scene.objects[id], case .mesh(var data) = object.kind else { throw PolyCoreError.objectNotFound(id) }
            data.skinBinding = binding
            object.kind = .mesh(data)
            scene.objects[id] = object
        }
        scene.skeletons[after.id] = after
        for clip in clips { scene.clips[clip.id] = clip }
    }

    var objectIDs: [ObjectID] { bindings.keys.sorted() }
}

public extension DocumentSnapshot {
    /// Bones that something in the project needs, each with the reason in words for a person.
    func bonesInUse(by rig: SkeletonResource) -> [JointID: String] {
        var result = [JointID: String]()
        let table = Dictionary(rig.joints.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func name(_ id: JointID) -> String { table[id]?.name ?? "a bone" }
        func keep(_ id: JointID, _ reason: String) { if table[id] != nil, result[id] == nil { result[id] = "“\(name(id))” has to stay: " + reason } }
        /// What is measured against the bone above needs that one as well.
        func keepWithParent(_ id: JointID, _ reason: String) {
            keep(id, reason)
            if let parent = table[id]?.parentJointID { keep(parent, "“\(name(id))” is measured against it, and " + reason) }
        }
        for object in objects.values.sorted(by: { $0.id < $1.id }) {
            for constraint in object.constraints {
                for bone in constraint.links where bone.skeletonID == rig.id {
                    if constraint.kind.attachment != nil { keep(bone.jointID, "“\(object.name)” is attached to it. Attach that to another bone first."); continue }
                    // This rule reads how the bone moves against the one above it.
                    if case .move = constraint.kind.rule { keepWithParent(bone.jointID, "“\(object.name)” moves in step with it.") } else { keep(bone.jointID, "“\(object.name)” follows it.") }
                }
            }
        }
        for goal in rig.ikConstraints {
            // The chain has one joint more than bones.
            for bone in rig.chain(endingAt: goal.endEffectorJointID, length: goal.chainLength + 1) { keepWithParent(bone.id, "the goal “\(goal.name)” moves it.") }
        }
        for item in rig.relations {
            var bones = [item.jointID]
            if case .splineIK(_, let length, _, _) = item.kind { bones = rig.chain(endingAt: item.jointID, length: length).map(\.id) }
            for bone in bones { keepWithParent(bone, "the bone constraint “\(item.name)” works on it.") }
            if let source = item.kind.sourceJoint { keepWithParent(source, "the bone constraint “\(item.name)” on “\(name(item.jointID))” follows it.") }
        }
        for item in rig.rigAuthoring?.constraints ?? [] { keepWithParent(item.jointID, "a fixed constraint holds it.") }
        for item in rig.rigAuthoring?.correctives ?? [] { keepWithParent(item.jointID, "a corrective shape is driven by its turn.") }
        for id in rig.rigAuthoring?.lockedJoints ?? [] { keep(id, "its weights are locked. Unlock them first.") }
        if let more = propertyAnimation {
            let paths = more.curves.map(\.target) + more.drivers.flatMap { [$0.target] + Array($0.variables.values) }
            for path in paths where path.owner == rig.id.rawValue { if let bone = path.element { keepWithParent(JointID(rawValue: bone), "a driver or a curve of its own uses it.") } }
        }
        if let body = try? HumanBones(rig) {
            for id in [body.left.hand, body.right.hand] { keep(id, "weapon grips are measured at it.") }
            for id in [body.hips, body.chest, body.head] + [body.left, body.right].flatMap({ [$0.thigh, $0.shin, $0.foot, $0.upperArm, $0.forearm] }) {
                keep(id, "ready moves and weapon grips find the body by it.")
            }
        }
        return result
    }
}

public extension SkeletonResource {
    /// Parts of the body that a limit leaves alone, although nothing breaks without them.
    var bodyBones: Set<JointID> {
        guard let body = try? HumanBones(self) else { return [] }
        var bones: [JointID?] = [body.hips, body.chest, body.head, body.spine, body.neck]
        for side in [body.left, body.right] { bones += [side.thigh, side.shin, side.foot, side.upperArm, side.forearm, side.hand, side.toes, side.shoulder] }
        return Set(bones.compactMap { $0 })
    }

    /// These bones and all below them.
    func bonesBelow(_ tops: Set<JointID>) -> Set<JointID> {
        var result = tops
        for i in (try? jointOrder()) ?? [] { if let parent = joints[i].parentJointID, result.contains(parent) { result.insert(joints[i].id) } }
        return result
    }

    /// Bones that share a name but for their numbers and their side, in the order of the armature.
    var boneFamilies: [BoneFamily] {
        var names = [String](), bones = [String: [JointID]]()
        for joint in joints {
            var word = Substring(joint.name)
            let endings = CharacterSet.decimalDigits.union(CharacterSet(charactersIn: " ._-"))
            func trim() { while let last = word.unicodeScalars.last, endings.contains(last) { word = word.dropLast() } }
            trim()
            for side in [" L", " R", ".L", ".R", "_L", "_R", "_l", "_r", ".l", ".r"] where word.hasSuffix(side) && word.count > 2 { word = word.dropLast(2); break }
            trim()
            let name = word.isEmpty ? joint.name : String(word)
            if bones[name] == nil { names.append(name) }
            bones[name, default: []].append(joint.id)
        }
        return names.map { BoneFamily(name: $0, bones: bones[$0] ?? []) }
    }

    /// For each bone whose parent goes: the bones that go between it and the one that becomes its parent, from the top down.
    func bonesBridged(without gone: Set<JointID>) -> [JointID: [JointID]] {
        let table = Dictionary(joints.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result = [JointID: [JointID]]()
        for joint in joints where !gone.contains(joint.id) {
            var between = [JointID](), cursor = joint.parentJointID
            while let id = cursor, gone.contains(id) { between.append(id); cursor = table[id]?.parentJointID }
            if !between.isEmpty { result[joint.id] = between.reversed() }
        }
        return result
    }

    /// The armature without these bones. The others rest where they were, and saved poses still look the same.
    /// Weights and clips refer to the old bones until they are changed too.
    func removingBones(_ gone: Set<JointID>) throws -> SkeletonResource {
        try validateRig()
        let table = Dictionary(joints.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }), bridged = bonesBridged(without: gone)
        guard gone.isSubset(of: Set(table.keys)) else { throw PolyCoreError.invalidOperation("Choose bones of “\(name)”.") }
        guard gone.count < joints.count else { throw PolyCoreError.invalidOperation("At least one bone has to stay.") }
        func joined(_ id: JointID, _ local: (JointNode) -> Transform) throws -> Transform {
            let chain = ((bridged[id] ?? []) + [id]).compactMap { table[$0] }
            do { return try Transform.decompose(matrix: chain.reduce(matrix_identity_double4x4) { $0 * local($1).matrix }) } catch {
                throw PolyCoreError.invalidOperation("“\(table[id]?.name ?? "")” cannot do without the bones above it, because they are stretched in one direction. Even out their size first.")
            }
        }
        var next = self
        next.joints.removeAll { gone.contains($0.id) }
        for i in next.joints.indices {
            let id = next.joints[i].id
            guard let between = bridged[id] else { continue }
            next.joints[i].parentJointID = between.first.flatMap { table[$0]?.parentJointID }
            next.joints[i].restLocalTransform = try joined(id) { $0.restLocalTransform }
            if (between + [id]).contains(where: { poseOverrides[$0] != nil }) { next.poseOverrides[id] = try joined(id) { poseOverrides[$0.id] ?? $0.restLocalTransform } }
        }
        for id in gone { next.poseOverrides[id] = nil }
        if var rig = next.rigAuthoring {
            for i in rig.collections.indices { rig.collections[i].joints.removeAll(where: gone.contains) }
            // A head that hung on a tail that is gone now stands on its own.
            rig.connectedJoints?.removeAll { gone.contains($0) || bridged[$0] != nil }
            if rig.connectedJoints?.isEmpty == true { rig.connectedJoints = nil }
            let now = Dictionary(next.joints.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in rig.poses.indices {
                let saved = Dictionary(rig.poses[i].joints.map { ($0.jointID, $0) }, uniquingKeysWith: { first, _ in first })
                rig.poses[i].joints.removeAll { gone.contains($0.jointID) || bridged[$0.jointID] != nil }
                for joint in joints {
                    guard let between = bridged[joint.id], let new = now[joint.id], (between + [joint.id]).contains(where: { saved[$0] != nil }) else { continue }
                    rig.poses[i].joints.append(RigJointPose(try joined(joint.id) { saved[$0.id]?.applied(to: $0) ?? $0.restLocalTransform }, relativeTo: new))
                }
            }
            next.rigAuthoring = rig
        }
        try next.validateRig()
        return next
    }
}
