import Foundation
import simd

/// One number of a layer that people, scripts and agents can change, with the words for it.
public struct HairLayerSetting: Sendable, Identifiable {
    public let key: String, title: String, words: String
    public let range: ClosedRange<Double>
    /// Counts have no fractions.
    public let isWhole: Bool
    public let get: @Sendable (HairLayer) -> Double
    let put: @Sendable (inout HairLayer, Double) -> Void
    public let kinds: [HairLayer.Kind]
    public var id: String { key }

    private init(_ key: String, _ title: String, _ range: ClosedRange<Double>, _ path: WritableKeyPath<HairLayer, Double> & Sendable, for kinds: [HairLayer.Kind] = [.locks, .braid], _ words: String) {
        (self.key, self.title, self.range, self.kinds, self.words, isWhole) = (key, title, range, kinds, words, false)
        (get, put) = ({ $0[keyPath: path] }, { $0[keyPath: path] = $1 })
    }

    private init(_ key: String, _ title: String, count range: ClosedRange<Int>, _ path: WritableKeyPath<HairLayer, Int> & Sendable, for kinds: [HairLayer.Kind] = [.locks, .braid], _ words: String) {
        (self.key, self.title, self.range, self.kinds, self.words, isWhole) = (key, title, Double(range.lowerBound)...Double(range.upperBound), kinds, words, true)
        (get, put) = ({ Double($0[keyPath: path]) }, { $0[keyPath: path] = Int($1.rounded()) })
    }

    /// Sets the number if it is one that the setting can hold.
    public func set(_ value: Double, on layer: inout HairLayer) throws {
        guard value.isFinite, range.contains(value), !isWhole || value == value.rounded() else { throw PolyCoreError.invalidOperation("\(layer.name): \(limits)") }
        put(&layer, value)
    }

    var limits: String {
        func text(_ number: Double) -> String { number == number.rounded() ? "\(Int(number))" : "\(number)" }
        return "\(key) is \(isWhole ? "a whole number" : "a number") from \(text(range.lowerBound)) to \(text(range.upperBound))."
    }

    /// Every one of them. A new number of a layer needs a row here, and shows up in the app, the tools and the limits.
    public static let all: [HairLayerSetting] = [
        .init("locks", "Locks", count: 1...24, \.locks, for: [.locks], "How many locks follow each guide."),
        .init("length", "Length", 0.2...3, \.length, for: HairLayer.Kind.allCases, "How long the hair is, as a share of its guides. 1 ends where they end. On a bow, sets the length of the tails."),
        .init("width", "Width", 0.004...0.3, \.width, for: HairLayer.Kind.allCases, "Half the width of a lock or braid, or the size of a bow. 1 is the height of the head."),
        .init("thickness", "Thickness", 0.004...0.2, \.thickness, for: HairLayer.Kind.allCases, "How thick a lock, braid or bow loop is. 1 is the height of the head."),
        .init("taper", "Taper", 0...1, \.taper, "0 stays wide and closes in a short point, 1 narrows all the way."),
        .init("fold", "Fold", 0...1, \.fold, for: [.bow], "Soften the bow loops, deepen the pleats and let one tail fall farther."),
        .init("smoothing", "Smooth Bends", 0...1, \.smoothing, for: [.locks], "Round the turns of a lock and add detail along its curve. 0 follows the original guide. The root and tip stay in place."),
        .init("bend", "Bend", 0...1, \.bend, for: [.locks], "How far a lock swings to one side and back on its way."),
        .init("twist", "Twist", -3...3, \.twist, for: HairLayer.Kind.allCases, "How often a lock turns around itself. A braid turns its front to one side instead: 0.25 is a quarter turn."),
        .init("curl", "Curl", 0...1, \.curl, for: [.locks], "0 is straight, 1 winds in ringlets."),
        .init("split", "Split Tips", count: 1...6, \.split, for: [.locks], "Into how many points the tip of a lock divides."),
        .init("strays", "Loose Strands", count: 0...12, \.strays, "Fine strands that leave each guide and go their own way."),
        .init("spread", "Spread", 0...0.4, \.spread, for: [.locks], "How far the locks of a guide lie apart at the root."),
        .init("bunch", "Bunch", 0...1, \.bunch, for: [.locks], "How far the locks of a guide come together at the tip."),
        .init("mess", "Mess", 0...1, \.mess, for: [.locks], "How far the locks differ in length and place."),
        .init("depth", "Depth", 0...1, \.depth, "How much of the hair takes the darker tone: roots, undersides and locks below others."),
        .init("gaps", "Gaps", 0...1, \.gaps, for: [.locks], "How wide the dark gaps between locks are. They begin wide at the root and run out toward the tip."),
        .init("shine", "Shine", 0...1, \.shine, "How tall the band of light across the locks is. 0 leaves it out."),
        .init("plaits", "Plaits", 1...30, \.plaits, for: [.braid], "How often the strands of a braid cross."),
        .init("lines", "Fine Lines", count: 1...4, \.lines, for: [.braid], "How densely fine drawn lines run along each strand of a braid. They add no triangles."),
        .init("roundness", "Roundness", 0...1, \.roundness, for: [.braid], "How round the links of a braid are. 0 takes the fewest triangles, for games, and 1 is for pictures from close by."),
        .init("tuft", "Loose End", 0...2, \.tuft, for: [.braid], "How long the loose end of a braid is. 1 is the height of the head.")
    ]
}

