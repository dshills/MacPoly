import Foundation
import simd

/// A smooth curve that is measured by its length.
struct HairCurve {
    private let points: [SIMD3<Double>], marks: [Double]
    let length: Double

    init(_ guide: [SIMD3<Double>]) {
        let fine = GroomShape.resampled(guide, max(24, guide.count * 8))
        var sum = 0.0, marks = [0.0]
        for (a, b) in zip(fine, fine.dropFirst()) { sum += simd_distance(a, b); marks.append(sum) }
        (points, self.marks, length) = (fine, marks, sum)
    }

    func at(_ share: Double) -> SIMD3<Double> {
        let far = min(max(share, 0), 1) * length
        var low = 0, high = points.count - 1
        while high - low > 1 { let mid = (low + high) / 2; if marks[mid] <= far { low = mid } else { high = mid } }
        let gap = marks[high] - marks[low], t = gap > 1e-12 ? (far - marks[low]) / gap : 0
        return points[low] + (points[high] - points[low]) * t
    }

    func way(_ share: Double) -> SIMD3<Double> {
        let step = at(min(1, share + 0.02)) - at(max(0, share - 0.02))
        return simd_length(step) > 1e-9 ? simd_normalize(step) : [0, -1, 0]
    }
}

/// Pointed locks with sharp edges and a ridge, braids and ribbons.
struct HairLayerMesh {
    static let hair: UInt32 = 0, ribbon: UInt32 = 1, shine: UInt32 = 3
    var points: [SIMD3<Double>] = [], faces: [[Int]] = [], normals: [[SIMD3<Double>]] = [], uvs: [[SIMD2<Float>]] = [], slots: [UInt32] = []

    /// Light falls on drawn hair as on one round head, and below the ears as on a column.
    static func round(_ p: SIMD3<Double>) -> SIMD3<Double> {
        let out = SIMD3(p.x, max(p.y + 0.15, 0), p.z)
        return simd_length(out) > 1e-6 ? simd_normalize(out) : [0, 1, 0]
    }

    private mutating func face(_ corners: [(Int, SIMD3<Double>, SIMD2<Float>)], _ slot: UInt32) {
        faces.append(corners.map(\.0)); normals.append(corners.map { simd_normalize($0.1) }); uvs.append(corners.map(\.2)); slots.append(slot)
    }

    /// The front of a lock from its left edge over the ridge to its right edge: across, out, and the way it faces.
    private static let front: [(Double, Double, SIMD2<Double>)] = [(-1, -0.25, [-0.8, 0.35]), (-0.52, 0.55, [-0.5, 0.85]), (0.06, 1, [0.05, 1]), (0.56, 0.5, [0.55, 0.8]), (1, -0.25, [0.8, 0.35])]
    /// Where the band of light begins and ends on each of those lines, as shares of its height.
    private static let glint: [(Double, Double)] = [(-0.10, 0.10), (-0.85, 0.45), (-0.45, 1.0), (-0.95, 0.35), (-0.12, 0.12)]

