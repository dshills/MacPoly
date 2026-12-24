import Foundation
import simd

// Stances and blows with something in the hands. What is held points along `Moment.blades`, and the hands close around it.

public extension HumanBones {
    /// Where the middle of a handle goes in the right hand at rest, and which way the blade points from there.
    /// An object placed there that follows the hand bone stays in the fist in every weapon move.
    func handle(_ size: BodyMeasure? = nil, isLeft: Bool = false) throws -> (place: SIMD3<Double>, blade: SIMD3<Double>, palm: SIMD3<Double>, fingers: SIMD3<Double>) {
        let hold = try Mover(self, size ?? BodyMeasure(self)).hold(isLeft: isLeft)
        return (hold.middle, hold.thumb, hold.palm, hold.fingers)
    }

    /// The stance that a weapon move starts from and comes back to, so that they join up.
    private func stance(_ two: Bool, _ style: HumanMove.Style, _ mover: Mover) -> Moment {
        var m = Moment()
        let low = style == .heavy ? 0.13 : 0.09
        m.feet[0] = .init(ankle: [0.03, 0, 0.26], out: 8)
        m.feet[1] = .init(ankle: [0.09, 0, -0.24], out: 42)
        m.hips = [0, -low, 0]
        m.hipTurn = [4, -24, 0]
        m.chestTurn = [style == .heavy ? 12 : 7, two ? -14 : -26, 0]
        m.headTurn = [3, -4, 0]
        m.grips = [two ? 1 : 0.45, 1]
        if two {
            m.hands = [[-0.2, -0.5, 0.5], [-0.12, -0.60, 0.46]]
            m.blades[1] = [0.10, 0.80, 0.55]
            m.handle = mover.size.hand / mover.size.arm * 0.72
        } else {
            m.hands = [[0.16, -0.50, 0.42], [0.06, -0.58, 0.48]]
            m.blades[1] = [0.32, 0.70, 0.62]
        }
        m.hips.y -= max(0, mover.lack(m))
        return m
    }

    internal func guarded(_ move: HumanMove, _ style: HumanMove.Style, _ speed: Double, _ mover: Mover, _ fps: Int) -> HumanMotion {
        let frames = max(12, 2 * Int((1.8 / speed * Double(fps) / 2).rounded())), big = style == .bouncy ? 2.0 : style == .heavy ? 1.3 : 1
        let start = stance(move.handsOnWeapon == 2, style, mover)
        let poses = (0..<frames).map { frame -> (frame: Int, change: PoseChange) in
            let t = Double(frame) / Double(frames), w = 2 * Double.pi * t
            var m = start
            // Alert, on springy knees, with the point of the blade never quite still.
            m.hips += [0.010 * sin(w), -0.012 * big * (1 - cos(w)) / 2, 0.018 * sin(w)]
            m.chestTurn += [1.6 * big * sin(w - 0.6), 1.5 * sin(w - 0.3), 0]
            m.headTurn.x += 0.8 * sin(w - 0.9)
            for i in 0..<2 { m.hands[i].y += 0.022 * big * sin(w - 0.8) }
            m.blades[1] += [0.05 * sin(w - 1.2), 0, 0.07 * big * sin(w - 1.0)]
            m.hips.y -= max(0, mover.lack(m))
            return (frame, mover.change(m))
        }
        return HumanMotion(move: move, fps: fps, frames: frames, speed: 0, hitFrame: nil, height: nil, poses: poses)
    }

