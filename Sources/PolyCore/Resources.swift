import Foundation
import CryptoKit
import simd
import PolyGeometry

/// Structural limits keep conversions to the kernel lossless. Actual growth
/// depends on the cage, the caller's triangle budget and available scratch.
public enum MeshBudget {
    public static let arrayCopies = Int(UInt32.max)
    public static let subdivisionLevels = 32
    // Allow for editable and display records as well as the current work buffer.
    public static let triangles = max(1, min(20_000_000, ResourceRequest.systemLimits.cpuScratchBytes / 768))
}

// MARK: - Geometry Enums

public enum Axis3D: String, CaseIterable, Codable, Sendable, Hashable {
    case x
    case y
    case z

    public var pgAxis: PGAxis {
        switch self {
        case .x: return PG_AXIS_X
        case .y: return PG_AXIS_Y
        case .z: return PG_AXIS_Z
        }
    }

    public var unitVector: SIMD3<Double> {
        switch self {
        case .x: return SIMD3<Double>(1, 0, 0)
        case .y: return SIMD3<Double>(0, 1, 0)
        case .z: return SIMD3<Double>(0, 0, 1)
        }
    }
}

public enum BevelFilter: String, CaseIterable, Codable, Sendable, Hashable {
    case all
    case angle
    case sharp
    /// Edges with a bevel weight, each at its share of the width.
    case weight

    public var pgFilter: PGBevelFilter {
        switch self {
        case .all: return PG_BEVEL_FILTER_ALL
        case .angle: return PG_BEVEL_FILTER_ANGLE
        case .sharp: return PG_BEVEL_FILTER_SHARP
        case .weight: return PG_BEVEL_FILTER_WEIGHT
        }
    }
}

public enum FalloffMode: String, CaseIterable, Codable, Sendable, Hashable {
    case smooth
    case linear
    case sphere
    case sharp

    public var pgFalloff: PGFalloffMode {
        switch self {
        case .smooth: return PG_FALLOFF_SMOOTH
        case .linear: return PG_FALLOFF_LINEAR
        case .sphere: return PG_FALLOFF_SPHERE
        case .sharp: return PG_FALLOFF_SHARP
        }
    }

    public var displayName: String {
        switch self {
        case .smooth: return "Smooth"
        case .linear: return "Linear"
        case .sphere: return "Sphere"
        case .sharp: return "Sharp"
        }
    }
}

public enum SculptBrushKind: String, CaseIterable, Codable, Sendable, Hashable {
    case draw
    case smooth
    case grab
    case inflate
    case mask
    case crease
    case pinch
    case clayStrips
    case flatten
    case snakeHook
    case twist
    case elasticGrab
    case scrape
    case clothFold
    case layer
    case blob
    case fill
    case nudge
    case slideRelax
    case multiplaneScrape
    case pose
    case faceSet

    public var displayName: String {
        switch self {
        case .draw: return "Draw"
        case .smooth: return "Smooth"
        case .grab: return "Grab"
        case .inflate: return "Inflate"
        case .mask: return "Mask"
        case .crease: return "Crease"
        case .pinch: return "Pinch"
        case .clayStrips: return "Clay Strips"
        case .flatten: return "Flatten"
        case .snakeHook: return "Snake Hook"
        case .twist: return "Twist"
        case .elasticGrab: return "Elastic Grab"
        case .scrape: return "Scrape"
        case .clothFold: return "Cloth Fold"
        case .layer: return "Layer"
        case .blob: return "Blob"
        case .fill: return "Fill"
        case .nudge: return "Nudge"
        case .slideRelax: return "Slide Relax"
        case .multiplaneScrape: return "Multi-plane Scrape"
        case .pose: return "Pose"
        case .faceSet: return "Face Set"
        }
    }

    public var pgBrush: PGSculptBrush {
        switch self {
        case .draw: return PG_BRUSH_DRAW
        case .smooth: return PG_BRUSH_SMOOTH
        case .grab: return PG_BRUSH_GRAB
        case .inflate: return PG_BRUSH_INFLATE
        case .mask: return PG_BRUSH_MASK
        case .crease: return PG_BRUSH_CREASE
        case .pinch: return PG_BRUSH_PINCH
        case .clayStrips: return PG_BRUSH_CLAY_STRIPS
        case .flatten: return PG_BRUSH_FLATTEN
        case .snakeHook: return PG_BRUSH_SNAKE_HOOK
        case .twist: return PG_BRUSH_TWIST
        case .elasticGrab: return PG_BRUSH_ELASTIC_GRAB
        case .scrape: return PG_BRUSH_SCRAPE
        case .clothFold: return PG_BRUSH_CLOTH_FOLD
        case .layer: return PG_BRUSH_LAYER
        case .blob: return PG_BRUSH_BLOB
        case .fill: return PG_BRUSH_FILL
        case .nudge: return PG_BRUSH_NUDGE
        case .slideRelax: return PG_BRUSH_SLIDE_RELAX
        case .multiplaneScrape: return PG_BRUSH_MULTIPLANE_SCRAPE
        case .pose: return PG_BRUSH_POSE
        case .faceSet: return PG_BRUSH_FACE_SET
        }
    }
}

