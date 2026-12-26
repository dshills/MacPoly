import Foundation
import simd

/// Ready moves for four legs. As with people, nothing here is a stored clip: every move is worked out from the legs of the animal at hand.
public enum AnimalMove: String, Sendable, CaseIterable, Codable, CodingKeyRepresentable, Identifiable {
    case idle, walk, trot, run, turnLeft, turnRight
    public var id: String { rawValue }
    /// “turnLeft” becomes “Turn Left”.
    public var title: String { rawValue.reduce(into: "") { $0 += $1.isUppercase ? " \($1)" : $0.isEmpty ? $1.uppercased() : String($1) } }
    public var loops: Bool { self != .turnLeft && self != .turnRight }
}

/// One move, worked out for one animal.
public struct AnimalMotion: Sendable {
    public let move: AnimalMove
    public let fps: Int
    /// The frames of the clip. A loop starts again at this frame.
    public let frames: Int
    /// How fast the ground passes below the feet, in meters per second. The game moves the animal at this speed.
    public let speed: Double
    /// How far a turn takes the animal around, in degrees. To the left is above zero.
    public let turn: Double
    public let poses: [(frame: Int, change: PoseChange)]
    /// The last frame of a clip that begins at zero.
    var lastFrame: Int { move.loops ? frames - 1 : poses.last?.frame ?? 0 }
}

/// Finds the bones of a four-legged animal by their names, and measures them.
public struct AnimalBones: Sendable {
    public struct Leg: Sendable {
        /// As in "the left hind foot".
        public let name: String
        public let isLeft: Bool, isFront: Bool
        /// Only a front leg has a shoulder blade.
        public let blade: JointID?
        public let upper, lower, foot, toes: JointID
    }

    public let skeleton: SkeletonResource
    public let hips, spine, chest, neck, neckTop, head: JointID
    public let tail: [JointID], ears: [JointID]
    /// Left hind, left front, right hind, right front, which is the order in which they walk.
    public let legs: [Leg]
    /// The height of the hip joints above the floor. Every length in a move is a share of it.
    public let size: Double
    /// Where the animal stands at rest, on the floor below its middle, and the way it looks. Moves are worked out from here.
    public let place: SIMD3<Double>, facing: Quatd

    public init(_ rig: SkeletonResource) throws {
        var names = [String: JointID]()
        for bone in rig.joints { names[bone.name] = bone.id }
        func find(_ name: String) throws -> JointID {
            guard let id = names[name] else { throw PolyCoreError.invalidOperation("These moves need the bones of an animal from Add Animal. “\(rig.name)” has no bone named “\(name)”.") }
            return id
        }
        skeleton = rig
        let root = try find("Hips"), all: [Leg]
        (hips, spine, chest, neck, neckTop, head) = try (find("Hips"), find("Spine"), find("Chest"), find("Neck"), find("Neck Top"), find("Head"))
        tail = (1...3).compactMap { names["Tail \($0)"] }
        ears = ["Ear.L", "Ear.R"].compactMap { names[$0] }
        all = try [("L", false), ("L", true), ("R", false), ("R", true)].map { side, isFront in
            let start = isFront ? "Front" : "Hind"
            return try Leg(name: (side == "L" ? "left " : "right ") + start.lowercased() + " foot", isLeft: side == "L", isFront: isFront, blade: isFront ? find("Shoulder Blade." + side) : nil,
                           upper: find(isFront ? "Front Upper Leg." + side : "Hind Thigh." + side), lower: find(isFront ? "Front Lower Leg." + side : "Hind Shin." + side), foot: find(start + " Foot." + side), toes: find(start + " Toes." + side))
        }
        legs = all
        let rests = rig.restWorldMatrices()
        func at(_ id: JointID) -> SIMD3<Double> { rests[id]?.transformPoint(.zero) ?? .zero }
        var across = (at(all[0].upper) - at(all[2].upper)) + (at(all[1].upper) - at(all[3].upper)), middle = try (at(root) + at(find("Neck"))) / 2
        across.y = 0
        // The tips of the toes lie on the floor.
        let floor = all.compactMap { leg in rests[leg.toes]?.transformPoint([0, rig.joints.first { $0.id == leg.toes }?.boneLength ?? 0, 0]).y }.min() ?? 0
        middle.y = floor
        let hip = all.filter { !$0.isFront }.map { at($0.upper).y }.reduce(0, +) / 2 - floor
        guard hip > 1e-6, simd_length(across) > 1e-9, rig.joints.first(where: { $0.id == root })?.parentJointID == nil else {
            throw PolyCoreError.invalidOperation("“\(rig.name)” does not stand on its four feet at rest, so these moves do not fit it.")
        }
        size = hip
        place = middle
        across = simd_normalize(across)
        facing = abs(across.x) > 0.999999 && across.x > 0 ? .identity : Quatd.fromRotationMatrix(simd_double3x3(columns: (across, [0, 1, 0], simd_cross(across, [0, 1, 0]))))
    }
}

