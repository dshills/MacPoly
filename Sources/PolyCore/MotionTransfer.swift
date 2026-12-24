import Foundation
import simd

/// The motion of one skeleton as whole poses in the world, one after another at an even rate.
/// It can come from a clip, from a file, or from joints found in a video.
public struct SkeletonMotion: Sendable {
    /// Place and turn of every joint in the world, in the order of the skeleton's joints.
    public struct Pose: Sendable {
        public var places: [SIMD3<Double>], turns: [Quatd]
        public init(places: [SIMD3<Double>], turns: [Quatd]) { self.places = places; self.turns = turns }
    }

    public var name: String
    public let skeleton: SkeletonResource
    /// Poses per second.
    public var rate: Double
    /// The last pose of a loop is its first one again. It may stand elsewhere when the loop travels.
    public var poses: [Pose]
    public var loops: Bool
    /// The body around the bones, when a mesh follows them.
    public var size: BodyMeasure?
    /// What brings the figure to its true size, for files that do not say how large their unit is.
    public var lifeScale = 1.0

    public init(name: String, skeleton: SkeletonResource, rate: Double, poses: [Pose], loops: Bool, size: BodyMeasure? = nil) {
        self.name = name
        self.skeleton = skeleton
        self.rate = rate
        self.poses = poses
        self.loops = loops
        self.size = size
    }

    public var seconds: Double { rate > 0 ? Double(max(0, poses.count - 1)) / rate : 0 }

    /// The pose at a time in seconds, even between two samples.
    func pose(at time: Double) -> Pose {
        let x = min(max(time * rate, 0), Double(poses.count - 1)), i = min(Int(x), max(0, poses.count - 2)), t = x - Double(i)
        guard t > 1e-9, i + 1 < poses.count else { return poses[i] }
        let a = poses[i], b = poses[i + 1]
        return Pose(places: zip(a.places, b.places).map { $0 + ($1 - $0) * t }, turns: zip(a.turns, b.turns).map { Quatd.slerp($0, $1, t: t) })
    }
}

public struct MotionTransferSettings: Sendable, Equatable {
    public enum Tempo: String, Sendable, Codable, CaseIterable, Identifiable {
        /// Short legs take quicker steps and long ones slower, as gravity has it.
        case natural
        /// Every moment stays at its time.
        case recorded
        public var id: String { rawValue }
    }
    public enum Travel: String, Sendable, Codable, CaseIterable, Identifiable {
        /// As in the source.
        case keep
        /// Walks on the spot, for a game that moves the figure itself.
        case onTheSpot
        /// Really walks over the ground.
        case overGround
        public var id: String { rawValue }
    }
    public var tempo: Tempo
    public var travel: Travel
    /// Turns the whole motion when it begins facing another way than the target does at rest.
    public var facesForward: Bool
    public var plantsFeet: Bool
    /// Frames per second of the new clip. Nil keeps those of the source, up to 60.
    public var fps: Int?

    public init(tempo: Tempo = .natural, travel: Travel = .keep, facesForward: Bool = true, plantsFeet: Bool = true, fps: Int? = nil) {
        self.tempo = tempo
        self.travel = travel
        self.facesForward = facesForward
        self.plantsFeet = plantsFeet
        self.fps = fps
    }
}

/// A motion worked out for another skeleton.
public struct TransferredMotion: Sendable {
    public let fps: Int
    /// The last frame, or for a loop the frame where it starts again.
    public let frames: Int
    public let loops: Bool
    public let poses: [(frame: Int, change: PoseChange)]
    /// How fast the figure moves over the ground, or the ground below it, in meters per second.
    public let speed: Double
    /// Leg of the target against leg of the source.
    public let scale: Double
    /// How long the new motion takes against the source.
    public let duration: Double
    /// Feet were found and held to the floor while they stand.
    public let plantsFeet: Bool
    public let notes: [String]
}

public enum MotionTransfer {
    static let mostFrames = 20_000, gravity = 9.81

    /// The shortest turn from one direction to another.
    static func arc(_ from: SIMD3<Double>, _ to: SIMD3<Double>) -> Quatd {
        guard let a = from.normalized(), let b = to.normalized() else { return .identity }
        let w = 1 + simd_dot(a, b)
        if w < 1e-9 {
            let other: SIMD3<Double> = abs(a.x) < 0.8 ? [1, 0, 0] : [0, 0, 1]
            return Quatd(axis: simd_cross(a, other), angleDegrees: 180)
        }
        let c = simd_cross(a, b)
        return Quatd(x: c.x, y: c.y, z: c.z, w: w).normalized() ?? .identity
    }

    static func flat(_ v: SIMD3<Double>) -> SIMD3<Double> { [v.x, 0, v.z] }
    static func ease(_ x: Double) -> Double { let t = min(max(x, 0), 1); return t * t * (3 - 2 * t) }
    static func median(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.sorted()[values.count / 2] }

    /// Works `motion` out for `target`. Nothing here knows about documents or files.
    public static func transfer(_ motion: SkeletonMotion, to target: SkeletonResource, match: BoneMatch, size: BodyMeasure? = nil,
                                settings: MotionTransferSettings = .init(), cancelled: () -> Bool = { false }) throws -> TransferredMotion {
        let source = motion.skeleton, count = source.joints.count
        guard motion.rate > 0, motion.rate.isFinite, !motion.poses.isEmpty,
              motion.poses.allSatisfy({ $0.places.count == count && $0.turns.count == count && $0.places.allSatisfy(\.isFinite) }) else {
            throw PolyCoreError.invalidOperation("“\(motion.name)” holds no motion that can be read.")
        }
        let a = Body(source, bones: match.targetParts.bones.compactMapValues { match.sources[$0] }, size: motion.size)
        let b = Body(target, bones: match.targetParts.bones, size: size)
        return try Work(motion, a, b, match, settings).run(cancelled)
    }
}

