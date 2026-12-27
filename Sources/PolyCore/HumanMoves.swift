import Foundation
import simd

/// Ready moves for any human armature. Nothing here is a stored clip: each move is worked out from the legs, arms and
/// feet of the body at hand, so a short figure takes short, quick steps, and a planted foot keeps pace with the ground.
public enum HumanMove: String, Sendable, CaseIterable, Codable, Identifiable {
    case idle, walk, run, jump, attack, frontFlip, backFlip, sideFlip
    case wave, nod, shakeHead, point, cheer, sitDown, talk, dance
    case swordReady, swordSlash, twoHandReady, twoHandChop
    case bowReady, bowShot, staffReady, staffStrike
    case shoulderCarry, carryWalk
    case rifleReady, rifleAim, rifleFire, rifleReload, rifleRun
    case pistolReady, pistolAim, pistolFire, pistolReload, pistolRun
    public var id: String { rawValue }
    /// “backFlip” becomes “Back Flip”.
    public var title: String { rawValue.reduce(into: "") { $0 += $1.isUppercase ? " \($1)" : $0.isEmpty ? $1.uppercased() : String($1) } }
    /// What a new character gets when nothing else is asked for.
    public static let basic: [HumanMove] = [.idle, .walk, .run, .jump, .attack]
    public var isCarry: Bool { self == .shoulderCarry || self == .carryWalk }
    /// Everyday gestures with empty hands.
    public static let friendly: [HumanMove] = [.wave, .nod, .shakeHead, .point, .cheer, .sitDown, .talk, .dance]
    /// The move that an everyday word asks for, such as “hello”, “sit” or “dancing”.
    public init?(word: String) {
        let plain = word.lowercased().filter(\.isLetter)
        if let own = Self.allCases.first(where: { $0.rawValue.lowercased() == plain }) { self = own; return }
        guard let found = Self.words.first(where: { $0.value.contains(plain) }) else { return nil }
        self = found.key
    }
    private static let words: [HumanMove: Set<String>] = [
        .wave: ["waving", "wavehello", "hello", "hi", "greet", "greeting", "goodbye", "bye"], .nod: ["nodding", "yes", "agree", "nodhead", "nodyes"],
        .shakeHead: ["shakethehead", "headshake", "shakinghead", "no", "disagree", "sayno"], .point: ["pointing", "pointat", "pointforward"],
        .cheer: ["cheering", "celebrate", "celebrating", "hooray", "victory"], .sitDown: ["sit", "sitting", "takeaseat"],
        .talk: ["talking", "speak", "speaking", "chat", "explain", "gesture", "talkwithhands", "talkwiththehands"], .dance: ["dancing"],
        .idle: ["stand", "standing"], .walk: ["walking"], .run: ["running"], .jump: ["jumping"]
    ]
    public var isFlip: Bool { self == .frontFlip || self == .backFlip || self == .sideFlip }
    public var loops: Bool { [.idle, .walk, .run, .talk, .dance, .swordReady, .twoHandReady, .bowReady, .staffReady, .shoulderCarry, .carryWalk, .rifleReady, .rifleAim, .rifleRun, .pistolReady, .pistolAim, .pistolRun].contains(self) }
    /// The moves that hold something, and in how many hands.
    public var handsOnWeapon: Int {
        switch self {
        case .swordReady, .swordSlash, .bowReady, .bowShot, .shoulderCarry, .carryWalk: 1
        case .twoHandReady, .twoHandChop, .staffReady, .staffStrike: 2
        case .pistolRun: 1
        default: gun == nil ? 0 : 2
        }
    }
    /// A bow is held in the left hand, and everything else in the right one.
    public var isBow: Bool { self == .bowReady || self == .bowShot }
    /// The gun that a move holds.
    public var gun: HumanGun? {
        switch self {
        case .rifleReady, .rifleAim, .rifleFire, .rifleReload, .rifleRun: .rifle
        case .pistolReady, .pistolAim, .pistolFire, .pistolReload, .pistolRun: .pistol
        default: nil
        }
    }

    public enum Style: String, Sendable, CaseIterable, Codable, Identifiable {
        case natural, bouncy, heavy
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }
}

/// One move, worked out for one body.
public struct HumanMotion: Sendable {
    public let move: HumanMove
    public let fps: Int
    /// The frames of the clip. A loop starts again at this frame.
    public let frames: Int
    /// How fast the ground passes below the feet, in meters per second. The game moves the character at this speed.
    public let speed: Double
    /// The frame in which an attack lands or an arrow flies off.
    public let hitFrame: Int?
    /// How high a jump lifts the body, in meters.
    public let height: Double?
    public let poses: [(frame: Int, change: PoseChange)]
    /// For a move that sits down: how high the seat has to be, and how far its middle lies behind where the figure stood, in meters.
    public var seat: (height: Double, behind: Double)?
    /// Where the moving parts of a gun are, one for each pose. Empty for moves without a gun.
    public var gun: [HumanGun.Parts] = []
}

/// What a move says about one moment, in units of the body. Angles are in degrees.
struct Moment {
    /// Left, up and forward of where the hips rest, in leg lengths.
    var hips = SIMD3<Double>.zero
    /// Lean forward, turn to the left, and tilt that lifts the left side.
    var hipTurn = SIMD3<Double>.zero, chestTurn = SIMD3<Double>.zero, headTurn = SIMD3<Double>.zero
    /// Left foot, then right.
    var feet = [Step(), Step()]
    /// From the shoulder to the wrist in arm lengths: outward, up and forward. Left, then right.
    var hands = [SIMD3<Double>(0.12, -0.95, 0.05), SIMD3<Double>(0.12, -0.95, 0.05)]

    /// Where a held blade points: to the left, up and forward. Zero leaves the hand as the forearm carries it. Left, then right.
    var blades = [SIMD3<Double>.zero, SIMD3<Double>.zero]
    /// How far each hand is closed, from 0 to 1.
    var grips = [0.0, 0.0]
    /// Above zero the left hand holds the same handle, this far behind the right one, in arm lengths.
    var handle = 0.0
    /// How far each elbow is lifted out and back, from 0 to 1, as when a bow is drawn.
    var elbows = [0.0, 0.0]
    /// Override either elbow while the other can still follow the gait.
    var armPoles: (left: SIMD3<Double>?, right: SIMD3<Double>?) = (nil, nil)
    /// Where the barrel of a gun in the right hand points: to the left, up and forward. Zero means there is no gun.
    var barrel = SIMD3<Double>.zero
    /// How far the gun leans over to the left, in degrees.
    var cant = 0.0
    /// The left hand holds this spot of the gun, from the grip to the left, up and along the barrel, in arm lengths. At 0 it goes its own way.
    var support = 0.0, spot = SIMD3<Double>.zero
    /// Where an empty hand points its fingers and turns its palm: outward, up and forward. Zero leaves the hand as the forearm carries it. Left, then right.
    var fingers = [SIMD3<Double>.zero, SIMD3<Double>.zero], palms = [SIMD3<Double>.zero, SIMD3<Double>.zero]
    /// Where an elbow points: outward, up and forward. Zero leaves it to the arm.
    var bends = [SIMD3<Double>.zero, SIMD3<Double>.zero]
    /// How far an empty hand spreads open, and how far it points with the index finger, from 0 to 1.
    var opens = [0.0, 0.0], points = [0.0, 0.0]

    struct Step {
        /// Where the ankle is, measured from where it rests, in leg lengths: outward, up and forward.
        var ankle = SIMD3<Double>.zero
        /// Above zero the heel is up, below zero the toes are.
        var pitch = 0.0
        /// How much of the pitch the toes undo, so that they stay on the floor.
        var toesFlat = 1.0
        /// How far the toes point outward, in degrees.
        var out = 0.0
    }