public enum SculptMeshFilterKind: String, CaseIterable, Codable, Sendable, Hashable {
    case smooth
    case inflate
    case sharpen
    case relax
    case surfaceNoise

    public var displayName: String {
        switch self {
        case .smooth: return "Smooth"
        case .inflate: return "Inflate"
        case .sharpen: return "Sharpen"
        case .relax: return "Relax"
        case .surfaceNoise: return "Surface Noise"
        }
    }
}

// MARK: - Modifiers (GEO-03 & V2.3 Deformers)

public enum SimpleDeformMode: String, CaseIterable, Codable, Sendable, Hashable {
    case twist
    case bend
    case taper

    public var displayName: String {
        switch self {
        case .twist: return "Twist"
        case .bend: return "Bend"
        case .taper: return "Taper"
        }
    }
}

public enum ModifierKind: Sendable, Hashable, Codable {
    case mirror(axis: Axis3D, weldCenter: Bool, weldTolerance: Double, bisect: Bool)
    /// Relative spacing is in multiples of the input mesh's local dimensions.
    case array(count: Int, offset: SIMD3<Double>, rotationDegrees: SIMD3<Double>, scale: SIMD3<Double>, relativeOffset: SIMD3<Double>? = nil)
    case bevel(width: Double, segments: Int, filter: BevelFilter, angleDegrees: Double, shape: BevelShape = BevelShape())
    case solidify(thickness: Double, offset: Double, createRim: Bool)
    case subdivide(levels: Int, viewportLevels: Int?, preserveBoundaries: Bool, pinBoundaryCorners: Bool = false)
    /// V2.3 non-destructive Twist, Bend, or Taper deformer along an axis.
    case simpleDeform(mode: SimpleDeformMode, axis: Axis3D, angleDegrees: Double, factor: Double)
    /// V2.3 non-destructive procedural 3D fBM normal displacement.
    case displace(strength: Double, scale: Double, octaves: Int, seed: UInt32)
    /// V9.0 non-destructive live CSG Boolean (Union / Difference / Intersect) against another scene object.
    case boolean(operation: BooleanOperation, targetObjectID: ObjectID?)
    case surface(SurfaceModifier)
    /// V9.0 non-destructive SDF Voxel Remesh modifier.
    case remesh(voxelSize: Double, maxResolution: Int)
    /// V9.0 non-destructive QEM polygon decimation modifier.
    case decimate(ratio: Double, preserveBoundaries: Bool)
    /// V9.0 non-destructive Laplacian surface smoothing / fairing modifier.
    case smooth(factor: Double, iterations: Int)
    /// V9.0 non-destructive architectural / sci-fi Wireframe strut-cage modifier.
    case wireframe(thickness: Double, replaceOriginal: Bool)
    /// V9.0 non-destructive helical Screw / Lathe revolution modifier.
    case screw(angleDegrees: Double, steps: Int, screwOffset: Double, axis: Axis3D)
    /// V9.3 non-destructive procedural Hair / Fur / Grass strand grooming modifier.
    case hairStrands(count: Int, length: Double, rootRadius: Double, segments: Int, gravity: Double, curl: Double, seed: UInt64, keepBase: Bool)
    /// V9.3 non-destructive time-animated physics Particle Emitter modifier.
    case particleEmitter(preset: ParticlePresetKind, count: Int, speed: Double, spreadDegrees: Double, gravity: Double, particleSize: Double, lifetime: Double, seed: UInt64, keepBase: Bool)

    public var defaultName: String {
        switch self {
        case .mirror: return "Mirror"
        case .array: return "Array"
        case .bevel: return "Bevel"
        case .solidify: return "Solidify"
        case .subdivide: return "Subdivide"
        case .simpleDeform(let mode, _, _, _): return mode.displayName
        case .displace: return "Displace"
        case .surface(let op): return op.name
        case .boolean(let op, _): return "Boolean (\(op.displayName))"
        case .remesh: return "Remesh"
        case .decimate: return "Decimate"
        case .smooth: return "Smooth"
        case .wireframe: return "Wireframe"
        case .screw: return "Spin"
        case .hairStrands: return "Hair / Fur / Grass"
        case .particleEmitter(let preset, _, _, _, _, _, _, _, _): return "Particle Loop (\(preset.displayName))"
        }
    }
}