/// One skeleton at rest, with what a transfer has to know about the body.
private struct Body {
    let rig: SkeletonResource, order: [Int], index: [JointID: Int], parents: [Int?]
    let places: [SIMD3<Double>], turns: [Quatd], worlds: [JointID: simd_double4x4]
    let part: [BodyPart: Int]
    /// The body's own axes in the world: columns are left, up and forward.
    let axes: Quatd
    let isUpright: Bool
    typealias V = SIMD3<Double>
    let floor: Double
    let size: BodyMeasure?
    var forward: SIMD3<Double> { axes.rotate([0, 0, 1]) }
    var left: SIMD3<Double> { axes.rotate([1, 0, 0]) }

    init(_ rig: SkeletonResource, bones: [BodyPart: JointID], size: BodyMeasure?) {
        self.rig = rig
        order = (try? rig.jointOrder()) ?? []
        let table = Dictionary(rig.joints.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a }), worlds = rig.restWorldMatrices()
        self.worlds = worlds
        index = table
        parents = rig.joints.map { $0.parentJointID.flatMap { table[$0] } }
        let spots = rig.joints.map { worlds[$0.id]?.transformPoint(.zero) ?? .zero }
        places = spots
        turns = rig.joints.map { SkeletonMotion.turn(worlds[$0.id] ?? matrix_identity_double4x4) }
        let found = bones.compactMapValues { table[$0] }
        part = found
        var up = SIMD3<Double>(0, 1, 0), upright = true, across = SIMD3<Double>(1, 0, 0)
        if let hips = found[.hips], let top = found[.head] ?? found[.chest], let way = (spots[top] - spots[hips]).normalized(), way.y < 0.5 { up = way; upright = false }
        if let l = found[.leftThigh] ?? found[.leftUpperArm], let r = found[.rightThigh] ?? found[.rightUpperArm] {
            let way = spots[l] - spots[r]
            across = (way - up * simd_dot(way, up)).normalized() ?? across
        }
        // Straight but for rounding stays straight.
        if upright, abs(across.x) > 0.999999 { across = [across.x < 0 ? -1 : 1, 0, 0] }
        axes = Quatd.fromRotationMatrix(simd_double3x3(columns: (across, up, simd_cross(across, up)))).normalized() ?? .identity
        isUpright = upright
        self.size = size
        if let size { floor = size.floor } else if let l = found[.leftFoot], let r = found[.rightFoot] {
            let leg = [BodyPart.leftThigh, .rightThigh].compactMap { found[$0] }.map { simd_distance(spots[$0], spots[l]) }.min() ?? 0
            let ankle = min(spots[l].y, spots[r].y), axes = axes
            let toes = [(l, BodyPart.leftToes), (r, .rightToes)].compactMap { foot, toe in
                found[toe].map { spots[foot].y + Self.level(spots[$0] - spots[foot], axes).inverse.rotate(spots[$0] - spots[foot]).y }
            }.min() ?? ankle
            floor = min(ankle - leg * 0.08, toes - leg * 0.02)
        } else { floor = spots.map(\.y).min() ?? 0 }
    }

    /// Thigh to ankle along the bones.
    func leg(_ side: Int) -> Double? {
        let names = side == 0 ? BodyPart.leftLeg : BodyPart.rightLeg
        guard let thigh = part[names[0]], let foot = part[names[2]] else { return nil }
        guard let shin = part[names[1]] else { return simd_distance(places[thigh], places[foot]) }
        return simd_distance(places[thigh], places[shin]) + simd_distance(places[shin], places[foot])
    }
    var tall: Double {
        let box = places.reduce((low: SIMD3<Double>(repeating: .infinity), high: SIMD3<Double>(repeating: -.infinity))) { (simd_min($0.low, $1), simd_max($0.high, $1)) }
        return places.isEmpty ? 0 : (box.high - box.low).max()
    }

    /// The turn from a flat foot to the foot at rest. Some armatures rest with their toes hanging down, which says nothing about how they stand.
    func level(_ side: Int) -> Quatd {
        guard let foot = part[side == 0 ? .leftFoot : .rightFoot], let toe = part[side == 0 ? .leftToes : .rightToes] else { return .identity }
        return Self.level(places[toe] - places[foot], axes)
    }
    private static func level(_ foot: V, _ axes: Quatd) -> Quatd {
        guard let way = foot.normalized(), simd_dot(way, axes.rotate([0, 1, 0])) < -0.85 else { return .identity }
        // Flat, the ball of a foot lies in front of the ankle and a little lower.
        return MotionTransfer.arc(axes.rotate([0, -0.4, 1]), way)
    }

    func shoe(_ side: Int) -> Shoe? {
        guard let foot = part[side == 0 ? .leftFoot : .rightFoot], let leg = leg(side) else { return nil }
        let level = level(side), down = V(0, floor - places[foot].y, 0), reach = size?.toe ?? leg * 0.2
        let joint = part[side == 0 ? .leftToes : .rightToes].map { level.inverse.rotate(places[$0] - places[foot]) }
        let ball = joint.map { simd_dot($0, forward) }.flatMap { $0 > leg * 0.02 ? $0 : nil } ?? reach * 0.6
        return Shoe(level: level, joint: joint ?? forward * ball + down, heel: forward * -(size?.heel ?? leg * 0.07) + down, ball: forward * ball + down,
                    tip: forward * max(size?.toe ?? ball * 1.5, ball * 1.05) + down)
    }
}

