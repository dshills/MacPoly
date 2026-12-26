import Foundation

/// Draws a material as in a hand-drawn film: a few clean tones in place of soft light, and ink lines.
/// The working view and final pictures read the same record, so both show the same picture.
public struct AnimeLook: Sendable, Hashable, Codable {
    public enum Shine: String, CaseIterable, Sendable, Codable, Hashable {
        case none
        /// A crisp spot, for leather, eyes and lacquer.
        case spot
        /// A ring around the head, for hair.
        case band
        /// Dark, middle and bright steps, for brass and steel.
        case metal

        var code: UInt32 { UInt32(Self.allCases.firstIndex(of: self)!) }
    }

    /// 1 shows the plain color, 2 adds a shadow tone, 3 adds a deeper accent.
    public var tones = 3
    /// The base color is multiplied by this in the shadow.
    public var shadow = SIMD3(0.68, 0.53, 0.50)
    /// The same for the deepest places.
    public var accent = SIMD3(0.38, 0.26, 0.30)
    /// How far shadows deepen the hue of the color they fall on, before the two tints above.
    public var ownHue = 0.0
    public var shadowEdge = 0.08
    public var accentEdge = -0.52
    public var softness = 0.0
    public var receivedShadow = 1.0
    public var shine = Shine.none
    public var shineStrength = 0.6
    public var shineSize = 0.4
    public var rim = 0.4
    public var rimWidth = 0.4
    public var calm = 0.0
    public var paper = 0.35
    public var line = 1.0
    public var innerLine = 0.6
    public var innerTint = 0.6
    public var folds = 0.5
    public var fade = 0.0
    public var gradient = 0.6
    public var foldShade = 0.0
    public var foldSize = 0.03
    public var speckle = 0.0
    public var speckleSize = 0.006
    public var lampLight = 1.0
    public var bounce = 0.4
    public var contact = 0.6
    public var contactSize = 0.05
    public var glow = 0.0
    public var frame = 0.0
    public var wear = 0.0
    public var wearSize = 0.014
    public var ink = SIMD3(0.014, 0.006, 0.008)
    /// Draw a line where this material meets another one on the same object. Both materials have to agree.
    public var borders = true
    /// Flat faces of a low-poly shape take shadow as one round shape.
    public var roundFaces = false
    /// A light behind the figure gives the rim its color, side and strength.
    public var backLight = false
    /// Optional storage keeps previously encoded commands readable and defaults to clean cel tones.
    private var illustration: Bool?
    public var illustrated: Bool {
        get { illustration == true }
        set { illustration = newValue ? true : nil }
    }
    /// Lines along edges that are marked as seams, or as sharp.
    public var seamLines = false
    public var sharpLines = false

    public init() {}

    public enum Preset: String, CaseIterable, Sendable {
        case cloth, skin, face, eyes, hair, leather, wood, metal, scenery, stone, flat

        public var title: String {
            switch self {
            case .cloth: "Cloth"
            case .skin: "Skin"
            case .face: "Face"
            case .eyes: "Eyes"
            case .hair: "Hair"
            case .leather: "Leather"
            case .wood: "Wood"
            case .metal: "Metal"
            case .scenery: "Scenery"
            case .stone: "Stone"
            case .flat: "Plain Color"
            }
        }
    }

