import Foundation

/// Finishes for MacPoly's ready-made models, so that they look good the moment they are added.
/// A model's faces already know which of its parts they belong to. This says what each part is made of.
public enum ModelLooks {
    public static func materials(for model: String) -> [MaterialResource] {
        (table[model] ?? [("Glaze", glazed(0xC8603C))]).map { name, make in make(name) }
    }

    /// Whether the model has finishes of its own.
    public static func covers(_ model: String) -> Bool { table[model] != nil }

    typealias Look = @Sendable (String) -> MaterialResource

    private static func rgb(_ hex: UInt32) -> SIMD3<Double> {
        func linear(_ shift: UInt32) -> Double {
            let v = Double((hex >> shift) & 255) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return SIMD3(linear(16), linear(8), linear(0))
    }

    private static func plain(_ hex: UInt32, metal: Double = 0, rough: Double, _ more: @escaping @Sendable (inout MaterialResource) -> Void = { _ in }) -> Look {
        { name in
            var result = MaterialResource(name: name, baseColorFactor: SIMD4(rgb(hex), 1), metallicFactor: metal, roughnessFactor: rough)
            more(&result)
            return result
        }
    }

    private static func wood(_ hex: UInt32) -> Look { plain(hex, rough: 0.46) { $0.clearcoatFactor = 0.25; $0.clearcoatRoughness = 0.3 } }
    private static func timber(_ hex: UInt32) -> Look { plain(hex, rough: 0.78) }
    private static func stone(_ hex: UInt32) -> Look { plain(hex, rough: 0.82) }
    private static func marble(_ hex: UInt32) -> Look { plain(hex, rough: 0.24) { $0.subsurfaceFactor = 0.15; $0.subsurfaceColor = SIMD3(1, 0.9, 0.8) } }
    private static func metal(_ hex: UInt32, _ rough: Double = 0.28) -> Look { plain(hex, metal: 1, rough: rough) }
    private static func paint(_ hex: UInt32) -> Look { plain(hex, rough: 0.38) { $0.clearcoatFactor = 1; $0.clearcoatRoughness = 0.06 } }
    private static func glazed(_ hex: UInt32) -> Look { plain(hex, rough: 0.3) { $0.clearcoatFactor = 0.6; $0.clearcoatRoughness = 0.12 } }
    private static func fabric(_ hex: UInt32) -> Look {
        plain(hex, rough: 0.9) { $0.sheenColor = SIMD3(repeating: 0.12) + rgb(hex) * 0.4; $0.sheenRoughness = 0.5; $0.doubleSided = true }
    }
    private static func rubber(_ hex: UInt32 = 0x1B1C1E) -> Look { plain(hex, rough: 0.72) }
    private static func glass(_ hex: UInt32) -> Look { plain(hex, rough: 0.05) { $0.transmissionFactor = 0.85; $0.ior = 1.5 } }
    private static func gem(_ hex: UInt32) -> Look { plain(hex, rough: 0.02) { $0.transmissionFactor = 0.95; $0.ior = 2.2; $0.dispersion = 0.5 } }
    private static func water(_ hex: UInt32 = 0x4FA9B8) -> Look { plain(hex, rough: 0.04) { $0.transmissionFactor = 0.7; $0.ior = 1.33 } }
    private static func leaf(_ hex: UInt32) -> Look { plain(hex, rough: 0.6) { $0.subsurfaceFactor = 0.25; $0.subsurfaceColor = rgb(hex); $0.doubleSided = true } }
    private static func glow(_ hex: UInt32, _ strength: Double = 2.5) -> Look { plain(hex, rough: 0.4) { $0.emissiveFactor = rgb(hex) * strength } }

    private static let gold: UInt32 = 0xF0C265, brass: UInt32 = 0xD9AE5F, bronze: UInt32 = 0xA9754A, chrome: UInt32 = 0xE4E7EA, iron: UInt32 = 0x4A4D52

    private static let table: [String: [(String, Look)]] = [
        // Simple shapes
        "BeveledCrate": [("Pine", timber(0xC08A52))], "SculptStone": [("Clay", plain(0xB9694A, rough: 0.68))], "RoundedBox": [("Lacquer", paint(0x2E7D86))],
        "MechanicalGear": [("Steel", metal(0xB9BEC4, 0.32))], "Gear": [("Steel", metal(0xB9BEC4, 0.32))], "StudioRobot": [("White Shell", paint(0xE9EBEC)), ("Graphite", metal(0x4B5058, 0.4)), ("Accent", paint(0xE0561B))],
        "AlpineTerrain": [("Meadow", leaf(0x5B8A45)), ("Granite", stone(0x9A9894)), ("Snow", plain(0xF4F6FA, rough: 0.45))], "HelixSpring": [("Spring Steel", metal(0xC9A25A, 0.22))], "FlutedColumn": [("Marble", marble(0xE9E3D6))],
        "ProceduralTree": [("Bark", timber(0x5C3F28)), ("Leaves", leaf(0x4F8A3A))],
        "SpiralStaircase": [("Oak", wood(0xA87443))], "Lathe Vase": [("Blue Glaze", glazed(0x2C5F8A))], "Curve Pipe": [("Copper", metal(0xD98A5B, 0.2))],
        "Text MACPOLY": [("Gold", metal(gold, 0.18))], "ScatterTerrain": [("Meadow", leaf(0x5C7F3A))], "RiggedArm": [("Skin", plain(0xD9A07F, rough: 0.55))],
        // Homes and things
        "ConcertGrandPiano": [("Black Lacquer", paint(0x0B0B0D)), ("Brass", metal(brass)), ("Ivory Keys", glazed(0xF3EEDF))],
        "BrilliantDiamond": [("Diamond", gem(0xF6FAFF))],
        "MidCenturyChair": [("Walnut", wood(0x6E4527)), ("Upholstery", fabric(0x2F7377))],
        "BrassPendant": [("Brushed Brass", metal(brass, 0.32)), ("Bulb", glow(0xFFD9A0, 4))],
        "OrnatePlanter": [("Terracotta", plain(0xB8623F, rough: 0.75)), ("Soil", plain(0x3A2A1E, rough: 0.95))],
        "CeramicTeapot": [("Celadon Glaze", glazed(0x7FA893)), ("Lid", glazed(0x5F8A78))],
        "PillarCandle": [("Beeswax", plain(0xF1D9A4, rough: 0.5) { $0.subsurfaceFactor = 0.7; $0.subsurfaceColor = SIMD3(1, 0.62, 0.26) }), ("Wick", plain(0x1D1814, rough: 0.9)), ("Flame", glow(0xFFB04A, 6))],
        "GrandBookshelf": [("Walnut", wood(0x5B3821)), ("Leather Books", plain(0x7E2F2A, rough: 0.55)), ("Brass", metal(brass))],
        "OrnateFireplace": [("Marble", marble(0xEDE8DF)), ("Iron", metal(iron, 0.5)), ("Fire", glow(0xFF8A2E, 5))],
        "AntiqueGlobe": [("Walnut", wood(0x5E3B22)), ("Brass", metal(brass)), ("Map", plain(0xC9B27C, rough: 0.5))],
        "TiffanyLamp": [("Bronze", metal(0x7A5B3A, 0.42)), ("Stained Glass", glow(0xE39A3C, 0.9)), ("Bulb", glow(0xFFE2B0, 4))],
        "CrystalChandelier": [("Gilt Brass", metal(gold)), ("Crystal", gem(0xF4F8FF)), ("Flames", glow(0xFFC878, 5))],
        "RangefinderCamera": [("Satin Chrome", metal(0xC9CCD0, 0.3)), ("Leather Grip", plain(0x23211F, rough: 0.8)), ("Glass", glass(0x3A4A66))],
        "PrimeCinemaLens": [("Black Barrel", plain(0x17181A, metal: 0.6, rough: 0.42)), ("Focus Ring", rubber()), ("Coated Glass", glass(0x5A4E8C))],
        "DamascusKatana": [("Blade", metal(0xD5DAE0, 0.14)), ("Gilt Fittings", metal(gold)), ("Red Lacquer", paint(0x7B1518))],
        "VintageGramophone": [("Mahogany", wood(0x6A2C1B)), ("Brass Horn", metal(brass, 0.18)), ("Vinyl", plain(0x111112, rough: 0.28))],
        "WurlitzerJukebox": [("Walnut", wood(0x7A4526)), ("Chrome", metal(chrome, 0.1)), ("Neon", glow(0xFF7A3C, 3))],
        "ItalianEspressoMachine": [("Chrome", metal(chrome, 0.08)), ("Brass", metal(brass)), ("Red Enamel", paint(0xB5231F))],
        "CelestialAstrolabe": [("Walnut", wood(0x4E2F1C)), ("Brass", metal(brass, 0.2)), ("Sun", glow(0xFFC25A, 3))],
        "RoyalCrown": [("Velvet", fabric(0x6B1230)), ("Gold", metal(gold, 0.16)), ("Ruby", gem(0xC4163A))],
        // Music
        "StradivariusViolin": [("Varnished Maple", wood(0x9A4A1E)), ("Ebony", plain(0x17120F, rough: 0.32)), ("Strings", metal(0xD9D4C8))],
        "ViolinBow": [("Pernambuco", wood(0x7D3517)), ("Horsehair", plain(0xEFE8D8, rough: 0.6))],
        "ConcertGrandHarp": [("Gilded Frame", metal(gold, 0.24)), ("Spruce", wood(0xD0A265)), ("Strings", plain(0xF2EBDC, rough: 0.4))],
        "GrandPipeOrgan": [("Oak Case", wood(0x6B4426)), ("Tin Pipes", metal(0xD6D8D6, 0.2)), ("Keys", glazed(0xF1ECDD))],
        // Stone, houses and gardens
        "GothicArch": [("Limestone", stone(0xC9BCA3))], "GeodesicDome": [("Glass", glass(0xD9EEF2))], "VenetianBridge": [("Istrian Stone", stone(0xDACDB6))],
        "BattlementWall": [("Weathered Stone", stone(0x8E877B))], "CastleTower": [("Weathered Stone", stone(0x968E80)), ("Slate", stone(0x3E4A5A))],
        "CoastalLighthouse": [("White Paint", plain(0xF2F0EA, rough: 0.55)), ("Red Paint", plain(0xB8312A, rough: 0.5)), ("Beacon", glow(0xFFE6A8, 6))],
        "TieredFountain": [("Carved Marble", marble(0xE6E0D4)), ("Water", water())],
        "CrystalFountain": [("Limestone", stone(0xD8CDB8)), ("Brass", metal(brass)), ("Water", water())],
        "PagodaRoof": [("Glazed Tile", glazed(0x2E5E55)), ("Cedar", timber(0x8C4B2C))],
        "ToriiGate": [("Vermilion", paint(0xC8381F)), ("Black Cap", plain(0x1C1A1A, rough: 0.5))],
        "ArtDecoTower": [("Limestone", stone(0xD6C7A8)), ("Lit Windows", glow(0xFFD28A, 1.4)), ("Steel Spire", metal(chrome, 0.2))],
        "StoneViaduct": [("Granite", stone(0x9C9488)), ("Rails", metal(0x7D7A78, 0.4))],
        "GreatPyramid": [("Limestone", stone(0xD8BC88)), ("Gold", metal(gold))], "AncientObelisk": [("Rose Granite", stone(0xB5806B)), ("Gold", metal(gold))],
        "GrandClockTower": [("Limestone", stone(0xC8B48E)), ("Bronze", metal(bronze)), ("Lit Dials", glow(0xFFF0CC, 1.6))],
        "ObservatoryDome": [("White Stone", stone(0xE3DDD0)), ("Copper Dome", metal(0x6FA594, 0.5)), ("Brass Telescope", metal(brass))],
        "GothicRoseWindow": [("Limestone", stone(0xBDB19A)), ("Gilding", metal(gold)), ("Stained Glass", glow(0x3E62C8, 0.8))],
        "ArtNouveauGazebo": [("Marble", marble(0xEAE4D8)), ("Green Iron", plain(0x2F4E40, metal: 0.4, rough: 0.5)), ("Copper Roof", metal(0x74A897, 0.5))],
        "ImperialMoonBridge": [("Cedar", timber(0x9A6238)), ("Vermilion", paint(0xC3361F)), ("Gold", metal(gold))],
        "MayanTemplePyramid": [("Limestone", stone(0xBFB194)), ("Carved Stone", stone(0x9A8767)), ("Fire", glow(0xFF8A2E, 5))],
        "NordicMeadHall": [("Tarred Timber", timber(0x5A3A24)), ("Shingles", timber(0x43474A)), ("Lit Windows", glow(0xFFBE66, 2))],
        "SantoriniVilla": [("Whitewash", plain(0xF4F2EC, rough: 0.8)), ("Cobalt Dome", paint(0x1F5FAE)), ("Windows", paint(0x2B6CB4))],
        "AtlantisTemple": [("Marble", marble(0xDDE6E2)), ("Gold", metal(gold)), ("Crystal", glow(0x4FD6E0, 2))],
        "SwissChalet": [("Larch", timber(0x8A5631)), ("Stone Roof", stone(0x6D6B68)), ("Lit Windows", glow(0xFFD08A, 1.8))],
        "TajMahalPavilion": [("White Marble", marble(0xF3EEE6)), ("Gold", metal(gold)), ("Screens", plain(0x5B4A3C, rough: 0.6))],
        "ImperialGate": [("Red Pillars", paint(0xA52A1E)), ("Yellow Glaze", glazed(0xD9A02E)), ("Lanterns", glow(0xFF5A2E, 2.5))],
        "DutchWindmill": [("Brick Tower", stone(0x8E4F38)), ("Timber", timber(0x6A4A30)), ("Canvas", fabric(0xEFE6D0))],
        "TulipFlowerBed": [("Soil", plain(0x3D2B1E, rough: 0.95)), ("Stems", leaf(0x4B8238)), ("Petals", leaf(0xD93A4E))],
        "RomanAqueduct": [("Travertine", stone(0xD2BC94)), ("Trim", stone(0xB89E74)), ("Water", water())],
        "VenetianPalazzo": [("Rose Plaster", plain(0xCB8468, rough: 0.85)), ("Istrian Marble", marble(0xEDE6DA)), ("Lit Windows", glow(0xFFCF8C, 1.4))],
        "BellCampanile": [("Brick", stone(0xA5573E)), ("Marble", marble(0xEBE4D8)), ("Copper Spire", metal(0x6FA594, 0.5))],
        "EiffelIronTower": [("Wrought Iron", plain(0x6E5744, metal: 0.5, rough: 0.55)), ("Trim", metal(0x9A8064, 0.45)), ("Beacon", glow(0xFFE3A0, 5))],
        "SuspensionBridge": [("Red Steel", plain(0xB3432B, metal: 0.2, rough: 0.5)), ("Road", plain(0x3A3C3F, rough: 0.9)), ("Lamps", glow(0xFFE0A6, 4))],
        "IncaSunTemple": [("Granite", stone(0x9D978A)), ("Grass Terraces", leaf(0x6B8E3E)), ("Gold Disc", metal(gold))],
        "SuspensionRopeBridge": [("Granite", stone(0x8F897D)), ("Planks", timber(0x9C6D41)), ("Rope", plain(0xC6A56E, rough: 0.9))],
        "PetraTreasury": [("Rose Sandstone", stone(0xCB7F5C)), ("Carved Trim", stone(0xE0A07C)), ("Doorway", plain(0x3B211A, rough: 0.9))],
        "DesertCaravanTent": [("Tapestry", fabric(0xA8392E)), ("Cedar Poles", timber(0x7A5232)), ("Lantern", glow(0xFFB65A, 4))],
        "JapaneseTeaHouse": [("Dark Cedar", timber(0x4F3423)), ("Roof", stone(0x3D4245)), ("Shoji", glow(0xFFE9C4, 0.9))],
        "SakuraCherryTree": [("Bark", timber(0x4A342A)), ("Blossom", leaf(0xF4B6C8)), ("Pale Blossom", leaf(0xFBE0E6))],
        "CoralReefCluster": [("Coral", plain(0xE8694F, rough: 0.6) { $0.subsurfaceFactor = 0.35 }), ("Polyps", glow(0x4FE0C8, 1.6))],
        // Ships, trains and other vehicles
        "ConceptSupercar": [("Pearl Orange", paint(0xE0561B)), ("Tinted Glass", glass(0x1E2A36)), ("Lights", glow(0xDDF1FF, 4)), ("Carbon", plain(0x141518, rough: 0.35))],
        "AlloyWheel": [("Tire", rubber()), ("Brushed Rim", metal(0xCBD0D5, 0.26)), ("Red Caliper", paint(0xC4221E))],
        "SailingYacht": [("White Hull", paint(0xF3F4F2)), ("Carbon Mast", plain(0x1A1B1E, rough: 0.35)), ("Sails", fabric(0xF6F1E4))],
        "HarborPier": [("Weathered Planks", timber(0x9A8063)), ("Cast Iron", metal(iron, 0.55))],
        "RetroRocket": [("Chrome", metal(chrome, 0.1)), ("Red Fins", paint(0xC4281F)), ("Glow", glow(0xFFB95E, 4))],
        "SteamLocomotive": [("Green Enamel", paint(0x1F4A34)), ("Brass", metal(brass, 0.2)), ("Headlamp", glow(0xFFEAB8, 5))],
        "HotAirBalloon": [("Red Silk", fabric(0xD2402E)), ("Wicker", timber(0xB5854E)), ("Flame", glow(0xFFA03C, 6))],
        "DeepSeaSubmersible": [("Yellow Hull", paint(0xF0B41E)), ("Viewport", glass(0xBFE6F0)), ("Floodlights", glow(0xE8F8FF, 5))],
        "OrbitalSatellite": [("Gold Foil", metal(gold, 0.3)), ("Solar Cells", plain(0x14285A, metal: 0.4, rough: 0.2)), ("Sensors", metal(chrome, 0.2))],
        "LunarRover": [("White Chassis", plain(0xE6E7E4, rough: 0.5)), ("Mesh Wheels", metal(0x9EA3A8, 0.4)), ("Lights", glow(0xF2F8FF, 4))],
        "VintageStreetcar": [("Burgundy Enamel", paint(0x7A1F24)), ("Brass Trim", metal(brass)), ("Cabin Light", glow(0xFFD79A, 2))],
        "VintageBiplane": [("Red Fabric", glazed(0xC0302A)), ("Engine Metal", metal(0xB7BBC0, 0.34)), ("Lights", glow(0xFFF0C8, 3))],
        "SteampunkAirship": [("Canvas", fabric(0xC9A878)), ("Brass", metal(brass)), ("Lamps", glow(0xFFB65A, 4))],
        "TreasureGalleon": [("Oak Hull", timber(0x6B4428)), ("Sails", fabric(0xF0E5CB)), ("Gilding", metal(gold))],
        "CyberHoverBike": [("Red Shell", paint(0xC41E2A)), ("Graphite", metal(0x4B5058, 0.4)), ("Thrusters", glow(0x38C8FF, 5))],
        "NeoTokyoKiosk": [("Dark Timber", timber(0x3A2A24)), ("Chrome", metal(chrome, 0.2)), ("Neon", glow(0xFF3C8C, 3.5))],
        "MarsHabitatDome": [("White Hull", plain(0xE9E6E0, rough: 0.5)), ("Titanium", metal(0x9BA0A6, 0.36)), ("Glass", glass(0xC8E4F0))],
        "ExoMechWalker": [("Olive Armor", plain(0x5C6844, metal: 0.2, rough: 0.5)), ("Steel Frame", metal(0x6B7076, 0.42)), ("Visor", glow(0xFF7A2A, 4))],
        "VikingLongship": [("Oak", timber(0x7A5030)), ("Bronze", metal(bronze)), ("Red Sail", fabric(0xB23A2A))],
        "ParisianCarousel": [("Cream and Rose", paint(0xE8A79A)), ("Gold", metal(gold)), ("Bulbs", glow(0xFFE0A0, 4))],
        "BaroqueCarriage": [("Royal Blue", paint(0x1D3470)), ("Gold", metal(gold, 0.22)), ("Lanterns", glow(0xFFC878, 4))],
        "VintageMotorcycle": [("British Green", paint(0x173F2C)), ("Chrome", metal(chrome, 0.1)), ("Headlamp", glow(0xFFF0C8, 4))],
        "CyberMonorail": [("White Hull", paint(0xE9EDF0)), ("Tinted Glass", glass(0x24344A)), ("Neon Rails", glow(0x2ED0FF, 4))],
        "HoloBillboardTower": [("Steel", metal(0x5C626A, 0.42)), ("Screens", glow(0x4A6CFF, 2.5)), ("Neon", glow(0xFF3CA0, 4))],
        "GuardianDragon": [("Weathered Bronze", metal(0x5E8C7C, 0.46)), ("Gold", metal(gold)), ("Eyes", glow(0xFF5A1E, 6))],
        "AstralPortal": [("Dark Stone", metal(0x555B64, 0.46)), ("Chevrons", glow(0xFF8A3C, 3)), ("Vortex", glow(0x3CA8FF, 2.5))],
    ]
}

public extension DocumentSnapshot {
    /// One ready-made model with its finishes, as a project of its own.
    static func model(_ name: String, mesh: MeshHandle) -> Self {
        var result = Self.makeEmpty(name: name)
        let object = SceneObject(name: name, collectionID: result.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [nil, nil, nil])))
        result.meshes[mesh.meshID] = mesh
        result.objects[object.id] = object
        result.objectOrder = [object.id]
        result.collections[result.rootCollectionID]?.objectIDs = [object.id]
        result.dressModels()
        return result
    }

    /// Gives every part of a ready-made model that has no material yet its finish.
    mutating func dressModels() {
        for (id, object) in objects {
            guard case .mesh(var data) = object.kind, data.materialSlots.isEmpty || data.materialSlots.contains(nil) else { continue }
            let looks = ModelLooks.materials(for: object.name)
            var used = data.materialSlots
            while used.count < looks.count { used.append(nil) }
            for index in used.indices where used[index] == nil {
                // Parts beyond the list share its first finish.
                let look = looks[index < looks.count ? index : 0]
                materials[look.id] = look
                used[index] = look.id
            }
            data.materialSlots = used
            objects[id]?.kind = .mesh(data)
        }
    }
}