/// A flat shoe, measured from the ankle. Its front turns around the joint of the toes.
private struct Shoe {
    let level: Quatd, joint, heel, ball, tip: SIMD3<Double>
    /// Heel, ball and tip, when the foot and the toes are turned from rest like this.
    func points(_ foot: Quatd, _ toes: Quatd?) -> [SIMD3<Double>] {
        let own = foot * level, front = toes.map { $0 * level } ?? own, hinge = own.rotate(joint)
        return [own.rotate(heel), own.rotate(ball), hinge + front.rotate(ball - joint), hinge + front.rotate(tip - joint)]
    }
}

extension SkeletonMotion {
    /// The rotation in a matrix that may also scale.
    static func turn(_ m: simd_double4x4) -> Quatd {
        func unit(_ c: SIMD4<Double>) -> SIMD3<Double> { SIMD3(c.x, c.y, c.z).normalized() ?? .zero }
        return Quatd.fromRotationMatrix(simd_double3x3(columns: (unit(m.columns.0), unit(m.columns.1), unit(m.columns.2)))).normalized() ?? .identity
    }

    /// A pose from the world matrices of the joints.
    public static func pose(_ worlds: [JointID: simd_double4x4], of skeleton: SkeletonResource) -> Pose {
        let all = skeleton.joints.map { worlds[$0.id] ?? matrix_identity_double4x4 }
        return Pose(places: all.map { $0.transformPoint(.zero) }, turns: all.map(turn))
    }
}

private struct Work {
    typealias V = SIMD3<Double>
    let motion: SkeletonMotion, a: Body, b: Body, match: BoneMatch, settings: MotionTransferSettings
    /// Source bone by target bone, as indices.
    let driver: [Int?]
    /// Target bones between two driven ones of the trunk: they share the turn.
    let shared: [Int: (low: Int, high: Int, t: Double)]
    let hips: Int, sourceHips: Int
    let hasLegs: Bool
    let scale: Double, leg: Double

    init(_ motion: SkeletonMotion, _ a: Body, _ b: Body, _ match: BoneMatch, _ settings: MotionTransferSettings) throws {
        self.motion = motion; self.a = a; self.b = b; self.match = match; self.settings = settings
        let driver = b.rig.joints.map { match.sources[$0.id].flatMap { a.index[$0] } }
        self.driver = driver
        // The bone that carries the whole figure.
        guard let root = b.part[.hips].flatMap({ driver[$0] == nil ? nil : $0 }) ?? b.order.first(where: { driver[$0] != nil }), let other = driver[root] else {
            throw PolyCoreError.invalidOperation("No bone of “\(b.rig.name)” was matched with one of “\(a.rig.name)”. Match at least the hips.")
        }
        hips = root
        sourceHips = other
        var between = [Int: (low: Int, high: Int, t: Double)]()
        for (low, high) in [(BodyPart.hips, BodyPart.chest), (.chest, .head)] {
            guard let bottom = b.part[low], let top = b.part[high], driver[bottom] != nil, driver[top] != nil else { continue }
            var path = [top], at = b.parents[top]
            while let i = at, i != bottom { path.append(i); at = b.parents[i] }
            guard at == bottom else { continue }
            path.append(bottom)
            path.reverse()
            for (n, bone) in path.enumerated() where driver[bone] == nil && !match.corrected.contains(b.rig.joints[bone].id) {
                let under = (0..<n).last { driver[path[$0]] != nil }!, over = (n..<path.count).first { driver[path[$0]] != nil }!
                between[bone] = (path[under], path[over], Double(n - under) / Double(over - under))
            }
        }
        shared = between
        let long = [0, 1].map { side in (a.leg(side), b.leg(side)) }
        hasLegs = long.allSatisfy { ($0.0 ?? 0) > 1e-6 && ($0.1 ?? 0) > 1e-6 } && root == b.part[.hips] && b.part[.leftShin] != nil && b.part[.rightShin] != nil
        if hasLegs {
            leg = (long[0].1! + long[1].1!) / 2
            scale = leg / ((long[0].0! + long[1].0!) / 2)
        } else {
            leg = max(b.tall, 1e-6) / 2
            scale = a.tall > 1e-6 && b.tall > 1e-6 ? b.tall / a.tall : 1
        }
    }

    /// What one moment of the source says, in the world and the size of the target. The ground is at zero height.
    struct Moment {
        /// How each target bone is turned from rest. Nil for bones that go along with their parent.
        var turns: [Quatd?]
        var hips: V
        /// How firmly both hands hold one thing, and where the left wrist is, seen from the right one.
        var hold = 0.0, grip = V.zero
        var ankles: [V] = [], thighs: [V] = [], soles: [[V]] = []
    }

