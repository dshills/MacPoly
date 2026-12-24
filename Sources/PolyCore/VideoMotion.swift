import Foundation
import simd

/// The points of a body that can be told in a picture.
public enum BodyPoint: String, Sendable, Codable, CaseIterable {
    case hips, chest, neck, head
    case leftShoulder, leftElbow, leftWrist, leftHip, leftKnee, leftAnkle
    case rightShoulder, rightElbow, rightWrist, rightHip, rightKnee, rightAnkle
}

/// One person in one picture of a video.
public struct SeenBody: Sendable {
    public struct Spot: Sendable {
        /// Pixels from the left and from the bottom.
        public var place: SIMD2<Double>
        /// From 0 to 1.
        public var trust: Double
        public init(_ place: SIMD2<Double>, trust: Double) { self.place = place; self.trust = trust }
    }

    /// Seconds from the start of the video.
    public var time: Double
    /// In meters, as seen by somebody who faces the body: x to its left, y up, z toward its front. It does not say how the body is turned to the camera.
    public var body: [BodyPoint: SIMD3<Double>]
    /// The same points in the picture, which are far more exact but know no depth.
    public var picture: [BodyPoint: Spot]

    public init(time: Double, body: [BodyPoint: SIMD3<Double>], picture: [BodyPoint: Spot]) {
        self.time = time
        self.body = body
        self.picture = picture
    }
}

/// Works out a move from what was seen in the pictures of a video, taken by one camera that stands still.
///
/// A picture tells well where a limb points to the side and up, and badly how far it points toward the camera. The body in three
/// dimensions tells that a little better, but not how the body is turned. So the turn is found first, by laying the body over the
/// picture, and then both are joined over the whole length of the video.
public enum VideoMotion {
    typealias V = SIMD3<Double>

