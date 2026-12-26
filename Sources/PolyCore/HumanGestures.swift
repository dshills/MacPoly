import Foundation
import simd

// Everyday gestures with empty hands. Each begins with a small move the other way, reaches a little too far and settles, and the feet stay where they stand.

private typealias V = SIMD3<Double>

private extension Moment {
    /// Places one arm: where the wrist is, where the elbow points, and how the hand is turned.
    mutating func arm(_ i: Int, _ wrist: V, elbow: V, fingers: V, palm: V) {
        hands[i] = wrist
        bends[i] = simd_normalize(elbow)
        self.fingers[i] = simd_normalize(fingers)
        palms[i] = simd_normalize(palm)
    }
}

extension HumanBones {
    /// Longer bodies move more slowly, and so do heavy ones.
    private func beat(_ style: HumanMove.Style, _ speed: Double, _ mover: Mover) -> Double {
        (mover.size.leg / 0.9).squareRoot().squareRoot() * (style == .heavy ? 1.25 : style == .bouncy ? 0.94 : 1) / speed
    }

    private func written(_ move: HumanMove, _ frames: Int, _ mover: Mover, _ fps: Int, isLoop: Bool = false, seat: (height: Double, behind: Double)? = nil, _ moment: (Double) -> Moment) -> HumanMotion {
        let poses = (isLoop ? 0..<frames : 0..<(frames + 1)).map { frame -> (frame: Int, change: PoseChange) in
            var m = moment(Double(frame) / Double(fps))
            m.hips.y -= max(0, mover.lack(m))
            return (frame, mover.change(m))
        }
        return HumanMotion(move: move, fps: fps, frames: frames, speed: 0, hitFrame: nil, height: nil, poses: poses, seat: seat)
    }

