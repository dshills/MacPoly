import Foundation
import simd

/// One lock of a hairstyle, in the measure of the head: a line from root to tip, and which way is out along it.
struct HairLock: Sendable {
    var points: [SIMD3<Double>]
    var outs: [SIMD3<Double>]
    /// Half of its widest width, and how thick it is there.
    var width: Double, thickness: Double
    /// 0 ends in a point, 1 is cut straight.
    var blunt = 0.0
    /// How wide the root is, in shares of the width. Small roots make a hairline that looks grown.
    var root = 0.72
    var part = Part.head
    /// `under` is short fine hair close to the skin, which covers it where longer hair parts.
    enum Part: Sendable { case head, tail, band, under }
}

/// Lets a hairstyle grow over a head.
struct HairGrowth {
    let style: HairStyle
    let head: HairHead
    private var random: UInt64
    private let hasCollar: Bool

    init(_ style: HairStyle, on head: HairHead) {
        self.style = style
        self.head = head
        // Only garments near the shoulders should change the cut. Boots and trousers
        // also have collision surfaces, but do not raise the hairline.
        let neck = head.place.transformPoint([0, -0.65, 0])
        let reach = simd_length(head.place.transformDirection([0, 0.85, 0]))
        hasCollar = head.clothes.contains { $0.nearest(to: neck, maxDistance: reach) != nil }
        random = style.seed &* 0x9E37_79B9_7F4A_7C15 | 1
    }

    private mutating func next(_ range: ClosedRange<Double> = -1...1) -> Double {
        random ^= random << 13; random ^= random >> 7; random ^= random << 17
        return range.lowerBound + (range.upperBound - range.lowerBound) * Double(random >> 11) / Double(1 << 53)
    }

    /// The lowest tilt where hair grows, in degrees: high over the forehead, down past the ears to the nape.
    static func hairline(_ turn: Double) -> Double {
        let at = abs(atan2(sin(turn), cos(turn))) * 180 / .pi
        let line: [(Double, Double)] = [(0, 14), (35, 13), (62, 4), (84, -6), (108, -22), (140, -38), (180, -42)]
        for (a, b) in zip(line, line.dropFirst()) where at <= b.0 {
            let t = (at - a.0) / (b.0 - a.0), s = t * t * (3 - 2 * t)
            return a.1 + (b.1 - a.1) * s
        }
        return line[line.count - 1].1
    }

    /// Where this cut starts. A fringe falls over painted hair, so it starts higher and leaves the eyes free.
    func low(_ turn: Double) -> Double {
        switch style.cut {
        case .short, .curly, .bob, .long: max(Self.hairline(turn), forehead(turn))
        // Loose hair at the nape would stand off like a collar if it began at the very end of the paint.
        case .swept, .spiky: cos(turn) < -0.42 ? Self.hairline(turn) : head.hairline(turn)
        case .ponytail where hasCollar && cos(turn) < -0.42:
            // A high collar catches the low ends of the nape. Gather them into the knot from above the rim.
            max(Self.hairline(turn), head.hairline(turn))
        case .ponytail, .bun, .braid: head.hairline(turn)
        }
    }

    /// A fringe needs room to fall between its roots and the brows.
    private func forehead(_ turn: Double) -> Double {
        // Loose hair beside the face must not grow at the corner of the eye. It falls past the temple from above.
        let isHanging = style.cut == .bob || style.cut == .long, free = min(1, max(0, isHanging ? (cos(turn) - 0.25) / 0.2 : (cos(turn) - 0.55) / 0.25))
        return free == 0 ? -90 : -90 + free * (90 + asin(min(0.9, max(-0.9, (head.brow + 0.10) / head.radius(HairHead.way(turn, 0.3))))) * 180 / .pi)
    }