    static let limbs: [(from: BodyPoint, to: BodyPoint)] = [
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist), (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle), (.rightHip, .rightKnee), (.rightKnee, .rightAnkle)]
    /// Lines through the trunk that tell how the body is turned.
    static let lines: [(from: BodyPoint, to: BodyPoint)] = [(.rightHip, .leftHip), (.rightShoulder, .leftShoulder), (.hips, .neck), (.neck, .head)]
    /// Pictures a second that the move gets.
    public static let mostRate = 60.0

    /// - Parameter lengths: How long the eight limbs are, if that is known better than the pictures tell. Any unit.
    public static func motion(from seen: [SeenBody], name: String, lengths known: [Double]? = nil, cancelled: () -> Bool = { false }) throws -> SkeletonMotion {
        let seen = seen.filter { body in BodyPoint.allCases.allSatisfy { body.body[$0] != nil } }.sorted { $0.time < $1.time }
        guard seen.count >= 5, let first = seen.first?.time, let last = seen.last?.time, last > first else {
            throw PolyCoreError.invalidOperation("No person can be followed in this video. Use one where the whole body of one person can be seen.")
        }
        // Even steps in time. Short holes are bridged by what was seen before and after.
        let gaps = zip(seen, seen.dropFirst()).map { $1.time - $0.time }.filter { $0 > 1e-6 }
        let rate = min(mostRate, max(5, (1 / max(1e-3, MotionTransfer.median(gaps))).rounded()))
        guard let widest = gaps.max(), widest <= 0.5 else {
            throw PolyCoreError.invalidOperation("The person is out of sight for more than half a second. Use a part of the video where they can be seen all the time.")
        }
        let count = Int(((last - first) * rate).rounded()) + 1
        guard count <= MotionTransfer.mostFrames else { throw PolyCoreError.invalidOperation("This video is too long. Use a part with at most \(MotionTransfer.mostFrames) pictures.") }
        var next = 0
        let frames = (0..<count).map { i -> SeenBody in
            let time = first + Double(i) / rate
            while next + 1 < seen.count, abs(seen[next + 1].time - time) <= abs(seen[next].time - time) { next += 1 }
            return seen[next]
        }
        if cancelled() { throw CancellationError() }

        let turns = turned(frames)
        if cancelled() { throw CancellationError() }
        let own = limbs.reduce(0) { sum, limb in sum + MotionTransfer.median(frames.map { simd_distance($0.body[limb.to]!, $0.body[limb.from]!) }) }
        let shares = known.flatMap { $0.count == limbs.count && $0.allSatisfy { $0 > 0 } ? $0 : nil } ?? proportions(frames), whole = shares.reduce(0, +)
        let lengths = shares.map { $0 / whole * own }
        let (ways, scale) = joined(frames, turns, lengths)
        return assemble(frames, turns, ways, lengths, scale, rate, name)
    }

    static func turn(_ v: V, _ angle: Double) -> V {
        [cos(angle) * v.x - sin(angle) * v.z, v.y, sin(angle) * v.x + cos(angle) * v.z]
    }

    // MARK: How the body is turned

    /// For every picture the angle about the upright axis that lays the body over the picture, steady over time.
    static func turned(_ frames: [SeenBody]) -> [Double] {
        let steps = 36, angles = (0..<steps).map { Double($0 - steps / 2) * 2 * .pi / Double(steps) }
        let cost = frames.map { frame -> [Double] in
            let items = (limbs + lines).compactMap { line -> (way: V, seen: SIMD2<Double>, trust: Double)? in
                guard let a = frame.picture[line.from], let b = frame.picture[line.to], min(a.trust, b.trust) > 0.2 else { return nil }
                return (frame.body[line.to]! - frame.body[line.from]!, b.place - a.place, min(a.trust, b.trust))
            }
            let all = items.reduce(0) { $0 + $1.trust * simd_length_squared($1.seen) }
            // With nothing to go by, the person faces the camera.
            guard all > 1e-9 else { return angles.map { abs($0) * 1e-3 } }
            return angles.map { angle in
                let laid = items.map { item -> SIMD2<Double> in let v = turn(item.way, angle); return [v.x, v.y] }
                let own = zip(laid, items).reduce(0) { $0 + $1.1.trust * simd_length_squared($1.0) }
                let k = zip(laid, items).reduce(0) { $0 + $1.1.trust * simd_dot($1.0, $1.1.seen) } / max(1e-9, own)
                guard k > 0 else { return 3 }
                return min(3, zip(laid, items).reduce(0) { $0 + $1.1.trust * simd_distance_squared($1.1.seen, $1.0 * k) } / all * 10)
            }
        }
        // The cheapest way through all pictures.
        var best = cost[0], back = [[Int]]()
        for row in cost.dropFirst() {
            var now = [Double](), from = [Int]()
            for a in 0..<steps {
                var low = Double.infinity, at = 0
                for b in 0..<steps {
                    let apart = Double(min((a - b + steps) % steps, (b - a + steps) % steps)) / 1.5, c = best[b] + apart * apart
                    if c < low { low = c; at = b }
                }
                now.append(low + row[a])
                from.append(at)
            }
            best = now
            back.append(from)
        }
        var at = best.indices.min { best[$0] < best[$1] }!, path = [at]
        for from in back.reversed() { at = from[at]; path.append(at) }
        path.reverse()
        return path.indices.map { i in
            let near = path[max(0, i - 3)...min(path.count - 1, i + 3)].map { angles[$0] }
            return atan2(near.reduce(0) { $0 + sin($1) }, near.reduce(0) { $0 + cos($1) })
        }
    }

    // MARK: How long the limbs are

    /// Upper arm, forearm, thigh and shin of an average person, against their height.
    static let average = [0.186, 0.146, 0.186, 0.146, 0.245, 0.246, 0.245, 0.246]

    /// How long the limbs are against each other. A limb shows its whole length when it lies flat in the picture, which nearly every one does
    /// now and then. The body in three dimensions knows this worse than the average of all people does.
    static func proportions(_ frames: [SeenBody]) -> [Double] {
        let looks = limbs.map { limb in
            frames.compactMap { frame -> Double? in
                guard let a = frame.picture[limb.from], let b = frame.picture[limb.to], min(a.trust, b.trust) > 0.3 else { return nil }
                return simd_distance(a.place, b.place)
            }
        }
        let scale = high(looks.indices.flatMap { l in looks[l].map { $0 / average[l] } }) * tooLong
        guard scale > 1e-9 else { return average }
        // Both sides are alike.
        return limbs.indices.map { l in min(max(high(looks[l] + looks[l % 4 < 2 ? l + 2 : l - 2]) / scale, average[l] * 0.8), average[l] * 1.25) }
    }

    /// The longest looks are a little too long, so they are taken back by this much.
    private static let tooLong = 0.88

    private static func high(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.sorted()[min(values.count - 1, Int(Double(values.count) * 0.9))]
    }

    // MARK: Where the limbs point

    /// Median of five pictures, then a soft mean: a single wrong picture leaves no trace, and quick moves stay quick.
    static func smooth(_ values: [V]) -> [V] {
        let n = values.count
        let calm = (0..<n).map { i -> V in
            let near = values[max(0, i - 2)...min(n - 1, i + 2)]
            return [MotionTransfer.median(near.map(\.x)), MotionTransfer.median(near.map(\.y)), MotionTransfer.median(near.map(\.z))]
        }
        return (0..<n).map { i in
            var sum = V.zero, all = 0.0
            for (k, w) in [1.0, 2, 3, 2, 1].enumerated() where (0..<n).contains(i + k - 2) { sum += calm[i + k - 2] * w; all += w }
            return sum / all
        }
    }

    /// Directions of the limbs as the camera sees them, x to the right and z toward the camera, and how many pixels a meter has.
    static func joined(_ frames: [SeenBody], _ turns: [Double], _ lengths: [Double]) -> (ways: [[V]], scale: Double) {
        var looks = [Double]()
        for frame in frames { for (l, limb) in limbs.enumerated() {
            if let a = frame.picture[limb.from], let b = frame.picture[limb.to], min(a.trust, b.trust) > 0.3 { looks.append(simd_distance(a.place, b.place) / lengths[l]) }
        } }
        let scale = looks.isEmpty ? 1 : max(1e-9, high(looks) * tooLong)
        let ways = limbs.enumerated().map { l, limb in
            smooth(zip(frames, turns).map { frame, angle -> V in
                let body = turn(frame.body[limb.to]! - frame.body[limb.from]!, angle).normalized() ?? [0, -1, 0]
                guard let a = frame.picture[limb.from], let b = frame.picture[limb.to], min(a.trust, b.trust) >= 0.1 else { return body }
                let flat = (b.place - a.place) / (scale * lengths[l]), long = simd_length(flat)
                guard long > 1e-9 else { return body }
                let hidden = max(0, 1 - long * long).squareRoot() * (body.z < 0 ? -1 : 1), z = 0.6 * hidden + 0.4 * body.z, wide = max(0, 1 - z * z).squareRoot()
                let trust = min(1, min(a.trust, b.trust) / 0.4)
                return (V(flat.x / long * wide, flat.y / long * wide, z) * trust + body * (1 - trust)).normalized() ?? body
            }).map { $0.normalized() ?? [0, -1, 0] }
        }
        return (ways, scale)
    }

    // MARK: The figure

    /// Up and left, made square.
    static func frame(up: V, left: V) -> Quatd {
        guard let y = up.normalized(), let x = (left - y * simd_dot(left, y)).normalized() else { return .identity }
        return Quatd(xyzw: simd_quatd(simd_double3x3(columns: (x, y, simd_cross(x, y)))).vector)
    }

    private static func assemble(_ frames: [SeenBody], _ turns: [Double], _ ways: [[V]], _ lengths: [Double], _ scale: Double, _ rate: Double, _ name: String) -> SkeletonMotion {
        func middle(_ a: BodyPoint, _ b: BodyPoint) -> Double { MotionTransfer.median(frames.map { simd_distance($0.body[a]!, $0.body[b]!) }) }
        func line(_ a: BodyPoint, _ b: BodyPoint) -> [V] { smooth(zip(frames, turns).map { turn($0.body[b]! - $0.body[a]!, $1) }) }
        let hipsWide = middle(.leftHip, .rightHip) / 2, shouldersWide = middle(.leftShoulder, .rightShoulder) / 2
        let back = max(0.2, middle(.hips, .neck)), headUp = max(0.05, middle(.neck, .head)), ankle = (lengths[4] + lengths[5]) * 0.09, foot = (lengths[4] + lengths[5]) * 0.18

        // The figure at rest stands upright with hanging arms.
        var joints = [JointNode](), rest = [V](), index = [BodyPart: Int]()
        func add(_ part: BodyPart, _ parent: BodyPart?, _ place: V) {
            let up = parent.flatMap { index[$0] }
            index[part] = joints.count
            joints.append(JointNode(id: JointID(), name: part.title, parentJointID: up.map { joints[$0].id }, restLocalTransform: Transform(translation: place - (up.map { rest[$0] } ?? .zero))))
            rest.append(place)
        }
        let height = ankle + lengths[4] + lengths[5]
        add(.hips, nil, [0, height, 0])
        add(.spine, .hips, [0, height + back * 0.25, 0])
        add(.chest, .spine, [0, height + back * 0.55, 0])
        add(.neck, .chest, [0, height + back, 0])
        add(.head, .neck, [0, height + back + headUp * 0.5, 0])
        for (side, x) in [(0, 1.0), (1, -1.0)] {
            let arm = side == 0 ? BodyPart.leftArm : BodyPart.rightArm, leg = side == 0 ? BodyPart.leftLeg : BodyPart.rightLeg, a = side * 2, l = 4 + side * 2
            let top = height + back * 0.97, wide = x * shouldersWide
            add(arm[0], .chest, [wide, top, 0])
            add(arm[1], arm[0], [wide, top - lengths[a], 0])
            add(arm[2], arm[1], [wide, top - lengths[a] - lengths[a + 1], 0])
            add(leg[0], .hips, [x * hipsWide, height, 0])
            add(leg[1], leg[0], [x * hipsWide, height - lengths[l], 0])
            add(leg[2], leg[1], [x * hipsWide, ankle, 0])
            add(side == 0 ? .leftToes : .rightToes, leg[2], [x * hipsWide, ankle * 0.3, foot])
        }

        // Trunk: the spine tells up, hips and shoulders tell left.
        let spine = leaning(line(.hips, .neck), frames), nape = line(.neck, .head), hipLine = line(.rightHip, .leftHip), shoulderLine = line(.rightShoulder, .leftShoulder)
        let air = airborne(frames, scale, height)
        let poses = frames.indices.map { f -> SkeletonMotion.Pose in
            var places = rest, turns = [Quatd](repeating: .identity, count: joints.count)
            let low = frame(up: spine[f], left: hipLine[f]), high = frame(up: spine[f], left: shoulderLine[f])
            func put(_ part: BodyPart, on parent: BodyPart, _ turn: Quatd) {
                let i = index[part]!, p = index[parent]!
                places[i] = places[p] + turns[p].rotate(rest[i] - rest[p])
                turns[i] = turn
            }
            places[index[.hips]!] = .zero
            turns[index[.hips]!] = low
            put(.spine, on: .hips, Quatd.slerp(low, high, t: 0.4))
            put(.chest, on: .spine, high)
            // A face is seen badly. Half of a nod is safer than a wrong one.
            let nod = Quatd.slerp(high, MotionTransfer.arc(high.rotate([0, 1, 0]), nape[f]) * high, t: 0.5)
            put(.neck, on: .chest, Quatd.slerp(high, nod, t: 0.5))
            put(.head, on: .neck, nod)
            var lowest = 0.0
            for side in 0..<2 {
                for (parts, trunk, l, bends) in [(side == 0 ? BodyPart.leftArm : BodyPart.rightArm, BodyPart.chest, side * 2, 1.0), (side == 0 ? BodyPart.leftLeg : BodyPart.rightLeg, .hips, 4 + side * 2, -1.0)] {
                    let upper = ways[l][f], lower = ways[l + 1][f], base = turns[index[trunk]!], hang = base.rotate([0, -1, 0]), ahead = base.rotate([0, 0, 1])
                    // The joint bends about one axis, which tells how the limb is twisted. A straight limb goes along with the trunk.
                    let swung = MotionTransfer.arc(hang, upper), bend = (lower - upper * simd_dot(lower, upper)) * bends, much = MotionTransfer.ease((simd_length(bend) - 0.2) / 0.4)
                    let calm = swung.rotate(ahead), front = ((calm - upper * simd_dot(calm, upper)).normalized() ?? calm) * (1 - much) + (bend.normalized() ?? calm) * much
                    let first = frame(up: -upper, left: simd_cross(-upper, front.normalized() ?? calm)), second = MotionTransfer.arc(upper, lower) * first
                    put(parts[0], on: trunk, first)
                    put(parts[1], on: parts[0], second)
                    put(parts[2], on: parts[1], second)
                }
                lowest = min(lowest, places[index[side == 0 ? .leftFoot : .rightFoot]!].y)
            }
            // The lower foot is on the ground, unless the whole body is in the air.
            let up = ankle - lowest + air[f]
            for i in places.indices { places[i].y += up }
            for side in 0..<2 {
                let i = index[side == 0 ? .leftFoot : .rightFoot]!, toes = index[side == 0 ? .leftToes : .rightToes]!, shin = turns[i]
                // Feet are not seen. A standing one is flat, and a lifted one hangs from the shin.
                let lifted = MotionTransfer.ease((places[i].y - ankle) / (height * 0.25)), way = MotionTransfer.flat(shin.rotate([0, 0, 1]) + low.rotate([0, 0, 1]))
                let level = way.normalized().map { frame(up: [0, 1, 0], left: simd_cross([0, 1, 0], $0)) } ?? shin
                turns[i] = Quatd.slerp(level, shin, t: lifted * 0.7)
                turns[toes] = turns[i]
                places[toes] = places[i] + turns[i].rotate(rest[toes] - rest[i])
            }
            return .init(places: places, turns: turns)
        }
        let still = held(poses, [index[.leftFoot]!, index[.rightFoot]!], air, height)
        return SkeletonMotion(name: name, skeleton: SkeletonResource(name: name, joints: joints), rate: rate, poses: rested(still, [(index[.leftFoot]!, index[.leftToes]!), (index[.rightFoot]!, index[.rightToes]!)], rest, air, rate, height), loops: false)
    }

    /// The trunk leans as the picture shows it. The body in three dimensions leans too little, and only tells how far toward the camera.
    private static func leaning(_ spine: [V], _ frames: [SeenBody]) -> [V] {
        smooth(zip(spine, frames).map { way, frame in
            let way = way.normalized() ?? [0, 1, 0]
            guard let a = frame.picture[.hips], let b = frame.picture[.neck], min(a.trust, b.trust) > 0.2 else { return way }
            let flat = b.place - a.place, long = simd_length(flat), wide = max(0, 1 - way.z * way.z).squareRoot()
            return long > 1e-9 ? [flat.x / long * wide, flat.y / long * wide, way.z] : way
        })
    }

    /// The standing foot holds still and the body moves over it. In the air the body keeps its speed.
    private static func held(_ poses: [SkeletonMotion.Pose], _ feet: [Int], _ air: [Double], _ height: Double) -> [SkeletonMotion.Pose] {
        var poses = poses, at = V.zero, speed = V.zero
        let own = poses
        for f in poses.indices.dropFirst() {
            if air[f] <= 0 || air[f - 1] <= 0 {
                let low = feet.map { min(own[f].places[$0].y, own[f - 1].places[$0].y) }.min()!
                var sum = V.zero, all = 0.0
                for i in feet {
                    let w = exp(-(max(own[f].places[i].y, own[f - 1].places[i].y) - low) / (height * 0.02))
                    sum += MotionTransfer.flat(own[f - 1].places[i] - own[f].places[i]) * w
                    all += w
                }
                if all > 1e-9 { speed = sum / all }
            }
            at += speed
            for i in poses[f].places.indices { poses[f].places[i] += at }
        }
        return poses
    }

    /// A foot that is low and hardly moves stands. It trembles in what was seen, but not in truth.
    private static func rested(_ poses: [SkeletonMotion.Pose], _ feet: [(foot: Int, toes: Int)], _ rest: [V], _ air: [Double], _ rate: Double, _ height: Double) -> [SkeletonMotion.Pose] {
        var poses = poses
        let least = max(3, Int((rate * 0.12).rounded()))
        for (foot, toes) in feet {
            let places = poses.map { $0.places[foot] }
            func isStill(_ f: Int) -> Bool {
                let a = max(0, f - 2), b = min(places.count - 1, f + 2)
                return air[f] <= 0 && places[f].y < rest[foot].y + height * 0.06 && simd_distance(MotionTransfer.flat(places[a]), MotionTransfer.flat(places[b])) * rate / Double(b - a) < 0.5
            }
            var start = 0
            while start < places.count {
                guard isStill(start) else { start += 1; continue }
                let end = (start..<places.count).first { !isStill($0) } ?? places.count
                if end - start >= least {
                    let spot = V(MotionTransfer.median(places[start..<end].map(\.x)), rest[foot].y, MotionTransfer.median(places[start..<end].map(\.z)))
                    let middle = poses[(start + end) / 2].turns[foot].rotate([0, 0, 1])
                    let turn = MotionTransfer.flat(middle).normalized().map { frame(up: [0, 1, 0], left: simd_cross([0, 1, 0], $0)) } ?? .identity
                    for f in start..<end {
                        // In and out of the stand within a few pictures.
                        let t = MotionTransfer.ease(Double(min(start == 0 ? 9 : f - start, end == places.count ? 9 : end - 1 - f)) / 2 + 0.34)
                        poses[f].places[foot] += (spot - poses[f].places[foot]) * t
                        poses[f].turns[foot] = Quatd.slerp(poses[f].turns[foot], turn, t: t)
                        poses[f].turns[toes] = poses[f].turns[foot]
                        poses[f].places[toes] = poses[f].places[foot] + poses[f].turns[foot].rotate(rest[toes] - rest[foot])
                    }
                }
                start = end
            }
        }
        return poses
    }

    /// How far the lower foot is above the ground in every picture, in meters. A camera that stands still sees the ground always at the same height.
    static func airborne(_ frames: [SeenBody], _ scale: Double, _ height: Double) -> [Double] {
        let low = frames.map { frame -> Double? in
            let feet = [BodyPoint.leftAnkle, .rightAnkle].compactMap { frame.picture[$0] }.filter { $0.trust > 0.2 }
            return feet.count == 2 ? feet.map(\.place.y).min() : nil
        }
        let known = low.compactMap { $0 }.sorted()
        guard known.count > 4 else { return .init(repeating: 0, count: frames.count) }
        let ground = known[known.count / 4]
        // Steps toward the camera and away from it also move a foot up and down in the picture, so a little does not count.
        var raw = low.map { max(0, (($0 ?? ground) - ground) / scale - height * 0.07) }
        // Heels rise in every step. Only a real leap counts.
        var start = 0
        while start < raw.count {
            guard raw[start] > 0 else { start += 1; continue }
            let end = raw[start...].firstIndex { $0 <= 0 } ?? raw.count
            if raw[start..<end].max()! < height * 0.1 { for i in start..<end { raw[i] = 0 } }
            start = end
        }
        return smooth(raw.map { [0, $0, 0] }).map(\.y)
    }
}
