import Foundation
import PolyCore

public extension DocumentSnapshot {
    /// Gives points of a mesh exactly these weights, by their place in the mesh. Shares are brought to a sum of one.
    /// Without `points` there is one entry for each point. A mesh that does not follow this armature yet needs all of them.
    func exactWeightsCommand(_ weights: [VertexSkinInfluence], points: [Int]? = nil, on id: ObjectID, rig rigID: SkeletonID) throws -> (command: DocumentCommand, changed: Int) {
        func refused(_ message: String) -> PolyCoreError { .invalidOperation(message) }
        guard let object = objects[id], let data = object.kind.meshData, let mesh = meshes[data.meshID] else { throw refused("Choose a mesh to set weights on.") }
        guard let rig = skeletons[rigID] else { throw refused("Choose an armature for the weights.") }
        let ids = mesh.vertices.map(\.id), old = data.skinBinding?.skeletonID == rigID ? data.skinBinding : nil
        if let points {
            guard points.count == weights.count else { throw refused("There are \(points.count) points and weights for \(weights.count).") }
            if let wrong = points.first(where: { !ids.indices.contains($0) }) { throw refused("The mesh has no point \(wrong). It has \(ids.count), counted from 0.") }
            guard Set(points).count == points.count else { throw refused("Name each point once.") }
        } else if weights.count != ids.count { throw refused("The mesh has \(ids.count) points, and there are weights for \(weights.count).") }
        guard !weights.isEmpty else { throw refused("Give weights for at least one point.") }
        guard old != nil || weights.count == ids.count else {
            throw refused("“\(object.name)” does not follow this armature yet. Give weights for all \(ids.count) points, or bind it first.")
        }
        let locked = Set((rig.rigAuthoring?.lockedJoints ?? []).compactMap { id in rig.joints.firstIndex { $0.id == id } })
        var all = old?.vertexWeights ?? [:], changed = 0
        all.reserveCapacity(ids.count)
        for (k, given) in weights.enumerated() {
            let point = points?[k] ?? k, sum = given.weights.sum() + given.moreWeights.sum()
            for j in given.slots {
                guard given.share(j).isFinite, given.share(j) >= 0 else { throw refused("Point \(point) has a weight below zero, or one that is not a number.") }
                guard given.share(j) == 0 || Int(given.joint(j)) < rig.joints.count else { throw refused("Point \(point) names bone \(given.joint(j)), and there are \(rig.joints.count).") }
            }
            guard sum.isFinite, sum > 1e-6 else { throw refused("Point \(point) has no weight at all.") }
            // The largest comes first, and a bone comes once.
            var shares = [(bone: UInt16, share: Float)]()
            for one in given.shares {
                if let known = shares.firstIndex(where: { $0.bone == one.bone }) { shares[known].share += one.share } else { shares.append(one) }
            }
            shares.sort { $0.share != $1.share ? $0.share > $1.share : $0.bone < $1.bone }
            var joints = SIMD4<UInt16>.zero, values = SIMD4<Float>.zero
            for (j, one) in shares.prefix(4).enumerated() { (joints[j], values[j]) = (one.bone, one.share / sum) }
            let before = all[ids[point]]
            // What was read goes back exactly as it was.
            let new = given.usesMore && before == given ? given : shares.count > 4 ? VertexSkinInfluence(shares: shares, limit: VertexSkinInfluence.most)! : VertexSkinInfluence(jointIndices: joints, weights: values)
            for bone in locked {
                func share(_ v: VertexSkinInfluence?) -> Float { v?.total(of: UInt16(bone)) ?? 0 }
                if old != nil, abs(share(before) - share(new)) > 1e-4 { throw refused("The weights of “\(rig.joints[bone].name)” are locked. Free the bone first, or leave its share as it is.") }
            }
            if before != new { all[ids[point]] = new; changed += 1 }
        }
        let binding = MeshSkinBinding(skeletonID: rigID, vertexWeights: all, useDualQuaternion: data.skinBinding?.useDualQuaternion ?? false)
        return (.batch(commands: [.bindMeshToSkeleton(objectID: id, binding: binding)], label: "Set Weights"), changed)
    }
}