    public init(_ preset: Preset) {
        self.init()
        // Soft and grown things. Stone, wood and metal keep their facets.
        roundFaces = [.cloth, .skin, .face, .hair, .leather].contains(preset)
        backLight = true
        switch preset {
        case .cloth: (foldShade, softness, gradient, rimWidth) = (0.8, 0.06, 0.85, 0.25)   // A wide rim fills the sides of every fold
        case .skin, .face:
            tones = 2
            shadow = SIMD3(0.90, 0.68, 0.60)
            accent = SIMD3(0.76, 0.50, 0.44)
            (shadowEdge, softness, rim, paper) = (-0.18, 0.30, 0.2, 0.2)
            (gradient, bounce, contact) = (0.9, 0.7, 0.5)
            ink = SIMD3(0.10, 0.028, 0.020)
            if preset == .face { (shadowEdge, rim, calm, folds, frame) = (-0.2, 0, 0.92, 0.15, 0.6) }
        case .eyes:
            // Clear and bright: a soft shade from the lid, one crisp spot and no lines inside.
            tones = 2
            shadow = SIMD3(0.74, 0.68, 0.78)
            (shadowEdge, softness, receivedShadow, rim, paper) = (-0.3, 0.3, 0.6, 0, 0)
            (shine, shineStrength, shineSize) = (.spot, 0.9, 0.25)
            (line, innerLine, folds, gradient, bounce, contact) = (0.6, 0.4, 0, 0.5, 0.2, 0.4)
            ink = SIMD3(0.05, 0.016, 0.014)
        case .hair:
            // One calm mass. Darker tones or a contact above 1 draw every strand by itself, which looks stripy in a fringe.
            // The tints are cool and light, and every hair color adds its own hue.
            shadow = SIMD3(0.80, 0.78, 0.86)
            accent = SIMD3(0.74, 0.70, 0.80)
            ownHue = 1
            (shine, shineStrength, shineSize, paper) = (.band, 0.3, 0.35, 0.1)
            (softness, gradient, receivedShadow) = (0.12, 0.9, 0.5)
            (contact, contactSize) = (0.6, 0.025)
            ink = SIMD3(0.055, 0.018, 0.009)
        case .leather:
            shadow = SIMD3(0.42, 0.30, 0.32)
            accent = SIMD3(0.22, 0.15, 0.19)
            // Leather is full of small dents. Soft edges keep them from breaking into blotches.
            (shine, shineStrength, shineSize, softness, gradient, rim) = (.spot, 0.5, 0.2, 0.55, 1, 0.25)
            (wear, foldShade, foldSize, rimWidth) = (0.7, 0.4, 0.02, 0.25)
        case .wood:
            shadow = SIMD3(0.50, 0.36, 0.34)
            accent = SIMD3(0.27, 0.17, 0.18)
            (softness, gradient, rim, paper) = (0.3, 1, 0.2, 0.5)
            (wear, foldShade, foldSize) = (0.8, 0.5, 0.02)
        case .metal:
            shadow = SIMD3(0.50, 0.32, 0.28)
            accent = SIMD3(0.20, 0.12, 0.10)
            (shine, shineStrength, paper) = (.metal, 1, 0.1)
        case .scenery: (rim, paper, line, innerLine, fade) = (0.15, 0.4, 0.8, 0.4, 6)
        case .stone:
            (rim, paper, line, innerLine, fade, speckle, speckleSize) = (0.15, 0.4, 0.8, 0.4, 6, 0.6, 0.012)
            contactSize = 0.12
            shadow = SIMD3(0.60, 0.50, 0.58)
            accent = SIMD3(0.34, 0.26, 0.36)
        case .flat: (tones, rim, paper, line, innerLine, folds, gradient, contact) = (1, 0, 0, 0, 0, 0, 0, 0)
        }
    }

    /// One number of the look, with the words that the app and its tools use for it.
    public struct Setting {
        public let key: String
        public let path: WritableKeyPath<AnimeLook, Double>
        public let range: ClosedRange<Double>
        public let title: String
        public let help: String
        /// Meters instead of a share.
        public var meters = false

        /// A distance across the scene instead of a small size.
        private var far: Bool { range.lowerBound == 0 }