/// What a move says about one moment. Lengths are shares of the height of the hips, and angles are in degrees.
private struct Stance {
    /// How the middle of the trunk moves from rest: left, up and forward.
    var trunk = SIMD3<Double>.zero
    /// Lean forward, turn to the left, and tilt that lifts the left side.
    var turn = SIMD3<Double>.zero
    /// The same three for the chest against the hips, half of it on each. Above zero the back arches up.
    var bend = SIMD3<Double>.zero
    /// Added to the turn of the chest.
    var neck = SIMD3<Double>.zero, head = SIMD3<Double>.zero
    /// Each bone of the tail against the one before it.
    var tail = [SIMD3<Double>](repeating: .zero, count: 3)
    /// How far the ears lie back.
    var ears = [0.0, 0.0]
    var feet = [Foot](repeating: .init(), count: 4)

    struct Foot {
        /// Where the ball of the foot is, measured from rest: outward, up and forward.
        var ball = SIMD3<Double>.zero
        /// Above zero the heel or the wrist leans forward over the ball.
        var pitch = 0.0
        /// How the toes point down in the world. Zero lies flat.
        var toes = 0.0
        /// How far the foot is turned to the left.
        var yaw = 0.0
    }
}

/// Places the bones of one animal for a moment.
private struct AnimalMover {
    let bones: AnimalBones, size: Double
    private let order: [Int], places: [JointID: SIMD3<Double>], turns: [JointID: Quatd]
    let middle: SIMD3<Double>
    static let side = SIMD3<Double>(1, 0, 0), up = SIMD3<Double>(0, 1, 0), forward = SIMD3<Double>(0, 0, 1)

    init(_ bones: AnimalBones) throws {
        self.bones = bones
        size = bones.size
        order = try bones.skeleton.jointOrder()
        let worlds = bones.skeleton.restWorldMatrices()
        let home = bones.place, back = bones.facing.inverse
        // Everything from here on is seen from where the animal stands.
        let places = worlds.mapValues { back.rotate($0.transformPoint(.zero) - home) }
        self.places = places
        turns = worlds.mapValues { m in
            func unit(_ c: SIMD4<Double>) -> SIMD3<Double> { simd_normalize(SIMD3(c.x, c.y, c.z)) }
            return back * Quatd.fromRotationMatrix(simd_double3x3(columns: (unit(m.columns.0), unit(m.columns.1), unit(m.columns.2))))
        }
        middle = ((places[bones.hips] ?? .zero) + (places[bones.neck] ?? .zero)) / 2
    }

    func rest(_ id: JointID) -> SIMD3<Double> { places[id] ?? .zero }
    /// From where the animal stands to the space of its armature, and back.
    private func out(_ p: SIMD3<Double>) -> SIMD3<Double> { bones.facing.rotate(p) + bones.place }
    private func own(_ p: SIMD3<Double>) -> SIMD3<Double> { bones.facing.inverse.rotate(p - bones.place) }
    func turn(_ v: SIMD3<Double>) -> Quatd { Quatd(axis: Self.up, angleDegrees: v.y) * Quatd(axis: Self.forward, angleDegrees: v.z) * Quatd(axis: Self.side, angleDegrees: v.x) }

