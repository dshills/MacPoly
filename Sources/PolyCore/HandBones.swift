import Foundation
import simd

/// The finger bones of one hand in an armature, found by name, and the measures that a pose or a grip needs. It works for the hands that MacPoly
/// makes and for imported armatures with bones for each finger. A simple hand, where all fingers share a bone, has none.
public struct HandBones: Sendable, Equatable {
    public let hand: JointID, isLeft: Bool
    /// Thumb, index, middle, ring and little finger: up to three joints for each, from the root outward.
    public let digits: [[JointID]]
    /// Bones that turn all fingers at once. A pose leaves them at rest.
    public let shared: [JointID]
    /// The hand in its own space, and how that space lies in the space of the resting armature.
    public let model: HandModel
    public let origin: SIMD3<Double>, axes: simd_double3x3, unit: Double

    public init?(_ rig: SkeletonResource, hand: JointID, isLeft: Bool) {
        let worlds = rig.restWorldMatrices(), parents = Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0.parentJointID) })
        func place(_ id: JointID) -> SIMD3<Double> { worlds[id]?.transformPoint(.zero) ?? .zero }
        func depth(_ id: JointID) -> Int? { var now = id, steps = 0; while now != hand { guard let up = parents[now] ?? nil, steps < 12 else { return nil }; now = up; steps += 1 }; return steps }
        var found = [[(id: JointID, depth: Int, length: Double)]](repeating: [], count: 5), others = [JointID]()
        for bone in rig.joints where bone.id != hand {
            guard let depth = depth(bone.id) else { continue }
            if let finger = BoneWords(bone.name).finger { found[finger].append((bone.id, depth, bone.boneLength)) } else { others.append(bone.id) }
        }
        for i in 0..<5 { found[i].sort { $0.depth < $1.depth } }
        // Some armatures have a bone inside the palm for each finger. The three outer joints and an end bone follow it.
        guard (1...4).allSatisfy({ found[$0].count >= 2 }) else { return nil }
        let chains = found.map { list -> ([JointID], [SIMD3<Double>]) in
            var ids = list.map(\.id), points = ids.map(place)
            if ids.count > 4 { ids.removeFirst(ids.count - 4); points.removeFirst(points.count - 4) }
            if ids.count == 4 { return (Array(ids[0..<3]), points) }
            if let last = list.last, let m = worlds[last.id] {
                let way = points.count > 1 ? points[points.count - 1] - points[points.count - 2] : .zero, along = m.transformPoint([0, 1, 0]) - m.transformPoint(.zero)
                // Where the last bone says how long it is, it ends there. Otherwise it goes on like the one before.
                points.append(points.last! + (last.length > 1e-6 && simd_dot(along, way) > 0 ? along * last.length : way * 0.8))
            }
            return (ids, points)
        }
        let wrist = place(hand), knuckles = (1...4).map { chains[$0].1[0] }
        let ahead = knuckles.reduce(SIMD3<Double>.zero, +) / 4 - wrist, across = knuckles[0] - knuckles[3]
        guard let x = ahead.normalized(), let z = (across - x * simd_dot(across, x)).normalized() else { return nil }
        let y = isLeft ? simd_cross(z, x) : simd_cross(x, z), plain = HandModel()
        let axes = simd_double3x3(columns: (x, y, z)), unit = simd_length(across) / simd_distance(plain.chains[1].points[0], plain.chains[4].points[0])
        guard unit > 1e-9 else { return nil }
        self.hand = hand
        self.isLeft = isLeft
        self.origin = wrist
        self.axes = axes
        self.unit = unit
        digits = chains.map(\.0)
        shared = others
        model = HandModel(chains: (0..<5).map { f in
            var chain = plain.chains[f]
            let points = chains[f].1.map { axes.transpose * ($0 - wrist) / unit }
            for (k, p) in points.enumerated() where k < 4 { chain.points[k] = p }
            // A finger with fewer joints ends early.
            if (2...3).contains(points.count) { for k in points.count..<4 { chain.points[k] = points.last! + simd_normalize(points.last! - points[points.count - 2]) * 0.02 * Double(k) } }
            return chain
        })
    }

    /// How far each finger bone turns from rest, measured from the bone above it, in the space of the resting armature.
    public func turns(_ pose: HandPose) -> [JointID: Quatd] {
        var result = [JointID: Quatd]()
        let local = pose.turns(model), sign = isLeft ? 1.0 : -1
        for (ids, turns) in zip(digits, local) {
            for (id, turn) in zip(ids, turns) {
                guard turn.angle.isFinite, abs(turn.angle) > 1e-9, abs(turn.imag).max() > 0 else { result[id] = .identity; continue }
                // A mirrored hand turns the other way around the mirrored axis.
                result[id] = Quatd(axis: axes * turn.axis * sign, angleRadians: turn.angle)
            }
        }
        return result
    }

    /// The rest pose of the hand with this pose laid on it: a new local transform for every bone of the fingers.
    public func locals(_ pose: HandPose, in rig: SkeletonResource) -> [JointID: Transform] {
        let worlds = rig.restWorldRotations(), turns = turns(pose)
        var result = [JointID: Transform]()
        for bone in rig.joints {
            if shared.contains(bone.id) { result[bone.id] = bone.restLocalTransform }
            guard let turn = turns[bone.id], let own = worlds[bone.id] else { continue }
            let above = bone.parentJointID.flatMap { worlds[$0] } ?? .identity
            var local = bone.restLocalTransform
            local.rotation = (above.inverse * turn * own).normalized() ?? local.rotation
            result[bone.id] = local
        }
        return result
    }

    /// A place in the armature's rest space as the hand sees it.
    public func inward(_ p: SIMD3<Double>) -> SIMD3<Double> { axes.transpose * (p - origin) / unit }
    public func outward(_ p: SIMD3<Double>) -> SIMD3<Double> { origin + axes * p * unit }
}

