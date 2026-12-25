import Foundation
import simd

extension Ruffle {
    /// One printed symbol with a place of its own.
    public struct Symbol: Sendable, Hashable, Codable {
        public enum Kind: String, Sendable, CaseIterable, Codable { case heart, club, diamond, spade }
        public var kind: Kind
        /// The tier it is on. The uppermost is 1.
        public var tier: Int
        /// Where it is around the body, in degrees: 0 is in front, and positive goes to the left of the wearer.
        public var angle: Double
        /// 0 is as high on its tier as it can be seen whole, 1 as low.
        public var height: Double
        public var size: Double
        /// How wide it is for its height, where 1 is usual. Narrow ones look upright on cloth that flies.
        public var width: Double

        public init(_ kind: Kind, tier: Int = 1, angle: Double = 0, height: Double = 0.5, size: Double = 1, width: Double = 1) { (self.kind, self.tier, self.angle, self.height, self.size, self.width) = (kind, tier, angle, height, size, width) }

        /// Projects that were saved before symbols had a width have none.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(try c.decode(Kind.self, forKey: .kind), tier: try c.decode(Int.self, forKey: .tier), angle: try c.decode(Double.self, forKey: .angle), height: try c.decode(Double.self, forKey: .height),
                      size: try c.decode(Double.self, forKey: .size), width: try c.decodeIfPresent(Double.self, forKey: .width) ?? 1)
        }

        /// As tools and scripts write it, such as "heart 1 -20 0.5 0.8": the symbol, its tier, angle, height and size, and its width when that is not 1.
        public var text: String {
            let numbers = ([angle, height, size] + (width == 1 ? [] : [width])).map { number -> String in
                let short = (number * 1000).rounded() / 1000
                return short == short.rounded() ? String(Int(short)) : String(short)
            }
            return ([kind.rawValue, String(tier)] + numbers).joined(separator: " ")
        }

        /// What may be left out at the end takes its usual value. Nil when it can not be read or is out of range.
        public init?(_ text: String) {
            let parts = text.split(separator: " ").map(String.init), numbers = parts.dropFirst().map(Double.init)
            guard let kind = parts.first.flatMap({ Kind(rawValue: $0.lowercased()) }), parts.count <= 6, !numbers.contains(where: { $0?.isFinite != true }) else { return nil }
            func at(_ i: Int, _ usual: Double) -> Double { numbers.indices.contains(i) ? numbers[i]! : usual }
            guard let tier = Int(exactly: at(0, 1)) else { return nil }
            self.init(kind, tier: tier, angle: at(1, 0), height: at(2, 0.5), size: at(3, 1), width: at(4, 1))
            guard isValid else { return nil }
        }
        var isValid: Bool { (1...8).contains(tier) && (-180...180).contains(angle) && (0...1).contains(height) && (0.3...2).contains(size) && (0.4...1.5).contains(width) }
    }
    public static let symbolHelp = "Printed symbols with places of their own instead of the even ones, up to 60. Each is a text: heart, club, diamond or spade, then tier (1 is the uppermost), angle (0 in front, positive to the wearer's left, -180 to 180), height (0 to 1), size (0.3 to 2) and, if you like, width (0.4 to 1.5, 1 is usual), such as heart 1 -20 0.5 0.8. They always stay whole. An empty list brings back the even ones."

    /// A symbol on the cloth: its middle, the way to its side, down along the cloth and out of it, how large one length of the picture is, and its place in the picture.
    struct Figure { var middle: V, side: V, down: V, out: V, scale: SIMD2<Double>, kind: Int }

    /// The place in the picture for every corner of a face, or nil when no symbol touches it.
    static func marks(_ face: [V], on figures: [Figure], isTop: Bool) -> [SIMD2<Float>]? {
        let half = ClothPrint.cell / 2
        var best: (far: Double, places: [SIMD2<Double>], kind: Int)?
        for figure in figures {
            let places = face.map { p -> SIMD2<Double> in let to = p - figure.middle; return [simd_dot(to, figure.side), simd_dot(to, figure.down)] / figure.scale }
            let low = places.reduce(SIMD2(repeating: .infinity), simd_min), high = places.reduce(SIMD2(repeating: -.infinity), simd_max), reach = ClothPrint.radius * 1.2
            guard low.x < reach, high.x > -reach, low.y < reach, high.y > -reach, abs(simd_dot(face[0] - figure.middle, figure.out)) < figure.scale.max() * ClothPrint.radius * 4 else { continue }
            let far = simd_length(places.reduce(.zero, +) / Double(places.count))
            if far < best?.far ?? .infinity { best = (far, places, figure.kind) }
        }
        return best.map { best in
            best.places.map { place in
                let x = max(-half, min(half, place.x)), y = max(0.02, min(ClothPrint.zone - 0.02, ClothPrint.figures + place.y))
                return [Float((ClothPrint.cell * (Double(best.kind) + 0.5) + x) / ClothPrint.shape), Float(ClothPrint.down(y, isTop: isTop))]
            }
        }
    }
}