    /// From the ball to the tip of the toes at rest, on the floor.
    func toe(_ leg: AnimalBones.Leg) -> SIMD3<Double> {
        let bone = bones.skeleton.joints.first { $0.id == leg.toes }, along = (turns[leg.toes] ?? .identity).rotate([0, bone?.boneLength ?? 0, 0])
        return along
    }

    /// The ball of a foot whose toes roll over their tip, as a share of the size.
    func rolled(_ angle: Double, _ leg: AnimalBones.Leg) -> SIMD3<Double> {
        let tip = toe(leg)
        return (tip + Quatd(axis: Self.side, angleDegrees: angle).rotate(-tip)) / size
    }

    struct Placed { var change = PoseChange(); var places = [JointID: SIMD3<Double>](); var lack = [Double](repeating: 0, count: 4) }

    /// With `aims`, knees and elbows also get keys for where they point, which a body needs that turns around.
    func place(_ m: Stance, aims: Bool = false) -> Placed {
        let rig = bones.skeleton, hips = turn(m.turn - m.bend / 2), chest = turn(m.turn + m.bend / 2), spine = Quatd.slerp(hips, chest, t: 0.5)
        let neck = chest * turn(m.neck), head = neck * turn(m.head)
        var turned = [bones.hips: hips, bones.spine: spine, bones.chest: chest, bones.neck: neck, bones.neckTop: Quatd.slerp(neck, head, t: 0.35), bones.head: head]
        var above = hips
        for (bone, bend) in zip(bones.tail, m.tail) { above = above * turn(bend); turned[bone] = above }
        for (bone, back) in zip(bones.ears, m.ears) { turned[bone] = head * Quatd(axis: Self.side, angleDegrees: -back) }
        // The hips go where they leave the middle of the trunk at its place.
        let a = rest(bones.spine) - rest(bones.hips), b = rest(bones.chest) - rest(bones.spine), c = rest(bones.neck) - rest(bones.chest)
        let start = middle + m.trunk * size - (hips.rotate(a) + spine.rotate(b) + chest.rotate(c)) / 2
        var out = Placed(), poles = [JointID: SIMD3<Double>](), goals = [JointID: SIMD3<Double>](), feet = [JointID: Int]()
        for (i, leg) in bones.legs.enumerated() { feet[leg.blade ?? leg.upper] = i; feet[leg.upper] = i }
        for index in order {
            let bone = rig.joints[index], id = bone.id, parent = bone.parentJointID, over = parent.flatMap { turned[$0] } ?? .identity
            let here = id == bones.hips ? start : parent.map { (out.places[$0] ?? rest($0)) + over.rotate(rest(id) - rest($0)) } ?? rest(id)
            out.places[id] = here
            if let i = feet[id] {
                let leg = bones.legs[i], foot = m.feet[i], out1 = leg.isLeft ? 1.0 : -1, yaw = Quatd(axis: Self.up, angleDegrees: foot.yaw)
                let ball = rest(leg.toes) + SIMD3(foot.ball.x * out1, foot.ball.y, foot.ball.z) * size
                let turnFoot = yaw * Quatd(axis: Self.side, angleDegrees: foot.pitch)
                let end = ball + turnFoot.rotate(rest(leg.foot) - rest(leg.toes))
                if id == leg.blade {
                    // The shoulder blade swings along with the leg, which is what makes the step of an animal so long.
                    let line = chest.inverse.rotate(end - here), home = rest(leg.foot) - rest(id)
                    let swing = (atan2(line.z, -line.y) - atan2(home.z, -home.y)) * 180 / .pi
                    turned[id] = chest * Quatd(axis: Self.side, angleDegrees: -min(max(swing * 0.42, -20), 20))
                } else if id == leg.upper {
                    let goal = rig.ikConstraints.last { $0.endEffectorJointID == leg.foot && $0.weight > 0 }
                    let pole = (goal?.poleTargetPosition).map(own) ?? rest(id) + Self.forward * size * (leg.isFront ? -5 : 5)
                    let solver = LimbSolver(root: rest(id), middle: rest(leg.lower), end: rest(leg.foot), side: Self.side, up: Self.up, forward: Self.forward)
                    let aim = aims ? here + (leg.isFront ? chest : hips).rotate(pole - rest(id)) : pole, limb = solver.solve(from: here, to: end, pole: (pole, aim))
                    poles[leg.foot] = aim
                    // How far the trunk has to come down before this foot is in reach.
                    let long = (simd_distance(rest(id), rest(leg.lower)) + simd_distance(rest(leg.lower), rest(leg.foot))) * 0.995, flat = end - here
                    out.lack[i] = (-flat.y - max(0, long * long - flat.x * flat.x - flat.z * flat.z).squareRoot()) / size
                    turned[leg.upper] = limb.upper
                    turned[leg.lower] = limb.lower
                    turned[leg.foot] = turnFoot
                    turned[leg.toes] = yaw * Quatd(axis: Self.side, angleDegrees: foot.toes)
                    goals[leg.foot] = limb.end
                }
            }
            let now = turned[id] ?? over
            turned[id] = now
            let turned1 = now * (turns[id] ?? .identity), base = parent.map { over * (turns[$0] ?? .identity) } ?? bones.facing.inverse
            var local = bone.restLocalTransform
            local.rotation = (base.inverse * turned1).normalized() ?? local.rotation
            if id == bones.hips { local.translation = self.out(start) }
            if id == bones.hips || local.rotation.angularDistanceRadians(to: bone.restLocalTransform.rotation) > 1e-7 { out.change.bones[id] = local }
        }
        for goal in rig.ikConstraints where goal.weight > 0 {
            out.change.goals[goal.id] = goals[goal.endEffectorJointID].map(self.out)
            if aims { out.change.poles[goal.id] = poles[goal.endEffectorJointID].map(self.out) }
        }
        return out
    }
}

