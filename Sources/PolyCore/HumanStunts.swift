import Foundation
import simd

// Flips. In the air nothing can push the body, so its balance point follows gravity and its spin follows its shape:
// a tucked body turns faster than a long one. Both are worked out here and not drawn by hand.

public extension HumanBones {
    /// The point about which a body turns in the air, from where its joints are. Shares of the weight are those of an ordinary adult.
    func balance(_ at: (JointID) -> SIMD3<Double>) -> SIMD3<Double> { masses(at).reduce(.zero) { $0 + $1.place * $1.share } }

    internal func masses(_ at: (JointID) -> SIMD3<Double>) -> [(place: SIMD3<Double>, share: Double)] {
        let low = at(hips), high = at(chest)
        var all: [(place: SIMD3<Double>, share: Double)] = [(low, 0.142), ((low + high) / 2, 0.139), (high, 0.216), (at(head), 0.081)]
        for s in [left, right] {
            all += [((at(s.upperArm) + at(s.forearm)) / 2, 0.028), ((at(s.forearm) + at(s.hand)) / 2, 0.016), (at(s.hand), 0.006),
                    ((at(s.thigh) + at(s.shin)) / 2, 0.100), ((at(s.shin) + at(s.foot)) / 2, 0.0465), (at(s.foot), 0.0145)]
        }
        return all
    }

