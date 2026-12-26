import Foundation
import simd

/// Drawn hair with a hat and clothes: it lies flat under the one and on top of the others.
extension HairHead {
    /// Whether anything is worn that hair has to give way to.
    var isDressed: Bool { hasHat || !clothes.isEmpty }

    /// A guide as it runs with a hat and clothes on. Without them it stays as it was drawn.
    func laying(_ guide: [SIMD3<Double>], _ layer: HairLayer) -> [SIMD3<Double>] {
        guard isDressed, guide.count > 1 else { return guide }
        let curve = HairCurve(guide), count = min(48, max(16, Int(curve.length * 20)))
        return laying((0...count).map { curve.at(Double($0) / Double(count)) }, wide: layer.width, thick: layer.thickness, isBraid: layer.kind == .braid)
    }

    /// A line of hair with a hat and clothes on: it leaves the hat close to the head, and lies on top of the clothes.
    func laying(_ line: [SIMD3<Double>], wide: Double, thick: Double, isBraid: Bool) -> [SIMD3<Double>] {
        let line = hasHat ? line.map { fromHat($0) } : line, last = line.count - 1
        guard !clothes.isEmpty, last > 0, line.contains(where: { $0.y < Self.shoulders }) else { return line }
        // A braid needs room for the outer plaits as they turn around its guide.
        // Without that extra clearance the guide can slip under a jacket lapel.
        return isBraid ? resting(line, wide: wide * 0.5, room: thick * 1.35 + 0.01, weight: 0.014) : resting(line, wide: wide, room: 0.012 + thick * 0.35)
    }

    private static func course(_ line: [SIMD3<Double>], _ i: Int) -> SIMD3<Double> {
        let way = line[min(i + 1, line.count - 1)] - line[max(i - 1, 0)]
        return simd_length(way) > 1e-9 ? simd_normalize(way) : [0, -1, 0]
    }

    /// A lock falls over the clothes in one soft arc, like a strand that is a little stiff: it is drawn straight, pulled back to where it was drawn, and kept off the cloth, again and again. `weight` lets a heavy braid hang down before it lies on something.
    private func resting(_ plain: [SIMD3<Double>], wide: Double, room: Double, weight: Double = 0) -> [SIMD3<Double>] {
        let last = plain.count - 1
        // The part on the head stays. Below the ears a lock gives way more and more.
        let free = plain.indices.map { i in
            let t = min(1, max(0, (-0.02 - plain[i].y) / 0.30))
            return i == 0 ? 0 : t * t * (3 - 2 * t)
        }
        // Nothing gets closer to the cloth than it moves. So a place that was far from it needs no new look before it has come that much nearer.
        var seen = plain, spare = [Double](repeating: -1, count: last + 1)
        func pushed(_ line: [SIMD3<Double>], _ room: Double) -> (line: [SIMD3<Double>], most: Double) {
            var out = line, most = 0.0
            for i in 1...last where line[i].y < Self.shoulders && (simd_distance(line[i], seen[i]) >= spare[i] - room || (line[i].y < -0.5) != (seen[i].y < -0.5)) {
                let way = Self.course(line, i), side = simd_normalize(simd_cross(way, HairLayerMesh.round(line[i])) + [0, 0, 1e-9]) * wide * 0.7
                let middle = gap(line[i]), free = middle?.depth ?? 0.4
                (seen[i], spare[i]) = (line[i], free - wide * 0.7)
                // Its edges reach no further than its width.
                guard spare[i] < room else { continue }
                var need = 0.0
                for ground in [gap(line[i] - side), middle, gap(line[i] + side)] {
                    guard let ground else { continue }
                    let more = room - ground.depth
                    if more > need, more < 0.4 { need = more; out[i] = line[i] + ground.out * more }
                }
                most = max(most, need)
            }
            return (out, most)
        }
        var line = plain
        let first = pushed(line, room)
        guard first.most > 0.003 else { return line }
        // Where it ran through the cloth, nothing pulls it back, so that it spans the hollows between collar and shoulder.
        var pull = zip(first.line, plain).map { simd_distance($0, $1) > 0.003 ? 0.0 : 1 }
        for _ in 0..<12 { pull = pull.indices.map { i in min(pull[i], (pull[max(0, i - 1)] + pull[i] + pull[min(last, i + 1)]) / 3) } }
        for _ in 0..<12 {
            let before = line
            for _ in 0..<(weight > 0 ? 10 : 40) {
                let old = line
                for i in 1..<last { line[i] += ((old[i - 1] + old[i + 1]) / 2 - old[i]) * 0.6 * free[i] }
                line[last] += (line[last - 1] * 2 - line[max(0, last - 2)] - line[last]) * 0.15 * free[last]
            }
            for i in 1...last { line[i] += (plain[i] - line[i]) * (0.01 + 0.20 * pull[i] + 0.8 * (1 - free[i])); line[i].y -= weight * free[i] * (1 - pull[i]) }
            line = pushed(line, room + 0.012).line
            // It has settled.
            if zip(line, before).allSatisfy({ simd_distance_squared($0, $1) < 9e-6 }) { break }
        }
        // At the end only what still sinks in moves, and its neighbors with it, so that no ridge shows where a lock touches a fold.
        for _ in 0..<5 {
            let next = pushed(line, room * 0.8)
            guard next.most > 0.004 else { break }
            var moves = zip(next.line, line).map { $0 - $1 }
            for _ in 0..<6 { moves = moves.indices.map { i in i == 0 ? .zero : (moves[i - 1] + moves[i] * 2 + moves[min(last, i + 1)]) / 4 } }
            line = zip(line, moves).map { $0 + $1 * 1.4 }
        }
        return line
    }

