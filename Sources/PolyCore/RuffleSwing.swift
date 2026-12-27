import Foundation
import simd

/// Skirts follow the legs and swing with a ring of bones that hang from the hips, one for each direction. The bloomers go with the skin instead, so hips and thighs stay covered however far the layers fly.
extension Ruffle {
    /// How far a skirt swings and how springy it is. Without swing it still gives way to the legs. Nil for all that is no skirt.
    public var moving: HairSwing? { place == .waist ? HairSwing(swing: swing, stiffness: stiffness) : nil }

    /// The same ruffle with another swing.
    public func swinging(_ swing: Double, _ stiffness: Double) -> Ruffle { var next = self; (next.swing, next.stiffness) = (swing, stiffness); return next }

    /// Whether only colors, prints, stitches, the edge, how it swings or the number of triangles change, so that the cloth keeps its shape.
    func differsOnlyInLook(from other: Ruffle) -> Bool {
        // A skirt from before that begins to swing gets its bones.
        guard (moving == nil) == (other.moving == nil), (swing > 0) == (other.swing > 0) else { return false }
        var plain = self
        (plain.color, plain.trim, plain.print, plain.symbols, plain.symbolSize, plain.symbolRows) = (other.color, other.trim, other.print, other.symbols, other.symbolSize, other.symbolRows)
        (plain.border, plain.edge, plain.laceDepth, plain.isStitched, plain.triangles, plain.swing, plain.stiffness) = (other.border, other.edge, other.laceDepth, other.isStitched, other.triangles, other.swing, other.stiffness)
        return plain == other
    }

    /// Bones around the wearer.
    static let directions = 8

    /// Lets the visible layers follow new bones instead of the hips. `points` and `pulls` are those of the layers, and `world` leads to the space of the armature.
    static func hanging(_ points: [SIMD3<Double>], _ pulls: inout [VertexSkinInfluence], on body: FittingBody, world: simd_double4x4, rig: SkeletonResource, hips: Int, names: [String], known: [String: JointID]) -> [JointNode] {
        let middle = (body.legs[0][0] + body.legs[1][0]) / 2, up = body.up, count = Double(directions)
        let thigh = max(1e-9, simd_distance(world.transformPoint(body.legs[0][0]), world.transformPoint(body.legs[0][1])))
        func turn(_ p: SIMD3<Double>) -> Double {
            let a = atan2(simd_dot(p - middle, body.across), simd_dot(p - middle, body.forward)) / (2 * .pi)
            return (a - a.rounded(.down)) * count
        }
        let turns = points.map(turn), heights = points.map { simd_dot($0, up) }
        /// A long part has an upper and a lower bone, so that it lies on a thigh and falls past it. `ends` tells how high both begin and where the lower one ends.
        var bones = [Int: [JointNode]](), ends = [Int: (top: Double, middle: Double, low: Double)]()
        let base = rig.restWorldMatrices()[rig.joints[hips].id] ?? matrix_identity_double4x4
        for k in 0..<directions {
            let mine = points.indices.filter { let away = abs(turns[$0] - Double(k)); return min(away, count - away) <= 0.5 }.sorted { heights[$0] > heights[$1] }
            guard mine.count >= 4 else { continue }
            let part = max(2, mine.count / 12)
            func mean(_ list: ArraySlice<Int>) -> SIMD3<Double> { list.reduce(.zero) { $0 + points[$1] } / Double(list.count) }
            // Measure the waistband by height. On densely gathered skirts a fixed share of
            // vertices reaches into the flared tiers, lowering the pivot and separating them in a bend.
            let high = heights[mine[0]], band = (high - heights[mine[mine.count - 1]]) / 12
            let seam = mine.prefix { heights[$0] >= high - band }
            let top = world.transformPoint(mean(seam)), end = world.transformPoint(mean(mine.suffix(part)))
            guard simd_distance(top, end) > body.height * 0.03 else { continue }
            let isLong = simd_distance(top, end) > body.height * 0.2, long = simd_distance(top, end)
            // A skirt that reaches past the knee bends there, so that it lies on the lap and falls over the knee. A shorter one bends in the middle and drapes over the thigh.
            let past = max(0, min(1, (long / thigh - 1.25) / 0.3)), knee = max(0.5, min(0.8, thigh * 1.1 / long))
            let bend = isLong ? top + (end - top) * (0.5 + (knee - 0.5) * past * past * (3 - 2 * past)) : end
            let upper = HairSwing.bone(names[k], id: known[names[k]] ?? JointID(), from: top, to: bend, under: rig.joints[hips].id, base)
            bones[k] = [upper]
            if isLong {
                let name = names[k] + " Low"
                bones[k]!.append(HairSwing.bone(name, id: known[name] ?? JointID(), from: bend, to: end, under: upper.id, base * upper.restLocalTransform.matrix))
            }
            let into = world.inverse
            ends[k] = (simd_dot(into.transformPoint(top), up), simd_dot(into.transformPoint(bend), up), simd_dot(into.transformPoint(end), up))
        }
        let order = bones.keys.sorted()
        var places = [Int: Int](), count0 = rig.joints.count
        for k in order { places[k] = count0; count0 += bones[k]!.count }
        /// The seam stays with the hips. From there on the upper bone takes over, and around the bend the lower one.
        func hung(_ k: Int, _ share: Double, at height: Double) -> [(Int, Double)] {
            guard let at = places[k], let end = ends[k] else { return [] }
            func ease(_ t: Double) -> Double { let t = max(0, min(1, t)); return t * t * (3 - 2 * t) }
            let long = max(1e-9, end.top - end.low), held = 1 - ease((end.top - height) / (long * 0.12)), free = share * (1 - held)
            guard bones[k]!.count > 1 else { return [(hips, share * held), (at, free)] }
            let low = ease((end.middle - height) / (long * 0.36) + 0.5)
            return [(hips, share * held), (at, free * (1 - low)), (at + 1, free * low)]
        }
        guard !places.isEmpty else { return [] }
        for i in points.indices {
            var free = 0.0, parts = [(Int, Double)]()
            for one in pulls[i].shares { if Int(one.bone) == hips { free += Double(one.share) } else { parts.append((Int(one.bone), Double(one.share))) } }
            let k = Int(turns[i]) % directions, t = turns[i] - turns[i].rounded(.down), ease = t * t * (3 - 2 * t)
            let next = (k + 1) % directions
            switch (places[k], places[next]) {
            case (.some, .some): parts += hung(k, free * (1 - ease), at: heights[i]) + hung(next, free * ease, at: heights[i])
            case (.some, nil): parts += hung(k, free, at: heights[i])
            case (nil, .some): parts += hung(next, free, at: heights[i])
            default:
                // A gap wider than two directions belongs to the nearest bone.
                let near = places.min { a, b in func far(_ j: Int) -> Double { let d = abs(turns[i] - Double(j)); return min(d, count - d) }; return (far(a.key), a.key) < (far(b.key), b.key) }
                parts += near.map { hung($0.key, free, at: heights[i]) } ?? [(hips, free)]
            }
            pulls[i] = influence(parts, room: VertexSkinInfluence.room([pulls[i]]))
        }
        return order.flatMap { bones[$0]! }
    }