    /// All numbers in one row, for running smoothly from one moment to the next.
    var numbers: [Double] {
        get {
            func three(_ v: SIMD3<Double>) -> [Double] { [v.x, v.y, v.z] }
            return three(hips) + three(hipTurn) + three(chestTurn) + three(headTurn)
                + feet.flatMap { three($0.ankle) + [$0.pitch, $0.toesFlat, $0.out] } + hands.flatMap(three) + blades.flatMap(three) + grips + [handle] + elbows
                + three(barrel) + [cant, support] + three(spot)
                + fingers.flatMap(three) + palms.flatMap(three) + bends.flatMap(three) + opens + points
        }
        set {
            var at = 0
            func one() -> Double { at += 1; return newValue[at - 1] }
            func three() -> SIMD3<Double> { let x = one(), y = one(), z = one(); return [x, y, z] }
            hips = three(); hipTurn = three(); chestTurn = three(); headTurn = three()
            for i in 0..<2 { feet[i].ankle = three(); feet[i].pitch = one(); feet[i].toesFlat = one(); feet[i].out = one() }
            for i in 0..<2 { hands[i] = three() }
            for i in 0..<2 { blades[i] = three() }
            for i in 0..<2 { grips[i] = one() }
            handle = one()
            for i in 0..<2 { elbows[i] = one() }
            barrel = three(); cant = one(); support = one(); spot = three()
            for i in 0..<2 { fingers[i] = three() }
            for i in 0..<2 { palms[i] = three() }
            for i in 0..<2 { bends[i] = three() }
            for i in 0..<2 { opens[i] = one() }
            for i in 0..<2 { points[i] = one() }
        }
    }
}

/// Places the bones of one body for a moment.
struct Mover {
    let body: HumanBones, size: BodyMeasure
    /// Knees and elbows get keys for where they point. Needed when a body turns over or lifts its arms high.
    var aims = false
    private let order: [Int], places: [JointID: SIMD3<Double>], turns: [JointID: Quatd]

    init(_ body: HumanBones, _ size: BodyMeasure) throws {
        self.body = body
        self.size = size
        order = try body.skeleton.jointOrder()
        let worlds = body.skeleton.restWorldMatrices()
        places = worlds.mapValues { $0.transformPoint(.zero) }
        turns = worlds.mapValues { m in
            func unit(_ c: SIMD4<Double>) -> SIMD3<Double> { SIMD3(c.x, c.y, c.z).normalized() ?? .zero }
            return Quatd.fromRotationMatrix(simd_double3x3(columns: (unit(m.columns.0), unit(m.columns.1), unit(m.columns.2))))
        }
    }

    func rest(_ id: JointID) -> SIMD3<Double> { places[id] ?? .zero }
    /// The body's own directions in the world.
    func world(_ v: SIMD3<Double>) -> SIMD3<Double> { body.side * v.x + body.up * v.y + body.forward * v.z }
    /// Lean, then turn, then tilt, in degrees.
    func turn(_ v: SIMD3<Double>) -> Quatd {
        Quatd(axis: body.up, angleDegrees: v.y) * Quatd(axis: body.forward, angleDegrees: v.z) * Quatd(axis: body.side, angleDegrees: v.x)
    }

    /// The ankle, in the units of `Moment.Step`, when the shoe rolls on its heel or on its ball while that point stays where it is.
    func rolled(_ pitch: Double, isLeft: Bool) -> SIMD3<Double> {
        let side = body.side(isLeft: isLeft), ankle = rest(side.foot), pivot: SIMD3<Double>
        if pitch < 0 {
            var heel = ankle - body.forward * size.heel
            heel.y = size.floor
            pivot = heel
        } else if let toes = side.toes { pivot = rest(toes) }
        else { var ball = ankle + body.forward * size.toe * 0.6; ball.y = size.floor; pivot = ball }
        let moved = pivot + Quatd(axis: body.side, angleDegrees: pitch).rotate(ankle - pivot) - ankle
        return [0, simd_dot(moved, body.up), simd_dot(moved, body.forward)] / size.leg
    }

    /// The lowest point of a shoe above the floor, in leg lengths.
    func soleHeight(_ step: Moment.Step, isLeft: Bool) -> Double {
        let side = body.side(isLeft: isLeft), ankle = rest(side.foot), now = ankle + body.up * step.ankle.y * size.leg
        let turn = Quatd(axis: body.side, angleDegrees: step.pitch), tip = Quatd(axis: body.side, angleDegrees: step.pitch * (1 - step.toesFlat))
        func point(_ z: Double) -> SIMD3<Double> { var p = ankle + body.forward * z; p.y = size.floor; return p }
        var low = (now + turn.rotate(point(-size.heel) - ankle)).y
        if let toes = side.toes {
            let ball = rest(toes), joint = now + turn.rotate(ball - ankle)
            var under = ball
            under.y = size.floor
            low = min(low, (joint + turn.rotate(under - ball)).y, (joint + tip.rotate(point(size.toe) - ball)).y)
        } else { low = min(low, (now + turn.rotate(point(size.toe) - ankle)).y) }
        return (low - size.floor) / size.leg
    }

    /// How far the hips have to come down before both feet are in reach, in leg lengths. Below zero there is room.
    func lack(_ m: Moment, reach: Double = 0.996) -> Double {
        var most = -Double.infinity
        for (i, isLeft) in [(0, true), (1, false)] {
            let hip = hipJoint(m, isLeft), ankle = self.ankle(m.feet[i], isLeft), flat = ankle - hip, long = size.leg * reach
            let across = flat.x * flat.x + flat.z * flat.z
            most = max(most, (hip.y - ankle.y) - max(0, long * long - across).squareRoot())
        }
        return most / size.leg
    }

    private func hipJoint(_ m: Moment, _ isLeft: Bool) -> SIMD3<Double> {
        let hips = rest(body.hips)
        return hips + world(m.hips) * size.leg + turn(m.hipTurn).rotate(rest(body.side(isLeft: isLeft).thigh) - hips)
    }

    private func ankle(_ step: Moment.Step, _ isLeft: Bool) -> SIMD3<Double> {
        rest(body.side(isLeft: isLeft).foot) + world([isLeft ? step.ankle.x : -step.ankle.x, step.ankle.y, step.ankle.z]) * size.leg
    }

    /// Where a limb bends to at rest.
    private func pole(_ end: JointID, _ fallback: SIMD3<Double>) -> SIMD3<Double> {
        body.skeleton.ikConstraints.last { $0.endEffectorJointID == end && $0.weight > 0 && $0.chainLength == 2 }?.poleTargetPosition ?? fallback
    }

    /// Where an elbow points when the hand goes in this direction: back for a hanging arm, down for a hand in front, forward for a hand held high.
    /// It always stands off the arm, so an elbow never has to snap over.
    private func elbow(_ reach: SIMD3<Double>, out: Double) -> SIMD3<Double> {
        let way = reach.normalized() ?? -body.up, up = simd_dot(way, body.up), front = simd_dot(way, body.forward)
        // A little outward and down in all cases, which is where the elbow passes when the hand comes close to the shoulder.
        return body.up * (-front - 0.25) + body.forward * up + body.side * out * 0.4
    }

    /// Turns that carry a limb from rest so that it ends at `goal`, bent toward the pole as the armature's own IK does.
    private func limb(_ a: JointID, _ b: JointID, _ c: JointID, from root: SIMD3<Double>, to goal: SIMD3<Double>, pole: (rest: SIMD3<Double>, now: SIMD3<Double>))
        -> (upper: Quatd, lower: Quatd, end: SIMD3<Double>) {
        LimbSolver(root: rest(a), middle: rest(b), end: rest(c), side: body.side, up: body.up, forward: body.forward).solve(from: root, to: goal, pole: pole)
    }

    func change(_ m: Moment) -> PoseChange { pose(m).change }

