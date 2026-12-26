import Foundation
import simd

/// How far any place around a hand is from the surface of a thing, negative inside it. The distances lie on a fine grid, so asking is quick however
/// many triangles the thing has.
public struct HandObstacle: Sendable {
    typealias V = SIMD3<Double>
    static let step = 0.07, low = V(-0.35, -4.2, -2.5), counts = SIMD3<Int>(76, 84, 74), band = 0.32
    private let values: [Float]
    /// No part of the thing is near the hand.
    public let isEmpty: Bool

    public typealias Triangle = (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)

    /// `triangles` are three places each, in the space of the resting hand, seen from outside in counterclockwise order.
    public init(triangles: [Triangle]) { self.init(shells: Self.shells(triangles)) }

    /// The separate surfaces among the triangles. Things are often made of parts that reach into each other, such as leather wound around a handle.
    /// Each part has an inside of its own, and what is inside any of them is inside the thing.
    public static func shells(_ triangles: [Triangle]) -> [[Triangle]] {
        guard let first = triangles.first else { return [] }
        var low = first.0, high = first.0
        for t in triangles { for p in [t.0, t.1, t.2] { low = simd_min(low, p); high = simd_max(high, p) } }
        let fine = max((high - low).max(), 1e-12) * 1e-6
        var known = [SIMD3<Int64>: Int](), leader = [Int]()
        func top(_ i: Int) -> Int { var i = i; while leader[i] != i { leader[i] = leader[leader[i]]; i = leader[i] }; return i }
        func index(_ p: V) -> Int {
            let q = (p - low) / fine, key = SIMD3(Int64(q.x.rounded()), Int64(q.y.rounded()), Int64(q.z.rounded()))
            if let i = known[key] { return i }
            known[key] = leader.count
            leader.append(leader.count)
            return leader.count - 1
        }
        let starts = triangles.map { t in
            let a = index(t.0), b = index(t.1), c = index(t.2)
            leader[top(b)] = top(a)
            leader[top(c)] = top(a)
            return a
        }
        var result = [[Triangle]](), place = [Int: Int]()
        for (t, start) in zip(triangles, starts) {
            let whole = top(start)
            if let i = place[whole] { result[i].append(t) } else { place[whole] = result.count; result.append([t]) }
        }
        return result
    }

    public init(shells: [[Triangle]]) {
        let n = Self.counts, total = n.x * n.y * n.z
        var values = [Float](repeating: .infinity, count: total), any = false
        for shell in shells { if Self.feel(shell, into: &values) { any = true } }
        isEmpty = !any
        if any { Self.spread(&values, from: .zero, to: n &- 1, isFixed: values.map(\.isFinite)) }
        self.values = values
    }

    private static func cell(_ v: Double, _ k: Int, _ up: Bool) -> Int { let t = (v - low[k]) / step; return min(max(Int(up ? t.rounded(.up) : t.rounded(.down)), 0), counts[k] - 1) }

    /// Lays one surface into the grid. Where several overlap, the deepest counts.
    private static func feel(_ triangles: [Triangle], into values: inout [Float]) -> Bool {
        let n = counts, high = low + V(Double(n.x - 1), Double(n.y - 1), Double(n.z - 1)) * step
        var a = V(repeating: .infinity), b = -a, close = [Triangle]()
        for t in triangles {
            let lo = simd_min(simd_min(t.0, t.1), t.2) - V(repeating: band), hi = simd_max(simd_max(t.0, t.1), t.2) + V(repeating: band)
            if lo.x > high.x || lo.y > high.y || lo.z > high.z || hi.x < low.x || hi.y < low.y || hi.z < low.z { continue }
            a = simd_min(a, lo)
            b = simd_max(b, hi)
            close.append(t)
        }
        guard !close.isEmpty else { return false }
        // Only the part of the grid around this surface.
        let from = SIMD3(cell(a.x, 0, false), cell(a.y, 1, false), cell(a.z, 2, false)), to = SIMD3(cell(b.x, 0, true), cell(b.y, 1, true), cell(b.z, 2, true))
        let m = to &- from &+ 1, total = m.x * m.y * m.z
        // How far, and how squarely the nearest triangle faces that place. Along an edge the squarest one knows inside from outside.
        struct Patch: Sendable {
            let a, b, c, normal: V
            let x, y, z: ClosedRange<Int>
        }
        let patches = close.compactMap { a, b, c -> Patch? in
            let lo = simd_min(simd_min(a, b), c) - V(repeating: band), hi = simd_max(simd_max(a, b), c) + V(repeating: band)
            let cross = simd_cross(b - a, c - a), area = simd_length(cross)
            guard area > 1e-14 else { return nil }
            return Patch(a: a, b: b, c: c, normal: cross / area,
                         x: cell(lo.x, 0, false)...cell(hi.x, 0, true),
                         y: cell(lo.y, 1, false)...cell(hi.y, 1, true),
                         z: cell(lo.z, 2, false)...cell(hi.z, 2, true))
        }
        guard !patches.isEmpty else { return false }
        var far = [Float](repeating: .infinity, count: total), square = [Float](repeating: 0, count: total)
        // Workers own disjoint slices, visiting triangles in their original
        // order so ties on shared edges keep the exact same signed distance.
        let slices = total < 16_384 ? 1 : min(12, m.z)
        far.withUnsafeMutableBufferPointer { distances in
            square.withUnsafeMutableBufferPointer { signs in
                nonisolated(unsafe) let distances = distances
                nonisolated(unsafe) let signs = signs
                let raster: @Sendable (Int) -> Void = { slice in
                    let start = from.z + m.z * slice / slices, end = from.z + m.z * (slice + 1) / slices
                    for patch in patches {
                        let first = max(start, patch.z.lowerBound), last = min(end - 1, patch.z.upperBound)
                        guard first <= last else { continue }
                        for z in first...last { for y in patch.y {
                            let offset = ((z - from.z) * m.y + y - from.y) * m.x - from.x
                            for x in patch.x {
                                let p = low + V(Double(x), Double(y), Double(z)) * step
                                if abs(simd_dot(p - patch.a, patch.normal)) > band { continue }
                                let gap = p - nearest(p, patch.a, patch.b, patch.c), l = Float(simd_length(gap)), i = offset + x
                                if l > Float(band) || l > distances[i] + 1e-5 { continue }
                                let way = l > 1e-7 ? Float(simd_dot(gap, patch.normal)) / l : 1
                                if l < distances[i] - 1e-5 || abs(way) > abs(signs[i]) {
                                    distances[i] = min(l, distances[i])
                                    signs[i] = way
                                }
                            }
                        } }
                    }
                }
                if slices == 1 { raster(0) }
                else { DispatchQueue.concurrentPerform(iterations: slices, execute: raster) }
            }
        }
        var own = (0..<total).map { far[$0].isFinite ? (square[$0] < 0 ? -far[$0] : far[$0]) : Float.infinity }
        spread(&own, from: .zero, to: m &- 1, isFixed: far.map(\.isFinite))
        for z in 0..<m.z { for y in 0..<m.y { for x in 0..<m.x {
            let i = (z * m.y + y) * m.x + x, w = ((z + from.z) * n.y + y + from.y) * n.x + x + from.x
            // What is far outside this surface says nothing about the others.
            if far[i].isFinite || own[i] < 0 { values[w] = min(values[w], own[i]) }
        } } }
        return true
    }

