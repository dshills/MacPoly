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

    /// How far the curve turns in all, in radians.
    var turning: Double { turns.reduce(0, +) }
    private var turns: [Double] {
        let ways = zip(points, points.dropFirst()).map { $1 - $0 }.map { simd_length($0) > 1e-9 ? simd_normalize($0) : [0, -1, 0] }
        return [0] + zip(ways, ways.dropFirst()).map { acos(min(1, max(-1, simd_dot($0, $1)))) }
    }

    /// Shares of the way that lie closer together where the curve turns more, so that few of them are enough. The last one is before the tip.
    func rings(_ count: Int) -> [Double] {
        guard length > 1e-9 else { return (0..<count).map { Double($0) / Double(count) } }
        let turns = turns, steps = turns.indices.map { (marks[$0 + 1] - marks[$0]) / length + turns[$0] / 2.5 }
        var sum = 0.0, at = [0.0]
        for step in steps { sum += step; at.append(sum) }
        var i = 0
        return (0..<count).map { k in
            let wanted = sum * pow(Double(k) / Double(count), 0.92)
            while i < steps.count - 1, at[i + 1] < wanted { i += 1 }
            let t = steps[i] > 1e-12 ? (wanted - at[i]) / steps[i] : 0
            return (marks[i] + (marks[i + 1] - marks[i]) * t) / length
        }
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
    static let hair: UInt32 = 0, ribbon: UInt32 = 1, shine: UInt32 = 3, shade: UInt32 = 4
    var points: [SIMD3<Double>] = [], faces: [[Int]] = [], normals: [[SIMD3<Double>]] = [], uvs: [[SIMD2<Float>]] = [], slots: [UInt32] = []

    /// Where a point belongs: its layer and guide, and its share of the way along that guide. The loose end of a braid runs on past 1.
    struct Place { var layer = 0, guide = 0, isFlipped = false, share = 0.0, end: Int? }
    var places: [Place] = []
    /// The guide that is being laid, and which part of it the current piece covers.
    var span = (layer: 0, guide: 0, isFlipped: false, start: 0.0, end: 1.0)
    /// Which loose end of a braid the current piece is part of.
    var looseEnd: Int?

    /// Which part of the picture of lines the current piece shows: where it begins across, and how wide it is.
    var strip: (from: Double, wide: Double) = (0, 1)
    func mark(_ across: Double, _ along: Double) -> SIMD2<Float> { [Float((strip.from + strip.wide * min(1, max(0, across)))), Float(along)] }

    mutating func put(_ point: SIMD3<Double>, at t: Double) -> Int {
        points.append(point)
        places.append(Place(layer: span.layer, guide: span.guide, isFlipped: span.isFlipped, share: span.start + (span.end - span.start) * t, end: looseEnd))
        return points.count - 1
    }

    /// Around a braid: the way to its side and the way out from the body, more to the front than to the side, so that both rows of strands show there. `turn` turns that front to one side, in turns.
    static func sides(at: SIMD3<Double>, way: SIMD3<Double>, turn: Double = 0) -> (side: SIMD3<Double>, out: SIMD3<Double>) {
        let raw = simd_normalize(SIMD3(at.x * 0.5, 0, at.z + 0.3)), flat = simd_normalize(raw - way * simd_dot(raw, way)), out = turn == 0 ? flat : simd_quatd(angle: turn * 2 * .pi, axis: way).act(flat)
        return (simd_cross(way, out), out)
    }

    /// Where the loose ends of a braid stand around its middle.
    static let looseTurns = [0.3, 2.4, 4.4]
    static func loose(at: SIMD3<Double>, way: SIMD3<Double>, turn: Double = 0) -> [SIMD3<Double>] {
        let (side, out) = sides(at: at, way: way, turn: turn)
        return looseTurns.map { side * sin($0) + out * cos($0) }
    }

    /// Light falls on drawn hair as on one round head, and below the ears as on a column.
    static func round(_ p: SIMD3<Double>) -> SIMD3<Double> {
        let out = SIMD3(p.x, max(p.y + 0.15, 0), p.z)
        return simd_length(out) > 1e-6 ? simd_normalize(out) : [0, 1, 0]
    }

    mutating func quad(_ corners: [(Int, SIMD3<Double>, SIMD2<Float>)], _ slot: UInt32) { face(corners, slot) }
    private mutating func face(_ corners: [(Int, SIMD3<Double>, SIMD2<Float>)], _ slot: UInt32) {
        faces.append(corners.map(\.0)); normals.append(corners.map { simd_normalize($0.1) }); uvs.append(corners.map(\.2)); slots.append(slot)
    }

    /// The front of a lock from its left edge over the ridge to its right edge: across, out, and the way it faces.
    private static let front: [(Double, Double, SIMD2<Double>)] = [(-1, -0.25, [-0.8, 0.35]), (-0.70, 0.34, [-0.62, 0.75]), (-0.36, 0.78, [-0.34, 0.92]), (0.04, 1, [0.04, 1]),
                                                                   (0.38, 0.76, [0.36, 0.92]), (0.72, 0.32, [0.64, 0.74]), (1, -0.25, [0.8, 0.35])]
    /// Where the light begins and ends on each of those lines, as shares of its height: a smooth arch above, and below one long point that runs down the ridge.
    private static let glint: [(Double, Double)] = [(-0.22, 0.16), (-0.36, 0.42), (-0.46, 0.76), (-0.50, 1.40), (-0.46, 0.76), (-0.36, 0.42), (-0.22, 0.16)]
    /// The same for the darker root.
    private static let rootTeeth = [0.02, 0.5, 0.05, 0.65, 0.1, 0.45, 0.0]

    /// The lines of a lock with gaps. The second line from each edge moves: everything outside of it is dark. It begins far inside at the root and reaches the edge toward the tip.
    /// One side is darker than the other, as on a lock that light falls on from one side.
    private static func beside(_ j: Int, gap: Double, at t: Double, isLeft: Bool) -> (Double, Double, SIMD2<Double>) {
        guard j == 1 || j == 5 else { return front[j] }
        let isFull = (j == 1) == isLeft, wide = 0.03 + 0.55 * gap * (isFull ? 1 : 0.55) * pow(1 - t, 1.4), across = j == 1 ? wide - 1 : 1 - wide
        let i = front.indices.dropLast().first { across <= front[$0 + 1].0 } ?? 5, a = front[i], b = front[i + 1], share = (across - a.0) / (b.0 - a.0)
        return (across, a.1 + (b.1 - a.1) * share, a.2 + (b.2 - a.2) * share)
    }

    /// `width` and `thickness` are those of the widest place, `glow` the middle of the band of light and half its height.
    mutating func add(_ curve: HairCurve, width: Double, thickness: Double, taper: Double, steps: Int, slot: UInt32 = hair, root: Double = 0.45, glow: (at: Double, half: Double)? = nil, twist: Double = 0, dark: Double = 0, gap: Double = 0, isFine: Bool = false,
                      out own: ((SIMD3<Double>) -> SIMD3<Double>)? = nil, roundness: Double = 0.38) {
        // Narrow locks need fewer lines to look round.
        let hasGaps = gap > 0 && !isFine && slot == Self.hair
        let lines = isFine ? [0, 3, 6] : width < 0.2 && !hasGaps ? [0, 2, 3, 4, 6] : Array(Self.front.indices), count = lines.count, power = 1.25 + 5 * pow(1 - taper, 2)
        // The lower side is the dark one, because light comes from above.
        let isLeft = hasGaps && { let at = curve.at(0.4), way = curve.way(0.4); return simd_cross(way, own?(at) ?? Self.round(at)).y > 0 }()
        func size(_ t: Double) -> Double {
            let grow = min(1, t / 0.3), smooth = grow * grow * (3 - 2 * grow)
            return (root + (1 - root) * smooth) * max(0, 1 - pow(t, power))
        }
        func spot(_ t: Double, _ j: Int) -> (Int, SIMD3<Double>, SIMD2<Float>) {
            let at = curve.at(t), way = curve.way(t), raw = own?(at) ?? Self.round(at), k = size(t), line = hasGaps ? Self.beside(lines[j], gap: gap, at: t, isLeft: isLeft) : Self.front[lines[j]]
            var out = raw - way * simd_dot(raw, way)
            out = simd_length(out) > 1e-4 ? simd_normalize(out) : simd_normalize(simd_cross(way, [0.31, 0.2, 0.9]))
            if twist != 0 { out = simd_quatd(angle: twist * 2 * .pi * t * t, axis: way).act(out) }
            let side = simd_cross(way, out)
            let number = put(at + side * (width * k * line.0) + out * (thickness * k * min(1, 0.35 + t * 2.2) * line.1), at: t)
            let facing = simd_normalize(side * line.2.x + out * line.2.y)
            // Away from the head a lock takes light by its own shape.
            let near = roundness * min(1, max(0.15, 2.1 - 1.4 * simd_length(at)))
            return (number, simd_normalize(facing * (1 - near) + raw * near), mark((line.0 + 1) / 2, t))
        }
        // Rings, closer together toward the tip. Those of the band of light do not run straight across.
        var rings: [[Double]] = curve.rings(steps).map { Array(repeating: $0, count: count) }
        var lit = -1
        if let glow, glow.at - glow.half * 1.3 > 0.03, glow.at + glow.half * 1.45 < 0.93 {
            let reach = 0.35 / Double(steps)
            rings.removeAll { $0[0] > glow.at - glow.half * 1.3 - reach && $0[0] < glow.at + glow.half * 1.45 + reach }
            lit = rings.firstIndex { $0[0] > glow.at } ?? rings.count
            rings.insert(contentsOf: [lines.map { glow.at + glow.half * Self.glint[$0].0 }, lines.map { glow.at + glow.half * Self.glint[$0].1 }], at: lit)
        }
        // The darker root ends in points of its own.
        var deep = -1
        if slot == Self.hair, dark > 0.02, dark < 0.9, glow.map({ dark < $0.at - $0.half * 1.3 }) ?? true {
            deep = rings.firstIndex { $0[0] > dark } ?? rings.count
            rings.insert(lines.map { dark * (0.72 + Self.rootTeeth[$0] * 0.5) }, at: deep)
            if deep + 1 < rings.count, rings[deep + 1][0] < dark * 1.05, rings[deep + 1][0] == rings[deep + 1][1] { rings.remove(at: deep + 1); if lit > deep { lit -= 1 } }
            if lit >= deep { lit += 1 }
        }
        var before: [(Int, SIMD3<Double>, SIMD2<Float>)] = []
        for (i, ring) in rings.enumerated() {
            let row = ring.enumerated().map { spot($1, $0) }
            if i == 0 {
                let back = -curve.way(0)
                face(row.reversed().map { ($0.0, back, $0.2) }, slot)
            } else {
                for j in 0..<(count - 1) { face([before[j], before[j + 1], row[j + 1], row[j]], hasGaps && (j == 0 || j == count - 2) ? Self.shade : i == lit + 1 && lit >= 0 ? Self.shine : i <= deep ? Self.shade : slot) }
                let inner = -Self.round(curve.at(ring[0]))
                face([before[count - 1], before[0], row[0], row[count - 1]].map { ($0.0, inner, $0.2) }, slot == Self.hair ? Self.shade : slot)
            }
            before = row
        }
        let end = curve.at(1), facing = own?(end) ?? Self.round(end)
        let tip = (put(end, at: 1), facing, mark(0.5, 1))
        for j in 0..<(count - 1) { face([before[j], before[j + 1], tip], hasGaps && (j == 0 || j == count - 2) ? Self.shade : slot) }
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
                return (put(line[i] + side * (sizes[i].x * sin(a)) + out * (sizes[i].y * cos(a)), at: Double(i) / Double(last)), simd_normalize(side * (sin(a) / sizes[i].x) + out * (cos(a) / sizes[i].y)), [Float(j) / Float(sides), Float(i) / Float(last)])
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
    /// How much of the eyes the locks may cover.
    var overEyes = 1.0
    /// How high the band of light runs, see `HairTones`.
    var ring = HairTones().ring
    private var random: UInt64 = 1

    init(_ head: HairHead) { self.head = head }

    private mutating func next(_ range: ClosedRange<Double> = -1...1) -> Double {
        random ^= random << 13; random ^= random >> 7; random ^= random << 17
        return range.lowerBound + (range.upperBound - range.lowerBound) * Double(random >> 11) / Double(1 << 53)
    }

    mutating func grow(_ layer: HairLayer, number: Int = 0) {
        for flip in layer.isMirrored ? [1.0, -1] : [1] {
            random = (layer.seed &+ (flip < 0 ? 911 : 0)) &* 0x9E37_79B9_7F4A_7C15 | 1
            for (i, guide) in layer.laid.enumerated() where guide.count > 1 {
                mesh.span = (number, i, flip < 0, 0, 1)
                let line = guide.map { SIMD3($0.x * flip, $0.y, $0.z) }
                switch layer.kind {
                case .locks: bundle(line, layer)
                case .bow:
                    mesh.span.end = 0
                    crownBow(line, layer)
                case .braid: braid(head.laying(line, layer), layer)
                }
            }
            if layer.kind == .locks, layer.hasRibbon, !layer.guides.isEmpty {
                // Around all locks, a little way from their roots.
                let curves = layer.laid.filter { $0.count > 1 }.map { HairCurve($0.map { SIMD3($0.x * flip, $0.y, $0.z) }) }, share = curves.map { min(0.5, 0.10 / max($0.length, 0.01)) }
                let spots = zip(curves, share).map { $0.at($1) }, end = spots.reduce(.zero, +) / Double(spots.count), way = simd_normalize(zip(curves, share).map { $0.way($1) }.reduce(.zero, +))
                let raw = SIMD3(0, 1, 0) - way * way.y, out = simd_length(raw) > 1e-3 ? simd_normalize(raw) : [0, 0, 1], side = simd_cross(-out, way)
                func reach(_ axis: SIMD3<Double>) -> Double { spots.map { abs(simd_dot($0 - end, axis)) }.max()! }
                mesh.span = (number, 0, flip < 0, share[0], share[0])
                tie(at: end, side: side, up: -way, out: out, wide: reach(side) + layer.width * 0.62, thick: reach(out) + layer.thickness * 1.3, size: layer.width * 2.4)
            }
        }
    }

    /// Where a lock passes the ring of light around the head.
    private mutating func glow(_ curve: HairCurve, _ layer: HairLayer) -> (at: Double, half: Double)? {
        // Every lock breaks the ring a little, and some do not catch the light.
        let ring = self.ring + next() * 0.016, tall = next(0.8...1.25), isDull = next(0...1) < 0.06
        guard layer.shine > 0, curve.length > 0.1, !isDull else { return nil }
        var last = 1.0
        for i in 0...40 {
            let t = Double(i) / 40, p = curve.at(t), high = simd_normalize(p).y
            if i > 0, last >= ring, high < ring { return (t, layer.shine * 0.062 * tall / curve.length) }
            last = high
        }
        return nil
    }

    private mutating func bundle(_ guide: [SIMD3<Double>], _ layer: HairLayer, isFree: Bool = false) {
        let middle = HairCurve(guide), count = max(1, layer.locks)
        for k in 0..<count {
            // The first lock lies in the middle and on top, the others beside it and lower.
            let order = Double((k + 1) / 2) * (k % 2 == 0 ? 1 : -1), place = count > 1 ? order / Double(max(1, count / 2)) : 0
            let off = place * layer.spread + next() * layer.spread * 0.25 * layer.mess, low = abs(place) * layer.thickness * 0.9
            let share = 1 - abs(place) * 0.12 - next(0...1) * 0.3 * layer.mess, isUnder = abs(place) > 0.5 && next(0...1) < layer.depth
            lock(middle, layer, off: off, low: low, share: share, wide: layer.width * (1 - abs(place) * 0.25) * next(0.85...1.1), isUnder: isUnder, isFree: isFree)
            // The tip divides: smaller locks leave the big one on their way and end beside it.
            for part in 1..<max(2, layer.split) where layer.split > 1 {
                let way = part % 2 == 0 ? 1.0 : -1, far = Double((part + 1) / 2) / Double(max(1, layer.split / 2))
                lock(middle, layer, off: off + way * layer.width * 0.45, low: low + layer.thickness * 0.15 * way, share: share * (1 - 0.16 * far - 0.05 * next(0...1)), wide: layer.width * 0.42, away: way * layer.width * (0.75 + 0.5 * far), from: next(0.28...0.46), isUnder: isUnder, isFree: isFree)
            }
        }
        for _ in 0..<max(0, layer.strays) {
            var fine = layer
            (fine.bend, fine.taper, fine.thickness, fine.shine, fine.depth) = (layer.bend + 0.15, 0.6, 0.022, 0, 0)
            lock(middle, fine, off: next() * layer.spread * 1.4, low: -layer.thickness * 0.5, share: next(0.8...1.08), wide: next(0.012...0.019), away: next() * 0.06, lift: next(0.01...0.05), from: next(0.2...0.45), isUnder: false, isFree: isFree)
        }
    }

    /// One lock beside a guide. `away` is how far its tip leaves the guide to the side, and `lift` how far out.
    private mutating func lock(_ middle: HairCurve, _ layer: HairLayer, off: Double, low: Double, share: Double, wide: Double, away: Double = 0, lift: Double = 0, from: Double = 0, isUnder: Bool, isFree: Bool) {
        let phase = next(0...(2 * .pi)), sway = next() * layer.mess * 0.03, hand = next() < 0 ? -1.0 : 1
        var share = share, from = from, line = laid(middle, layer, off: off, low: low, share: share, wide: wide, away: away, lift: lift, from: from, phase: phase, sway: sway, hand: hand, isFree: isFree)
        // Single hairs may cross the eyes, unless nothing may.
        if !isFree, overEyes < 1, wide > 0.02 || overEyes == 0 {
            fitting: for _ in 0..<5 {
                switch HairEye.way(of: line, wide: wide, past: head.eyes, over: overEyes, early: phase * 0.007) {
                case .clear: break fitting
                case .around(let bent): line = bent.map { head.clear($0, by: 0.02) }
                case .ends(let at):
                    let t = from + (1 - from) * at
                    guard at > 0.2 else { break fitting }
                    (share, from) = (share * t, from / t)
                    line = laid(middle, layer, off: off, low: low, share: share, wide: wide, away: away * at, lift: lift, from: from, phase: phase, sway: sway, hand: hand, isFree: isFree)
                }
            }
        }
        if head.isDressed { line = head.laying(line, wide: wide, thick: layer.thickness, isBraid: false) }
        let long = middle.length * share * (1 - from)
        let curve = HairCurve(line), count = Double(HairLinePicture.columns), part = min(0.94, max(0.12, wide / 0.12)), strip = Double(Int(next(0...(Double(HairLinePicture.strips) - 0.01))))
        // Every lock shows another part of the picture, and a narrow one as many lines as fit it.
        mesh.strip = ((strip + 0.03 + next(0...1) * (0.94 - part)) / count, part / count)
        if !isFree { (mesh.span.start, mesh.span.end) = (from * share, share) }
        // What leaves a lock on its way begins as a point, and has no root of its own to darken.
        let dark = isFree || isUnder ? 0 : (layer.depth + layer.gaps * 0.6) * next(0.05...0.16)
        // Add rings only to softened locks. Preserve the old tessellation at zero.
        let base = max(5, Int(long * 4.3 + curve.turning * (wide < 0.03 ? 2.5 : 1.95)))
        // Keep the short offshoots at their original density. Spend the
        // extra rings on the silhouette and fewer on individual wisps.
        let budget = from > 0 ? 0.0 : (wide < 0.03 ? 0.32 : 0.58)
        let steps = min(40, base + Int((Double(base) * budget * layer.smoothing).rounded()))
        mesh.add(curve, width: wide, thickness: layer.thickness * (wide < layer.width * 0.6 && wide > 0.03 ? 0.7 : 1), taper: layer.taper, steps: steps, slot: isUnder ? HairLayerMesh.shade : HairLayerMesh.hair, root: from > 0 ? 0.04 : 0.45,
                 glow: isFree || isUnder || wide < layer.width * 0.6 ? nil : glow(curve, layer), twist: hand * layer.twist, dark: from > 0 ? 0 : dark, gap: layer.gaps, isFine: wide < layer.width * 0.6 || wide < 0.03)
    }

    /// The places along one lock, from its root to its tip.
    private func laid(_ middle: HairCurve, _ layer: HairLayer, off: Double, low: Double, share: Double, wide: Double, away: Double, lift: Double, from: Double, phase: Double, sway: Double, hand: Double, isFree: Bool) -> [SIMD3<Double>] {
        let long = middle.length * share * (1 - from), turns = max(1, long * 1.8) * (1 + layer.curl), steps = max(8, Int(long * (wide < 0.03 ? 13 : wide > 0.1 ? 16 : 12) + 2 * layer.bend + turns * layer.curl * 8)), fine = steps * 2
        return (0...fine).map { i -> SIMD3<Double> in
            let own = Double(i) / Double(fine), t = from + (1 - from) * own, at = middle.at(t * share), way = middle.way(t * share), out = HairLayerMesh.round(at)
            let flat = out - way * simd_dot(out, way), up = simd_length(flat) > 1e-4 ? simd_normalize(flat) : [0, 0, 1], side = simd_cross(way, up)
            let close = 1 - layer.bunch * t, turn = phase + t * turns * 2 * .pi, ring = layer.curl * 0.05 * min(1, t * 2)
            // Out to one side and back past the middle, more so toward the tip.
            let swing = hand * layer.bend * 0.11 * long * sin(t * 1.65 * .pi) * (0.35 + t * 0.65)
            let here = at + side * (off * close * (0.35 + 0.65 * min(1, t * 3)) + ring * sin(turn) + sway * t * t + swing + away * own * own) + up * (ring * 0.8 * (1 - cos(turn)) - low + lift * own)
            return isFree ? here : head.clear(here, by: (0.02 + layer.thickness * 0.3) * min(1, t * 7) * (from > 0 ? 0.6 + 0.4 * own : 1), ofClothes: false)
        }
    }

    private mutating func braid(_ guide: [SIMD3<Double>], _ layer: HairLayer) {
        let curve = HairCurve(guide), around = max(1, layer.plaits), steps = Int(around * (12 + 10 * layer.roundness)), wide = layer.width, turn = mesh.span.isFlipped ? -layer.twist : layer.twist
        func frame(_ t: Double) -> (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>) {
            let at = curve.at(t), way = curve.way(t), (side, out) = HairLayerMesh.sides(at: at, way: way, turn: turn)
            return (at, side, out)
        }
        // It begins slim below the hair that runs into it.
        func size(_ t: Double) -> Double { let grow = min(1, t * curve.length / 0.32); return (1 - 0.35 * t * layer.taper) * (0.45 + 0.55 * grow * grow * (3 - 2 * grow)) }
        for k in 0..<3 {
            var line: [SIMD3<Double>] = [], outs = line, sizes: [SIMD2<Double>] = [], fronts: [Double] = [], links = fronts
            // Most rings lie at the edges of the braid, where a strand turns.
            let first = 2 * .pi * Double(k) / 3, whole = 2 * .pi * around
            func shift(_ q: Double) -> Double { 0.3 * sin(2 * q) }
            for i in 0...steps {
                let even = Double(i) / Double(steps), t = min(1, max(0, even + (shift(first + even * whole) - shift(first) * (1 - even) - shift(first + whole) * even) / whole))
                let q = first + t * whole, (at, side, out) = frame(t), s = size(t)
                // In front and behind a strand comes from the edge to the middle. It comes around the edge as a round tube and runs to a point in the middle, where it dives under the others. `away` goes from 0 at the edge to 1 in the middle.
                let front = -sin(2 * q), away = abs((q / (.pi / 2)).truncatingRemainder(dividingBy: 2) - 1), plump = away < 0.3 ? 0.85 + 0.15 * sin(.pi / 2 * away / 0.3) : 0.2 + 0.8 * pow(cos(.pi / 2 * (away - 0.3) / 0.7), 0.9)
                line.append(at + side * (wide * 0.60 * s * sin(q)) + out * (layer.thickness * 0.4 * s * front))
                // It leans outward, in front as behind.
                outs.append(out + side * (0.55 * sin(q) * (front < 0 ? max(-1, 1 + 4 * front) : 1)))
                sizes.append([wide * 0.62 * s * plump, layer.thickness * 0.85 * s * plump])
                fronts.append(front)
                links.append(away)
            }
            // Each link shows its lines once, from the edge to its point in the middle.
            let count = Double(HairLinePicture.columns)
            mesh.strip = (Double(HairLinePicture.strips + k) / count, 1 / count)
            strand(line, outs: outs, sizes: sizes, fronts: fronts, links: links, layer)
        }
        let (end, side, out) = frame(1), way = curve.way(1), thin = size(1)
        if layer.tuft > 0 {
            (mesh.span.start, mesh.span.end) = (1, 1 + layer.tuft / max(curve.length, 0.01))
            var loose = layer
            (loose.locks, loose.width, loose.thickness, loose.spread, loose.bunch, loose.taper, loose.mess) = (2, wide * 0.52, layer.thickness * 0.60, wide * 0.45, 0.35, 0.75, 0.6)
            (loose.bend, loose.split) = (0.12, 2)
            // The ends fall in one soft wave and flick outward.
            let hand = end.x < 0 ? -1.0 : 1, aside = simd_dot(side, [1, 0, 0]) < 0 ? -hand : hand
            defer { mesh.looseEnd = nil }
            for (i, turn) in HairLayerMesh.looseTurns.enumerated() {
                mesh.looseEnd = i
                let off = side * sin(turn) + out * cos(turn), long = layer.tuft * (1 - 0.12 * Double(i)), sway = side * (aside * long)
                bundle([end - way * 0.03 + off * wide * 0.15, end + way * long * 0.3 + off * wide * 0.55 - sway * 0.03, end + way * long * 0.65 + off * wide * 0.60 + sway * 0.06, end + way * long * 0.90 + off * wide * 0.25 + sway * (0.20 + 0.05 * Double(i)),
                        end + way * long + sway * (0.32 + 0.07 * Double(i))], loose, isFree: true)
            }
        }
        guard layer.hasRibbon else { return }
        (mesh.span.start, mesh.span.end) = (1, 1)
        tie(at: end, side: side, up: -way, out: out, wide: wide * 0.75 * thin, thick: layer.thickness * 1.15 * thin, size: wide * 2.1)
    }

    /// A ribbon around hair, with a bow in front.
    private mutating func tie(at end: SIMD3<Double>, side: SIMD3<Double>, up: SIMD3<Double>, out: SIMD3<Double>, wide: Double, thick: Double, size: Double) {
        let ring = (0..<14).map { i -> SIMD3<Double> in let a = Double(i) / 14 * 2 * .pi; return end + side * (sin(a) * wide) + out * (cos(a) * thick) }
        mesh.tube(ring, outs: ring.map { simd_normalize($0 - end) }, sizes: .init(repeating: [size * 0.10, size * 0.055], count: ring.count), sides: 4, slot: HairLayerMesh.ribbon, isLoop: true)
        bow(at: end + out * (thick + size * 0.03), side: side, up: up, out: out, size: size)
    }

    /// One strand of a braid. Darker lines run along it, and light catches the plump places in front.
    private mutating func strand(_ line: [SIMD3<Double>], outs: [SIMD3<Double>], sizes: [SIMD2<Double>], fronts: [Double], links: [Double], _ layer: HairLayer) {
        let last = line.count - 1, isRound = layer.roundness > 0.4
        /// Light is widest where the strand lies on top, and run out in points on both sides.
        func open(_ front: Double, _ from: Double) -> Double { max(0, (front - from) / (1 - from)).squareRoot() }
        /// More lines come from the same picture, folded to and fro across the strand, so that its dark edge never runs down the middle.
        func across(_ angle: Double) -> Double {
            // The lines go once across the front and back again behind.
            let place = angle > 105 ? 1 - (angle - 105) / 150 : (angle + 105) / 210
            guard layer.lines > 1, place > 0, place < 1 else { return place }
            let fold = (place * Double(layer.lines)).truncatingRemainder(dividingBy: 2)
            return min(0.92, max(0.08, fold > 1 ? 2 - fold : fold))
        }
        var before: [(Int, SIMD3<Double>, SIMD2<Float>)] = [], prior = -1.0
        for i in 0...last {
            let way = simd_normalize(line[min(i + 1, last)] - line[max(i - 1, 0)]), out = simd_normalize(outs[i] - way * simd_dot(outs[i], way)), side = simd_cross(way, out)
            let glow = 0.6 + 15 * layer.shine * open(fronts[i], 0.72)
            // Both edges are narrow and dark, which draws a line between the strands.
            let angles = layer.shine > 0 ? [-105, -56, -8 - glow, -8 + glow, 56, 105, 152, 208] : isRound ? [-105, -72, -40, -13, 13, 40, 72, 105, 152, 208] : [-105, -52, 0, 52, 105, 152, 208]
            // Light also follows how the strand swells and narrows on its way, which rounds every link.
            let (a, b) = (max(i - 1, 0), min(i + 1, last)), run = max(simd_distance(line[a], line[b]), 1e-9), swell = simd_clamp((sizes[b] - sizes[a]) / run, SIMD2(repeating: -1.2), SIMD2(repeating: 1.2))
            let row = angles.map { angle -> (Int, SIMD3<Double>, SIMD2<Float>) in
                let a = angle * .pi / 180, spot = SIMD2(sin(a), cos(a)), flat = simd_normalize(spot / sizes[i])
                return (mesh.put(line[i] + side * (sizes[i].x * spot.x) + out * (sizes[i].y * spot.y), at: Double(i) / Double(last)), side * flat.x + out * flat.y - way * simd_dot(swell, spot * flat), mesh.mark(across(angle), links[i]))
            }
            if i > 0 {
                let front = max(fronts[i], prior)
                for j in angles.indices {
                    let n = (j + 1) % angles.count, isLit = layer.shine > 0 && j == 2 && front > 0.72
                    // Edges are dark where the strand lies on top, in front or behind, and what faces into the braid is dark too.
                    let edge = angles.count - 4, isDark = j == 0 || j == edge ? abs(front) > 0.6 : j > edge ? front > 0 : front < -0.3
                    mesh.quad([before[j], before[n], row[n], row[j]], isDark && layer.depth > 0 ? HairLayerMesh.shade : isLit ? HairLayerMesh.shine : HairLayerMesh.hair)
                }
            } else { mesh.quad(row.reversed(), HairLayerMesh.shade) }
            (before, prior) = (row, fronts[i])
        }
        mesh.quad(before, HairLayerMesh.shade)
    }

    /// Two loops, two ends and a knot.
    /// The first point pins the knot, the next aims the loops. Keep the
    /// whole piece bound to the root, even when a guide runs below the ear.
    private mutating func crownBow(_ line: [SIMD3<Double>], _ layer: HairLayer) {
        let knot = line[0], axis = line[1] - knot
        let side = simd_length(axis) > 1e-6 ? simd_normalize(axis) : SIMD3<Double>(1, 0, 0)
        let reference = abs(side.y) < 0.95 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(0, 0, 1)
        let turn = simd_quatd(angle: 2 * .pi * layer.twist, axis: side)
        let out = turn.act(simd_normalize(simd_cross(side, reference))), up = simd_cross(out, side)
        let w = layer.width * 1.65, h = min(w * 0.64, layer.thickness)
        func p(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Double> {
            knot + side * (x * w) + up * (y * h) + out * (z * w)
        }
        for s in [-1.0, 1.0] {
            // A broad ribbon folds back around the outer edge. The front
            // swells from the pinch at the knot and the back lies flatter.
            let arc = [(0.0, 0.02, 0.04), (0.26, 0.10, 0.19), (0.63, 0.21, 0.27),
                       (0.91, 0.31, 0.21), (1.0, 0.34, 0.03), (0.91, 0.30, -0.18),
                       (0.66, 0.24, -0.23), (0.30, 0.06, -0.16), (0.0, 0.0, -0.05)]
            // Keep the same rings and binding as Fold changes. Lift the
            // inside of each loop, then let the outer lip fall away.
            let fold = layer.fold
            func drape(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Double> {
                let crest = sin(.pi * x)
                let cross = x * (1 - 0.09 * s * fold)
                let rise = (0.35 * crest - 0.27 * x * x + s * 0.13 * x) * fold
                let billow = (0.13 * crest - 0.05 * s * x) * fold
                return p(s * cross, y + rise, z + billow)
            }
            let loop = GroomShape.resampled(arc.map { drape($0.0, $0.1, $0.2) }, 20)
            var normals = [SIMD3<Double>](), sizes = [SIMD2<Double>]()
            for i in loop.indices {
                let v = loop[min(i + 1, loop.count - 1)] - loop[max(i - 1, 0)]
                let t = Double(i) / Double(loop.count - 1)
                let axis = up + out * (fold * sin(2 * .pi * t) * 0.45 * s)
                normals.append(simd_cross(v, axis) * s)
                let spread = sin(.pi * t)
                let gather = 1 + fold * (0.20 * sin(1.9 * .pi * t) - 0.3 * pow(spread, 12))
                sizes.append([h * (0.24 + 0.80 * spread) * gather, w * (0.05 + 0.024 * fold)])
            }
            mesh.tube(loop, outs: normals, sizes: sizes, sides: 8, slot: HairLayerMesh.ribbon)
            // Two raised folds open out from the gathered center.
            for crease in [-1.0, 1.0] {
                let pleat = [drape(0.06, 0, 0.10), drape(0.29, 0.13 + crease * 0.16, 0.226),
                             drape(0.55, 0.18 + crease * 0.32, 0.30), drape(0.79, 0.26 + crease * 0.55, 0.24)]
                mesh.tube(pleat, outs: Array(repeating: out, count: pleat.count),
                          sizes: [0.04, 0.085, 0.075, 0.004].map { [h * $0, w * $0 * (0.36 + fold * 0.32)] },
                          sides: 5, slot: HairLayerMesh.ribbon)
            }
            let drop = layer.length * (1 - 0.20 * s * fold)
            let ribbon = [p(0.06 * s, 0, -0.08), p(0.37 * s, -0.4 * drop, -0.17),
                          p((0.69 + 0.18 * fold) * s, -1.10 * drop, -0.33 + 0.29 * fold),
                          p((0.9 + 0.23 * fold) * s, -1.70 * drop, -0.36 + 0.14 * fold),
                          p((1.08 - 0.09 * fold) * s, -2.1 * drop, -0.19)]
            let tail = GroomShape.resampled(ribbon, 12)
            mesh.tube(tail, outs: Array(repeating: out, count: tail.count),
                      sizes: tail.indices.map { [w * (0.12 + 0.08 * Double($0) / Double(tail.count)), w * 0.025] },
                      sides: 6, slot: HairLayerMesh.ribbon)
        }
        let band = [-0.53, -0.39, 0, 0.39, 0.53].map { p(0, $0, 0.105) }
        mesh.tube(band, outs: Array(repeating: out, count: band.count),
                  sizes: [0.14, 0.19, 0.17, 0.19, 0.14].map { [w * $0, w * $0] }, sides: 10, slot: HairLayerMesh.ribbon)
    }

    private mutating func bow(at: SIMD3<Double>, side: SIMD3<Double>, up: SIMD3<Double>, out: SIMD3<Double>, size: Double) {
        func place(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Double> { at + (side * x + up * y + out * z) * size }
        for s in [1.0, -1] {
            let loop = [(0.0, 0.02, 0.0), (0.40, 0.14, 0.16), (0.82, -0.08, 0.12), (0.98, -0.42, 0.02), (0.74, -0.50, 0.05), (0.34, -0.20, 0.1), (0, -0.02, 0.02)].map { place($0.0 * s, $0.1, $0.2) }
            let line = GroomShape.resampled(loop, 12)
            mesh.tube(line, outs: line.map { simd_normalize($0 - place(0.55 * s, -0.17, 0) + out * 0.02) }, sizes: line.indices.map { i in let t = Double(i) / 12; return [size * (0.10 + 0.13 * sin(t * .pi)), size * 0.022] }, sides: 4, slot: HairLayerMesh.ribbon)
            // The ends fall, whichever way the bow faces, and lie on what is below.
            let fall = simd_normalize(SIMD3(0, -1, 0) - up * 0.6)
            let tail = GroomShape.resampled([(0.0, 0.0, 0.04), (0.28, 0.35, 0.12), (0.34, 0.8, 0.04), (0.55, 1.25, 0.12)].map { at + (side * ($0.0 * s) + fall * ($0.1 * (s > 0 ? 1 : 1.15)) + out * $0.2) * size }, 8).map { head.clear($0, by: 0.11) }
            mesh.tube(tail, outs: tail.map { $0.y > -0.3 && abs(out.y) > 0.5 ? HairLayerMesh.round($0) : out }, sizes: tail.indices.map { [size * (0.07 + 0.009 * Double($0)), size * 0.018] }, sides: 4, slot: HairLayerMesh.ribbon)
        }
        let knot = [place(0, 0.13, 0.08), place(0, 0, 0.11), place(0, -0.13, 0.08)]
        mesh.tube(knot, outs: knot.map { _ in out }, sizes: [[size * 0.09, size * 0.05], [size * 0.13, size * 0.09], [size * 0.09, size * 0.05]], sides: 6, slot: HairLayerMesh.ribbon)
    }
}