/// Numbers for one way of going. Lengths are shares of the height of the hips.
private struct Footfall {
    /// Ground covered by one full cycle, and how fast. A speed of one covers a leg in the time a leg takes to swing.
    var stride: Double, pace: Double
    /// When each foot comes down: left hind, left front, right hind, right front.
    var beat: [Double]
    var hind: Swing, front: Swing
    /// How the trunk goes up and down, rocks and sways.
    var bob: (size: Double, high: Double, times: Double), rock: (size: Double, at: Double), sway: Double, tilt: Double, yaw: Double
    /// How the back arches and stretches, and when it is most arched.
    var arch: (size: Double, at: Double), curve: Double
    var neck: Double, nod: (size: Double, low: Double, times: Double)
    var tail: Double, tailSway: Double, tailBounce: Double, ears: Double

    struct Swing {
        /// The share of a cycle that a foot stands, and where the middle of its step is.
        var stance: Double, middle: Double
        /// The lean of the foot as it lands and as it leaves, and the most it folds in the air.
        var strike: Double, push: Double, fold: Double, foldAt: Double
        var lift: Double, liftAt: Double, curl: Double
        /// How far the toes roll over their tip before they leave.
        var roll: Double
    }

    static func walk(paws: Bool) -> Footfall {
        Footfall(stride: paws ? 1.50 : 1.36, pace: paws ? 0.46 : 0.42, beat: [0, 0.25, 0.5, 0.75],
             hind: .init(stance: 0.63, middle: 0.02, strike: -13, push: 30, fold: 42, foldAt: 0.32, lift: 0.06, liftAt: 0.42, curl: 26, roll: 32),
             front: .init(stance: 0.62, middle: 0.00, strike: -17, push: 34, fold: paws ? 60 : 64, foldAt: 0.38, lift: 0.075, liftAt: 0.44, curl: 34, roll: 34),
             bob: (0.008, 0.36, 2), rock: (1.1, 0.12), sway: 0.016, tilt: 2.2, yaw: 2.0, arch: (1.2, 0.1), curve: 4.0,
             neck: 5, nod: (3.6, 0.80, 2), tail: 0, tailSway: 6, tailBounce: 2, ears: 6)
    }

