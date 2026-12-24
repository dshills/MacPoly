import Foundation

/// The speed of one segment. The key that starts the segment carries it, and it shapes a linear segment only.
public struct KeyEaseCurve: Codable, Hashable, Sendable {
    public enum Shape: String, Codable, CaseIterable, Sendable {
        case sine, cubic, back, bounce, elastic

        public var displayName: String { rawValue.capitalized }
    }

    public enum Direction: String, Codable, CaseIterable, Sendable {
        case easeIn, easeOut, easeInOut

        public var displayName: String {
            switch self {
            case .easeIn: "In"
            case .easeOut: "Out"
            case .easeInOut: "In and Out"
            }
        }
    }

    public var shape: Shape
    public var direction: Direction

    public init(_ shape: Shape, _ direction: Direction = .easeInOut) {
        self.shape = shape
        self.direction = direction
    }

    public static let allCases: [KeyEaseCurve] = Shape.allCases.flatMap { shape in Direction.allCases.map { .init(shape, $0) } }

    public var displayName: String { "\(shape.displayName) \(direction.displayName)" }

    /// The share of the way from one key to the next. Back and Elastic leave 0...1. The ends are exact.
    public func value(at time: Double) -> Double {
        guard time > 0 else { return 0 }
        guard time < 1 else { return 1 }
        switch direction {
        case .easeIn: return start(time)
        case .easeOut: return 1 - start(1 - time)
        case .easeInOut: return time < 0.5 ? start(2 * time) / 2 : 1 - start(2 - 2 * time) / 2
        }
    }

    private func start(_ t: Double) -> Double {
        switch shape {
        case .sine: return 1 - cos(t * .pi / 2)
        case .cubic: return t * t * t
        case .back: return t * t * (2.70158 * t - 1.70158)
        case .elastic: return -pow(2, 10 * t - 10) * sin((10 * t - 10.75) * 2 * .pi / 3)
        case .bounce:
            var u = 1 - t
            let d = 2.75
            if u < 1 / d { return 1 - 7.5625 * u * u }
            if u < 2 / d { u -= 1.5 / d; return 1 - (7.5625 * u * u + 0.75) }
            if u < 2.5 / d { u -= 2.25 / d; return 1 - (7.5625 * u * u + 0.9375) }
            u -= 2.625 / d
            return 1 - (7.5625 * u * u + 0.984375)
        }
    }

    /// The lowest and highest share this curve reaches.
    public var range: ClosedRange<Double> { Self.ranges[self] ?? 0...1 }

    private static let ranges: [KeyEaseCurve: ClosedRange<Double>] = Dictionary(uniqueKeysWithValues: allCases.map { curve in
        let values = (0...4096).map { curve.value(at: Double($0) / 4096) }
        return (curve, values.min()!...values.max()!)
    })

    /// Speed where the segment starts or ends, as a multiple of even speed.
    public func speed(atEnd: Bool) -> Double {
        let h = 1e-6
        return atEnd ? (1 - value(at: 1 - h)) / h : value(at: h) / h
    }
}

/// An ease on the segment that starts at a key.
public struct KeyEase: Codable, Hashable, Sendable {
    public var keyID: KeyID
    public var curve: KeyEaseCurve
    public init(keyID: KeyID, curve: KeyEaseCurve) {
        self.keyID = keyID
        self.curve = curve
    }
}

public extension Quatd {
    /// Turns from `a` towards `b` along the shorter arc. A share outside 0...1 turns past either end.
    static func turning(_ a: Quatd, _ b: Quatd, share: Double) -> Quatd {
        let from = a.normalized() ?? .identity
        guard share.isFinite, var delta = (from.inverse * (b.normalized() ?? .identity)).normalized() else { return from }
        if delta.w < 0 { delta = delta.negated }
        let axis = SIMD3(delta.x, delta.y, delta.z)
        let length = (axis.x * axis.x + axis.y * axis.y + axis.z * axis.z).squareRoot()
        guard length > 1e-12 else { return from }
        let turned = Quatd(axis: axis / length, angleRadians: 2 * atan2(length, delta.w) * share)
        return (from * turned).normalized() ?? from
    }
}

/// The same numbers on every machine, from integer steps only.
enum CurveNoise {
    private static func lattice(_ index: Int64, _ seed: Int64) -> Double {
        var x = UInt64(bitPattern: index) &* 0x9E37_79B9_7F4A_7C15 ^ (UInt64(bitPattern: seed) &* 0xD6E8_FEB8_6659_FD93)
        x ^= x >> 30; x &*= 0xBF58_476D_1CE4_E5B9
        x ^= x >> 27; x &*= 0x94D0_49BB_1331_11EB
        x ^= x >> 31
        return Double(x >> 11) / Double(1 << 52) - 1
    }

    /// A smooth value between -1 and 1 that passes one random level for each whole step.
    static func value(_ position: Double, seed: Int64) -> Double {
        guard position.isFinite, abs(position) < 1e15 else { return 0 }
        let base = position.rounded(.down), t = position - base
        let a = lattice(Int64(base), seed), b = lattice(Int64(base) + 1, seed)
        return a + (b - a) * t * t * t * (t * (6 * t - 15) + 10)
    }
}