    func gesture(_ move: HumanMove, _ style: HumanMove.Style, _ speed: Double, _ mover: Mover, _ fps: Int) -> HumanMotion {
        let unit = beat(style, speed, mover), big = style == .bouncy ? 1.3 : style == .heavy ? 0.9 : 1, start = ready(style, mover)
        var keys = [(Double, Moment)](), extra: (inout Moment, Double) -> Void = { _, _ in }, seat: (height: Double, behind: Double)?
        /// When both feet are off the floor, and how high the hop goes in leg lengths.
        var air: (from: Double, to: Double, height: Double)?
        switch move {
        case .wave:
            var dip = start, up = start, over = start, down = start
            // The weight goes to the other leg while the arm comes up, bent, with the palm to the person greeted.
            dip.hips += [0.012, -0.012, 0]; dip.chestTurn += [2, 3, 1]; dip.headTurn = [2, 0, 0]
            dip.hands[1] += [0.02, 0.01, -0.05]
            up.hips += [0.035, -0.004, 0]; up.hipTurn = [0, -2, 2]; up.chestTurn += [-2, -5, 8 * big]; up.headTurn = [-3, -9, 8 * big]
            up.arm(1, [0.42, 0.40, 0.30], elbow: [0.75, -0.75, 0.05], fingers: [0.05, 1, 0.02], palm: [-0.05, 0, 1])
            up.opens[1] = 0.85
            over = up; over.hands[1] += [0.02, 0.05, 0.02]; over.chestTurn.z += 1.5
            down.hips += [0.008, -0.010, 0]; down.hands[1] += [0, 0.015, -0.03]; down.chestTurn.x += 1
            var rise = up, fall = up
            rise.arm(1, [0.36, -0.26, 0.56], elbow: [0.6, -0.75, -0.3], fingers: [0.02, 0.62, 0.78], palm: [-0.65, 0.35, 0.3]); rise.opens[1] = 0.35
            rise.chestTurn = (dip.chestTurn + up.chestTurn) / 2; rise.headTurn = up.headTurn / 2; rise.hips = (dip.hips + up.hips) / 2; rise.hipTurn = up.hipTurn / 2
            fall = rise; fall.hands[1] = [0.32, -0.40, 0.50]; fall.fingers[1] *= 0.8; fall.palms[1] *= 0.8
            keys = [(0, start), (0.16, dip), (0.38, rise), (0.62, over), (0.74, up), (1.86, up), (2.12, fall), (2.42, down), (2.70, start)]
            extra = { m, t in
                // The forearm swings about the elbow, and the hand follows a little late.
                let on = ease((t - 0.52) / 0.24) * (1 - ease((t - 1.74) / 0.24)), w = 2 * Double.pi * (t - 0.62) / 0.42
                m.hands[1] += V(0.13 * sin(w), -0.035 * (1 - cos(2 * w)) / 2, 0) * on * big
                m.fingers[1] += V(0.38 * sin(w - 0.7), 0, 0) * on * big
                m.chestTurn.z += 1.5 * sin(w - 0.4) * on
                m.headTurn.z += 1.2 * sin(w / 2) * on
            }
        case .nod:
            // Up a little, down, and once more with less.
            keys = [(0.0, 0.0), (0.16, -8.0), (0.42, 31), (0.70, -4), (0.96, 21), (1.20, -1), (1.38, 4), (1.65, 0)].map { t, a in
                var m = start; m.headTurn.x = a * big; m.chestTurn.x += a * 0.22; m.hips.y -= max(a, 0) * 0.0004
                return (t, m)
            }
        case .shakeHead:
            keys = [(0.0, 0.0), (0.18, 8.0), (0.48, -38), (0.84, 36), (1.18, -27), (1.48, 15), (1.72, -4), (2.0, 0)].map { t, a in
                var m = start; m.headTurn = [t == 0 || t == 2 ? 0 : 4, a * big, -a * 0.08]; m.chestTurn.y += a * 0.17
                return (t, m)
            }
        case .point:
            var wind = start, out = start, far = start, back = start
            wind.hips += [-0.015, -0.015, -0.02]; wind.chestTurn += [-1, -13 * big, 0]; wind.headTurn = [0, -2, 0]
            wind.arm(1, [0.14, -0.42, 0.34], elbow: [0.6, -0.6, -0.5], fingers: [-0.1, 0.35, 0.9], palm: [-0.95, -0.15, 0.1])
            wind.grips[1] = 0.4; wind.points[1] = 0.5
            out.hips += [0.02, -0.008, 0.035]; out.hipTurn.y = 4; out.chestTurn += [3, 11, 0]; out.headTurn = [1, -3, 0]
            out.arm(1, [0.05, 0.05, 0.95], elbow: [0.7, -0.7, 0], fingers: [0.02, 0.03, 1], palm: [-0.45, -0.9, 0])
            out.points[1] = 1
            far = out; far.hands[1] = [0.05, 0.08, 0.975]; far.chestTurn += [2, 4 * big, 0]; far.hips.z += 0.012
            back.hands[1] += [0.01, 0.01, -0.03]; back.chestTurn += [1, -2, 0]
            var drop = wind
            drop.arm(1, [0.18, -0.58, 0.50], elbow: [0.6, -0.6, -0.5], fingers: [-0.05, -0.25, 0.95], palm: [-0.9, -0.4, 0])
            drop.points[1] = 0.3; drop.grips[1] = 0.1; drop.chestTurn = start.chestTurn + [2, 2, 0]; drop.headTurn = .zero; drop.hips = start.hips + [0.01, -0.006, 0.012]
            keys = [(0, start), (0.32, wind), (0.58, far), (0.76, out), (1.66, out), (2.00, drop), (2.34, back), (2.60, start)]
            extra = { m, t in
                // Nobody holds an arm out without it moving at all.
                let on = ease((t - 0.7) / 0.3) * (1 - ease((t - 1.5) / 0.2))
                m.hands[1] += V(0.004 * sin(5 * t), 0.008 * sin(3.6 * t), 0) * on
                m.chestTurn.x += 0.6 * sin(3.6 * t) * on
            }
        case .cheer:
            var low = start, high = start, bent = start, soft = start
            low.hips += [0, -0.09 * big, -0.03]; low.hipTurn.x = 8; low.chestTurn.x = 15; low.headTurn.x = 5
            high.chestTurn.x = -7; high.headTurn.x = -11; high.hips += [0, 0.05, 0.02]
            bent.hips += [0, -0.05 * big, 0]; bent.chestTurn.x = 1; bent.headTurn.x = -5
            for i in 0..<2 {
                low.arm(i, clear([0.20, -0.50, 0.36], mover.size), elbow: [0.6, -0.3, -0.8], fingers: [-0.2, 0.5, 0.85], palm: [-1, 0, 0])
                high.arm(i, [0.34, 0.88, 0.10], elbow: [1, 0, 0.25], fingers: [0.1, 1, 0], palm: [-0.45, 0, 0.9])
                bent.arm(i, [0.46, 0.42, 0.24], elbow: [0.9, -0.5, 0.1], fingers: [0, 1, 0.05], palm: [-0.45, 0, 0.9])
                for k in [\Moment.grips] { low[keyPath: k][i] = 0.8; high[keyPath: k][i] = 1; bent[keyPath: k][i] = 1 }
                high.feet[i].pitch = 24
                soft.hands[i] += [0.02, 0.02, -0.02]
            }
            soft.hips.y -= 0.03; soft.chestTurn.x += 3
            var front = low, drop = soft
            front.hips = start.hips + [0, -0.02, 0]; front.hipTurn.x = 3; front.chestTurn.x = 5; front.headTurn.x = -2
            drop.hips = start.hips + [0, -0.015, 0]; drop.chestTurn.x = 3; drop.headTurn.x = -2
            for i in 0..<2 {
                front.arm(i, [0.36, 0.06, 0.62], elbow: [0.8, -0.6, -0.1], fingers: [0, 0.85, 0.5], palm: [-0.8, 0.1, 0.5]); front.grips[i] = 1
                drop.arm(i, [0.44, -0.22, 0.56], elbow: [0.8, -0.6, -0.2], fingers: [0, 0.35, 0.9], palm: [-0.9, 0, 0.2]); drop.grips[i] = 0.6
            }
            var again = high; again.hands = again.hands.map { $0 + [0.02, 0.03, 0.02] }
            guard style != .heavy else {
                keys = [(0, start), (0.28, low), (0.42, front), (0.60, high), (0.72, high), (0.92, bent), (1.12, again), (1.24, again), (1.44, bent), (1.64, high), (1.86, high), (2.12, drop), (2.44, soft), (2.72, start)]
                break
            }
            // The second fist takes the whole body off the floor, for as long as gravity says.
            let hop = style == .bouncy ? 0.24 : 0.13, flight = 2 * (2 * hop * mover.size.leg / 9.81).squareRoot() / unit, leave = 1.14, land = leave + flight
            var gather = bent, off = again, touch = bent, sunk = bent
            gather.hips.y -= 0.09; gather.hips.z -= 0.03; gather.hipTurn.x = 8; gather.chestTurn.x = 13; gather.headTurn.x = -4
            sunk.hips.y -= 0.07; sunk.hips.z -= 0.02; sunk.hipTurn.x = 6; sunk.chestTurn.x = 9; sunk.headTurn.x = -2
            touch.hips.y = high.hips.y; touch.chestTurn.x = -1
            for i in 0..<2 {
                off.feet[i].pitch = 44; touch.feet[i].pitch = 20
                off.feet[i].ankle = mover.rolled(44, isLeft: i == 0); touch.feet[i].ankle = mover.rolled(20, isLeft: i == 0)
                touch.hands[i] = (bent.hands[i] + high.hands[i]) / 2
            }
            off.hips.y += 0.08
            off.hips.y -= max(0, mover.lack(off)); touch.hips.y -= max(0, mover.lack(touch)) + 0.01
            var top = off
            top.hands = again.hands; top.feet[0].pitch = 38; top.feet[1].pitch = 46
            air = (leave, land, hop)
            keys = [(0, start), (0.28, low), (0.42, front), (0.60, high), (0.70, high), (0.94, gather), (leave, off), (leave + flight * 0.5, top), (land, touch), (land + 0.15, sunk), (land + 0.36, high), (land + 0.60, high),
                    (land + 0.86, drop), (land + 1.18, soft), (land + 1.46, start)]
        case .sitDown:
            let thigh = simd_distance(mover.rest(left.thigh), mover.rest(left.shin)) / mover.size.leg
            var look = start, bow = start, touch = start, sat = start, end = start
            // The knees end over the shoes, a little in front of the ankles.
            let down = -(1 - thigh * 0.02) + (1 - thigh), back = -thigh * 0.93
            look.hips += [0, -0.02, 0.01]; look.chestTurn += [4, -5, 0]; look.headTurn = [12, -14, 0]
            bow.hips = [0, down * 0.45, back * 0.62]; bow.hipTurn.x = 26; bow.chestTurn.x = 40; bow.headTurn.x = 14
            touch.hips = [0, down, back]; touch.hipTurn.x = 12; touch.chestTurn.x = 27; touch.headTurn.x = 8
            sat.hips = [0, down, back]; sat.hipTurn.x = -5; sat.chestTurn.x = -3; sat.headTurn.x = 1
            end.hips = [0, down, back]; end.hipTurn.x = -4; end.chestTurn.x = 2; end.headTurn.x = 1
            // Hands lie on the thighs, wherever this body has them.
            func resting(_ m: inout Moment, _ share: Double, lift: Double) {
                let at = mover.pose(m).places
                for i in 0..<2 {
                    let s = side(isLeft: i == 0), out = i == 0 ? 1.0 : -1
                    guard let hip = at[s.thigh], let knee = at[s.shin], let shoulder = at[s.upperArm] else { continue }
                    let along = simd_normalize(knee - hip), over = (up - along * simd_dot(up, along)).normalized() ?? up
                    let way = hip + (knee - hip) * share + over * (mover.size.thighFront + mover.size.hand * 0.13 + lift * mover.size.arm) - shoulder
                    m.arm(i, V(simd_dot(way, side) * out, simd_dot(way, up), simd_dot(way, forward)) / mover.size.arm, elbow: [0.7, -0.35, -0.7], fingers: [-0.22, -0.12, 1], palm: [-0.1, -1, 0])
                }
            }
            resting(&bow, 0.62, lift: 0.10); resting(&touch, 0.62, lift: 0.02); resting(&sat, 0.56, lift: 0); resting(&end, 0.58, lift: 0)
            let hip = mover.rest(left.thigh).y - mover.size.floor
            seat = (hip + down * mover.size.leg - mover.size.thighBack, -back * mover.size.leg - thigh * mover.size.leg * 0.25)
            keys = [(0, start), (0.26, look), (0.78, bow), (1.18, touch), (1.62, sat), (2.0, end)]
        default: break
        }
        let last = keys[keys.count - 1].0, frames = max(8, Int((last * unit * Double(fps)).rounded(.up))), row = keys.map { (time: $0.0, moment: $0.1) }
        return written(move, frames, mover, fps, seat: seat) { time in
            let t = min(last, time / unit)
            var m = through(row, at: t)
            extra(&m, t)
            // Heels that lift roll over the balls of the feet, which stay put.
            for i in 0..<2 where m.feet[i].pitch != 0 { m.feet[i].ankle = mover.rolled(m.feet[i].pitch, isLeft: i == 0) }
            if let air, t > air.from, t < air.to {
                // Free fall for the hips, and the feet go along.
                let k = (t - air.from) / (air.to - air.from), rise = 4 * air.height * k * (1 - k), from = through(row, at: air.from).hips.y, to = through(row, at: air.to).hips.y
                m.hips.y = from + (to - from) * k + rise
                for i in 0..<2 { m.feet[i].ankle.y += rise }
                let lack = max(0, mover.lack(m))
                for i in 0..<2 { m.feet[i].ankle.y += lack }
            }
            return m
        }
    }