    /// How a closed hand holds a handle at rest: which way the fingers, the palm and the thumb point, and where the middle of the handle is.
    func hold(isLeft: Bool) -> (fingers: SIMD3<Double>, palm: SIMD3<Double>, thumb: SIMD3<Double>, middle: SIMD3<Double>) {
        let s = body.side(isLeft: isLeft), wrist = rest(s.hand)
        let fingers = (wrist - rest(s.forearm)).normalized() ?? body.side
        let thumb = (body.forward - fingers * simd_dot(body.forward, fingers)).normalized() ?? body.up
        var palm = simd_cross(thumb, fingers)
        if simd_dot(palm, body.up) > 0 { palm = -palm }
        return (fingers, palm, thumb, wrist + fingers * size.hand * 0.40 + palm * size.hand * 0.20)
    }

    /// The bones for a moment, and where each joint is then.
    func pose(_ m: Moment) -> (change: PoseChange, places: [JointID: SIMD3<Double>]) {
        if m.barrel != .zero { let p = withGun(m); return (p.change, p.places) }
        guard m.handle > 0.01 else { let p = place(m, left: nil); return (p.change, p.places) }
        // The left hand goes where the right hand has the handle. Its own turn moves its wrist, so it takes a few looks.
        // When that is out of reach, the handle comes closer.
        var m = m, made = place(m, left: nil), wrist: SIMD3<Double>?
        let own = hold(isLeft: true), other = hold(isLeft: false)
        for round in 0..<64 {
            let r = made.turns[body.right.hand] ?? .identity, l = made.turns[body.left.hand] ?? .identity
            let grip = (made.places[body.right.hand] ?? .zero) + r.rotate(other.middle - rest(body.right.hand)) - r.rotate(other.thumb) * m.handle * size.arm
            var next = grip - l.rotate(own.middle - rest(body.left.hand))
            if round >= 8, let last = wrist {
                // Most settle by now. The others swing between two places, and half steps bring them to rest.
                if simd_distance(next, last) < size.arm * 1e-3 { break }
                next = last + (next - last) * (round < 20 ? 0.5 : 0.2)
            }
            wrist = next
            if let goal = wrist, let shoulder = made.places[body.left.upperArm] {
                let way = goal - shoulder, over = simd_length(way) - size.arm * 0.97
                if over > 0 {
                    let pull = simd_normalize(way) * (-over / size.arm)
                    m.hands[1] += [-simd_dot(pull, body.side), simd_dot(pull, body.up), simd_dot(pull, body.forward)]
                    wrist = goal - simd_normalize(way) * over
                }
            }
            made = place(m, left: wrist)
        }
        return (made.change, made.places)
    }

    /// How forearm and hand turn when the moment says where the fingers and the palm of an empty hand point. The wrist bends as far as a wrist can, and
    /// the forearm takes half of the roll.
    private func emptyHand(_ m: Moment, _ i: Int, _ out: Double, _ lower: Quatd, _ hold: (fingers: SIMD3<Double>, palm: SIMD3<Double>, thumb: SIMD3<Double>, middle: SIMD3<Double>)) -> (forearm: Quatd, hand: Quatd)? {
        func way(_ v: SIMD3<Double>) -> SIMD3<Double> { world([v.x * out, v.y, v.z]) }
        guard var ahead = way(m.fingers[i]).normalized(), let palm = way(m.palms[i]).normalized() else { return nil }
        let share = ease(simd_length(m.fingers[i]) / 0.9), along = lower.rotate(hold.fingers), bend = acos(min(max(simd_dot(along, ahead), -1), 1)) * 180 / .pi
        if bend > 60, let axis = simd_cross(along, ahead).normalized() { ahead = Quatd(axis: axis, angleDegrees: 60).rotate(along) }
        guard let flat = (palm - ahead * simd_dot(palm, ahead)).normalized(), let own = (hold.palm - hold.fingers * simd_dot(hold.palm, hold.fingers)).normalized() else { return nil }
        func frame(_ x: SIMD3<Double>, _ y: SIMD3<Double>) -> simd_double3x3 { simd_double3x3(columns: (x, y, simd_cross(x, y))) }
        let full = Quatd.fromRotationMatrix(frame(ahead, flat) * frame(hold.fingers, own).transpose), hand = Quatd.slerp(lower, full, t: share)
        let before = lower.rotate(own), after = hand.rotate(own), level = (after - along * simd_dot(after, along)).normalized() ?? before
        let roll = atan2(simd_dot(simd_cross(before, level), along), simd_dot(before, level)) * 180 / .pi
        return (Quatd(axis: along, angleDegrees: roll / 2) * lower, hand)
    }