    /// Keeps a lock off the brows. One that lies across the forehead moves up by half its width, and one that comes down ends above them.
    /// False when there is no room for more than a sliver.
    private func overBrows(_ points: inout [SIMD3<Double>], width: Double) -> Bool {
        // Long hair beside the face has its own rule, see `beside`.
        guard points.allSatisfy({ $0.y > -0.35 }) else { return true }
        let last = points.count - 1
        /// How far the lock reaches below the brows here.
        func depth(_ i: Int) -> (over: Double, across: Double) {
            let p = points[i], way = simd_normalize(points[min(i + 1, last)] - points[max(i - 1, 0)]), share = Double(i) / Double(last), across = hypot(way.x, way.z)
            guard p.z > 0, abs(p.x) < 0.27, p.y > -0.35 else { return (0, across) }
            return (max(0, head.brow - p.y + width * (1 - share * 0.8) * across), across)
        }
        let deep = (0...last).map(depth), most = deep.map(\.over).max() ?? 0
        // A lock that is combed up only touches the brows with its root, so it starts higher.
        if most > 0, most < 0.16, points[last].y > points[0].y + 0.1 || deep.allSatisfy({ $0.over == 0 || $0.across > 0.6 }) {
            for i in 0...last {
                let from = points[i], gap = max(0, simd_length(from) - head.radius(simd_normalize(from)))
                points[i] = head.clear(from + [0, most, 0], by: gap)
            }
            return true
        }
        func isLow(_ i: Int) -> Bool { depth(i).over > 0 }
        guard let stop = (1...last).first(where: isLow) else { return true }
        // The same number of points over the part that stays.
        let plain = points, end = max(Double(stop) - 0.5, 0.6)
        for i in 0...last {
            let at = Double(i) / Double(last) * end, k = min(Int(at), last - 1)
            points[i] = plain[k] + (plain[k + 1] - plain[k]) * (at - Double(k))
        }
        return simd_distance(points[0], points[last]) > width * 0.75
    }

    /// What a cut asks of each lock.
    /// Fine hair grows from many more places than shaped locks.
    private var isFine: Bool { style.finish == .strands }

    private struct Habit {
        var length = 0.3, width = 0.13, thickness = 0.05, steps = 5
        /// How strongly it hangs, stands off and keeps its direction.
        var fall = 0.3, lift = 0.1, hold = 0.5
        var gap = 0.035, blunt = 0.0
        /// How strongly it is drawn back to the head, and how many rows and how many locks around there are.
        var cling = 0.0, rows = 4, across = 11.0
    }

    /// Where tied hair comes together.
    private var knot: SIMD3<Double> { HairHead.way(.pi, (style.cut == .ponytail ? 32.0 : style.cut == .bun ? 50 : -16) * .pi / 180) }

    mutating func locks() -> [HairLock] {
        // The strands of a braid keep their places to each other. Its line is laid out as a whole.
        shaped().map { style.cut == .braid && $0.part != .head || $0.part == .band ? $0 : laid($0) }
    }