    /// Hands that go along with what is said. It starts again without a seam.
    func talk(_ style: HumanMove.Style, _ speed: Double, _ mover: Mover, _ fps: Int) -> HumanMotion {
        let unit = beat(style, speed, mover), big = style == .bouncy ? 1.25 : style == .heavy ? 0.9 : 1, size = mover.size
        var home = ready(style, mover)
        for i in 0..<2 { home.arm(i, clear([0.10, -0.62, 0.40], size), elbow: [0.55, -0.6, -0.6], fingers: [-0.45, 0.10, 0.9], palm: [-0.85, 0.1, -0.3]); home.opens[i] = 0.1 }
        /// Both hands offer something.
        var offer = home
        offer.hips += [0, -0.008, 0.015]; offer.chestTurn += [4, 0, 0]; offer.headTurn = [3, 0, -3]
        for i in 0..<2 { offer.arm(i, [0.24 * big, -0.50, 0.52], elbow: [0.5, -0.8, -0.4], fingers: [0.35, 0.15, 0.9], palm: [-0.35, 0.95, 0]); offer.opens[i] = 0.55 }
        /// The right hand explains, off to its side.
        var right = home
        right.hips += [-0.030, -0.004, 0]; right.hipTurn.z = 2; right.chestTurn += [1, -9 * big, -2]; right.headTurn = [-1, 6, 3]
        right.arm(1, [0.36 * big, -0.34, 0.50], elbow: [0.6, -0.75, -0.2], fingers: [0.45, 0.45, 0.75], palm: [-0.5, 0.75, 0.2]); right.opens[1] = 0.65
        /// The left hand answers, lower.
        var left = home
        left.hips += [0.032, -0.004, 0]; left.hipTurn.z = -2; left.chestTurn += [2, 9 * big, 2]; left.headTurn = [2, -7, -3]
        left.arm(0, [0.34 * big, -0.40, 0.50], elbow: [0.6, -0.75, -0.2], fingers: [0.45, 0.35, 0.8], palm: [-0.5, 0.8, 0.1]); left.opens[0] = 0.6
        /// Hands closer together, for the point that matters.
        var close = home
        close.hips += [0.01, -0.012, 0.02]; close.chestTurn += [5, 2, 0]; close.headTurn = [6, 0, 0]
        for i in 0..<2 { close.arm(i, [0.0, -0.44, 0.52], elbow: [0.7, -0.6, -0.3], fingers: [-0.2, 0.35, 0.9], palm: [-0.95, 0, -0.1]); close.opens[i] = 0.25 }
        func beatOf(_ m: Moment, _ down: Double) -> Moment { var m = m; m.hands = m.hands.map { $0 + [0, down * big, -down * 0.3] }; m.headTurn.x -= down * 45; return m }
        let keys = [(0, home), (0.18, beatOf(home, -0.02)), (0.55, right), (0.85, beatOf(right, -0.07)), (1.10, beatOf(right, 0.02)), (1.40, beatOf(right, -0.04)),
                    (1.90, beatOf(left, 0.03)), (2.20, beatOf(left, -0.06)), (2.65, left), (3.05, beatOf(close, 0.05)), (3.30, beatOf(close, -0.06)), (3.55, beatOf(close, 0.03)), (3.80, beatOf(close, -0.05)),
                    (4.25, beatOf(offer, 0.04)), (4.50, offer), (5.0, beatOf(offer, -0.015)), (5.6, home)].map { (time: $0.0, moment: $0.1) }
        let frames = max(24, Int((5.6 * unit * Double(fps)).rounded()))
        return written(.talk, frames, mover, fps, isLoop: true) { time in through(keys, at: time * Double(fps) / Double(frames) * 5.6) }
    }

