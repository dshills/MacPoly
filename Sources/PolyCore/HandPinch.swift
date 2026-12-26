import Foundation
import simd

/// How a hand holds something.
public enum HandGrasp: String, Sendable, CaseIterable, Codable {
    /// Thin things between the fingertips, and all others with the whole hand.
    case auto
    /// All fingers close around it, as around a handle.
    case around
    /// Between the tips of thumb and index finger.
    case pinch
    /// Between index and middle finger.
    case between
    public var title: String { ["By Itself", "Whole Hand", "Fingertips", "Between Two Fingers"][Self.allCases.firstIndex(of: self)!] }
}

/// Holds something thin from both sides with two fingertips, while the other fingers stay loose.
public struct HandPinch: Sendable {
    public typealias V = SIMD3<Double>
    let hand: HandModel
    public let isBetween: Bool
    /// How thick the thing is where the fingers meet, in the hand's space.
    public let thickness: Double
    /// The pose of the fingers that hold nothing.
    let loose: HandPose

    /// The sliders move only the fingers that hold nothing.
    public init(_ hand: HandModel, isBetween: Bool = false, thickness: Double, curl: Double = 0, spread: Double = 0) {
        self.hand = hand
        self.isBetween = isBetween
        self.thickness = min(max(thickness, 0), 1.4 * hand.look.size)
        loose = (isBetween ? HandPose(fingers: [[18, 14, 8, -3], [20, 14, 8, 2], [36, 42, 20, -2], [40, 46, 22, -6]], thumb: [30, 0, 14, 18]) : HandPose.Ready.pinch.pose).adjusted(curl: curl, spread: spread)
    }

    /// The two fingers that hold.
    var holding: [Int] { isBetween ? [1, 2] : [0, 1] }

    /// The middle of both fingertips and how thick they are there.
    func pads(_ pose: HandPose) -> [(at: V, radius: Double)] {
        func at(_ f: Int, _ points: [V], _ k: Int, _ t: Double) -> (at: V, radius: Double) { (simd_mix(points[k], points[k + 1], V(repeating: t)), simd_mix(hand.chains[f].radii[k], hand.chains[f].radii[k + 1], t)) }
        let points = holding.map { pose.placed(hand, HandModel.Finger.allCases[$0]).points }
        guard isBetween else { return [at(0, points[0], 2, 0.62), at(1, points[1], 2, 0.62)] }
        // The middle finger is longer, so it holds on where it lies beside the tip of the index finger.
        let index = at(1, points[0], 2, 0.35)
        let middle = [1, 2].map { k in
            let a = points[1][k], way = points[1][k + 1] - a
            return at(2, points[1], k, min(max(simd_dot(index.at - a, way) / simd_length_squared(way), 0), 1))
        }.min { simd_distance($0.at, index.at) < simd_distance($1.at, index.at) }!
        return [index, middle]
    }

    /// Where the thing goes: its middle, the way from one finger to the other, and the way out of the hand.
    public var place: (spot: V, across: V, out: V) {
        let pose = closed(), p = pads(pose), across = simd_normalize(p[1].at - p[0].at)
        // Thumb and index finger point at each other, so the thing goes on in front of the hand. Two fingers beside each other point the way themselves.
        let ways = isBetween ? holding.map { f in let at = pose.placed(hand, HandModel.Finger.allCases[f]).points; return simd_normalize(at[3] - at[2]) } : [V(1, -0.25, 0)], out = ways.reduce(V.zero, +)
        return (spot(p), across, simd_normalize(out - across * simd_dot(out, across)))
    }

    /// Where the soft side of a fingertip looks.
    private func soft(_ pose: HandPose, _ f: Int) -> V { pose.placed(hand, HandModel.Finger.allCases[f]).turns[2].act(-hand.chains[f].frame(2).columns.1) }

    private func spot(_ p: [(at: V, radius: Double)]) -> V {
        let way = p[1].at - p[0].at, far = max(simd_length(way), 1e-9)
        return p[0].at + way * ((p[0].radius + (far - p[0].radius - p[1].radius) / 2) / far)
    }

