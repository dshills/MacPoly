import Foundation
import simd

/// A piece of clothing from a few settings. It is cut from the shape of whoever wears it, so one recipe fits every body.
public struct Garment: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, CaseIterable, Codable, Identifiable {
        case trousers, shirt
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        /// What is worn further out is put on later.
        var layer: Int { Self.allCases.firstIndex(of: self)! }
    }

    public var kind: Kind
    /// 0 lies close to the body, 1 is wide.
    public var looseness: Double
    /// Shares of what is usual for the piece: 1 is as drawn. For a shirt, how far the hem reaches down. For trousers, how far the legs do.
    public var length: Double
    /// How far the sleeves reach: 0.25 is a T-shirt, 1 ends at the wrist.
    public var sleeves: Double
    /// Linear colors of the cloth, and of the collar, cuffs and waistband.
    public var color: SIMD3<Double>, trim: SIMD3<Double>

    public init(_ kind: Kind, looseness: Double = 0.35, length: Double = 1, sleeves: Double? = nil, color: SIMD3<Double>? = nil, trim: SIMD3<Double>? = nil) {
        self.kind = kind
        self.looseness = looseness
        self.length = length
        self.sleeves = sleeves ?? (kind == .shirt ? 1 : 0)
        let usual: (SIMD3<Double>, SIMD3<Double>)
        switch kind {
        case .shirt: usual = ([0.58, 0.60, 0.55], [0.30, 0.075, 0.045])
        case .trousers: usual = ([0.055, 0.085, 0.16], [0.030, 0.045, 0.085])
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
