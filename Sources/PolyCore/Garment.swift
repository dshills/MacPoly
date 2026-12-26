import Foundation
import simd

/// A piece of clothing from a few settings. It is cut from the shape of whoever wears it, so one recipe fits every body.
public struct Garment: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, CaseIterable, Codable, Identifiable {
        case trousers, shirt, boots, jacket, hat, gloves
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        /// What is worn further out is put on later.
        var layer: Int { Self.allCases.firstIndex(of: self)! }
    }

    public enum ShirtShape: String, Sendable, CaseIterable, Codable, Identifiable {
        case plain, blouse
        public var id: String { rawValue }
        public var title: String { self == .plain ? "Plain" : "Blouse" }
    }

    public enum BootShape: String, Sendable, CaseIterable, Codable, Identifiable {
        /// Cut from the foot, with a flat sole.
        case soft
        /// A block heel, a slim ankle and a worn toe.
        case heeled
        public var id: String { rawValue }
        public var title: String { self == .soft ? "Soft" : "Block Heel" }
    }

    public var kind: Kind
    /// 0 lies close to the body, 1 is wide.
    public var looseness: Double
    /// Shares of what is usual for the piece: 1 is as drawn. How far the hem of a shirt or jacket and the legs of trousers reach down, how far boots reach up, how wide the brim of a hat is, and how far gloves reach up the arm.
    public var length: Double
    /// How far the sleeves reach: 0.25 is a T-shirt, 1 ends at the wrist. For gloves, how much of the fingers they cover: 0 ends at the knuckles, 0.2 below the first joint, 1 covers the tips.
    public var sleeves: Double
    /// Linear colors of the cloth, and of the collar, cuffs and waistband.
    public var color: SIMD3<Double>, trim: SIMD3<Double>
    /// The form of boots. Nil is the soft one.
    public private(set) var boot: BootShape?
    /// Nil preserves the original untucked shirt in existing outfits.
    public private(set) var shirt: ShirtShape?
    /// No more triangles than this. Nil keeps the detail of the body.
    public var triangles: Int?

    public init(_ kind: Kind, looseness: Double = 0.35, length: Double = 1, sleeves: Double? = nil, color: SIMD3<Double>? = nil, trim: SIMD3<Double>? = nil, boot: BootShape? = nil, shirt: ShirtShape? = nil) {
        self.kind = kind
        self.boot = boot == .soft ? nil : boot
        self.shirt = shirt == .plain ? nil : shirt
        self.looseness = looseness
        self.length = length
        self.sleeves = sleeves ?? (kind == .shirt || kind == .jacket ? 1 : kind == .gloves ? 0.2 : 0)
        let usual: (SIMD3<Double>, SIMD3<Double>)
        switch kind {
        case .shirt: usual = ([0.58, 0.60, 0.55], [0.30, 0.075, 0.045])
        case .trousers: usual = ([0.055, 0.085, 0.16], [0.030, 0.045, 0.085])
        case .boots: usual = ([0.115, 0.052, 0.026], [0.030, 0.020, 0.016])
        case .jacket: usual = ([0.105, 0.125, 0.060], [0.040, 0.035, 0.028])
        case .hat: usual = ([0.230, 0.125, 0.058], [0.060, 0.026, 0.018])
        case .gloves: usual = ([0.105, 0.045, 0.024], [0.045, 0.020, 0.012])
        }
        self.color = color ?? usual.0
        self.trim = trim ?? usual.1
    }

    /// Soft boots store nothing, so projects with them stay as they are.
    public var bootShape: BootShape {
        get { boot ?? .soft }
        set { boot = newValue == .soft ? nil : newValue }
    }

    public var shirtShape: ShirtShape {
        get { shirt ?? .plain }
        set { shirt = newValue == .plain ? nil : newValue }
    }

    var isBlouse: Bool { kind == .shirt && shirt == .blouse }
    /// Cuff height measured up the shin from the ankle.
    var bootHeight: Double { 0.62 * length }
    var isHeeled: Bool { kind == .boots && boot == .heeled }

    /// Cloth, trim and any additional surface such as buttons or a worn toe.
    public var tints: [(name: String?, color: SIMD3<Double>)] {
        var colors: [(String?, SIMD3<Double>)] = [(nil, color), ("Trim", trim)]
        if isHeeled { colors.append(("Toe", simd_min(color * 1.4 + 0.006, SIMD3(repeating: 1)))) }
        if isBlouse { colors.append(("Buttons", [0.30, 0.112, 0.038])) }
        return colors
    }

    /// What has to change before the piece can be made, in words.
    public var problem: String? {
        guard (0...1).contains(looseness) else { return "The looseness goes from 0 to 1." }
        guard (0.3...1.2).contains(length) else { return "The length goes from 0.3 to 1.2, where 1 is usual for the piece." }
        guard (0...1).contains(sleeves) else { return "The sleeves go from 0 to 1." }
        guard shirt == nil || kind == .shirt else { return "Only shirts have a shirt shape." }
        guard boot == nil || kind == .boots else { return "Only boots have a boot shape." }
        guard triangles.map({ $0 >= 4 }) ?? true else { return "Ask for at least 4 triangles." }
        guard color.isFinite, trim.isFinite, min(color.min(), trim.min()) >= 0, max(color.max(), trim.max()) <= 1 else { return "Color values go from 0 to 1." }
        return nil
    }
}

/// Clothes that go well together, as a start.
public enum Outfit: String, Sendable, CaseIterable, Codable, Identifiable {
    case everyday, explorer, rider, winter
    public var id: String { rawValue }
    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    public var pieces: [Garment] {
        switch self {
        case .everyday:
            [Garment(.trousers), Garment(.shirt, looseness: 0.45, sleeves: 0.25, color: [0.50, 0.12, 0.075], trim: [0.62, 0.60, 0.54]),
             Garment(.boots, looseness: 0.2, length: 0.6, color: [0.60, 0.58, 0.54], trim: [0.16, 0.05, 0.035])]
        case .explorer: Garment.Kind.allCases.filter { $0 != .gloves }.map { Garment($0) }
        case .rider:
            [Garment(.trousers, looseness: 0.15, color: [0.055, 0.048, 0.045], trim: [0.025, 0.022, 0.020]), Garment(.shirt, color: [0.62, 0.58, 0.50], trim: [0.52, 0.47, 0.38]),
             Garment(.boots, length: 1.15, color: [0.030, 0.022, 0.018], trim: [0.012, 0.010, 0.009]), Garment(.jacket, looseness: 0.2, color: [0.27, 0.030, 0.026], trim: [0.45, 0.29, 0.085])]
        case .winter:
            [Garment(.trousers, looseness: 0.5, color: [0.070, 0.062, 0.058], trim: [0.040, 0.035, 0.032]), Garment(.shirt, color: [0.42, 0.24, 0.055], trim: [0.32, 0.17, 0.035]),
             Garment(.boots, looseness: 0.6, color: [0.19, 0.125, 0.075], trim: [0.56, 0.50, 0.42]), Garment(.jacket, looseness: 0.85, color: [0.035, 0.115, 0.17], trim: [0.60, 0.55, 0.47])]
        }
    }
}
