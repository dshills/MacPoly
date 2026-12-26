import Foundation
import simd

/// One layer of drawn hair, such as a fringe, the sides, loose strands or a braid. Locks follow its guide curves.
public struct HairLayer: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable, Codable { case locks, braid, bow }

    public var id = UUID()
    public var name: String
    public var kind = Kind.locks
    /// Curves from root to tip in the measure of the head: 1 is its height, x goes to its left, y up from its middle and z to the face.
    public var guides: [[SIMD3<Double>]]
    /// Also grows on the other side of the head.
    public var isMirrored = false
    /// How many locks follow each guide.
    public var locks = 3
    /// Half the width of a lock, and its thickness, in shares of the head's height.
    public var width = 0.05, thickness = 0.03
    /// 0 stays wide and closes in a short point, 1 narrows all the way.
    public var taper = 0.5
    /// 0 is straight, 1 winds in ringlets.
    public var curl = 0.0
    /// How far a lock swings to one side and back on its way, and how far it turns around itself, in turns.
    public var bend = 0.3, twist = 0.0
    /// Into how many points the tip of a lock divides.
    public var split = 1
    /// Fine strands that leave each guide and go their own way.
    public var strays = 0
    /// How much of the hair takes the darker tone: roots, undersides and locks that lie below others.
    public var depth = 0.5
    /// How far the locks of a guide lie apart at the root, and how far they come together at the tip.
    public var spread = 0.05, bunch = 0.5
    /// How far the locks differ in length and place.
    public var mess = 0.3
    /// How tall the band of light is that runs across the locks. 0 leaves it out.
    public var shine = 0.5
    /// How often the strands of a braid cross, the length of its loose end in shares of the head.
    public var plaits = 7.0, tuft = 0.45
    /// A ribbon ties the end of a braid, or the roots of locks that hang from one place, such as a ponytail.
    public var hasRibbon = false
    public var seed: UInt64 = 1

    private var gapShare: Double?
    /// How wide the dark gap beside each lock is at its root. It runs out toward the tip.
    public var gaps: Double {
        get { gapShare ?? 0 }
        set { gapShare = newValue == 0 ? nil : newValue }
    }

    private var lengthShare: Double?
    /// How long the hair is, as a share of its guides. Shorter hair ends on the way, longer hair runs on.
    public var length: Double {
        get { lengthShare ?? 1 }
        set { lengthShare = newValue == 1 ? nil : newValue }
    }

    private var lineBands: Int?
    /// How densely drawn lines lie on each strand of a braid.
    public var lines: Int {
        get { lineBands ?? 1 }
        set { lineBands = newValue == 1 ? nil : newValue }
    }

    private var bowFold: Double?
    /// The original straight loops have no drape. Leave their saved form alone.
    public var fold: Double {
        get { bowFold ?? 0 }
        set { bowFold = newValue == 0 ? nil : newValue }
    }

    private var smoothingShare: Double?
    /// Soften guide corners while retaining the artist's handles and endpoints.
    public var smoothing: Double {
        get { smoothingShare ?? 0 }
        set { smoothingShare = newValue == 0 ? nil : newValue }
    }

    /// A single length-weighted fairing pass. The shorter adjacent segment
    /// limits drift even if two handles are very close together.
    private func softened(_ guide: [SIMD3<Double>]) -> [SIMD3<Double>] {
        guard kind == .locks, smoothing > 0, guide.count >= 3 else { return guide }
        var result = guide
        for i in 1..<(guide.count - 1) {
            let a = guide[i - 1] - guide[i], b = guide[i + 1] - guide[i]
            let left = simd_length(a), right = simd_length(b)
            if left + right > 1e-9 {
                result[i] += (a * right + b * left) * (0.42 * smoothing / (left + right))
            }
        }
        return result
    }

    private var roundShare: Double?
    /// How round the links of a braid are. 0 takes the fewest triangles.
    public var roundness: Double {
        get { roundShare ?? 0.5 }
        set { roundShare = newValue == 0.5 ? nil : newValue }
    }

    /// The guides as long as the hair is. The swing reads them too, so that bones reach as far as the hair.
    var laid: [[SIMD3<Double>]] {
        let curves = kind == .locks && smoothing > 0 ? guides.map(softened) : guides
        guard kind != .bow, let lengthShare else { return curves }
        return curves.map { guide in
            guard guide.count > 1 else { return guide }
            let curve = HairCurve(guide), last = guide.count - 1
            guard lengthShare > 1 else { return (0...last).map { curve.at(lengthShare * Double($0) / Double(last)) } }
            // Hair that runs on bends down a little on its way.
            let more = curve.length * (lengthShare - 1), way = curve.way(1)
            return guide + [0.5, 1].map { curve.at(1) + simd_normalize(way + [0, -0.4 * $0, 0]) * more * $0 }
        }
    }

    public init(_ name: String, kind: Kind = .locks, guides: [[SIMD3<Double>]]) {
        (self.name, self.kind, self.guides, hasRibbon) = (name, kind, guides, kind == .braid)
    }
}
