import Foundation
import PolyGeometry
import simd

/// Fewer triangles, down to a number that a person chooses, with parts that keep their detail.
public struct TriangleBudget: Sendable, Hashable {
    public static let range = 4...5_000_000
    /// What characters for a phone, for a crowd and for a main role often use.
    public static let usual = [300, 800, 3_000]

    public var triangles: Int
    /// Parts that keep more detail, such as a face.
    public var protected: Set<Part>
    /// 0 treats those parts like the rest. 1 leaves them exactly as they are.
    public var protection: Double
    /// A shape that is alike on both sides stays alike.
    public var symmetric: Bool

    public init(triangles: Int, protected: Set<Part> = [], protection: Double = 0.8, symmetric: Bool = true) {
        self.triangles = triangles
        self.protected = protected
        self.protection = protection
        self.symmetric = symmetric
    }

    public enum Part: Sendable, Hashable {
        case group(VertexGroupID)
        /// What a bone moves, with the bones that hang from it: a hand comes with its fingers.
        case bone(JointID)
        /// What the sculpt mask covers.
        case mask
    }

    /// The number cannot be reached. Says which one can.
    public struct Refusal: LocalizedError, Sendable, Equatable {
        public let smallest: Int
        public let message: String
        public var errorDescription: String? { message }
    }

    /// A choice of parts under one name, such as both hands.
    public struct Choice: Sendable, Identifiable, Equatable {
        public let title: String
        public let parts: Set<Part>
        /// Often protected, so it comes first.
        public let isUsual: Bool
        public var id: String { title + parts.map { "\($0)" }.sorted().joined() }
    }

    public struct Result: Sendable {
        public let command: DocumentCommand
        public let mesh: MeshHandle
        public let before, after: Int
        /// Which sides were kept alike, if any.
        public let mirroredAcross: Axis3D?
        /// What gave way, in plain words.
        public let notes: [String]
    }
}

extension MeshHandle {
    /// Triangles that the faces of this mesh make.
    public var triangleCount: Int { max(0, cornerCount - 2 * faceCount) }

    struct Reduction {
        let mesh: MeshHandle?
        let sources: [MeshVertexSource]
        let report: PGReduceReport
        let problem: String?
    }

    /// What a level of detail may lose. The smaller it is on screen, the further its surface may move.
    struct LevelRules {
        let drift: Double, tiny: Double, volume = 0.5, keepsBorders: Bool

        init(screenCoverage: Double, keepsBorders: Bool) {
            // On a screen 1080 pixels high: the surface moves 6 pixels at most, and parts under 2 pixels cannot be seen.
            let pixels = 1080 * max(0.01, min(1, screenCoverage))
            drift = 6 / pixels
            tiny = 2 / pixels
            self.keepsBorders = keepsBorders
        }
    }

    /// A simpler mesh for a level of detail. All maps come along. It has more triangles than asked for when with fewer its parts would fall apart.
    public func detailLevel(ratio: Double, screenCoverage: Double, keepsBorders: Bool = true) throws -> (mesh: MeshHandle, asked: Int, reached: Int) {
        guard ratio.isFinite, ratio > 0, ratio <= 1, screenCoverage.isFinite, (0...1).contains(screenCoverage) else {
            throw PolyCoreError.invalidOperation("Choose a reduction ratio above zero up to one, and screen coverage between zero and one.")
        }
        let before = corners.count - 2 * faceCount, asked = max(4, Int((Double(before) * ratio).rounded()))
        let made = reduce(to: asked, symmetric: false, level: LevelRules(screenCoverage: screenCoverage, keepsBorders: keepsBorders))
        guard let mesh = made.mesh else { throw PolyCoreError.invalidOperation(made.problem ?? "The mesh could not be reduced.") }
        return (mesh, asked, Int(made.report.after))
    }