    /// Further away the distance grows from cell to cell, on the same side of the surface.
    private static func spread(_ values: inout [Float], from: SIMD3<Int>, to: SIMD3<Int>, isFixed: [Bool]) {
        let n = to &- from &+ 1, s = Float(step)
        // The sweeps are ordered. In each pass the same three neighbors
        // precede every interior cell. Keep x, y, z priority on ties.
        @inline(__always) func closer(_ old: Float, _ v: Float) -> Float {
            if v.isFinite, abs(v) + s < abs(old) { return v < 0 ? v - s : v + s }
            return old
        }
        for _ in 0..<2 { for back in [false, true] {
            let dx = back ? 1 : -1, dy = dx * n.x, dz = dy * n.y
            var i = back ? values.count - 1 : 0
            for z in 0..<n.z {
                for y in 0..<n.y {
                    for x in 0..<n.x {
                        if !isFixed[i] {
                            var v = values[i]
                            if x > 0 { v = closer(v, values[i + dx]) }
                            if y > 0 { v = closer(v, values[i + dy]) }
                            if z > 0 { v = closer(v, values[i + dz]) }
                            values[i] = v
                        }
                        i -= dx
                    }
                }
            }
        } }
    }

    public func distance(_ p: SIMD3<Double>) -> Double {
        let n = Self.counts, q = simd_clamp((p - Self.low) / Self.step, .zero, V(Double(n.x) - 1.001, Double(n.y) - 1.001, Double(n.z) - 1.001))
        let x = Int(q.x), y = Int(q.y), z = Int(q.z), f = SIMD3<Float>(q - V(Double(x), Double(y), Double(z)))
        func at(_ i: Int, _ j: Int, _ k: Int) -> Float { let v = values[((z + k) * n.y + y + j) * n.x + x + i]; return v.isFinite ? v : 9 }
        func row(_ j: Int, _ k: Int) -> Float { at(0, j, k) * (1 - f.x) + at(1, j, k) * f.x }
        let near = (row(0, 0) * (1 - f.y) + row(1, 0) * f.y) * (1 - f.z) + (row(0, 1) * (1 - f.y) + row(1, 1) * f.y) * f.z
        return Double(near)
    }


    static func nearest(_ p: V, _ a: V, _ b: V, _ c: V) -> V {
        let ab = b - a, ac = c - a, ap = p - a, d1 = simd_dot(ab, ap), d2 = simd_dot(ac, ap)
        if d1 <= 0, d2 <= 0 { return a }
        let bp = p - b, d3 = simd_dot(ab, bp), d4 = simd_dot(ac, bp)
        if d3 >= 0, d4 <= d3 { return b }
        let vc = d1 * d4 - d3 * d2
        if vc <= 0, d1 >= 0, d3 <= 0 { return a + ab * (d1 / (d1 - d3)) }
        let cp = p - c, d5 = simd_dot(ab, cp), d6 = simd_dot(ac, cp)
        if d6 >= 0, d5 <= d6 { return c }
        let vb = d5 * d2 - d1 * d6
        if vb <= 0, d2 >= 0, d6 <= 0 { return a + ac * (d2 / (d2 - d6)) }
        let va = d3 * d6 - d5 * d4
        if va <= 0, d4 - d3 >= 0, d5 - d6 >= 0 { return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6))) }
        let whole = va + vb + vc
        return a + ab * (vb / whole) + ac * (vc / whole)
    }
}
