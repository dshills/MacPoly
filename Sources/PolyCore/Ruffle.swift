import Foundation
import simd

/// Cloth that is gathered into folds along an edge, from a few settings: a layered skirt, a frilled collar, cuffs.
/// It is measured on whoever wears it, so one recipe fits every body.
public struct Ruffle: Sendable, Hashable, Codable {
    public enum Place: String, Sendable, CaseIterable, Codable, Identifiable {
        case waist, neck, wrists
        public var id: String { rawValue }
        public var title: String { switch self { case .waist: "Skirt"; case .neck: "Collar"; case .wrists: "Cuffs" } }
    }
    public enum Edge: String, Sendable, CaseIterable, Codable, Identifiable {
        case plain, folded, lace
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    public var place: Place
    /// How many strips hang over each other.
    public var layers: Int
    /// 1 is usual for the place: a skirt over the knee, a collar up to the chin, cuffs to the knuckles.
    public var length: Double
    /// How much longer the cloth is than the edge it is gathered to.
    public var fullness: Double
    /// 0 makes many shallow folds, 1 few deep ones.
    public var depth: Double
    /// 1 makes all folds alike.
    public var evenness: Double
    /// 0 falls straight, 1 stands far out.
    public var flare: Double
    /// How much shorter it is in front than behind.
    public var rise: Double
    public var edge: Edge
    /// A line of stitches above the edge.
    public var isStitched: Bool
    /// Linear colors of the cloth, and of lace and stitches.
    public var color: SIMD3<Double>, trim: SIMD3<Double>
    public var seed: UInt64

    public init(_ place: Place, layers: Int? = nil, length: Double = 1, fullness: Double = 2.2, depth: Double = 0.5, evenness: Double = 0.6, flare: Double = 0.5, rise: Double = 0,
                edge: Edge = .lace, isStitched: Bool = true, color: SIMD3<Double> = [0.80, 0.74, 0.64], trim: SIMD3<Double> = [0.90, 0.86, 0.78], seed: UInt64 = 1) {
        self.place = place
        self.layers = layers ?? (place == .waist ? 4 : place == .neck ? 1 : 2)
        self.length = length
        self.fullness = fullness
        self.depth = depth
        self.evenness = evenness
        self.flare = flare
        self.rise = rise
        self.edge = edge
        self.isStitched = isStitched
        self.color = color
        self.trim = trim
        self.seed = seed
    }

    /// What has to change before it can be made, in words.
    public var problem: String? {
        guard (1...8).contains(layers) else { return "A ruffle has 1 to 8 layers." }
        guard (0.3...2).contains(length) else { return "The length goes from 0.3 to 2, where 1 is usual for the place." }
        guard (1.1...4).contains(fullness) else { return "The fullness goes from 1.1 to 4: how much longer the cloth is than its edge." }
        guard (0...1).contains(depth), (0...1).contains(evenness), (0...1).contains(flare) else { return "Depth, evenness and flare go from 0 to 1." }
        guard (0...0.8).contains(rise) else { return "The rise in front goes from 0 to 0.8." }
        guard color.isFinite, trim.isFinite, min(color.min(), trim.min()) >= 0, max(color.max(), trim.max()) <= 1 else { return "Color values go from 0 to 1." }
        return nil
    }
}

/// The edge that cloth is gathered to, as a ring around an axis, and the shape it hangs over.
struct RuffleRing {
    typealias V = SIMD3<Double>
    static let bins = 72
    /// Where it starts, where the cloth goes from there, and two directions square to that. `front` is where angles start.
    var center: V, way: V, front: V, side: V
    /// How far out the cloth has to lie at each step down and each angle, and how far apart the steps are.
    var levels: [[Double]], step: Double

    func direction(_ angle: Double) -> V { front * cos(angle) + side * sin(angle) }