public struct ModifierSpec: Sendable, Hashable, Codable, Identifiable {
    public let id: ModifierID
    public var name: String
    public var enabled: Bool
    public var kind: ModifierKind
    /// The part of the mesh it works on. Nil means everywhere.
    public var reach: ModifierReach?
    /// Places that leave it out while it is on. Nil means none.
    public var hiddenIn: ModifierPlaces?

    public init(
        id: ModifierID = ModifierID(),
        name: String? = nil,
        enabled: Bool = true,
        kind: ModifierKind,
        reach: ModifierReach? = nil,
        hiddenIn: ModifierPlaces? = nil
    ) {
        self.id = id
        self.name = name ?? kind.defaultName
        self.enabled = enabled
        self.kind = kind
        self.reach = reach
        self.hiddenIn = hiddenIn
    }
}

// MARK: - Materials & Textures (SURF-02)

public enum AlphaMode: Sendable, Hashable, Codable {
    case opaque
    case mask(cutoff: Double)
    case blend

    public var isOpaque: Bool {
        if case .opaque = self { return true }
        return false
    }

    public var alphaCutoff: Double {
        switch self {
        case .opaque, .blend: return 0.5
        case .mask(let cutoff): return cutoff
        }
    }
}

public enum SamplerWrap: String, CaseIterable, Codable, Sendable, Hashable {
    case `repeat`
    case clampToEdge
    case mirroredRepeat
}

public enum SamplerFilter: String, CaseIterable, Codable, Sendable, Hashable {
    case nearest
    case linear
}

public struct TextureBinding: Sendable, Hashable, Codable {
    public var imageID: ImageID
    /// Stable map identity in the bound mesh. Nil follows its render map.
    public var uvLayerID: UInt32?
    /// UDIM number to resource ID. The base image represents tile 1001.
    public var udimTiles: [Int: ImageID]?
    public var wrapS: SamplerWrap
    public var wrapT: SamplerWrap
    public var minFilter: SamplerFilter
    public var magFilter: SamplerFilter

    public init(
        imageID: ImageID,
        wrapS: SamplerWrap = .repeat,
        wrapT: SamplerWrap = .repeat,
        minFilter: SamplerFilter = .linear,
        magFilter: SamplerFilter = .linear,
        uvLayerID: UInt32? = nil,
        udimTiles: [Int: ImageID]? = nil
    ) {
        self.imageID = imageID
        self.uvLayerID = uvLayerID
        self.udimTiles = udimTiles
        self.wrapS = wrapS
        self.wrapT = wrapT
        self.minFilter = minFilter
        self.magFilter = magFilter
    }
}

/// V3.8 Zero-texture infinite-resolution 3D procedural surface patterns evaluated natively in Metal (Raster + Path Tracer 2.0).
public enum ProceduralSurfacePattern: String, CaseIterable, Codable, Sendable, Hashable {
    case none
    case marble
    case woodGrain
    case checker
    case brushedMetal
    case terrazzo
    case brick
    case carbonWeave
    case waterRipples
    case hammeredMetal
    case hexMosaic
    case stainedGlass
    case damascusSteel
    case circuitTrace
    case scales
    case herringbone
    case goldFiligree
    case crackedIce
    case knittedFabric
    case cobblestone
    case moroccanZellige
    case obsidianLava
    case aztecCarving
    case bioluminescentCircuit
    case artDecoChevron
    case holographicPrism
    case crackedEarth
    case wovenRattan
    case emeraldMoss
    case celticKnot
    case motherOfPearl
    case porcelainKintsugi
    case bioluminescentRunes
    case terracottaRoofTile
    case bioluminescentCoral
    case venetianPlaster
    case starryOpal
    case quiltedLeather
    case stainedOakPlanks
    case cloisonneEnamel
    case celestialStarfield
    case patinaCopper
    case japaneseSeigaiha
    case sandstoneCarving
    case crystalWaterCaustics
    case neonRainStreaks
    case brushedTitaniumHex
    case muranoSwirlGlass
    case renaissanceFresco
    case gildedArtNouveau
    case auroraPlasmaCore
    case incaPolygonalStone
    case wovenAndeanTextile
    case egyptianHieroglyphs
    case desertSandRipples
    case cherryBlossomPetals
    case shojiPaperLattice
    case frostedSnowSparkle
    case stainedTudorTimber
    case damaskRoyalSilk
    case galaxyNebulaCrystal
    case basaltHexColumns
    case solarGoldLeaf
    case bioluminescentMycelium
    case persianCarpetWeave
    case glacierBlueIce
    case tibetanMandalaGold
    case bioluminescentJellyfish
    case wroughtIronScrollwork