    internal func flip(_ move: HumanMove, _ style: HumanMove.Style, _ speed: Double, _ mover: Mover, _ fps: Int) throws -> HumanMotion {
        let leg = mover.size.leg, gravity = 9.81
        var high = (style == .bouncy ? 0.74 : style == .heavy ? 0.54 : 0.62) * leg
        let sideways = move == .sideFlip, way = move == .backFlip ? -1.0 : 1.0
        let start = ready(style, mover)
        func both(_ m: inout Moment, _ hand: SIMD3<Double>) { m.hands = [clear(hand, mover.size), clear(hand, mover.size)] }
        func rolled(_ m: inout Moment, _ pitch: Double) { for i in 0..<2 { m.feet[i] = .init(ankle: mover.rolled(pitch, isLeft: i == 0), pitch: pitch, toesFlat: 1) } }

        // Down with the arms back, up with the arms high and already leaning into the turn, small in the air, long again to land.
        var crouch = start, off = start, tuck = start, open = start, touch = start, sunk = start
        crouch.hips = [0, -0.36, -0.12]; crouch.hipTurn.x = 26; crouch.chestTurn.x = 40; crouch.headTurn.x = 0
        both(&crouch, [0.22, -0.55, -0.68])
        rolled(&off, 46)
        off.hips = [0, 0.13, way > 0 ? 0.06 : -0.03]
        off.hipTurn.x = way > 0 ? 14 : -10; off.chestTurn.x = way > 0 ? 24 : -20; off.headTurn.x = way > 0 ? 18 : -26
        off.hands = [[0.22, 0.82, way > 0 ? 0.45 : 0.10], [0.22, 0.82, way > 0 ? 0.45 : 0.10]]
        if sideways { off.hips.z = 0.02; off.hipTurn = [4, 0, 8]; off.chestTurn = [6, 0, 18]; off.headTurn = [4, 0, 14] }
        // Knees to the chest, hands on the shins.
        tuck.hipTurn.x = -16; tuck.chestTurn.x = 46; tuck.headTurn.x = way > 0 ? 58 : 32
        for i in 0..<2 { tuck.feet[i] = .init(ankle: [0.04, 0.70, 0.26], pitch: 34, toesFlat: 0) }
        both(&tuck, [-0.04, -0.60, 0.50])
        open.hipTurn.x = 6; open.chestTurn.x = 18; open.headTurn.x = 16
        for i in 0..<2 { open.feet[i] = .init(ankle: [0.05, 0.10, 0.14], pitch: 16, toesFlat: 0) }
        both(&open, [0.55, -0.20, 0.55])
        // The hands come round in front, and not straight past the shoulders.
        var gather = off
        gather.numbers = zip(off.numbers, tuck.numbers).map { ($0 + $1) / 2 }
        both(&gather, [0.16, 0.12, 0.82])
        rolled(&touch, 8)
        // The turn is not quite over when the feet touch. The legs and the back take the rest of it.
        touch.hips = [0, -0.07, way > 0 ? -0.10 : 0.02]
        touch.hipTurn.x = way > 0 ? 2 : 20; touch.chestTurn.x = way > 0 ? 8 : 30; touch.headTurn.x = way > 0 ? 4 : 10
        both(&touch, [0.55, -0.15, 0.55])
        if sideways { touch.hips = [0, -0.07, -0.05]; touch.hipTurn = [8, 0, -6]; touch.chestTurn = [16, 0, -12]; touch.headTurn = [6, 0, -6] }
        sunk.hips = [0, -0.36, -0.13]; sunk.hipTurn.x = 24; sunk.chestTurn.x = 36; sunk.headTurn.x = 0
        both(&sunk, [0.42, -0.62, 0.42])
        off.hips.y -= max(0, mover.lack(off)); touch.hips.y -= max(0, mover.lack(touch))

        func centre(_ m: Moment) -> SIMD3<Double> { let at = mover.pose(m).places; return balance { at[$0] ?? .zero } }
        // A big head on short legs needs more room to come round. The head is the part that reaches lowest.
        let skull = skeleton.joints.first { $0.id == head }?.boneLength ?? leg * 0.3
        do {
            let at = mover.pose(tuck).places, c = balance { at[$0] ?? .zero }, crown = (at[head] ?? .zero) + mover.turn(tuck.headTurn).rotate(up * skull * 0.5)
            let need = simd_distance(crown, c) + skull * 0.62 + leg * 0.05 + mover.size.floor - centre(off).y
            high = max(high, need)
        }
        // How fast the balance point leaves and lands, and so how long the flight, the push and the landing take.
        let bottom = centre(crouch), above = centre(off), down = centre(touch), deep = centre(sunk)
        let rise = (2 * gravity * high).squareRoot(), fall = (2 * gravity * max(1e-6, high + above.y - down.y)).squareRoot(), flight = (rise + fall) / gravity
        let push = 2 * (above.y - bottom.y) / rise, land = 2 * (down.y - deep.y) / fall, unit = max(0.7, (leg / 0.9).squareRoot()) / speed
        let times = [0, 0.30 * unit, 0.30 * unit + push]
        let leave = times[2], touched = leave + flight, settled = touched + land, end = settled + 0.42 * unit
        let keys: [(time: Double, moment: Moment)] = [(times[0], start), (times[1], crouch), (leave, off), (leave + flight * 0.18, gather), (leave + flight * 0.36, tuck), (leave + flight * 0.60, tuck),
                                                      (leave + flight * 0.86, open), (touched, touch), (settled, sunk), (end, start)]
        // The spin goes on evenly in weight, not in degrees: what counts is how far the parts are from the axis.
        let axis = sideways ? forward : side, steps = 80
        func inertia(_ m: Moment) -> Double {
            let at = mover.pose(m).places, all = masses { at[$0] ?? .zero }, c = all.reduce(SIMD3<Double>.zero) { $0 + $1.place * $1.share }
            return all.reduce(0) { sum, part in let d = part.place - c, off = d - axis * simd_dot(d, axis); return sum + part.share * simd_length_squared(off) } + 0.004 * leg * leg
        }
        var turned = [0.0]
        for i in 0..<steps { turned.append(turned[i] + 1 / inertia(through(keys, at: leave + flight * (Double(i) + 0.5) / Double(steps)))) }
        func angle(_ k: Double) -> Double {
            let x = min(max(k, 0), 1) * Double(steps), i = min(steps - 1, Int(x))
            return way * 360 * (turned[i] + (turned[i + 1] - turned[i]) * (x - Double(i))) / turned[steps]
        }

        let frames = Int((end * Double(fps)).rounded(.up))
        let poses = (0...frames).map { frame -> (frame: Int, change: PoseChange) in
            let time = min(end, Double(frame) / Double(fps))
            var m = through(keys, at: time)
            swingArms(&m, at: time, from: start, by: crouch, to: off, back: times[1] * 0.6, leave: leave, mover.size)
            if time > leave, time < touched {
                let t = time - leave, k = t / flight, now = mover.pose(m), c = balance { now.places[$0] ?? .zero }
                var goal = above + (down - above) * k
                goal.y = above.y + rise * t - gravity * t * t / 2
                return (frame, now.change.turned(Quatd(axis: axis, angleDegrees: angle(k)), about: c, to: goal, hips: self))
            }
            if time > times[1], time < settled {
                for i in 0..<2 { m.feet[i].ankle = mover.rolled(m.feet[i].pitch, isLeft: i == 0) }
                // The legs speed the body up to the flight, and slow it down after it, without a jerk.
                let isUp = time <= leave, k = isUp ? (time - times[1]) / push : (settled - time) / land
                let from = isUp ? bottom.y : deep.y, to = isUp ? above.y : down.y
                m.hips.y += (from + (to - from) * k * k - centre(m).y) / leg
            }
            m.hips.y -= max(0, mover.lack(m))
            return (frame, mover.change(m))
        }
        return HumanMotion(move: move, fps: fps, frames: frames, speed: 0, hitFrame: nil, height: high, poses: poses)
    }
}

private extension PoseChange {
    /// The whole figure turned about a point that moves to another place. Only the hips and the goals have places of their own.
    func turned(_ turn: Quatd, about centre: SIMD3<Double>, to place: SIMD3<Double>, hips body: HumanBones) -> PoseChange {
        var result = self
        let rig = body.skeleton, worlds = rig.restWorldMatrices()
        let above = rig.joints.first { $0.id == body.hips }?.parentJointID.flatMap { worlds[$0] } ?? matrix_identity_double4x4
        func unit(_ c: SIMD4<Double>) -> SIMD3<Double> { SIMD3(c.x, c.y, c.z).normalized() ?? .zero }
        let over = Quatd.fromRotationMatrix(simd_double3x3(columns: (unit(above.columns.0), unit(above.columns.1), unit(above.columns.2))))
        if var local = bones[body.hips] {
            local.translation = above.inverse.transformPoint(place + turn.rotate(above.transformPoint(local.translation) - centre))
            local.rotation = (over.inverse * turn * over * local.rotation).normalized() ?? local.rotation
            result.bones[body.hips] = local
        }
        result.goals = goals.mapValues { place + turn.rotate($0 - centre) }
        result.poles = poles.mapValues { place + turn.rotate($0 - centre) }
        return result
    }
}