    func place(_ m: Moment, left: SIMD3<Double>?) -> (change: PoseChange, places: [JointID: SIMD3<Double>], turns: [JointID: Quatd]) {
        let rig = body.skeleton, hips = turn(m.hipTurn), chest = turn(m.chestTurn), head = turn(m.headTurn)
        // How each part is turned from rest, in the world. Bones that are not named go along with their parent.
        var turned = [body.hips: hips, body.chest: chest, body.head: head]
        if let spine = body.spine { turned[spine] = Quatd.slerp(hips, chest, t: 0.5) }
        if let neck = body.neck { turned[neck] = Quatd.slerp(chest, head, t: 0.5) }
        let start = rest(body.hips) + world(m.hips) * size.leg
        var at = [JointID: SIMD3<Double>](), change = PoseChange(), goals = [JointID: SIMD3<Double>](), fingers = [JointID: Quatd](), poles = [JointID: SIMD3<Double>]()
        for index in order {
            let bone = rig.joints[index], id = bone.id, parent = bone.parentJointID
            let above = parent.flatMap { turned[$0] } ?? .identity
            at[id] = id == body.hips ? start : parent.map { (at[$0] ?? rest($0)) + above.rotate(rest(id) - rest($0)) } ?? rest(id)
            for (i, isLeft) in [(0, true), (1, false)] {
                let side = body.side(isLeft: isLeft), out = isLeft ? 1.0 : -1
                if id == side.thigh {
                    let far = rest(id) + (body.forward * 5 + body.up) * size.leg
                    let bent = pole(side.foot, far), aim = aims ? at[id]! + hips.rotate(bent - rest(id)) : bent
                    let leg = limb(side.thigh, side.shin, side.foot, from: at[id]!, to: ankle(m.feet[i], isLeft), pole: (bent, aim))
                    poles[side.foot] = aim
                    turned[side.thigh] = leg.upper
                    turned[side.shin] = leg.lower
                    goals[side.foot] = leg.end
                    let yaw = Quatd(axis: body.up, angleDegrees: m.feet[i].out * out)
                    turned[side.foot] = yaw * Quatd(axis: body.side, angleDegrees: m.feet[i].pitch)
                    if let toes = side.toes { turned[toes] = yaw * Quatd(axis: body.side, angleDegrees: m.feet[i].pitch * (1 - m.feet[i].toesFlat)) }
                }
                if id == side.upperArm {
                    let far = rest(id) + (body.forward * -4 - body.up * 2 + body.side * out) * size.arm
                    let hand = m.hands[i] * size.arm
                    let goal = (isLeft ? left : nil) ?? at[id]! + world([hand.x * out, hand.y, hand.z])
                    let bent = pole(side.hand, far), aim: SIMD3<Double>
                    if let pole = isLeft ? m.armPoles.left : m.armPoles.right {
                        aim = at[id]! + world(pole)
                    } else {
                        let given = min(simd_length(m.bends[i]), 1)
                        var points = elbow(goal - at[id]!, out: out) * (1 - m.elbows[i]) + (chest.rotate(body.side) * out - body.up * 0.12) * m.elbows[i]
                        if given > 0 { points = points * (1 - given) + world([m.bends[i].x * out, m.bends[i].y, m.bends[i].z]) }
                        aim = aims ? at[id]! + points * size.arm * 5 : bent
                    }
                    let arm = limb(side.upperArm, side.forearm, side.hand, from: at[id]!, to: goal, pole: (bent, aim))
                    poles[side.hand] = aim
                    turned[side.upperArm] = arm.upper
                    turned[side.forearm] = arm.lower
                    goals[side.hand] = arm.end
                    let hold = hold(isLeft: isLeft)
                    if !isLeft, m.barrel != .zero {
                        // A gun says how the whole hand is turned. Half of the roll happens in the forearm.
                        let full = gunTurn(m) * gunHand.inverse, along = arm.lower.rotate(hold.fingers), thumb = arm.lower.rotate(hold.thumb), wanted = full.rotate(hold.thumb)
                        let flat = (wanted - along * simd_dot(wanted, along)).normalized() ?? thumb
                        let roll = atan2(simd_dot(simd_cross(thumb, flat), along), simd_dot(thumb, flat)) * 180 / .pi
                        turned[side.forearm] = Quatd(axis: along, angleDegrees: roll / 2) * arm.lower
                        turned[side.hand] = full
                    } else if let blade = world(m.blades[isLeft && m.handle > 0.01 ? 1 : i]).normalized() {
                        // The forearm rolls until the thumb lies toward the blade, and the wrist bends the rest of the way, as far as a wrist can.
                        let along = arm.lower.rotate(hold.fingers), thumb = arm.lower.rotate(hold.thumb)
                        // A blade in line with the forearm says nothing about the roll, so there the hand turns back to how it rests.
                        let inLine = simd_dot(blade, along), flat = (blade - along * inLine + thumb * 0.9 * inLine * inLine).normalized() ?? thumb
                        let roll = atan2(simd_dot(simd_cross(thumb, flat), along), simd_dot(thumb, flat)) * 180 / .pi
                        let bend = min(max(asin(min(max(simd_dot(blade, along), -1), 1)) * 180 / .pi, -50), 65)
                        turned[side.forearm] = Quatd(axis: along, angleDegrees: roll / 2) * arm.lower
                        turned[side.hand] = Quatd(axis: simd_cross(flat, along), angleDegrees: bend) * Quatd(axis: along, angleDegrees: roll) * arm.lower
                    } else if let own = emptyHand(m, i, out, arm.lower, hold) { turned[side.forearm] = own.forearm; turned[side.hand] = own.hand }
                    if let full = side.fullHand {
                        // Around a handle the fingers leave room for it. An empty hand closes to a fist, and otherwise hangs at ease.
                        let holds = m.blades[isLeft && m.handle > 0.01 ? 1 : i] != .zero || m.barrel != .zero || m.handle > 0.01
                        var pose = HandPose.Ready.relaxed.pose.blended((holds ? HandPose.Ready.hold : .fist).pose, min(max(m.grips[i], 0), 1))
                        if m.opens[i] > 0 { pose = pose.blended(HandPose.Ready.open.pose, min(m.opens[i], 1)) }
                        if m.points[i] > 0 { pose = pose.blended(HandPose.Ready.point.pose, min(m.points[i], 1)) }
                        for (finger, turn) in full.turns(pose) { fingers[finger] = turn }
                    } else { for (finger, share) in side.fingers {
                        guard m.grips[i] > 1e-3 else { break }
                        fingers[finger] = Quatd(axis: simd_cross(hold.fingers, hold.palm), angleDegrees: 88 * share * m.grips[i])
                    } }
                }
            }
            // A finger bends in the hand that carries it.
            let now = turned[id] ?? fingers[id].map { above * $0 } ?? above
            turned[id] = now
            let own = now * (turns[id] ?? .identity), over = parent.map { above * (turns[$0] ?? .identity) } ?? .identity
            var local = bone.restLocalTransform
            local.rotation = (over.inverse * own).normalized() ?? local.rotation
            if id == body.hips {
                let home = parent.flatMap { rig.restWorldMatrices()[$0] } ?? matrix_identity_double4x4
                local.translation = home.inverse.transformPoint(start)
            }
            // Only bones that a move turns get keys.
            if id == body.hips || local.rotation.angularDistanceRadians(to: bone.restLocalTransform.rotation) > 1e-7 { change.bones[id] = local }
        }
        for goal in rig.ikConstraints where goal.weight > 0 { change.goals[goal.id] = goals[goal.endEffectorJointID]; if aims, goal.chainLength == 2 { change.poles[goal.id] = poles[goal.endEffectorJointID] } }
        return (change, at, turned)
    }
}

// MARK: - The moves

func ease(_ x: Double) -> Double { let t = min(max(x, 0), 1); return t * t * (3 - 2 * t) }
/// A wave that is highest at `peak`, as part of a cycle.
private func wave(_ phase: Double, peak: Double = 0) -> Double { cos(2 * .pi * (phase - peak)) }

/// Numbers for a walk or a run. Lengths are in legs.
struct Gait {
    /// Ground covered by one full cycle, and how fast. A speed of one covers a leg in the time a leg takes to swing.
    var stride: Double, pace: Double
    /// Share of a cycle that a foot stands on the ground.
    var stance: Double
    /// Ground covered in front of the hips and behind them, as the middle of the step.
    var middle: Double
    var strike: Double, push: Double, rollDown: Double, rollUp: Double
    var lift: Double, liftAt: Double, tuck: Double
    /// Up and down, side to side, and how low the hips ride.
    var bob: Double, lowest: Double, sway: Double, sink: Double
    var hipTurn: Double, chestTurn: Double, tilt: Double, lean: Double, nod: Double
    /// Hands in front and behind.
    var front: SIMD3<Double>, back: SIMD3<Double>
    var narrow: Double

    static func walk(_ style: HumanMove.Style) -> Gait {
        var g = Gait(stride: 1.36, pace: 0.44, stance: 0.60, middle: 0.03, strike: -22, push: 46, rollDown: 0.10, rollUp: 0.34,
                     lift: 0.07, liftAt: 0.42, tuck: 8, bob: 0.022, lowest: 0.06, sway: 0.035, sink: 0.0,
                     hipTurn: 8, chestTurn: 10, tilt: 3.5, lean: 3, nod: 1.5,
                     front: [0.06, -0.80, 0.40], back: [0.13, -0.88, -0.36], narrow: 0.10)
        switch style {
        case .natural: break
        case .bouncy:
            g.bob = 0.045; g.lift = 0.12; g.pace = 0.42; g.sway = 0.045; g.chestTurn = 13; g.tilt = 5; g.lean = 0; g.nod = 3; g.push = 54
            g.front = [0.04, -0.62, 0.56]; g.back = [0.20, -0.80, -0.44]
        case .heavy:
            g.pace = 0.34; g.stride = 1.22; g.bob = 0.034; g.sway = 0.075; g.tilt = 7; g.lean = 9; g.hipTurn = 11; g.chestTurn = 13; g.push = 36
            g.strike = -14; g.sink = 0.035; g.narrow = -0.04; g.front = [0.16, -0.82, 0.32]; g.back = [0.24, -0.86, -0.22]
        }
        return g
    }

    static func run(_ style: HumanMove.Style) -> Gait {
        var g = Gait(stride: 2.50, pace: 1.20, stance: 0.34, middle: -0.02, strike: -8, push: 52, rollDown: 0.05, rollUp: 0.12,
                     lift: 0.30, liftAt: 0.36, tuck: 34, bob: 0.065, lowest: 0.17, sway: 0.018, sink: 0.05,
                     hipTurn: 11, chestTurn: 16, tilt: 3, lean: 13, nod: 2,
                     front: [-0.09, -0.26, 0.60], back: [0.20, -0.66, -0.13], narrow: 0.25)
        switch style {
        case .natural: break
        case .bouncy:
            g.bob = 0.10; g.lift = 0.36; g.pace = 1.12; g.lean = 9; g.chestTurn = 20; g.tilt = 5; g.nod = 4
            g.front = [-0.06, -0.18, 0.64]; g.back = [0.24, -0.62, -0.20]
        case .heavy:
            g.pace = 0.92; g.stride = 2.05; g.bob = 0.075; g.sway = 0.05; g.lean = 18; g.tilt = 6; g.sink = 0.09; g.lift = 0.22; g.narrow = 0.0
            g.front = [-0.02, -0.34, 0.60]; g.back = [0.28, -0.66, -0.10]
        }
        return g
    }
}

