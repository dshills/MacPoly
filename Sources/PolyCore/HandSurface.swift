import Foundation
import simd

/// The surface of the hand: a cage of clean loops that is made finer by the same rule as the rest of a body, and the forms that lie on top of it.
extension HandModel {
    /// Bone 0 is the hand itself, and 1 + 3 f + k is joint k of finger f. -1 is the forearm.
    public typealias Shares = [(bone: Int, share: Double)]

    /// Adds the hand to a cage. `add` takes a place in the hand's space with its bones. `arm` is the open ring that the hand continues: twelve points,
    /// low at the back first, along the palm to the front, and back over the top.
    func build(_ arm: [Int], wrist wide: Double, add: (V, Shares) -> Int, quad: (Int, Int, Int, Int) -> Void) {
        let s = look.size
        func wall(_ a: [Int], _ b: [Int], skip: Set<Int> = []) { for k in a.indices where !skip.contains(k) { let n = (k + 1) % a.count; quad(a[k], a[n], b[n], b[k]) } }
        func bone(_ f: Int, _ k: Int) -> Int { 1 + 3 * f + k }
        let columns = [-1.0, -0.5, 0, 0.5, 1]
        /// Five points across the palm, one at the front edge, five back over the top and one at the back edge.
        func flat(_ x: (Double) -> Double, wide: Double, thick: Double, drop: (Double) -> Double = { _ in 0 }, edge: Double = 1.13, shift: Double = 0, _ shares: (Double) -> Shares) -> [Int] {
            func at(_ c: Double, _ y: Double) -> Int { add(V(x(c), y * thick + drop(c), c * wide + shift) * s, shares(c)) }
            return columns.map { at($0, abs($0) == 1 ? -0.80 : -1) } + [at(edge, 0)] + columns.reversed().map { at($0, abs($0) == 1 ? 0.80 : 1) } + [at(-edge, 0)]
        }
        let arch = { (c: Double) in 0.055 - 0.12 * (c + 0.15) * (c + 0.15) }
        let ring0 = flat({ _ in 0.04 }, wide: wide, thick: wide * 0.76) { _ in [(-1, 0.45), (0, 0.55)] }
        let heel = flat({ _ in 0.42 }, wide: 0.68, thick: 0.42, shift: 0.02) { c in c < 1 ? [(-1, 0.05), (0, 0.95 - (c == 0.5 ? 0.08 : 0)), (1, c == 0.5 ? 0.08 : 0)] : [(-1, 0.05), (0, 0.67), (1, 0.28)] }
        let mid = flat({ _ in 1.22 }, wide: 0.86, thick: 0.40, drop: { arch($0) * 0.6 }) { c in c < 0.5 ? [(0, 1)] : c < 1 ? [(0, 0.92), (1, 0.08)] : [(0, 0.72), (1, 0.28)] }
        wall(arm, ring0); wall(ring0, heel); wall(heel, mid, skip: [4, 5])
        // A column between two fingers belongs to both of them.
        func owners(_ c: Double, _ own: Double) -> Shares {
            let i = Int((c + 1) * 2 + 0.5) // 0 is the back edge
            let fingers = [[4], [4, 3], [3, 2], [2, 1], [1]][i]
            return [(0, 1 - own)] + fingers.map { (bone($0, 0), own / Double(fingers.count)) }
        }
        func knuckle(_ c: Double) -> Double { let z = c * 0.86; return simd_mix(chains[4].points[0].x, chains[2].points[0].x, min(1, (z + 0.605) / 0.82)) / s - (c == 1 ? 0.03 : 0) }
        let before = flat({ knuckle($0) - 0.26 }, wide: 0.90, thick: 0.375, drop: arch) { owners($0, 0.10) }
        let over = flat({ knuckle($0) + 0.04 }, wide: 0.905, thick: 0.345, drop: arch) { owners($0, 0.46) }
        wall(mid, before); wall(before, over)
        // The webs: the row where the fingers part. It lies further out on the side of the palm.
        func fork(_ c: Double) -> Double { let i = Int((c + 1) * 2 + 0.5), l = [chains[4], chains[4], chains[3], chains[1], chains[1]][i].length(0) / s; return knuckle(c) + l * 0.44 }
        let web = columns.map { c in add(V(fork(c) + 0.04, arch(c) - 0.02, c * 0.93) * s, owners(c, 0.86)) }
        let low = columns.map { c in add(V(fork(c) + 0.07, arch(c) - 0.27, c * (abs(c) == 1 ? 0.88 : 0.91)) * s, owners(c, 0.86)) }
        let high = columns.map { c in add(V(fork(c) - 0.12, arch(c) + (abs(c) == 1 ? 0.20 : 0.17), c * (abs(c) == 1 ? 0.87 : 0.90)) * s, owners(c, 0.78)) }
        wall(over, low + [web[4]] + high.reversed() + [web[0]])

        /// Rings of six around a finger, from its first free ring to the tip.
        func tube(_ f: Int, _ start: [Int], _ order: [(Double, Double)], _ rings: [(k: Int, t: Double, grow: Double, shares: Shares)]) {
            let chain = chains[f]
            var last = start
            for ring in rings {
                let k = ring.k, from = chain.points[k], to = chain.points[k + 1]
                var m = chain.frame(k)
                if f == 0 { let x = chain.way(k), y = simd_normalize(V(0, 1, 0) - x * x.y); m = simd_double3x3(columns: (x, y, simd_cross(x, y))) }
                // The cage has to be wider than the surface that comes out of it.
                let radius = simd_mix(chain.radii[k], chain.radii[k + 1], min(max(ring.t, 0), 1)) * ring.grow * 1.17
                let c = from + (to - from) * ring.t
                let next = order.map { y, z in add(c + (m.columns.1 * y + m.columns.2 * z) * radius, ring.shares) }
                wall(last, next)
                last = next
            }
            quad(last[0], last[1], last[2], last[5])
            quad(last[5], last[2], last[3], last[4])
        }
        func rings(_ f: Int, first: [(Double, Double, Shares)]) -> [(k: Int, t: Double, grow: Double, shares: Shares)] {
            let c = chains[f], a = bone(f, 0), b = bone(f, 1), e = bone(f, 2), near = { (k: Int, r: Double) in c.radii[r < 0 ? k + 1 : k] * abs(r) / c.length(k) }
            var list = first.map { (k: 0, t: $0.0, grow: $0.1, shares: $0.2) }
            list += [(0, 1 - near(0, -0.95), 0.99, [(a, 0.95), (b, 0.05)]), (1, 0, 1.03, [(a, 0.5), (b, 0.5)]), (1, near(1, 0.95), 0.99, [(a, 0.05), (b, 0.95)]),
                     (1, 1 - near(1, -0.80), 0.98, [(b, 0.95), (e, 0.05)]), (2, 0, 1.02, [(b, 0.5), (e, 0.5)]), (2, near(2, 0.80), 1.0, [(b, 0.05), (e, 0.95)]),
                     (2, 0.66, 1.05, [(e, 1)]), (2, 0.93, 0.86, [(e, 1)]), (2, 1.05, 0.42, [(e, 1)])]
            return list
        }
        for i in 0..<4 {
            let f = 4 - i, c = chains[f]
            // Low back, low front, front edge, high front, high back, back edge.
            tube(f, [low[i], low[i + 1], web[i + 1], high[i + 1], high[i], web[i]], [(-0.87, -0.5), (-0.87, 0.5), (0, 1), (0.87, 0.5), (0.87, -0.5), (0, -1)],
                 rings(f, first: [(max(0.62, 0.44 + 0.9 * c.radii[1] / c.length(0)), 1.0, [(bone(f, 0), 1)])]))
        }
        // The thumb grows out of the opening at the front of the palm.
        tube(0, [heel[4], heel[5], heel[6], mid[6], mid[5], mid[4]], [(-0.87, 0.5), (0, 1), (0.87, 0.5), (0.87, -0.5), (0, -1), (-0.87, -0.5)],
             rings(0, first: [(0.62, 1.06, [(0, 0.30), (bone(0, 0), 0.70)])]))
    }