    /// `bones` has four bones and shares for each vertex, `poses` one matrix for each bone in each pose.
    func reduce(to triangles: Int, symmetric: Bool, keep: [Float]? = nil, bones: (joints: [UInt16], shares: [Float])? = nil,
                poses: [Double] = [], poseCount: Int = 0, boneCount: Int = 0, level: LevelRules? = nil) -> Reduction {
        var report = PGReduceReport(), out = PGToolResult()
        defer { pg_tool_result_free(&out) }
        func run(_ keep: UnsafePointer<Float>?, _ joints: UnsafePointer<UInt16>?, _ shares: UnsafePointer<Float>?, _ poses: UnsafePointer<Double>?) -> PGStatus {
            pg_mesh_reduce(rawRef, PGReduceOptions(triangles: UInt32(clamping: triangles), symmetric: symmetric, keep: keep, bones: joints, shares: shares,
                                                   poses: poses, poseCount: UInt32(poseCount), boneCount: UInt32(boneCount), drift: level?.drift ?? 0,
                                                   volume: level?.volume ?? 0, tiny: level?.tiny ?? 0, settles: level != nil, bordersGive: level?.keepsBorders == false), &report, &out)
        }
        let status = withExtendedLifetime(self) {
            (keep ?? []).withUnsafeBufferPointer { k in (bones?.joints ?? []).withUnsafeBufferPointer { b in
                (bones?.shares ?? []).withUnsafeBufferPointer { s in poses.withUnsafeBufferPointer { p in
                    run(keep == nil ? nil : k.baseAddress, bones == nil ? nil : b.baseAddress, bones == nil ? nil : s.baseAddress, poseCount == 0 ? nil : p.baseAddress)
                } }
            } }
        }
        let problem = status == PG_OK ? nil : extractDiagnostics(out.diagnostics).first?.message ?? "The mesh could not be reduced."
        guard status == PG_OK, let ref = out.mesh else { return Reduction(mesh: nil, sources: [], report: report, problem: problem) }
        out.mesh = nil
        let sources = UnsafeBufferPointer(start: out.sources.items, count: out.sources.count).map { MeshVertexSource(vertexID: $0.vertexID, sourceID: $0.sourceID, weight: $0.weight) }
        return Reduction(mesh: MeshHandle(takingOwnership: ref), sources: sources, report: report, problem: nil)
    }
}

extension DocumentSnapshot {
    /// Why this object cannot get a triangle budget, or nil.
    public func refusesTriangleBudget(_ id: ObjectID) -> String? {
        guard let object = objects[id], case .mesh(let data) = object.kind, let mesh = meshes[data.meshID], mesh.faceCount > 0 else { return "Select a mesh with faces." }
        if effectiveLocked(objectID: id) { return "'\(object.name)' is locked. Unlock it first." }
        if geometrySources[data.meshID] != nil { return "'\(object.name)' is still a curve, text or shape with its own settings. Convert it to a mesh first." }
        if sculpts[data.meshID] != nil { return "'\(object.name)' has sculpted detail levels. Bake them into the mesh first." }
        return nil
    }

