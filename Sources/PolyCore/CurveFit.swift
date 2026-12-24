import Foundation
import simd

/// Turns a freehand stroke into few Bézier points (after Schneider, Graphics Gems, 1990).
public enum CurveFit {
    public static let sampleLimit = 20_000

    /// Every sample ends up within `tolerance` of the curve. Turns sharper than `cornerDegrees` stay corners.
    /// Sample radii become point radii, so pen pressure survives. Tolerance is in the units of the samples.
    public static func bezier(_ samples: [CurvePoint], tolerance: Double, cornerDegrees: Double) throws -> [CurvePoint] {
        guard tolerance.isFinite, tolerance > 0, cornerDegrees.isFinite, (0...180).contains(cornerDegrees) else {
            throw PolyCoreError.invalidOperation("Use a fitting tolerance above zero and a corner angle from 0 to 180 degrees.")
        }
        guard samples.count <= sampleLimit else {
            throw PolyCoreError.invalidOperation("This stroke has more than \(sampleLimit) samples. Draw it in shorter strokes.")
        }
        guard samples.allSatisfy({ $0.position.isFinite && $0.radius.isFinite && $0.radius > 0 && $0.tilt.isFinite }) else {
            throw PolyCoreError.invalidOperation("The stroke has a point or a radius that is not a number.")
        }
        // Repeated samples have no direction.
        var kept: [CurvePoint] = []
        for sample in samples where kept.last.map({ simd_distance($0.position, sample.position) > tolerance * 1e-4 }) ?? true { kept.append(sample) }
        if kept.count > 2, let end = samples.last, simd_distance(kept[kept.count - 1].position, end.position) > 0 { kept[kept.count - 1] = end }
        guard kept.count >= 2 else { throw PolyCoreError.invalidOperation("The stroke is too short. Draw a longer line.") }

        var fit = Fit(points: kept.map(\.position), radii: kept.map(\.radius), tolerance: tolerance)
        let corners = fit.corners(degrees: cornerDegrees)
        for (a, b) in zip(corners, corners.dropFirst()) { fit.run(from: a, to: b) }
        guard fit.pieces.count < 4096 else {
            throw PolyCoreError.invalidOperation("The stroke needs more than 4096 points. Use a larger tolerance or a shorter stroke.")
        }
        let sharp = Set(corners)
        func point(_ i: Int, _ incoming: SIMD3<Double>?, _ outgoing: SIMD3<Double>?) -> CurvePoint {
            let kind: CurveHandle = sharp.contains(i) ? .free : .aligned
            return CurvePoint(kept[i].position, incoming: incoming, outgoing: outgoing, radius: kept[i].radius, tilt: kept[i].tilt,
                              incomingKind: kind, outgoingKind: kind)
        }
        var result = [point(0, nil, fit.pieces[0].c)]
        for (i, piece) in fit.pieces.enumerated() {
            result.append(point(piece.end, piece.d, i + 1 < fit.pieces.count ? fit.pieces[i + 1].c : nil))
        }
        return result
    }

    private struct Piece { let end: Int; let c: SIMD3<Double>; let d: SIMD3<Double> }

    private struct Fit {
        let points: [SIMD3<Double>]
        let radii: [Double]
        let tolerance: Double
        let along: [Double]
        var pieces: [Piece] = []

        init(points: [SIMD3<Double>], radii: [Double], tolerance: Double) {
            self.points = points
            self.radii = radii
            self.tolerance = tolerance
            var sum = 0.0
            along = points.indices.map { i in
                if i > 0 { sum += simd_distance(points[i], points[i - 1]) }
                return sum
            }
        }

        /// First and last sample, and every sharp turn between them. Directions are taken over a few tolerances,
        /// so that the shake of a hand is not a corner.
        func corners(degrees: Double) -> [Int] {
            let reach = tolerance * 3, last = points.count - 1
            guard last > 1 else { return [0, last] }
            var turns = [Double](repeating: 0, count: points.count)
            var a = 0, b = 0
            for i in 1..<last {
                while a + 1 < i, along[i] - along[a + 1] >= reach { a += 1 }
                b = max(b, i + 1)
                while b < last, along[b] - along[i] < reach { b += 1 }
                // Too close to an end to tell.
                guard along[i] - along[a] >= reach / 2, along[b] - along[i] >= reach / 2 else { continue }
                let u = simd_normalize(points[i] - points[a]), v = simd_normalize(points[b] - points[i])
                turns[i] = acos(min(1, max(-1, simd_dot(u, v)))) * 180 / .pi
            }
            var found = [0]
            let order = (1..<last).filter { turns[$0] > degrees }.sorted { (turns[$0], -$0) > (turns[$1], -$1) }
            // The sharpest sample stands for its neighbourhood.
            for i in order where found.allSatisfy({ $0 == 0 || abs(along[$0] - along[i]) >= reach }) { found.append(i) }
            return found.sorted() + [last]
        }

