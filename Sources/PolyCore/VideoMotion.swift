import Foundation
import simd

/// The points of a body that can be told in a picture.
public enum BodyPoint: String, Sendable, Codable, CaseIterable {
    case hips, chest, neck, head
    case leftShoulder, leftElbow, leftWrist, leftHip, leftKnee, leftAnkle
    case rightShoulder, rightElbow, rightWrist, rightHip, rightKnee, rightAnkle

    /// The same point on the other side of the body.
    public var mirrored: BodyPoint {
        switch self {
        case .hips, .chest, .neck, .head: self
        case .leftShoulder: .rightShoulder
        case .leftElbow: .rightElbow
        case .leftWrist: .rightWrist
        case .leftHip: .rightHip
        case .leftKnee: .rightKnee
        case .leftAnkle: .rightAnkle
        case .rightShoulder: .leftShoulder
        case .rightElbow: .leftElbow
        case .rightWrist: .leftWrist
        case .rightHip: .leftHip
        case .rightKnee: .leftKnee
        case .rightAnkle: .leftAnkle
        }
    }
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
    /// The figure keeps its bones when the same video is worked out again, so that corrections to them hold.
    private static let figure = SkeletonID(), bones = Dictionary(uniqueKeysWithValues: BodyPart.allCases.map { ($0, JointID()) })
    /// The two points of the picture between which a bone lies.
    public static func points(of part: BodyPart) -> (from: BodyPoint, to: BodyPoint)? {
        switch part {
        case .hips: (.rightHip, .leftHip)
        case .spine, .chest: (.hips, .neck)
        case .neck, .head: (.neck, .head)
        case .leftUpperArm: (.leftShoulder, .leftElbow)
        case .leftForearm, .leftHand: (.leftElbow, .leftWrist)
        case .rightUpperArm: (.rightShoulder, .rightElbow)
        case .rightForearm, .rightHand: (.rightElbow, .rightWrist)
        case .leftThigh: (.leftHip, .leftKnee)
        case .leftShin, .leftFoot, .leftToes: (.leftKnee, .leftAnkle)
        case .rightThigh: (.rightHip, .rightKnee)
        case .rightShin, .rightFoot, .rightToes: (.rightKnee, .rightAnkle)
        case .leftShoulder: (.neck, .leftShoulder)
        case .rightShoulder: (.neck, .rightShoulder)
        }
    }
    /// The longest time without a sight of the person that is bridged, in seconds.
    public static let longestHole = 0.5
    /// Pictures a second that the move gets.
    public static let mostRate = 60.0

    /// - Parameter lengths: How long the eight limbs are, if that is known better than the pictures tell. Any unit.
    public static func motion(from seen: [SeenBody], name: String, lengths known: [Double]? = nil, cancelled: () -> Bool = { false }) throws -> SkeletonMotion {
        let seen = deepened(seen.sorted { $0.time < $1.time })
        guard seen.count >= 5, let first = seen.first?.time, let last = seen.last?.time, last > first else {
            throw PolyCoreError.invalidOperation("No person can be followed in this video. Use one where the whole body of one person can be seen.")
        }
        // Even steps in time. Short holes are bridged by what was seen before and after.
        let gaps = zip(seen, seen.dropFirst()).map { $1.time - $0.time }.filter { $0 > 1e-6 }
        let rate = min(mostRate, max(5, (1 / max(1e-3, MotionTransfer.median(gaps))).rounded()))
        guard let widest = gaps.max(), widest <= longestHole else {
            throw PolyCoreError.invalidOperation("The person is out of sight for more than half a second. Use a part of the video where they can be seen all the time.")
        }
        let count = Int(((last - first) * rate).rounded()) + 1
        guard count <= MotionTransfer.mostFrames else { throw PolyCoreError.invalidOperation("This video is too long. Use a part with at most \(MotionTransfer.mostFrames) pictures.") }
        var next = 0
        var frames = (0..<count).map { i -> SeenBody in
            let time = first + Double(i) / rate
            while next + 1 < seen.count, seen[next + 1].time <= time + 1e-6 { next += 1 }
            guard next + 1 < seen.count else { return seen[next] }
            let a = seen[next], b = seen[next + 1], t = (time - a.time) / (b.time - a.time)
            // Between two pictures the nearer one tells, and in a hole the person goes evenly from the one to the other.
            return (b.time - a.time) * rate < 1.6 ? (t < 0.5 ? a : b) : between(a, b, t, time)
        }
        if cancelled() { throw CancellationError() }

        var turns = turned(frames)
        // Mixed up sides also mislead the turn, so it is found once more when they are put right.
        if let righted = righted(frames, turns) { frames = righted; turns = turned(frames) }
        if cancelled() { throw CancellationError() }
        let own = limbs.reduce(0) { sum, limb in sum + MotionTransfer.median(frames.map { simd_distance($0.body[limb.to]!, $0.body[limb.from]!) }) }
        let shares = known.flatMap { $0.count == limbs.count && $0.allSatisfy { $0 > 0 } ? $0 : nil } ?? proportions(frames), whole = shares.reduce(0, +)
        let lengths = shares.map { $0 / whole * own }
        let (ways, scale) = joined(frames, turns, lengths)
        return assemble(frames, turns, ways, lengths, scale, rate, name)
    }