    func radius(_ angle: Double, _ down: Double) -> Double {
        let a = (angle / (2 * .pi) - (angle / (2 * .pi)).rounded(.down)) * Double(Self.bins), i = Int(a) % Self.bins, j = (i + 1) % Self.bins, t = a - a.rounded(.down)
        let d = max(0, min(Double(levels.count - 1), down / step)), k = min(Int(d), max(0, levels.count - 2)), s = levels.count > 1 ? d - Double(k) : 0
        func at(_ k: Int) -> Double { levels[k][i] * (1 - t) + levels[k][j] * t }
        return at(k) * (1 - s) + (s > 0 ? at(k + 1) * s : 0)
    }

    /// The outline of surfaces where a plane cuts them, as the farthest distance at each angle.
    static func outline(_ parts: [(points: [V], faces: [[Int]])], at center: V, way: V, front: V, side: V, within limit: Double) -> [Double]? {
        var far = [Double](repeating: 0, count: bins)
        for part in parts {
            let high = part.points.map { simd_dot($0 - center, way) }
            for face in part.faces {
                var cut = [V]()
                for k in face.indices {
                    let i = face[k], j = face[(k + 1) % face.count]
                    guard high[i] * high[j] < 0 || high[i] == 0 else { continue }
                    cut.append(part.points[i] + (high[i] == 0 ? .zero : (part.points[j] - part.points[i]) * (high[i] / (high[i] - high[j]))) - center)
                }
                guard cut.count > 1 else { continue }
                for n in 0...8 {
                    let p = cut[0] + (cut[1] - cut[0]) * (Double(n) / 8), x = simd_dot(p, front), y = simd_dot(p, side), size = (x * x + y * y).squareRoot()
                    guard size < limit else { continue }
                    let bin = Int(((atan2(y, x) / (2 * .pi) + 1) * Double(bins)).rounded()) % bins
                    far[bin] = max(far[bin], size)
                }
            }
        }
        let known = far.indices.filter { far[$0] > 0 }
        guard known.count > 5 else { return nil }
        // Angles that no edge crossed lie between their neighbors.
        for i in far.indices where far[i] == 0 {
            let after = (1...bins).first { known.contains((i + $0) % bins) }!, before = (1...bins).first { known.contains((i - $0 + bins * 2) % bins) }!
            let a = far[(i - before + bins * 2) % bins], b = far[(i + after) % bins]
            far[i] = -(a + (b - a) * Double(before) / Double(before + after))
        }
        return far.map(abs)
    }

    static func soft(_ ring: [Double], _ rounds: Int) -> [Double] {
        var ring = ring
        for _ in 0..<rounds {
            let old = ring
            for i in ring.indices { ring[i] = max(old[i], (old[(i + bins - 1) % bins] + old[i] * 2 + old[(i + 1) % bins]) / 4) }
        }
        return ring
    }
}

extension Ruffle {
    typealias V = SIMD3<Double>