    /// `width` and `thickness` are those of the widest place, `glow` the middle of the band of light and half its height.
    mutating func add(_ curve: HairCurve, width: Double, thickness: Double, taper: Double, steps: Int, slot: UInt32 = hair, root: Double = 0.45, glow: (at: Double, half: Double)? = nil,
                      out own: ((SIMD3<Double>) -> SIMD3<Double>)? = nil, roundness: Double = 0.55) {
        let count = Self.front.count, power = 1.25 + 5 * pow(1 - taper, 2)
        func size(_ t: Double) -> Double {
            let grow = min(1, t / 0.3), smooth = grow * grow * (3 - 2 * grow)
            return (root + (1 - root) * smooth) * max(0, 1 - pow(t, power))
        }
        func spot(_ t: Double, _ j: Int) -> (Int, SIMD3<Double>, SIMD2<Float>) {
            let at = curve.at(t), way = curve.way(t), raw = own?(at) ?? Self.round(at), k = size(t), line = Self.front[j]
            var out = raw - way * simd_dot(raw, way)
            out = simd_length(out) > 1e-4 ? simd_normalize(out) : simd_normalize(simd_cross(way, [0.31, 0.2, 0.9]))
            let side = simd_cross(way, out)
            points.append(at + side * (width * k * line.0) + out * (thickness * k * line.1))
            let facing = simd_normalize(side * line.2.x + out * line.2.y)
            return (points.count - 1, simd_normalize(facing * (1 - roundness) + raw * roundness), [Float(line.0 + 1) / 2, Float(t)])
        }
        // Rings, closer together toward the tip. Those of the band of light do not run straight across.
        var rings: [[Double]] = (0..<steps).map { Array(repeating: pow(Double($0) / Double(steps), 0.9), count: count) }
        var lit = -1
        if let glow, glow.at - glow.half > 0.03, glow.at + glow.half < 0.93 {
            let reach = 0.35 / Double(steps)
            rings.removeAll { $0[0] > glow.at - glow.half - reach && $0[0] < glow.at + glow.half + reach }
            lit = rings.firstIndex { $0[0] > glow.at } ?? rings.count
            rings.insert(contentsOf: [Self.glint.map { glow.at + glow.half * $0.0 }, Self.glint.map { glow.at + glow.half * $0.1 }], at: lit)
        }
        var before: [(Int, SIMD3<Double>, SIMD2<Float>)] = []
        for (i, ring) in rings.enumerated() {
            let row = ring.enumerated().map { spot($1, $0) }
            if i == 0 {
                let back = -curve.way(0)
                face(row.reversed().map { ($0.0, back, $0.2) }, slot)
            } else {
                for j in 0..<(count - 1) { face([before[j], before[j + 1], row[j + 1], row[j]], i == lit + 1 ? Self.shine : slot) }
                let inner = -Self.round(curve.at(ring[0]))
                face([before[count - 1], before[0], row[0], row[count - 1]].map { ($0.0, inner, $0.2) }, slot)
            }
            before = row
        }
        let end = curve.at(1), facing = own?(end) ?? Self.round(end)
        points.append(end)
        let tip = (points.count - 1, facing, SIMD2<Float>(0.5, 1))
        for j in 0..<(count - 1) { face([before[j], before[j + 1], tip], slot) }
        let inner = -facing
        face([(before[count - 1].0, inner, before[count - 1].2), (before[0].0, inner, before[0].2), (tip.0, inner, tip.2)], slot)
    }

    /// A closed tube with a flat round section along places that are given one by one.
    mutating func tube(_ line: [SIMD3<Double>], outs: [SIMD3<Double>], sizes: [SIMD2<Double>], sides: Int, slot: UInt32 = hair, isLoop: Bool = false, glint: (Int, Int) -> Bool = { _, _ in false }) {
        let last = line.count - 1
        var rows: [[(Int, SIMD3<Double>, SIMD2<Float>)]] = []
        for i in 0...last {
            let next = isLoop ? line[(i + 1) % line.count] : line[min(i + 1, last)], prior = isLoop ? line[(i + last) % line.count] : line[max(i - 1, 0)]
            let way = simd_normalize(next - prior), raw = outs[i] - way * simd_dot(outs[i], way), out = simd_normalize(raw), side = simd_cross(way, out)
            rows.append((0..<sides).map { j in
                // The first side faces out, so that a row of faces runs along the front.
                let a = (Double(j) + 0.5) / Double(sides) * 2 * .pi
                points.append(line[i] + side * (sizes[i].x * sin(a)) + out * (sizes[i].y * cos(a)))
                return (points.count - 1, simd_normalize(side * (sin(a) / sizes[i].x) + out * (cos(a) / sizes[i].y)), [Float(j) / Float(sides), Float(i) / Float(last)])
            })
        }
        for i in 0..<(isLoop ? line.count : last) {
            let a = rows[i], b = rows[(i + 1) % rows.count]
            for j in 0..<sides { let n = (j + 1) % sides; face([a[j], a[n], b[n], b[j]], glint(i, j) ? Self.shine : slot) }
        }
        guard !isLoop else { return }
        face(rows[0].reversed(), slot); face(rows[last], slot)
    }
}

/// Lays the locks of all layers.
struct HairLayerGrowth {
    let head: HairHead
    var mesh = HairLayerMesh()
    private var random: UInt64 = 1

    init(_ head: HairHead) { self.head = head }