    /// The pose in which both fingertips lie on the thing. Without a distance they meet as far apart as the thing is thick. `last` is the pose of a moment before.
    public func closed(last: HandPose? = nil, distance: (@Sendable (V) -> Double)? = nil) -> HandPose {
        let s = hand.look.size
        // The thing went to where the fingertips meet, so the search starts there.
        var pose = last ?? (distance == nil ? loose : closed())
        func value(_ pose: HandPose, _ f: Int) -> SIMD4<Double> { f == 0 ? pose.thumb : pose.fingers[f - 1] }
        /// What is inside the thing costs a lot.
        func inside(_ pose: HandPose, _ f: Int, _ way: (V) -> Double) -> Double {
            let at = pose.placed(hand, HandModel.Finger.allCases[f]).points, r = hand.chains[f].radii
            var sum = 0.0
            // Close enough together to feel a sheet of paper.
            for k in (f == 0 ? 1 : 0)..<3 { for i in 1...8 {
                let t = Double(i) / 8, gap = (way(simd_mix(at[k], at[k + 1], V(repeating: t))) - simd_mix(r[k], r[k + 1], t) * 0.9) / s
                if gap < 0 { sum += 20 * gap * gap }
            } }
            return sum
        }
        func effort(_ pose: HandPose, _ f: Int) -> Double {
            let now = value(pose, f), d = (now - value(loose, f)) / 90
            // The tip bends along with the middle joint, as sinews make it.
            return simd_dot(d, d) + (f == 0 ? 0 : pow((now.z - now.y * 0.5) / 90, 2) * 0.5)
        }
        func settle(_ fingers: [Int], _ cost: (HandPose) -> Double) {
            var least = cost(pose), step = last == nil ? 12.0 : 2.0
            while step > 0.15 {
                var moved = false
                for f in fingers { for j in 0..<4 { for sign in [step, -step] {
                    var next = pose, v = value(pose, f)
                    let limit = (f == 0 ? HandGrip.thumbLimits : HandGrip.fingerLimits)[j]
                    v[j] = min(max(v[j] + sign, limit.lowerBound), limit.upperBound)
                    if f == 0 { next.thumb = v } else { next.fingers[f - 1] = v }
                    let now = cost(next)
                    if now < least - 1e-12 { pose = next; least = now; moved = true; break }
                } } }
                if !moved { step /= 2 }
            }
        }
        settle(holding) { pose in
            let p = pads(pose), apart = (simd_distance(p[0].at, p[1].at) - p[0].radius - p[1].radius - thickness) / s
            var sum = 40 * apart * apart
            for f in holding { sum += (isBetween ? 0.4 : 0.12) * effort(pose, f) }
            if isBetween {
                // Beside each other, not one above the other.
                sum += 2 * pow((p[1].at.y - p[0].at.y) / s, 2)
            } else {
                // The soft pads of both fingertips face each other, not their nails or sides.
                let way = simd_normalize(p[1].at - p[0].at)
                for (f, toward) in [(0, way), (1, -way)] { sum += 0.6 * pow(1 - simd_dot(soft(pose, f), toward), 2) }
            }
            if let distance {
                for pad in p { let gap = (distance(pad.at) - pad.radius) / s; sum += 15 * gap * gap }
                // One finger on each side: between them is the thing and not air.
                let air = max(0, distance(spot(p)) / s - 0.04)
                sum += 40 * air * air
                for f in holding { sum += 4 * inside(pose, f, distance) }
            }
            return sum
        }
        guard let distance else { return pose }
        for f in 0..<5 where !holding.contains(f) {
            func cost(_ pose: HandPose) -> Double { inside(pose, f, distance) + 0.02 * effort(pose, f) }
            // A finger that starts on the wrong side of a card stays there, so it also tries to begin straighter and more bent.
            let first = pose, tries: [HandPose] = last != nil ? [first] : [1, 0.4, -0.2, 1.8].map { share in
                var next = first, v = value(loose, f)
                for j in 0..<3 { v[j] *= share }
                if f == 0 { next.thumb = v } else { next.fingers[f - 1] = v }
                return next
            }
            let done = tries.map { start in pose = start; settle([f], cost); return (pose, cost(pose)) }
            pose = done.min { $0.1 < $1.1 }!.0
        }
        return pose
    }

    /// How many fingers hold on: both or, when the thing is not between them, none.
    public func touching(_ pose: HandPose, _ distance: @escaping @Sendable (V) -> Double) -> Int {
        let p = pads(pose), s = hand.look.size
        guard p.allSatisfy({ abs(distance($0.at) - $0.radius) < 0.08 * s }), distance(spot(p)) < 0.08 * s else { return 0 }
        return max(2, HandGrip(hand, distance: distance).touching(pose))
    }
}