    public var shaderCode: UInt32 {
        switch self {
        case .none: return 0
        case .marble: return 1
        case .woodGrain: return 2
        case .checker: return 3
        case .brushedMetal: return 4
        case .terrazzo: return 5
        case .brick: return 6
        case .carbonWeave: return 7
        case .waterRipples: return 8
        case .hammeredMetal: return 9
        case .hexMosaic: return 10
        case .stainedGlass: return 11
        case .damascusSteel: return 12
        case .circuitTrace: return 13
        case .scales: return 14
        case .herringbone: return 15
        case .goldFiligree: return 16
        case .crackedIce: return 17
        case .knittedFabric: return 18
        case .cobblestone: return 19
        case .moroccanZellige: return 20
        case .obsidianLava: return 21
        case .aztecCarving: return 22
        case .bioluminescentCircuit: return 23
        case .artDecoChevron: return 24
        case .holographicPrism: return 25
        case .crackedEarth: return 26
        case .wovenRattan: return 27
        case .emeraldMoss: return 28
        case .celticKnot: return 29
        case .motherOfPearl: return 30
        case .porcelainKintsugi: return 31
        case .bioluminescentRunes: return 32
        case .terracottaRoofTile: return 33
        case .bioluminescentCoral: return 34
        case .venetianPlaster: return 35
        case .starryOpal: return 36
        case .quiltedLeather: return 37
        case .stainedOakPlanks: return 38
        case .cloisonneEnamel: return 39
        case .celestialStarfield: return 40
        case .patinaCopper: return 41
        case .japaneseSeigaiha: return 42
        case .sandstoneCarving: return 43
        case .crystalWaterCaustics: return 44
        case .neonRainStreaks: return 45
        case .brushedTitaniumHex: return 46
        case .muranoSwirlGlass: return 47
        case .renaissanceFresco: return 48
        case .gildedArtNouveau: return 49
        case .auroraPlasmaCore: return 50
        case .incaPolygonalStone: return 51
        case .wovenAndeanTextile: return 52
        case .egyptianHieroglyphs: return 53
        case .desertSandRipples: return 54
        case .cherryBlossomPetals: return 55
        case .shojiPaperLattice: return 56
        case .frostedSnowSparkle: return 57
        case .stainedTudorTimber: return 58
        case .damaskRoyalSilk: return 59
        case .galaxyNebulaCrystal: return 60
        case .basaltHexColumns: return 61
        case .solarGoldLeaf: return 62
        case .bioluminescentMycelium: return 63
        case .persianCarpetWeave: return 64
        case .glacierBlueIce: return 65
        case .tibetanMandalaGold: return 66
        case .bioluminescentJellyfish: return 67
        case .wroughtIronScrollwork: return 68
        }
    }

