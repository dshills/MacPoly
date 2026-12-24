import Foundation
import simd

// A bow in the left hand and a staff in both. They use the same handles as the other weapon moves.

extension HumanBones {
    // MARK: Bow

    /// Side on to the target, which is straight ahead. The right hand rests near the string.
    private func bowStance(_ style: HumanMove.Style, _ mover: Mover) -> Moment {
        var m = Moment()
        m.feet[0] = .init(ankle: [0.02, 0, 0.22], out: -20)
        m.feet[1] = .init(ankle: [0.03, 0, -0.22], out: 72)
        m.hips = [0, style == .heavy ? -0.09 : -0.055, 0]
        m.hipTurn = [2, -44, 0]
        m.chestTurn = [style == .heavy ? 9 : 5, -52, 0]
        m.headTurn = [4, -6, 0]
        m.hands = [[0.10, -0.66, 0.50], [0.10, -0.66, 0.42]]
        // The bow leans across the front of the body, and its string faces the figure.
        m.blades = [[-0.45, 0.80, 0.35], .zero]
        m.grips = [1, 0.25]
        m.hips.y -= max(0, mover.lack(m))
        return m
    }

    /// The right hand on the string: at 0 where the string rests, at 1 beside the chin. Between them the arrow stays on its line.
    private func drawn(_ m: Moment, _ amount: Double, blend: Double, _ mover: Mover) -> Moment {
        guard blend > 0 else { return m }
        let places = mover.pose(m).places, bow = places[left.hand] ?? .zero, skull = places[head] ?? .zero, shoulder = places[right.upperArm] ?? .zero, arm = mover.size.arm
        // The wrist ends below the jaw on the right, a little behind the string.
        let chin = skull + mover.world([-0.13, -0.04, 0.02]) * arm, flight = (bow - chin).normalized() ?? forward
        let string = bow - flight * arm * 0.30, goal = string + (chin - string) * amount, way = (goal - shoulder) / arm
        let place = SIMD3<Double>(-simd_dot(way, side), simd_dot(way, up), simd_dot(way, forward))
        var result = m
        result.hands[1] = m.hands[1] + (place - m.hands[1]) * blend
        return result
    }


    func bow(_ move: HumanMove, _ style: HumanMove.Style, _ speed: Double, _ mover: Mover, _ fps: Int) -> HumanMotion {
        let start = bowStance(style, mover), big = style == .bouncy ? 1.8 : style == .heavy ? 1.2 : 1
        if move == .bowReady {
            let frames = max(12, 2 * Int((2.4 / speed * Double(fps) / 2).rounded()))
            let poses = (0..<frames).map { frame -> (frame: Int, change: PoseChange) in
                let w = 2 * Double.pi * Double(frame) / Double(frames)
                var m = start
                m.hips += [0.008 * sin(w), -0.010 * big * (1 - cos(w)) / 2, 0.012 * sin(w)]
                m.chestTurn += [1.4 * big * sin(w - 0.6), 1.2 * sin(w - 0.3), 0]
                m.headTurn += [0.8 * sin(w - 0.9), 2.5 * sin(w), 0]
                for i in 0..<2 { m.hands[i].y += 0.016 * big * sin(w - 0.8) }
                m.hips.y -= max(0, mover.lack(m))
                return (frame, mover.change(m))
            }
            return HumanMotion(move: move, fps: fps, frames: frames, speed: 0, hitFrame: nil, height: nil, poses: poses)
        }

        let unit = (mover.size.leg / 0.9).squareRoot().squareRoot() * (style == .heavy ? 1.3 : 1) / speed
        var aim = start
        aim.hipTurn = [0, -58, 0]; aim.chestTurn = [-2, -78, 0]; aim.headTurn = [0, -4, 3]
        aim.hands[0] = [-0.04, 0.03, 0.96]; aim.blades = [[-0.10, 0.99, 0.05], [-0.1, 0.97, -0.1]]
        aim.grips = [1, 0.72]
        aim.hips.y -= max(0, mover.lack(aim))
        var full = aim
        full.hips += [0, 0, -0.02]; full.chestTurn = [-3 * big, -84, 0]; full.elbows = [0, 1]
        var loose = full
        // The string is gone. The hand springs back along the cheek, and the bow arm gives a little.
        loose.grips[1] = 0.10; loose.hands[0] += [0.02, 0.02, 0.01]; loose.chestTurn = [-4 * big, -88, 0]; loose.blades[0] = [-0.10, 0.93, 0.30]
        let times = [0, 0.42, 0.95, 1.30, 1.38, 1.75, 2.25].map { $0 * unit }
        let keys = zip(times, [start, aim, full, full, loose, loose, start]).map { (time: $0, moment: $1) }
        let end = times[6], frames = Int((end * Double(fps)).rounded(.up)), shot = Int((times[3] * Double(fps)).rounded())
        let poses = (0...frames).map { frame -> (frame: Int, change: PoseChange) in
            let t = min(end, Double(frame) / Double(fps))
            var m = through(keys, at: t)
            m.hips.y -= max(0, mover.lack(m))
            // To the string, back with it, a snap past the chin, and down again.
            let pull = ease((t - times[1]) / (times[2] - times[1])), snap = ease((t - times[3]) / (times[4] - times[3]))
            let hold = ease(t / times[1]) * (1 - ease((t - times[5]) / (times[6] - times[5])))
            m = drawn(m, pull + snap * 0.22, blend: hold, mover)
            return (frame, mover.change(m))
        }
        return HumanMotion(move: move, fps: fps, frames: frames, speed: 0, hitFrame: shot, height: nil, poses: poses)
    }

