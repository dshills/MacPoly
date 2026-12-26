import Foundation
import PolyCore
import simd

public extension NewFigure {
    /// Measurements from a frontal picture. Both sides follow the marked side.
    /// Storing the measured proportions rather than the image keeps the fitted
    /// layers editable even if the reference is discarded after insertion.
    struct Wardrobe: Equatable, Sendable {
        public let hairTip, hem: SIMD2<Double>?
        public let hair: LayeredCut?
        public let colors: [CharacterBody.Part: SIMD3<Double>]
        public let curl: Double
        /// Hair half-width and drop below eyes in head heights.
        public let locks: SIMD2<Double>?
        /// Hem half-width and height above soles in figure heights.
        public let skirt: SIMD2<Double>?

        public init(hairTip: SIMD2<Double>?, locks: SIMD2<Double>?, hem: SIMD2<Double>?, skirt: SIMD2<Double>?,
                    colors: [CharacterBody.Part: SIMD3<Double>], curl: Double = 0) throws {
            guard (hairTip != nil || hem != nil), (locks == nil) == (hairTip == nil), (skirt == nil) == (hem == nil),
                  (0...1).contains(curl),
                  [hairTip, hem].compactMap({ $0 }).allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) }),
                  [locks, skirt].compactMap({ $0 }).allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.x > 0 && $0.y >= 0 }),
                  colors.values.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) && (0...1).contains($0.z) })
            else { throw PolyCoreError.invalidOperation("Mark an outer hair tip or the edge of a skirt in the picture.") }
            self.hairTip = hairTip
            self.hem = hem
            self.colors = colors
            self.locks = locks
            self.skirt = skirt
            self.curl = curl
            self.hair = locks.map { $0.y < 0.96 ? .layered : .flowing }
        }

        /// Keep the first section of each lock fixed, including the parting,
        /// scalp, eyebrows and the start of the braids. Move guide controls
        /// before laying out the bones so the collision chains match the mesh.
        func fitting(_ style: HairStyle) -> HairStyle {
            guard let locks, let layers = style.layers else { return style }
            var result = style
            let fall = min(3.3, max(0.48, locks.y))
            let isLong = layers.contains { layer in layer.guides.contains { ($0.last?.y ?? 0) < -1 } }
            let target = isLong ? fall : min(1.12, fall)
            let lowest = layers.flatMap(\.guides).compactMap { $0.last?.y }.min() ?? -1
            let length = min(2.15, max(0.45, (target - 0.32) / max(0.1, -lowest - 0.32)))
            let spread = min(1.63, max(0.83, locks.x / 0.58))
            result.layers = layers.map { source in
                guard source.kind != .bow, source.guides.contains(where: { ($0.last?.y ?? 0) < -0.55 }) else { return source }
                var layer = source
                if layer.kind == .locks { layer.curl = max(source.curl, curl) }
                if layer.kind == .braid {
                    layer.plaits = max(3, min(10, layer.plaits * sqrt(length)))
                    layer.tuft *= min(1.15, max(0.70, length))
                }
                layer.guides = source.guides.map { points in
                    guard let tip = points.last, tip.y < -0.55 else { return points }
                    let long = !isLong || tip.y < -1
                    let start = layer.kind == .braid ? 0.58 : 0.32
                    return points.map { p in
                        let down = max(0, -p.y - start)
                        let t = min(1, down / 0.55)
                        var q = p
                        q.x *= 1 + (spread - 1) * t * t * (3 - 2 * t)
                        if long { q.y -= down * (length - 1) }
                        return q
                    }
                }
                return layer
            }
            result.swing = HairSwing(swing: min(0.84, 0.40 + 0.17 * fall), stiffness: 0.45 - 0.07 * fall)
            return result
        }

        /// Invert Ruffle's waist drop (56% of waist height) and its radial
        /// flare (75% of drop). Leave clearance for the folded cuff and feet.
        func fitting(_ cloth: Ruffle, to body: CharacterBody) -> Ruffle {
            guard let skirt else { return cloth }
            let waist = (body.legs - 0.045) * 0.64 + (1 - body.head - 0.03) * 0.36
            let drop = min(waist * 0.90, max(0.14, waist - skirt.y - 0.025))
            let room = 0.068 * body.width + 0.077
            let flare = (skirt.x - room) / (0.75 * drop)
            var result = cloth
            result.length = min(1.58, max(0.42, drop / (0.56 * waist)))
            result.flare = min(0.88, max(0.06, flare))
            result.fullness = 1.5 + 1.75 * result.flare
            result.gathers = 0.32 + 0.60 * result.flare
            result.depth = 0.12 + 0.22 * result.flare
            result.lift = min(result.lift, 0.07)
            result.swing = 0.42 + 0.28 * result.flare
            result.stiffness = 0.44 - 0.14 * result.flare
            if cloth.print == .none {
                result.edge = .folded
                // A short, narrow outline calls for a plain gathered skirt.
                if skirt.y > 0.33 && skirt.x < 0.16 {
                    result.layers = 1
                    result.length = max(0.36, result.length - 0.07)
                    result.flare = 0
                }
            }
            return result
        }
    }
}