    public var displayName: String {
        switch self {
        case .none: return "None (Solid)"
        case .marble: return "Carrara Marble Veins"
        case .woodGrain: return "Natural Wood Grain"
        case .checker: return "Architectural Checker"
        case .brushedMetal: return "Brushed Micro-Grain"
        case .terrazzo: return "Italian Terrazzo"
        case .brick: return "Stone / Brick Masonry"
        case .carbonWeave: return "2×2 Twill Carbon Fiber"
        case .waterRipples: return "Ocean / Lake Ripples"
        case .hammeredMetal: return "Hand-Hammered Metal"
        case .hexMosaic: return "Hexagonal Tile Mosaic"
        case .stainedGlass: return "Cathedral Stained Glass"
        case .damascusSteel: return "Forged Damascus Steel"
        case .circuitTrace: return "Cyber Circuit Traces"
        case .scales: return "Scalloped Scales / Shingles"
        case .herringbone: return "Oak Herringbone Parquet"
        case .goldFiligree: return "Baroque Gold Filigree"
        case .crackedIce: return "Fractured Glacial Ice"
        case .knittedFabric: return "Knitted Cashmere Weave"
        case .cobblestone: return "European Cobblestone"
        case .moroccanZellige: return "Moroccan Zellige Tile"
        case .obsidianLava: return "Volcanic Basalt & Magma"
        case .aztecCarving: return "Aztec Temple Relief"
        case .bioluminescentCircuit: return "Cyber Neon Matrix"
        case .artDecoChevron: return "Art-Deco Gatsby Fan"
        case .holographicPrism: return "Holographic Prism Foil"
        case .crackedEarth: return "Cracked Desert Earth"
        case .wovenRattan: return "Woven Natural Rattan"
        case .emeraldMoss: return "Velvet Emerald Moss"
        case .celticKnot: return "Celtic Interlace Knot"
        case .motherOfPearl: return "Lustrous Mother of Pearl"
        case .porcelainKintsugi: return "Kintsugi Gold Porcelain"
        case .bioluminescentRunes: return "Glowing Arcane Runes"
        case .terracottaRoofTile: return "Mediterranean Barrel Tile"
        case .bioluminescentCoral: return "Bioluminescent Coral"
        case .venetianPlaster: return "Venetian Marmorino Plaster"
        case .starryOpal: return "Black Fire Opal"
        case .quiltedLeather: return "Chesterfield Quilted Leather"
        case .stainedOakPlanks: return "Hand-Scraped Oak Planks"
        case .cloisonneEnamel: return "Imperial Cloisonné Enamel"
        case .celestialStarfield: return "Celestial Lapis Starfield"
        case .patinaCopper: return "Verdigris Patina Copper"
        case .japaneseSeigaiha: return "Edo Seigaiha Gold Wave"
        case .sandstoneCarving: return "Petra Carved Sandstone"
        case .crystalWaterCaustics: return "Lagoon Caustic Water"
        case .neonRainStreaks: return "Neon Rain Curtain Glass"
        case .brushedTitaniumHex: return "Aerospace Titanium Hex"
        case .muranoSwirlGlass: return "Venetian Murano Swirl"
        case .renaissanceFresco: return "Italian Renaissance Fresco"
        case .gildedArtNouveau: return "Gilded Art-Nouveau Filigree"
        case .auroraPlasmaCore: return "Quantum Aurora Plasma"
        case .incaPolygonalStone: return "Inca Polygonal Ashlar"
        case .wovenAndeanTextile: return "Andean Alpaca Tapestry"
        case .egyptianHieroglyphs: return "Karnak Carved Hieroglyphs"
        case .desertSandRipples: return "Sahara Wind Sand Ripples"
        case .cherryBlossomPetals: return "Kyoto Sakura Blossoms"
        case .shojiPaperLattice: return "Backlit Shoji Lattice"
        case .frostedSnowSparkle: return "Alpine Frosted Snow"
        case .stainedTudorTimber: return "Bavarian Tudor Timber"
        case .damaskRoyalSilk: return "Royal Damask Silk"
        case .galaxyNebulaCrystal: return "Galaxy Nebula Crystal"
        case .basaltHexColumns: return "Giant's Causeway Basalt"
        case .solarGoldLeaf: return "Florentine 24k Gold Leaf"
        case .bioluminescentMycelium: return "Bioluminescent Mycelium"
        case .persianCarpetWeave: return "Persian Silk Carpet"
        case .glacierBlueIce: return "Himalayan Glacier Blue Ice"
        case .tibetanMandalaGold: return "Tibetan Mandala Gold"
        case .bioluminescentJellyfish: return "Bioluminescent Moon Jelly"
        case .wroughtIronScrollwork: return "Victorian Wrought Iron"
        }
    }
}

/// Diffusion lengths in millimeters. An absent profile keeps the original glow model.
public struct SkinProfile: Sendable, Codable, Hashable {
    public static let standard = SkinProfile()
    public var radiusMM: SIMD3<Double> = [2.4, 0.95, 0.5]
    public var mask = false
    public var detail = 1.0

    public func validate() throws {
        guard radiusMM.isFinite, radiusMM.min() >= 0.05, radiusMM.max() <= 10, (0...2).contains(detail) else {
            throw PolyCoreError.invalidOperation("Use skin distances from 0.05 to 10 mm and detail from 0 to 2.")
        }
    }
}

public extension MaterialResource {
    /// A zero triple is the explicit reset in both automation protocols.
    mutating func setSkin(radiusMM: SIMD3<Double>?, mask: Bool?, detail: Double?) throws {
        if radiusMM == .zero {
            guard mask == nil && detail == nil else {
                throw PolyCoreError.invalidOperation("Reset skin distances separately from other skin edits.")
            }
            skinProfile = nil
            return
        }
        var p = skinProfile ?? .standard
        if let radiusMM { p.radiusMM = radiusMM }
        if let mask { p.mask = mask }
        if let detail { p.detail = detail }
        try p.validate()
        skinProfile = p
    }
}

public struct MaterialResource: Sendable, Hashable, Codable, Identifiable {
    public private(set) var id: MaterialID

    /// Clear and bending light like water. The shaders use the same limits.
    public var isWater: Bool { transmissionFactor > 0.05 && (1.299...1.361).contains(ior) && metallicFactor < 1 && anime == nil }

    public func copied(id: MaterialID, name: String) -> Self { copy(id: id, name: name) }

    public func copy(id: MaterialID, name: String) -> Self {
        var clone = self
        clone.id = id
        clone.name = name
        return clone
    }