    private static func between(_ a: SeenBody, _ b: SeenBody, _ t: Double, _ time: Double) -> SeenBody {
        var picture = [BodyPoint: SeenBody.Spot]()
        for (point, from) in a.picture { if let to = b.picture[point] { picture[point] = .init(simd_mix(from.place, to.place, SIMD2(repeating: t)), trust: min(from.trust, to.trust)) } }
        return SeenBody(time: time, body: a.body.merging(b.body) { simd_mix($0, $1, V(repeating: t)) }, picture: picture)
    }

    /// Where only the flat picture was found, the depth comes from the sights before and after.
    static func deepened(_ seen: [SeenBody]) -> [SeenBody] {
        let whole = seen.indices.filter { i in BodyPoint.allCases.allSatisfy { seen[i].body[$0] != nil } }
        var next = 0
        return seen.indices.compactMap { i in
            while next < whole.count, whole[next] < i { next += 1 }
            if next < whole.count, whole[next] == i { return seen[i] }
            let sides = [next > 0 ? whole[next - 1] : nil, next < whole.count ? whole[next] : nil].compactMap { $0 }.filter { abs(seen[$0].time - seen[i].time) <= longestHole }
            guard let a = sides.first, let b = sides.last, !seen[i].picture.isEmpty else { return nil }
            let t = a == b ? 0 : (seen[i].time - seen[a].time) / (seen[b].time - seen[a].time)
            var body = seen[i]
            body.body = seen[a].body.merging(seen[b].body) { simd_mix($0, $1, V(repeating: t)) }
            return body
        }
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

    // MARK: Left and right

    private static let pairs: [[(BodyPoint, BodyPoint)]] = [
        [(.leftShoulder, .rightShoulder), (.leftElbow, .rightElbow), (.leftWrist, .rightWrist)], [(.leftHip, .rightHip), (.leftKnee, .rightKnee), (.leftAnkle, .rightAnkle)]]

    /// From the side, the picture sometimes takes the left arm for the right one, and is quite sure of it. The body in three dimensions rarely does.
    /// Swaps them back where the other reading fits much better. Nil when all is well.
    static func righted(_ frames: [SeenBody], _ turns: [Double]) -> [SeenBody]? {
        var looks = [Double]()
        for frame in frames { for (l, limb) in limbs.enumerated() {
            if let a = frame.picture[limb.from], let b = frame.picture[limb.to], min(a.trust, b.trust) > 0.3 { looks.append(simd_distance(a.place, b.place) / average[l]) }
        } }
        let tall = MotionTransfer.median(frames.map { frame in limbs.reduce(0) { $0 + simd_distance(frame.body[$1.to]!, frame.body[$1.from]!) } }) / average.reduce(0, +)
        let scale = high(looks) * tooLong / max(tall, 1e-9)
        guard scale > 1e-9 else { return nil }
        var result = frames, isChanged = false
        for (part, pair) in pairs.enumerated() {
            let other = Dictionary(uniqueKeysWithValues: pair.flatMap { [($0.0, $0.1), ($0.1, $0.0)] }), own = limbs[(part * 4)..<(part * 4 + 4)]
            // How badly each reading fits, in shares of the limbs. Unsure points say nothing.
            let costs = zip(frames, turns).map { frame, angle -> [Double] in
                [false, true].map { isSwapped in
                    own.reduce(0.0) { sum, limb in
                        guard let a = frame.picture[isSwapped ? other[limb.from]! : limb.from], let b = frame.picture[isSwapped ? other[limb.to]! : limb.to], min(a.trust, b.trust) > 0.3 else { return sum }
                        let way = frame.body[limb.to]! - frame.body[limb.from]!, laid = turn(way, angle), seen = (b.place - a.place) / scale
                        return sum + min(1, simd_distance(seen, [laid.x, laid.y]) / simd_length(way))
                    }
                }
            }
            // Sides seldom change, so a swap has to pay for itself.
            let change = 2.0, swap = 0.4
            var best = [0.0, change], back = [[Int]]()
            for cost in costs {
                let from = [0, 1].map { state in best[state] <= best[1 - state] + change ? state : 1 - state }
                best = [0, 1].map { state in best[from[state]] + (from[state] == state ? 0 : change) + cost[state] + Double(state) * swap }
                back.append(from)
            }
            var state = best[0] <= best[1] ? 0 : 1
            for f in frames.indices.reversed() {
                if state == 1 {
                    isChanged = true
                    for (left, right) in pair { result[f].picture[left] = frames[f].picture[right]; result[f].picture[right] = frames[f].picture[left] }
                }
                state = back[f][state]
            }
        }
        return isChanged ? result : nil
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
            joints.append(JointNode(id: bones[part]!, name: part.title, parentJointID: up.map { joints[$0].id }, restLocalTransform: Transform(translation: place - (up.map { rest[$0] } ?? .zero))))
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
        let unseen = smooth(frames.map { frame -> V in
            let trust = [BodyPoint.leftAnkle, .rightAnkle].map { frame.picture[$0]?.trust ?? 0 }.min()!
            return [trust < 0.25 ? 1 : 0, 0, 0]
        }).map(\.x)
        let grip = together(frames, scale, lengths[0] + lengths[1], rate)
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
            var ways = ways.map { $0[f] }
            if let grip, grip.firm[f] > 0 {
                let chest = index[.chest]!
                let shoulders = [BodyPart.leftUpperArm, .rightUpperArm].map { part -> V in places[chest] + high.rotate(rest[index[part]!] - rest[chest]) }
                var wrists = [0, 1].map { side -> V in
                    let upper = ways[side * 2] * lengths[side * 2], lower = ways[side * 2 + 1] * lengths[side * 2 + 1]
                    return shoulders[side] + upper + lower
                }
                var middle = (wrists[0] + wrists[1]) / 2
                // Toward the shoulders until both arms get there.
                for _ in 0..<12 { for (side, half) in [(0, 0.5), (1, -0.5)] {
                    let way = middle + grip.apart[f] * half - shoulders[side], d = simd_length(way), most = (lengths[side * 2] + lengths[side * 2 + 1]) * 0.98
                    if d > most { middle -= way * (1 - most / d) }
                } }
                for (side, half) in [(0, 0.5), (1, -0.5)] {
                    wrists[side] += (middle + grip.apart[f] * half - wrists[side]) * grip.firm[f]
                    let new = reaching(wrists[side] - shoulders[side], lengths[side * 2], lengths[side * 2 + 1], elbow: ways[side * 2])
                    ways[side * 2] = new.upper
                    ways[side * 2 + 1] = new.lower
                }
            }
            var lowest = 0.0
            for side in 0..<2 {
                for (parts, trunk, l, bends) in [(side == 0 ? BodyPart.leftArm : BodyPart.rightArm, BodyPart.chest, side * 2, 1.0), (side == 0 ? BodyPart.leftLeg : BodyPart.rightLeg, .hips, 4 + side * 2, -1.0)] {
                    let upper = ways[l], lower = ways[l + 1], base = turns[index[trunk]!], hang = base.rotate([0, -1, 0]), ahead = base.rotate([0, 0, 1])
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
            // Where the feet are not seen, one that hovers a little stands. Where they are seen, the picture knows better.
            if unseen[f] > 0 { for (side, leg) in [BodyPart.leftLeg, BodyPart.rightLeg].enumerated() {
                let bones = leg.map { index[$0]! }, l = 4 + side * 2, from = places[bones[0]], over = places[bones[2]].y - lowest
                let down = (1 - MotionTransfer.ease((over - height * 0.06) / (height * 0.08))) * unseen[f]
                guard over > 1e-6, down > 0 else { continue }
                let new = reaching(places[bones[2]] - [0, over * down, 0] - from, lengths[l], lengths[l + 1], elbow: ways[l])
                turns[bones[0]] = MotionTransfer.arc(ways[l], new.upper) * turns[bones[0]]
                turns[bones[1]] = MotionTransfer.arc(ways[l + 1], new.lower) * turns[bones[1]]
                turns[bones[2]] = turns[bones[1]]
                places[bones[1]] = from + new.upper * lengths[l]
                places[bones[2]] = places[bones[1]] + new.lower * lengths[l + 1]
            } }
            // Both fists close around one thing, so they turn with it.
            if let grip, grip.firm[f] > 0 {
                for (hand, lower) in [(BodyPart.leftHand, ways[1]), (.rightHand, ways[3])] {
                    let i = index[hand]!, thumb = turns[i].rotate([0, 0, 1])
                    let along = (grip.apart[f] * (grip.isLeftAhead ? 1 : -1)).normalized() ?? thumb
                    // The thing in the fist lies along the thumb side, and the forearm says the rest.
                    let up = (-lower + along * simd_dot(lower, along)).normalized() ?? turns[i].rotate([0, 1, 0])
                    turns[i] = Quatd.slerp(turns[i], frame(up: up, left: simd_cross(up, along)), t: grip.firm[f])
                }
            }
            let up = ankle - lowest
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
        // Where the weight of a body is, roughly.
        let weights: [(BodyPart, Double)] = [(.hips, 0.2), (.chest, 0.31), (.head, 0.08), (.leftForearm, 0.05), (.rightForearm, 0.05), (.leftShin, 0.155), (.rightShin, 0.155)]
        let (flying, air) = thrown(poses, leaps(frames, scale, height), rate, weights.map { (index[$0.0]!, $0.1) })
        let still = held(flying, [index[.leftFoot]!, index[.rightFoot]!], air, height, frames.map { $0.picture[.hips].flatMap { $0.trust > 0.2 ? $0.place.x / scale : nil } }, rate)
        return SkeletonMotion(name: name, skeleton: SkeletonResource(id: figure, name: name, joints: joints), rate: rate, poses: rested(still, [(index[.leftFoot]!, index[.leftToes]!), (index[.rightFoot]!, index[.rightToes]!)], rest, air, rate, height), loops: false)
    }

    /// Where both hands hold one thing.
    struct Grip {
        /// From 0 to 1 in every picture.
        var firm: [Double]
        /// From the right wrist to the left one, in meters.
        var apart: [V]
        /// The left hand is on the thumb side of the right one.
        var isLeftAhead: Bool
    }

    /// Hands that stay close in the picture while they travel hold something. Those that only pass each other, or rest in front of the body, do not.
    static func together(_ frames: [SeenBody], _ scale: Double, _ arm: Double, _ rate: Double) -> Grip? {
        let wrists = frames.map { frame -> (apart: SIMD2<Double>, middle: SIMD2<Double>, bent: Double)? in
            guard let ls = frame.picture[.leftShoulder], let rs = frame.picture[.rightShoulder] else { return nil }
            guard let l = frame.picture[.leftWrist], let r = frame.picture[.rightWrist], let n = frame.picture[.neck], min(l.trust, r.trust, n.trust) > 0.25 else { return nil }
            return ((l.place - r.place) / scale, ((l.place + r.place) / 2 - n.place) / scale, simd_distance(l.place - r.place, ls.place - rs.place) / scale)
        }
        var firm = [Double](repeating: 0, count: frames.count), start = 0, apart = [V](repeating: .zero, count: frames.count), isFound = false
        while start < frames.count {
            guard let first = wrists[start], simd_length(first.apart) < arm * 0.45 else { start += 1; continue }
            // Pictures that do not tell go along with their neighbors.
            var end = start, next = start, far = 0
            while next < frames.count {
                if let seen = wrists[next] {
                    // One wrong picture does not open a fist.
                    if simd_length(seen.apart) < arm * 0.45 { end = next; far = 0 } else { far += 1 }
                    if Double(far) > 0.12 * rate { break }
                }
                next += 1
            }
            let sure = wrists[start...end].compactMap { $0 }.filter { simd_length($0.apart) < arm * 0.45 }, xs = sure.map(\.middle.x), ys = sure.map(\.middle.y)
            let travel = hypot(xs.max()! - xs.min()!, ys.max()! - ys.min()!)
            if Double(end - start) >= 0.5 * rate, Double(sure.count) > Double(end - start + 1) * 0.6, travel > arm * 0.5,
               // From the side, arms that swing next to each other look like joined hands. They are as far apart as the shoulders are.
               MotionTransfer.median(sure.map(\.bent)) > arm * 0.1 {
                isFound = true
                let wide = min(max(MotionTransfer.median(sure.map { simd_length($0.apart) }), arm * 0.12), arm * 0.3)
                var last = first.apart
                let ways = smooth((start...end).map { f in last = wrists[f]?.apart ?? last; return [last.x, last.y, 0] })
                for f in start...end {
                    apart[f] = (ways[f - start].normalized() ?? [0, 1, 0]) * wide
                    let since = start == 0 ? 1 : Double(f - start + 1) / rate / 0.15, until = end == frames.count - 1 ? 1 : Double(end - f + 1) / rate / 0.15
                    firm[f] = MotionTransfer.ease(min(since, until))
                }
            }
            start = max(end + 1, next)
        }
        guard isFound else { return nil }
        // Fists hang with their thumbs ahead, so along the forearm's front is the thumb side.
        let ahead = frames.indices.reduce(0.0) { sum, f in
            guard firm[f] > 0, let e = frames[f].picture[.rightElbow], let w = frames[f].picture[.rightWrist] else { return sum }
            let fore = w.place - e.place
            return sum + simd_dot(apart[f], V(-fore.y, fore.x, 0).normalized() ?? .zero)
        }
        return Grip(firm: firm, apart: apart, isLeftAhead: ahead >= 0)
    }

    /// Bends an arm so that its wrist gets to a place, with the elbow on the side where it was.
    static func reaching(_ goal: V, _ upper: Double, _ lower: Double, elbow: V) -> (upper: V, lower: V) {
        let d = min(max(simd_length(goal), abs(upper - lower) + 1e-6), (upper + lower) * 0.999)
        guard let way = goal.normalized() else { return (elbow, -elbow) }
        let along = (upper * upper + d * d - lower * lower) / (2 * d), out = max(0, upper * upper - along * along).squareRoot()
        let side = (elbow - way * simd_dot(elbow, way)).normalized() ?? simd_cross(way, abs(way.y) < 0.9 ? [0, 1, 0] : [1, 0, 0]).normalized()!
        let joint = way * along + side * out
        return (joint.normalized() ?? way, (way * d - joint).normalized() ?? way)
    }

    /// The trunk leans as the picture shows it. The body in three dimensions leans too little, and only tells how far toward the camera.
    private static func leaning(_ spine: [V], _ frames: [SeenBody]) -> [V] {
        let looks = frames.map { frame -> SIMD2<Double>? in
            guard let a = frame.picture[.hips], let b = frame.picture[.neck], min(a.trust, b.trust) > 0.2 else { return nil }
            return b.place - a.place
        }
        let lengths = looks.compactMap { $0.map { simd_length($0) } }, usual = MotionTransfer.median(lengths), most = min(high(lengths) * 1.2, usual * 2)
        return smooth(zip(spine, looks).map { way, flat in
            let way = way.normalized() ?? [0, 1, 0]
            guard let flat, usual > 1e-9 else { return way }
            let long = simd_length(flat), wide = max(0, 1 - way.z * way.z).squareRoot()
            // Nobody grows. Hips that are seen that far from the neck are something else.
            guard long <= most else { return way }
            // A trunk that looks far too short points at the camera or was seen wrongly. Its direction in the picture then says little.
            let trust = MotionTransfer.ease((long / usual - 0.4) / 0.3)
            guard trust > 0 else { return way }
            return (V(flat.x / long * wide, flat.y / long * wide, way.z) * trust + way * (1 - trust)).normalized() ?? way
        })
    }

    /// The standing foot holds still and the body moves over it. In the air the body keeps its speed.
    private static func held(_ poses: [SkeletonMotion.Pose], _ feet: [Int], _ air: [Double], _ height: Double, _ across: [Double?], _ rate: Double) -> [SkeletonMotion.Pose] {
        var poses = poses, at = V.zero, speed = V.zero, recent = [V]()
        let own = poses, calm = max(1, Int(rate * 0.6))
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
                recent = Array((recent + [speed]).suffix(calm))
            } else if air[f - 1] > 0, f < 2 || air[f - 2] <= 0 {
                // One noisy picture at the takeoff must not say how far a leap goes. The picture shows the way across, and the run-up the way in depth.
                // Somebody who only crouches first has no run-up, and lands where they left.
                let run = recent.reduce(.zero, +)
                speed = simd_length(run) > height * 0.6 ? run / Double(max(1, recent.count)) : .zero
                let end = air[f...].firstIndex { $0 <= 0 } ?? air.count - 1
                if let a = across[max(0, f - 2)...f].compactMap({ $0 }).first, let b = across[max(f, end - 1)...end].compactMap({ $0 }).last { speed.x = (b - a) / Double(max(1, end - f + 2)) }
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
            func isLow(_ f: Int) -> Bool { air[f] <= 0 && places[f].y < rest[foot].y + height * 0.06 }
            func isCalm(_ f: Int) -> Bool {
                let a = max(0, f - 2), b = min(places.count - 1, f + 2)
                return isLow(f) && simd_distance(MotionTransfer.flat(places[a]), MotionTransfer.flat(places[b])) * rate / Double(b - a) < 0.5
            }
            var still = places.indices.map(isCalm), start = 0
            // A foot that trembles for a moment and is back at its spot never left it.
            while let gap = still.indices.first(where: { $0 >= start && $0 > 0 && !still[$0] && still[$0 - 1] }), let back = still[gap...].firstIndex(of: true) {
                if Double(back - gap) <= rate * 0.2, (gap..<back).allSatisfy(isLow), simd_distance(MotionTransfer.flat(places[gap - 1]), MotionTransfer.flat(places[back])) < height * 0.1 { for f in gap..<back { still[f] = true } }
                start = back
            }
            start = 0
            while start < places.count {
                guard still[start] else { start += 1; continue }
                let end = still[start...].firstIndex(of: false) ?? places.count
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

    /// The leaps, and how high the lower foot got in each, in meters. A camera that stands still sees the ground always at the same height.
    static func leaps(_ frames: [SeenBody], _ scale: Double, _ height: Double) -> [(span: Range<Int>, high: Double)] {
        let low = frames.map { frame -> Double? in
            let feet = [BodyPoint.leftAnkle, .rightAnkle].compactMap { frame.picture[$0] }.filter { $0.trust > 0.2 }
            return feet.count == 2 ? feet.map(\.place.y).min() : nil
        }
        let known = low.compactMap { $0 }.sorted()
        guard known.count > 4 else { return [] }
        let ground = known[known.count / 4]
        // Feet blur just when they leave the ground. Where they were not seen they are on their way between what was.
        let told = low.indices.filter { low[$0] != nil }
        var next = 0
        let whole = low.indices.map { f -> Double in
            while next < told.count, told[next] < f { next += 1 }
            guard next < told.count else { return low[told[told.count - 1]]! }
            let b = told[next], a = next > 0 ? told[next - 1] : b
            return b == a ? low[b]! : low[a]! + (low[b]! - low[a]!) * Double(f - a) / Double(b - a)
        }
        let lifts = smooth(whole.map { [0, max(0, $0 - ground) / scale, 0] }).map(\.y)
        var found = [(span: Range<Int>, high: Double)](), start = 0
        while start < lifts.count {
            // Heels rise before the toes leave the ground.
            guard lifts[start] > height * leastLift else { start += 1; continue }
            let end = lifts[start...].firstIndex { $0 <= height * leastLift } ?? lifts.count, high = lifts[start..<end].max()!
            // They also rise in every step, so only a real leap counts.
            if high > height * 0.17 { found.append((start..<end, high)) }
            start = end
        }
        return found
    }

    static let leastLift = 0.05

    /// Lifts the body through its leaps. In the air nothing holds it, so the time in the air says how high it goes, far better than the picture does.
    private static func thrown(_ poses: [SkeletonMotion.Pose], _ leaps: [(span: Range<Int>, high: Double)], _ rate: Double, _ weights: [(joint: Int, share: Double)]) -> (poses: [SkeletonMotion.Pose], air: [Double]) {
        var poses = poses, air = [Double](repeating: 0, count: poses.count)
        func balance(_ f: Int) -> Double { weights.reduce(0) { $0 + poses[f].places[$1.joint].y * $1.share } }
        for (span, high) in leaps {
            let first = max(0, span.lowerBound - 1), last = min(poses.count - 1, span.upperBound), time = Double(last - first) / rate
            let from = balance(first), to = balance(last)
            var rise = MotionTransfer.gravity * time * time / 8
            // Slow motion, or somebody on a rope, goes its own way.
            if !(0.4...2.2).contains(high / max(rise, 1e-6)) { rise = high }
            for f in span {
                let t = Double(f - first) / Double(max(1, last - first)), goal = from + (to - from) * t + 4 * rise * t * (1 - t)
                air[f] = max(1e-4, goal - balance(f))
            }
        }
        for f in poses.indices where air[f] > 0 { for i in poses[f].places.indices { poses[f].places[i].y += air[f] } }
        return (poses, air)
    }
}