    func run(_ cancelled: () -> Bool) throws -> TransferredMotion {
        var notes = [String]()
        // Time.
        let grown = scale / max(motion.lifeScale, 1e-9), tempo = settings.tempo == .natural && abs(grown - 1) > 0.03 ? grown.squareRoot() : 1
        var fps = settings.fps ?? Int(motion.rate.rounded())
        if settings.fps == nil { while fps > 60 { fps = (fps + 1) / 2 } }
        guard (TimeClock.minFPS...TimeClock.maxFPS).contains(fps) else { throw PolyCoreError.invalidOperation("Use 1 to \(TimeClock.maxFPS) frames per second.") }
        let last = motion.poses.count < 2 ? 0 : max(motion.loops ? 2 : 1, Int((motion.seconds * tempo * Double(fps)).rounded()))
        guard last <= MotionTransfer.mostFrames else { throw PolyCoreError.invalidOperation("“\(motion.name)” would need \(last) frames. Bring at most \(MotionTransfer.mostFrames), or lower the frames per second.") }
        let dt = 1 / Double(fps), loops = motion.loops && last > 1

        // Directions. `toBody` carries directions of the target at rest to the source at rest, `heading` the source's world to the target's.
        let toBody = a.axes * b.axes.inverse
        var heading = a.isUpright && b.isUpright ? b.axes * a.axes.inverse : .identity
        let aligned = align(toBody)
        func turned(_ pose: SkeletonMotion.Pose, _ bone: Int) -> Quatd? {
            driver[bone].map { s in heading * pose.turns[s] * a.turns[s].inverse * toBody * aligned[bone] }
        }
        let sampled = (0...last).map { motion.pose(at: last == 0 ? 0 : motion.seconds * Double($0) / Double(last)) }
        if settings.facesForward, b.part[.leftThigh] != nil {
            let look = loops ? sampled[...] : sampled.prefix(max(1, fps / 2))
            var ahead = V.zero
            for pose in look { ahead += MotionTransfer.flat(turned(pose, hips)!.rotate(b.forward)) }
            if let way = ahead.normalized() {
                let angle = atan2(simd_dot(way, b.left), simd_dot(way, b.forward)) * 180 / .pi
                // A figure that merely twists its hips a little faces forward.
                if abs(angle) > 25 { heading = Quatd(axis: [0, 1, 0], angleDegrees: -angle) * heading }
            }
        }

        // The floor the source walks on.
        let shoes = hasLegs ? [a.shoe(0)!, a.shoe(1)!] : [], feet = hasLegs ? [BodyPart.leftFoot, .rightFoot].map { a.part[$0]! } : []
        let thighs = hasLegs ? [BodyPart.leftThigh, .rightThigh].map { a.part[$0]! } : [], toes = [BodyPart.leftToes, .rightToes].map { a.part[$0] }
        /// Heel, ball and tip of a shoe of the source, from its ankle.
        func shoe(_ pose: SkeletonMotion.Pose, _ side: Int) -> [V] {
            shoes[side].points(pose.turns[feet[side]] * a.turns[feet[side]].inverse, toes[side].map { pose.turns[$0] * a.turns[$0].inverse })
        }
        let ground = sourceFloor(sampled, feet, shoe, notes: &notes)

        // The way over the ground.
        let restHips = a.places[sourceHips]
        var origin = restHips
        if simd_length(MotionTransfer.flat(sampled[0].places[sourceHips] - restHips)) * scale > leg * 0.25 { origin = sampled[0].places[sourceHips] }
        let home = b.places[hips]
        // Hips keep their height over the ankles of a standing figure, in leg lengths.
        var lift = home.y - scale * (restHips.y - a.floor)
        if hasLegs {
            func mean(_ body: Body, _ l: BodyPart, _ r: BodyPart) -> Double { (body.places[body.part[l]!].y + body.places[body.part[r]!].y) / 2 }
            let ankleB = mean(b, .leftFoot, .rightFoot), ankleA = mean(a, .leftFoot, .rightFoot) - a.floor
            lift = ankleB + home.y - mean(b, .leftThigh, .rightThigh) - scale * (ankleA + restHips.y - mean(a, .leftThigh, .rightThigh))
        }
        func place(_ p: V) -> V {
            var q = heading.rotate(MotionTransfer.flat(p - origin)) * scale
            q.y = (p.y - ground) * scale
            return q
        }
        func moment(_ pose: SkeletonMotion.Pose) -> Moment {
            var m = Moment(turns: b.rig.joints.indices.map { turned(pose, $0) }, hips: place(pose.places[sourceHips]))
            for (bone, way) in shared { if let low = m.turns[way.low], let high = m.turns[way.high] { m.turns[bone] = Quatd.slerp(low, high, t: way.t) } }
            for side in feet.indices {
                m.ankles.append(place(pose.places[feet[side]]))
                m.thighs.append(place(pose.places[thighs[side]]))
                m.soles.append(shoe(pose, side).map { heading.rotate($0) * scale + m.ankles[side] })
            }
            return m
        }
        var once = sampled.map(moment)
        for (f, hold) in holds(sampled, dt, loops).enumerated() where hold.firm > 0 {
            once[f].hold = hold.firm
            once[f].grip = toBody.inverse.rotate(hold.grip)
        }
        // A loop runs three times, and the middle one is kept. So what comes before its start is what comes before its end.
        let step = loops ? MotionTransfer.flat(once[last].hips - once[0].hips) : .zero
        let first = loops ? last : 0, total = loops ? 3 * last + 1 : last + 1
        var all = (0..<total).map { frame -> Moment in
            guard loops else { return once[frame] }
            let turn = min(frame / last, 2), way = step * Double(turn - 1)
            var m = once[frame - turn * last]
            m.hips += way
            for side in feet.indices { m.ankles[side] += way; m.thighs[side] += way; m.soles[side] = m.soles[side].map { $0 + way } }
            return m
        }
        if cancelled() { throw CancellationError() }

        // On a treadmill the ground goes by below the feet. Take that away, so that a standing foot stands.
        let belt = treadmill(all, dt)
        for f in all.indices {
            let way = belt * (Double(f - first) * dt)
            all[f].hips -= way
            for side in feet.indices { all[f].ankles[side] -= way; all[f].thighs[side] -= way; all[f].soles[side] = all[f].soles[side].map { $0 - way } }
        }

        // Where the hips and the feet of the target go.
        let homeFlat = MotionTransfer.flat(home)
        var hipway = all.map { homeFlat + MotionTransfer.flat($0.hips) + [0, $0.hips.y + lift, 0] }
        var goals = [[V]](), stands = [[Bool]]()
        if hasLegs {
            for side in 0..<2 {
                let found = settings.plantsFeet ? standing(all.map { $0.soles[side] }, dt) : [Bool](repeating: false, count: total)
                stands.append(found)
                goals.append(steps(side, all, hipway, found, dt))
            }
            let down = sink(hipway, all, goals, stands, fps)
            for f in hipway.indices { hipway[f].y -= down[f] }
            if settings.plantsFeet, !stands.joined().contains(true) { notes.append("No foot stands in this motion, so none was held to the floor.") }
        } else if settings.plantsFeet { notes.append("Two legs were not found on both armatures, so feet were not held to the floor.") }

        // The way that stays in the clip.
        let whole = Double(last) * dt, net = MotionTransfer.flat(hipway[first + last] - hipway[first])
        var drift = V.zero
        switch settings.travel {
        case .keep: drift = belt
        case .overGround: break
        case .onTheSpot: drift = whole > 0 && simd_length(net) > leg * 0.3 ? net * (-1 / whole) : belt
        }
        let carried = simd_length(net + drift * whole), stays = loops && carried < leg * 0.02
        if loops, !stays { notes.append("The figure travels, so the clip ends one stride ahead instead of starting again.") }
        let speed = simd_length(drift) > 1e-9 ? simd_length(drift) : whole > 0 ? simd_length(net) / whole : 0

        var poses = [(frame: Int, change: PoseChange)](), loose = Set<UUID>()
        for frame in 0...(stays ? last - 1 : last) {
            if frame % 32 == 0, cancelled() { throw CancellationError() }
            let f = first + frame, way = drift * (Double(frame) * dt)
            poses.append((frame, change(all[f], hips: hipway[f], ankles: goals.map { $0[f] }, way: way, loose: &loose)))
        }
        // Knees and elbows whose fixed aim suits the whole motion keep it.
        for i in poses.indices { poses[i].change.poles = poses[i].change.poles.filter { loose.contains($0.key) } }
        return TransferredMotion(fps: fps, frames: last, loops: stays, poses: poses, speed: speed < leg * 0.02 ? 0 : speed, scale: scale, duration: tempo,
                                 plantsFeet: stands.joined().contains(true), notes: notes)
    }