    public var name: String
    /// Linear RGBA base color factor (default neutral gray 0.5, 0.5, 0.5, 1.0 per SURF-02).
    public var baseColorFactor: SIMD4<Double>
    public var metallicFactor: Double
    public var roughnessFactor: Double
    public var normalScale: Double
    public var occlusionStrength: Double
    public var emissiveFactor: SIMD3<Double>
    public var doubleSided: Bool
    public var alphaMode: AlphaMode

    public var baseColorTexture: TextureBinding?
    public var metallicRoughnessTexture: TextureBinding?
    public var normalTexture: TextureBinding?
    public var occlusionTexture: TextureBinding?
    public var emissiveTexture: TextureBinding?
    /// Light and shadow for games. Only the view of baked light and exports use it.
    public var bakedLight: BakedLight?
    /// What the images were drawn from, when they came from detailed models.
    public var detailBake: BakeRecord?

    /// Extended PBR 2.0 properties (optional/backward-compatible with MacPoly 1.0 schema)
    public var clearcoatFactor: Double
    public var clearcoatRoughness: Double
    public var sheenColor: SIMD3<Double>
    public var sheenRoughness: Double
    public var transmissionFactor: Double
    public var ior: Double
    /// How far light travels through a clear material until it has the base color, in scene units. Thin places stay pale
    /// and deep ones get dark, as in honey. Zero tints the surface once, however thick the object is.
    public var tintDepth: Double = 0
    /// How wide hard edges look rounded, in scene units. Only the light on them changes, never the shape. Zero leaves them sharp.
    public var softEdges: Double = 0
    /// V3.1 Spectral optical dispersion strength in [0, 1] (Cauchy prism / diamond fire in Path Tracer 2.0).
    public var dispersion: Double
    /// V3.4 Physical thin-film iridescence factor in [0, 1] (anodized titanium, soap bubbles, pearl).
    public var iridescenceFactor: Double
    /// V3.4 Thin-film optical layer thickness in nanometers (100..1200 nm, default 420 nm).
    public var iridescenceThicknessNM: Double
    /// V3.8 Infinite-resolution 3D procedural surface pattern evaluated natively in Metal.
    public var surfacePattern: ProceduralSurfacePattern
    /// V3.8 Spatial frequency multiplier for `surfacePattern` (default 2.5).
    public var patternScale: Double
    /// Optional measured skin response. Nil keeps the original glow.
    public var skinProfile: SkinProfile?
    /// V4.1 Physically-based Subsurface Scattering (SSS) strength in [0, 1] (jade, wax, alabaster, porcelain, foliage).
    public var subsurfaceFactor: Double
    /// V4.1 Linear RGB subsurface scatter tint color (default warm beeswax/jade scatter).
    public var subsurfaceColor: SIMD3<Double>
    public var anisotropy: Double
    public var volumeDensity: Double
    public var hairRoughness: Double
    /// Lay the pictures over the object at their true size. Nil follows the UV map.
    public var realSize: RealSize?
    /// Drawn with clean tones and ink lines instead of realistic light.
    public var anime: AnimeLook?
    /// Copies that share this material differ a little. Nil makes them all alike.
    public var copyVariety: CopyVariety?
    /// The color is a shade of that of another material. Nil is a color of its own.
    public var colorLink: ColorLink?
    /// Optional procedural shader node graph (V1.6 / Track C).
    public var shaderGraph: ShaderNodeGraph?

