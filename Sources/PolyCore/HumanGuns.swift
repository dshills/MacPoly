import Foundation
import simd

// A rifle and a pistol. The right hand holds the grip, and the left hand holds a spot of the gun: its front, its magazine or its bolt.
// Places on a gun are measured from the middle of the grip: to the left, up, and along the barrel.

/// The guns that moves are made for. They are as large as suits the arms of the body, so that both hands reach.
public enum HumanGun: String, Sendable, CaseIterable, Codable {
    case rifle, pistol

    /// Lengths in arms, from the shoulder to the wrist.
    var barrelHeight: Double { self == .rifle ? 0.16 : 0.13 }
    /// From the grip back to the shoulder, or to the end of the slide.
    var back: Double { self == .rifle ? 0.64 : 0.08 }
    var front: Double { self == .rifle ? 0.98 : 0.27 }
    /// Where the left hand helps.
    var support: SIMD3<Double> { self == .rifle ? [0, 0.12, 0.40] : [0.055, -0.045, 0.035] }
    var magazine: SIMD3<Double> { self == .rifle ? [0, -0.04, 0.20] : [0, -0.05, 0] }
    /// What the left hand pulls back to load: a handle on the left of a rifle, or the slide of a pistol.
    var bolt: SIMD3<Double> { self == .rifle ? [0.06, 0.18, 0.26] : [0.0, 0.16, -0.01] }
    var travel: Double { self == .rifle ? 0.14 : 0.085 }

    /// Where the moving parts are in one frame.
    public struct Parts: Sendable {
        /// How far the bolt or slide is back, from 0 to 1.
        public var bolt = 0.0
        /// The magazine from where it sits in the gun, in the space of the gun, in meters.
        public var magazine = SIMD3<Double>.zero
        public var magazineTurn = Quatd.identity
        /// Whether the left hand carries the magazine.
        public var isHeld = false
    }

    /// How large the gun is for one body and where its parts are, in meters from the middle of the grip: left, up and along the barrel.
    public struct Measure: Sendable {
        public let barrelHeight: Double, back: Double, front: Double
        public let support: SIMD3<Double>, magazine: SIMD3<Double>, bolt: SIMD3<Double>, travel: Double
    }
    public func measure(_ size: BodyMeasure) -> Measure {
        let a = size.arm
        return Measure(barrelHeight: barrelHeight * a, back: back * a, front: front * a, support: support * a, magazine: magazine * a, bolt: bolt * a, travel: travel * a)
    }
}

extension Mover {
    /// How the grip lies in the right hand at rest: left, up and along the barrel.
    var gunHand: Quatd {
        let h = hold(isLeft: false)
        return .fromRotationMatrix(simd_double3x3(columns: (simd_cross(h.thumb, h.fingers), h.thumb, h.fingers)))
    }

    /// Turns the space of a gun into the world.
    func gunTurn(_ m: Moment) -> Quatd {
        let way = world(m.barrel).normalized() ?? body.forward
        let up = (body.up - way * simd_dot(body.up, way)).normalized() ?? -body.forward
        return Quatd(axis: way, angleDegrees: -m.cant) * .fromRotationMatrix(simd_double3x3(columns: (simd_cross(up, way), up, way)))
    }

    /// Moves the right hand so that the grip is at this point of the world.
    func grip(_ m: inout Moment, at point: SIMD3<Double>) {
        let h = hold(isLeft: false), full = gunTurn(m) * gunHand.inverse, shoulder = place(m, left: nil).places[body.right.upperArm] ?? .zero
        let way = (point - full.rotate(h.middle - rest(body.right.hand)) - shoulder) / size.arm
        m.hands[1] = [-simd_dot(way, body.side), simd_dot(way, body.up), simd_dot(way, body.forward)]
    }