    /// Clothes begin here, below the chin.
    private static let shoulders = -0.3

    /// Where a line of hair runs that comes out of a hat: close to the head at the brim. From there it falls and may stand off more and more.
    private func fromHat(_ point: SIMD3<Double>) -> SIMD3<Double> {
        let far = simd_length(point), drop = max(0, -0.01 - HatLine(self).rise(point))
        guard far > 1e-6 else { return point }
        let way = point / far, skin = radius(way), over = far - skin, most = 0.045 + 0.30 * drop + 0.9 * drop * drop
        guard over > 0 else { return point }
        // The smaller one of both, with a soft change from one to the other.
        return way * (skin + pow(pow(over, -4) + pow(most, -4), -0.25))
    }

    /// Presses a point to the head inside a hat, so that nothing comes through its crown. What lay on top stays on top.
    func underHat(_ point: SIMD3<Double>) -> SIMD3<Double> {
        let far = simd_length(point), high = HatLine(self).rise(point), low = -0.10
        guard far > 1e-6, high > low else { return point }
        let way = point / far, skin = radius(way), over = far - skin
        guard over > 0 else { return point }
        let t = min(1, (high - low) / (-0.01 - low)), press = t * t * (3 - 2 * t), flat = 0.045 * over / (over + 0.045)
        return way * (skin + over * (1 - press) + flat * press)
    }
}

extension DocumentSnapshot {
    /// The hat that a figure wears, as points in the space of the figure.
    private func hat(on wearer: ObjectID) -> [SIMD3<Double>]? {
        guard let id = garments(on: wearer).first(where: { objects[$0]?.garment?.kind == .hat }), let mesh = objects[id]?.kind.meshData.flatMap({ meshes[$0.meshID] }),
              let rig = objects[wearer]?.kind.meshData?.skinBinding.flatMap({ skeletons[$0.skeletonID] }) else { return nil }
        let into = matrix(of: wearer, asSeenBy: rig).inverse * matrix(of: id, asSeenBy: rig)
        return mesh.vertices.map { into.transformPoint(SIMD3(pgVec3d: $0.position)) }
    }

    /// Leaves out the hair that is inside a hat, or shows all of it again when there is none.
    func tucking(_ hair: ObjectID, on wearer: ObjectID) throws -> [DocumentCommand] {
        guard let data = objects[hair]?.kind.meshData, let mesh = meshes[data.meshID], let figure = objects[wearer]?.kind.meshData, let body = meshes[figure.meshID],
              let binding = figure.skinBinding, let rig = skeletons[binding.skeletonID] else { return [] }
        var inside = Set<UInt64>()
        if let hat = hat(on: wearer) {
            let world = matrix(of: wearer, asSeenBy: rig), into = world.inverse * matrix(of: hair, asSeenBy: rig), line = HatLine(try hairHead(of: wearer)), tall = try FittingBody(body, binding: binding, rig: rig, world: world).height
            let locks = mesh.vertices.map { (id: $0.id, place: into.transformPoint(SIMD3(pgVec3d: $0.position))) }
            inside = Set(locks.filter { line.height($0.place) > tall * 0.012 }.map(\.id))
            inside.formUnion(line.looseEnds(locks, of: mesh, hidden: inside, below: hat))
        }
        return hiding(inside, on: hair, data)
    }