    // MARK: Rest poses

    /// Turns that bring the limbs of the target at rest into line with those of the source at rest, so that an arm that hangs in one
    /// and is stretched out in the other still points the same way in every pose.
    private func align(_ toBody: Quatd) -> [Quatd] {
        var result = [Quatd](repeating: .identity, count: b.rig.joints.count)
        let limbs = [BodyPart.leftArm, BodyPart.rightArm, BodyPart.leftLeg, BodyPart.rightLeg]
        var next = [Int: (BodyPart, BodyPart)](), starts = Set<Int>()
        for limb in limbs {
            for (from, to) in zip(limb, limb.dropFirst()) { if let bone = b.part[from] { next[bone] = (from, to) } }
            if let bone = b.part[limb[0]] { starts.insert(bone) }
        }
        let feet = [BodyPart.leftFoot, .rightFoot, .leftToes, .rightToes].compactMap { b.part[$0] }
        for bone in b.order {
            let above = starts.contains(bone) ? Quatd.identity : b.parents[bone].map { result[$0] } ?? .identity
            result[bone] = above
            if let at = feet.firstIndex(of: bone) { result[bone] = toBody.inverse * a.level(at % 2) * toBody * b.level(at % 2).inverse }
            if let (from, to) = next[bone], driver[bone] != nil, let x = b.part[from], let y = b.part[to], let p = a.part[from], let q = a.part[to] {
                let own = above.rotate(b.places[y] - b.places[x]), other = toBody.inverse.rotate(a.places[q] - a.places[p])
                result[bone] = MotionTransfer.arc(own, other) * above
            }
        }
        return result
    }

    // MARK: The ground

    /// Height of the floor in the source's world. Many capture files rest with the hips at zero and stand elsewhere.
    private func sourceFloor(_ poses: [SkeletonMotion.Pose], _ feet: [Int], _ shoe: (SkeletonMotion.Pose, Int) -> [V], notes: inout [String]) -> Double {
        guard hasLegs else { return a.floor }
        let long = leg / scale
        let low = poses.map { pose in feet.indices.map { side in pose.places[feet[side]].y + (shoe(pose, side).map(\.y).min() ?? 0) }.min() ?? 0 }
        let floor = low.sorted()[low.count / 20]
        if abs(floor - a.floor) < long * 0.08 { return a.floor }
        // Time near the lowest height means that something stands there.
        let near = Double(low.count { $0 < floor + long * 0.05 }) / Double(low.count)
        if floor < a.floor || abs(a.places[sourceHips].y) < long * 0.3 || near > 0.3 { return floor }
        return a.floor
    }

    /// How fast the ground goes by below feet that stand, or zero when they stand still.
    private func treadmill(_ all: [Moment], _ dt: Double) -> V {
        guard hasLegs, all.count > 2 else { return .zero }
        var ways = [V]()
        for side in 0..<2 {
            for f in 0..<all.count - 1 {
                let p = all[f].soles[side], q = all[f + 1].soles[side]
                guard let c = p.indices.filter({ p[$0].y < leg * 0.03 && q[$0].y < leg * 0.03 }).min(by: { p[$0].y + q[$0].y < p[$1].y + q[$1].y }) else { continue }
                ways.append(MotionTransfer.flat(q[c] - p[c]) / dt)
            }
        }
        let way = V(MotionTransfer.median(ways.map(\.x)), 0, MotionTransfer.median(ways.map(\.z))), speed = simd_length(way)
        guard speed > leg * 0.06, Double(ways.count { simd_distance($0, way) < speed * 0.35 }) > Double(ways.count) * 0.5 else { return .zero }
        return way
    }