    /// Lays a lock on the shoulders and the clothes with all of its width, not only with its middle.
    private func laid(_ lock: HairLock) -> HairLock {
        var lock = lock
        let last = lock.points.count - 1
        guard lock.points.contains(where: { $0.y < -0.35 }) else { return lock }
        // A bob ends above the shoulders. Only a longer one lies on them.
        if style.cut == .bob, style.length < 1.4 { return cutAboveTheShoulders(lock) }
        // It turns flat to what it lies on, little by little.
        var outs = lock.outs
        for i in 1...last {
            guard let ground = head.ground(lock.points[i]) else { continue }
            let near = Self.ease((0.25 - ground.depth) / 0.25) * 0.75, mixed = lock.outs[i] * (1 - near) + ground.out * near
            if simd_length(mixed) > 0.2 { outs[i] = simd_normalize(mixed) }
        }
        func soft(_ line: [SIMD3<Double>]) -> [SIMD3<Double>] {
            line.indices.map { i in i == 0 ? line[0] : i == last ? (line[i] + line[i - 1]) / 2 : line[i] / 2 + (line[i - 1] + line[i + 1]) / 4 }
        }
        for _ in 0..<2 { outs = soft(outs) }
        lock.outs = outs.enumerated().map { simd_length($1) > 0.2 ? simd_normalize($1) : lock.outs[$0] }
        let plain = lock.points
        var moved = [SIMD3<Double>](repeating: .zero, count: last + 1)
        for pass in 0..<7 {
            var pushes = moved.map { _ in SIMD3<Double>.zero }
            for i in 1...last {
                let share = Double(i) / Double(last), scale = 1 - (1 - lock.blunt) * pow(max(0, (share - 0.35) / 0.65), 1.6)
                let way = simd_normalize(lock.points[min(i + 1, last)] - lock.points[i - 1]), raw = lock.outs[i] - way * simd_dot(lock.outs[i], way)
                guard simd_length(raw) > 1e-6 else { continue }
                let out = simd_normalize(raw), side = simd_cross(way, out) * lock.width * scale, under = out * lock.thickness * 0.45 * scale
                var most = 0.0
                for middle in [lock.points[i], (lock.points[i] + lock.points[i - 1]) / 2] {
                    for across in [-1.0, -0.5, 0, 0.5, 1] {
                        guard let ground = head.ground(middle + side * across - under) else { continue }
                        let need = 0.012 - ground.depth
                        if need > most, need < 0.3 { most = need; pushes[i] = ground.out * need }
                    }
                }
            }
            guard pushes.contains(where: { simd_length($0) > 0.002 }) else { break }
            for i in 1...last { moved[i] += pushes[i] }
            // The push spreads along the lock, so that it bends over a shoulder instead of folding there.
            if pass < 5 { moved = soft(moved) }
            for i in 1...last { lock.points[i] = plain[i] + moved[i] }
        }
        // Relax sharp bends left by individual cloth contacts. Pin the roots and tips.
        if hasCollar, style.cut == .long, last > 1 {
            for _ in 0..<3 {
                let old = lock.points
                for i in 1..<last where old[i].y < -0.3 {
                    lock.points[i] = old[i] / 2 + (old[i - 1] + old[i + 1]) / 4
                }
            }
        }
        return lock
    }

    private func cutAboveTheShoulders(_ lock: HairLock) -> HairLock {
        var lock = lock
        let last = lock.points.count - 1, plain = lock, fine = 6
        // Reserve room for the turned-in tips and the straight edges between samples.
        // With a collar, stop half a segment before the first contact.

        let clearance = hasCollar ? 0.04 : 0.012
        func at(_ line: [SIMD3<Double>], _ t: Double) -> SIMD3<Double> { let k = min(Int(t), last - 1); return line[k] + (line[k + 1] - line[k]) * (t - Double(k)) }
        func isFree(_ t: Double) -> Bool {
            let point = at(plain.points, t), k = min(Int(t), last - 1), way = simd_normalize(plain.points[k + 1] - plain.points[k]), up = at(plain.outs, t), raw = up - way * simd_dot(up, way)
            guard point.y < -0.3, simd_length(raw) > 1e-6 else { return true }
            let out = simd_normalize(raw), side = simd_cross(way, out) * lock.width
            return [-1.0, -0.5, 0, 0.5, 1].allSatisfy { across in head.ground(point + side * across - out * lock.thickness * 0.45).map { $0.depth > clearance } ?? true }
        }
        guard let stop = (1...(last * fine)).first(where: { !isFree(Double($0) / Double(fine)) }) else { return lock }
        let end = max(Double(stop - (hasCollar ? fine / 2 : 1)) / Double(fine), hasCollar ? 0.5 : 1)
        for i in 0...last {
            let t = Double(i) / Double(last) * end
            lock.points[i] = at(plain.points, t)
            lock.outs[i] = simd_normalize(at(plain.outs, t))
        }
        return lock
    }

    private mutating func shaped() -> [HairLock] {
        switch style.cut {
        case .short, .swept, .spiky, .curly, .bob, .long: return grown()
        case .ponytail:
            return gathered(to: knot) + tail(from: knot, length: 1.05 * style.length)
        case .bun:
            return gathered(to: knot) + bun(at: knot)
        case .braid:
            return gathered(to: knot) + braid(from: knot)
        }
    }

