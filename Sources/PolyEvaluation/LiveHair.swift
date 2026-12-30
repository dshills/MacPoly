import simd
import PolyCore

/// Hair as it shows while you work. Final pictures and files get every hair with every bend.
enum LiveHair {
    /// How many pieces of hair one object shows.
    static let pieces = 64_000

    static func count(_ strands: [GroomStrand]) -> Int { strands.reduce(0) { $0 + $1.points.count - 1 } }

    /// First leaves out bends too small to see, which keeps all hairs as fine as they are.
    /// Only if that is not enough, it takes an even share of the hairs, each a little wider, so that they cover the same.
    static func thinned(_ all: [GroomStrand], to limit: Int) -> [GroomStrand] {
        guard count(all) > limit else { return all }
        let strands = all.map { GroomStrand(guideID: $0.guideID, childIndex: $0.childIndex, points: straightened($0.points, within: $0.radius * 3), radius: $0.radius) }
        let pieces = count(strands)
        guard pieces > limit else { return strands }
        let share = Double(limit) / Double(pieces), wider = pow(share, -0.75)
        var sum = 0.5
        return strands.compactMap { strand in
            sum += share
            guard sum >= 1 else { return nil }
            sum -= 1
            return GroomStrand(guideID: strand.guideID, childIndex: strand.childIndex, points: strand.points, radius: strand.radius * wider)
        }
    }

    /// The same hairs and point indices at every pose, including calm frames.
    /// Budget by authored segment counts, never the angle of a moving curl.
    static func sampled(_ all: [GroomStrand], to limit: Int, wind: SIMD3<Double>) -> [GroomStrand] {
        guard limit > 0, !all.isEmpty else { return [] }
        // Reserve up to four pieces per hair to keep a soft arc. If even
        // those will not fit, sample evenly and compensate for lost coverage.
        func minimum(_ strand: GroomStrand) -> Int { min(4, strand.points.count - 1) }
        var reserved = all.reduce(0) { $0 + minimum($1) }
        let hairs: [GroomStrand]
        if reserved > limit {
            let keep = max(1, limit / 4)
            hairs = (0..<keep).map { all[(2 * $0 + 1) * all.count / (2 * keep)] }
            reserved = hairs.reduce(0) { $0 + minimum($1) }
        } else {
            hairs = all
        }
        let wider = pow(Double(all.count) / Double(hairs.count), 0.75)
        // Integer apportionment keeps the sum bounded even with mixed counts.
        let available = count(hairs) - reserved
        let spare = min(available, max(0, limit - reserved))
        var balance = 0
        return hairs.map { strand in
            let path = PortraitBreeze.bent(strand, wind: wind)
            let last = path.count - 1
            var pieces = min(limit, minimum(strand))
            if available > 0 {
                balance += (last - pieces) * spare
                pieces += balance / available
                balance %= available
            }
            // Bend the original path first. Both ends and every selected
            // point then exactly match their full-resolution positions.
            let points = pieces == last ? path : (0...pieces).map { path[($0 * last + pieces / 2) / pieces] }
            return GroomStrand(guideID: strand.guideID, childIndex: strand.childIndex,
                               points: points, radius: strand.radius * wider)
        }
    }

    /// The same line without the points that lie this close to a straight piece between others.
    static func straightened(_ points: [SIMD3<Double>], within limit: Double) -> [SIMD3<Double>] {
        guard points.count > 2 else { return points }
        var kept = [points[0]], from = 0, to = 2
        func fits(_ from: Int, _ to: Int) -> Bool {
            let start = points[from], whole = points[to] - start, size = simd_length_squared(whole)
            guard size > 1e-22 else { return false }
            return (from + 1..<to).allSatisfy { i in
                let off = points[i] - start, along = max(0, min(1, simd_dot(off, whole) / size))
                return simd_length_squared(off - whole * along) <= limit * limit
            }
        }
        while to < points.count {
            if !fits(from, to) {
                from = to - 1
                kept.append(points[from])
            }
            to += 1
        }
        kept.append(points[points.count - 1])
        return kept
    }
}