    /// What can be protected on this object: its vertex groups, what its bones move, and the sculpt mask.
    public func budgetChoices(for id: ObjectID) -> [TriangleBudget.Choice] {
        guard let data = objects[id]?.kind.meshData, let mesh = meshes[data.meshID] else { return [] }
        var out = data.vertexGroups.map { TriangleBudget.Choice(title: $0.name, parts: [.group($0.id)], isUsual: true) }
        if mesh.vertices.contains(where: { $0.mask > 0 }) { out.append(.init(title: "Sculpt Mask", parts: [.mask], isUsual: true)) }
        guard let binding = data.skinBinding, let rig = skeletons[binding.skeletonID] else { return out }
        // Left and right belong together.
        let named = Dictionary(rig.joints.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var used = Set<JointID>()
        for joint in rig.joints where !used.contains(joint.id) {
            var bones = [joint], title = joint.name
            if let other = SkeletonResource.oppositeSideName(joint.name).flatMap({ named[$0] }), other.id != joint.id, !used.contains(other.id) {
                bones.append(other)
                title += " and " + other.name
            }
            used.formUnion(bones.map(\.id))
            let words = joint.name.lowercased().split { !$0.isLetter }.map(String.init)
            let isUsual = ["head", "hand", "foot", "face"].contains { part in words.contains { $0 == part || ($0.hasSuffix(part) && !$0.hasPrefix("fore")) } }
            out.append(.init(title: title, parts: Set(bones.map { .bone($0.id) }), isUsual: isUsual))
        }
        return out
    }

    /// Parts by the names a person or an agent would use: a vertex group, a bone, `mask`, or a bone without its side for both sides.
    public func budgetParts(named names: [String], on id: ObjectID) throws -> Set<TriangleBudget.Part> {
        guard let object = objects[id], let data = object.kind.meshData else { throw PolyCoreError.objectNotFound(id) }
        let joints = data.skinBinding.flatMap { skeletons[$0.skeletonID]?.joints } ?? []
        var out = Set<TriangleBudget.Part>()
        for name in names {
            let want = name.lowercased()
            if let group = data.vertexGroups.first(where: { $0.name == name || $0.id == VertexGroupID(uuidString: name) }) ?? data.vertexGroups.first(where: { $0.name.lowercased() == want }) {
                out.insert(.group(group.id))
                continue
            }
            if want == "mask" { out.insert(.mask); continue }
            var bones = joints.filter { $0.name.lowercased() == want || $0.id == JointID(uuidString: name) }
            if bones.isEmpty {
                // "hand" or "hands" for Hand.L and Hand.R.
                let plain = want.hasSuffix("s") ? [want, String(want.dropLast())] : [want]
                bones = joints.filter { joint in
                    guard SkeletonResource.oppositeSideName(joint.name) != nil else { return false }
                    let words = joint.name.replacingOccurrences(of: "Left", with: " ").replacingOccurrences(of: "Right", with: " ").lowercased().split { !$0.isLetter }.filter { !["l", "r", "left", "right"].contains($0) }
                    return plain.contains(words.joined(separator: " "))
                }
            }
            guard !bones.isEmpty else {
                let known = data.vertexGroups.map(\.name) + joints.map(\.name).prefix(40) + ["mask"]
                throw PolyCoreError.invalidOperation("'\(object.name)' has no vertex group or bone named '\(name)'. It has \(known.joined(separator: ", ")).")
            }
            out.formUnion(bones.map { .bone($0.id) })
        }
        return out
    }

    /// How firmly each vertex is protected, from 0 to 1.
    private func budgetWeights(_ parts: Set<TriangleBudget.Part>, on object: SceneObject, mesh: MeshHandle) throws -> [Float] {
        var out = [Float](repeating: 0, count: mesh.vertexCount)
        guard let data = object.kind.meshData else { return out }
        var bones = Set<JointID>()
        for part in parts {
            switch part {
            case .mask: for (i, vertex) in mesh.vertices.enumerated() { out[i] = max(out[i], vertex.mask) }
            case .bone(let id): bones.insert(id)
            case .group(let id):
                guard let group = data.vertexGroups.first(where: { $0.id == id }) else { throw PolyCoreError.invalidOperation("A protected vertex group is not on '\(object.name)'.") }
                for (i, weight) in group.weights.dense(on: mesh).enumerated() { out[i] = max(out[i], weight) }
            }
        }
        guard !bones.isEmpty else { return out }
        guard let binding = data.skinBinding, let rig = skeletons[binding.skeletonID], bones.isSubset(of: rig.joints.map(\.id)) else {
            throw PolyCoreError.invalidOperation("A protected bone does not move '\(object.name)'.")
        }
        var grown = 0
        while grown != bones.count {
            grown = bones.count
            for joint in rig.joints { if let parent = joint.parentJointID, bones.contains(parent) { bones.insert(joint.id) } }
        }
        let chosen = rig.joints.map { bones.contains($0.id) }
        for (i, vertex) in mesh.vertices.enumerated() {
            guard let influence = binding.vertexWeights[vertex.id] else { continue }
            var sum: Float = 0
            for k in influence.slots where Int(influence.joint(k)) < chosen.count && chosen[Int(influence.joint(k))] { sum += influence.share(k) }
            out[i] = max(out[i], min(1, sum))
        }
        return out
    }

    /// One undo step that brings the mesh of an object down to a number of triangles. Bone weights, shape keys, groups, maps and materials come along.
    /// `poses` holds moments of the character in use, see `budgetPoses`. Without them every joint is bent a few ways instead.
    public func triangleBudget(_ budget: TriangleBudget, for id: ObjectID, poses known: [Double] = []) throws -> TriangleBudget.Result {
        if let reason = refusesTriangleBudget(id) { throw PolyCoreError.invalidOperation(reason) }
        guard let object = objects[id], let data = object.kind.meshData, let mesh = meshes[data.meshID] else { throw PolyCoreError.objectNotFound(id) }
        guard TriangleBudget.range.contains(budget.triangles) else { throw PolyCoreError.invalidOperation("Ask for \(TriangleBudget.range.lowerBound) to \(TriangleBudget.range.upperBound) triangles.") }
        guard (0...1).contains(budget.protection) else { throw PolyCoreError.invalidOperation("Protection goes from 0 to 1.") }
        let covered = try budget.protected.isEmpty ? [] : budgetWeights(budget.protected, on: object, mesh: mesh)
        let isCovered = covered.contains { $0 > 0 }
        let keep = isCovered && budget.protection > 0 ? covered.map { $0 * Float(budget.protection) } : nil
        let rig = data.skinBinding.flatMap { binding in skeletons[binding.skeletonID].map { (binding, $0) } }
        var bones: (joints: [UInt16], shares: [Float])?, poses = [Double](), boneCount = 0
        if let (binding, skeleton) = rig, !skeleton.joints.isEmpty {
            boneCount = skeleton.joints.count
            var joints = [UInt16](), shares = [Float]()
            for vertex in mesh.vertices {
                let influence = binding.vertexWeights[vertex.id]?.four
                for k in 0..<4 {
                    let bone = influence?.jointIndices[k] ?? 0, known = Int(bone) < boneCount
                    joints.append(known ? bone : 0)
                    shares.append(known ? influence?.weights[k] ?? 0 : 0)
                }
            }
            bones = (joints, shares)
            poses = known.isEmpty || known.count % (16 * boneCount) != 0 ? skeleton.testPoses(for: worldMatrix(objectID: id)) : known
        }
        let made = mesh.reduce(to: budget.triangles, symmetric: budget.symmetric, keep: keep, bones: bones,
                               poses: poses, poseCount: boneCount == 0 ? 0 : poses.count / (16 * boneCount), boneCount: boneCount)
        let before = Int(made.report.before), after = Int(made.report.after)
        guard let result = made.mesh else {
            guard after > budget.triangles else { throw PolyCoreError.invalidOperation(made.problem ?? "The mesh could not be reduced.") }
            var reason = "The smallest '\(object.name)' can get is \(after) triangles."
            if made.report.kept > 0 { reason += " The protected parts alone need \(made.report.kept). Lower the protection, or ask for \(after)." }
            else if made.report.parts > 1 { reason += " It has \(made.report.parts) separate pieces that each need a few. Ask for \(after), or delete pieces." }
            else { reason += " Its open borders hold the rest. Ask for \(after)." }
            throw TriangleBudget.Refusal(smallest: after, message: reason)
        }
        guard after < before else { throw PolyCoreError.invalidOperation("'\(object.name)' already has only \(before) triangles.") }
        var notes = [String]()
        if made.report.crossedSeams { notes.append("Some UV seams, material borders or sharp edges had to give way. Ask for more triangles to keep them.") }
        if made.report.partsLeftOut > 0 { notes.append("\(made.report.partsLeftOut) small separate \(made.report.partsLeftOut == 1 ? "piece" : "pieces") did not fit and \(made.report.partsLeftOut == 1 ? "was" : "were") left out.") }
        if !budget.protected.isEmpty, !isCovered { notes.append("The protected parts cover nothing on this mesh, so nothing was protected.") }
        if data.modifiers.contains(where: \.enabled) { notes.append("Its modifiers still run after this and can add triangles.") }
        let carried = carryingVertexData(data.meshID, from: mesh, to: result, sources: made.sources)
        return TriangleBudget.Result(command: .batch(commands: [.replaceMesh(meshID: data.meshID, newMesh: result, label: "Triangle Budget")] + carried, label: "Triangle Budget"),
                                     mesh: result, before: before, after: after,
                                     mirroredAcross: made.report.symmetryAxis == 0 ? nil : [.x, .y, .z][Int(made.report.symmetryAxis) - 1], notes: notes)
    }
}

extension SkeletonResource {
    /// Every joint bent a good way in a few directions, as matrices from the mesh at rest to the pose. A mesh that stays whole in these bends cleanly in use.
    func testPoses(for mesh: simd_double4x4) -> [Double] {
        let back = mesh.inverse, number = Dictionary(uniqueKeysWithValues: joints.enumerated().map { ($1.id, $0) })
        guard back.isFinite else { return [] }
        let rest = joints.map(\.inverseBindMatrix.inverse)
        var out = [Double]()
        for (axis, degrees) in [(SIMD3(1.0, 0, 0), 70.0), ([1, 0, 0], -70), ([0, 0, 1], 70), ([0, 0, 1], -70)] {
            var bent = [simd_double4x4?](repeating: nil, count: joints.count)
            // Joints can be listed in any order.
            func place(_ i: Int, _ depth: Int) -> simd_double4x4 {
                if let known = bent[i] { return known }
                let turn = simd_double4x4(simd_quatd(angle: degrees * .pi / 180, axis: axis)), at = rest[i].columns.3
                // Bend around the joint along the directions of the scene, so left and right mirror each other.
                var local = turn
                local.columns.3 = at - turn * SIMD4(at.x, at.y, at.z, 0)
                local.columns.3.w = 1
                let above = depth < 256 ? joints[i].parentJointID.flatMap { number[$0] }.map { place($0, depth + 1) } : nil
                let whole = above.map { $0 * local } ?? local
                bent[i] = whole
                return whole
            }
            for i in joints.indices {
                let matrix = back * place(i, 0) * mesh
                let sound = matrix.isFinite ? matrix : matrix_identity_double4x4
                for c in 0..<4 { for r in 0..<4 { out.append(sound[c][r]) } }
            }
        }
        return out
    }
}