    private var habit: Habit {
        switch style.cut {
        case .short: Habit(length: 0.32, width: 0.14, thickness: 0.055, steps: 4, fall: 0.35, lift: 0.2, cling: 0.35)
        case .swept: Habit(length: 0.46, width: 0.14, thickness: 0.06, steps: 5, fall: 0.18, lift: 0.3, cling: 0.45, rows: 4, across: 11)
        case .spiky: Habit(length: 0.36, width: 0.15, thickness: 0.11, steps: 3, fall: 0, lift: 0.95, hold: 0.7, rows: 5, across: 10)
        case .curly: Habit(length: 0.36, width: 0.115, thickness: 0.095, steps: 6, fall: 0.35, lift: 0.7, gap: 0.05, cling: 0.1, rows: 5, across: 11)
        case .bob: Habit(length: 1.0, width: 0.165, thickness: 0.06, steps: 7, fall: 0.8, lift: 0.12, hold: 0.35, gap: 0.05, blunt: 0.8, cling: 0.5)
        case .long: Habit(length: 1.75, width: 0.17, thickness: 0.06, steps: 9, fall: 0.8, lift: 0.12, hold: 0.35, gap: 0.05, blunt: 0.35, cling: 0.5)
        case .ponytail, .bun, .braid: Habit(length: 1, width: 0.12, thickness: 0.035, steps: 6, gap: 0.02)
        }
    }

    /// Roots in rows from the hairline to the crown, so that upper locks lie over lower ones.
    private mutating func roots(rows: Int, across: Double) -> [(turn: Double, tilt: Double, height: Double)] {
        var found: [(Double, Double, Double)] = []
        for row in 0..<rows {
            let height = Double(row) / Double(max(rows - 1, 1)), middle = -8 + 82 * height
            let count = max(3, Int((across * cos(middle * .pi / 180) * style.density.squareRoot()).rounded()))
            for k in 0..<count {
                let turn = (Double(k) + (row % 2 == 0 ? 0 : 0.5) + next() * (0.15 * style.mess + (isFine ? 0.3 : 0))) / Double(count) * 2 * .pi
                let low = self.low(turn) + (isFine ? 0 : 2)
                found.append((turn, low + (80 - low) * height + next() * 3 * style.mess, height))
            }
        }
        return found
    }

    /// Which way hair lies at a place on the head.
    private func lie(_ at: SIMD3<Double>) -> SIMD3<Double> {
        let side = at.x - style.part * 0.35 * max(0, 1 - abs(at.z + 0.1) * 0.2), sign = side < 0 ? -1.0 : 1.0
        func along(_ v: SIMD3<Double>) -> SIMD3<Double> { v - at * simd_dot(v, at) }
        let whorl = HairHead.way(.pi, 62 * .pi / 180)
        switch style.cut {
        case .short:
            // Out from the whorl, and over the forehead to the side away from the part.
            return along(-whorl) + along([-(style.part < 0 ? -1 : 1) * 0.5 * max(0, at.z), 0, 0])
        case .swept: return along([-(style.part < 0 ? -1 : 1) * 0.75 * max(0, at.z + 0.3), at.z > 0 ? 0.25 : -0.7, -0.85])
        case .spiky: return along([0, at.y > 0 ? 0.75 : max(-1, 0.75 + 7 * at.y), -0.55])
        case .curly: return along(-whorl) * 0.6
        case .bob, .long:
            // Down from the part, and back from the face.
            return along([sign * 0.8 * max(0, at.y), -0.7, at.z > 0 ? -0.55 * at.z : 0])
        case .ponytail, .bun, .braid: return along(knot)
        }
    }