    /// Lays drawn hair again for what its wearer has on now.
    func drawingAgain(_ all: [ObjectID], on wearer: ObjectID) throws -> DocumentSnapshot {
        var scene = self
        for id in all {
            guard let style = scene.objects[id]?.hair else { continue }
            scene = try DocumentReducer.apply(command: scene.hairCommand(style, on: wearer, replacing: id).command, to: scene, selection: .init()).get().snapshot
            // The command hides what is inside a hat. Without one, all of the hair shows again.
            guard !scene.garments(on: wearer).contains(where: { scene.objects[$0]?.garment?.kind == .hat }) else { continue }
            scene = try DocumentReducer.apply(command: .batch(commands: scene.tucking(id, on: wearer), label: ""), to: scene, selection: .init()).get().snapshot
        }
        scene.revision = revision
        return scene
    }

    /// Drawn hair that still is as its settings made it. Hair that was shaped by hand stays as it is.
    func isAsDrawn(_ hair: ObjectID, on head: HairHead) throws -> Bool {
        guard let style = objects[hair]?.hair, style.layers != nil, let data = objects[hair]?.kind.meshData, let mesh = meshes[data.meshID] else { return false }
        var bald = head, bare = head
        bald.hasHat = false
        (bare.hasHat, bare.clothes) = (false, [])
        // Clothes from before hair took notice of them count as well.
        return try [head, bald, bare].contains { try style.make(on: $0, meshID: data.meshID).mesh.contentHashHex == mesh.contentHashHex }
    }
}

extension MeshHandle {
    /// A piece of clothing as hair meets it. Between the neck and a collar is a gap where locks would catch and kink, so a cone from the rim to the neck closes it, and they slide over the collar.
    func closedForHair(at head: SIMD3<Double>) throws -> MeshHandle {
        typealias V = SIMD3<Double>
        let points = vertices.map { V(pgVec3d: $0.position) }, corners = corners, place = Dictionary(uniqueKeysWithValues: vertices.enumerated().map { ($1.id, $0) })
        var rings = faces.map { face in (0..<Int(face.cornerCount)).compactMap { place[corners[Int(face.cornerStart) + $0].vertexID] } }
        /// The open edges, each in the order of its faces.
        func openings() -> [[Int]] {
            var edges = [SIMD2<Int>: Int](), after = [Int: Int](), loops = [[Int]]()
            for ring in rings { for k in ring.indices { let a = ring[k], b = ring[(k + 1) % ring.count]; edges[SIMD2(min(a, b), max(a, b)), default: 0] += 1 } }
            for ring in rings { for k in ring.indices { let a = ring[k], b = ring[(k + 1) % ring.count]; if edges[SIMD2(min(a, b), max(a, b))] == 1 { after[a] = b } } }
            var left = Set(after.keys)
            while let start = left.min() {
                var loop = [Int](), at = start
                while left.remove(at) != nil { loop.append(at); at = after[at] ?? at }
                if loop.count > 4 { loops.append(loop) }
            }
            return loops
        }
        func middle(_ loop: [Int]) -> V { loop.reduce(V.zero) { $0 + points[$1] } / Double(loop.count) }
        func nearest() -> [Int]? { openings().min { simd_distance(middle($0), head) < simd_distance(middle($1), head) } }
        // The inside of the collar faces the neck and would push locks inwards. Without it, the opening is its upper edge.
        guard let inner = nearest().map(Set.init) else { return self }
        rings.removeAll { $0.contains(where: inner.contains) }
        guard let neck = nearest() else { return self }
        let center = middle(neck), size = neck.reduce(0) { $0 + simd_distance(points[$1], center) } / Double(neck.count)
        guard let way = neck.indices.reduce(V.zero, { $0 + simd_cross(points[neck[$1]] - center, points[neck[($1 + 1) % neck.count]] - center) }).normalized().map({ simd_dot($0, head - center) < 0 ? -$0 : $0 }), size > 0, simd_dot(head - center, way) < size * 8 else { return self }
        let rim = neck.map { points[$0] }
        let top = rim.reduce(V.zero, +) / Double(rim.count) + way * size, base = points.count
        let turns = rim.indices.reduce(V.zero) { $0 + simd_cross(rim[($1 + 1) % rim.count] - rim[$1], top - rim[$1]) }, isOut = simd_dot(turns, way) > 0
        for k in rim.indices {
            let a = base + k, b = base + (k + 1) % rim.count, normal = simd_cross(rim[(k + 1) % rim.count] - rim[k], top - rim[k])
            guard simd_length(normal) > 1e-12 * size * size else { continue }
            rings.append(isOut ? [a, b, base + rim.count] : [b, a, base + rim.count])
        }
        var closed = FittedGarment(points: points + rim + [top], pulls: [VertexSkinInfluence](repeating: VertexSkinInfluence(), count: base + rim.count + 1), faces: rings, slots: [UInt32](repeating: 0, count: rings.count))
        closed.dropLoosePoints()
        return try closed.mesh(id: MeshID(), smooth: false)
    }
}
