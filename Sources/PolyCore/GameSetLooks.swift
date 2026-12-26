import Foundation
import simd

/// Where a game takes place, as far as its description says. It decides the colors to begin with and which pieces belong there.
public enum GameSetTheme: String, Codable, Sendable, CaseIterable {
    case forest, desert, pirate, snow, spooky, castle, farm, magic, space, sea

    /// Words that point to this place.
    public var words: [String] {
        switch self {
        case .forest: ["forest", "wood", "woods", "woodland", "cozy", "nature", "camp", "camping", "elf", "elves", "fairy", "hiking", "jungle", "adventure", "ranger", "druid", "village"]
        case .desert: ["desert", "dune", "dunes", "sand", "sandy", "western", "cowboy", "canyon", "egypt", "pyramid", "oasis", "nomad", "wasteland", "cactus"]
        case .pirate: ["pirate", "pirates", "island", "islands", "beach", "ocean", "sea", "ship", "treasure", "tropical", "sailor", "sailing", "harbor", "harbour", "lagoon", "castaway"]
        case .snow: ["snow", "snowy", "winter", "ice", "icy", "frozen", "arctic", "viking", "vikings", "christmas", "ski", "glacier", "polar", "mountain", "mountains"]
        case .spooky: ["spooky", "haunted", "ghost", "ghosts", "graveyard", "halloween", "vampire", "vampires", "witch", "witches", "horror", "swamp", "zombie", "zombies", "dark", "undead", "monster", "monsters"]
        case .castle: ["castle", "medieval", "knight", "knights", "kingdom", "dungeon", "dungeons", "king", "queen", "siege", "dragon", "dragons", "fortress", "blacksmith"]
        case .farm: ["farm", "farming", "farmer", "harvest", "autumn", "fall", "orchard", "barn", "garden", "ranch", "crops", "countryside", "vineyard"]
        case .magic: ["magic", "magical", "wizard", "wizards", "crystal", "crystals", "enchanted", "dream", "potion", "potions", "cave", "caves", "mine", "mining", "mushroom", "mushrooms", "gem", "gems"]
        case .space: ["space", "planet", "planets", "alien", "aliens", "moon", "mars", "station", "galaxy", "rocket", "astronaut", "astronauts", "colony", "asteroid", "orbit", "robot", "robots", "scifi", "sci-fi", "starship"]
        case .sea: ["underwater", "coral", "reef", "atlantis", "submarine", "diver", "diving", "mermaid", "mermaids", "fish", "seabed", "undersea", "aquatic", "deep"]
        }
    }

    /// The five that say most about this place, the largest first.
    public var title: String {
        switch self {
        case .pirate: "Pirate Island"
        case .snow: "Winter"
        case .spooky: "Haunted Place"
        case .magic: "Magic Land"
        case .space: "Space Station"
        case .sea: "Underwater"
        default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }

    public var pieces: [GameSetPiece] {
        switch self {
        case .forest: [.hut, .tree, .chest, .lantern, .rock]
        case .desert: [.hut, .cactus, .barrel, .signpost, .rock]
        case .pirate: [.palm, .chest, .barrel, .signpost, .rock]
        case .snow: [.hut, .pine, .lantern, .fence, .rock]
        case .spooky: [.hut, .bareTree, .lantern, .fence, .mushroom]
        case .castle: [.hut, .pine, .chest, .barrel, .lantern]
        case .farm: [.hut, .tree, .fence, .crate, .barrel]
        case .magic: [.tree, .crystal, .mushroom, .chest, .lantern]
        case .space: [.dome, .antenna, .crate, .crystal, .rock]
        case .sea: [.dome, .column, .chest, .coral, .rock]
        }
    }

    /// Colors to begin with, before a look changes them. The order is that of `GameSetPart`.
    private var base: [String] {
        switch self { //        leaves     light      bark       wood       dark wood  stone      light st.  metal      accent     light      glow       ground     snow
        case .forest: ["#4f8a3c", "#8bbf4b", "#6e4a30", "#a8713f", "#5f3d28", "#7f858a", "#aab0ac", "#4a4e57", "#c4553a", "#efdfbe", "#ffc05a", "#7fae4c", "#f4f8fb"]
        case .desert: ["#5f8f55", "#93b56a", "#8a5c3a", "#c08850", "#7a4a2c", "#b57a52", "#dba873", "#4f4a4c", "#2f8f8a", "#f1dcb2", "#ffb64a", "#e2b878", "#f4f8fb"]
        case .pirate: ["#3f9150", "#8cc95a", "#94704c", "#a86f42", "#5c3a2a", "#8b8c88", "#bdb8a6", "#58534d", "#c93f3a", "#f2e2bd", "#ffc95a", "#ecd29a", "#f4f8fb"]
        case .snow: ["#2f6a5c", "#e6f0f2", "#5f4636", "#8f6544", "#4c3529", "#7488a0", "#eef4f7", "#48505e", "#b8443f", "#eadfcb", "#ffb655", "#eaf1f5", "#f4f8fb"]
        case .spooky: ["#55613f", "#8b8a45", "#4a3c44", "#75565a", "#3e3039", "#646078", "#918da3", "#34333f", "#7a4a96", "#cbbfae", "#a6f05a", "#68704f", "#f4f8fb"]
        case .castle: ["#3f6e4a", "#76a05a", "#5f4534", "#946443", "#523628", "#7d8290", "#adb1b8", "#4b505c", "#2f5da8", "#dfd3b8", "#ffb852", "#86a05a", "#f4f8fb"]
        case .farm: ["#d0762f", "#efab3f", "#6b4a35", "#b57d45", "#684229", "#8a857b", "#b9b1a0", "#54504e", "#b03a30", "#f4e6c6", "#ffc860", "#b7a551", "#f4f8fb"]
        case .magic: ["#3f8f8c", "#6fd0b0", "#5b4670", "#8a628a", "#4a3a62", "#5f6390", "#8f95c4", "#474a72", "#d8569c", "#f3dff2", "#7af2ee", "#5f7f9c", "#f4f8fb"]
        case .space: ["#5a8f8a", "#7fd0b8", "#6b5f6e", "#8d97a6", "#4a5468", "#8c6f6a", "#c4a08c", "#5b6475", "#e0702f", "#e8ecf0", "#6ae4ff", "#b0705a", "#f4f8fb"]
        case .sea: ["#e0a02f", "#f2cf5a", "#5d5a48", "#8a7350", "#4c4a42", "#5f8c96", "#a3c4bf", "#4a6570", "#e8596a", "#dcebe4", "#ffe07a", "#d8cba0", "#f4f8fb"]
        }
    }

    func color(_ part: GameSetPart) -> String { base[GameSetPart.allCases.firstIndex(of: part)!] }
}

/// One of the three ways a set can look. It decides colors, shapes and proportions together.
public enum GameSetLook: String, Codable, Sendable, CaseIterable {
    case storybook, clean, tale