        mutating func run(from: Int, to: Int) {
            // The first part is taken from the end of the list.
            var open = [(from, to, direction(at: from, toward: to), direction(at: to, toward: from))]
            // Past the limit the stroke is refused, so stop working on it.
            while pieces.count < 4096, let (a, b, u, v) = open.popLast() {
                if b - a == 1 {
                    let reach = simd_distance(points[a], points[b]) / 3
                    pieces.append(Piece(end: b, c: points[a] + u * reach, d: points[b] + v * reach))
                    continue
                }
                let (piece, worst) = fitted(a, b, u, v)
                if let piece { pieces.append(piece); continue }
                let across = simd_normalize(centre(worst, a, b))
                open.append((worst, b, across, v))
                open.append((a, worst, u, -across))
            }
        }

        private func direction(at i: Int, toward j: Int) -> SIMD3<Double> {
            let step = j > i ? 1 : -1
            var k = i + step
            while k != j, abs(along[k] - along[i]) < tolerance { k += step }
            let way = points[k] - points[i]
            return simd_length(way) > 0 ? simd_normalize(way) : simd_normalize(points[i + step] - points[i])
        }

        private func centre(_ i: Int, _ first: Int, _ last: Int) -> SIMD3<Double> {
            var a = i - 1, b = i + 1
            while a > first, along[i] - along[a] < tolerance { a -= 1 }
            while b < last, along[b] - along[i] < tolerance { b += 1 }
            let way = points[b] - points[a]
            return simd_length(way) > 0 ? way : points[i] - points[i - 1]
        }

        private func fitted(_ a: Int, _ b: Int, _ u: SIMD3<Double>, _ v: SIMD3<Double>) -> (Piece?, Int) {
            let p = points[a], q = points[b], length = along[b] - along[a], chord = simd_distance(p, q)
            var times = (a...b).map { (along[$0] - along[a]) / length }
            var worst = (a + b) / 2, before = Double.infinity
            for _ in 0..<8 {
                var m00 = 0.0, m01 = 0.0, m11 = 0.0, r0 = 0.0, r1 = 0.0
                for (k, t) in times.enumerated() {
                    let s = 1 - t, b1 = 3 * t * s * s, b2 = 3 * t * t * s
                    let x = u * b1, y = v * b2
                    let rest = points[a + k] - p * (s * s * s + b1) - q * (t * t * t + b2)
                    m00 += simd_dot(x, x); m01 += simd_dot(x, y); m11 += simd_dot(y, y)
                    r0 += simd_dot(x, rest); r1 += simd_dot(y, rest)
                }
                let det = m00 * m11 - m01 * m01
                var alpha = (r0 * m11 - r1 * m01) / det, beta = (m00 * r1 - m01 * r0) / det
                // Handles that point backwards or reach far past the samples make loops.
                if !(alpha > 1e-6 * length && alpha < length * 1.5 && beta > 1e-6 * length && beta < length * 1.5) {
                    alpha = max(chord, length * 1e-3) / 3
                    beta = alpha
                }
                let c = p + u * alpha, d = q + v * beta
                var most = 0.0
                for (k, t) in times.enumerated().dropFirst().dropLast() {
                    let s = 1 - t
                    let at = p * (s * s * s) + c * (3 * t * s * s) + d * (3 * t * t * s) + q * (t * t * t)
                    let size = radii[a] * s + radii[b] * t
                    let far = simd_distance_squared(at, points[a + k]) / (tolerance * tolerance)
                    let thick = abs(size - radii[a + k]) / (0.15 * max(size, radii[a + k]))
                    let error = max(far, thick * thick)
                    if error > most { most = error; worst = a + k }
                }
                if most <= 1 { return (Piece(end: b, c: c, d: d), worst) }
                guard most < before * 0.95, most < 64 else { break }
                before = most
                // Move every sample to the nearest place on this curve, then try again.
                for k in 1..<(times.count - 1) {
                    let t = times[k], s = 1 - t, x = points[a + k]
                    let at = p * (s * s * s) + c * (3 * t * s * s) + d * (3 * t * t * s) + q * (t * t * t) - x
                    let slope = ((c - p) * (s * s) + (d - c) * (2 * s * t) + (q - d) * (t * t)) * 3
                    let bend = ((d - c * 2 + p) * s + (q - d * 2 + c) * t) * 6
                    let under = simd_dot(slope, slope) + simd_dot(at, bend)
                    if abs(under) > 1e-18 { times[k] = min(1, max(0, t - simd_dot(at, slope) / under)) }
                }
            }
            return (nil, worst)
        }
    }
}