    /// The frames in which a foot stands: some point of the shoe is low and still.
    private func standing(_ soles: [[V]], _ dt: Double) -> [Bool] {
        let still = 0.2 * (MotionTransfer.gravity * leg).squareRoot() * dt, high = leg * 0.05
        var result = soles.indices.map { f in
            soles[f].indices.contains { c in
                guard soles[f][c].y < high else { return false }
                return [f - 1, f + 1].contains { soles.indices.contains($0) && simd_distance(MotionTransfer.flat(soles[$0][c]), MotionTransfer.flat(soles[f][c])) < still && abs(soles[$0][c].y - soles[f][c].y) < still }
                    || soles.count == 1
            }
        }
        // Noise neither lifts a foot for a moment nor sets it down for one.
        func smooth(_ value: Bool, _ seconds: Double) {
            var start = 0
            while start < result.count {
                guard result[start] == value else { start += 1; continue }
                var end = start
                while end + 1 < result.count, result[end + 1] == value { end += 1 }
                if start > 0, end < result.count - 1, Double(end - start + 1) * dt < seconds { for f in start...end { result[f] = !value } }
                start = end + 1
            }
        }
        smooth(false, 0.05)
        smooth(true, 0.07)
        return result
    }

    // MARK: Hands

    /// Finds where both hands hold one thing: they are close, and the left one keeps its place as seen from the right one, while they move.
    private func holds(_ poses: [SkeletonMotion.Pose], _ dt: Double, _ loops: Bool) -> [(firm: Double, grip: V)] {
        let none = poses.map { _ in (firm: 0.0, grip: V.zero) }
        guard poses.count > 2, (BodyPart.leftArm + BodyPart.rightArm).allSatisfy({ b.part[$0].map { driver[$0] != nil } ?? false }), let left = a.part[.leftHand], let right = a.part[.rightHand],
              let shoulder = a.part[.rightUpperArm], let elbow = a.part[.rightForearm] else { return none }
        let arm = simd_distance(a.places[shoulder], a.places[elbow]) + simd_distance(a.places[elbow], a.places[right])
        let seen = poses.map { p in (p.turns[right] * a.turns[right].inverse).inverse.rotate(p.places[left] - p.places[right]) }
        let near = seen.indices.map { f in
            simd_length(seen[f]) < arm * 0.6 && [f - 1, f + 1].allSatisfy { !seen.indices.contains($0) || simd_distance(seen[$0], seen[f]) < arm * 0.5 * dt }
        }
        var firm = [Double](repeating: 0, count: seen.count), start = 0
        while start < near.count {
            guard near[start] else { start += 1; continue }
            var end = start
            while end + 1 < near.count, near[end + 1] { end += 1 }
            // Hands that only pass each other hold nothing.
            if Double(end - start) * dt > 0.2 || end - start == near.count - 1 {
                for f in start...end {
                    let since = start == 0 ? 1 : Double(f - start + 1) * dt / 0.1, until = end == near.count - 1 ? 1 : Double(end - f + 1) * dt / 0.1
                    firm[f] = MotionTransfer.ease(min(since, until))
                }
            }
            start = end + 1
        }
        if loops { let ends = min(firm[0], firm[firm.count - 1]); firm[0] = ends; firm[firm.count - 1] = ends }
        return zip(firm, seen).map { ($0, $1) }
    }

    /// Brings both wrists to where they hold the same thing, in reach of both arms.
    private func hold(_ m: Moment, _ turns: inout [Quatd?], _ at: inout [V]) {
        let arms = [BodyPart.leftArm, BodyPart.rightArm].map { $0.map { b.part[$0]! } }
        func long(_ body: Body, _ bones: [Int]) -> Double { simd_distance(body.places[bones[0]], body.places[bones[1]]) + simd_distance(body.places[bones[1]], body.places[bones[2]]) }
        let reach = arms.map { long(b, $0) }, theirs = [BodyPart.leftArm, BodyPart.rightArm].map { long(a, $0.map { a.part[$0]! }) }
        let grip = turns[arms[1][2]]!.rotate(m.grip) * ((reach[0] + reach[1]) / max(theirs[0] + theirs[1], 1e-9))
        var middle = (at[arms[0][2]] + at[arms[1][2]]) / 2
        // Toward the shoulders until both arms get there.
        for _ in 0..<12 {
            for (side, half) in [(0, 0.5), (1, -0.5)] {
                let way = middle + grip * half - at[arms[side][0]], d = simd_length(way), most = reach[side] * 0.99
                if d > most { middle -= way * (1 - most / d) }
            }
        }
        for (side, half) in [(0, 0.5), (1, -0.5)] {
            let bones = arms[side], old = at[bones[2]], goal = old + (middle + grip * half - old) * m.hold
            let solved = bend(at[bones[0]], turns[bones[0]]!, turns[bones[1]]!, b.places[bones[1]] - b.places[bones[0]], b.places[bones[2]] - b.places[bones[1]], to: goal, ahead: turns[bones[0]]!.rotate(b.forward * -1))
            turns[bones[0]] = solved.upper
            turns[bones[1]] = solved.lower
        }
        for i in b.order where i != hips { if let p = b.parents[i] { at[i] = at[p] + turns[p]!.rotate(b.places[i] - b.places[p]) } }
    }

    // MARK: Feet