    /// Two diagonal pairs of legs, with a short moment in the air after each.
    static func trot(paws: Bool) -> Footfall {
        Footfall(stride: 2.05, pace: paws ? 1.05 : 1.08, beat: [0, 0.5, 0.5, 0],
             hind: .init(stance: 0.41, middle: 0.00, strike: -12, push: 38, fold: 62, foldAt: 0.32, lift: 0.13, liftAt: 0.42, curl: 34, roll: 36),
             front: .init(stance: 0.40, middle: 0.02, strike: -18, push: 38, fold: paws ? 80 : 92, foldAt: 0.38, lift: 0.17, liftAt: 0.46, curl: 40, roll: 36),
             bob: (0.026, 0.455, 2), rock: (0.8, 0.2), sway: 0.006, tilt: 1.5, yaw: 2.0, arch: (1.5, 0.2), curve: 3.0,
             neck: -2, nod: (1.5, 0.22, 2), tail: 12, tailSway: 4, tailBounce: 4, ears: 10)
    }

    /// A gallop. Paws fly twice in each stride, once stretched and once gathered, with a back that bends and stretches. Hooves fly once, with a steady back.
    static func run(paws: Bool) -> Footfall {
        Footfall(stride: paws ? 3.9 : 3.6, pace: paws ? 2.25 : 2.35, beat: paws ? [0, 0.56, 0.11, 0.44] : [0, 0.34, 0.13, 0.49],
             hind: .init(stance: paws ? 0.20 : 0.21, middle: paws ? 0.10 : 0.05, strike: -18, push: 46, fold: 66, foldAt: 0.28, lift: 0.17, liftAt: 0.40, curl: 40, roll: 38),
             front: .init(stance: paws ? 0.19 : 0.20, middle: -0.05, strike: -30, push: 50, fold: 100, foldAt: 0.36, lift: 0.21, liftAt: 0.46, curl: 42, roll: 38),
             bob: (paws ? 0.045 : 0.050, 0.90, 1), rock: (paws ? 5 : 5.5, 0.62), sway: 0, tilt: 1.0, yaw: 1.0, arch: paws ? (17, 0.93) : (6, 0.93), curve: 1.5,
             neck: paws ? 6 : 13, nod: (paws ? 4 : 7, 0.60, 1), tail: paws ? 26 : 38, tailSway: 3, tailBounce: 8, ears: 34)
    }
}

public extension AnimalBones {
    /// Works a move out for this animal. `speed` makes it slower or faster: 1 is the natural pace of these legs.
    func motion(_ move: AnimalMove, speed: Double = 1, fps: Int = 30) throws -> AnimalMotion {
        guard (0.25...3).contains(speed) else { throw PolyCoreError.invalidOperation("The speed of a move goes from 0.25 to 3.") }
        guard (12...TimeClock.maxFPS).contains(fps) else { throw PolyCoreError.invalidOperation("Use 12 to \(TimeClock.maxFPS) frames per second.") }
        let mover = try AnimalMover(self)
        // A paw lies long on the floor, and a hoof stands steep.
        let toe = mover.toe(legs[0]), paws = -toe.y < toe.z * 0.9
        switch move {
        case .idle: return idle(speed, mover, fps)
        case .walk: return gait(move, .walk(paws: paws), speed, mover, fps)
        case .trot: return gait(move, .trot(paws: paws), speed, mover, fps)
        case .run: return gait(move, .run(paws: paws), speed, mover, fps)
        case .turnLeft, .turnRight: return turn(move, .walk(paws: paws), speed, mover, fps)
        }
    }