    private mutating func grown() -> [HairLock] {
        let habit = habit, isHanging = style.cut == .bob || style.cut == .long
        return roots(rows: isFine ? habit.rows * 2 : habit.rows, across: habit.across * (isFine ? 1.7 : 1)).compactMap { root -> HairLock? in
            let way = HairHead.way(root.turn, root.tilt * .pi / 180)
            // Bobbed and long hair has a fringe over the forehead, and the rest falls beside the face.
            let isFringe = isHanging && root.height < 0.45 && cos(root.turn) > 0.74
            // Swept and spiky hair stands up on top. Around the ears and the nape it lies close and is shorter, or it would stick out like whiskers.
            let free = style.cut == .spiky || style.cut == .swept ? Self.ease((way.y + 0.25) / 0.65) : 1, lift = habit.lift * (0.12 + 0.88 * free)
            var length = habit.length * style.length * (1 + next() * 0.22 * style.mess) * (0.7 + 0.3 * free)
            let gap = habit.gap * style.volume * (0.5 + root.height)
            // Loose cards lift off the head little by little. If they began above it, their dark undersides would show at the crown.
            let isFlat = isHanging && style.finish == .cards
            func rise(_ i: Int) -> Double { isFlat ? gap * min(1, 0.35 + 0.3 * Double(i - 1)) : gap }
            var point = way * (head.radius(way) + (isFlat ? -0.006 : gap * 0.4)), course = simd_normalize(lie(way) + way * lift * style.volume + jitter(0.35 * style.mess))
            var points = [point], outs = [way]
            // Cut on one level, wherever the lock began.
            let floor: Double? = style.cut == .bob ? -0.60 * style.length : style.cut == .long ? -1.55 * style.length : nil
            if let floor { length = max(0.25, point.y - floor + 0.25 * root.height) * (1 + next() * 0.06 * style.mess) }
            // A fringe ends above the eyes.
            if isFringe { length = max(0.06, point.y - head.brow) * (1 + next() * 0.05 * style.mess) }
            if style.cut == .short || style.cut == .curly { length *= 1 - 0.45 * max(0, cos(root.turn)) * (1 - root.height) }
            if style.cut == .short || style.cut == .curly, cos(root.turn) > 0.74, root.height < 0.45 { length = min(length, max(0.08, (point.y - head.brow) * 1.2)) }
            let step = length / Double(habit.steps), phase = next(0...(2 * .pi))
            for i in 1...habit.steps {
                let share = Double(i) / Double(habit.steps), out = simd_normalize(point)
                var pull = course * habit.hold * 2 + SIMD3(0, -habit.fall * (0.4 + share * 1.8), 0) + out * lift * style.volume * (1 - share)
                if isFringe { pull = [point.x * 0.25, -1, 0] + out * 0.1 } else if point.y > -0.25 { pull += lie(out) * (1 - share * 0.5) }
                course = simd_normalize(pull)
                point += course * step
                if isHanging, !isFringe { point = beside(point, gap: gap) }
                point = head.clear(point, by: rise(i))
                // What stands off too far is drawn back.
                if point.y > -0.3 {
                    let far = simd_length(point), at = point / far, near = head.radius(at) + rise(i) * (1 + 2 * lift)
                    if far > near { point = at * (far + (near - far) * (isFlat && i < 3 ? 1 : max(habit.cling, 0.6 * (1 - free)) / style.volume)) }
                }
                // Below the ears the head gets narrower. Loose hair hangs down there instead of flaring out.
                if free < 1, point.y < 0 {
                    let wide = simd_length(SIMD2(point.x, point.z)), most = head.radius(HairHead.way(atan2(point.x, point.z), 0)) + gap
                    if wide > most { point *= SIMD3(most / wide, 1, most / wide) }
                }
                points.append(point)
                outs.append(out)
            }
            curl(&points, outs, phase: phase, turns: length * 4.5)
            // The ends of a bob turn in.
            if style.cut == .bob, !isFringe, let last = points.last { points[points.count - 1] = head.clear(last * SIMD3(0.93, 1, 0.93), by: gap * 0.5) }
            let wide = (isFine ? 0.6 : 1) * habit.width * (1 + next() * 0.15 * style.mess) / style.density.squareRoot().squareRoot()
            guard overBrows(&points, width: wide) else { return nil }
            return HairLock(points: points, outs: outs, width: wide, thickness: habit.thickness * style.volume.squareRoot() * (0.45 + 0.55 * free), blunt: habit.blunt)
        }
    }