    /// The bones with a gun in the hands, where the gun is, and how the left hand is turned.
    func withGun(_ m: Moment) -> (change: PoseChange, places: [JointID: SIMD3<Double>], turns: [JointID: Quatd], grip: SIMD3<Double>, turn: Quatd) {
        var made = place(m, left: nil)
        let turn = gunTurn(m), own = hold(isLeft: true), other = hold(isLeft: false), hand = body.left.hand
        let grip = (made.places[body.right.hand] ?? .zero) + (turn * gunHand.inverse).rotate(other.middle - rest(body.right.hand))
        guard m.support > 1e-4, let free = made.places[hand] else { return (made.change, made.places, made.turns, grip, turn) }
        let spot = grip + turn.rotate(m.spot * size.arm)
        var last: SIMD3<Double>?
        // The turn of the left hand moves its wrist, so it takes a few looks.
        for round in 0..<48 {
            var next = spot - (made.turns[hand] ?? .identity).rotate(own.middle - rest(hand))
            next = free + (next - free) * m.support
            if let last {
                if simd_distance(next, last) < size.arm * 1e-3 { break }
                if round >= 6 { next = last + (next - last) * (round < 20 ? 0.5 : 0.2) }
            }
            last = next
            made = place(m, left: next)
        }
        return (made.change, made.places, made.turns, grip, turn)
    }
}

extension HumanBones {
    /// Held low and ready, pointing at the floor ahead.
    private func gunReady(_ gun: HumanGun, _ style: HumanMove.Style, _ mover: Mover) -> Moment {
        var m = Moment()
        let low = style == .heavy ? 0.11 : 0.07, rifle = gun == .rifle
        m.feet[0] = .init(ankle: [0.03, 0, 0.20], out: 8)
        m.feet[1] = .init(ankle: [0.08, 0, -0.20], out: 38)
        m.hips = [0, -low, 0]
        m.hipTurn = [3, rifle ? -24 : -14, 0]
        m.chestTurn = [style == .heavy ? 11 : 6, rifle ? -30 : -12, 0]
        m.headTurn = [4, -3, 0]
        m.grips = [rifle ? 0.75 : 0.9, 0.9]
        m.barrel = rifle ? [0.38, -0.62, 0.70] : [0.05, -0.72, 0.70]
        m.hands[1] = rifle ? [0.02, -0.52, 0.36] : [-0.22, -0.60, 0.46]
        m.support = 1
        hold(&m, gun)
        m.hips.y -= max(0, mover.lack(m))
        return m
    }

    /// The left hand helps where it usually does. Its thumb points along a rifle, and up beside a pistol.
    private func hold(_ m: inout Moment, _ gun: HumanGun) {
        m.spot = gun.support
        m.blades[0] = gun == .rifle ? [0, 0, 1] : [0, 0.75, 0.66]
    }

    /// Sights in front of the eye, straight at the target.
    private func aimed(_ gun: HumanGun, _ style: HumanMove.Style, _ mover: Mover) -> Moment {
        var m = gunReady(gun, style, mover)
        let arm = mover.size.arm
        m.barrel = [0, 0, 1]
        if gun == .rifle {
            m.chestTurn = [style == .heavy ? 12 : 8, -34, 0]
            m.headTurn = [10, -6, -9]
            m.elbows = [0, 0.45]
            let shoulder = mover.place(m, left: nil).places[right.upperArm] ?? .zero
            mover.grip(&m, at: shoulder + mover.world([0.13, -0.03, 0.04 + gun.back]) * arm)
        } else {
            m.chestTurn = [style == .heavy ? 9 : 5, -8, 0]
            m.headTurn = [4, 0, 0]
            m.elbows = [0.25, 0.25]
            let places = mover.place(m, left: nil).places, skull = places[head] ?? .zero, shoulder = places[right.upperArm] ?? .zero
            // At the height of the eyes, before the nose, with the arms nearly straight.
            var goal = skull + up * (arm * 0.02)
            goal += forward * (simd_dot(shoulder - goal, forward) + arm * 0.92)
            mover.grip(&m, at: goal)
        }
        return m
    }