public extension HumanBones {
    /// Works a move out for this body. `speed` makes it slower or faster: 1 is the natural pace of these legs.
    func motion(_ move: HumanMove, style: HumanMove.Style = .natural, speed: Double = 1, size: BodyMeasure? = nil, fps: Int = 30) throws -> HumanMotion {
        guard (0.25...3).contains(speed) else { throw PolyCoreError.invalidOperation("The speed of a move goes from 0.25 to 3.") }
        guard (12...TimeClock.maxFPS).contains(fps) else { throw PolyCoreError.invalidOperation("Use 12 to \(TimeClock.maxFPS) frames per second.") }
        let size = size ?? BodyMeasure(self)
        var mover = try Mover(self, size)
        mover.aims = move == .jump || move == .attack || move.isFlip || move.handsOnWeapon > 0 || HumanMove.friendly.contains(move)
        switch move {
        case .walk, .run: return try gait(move, move == .walk ? .walk(style) : .run(style), speed, mover, fps)
        case .idle, .shoulderCarry: return idle(move, style, speed, mover, fps)
        case .carryWalk:
            return try gait(move, .walk(style), speed, mover, fps) { moment, phase in
                carry(&moment, phase: phase, walking: true)
            }
        case .jump: return jump(style, speed, mover, fps)
        case .attack: return attack(style, speed, mover, fps)
        case .frontFlip, .backFlip, .sideFlip: return try flip(move, style, speed, mover, fps)
        case .wave, .nod, .shakeHead, .point, .cheer, .sitDown: return gesture(move, style, speed, mover, fps)
        case .talk: return talk(style, speed, mover, fps)
        case .dance: return dance(style, speed, mover, fps)
        case .swordReady, .twoHandReady: return guarded(move, style, speed, mover, fps)
        case .swordSlash, .twoHandChop: return strike(move, style, speed, mover, fps)
        case .bowReady, .bowShot: return bow(move, style, speed, mover, fps)
        case .staffReady, .staffStrike: return staff(move, style, speed, mover, fps)
        case .rifleRun, .pistolRun: return try gunRun(move, .run(style), speed, mover, fps)
        case .rifleReady, .rifleAim, .rifleFire, .rifleReload, .pistolReady, .pistolAim, .pistolFire, .pistolReload: return gunMove(move, style, speed, mover, fps)
        }
    }

    /// How far a hanging hand has to stay out, in arm lengths.
    internal func clear(_ hand: SIMD3<Double>, _ size: BodyMeasure) -> SIMD3<Double> {
        let need = size.clearance / size.arm, low = ease((-hand.y - 0.35) / 0.3)
        var out = hand
        out.x = max(hand.x, need * low + hand.x * (1 - low))
        // Never farther than the arm is long.
        let long = simd_length(out)
        return long > 0.985 ? out * (0.985 / long) : out
    }

    /// `carry` places the hands when they hold something.
    internal func gait(_ move: HumanMove, _ g: Gait, _ speed: Double, _ mover: Mover, _ fps: Int, carry: ((inout Moment, Double) -> Void)? = nil) throws -> HumanMotion {
        let leg = mover.size.leg, gravity = 9.81
        // A faster walk takes longer steps as well as quicker ones, as people do.
        let stride = g.stride * min(speed.squareRoot(), 1.25), pace = g.pace * speed * (gravity * leg).squareRoot()
        let frames = max(8, 2 * Int((stride * leg / pace * Double(fps) / 2).rounded()))
        let stance = g.stance, half = stride * stance / 2
        // Broad shoes and legs keep the feet apart; otherwise steps fall closer to the middle than standing feet.
        let inward = -min(g.narrow, 1) * abs(simd_dot(mover.rest(left.foot) - mover.rest(hips), side)) / leg

        func pitch(_ u: Double) -> Double {
            if u < stance { return g.strike * (1 - ease(u / g.rollDown)) + g.push * ease((u - g.rollUp) / (stance - g.rollUp + 0.02)) }
            let k = (u - stance) / (1 - stance), leaving = g.push * ease((stance - g.rollUp) / (stance - g.rollUp + 0.02))
            return k < 0.25 ? leaving + (g.push + g.tuck - leaving) * ease(k / 0.25) : g.push + g.tuck + (g.strike - g.push - g.tuck) * ease((k - 0.25) / 0.72)
        }
        func ground(_ u: Double, _ isLeft: Bool) -> SIMD3<Double> {
            [inward, 0, g.middle + half - stride * u] + mover.rolled(pitch(u), isLeft: isLeft)
        }
        func step(_ phase: Double, _ isLeft: Bool) -> Moment.Step {
            let u = phase - phase.rounded(.down)
            var step = Moment.Step(ankle: .zero, pitch: pitch(u), toesFlat: 1)
            if u < stance { step.ankle = ground(u, isLeft); return step }
            // In the air the foot leaves as the ground carried it and lands the same way, so nothing jerks.
            let k = (u - stance) / (1 - stance), dt = 0.002, span = 1 - stance
            let a = ground(stance - 1e-9, isLeft), va = (a - ground(stance - dt, isLeft)) / dt * span
            let b = ground(0, isLeft), vb = (ground(dt, isLeft) - b) / dt * span
            let k2 = k * k, k3 = k2 * k
            step.ankle = a * (2 * k3 - 3 * k2 + 1) + va * (k3 - 2 * k2 + k) + b * (3 * k2 - 2 * k3) + vb * (k3 - k2)
            // The toe leaves the floor at once and the heel comes down on it, so neither drags.
            func rise(_ t: Double) -> Double { 0.4 * ease(t) + 0.6 * sin(.pi / 2 * t) }
            let bump = k < g.liftAt ? rise(k / g.liftAt) : rise((1 - k) / (1 - g.liftAt))
            step.ankle.y += g.lift * bump
            step.toesFlat = 1 - ease(k / 0.35) * (1 - ease((k - 0.75) / 0.25))
            // The toes never scrape.
            let low = mover.soleHeight(step, isLeft: isLeft), room = 0.018 * sin(.pi * k)
            if low < room { step.ankle.y += room - low }
            return step
        }
        var swinging = mover.size
        swinging.clearance = max(swinging.clearance, swinging.strideClearance)
        func moment(_ t: Double, sink: Double) -> Moment {
            var m = Moment()
            m.feet = [step(t, true), step(t + 0.5, false)]
            let twice = wave(2 * t, peak: 2 * g.lowest)
            m.hips = [g.sway * wave(t, peak: stance / 2), -sink - g.bob * twice, 0]
            m.hipTurn = [g.lean * 0.4, -g.hipTurn * wave(t), g.tilt * wave(t, peak: stance / 2 - 0.02)]
            m.chestTurn = [g.lean + g.nod * wave(2 * t, peak: 2 * g.lowest + 0.12), g.chestTurn * wave(t, peak: 0.02), -g.tilt * 0.5 * wave(t, peak: stance / 2)]
            m.headTurn = [g.lean * 0.25 + g.nod * 0.8 * wave(2 * t, peak: 2 * g.lowest + 0.25), g.chestTurn * 0.15 * wave(t, peak: 0.05), 0]
            for i in 0..<2 {
                // The left hand is behind while the left foot is in front, a little late, as a hanging weight would be.
                let s = (1 - wave(t + (i == 0 ? 0 : 0.5), peak: 0.03)) / 2
                var hand = g.back + (g.front - g.back) * s
                // Lower on the way past the hip. A runner keeps the elbows bent about the same all the time.
                hand.y -= (move == .run ? 0.13 : 0.06) * sin(.pi * s)
                m.hands[i] = clear(hand, swinging)
            }
            carry?(&m, t)
            return m
        }
        // The hips ride as high as both legs allow at every moment of the cycle.
        var sink = g.sink
        for _ in 0..<3 {
            let lack = (0..<48).map { mover.lack(moment(Double($0) / 48, sink: sink)) }.max() ?? 0
            if lack > 0 { sink += lack } else { break }
        }
        let poses = (0..<frames).map { (frame: $0, change: mover.change(moment(Double($0) / Double(frames), sink: sink))) }
        return HumanMotion(move: move, fps: fps, frames: frames, speed: stride * leg * Double(fps) / Double(frames), hitFrame: nil, height: nil, poses: poses)
    }

