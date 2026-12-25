import Foundation
import simd

/// Ruffles that look good at once, for the buttons of the panel.
public enum RuffleStyle: String, Sendable, CaseIterable, Identifiable {
    case layeredSkirt, cardSkirt, overskirt, collar, sleeves, cuffs

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .layeredSkirt: "Tiered Skirt"
        case .cardSkirt: "Card Skirt"
        case .overskirt: "Overskirt"
        case .collar: "Collar"
        case .sleeves: "Puff Sleeves"
        case .cuffs: "Cuffs"
        }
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
        case .collar: return Ruffle(.neck, length: 0.5, isStitched: false, color: cream)
        case .sleeves: return Ruffle(.sleeves, layers: 2, length: 1.35, depth: 0.5, evenness: 0.4, flare: 0.32, color: cream)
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