extension SkeletonResource {
    /// How each bone is turned at rest.
    func restWorldRotations() -> [JointID: Quatd] {
        var result = [JointID: Quatd]()
        let table = Dictionary(uniqueKeysWithValues: joints.map { ($0.id, $0) })
        func turn(_ id: JointID, _ depth: Int) -> Quatd {
            if let done = result[id] { return done }
            guard let bone = table[id], depth < 512 else { return .identity }
            let whole = (bone.parentJointID.map { turn($0, depth + 1) } ?? .identity) * bone.restLocalTransform.rotation
            result[id] = whole.normalized() ?? .identity
            return result[id]!
        }
        for bone in joints { _ = turn(bone.id, 0) }
        return result
    }

    /// A bone in the outer half of the forearm that takes half of the hand's roll. Without it the wrist narrows like a twisted wrapper.
    mutating func addForearmTwist(side: String) throws {
        guard let hand = joints.first(where: { $0.name == "Hand." + side }), let forearm = joints.first(where: { $0.name == "Forearm." + side }) else { throw PolyCoreError.invalidOperation("The skeleton has no hand.") }
        let worlds = restWorldMatrices(), above = worlds[forearm.id] ?? matrix_identity_double4x4, end = worlds[hand.id] ?? matrix_identity_double4x4
        let start = above.transformPoint(.zero), stop = end.transformPoint(.zero), turns = restWorldRotations()
        let turn = ((turns[forearm.id] ?? .identity).inverse * (turns[hand.id] ?? .identity)).normalized() ?? .identity
        let bone = JointNode(name: Self.twistName + "." + side, parentJointID: forearm.id, restLocalTransform: Transform(translation: above.inverse.transformPoint(simd_mix(start, stop, SIMD3(repeating: 0.6))), rotation: turn),
                             boneLength: simd_distance(start, stop) * 0.4)
        joints.append(bone)
        // Half of what the hand turns, and then straight along the arm again by the shortest way, which leaves only the roll.
        let along = (turns[hand.id] ?? .identity).inverse.rotate(simd_normalize(stop - start)), axis: TrackAimAxis = along.y > 0 ? .posY : .negY
        var authoring = rigAuthoring ?? RigAuthoring()
        authoring.relations = (authoring.relations ?? []) + [
            BoneRelation(name: "Share the Hand's Roll", jointID: bone.id, kind: .copyRotation(source: hand.id, fromRest: false), influence: 0.5),
            BoneRelation(name: "Stay Along the Arm", jointID: bone.id, kind: .dampedTrack(target: .joint(hand.id), axis: axis))]
        rigAuthoring = authoring
    }

    static let twistName = "Forearm Twist"