    /// The strips of one ring. `height` is how tall the figure is, and `pull` tells which bones move a place.
    func strips(on ring: RuffleRing, drop: Double, height: Double, sides: Int, salt: UInt64 = 0, pull: (_ place: V, _ angle: Double, _ down: Double) -> VertexSkinInfluence) -> FittedGarment {
        var made = FittedGarment(), state = (seed &+ salt &* 7919) &* 0x9E37_79B9_7F4A_7C15 | 1
        func next() -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Double(state >> 11) / Double(1 << 53) * 2 - 1
        }
        let over = 1.45, step = drop / (Double(layers - 1) + over), loose = 1 - evenness
        /// How far down a place is, when the front is shorter.
        func scale(_ angle: Double) -> Double {
            guard rise > 0 else { return 1 }
            let away = abs(atan2(sin(angle), cos(angle))) / (0.62 * .pi), t = max(0, min(1, 1 - away))
            return 1 - rise * t * t * (3 - 2 * t)
        }
        for layer in 0..<layers {
            let start = Double(layer) * step, long = step * over
            // The folds get as deep as asked for, and as many as it takes to use up the cloth.
            let half = long * (0.09 + 0.24 * depth), steep = Self.steepness(for: fullness)
            // The faces look away from the axis, whichever way the cloth goes.
            let isTurned = simd_dot(simd_cross(ring.front, ring.side), ring.way) > 0
            var around = 0.0
            for k in 0..<72 {
                let a = Double(k) / 72 * 2 * .pi, b = Double(k + 1) / 72 * 2 * .pi, d = start + long
                around += simd_distance(ring.direction(a) * ring.radius(a, d * scale(a)), ring.direction(b) * ring.radius(b, d * scale(b)))
            }
            let folds = max(7, min(90, Int((around * steep / (2 * .pi * half)).rounded()))), columns = folds * sides
            let sizes = (0..<folds).map { _ in 1 + next() * 0.55 * loose }, drift = (0..<folds).map { _ in next() * 0.30 * loose }, turn = next() * .pi
            let hang = (0..<folds).map { _ in next() * loose }, lean = (0..<folds).map { _ in next() * 0.5 * loose }
            func between(_ list: [Double], _ x: Double) -> Double {
                let i = Int(x) % folds, t = x - x.rounded(.down), s = t * t * (3 - 2 * t)
                return list[i] * (1 - s) + list[(i + 1) % folds] * s
            }
            /// A place on the strip: which column, how far down as a share, and how far it lies in front of the cloth.
            func spot(_ k: Int, _ t: Double, lift: Double = 0, more: Double = 0) -> (V, Double, Double) {
                let x = Double(k) / Double(sides), wave = Double(k % sides) / Double(sides) * 2 * .pi
                let grown = pow(min(t, 1), 0.8), size = half * between(sizes, x) * grown
                let base = (x + between(drift, x)) / Double(folds) * 2 * .pi + turn
                let far = scale(base), down = (start + long * t * (1 + between(hang, x) * 0.12)) * far + more
                // Upper strips lie on lower ones, and the inside of a fold rests on what is below it.
                let out = ring.radius(base, down) + height * 0.004 + size * (1 + cos(wave)) + half * 0.45 * grown + lift + long * 0.17 * sin(min(t, 1) * .pi * 0.78)
                // A fold is rounder than a wave: it bulges to both sides at its crest.
                let aside = size * (Self.bulge * sin(2 * wave) + between(lean, x) * cos(wave))
                let angle = base + aside / max(out, 1e-9)
                return (ring.center + ring.way * down + ring.direction(angle) * out, base, down)
            }
            struct Row { var t: Double, lift = 0.0, more = 0.0, slot: UInt32 = 0, isDashed = false, isScalloped = false }
            let isFine = sides > 4
            var rows = isFine ? [Row(t: 0), Row(t: 0.2), Row(t: 0.5), Row(t: 0.78)] : [Row(t: 0), Row(t: 0.45)]
            let thick = height * 0.0022, hem = 0.90, lace = min(height * 0.014, long * 0.16)
            if isStitched, isFine { rows += [Row(t: hem - 0.035), Row(t: hem, slot: 1, isDashed: true)] }
            rows.append(Row(t: 1))
            if edge != .plain, isFine { rows.append(Row(t: 1.0, lift: -thick, more: -height * 0.002)) }
            if edge == .lace { rows.append(Row(t: 1.0, lift: -thick * 0.5, more: lace, slot: 1, isScalloped: true)) } else if edge == .folded, isFine { rows.append(Row(t: hem, lift: -thick * 1.5)) }
            var before = [Int]()
            for (r, row) in rows.enumerated() {
                let first = made.points.count
                for k in 0..<columns {
                    let more = row.isScalloped ? row.more * (k % 2 == 0 ? 1 : 0.62) : row.more, (p, angle, down) = spot(k, row.t, lift: row.lift, more: more)
                    made.points.append(p)
                    made.pulls.append(pull(p, angle, down))
                }
                let now = Array(first..<(first + columns))
                if r > 0 {
                    for k in 0..<columns {
                        let n = (k + 1) % columns
                        let face = isTurned ? [before[k], before[n], now[n], now[k]] : [before[k], now[k], now[n], before[n]], slot = row.isDashed && k % 2 == 1 ? 0 : row.slot, parts = Self.whole(face, made.points)
                        made.faces += parts
                        made.slots += parts.map { _ in slot }
                    }
                }
                before = now
            }
        }
        return made
    }