    /// A little lower than at rest, so that no leg stands stiff.
    private var restSink: Double { 0.012 }

    private func idle(_ speed: Double, _ mover: AnimalMover, _ fps: Int) -> AnimalMotion {
        // Bigger animals breathe more slowly.
        let seconds = 4.0 * min(max((size / 0.45).squareRoot(), 0.8), 1.5) / speed, frames = max(24, Int((seconds * Double(fps)).rounded()))
        func bump(_ t: Double, _ at: Double, _ wide: Double) -> Double { let d = abs(t - at) / wide; return d < 1 ? (1 + cos(.pi * d)) / 2 : 0 }
        let poses = (0..<frames).map { frame -> (frame: Int, change: PoseChange) in
            let t = Double(frame) / Double(frames), breath = cos(4 * .pi * t), slow = sin(2 * .pi * t), look = bump(t, 0.30, 0.24) - 0.7 * bump(t, 0.78, 0.18)
            var m = Stance()
            m.trunk = [0.010 * slow, -restSink - 0.004 * breath, 0]
            m.turn = [0, 0, 0.7 * slow]
            m.bend = [0.7 * breath, 1.5 * look, 0]
            m.neck = [1.4 * breath - 3 * bump(t, 0.32, 0.26), 9 * look, 0]
            m.head = [-0.8 * breath + 2 * slow, 11 * look, 3 * look]
            m.tail = (0..<3).map { [0, 7 * sin(4 * .pi * (t - 0.05 * Double($0))) * (0.4 + 0.6 * bump(t, 0.55, 0.45)), 0] }
            m.ears = [22 * bump(t, 0.55, 0.05), 22 * bump(t, 0.62, 0.05)]
            return (frame, mover.place(m).change)
        }
        return AnimalMotion(move: .idle, fps: fps, frames: frames, speed: 0, turn: 0, poses: poses)
    }

    /// A quarter turn on the spot. Every foot stands still until it is its turn to step around, so the clip turns the animal by itself.
    private func turn(_ move: AnimalMove, _ g: Footfall, _ speed: Double, _ mover: AnimalMover, _ fps: Int) -> AnimalMotion {
        let rounds = 3, all = move == .turnLeft ? 90.0 : -90.0, out = move == .turnLeft ? 1.0 : -1
        let cycle = g.stride * size / (g.pace * speed * (9.81 * size).squareRoot()) * 0.82, swing = 0.30
        // The first foot lifts after a moment, and the last one is down a moment before the end.
        let start = 0.12, span = start + Double(rounds) - 0.25 + swing + 0.15, frames = Int((span * cycle * Double(fps)).rounded())
        func heading(_ x: Double) -> Double { all * ease((x - 0.05) / (span - 0.20)) }
        // The front goes first to the side of the turn.
        let turnOrder = move == .turnLeft ? [2, 1, 0, 3] : [0, 3, 2, 1]
        func foot(_ x: Double, _ index: Int) -> Stance.Foot {
            let leg = legs[index], first = start + 0.25 * Double(turnOrder[index]), home = mover.rest(leg.toes)
            /// Where this foot points after so many steps.
            func aim(_ step: Int) -> Double {
                guard step > 0 else { return 0 }
                guard step < rounds else { return all }
                let down = first + Double(step - 1) + swing, up = first + Double(step)
                return heading((down + up) / 2)
            }
            let step = min(max(Int((x - first).rounded(.down)), 0), rounds - 1), k = min(max((x - first - Double(step)) / swing, 0), 1)
            let yaw = aim(step) + (aim(step + 1) - aim(step)) * ease(k), spot = Quatd(axis: [0, 1, 0], angleDegrees: yaw).rotate(home - mover.middle) + mover.middle
            var f = Stance.Foot(ball: (spot - home) / size)
            f.ball.x *= leg.isLeft ? 1 : -1
            let up = sin(.pi * k), high = up * up
            f.ball.y = 0.09 * high
            f.pitch = (leg.isFront ? 46 : 26) * high
            f.toes = 24 * high
            f.yaw = yaw
            return f
        }
        let poses = (0...frames).map { frame -> (frame: Int, change: PoseChange) in
            let x = Double(frame) / Double(frames) * span, busy = ease(x / 0.8) * ease((span - x) / 0.8)
            var m = Stance()
            m.trunk = [0, -restSink - 0.022 * busy + 0.006 * busy * cos(4 * .pi * x), 0]
            m.turn = [0, heading(x), -1.5 * out * busy]
            m.bend = [0, 9 * out * busy, 0]
            m.neck = [3 * busy, 13 * out * busy, 0]
            m.head = [-2 * busy, 10 * out * busy, 0]
            m.tail = (0..<3).map { [0, -7 * out * busy + 3 * sin(2 * .pi * (x - 0.1 * Double($0))) * busy, 0] }
            m.feet = legs.indices.map { foot(x, $0) }
            return (frame, mover.place(m, aims: true).change)
        }
        return AnimalMotion(move: move, fps: fps, frames: frames, speed: 0, turn: all, poses: poses)
    }