    /// Keeps hanging hair out of the face and near the neck.
    private func beside(_ point: SIMD3<Double>, gap: Double) -> SIMD3<Double> {
        var point = point
        var wide = simd_length(SIMD2(point.x, point.z)), turn = atan2(point.x, point.z)
        let open = max(0, min(1, (0.36 - point.y) / 0.28)) * 68 * .pi / 180
        if abs(turn) < open {
            let side = turn == 0 ? (style.part > 0 ? -1.0 : 1.0) : turn < 0 ? -1.0 : 1.0
            turn = side * open
        }
        if point.y < 0 { wide = min(wide, head.radius(HairHead.way(turn, 0)) + gap * 1.6 + 0.03 * style.volume) }
        // Long hair falls in front of a shoulder or behind it, not onto it.
        let low = max(0, min(1, (-0.5 - point.y) / 0.3))
        if style.cut == .long, low > 0, abs(turn) > 45 * .pi / 180, abs(turn) < 135 * .pi / 180 {
            let side = turn < 0 ? -1.0 : 1.0, away = (abs(turn) < 82 * .pi / 180 ? 45.0 : 135.0) * .pi / 180
            turn += (side * away - turn) * low
        }
        point.x = sin(turn) * wide
        point.z = cos(turn) * wide
        return point
    }

    private static func ease(_ t: Double) -> Double { let t = max(0, min(1, t)); return t * t * (3 - 2 * t) }

    private mutating func jitter(_ size: Double) -> SIMD3<Double> { SIMD3(next(), next(), next()) * size }

    /// Winds a lock around its own line, more toward the tip.
    private func curl(_ points: inout [SIMD3<Double>], _ outs: [SIMD3<Double>], phase: Double, turns: Double) {
        guard style.curl > 0 else { return }
        let plain = points, last = points.count - 1
        for i in 1...last {
            let share = Double(i) / Double(last), along = simd_normalize(plain[min(i + 1, last)] - plain[i - 1])
            let out = simd_normalize(outs[i] - along * simd_dot(outs[i], along)), side = simd_cross(along, out), angle = phase + share * turns * 2 * .pi / 1.8
            points[i] += (side * cos(angle) + out * (sin(angle) * 0.7 + 0.5)) * 0.075 * style.curl * share.squareRoot()
        }
    }

    /// Short hair all over the scalp, down to the hairline.
    mutating func under() -> [HairLock] {
        let count = 520, gap = 0.012
        return (0..<count).compactMap { k in
            // Even places all around, each a little off.
            let up = 1 - 2 * (Double(k) + 0.5) / Double(count), turn = Double(k) * 2.399963 + next() * 0.06, tilt = asin(max(-1, min(1, up + next() * 0.02)))
            guard tilt * 180 / .pi > low(turn) + 0.5 else { return nil }
            let way = HairHead.way(turn, tilt)
            var point = way * (head.radius(way) + gap * 0.5), points = [point], outs = [way]
            for _ in 1...4 {
                let out = simd_normalize(point), course = lie(out) + jitter(0.06)
                guard simd_length(course) > 1e-3 else { break }
                let next = simd_normalize(point + simd_normalize(course) * 0.055), turn = atan2(next.x, next.z)
                // It stays off the face.
                if cos(turn) > -0.2, asin(max(-1, min(1, next.y))) * 180 / .pi < low(turn) - 1 { break }
                point = next * (head.radius(next) + gap)
                points.append(point)
                outs.append(next)
            }
            return points.count > 2 ? HairLock(points: points, outs: outs, width: 0.075, thickness: 0.012, blunt: 0.9, part: .under) : nil
        }
    }

    // MARK: - Tied hair

