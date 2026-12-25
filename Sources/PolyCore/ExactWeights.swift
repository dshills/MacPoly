import Foundation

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
            let point = points?[k] ?? k, sum = given.weights.sum()
            for j in 0..<4 {
                guard given.weights[j].isFinite, given.weights[j] >= 0 else { throw refused("Point \(point) has a weight below zero, or one that is not a number.") }
                guard given.weights[j] == 0 || Int(given.jointIndices[j]) < rig.joints.count else { throw refused("Point \(point) names bone \(given.jointIndices[j]), and there are \(rig.joints.count).") }
            }
            guard sum.isFinite, sum > 1e-6 else { throw refused("Point \(point) has no weight at all.") }
            // The largest comes first, and a bone comes once.
            var shares = [(bone: UInt16, share: Float)]()
            for j in 0..<4 where given.weights[j] > 0 {
                if let known = shares.firstIndex(where: { $0.bone == given.jointIndices[j] }) { shares[known].share += given.weights[j] } else { shares.append((given.jointIndices[j], given.weights[j])) }
            }
            shares.sort { $0.share != $1.share ? $0.share > $1.share : $0.bone < $1.bone }
            var joints = SIMD4<UInt16>.zero, values = SIMD4<Float>.zero
            for (j, one) in shares.enumerated() { (joints[j], values[j]) = (one.bone, one.share / sum) }
            let new = VertexSkinInfluence(jointIndices: joints, weights: values), before = all[ids[point]]
            for bone in locked {
                func share(_ v: VertexSkinInfluence?) -> Float { v.map { v in (0..<4).reduce(0) { Int(v.jointIndices[$1]) == bone ? $0 + v.weights[$1] : $0 } } ?? 0 }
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
            return .init(output: ["skeletonID": rig.id.uuidString, "bones": rig.joints.map(\.id.uuidString),
                                  "joints": joints.withUnsafeBytes { Data($0) }.base64EncodedString(), "weights": weights.withUnsafeBytes { Data($0) }.base64EncodedString()])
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
        let shares = bytes.withUnsafeBytes { raw in joints.indices.map { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self))) } }
        let given = try stride(from: 0, to: joints.count, by: 4).map { at in
            // A new entry gives everything to the first bone, so it is emptied first.
            var one = VertexSkinInfluence()
            one.weights = .zero
            for j in 0..<4 where shares[at + j] != 0 {
                guard numbers.indices.contains(Int(joints[at + j])) else { throw AutomationError("\(a.op): 'joints' counts the \(bones.count) entries of 'bones' from 0, and has \(joints[at + j]).") }
                one.jointIndices[j] = numbers[Int(joints[at + j])]
                one.weights[j] = shares[at + j]
            }
            return one
        }
        do {
            let made = try scene.exactWeightsCommand(given, points: points, on: id, rig: rigID)
            return .init(output: ["changed": made.changed], command: made.command)
        } catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }
}
