import Foundation
import simd

/// Ruffles that look good at once, for the buttons of the panel.
public enum RuffleStyle: String, Sendable, CaseIterable, Identifiable {
    case layeredSkirt, cardSkirt, overskirt, heavyCloth, coatTails, collar, sleeves, cuffs

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .layeredSkirt: "Tiered Skirt"
        case .cardSkirt: "Card Skirt"
        case .overskirt: "Overskirt"
        case .heavyCloth: "Heavy Cloth"
        case .coatTails: "Coat Tails"
        case .collar: "Collar"
        case .sleeves: "Puff Sleeves"
        case .cuffs: "Cuffs"
        }
    }

    @_spi(Automation) public static var known: String { allCases.map(\.rawValue).joined(separator: ", ") }

    /// The place that settings with a look belong to.
    public static func place(of name: String?) -> Ruffle.Place? { name.flatMap(Self.init)?.ruffle.place }

    /// The look on a ruffle that is there already. How it moves, whether it has bloomers and its limit stay.
    @_spi(Automation) public func laid(on old: Ruffle) -> Ruffle {
        var next = ruffle
        (next.swing, next.stiffness, next.hasBloomers, next.triangles) = (old.swing, old.stiffness, old.hasBloomers, old.triangles)
        return next
    }

    public var ruffle: Ruffle {
        let cream = SIMD3(0.78, 0.66, 0.52)
        switch self {
        case .layeredSkirt: return Ruffle(.waist)
        case .cardSkirt:
            var skirt = Ruffle(.waist, layers: 5, fullness: 3, evenness: 0.1, flare: 0.4, rise: 0.05, spread: 1, top: 0.45, lift: 0.3, gathers: 0.8, waves: 0.6, print: .cardSuits, isStitched: false, color: cream)
            (skirt.symbolSize, skirt.symbolRows) = (0.75, 1)
            return skirt
        case .overskirt:
            var skirt = Ruffle(.waist, layers: 1, length: 1.7, fullness: 3.4, depth: 0.8, evenness: 0.3, flare: 0, rise: 0.8, opening: 0.26, facing: 10, spread: 0.8, gathers: 1, waves: 0.15, edge: .plain, isStitched: false, color: [0.13, 0.010, 0.018])
            skirt.over = 1
            return skirt
        case .heavyCloth:
            // Broad, uneven folds that hang clear of the floor.
            var skirt = Self.overskirt.ruffle
            (skirt.length, skirt.fullness, skirt.depth, skirt.evenness, skirt.gathers, skirt.waves, skirt.seed) = (1.3, 2, 1, 0, 0.6, 0.6, 7)
            return skirt
        case .coatTails:
            // Two long panels that taper from the hips to a tip behind each leg.
            var coat = Ruffle(.waist, layers: 1, length: 1.55, fullness: 1.25, depth: 0.3, evenness: 0.8, flare: 0, rise: 0.7, opening: 0.3, points: 1, spread: 1, gathers: 0, edge: .folded, isStitched: false, color: [0.05, 0.035, 0.09], trim: [0.62, 0.38, 0.10])
            (coat.over, coat.tails, coat.border) = (1, 0.75, 0.3)
            return coat
        case .collar: return Ruffle(.neck, length: 0.5, isStitched: false, color: cream)
        case .sleeves:
            var sleeves = Ruffle(.sleeves, layers: 1, length: 1.2, depth: 0.5, evenness: 0.2, flare: 0.5, gathers: 0.6, color: cream)
            sleeves.creases = 1
            return sleeves
        case .cuffs: return Ruffle(.wrists, color: cream)
        }
    }
}

public extension MeshHandle {
    /// One piece of a pair, such as cuffs, on the side where x is positive.
    func oneOfPair() throws -> MeshHandle {
        let places = Dictionary(uniqueKeysWithValues: vertices.map { ($0.id, $0.position.x) }), corners = corners
        return try removing(faces: faces.filter { f in places[corners[Int(f.cornerStart)].vertexID]! < 0 }.map(\.id))
    }
}