    /// The forms that a finer surface shows: knuckles, sinews, the balls of the palm, the hollow between them, the pads and folds of the fingers.
    func formed(_ p: V, normal n: V) -> V {
        let s = look.size, k = look.knuckles, q = p / s
        func bump(_ c: V, _ r: V) -> Double { let d = (q - c) / r; return exp(-simd_dot(d, d)) }
        var move = 0.0
        let back = min(max(n.y * 1.6, 0), 1), under = min(max(-n.y * 1.6, 0), 1)
        for f in 1...4 {
            let c = chains[f], joint = c.points[0] / s, r = c.radii[0] / s
            move += 0.085 * k * back * bump(joint + V(-0.02, r, 0), [0.21, 0.3, 0.155])
            let along = V(0.55, r, joint.z * 0.35), way = joint + V(0, r, 0) - along, t = min(max(simd_dot(q - along, way) / simd_dot(way, way), 0), 1), gap = q - along - way * t
            move += 0.020 * k * back * exp(-(gap.z * gap.z) / 0.004) * sin(t * .pi)
        }
        for f in 1...3 { let m = (chains[f].points[0] + chains[f + 1].points[0]) / (2 * s); move -= 0.052 * k * back * bump(m + V(0.03, 0.22, 0), [0.24, 0.3, 0.09]) }
        for f in 0...4 {
            let c = chains[f]
            for j in 1...2 {
                let m = c.frame(j), d = p - c.points[j], r = c.radii[j], x = simd_dot(d, m.columns.0) / r, y = simd_dot(d, m.columns.1) / r, z = simd_dot(d, m.columns.2) / r
                if abs(x) > 3 || abs(y) > 2 || abs(z) > 2 { continue }
                if y > 0 { move += r / s * (j == 1 ? 0.07 : 0.03) * k * exp(-x * x * 1.6 - z * z * 1.4) } // the joint's back
                else { move -= r / s * 0.05 * k * exp(-x * x * 9) * min(1, -y * 1.5) }                     // the fold inside it
            }
            let m = c.frame(2), r = c.radii[2], d = p - (c.points[2] + (c.points[3] - c.points[2]) * 0.62)
            let x = simd_dot(d, m.columns.0) / r, y = simd_dot(d, m.columns.1) / r, z = simd_dot(d, m.columns.2) / r
            if abs(x) < 3, abs(y) < 2, abs(z) < 2 { move += r / s * (y < 0 ? 0.13 : -0.10) * exp(-x * x * 0.8 - z * z * 1.2) } // the pad, and the bed of the nail
        }
        // The ball of the thumb, the edge of the palm and the hollow between them.
        move += under * (0.13 * bump([0.88, -0.34, 0.52], [0.52, 0.5, 0.34]) + 0.075 * bump([0.78, -0.34, -0.56], [0.62, 0.5, 0.26]) - 0.085 * bump([1.24, -0.34, -0.06], [0.42, 0.5, 0.30]))
        return p + n * (move * s)
    }