    /// A face that is bent too far to be one becomes two triangles.
    private static func whole(_ face: [Int], _ points: [V]) -> [[Int]] {
        let p = face.map { points[$0] }, normal = simd_cross(p[2] - p[0], p[3] - p[1]), size = simd_abs(normal), limit = 0.5 * size.max()
        let isFolded = !(limit > 0) || (0..<4).contains { i in
            let turn = simd_cross(p[(i + 1) % 4] - p[i], p[(i + 2) % 4] - p[(i + 1) % 4])
            return (0..<3).contains { size[$0] >= limit && turn[$0] * normal[$0] <= 1e-3 * size[$0] * size[$0] }
        }
        guard isFolded else { return [face] }
        return simd_distance(p[0], p[2]) <= simd_distance(p[1], p[3]) ? [[face[0], face[1], face[2]], [face[0], face[2], face[3]]] : [[face[0], face[1], face[3]], [face[1], face[2], face[3]]]
    }

    private static let bulge = 0.30

    /// How steep a wave has to be for its line to be this much longer than it reaches.
    private static func steepness(for fullness: Double) -> Double {
        // Outward it goes like a wave, and sideways its crest bulges.
        func long(_ steep: Double) -> Double {
            (0..<48).reduce(0.0) { sum, i in
                let at = Double(i) / 48 * 2 * .pi, out = steep * sin(at), along = 1 + steep * 2 * bulge * cos(2 * at)
                return sum + (out * out + along * along).squareRoot()
            } / 48
        }
        var low = 0.0, high = 20.0
        for _ in 0..<40 { let middle = (low + high) / 2; if long(middle) < fullness { low = middle } else { high = middle } }
        return low
    }