    internal func strike(_ move: HumanMove, _ style: HumanMove.Style, _ speed: Double, _ mover: Mover, _ fps: Int) -> HumanMotion {
        let two = move.handsOnWeapon == 2, big = style == .natural ? 1.0 : 1.12
        let unit = (mover.size.leg / 0.9).squareRoot().squareRoot() * (two ? 1.2 : 1) * (style == .heavy ? 1.35 : 1) / speed
        let start = stance(two, style, mover)
        var wind = start, high = start, hit = start, past = start, back = start
        if two {
            // Up over the head with the weight behind, then down through the middle.
            wind.hips += [-0.02, 0.02, -0.11]; wind.hipTurn = [-3, -30, 0]; wind.chestTurn = [-12 * big, -26, 0]; wind.headTurn = [2, -4, 0]
            wind.hands[1] = [-0.10, 0.62, 0.30]; wind.blades[1] = [-0.12, 0.45, -0.88]
            high = wind; high.hips.z += 0.05; high.hands[1] = [-0.12, 0.70, 0.36]; high.blades[1] = [-0.10, 0.62, -0.78]
            hit.hips += [0.02, -0.07, 0.10]; hit.hipTurn = [10, -8, 0]; hit.chestTurn = [26 * big, -4, 0]; hit.headTurn = [4, 0, 0]
            hit.hands[1] = [-0.26, -0.20, 0.80]; hit.blades[1] = [0.06, 0.28, 0.96]
            past = hit; past.hips += [0, -0.04, 0.02]; past.chestTurn.x = 36 * big; past.hands[1] = [-0.26, -0.58, 0.60]; past.blades[1] = [0.08, -0.38, 0.92]
        } else {
            // From behind the right shoulder, across and down to the left.
            wind.hips += [-0.03, 0, -0.10]; wind.hipTurn = [-2, -36, 0]; wind.chestTurn = [-6 * big, -58 * big, -4]; wind.headTurn = [2, -8, 0]
            wind.hands[1] = [0.34, 0.42, -0.12]; wind.blades[1] = [0.15, 0.75, -0.65]; wind.hands[0] = [0.10, -0.25, 0.68]
            high = wind; high.hips.z += 0.05; high.chestTurn.y += 12; high.hands[1] = [0.30, 0.50, 0.10]; high.blades[1] = [-0.05, 0.70, -0.70]
            hit.hips += [0.03, -0.05, 0.10]; hit.hipTurn = [8, -2, 0]; hit.chestTurn = [18 * big, 16 * big, 3]; hit.headTurn = [4, 2, 0]
            hit.hands[1] = [-0.12, -0.12, 0.90]; hit.blades[1] = [0.42, 0.25, 0.87]; hit.hands[0] = [0.40, -0.42, -0.10]
            past = hit; past.hips += [0.01, -0.03, 0.02]; past.hipTurn.y = 6; past.chestTurn = [24 * big, 36 * big, 5]
            past.hands[1] = [-0.58, -0.50, 0.50]; past.blades[1] = [0.92, -0.32, 0.22]; past.hands[0] = [0.42, -0.50, -0.34]
        }
        back.hands[1] = (past.hands[1] + start.hands[1] * 2) / 3; back.blades[1] = past.blades[1] * 0.35 + start.blades[1] * 0.65
        back.chestTurn = (past.chestTurn + start.chestTurn * 2) / 3; back.hips = (past.hips + start.hips * 2) / 3

        hit.feet[1].pitch = 24; past.feet[1].pitch = 32; back.feet[1].pitch = 8
        let times = [0, 0.26, 0.36, 0.46, 0.56, 0.68, 0.92, 1.12].map { $0 * unit }
        let keys = zip(times, [start, wind, high, hit, past, past, back, start]).map { (time: $0, moment: $1) }
        let end = times[7], frames = Int((end * Double(fps)).rounded(.up)), spot = start.feet[1].ankle
        let poses = (0...frames).map { frame -> (frame: Int, change: PoseChange) in
            var m = through(keys, at: min(end, Double(frame) / Double(fps)))
            // The back foot rolls over its ball, in the direction it points.
            let r = mover.rolled(m.feet[1].pitch, isLeft: false), a = m.feet[1].out * .pi / 180
            m.feet[1].ankle = spot + [sin(a) * r.z, r.y, cos(a) * r.z]
            m.hips.y -= max(0, mover.lack(m))
            return (frame, mover.change(m))
        }
        return HumanMotion(move: move, fps: fps, frames: frames, speed: 0, hitFrame: Int((times[3] * Double(fps)).rounded()), height: nil, poses: poses)
    }
}
