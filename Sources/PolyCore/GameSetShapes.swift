import Foundation
import simd

/// The numbers that make assets look as if one person had drawn them all. Every piece of a set is built from the same ones.
public struct GameSetShape: Codable, Sendable, Hashable {
    /// How thick posts, boards, bands and trunks are. 1 is lifelike.
    public var chunk: Double
    /// Height compared with width. Below 1 is squat, above 1 is slender.
    public var tall: Double
    /// How far edges are cut off, 0 to 1.
    public var soft: Double
    /// How crooked and hand-made things are, 0 to 1.
    public var crooked: Double
    /// Sides of round things.
    public var sides: Int
    /// Round crowns and lids at 0, pointed ones at 1.
    public var pointed: Double

    public init(chunk: Double = 1, tall: Double = 1, soft: Double = 0.5, crooked: Double = 0.2, sides: Int = 8, pointed: Double = 0) {
        (self.chunk, self.tall, self.soft, self.crooked, self.sides, self.pointed) = (chunk, tall, soft, crooked, sides, pointed)
    }
}

/// What a face is made of. Each part is one color of the set's palette.
public enum GameSetPart: String, Codable, Sendable, CaseIterable {
    case leaves, lightLeaves, bark, wood, darkWood, stone, lightStone, metal, accent, light, glow, ground, snow
    public var title: String {
        switch self {
        case .leaves: "Leaves"
        case .lightLeaves: "Light Leaves"
        case .bark: "Bark"
        case .wood: "Wood"
        case .darkWood: "Dark Wood"
        case .stone: "Stone"
        case .lightStone: "Light Stone"
        case .metal: "Metal"
        case .accent: "Accent"
        case .light: "Light Detail"
        case .glow: "Glow"
        case .ground: "Ground"
        case .snow: "Snow"
        }
    }
}

/// Points and faces with a part for each face. Y is up, the foot stands at 0, and one unit is a meter.
struct GameSetForm {
    typealias P = SIMD3<Double>
    var points = [P](), faces = [[Int]](), parts = [GameSetPart]()

    /// The same numbers for the same seed, on every Mac.
    struct Dice {
        private var state: UInt64
        init(_ seed: Int) { state = UInt64(bitPattern: Int64(seed)) &* 0x9E37_79B9_7F4A_7C15 &+ 0x1234_5678_9ABC_DEF1 }
        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
        mutating func around(_ reach: Double) -> Double { (next() * 2 - 1) * reach }
        mutating func between(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
    }

    /// A closed piece. It is turned the right way out by its volume, so its faces only have to agree with each other.
    mutating func add(_ p: [P], _ f: [[Int]], _ part: (Int) -> GameSetPart) {
        var volume = 0.0
        for face in f { for k in 1..<(face.count - 1) { volume += simd_dot(p[face[0]], simd_cross(p[face[k]], p[face[k + 1]])) } }
        let first = points.count
        points += p
        for (i, face) in f.enumerated() {
            faces.append((volume < 0 ? face.reversed() : face).map { $0 + first })
            parts.append(part(i))
        }
    }

    mutating func move(from: Int = 0, _ change: (P) -> P) { for i in from..<points.count { points[i] = change(points[i]) } }

    /// A box with cut edges. `top` is how wide the upper end is compared with the lower one.
    mutating func box(_ size: P, at center: P, edge: Double = 0, top: Double = 1, turn: simd_quatd = .init(angle: 0, axis: [0, 1, 0]), _ part: GameSetPart) {
        let h = size / 2, e = min(edge, h.min() * 0.8)
        func place(_ p: P) -> P { let t = top + (1 - top) * (0.5 - p.y / size.y); return center + turn.act([p.x * t, p.y, p.z * t]) }
        let corners = (0..<8).map { P($0 & 1 == 0 ? -1 : 1, $0 & 2 == 0 ? -1 : 1, $0 & 4 == 0 ? -1 : 1) }
        let quads = [[0, 4, 6, 2], [1, 3, 7, 5], [0, 1, 5, 4], [2, 6, 7, 3], [0, 2, 3, 1], [4, 5, 7, 6]]
        /// Every face of a box looks away from its middle.
        func close(_ p: [P], _ f: [[Int]]) {
            add(p, f.map { face in
                let n = simd_cross(p[face[1]] - p[face[0]], p[face[2]] - p[face[0]]), middle = face.reduce(P.zero) { $0 + p[$1] } / Double(face.count)
                return simd_dot(n, middle - center) < 0 ? face.reversed() : face
            }) { _ in part }
        }
        guard e > 1e-6 else { return close(corners.map { place($0 * h) }, quads) }
        // Three points at each corner: point 3c + a lies on the side across axis a.
        var p = [P]()
        for c in corners { for a in 0..<3 { var q = c * (h - e); q[a] = c[a] * h[a]; p.append(place(q)) } }
        var f = quads.enumerated().map { side, quad in quad.map { 3 * $0 + side / 2 } }
        for c in 0..<8 { for a in 0..<3 where c & (1 << a) == 0 {
            let d = c | 1 << a, u = (a + 1) % 3, v = (a + 2) % 3
            f.append([3 * c + u, 3 * d + u, 3 * d + v, 3 * c + v])
        } }
        for c in 0..<8 { f.append([3 * c, 3 * c + 1, 3 * c + 2]) }
        close(p, f)
    }