    /// Where an ankle of the target goes: as the source's leg points, and at one spot of the floor while the foot stands.
    private func steps(_ side: Int, _ all: [Moment], _ hipway: [V], _ stands: [Bool], _ dt: Double) -> [V] {
        let names = side == 0 ? BodyPart.leftLeg : BodyPart.rightLeg
        let thigh = b.part[names[0]]!, foot = b.part[names[2]]!, toe = b.part[side == 0 ? .leftToes : .rightToes], shoe = b.shoe(side)!, floor = b.floor
        let own = b.leg(side)! / (a.leg(side)! * scale)
        let natural = all.indices.map { f in
            hipway[f] + (all[f].turns[hips] ?? .identity).rotate(b.places[thigh] - b.places[hips]) + (all[f].ankles[side] - all[f].thighs[side]) * own
        }
        // The shoe in each frame, from the ankle.
        let shoes = all.map { m -> [V] in
            let turn = m.turns[foot] ?? .identity
            return shoe.points(turn, toe.map { m.turns[$0] ?? turn })
        }
        let under = shoes.map { $0.map(\.y).min()! }
        var result = natural, spans = [ClosedRange<Int>](), start: Int?
        for f in 0...stands.count {
            if f < stands.count, stands[f] { if start == nil { start = f } } else if let s = start { spans.append(s...(f - 1)); start = nil }
        }
        for span in spans {
            var at = MotionTransfer.flat(natural[span.lowerBound]), off = V.zero, spots = [at]
            for f in span.dropFirst() {
                // The lowest point of the shoe holds still while the foot rolls over it.
                let p = shoes[f - 1], q = shoes[f], c = p.indices.min { p[$0].y - under[f - 1] + q[$0].y - under[f] < p[$1].y - under[f - 1] + q[$1].y - under[f] }!
                at += MotionTransfer.flat(p[c] - q[c])
                spots.append(at)
            }
            for (spot, f) in zip(spots, span) { off += MotionTransfer.flat(natural[f]) - spot }
            off /= Double(spots.count)
            for (spot, f) in zip(spots, span) { result[f] = spot + off; result[f].y = floor - under[f] }
        }
        // In the air the foot goes from one spot to the next, and never through the floor.
        func gap(_ f: Int) -> V { result[f] - natural[f] }
        let edges = [nil] + spans.map(Optional.some) + [nil]
        for (before, after) in zip(edges, edges.dropFirst()) {
            let from = before.map { $0.upperBound + 1 } ?? 0, to = after.map { $0.lowerBound - 1 } ?? all.count - 1
            guard from <= to else { continue }
            let leave = before.map { gap($0.upperBound) }, land = after.map { gap($0.lowerBound) }
            for f in from...to {
                let t = Double(f - from + 1) / Double(to - from + 2)
                // Over the ground the foot goes evenly from one spot to the next. Its height is that of the source again soon after it lifts off.
                var way = V.zero
                switch (leave, land) {
                case let (x?, y?): way = x + (y - x) * MotionTransfer.ease(t)
                case let (x?, nil): way = x
                case let (nil, y?): way = y
                case (nil, nil): break
                }
                let soon = min(max(1, 0.12 / dt), Double(to - from + 2) / 2)
                way.y = (leave?.y ?? 0) * (1 - MotionTransfer.ease(Double(f - from + 1) / soon)) + (land?.y ?? 0) * (1 - MotionTransfer.ease(Double(to - f + 1) / soon))
                result[f] = natural[f] + way
                if settings.plantsFeet {
                    // A foot that is on its way clears the floor, the sooner the farther it is from where it stood or will stand.
                    let near = [before.map { result[$0.upperBound] }, after.map { result[$0.lowerBound] }].compactMap { $0 }.map { simd_length(MotionTransfer.flat($0 - result[f])) }.min() ?? 0
                    result[f].y = max(result[f].y, floor - under[f] + 0.018 * leg * min(1, near / (0.05 * leg)))
                }
            }
        }
        return result
    }

    /// How far the hips have to come down, so that every standing foot stays in reach. Smooth, so nothing pops.
    private func sink(_ hipway: [V], _ all: [Moment], _ goals: [[V]], _ stands: [[Bool]], _ fps: Int) -> [Double] {
        var need = [Double](repeating: 0, count: all.count)
        for side in 0..<2 {
            let long = b.leg(side)! * 0.997, thigh = b.part[side == 0 ? .leftThigh : .rightThigh]!
            for f in all.indices where stands[side][f] {
                let hip = hipway[f] + (all[f].turns[hips] ?? .identity).rotate(b.places[thigh] - b.places[hips]), way = goals[side][f] - hip
                need[f] = max(need[f], hip.y - goals[side][f].y - max(0, long * long - way.x * way.x - way.z * way.z).squareRoot())
            }
        }
        guard need.contains(where: { $0 > 0 }) else { return need }
        let wide = max(1, fps / 10), range = need.indices
        // The highest need around each frame, then its mean over the same width, is never less than the need itself.
        let most = range.map { f in need[max(0, f - wide)...min(range.upperBound - 1, f + wide)].max()! }
        return range.map { f in
            let near = (f - wide...f + wide).map { most[min(max($0, 0), range.upperBound - 1)] }
            return near.reduce(0, +) / Double(near.count)
        }
    }

    // MARK: One pose