    private mutating func next(_ range: ClosedRange<Double> = -1...1) -> Double {
        random ^= random << 13; random ^= random >> 7; random ^= random << 17
        return range.lowerBound + (range.upperBound - range.lowerBound) * Double(random >> 11) / Double(1 << 53)
    }

    mutating func grow(_ layer: HairLayer) {
        for flip in layer.isMirrored ? [1.0, -1] : [1] {
            random = (layer.seed &+ (flip < 0 ? 911 : 0)) &* 0x9E37_79B9_7F4A_7C15 | 1
            for guide in layer.guides where guide.count > 1 {
                let line = guide.map { SIMD3($0.x * flip, $0.y, $0.z) }
                switch layer.kind {
                case .locks: bundle(line, layer)
                case .braid: braid(line, layer)
                }
            }
        }
    }

    /// Where a lock passes the ring of light around the head.
    private func glow(_ curve: HairCurve, _ layer: HairLayer) -> (at: Double, half: Double)? {
        guard layer.shine > 0, curve.length > 0.1 else { return nil }
        let ring = 0.68
        var last = 1.0
        for i in 0...40 {
            let t = Double(i) / 40, p = curve.at(t), high = simd_normalize(p).y
            if i > 0, last >= ring, high < ring { return (t, layer.shine * 0.09 / curve.length) }
            last = high
        }
        return nil
    }

    private mutating func bundle(_ guide: [SIMD3<Double>], _ layer: HairLayer, isFree: Bool = false) {
        let middle = HairCurve(guide), count = max(1, layer.locks)
        for k in 0..<count {
            // The first lock lies in the middle and on top, the others beside it and lower.
            let order = Double((k + 1) / 2) * (k % 2 == 0 ? 1 : -1), place = count > 1 ? order / Double(max(1, count / 2)) : 0
            let off = place * layer.spread + next() * layer.spread * 0.25 * layer.mess, low = abs(place) * layer.thickness * 0.7
            let share = 1 - abs(place) * 0.12 - next(0...1) * 0.3 * layer.mess, phase = next(0...(2 * .pi)), sway = next() * layer.mess * 0.03
            let waves = max(1, middle.length * 1.8), turns = waves * (1 + layer.curl), steps = max(4, Int(middle.length * 6 + turns * layer.curl * 8))
            let line = (0...max(8, steps * 2)).map { i -> SIMD3<Double> in
                let t = Double(i) / Double(max(8, steps * 2)), at = middle.at(t * share), way = middle.way(t * share), out = HairLayerMesh.round(at)
                let flat = out - way * simd_dot(out, way), up = simd_length(flat) > 1e-4 ? simd_normalize(flat) : [0, 0, 1], side = simd_cross(way, up)
                let close = 1 - layer.bunch * t, turn = phase * layer.curl + t * turns * 2 * .pi, ring = layer.curl * 0.05 * min(1, t * 2)
                let here = at + side * (off * close * (0.35 + 0.65 * min(1, t * 3)) + ring * sin(turn) + sway * t * t) + up * (ring * 0.8 * (cos(turn) - 1) * -1 - low)
                return isFree ? here : head.clear(here, by: 0.02 + layer.thickness * 0.3)
            }
            let curve = HairCurve(line)
            mesh.add(curve, width: layer.width * (1 - abs(place) * 0.25) * next(0.85...1.1), thickness: layer.thickness, taper: layer.taper, steps: steps, glow: isFree ? nil : glow(curve, layer))
        }
    }

