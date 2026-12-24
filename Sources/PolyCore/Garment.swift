import Foundation
import simd

/// A piece of clothing from a few settings. It is cut from the shape of whoever wears it, so one recipe fits every body.
public struct Garment: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, CaseIterable, Codable, Identifiable {
        case trousers, shirt, boots, jacket, hat
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        /// What is worn further out is put on later.
        var layer: Int { Self.allCases.firstIndex(of: self)! }
    }

    public var kind: Kind
    /// 0 lies close to the body, 1 is wide.
    public var looseness: Double
    /// Shares of what is usual for the piece: 1 is as drawn. How far the hem of a shirt or jacket and the legs of trousers reach down, how far boots reach up, and how wide the brim of a hat is.
    public var length: Double
    /// How far the sleeves reach: 0.25 is a T-shirt, 1 ends at the wrist.
    public var sleeves: Double
    /// Linear colors of the cloth, and of the collar, cuffs and waistband.
    public var color: SIMD3<Double>, trim: SIMD3<Double>

    public init(_ kind: Kind, looseness: Double = 0.35, length: Double = 1, sleeves: Double? = nil, color: SIMD3<Double>? = nil, trim: SIMD3<Double>? = nil) {
        self.kind = kind
        self.looseness = looseness
        self.length = length
        self.sleeves = sleeves ?? (kind == .shirt || kind == .jacket ? 1 : 0)
        let usual: (SIMD3<Double>, SIMD3<Double>)
        switch kind {
        case .shirt: usual = ([0.58, 0.60, 0.55], [0.30, 0.075, 0.045])
        case .trousers: usual = ([0.055, 0.085, 0.16], [0.030, 0.045, 0.085])
        case .boots: usual = ([0.115, 0.052, 0.026], [0.030, 0.020, 0.016])
        case .jacket: usual = ([0.105, 0.125, 0.060], [0.040, 0.035, 0.028])
        case .hat: usual = ([0.230, 0.125, 0.058], [0.060, 0.026, 0.018])
        }
        self.color = color ?? usual.0
        self.trim = trim ?? usual.1
    }

    /// What has to change before the piece can be made, in words.
    public var problem: String? {
        guard (0...1).contains(looseness) else { return "The looseness goes from 0 to 1." }
        guard (0.3...1.2).contains(length) else { return "The length goes from 0.3 to 1.2, where 1 is usual for the piece." }
        guard (0...1).contains(sleeves) else { return "The sleeves go from 0 to 1." }
        guard color.isFinite, trim.isFinite, min(color.min(), trim.min()) >= 0, max(color.max(), trim.max()) <= 1 else { return "Color values go from 0 to 1." }
        return nil
    }
}