    /// Measures the body, and what it wears, and hangs the cloth on it.
    func fitted(to body: FittingBody, bones: (hips: Int, legs: [Int]), over worn: [(points: [V], faces: [[Int]])] = [], isFine: Bool) throws -> FittedGarment {
        if let problem { throw PolyCoreError.invalidOperation(problem) }
        let u = body.height, up = body.up, floor = body.points.map { simd_dot($0, up) }.min() ?? 0
        func refused() -> PolyCoreError { .invalidOperation("The body has no clear \(place == .waist ? "waist" : place == .neck ? "neck" : "wrists") to gather cloth around.") }
        let sides = isFine ? 6 : 4
        switch place {
        case .waist:
            let high = body.crotch + body.trunk * 0.36, foot = (body.legs[0][0] + body.legs[1][0]) / 2, center = foot + up * (high - simd_dot(foot, up))
            let drop = (high - floor) * 0.56 * length, count = 24, step = drop * 1.1 / Double(count)
            // Arms hang beside the hips and are left out, here and in the clothes.
            let trunk = [(points: body.points, faces: body.faces.filter { $0.allSatisfy { body.arm[$0] < 0.3 } })] + worn
            var levels = [[Double]]()
            for k in 0...count {
                let down = Double(k) * step, share = Double(k) / Double(count)
                let cut = RuffleRing.outline(trunk, at: center - up * down, way: -up, front: body.forward, side: body.across, within: u * 0.26)
                guard var ring = cut ?? levels.last else { throw refused() }
                if let last = levels.last { ring = zip(ring, last).map { max($0, $1) } }
                ring = RuffleRing.soft(ring, 3)
                // It leaves the hips in a round line and then falls.
                let wide = drop * (0.10 + 0.75 * flare) * (1 - pow(1 - share, 1.35)), first = levels.first ?? ring
                levels.append(zip(ring, first).map { max($0 + u * 0.004, $1 + wide) })
            }
            let ring = RuffleRing(center: center, way: -up, front: body.forward, side: body.across, levels: levels, step: step)
            let thigh = simd_distance(body.legs[0][0], body.legs[0][1]), isLeft = simd_dot(body.legs[0][0] - body.legs[1][0], body.across) > 0
            return strips(on: ring, drop: drop, height: u, sides: sides) { p, _, down in
                // It hangs from the hips. Farther down, the leg on that side takes it along.
                let t = max(0, min(1, (down - u * 0.05) / thigh)), legs = 0.62 * t * t * (3 - 2 * t), x = simd_dot(p - center, body.across) / (u * 0.10), side = max(0, min(1, 0.5 + 0.5 * x))
                let first = legs * (isLeft ? side : 1 - side)
                return Self.influence([(bones.hips, 1 - legs), (bones.legs[0], first), (bones.legs[1], legs - first)])
            }
        case .neck:
            let way = simd_normalize(up + body.forward * 0.12), spot = body.collar(square: way), center = spot.place
            let side = body.across, front = simd_normalize(body.forward - way * simd_dot(body.forward, way)), drop = u * 0.034 * length
            let parts = [(points: body.points, faces: body.faces.filter { $0.allSatisfy { body.arm[$0] < 0.5 } })] + worn
            guard let cut = RuffleRing.outline(parts, at: center, way: way, front: front, side: side, within: spot.size * 1.9) else { throw refused() }
            let start = RuffleRing.soft(cut, 4), levels = (0...4).map { k in start.map { $0 + u * 0.002 + drop * Double(k) / 4 * (0.05 + 0.8 * flare) } }
            return gathered(RuffleRing(center: center, way: way, front: front, side: side, levels: levels, step: drop / 3.6), drop, body, sides, 0)
        case .wrists:
            var made = FittedGarment()
            for (n, arm) in body.arms.enumerated() {
                let way = simd_normalize(arm[2] - arm[1]), center = arm[2] - way * (u * 0.012), drop = u * 0.050 * length
                let front = simd_normalize(simd_cross(way, abs(simd_dot(way, up)) < 0.9 ? up : body.forward)), side = simd_cross(way, front), near = u * 0.075
                let mine = body.faces.filter { $0.allSatisfy { body.arm[$0] > 0.5 && simd_distance(body.points[$0], arm[2]) < u * 0.2 } }
                guard let cut = RuffleRing.outline([(points: body.points, faces: mine)] + worn, at: center, way: way, front: front, side: side, within: near) else { throw refused() }
                let start = RuffleRing.soft(cut, 4), levels = (0...4).map { k in start.map { $0 + u * 0.002 + drop * Double(k) / 4 * (0.15 + 0.9 * flare) } }
                let part = gathered(RuffleRing(center: center, way: way, front: front, side: side, levels: levels, step: drop / 3.6), drop, body, sides, UInt64(n + 1)), base = made.points.count
                made.points += part.points
                made.pulls += part.pulls
                made.faces += part.faces.map { $0.map { $0 + base } }
                made.slots += part.slots
            }
            return made
        }
    }

    /// Small ruffles go along with the skin at their seam as one piece.
    private func gathered(_ ring: RuffleRing, _ drop: Double, _ body: FittingBody, _ sides: Int, _ salt: UInt64) -> FittedGarment {
        let spots = (0..<12).map { k -> V in let a = Double(k) / 12 * 2 * .pi; return ring.center + ring.direction(a) * ring.radius(a, 0) }, near = body.faces(around: spots)
        let pulls = spots.map { body.pull(near: $0, among: near) ?? body.pulls[0] }
        return strips(on: ring, drop: drop, height: body.height, sides: sides, salt: salt) { _, angle, _ in
            let x = (angle / (2 * .pi) - (angle / (2 * .pi)).rounded(.down)) * 12, i = Int(x) % 12
            return Garment.mix(pulls[i], pulls[(i + 1) % 12], x - x.rounded(.down))
        }
    }

    private static func influence(_ shares: [(Int, Double)]) -> VertexSkinInfluence {
        var pull = DetailedBody.Pull()
        for (bone, share) in shares where share > 1e-6 { pull.add(.init(bones: [bone], shares: [share]), 1) }
        return pull.influence
    }
}

