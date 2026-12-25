import Foundation
import simd

/// Skirts swing with a ring of bones that hang from the hips, one for each direction. The hidden lining does not follow them, so hips and thighs stay covered however far the layers fly.
extension Ruffle {
    /// How far a skirt swings and how springy it is, or nil when it only goes with hips and legs.
    public var moving: HairSwing? { place == .waist && swing > 0 ? HairSwing(swing: swing, stiffness: stiffness) : nil }

    /// The same ruffle with another swing.
    public func swinging(_ swing: Double, _ stiffness: Double) -> Ruffle { var next = self; (next.swing, next.stiffness) = (swing, stiffness); return next }

    /// Bones around the wearer.
    static let directions = 8

    /// Lets the visible layers follow new bones instead of the hips, or `others` that are there: their places in the armature by direction. `points` and `pulls` are those of the layers, and `world` leads to the space of the armature.
    static func hanging(_ points: [SIMD3<Double>], _ pulls: inout [VertexSkinInfluence], on body: FittingBody, world: simd_double4x4, rig: SkeletonResource, hips: Int, names: [String], known: [String: JointID], others: [Int: Int] = [:]) -> [JointNode] {
        let middle = (body.legs[0][0] + body.legs[1][0]) / 2, up = body.up, count = Double(directions)
        func turn(_ p: SIMD3<Double>) -> Double {
            let a = atan2(simd_dot(p - middle, body.across), simd_dot(p - middle, body.forward)) / (2 * .pi)
            return (a - a.rounded(.down)) * count
        }
        let turns = points.map(turn), heights = points.map { simd_dot($0, up) }
        var bones = [Int: JointNode]()
        let base = rig.restWorldMatrices()[rig.joints[hips].id] ?? matrix_identity_double4x4
        for k in 0..<directions where others.isEmpty {
            let mine = points.indices.filter { let away = abs(turns[$0] - Double(k)); return min(away, count - away) <= 0.5 }.sorted { heights[$0] > heights[$1] }
            guard mine.count >= 4 else { continue }
            let part = max(2, mine.count / 12)
            func mean(_ list: ArraySlice<Int>) -> SIMD3<Double> { list.reduce(.zero) { $0 + points[$1] } / Double(list.count) }
            let top = world.transformPoint(mean(mine.prefix(part))), end = world.transformPoint(mean(mine.suffix(part)))
            guard simd_distance(top, end) > body.height * 0.03 else { continue }
            bones[k] = HairSwing.bone(names[k], id: known[names[k]] ?? JointID(), from: top, to: end, under: rig.joints[hips].id, base)
        }
        let order = bones.keys.sorted(), places = others.merging(order.enumerated().map { ($1, rig.joints.count + $0) }) { a, _ in a }
        guard !places.isEmpty else { return [] }
        for i in points.indices {
            var free = 0.0, parts = [(Int, Double)]()
            for k in 0..<4 where pulls[i].weights[k] > 0 { if Int(pulls[i].jointIndices[k]) == hips { free += Double(pulls[i].weights[k]) } else { parts.append((Int(pulls[i].jointIndices[k]), Double(pulls[i].weights[k]))) } }
            let k = Int(turns[i]) % directions, t = turns[i] - turns[i].rounded(.down), ease = t * t * (3 - 2 * t)
            switch (places[k], places[(k + 1) % directions]) {
            case (let a?, let b?): parts += [(a, free * (1 - ease)), (b, free * ease)]
            case (let a?, nil), (nil, let a?): parts.append((a, free))
            default:
                // A gap wider than two directions belongs to the nearest bone.
                let near = places.min { a, b in func far(_ j: Int) -> Double { let d = abs(turns[i] - Double(j)); return min(d, count - d) }; return (far(a.key), a.key) < (far(b.key), b.key) }
                parts.append((near?.value ?? hips, free))
            }
            pulls[i] = influence(parts)
        }
        return order.compactMap { bones[$0] }
    }

    /// How far a part of a skirt may lean, by where it hangs. In front it stays down.
    static func lean(_ out: SIMD3<Double>, forward: SIMD3<Double>) -> HairSwing.Chain.Lean {
        let behind = (1 - simd_dot(out, forward)) / 2
        return .init(out: out, away: (9 + 34 * behind) * .pi / 180, toward: (3 + 5 * behind) * .pi / 180)
    }
}

public extension DocumentSnapshot {
    /// All drawn hair and all skirts that swing on an armature.
    func hangingParts(on id: SkeletonID) throws -> [HangingHair] { try (hangingHair(on: id).map { [$0] } ?? []) + hangingRuffles(on: id) }

    private func hangingRuffles(on id: SkeletonID) throws -> [HangingHair] {
        guard let rig = skeletons[id], let wearer = wearer(following: id) else { return [] }
        let moving = ruffles(on: wearer).compactMap { id in objects[id]?.ruffle?.moving.map { (id, $0) } }.sorted { objects[$0.0]!.ruffle!.over < objects[$1.0]!.ruffle!.over }
        guard !moving.isEmpty else { return [] }
        let body = try HumanBones(rig), worlds = rig.restWorldMatrices()
        func at(_ id: JointID) -> SIMD3<Double> { worlds[id]?.transformPoint(.zero) ?? .zero }
        let middle = (at(body.left.thigh) + at(body.right.thigh)) / 2
        let thighs = thighs(of: wearer, on: rig, body, worlds)
        // Pieces over a skirt share its bones, and its settings count.
        var taken = Set<JointID>()
        return moving.compactMap { ruffle, swing in
            let own = ruffleBones(of: ruffle, on: rig).subtracting(taken)
            taken.formUnion(own)
            let chains = rig.joints.filter { own.contains($0.id) }.compactMap { bone -> HairSwing.Chain? in
                guard let world = worlds[bone.id], let parent = bone.parentJointID, worlds[parent] != nil else { return nil }
                let start = world.transformPoint(.zero), end = world.transformPoint([0, bone.boneLength, 0]), away = (start + end) / 2 - middle, flat = away - body.up * simd_dot(away, body.up)
                guard simd_length(flat) > 1e-9, simd_distance(start, end) > 1e-9 else { return nil }
                var chain = HairSwing.Chain(bones: [bone], points: [start, end], marks: [0, 1], layer: HairLayer.ID(), guide: 0, isFlipped: false)
                chain.lean = Ruffle.lean(simd_normalize(flat), forward: body.forward)
                return chain
            }
            guard let hips = chains.first?.bones[0].parentJointID else { return nil }
            return HangingHair(hair: ruffle, wearer: wearer, swing: swing, chains: chains, head: hips, obstacles: [], legs: thighs)
        }
    }