    public init(
        id: MaterialID = MaterialID(),
        name: String = "Material",
        baseColorFactor: SIMD4<Double> = SIMD4<Double>(0.5, 0.5, 0.5, 1.0),
        metallicFactor: Double = 0.0,
        roughnessFactor: Double = 0.5,
        normalScale: Double = 1.0,
        occlusionStrength: Double = 1.0,
        emissiveFactor: SIMD3<Double> = .zero,
        doubleSided: Bool = false,
        alphaMode: AlphaMode = .opaque,
        baseColorTexture: TextureBinding? = nil,
        metallicRoughnessTexture: TextureBinding? = nil,
        normalTexture: TextureBinding? = nil,
        occlusionTexture: TextureBinding? = nil,
        emissiveTexture: TextureBinding? = nil,
        clearcoatFactor: Double = 0.0,
        clearcoatRoughness: Double = 0.0,
        sheenColor: SIMD3<Double> = .zero,
        sheenRoughness: Double = 0.5,
        transmissionFactor: Double = 0.0,
        ior: Double = 1.5,
        dispersion: Double = 0.0,
        iridescenceFactor: Double = 0.0,
        iridescenceThicknessNM: Double = 420.0,
        surfacePattern: ProceduralSurfacePattern = .none,
        patternScale: Double = 2.5,
        subsurfaceFactor: Double = 0.0,
        subsurfaceColor: SIMD3<Double> = SIMD3<Double>(1.0, 0.42, 0.22),
        anisotropy: Double = 0,
        volumeDensity: Double = 0,
        hairRoughness: Double = 0,
        shaderGraph: ShaderNodeGraph? = nil
    ) {
        self.id = id
        self.name = name
        self.baseColorFactor = baseColorFactor
        self.metallicFactor = metallicFactor
        self.roughnessFactor = roughnessFactor
        self.normalScale = normalScale
        self.occlusionStrength = occlusionStrength
        self.emissiveFactor = emissiveFactor
        self.doubleSided = doubleSided
        self.alphaMode = alphaMode
        self.baseColorTexture = baseColorTexture
        self.metallicRoughnessTexture = metallicRoughnessTexture
        self.normalTexture = normalTexture
        self.occlusionTexture = occlusionTexture
        self.emissiveTexture = emissiveTexture
        self.clearcoatFactor = clearcoatFactor
        self.clearcoatRoughness = clearcoatRoughness
        self.sheenColor = sheenColor
        self.sheenRoughness = sheenRoughness
        self.transmissionFactor = transmissionFactor
        self.ior = ior
        self.dispersion = min(max(dispersion, 0.0), 1.0)
        self.iridescenceFactor = min(max(iridescenceFactor, 0.0), 1.0)
        self.iridescenceThicknessNM = min(max(iridescenceThicknessNM, 100.0), 1200.0)
        self.surfacePattern = surfacePattern
        self.patternScale = max(0.05, min(100.0, patternScale))
        self.subsurfaceFactor = min(max(subsurfaceFactor, 0.0), 1.0)
        self.subsurfaceColor = subsurfaceColor
        self.anisotropy = anisotropy
        self.volumeDensity = volumeDensity
        self.hairRoughness = hairRoughness
        self.shaderGraph = shaderGraph
    }

