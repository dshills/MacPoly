import Foundation
import simd

/// A hand with separate fingers, in its own space: x runs from the wrist along the fingers, y points out of the back of the hand, and z
/// points to the side of the thumb. Lengths are in units of half a palm's width. The left and the right hand are mirror images of it.
public struct HandModel: Sendable, Equatable {
    public typealias V = SIMD3<Double>

    /// How a hand is built. 1 is the ordinary hand of a figure.
    public struct Look: Sendable, Equatable, Codable {
        /// The whole hand.
        public var size = 1.0
        /// How long the fingers are for the palm.
        public var fingerLength = 1.0
        /// How thick the fingers are.
        public var fingerThickness = 1.0
        /// How clearly the knuckles, the sinews and the folds of the skin show. 0 is smooth.
        public var knuckles = 1.0
        /// How far the nails reach past the fingertips. 0 leaves them out.
        public var nails = 1.0
        public init(size: Double = 1, fingerLength: Double = 1, fingerThickness: Double = 1, knuckles: Double = 1, nails: Double = 1) {
            self.size = size; self.fingerLength = fingerLength; self.fingerThickness = fingerThickness; self.knuckles = knuckles; self.nails = nails
        }
        public static let ordinary = Look()

        /// What has to change before a hand can be made, in words.
        public var problem: String? {
            guard (0.6...1.6).contains(size) else { return "The size of the hand goes from 0.6 to 1.6." }
            guard (0.7...1.4).contains(fingerLength) else { return "The length of the fingers goes from 0.7 to 1.4." }
            guard (0.7...1.4).contains(fingerThickness) else { return "The thickness of the fingers goes from 0.7 to 1.4." }
            guard (0...2).contains(knuckles) else { return "The knuckles go from 0 to 2." }
            guard (0...3).contains(nails) else { return "The nails go from 0, without nails, to 3." }
            return nil
        }
    }

    public enum Finger: Int, Sendable, CaseIterable, Codable {
        case thumb, index, middle, ring, little
        /// The bones are named after it: "Index 1.L" is the joint at the knuckle.
        public var bone: String { ["Thumb", "Index", "Middle", "Ring", "Little"][rawValue] }
    }

    /// One finger at rest: three joints and the tip, the radius at each of them, and the direction of its nail.
    public struct Chain: Sendable, Equatable {
        public var points: [V], radii: [Double], back: V
        public func way(_ k: Int) -> V { simd_normalize(points[k + 1] - points[k]) }
        public func length(_ k: Int) -> Double { simd_distance(points[k], points[k + 1]) }
        /// Columns: along the bone, out of its back, and the third axis. A bend turns against that third axis.
        public func frame(_ k: Int) -> simd_double3x3 {
            let x = way(k), y = simd_normalize(back - x * simd_dot(back, x))
            return simd_double3x3(columns: (x, y, simd_cross(x, y)))
        }
    }

    public let look: Look
    public let chains: [Chain]

    public init(_ look: Look = .ordinary) {
        self.look = look
        let s = look.size, long = look.fingerLength, thick = look.fingerThickness
        func finger(_ x: Double, _ y: Double, _ z: Double, _ fan: Double, _ lengths: [Double], _ radii: [Double]) -> Chain {
            let a = fan * .pi / 180, way = V(cos(a), -0.02, sin(a))
            var points = [V(x, y, z) * s]
            for l in lengths { points.append(points.last! + simd_normalize(way) * (l * s * long)) }
            return Chain(points: points, radii: radii.map { $0 * s * thick }, back: [0, 1, 0])
        }
        // The thumb starts at the wrist and stands out to the side.
        let root = V(0.34, -0.14, 0.46) * s, w1 = simd_normalize(V(0.78, -0.10, 0.62)), w2 = simd_normalize(V(0.88, -0.10, 0.46)), w3 = simd_normalize(V(0.93, -0.06, 0.36))
        let t1 = root + w1 * (1.06 * s), t2 = t1 + w2 * (0.66 * s * long), t3 = t2 + w3 * (0.50 * s * long)
        chains = [Chain(points: [root, t1, t2, t3], radii: [0.34, 0.235, 0.205, 0.158].enumerated().map { $1 * s * ($0 == 0 ? 1 : thick) }, back: simd_normalize(V(-0.30, 0.62, 0.72))),
                  finger(1.96, 0.015, 0.640, 4.5, [0.98, 0.60, 0.50], [0.235, 0.190, 0.166, 0.122]),
                  finger(2.02, 0.050, 0.215, 0.5, [1.08, 0.70, 0.52], [0.240, 0.194, 0.168, 0.124]),
                  finger(1.93, 0.020, -0.212, -4.0, [1.00, 0.66, 0.52], [0.228, 0.182, 0.160, 0.118]),
                  finger(1.76, -0.040, -0.605, -10.0, [0.80, 0.46, 0.46], [0.205, 0.160, 0.142, 0.106])]
    }

    /// A hand with measures of its own.
    init(chains: [Chain], look: Look = .ordinary) { self.chains = chains; self.look = look }

    public subscript(_ finger: Finger) -> Chain { chains[finger.rawValue] }
}

/// How a hand is held. The angles are in degrees from the flat hand at rest.
public struct HandPose: Sendable, Equatable, Codable {
    /// For each finger from the index to the little one: the bend at the knuckle, in the middle and at the tip, and how far it leans to the thumb's side.
    public var fingers: [SIMD4<Double>]
    /// How far the thumb turns in front of the palm, how far it lies in over the palm, and its bends in the middle and at the tip.
    public var thumb: SIMD4<Double>