    /// The pulls of cloth that lies over other cloth: those of the places right below, so that both move as one. Nil when there is nothing below.
    static func following(_ points: [SIMD3<Double>], on layer: [(point: SIMD3<Double>, pull: VertexSkinInfluence)], reach: Double) -> [VertexSkinInfluence]? {
        guard !layer.isEmpty else { return nil }
        @Sendable func cell(_ p: SIMD3<Double>) -> SIMD3<Int> { let q = (p / reach).rounded(.down); return [Int(q.x), Int(q.y), Int(q.z)] }
        let cells = Dictionary(grouping: layer.indices) { cell(layer[$0].point) }
        let soft = reach * reach * 0.04
        @Sendable func fit(_ i: Int) -> VertexSkinInfluence {
            let p = points[i], home = cell(p)
            var best = Double.infinity
            var near = [(far: Double, k: Int)]()
            for ring in 0..<12 {
                for x in -ring...ring { for y in -ring...ring { for z in -ring...ring where max(abs(x), abs(y), abs(z)) == ring {
                    guard let candidates = cells[home &+ [x, y, z]] else { continue }
                    for k in candidates {
                        let far = simd_distance_squared(p, layer[k].point)
                        best = min(best, far)
                        // The bound only gets smaller as we visit more cells.
                        if far < best * 1.6 + soft * 2 { near.append((far, k)) }
                    }
                } } }
                // One ring more, because the nearest may lie across a corner.
                if best < pow(Double(ring) * reach, 2) { break }
            }
            if near.isEmpty {
                var closest = 0
                for k in layer.indices {
                    let far = simd_distance_squared(p, layer[k].point)
                    if far < best { best = far; closest = k }
                }
                near.append((best, closest))
            }
            var shares = [Int: Double](), room = 4
            for (far, k) in near where far < best * 1.6 + soft * 2 {
                let weight = 1 / (far - best + soft), pull = layer[k].pull
                if pull.usesMore { room = VertexSkinInfluence.most }
                for one in pull.shares { shares[Int(one.bone), default: 0] += Double(one.share) * weight }
            }
            let most = shares.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(room), whole = most.reduce(0) { $0 + $1.value }
            return influence(most.map { ($0.key, $0.value / whole) }, room: room)
        }
        // Each vertex reads the same layer. Keep the original summation
        // order within a vertex and publish results in mesh order.
        if points.count < 256 { return points.indices.map(fit) }
        return ParallelWork.map(count: points.count, fit)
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
        let body = try HumanBones.found(in: rig), worlds = rig.restWorldMatrices()
        func at(_ id: JointID) -> SIMD3<Double> { worlds[id]?.transformPoint(.zero) ?? .zero }
        let middle = (at(body.left.thigh) + at(body.right.thigh)) / 2
        let thighs = thighs(of: wearer, on: rig, body, worlds)
        // Pieces over a skirt share its bones, and its settings count.
        var taken = Set<JointID>()
        return moving.compactMap { ruffle, swing in
            let own = ruffleBones(of: ruffle, on: rig).subtracting(taken)
            taken.formUnion(own)
            let chains = rig.joints.filter { own.contains($0.id) && $0.parentJointID.map(own.contains) != true }.compactMap { bone -> HairSwing.Chain? in
                guard let world = worlds[bone.id], let parent = bone.parentJointID, worlds[parent] != nil else { return nil }
                let low = rig.joints.first { own.contains($0.id) && $0.parentJointID == bone.id }, start = world.transformPoint(.zero), bend = world.transformPoint([0, bone.boneLength, 0])
                let end = low.flatMap { low in worlds[low.id]?.transformPoint([0, low.boneLength, 0]) } ?? bend, away = (start + end) / 2 - middle, flat = away - body.up * simd_dot(away, body.up)
                guard simd_length(flat) > 1e-9, simd_distance(start, bend) > 1e-9, simd_distance(start, end) > 1e-9 else { return nil }
                var chain = HairSwing.Chain(bones: [bone] + (low.map { [$0] } ?? []), points: low == nil ? [start, end] : [start, bend, end], marks: low == nil ? [0, 1] : [0, simd_distance(start, bend) / (simd_distance(start, bend) + simd_distance(bend, end)), 1], layer: HairLayer.ID(), guide: 0, isFlipped: false)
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
        let marks = [0.3, 0.5, 0.7, 0.88, 1]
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
                return .init(place: leg.a + (leg.b - leg.a) * mark, radius: min(radius, long * 0.4) * (mark == 1 ? 0.9 : 1) + long * 0.03)
            })
        }
    }

    /// The visible points of a ruffle in the space of its wearer, without the lining. `world` is the place of the wearer.
    internal func layer(of id: ObjectID, on rig: SkeletonResource, world: simd_double4x4) -> [(point: SIMD3<Double>, pull: VertexSkinInfluence)] {
        layer(of: id, on: rig, world: world, all: false).map { ($0.point, $0.pull) }
    }

    /// With `all`, every point counts, whatever it hangs on.
    internal func layer(of id: ObjectID, on rig: SkeletonResource, world: simd_double4x4, all: Bool) -> [(point: SIMD3<Double>, pull: VertexSkinInfluence, isLining: Bool)] {
        guard let data = objects[id]?.kind.meshData, let mesh = meshes[data.meshID], let pulls = data.skinBinding?.vertexWeights else { return [] }
        let into = world.inverse * matrix(of: id, asSeenBy: rig), own = Set(rig.joints.indices.filter { rig.joints[$0].name.hasPrefix(HairSwing.clothName) })
        let hips = (try? HumanBones.found(in: rig)).flatMap { body in rig.joints.firstIndex { $0.id == body.hips } }
        let lining = Set(data.vertexGroups.first { $0.name == MeshObjectData.bloomersGroup }?.weights.ids ?? [])
        return mesh.vertices.compactMap { vertex in
            // The seam counts too, though it hangs on the hips alone. Without it, the belt of what lies over it would leave its place.
            guard let pull = pulls[vertex.id], all || pull.shares.contains(where: { own.contains(Int($0.bone)) || $0.share > 0.999 && Int($0.bone) == hips }) else { return nil }
            return (into.transformPoint(SIMD3(pgVec3d: vertex.position)), pull, lining.contains(vertex.id))
        }
    }

    /// The bones of skirts that this ruffle follows.
    internal func ruffleBones(of id: ObjectID, on rig: SkeletonResource) -> Set<JointID> {
        guard objects[id]?.ruffle != nil, let binding = objects[id]?.kind.meshData?.skinBinding, binding.skeletonID == rig.id else { return [] }
        let used = binding.vertexWeights.values.reduce(into: Set<Int>()) { all, pull in for one in pull.shares { all.insert(Int(one.bone)) } }
        return Set(used.filter { rig.joints.indices.contains($0) && rig.joints[$0].name.hasPrefix(HairSwing.clothName) }.map { rig.joints[$0].id })
    }

    /// The weights of a ruffle for cloth that has the same points in the same order. Nil when it has others.
    internal func samePulls(of id: ObjectID, on cloth: MeshHandle, rig: SkeletonResource) -> [VertexSkinInfluence]? {
        guard let data = objects[id]?.kind.meshData, let mesh = meshes[data.meshID], let binding = data.skinBinding, binding.skeletonID == rig.id, mesh.vertices.count == cloth.vertices.count else { return nil }
        let pulls = mesh.vertices.compactMap { binding.vertexWeights[$0.id] }
        return pulls.count == mesh.vertices.count ? pulls : nil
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