    /// The thighs with all that they wear, but no skirts.
    private func thighs(of wearer: ObjectID, on rig: SkeletonResource, _ body: HumanBones, _ worlds: [JointID: simd_double4x4]) -> [HairSwing.Leg] {
        let legs = [body.left, body.right].compactMap { leg -> (bone: JointID, number: Int, a: SIMD3<Double>, b: SIMD3<Double>)? in
            guard let a = worlds[leg.thigh]?.transformPoint(.zero), let b = worlds[leg.shin]?.transformPoint(.zero), let number = rig.joints.firstIndex(where: { $0.id == leg.thigh }) else { return nil }
            return (leg.thigh, number, a, b)
        }
        let marks = [0.3, 0.5, 0.7, 0.88]
        var far = legs.map { _ in marks.map { _ in [Double]() } }
        for id in [wearer] + garments(on: wearer) {
            guard let object = objects[id], object.viewportVisible, let data = object.kind.meshData, let skin = data.skinBinding, let mesh = meshes[data.meshID] else { continue }
            let world = matrix(of: id, asSeenBy: rig)
            for vertex in mesh.vertices {
                guard let pull = skin.vertexWeights[vertex.id], let k = legs.firstIndex(where: { leg in (0..<4).contains { pull.weights[$0] > 0.5 && Int(pull.jointIndices[$0]) == leg.number } }) else { continue }
                let p = world.transformPoint(SIMD3<Double>(pgVec3d: vertex.position)), way = legs[k].b - legs[k].a, t = simd_dot(p - legs[k].a, way) / simd_length_squared(way)
                for (j, mark) in marks.enumerated() where abs(t - mark) < 0.13 { far[k][j].append(simd_distance(p, legs[k].a + way * t)) }
            }
        }
        return zip(legs, far).map { leg, far in
            let long = simd_distance(leg.a, leg.b)
            return .init(bone: leg.bone, stations: zip(marks, far).map { mark, all in
                let sorted = all.sorted(), radius = sorted.isEmpty ? long * 0.19 : sorted[Int(Double(sorted.count - 1) * 0.9)]
                return .init(place: leg.a + (leg.b - leg.a) * mark, radius: min(radius, long * 0.4) + long * 0.03)
            })
        }
    }

    /// The bones of skirts that this ruffle follows.
    internal func ruffleBones(of id: ObjectID, on rig: SkeletonResource) -> Set<JointID> {
        guard objects[id]?.ruffle != nil, let binding = objects[id]?.kind.meshData?.skinBinding, binding.skeletonID == rig.id else { return [] }
        let used = binding.vertexWeights.values.reduce(into: Set<Int>()) { all, pull in for k in 0..<4 where pull.weights[k] > 0 { all.insert(Int(pull.jointIndices[k])) } }
        return Set(used.filter { rig.joints.indices.contains($0) && rig.joints[$0].name.hasPrefix(HairSwing.clothName) }.map { rig.joints[$0].id })
    }

    /// Takes a ruffle away together with its bones and their keys.
    func ruffleRemovalCommand(_ id: ObjectID) throws -> DocumentCommand {
        let label = "Remove \(objects[id]?.ruffle?.place.title ?? "Ruffle")", delete = DocumentCommand.deleteObjects(objectIDs: [id], keepChildren: true)
        guard let rigID = objects[id]?.kind.meshData?.skinBinding?.skeletonID, let rig = skeletons[rigID], let wearer = wearer(following: rigID), case let used = ruffleBones(of: id, on: rig), let bone = rig.joints.first(where: { used.contains($0.id) }), let hips = bone.parentJointID else {
            return .batch(commands: [delete], label: label)
        }
        // The cloth goes first, while its skin still finds all bones. What lay over it takes the bones, or gets its own.
        let others = ruffles(on: wearer).filter { $0 != id }, along = others.filter { !ruffleBones(of: $0, on: rig).isDisjoint(with: used) }
        let bare = try laying([], insteadOf: used.subtracting(others.flatMap { ruffleBones(of: $0, on: rig) }), under: hips, for: id, on: rig)
        var scene = try DocumentReducer.apply(command: delete, to: self, selection: .init()).get().snapshot
        (scene.skeletons[rigID], scene.clips) = (bare.skeletons[rigID], bare.clips)
        for object in objectOrder where object != id && bare.objects[object] != objects[object] && scene.objects[object] != nil { scene.objects[object] = bare.objects[object] }
        if let first = along.first, let ruffle = scene.objects[first]?.ruffle {
            scene = try DocumentReducer.apply(command: scene.ruffleCommand(ruffle, on: wearer, replacing: first).command, to: scene, selection: .init()).get().snapshot
        }
        return change(to: scene, label: label)
    }
}