    func gunMove(_ move: HumanMove, _ style: HumanMove.Style, _ speed: Double, _ mover: Mover, _ fps: Int) -> HumanMotion {
        guard let gun = move.gun else { return HumanMotion(move: move, fps: fps, frames: 1, speed: 0, hitFrame: nil, height: nil, poses: []) }
        let big = style == .bouncy ? 1.8 : style == .heavy ? 1.25 : 1, rifle = gun == .rifle
        let aim = aimed(gun, style, mover)
        func finished(_ frames: Int, hit: Int? = nil, _ made: [(m: Moment, parts: HumanGun.Parts)]) -> HumanMotion {
            let poses = made.enumerated().map { (frame: $0.offset, change: mover.change($0.element.m)) }
            var motion = HumanMotion(move: move, fps: fps, frames: frames, speed: 0, hitFrame: hit, height: nil, poses: poses)
            motion.gun = made.map(\.parts)
            return motion
        }
        switch move {
        case .rifleReady, .pistolReady, .rifleAim, .pistolAim:
            let isAim = move == .rifleAim || move == .pistolAim, start = isAim ? aim : gunReady(gun, style, mover), still = isAim ? 0.45 : 1
            let frames = max(12, 2 * Int((2.6 / speed * Double(fps) / 2).rounded()))
            return finished(frames, (0..<frames).map { frame in
                let w = 2 * Double.pi * Double(frame) / Double(frames)
                var m = start
                m.hips += SIMD3(0.007 * sin(w), -0.009 * big * (1 - cos(w)) / 2, 0.010 * sin(w)) * still
                m.chestTurn += SIMD3(1.3 * big * sin(w - 0.6), 1.2 * sin(w - 0.3), 0) * still
                m.headTurn += SIMD3(0.6 * sin(w - 0.9), isAim ? 0 : 5 * sin(w), 0) * still
                m.hands[1].y += 0.012 * big * sin(w - 0.8) * still
                m.barrel += SIMD3(0.018 * sin(w - 0.5), 0.02 * big * sin(w - 1.0), 0) * still
                m.hips.y -= max(0, mover.lack(m))
                return (m, .init())
            })
        case .rifleFire, .pistolFire:
            // The shot comes at once, the gun kicks within two frames, and the body gives and comes back.
            let shot = max(1, Int((0.06 / speed * Double(fps)).rounded())), end = (rifle ? 0.50 : 0.42) / speed * (style == .heavy ? 1.3 : 1)
            let frames = shot + Int((end * Double(fps)).rounded(.up)), kick = (rifle ? 1 : 1.5) * big
            // A larger kick takes longer, or the hands would jump in a single frame.
            let kickTime = (style == .bouncy ? 0.07 : 0.045) / speed
            return finished(frames, hit: shot, (0...frames).map { frame in
                let t = Double(frame - shot) / Double(fps), rise = kickTime, k = t <= 0 ? 0 : t < rise ? ease(t / rise) : (1 - ease((t - rise) / (end - rise)))
                let late = t <= 0 ? 0 : t < rise * 2 ? ease(t / rise / 2) : (1 - ease((t - rise * 2) / (end - rise * 2)))
                var m = aim
                m.barrel.y += (rifle ? 0.045 : 0.16) * kick * k
                m.hands[1] += rifle ? SIMD3(0, 0.012, -0.055) * kick * k : SIMD3(0, 0.05, -0.07) * kick * k
                m.chestTurn += (rifle ? SIMD3(-2.6, -3.5, 0) : SIMD3(-2.2, -0.8, 0)) * kick * late
                m.headTurn.x -= 1.6 * kick * late
                m.hips.z -= 0.010 * kick * late
                m.hips.y -= max(0, mover.lack(m))
                let cycle = 0.10 / speed
                return (m, .init(bolt: t < 0 || t > cycle ? 0 : t < cycle * 0.3 ? 1 : 1 - (t / cycle - 0.3) / 0.7))
            })
        default:
            return finishedReload(gun, aim, style, speed, mover, fps, finished)
        }
    }