    /// Rings around a line of points, closed at both ends. A radius of 0 makes a tip.
    mutating func tube(_ path: [P], _ radii: [Double], sides: Int, twist: Double = 0, flat: Double = 1, _ part: (Int) -> GameSetPart) {
        var p = [P](), rings = [[Int]](), side = P(1, 0, 0)
        for i in path.indices {
            let way = simd_normalize(path[min(i + 1, path.count - 1)] - path[max(i - 1, 0)])
            side = side - way * simd_dot(side, way)
            side = simd_length(side) < 0.05 ? simd_normalize(simd_cross(way, [0, 0, 1])) : simd_normalize(side)
            let other = simd_cross(way, side)
            if radii[i] <= 1e-6 { rings.append([p.count]); p.append(path[i]); continue }
            rings.append((0..<sides).map { p.count + $0 })
            for k in 0..<sides {
                let a = 2 * .pi * (Double(k) + 0.5) / Double(sides) + twist * Double(i)
                p.append(path[i] + (side * cos(a) + other * sin(a) * flat) * radii[i])
            }
        }
        var f = [[Int]](), band = [Int]()
        func put(_ face: [Int], _ i: Int) { f.append(face); band.append(i) }
        if rings[0].count > 1 { put(rings[0].reversed(), 0) }
        for i in 0..<(rings.count - 1) {
            let a = rings[i], b = rings[i + 1]
            for k in 0..<sides {
                let n = (k + 1) % sides
                switch (a.count > 1, b.count > 1) {
                case (true, true): put([a[k], a[n], b[n], b[k]], i)
                case (true, false): put([a[k], a[n], b[0]], i)
                case (false, true): put([a[0], b[n], b[k]], i)
                default: break
                }
            }
        }
        if rings[rings.count - 1].count > 1 { put(rings[rings.count - 1], rings.count - 2) }
        add(p, f) { part(band[$0]) }
    }

    /// A turned shape standing on its axis: radius and height, from the foot to the top.
    mutating func lathe(_ line: [SIMD2<Double>], at foot: P = .zero, sides: Int, _ part: (Int) -> GameSetPart) {
        var p = [P](), rings = [[Int]]()
        for q in line {
            if q.x <= 1e-6 { rings.append([p.count]); p.append(foot + [0, q.y, 0]); continue }
            rings.append((0..<sides).map { p.count + $0 })
            for k in 0..<sides { let a = 2 * .pi * (Double(k) + 0.5) / Double(sides); p.append(foot + [q.x * cos(a), q.y, q.x * sin(a)]) }
        }
        var f = [[Int]](), band = [Int]()
        func put(_ face: [Int], _ i: Int) { f.append(face); band.append(i) }
        if rings[0].count > 1 { put(rings[0], 0) }
        for i in 0..<(rings.count - 1) {
            let a = rings[i], b = rings[i + 1]
            for k in 0..<sides {
                let n = (k + 1) % sides
                if a.count > 1, b.count > 1 { put([a[k], b[k], b[n], a[n]], i) }
                else if a.count > 1 { put([a[k], b[0], a[n]], i) }
                else if b.count > 1 { put([a[0], b[k], b[n]], i) }
            }
        }
        if rings[rings.count - 1].count > 1 { put(rings[rings.count - 1].reversed(), rings.count - 2) }
        add(p, f) { part(band[$0]) }
    }

    /// A lump, such as a crown or a boulder. Faces that look up take `lit`.
    mutating func lump(_ radius: P, at center: P, rough: Double, detail: Int = 1, seed: Int, flatFoot: Bool = false, _ part: GameSetPart, lit: GameSetPart? = nil, litFrom: Double = 0.45) {
        let g = (1 + 5.0.squareRoot()) / 2
        var p: [P] = [[-1, g, 0], [1, g, 0], [-1, -g, 0], [1, -g, 0], [0, -1, g], [0, 1, g], [0, -1, -g], [0, 1, -g], [g, 0, -1], [g, 0, 1], [-g, 0, -1], [-g, 0, 1]].map(simd_normalize)
        var f = [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
                 [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]
        for _ in 0..<detail {
            var known = [SIMD2<Int>: Int](), next = [[Int]]()
            func middle(_ a: Int, _ b: Int) -> Int {
                let key = SIMD2(min(a, b), max(a, b))
                if let i = known[key] { return i }
                p.append(simd_normalize(p[a] + p[b])); known[key] = p.count - 1
                return p.count - 1
            }
            for t in f { let a = middle(t[0], t[1]), b = middle(t[1], t[2]), c = middle(t[2], t[0]); next += [[t[0], a, c], [t[1], b, a], [t[2], c, b], [a, b, c]] }
            f = next
        }
        var dice = Dice(seed)
        let turn = simd_quatd(angle: dice.next() * 6, axis: [0, 1, 0])
        p = p.map { q in
            var r = turn.act(q) * (1 + dice.around(rough)) * radius
            if flatFoot { r.y = max(r.y, -radius.y * 0.35) }
            return center + r
        }
        add(p, f) { i in
            guard let lit else { return part }
            let t = f[i], n = simd_cross(p[t[1]] - p[t[0]], p[t[2]] - p[t[0]])
            return simd_length(n) > 0 && simd_normalize(n).y > litFrom ? lit : part
        }
    }

    /// A flat outline in X and Y, made `depth` thick along Z.
    mutating func plate(_ outline: [SIMD2<Double>], depth: Double, at center: P, turn: simd_quatd = .init(angle: 0, axis: [0, 1, 0]), _ part: (Int) -> GameSetPart) {
        let n = outline.count
        let p = [-depth / 2, depth / 2].flatMap { z in outline.map { center + turn.act([$0.x, $0.y, z]) } }
        add(p, [Array((0..<n).reversed()), (n..<(2 * n)).map { $0 }] + (0..<n).map { i in let j = (i + 1) % n; return [i, j, n + j, n + i] }) { part($0) }
    }
}

/// What a set can hold. Each one is built from the numbers of a look, so all of them match.
public enum GameSetPiece: String, Codable, Sendable, CaseIterable {
    case tree, pine, palm, cactus, bareTree, rock, crystal, chest, lantern, barrel, crate, mushroom, signpost, fence, hut, dome, antenna, coral, column

