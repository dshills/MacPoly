import CryptoKit
import Foundation
import simd

/// Drawn hair on a figure that has bones to swing with.
public struct HangingHair: Sendable {
    public let hair: ObjectID, wearer: ObjectID
    public let swing: HairSwing
    /// The bones as the armature has them now.
    public let chains: [HairSwing.Chain]
    public let head: JointID
    public let obstacles: [HairSwing.Obstacle]
    /// For skirts: the legs that they give way to.
    public var legs: [HairSwing.Leg] = []
    public var bones: Set<JointID> { Set(chains.flatMap { $0.bones.map(\.id) }) }
}

public extension DocumentSnapshot {
    /// The hair that swings on this armature, or nil. Only one piece of hair on a figure has bones.
    func hangingHair(on id: SkeletonID) throws -> HangingHair? {
        guard let rig = skeletons[id], let wearer = wearer(following: id), let figure = objects[wearer]?.kind.meshData, meshes[figure.meshID] != nil else { return nil }
        for hair in hair(on: wearer) {
            guard let style = objects[hair]?.hair, let swing = style.moving, let layers = style.layers, let binding = objects[hair]?.kind.meshData?.skinBinding else { continue }
            let body = try HumanBones.found(in: rig), world = matrix(of: wearer, asSeenBy: rig), place = world * (try hairHead(of: wearer)).place
            let known = Dictionary(rig.joints.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), worlds = rig.restWorldMatrices()
            let chains = HairSwing.chains(for: layers, place: place, head: body.head, in: rig).compactMap { chain -> HairSwing.Chain? in
                var chain = chain
                // Some bones can be gone: hair from before its ends had bones has none there, and a game version does without others.
                let line = chain.line, stays = (0..<line).filter { known[chain.bones[$0].id] != nil }, ends = chain.fans.indices.filter { known[chain.bones[line + $0].id] != nil }
                let bones = stays.compactMap { known[chain.bones[$0].id] }
                guard let last = bones.last, let end = worlds[last.id] else { return nil }
                let isLighter = stays.count < line || ends.count < chain.fans.count
                chain.marks = stays.map { chain.marks[$0] } + [chain.marks[line]]
                chain.bones = bones + ends.compactMap { known[chain.bones[line + $0].id] }
                chain.fans = ends.map { chain.fans[$0] }
                if isLighter { chain.loose = ends }
                chain.points = bones.compactMap { worlds[$0.id]?.transformPoint(.zero) } + [end.transformPoint([0, last.boneLength, 0])]
                if stays.count < line {
                    let aims = bones.indices.map { i in simd_normalize((worlds[bones[i].id] ?? end).inverse.transformDirection(chain.points[i + 1] - chain.points[i])) }
                    if aims.contains(where: { $0.y < 0.999_999 }) { chain.aims = aims }
                }
                return chain
            }
            let numbers = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($1.id, UInt16(clamping: $0)) }), mine = Set(chains.flatMap { $0.bones.compactMap { numbers[$0.id] } })
            guard binding.vertexWeights.values.contains(where: { pull in (0..<4).contains { pull.weights[$0] > 0 && mine.contains(pull.jointIndices[$0]) } }) else { continue }
            return HangingHair(hair: hair, wearer: wearer, swing: swing, chains: chains, head: body.head, obstacles: HairSwing.obstacles(body, place: place, skin: solidPoints(on: rig, body)))
        }
        return nil
    }

    /// The points at rest of all that hair must stay out of: the figure and what it wears, but no other hair and nothing held in a hand.
    private func solidPoints(on rig: SkeletonResource, _ body: HumanBones) -> [SIMD3<Double>] {
        var held = Set([body.left.hand, body.right.hand])
        while case let more = rig.joints.filter({ $0.parentJointID.map(held.contains) ?? false && !held.contains($0.id) }), !more.isEmpty { held.formUnion(more.map(\.id)) }
        let numbers = Set(rig.joints.indices.filter { held.contains(rig.joints[$0].id) }.map { UInt16(clamping: $0) })
        return objectOrder.flatMap { id -> [SIMD3<Double>] in
            guard let object = objects[id], object.viewportVisible, object.hair == nil, let data = object.kind.meshData, let skin = data.skinBinding, skin.skeletonID == rig.id, let mesh = meshes[data.meshID] else { return [] }
            let world = matrix(of: id, asSeenBy: rig)
            return mesh.vertices.compactMap { vertex in
                if let pull = skin.vertexWeights[vertex.id], (0..<4).reduce(0, { $0 + (numbers.contains(pull.jointIndices[$1]) ? Double(pull.weights[$1]) : 0) }) > 0.5 { return nil }
                return world.transformPoint(SIMD3<Double>(pgVec3d: vertex.position))
            }
        }
    }

    /// Everything from this scene to another one as one change. It runs once, on this scene.
    func change(to after: DocumentSnapshot, label: String) -> DocumentCommand {
        var after = after
        after.revision = revision
        return .batch(commands: [.applyLibrary(LibraryTransition(before: self, after: after, label: label))], label: label)
    }

    /// Takes hair away together with its bones and their keys.
    func hairRemovalCommand(_ hair: ObjectID) throws -> DocumentCommand {
        let delete = DocumentCommand.deleteObjects(objectIDs: [hair], keepChildren: false)
        guard let style = objects[hair]?.hair, style.moving != nil, let wearer = wearer(ofHair: hair), let id = objects[hair]?.kind.meshData?.skinBinding?.skeletonID, let rig = skeletons[id] else { return .batch(commands: [delete], label: "Remove Hair") }
        let bare = try layingHairBones(for: HairStyle(.short), instead: style, hair: hair, on: rig, place: matrix(of: wearer, asSeenBy: rig) * hairHead(of: wearer).place).scene
        guard bare != self else { return .batch(commands: [delete], label: "Remove Hair") }
        // The hair goes first, while its skin still finds all bones.
        var scene = try DocumentReducer.apply(command: delete, to: self, selection: .init()).get().snapshot
        (scene.skeletons[id], scene.clips) = (bare.skeletons[id], bare.clips)
        for object in objectOrder where object != hair && bare.objects[object] != objects[object] && scene.objects[object] != nil { scene.objects[object] = bare.objects[object] }
        return change(to: scene, label: "Remove Hair")
    }
}

public extension AnimationTrack {
    /// The same track, marked as worked out from the swing of hair. Any change of a key by hand takes the mark away, so that nothing overwrites it.
    func markedAsSwing() -> AnimationTrack {
        var next = self
        next.keyframes = keyframes.map { Keyframe(id: mark($0), tick: $0.tick, value: $0.value, interpolation: $0.interpolation, inTangent: $0.inTangent, outTangent: $0.outTangent) }
        return next
    }

    /// Whether every key still is as the swing of hair laid it.
    var isSwing: Bool { !keyframes.isEmpty && keyframes.allSatisfy { $0.id == mark($0) } }

    private func mark(_ key: Keyframe) -> KeyID {
        // Rounded, because reading a project may change the last digit of a rotation.
        let numbers: [Double] = switch key.value {
        case .quat(let q): [q.x, q.y, q.z, q.w]
        case .vec3(let v): [v.x, v.y, v.z]
        case .scalar(let s): [s]
        }
        let text = "hair swing \(id.uuidString) \(keyframes.count) \(key.tick) \(key.interpolation.rawValue) " + numbers.map { String(Int64(($0 * 100_000).rounded())) }.joined(separator: " ")
        return KeyID(bytes16: Array(SHA256.hash(data: Data(text.utf8)).prefix(16)))
    }
}