    /// The stance that idle starts from, and that jump and attack leave and come back to, so that they join up.
    internal func ready(_ style: HumanMove.Style, _ mover: Mover) -> Moment {
        var m = Moment()
        let hand: SIMD3<Double> = style == .heavy ? [0.24, -0.88, 0.10] : [0.12, -0.92, 0.12]
        m.hands = [clear(hand, mover.size), clear(hand, mover.size)]
        m.hips.y = style == .heavy ? -0.05 : -0.025
        m.chestTurn.x = style == .heavy ? 5 : 1
        m.hips.y -= max(0, mover.lack(m))
        return m
    }

    /// A relaxed stance for a figure that no clip moves: arms down, soft hands and the weight a little on one leg.
    /// Bones without keys keep it in every clip, so the hands stay soft in all moves that do not close them.
    func stance(size: BodyMeasure? = nil) throws -> PoseChange {
        let mover = try Mover(self, size ?? BodyMeasure(self))
        var m = ready(.natural, mover)
        m.grips = [0.22, 0.22]
        m.hips.x = 0.018
        (m.hipTurn.z, m.chestTurn.z, m.headTurn) = (-1.2, 0.8, [1, 2, 0])
        m.hips.y -= max(0, mover.lack(m))
        return mover.change(m)
    }

    /// Balance a long tool over the right shoulder. Hand positions are
    /// measured from the shoulder in arm lengths, so this also fits a
    /// smaller rig. Leave the legs and the free arm on their usual gait.
    private func carry(_ m: inout Moment, phase: Double, walking: Bool) {
        let sway = wave(phase, peak: 0.13)
        let rise = walking ? 0.012 * wave(2 * phase, peak: 0.08) : 0.006 * sway
        m.hands[1] = [0.43, 0.012 + rise, 0.10]
        m.blades[1] = [1, 0.225 - rise, -0.57]
        m.grips[1] = 1
        m.armPoles.right = [-0.10, -1, 0.16]
        if !walking {
            // Brace under the heavy end. Counter the slope of the hips
            // with the shoulder line and let the head tip toward the grip.
            m.feet[0].ankle.x = 0.20
            m.feet[1].ankle.x = 0.26
            m.feet[0].out = 12
            m.feet[1].out = 21
            m.hips.x = 0.046 + 0.33 * m.hips.x
            m.hipTurn.z -= 8
            m.chestTurn.z += 7
            m.headTurn.z = 14 + 0.5 * sway
            m.headTurn.x += 6
            m.headTurn.y += 4
            m.hands[1] = [0.48, 0.035 + rise, 0.10]
            m.armPoles.right = [-0.24, -1, -0.27]
            m.hands[0] = [0.10, -0.53, 0.195]
            m.armPoles.left = [0.85, -0.36, -0.16]
        }
    }

    private func idle(_ move: HumanMove, _ style: HumanMove.Style, _ speed: Double, _ mover: Mover, _ fps: Int) -> HumanMotion {
        let frames = max(12, 2 * Int((2.4 / speed * Double(fps) / 2).rounded())), big = style == .bouncy ? 1.8 : style == .heavy ? 1.4 : 1
        let start = ready(style, mover), breaths = style == .bouncy ? 2.0 : 1
        let poses = (0..<frames).map { frame -> (frame: Int, change: PoseChange) in
            let t = Double(frame) / Double(frames)
            var m = start
            func breath(_ late: Double) -> Double { (1 - wave(breaths * t, peak: late)) / 2 }
            m.hips.y -= 0.013 * big * breath(0)
            m.hips.x = 0.018 * sin(2 * .pi * t)
            m.hipTurn.z = -1.2 * sin(2 * .pi * t)
            m.chestTurn += [-2.2 * big * breath(0.10) + 1, 1.5 * sin(2 * .pi * t - 0.5), 0.8 * sin(2 * .pi * t)]
            m.headTurn = [1.6 * big * (breath(0.2) - 0.5), 3 * sin(2 * .pi * t - 0.9), 0]
            for i in 0..<2 { m.hands[i] += [0.012 * big * breath(0.15), 0.018 * big * breath(0.15), 0.012 * sin(2 * .pi * t - 0.7) * (i == 0 ? 1 : -1)] }
            if move == .shoulderCarry {
                carry(&m, phase: t, walking: false)
                m.hips.y -= max(0, mover.lack(m))
            }
            return (frame, mover.change(m))
        }
        return HumanMotion(move: move, fps: fps, frames: frames, speed: 0, hitFrame: nil, height: nil, poses: poses)
    }

    /// Runs smoothly through moments without swinging past any of them.
    internal func through(_ keys: [(time: Double, moment: Moment)], at time: Double) -> Moment {
        guard let next = keys.firstIndex(where: { $0.time > time }), next > 0 else { return time < (keys.first?.time ?? 0) ? keys[0].moment : keys[keys.count - 1].moment }
        let rows = keys.map(\.moment.numbers), i = next - 1, h = keys[next].time - keys[i].time, t = (time - keys[i].time) / h
        func slope(_ k: Int, _ n: Int) -> Double {
            guard k > 0, k < rows.count - 1 else { return 0 }
            let h0 = keys[k].time - keys[k - 1].time, h1 = keys[k + 1].time - keys[k].time
            let d0 = (rows[k][n] - rows[k - 1][n]) / h0, d1 = (rows[k + 1][n] - rows[k][n]) / h1
            guard d0 * d1 > 0 else { return 0 }
            let a = 2 * h1 + h0, b = h1 + 2 * h0
            return (a + b) / (a / d0 + b / d1)
        }
        var m = Moment()
        m.numbers = rows[i].indices.map { n in
            let t2 = t * t, t3 = t2 * t
            return rows[i][n] * (2 * t3 - 3 * t2 + 1) + slope(i, n) * h * (t3 - 2 * t2 + t) + rows[next][n] * (3 * t2 - 2 * t3) + slope(next, n) * h * (t3 - t2)
        }
        return m
    }

    /// Before a leap the arms go back while the knees bend, and swing round past the thighs to the front, beginning before the legs push.
    /// They follow a circle. A straight line would take the hands through the shoulders.
    internal func swingArms(_ m: inout Moment, at time: Double, from start: Moment, by crouch: Moment, to off: Moment, back: Double, leave: Double, _ size: BodyMeasure) {
        guard time < leave else { return }
        func angle(_ hand: SIMD3<Double>) -> Double { let a = atan2(hand.z, -hand.y); return a < -2.2 ? a + 2 * .pi : a }
        for i in 0..<2 {
            let far = crouch.hands[i], high = off.hands[i]
            if time < back { m.hands[i] = clear(start.hands[i] + (far - start.hands[i]) * ease(time / back), size); continue }
            let k = ease((time - back) / (leave - back)), turn = angle(far) + (angle(high) - angle(far)) * k
            let long = (far.y * far.y + far.z * far.z).squareRoot() * (1 - k) + (high.y * high.y + high.z * high.z).squareRoot() * k
            m.hands[i] = clear([far.x + (high.x - far.x) * k, -cos(turn) * long, sin(turn) * long], size)
        }
    }