        /// The value as the app writes it.
        public func shown(_ value: Double) -> String {
            func number(_ value: Double, _ digits: Int) -> String {
                value.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never).locale(Locale(identifier: "en_US")))
            }
            if !meters { return number(value * 100, 0) + "%" }
            if far { return value > 0 ? number(value, 1) + " m" : "Never" }
            return value < 1 ? number(value * 100, 2) + " cm" : number(value, 2) + " m"
        }

        /// Reads what someone typed. Without a unit, sizes are centimeters, distances meters and everything else percent.
        /// Nil when it is no number. Values out of range go to the nearest one that fits.
        public func typed(_ text: String) -> Double? {
            var text = text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ",", with: ".")
            if meters, far, text == "never" { return 0 }
            var scale = !meters ? 0.01 : far ? 1 : 0.01
            for (unit, size) in meters ? [("mm", 0.001), ("cm", 0.01), ("m", 1)] : [("%", 0.01)] where text.hasSuffix(unit) {
                text = text.dropLast(unit.count).trimmingCharacters(in: .whitespaces)
                scale = size
                break
            }
            guard let number = Double(text), number.isFinite else { return nil }
            return min(max(number * scale, range.lowerBound), range.upperBound)
        }

        /// Where a value lies on a slider from 0 to 1. Small sizes get as much room as large ones.
        public func position(_ value: Double) -> Double {
            if !meters { return (value - range.lowerBound) / (range.upperBound - range.lowerBound) }
            return min(max(far ? (value / reach).squareRoot() : log(max(value, least) / least) / log(reach / least), 0), 1)
        }

        public func value(at position: Double) -> Double {
            if !meters { return range.lowerBound + position * (range.upperBound - range.lowerBound) }
            return far ? position * position * reach : least * pow(reach / least, position)
        }

        private var least: Double { max(0.0005, range.lowerBound) }

        /// The largest value on the slider. Larger ones can be typed.
        private var reach: Double { far ? 100 : key.hasPrefix("speckle") || key.hasPrefix("wear") ? 0.05 : 0.2 }
    }

    /// Settings that came later, with the value a project without them has.
    public static let later = ["innerTint": 0.0, "speckle": 0.0, "speckleSize": 0.006, "lampLight": 1.0, "bounce": 0.0, "contact": 0.0, "contactSize": 0.05, "glow": 0.0, "frame": 0.0, "wear": 0.0, "wearSize": 0.014, "ownHue": 0.0]

    public static var settings: [Setting] { [
        .init(key: "shadowEdge", path: \.shadowEdge, range: -1...1, title: "Shadow start",
              help: "Where light turns into shadow. Higher values give more shadow."),
        .init(key: "accentEdge", path: \.accentEdge, range: -1...1, title: "Accent start",
              help: "Where the shadow turns into the deeper accent. Used with three tones."),
        .init(key: "softness", path: \.softness, range: 0...1, title: "Soft edge", help: "0 is a crisp edge between tones, 1 a wide blend."),
        .init(key: "ownHue", path: \.ownHue, range: 0...1, title: "Own hue",
              help: "How far shadows deepen the color they fall on: blue hair gets a deeper blue, red hair a deeper red. The shadow and accent colors tint them on top. 0 uses only those two, and tools start there when they set one of them."),
        .init(key: "receivedShadow", path: \.receivedShadow, range: 0...1, title: "Cast shadows",
              help: "How strongly the shadows of other shapes fall on this one."),
        .init(key: "shineStrength", path: \.shineStrength, range: 0...1, title: "Shine strength", help: "How bright the stepped shine is."),
        .init(key: "shineSize", path: \.shineSize, range: 0...1, title: "Shine size", help: "How large the spot or how wide the band is."),
        .init(key: "rim", path: \.rim, range: 0...1, title: "Rim light", help: "A bright edge on the side away from the main light."),
        .init(key: "rimWidth", path: \.rimWidth, range: 0...1, title: "Rim width", help: "How far the rim light reaches in."),
        .init(key: "calm", path: \.calm, range: 0...1, title: "Calm face",
              help: "Shades the part as one smooth egg, so that a nose or cheek throws no hard shadow. For faces."),
        .init(key: "paper", path: \.paper, range: 0...1, title: "Paper grain", help: "A quiet, uneven pigment as on paper."),
        .init(key: "line", path: \.line, range: 0...4, title: "Line weight", help: "Thickness of the outer ink line. 0 draws no lines."),
        .init(key: "innerLine", path: \.innerLine, range: 0...1, title: "Inner lines", help: "Thickness of lines inside the shape, compared with the outer one."),
        .init(key: "innerTint", path: \.innerTint, range: 0...1, title: "Line color",
              help: "0 draws lines in ink, 1 in a darker shade of the surface they lie on. The outer line takes only a hint of it."),
        .init(key: "folds", path: \.folds, range: 0...1, title: "Fold lines", help: "How easily folds and creases get a line. 0 draws none."),
        .init(key: "frame", path: \.frame, range: 0...1, title: "Framing lines",
              help: "How firmly lines hold where something lies on this surface or hangs over it, such as hair, brows and mouth on a face. Keeps a face readable when the figure is small."),
        .init(key: "fade", path: \.fade, range: 0...1000, title: "Thinner after",
              help: "Lines get thinner beyond this distance from the camera in meters. 0 keeps them the same.", meters: true),
        .init(key: "gradient", path: \.gradient, range: 0...1, title: "Gradient",
              help: "A quiet change of brightness inside each tone. 0 keeps every tone flat."),
        .init(key: "foldShade", path: \.foldShade, range: 0...1, title: "Fold shadows", help: "Narrow, pointed shadows where cloth folds inward."),
        .init(key: "foldSize", path: \.foldSize, range: 0.001...10, title: "Fold size",
              help: "How wide a fold is, in meters. Wider values find broad folds, small ones find fine pleats.", meters: true),
        .init(key: "speckle", path: \.speckle, range: 0...1, title: "Flecks", help: "Darker and lighter flecks as in stone, bark and rough plaster."),
        .init(key: "speckleSize", path: \.speckleSize, range: 0.0001...10, title: "Fleck size", help: "How large one fleck is, in meters.", meters: true),
        .init(key: "wear", path: \.wear, range: 0...1, title: "Worn edges",
              help: "Lighter, worn places along edges and ridges, found from the shape and broken up like brushwork. For leather, wood and painted things. 0 shows none."),
        .init(key: "wearSize", path: \.wearSize, range: 0.0001...10, title: "Wear width", help: "How wide the worn edge is, in meters.", meters: true),
        .init(key: "lampLight", path: \.lampLight, range: 0...4, title: "Lamp light", help: "How strongly lamps color the surface. 1 is quiet, 3 a warm glow."),
        .init(key: "bounce", path: \.bounce, range: 0...1, title: "Bounce light", help: "Warm light from the ground on the shadow side."),
        .init(key: "contact", path: \.contact, range: 0...2, title: "Soft shade",
              help: "Soft dark where parts meet or one lies over another, such as under a chin or a tier of cloth. Above 1 it gathers in narrow grooves and goes on to the accent color there, as between strands of hair."),
        .init(key: "contactSize", path: \.contactSize, range: 0.001...10, title: "Shade reach", help: "How far the soft shade reaches, in meters.", meters: true),
        .init(key: "glow", path: \.glow, range: 0...4, title: "Glow",
              help: "Makes the drawn color brighter than its paint, for lamp panes, embers and magic. With bloom switched on, a halo spreads around it."),
    ] }

    /// Settings that belong together, as the app shows them.
    public struct Group: Sendable {
        public let title: String
        public let help: String
        public let keys: [String]
    }

    public static let groups: [Group] = [
        .init(title: "Shadow", help: "Colors of the shadow and where it starts",
              keys: ["illustrated", "shadowColor", "accentColor", "ownHue", "shadowEdge", "accentEdge", "softness", "gradient", "receivedShadow", "calm", "roundFaces"]),
        .init(title: "Folds and Gaps", help: "Shade inside folds and where parts meet", keys: ["foldShade", "foldSize", "contact", "contactSize"]),
        .init(title: "Shine and Light", help: "Shine, rim light, lamps and glow",
              keys: ["shineStrength", "shineSize", "rim", "rimWidth", "backLight", "bounce", "lampLight", "glow"]),
        .init(title: "Ink Lines", help: "Outlines and lines inside the shape",
              keys: ["inkColor", "line", "innerLine", "innerTint", "folds", "frame", "fade", "borders", "seamLines", "sharpLines"]),
        .init(title: "Paint and Wear", help: "Paper grain, flecks and worn edges", keys: ["paper", "speckle", "speckleSize", "wear", "wearSize"]),
    ]

    /// Whether a setting changes anything now. The size of something that is switched off does not.
    public func uses(_ key: String) -> Bool {
        switch key {
        case "shineStrength", "shineSize": shine != .none
        case "accentEdge": tones == 3
        case "foldSize": foldShade > 0
        case "contactSize": contact > 0
        case "rimWidth", "backLight": rim > 0
        case "speckleSize": speckle > 0
        case "wearSize": wear > 0
        case "innerLine", "innerTint", "folds", "frame", "fade": line > 0
        default: true
        }
    }

    public struct Tint {
        public let key: String
        public let path: WritableKeyPath<AnimeLook, SIMD3<Double>>
        public let title: String
        public let help: String
    }

    public static var tints: [Tint] { [
        .init(key: "shadowColor", path: \.shadow, title: "Shadow color", help: "The color is multiplied by this in the shadow."),
        .init(key: "accentColor", path: \.accent, title: "Accent color", help: "The color is multiplied by this in the deepest places."),
        .init(key: "inkColor", path: \.ink, title: "Ink", help: "The color of the lines."),
    ] }

    public struct Switch {
        public let key: String
        public let path: WritableKeyPath<AnimeLook, Bool>
        public let title: String
        public let help: String
    }

    public static var switches: [Switch] { [
        .init(key: "illustrated", path: \.illustrated, title: "Illustrated shading",
              help: "Blend tones like painted washes, with richer shadows, broken highlights and warm lines that taper toward the light."),
        .init(key: "borders", path: \.borders, title: "Lines between materials",
              help: "Draw a line where this material meets another one on the same object. Both materials have to allow it."),
        .init(key: "backLight", path: \.backLight, title: "Rim from back light",
              help: "A sun or lamp behind the figure gives the rim its own color, side and strength. Off, the rim takes the color of the main light."),
        .init(key: "roundFaces", path: \.roundFaces, title: "Round flat faces",
              help: "Large flat faces of a low-poly shape take shadow as one round shape instead of tile by tile. Steep and sharp edges stay hard, and the model itself stays as it is."),
        .init(key: "seamLines", path: \.seamLines, title: "Lines along seams", help: "Draw an inner line along every edge that is marked as a seam."),
        .init(key: "sharpLines", path: \.sharpLines, title: "Lines along sharp edges", help: "Draw an inner line along every edge that is marked as sharp."),
    ] }

    public func validate() throws {
        guard (1...3).contains(tones) else { throw PolyCoreError.invalidOperation("An anime look has 1 to 3 tones.") }
        for setting in Self.settings where !setting.range.contains(self[keyPath: setting.path]) {
            throw PolyCoreError.invalidOperation("\(setting.key) must be from \(setting.range.lowerBound) to \(setting.range.upperBound).")
        }
        for tint in Self.tints {
            let color = self[keyPath: tint.path]
            guard (0..<3).allSatisfy({ (0.0...1.0).contains(color[$0]) }) else {
                throw PolyCoreError.invalidOperation("\(tint.key) needs three values from 0 to 1.")
            }
        }
    }

    /// The record for the shaders. `center` and `half` describe the part that has this material, in the object's own space.
    public func record(center: SIMD3<Double>, half: SIMD3<Double>, material: UInt32 = 0) -> [SIMD2<UInt32>] {
        let flags = UInt32(tones) | shine.code << 4 | (borders ? 1 << 8 : 0) | UInt32((min(max(frame, 0), 1) * 127).rounded()) << 9 | UInt32((min(max(innerTint, 0), 1) * 255).rounded()) << 16
            | UInt32((min(max(glow, 0), 4) / 4 * 255).rounded()) << 24
        let values = [shadow.x, shadow.y, shadow.z, accent.x, accent.y, accent.z, shadowEdge, accentEdge, softness, receivedShadow,
                      shineStrength, shineSize, rim, rimWidth, calm, paper, line, innerLine, folds, ink.x, ink.y, ink.z,
                      center.x, center.y, center.z, half.x, half.y, half.z, fade, gradient, foldShade, foldSize, speckle, speckleSize, lampLight, bounce, contact, contactSize, wear, wearSize, ownHue, backLight ? 1 : 0]
        // Shine takes bits 4 and 5. Keep the record stride and previous materials unchanged.
        let words = [flags | (illustrated ? 0x80 : 0), material] + values.map { Float($0).bitPattern }
        return stride(from: 0, to: words.count, by: 2).map { SIMD2(words[$0], words[$0 + 1]) }
    }
}