    /// A nail as a thin curved plate on the back of a fingertip: points, quads, and the bone that carries it. `skin` says how far it is from a place inside
    /// the finger to the skin, in a direction. The nail lies on that skin, so its outline is its own and not where two surfaces happen to cross.
    func nail(_ finger: Finger, _ fine: Int, on skin: (_ from: V, _ way: V) -> Double?) -> (points: [V], faces: [[Int]], bone: Int) {
        let c = self[finger], m = c.frame(2), l = c.length(2), r = c.radii[2] * (finger == .thumb ? 0.92 : 0.95), cols = fine < 2 ? 4 : 4 + 2 * fine, rows = 4 + 2 * fine
        let from = l * 0.40, to = l + c.radii[3] * (0.36 + 0.26 * look.nails), last = l * 0.86, wide = 0.88
        // On a short thick finger the round ends take no more than half of the nail's length.
        let round = r * min(1, (to - from) * 0.5 / (r * 0.85))
        func way(_ a: Double) -> V { m.columns.1 * cos(a) + m.columns.2 * sin(a) }
        func height(_ x: Double, _ a: Double) -> Double {
            let usual = simd_mix(r, c.radii[3] * 0.98, min(1, x / l)) * 0.94
            return skin(c.points[2] + m.columns.0 * x, way(a)).map { min(max($0, usual * 0.7), usual * 1.35) } ?? usual
        }
        var tall = [Double](), place = [(x: Double, a: Double)]()
        for i in 0...rows {
            let even = Double(i) / Double(rows), t = even * 0.6 + (1 - cos(even * .pi)) * 0.2
            for j in 0...cols {
                // Closer together at the edges, where the outline bends. Round at the root and rounder at the free edge.
                let s = sin((Double(j) / Double(cols) - 0.5) * .pi), bow = 1 - (1 - 0.93 * s * s).squareRoot()
                let x = from + round * 0.52 * bow + (to - from - round * (0.52 + 0.64) * bow) * t, a = s * wide * (1 - 0.20 * pow(1 - t, 3) + 0.06 * t * t)
                place.append((x, a))
                // Past the pad the nail goes on as it began, a little downward, and never into the finger.
                let on = height(min(x, last), a), over = max(0, x - last)
                tall.append(over > 0 ? max(on - over * 0.20, x < l ? height(x, a) : 0) : on)
            }
        }
        let n = cols + 1, all = n * (rows + 1)
        // The facets of the skin do not show through.
        for _ in 0..<2 {
            let old = tall
            for i in 0...rows { for j in 0...cols {
                let near = [(i - 1, j), (i + 1, j), (i, j - 1), (i, j + 1)].filter { (0...rows).contains($0.0) && (0...cols).contains($0.1) }.map { old[$0.0 * n + $0.1] }
                tall[i * n + j] = max(old[i * n + j], (old[i * n + j] + near.reduce(0, +) / Double(near.count)) / 2)
            } }
        }
        var points = [V](), faces = [[Int]]()
        for layer in 0..<2 {
            for i in 0...rows { for j in 0...cols {
                let k = i * n + j, (x, a) = place[k], v = Double(i) / Double(rows) * 2 - 1, s = Double(j) / Double(cols) * 2 - 1, inner = (1 - pow(v, 4)) * (1 - pow(s, 4))
                let h = tall[k] + r * (layer == 0 ? 0.035 + 0.055 * inner : -0.12)
                points.append(c.points[2] + m.columns.0 * x + way(a) * h)
            } }
        }
        for i in 0..<rows { for j in 0..<cols { let a = i * n + j; faces.append([a, a + 1, a + n + 1, a + n]); faces.append([all + a, all + a + n, all + a + n + 1, all + a + 1]) } }
        var rim = (0..<cols).map { $0 }
        rim += (0..<rows).map { $0 * n + cols }
        rim += (0..<cols).map { rows * n + cols - $0 }
        rim += (0..<rows).map { (rows - $0) * n }
        for i in rim.indices { let a = rim[i], b = rim[(i + 1) % rim.count]; faces.append([b, a, all + a, all + b]) }
        return (points, faces, 1 + 3 * finger.rawValue + 2)
    }
}