    public var title: String { self == .bareTree ? "Bare Tree" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// `snow` lays snow on whatever looks up.
    func form(_ s: GameSetShape, seed: Int, snow: Bool = false) -> GameSetForm {
        typealias P = SIMD3<Double>
        var f = GameSetForm(), dice = GameSetForm.Dice(seed &* 31 &+ rawValue.utf8.reduce(7) { ($0 &* 33 &+ Int($1)) & 0xFFFF })
        let c = s.chunk, t = s.tall, n = s.sides, bend = s.crooked, edge = 0.035 * s.soft * (0.6 + 0.4 * c), fine = n > 9 ? 2 : 1, top = snow ? GameSetPart.snow : nil
        /// A soft layer of snow on a flat or sloping top.
        func cover(_ size: P, at center: P, turn: simd_quatd = .init(angle: 0, axis: [0, 1, 0])) {
            if snow { f.box(size, at: center, edge: size.min() * 0.45, top: 0.93, turn: turn, .snow) }
        }
        func turn(_ degrees: Double, _ axis: P = [0, 1, 0]) -> simd_quatd { simd_quatd(angle: degrees * .pi / 180, axis: axis) }
        /// A trunk that bends one way and back.
        func trunk(_ height: Double, _ radius: Double, _ part: GameSetPart = .bark) -> P {
            let way = dice.next() * 2 * .pi, reach = bend * 0.32
            let path = (0...4).map { i -> P in
                let k = Double(i) / 4, off = reach * sin(k * 3.4) * height * 0.35
                return [cos(way) * off, k * height, sin(way) * off]
            }
            f.tube(path, [1.75, 1.05, 0.85, 0.72, 0.6].map { $0 * radius }, sides: max(5, n - 2)) { _ in part }
            return path[4]
        }
        switch self {
        case .tree:
            let crown = trunk(1.55 * t, 0.15 * c)
            let r = 0.92 * (0.85 + 0.15 * c), up = 0.86 + 0.75 * s.pointed + 0.35 * (t - 1)
            f.lump(P(r, r * up, r), at: crown + [0, r * up * 0.62, 0], rough: 0.05 + 0.06 * bend, detail: fine, seed: seed &+ 1, .leaves, lit: top ?? .lightLeaves)
            let around = s.pointed > 0.5 ? 2 : n > 9 ? 5 : n < 7 ? 0 : 4
            for i in 0..<around {
                let a = 2 * .pi * (Double(i) + dice.next() * 0.5) / Double(around), q = r * dice.between(0.52, 0.68)
                f.lump(P(q, q * up, q), at: crown + [cos(a) * r * 0.78, q * dice.between(0.35, 0.95), sin(a) * r * 0.78], rough: 0.05 + 0.06 * bend, seed: seed &+ 2 &+ i, .leaves, lit: top ?? .lightLeaves)
            }
        case .pine:
            let height = 3.1 * t, foot = 0.5 * t, layers = 4
            _ = trunk(foot + 0.4, 0.14 * c)
            var y = foot
            let way = dice.next() * 6
            for i in 0..<layers {
                let k = Double(i) / Double(layers), r = (1.05 - 0.78 * k) * (0.82 + 0.18 * c) * (1.05 - 0.22 * s.pointed), h = (height - foot) / Double(layers) * (1.55 + 0.2 * s.pointed), first = f.points.count
                f.lathe([[r * 0.42, y + 0.10], [r, y], [r * 0.93, y + 0.10 * c], [r * 0.32, y + h * 0.68], [0, y + h]], sides: n) { $0 == 3 && snow ? .snow : $0 < 2 ? .leaves : i % 2 == 0 ? .leaves : .lightLeaves }
                let lean = bend * 0.10 * k, spin = turn(Double(i) * 23)
                f.move(from: first) { p in var q = spin.act(p); q += [cos(way) * lean, 0, sin(way) * lean]; return q }
                y += (height - foot) / Double(layers) * 0.86
            }
        case .palm:
            let height = 2.7 * t, reach = 0.35 + 0.7 * bend
            let path = (0...7).map { i -> P in let k = Double(i) / 7; return [reach * k * k, k * height, 0] }
            f.tube(path, (0...7).map { (0.17 - 0.012 * Double($0)) * c * ($0 % 2 == 0 ? 1.12 : 0.9) }, sides: max(6, n - 1)) { _ in .bark }
            let head = path[7]
            for i in 0..<7 {
                let a = 2 * .pi * (Double(i) + dice.next() * 0.3) / 7, long = 1.25 * dice.between(0.9, 1.1), way = P(cos(a), 0, sin(a))
                let line = (0...4).map { k -> P in let q = Double(k) / 4; return head + way * (long * q) + [0, 0.42 * sin(q * 2.2) - 0.75 * q * q, 0] }
                let across = P(-sin(a), 0, cos(a)), wide = [0.05, 0.21, 0.25, 0.17, 0].map { $0 * (0.75 + 0.25 * c) }
                // A folded leaf: a ridge, two edges and a thin underside.
                var p = [P](), faces = [[Int]]()
                for k in 0...4 { p += [line[k] + [0, 0.05, 0], line[k] + across * wide[k] - [0, wide[k] * 0.55, 0], line[k] - [0, 0.012, 0], line[k] - across * wide[k] - [0, wide[k] * 0.55, 0]] }
                p.removeLast(3)
                for k in 0..<3 { for m in 0..<4 { let b = 4 * k; faces.append([b + m, b + (m + 1) % 4, b + 4 + (m + 1) % 4, b + 4 + m]) } }
                for m in 0..<4 { faces.append([12 + m, 12 + (m + 1) % 4, 16]) }
                faces.append([3, 2, 1, 0])
                f.add(p, faces) { _ in i % 2 == 0 ? .leaves : .lightLeaves }
            }
            // The nuts touch the trunk, also a thin or a leaning one.
            let stalk = head - [reach * 0.2 / height, 0.10, 0]
            for i in 0..<3 { let a = 2.1 * Double(i); f.lump(P(repeating: 0.11 * c), at: stalk + [cos(a) * 0.145 * c, 0, sin(a) * 0.145 * c], rough: 0, detail: 0, seed: i, .darkWood) }
        case .cactus:
            func arm(_ path: [P], _ r: Double) {
                f.tube(path, path.indices.map { $0 == 0 ? r * 0.92 : $0 == path.count - 1 ? 0 : $0 == path.count - 2 ? r * 0.72 : r }, sides: n) { _ in .leaves }
            }
            let h = 1.9 * t, r = 0.21 * c
            arm([[0, 0, 0], [0, h * 0.4, 0], [0, h * 0.88, 0], [0, h * 0.97, 0], [0, h, 0]], r)
            for (side, low, high) in [(1.0, 0.36, 0.80), (-1.0, 0.52, 0.94)] {
                let x = side * (0.34 + 0.16 * c), q = r * 0.68
                arm([[side * r * 0.4, h * low, 0], [x * 0.7, h * low, 0], [x, h * (low + 0.09), 0], [x, h * (high - 0.05), 0], [x, h * (high - 0.015), 0], [x, h * high, 0]], q)
            }
            f.lathe([[0.03, h - 0.02], [0.13 * c, h + 0.05], [0.06, h + 0.10], [0, h + 0.07]], sides: 6) { _ in .accent }
        case .bareTree:
            let crown = trunk(1.5 * t, 0.17 * c)
            func branch(_ from: P, _ way: P, _ long: Double, _ r: Double, _ left: Int) {
                let mid = from + way * long * 0.5 + P(dice.around(0.18), 0.05, dice.around(0.18)) * long * (0.4 + bend), end = from + way * long + [0, 0.12 * long, 0]
                f.tube([from, mid, end], [r, r * 0.72, left == 0 ? 0 : r * 0.45], sides: 5) { _ in .bark }
                guard left > 0 else { return }
                for _ in 0..<2 { branch(mid + (end - mid) * dice.between(0.3, 1), simd_normalize(way + P(dice.around(0.9), dice.between(0, 0.6), dice.around(0.9))), long * 0.62, r * 0.42, left - 1) }
            }
            for i in 0..<4 { let a = 2 * .pi * (Double(i) + dice.next() * 0.4) / 4; branch(crown - [0, 0.12 + 0.12 * Double(i), 0], simd_normalize([cos(a), dice.between(0.6, 1.2), sin(a)]), 0.95 * t, 0.085 * c, 1) }
        case .rock:
            let up = 0.78 * t
            f.lump(P(0.62, 0.62 * up, 0.52), at: [0, 0.62 * up * 0.35, 0], rough: n > 9 ? 0.03 : 0.10 + 0.05 * bend + 0.05 * s.pointed, detail: n < 7 ? 0 : 1, seed: seed &+ 3, flatFoot: true, .stone, lit: top ?? .lightStone, litFrom: 0.62)
            f.lump(P(0.30, 0.27 * up, 0.27), at: [0.58, 0.27 * up * 0.35, 0.26], rough: 0.12, seed: seed &+ 4, flatFoot: true, .stone, lit: top ?? .lightStone, litFrom: 0.62)
            f.lump(P(0.17, 0.15 * up, 0.17), at: [-0.50, 0.15 * up * 0.35, 0.42], rough: 0.10, detail: 0, seed: seed &+ 5, flatFoot: true, .stone, lit: top ?? .lightStone, litFrom: 0.62)
        case .crystal:
            f.lump(P(0.5, 0.22, 0.45), at: [0, 0.077, 0], rough: 0.12, seed: seed &+ 6, flatFoot: true, .stone, lit: .lightStone, litFrom: 0.7)
            for i in 0..<5 {
                let a = 2 * .pi * Double(i) / 4 + dice.next(), out = i == 4 ? 0 : 0.24, h = (i == 4 ? 1.25 : dice.between(0.5, 0.85)) * t, r = (i == 4 ? 0.17 : 0.11) * (0.6 + 0.4 * c), first = f.points.count
                f.lathe([[r * 0.7, 0], [r, h * 0.62], [0, h]], sides: 6) { $0 == 0 ? .accent : .light }
                let lean = turn(i == 4 ? 4 : dice.between(16, 30), [sin(a), 0, -cos(a)])
                f.move(from: first) { lean.act($0) + [cos(a) * out, 0.10, sin(a) * out] }
            }
        case .chest:
            let w = 1.0, d = 0.62, h = 0.44 * t, b = 0.045 * c, lid = (0.30 + 0.14 * (1 - s.pointed)) * (0.7 + 0.3 * t)
            // The boards touch, with shallow grooves, so that nobody looks between them.
            for i in 0..<3 { f.box([w, h / 3 + 0.002, d], at: [0, h * (Double(i) + 0.5) / 3, 0], edge: min(edge * 0.6, 0.012), i % 2 == 0 ? .wood : .darkWood) }
            // The lid is an arch of boards.
            let k = 6, arch = (0...k).map { i -> SIMD2<Double> in let a = .pi * Double(i) / Double(k); return [cos(a) * d / 2 * 1.03, h + 0.02 + sin(a) * lid] }
            let across = turn(90)
            f.plate(arch, depth: w * 1.02, at: .zero, turn: across) { $0 < 2 ? .darkWood : $0 % 2 == 0 ? .wood : .darkWood }
            for x in [-0.36, 0.36] {
                let band = (0...k).map { i -> SIMD2<Double> in let a = .pi * Double(i) / Double(k); return [cos(a) * (d / 2 * 1.03 + b * 0.6), h + 0.02 + sin(a) * (lid + b * 0.6)] }
                f.plate(band, depth: 0.10 * c, at: [x, 0, 0], turn: across) { _ in .metal }
                f.box([0.10 * c, h + 0.01, d + b * 1.2], at: [x, h / 2 + 0.005, 0], edge: edge * 0.4, .metal)
            }
            f.box([w + b, 0.055 * c, d + b * 1.3], at: [0, h, 0], edge: edge * 0.4, .metal)
            cover([w * 0.96, 0.10, d * 0.62], at: [0, h + 0.05 + lid + b * 0.5, 0])
            // A colored lock on a metal plate.
            let k2 = 0.6 + 0.4 * c, front = d / 2 + b * 0.65 + 0.02
            f.box([0.21 * k2, 0.21 * k2, 0.04], at: [0, h - 0.02, front], edge: min(edge, 0.012), .metal)
            f.box([0.13 * k2, 0.13 * k2, 0.05], at: [0, h - 0.04, front + 0.03], edge: 0.015, top: 1.1, .accent)
            f.box([0.026 * k2, 0.055 * k2, 0.012], at: [0, h - 0.045, front + 0.058], .darkWood)
        case .lantern:
            let h = 2.15 * t, r = 0.055 * c, reach = 0.46
            f.lathe([[0.24 * c, 0], [0.24 * c, 0.10], [0.17 * c, 0.20], [0.10 * c, 0.24]], sides: n) { $0 == 0 ? .stone : .lightStone }
            let lean = bend * 0.16
            f.tube([[0, 0.15, 0], [-lean, h * 0.5, 0], [0, h * 0.9, 0], [reach * 0.35, h, 0], [reach + 0.06, h * 0.985, 0]], [1.3, 1, 0.95, 0.85, 0.7].map { $0 * r }, sides: max(5, n - 2)) { _ in .darkWood }
            let q = 0.15 * (0.7 + 0.3 * c), low = h * 0.985 - 0.62 * (0.75 + 0.25 * t), tall = 0.30 * (0.7 + 0.3 * t)
            f.tube([[reach, h * 0.985, 0], [reach, low + tall + 0.10, 0]], [0.014 * c, 0.014 * c], sides: 5) { _ in .metal }
            f.lathe([[q * 0.85, low - 0.05], [q * 1.15, low - 0.03], [q * 1.15, low + 0.01], [q * 0.8, low + 0.02]], at: [reach, 0, 0], sides: 6) { _ in .metal }
            f.lathe([[q * 0.78, low + 0.015], [q * 0.92, low + tall * 0.5], [q * 0.78, low + tall]], at: [reach, 0, 0], sides: 6) { _ in .glow }
            for i in 0..<6 { let a = 2 * .pi * (Double(i) + 0.5) / 6; f.tube([[reach + cos(a) * q, low, sin(a) * q], [reach + cos(a) * q, low + tall, sin(a) * q]], [0.014 * c, 0.014 * c], sides: 4) { _ in .metal } }
            f.lathe([[q * 1.3, low + tall - 0.01], [q * 1.3, low + tall + 0.02], [q * 0.45, low + tall + 0.09 + 0.09 * s.pointed], [0, low + tall + 0.14 + 0.14 * s.pointed]], at: [reach, 0, 0], sides: 6) { _ in .metal }
            cover([q * 1.9, 0.07, q * 1.9], at: [reach, low + tall + 0.09, 0])
        case .barrel:
            let h = 0.92 * (0.4 + 0.6 * t), r = 0.33 * (0.5 + 0.5 * min(1, t)), bulge = 1.15 + 0.05 * s.soft, m = max(8, n)
            // Soft looks round the rims and the hoops.
            let e = min(edge, 0.05), low: [SIMD2<Double>] = e > 0.01 ? [[r - e, 0], [r, e]] : [[r, 0]], high: [SIMD2<Double>] = e > 0.01 ? [[r, h - e], [r - e * 0.6, h]] : [[r, h]]
            let staves = low + [[r * bulge, h * 0.33], [r * bulge, h * 0.67]] + high
            f.lathe(staves + [[r * 0.84, h], [r * 0.80, h - 0.05], [0, h - 0.05]], sides: m) { $0 > staves.count - 1 ? .darkWood : .wood }
            if snow { f.lathe([[0, h - 0.06], [r * 0.95, h - 0.05], [r * 1.02, h + 0.05], [r * 0.6, h + 0.12], [0, h + 0.14]], sides: m) { _ in .snow } }
            for (y, w) in [(0.10, 1.05), (0.36, bulge), (0.64, bulge), (0.90, 1.05)] {
                let q = r * w + 0.012 * c, z = 0.035 * c
                let flat = e > 0.01 ? 0.35 : 1.0
                f.lathe([[q * 0.9, h * y - z], [q, h * y - z * flat], [q, h * y + z * flat], [q * 0.9, h * y + z]], sides: m) { _ in .metal }
            }
        case .crate:
            let a = 0.86, h = a * (0.75 + 0.25 * t), b = 0.085 * c
            f.box([a - b, h - b, a - b], at: [0, h / 2, 0], .darkWood)
            for x in [-1.0, 1.0] { for z in [-1.0, 1.0] {
                f.box([b, h, b], at: [x * (a - b) / 2, h / 2, z * (a - b) / 2], edge: edge * 0.7, .wood)
                f.box([a - 2 * b, b, b], at: [0, z > 0 ? h - b / 2 : b / 2, x * (a - b) / 2], edge: edge * 0.7, .wood)
                f.box([b, b, a - 2 * b], at: [x * (a - b) / 2, z > 0 ? h - b / 2 : b / 2, 0], edge: edge * 0.7, .wood)
            } }
            let long = simd_length(SIMD2(a - 2 * b, h - 2 * b)), angle = atan2(h - 2 * b, a - 2 * b) * 180 / .pi
            for k in 0..<4 { let spin = turn(90 * Double(k)); f.box([long * 0.96, b * 0.95, b * 0.55], at: spin.act([0, h / 2, (a - b) / 2]), edge: edge * 0.5, turn: spin * turn(angle, [0, 0, 1]), .wood) }
            cover([a * 1.02, 0.10, a * 1.02], at: [0, h + 0.03, 0])
        case .mushroom:
            for (x, z, k) in [(0.0, 0.0, 1.0), (0.42, 0.18, 0.55), (-0.30, 0.30, 0.38)] {
                let first = f.points.count, h = 0.62 * t, r = 0.44 * (0.8 + 0.2 * c)
                f.lathe([[0.17 * c, 0], [0.11 * c, h * 0.35], [0.12 * c, h]], sides: n) { _ in .light }
                f.lathe([[0.10, h - 0.02], [r * 0.95, h - 0.06], [r, h + 0.03], [r * 0.80, h + 0.20 + 0.06 * s.pointed], [r * 0.40, h + 0.32 + 0.16 * s.pointed], [0, h + 0.36 + 0.34 * s.pointed]], sides: n + 1) { $0 == 0 ? .light : .accent }
                for i in 0..<5 { let a = 1.3 * Double(i) + 0.4; f.lump([0.075, 0.03, 0.075], at: [cos(a) * r * 0.66, h + 0.245 + 0.09 * s.pointed, sin(a) * r * 0.66], rough: 0.05, detail: 0, seed: i, .light) }
                let lean = turn(dice.around(14 * bend), [1, 0, 0])
                f.move(from: first) { lean.act($0 * k) + [x, 0, z] }
            }
        case .signpost:
            let h = 1.65 * t, w = 0.12 * c
            f.box([w, h, w], at: [0, h / 2, 0], edge: edge, top: 0.9, .darkWood)
            f.lathe([[w * 0.95, h - 0.01], [w * 0.95, h + 0.03], [0, h + 0.10 + 0.10 * s.pointed]], sides: 4) { _ in .metal }
            for (i, side) in [1.0, -1.0].enumerated() {
                let y = h * (0.82 - 0.24 * Double(i)), a = 0.13 * (0.7 + 0.3 * c), long = 0.72 - 0.10 * Double(i)
                f.plate([[-0.24, -a], [long - 0.17, -a], [long, 0], [long - 0.17, a], [-0.24, a]], depth: 0.055 * c, at: [0, y, (w + 0.05 * c) / 2], turn: turn(side > 0 ? 0 : 180) * turn(6 * bend * side + dice.around(4 * bend), [0, 0, 1]), { _ in i == 0 ? .wood : .accent })
            }
            // The tip and the boards lean with the post.
            let lean = turn(3 * bend, [0, 0, 1])
            f.move { lean.act($0) }
            f.lump(P(0.24, 0.13, 0.2), at: [0.16, 0.045, 0.08], rough: 0.12, detail: 0, seed: seed, flatFoot: true, .stone, lit: .lightStone)
        case .fence:
            let h = 0.95 * t, w = 0.10 * c
            for x in [-0.85, 0.85] { f.box([w * 1.4, h * 1.08, w * 1.4], at: [x, h * 0.54, 0], edge: edge, top: 0.92, .darkWood); cover([w * 1.9, 0.09, w * 1.9], at: [x, h * 1.08 + 0.02, 0]) }
            for y in [0.32, 0.72] { f.box([1.8, w * 0.85, w * 0.6], at: [0, h * y, 0], edge: edge * 0.7, turn: turn(dice.around(3 * bend), [0, 0, 1]), .darkWood) }
            for i in 0..<5 {
                let x = -0.56 + 0.28 * Double(i), a = w * 0.85, high = h * (1 + dice.around(0.10 * bend))
                let spin = turn(dice.around(7 * bend), [0, 0, 1])
                cover([a * 1.9, 0.07, 0.12 * c], at: spin.act([0, high - 0.03, 0]) + [x, 0, w * 0.5], turn: spin)
                f.plate([[-a, 0.05], [a, 0.05], [a, high - 0.12], [0, high], [-a, high - 0.12]], depth: 0.045 * c, at: [x, 0, w * 0.5], turn: spin) { _ in .wood }
            }
        case .hut:
            let w = 2.3, d = 2.0, h = 1.45 * t, roof = (1.05 + 0.85 * s.pointed) * (0.75 + 0.25 * t), b = 0.13 * c, out = 0.34 + 0.05 * c, thick = 0.14 * c, z = d / 2
            f.box([w + 0.18, 0.30, d + 0.18], at: [0, 0.15, 0], edge: edge * 1.6, .stone)
            let first = f.points.count
            // The gable has points on its way up, so that it bends with the roof.
            let climb = [0.25, 0.5, 0.75].map { SIMD2(w / 2 * (1 - $0), h + roof * $0) }
            f.plate([[-w / 2, 0.28], [w / 2, 0.28], [w / 2, h]] + climb + [[0, h + roof]] + climb.reversed().map { [-$0.x, $0.y] } + [[-w / 2, h]], depth: d, at: .zero) { _ in .light }
            for x in [-1.0, 1.0] { for z in [-1.0, 1.0] { f.box([b, h - 0.26, b], at: [x * w / 2, (h + 0.28) / 2, z * d / 2], edge: edge, .darkWood) } }
            for z in [-1.0, 1.0] { f.box([w + b * 1.4, b, b * 1.25], at: [0, h, z * d / 2], edge: edge, .darkWood) }
            f.box([b * 0.8, roof * 0.72, b * 0.8], at: [0, h + roof * 0.36, z], edge: edge * 0.7, .darkWood)
            // Thick rows of roofing, each lying a little over the one below. The gable stands far out, so it shades the front.
            let slope = atan2(roof, w / 2), long = (w / 2 + out) / cos(slope), rows = n > 9 ? 4 : n < 7 ? 1 : 3
            for side in [-1.0, 1.0] { for row in 0..<rows {
                let k = (Double(row) + 0.5) / Double(rows), x = (w / 2 + out) * (1 - k), y = h + roof - x * tan(slope) + thick * 0.75, lift = 0.028 * c * Double(rows - 1 - row), lean = turn(-side * (slope * 180 / .pi - (rows > 1 ? 3.5 : 0)), [0, 0, 1])
                let place = P(side * x, y + 0.04 * c - lift * 0.4, 0), size = P(long / Double(rows) * 1.16, thick, d + 2 * out - 0.06 * Double(row))
                f.box(size, at: place, edge: edge * 1.3, turn: lean, .accent)
                if row < max(1, rows - 1) || rows == 1 { cover([size.x * (rows == 1 ? 0.72 : 0.80), 0.10, size.z * 0.97], at: place + lean.act([side * -0.10, thick * 0.5 + 0.02, 0]), turn: lean) }
            } }
            f.box([0.22 * c, 0.19 * c, d + 2 * out + 0.10], at: [0, h + roof + thick * 1.15, 0], edge: edge * 1.4, .darkWood)
            cover([0.25 * c, 0.09, d + 2 * out + 0.06], at: [0, h + roof + thick * 1.15 + 0.095 * c + 0.02, 0])
            // The door lies back in a deep frame below a small roof of its own.
            let door = 1.02 * (0.7 + 0.3 * t), deep = 0.20, wide = 0.33
            f.plate([[-wide, 0.28], [wide, 0.28], [wide, door], [wide * 0.5, door + 0.16], [-wide * 0.5, door + 0.16], [-wide, door]], depth: 0.08, at: [-0.42, 0, z + 0.01]) { _ in .wood }
            for x in [-1.0, 1.0] { f.box([0.12 * c, door - 0.10, deep], at: [-0.42 + x * (wide + 0.05 * c), (door + 0.38) / 2, z + deep / 2], edge: edge * 0.8, .darkWood) }
            f.box([0.80 + 0.16 * c, 0.13 * c, deep + 0.16], at: [-0.42, door + 0.20, z + deep / 2 + 0.06], edge: edge, turn: turn(12, [1, 0, 0]), .darkWood)
            cover([0.78 + 0.16 * c, 0.09, deep + 0.14], at: [-0.42, door + 0.20 + 0.09 * c, z + deep / 2 + 0.06], turn: turn(12, [1, 0, 0]))
            f.box([0.085 * c, 0.085 * c, 0.06], at: [-0.42 + wide * 0.62, 0.68, z + 0.07], edge: 0.02, .metal)
            f.box([0.98, 0.12, 0.46], at: [-0.42, 0.15, z + 0.30], edge: edge, .lightStone)
            f.box([1.10, 0.08, 0.62], at: [-0.42, 0.04, z + 0.36], edge: edge * 0.8, .stone)
            // A window with a deep frame and a ledge.
            let sill = 0.95 * (0.6 + 0.4 * t), at = 0.60
            f.box([0.46, 0.50, 0.06], at: [at, sill, z + 0.005], .glow)
            for k in 0..<4 { let spin = turn(90 * Double(k), [0, 0, 1]); f.box([0.60, 0.075 * c, 0.14], at: spin.act([0, 0.27, 0]) + [at, sill, z + 0.06], edge: edge * 0.5, turn: spin, .darkWood) }
            f.box([0.045 * c, 0.50, 0.08], at: [at, sill, z + 0.03], .darkWood)
            f.box([0.74, 0.08 * c, 0.26], at: [at, sill - 0.34, z + 0.12], edge: edge * 0.7, .wood)
            cover([0.70, 0.07, 0.20], at: [at, sill - 0.34 + 0.06 * c, z + 0.14])
            f.box([0.34 * c, 1.1 * (0.7 + 0.3 * t), 0.34 * c], at: [0.66, h + roof * 0.72, -0.45], edge: edge * 1.3, top: 0.9, .stone)
            f.box([0.42 * c, 0.12, 0.42 * c], at: [0.66, h + roof * 0.72 + 0.55 * (0.7 + 0.3 * t), -0.45], edge: edge, .lightStone)
            cover([0.40 * c, 0.09, 0.40 * c], at: [0.66, h + roof * 0.72 + 0.55 * (0.7 + 0.3 * t) + 0.09, -0.45])
            // Crooked houses grow wider toward the roof and lean to one side.
            f.move(from: first) { p in let k = max(0, p.y - 0.28) / h; return [p.x * (1 + 0.10 * bend * min(k, 1)) + bend * (0.13 * k * k + 0.05 * sin(k * 3)), p.y, p.z * (1 + 0.04 * bend * min(k, 1))] }
        case .dome:
            // A round shelter for places without trees: a shell with a ring, a lock to enter through and round windows.
            let r = 1.35, up = 1.02 * t * (1 + 0.25 * s.pointed), m = max(8, n + 2)
            f.lathe([[r * 1.10, 0], [r * 1.10, 0.18], [r * 1.02, 0.26]], sides: m) { _ in .stone }
            let steps = n > 9 ? 6 : 4
            f.lathe((0...steps).map { i in let a = .pi / 2 * Double(i) / Double(steps); return [i == steps ? 0 : r * cos(a), 0.24 + up * pow(sin(a), 1 - 0.25 * s.pointed)] }, sides: m) { _ in .light }
            f.lathe([[r * 0.97, 0.24 + up * 0.26], [r * 1.04, 0.24 + up * 0.26], [r * 1.02, 0.24 + up * 0.26 + 0.09 * c], [r * 0.93, 0.24 + up * 0.26 + 0.09 * c]], sides: m) { _ in .accent }
            f.box([0.86, 1.02 * (0.7 + 0.3 * t), 0.70], at: [0, 0.10 + 0.51 * (0.7 + 0.3 * t), r * 0.98], edge: edge * 2.2 + 0.03, .lightStone)
            f.box([0.52, 0.78 * (0.7 + 0.3 * t), 0.10], at: [0, 0.10 + 0.44 * (0.7 + 0.3 * t), r * 0.98 + 0.34], edge: edge + 0.02, .metal)
            f.box([0.30, 0.14, 0.05], at: [0, 0.10 + 0.62 * (0.7 + 0.3 * t), r * 0.98 + 0.40], edge: 0.015, .glow)
            f.box([0.80, 0.08, 0.40], at: [0, 0.04, r * 0.98 + 0.5], edge: 0.02, .stone)
            for a in [0.95, 2.19, 3.6, 5.2] {
                let q = P(cos(a), 0, sin(a)), y = 0.24 + up * 0.56, out = r * 0.80
                f.tube([q * (out - 0.10) + [0, y, 0], q * (out + 0.06) + [0, y + 0.03, 0]], [0.24, 0.24].map { $0 * (0.8 + 0.2 * c) }, sides: 8) { _ in .metal }
                f.tube([q * out + [0, y + 0.02, 0], q * (out + 0.085) + [0, y + 0.035, 0]], [0.17, 0.17].map { $0 * (0.8 + 0.2 * c) }, sides: 8) { _ in .glow }
            }
            f.lathe([[0.22 * c, 0.20 + up], [0.18 * c, 0.34 + up], [0.05 * c, 0.38 + up], [0.03 * c, 0.75 + up], [0, 0.80 + up]], sides: 6) { $0 < 2 ? .metal : .accent }
        case .antenna:
            let h = 2.3 * t, w = 0.42
            f.lathe([[0.52, 0], [0.52, 0.10], [0.30 * c, 0.22]], sides: n) { _ in .stone }
            for k in 0..<3 { let a = 2 * .pi * Double(k) / 3; f.tube([[cos(a) * w, 0.1, sin(a) * w], [0, h * 0.72, 0]], [0.040 * c, 0.030 * c], sides: 5) { _ in .metal } }
            for y in [0.25, 0.48] { let q = w * (1 - y / 0.75) + 0.02; f.lathe([[q * 0.86, h * y], [q, h * y], [q, h * y + 0.05 * c], [q * 0.86, h * y + 0.05 * c]], sides: 6) { _ in .accent } }
            let from = f.points.count
            f.lathe([[0.05, -0.03], [0.34, 0.04], [0.60, 0.22], [0.62, 0.26], [0.34, 0.10], [0, 0.04]], sides: max(8, n)) { $0 < 3 ? .lightStone : .light }
            f.tube([[0, 0.02, 0], [0, 0.40, 0]], [0.025 * c, 0.02 * c], sides: 5) { _ in .metal }
            f.lump(P(repeating: 0.075 * c), at: [0, 0.42, 0], rough: 0, detail: 0, seed: 1, .glow)
            let tip = turn(-20) * turn(48, [1, 0, 0])
            f.move(from: from) { tip.act($0) + [0, h * 0.76, 0.05] }
        case .coral:
            f.lump(P(0.52, 0.20, 0.44), at: [0, 0.07, 0], rough: 0.10, seed: seed &+ 9, flatFoot: true, .stone, lit: .lightStone, litFrom: 0.7)
            for i in 0..<5 {
                let a = 2 * .pi * (Double(i) + dice.next() * 0.5) / 5, long = dice.between(0.55, 0.95) * t, q = P(cos(a), 0, sin(a)), r = 0.085 * (0.45 + 0.55 * c), color = i % 2 == 0 ? GameSetPart.accent : .leaves
                let line = [q * 0.12 + [0, 0.10, 0], q * 0.24 + [0, 0.10 + long * 0.5, 0], q * (0.30 + 0.10 * bend) + [0, 0.10 + long, 0]]
                f.tube(line + [line[2] + [0, r * 0.8, 0]], [r * 1.25, r, r * 0.95, 0], sides: max(5, n - 2)) { _ in color }
                for side in [-1.0, 1.0] {
                    let b = P(-sin(a), 0, cos(a)) * side, m = line[1] + (line[2] - line[1]) * (side > 0 ? 0.1 : 0.5)
                    f.tube([m, m + b * 0.17 + [0, 0.10, 0], m + b * 0.21 + [0, 0.30 * t, 0], m + b * 0.21 + [0, 0.30 * t + r * 0.6, 0]], [r * 0.7, r * 0.72, r * 0.66, 0], sides: max(5, n - 3)) { _ in color }
                }
            }
        case .column:
            let h = 2.1 * t, r = 0.25 * (0.6 + 0.4 * c), m = max(6, n + 1)
            f.box([r * 3.1, 0.18, r * 3.1], at: [0, 0.09, 0], edge: edge * 1.2, .stone)
            f.lathe([[r * 1.35, 0.17], [r * 1.35, 0.27], [r * 1.05, 0.34]], sides: m) { _ in .lightStone }
            for i in 0..<3 {
                let low = 0.33 + (h - 0.33) * Double(i) / 3, from = f.points.count, k = 1 - 0.05 * Double(i)
                f.lathe([[r * k * 0.94, low], [r * k, low + 0.05], [r * k * 0.98, low + (h - 0.33) / 3 - 0.05], [r * k * 0.92, low + (h - 0.33) / 3]], sides: m) { _ in i == 1 ? .lightStone : .stone }
                let off = P(dice.around(0.07), 0, dice.around(0.07)) * bend, spin = turn(dice.around(30))
                f.move(from: from) { spin.act($0) + off }
            }
            f.lathe([[r * 0.95, h - 0.01], [r * 1.45, h + 0.12], [r * 1.45, h + 0.17]], sides: m) { _ in .lightStone }
            f.box([r * 3.2, 0.16, r * 3.2], at: [0, h + 0.24, 0], edge: edge * 1.2, turn: turn(8 * bend), .stone)
            cover([r * 3.0, 0.10, r * 3.0], at: [0, h + 0.34, 0])
            f.box([0.42, 0.24, 0.30], at: [0.62, 0.11, 0.22], edge: 0.03 + edge, turn: turn(34) * turn(8, [0, 0, 1]), .lightStone)
        }
        // Hand-made things lean a little, each to its own side. Houses have done so already.
        if self != .hut, self != .palm, bend > 0.4 {
            let way = dice.next() * 2 * .pi, k = 0.05 * bend
            f.move { [$0.x + cos(way) * k * max(0, $0.y - 0.15), $0.y, $0.z + sin(way) * k * max(0, $0.y - 0.15)] }
        }
        // Nothing sinks into the ground.
        let low = f.points.reduce(0) { min($0, $1.y) }
        if low < 0 { f.move { [$0.x, max(0, $0.y), $0.z] } }
        return f
    }
}