public extension DocumentSnapshot {
    /// Gathers cloth around a figure. With `replacing`, a ruffle that is there is made again.
    func ruffleCommand(_ ruffle: Ruffle, on wearer: ObjectID, id new: ObjectID = ObjectID(), replacing old: ObjectID? = nil) throws -> (command: DocumentCommand, id: ObjectID, triangles: Int) {
        guard let figure = objects[wearer], let data = figure.kind.meshData, let mesh = meshes[data.meshID], let binding = data.skinBinding, let rig = skeletons[binding.skeletonID] else {
            throw PolyCoreError.invalidOperation("Choose a character with bones for the ruffles.")
        }
        let world = matrix(of: wearer, asSeenBy: rig), body = try FittingBody(mesh, binding: binding, rig: rig, world: world), human = try HumanBones(rig)
        func number(_ id: JointID) -> Int { rig.joints.firstIndex { $0.id == id } ?? 0 }
        let legs = [human.left.thigh, human.right.thigh], hips = rig.joints[number(legs[0])].parentJointID.map(number) ?? 0
        let worn = garments(on: wearer).filter { objects[$0]?.garment?.kind != .hat }.compactMap { id -> (points: [SIMD3<Double>], faces: [[Int]])? in
            guard let cloth = (objects[id]?.kind.meshData).flatMap({ meshes[$0.meshID] }) else { return nil }
            let into = world.inverse * matrix(of: id, asSeenBy: rig), corners = cloth.corners, places = Dictionary(uniqueKeysWithValues: cloth.vertices.enumerated().map { ($1.id, $0) })
            return (cloth.vertices.map { into.transformPoint(SIMD3(pgVec3d: $0.position)) }, cloth.faces.map { f in (0..<Int(f.cornerCount)).map { places[corners[Int(f.cornerStart) + $0].vertexID]! } })
        }
        var made = try ruffle.fitted(to: body, bones: (hips, legs.map(number)), over: worn, isFine: mesh.faceCount > 4000)
        made.splitBentFaces()
        let before = old.flatMap { objects[$0] }, id = before?.id ?? new, title = "\(figure.name) \(ruffle.place.title)", names = Set(objects.values.map { $0.name.lowercased() })
        let cloth = try made.mesh(id: before?.kind.meshData?.meshID ?? MeshID(), smooth: mesh.faceCount > 4000)
        var commands = [DocumentCommand](), slots = before?.kind.meshData?.materialSlots ?? []
        for (i, color) in [ruffle.color, ruffle.trim].enumerated() {
            let tint = SIMD4(color.x, color.y, color.z, 1)
            if slots.indices.contains(i), var known = slots[i].flatMap({ materials[$0] }) {
                guard known.baseColorTexture == nil, known.baseColorFactor != tint else { continue }
                known.baseColorFactor = tint
                commands.append(.updateMaterial(material: known))
            } else {
                let new = MaterialResource(name: i == 0 ? title : "\(title) Lace", baseColorFactor: tint, metallicFactor: 0, roughnessFactor: 0.9)
                commands.append(.createMaterial(material: new))
                slots.append(new.id)
            }
        }
        if before != nil { commands.append(.replaceMesh(meshID: cloth.meshID, newMesh: cloth, label: "Gather Cloth")) } else {
            let name = names.contains(title.lowercased()) ? (2...).lazy.map { "\(title) \($0)" }.first { !names.contains($0.lowercased()) } ?? title : title
            commands.append(.addObject(object: SceneObject(id: id, name: name, collectionID: figure.collectionID, parentID: wearer, childOrder: objectOrder.count, kind: .mesh(.init(meshID: cloth.meshID, materialSlots: slots))), mesh: cloth, meshName: name))
        }
        let pulls = Dictionary(uniqueKeysWithValues: zip(cloth.vertices.map(\.id), made.pulls))
        commands.append(.bindMeshToSkeleton(objectID: id, binding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: pulls, useDualQuaternion: binding.useDualQuaternion)))
        return (.batch(commands: commands, label: before == nil ? "Add \(ruffle.place.title)" : "Change \(ruffle.place.title)"), id, made.triangleCount)
    }
}
