import Foundation
import simd

/// Where one eye shows when the head is seen from the front, in the measure of the head.
struct HairEye: Sendable {
    var low: SIMD2<Double>, high: SIMD2<Double>

    /// The part of each eye that the lids leave open. `isSeen` tells whether a look straight at the face meets an eye at a place.
    static func open(in points: [SIMD3<Double>], isSeen: (SIMD2<Double>) -> Bool) -> [HairEye] {
        [-1.0, 1].compactMap { hand in
            let own = points.filter { $0.x * hand > 0 && $0.z > 0 }
            guard let first = own.first else { return nil }
            let box = own.reduce(into: (low: first, high: first)) { ($0.low, $0.high) = (simd_min($0.low, $1), simd_max($0.high, $1)) }, wide = 16, tall = 10
            var eye: HairEye?
            for i in 0..<wide {
                for j in 0..<tall {
                    let share = SIMD2((Double(i) + 0.5) / Double(wide), (Double(j) + 0.5) / Double(tall)), place = SIMD2(box.low.x, box.low.y) + SIMD2(box.high.x - box.low.x, box.high.y - box.low.y) * share
                    guard isSeen(place) else { continue }
                    eye = HairEye(low: eye.map { simd_min($0.low, place) } ?? place, high: eye.map { simd_max($0.high, place) } ?? place)
                }
            }
            return eye
        }
    }

    enum Way { case clear, ends(at: Double), around([SIMD3<Double>]) }

    /// What a lock does about the eyes. One that ends near them ends above, and one that runs far below them bends around. `over` is how much of an eye may be covered, `early` how much higher this lock ends than it has to.
    static func way(of line: [SIMD3<Double>], wide: Double, past eyes: [HairEye], over: Double, early: Double) -> Way {
        guard let tip = line.last, line.count > 2 else { return .clear }
        let last = Double(line.count - 1)
        /// Half of the room that the lock takes, which shrinks toward its tip.
        func half(_ i: Int) -> Double { 0.004 + wide * 0.9 * (1 - Double(i) / last).squareRoot() }
        for eye in eyes {
            let floor = eye.high.y - over * (eye.high.y - eye.low.y) + 0.010
            let met = line.indices.filter { i in
                let p = line[i]
                return p.z > 0.1 && p.y < floor && p.y > eye.low.y - 0.01 && p.x + half(i) > eye.low.x && p.x - half(i) < eye.high.x
            }
            guard var first = met.first else { continue }
            if tip.y < eye.low.y - 0.10 {
                let middle = (eye.low.x + eye.high.x) / 2, outward = middle < 0 ? -1.0 : 1, inner = outward > 0 ? eye.low.x : -eye.high.x
                let mean = met.reduce(0) { $0 + line[$1].x } / Double(met.count), most = met.map(half).max() ?? 0
                // Between the eyes there is only room for a slim lock.
                let hand = (mean - middle) * outward < 0 && inner > most * 2 ? -outward : outward
                let push = met.map { i in hand > 0 ? eye.high.x + half(i) - line[i].x : line[i].x - (eye.low.x - half(i)) }.max() ?? 0
                if push < 0.22 {
                    return .around(line.map { p in
                        let near = min(1, max(0, (floor + 0.20 - p.y) / 0.20))
                        return p.z > 0 ? p + [hand * (push + 0.003) * near * near * (3 - 2 * near), 0, 0] : p
                    })
                }
            }
            while first > 0, line[first].y < floor + early, line[first - 1].y > line[first].y { first -= 1 }
            return .ends(at: Double(first) / last)
        }
        return .clear
    }
}

public extension HairStyle {
    /// What a new drawn style starts with.
    static let usualOverEyes = 0.3

    /// How much of the eyes drawn hair may cover. 0 keeps them free, and 1 lets every lock fall as it was drawn.
    var overEyes: Double {
        get { eyeShare ?? 1 }
        set { eyeShare = newValue == 1 ? nil : newValue }
    }

    /// The same drawn hair with more or less of it over the eyes.
    func covering(_ overEyes: Double?) throws -> HairStyle {
        guard let overEyes else { return self }
        guard layers != nil else { throw PolyCoreError.invalidOperation("Only drawn hair makes room for the eyes. Choose \(LayeredCut.allCases.map(\.toolName).joined(separator: ", ")) as the style.") }
        var next = self
        next.overEyes = overEyes
        if let problem = next.problem { throw PolyCoreError.invalidOperation(problem) }
        return next
    }
}