    public var title: String {
        switch self {
        case .storybook: "Storybook"
        case .clean: "Clean Cut"
        case .tale: "Old Tale"
        }
    }
    public var summary: String {
        switch self {
        case .storybook: "Chunky, low and round, in warm, full colors."
        case .clean: "Few, crisp faces and even shapes, in light, clear colors."
        case .tale: "Tall, thin and crooked with pointed tops, in deep colors with glowing lights."
        }
    }
    public var shape: GameSetShape {
        switch self {
        case .storybook: GameSetShape(chunk: 1.75, tall: 0.76, soft: 1.9, crooked: 0.3, sides: 12, pointed: 0)
        case .clean: GameSetShape(chunk: 1, tall: 1, soft: 0, crooked: 0, sides: 6, pointed: 0.35)
        case .tale: GameSetShape(chunk: 0.66, tall: 1.34, soft: 0.3, crooked: 1.5, sides: 7, pointed: 1)
        }
    }
    /// The ready light of the view that suits it, for the preview pictures.
    public var light: String {
        switch self {
        case .storybook: "goldenHour"
        case .clean: "gallery"
        case .tale: "goldenHourNight"
        }
    }

    /// The color of a part in this look, as "#rrggbb".
    public func color(_ part: GameSetPart, in theme: GameSetTheme) -> String {
        let value = UInt32(theme.color(part).dropFirst(), radix: 16) ?? 0x808080
        var c = SIMD3(Double(value >> 16 & 255), Double(value >> 8 & 255), Double(value & 255)) / 255
        let glows = part == .glow
        switch self {
        case .storybook:
            c = Self.vivid(c, 1.18) * SIMD3(1.05, 1.0, 0.90)
        case .clean:
            c = Self.vivid(c, 1.15)
            c += (SIMD3(1, 1, 1) - c) * (glows ? 0.1 : 0.08)
        case .tale:
            if !glows { c = Self.vivid(c, 0.95) * SIMD3(0.90, 0.92, 1.02) }
        }
        let b = simd_clamp(c, SIMD3(repeating: 0), SIMD3(repeating: 1)) * 255
        return String(format: "#%02x%02x%02x", Int(b.x.rounded()), Int(b.y.rounded()), Int(b.z.rounded()))
    }
    private static func vivid(_ c: SIMD3<Double>, _ k: Double) -> SIMD3<Double> { let g = simd_dot(c, SIMD3(0.3, 0.59, 0.11)); return SIMD3(repeating: g) + (c - SIMD3(repeating: g)) * k }

    public func roughness(_ part: GameSetPart) -> Double { part == .metal ? 0.45 : part == .accent && self == .clean ? 0.55 : 0.85 }
    public func metallic(_ part: GameSetPart) -> Double { part == .metal ? 0.6 : 0 }
}