public extension HairLayer {
    static let mostGuides = 64, mostPoints = 32, longestName = 64

    /// What has to change before the layer can be drawn, in words.
    var problem: String? {
        let own = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !own.isEmpty, name.count <= Self.longestName else { return "A layer of hair needs a name of up to \(Self.longestName) letters." }
        for setting in HairLayerSetting.all where !setting.range.contains(setting.get(self)) { return "\(name): \(setting.limits)" }
        guard (1...Self.mostGuides).contains(guides.count) else { return "\(name): a layer has 1 to \(Self.mostGuides) guides." }
        for guide in guides {
            guard (2...Self.mostPoints).contains(guide.count) else { return "\(name): a guide has 2 to \(Self.mostPoints) points." }
            guard guide.allSatisfy({ $0.isFinite && simd_reduce_max(simd_abs($0)) <= 8 }) else { return "\(name): the points of a guide lie at most 8 head heights away." }
            let length = zip(guide, guide.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
            guard (0.02...12).contains(length) else { return "\(name): a guide is 0.02 to 12 head heights long." }
        }
        return nil
    }

    /// How many locks, points of locks and loose strands it lays. A braid counts as three locks.
    var count: Int { guides.count * (isMirrored ? 2 : 1) * ((kind == .locks ? locks * split : 3) + strays) }

    /// The numbers that matter for its kind.
    var settings: [HairLayerSetting] { HairLayerSetting.all.filter { $0.kinds.contains(kind) } }
}

public extension HairStyle {
    static let mostLayers = 32, mostDrawnLocks = 800

    /// What has to change before all layers can be drawn, in words.
    static func problem(of layers: [HairLayer]) -> String? {
        guard !layers.isEmpty else { return "Drawn hair needs at least one layer. Choose another style, or remove the hair." }
        guard layers.count <= mostLayers else { return "Hair has up to \(mostLayers) layers." }
        for layer in layers { if let problem = layer.problem { return problem } }
        var names = Set<String>()
        for layer in layers where !names.insert(layer.name.lowercased()).inserted { return "Two layers are called \(layer.name). Give one of them another name." }
        guard Set(layers.map(\.id)).count == layers.count else { return "Two layers have the same ID." }
        guard layers.reduce(0, { $0 + $1.count }) <= mostDrawnLocks else { return "These layers have more than \(mostDrawnLocks) locks in all. Use fewer locks for each guide, or fewer guides." }
        return nil
    }

    /// A name that no layer has yet.
    static func freeName(_ wanted: String, in layers: [HairLayer]) -> String {
        let names = Set(layers.map { $0.name.lowercased() })
        guard names.contains(wanted.lowercased()) else { return wanted }
        return (2...).lazy.map { "\(wanted) \($0)" }.first { !names.contains($0.lowercased()) } ?? wanted
    }
}

public extension LayeredCut {
    var title: String {
        switch self {
        case .twinBraids: "Twin Braids"
        case .ribbonBraids: "Ribbon Braids"
        case .flowing: "Flowing"
        case .layered: "Layered"
        case .highPonytail: "High Ponytail"
        }
    }

    /// What scripts and agents call it, such as twin_braids.
    var toolName: String { title.lowercased().replacingOccurrences(of: " ", with: "_") }

    init?(toolName: String) {
        guard let found = Self.allCases.first(where: { $0.toolName == toolName.lowercased() || $0.rawValue == toolName }) else { return nil }
        self = found
    }
}