/// The script commands for exact weights.
enum AutomationWeights {
    static func perform(_ a: AutomationRegistry.Action, scene: DocumentSnapshot) throws -> AutomationAuthoring.Outcome {
        guard let id = a.id, let data = scene.objects[id]?.kind.meshData, let mesh = scene.meshes[data.meshID] else { throw AutomationError("\(a.op): 'id' must name a mesh.") }
        if a.op == "rig.getWeights" {
            guard let binding = data.skinBinding, let rig = scene.skeletons[binding.skeletonID] else { throw AutomationError("\(a.op): this mesh follows no armature.") }
            guard mesh.vertexCount <= AutomationRegistry.maxVertices else { throw AutomationError("\(a.op): one request reads at most \(AutomationRegistry.maxVertices) points.", code: .limit) }
            var joints = [UInt32](), weights = [UInt32]()
            joints.reserveCapacity(mesh.vertexCount * 4)
            weights.reserveCapacity(mesh.vertexCount * 4)
            for vertex in mesh.vertices {
                let one = binding.vertexWeights[vertex.id]
                for j in 0..<4 {
                    joints.append(UInt32(one?.jointIndices[j] ?? 0).littleEndian)
                    weights.append((one?.weights[j] ?? 0).bitPattern.littleEndian)
                }
            }
            func text(_ values: [UInt32]) -> String { values.withUnsafeBytes { Data($0) }.base64EncodedString() }
            var output: [String: Any] = ["skeletonID": rig.id.uuidString, "bones": rig.joints.map(\.id.uuidString), "joints": text(joints), "weights": text(weights)]
            if binding.usesMoreBones {
                let all = mesh.vertices.map { binding.vertexWeights[$0.id] }
                output["moreJoints"] = text(all.flatMap { one in (0..<4).map { UInt32(one?.moreJoints[$0] ?? 0).littleEndian } })
                output["moreWeights"] = text(all.flatMap { one in (0..<4).map { (one?.moreWeights[$0] ?? 0).bitPattern.littleEndian } })
            }
            return .init(output: output)
        }
        guard let rigID = a.skeletonID, let rig = scene.skeletons[rigID] else { throw AutomationError("\(a.op): 'skeletonID' must name an existing armature.") }
        guard let bones = a.bones, !bones.isEmpty, Set(bones).count == bones.count else { throw AutomationError("\(a.op): 'bones' must list each bone once.") }
        let numbers = try bones.map { bone in
            guard let i = rig.joints.firstIndex(where: { $0.id == bone }), let number = UInt16(exactly: i) else { throw AutomationError("\(a.op): 'bones' must name bones of this armature. rig.get lists them.") }
            return number
        }
        let joints = try AutomationRegistry.integers(a.joints, maximum: AutomationRegistry.maxVertices * 4)
        let points = try a.indices.map { try AutomationRegistry.integers($0, maximum: AutomationRegistry.maxVertices).map { Int($0) } }
        guard joints.count % 4 == 0, let bytes = a.weights, bytes.count == joints.count * 4 else { throw AutomationError("\(a.op): 'joints' and 'weights' need four numbers for each point.") }
        func floats(_ bytes: Data) -> [Float] { bytes.withUnsafeBytes { raw in (0..<bytes.count / 4).map { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self))) } } }
        let shares = floats(bytes)
        guard (a.moreJoints == nil) == (a.moreWeights == nil) else { throw AutomationError("\(a.op): 'moreJoints' and 'moreWeights' go together.") }
        let moreJoints = try a.moreJoints.map { try AutomationRegistry.integers($0, maximum: AutomationRegistry.maxVertices * 4) }, moreShares = a.moreWeights.map(floats)
        if let moreJoints, let count = a.moreWeights?.count, moreJoints.count != joints.count || count != bytes.count {
            throw AutomationError("\(a.op): 'moreJoints' and 'moreWeights' need four numbers for each point, as 'joints' and 'weights' have.")
        }
        let given = try stride(from: 0, to: joints.count, by: 4).map { at in
            var bone = SIMD8<UInt16>.zero, share = SIMD8<Float>.zero
            func fill(_ slot: Int, _ joint: UInt32, _ value: Float, _ field: String) throws {
                guard value != 0 else { return }
                guard numbers.indices.contains(Int(joint)) else { throw AutomationError("\(a.op): '\(field)' counts the \(bones.count) entries of 'bones' from 0, and has \(joint).") }
                (bone[slot], share[slot]) = (numbers[Int(joint)], value)
            }
            for j in 0..<4 {
                try fill(j, joints[at + j], shares[at + j], "joints")
                if let moreJoints, let moreShares { try fill(j + 4, moreJoints[at + j], moreShares[at + j], "moreJoints") }
            }
            return VertexSkinInfluence(exactly: bone, weights: share)
        }
        do {
            let made = try scene.exactWeightsCommand(given, points: points, on: id, rig: rigID)
            return .init(output: ["changed": made.changed], command: made.command)
        } catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }
}
