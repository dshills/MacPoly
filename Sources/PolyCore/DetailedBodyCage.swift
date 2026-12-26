import Foundation
import simd

extension DetailedBody {
    typealias Part = CharacterBody.Part

    /// A quad cage with clean loops, bone shares and, for each point, how firmly it keeps its own place.
    final class Cage {
        var p = [V](), pulls = [[(String, Double)]](), hold = [Double](), faces = [[Int]](), parts = [Part]()
        /// The points of the lids of an anime eye: a direction from the middle of the eye, and the ring.
        var lids = [Int: SIMD3<Double>]()
        func add(_ v: V, _ pull: [(String, Double)], hold h: Double = 0) -> Int { p.append(v); pulls.append(pull); hold.append(h); return p.count - 1 }
        func quad(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ part: Part) { faces.append([a, b, c, d]); parts.append(part) }
        func wall(_ a: [Int], _ b: [Int], skip: Set<Int> = [], _ part: (Int) -> Part) { for k in a.indices where !skip.contains(k) { let n = (k + 1) % a.count; quad(a[k], a[n], b[n], b[k], part(k)) } }
        /// Closes a ring of 2 (m + n) points as a grid of m by n quads. The ring starts in a corner and runs along m first.
        func cap(_ r: [Int], _ m: Int, _ n: Int, _ part: Part, _ inner: (Int, Int) -> Int) {
            func at(_ i: Int, _ j: Int) -> Int {
                if j == 0 { return r[i] }; if i == m { return r[m + j] }; if j == n { return r[m + n + (m - i)] }; if i == 0 { return r[(2 * (m + n) - j) % r.count] }
                return grid[[i, j]]!
            }
            var grid = [SIMD2<Int>: Int]()
            for i in 1..<max(m, 1) where m > 1 { for j in 1..<max(n, 1) where n > 1 { grid[[i, j]] = inner(i, j) } }
            for i in 0..<m { for j in 0..<n { quad(at(i, j), at(i + 1, j), at(i + 1, j + 1), at(i, j + 1), part) } }
        }
        /// Drops the points that no face uses, such as those inside an opening.
        func tidy() {
            let used = Set(faces.joined()).sorted(), place = Dictionary(uniqueKeysWithValues: used.enumerated().map { ($1, $0) })
            p = used.map { p[$0] }; pulls = used.map { pulls[$0] }; hold = used.map { hold[$0] }
            lids = Dictionary(uniqueKeysWithValues: lids.compactMap { key, value in place[key].map { ($0, value) } })
            faces = faces.map { $0.map { place[$0]! } }
        }
        func middle(_ r: [Int]) -> V { r.reduce(V.zero) { $0 + p[$1] } / Double(r.count) }
    }