    public var usesExtendedPBR: Bool {
        clearcoatFactor > 1e-6 || transmissionFactor > 1e-6 || abs(ior - 1.5) > 1e-6 ||
        dispersion > 1e-6 || iridescenceFactor > 1e-6 || surfacePattern != .none ||
        subsurfaceFactor > 1e-6 ||
        sheenColor.x > 1e-6 || sheenColor.y > 1e-6 || sheenColor.z > 1e-6
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, baseColorFactor, metallicFactor, roughnessFactor
        case normalScale, occlusionStrength, emissiveFactor, doubleSided, alphaMode
        case baseColorTexture, metallicRoughnessTexture, normalTexture, occlusionTexture, emissiveTexture, bakedLight, detailBake
        case clearcoatFactor, clearcoatRoughness, sheenColor, sheenRoughness, transmissionFactor, ior, tintDepth, softEdges, dispersion
        case iridescenceFactor, iridescenceThicknessNM, surfacePattern, patternScale
        case skinProfile, subsurfaceFactor, subsurfaceColor, shaderGraph, anisotropy, volumeDensity, hairRoughness, realSize, anime, copyVariety, colorLink
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(MaterialID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        baseColorFactor = try c.decode(SIMD4<Double>.self, forKey: .baseColorFactor)
        metallicFactor = try c.decode(Double.self, forKey: .metallicFactor)
        roughnessFactor = try c.decode(Double.self, forKey: .roughnessFactor)
        normalScale = try c.decode(Double.self, forKey: .normalScale)
        occlusionStrength = try c.decode(Double.self, forKey: .occlusionStrength)
        emissiveFactor = try c.decode(SIMD3<Double>.self, forKey: .emissiveFactor)
        doubleSided = try c.decode(Bool.self, forKey: .doubleSided)
        alphaMode = try c.decode(AlphaMode.self, forKey: .alphaMode)
        baseColorTexture = try c.decodeIfPresent(TextureBinding.self, forKey: .baseColorTexture)
        metallicRoughnessTexture = try c.decodeIfPresent(TextureBinding.self, forKey: .metallicRoughnessTexture)
        normalTexture = try c.decodeIfPresent(TextureBinding.self, forKey: .normalTexture)
        occlusionTexture = try c.decodeIfPresent(TextureBinding.self, forKey: .occlusionTexture)
        emissiveTexture = try c.decodeIfPresent(TextureBinding.self, forKey: .emissiveTexture)
        bakedLight = try c.decodeIfPresent(BakedLight.self, forKey: .bakedLight)
        detailBake = try c.decodeIfPresent(BakeRecord.self, forKey: .detailBake)
        clearcoatFactor = try c.decodeIfPresent(Double.self, forKey: .clearcoatFactor) ?? 0.0
        clearcoatRoughness = try c.decodeIfPresent(Double.self, forKey: .clearcoatRoughness) ?? 0.0
        sheenColor = try c.decodeIfPresent(SIMD3<Double>.self, forKey: .sheenColor) ?? .zero
        sheenRoughness = try c.decodeIfPresent(Double.self, forKey: .sheenRoughness) ?? 0.5
        transmissionFactor = try c.decodeIfPresent(Double.self, forKey: .transmissionFactor) ?? 0.0
        ior = try c.decodeIfPresent(Double.self, forKey: .ior) ?? 1.5
        tintDepth = try c.decodeIfPresent(Double.self, forKey: .tintDepth) ?? 0
        softEdges = try c.decodeIfPresent(Double.self, forKey: .softEdges) ?? 0
        dispersion = try c.decodeIfPresent(Double.self, forKey: .dispersion) ?? 0.0
        iridescenceFactor = try c.decodeIfPresent(Double.self, forKey: .iridescenceFactor) ?? 0.0
        iridescenceThicknessNM = try c.decodeIfPresent(Double.self, forKey: .iridescenceThicknessNM) ?? 420.0
        surfacePattern = try c.decodeIfPresent(ProceduralSurfacePattern.self, forKey: .surfacePattern) ?? .none
        patternScale = try c.decodeIfPresent(Double.self, forKey: .patternScale) ?? 2.5
        skinProfile = try c.decodeIfPresent(SkinProfile.self, forKey: .skinProfile)
        try skinProfile?.validate()
        subsurfaceFactor = try c.decodeIfPresent(Double.self, forKey: .subsurfaceFactor) ?? 0.0
        subsurfaceColor = try c.decodeIfPresent(SIMD3<Double>.self, forKey: .subsurfaceColor) ?? SIMD3<Double>(1.0, 0.42, 0.22)
        anisotropy = try c.decodeIfPresent(Double.self, forKey: .anisotropy) ?? 0
        volumeDensity = try c.decodeIfPresent(Double.self, forKey: .volumeDensity) ?? 0
        hairRoughness = try c.decodeIfPresent(Double.self, forKey: .hairRoughness) ?? 0
        shaderGraph = try c.decodeIfPresent(ShaderNodeGraph.self, forKey: .shaderGraph)
        realSize = try c.decodeIfPresent(RealSize.self, forKey: .realSize)
        anime = try c.decodeIfPresent(AnimeLook.self, forKey: .anime)
        copyVariety = try c.decodeIfPresent(CopyVariety.self, forKey: .copyVariety)
        colorLink = try c.decodeIfPresent(ColorLink.self, forKey: .colorLink)
    }

    public var allTextureBindings: [TextureBinding] {
        [baseColorTexture, metallicRoughnessTexture, normalTexture, occlusionTexture, emissiveTexture, bakedLight?.texture]
            .compactMap { $0 } + (shaderGraph?.program?.textures ?? []) + (shaderGraph?.nodes.compactMap(\.texture) ?? [])
    }

    public var referencedImageIDs: Set<ImageID> {
        var ids = Set<ImageID>()
        for t in allTextureBindings {
            ids.insert(t.imageID)
            if let tiles = t.udimTiles { ids.formUnion(tiles.values) }
        }
        if let maps = shaderGraph?.maps { ids.formUnion(maps.images) }
        return ids
    }
}

// MARK: - Images

public enum ImageFormat: String, CaseIterable, Codable, Sendable, Hashable {
    case png
    case jpeg
    case hdr

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .hdr: return "hdr"
        }
    }

    public var mimeType: String {
        switch self {
        case .png: return "image/png"
        case .jpeg: return "image/jpeg"
        case .hdr: return "image/vnd.radiance"
        }
    }
}

public struct ImageResource: Sendable, Hashable, Codable, Identifiable {
    public let id: ImageID
    public var name: String
    public var sha256: String
    public var format: ImageFormat
    public var width: Int
    public var height: Int
    public var encodedBytes: Data
    public var isMissingOrCorrupt: Bool
    public var originalRelativePath: String?

    public init(
        id: ImageID = ImageID(),
        name: String,
        sha256: String? = nil,
        format: ImageFormat,
        width: Int,
        height: Int,
        encodedBytes: Data,
        isMissingOrCorrupt: Bool = false,
        originalRelativePath: String? = nil
    ) {
        self.id = id
        self.name = name
        self.sha256 = sha256 ?? ImageResource.computeSHA256Hex(encodedBytes)
        self.format = format
        self.width = width
        self.height = height
        self.encodedBytes = encodedBytes
        self.isMissingOrCorrupt = isMissingOrCorrupt
        self.originalRelativePath = originalRelativePath
    }

    public static func computeSHA256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.hexText
    }
}