    /// Smooth locks from the hairline to the knot.
    private mutating func gathered(to knot: SIMD3<Double>) -> [HairLock] {
        let habit = habit, count = max(10, Int(((isFine ? 46 : 20) * style.density.squareRoot()).rounded())), end = knot * (head.radius(knot) + 0.02)
        // Solid locks this thin would look like leaves on the cheek.
        return (style.finish == .locks ? [] : wisps()) + (0..<count).map { k in
            // Roots stand in two uneven rows and start inside the skin, so that no edge shows.
            let turn = (Double(k) + 0.5) / Double(count) * 2 * .pi, way = HairHead.way(turn, (low(turn) + (k % 2 == 0 ? -1 : 3) + next() * 1.2) * .pi / 180)
            var points: [SIMD3<Double>] = [], outs: [SIMD3<Double>] = []
            for i in 0...habit.steps {
                let share = Double(i) / Double(habit.steps), mixed = way * (1 - share) + knot * share + [0, style.cut == .braid ? 0.55 * sin(share * .pi) * max(0, cos(turn) + 0.3) : 0, 0]
                let at = simd_length(mixed) > 0.05 ? simd_normalize(mixed) : HairHead.way(turn, .pi / 2)
                let gap = i == 0 ? -0.012 : (0.012 + 0.05 * sin(share * .pi) * style.volume) * (1 + next() * 0.3 * style.mess)
                points.append(i == habit.steps ? end : at * (head.radius(at) + gap))
                // Flat to the head, or its edges would stand off behind the ears.
                outs.append(simd_normalize(head.normal(at) + at * 0.3))
            }
            return HairLock(points: points, outs: outs, width: 0.105 / style.density.squareRoot().squareRoot(), thickness: habit.thickness, blunt: 0.35, root: 0.3)
        }
    }

    /// Short loose hair at the temples, which a tie does not catch.
    private mutating func wisps() -> [HairLock] {
        var found: [HairLock] = []
        for side in [-1.0, 1] {
            for (place, long) in [(52.0, 0.34), (66, 0.24)] {
                let turn = side * (place + next() * 3) * .pi / 180, way = HairHead.way(turn, (low(turn) + 2) * .pi / 180), length = long * (1 + next() * 0.15)
                var point = way * (head.radius(way) - 0.008), course = simd_normalize(way * 0.55 + [side * 0.2, -0.35, 0.15]), points = [point], outs = [way]
                for i in 1...4 {
                    course = simd_normalize(course + [i > 2 ? side * 0.1 : 0, -0.6, i > 2 ? 0.12 : -0.05])
                    point = head.clear(point + course * length / 4, by: 0.022)
                    points.append(point)
                    outs.append(way)
                }
                found.append(HairLock(points: points, outs: outs, width: 0.030, thickness: 0.018, root: 0.4))
            }
        }
        return found
    }

    private func band(at place: SIMD3<Double>, along way: SIMD3<Double>, size: Double) -> HairLock {
        let side = simd_normalize(simd_cross(way, abs(way.y) < 0.9 ? [0, 1, 0] : [1, 0, 0])), other = simd_cross(way, side)
        let ring = (0...8).map { k in let t = Double(k) / 8 * 2 * .pi; return side * cos(t) + other * sin(t) }
        return HairLock(points: ring.map { place + $0 * size }, outs: ring, width: size * 0.42, thickness: size * 0.35, blunt: 1, part: .band)
    }

    private mutating func tail(from knot: SIMD3<Double>, length: Double) -> [HairLock] {
        let start = knot * (head.radius(knot) + 0.05), steps = 7, count = max(5, Int((8 * style.density.squareRoot()).rounded()))
        var found = [band(at: start + knot * 0.015, along: simd_normalize(knot + [0, 0.15, 0]), size: 0.085)]
        for k in 0..<count {
            let around = Double(k) / Double(count) * 2 * .pi, spread = SIMD3(cos(around), sin(around) * 0.7, sin(around) * 0.7) * (k == 0 ? 0 : 1)
            var course = simd_normalize(knot * 1.1 + [0, 0.45, 0] + spread * 0.35), point = start, points = [point], outs = [simd_normalize(spread + knot * 0.6)]
            let own = length * (1 + next() * 0.12 * (0.4 + style.mess))
            for i in 1...steps {
                let share = Double(i) / Double(steps)
                course = simd_normalize(course + [0, -0.62, 0] + spread * (0.12 * style.volume - 0.30 * share))
                point = head.clear(point + course * own / Double(steps), by: 0.06)
                points.append(point)
                outs.append(simd_normalize(spread + knot * 0.6))
            }
            curl(&points, outs, phase: around, turns: own * 2)
            found.append(HairLock(points: points, outs: outs, width: 0.115 * style.volume.squareRoot(), thickness: 0.075, part: .tail))
        }
        return found
    }