    public init(fingers: [SIMD4<Double>], thumb: SIMD4<Double>) { self.fingers = fingers; self.thumb = thumb }

    public enum Ready: String, Sendable, CaseIterable, Codable {
        case rest, relaxed, open, fist, point, hip, hold, pinch
        public var title: String { ["Flat", "Relaxed", "Open", "Fist", "Pointing", "On the Hip", "Holding", "Fingertips"][Self.allCases.firstIndex(of: self)!] }
        public var pose: HandPose {
            switch self {
            case .rest: HandPose(fingers: [.zero, .zero, .zero, .zero], thumb: .zero)
            case .relaxed: HandPose(fingers: [[17, 30, 15, 2], [26, 37, 18, 0], [33, 41, 20, -1], [36, 44, 21, -4]], thumb: [22, 4, 13, 18])
            case .open: HandPose(fingers: [[-8, 3, 2, 8], [-6, 3, 2, 1], [-5, 5, 2, -7], [-4, 7, 3, -15]], thumb: [2, -20, -4, -6])
            case .fist: HandPose(fingers: [[88, 108, 64, 0], [90, 107, 66, 0], [92, 105, 66, 2], [94, 102, 64, 6]], thumb: [78, -10, 30, 52])
            case .point: HandPose(fingers: [[2, 5, 3, 0], [88, 106, 64, 0], [91, 105, 64, 2], [93, 102, 62, 5]], thumb: [74, -4, 28, 48])
            case .hip: HandPose(fingers: [[12, 28, 15, -1], [17, 35, 19, -1], [20, 40, 22, 1], [21, 45, 24, 3]], thumb: [0, -35, -8, -8])
            case .hold: HandPose(fingers: [[58, 70, 40, 0], [62, 72, 42, 0], [66, 72, 42, 1], [70, 70, 40, 3]], thumb: [84, -14, 18, 44])
            case .pinch: HandPose(fingers: [[48, 68, 10, -11], [30, 36, 18, 0], [24, 31, 15, -4], [18, 27, 13, -10]], thumb: [78, -8, -5, -8])
            }
        }
    }

    /// `amount` 0 is this pose and 1 is `other`.
    public func blended(_ other: HandPose, _ amount: Double) -> HandPose {
        HandPose(fingers: zip(fingers, other.fingers).map { $0 + ($1 - $0) * amount }, thumb: thumb + (other.thumb - thumb) * amount)
    }

    /// Three sliders on top of any pose, each from -1 to 1. Curl opens or closes the fingers, spread presses them together or fans them out, and
    /// thumb moves it out to the side or in over the palm.
    public func adjusted(curl: Double = 0, spread: Double = 0, thumb inward: Double = 0) -> HandPose {
        var pose = self
        let goal = (curl < 0 ? Ready.open : .fist).pose, fan = [7.0, 1.5, -5.0, -13.0], amount = min(abs(curl), 1)
        for i in 0..<4 {
            let lean = pose.fingers[i].w
            pose.fingers[i] += (goal.fingers[i] - pose.fingers[i]) * amount
            // Closed fingers cannot fan out.
            pose.fingers[i].w = lean + fan[i] * spread * max(0.15, 1 - pose.fingers[i].x / 80)
        }
        pose.thumb += ((inward < 0 ? Ready.open : .fist).pose.thumb - pose.thumb) * min(abs(inward), 1)
        return pose
    }

    /// What each joint turns by, in the space of the resting hand and measured from the part above it.
    public func turns(_ hand: HandModel) -> [[simd_quatd]] { HandModel.Finger.allCases.map { turns(hand, $0) } }

    func turns(_ hand: HandModel, _ finger: HandModel.Finger) -> [simd_quatd] {
        func turn(_ degrees: Double, _ axis: SIMD3<Double>) -> simd_quatd { simd_quatd(angle: degrees * .pi / 180, axis: axis) }
        let chain = hand[finger], axes = (0..<3).map { -chain.frame($0).columns.2 }
        if finger == .thumb {
            // Around the hand's own length into opposition, then flat across the palm.
            return [turn(thumb.x, [1, 0, 0]) * turn(thumb.y, axes[0]), turn(thumb.z, axes[1]), turn(thumb.w, axes[2])]
        }
        let f = fingers[finger.rawValue - 1]
        return [turn(-f.w, chain.frame(0).columns.1) * turn(f.x, axes[0]), turn(f.y, axes[1]), turn(f.z, axes[2])]
    }

    /// Where every joint and tip ends up, and how each joint is turned from rest.
    public func placed(_ hand: HandModel) -> [(points: [SIMD3<Double>], turns: [simd_quatd])] {
        HandModel.Finger.allCases.map { placed(hand, $0) }
    }

    func placed(_ hand: HandModel, _ finger: HandModel.Finger) -> (points: [SIMD3<Double>], turns: [simd_quatd]) {
        let chain = hand[finger], local = turns(hand, finger)
        var at = [chain.points[0]], whole = [simd_quatd](), above = simd_quatd(angle: 0, axis: [1, 0, 0])
        for k in 0..<3 { above = above * local[k]; whole.append(above); at.append(at[k] + above.act(chain.points[k + 1] - chain.points[k])) }
        return (at, whole)
    }
}