    private func jump(_ style: HumanMove.Style, _ speed: Double, _ mover: Mover, _ fps: Int) -> HumanMotion {
        let leg = mover.size.leg, high = style == .bouncy ? 0.62 : style == .heavy ? 0.30 : 0.48, deep = style == .heavy ? 0.30 : 0.26
        // The flight takes as long as gravity says for this height, at every pace.
        let flight = 2 * (2 * high * leg / 9.81).squareRoot(), unit = max(0.7, (leg / 0.9).squareRoot()) / speed
        let start = ready(style, mover), crouched = 0.26 * unit, leave = crouched + 0.13 * unit, land = leave + flight, settled = land + 0.13 * unit, end = settled + 0.30 * unit
        func rolled(_ m: inout Moment, _ pitch: Double, rise: Double = 0) {
            for i in 0..<2 { m.feet[i] = .init(ankle: mover.rolled(pitch, isLeft: i == 0) + [0, rise, 0], pitch: pitch, toesFlat: 1) }
        }
        var crouch = start, off = start, top = start, touch = start, sunk = start
        crouch.hips = [0, -deep, -0.10]; crouch.hipTurn.x = 22; crouch.chestTurn.x = 34; crouch.headTurn.x = -4
        crouch.hands = [[0.22, -0.62, -0.62], [0.22, -0.62, -0.62]].map { clear($0, mover.size) }
        rolled(&off, 48)
        off.hips = [0, 0.13, 0.02]; off.hipTurn.x = 2; off.chestTurn.x = -4; off.headTurn.x = -10
        off.hands = [[0.30, 0.25, 0.80], [0.30, 0.25, 0.80]]
        top.hips = [0, high, 0]; top.hipTurn.x = 8; top.chestTurn.x = 10; top.headTurn.x = 4
        top.hands = [[0.55, 0.55, 0.35], [0.55, 0.55, 0.35]]
        for i in 0..<2 { top.feet[i] = .init(ankle: [0.02, high + 0.22, i == 0 ? 0.10 : -0.16], pitch: i == 0 ? 18 : 38, toesFlat: 0.2) }
        rolled(&touch, 10)
        touch.hips = [0, -0.03, -0.02]; touch.chestTurn.x = 8; touch.hands = [[0.55, -0.10, 0.45], [0.55, -0.10, 0.45]]
        sunk.hips = [0, -deep * 0.85, -0.09]; sunk.hipTurn.x = 18; sunk.chestTurn.x = 30; sunk.headTurn.x = 8
        sunk.hands = [[0.30, -0.72, 0.30], [0.30, -0.72, 0.30]].map { clear($0, mover.size) }
        let keys = [(0, start), (crouched, crouch), (leave, off), (leave + flight * 0.45, top), (land, touch), (settled, sunk), (end, start)].map { (time: $0.0, moment: $0.1) }
        let frames = Int((end * Double(fps)).rounded(.up))
        let poses = (0...frames).map { frame -> (frame: Int, change: PoseChange) in
            let time = min(end, Double(frame) / Double(fps))
            var m = through(keys, at: time)
            swingArms(&m, at: time, from: start, by: crouch, to: off, back: crouched * 0.6, leave: leave, mover.size)
            if time > leave, time < land {
                // Free fall for the hips, whatever arms and legs do.
                let k = (time - leave) / flight
                m.hips.y = off.hips.y + (touch.hips.y - off.hips.y) * k + 4 * (high - (off.hips.y + touch.hips.y) / 2) * k * (1 - k)
            } else if time < leave, time > crouched {
                // On the way up the foot rolls over its ball, which stays put.
                for i in 0..<2 { m.feet[i].ankle = mover.rolled(m.feet[i].pitch, isLeft: i == 0) }
            } else if time >= land, time < settled { for i in 0..<2 { m.feet[i].ankle = mover.rolled(m.feet[i].pitch, isLeft: i == 0) } }
            let lack = mover.lack(m)
            if lack > 0 { if time > leave && time < land { for i in 0..<2 { m.feet[i].ankle.y += lack } } else { m.hips.y -= lack } }
            return (frame, mover.change(m))
        }
        return HumanMotion(move: .jump, fps: fps, frames: frames, speed: 0, hitFrame: nil, height: high * leg, poses: poses)
    }

    /// A chop from above with the right hand.
    private func attack(_ style: HumanMove.Style, _ speed: Double, _ mover: Mover, _ fps: Int) -> HumanMotion {
        let unit = (mover.size.leg / 0.9).squareRoot().squareRoot() * (style == .heavy ? 1.45 : 1) / speed, big = style == .natural ? 1.0 : 1.2
        let start = ready(style, mover)
        var wind = start, high = start, hit = start, past = start
        // The weight goes back, then onto the front foot.
        wind.hips = [-0.05, -0.07, -0.10]; wind.hipTurn = [-4, -18 * big, 0]; wind.chestTurn = [-10 * big, -40 * big, -4]; wind.headTurn = [2, -6, 0]
        wind.hands = [clear([0.10, -0.55, 0.60], mover.size), [0.42, 0.62, -0.30]]
        high = wind
        high.hips = [-0.02, -0.06, -0.06]; high.hipTurn.y = -10; high.chestTurn = [-12 * big, -30 * big, -5]; high.hands[1] = [0.28, 0.80, -0.22]
        hit.hips = [0.04, -0.16, 0.12]; hit.hipTurn = [10, 16 * big, 0]; hit.chestTurn = [24 * big, 26 * big, 4]; hit.headTurn = [6, 4, 0]
        hit.hands = [clear([0.34, -0.66, -0.38], mover.size), [-0.10, -0.18, 0.93]]
        past = hit
        past.hips = [0.05, -0.19, 0.13]; past.chestTurn = [32 * big, 38 * big, 5]; past.hands[1] = [-0.42, -0.62, 0.52]
        // The front foot lifts with the swing and comes down with the blow.
        let forward = 0.34 * big
        high.feet[0] = .init(ankle: [0.05, 0.10, 0.10], pitch: -6)
        hit.feet[0] = .init(ankle: [0.05, 0, forward], pitch: 0)
        past.feet[0] = hit.feet[0]
        hit.hips.z = 0.20 * big
        past.hips.z = 0.23 * big
        hit.feet[1].pitch = 30
        past.feet[1].pitch = 38
        var back = start
        back.feet[0] = .init(ankle: [0.03, 0.05, forward * 0.45], pitch: 10)
        back.hips = [-0.01, -0.08, 0.08]; back.hipTurn = [4, 6, 0]; back.chestTurn = [12, 12, 2]
        back.hands = [clear([0.22, -0.84, -0.08], mover.size), clear([0.05, -0.74, 0.38], mover.size)]
        let times = [0, 0.24, 0.34, 0.45, 0.55, 0.68, 0.86, 1.05].map { $0 * unit }
        let keys = zip(times, [start, wind, high, hit, past, past, back, start]).map { (time: $0, moment: $1) }
        let end = times[times.count - 1], frames = Int((end * Double(fps)).rounded(.up))
        let poses = (0...frames).map { frame -> (frame: Int, change: PoseChange) in
            var m = through(keys, at: min(end, Double(frame) / Double(fps)))
            // The back foot rolls over its ball, which stays put.
            m.feet[1].ankle = mover.rolled(m.feet[1].pitch, isLeft: false)
            // The front foot is clear of the floor whenever it is on its way.
            let gone = min(abs(m.feet[0].ankle.z), abs(forward - m.feet[0].ankle.z)) + (m.feet[0].ankle.z < forward / 2 ? abs(m.feet[0].ankle.x) : 0)
            m.feet[0].ankle.y += max(0, min(0.05, gone * 0.8) - mover.soleHeight(m.feet[0], isLeft: true))
            m.hips.y -= max(0, mover.lack(m))
            return (frame, mover.change(m))
        }
        return HumanMotion(move: .attack, fps: fps, frames: frames, speed: 0, hitFrame: Int((times[3] * Double(fps)).rounded()), height: nil, poses: poses)
    }
}