    private func change(_ m: Moment, hips start: V, ankles: [V], way: V, loose: inout Set<UUID>) -> PoseChange {
        let rig = b.rig
        var turns = m.turns, at = [V](repeating: .zero, count: rig.joints.count), change = PoseChange()
        let limbs = Dictionary([(BodyPart.leftLeg, 0), (BodyPart.rightLeg, 1), (BodyPart.leftArm, 2), (BodyPart.rightArm, 3)].compactMap { parts, kind -> (Int, ([Int], Int))? in
            let bones = parts.compactMap { b.part[$0] }
            return bones.count == 3 && driver[bones[0]] != nil ? (bones[0], (bones, kind)) : nil
        }, uniquingKeysWith: { a, _ in a })
        for i in b.order {
            let parent = b.parents[i], above = parent.flatMap { turns[$0] } ?? .identity
            at[i] = i == hips ? start : parent.map { at[$0] + above.rotate(b.places[i] - b.places[$0]) } ?? b.places[i]
            let own = turns[i] ?? above
            turns[i] = own
            guard let (bones, kind) = limbs[i] else { continue }
            let lower = turns[bones[1]] ?? own
            let upperway = b.places[bones[1]] - b.places[i], lowerway = b.places[bones[2]] - b.places[bones[1]]
            let end = at[i] + own.rotate(upperway) + lower.rotate(lowerway)
            var wanted = end
            if kind < 2 { if ankles.indices.contains(kind) { wanted = ankles[kind] } } else { wanted = clear(end, from: at[i], chest: b.part[.chest].flatMap { turns[$0] } ?? .identity, isLeft: kind == 2) }
            let solved = bend(at[i], own, lower, upperway, lowerway, to: wanted, ahead: own.rotate(b.forward * (kind < 2 ? 1 : -1)))
            turns[i] = solved.upper
            turns[bones[1]] = solved.lower
        }
        if m.hold > 0 { hold(m, &turns, &at) }
        for i in b.order {
            let bone = rig.joints[i], parent = b.parents[i], over = parent.map { turns[$0]! * b.turns[$0] } ?? .identity
            var local = bone.restLocalTransform
            local.rotation = (over.inverse * (turns[i]! * b.turns[i])).normalized() ?? local.rotation
            if i == hips {
                // Bones above the hips stay at rest.
                let home = parent.flatMap { b.worlds[rig.joints[$0].id] } ?? matrix_identity_double4x4
                local.translation = home.inverse.transformPoint(start + way)
            }
            let isStill = local.rotation.angularDistanceRadians(to: bone.restLocalTransform.rotation) < 1e-7
            if i == hips || !isStill || rig.poseOverrides[bone.id] != nil { change.bones[bone.id] = local }
        }
        for goal in rig.ikConstraints where goal.weight > 0 {
            guard let end = b.index[goal.endEffectorJointID] else { continue }
            change.goals[goal.id] = at[end] + way
            guard let fixed = goal.poleTargetPosition, goal.chainLength == 2, let middle = b.parents[end], let top = b.parents[middle] else { continue }
            // The knee or elbow aims where the motion bends it. A nearly straight one has no aim to miss.
            let long = simd_distance(b.places[top], b.places[middle]), dir = (at[end] - at[top]).normalized() ?? [0, -1, 0]
            func off(_ p: V) -> V { p - dir * simd_dot(p, dir) }
            let bent = off(at[middle] - at[top]), sideways = bent.normalized() ?? off(turns[top]!.rotate(b.forward)).normalized() ?? [0, 0, 1]
            change.poles[goal.id] = at[middle] + sideways * long * 2 + way
            if simd_length(bent) > long * 0.05, goal.poleObjectID != nil || simd_dot(off(fixed - way - at[top]).normalized() ?? .zero, sideways) < cos(8 * .pi / 180) { loose.insert(goal.id) }
        }
        return change
    }

    /// A hanging hand stays outside a body that is broader than the source's.
    private func clear(_ hand: V, from shoulder: V, chest: Quatd, isLeft: Bool) -> V {
        guard let size = b.size, size.arm > 1e-6 else { return hand }
        let out = b.left * (isLeft ? 1 : -1), from = chest.inverse.rotate(hand - shoulder), x = simd_dot(from, out)
        let low = MotionTransfer.ease((-from.y / size.arm - 0.35) / 0.3) * (1 - MotionTransfer.ease((abs(simd_dot(from, b.forward)) / size.arm - 0.4) / 0.2))
        let need = size.clearance * low + x * (1 - low)
        guard need > x + 1e-6 else { return hand }
        var moved = from + out * (need - x)
        let long = simd_length(moved), most = max(simd_length(from), size.arm * 0.985)
        if long > most { moved *= most / long }
        return shoulder + chest.rotate(moved)
    }

    /// Bends a limb so that it ends at `goal`, in the plane in which it is bent already.
    private func bend(_ root: V, _ upper: Quatd, _ lower: Quatd, _ upperway: V, _ lowerway: V, to goal: V, ahead: V)
        -> (upper: Quatd, lower: Quatd, end: V, out: V, depth: Double) {
        let joint = root + upper.rotate(upperway), end = joint + lower.rotate(lowerway), l1 = simd_length(upperway), l2 = simd_length(lowerway)
        func off(_ p: V, _ dir: V) -> V { p - dir * simd_dot(p, dir) }
        let now = (end - root).normalized() ?? upper.rotate(upperway), bent = off(joint - root, now), depth = simd_length(bent) / max(l1, 1e-9)
        // A nearly straight limb has no plane of its own. It bends as such a joint does.
        let sure = MotionTransfer.ease((depth - 0.02) / 0.10), own = (bent.normalized() ?? .zero) * sure + (off(ahead, now).normalized() ?? .zero) * (1 - sure)
        let toGoal = goal - root, dir = toGoal.normalized() ?? now
        let out = off(own, dir).normalized() ?? off(ahead, dir).normalized() ?? [0, 0, 1]
        guard simd_distance(goal, end) > 1e-7, l1 > 1e-9, l2 > 1e-9 else { return (upper, lower, end, bent.normalized() ?? out, depth) }
        let d = min(max(simd_length(toGoal), abs(l1 - l2) * 1.001 + 1e-9), (l1 + l2) * 0.99999), cosine = (l1 * l1 + d * d - l2 * l2) / (2 * l1 * d)
        let high = max(0, 1 - cosine * cosine).squareRoot(), knee = root + dir * (l1 * cosine) + out * (l1 * high), tip = root + dir * d
        return (MotionTransfer.arc(joint - root, knee - root) * upper, MotionTransfer.arc(end - joint, tip - knee) * lower, tip, out, high)
    }
}