    static func cage(_ form: Shape) -> Cage {
        let s = form.s, h = s.h, u = s.hh; let c = Cage()
        let body = { (q: V) in smin(form.trunk(q), form.throat(q), h * 0.03) }
        // Trunk: sixteen points around, the front first, then to the figure's left.
        func ring(_ y: (Double) -> Double, _ f: (V) -> Double, z: Double = 0, _ pull: (Int) -> [(String, Double)]) -> [Int] {
            (0..<16).map { k in let a = Double(k) * .pi / 8, d = V(sin(a), 0, cos(a)); return c.add(hit(f, [0, y(a), z], d, h * 0.3), pull(k)) }
        }
        func side(_ k: Int) -> String? { (1...7).contains(k) ? "L" : (9...15).contains(k) ? "R" : nil }
        func sleeve(_ k: Int, _ own: Double) -> [(String, Double)] {
            let table: [Int: Double] = [2: 0.55, 3: 0.9, 4: 1.0, 5: 0.9, 6: 0.55], near: Double = table[k > 8 ? 16 - k : k] ?? 0
            guard near > 0, let e = side(k) else { return [("Chest", 1)] }
            return [("Chest", 1 - own * near), ("Upper Arm." + e, own * near)]
        }
        func hipPull(_ k: Int, _ own: Double) -> [(String, Double)] {
            guard let e = side(k) else { return [("Hips", 1)] }
            let table: [Int: Double] = [1: 0.5, 7: 0.5], share = own * (table[k > 8 ? 16 - k : k] ?? 1)
            return [("Hips", 1 - share), ("Thigh." + e, share)]
        }
        let t = s.trunk, hip = s.hip
        let lower = { (q: V) in smin(form.trunk(q), smin(form.leg(q), form.leg([-q.x, q.y, q.z]), h * 0.006), h * 0.02) }
        var rows = [[Int]]()
        let crotch = hip - h * 0.040
        rows.append(ring({ crotch + h * 0.020 * abs(sin($0)) }, lower) { hipPull($0, 0.55) })
        rows.append(ring({ hip - h * 0.006 + h * 0.022 * abs(sin($0)) }, lower) { hipPull($0, 0.28) })
        rows.append(ring({ _ in hip + t * 0.125 }, form.trunk) { hipPull($0, 0.06) })
        rows.append(ring({ _ in hip + t * 0.20 }, form.trunk) { _ in [("Hips", 0.72), ("Spine", 0.28)] })
        rows.append(ring({ _ in hip + t * 0.275 }, form.trunk) { _ in [("Hips", 0.45), ("Spine", 0.55)] })
        rows.append(ring({ _ in hip + t * 0.38 }, form.trunk) { _ in [("Hips", 0.15), ("Spine", 0.85)] })
        rows.append(ring({ _ in hip + t * 0.49 }, form.trunk) { _ in [("Spine", 0.75), ("Chest", 0.25)] })
        rows.append(ring({ _ in hip + t * 0.60 }, form.trunk) { _ in [("Spine", 0.35), ("Chest", 0.65)] })
        let r = s.armR
        let under = ring({ mixd(hip + t * 0.70, s.sy - r * 0.98, pow(abs(sin($0)), 4)) }, form.trunk) { k in [("Spine", 0.08)] + sleeve(k, 0.22).map { ($0.0, $0.1 * 0.92) } }
        let through = ring({ mixd(hip + t * 0.79, s.sy + r * 0.05, pow(abs(sin($0)), 2)) }, form.trunk) { sleeve($0, 0.45) }
        let over = ring({ mixd(hip + t * 0.875, s.sy + r * 1.02, pow(abs(sin($0)), 2)) }, body, z: -h * 0.004) { sleeve($0, 0.38) }
        rows += [under, through, over]
        let r0 = rows[0]
        var gusset = [Int]()
        for i in 0..<rows.count - 1 { c.wall(rows[i], rows[i + 1], skip: i >= 8 ? [2, 3, 4, 5, 10, 11, 12, 13] : []) { _ in i < 2 ? .bottom : i < 3 ? .belt : .top } }
        let yoke = ring({ s.neck - h * 0.006 + h * 0.004 * abs(sin($0)) - h * 0.012 * max(0, cos($0)) }, body, z: -h * 0.006) { k in [("Chest", 0.92), ("Neck", 0.08)] }
        let collar = ring({ s.neck + h * 0.004 - h * 0.010 * max(0, cos($0)) }, body, z: -h * 0.006) { _ in [("Chest", 0.62), ("Neck", 0.38)] }
        let throat = ring({ s.neck + h * 0.013 - h * 0.006 * max(0, cos($0)) }, form.throat, z: -h * 0.005) { _ in [("Chest", 0.2), ("Neck", 0.8)] }
        c.wall(over, yoke) { _ in .top }; c.wall(yoke, collar) { _ in .top }; c.wall(collar, throat) { _ in .skin }

        // Head. Columns are closer together in the face.
        let turn = [0.0, 12, 27, 46, 74, 100, 126, 153, 180].map { $0 * .pi / 180 }
        func row(_ y: @escaping (Double) -> Double, _ f: (V) -> Double, z: Double, at own: [Int: Double] = [:], _ pull: [(String, Double)] = [("Head", 1)]) -> [Int] {
            (0..<16).map { k in let j = k <= 8 ? k : 16 - k, a = (own[j].map { $0 * .pi / 180 } ?? turn[j]) * (k <= 8 ? 1 : -1); return c.add(hit(f, [0, s.chin + u * y(abs(a)), u * z], [sin(a), 0, cos(a)], h * 0.4), pull) }
        }
        let skull = { (q: V) in smin(form.head(q), form.throat(q), u * 0.04) }
        func back(_ front: Double, _ rear: Double, _ from: Double = 0.5, _ to: Double = 1.6) -> (Double) -> Double { { mixd(front, rear, ease(from, to, $0)) } }
        let gullet = row(back(form.face.isAnime ? 0.022 : -0.03, 0.16, 0.8, 2.2), form.throat, z: -0.05, [("Neck", 0.5), ("Head", 0.5)])
        // Under the jaw the surface faces down, so in front these points are found from above.
        let face = form.face, at = face.rows, chin = row(back(at.chin, 0.33, 0.45, 1.7), skull, z: 0)
        let jaw = (0..<16).map { k -> Int in
            let a = k <= 8 ? turn[k] : -turn[16 - k], low = c.p[gullet[k]], high = c.p[chin[k]], from = low + (high - low) * 0.58
            if abs(a) > 1.5 { return c.add(hit(skull, [0, mixd(low.y, high.y, 0.5), -u * 0.06], [sin(a), 0, cos(a)], h * 0.4), [("Head", 0.85), ("Neck", 0.15)]) }
            return c.add(hit(skull, [from.x, s.chin + u * 0.30, from.z], [0, -1, 0], u * 0.5), [("Head", 0.92), ("Neck", 0.08)])
        }
        let m0 = row(back(at.m0, 0.36), form.head, z: 0), m1 = row(back(at.m1, 0.40), form.head, z: 0), m2 = row(back(at.m2, 0.44), form.head, z: 0, at: [1: 8])
        let nose = row(back(at.nose, 0.48), form.head, z: 0, at: [1: 6.5, 2: 22]), e0 = row(back(at.e0, 0.52), form.head, z: 0, at: [1: 6.5]), e1 = row(back(at.e1, 0.56), form.head, z: 0), e2 = row(back(at.e2, 0.60), form.head, z: 0, at: [4: 79])
        let scalp = { (q: V) in form.head(q) }
        let brow = row({ a in mixd(mixd(0.695, 0.635, ease(0.92, 1.26, a)), 0.70, ease(1.35, 1.9, a)) }, form.head, z: 0, at: [3: 58, 4: 71]), line = row({ a in mixd(mixd(0.815, 0.745, ease(0.25, 0.85, a)), 0.78, ease(0.9, 1.6, a)) }, scalp, z: 0, at: [3: 48, 4: 78]), top = row(back(0.93, 0.90), scalp, z: -0.02)
        func hairy(_ low: Int) -> (Int) -> Part { { k in let q = k < 8 ? k : 15 - k; return q >= low ? .hair : .skin } }
        c.wall(throat, gullet) { _ in .skin }; c.wall(gullet, jaw) { hairy(6)($0) }; c.wall(jaw, chin) { hairy(6)($0) }; c.wall(chin, m0) { hairy(5)($0) }
        let mouth: Set = [14, 15, 0, 1], eyes: Set = [1, 2, 13, 14]
        c.wall(m0, m1, skip: mouth) { hairy(5)($0) }; c.wall(m1, m2, skip: mouth) { hairy(5)($0) }
        let ears: Set = [4, 11]
        c.wall(m2, nose) { hairy(5)($0) }; c.wall(nose, e0, skip: ears) { hairy(5)($0) }
        c.wall(e0, e1, skip: eyes.union(ears)) { hairy(5)($0) }; c.wall(e1, e2, skip: eyes) { hairy(4)($0) }
        c.wall(e2, brow) { hairy(4)($0) }; c.wall(brow, line) { hairy(3)($0) }; c.wall(line, top) { _ in .hair }
        let only = [("Head", 1.0)]
        // Crown: the last ring closes as a grid of four by four.
        let crown = (0..<16).map { top[($0 + 14) % 16] }
        let pole = c.middle(top)
        c.cap(crown, 4, 4, .hair) { i, j in
            let a = c.p[top[(i + 14) % 16]], b = c.p[top[(10 - i + 16) % 16]], q = mixd(0, 1, Double(j) / 4), at = a + (b - a) * q
            return c.add(hit(scalp, [at.x * 0.9, pole.y - u * 0.3, at.z * 0.9 + pole.z * 0.1], [0, 1, 0], u), only)
        }
        // Mouth: loops around the lips, the lip line, and a pocket behind it.
        let lips = [m0[14], m0[15], m0[0], m0[1], m0[2], m1[2], m2[2], m2[1], m2[0], m2[15], m2[14], m1[14]]
        func lip(_ wide: Double, _ low: Double, _ high: Double, _ z: Double?, hold: Double) -> [Int] {
            // Twelve points: five below, the corner, five above, the other corner.
            let xs = [-0.72, -0.40, 0, 0.40, 0.72, 1, 0.72, 0.40, 0, -0.40, -0.72, -1]
            return xs.enumerated().map { i, x in
                let up = i > 5 && i < 11, down = i < 5, arch = sqrt(max(0, 1 - x * x * 0.9)), y = face.mouth.y + (up ? high * arch - (x == 0 ? high * (0.12 + 0.20 * max(0, face.definition)) : 0) : down ? -low * arch : 0)
                var q = hit(form.head, [u * wide * x, s.chin + u * y, 0], [0, 0, 1], u)
                if let z { q.z += u * z }
                return c.add(q, only, hold: hold)
            }
        }
        let half = face.mouth.x, l1 = lip(half + 0.032, face.lipLow + 0.025, face.lipHigh + 0.024, nil, hold: 0), l2 = lip(half + 0.006, face.lipLow, face.lipHigh, nil, hold: 0),
            l3 = lip(half, min(0.0035, face.lipLow * 0.4), min(0.0035, face.lipHigh * 0.4), -0.004, hold: 0.9), l4 = lip(half - 0.006, 0.007, 0.007, -0.045, hold: 1)
        c.wall(lips, l1) { _ in .skin }; c.wall(l1, l2) { _ in .skin }; c.wall(l2, l3) { _ in .lips }; c.wall(l3, l4) { _ in .lips }
        let deep = c.middle(l4)
        c.cap(l4, 4, 2, .mouth) { i, _ in c.add([u * 0.04 * Double(i - 2), deep.y, deep.z - u * 0.02], only, hold: 1) }

        for sign in [1.0, -1.0] {
            let L = sign > 0, e = L ? "L" : "R"
            func col(_ k: Int) -> Int { L ? k : (16 - k) % 16 }
            // Eye: a loop on the lids, the rim that lies on the ball, and a pocket behind it.
            let eye = face.eye, ball = V(sign * eye.ball.x * u, s.chin + eye.ball.y * u, eye.ball.z * u), br = eye.radius * u
            let frame = [e0[col(1)], e0[col(2)], e0[col(3)], e1[col(3)], e2[col(3)], e2[col(2)], e2[col(1)], e1[col(1)]]
            func lid(_ wide: Double, _ low: Double, _ high: Double, _ r: Double, hold: Double, shift: Double = 0) -> [Int] {
                let at: [(Double, Double)] = [(-0.62, -0.78), (0.05, -1), (0.66, -0.72), (1, 0.12), (0.62, 0.86), (-0.05, 1), (-0.66, 0.74), (-1, -0.16)]
                return at.map { x, y in
                    if face.isAnime {
                        let ring = r > 1.12 ? 0.0 : r > 1.05 ? 1 : r > 1 ? 2 : 3, q = eye.lid([x, y], ring), i = c.add([sign * q.x * u, s.chin + q.y * u, q.z * u], only, hold: hold)
                        c.lids[i] = [x / simd_length(SIMD2(x, y)), y / simd_length(SIMD2(x, y)), ring]
                        return i
                    }
                    let dx = u * wide * x * sign, dy = u * (y > 0 ? high : low) * y
                    return c.add([ball.x + dx, ball.y + dy, ball.z + sqrt(max(br * br * r * r - dx * dx - dy * dy, br * br * 0.04)) + u * shift], only, hold: hold)
                }
            }
            let o1 = lid(0.067, 0.036, 0.040, 1.16, hold: 0.6), o2 = lid(0.0565, 0.0245, 0.0290, 1.10, hold: 1), o3 = lid(0.054, 0.0220, 0.0260, 1.02, hold: 1), o4 = lid(0.056, 0.030, 0.032, 0.92, hold: 1)
            c.wall(frame, o1) { _ in .skin }; c.wall(o1, o2) { _ in .skin }; c.wall(o2, o3) { _ in .skin }; c.wall(o3, o4) { _ in .skin }
            c.cap([o4[0], o4[1], o4[2], o4[3], o4[4], o4[5], o4[6], o4[7]], 2, 2, .skin) { _, _ in c.add(ball + V(0, 0, br * 0.4), only, hold: 1) }

            // Ear: a cup that opens to the side and a little to the front.
            let hole2 = [nose[col(4)], nose[col(5)], e0[col(5)], e1[col(5)], e1[col(4)], e0[col(4)]], root = c.middle(hole2)
            func ear(_ grow: Double, _ away: Double, _ back: Double, hold: Double) -> [Int] {
                let grow = face.isAnime ? grow * 0.74 : grow, away = face.isAnime ? away * 0.62 : away
                // Lobe in front, lobe behind, rim behind, top behind, top in front, front.
                return [(0.020, -0.098), (-0.024, -0.090), (-0.066, 0.015), (-0.048, 0.098), (0.012, 0.100), (0.022, 0.0)].map { z, y in
                    c.add([root.x + sign * u * (away - 0.35 * min(0, z) * (away > 0.02 ? 1 : 0)), root.y + u * (y * grow + (face.isAnime ? -0.018 : 0.012)), root.z + u * (z * grow - back)], only, hold: hold) }
            }
            var ring = hole2
            for next in [ear(0.78, 0.004, 0.0, hold: 0.8), ear(0.92, 0.030, 0.006, hold: 1), ear(1.02, 0.046, 0.010, hold: 1), ear(0.90, 0.055, 0.010, hold: 1), ear(0.66, 0.044, 0.004, hold: 1), ear(0.42, 0.016, 0.0, hold: 1)] { c.wall(ring, next) { _ in .skin }; ring = next }
            c.quad(ring[0], ring[1], ring[2], ring[5], .skin); c.quad(ring[5], ring[2], ring[3], ring[4], .skin)

            // Arm: twelve points, four wide and two high, so that they end in four fingers. Low in the back first.
            func at(_ k: Int) -> Int { L ? k : 16 - k }
            var last = [under[at(6)], under[at(5)], under[at(4)], under[at(3)], under[at(2)], through[at(2)], over[at(2)], over[at(3)], over[at(4)], over[at(5)], over[at(6)], through[at(6)]]
            let angles = (0..<12).map { (210 + 30 * Double($0)) * .pi / 180 } // 0 is the front, 90 is up
            let limb = { (q: V) in form.arm(q) }
            func cuff(_ x: Double, lean: Double = 0, _ f: (V) -> Double, _ pull: [(String, Double)]) -> [Int] {
                angles.map { a in
                    let d = V(lean * sin(a), sin(a), cos(a)), g = hit(f, [x, s.sy, 0], simd_normalize(d), h * 0.2)
                    return c.add([sign * g.x, g.y, g.z], pull)
                }
            }
            // Full hands come with a bone that carries half of the hand's roll into the forearm.
            let up = "Upper Arm." + e, fo = "Forearm." + e, tw = form.hand == nil ? fo : SkeletonResource.twistName + "." + e, ha = "Hand." + e, a = s.arm
            let start = max(s.sx, s.half)
            let arms: [([Int], Part)] = [
                (cuff(start + a * 0.045, lean: -0.30, limb, [("Chest", 0.16), (up, 0.84)]), .top), (cuff(start + a * 0.125, lean: -0.1, limb, [(up, 1)]), .top), (cuff(s.sx + a * 0.27, limb, [(up, 1)]), .top),
                (cuff(s.sx + a * 0.345, limb, [(up, 1)]), .top), (cuff(s.sx + a * 0.362, limb, [(up, 1)]), .top),
                (cuff(s.ex - r * 1.45, limb, [(up, 0.98), (fo, 0.02)]), .skin), (cuff(s.ex - r * 0.72, limb, [(up, 0.80), (fo, 0.20)]), .skin), (cuff(s.ex, limb, [(up, 0.5), (fo, 0.5)]), .skin),
                (cuff(s.ex + r * 0.72, limb, [(up, 0.20), (fo, 0.80)]), .skin), (cuff(s.ex + r * 1.5, limb, [(up, 0.02), (fo, 0.98)]), .skin),
                (cuff(s.ex + a * 0.22, limb, [(fo, 1)]), .skin), (cuff(s.wx - a * 0.12, limb, tw == fo ? [(fo, 1)] : [(fo, 0.15), (tw, 0.85)]), .skin), (cuff(s.wx - s.palm * 0.55, limb, [(tw, 0.88), (ha, 0.12)]), .skin)]
            for (row, part) in arms { c.wall(last, row) { _ in part }; last = row }
            func full(_ hand: HandModel, _ arm: [Int]) {
                let names = [tw, ha] + ["Thumb", "Thumb Tip", "Thumb 3"].map { $0 + "." + e } + HandModel.Finger.allCases.dropFirst().flatMap { f in (1...3).map { "\(f.bone) \($0).\(e)" } }
                let wrist = arm.map { abs(c.p[$0].z) }.max()! / s.palm * 0.90
                hand.build(arm, wrist: wrist / hand.look.size, add: { p, shares in c.add([sign * (s.wx + s.palm * p.x), s.sy + s.palm * p.y, s.palm * p.z], shares.map { (names[$0.bone + 1], $0.share) }, hold: 1) },
                           quad: { c.quad($0, $1, $2, $3, .skin) })
            }
            func simple() {
                // Hand: flat rings, four quads wide.
                let P = s.palm
                func flat(_ x: Double, _ wide: Double, _ thick: Double, bend: Double = 0, _ pull: [(String, Double)]) -> [Int] {
                    let zs = [-1.0, -0.52, 0, 0.52, 1, 1.12, 1, 0.52, 0, -0.52, -1, -1.12], ys = [-0.8, -1, -1, -1, -0.8, 0, 0.8, 1, 1, 1, 0.8, 0]
                    return zs.indices.map { i in c.add([sign * (s.wx + P * (x - bend * zs[i] * zs[i])), s.sy + P * thick * ys[i], P * wide * zs[i]], pull) }
                }
                let wrist = flat(0.05, 0.60, 0.44, [(fo, 0.42), (ha, 0.58)]), heel = flat(0.42, 0.78, 0.42, [(fo, 0.06), (ha, 0.94)])
                let mid = flat(1.02, 0.94, 0.40, [(ha, 1)]), end = flat(1.62, 0.96, 0.34, bend: 0.08, [(ha, 0.72), ("Fingers." + e, 0.28)])
                let palms: [([Int], Set<Int>)] = [(wrist, []), (heel, []), (mid, [4, 5]), (end, [])]
                for (row, skip) in palms { c.wall(last, row, skip: skip) { _ in .skin }; last = row }
                // Thumb: six points that continue the opening at the front of the palm.
                func tube(_ from: V, _ to: V, _ radius: Double, _ up: V, _ start: Double, _ n: Int, _ step: Double, _ pull: [(String, Double)]) -> [Int] {
                    let axis = simd_normalize(to - from), y = simd_normalize(up - axis * simd_dot(up, axis)), z = simd_cross(axis, y)
                    return (0..<n).map { i in let t = (start + step * Double(i)) * .pi / 180, q = from + (y * sin(t) + z * cos(t)) * radius; return c.add([sign * q.x, q.y, q.z], pull) }
                }
                let th = form.thumb, t1 = "Thumb." + e, t2 = "Thumb Tip." + e
                // Opening: heel low, heel middle, heel high, then the palm ring high, middle, low.
                var hole = [heel[4], heel[5], heel[6], mid[6], mid[5], mid[4]]
                // z of the tube looks back along the hand, so 0 degrees faces the heel or the fingers. Start low at the heel.
                func thumbRing(_ p: V, _ dir: V, _ radius: Double, _ pull: [(String, Double)]) -> [Int] {
                    let axis = simd_normalize(dir), y = simd_normalize(V(0, 1, 0) - axis * axis.y), out = simd_cross(axis, y) // toward the heel or the tip
                    let back = out.x < 0 ? out : -out
                    return [(-0.87, 0.5), (0, 1), (0.87, 0.5), (0.87, -0.5), (0, -1), (-0.87, -0.5)].map { v, b in let q = p + (y * v + back * b) * radius; return c.add([sign * q.x, q.y, q.z], pull) }
                }
                let d1 = th.1 - th.0, d2 = th.2 - th.1
                let thumbs: [[Int]] = [thumbRing(th.0 + d1 * 0.42 + V(-P * 0.02, 0, P * 0.17), d1 + V(0, 0, P * 0.9), th.3 * 1.12, [(ha, 0.55), (t1, 0.45)]), thumbRing(th.0 + d1 * 0.80, d1 + V(0, 0, P * 0.12), th.3, [(t1, 0.92), (t2, 0.08)]), thumbRing(th.1, d1 + d2, th.3 * 1.02, [(t1, 0.5), (t2, 0.5)]),
                                       thumbRing(th.1 + d2 * 0.25, d2, th.3, [(t1, 0.08), (t2, 0.92)]), thumbRing(th.1 + d2 * 0.72, d2, th.3 * 0.92, [(t2, 1)]), thumbRing(th.1 + d2 * 1.12, d2, th.3 * 0.55, [(t2, 1)])]
                for ring in thumbs { c.wall(hole, ring) { _ in .skin }; hole = ring }
                c.cap(hole, 2, 1, .skin) { _, _ in 0 }
                // Fingers: the end of the palm is a grid of four by two, and each finger continues two quads of it.
                let web = (0..<3).map { i -> Int in let z = [-0.52, 0, 0.52][i]; return c.add([sign * (s.wx + P * 1.66), s.sy, P * 0.96 * z], [(ha, 0.72), ("Fingers." + e, 0.28)]) }
                let low = [end[0], end[1], end[2], end[3], end[4]], high = [end[10], end[9], end[8], end[7], end[6]], center = [end[11], web[0], web[1], web[2], end[5]]
                for i in 0..<4 {
                    // i counts from the back, where the little finger is.
                    let f = form.fingerAxis[3 - i], A = "Fingers." + e, B = "Fingertips." + e
                    var last = [low[i], low[i + 1], center[i + 1], high[i + 1], high[i], center[i]]
                    func ringAt(_ q: V, _ radius: Double, _ pull: [(String, Double)]) -> [Int] {
                        [(-0.87, -0.5), (-0.87, 0.5), (0, 1), (0.87, 0.5), (0.87, -0.5), (0, -1)].map { y, z in c.add([sign * q.x, q.y + y * radius, q.z + z * radius], pull) }
                    }
                    let g1 = f.1 - f.0, g2 = f.2 - f.1
                    let rings = [ringAt(f.0 + g1 * 0.30, f.3 * 1.05, [(ha, 0.18), (A, 0.82)]), ringAt(f.0 + g1 * 0.74, f.3, [(A, 0.94), (B, 0.06)]), ringAt(f.1, f.3 * 1.04, [(A, 0.5), (B, 0.5)]),
                                 ringAt(f.1 + g2 * 0.24, f.3, [(A, 0.06), (B, 0.94)]), ringAt(f.1 + g2 * 0.72, f.3 * 0.92, [(B, 1)]), ringAt(f.1 + g2 * 1.12, f.3 * 0.6, [(B, 1)])]
                    for ring in rings { c.wall(last, ring) { _ in .skin }; last = ring }
                    c.cap([last[1], last[2], last[3], last[4], last[5], last[0]], 2, 1, .skin) { _, _ in 0 }
                }
            }
            if let hand = form.hand { full(hand, last) } else { simple() }

            // Leg: half of the trunk's ring and three points between the legs.
            let bridge = L ? (0..<3).map { i -> Int in
                let z = [-0.026, 0.0, 0.026][i] * h
                return c.add([0, crotch - h * 0.012 + abs(z) * 0.25, z], [("Hips", 0.6), ("Thigh.L", 0.2), ("Thigh.R", 0.2)])
            } : gusset
            gusset = bridge
            last = (0...8).map { r0[L ? $0 : (16 - $0) % 16] } + bridge
            let thigh = "Thigh." + e, shin = "Shin." + e, foot = "Foot." + e, toes = "Toes." + e, R = s.legR
            func band(_ y: Double, x: Double, z: Double = 0, tilt: Double = 0, _ f: (V) -> Double, _ pull: [(String, Double)]) -> [Int] {
                (0..<12).map { k in
                    let t = (120 - 30 * Double(k)) * .pi / 180, g = hit(f, [x, y, z], simd_normalize([cos(t), tilt * cos(t), sin(t)]), h * 0.12)
                    return c.add([sign * g.x, g.y, g.z], pull)
                }
            }
            let shank = { (q: V) in form.leg(q) }, topX = max(s.kx, R * 0.98)
            let bands: [([Int], Part)] = [
                (band(crotch - h * 0.030, x: topX, tilt: 0.35, shank, [("Hips", 0.12), (thigh, 0.88)]), .bottom), (band(crotch - h * 0.066, x: topX, tilt: 0.1, shank, [(thigh, 1)]), .bottom),
                (band(mixd(crotch, s.ky, 0.62), x: mixd(topX, s.kx, 0.6), shank, [(thigh, 1)]), .bottom),
                (band(s.ky + R * 1.05, x: s.kx, z: h * 0.003, shank, [(thigh, 0.97), (shin, 0.03)]), .bottom), (band(s.ky + R * 0.52, x: s.kx, z: h * 0.004, shank, [(thigh, 0.78), (shin, 0.22)]), .bottom),
                (band(s.ky, x: s.kx, z: h * 0.004, shank, [(thigh, 0.5), (shin, 0.5)]), .bottom), (band(s.ky - R * 0.52, x: s.kx, z: h * 0.003, shank, [(thigh, 0.22), (shin, 0.78)]), .bottom),
                (band(s.ky - R * 1.1, x: s.kx, shank, [(thigh, 0.03), (shin, 0.97)]), .bottom),
                (band(s.ky - h * 0.082, x: s.kx, z: -R * 0.1, shank, [(shin, 1)]), .bottom), (band(s.ky - h * 0.088, x: s.kx, z: -R * 0.1, shank, [(shin, 1)]), .shoes), (band(mixd(s.ky, s.ay, 0.66), x: mixd(s.kx, s.ax, 0.6), z: -h * 0.004, shank, [(shin, 1)]), .shoes),
                (band(s.ay + h * 0.030, x: s.ax, z: -h * 0.004, shank, [(shin, 0.92), (foot, 0.08)]), .shoes)]
            for (row, part) in bands { c.wall(last, row) { _ in part }; last = row }
            // Foot: the front of the ankle opens into four by two quads that run to the toes.
            let boot = { (q: V) in smin(form.foot(q), form.leg(q), h * 0.012) }
            let ankle = (0..<12).map { k -> Int in
                let t = (120 - 30 * Double(k)) * .pi / 180, front = max(0, sin(t)), g = hit(boot, [s.ax, s.ay + h * (0.006 + 0.006 * front), -h * 0.004], [cos(t), 0, sin(t)], h * 0.05)
                return c.add([sign * g.x, g.y, g.z], [(shin, 0.4), (foot, 0.6)])
            }
            c.wall(last, ankle) { _ in .shoes }
            // Around the ring the front runs from k = 11 (inner corner) over 0, 1, 2 to 3 (outer corner).
            let fz = h * 0.022, wide = h * 0.031 * s.bulk
            func heelRing(_ y: Double, _ grow: Double) -> [Int] {
                (0..<12).map { k in
                    let t = (120 - 30 * Double(k)) * .pi / 180
                    let front = [11, 0, 1, 2, 3].contains(k)
                    let across: [Int: Double] = [11: -1.0, 0: -0.5, 1: 0, 2: 0.5, 3: 1]
                    let q: V = front ? V(s.ax + wide * grow * across[k]!, y, fz) : V(s.ax + wide * grow * cos(t) * 1.02, y, -h * 0.008 + h * 0.036 * grow * sin(t))
                    return c.add([sign * q.x, q.y, q.z], [(foot, 1)])
                }
            }
            let side2 = heelRing(h * 0.026, 0.98), sole = heelRing(0, 1.05)
            let open: Set = [11, 0, 1, 2]
            c.wall(ankle, side2, skip: open) { _ in .shoes }; c.wall(side2, sole, skip: open) { _ in .shoes }
            // Front opening as a ring: along the sole from the inner to the outer corner, up, back along the top, and down.
            var mouth2 = [sole[11], sole[0], sole[1], sole[2], sole[3], side2[3], ankle[3], ankle[2], ankle[1], ankle[0], ankle[11], side2[11]]
            c.cap([sole[11], sole[0], sole[1], sole[2], sole[3], sole[4], sole[5], sole[6], sole[7], sole[8], sole[9], sole[10]], 4, 2, .shoes) { i, _ in c.add([sign * (s.ax + wide * 0.5 * Double(i - 2)), 0, -h * 0.010], [(foot, 1)]) }
            let steps: [(Double, Double, Double, [(String, Double)])] = [(0.036, 1.02, 0.043, [(foot, 1.0)]), (0.050, 1.10, 0.036, [(foot, 0.80), (toes, 0.20)]), (0.060, 1.14, 0.034, [(foot, 0.5), (toes, 0.5)]), (0.071, 1.12, 0.032, [(foot, 0.18), (toes, 0.82)]), (0.092, 0.98, 0.027, [(toes, 1.0)]), (0.107, 0.62, 0.018, [(toes, 1.0)])]
            for (z, w0, y1, pull) in steps {
                let xs = [-1.0, -0.5, 0, 0.5, 1, 1.05, 0.9, 0.45, 0, -0.45, -0.9, -1.05], ys = [0.0, 0, 0, 0, 0, 0.4, 0.82, 0.97, 1, 0.97, 0.82, 0.4]
                let ring = xs.indices.map { i in c.add([sign * (s.ax + h * 0.003 + wide * w0 * xs[i]), h * y1 * ys[i], h * z - (abs(xs[i]) > 0.8 && z > 0.08 ? h * 0.005 : 0)], pull) }
                c.wall(mouth2, ring) { _ in .shoes }
                mouth2 = ring
            }
            c.cap(mouth2, 4, 2, .shoes) { i, _ in c.add([sign * (s.ax + wide * 0.3 * Double(i - 2)), h * 0.008, h * 0.110], [(toes, 1)]) }
        }
        c.tidy()
        return c
    }
}