    /// Locks wound into a ball.
    private mutating func bun(at knot: SIMD3<Double>) -> [HairLock] {
        let size = 0.17 * (0.6 + 0.4 * style.volume) * (0.7 + 0.3 * style.length), middle = knot * (head.radius(knot) + size * 0.75)
        let side = simd_normalize(simd_cross([0, 1, 0], knot)), other = simd_cross(knot, side)
        var found = [band(at: knot * (head.radius(knot) + 0.02), along: knot, size: size * 0.62)]
        let count = max(5, Int((7 * style.density.squareRoot()).rounded()))
        for k in 0..<count {
            let begin = Double(k) / Double(count) * 2 * .pi + next() * 0.2 * style.mess
            var points: [SIMD3<Double>] = [], outs: [SIMD3<Double>] = []
            for i in 0...6 {
                let share = Double(i) / 6, turn = begin + share * 2.6, tilt = -0.9 + share * 2.4
                let out = (side * cos(turn) + other * sin(turn)) * cos(tilt) + knot * sin(tilt)
                points.append(middle + out * size)
                outs.append(out)
            }
            found.append(HairLock(points: points, outs: outs, width: size * 0.46, thickness: size * 0.30, blunt: 0.2, part: .tail))
        }
        return found
    }

    /// Three strands that cross over each other down the back.
    private mutating func braid(from knot: SIMD3<Double>) -> [HairLock] {
        let length = 1.15 * style.length, crossings = max(3, Int((length * 5.5).rounded())), steps = crossings * 4, start = knot * (head.radius(knot) + 0.05)
        // The line down the back first.
        var line = [start], point = start, course = simd_normalize(knot + [0, -0.5, 0])
        for _ in 1...steps {
            course = simd_normalize(course + [0, -0.35, 0])
            point = head.clear(point + course * length / Double(steps), by: 0.075)
            line.append(point)
        }
        var found: [HairLock] = []
        for strand in 0..<3 {
            var points: [SIMD3<Double>] = [], outs: [SIMD3<Double>] = []
            for i in 0...steps {
                let along = simd_normalize(line[min(i + 1, steps)] - line[max(i - 1, 0)]), side = simd_normalize(simd_cross([0, 0, -1] - along * simd_dot([0, 0, -1], along), along))
                let out = simd_cross(along, side), share = Double(i) / Double(steps), angle = (Double(i) / 4 / 1.5 + Double(strand) / 3) * 2 * .pi / 1.0
                let size = (0.085 * (1 - 0.45 * share)) * style.volume.squareRoot()
                points.append(line[i] + side * sin(angle) * size - out * sin(2 * angle) * size * 0.42)
                outs.append(simd_normalize(-out + side * sin(angle) * 0.5))
            }
            found.append(HairLock(points: points, outs: outs, width: 0.068 * style.volume.squareRoot(), thickness: 0.062, blunt: 0.7, part: .tail))
        }
        let end = line[steps], way = simd_normalize(line[steps] - line[steps - 1])
        found.append(band(at: end, along: way, size: 0.05))
        for k in 0..<4 {
            let around = Double(k) / 4 * 2 * .pi, spread = SIMD3(cos(around), 0, sin(around)) * 0.05
            found.append(HairLock(points: [end, end + way * 0.09 + spread, end + way * 0.2 + spread * 0.5], outs: Array(repeating: simd_normalize(spread + [0, 0, -0.01]), count: 3), width: 0.05, thickness: 0.035, part: .tail))
        }
        return found
    }
}
