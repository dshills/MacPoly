import Foundation
import simd

/// Closes a hand around whatever it holds: each finger bends until its skin lies on the surface.
public struct HandGrip: Sendable {
    public typealias V = SIMD3<Double>
    let hand: HandModel
    /// How far a place in the hand's space is from the surface of the thing. Negative inside.
    let distance: @Sendable (V) -> Double
    /// The thumb comes around to the other fingers. A hand that only rests on something leaves it at the side.
    let opposes: Bool
    public init(_ hand: HandModel, opposes: Bool = true, distance: @escaping @Sendable (V) -> Double) { self.hand = hand; self.opposes = opposes; self.distance = distance }

    private static let fingerLimits: [ClosedRange<Double>] = [-10...95, 0...110, 0...75, -12...12]
    private static let thumbLimits: [ClosedRange<Double>] = [0...100, -35...30, -10...60, -10...75]

    /// How far a handle must at least lie diagonally in the hand, in radians. Straight across the palm, a thick one is in the way of the thumb.
    public static func leastSlant(_ radius: Double) -> Double { -0.15 + 0.53 * min(max((radius - 0.42) / 0.16, 0), 1) }
    /// How much closer to the wrist a thick handle lies, so that the thumb still reaches around it. In palm units, as the radius.
    public static func depth(_ radius: Double) -> Double { min(max(radius - 0.42, 0) * 0.6, 0.35) }

    /// The pose closest to `start` in which the fingers touch. `last` is the pose of a moment before, when the thing has hardly moved since.
    public func closed(from start: HandPose = HandPose.Ready.hold.pose, last: HandPose? = nil) -> HandPose {
        var pose = last ?? start
        let s = hand.look.size
        var tips = [V]()
        func cost(_ f: Int, _ pose: HandPose, _ way: (V) -> Double) -> Double {
            let at = pose.placed(hand, HandModel.Finger.allCases[f]).points, r = hand.chains[f].radii
            var sum = 0.0
            for k in (f == 0 ? 1 : 0)..<3 {
                for i in 1...4 {
                    let t = Double(i) / 4 - (k == 2 ? 0.05 : 0), p = simd_mix(at[k], at[k + 1], V(repeating: t)), gap = (way(p) - simd_mix(r[k], r[k + 1], t) * 0.97) / s
                    // Into the thing costs far more than away from it, and what is far off matters less.
                    let weight = k == 2 ? 1.5 : f == 0 ? 0.3 : 1.0
                    sum += gap < 0 ? max(weight, 1) * 40 * gap * gap : weight * gap * gap / (1 + gap * gap * 2)
                }
            }
            let now = f == 0 ? pose.thumb : pose.fingers[f - 1], own = f == 0 ? start.thumb : start.fingers[f - 1], d = (now - own) / 90
            // The tip bends along with the middle joint, as sinews make it.
            let coupled = f == 0 ? opposes ? pow((now.w - 40) / 90, 2) * 0.10 : 0 : pow((now.z - now.y * 0.55) / 90, 2) * 0.10
            // A thumb closes from the other side. Beside the palm it would touch a thick handle as well, but hold nothing.
            if f == 0, opposes { sum += 1.5 * pow(max(0, start.thumb.x - now.x - 30) / 45, 2) }
            // The tip of the thumb looks for the tips of the first two fingers, as in a closed hand.
            if f == 0, opposes, let near = tips.map({ simd_distance($0, at[3]) / s - 0.42 }).min(), near > 0 { sum += 0.5 * near * near / (1 + near * near) }
            // At rest the fingers keep their soft curve and stay beside each other.
            return sum + (f == 0 ? opposes ? 0.06 : 0.4 : opposes ? 0.012 : 0.2) * simd_dot(d, d) + (f == 0 ? 0 : (opposes ? 0.6 : 30) * pow(d.w, 2)) + coupled
        }
        func settle(_ f: Int, _ way: (V) -> Double) {
            let limits = f == 0 ? Self.thumbLimits : Self.fingerLimits
            func with(_ v: SIMD4<Double>) -> HandPose { var p = pose; if f == 0 { p.thumb = v } else { p.fingers[f - 1] = v }; return p }
            var best = f == 0 ? pose.thumb : pose.fingers[f - 1], least = cost(f, with(best), way)
            // From several places, because a finger that starts on the wrong side of the thing stays there.
            let first = best
            for from in last != nil ? [first] : f == 0 ? [first, [60, -20, 10, 20], [90, -20, 10, 20], [90, 0, 20, 40], [40, 0, 10, 10]] : [0.15, 0.6, 1.2].map({ SIMD4(first.x * $0, first.y * $0, first.z * $0, first.w) }) {
                var now = from
                for j in 0..<4 { now[j] = min(max(now[j], limits[j].lowerBound), limits[j].upperBound) }
                var value = cost(f, with(now), way), step = last == nil ? 16.0 : 2.0
                while step > 0.2 {
                    var moved = false
                    for j in 0..<4 { for sign in [step, -step] {
                        var next = now; next[j] = min(max(next[j] + sign, limits[j].lowerBound), limits[j].upperBound)
                        let v = cost(f, with(next), way)
                        if v < value - 1e-12 { now = next; value = v; moved = true; break }
                    } }
                    if !moved { step /= 2 }
                }
                if value < least { least = value; best = now }
            }
            pose = with(best)
        }
        for f in 1...4 { settle(f, distance) }
        // The thumb closes over the fingers that already lie there.
        let placed = pose.placed(hand), chains = hand.chains
        tips = [placed[1].points[3], placed[2].points[3]]
        settle(0) { p in
            // Not through the palm either.
            var d = p.x > 0.95 * s && abs(p.z) < 0.85 * s ? min(distance(p), -p.y - 0.30 * s) : distance(p)
            for f in 1...2 { for k in 0..<3 {
                let a = placed[f].points[k], b = placed[f].points[k + 1], t = min(max(simd_dot(p - a, b - a) / simd_length_squared(b - a), 0), 1)
                d = min(d, simd_distance(p, a + (b - a) * t) - simd_mix(chains[f].radii[k], chains[f].radii[k + 1], t) * 0.95)
            } }
            return d
        }
        return pose
    }

    /// How many fingers lie on the surface.
    public func touching(_ pose: HandPose) -> Int {
        let placed = pose.placed(hand), s = hand.look.size
        return (0..<5).filter { f in
            let at = placed[f].points, r = hand.chains[f].radii
            return (1..<3).contains { k in (1...6).contains { i in let t = Double(i) / 6; return distance(simd_mix(at[k], at[k + 1], V(repeating: t))) - simd_mix(r[k], r[k + 1], t) < 0.07 * s } }
        }.count
    }
}