    /// The bones of a full hand. The first two of the thumb keep the names that a detailed body has always had, and the fingers hang from the
    /// bone that turns all of them at once, so a move that knows only that bone still closes the hand.
    mutating func addHand(side: String, _ model: HandModel, wrist: SIMD3<Double>, unit: Double) throws {
        guard let hand = joints.first(where: { $0.name == "Hand." + side }), let all = joints.first(where: { $0.name == "Fingers." + side }) else { throw PolyCoreError.invalidOperation("The skeleton has no Hand.\(side).") }
        let worlds = restWorldMatrices(), mirror = SIMD3<Double>(side == "L" ? 1 : -1, 1, 1)
        for finger in HandModel.Finger.allCases {
            let chain = model[finger], names = finger == .thumb ? ["Thumb", "Thumb Tip", "Thumb 3"] : (1...3).map { "\(finger.bone) \($0)" }
            var above = finger == .thumb ? hand : all, matrix = worlds[above.id] ?? matrix_identity_double4x4
            for k in 0..<3 {
                // +Y runs along the bone and +Z out of its back, so that a finger bends around its own X.
                let y = simd_normalize(chain.way(k) * mirror), back = chain.back * mirror, z = simd_normalize(back - y * simd_dot(back, y)), x = simd_cross(y, z), p = (wrist + chain.points[k] * unit) * mirror
                var world = simd_double4x4(diagonal: [1, 1, 1, 1])
                world.columns = ([x.x, x.y, x.z, 0], [y.x, y.y, y.z, 0], [z.x, z.y, z.z, 0], [p.x, p.y, p.z, 1])
                let local = matrix.inverse * world, turn = simd_double3x3(columns: (local.columns.0.xyz, local.columns.1.xyz, local.columns.2.xyz))
                let bone = JointNode(name: names[k] + "." + side, parentJointID: above.id, restLocalTransform: Transform(translation: local.columns.3.xyz, rotation: Quatd.fromRotationMatrix(turn).normalized() ?? .identity), boneLength: chain.length(k) * unit)
                joints.append(bone)
                above = bone
                matrix = world
            }
        }
    }
}

private extension SIMD4<Double> { var xyz: SIMD3<Double> { [x, y, z] } }

public extension HandBones {
    /// The same hand with fingers as thick as the meshes on them, gloves included.
    func measured(_ rig: SkeletonResource, in scene: DocumentSnapshot) -> HandBones {
        let index = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($0.element.id, $0.offset) })
        var place = [Int: (finger: Int, joint: Int)]()
        for (f, ids) in digits.enumerated() { for (k, id) in ids.enumerated() { if let i = index[id] { place[i] = (f, k) } } }
        var chains = model.chains, widest = [Int: Double]()
        for object in scene.objects.values where object.hair == nil {
            guard let data = object.kind.meshData, let skin = data.skinBinding, skin.skeletonID == rig.id, let mesh = scene.meshes[data.meshID] else { continue }
            let world = scene.matrix(of: object.id, asSeenBy: rig)
            var found = [Int: [Double]]()
            for vertex in mesh.vertices {
                guard let pull = skin.vertexWeights[vertex.id] else { continue }
                let strongest = (0..<4).max { pull.weights[$0] < pull.weights[$1] } ?? 0
                guard let (f, k) = place[Int(pull.jointIndices[strongest])] else { continue }
                let p = inward(world.transformPoint(SIMD3(pgVec3d: vertex.position))), a = model.chains[f].points[k], b = model.chains[f].points[k + 1]
                let t = simd_dot(p - a, b - a) / max(simd_length_squared(b - a), 1e-12)
                // Near the root the hand's own flesh is in the way, and past the tip there is no side to measure.
                guard t > (k == 0 ? 0.55 : -0.2), t < 1.0 else { continue }
                found[f * 4 + k + (t > 0.5 ? 1 : 0), default: []].append(simd_distance(p, a + (b - a) * t))
            }
            for (key, list) in found where list.count > 5 { widest[key] = max(widest[key] ?? 0, list.sorted()[list.count / 2]) }
        }
        for (key, radius) in widest where radius < 1 { chains[key / 4].radii[key % 4] = radius }
        return HandBones(copying: self, model: HandModel(chains: chains, look: model.look))
    }

    private init(copying other: HandBones, model: HandModel) {
        hand = other.hand; isLeft = other.isLeft; digits = other.digits; shared = other.shared
        origin = other.origin; axes = other.axes; unit = other.unit
        self.model = model
    }
}