/// Observed screen directions in fractions of standing height. Positive x
/// is the person's left in a front view, positive y points up.
public struct PicturePose: Sendable, Equatable {
    /// Static direction offsets in degrees. Step and lift use leg lengths,
    /// so the same pose can be applied to characters of different heights.
    public struct Articulation: Codable, Sendable, Equatable {
        public struct Side: Codable, Sendable, Equatable {
            public var wristBend = 0.0, wristRoll = 0.0
            public var step = 0.0, lift = 0.0, pitch = 0.0, toeOut = 0.0
            public init() {}
            var valid: Bool {
                (-55...55).contains(wristBend) && (-85...85).contains(wristRoll)
                    && (-0.35...0.45).contains(step) && (0...0.4).contains(lift)
                    && (-22...38).contains(pitch) && (-20...35).contains(toeOut)
            }
        }
        public var left = Side(), right = Side()
        public var headTurn = 0.0, headNod = 0.0, chestTurn = 0.0, lean = 0.0
        public init() {}
        public var valid: Bool {
            (-65...65).contains(headTurn) && (-30...35).contains(headNod)
                && (-38...38).contains(chestTurn) && (-18...28).contains(lean) && left.valid && right.valid
        }
    }

    public var articulation = Articulation()
    public struct Arm: Sendable, Equatable {
        public let upper, lower: SIMD2<Double>

        public init?(upper: SIMD2<Double>, lower: SIMD2<Double>) {
            guard (0.025...0.30).contains(simd_length(upper)), (0.025...0.30).contains(simd_length(lower)) else { return nil }
            self.upper = upper
            self.lower = lower
        }
    }

    public let left, right: Arm
    public let tiltDegrees, stanceWidth: Double

    public init?(left: Arm, right: Arm, tiltDegrees: Double, stanceWidth: Double) {
        guard tiltDegrees.isFinite, stanceWidth.isFinite else { return nil }
        self.left = left
        self.right = right
        self.tiltDegrees = min(18, max(-18, tiltDegrees))
        self.stanceWidth = min(0.44, max(0.08, stanceWidth))
    }

    /// Preserve the rig's actual lengths. A short projection can mean depth
    /// or a misplaced wrist, so limit foreshortening. Bend toward the viewer
    /// and keep the feet planted even in a wide stance.
    public func change(_ body: HumanBones, height: Double, size: BodyMeasure) throws -> PoseChange {
        guard height.isFinite, height > 0 else { throw PolyCoreError.invalidOperation("Choose a positive standing height.") }
        var mover = try Mover(body, size)
        mover.aims = true
        var m = body.ready(.natural, mover)
        guard articulation.valid else { throw PolyCoreError.invalidOperation("Check the joint angles and foot positions.") }
        m.headTurn = [articulation.headNod, articulation.headTurn, tiltDegrees]
        m.chestTurn += [articulation.lean, articulation.chestTurn, 0]
        m.grips = [0.22, 0.22]
        func fit(_ arm: Arm, _ i: Int) -> SIMD3<Double> {
            let side = body.side(isLeft: i == 0), sign = i == 0 ? 1.0 : -1
            let shoulder = mover.rest(side.upperArm), elbow = mover.rest(side.forearm), wrist = mover.rest(side.hand)
            func segment(_ delta: SIMD2<Double>, length: Double, depth: ClosedRange<Double>) -> SIMD3<Double> {
                let projected = simd_length(delta) * height / length
                let z = min(depth.upperBound, max(depth.lowerBound, sqrt(max(0, 1 - projected * projected))))
                let xy = simd_normalize(delta) * sqrt(1 - z*z)
                return SIMD3(xy.x, xy.y, z) * length
            }
            let upper = segment(arm.upper, length: simd_distance(shoulder, elbow), depth: 0...0.20)
            let lower = segment(arm.lower, length: simd_distance(elbow, wrist), depth: 0.16...0.68)
            var hand = (upper + lower) / size.arm
            hand.x *= sign
            // A wrist in front of the belt can come in towards the waist.
            // Only push it past the skirt as it approaches the thigh.
            let low = ease((-hand.y - 0.59) / 0.27)
            let inside = ease((0.16 - hand.x) / 0.16)
            hand.z = max(hand.z, inside * 0.40)
            let clear = body.clear(hand, size)
            let reach = hand * (1 - low) + clear * low
            m.hands[i] = reach / max(1, simd_length(reach) / 0.985)
            let offset = simd_dot(mover.rest(side.foot) - mover.rest(body.hips), body.side) * sign
            m.feet[i].ankle.x = min(0.38, max(0, (stanceWidth * height / 2 - offset) / size.leg))
            m.feet[i].out = 5 + m.feet[i].ankle.x * 18
            let offsets = i == 0 ? articulation.left : articulation.right
            m.feet[i].out += offsets.toeOut
            if offsets.pitch != 0 {
                m.feet[i].pitch = offsets.pitch
                m.feet[i].ankle += mover.rolled(offsets.pitch, isLeft: i == 0)
                let floor = mover.soleHeight(m.feet[i], isLeft: i == 0)
                m.feet[i].ankle.y -= min(0, floor)
            }
            m.feet[i].ankle += [0, offsets.lift, offsets.step]
            return upper
        }
        let l = fit(left, 0), r = fit(right, 1)
        m.armPoles = (l, r)
        m.hips.y -= max(0, mover.lack(m))
        var change = mover.change(m)
        // A precise zero is an instruction too. The sparse motion solver
        // drops rest rotations, which would inherit the neutral stance's
        // tilt in both a cached preview and a one-key Picture Pose.
        let trunk = [body.spine, body.chest, body.neck, body.head].compactMap { $0 }
        for joint in body.skeleton.joints where trunk.contains(joint.id) && change.bones[joint.id] == nil {
            change.bones[joint.id] = joint.restLocalTransform
        }
        for (side, offset, sign) in [(body.left, articulation.left, 1.0), (body.right, articulation.right, -1.0)] {
            guard offset.wristRoll != 0 || offset.wristBend != 0 else { continue }
            guard let hand = side.fullHand, let wrist = body.skeleton.joints.first(where: { $0.id == side.hand }),
                  let world = body.skeleton.restWorldMatrices()[side.hand] else {
                throw PolyCoreError.invalidOperation("Wrist posing requires a hand with individual fingers.")
            }
            let axis = world.inverse.transformDirection(hand.axes.columns.0)
            let across = world.inverse.transformDirection(hand.axes.columns.2)
            var local = change.bones[side.hand] ?? wrist.restLocalTransform
            let roll = Quatd(axis: axis, angleDegrees: sign * offset.wristRoll)
            let bend = Quatd(axis: across, angleDegrees: -sign * offset.wristBend)
            local.rotation = (local.rotation * roll * bend).normalized() ?? local.rotation
            change.bones[side.hand] = local
        }
        return change
    }
}

public extension DocumentSnapshot {
    func picturePoseCommand(_ pose: PicturePose, skeletonID: SkeletonID, height: Double, name: String) throws -> (command: DocumentCommand, clipID: ClipID) {
        guard let rig = skeletons[skeletonID] else { throw PolyCoreError.invalidOperation("Choose a figure.") }
        let body = try HumanBones(rig)
        let change = try pose.change(body, height: height, size: BodyMeasure(body, in: self))
        let keys = PoseKeys(poses: [(frame: 0, change: change)])
        let result = try moveClips([("\(name) Picture Pose", keys)], of: rig, fps: 30, replaces: false, owner: name)
        return (result.command, result.clips[0].id)
    }
}