    // MARK: Staff

    private func staffStance(_ style: HumanMove.Style, _ mover: Mover) -> Moment {
        var m = Moment()
        m.feet[0] = .init(ankle: [0.05, 0, 0.24], out: 8)
        m.feet[1] = .init(ankle: [0.11, 0, -0.24], out: 44)
        m.hips = [0, style == .heavy ? -0.14 : -0.10, 0]
        m.hipTurn = [4, -26, 0]
        m.chestTurn = [style == .heavy ? 12 : 7, -20, 0]
        m.headTurn = [3, -4, 0]
        // One end up on the right and the other low on the left, hands a shoulder's width apart.
        m.hands = [[-0.1, -0.5, 0.5], [0.02, -0.22, 0.72]]
        m.blades[1] = [-0.58, 0.76, 0.24]
        m.grips = [1, 1]
        m.handle = 0.62
        m.hips.y -= max(0, mover.lack(m))
        return m
    }

    func staff(_ move: HumanMove, _ style: HumanMove.Style, _ speed: Double, _ mover: Mover, _ fps: Int) -> HumanMotion {
        let start = staffStance(style, mover), big = style == .bouncy ? 1.8 : style == .heavy ? 1.2 : 1
        if move == .staffReady {
            let frames = max(12, 2 * Int((1.9 / speed * Double(fps) / 2).rounded()))
            let poses = (0..<frames).map { frame -> (frame: Int, change: PoseChange) in
                let w = 2 * Double.pi * Double(frame) / Double(frames)
                var m = start
                m.hips += [0.012 * sin(w), -0.012 * big * (1 - cos(w)) / 2, 0.016 * sin(w)]
                m.chestTurn += [1.5 * big * sin(w - 0.6), 2 * sin(w - 0.3), 0]
                m.headTurn.x += 0.8 * sin(w - 0.9)
                m.hands[1].y += 0.020 * big * sin(w - 0.8)
                m.blades[1] += [0.05 * sin(w - 1.2), 0, 0.05 * big * sin(w - 1.0)]
                m.hips.y -= max(0, mover.lack(m))
                return (frame, mover.change(m))
            }
            return HumanMotion(move: move, fps: fps, frames: frames, speed: 0, hitFrame: nil, height: nil, poses: poses)
        }

        // The high end comes over from behind the right shoulder and down in front, while the low end passes the left hip.
        let unit = (mover.size.leg / 0.9).squareRoot().squareRoot() * (style == .heavy ? 1.3 : 1) / speed, reach = style == .natural ? 1.0 : 1.12
        var wind = start, high = start, hit = start, past = start, back = start
        wind.hips += [-0.03, 0.01, -0.10]; wind.hipTurn = [0, -40, 0]; wind.chestTurn = [-3, -58 * reach, -3]; wind.headTurn = [2, -8, 0]
        wind.hands[1] = [0.30, 0.16, 0.52]; wind.blades[1] = [-0.62, 0.62, -0.42]
        high = wind; high.hips.z += 0.05; high.chestTurn.y += 16; high.hands[1] = [0.14, 0.18, 0.72]; high.blades[1] = [-0.60, 0.78, 0.12]
        hit.hips += [0.02, -0.04, 0.09]; hit.hipTurn = [6, -4, 0]; hit.chestTurn = [12 * reach, 14 * reach, 2]; hit.headTurn = [3, 0, 0]
        hit.hands[1] = [-0.36, -0.12, 0.82]; hit.blades[1] = [-0.42, 0.40, 0.82]
        past = hit; past.hips += [0.01, -0.02, 0.02]; past.hipTurn.y = 8; past.chestTurn = [18 * reach, 24 * reach, 3]
        past.hands[1] = [-0.42, -0.34, 0.78]; past.blades[1] = [-0.42, 0.04, 0.91]
        back.hands[1] = (past.hands[1] + start.hands[1] * 2) / 3; back.blades[1] = [-0.54, 0.62, 0.50]
        back.chestTurn = (past.chestTurn + start.chestTurn * 2) / 3; back.hips = (past.hips + start.hips * 2) / 3
        // The left elbow stays out, so that its forearm crosses the staff and the hand can close around it.
        high.elbows[0] = 1; hit.elbows[0] = 1; past.elbows[0] = 1; back.elbows[0] = 0.5
        hit.feet[1].pitch = 22; past.feet[1].pitch = 30; back.feet[1].pitch = 8
        let times = [0, 0.28, 0.38, 0.49, 0.60, 0.70, 0.98, 1.20].map { $0 * unit }
        let keys = zip(times, [start, wind, high, hit, past, past, back, start]).map { (time: $0, moment: $1) }
        let end = times[7], frames = Int((end * Double(fps)).rounded(.up)), spot = start.feet[1].ankle
        let poses = (0...frames).map { frame -> (frame: Int, change: PoseChange) in
            var m = through(keys, at: min(end, Double(frame) / Double(fps)))
            let r = mover.rolled(m.feet[1].pitch, isLeft: false), a = m.feet[1].out * .pi / 180
            m.feet[1].ankle = spot + [sin(a) * r.z, r.y, cos(a) * r.z]
            m.hips.y -= max(0, mover.lack(m))
            return (frame, mover.change(m))
        }
        return HumanMotion(move: move, fps: fps, frames: frames, speed: 0, hitFrame: Int((times[3] * Double(fps)).rounded()), height: nil, poses: poses)
    }
}