    private func gait(_ move: AnimalMove, _ g: Footfall, _ speed: Double, _ mover: AnimalMover, _ fps: Int) -> AnimalMotion {
        let stride = g.stride * min(speed.squareRoot(), 1.25), pace = g.pace * speed * (9.81 * size).squareRoot()
        let frames = max(8, Int((stride * size / pace * Double(fps)).rounded()))

        func foot(_ phase: Double, _ leg: Leg) -> Stance.Foot {
            let s = leg.isFront ? g.front : g.hind, u = phase - phase.rounded(.down), half = stride * s.stance / 2, rollFrom = s.stance * 0.80
            func roll(_ u: Double) -> Double { s.roll * ease((u - rollFrom) / (s.stance - rollFrom + 0.03)) }
            func pitch(_ u: Double) -> Double {
                if u < s.stance { let k = u / s.stance; return s.strike + (s.push - s.strike) * (0.55 * k + 0.45 * k * k * k) }
                let k = (u - s.stance) / (1 - s.stance)
                return k < s.foldAt ? s.push + (s.fold - s.push) * sin(.pi / 2 * k / s.foldAt) : s.strike + (s.fold - s.strike) * (1 - ease((k - s.foldAt) / (0.97 - s.foldAt)))
            }
            func ground(_ u: Double) -> SIMD3<Double> { [0, 0, s.middle + half - stride * u] + mover.rolled(roll(u), leg) }
            var f = Stance.Foot(ball: .zero, pitch: pitch(u))
            if u < s.stance { f.ball = ground(u); f.toes = roll(u); return f }
            // The foot leaves as the ground carried it and lands the same way, so nothing jerks.
            let k = (u - s.stance) / (1 - s.stance), dt = 0.002, span = 1 - s.stance, k2 = k * k, k3 = k2 * k
            let a = ground(s.stance - 1e-9), va = (a - ground(s.stance - dt)) / dt * span, b = ground(0), vb = (ground(dt) - b) / dt * span
            // In a long stride it would trail out of reach that way, so it slows down sooner.
            func coast(_ k: Double, _ speed: SIMD3<Double>) -> SIMD3<Double> {
                let most = 0.45, wide = min(1, most / max(abs(speed.z) * 4 / 27, 1e-9)), left = 1 - k / wide
                return left > 0 ? speed * (k * left * left) : .zero
            }
            f.ball = a * (2 * k3 - 3 * k2 + 1) + b * (3 * k2 - 2 * k3) + coast(k, va) - coast(1 - k, vb)
            // It leaves the floor quickly and comes down softly.
            func rise(_ t: Double, _ quick: Double) -> Double { (1 - quick) * ease(t) + quick * sin(.pi / 2 * t) }
            f.ball.y += s.lift * (k < s.liftAt ? rise(k / s.liftAt, 0.6) : rise((1 - k) / (1 - s.liftAt), 0.1))
            let leaving = roll(s.stance - 1e-9)
            f.toes = k < 0.30 ? leaving + (leaving + s.curl - leaving) * ease(k / 0.30) : (leaving + s.curl) * (1 - ease((k - 0.30) / 0.62))
            // The toes never scrape.
            let tip = mover.toe(leg), low = f.ball.y + (Quatd(axis: [1, 0, 0], angleDegrees: f.toes).rotate(tip).y - tip.y) / size, room = 0.022 * sin(.pi * k)
            if low < room { f.ball.y += room - low }
            return f
        }
        func wave(_ t: Double, _ peak: Double) -> Double { cos(2 * .pi * (t - peak)) }
        func moment(_ t: Double, _ drop: (hind: Double, front: Double)) -> Stance {
            var m = Stance()
            m.feet = legs.enumerated().map { foot(t - g.beat[$0.offset], $0.element) }
            let long = simd_distance(mover.rest(legs[0].upper), mover.rest(legs[1].upper)) / size
            m.trunk = [g.sway * wave(t, g.hind.stance / 2), -(drop.hind + drop.front) / 2 + g.bob.size * cos(2 * .pi * g.bob.times * (t - g.bob.high)), 0]
            m.turn = [atan2(drop.front - drop.hind, long) * 180 / .pi + g.rock.size * wave(g.bob.times * t, g.bob.times * g.rock.at), g.yaw * wave(t, 0.02), g.tilt * wave(t, g.hind.stance / 2)]
            m.bend = [g.arch.size * wave(g.bob.times * t, g.bob.times * g.arch.at), g.curve * wave(t, 0.52), -g.tilt * 1.5 * wave(t, g.hind.stance / 2 + 0.12)]
            m.neck = [g.neck + g.nod.size * cos(2 * .pi * g.nod.times * (t - g.nod.low)) - m.turn.x - m.bend.x / 2, -(m.turn.y + m.bend.y / 2) * 0.9, -(m.turn.z + m.bend.z / 2) * 0.7]
            m.head = [-g.neck * 0.6 - g.nod.size * 0.75 * cos(2 * .pi * g.nod.times * (t - g.nod.low - 0.05)), 0, -(m.turn.z + m.bend.z / 2) * 0.3]
            m.tail = (0..<3).map { i in [-g.tail / 3 + g.tailBounce * cos(2 * .pi * g.bob.times * (t - g.bob.high - 0.10 * Double(i + 1))), g.tailSway * wave(t, 0.30 + 0.11 * Double(i)), 0] }
            m.ears = [g.ears, g.ears]
            return m
        }
        // The trunk rides just low enough for every foot that stands.
        var drop = (hind: 0.0, front: 0.0)
        for _ in 0..<6 {
            var need = (hind: -1.0, front: -1.0)
            for i in 0..<48 {
                let t = Double(i) / 48, lack = mover.place(moment(t, drop)).lack
                for (k, leg) in legs.enumerated() {
                    if leg.isFront { need.front = max(need.front, lack[k]) } else { need.hind = max(need.hind, lack[k]) }
                }
            }
            drop.hind = max(0.004, drop.hind + need.hind)
            drop.front = max(0.004, drop.front + need.front)
        }
        let poses = (0..<frames).map { (frame: $0, change: mover.place(moment(Double($0) / Double(frames), drop)).change) }
        return AnimalMotion(move: move, fps: fps, frames: frames, speed: stride * size / (Double(frames) / Double(fps)), turn: 0, poses: poses)
    }
}

public extension StandingBody {
    /// A four-legged animal, for the motion check.
    init(_ animal: AnimalBones) {
        let chest = animal.chest, hips = animal.hips
        self.init(legs: animal.legs.map { .init(name: $0.name, bones: [$0.foot, $0.toes]) }, hips: hips, forward: animal.facing.rotate([0, 0, 1]), floor: animal.place.y, legLength: animal.size,
                  balance: { place in place(hips) * 0.45 + place(chest) * 0.55 })
    }
}
