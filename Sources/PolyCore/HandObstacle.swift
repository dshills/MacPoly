import Foundation
import simd

/// How far any place around a hand is from the surface of a thing, negative inside it. The distances lie on a fine grid, so asking is quick however
/// many triangles the thing has.
public struct HandObstacle: Sendable {
    typealias V = SIMD3<Double>
    static let step = 0.07, low = V(-0.35, -4.2, -2.5), counts = SIMD3<Int>(76, 84, 74), band = 0.32
    private var values: [Float]
    /// No part of the thing is near the hand.
    public let isEmpty: Bool

    /// `triangles` are three places each, in the space of the resting hand, seen from outside in counterclockwise order.
    public init(triangles: [(SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)]) {
        let n = Self.counts, h = Self.step, total = n.x * n.y * n.z, high = Self.low + V(Double(n.x - 1), Double(n.y - 1), Double(n.z - 1)) * h
        // How far, and how squarely the nearest triangle faces that place. Along an edge the squarest one knows inside from outside.
        var far = [Float](repeating: .infinity, count: total), square = [Float](repeating: 0, count: total), any = false
        for (a, b, c) in triangles {
            let lo = simd_min(simd_min(a, b), c) - V(repeating: Self.band), hi = simd_max(simd_max(a, b), c) + V(repeating: Self.band)
            if lo.x > high.x || lo.y > high.y || lo.z > high.z || hi.x < Self.low.x || hi.y < Self.low.y || hi.z < Self.low.z { continue }
            let cross = simd_cross(b - a, c - a), area = simd_length(cross)
            guard area > 1e-14 else { continue }
            let normal = cross / area
            func cell(_ v: Double, _ k: Int, _ up: Bool) -> Int { let t = (v - Self.low[k]) / h; return min(max(Int(up ? t.rounded(.up) : t.rounded(.down)), 0), n[k] - 1) }
            any = true
            for z in cell(lo.z, 2, false)...cell(hi.z, 2, true) { for y in cell(lo.y, 1, false)...cell(hi.y, 1, true) { for x in cell(lo.x, 0, false)...cell(hi.x, 0, true) {
                let p = Self.low + V(Double(x), Double(y), Double(z)) * h
                if abs(simd_dot(p - a, normal)) > Self.band { continue }
                let gap = p - Self.nearest(p, a, b, c), l = Float(simd_length(gap)), i = (z * n.y + y) * n.x + x
                if l > Float(Self.band) || l > far[i] + 1e-5 { continue }
                let way = l > 1e-7 ? Float(simd_dot(gap, normal)) / l : 1
                if l < far[i] - 1e-5 || abs(way) > abs(square[i]) { far[i] = min(l, far[i]); square[i] = way }
            } } }
        }
        isEmpty = !any
        values = (0..<total).map { far[$0].isFinite ? (square[$0] < 0 ? -far[$0] : far[$0]) : .infinity }
        guard any else { return }
        // Further away the distance grows from cell to cell, on the same side of the surface.
        let s = Float(h), strides = [1, n.x, n.x * n.y]
        for _ in 0..<2 { for back in [false, true] {
            for zi in 0..<n.z { let z = back ? n.z - 1 - zi : zi
                for yi in 0..<n.y { let y = back ? n.y - 1 - yi : yi
                    for xi in 0..<n.x { let x = back ? n.x - 1 - xi : xi, i = (z * n.y + y) * n.x + x
                        if far[i].isFinite { continue }
                        for k in 0..<3 {
                            let at = [x, y, z][k], other = back ? at + 1 : at - 1
                            guard other >= 0, other < n[k] else { continue }
                            let v = values[back ? i + strides[k] : i - strides[k]]
                            if v.isFinite, abs(v) + s < abs(values[i]) { values[i] = v < 0 ? v - s : v + s }
                        }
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
