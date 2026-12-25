import Foundation
import simd

/// One number of a layer that people, scripts and agents can change, with the words for it.
public struct HairLayerSetting: Sendable, Identifiable {
    public let key: String, title: String, words: String
    public let range: ClosedRange<Double>
    public let path: WritableKeyPath<HairLayer, Double> & Sendable
    public let kinds: [HairLayer.Kind]
    public var id: String { key }

    private init(_ key: String, _ title: String, _ range: ClosedRange<Double>, _ path: WritableKeyPath<HairLayer, Double> & Sendable, _ kinds: [HairLayer.Kind] = HairLayer.Kind.allCases, _ words: String) {
        (self.key, self.title, self.range, self.path, self.kinds, self.words) = (key, title, range, path, kinds, words)
    }

    /// Every one of them. A new number of a layer needs a row here, and shows up in the app, the tools and the limits.
    public static let all: [HairLayerSetting] = [
        .init("width", "Width", 0.004...0.3, \.width, "Half the width of a lock or of a whole braid. 1 is the height of the head."),
        .init("thickness", "Thickness", 0.004...0.2, \.thickness, "How thick a lock or a braid is. 1 is the height of the head."),
        .init("taper", "Taper", 0...1, \.taper, "0 stays wide and closes in a short point, 1 narrows all the way."),
        .init("curl", "Curl", 0...1, \.curl, [.locks], "0 is straight, 1 winds in ringlets."),
        .init("spread", "Spread", 0...0.4, \.spread, [.locks], "How far the locks of a guide lie apart at the root."),
        .init("bunch", "Bunch", 0...1, \.bunch, [.locks], "How far the locks of a guide come together at the tip."),
        .init("mess", "Mess", 0...1, \.mess, [.locks], "How far the locks differ in length and place."),
        .init("shine", "Shine", 0...1, \.shine, "How tall the band of light across the locks is. 0 leaves it out."),
        .init("plaits", "Plaits", 1...30, \.plaits, [.braid], "How often the strands of a braid cross."),
        .init("tuft", "Loose End", 0...2, \.tuft, [.braid], "How long the loose end of a braid is. 1 is the height of the head.")
    ]
}

public extension HairLayer {
    static let mostLocks = 24, mostGuides = 64, mostPoints = 32, longestName = 64

    /// What has to change before the layer can be drawn, in words.
    var problem: String? {
        let own = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !own.isEmpty, name.count <= Self.longestName else { return "A layer of hair needs a name of up to \(Self.longestName) letters." }
        for setting in HairLayerSetting.all where !setting.range.contains(self[keyPath: setting.path]) {
            return "\(name): \(setting.key) goes from \(setting.range.lowerBound.formatted(.number.locale(Locale(identifier: "en_US")))) to \(setting.range.upperBound.formatted(.number.locale(Locale(identifier: "en_US"))))."
        }
        guard (1...Self.mostLocks).contains(locks) else { return "\(name): locks goes from 1 to \(Self.mostLocks)." }
        guard (1...Self.mostGuides).contains(guides.count) else { return "\(name): a layer has 1 to \(Self.mostGuides) guides." }
        for guide in guides {
            guard (2...Self.mostPoints).contains(guide.count) else { return "\(name): a guide has 2 to \(Self.mostPoints) points." }
            guard guide.allSatisfy({ $0.isFinite && simd_reduce_max(simd_abs($0)) <= 8 }) else { return "\(name): the points of a guide lie at most 8 head heights away." }
            let length = zip(guide, guide.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
            guard (0.02...12).contains(length) else { return "\(name): a guide is 0.02 to 12 head heights long." }
        }
        return nil
    }

    /// How many locks or braids it lays.
    var count: Int { guides.count * (isMirrored ? 2 : 1) * (kind == .locks ? locks : 1) }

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