    /// Step, touch, step, touch, on eight beats. The arms swing in the first four and go up in the last four.
    func dance(_ style: HumanMove.Style, _ speed: Double, _ mover: Mover, _ fps: Int) -> HumanMotion {
        let big = style == .bouncy ? 1.3 : style == .heavy ? 0.85 : 1, size = mover.size, frames = max(24, 8 * Int((0.52 * beat(style, speed, mover) * Double(fps)).rounded())), base = ready(style, mover)
        // Raised hands stay clear of the head, however large it is.
        let beside = (size.headSide + size.hand * 0.45 - size.shoulderSide) / size.arm + 0.06
        let wide = 0.15 * (style == .heavy ? 0.85 : 1)
        /// Where a foot is after `t` beats of a bar of four, to the left, and how far it is on its way.
        func foot(_ t: Double, _ isLeft: Bool) -> (x: Double, air: Double, touch: Double) {
            func going(_ from: Double) -> Double { min(max((t - from - 0.12) / 0.74, 0), 1) }
            let out = isLeft ? going(0) : going(1), back = isLeft ? going(3) : going(2)
            // The foot that closes only touches, with its heel up.
            let touch = isLeft ? ease((t - 3.5) / 0.4) + 1 - ease((t - 0.05) / 0.3) : ease((t - 1.5) / 0.4) * (1 - ease((t - 2.05) / 0.3))
            return (wide * (2 * ease(out) - 1 - 2 * ease(back)), sin(.pi * out) + sin(.pi * back), touch)
        }
        return written(.dance, frames, mover, fps, isLoop: true) { time in
            let t = time * Double(fps) / Double(frames) * 8, bar = t.truncatingRemainder(dividingBy: 4), w = Double.pi * t / 2, pulse = (1 + cos(2 * .pi * t)) / 2
            let up = ease((t - 3.2) / 1.1) * (1 - ease((t - 6.9) / 1.1))
            var m = base
            m.hips = [-wide * 0.92 * cos(w), base.hips.y - 0.02 - 0.045 * big * pulse, 0]
            // The hips lead, the chest and the head follow and lean the other way.
            m.hipTurn = [3, 7 * big * sin(w), 4 * big * cos(w - 0.25)]
            m.chestTurn = [5 + 3 * big * cos(2 * .pi * t - 0.5), -11 * big * sin(w - 0.2), -4 * big * cos(w - 0.55)]
            m.headTurn = [2 + 5 * big * cos(2 * .pi * t - 0.9), 5 * sin(w - 0.5), 4 * big * cos(w - 0.8)]
            for i in 0..<2 {
                let isLeft = i == 0, f = foot(bar, isLeft), out = isLeft ? 1.0 : -1
                m.feet[i].pitch = 26 * min(f.touch, 1) + 14 * f.air * (1 - min(f.touch, 1))
                m.feet[i].ankle = V(f.x * out, 0.055 * big * f.air, 0) + mover.rolled(m.feet[i].pitch, isLeft: isLeft)
                // Bent arms swing across the body, one in front and one beside.
                let s = sin(w - 0.35 + (isLeft ? 0 : .pi)), k = up, sway = -cos(w - 0.5) * out
                let low = V(0.20 - 0.10 * s, -0.52 + 0.08 * cos(2 * .pi * t - 0.6), 0.36 + 0.24 * s), high = V(max(0.30, beside + 0.16) + 0.16 * sway, 0.62 + 0.10 * cos(2 * .pi * t - 0.6) * big, 0.24)
                m.arm(i, low + (high - low) * k + V(0.22, 0, 0.34) * 4 * k * (1 - k), elbow: V(0.65, -0.55, -0.55) * (1 - k) + V(0.95, -0.25, 0.1) * k,
                      fingers: V(-0.25, 0.30, 0.9) * (1 - k) + V(0.05 + 0.35 * sway, 1, 0.1) * k, palm: V(-1, -0.1, 0.1) * (1 - k) + V(-0.4, 0, 0.9) * k)
                m.grips[i] = 0.55 * (1 - k); m.opens[i] = 0.7 * k
            }
            return m
        }
    }
}