    private mutating func braid(_ guide: [SIMD3<Double>], _ layer: HairLayer) {
        let curve = HairCurve(guide), around = max(1, layer.plaits), steps = Int(around * 8), wide = layer.width
        func frame(_ t: Double) -> (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>) {
            let at = curve.at(t), way = curve.way(t), raw = simd_normalize(SIMD3(at.x, 0, at.z + 0.25)), out = simd_normalize(raw - way * simd_dot(raw, way))
            return (at, simd_cross(way, out), out)
        }
        func size(_ t: Double) -> Double { (1 - 0.3 * t * layer.taper) * (0.7 + 0.3 * min(1, t * 8)) }
        for k in 0..<3 {
            var line: [SIMD3<Double>] = [], outs = line, sizes: [SIMD2<Double>] = [], fronts: [Double] = []
            for i in 0...steps {
                let t = Double(i) / Double(steps), q = 2 * .pi * (t * around + Double(k) / 3), (at, side, out) = frame(t), s = size(t)
                line.append(at + side * (wide * 0.62 * s * sin(q)) + out * (layer.thickness * 0.55 * s * sin(2 * q)))
                outs.append(out + side * (0.35 * sin(q)))
                sizes.append([wide * 0.56 * s, layer.thickness * 0.62 * s])
                fronts.append(sin(2 * q))
            }
            mesh.tube(line, outs: outs, sizes: sizes, sides: 7) { i, j in layer.shine > 0 && fronts[i] + fronts[min(i + 1, steps)] > 1.55 && (j == 0 || j == 6) }
        }
        let (end, side, out) = frame(1), way = curve.way(1), thin = size(1)
        if layer.tuft > 0 {
            var loose = layer
            (loose.locks, loose.width, loose.thickness, loose.spread, loose.bunch, loose.taper, loose.mess) = (4, wide * 0.42, layer.thickness * 0.55, wide * 0.45, 0.35, 0.75, 0.6)
            for (i, turn) in [0.3, 2.4, 4.4].enumerated() {
                let off = side * sin(turn) + out * cos(turn), long = layer.tuft * (1 - 0.12 * Double(i))
                bundle([end - way * 0.03 + off * wide * 0.15, end + way * long * 0.3 + off * wide * 0.75, end + way * long * 0.65 + off * wide * 0.8, end + way * long + off * wide * 0.1 + side * 0.03], loose, isFree: true)
            }
        }
        guard layer.hasRibbon else { return }
        let ring = (0..<10).map { i -> SIMD3<Double> in let a = Double(i) / 10 * 2 * .pi; return end + side * (sin(a) * wide * 0.75 * thin) + out * (cos(a) * layer.thickness * 1.15 * thin) }
        mesh.tube(ring, outs: ring.map { simd_normalize($0 - end) }, sizes: .init(repeating: [wide * 0.22, wide * 0.12], count: 10), sides: 4, slot: HairLayerMesh.ribbon, isLoop: true)
        bow(at: end + out * (layer.thickness * 1.3 * thin), side: side, up: -way, out: out, size: wide * 2.1)
    }

    /// Two loops, two ends and a knot.
    private mutating func bow(at: SIMD3<Double>, side: SIMD3<Double>, up: SIMD3<Double>, out: SIMD3<Double>, size: Double) {
        func place(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Double> { at + (side * x + up * y + out * z) * size }
        for s in [1.0, -1] {
            let loop = [(0.0, 0.0, 0.0), (0.4, 0.28, 0.16), (0.85, 0.42, 0.12), (1.0, 0.2, 0.02), (0.8, -0.02, 0.05), (0.4, -0.04, 0.1), (0, 0, 0.02)].map { place($0.0 * s, $0.1, $0.2) }
            let line = GroomShape.resampled(loop, 12)
            mesh.tube(line, outs: line.map { simd_normalize($0 - place(0.55 * s, 0.17, 0) + out * 0.02) }, sizes: line.indices.map { i in let t = Double(i) / 12; return [size * (0.10 + 0.13 * sin(t * .pi)), size * 0.022] }, sides: 4, slot: HairLayerMesh.ribbon)
            let tail = GroomShape.resampled([(0.0, 0.0, 0.04), (0.28, -0.35, 0.12), (0.34, -0.8, 0.04), (0.55, -1.25, 0.12)].map { place($0.0 * s, $0.1 * (s > 0 ? 1 : 1.15), $0.2) }, 6)
            mesh.tube(tail, outs: tail.map { _ in out }, sizes: tail.indices.map { [size * (0.07 + 0.012 * Double($0)), size * 0.018] }, sides: 4, slot: HairLayerMesh.ribbon)
        }
        let knot = [place(0, 0.13, 0.08), place(0, 0, 0.11), place(0, -0.13, 0.08)]
        mesh.tube(knot, outs: knot.map { _ in out }, sizes: [[size * 0.09, size * 0.05], [size * 0.13, size * 0.09], [size * 0.09, size * 0.05]], sides: 6, slot: HairLayerMesh.ribbon)
    }
}