    /// The old magazine goes to the belt, a full one comes back, and the left hand loads the gun.
    private func finishedReload(_ gun: HumanGun, _ aim: Moment, _ style: HumanMove.Style, _ speed: Double, _ mover: Mover, _ fps: Int,
                                _ finished: (Int, Int?, [(m: Moment, parts: HumanGun.Parts)]) -> HumanMotion) -> HumanMotion {
        let rifle = gun == .rifle, unit = (style == .heavy ? 1.2 : 1) / speed, down = SIMD3<Double>(0, rifle ? -0.26 : -0.30, rifle ? -0.02 : 0)
        // The gun comes in close and leans over, so that the hands can work and the eyes can see.
        var work = aim
        work.barrel = rifle ? [0.16, 0.34, 0.93] : [0.16, 0.30, 0.94]
        work.cant = rifle ? 14 : 18
        work.elbows = [0, 0]
        work.chestTurn = [aim.chestTurn.x + 1, rifle ? -30 : -14, 0]
        work.headTurn = [17, 0, 0]
        work.hands[1] = rifle ? [0.0, -0.30, 0.42] : [-0.12, -0.22, 0.56]
        var touch = work, out = work, belt = work, near = work, home = work, handle = work, pulled = work, loose = work
        touch.spot = gun.magazine
        touch.blades[0] = rifle ? [0.1, 0.9, 0.5] : [0.0, 0.55, 0.83]; touch.grips[0] = 0.8
        out = touch; out.spot = gun.magazine + down
        belt = touch; belt.support = 0; belt.spot = out.spot; belt.hands[0] = [0.10, -0.80, 0.02]; belt.blades[0] = [0.1, 0.3, 0.95]; belt.headTurn = [22, 10, 0]; belt.chestTurn.x += 2
        near = out; home = touch; home.hands[1].y += 0.02
        handle = work; handle.spot = gun.bolt; handle.blades[0] = rifle ? [0.0, 0.9, 0.45] : [0.35, 0.25, -0.9]; handle.grips[0] = 0.7
        pulled = handle; pulled.spot.z -= gun.travel; pulled.hands[1].z += 0.02
        loose = pulled; loose.spot += [0.05, 0.03, -0.05]; loose.grips[0] = 0.3
        let steps: [(Double, Moment)] = [(0, aim), (0.34, touch), (0.44, touch), (0.60, out), (0.95, belt), (1.05, belt), (1.38, near), (1.52, home), (1.60, home), (1.86, handle), (2.02, pulled), (2.14, loose), (2.55, aim)]
        let keys = steps.map { (time: $0.0 * unit, moment: $0.1) }, end = keys[keys.count - 1].time, frames = Int((end * Double(fps)).rounded(.up))
        let taken = 0.44 * unit, back = 1.52 * unit, arm = mover.size.arm
        func at(_ t: Double) -> Moment { var m = through(keys, at: t); m.hips.y -= max(0, mover.lack(m)); return m }
        /// The left hand as the gun sees it.
        func hand(_ m: Moment) -> (place: SIMD3<Double>, turn: Quatd) {
            let p = mover.withGun(m), from = p.turn.inverse, l = p.turns[left.hand] ?? .identity, own = mover.hold(isLeft: true)
            return (from.rotate((p.places[left.hand] ?? .zero) + l.rotate(own.middle - mover.rest(left.hand)) - p.grip), from * l)
        }
        let first = hand(at(taken)), offset = first.turn.inverse.rotate(gun.magazine * arm - first.place)
        let made = (0...frames).map { frame -> (m: Moment, parts: HumanGun.Parts) in
            let t = min(end, Double(frame) / Double(fps)), m = at(t)
            var parts = HumanGun.Parts()
            if t > taken, t < back {
                let now = hand(m), turn = now.turn * first.turn.inverse, place = now.place + now.turn.rotate(offset) - gun.magazine * arm
                // On its way in and out it slides along the well.
                let line = max(1 - ease((t / unit - 0.44) / 0.30), ease((t / unit - 1.24) / 0.14)), straight = (m.spot - gun.magazine) * arm
                parts.magazine = place + (straight - place) * line
                parts.magazineTurn = Quatd.slerp(turn, .identity, t: line)
                parts.isHeld = true
            }
            let u = t / unit
            parts.bolt = u < 1.86 ? 0 : u < 2.02 ? min(1, max(0, (gun.bolt.z - m.spot.z) / gun.travel)) : max(0, 1 - (u - 2.02) / 0.05)
            return (m, parts)
        }
        return finished(frames, nil, made)
    }

    func gunRun(_ move: HumanMove, _ g: Gait, _ speed: Double, _ mover: Mover, _ fps: Int) throws -> HumanMotion {
        let rifle = move == .rifleRun
        var motion = try gait(move, g, speed, mover, fps) { m, t in
            let w = 2 * Double.pi * t
            if rifle {
                // Across the chest with the barrel up to the left. The chest turns less, because both arms are busy.
                m.chestTurn.y = m.chestTurn.y * 0.7 - 8
                m.barrel = [0.78 + 0.04 * sin(w), 0.42, 0.46]
                m.hands[1] = [0.10 + 0.02 * sin(w), -0.56 + 0.025 * cos(2 * w), 0.34 + 0.03 * cos(w)]
                m.support = 1; m.grips = [0.75, 0.9]
                self.hold(&m, .rifle)
            } else {
                m.barrel = [0.18, -0.35, 0.92]
                m.hands[1] = [-0.02, -0.46 + 0.02 * cos(2 * w), 0.40 + 0.07 * cos(w)]
                m.grips = [0.35, 0.9]
            }
        }
        motion.gun = motion.poses.map { _ in .init() }
        return motion
    }
}
