import Foundation
import simd

// MARK: - Camera & Light (SURF-03)

public enum CameraProjection: Sendable, Hashable, Codable {
    /// Perspective projection with the focal length in millimeters. `CameraOptics` holds the sensor size.
    case perspective(focalLengthMM: Double)
    /// Orthographic projection with horizontal width in meters.
    case orthographic(width: Double)
}

public struct CameraData: Sendable, Hashable, Codable {
    public var projection: CameraProjection
    public var nearClip: Double
    public var farClip: Double
    public var showSafeFrame: Bool
    public var lockedToView: Bool
    public var optics: CameraOptics
    public var viewfinder: CameraViewfinder

    public init(
        projection: CameraProjection = .perspective(focalLengthMM: 36.0),
        nearClip: Double = 0.05,
        farClip: Double = 1000.0,
        showSafeFrame: Bool = true,
        lockedToView: Bool = false,
        optics: CameraOptics = .standard,
        viewfinder: CameraViewfinder = .standard
    ) {
        self.projection = projection
        self.nearClip = nearClip
        self.farClip = farClip
        self.showSafeFrame = showSafeFrame
        self.lockedToView = lockedToView
        self.optics = optics
        self.viewfinder = viewfinder
    }

    private enum CodingKeys: String, CodingKey {
        case projection, nearClip, farClip, showSafeFrame, lockedToView, optics, viewfinder
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projection = try c.decode(CameraProjection.self, forKey: .projection)
        nearClip = try c.decode(Double.self, forKey: .nearClip)
        farClip = try c.decode(Double.self, forKey: .farClip)
        showSafeFrame = try c.decode(Bool.self, forKey: .showSafeFrame)
        lockedToView = try c.decode(Bool.self, forKey: .lockedToView)
        optics = try c.decodeIfPresent(CameraOptics.self, forKey: .optics) ?? .standard
        viewfinder = try c.decodeIfPresent(CameraViewfinder.self, forKey: .viewfinder) ?? .standard
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(projection, forKey: .projection)
        try c.encode(nearClip, forKey: .nearClip)
        try c.encode(farClip, forKey: .farClip)
        try c.encode(showSafeFrame, forKey: .showSafeFrame)
        try c.encode(lockedToView, forKey: .lockedToView)
        if optics != .standard { try c.encode(optics, forKey: .optics) }
        if viewfinder != .standard { try c.encode(viewfinder, forKey: .viewfinder) }
    }

    public func projectionMatrix(aspectRatio: Double) -> simd_double4x4 {
        switch projection {
        case .perspective(let focalLengthMM):
            return CameraMath.perspective(
                focalLengthMM: focalLengthMM,
                aspectRatio: aspectRatio,
                near: nearClip,
                far: farClip,
                optics: optics
            )
        case .orthographic(let width):
            return CameraMath.orthographic(
                width: width,
                aspectRatio: aspectRatio,
                near: nearClip,
                far: farClip,
                optics: optics
            )
        }
    }
}

public enum LightKind: Sendable, Hashable, Codable {
    case directional
    case point
    case spot(innerConeDegrees: Double, outerConeDegrees: Double)
    /// V1.8 physical rectangular softbox area light (dimensions in meters). Emits along local -Z.
    case area(width: Double, height: Double)
}

public struct LightData: Sendable, Hashable, Codable {
    public var kind: LightKind
    /// Linear RGB light color.
    public var color: SIMD3<Double>
    /// Intensity in lux for directional lights, candela for punctual (point/spot) lights.
    public var intensity: Double
    /// Optional finite attenuation range in meters for punctual lights.
    public var range: Double?
    public var castsShadows: Bool
    /// Kept outside the light, because the editing code holds many temporary copies of objects on small stacks.
    /// Nil is the standard shaping, so that equal lights are always stored alike.
    private var shapingStore: Outside<LightShaping>?
    public var shaping: LightShaping {
        get { shapingStore?.value ?? .standard }
        set { shapingStore = newValue == .standard ? nil : Outside(value: newValue) }
    }

    private final class Outside<Value: Sendable & Hashable>: Sendable, Hashable {
        let value: Value
        init(value: Value) { self.value = value }
        static func == (a: Outside, b: Outside) -> Bool { a === b || a.value == b.value }
        func hash(into hasher: inout Hasher) { hasher.combine(value) }
    }

    public init(
        kind: LightKind = .directional,
        color: SIMD3<Double> = SIMD3<Double>(1, 1, 1),
        intensity: Double = 5.0,
        range: Double? = nil,
        castsShadows: Bool = true,
        shaping: LightShaping = .standard
    ) {
        self.kind = kind
        self.color = color
        self.intensity = intensity
        self.range = range
        self.castsShadows = castsShadows
        self.shaping = shaping
    }

    private enum CodingKeys: String, CodingKey {
        case kind, color, intensity, range, castsShadows, shaping
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(LightKind.self, forKey: .kind)
        color = try c.decode(SIMD3<Double>.self, forKey: .color)
        intensity = try c.decode(Double.self, forKey: .intensity)
        range = try c.decodeIfPresent(Double.self, forKey: .range)
        castsShadows = try c.decode(Bool.self, forKey: .castsShadows)
        shaping = try c.decodeIfPresent(LightShaping.self, forKey: .shaping) ?? .standard
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(color, forKey: .color)
        try c.encode(intensity, forKey: .intensity)
        try c.encodeIfPresent(range, forKey: .range)
        try c.encode(castsShadows, forKey: .castsShadows)
        if shaping != .standard { try c.encode(shaping, forKey: .shaping) }
    }
}

// MARK: - Environment & Render Settings (SURF-03 / REND-02)

public enum EnvironmentPreset: String, CaseIterable, Codable, Sendable, Hashable {
    case studio
    case daylight
    case keyFillRim
    case transparent
    case sunset
    case courtyard
    /// V4.5 Procedural Arctic Aurora Borealis & Starfield Night Sky HDRI dome.
    case auroraNight
    /// V5.6 Deep-Space Milky Way & Crimson-Gold-Sapphire Cosmic Nebula HDRI dome.
    case cosmicNebula
    /// V6.4 Martian Butterscotch-Ochre Dust Sky & Pale Sapphire Sunset Halo HDRI dome.
    case marsDustSky
    /// V6.4 Sunlit Pacific Northwest / Studio Ghibli Emerald Forest Canopy HDRI dome.
    case emeraldForest
    /// V7.0 Rose-Gold Himalayan Alpenglow Mountain Sunrise HDRI dome (1024x512 FP16).
    case alpineDawn
    /// V7.0 Royal Indigo & Burnished Copper Imperial Pagoda Dusk HDRI dome (1024x512 FP16).
    case imperialTwilight
    /// V7.2 Sunlit Caribbean Turquoise-Azure Tropical Lagoon Sky with Luminous Cumulus Bands HDRI dome (1024x512 FP16).
    case tropicalLagoon
    /// V7.2 Electric Blade-Runner Violet-Indigo Cyber Rainstorm with Neon Cyan/Magenta Horizon Lightning HDRI dome (1024x512 FP16).
    case cyberRainStorm
    /// V7.6 Machu Picchu / Andean High-Altitude Mountain Sunrise above a Sea of Golden-Pearl Clouds HDRI dome (1024x512 FP16).
    case andeanCloudSea
    /// V7.6 Radiant Sahara Golden-Hour Amber-Copper Desert Dunes & Heat-Shimmer Horizon HDRI dome (1024x512 FP16).
    case goldenSaharaDunes
    /// V8.0 Pandora / Bioluminescent Violet-Teal Twilight Sky with Ringed Gas-Giant Moon & Glowing Floating Spores (1024x512 FP16).
    case bioluminescentTwilight
    /// V8.0 Crystal-Clear Polynesian Sunlit Coral Atoll Zenith Sky with Shimmering Turquoise Horizon & Equatorial Sun (1024x512 FP16).
    case sunlitCoralAtoll
    /// V8.3 Crisp Himalayan / Swiss Bluebird Snowy Mountain Peak Zenith with Ice-Crystal Halo & Snow-Albedo Bounce (1024x512 FP16).
    case snowyMountainPeak
    /// V8.3 Enchanted Twilight Bioluminescent Forest Canopy with Floating Golden-Cyan Firefly Orbs & Emerald Mist (1024x512 FP16 — 20th Procedural HDRI Dome!).
    case enchantedBiolumForest
}

/// V4.2 Cinema View Transform / Tone Mapper shared across Real-Time Metal & Path Tracer 2.0.
public enum ToneMapperMode: String, CaseIterable, Codable, Sendable, Hashable {
    /// Narkowicz ACES Filmic (default for 100% backward compatibility).
    case aces
    /// Troy Sobotka AgX Cinema Filmic with Punchy look (graceful highlight roll-off, zero neon channel clipping).
    case agx
    /// Khronos PBR Neutral (exact e-commerce / product design hue fidelity).
    case neutral

    public var shaderCode: UInt32 {
        switch self {
        case .aces: return 0
        case .agx: return 1
        case .neutral: return 2
        }
    }

    public var displayName: String {
        switch self {
        case .aces: return "ACES Filmic"
        case .agx: return "AgX Cinema"
        case .neutral: return "PBR Neutral"
        }
    }
}

/// V5.1 Cinema Color Grading Look LUT presets applied in both the real-time Metal resolve pass
/// and the hardware Metal Path Tracer 2.0 resolve pass (zero extra GPU pass).
public enum ColorGradeLook: String, CaseIterable, Codable, Sendable, Hashable {
    /// Neutral untouched view transform (default for 100% backward compatibility).
    case neutral
    /// Classic Kodak 2383 35mm theatrical print film (cool teal shadows, warm golden highlights, cinema S-curve).
    case kodak2383
    /// High-contrast silver-retention Bleach Bypass cinema grade.
    case bleachBypass
    /// Deep indigo-teal shadow / warm amber-neon highlight Neo-Noir grade.
    case cyberNoir
    /// Warm heirloom archival sepia film stock with lifted velvet blacks.
    case vintageSepia
    /// V6.0 Fuji Velvia 50 vivid landscape & architectural slide film (lush greens, cobalt sky, rich contrast).
    case fujiVelvia
    /// V6.0 Moonlight Teal nocturnal cinema grade (silver-cyan shadows, warm golden-amber practical lights).
    case moonlightTeal
    /// V6.0 Golden Hour luxury editorial grade (champagne-gold highlights, honey midtones, soft violet shadows).
    case goldenHour
    /// Quiet colors on cream paper, for drawn pictures.
    case storybook

    public var shaderCode: UInt32 {
        switch self {
        case .neutral: return 0
        case .kodak2383: return 1
        case .bleachBypass: return 2
        case .cyberNoir: return 3
        case .vintageSepia: return 4
        case .fujiVelvia: return 5
        case .moonlightTeal: return 6
        case .goldenHour: return 7
        case .storybook: return 8
        }
    }

    public var displayName: String {
        switch self {
        case .neutral: return "Neutral"
        case .kodak2383: return "Kodak 2383"
        case .bleachBypass: return "Bleach Bypass"
        case .cyberNoir: return "Cyber Noir"
        case .vintageSepia: return "Vintage Sepia"
        case .fujiVelvia: return "Fuji Velvia 50"
        case .moonlightTeal: return "Moonlight Teal"
        case .goldenHour: return "Golden Hour"
        case .storybook: return "Storybook"
        }
    }
}

/// Real-time & offline cinematic post-processing parameters (V1.8 / V4.2 / V5.1).
/// Default values are disabled/neutral so v1.0–v1.7 deterministic calibration renders remain bit-for-bit identical.
public struct PostProcessSettings: Sendable, Hashable, Codable {
    public var ssaoEnabled: Bool
    public var ssaoIntensity: Double
    public var ssaoRadius: Double
    /// Darkened corners take only light of the surroundings. Sun, lamps and glow stay bright. Off darkens all light alike, as projects
    /// did that were saved with the effect on before this existed.
    public var ssaoSurroundingsOnly: Bool
    public var bloomEnabled: Bool
    public var bloomThreshold: Double
    public var bloomIntensity: Double
    /// How far the glow reaches, as a share of the picture's height. 0 is a narrow glow of a few pixels.
    public var bloomSpread: Double
    public var fxaaEnabled: Bool
    public var vignetteIntensity: Double
    /// V4.2 Active cinema view transform (default `.aces`).
    public var toneMapper: ToneMapperMode
    /// V4.6 Cinema anamorphic horizontal streak glare off ultra-bright HDR highlights [0..1] (default 0.0).
    public var anamorphicGlare: Double
    /// V4.6 Subtle optical lateral chromatic aberration toward frame edges [0..1] (default 0.0).
    public var chromaticAberration: Double
    /// V5.1 Cinema color grading film look LUT (default `.neutral`).
    public var colorLook: ColorGradeLook
    /// V5.1 Subtle 35mm photographic emulsion luminance grain [0..1] (default 0.0).
    public var filmGrain: Double

    public init(
        ssaoEnabled: Bool = false,
        ssaoIntensity: Double = 0.65,
        ssaoRadius: Double = 0.45,
        ssaoSurroundingsOnly: Bool = true,
        bloomEnabled: Bool = false,
        bloomThreshold: Double = 1.0,
        bloomIntensity: Double = 0.28,
        bloomSpread: Double = 0.0,
        fxaaEnabled: Bool = false,
        vignetteIntensity: Double = 0.0,
        toneMapper: ToneMapperMode = .aces,
        anamorphicGlare: Double = 0.0,
        chromaticAberration: Double = 0.0,
        colorLook: ColorGradeLook = .neutral,
        filmGrain: Double = 0.0
    ) {
        self.ssaoEnabled = ssaoEnabled
        self.ssaoIntensity = max(0.0, min(2.0, ssaoIntensity))
        self.ssaoRadius = max(0.05, min(4.0, ssaoRadius))
        self.ssaoSurroundingsOnly = ssaoSurroundingsOnly
        self.bloomEnabled = bloomEnabled
        self.bloomThreshold = max(0.1, min(10.0, bloomThreshold))
        self.bloomIntensity = max(0.0, min(2.0, bloomIntensity))
        self.bloomSpread = max(0.0, min(0.5, bloomSpread))
        self.fxaaEnabled = fxaaEnabled
        self.vignetteIntensity = max(0.0, min(1.0, vignetteIntensity))
        self.toneMapper = toneMapper
        self.anamorphicGlare = max(0.0, min(1.0, anamorphicGlare))
        self.chromaticAberration = max(0.0, min(1.0, chromaticAberration))
        self.colorLook = colorLook
        self.filmGrain = max(0.0, min(1.0, filmGrain))
    }

    private enum CodingKeys: String, CodingKey {
        case ssaoEnabled, ssaoIntensity, ssaoRadius, ssaoSurroundingsOnly, bloomEnabled, bloomThreshold, bloomIntensity, bloomSpread
        case fxaaEnabled, vignetteIntensity, toneMapper, anamorphicGlare, chromaticAberration
        case colorLook, filmGrain
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ssaoEnabled = try c.decodeIfPresent(Bool.self, forKey: .ssaoEnabled) ?? false
        ssaoIntensity = try c.decodeIfPresent(Double.self, forKey: .ssaoIntensity) ?? 0.65
        ssaoRadius = try c.decodeIfPresent(Double.self, forKey: .ssaoRadius) ?? 0.45
        ssaoSurroundingsOnly = try c.decodeIfPresent(Bool.self, forKey: .ssaoSurroundingsOnly) ?? !ssaoEnabled
        bloomEnabled = try c.decodeIfPresent(Bool.self, forKey: .bloomEnabled) ?? false
        bloomThreshold = try c.decodeIfPresent(Double.self, forKey: .bloomThreshold) ?? 1.0
        bloomIntensity = try c.decodeIfPresent(Double.self, forKey: .bloomIntensity) ?? 0.28
        bloomSpread = max(0.0, min(0.5, try c.decodeIfPresent(Double.self, forKey: .bloomSpread) ?? 0.0))
        fxaaEnabled = try c.decodeIfPresent(Bool.self, forKey: .fxaaEnabled) ?? false
        vignetteIntensity = try c.decodeIfPresent(Double.self, forKey: .vignetteIntensity) ?? 0.0
        toneMapper = try c.decodeIfPresent(ToneMapperMode.self, forKey: .toneMapper) ?? .aces
        anamorphicGlare = max(0.0, min(1.0, try c.decodeIfPresent(Double.self, forKey: .anamorphicGlare) ?? 0.0))
        chromaticAberration = max(0.0, min(1.0, try c.decodeIfPresent(Double.self, forKey: .chromaticAberration) ?? 0.0))
        colorLook = try c.decodeIfPresent(ColorGradeLook.self, forKey: .colorLook) ?? .neutral
        filmGrain = max(0.0, min(1.0, try c.decodeIfPresent(Double.self, forKey: .filmGrain) ?? 0.0))
    }

    /// What every new project starts with: a gentle glow around what is brighter than white.
    /// Darker corners cost too much in the scene's own light until they are drawn faster. A wide glow costs more than it shows.
    public static let newScene = PostProcessSettings(bloomEnabled: true, bloomThreshold: 1.6, bloomIntensity: 0.12)

    /// Whether corners, glow and edges are still those of a new project. Color and film looks do not count.
    public var hasNewSceneLight: Bool {
        let new = Self.newScene
        return ssaoEnabled == new.ssaoEnabled && ssaoIntensity == new.ssaoIntensity && ssaoRadius == new.ssaoRadius && ssaoSurroundingsOnly == new.ssaoSurroundingsOnly
            && bloomEnabled == new.bloomEnabled && bloomThreshold == new.bloomThreshold && bloomIntensity == new.bloomIntensity && bloomSpread == new.bloomSpread
            && vignetteIntensity == new.vignetteIntensity
    }

    public static let studioCinema = PostProcessSettings(
        ssaoEnabled: true,
        ssaoIntensity: 0.75,
        ssaoRadius: 0.5,
        bloomEnabled: true,
        bloomThreshold: 1.0,
        bloomIntensity: 0.32,
        fxaaEnabled: true,
        vignetteIntensity: 0.14,
        toneMapper: .aces,
        anamorphicGlare: 0.0,
        chromaticAberration: 0.0,
        colorLook: .neutral,
        filmGrain: 0.0
    )

    public var isActive: Bool {
        ssaoEnabled || bloomEnabled || fxaaEnabled || vignetteIntensity > 1e-5 || toneMapper != .aces || anamorphicGlare > 1e-5 || chromaticAberration > 1e-5 || colorLook != .neutral || filmGrain > 1e-5
    }
}

/// Physically-based analytical exponential height fog and atmospheric haze shared
/// identically across both the Real-Time Metal Viewport and Hardware Metal Path Tracer 2.0.
public struct AtmosphereSettings: Sendable, Hashable, Codable {
    /// Linear volumetric extinction density in m⁻¹ (0.0 disables atmospheric fog).
    public var fogDensity: Double
    /// Linear RGB in-scattering haze color.
    public var fogColor: SIMD3<Double>
    /// Exponential vertical falloff in m⁻¹ (higher values hug low ground/water).
    public var fogHeightFalloff: Double
    /// World-space Y altitude (meters) where fog density peaks.
    public var fogBaseHeight: Double
    /// Distance (meters) from the camera before atmospheric attenuation starts.
    public var fogStartDistance: Double
    /// Upper cap on fog opacity in [0, 1].
    public var fogMaxOpacity: Double

    public init(
        fogDensity: Double = 0.0,
        fogColor: SIMD3<Double> = SIMD3<Double>(0.55, 0.65, 0.78),
        fogHeightFalloff: Double = 0.30,
        fogBaseHeight: Double = 0.0,
        fogStartDistance: Double = 0.5,
        fogMaxOpacity: Double = 0.88
    ) {
        self.fogDensity = max(0.0, fogDensity)
        self.fogColor = fogColor
        self.fogHeightFalloff = max(0.0, fogHeightFalloff)
        self.fogBaseHeight = fogBaseHeight
        self.fogStartDistance = max(0.0, fogStartDistance)
        self.fogMaxOpacity = min(max(fogMaxOpacity, 0.0), 1.0)
    }

    public var isActive: Bool {
        fogDensity > 1e-6 && fogMaxOpacity > 1e-6
    }

    public static let clear = AtmosphereSettings()

    public static let goldenMist = AtmosphereSettings(
        fogDensity: 0.055,
        fogColor: SIMD3<Double>(0.90, 0.58, 0.30),
        fogHeightFalloff: 0.42,
        fogBaseHeight: 0.15,
        fogStartDistance: 0.8,
        fogMaxOpacity: 0.86
    )

    public static let blueHourHaze = AtmosphereSettings(
        fogDensity: 0.050,
        fogColor: SIMD3<Double>(0.20, 0.32, 0.52),
        fogHeightFalloff: 0.35,
        fogBaseHeight: 0.20,
        fogStartDistance: 0.8,
        fogMaxOpacity: 0.88
    )

    public static let alpineFog = AtmosphereSettings(
        fogDensity: 0.032,
        fogColor: SIMD3<Double>(0.68, 0.78, 0.88),
        fogHeightFalloff: 0.22,
        fogBaseHeight: 0.0,
        fogStartDistance: 1.5,
        fogMaxOpacity: 0.82
    )
}

public struct EnvironmentSettings: Sendable, Hashable, Codable {
    public var preset: EnvironmentPreset
    /// Linear RGB background color.
    public var backgroundColor: SIMD3<Double>
    /// Exposure compensation in stops (EV).
    public var exposureStops: Double
    public var ambientIntensity: Double
    /// Non-destructive studio preview override preserving authored lighting setup.
    public var studioPreviewOverride: Bool
    /// Optional equirectangular HDRI environment image resource.
    public var hdriImageID: ImageID?
    /// Azimuth rotation of the HDRI dome in degrees.
    public var hdriRotationDegrees: Double
    /// Background blur factor in [0, 1] for HDRI skybox display.
    public var hdriBackgroundBlur: Double
    /// Whether the HDRI dome is rendered as the visible background skybox.
    public var hdriVisibleInBackground: Bool
    /// Real-time & look-dev post-processing stack (SSAO, HDR Bloom, FXAA, Vignette).
    public var postProcess: PostProcessSettings
    /// Physically-based analytical height fog & atmospheric haze (V2.9).
    public var atmosphere: AtmosphereSettings
    /// A calculated sky with its sun. Replaces the preset and the picture while it is set.
    public var sunSky: SunSky?
    /// Northern lights as gentle as at night, so that their colors stay rich and the stars show. Skies chosen before this existed are
    /// about ten times as bright and stay so.
    public var softAurora: Bool
    /// How clearly ripples draw lines of sunlight on what lies under water, from 0 to 1. New scenes start with 1.
    /// Projects from before this existed have 0 and look as they did.
    public var waterLight: Double
    /// Final pictures get all the light of a sun in the sky, with less grain. New scenes have it. Projects from before lost
    /// a part of that light and keep their look.
    public var fullSkyLight: Bool
    /// How clearly the sun draws beams in haze and fog, and things throw shadows into it, from 0 to 1. New scenes start with 1.
    /// Projects from before this existed have 0 and look as they did.
    public var sunShafts: Double
    /// Rain or snow. Nil in fair weather.
    public var weather: WeatherSettings?

    public init(
        preset: EnvironmentPreset = .studio,
        backgroundColor: SIMD3<Double> = SIMD3<Double>(0.12, 0.125, 0.135),
        exposureStops: Double = 0.0,
        ambientIntensity: Double = 0.35,
        studioPreviewOverride: Bool = false,
        hdriImageID: ImageID? = nil,
        hdriRotationDegrees: Double = 0.0,
        hdriBackgroundBlur: Double = 0.15,
        hdriVisibleInBackground: Bool = false,
        postProcess: PostProcessSettings = PostProcessSettings(),
        atmosphere: AtmosphereSettings = AtmosphereSettings(),
        sunSky: SunSky? = nil,
        softAurora: Bool = false,
        waterLight: Double = 0,
        fullSkyLight: Bool = false,
        sunShafts: Double = 0,
        weather: WeatherSettings? = nil
    ) {
        self.sunShafts = sunShafts
        self.weather = weather
        self.waterLight = waterLight
        self.sunSky = sunSky
        self.softAurora = softAurora
        self.fullSkyLight = fullSkyLight
        self.preset = preset
        self.backgroundColor = backgroundColor
        self.exposureStops = exposureStops
        self.ambientIntensity = ambientIntensity
        self.studioPreviewOverride = studioPreviewOverride
        self.hdriImageID = hdriImageID
        self.hdriRotationDegrees = hdriRotationDegrees
        self.hdriBackgroundBlur = hdriBackgroundBlur
        self.hdriVisibleInBackground = hdriVisibleInBackground
        self.postProcess = postProcess
        self.atmosphere = atmosphere
    }

    private enum CodingKeys: String, CodingKey {
        case preset, backgroundColor, exposureStops, ambientIntensity, studioPreviewOverride
        case hdriImageID, hdriRotationDegrees, hdriBackgroundBlur, hdriVisibleInBackground
        case postProcess, atmosphere, sunSky, softAurora, waterLight, fullSkyLight, sunShafts, weather
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preset = try c.decode(EnvironmentPreset.self, forKey: .preset)
        backgroundColor = try c.decode(SIMD3<Double>.self, forKey: .backgroundColor)
        exposureStops = try c.decode(Double.self, forKey: .exposureStops)
        ambientIntensity = try c.decode(Double.self, forKey: .ambientIntensity)
        studioPreviewOverride = try c.decode(Bool.self, forKey: .studioPreviewOverride)
        hdriImageID = try c.decodeIfPresent(ImageID.self, forKey: .hdriImageID)
        hdriRotationDegrees = try c.decodeIfPresent(Double.self, forKey: .hdriRotationDegrees) ?? 0.0
        hdriBackgroundBlur = try c.decodeIfPresent(Double.self, forKey: .hdriBackgroundBlur) ?? 0.15
        hdriVisibleInBackground = try c.decodeIfPresent(Bool.self, forKey: .hdriVisibleInBackground) ?? false
        postProcess = try c.decodeIfPresent(PostProcessSettings.self, forKey: .postProcess) ?? PostProcessSettings()
        atmosphere = try c.decodeIfPresent(AtmosphereSettings.self, forKey: .atmosphere) ?? AtmosphereSettings()
        sunSky = try c.decodeIfPresent(SunSky.self, forKey: .sunSky)
        softAurora = try c.decodeIfPresent(Bool.self, forKey: .softAurora) ?? false
        waterLight = try c.decodeIfPresent(Double.self, forKey: .waterLight) ?? 0
        fullSkyLight = try c.decodeIfPresent(Bool.self, forKey: .fullSkyLight) ?? false
        sunShafts = try c.decodeIfPresent(Double.self, forKey: .sunShafts) ?? 0
        weather = try c.decodeIfPresent(WeatherSettings.self, forKey: .weather)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(preset, forKey: .preset)
        try c.encode(backgroundColor, forKey: .backgroundColor)
        try c.encode(exposureStops, forKey: .exposureStops)
        try c.encode(ambientIntensity, forKey: .ambientIntensity)
        try c.encode(studioPreviewOverride, forKey: .studioPreviewOverride)
        try c.encodeIfPresent(hdriImageID, forKey: .hdriImageID)
        try c.encode(hdriRotationDegrees, forKey: .hdriRotationDegrees)
        try c.encode(hdriBackgroundBlur, forKey: .hdriBackgroundBlur)
        try c.encode(hdriVisibleInBackground, forKey: .hdriVisibleInBackground)
        if postProcess != PostProcessSettings() {
            try c.encode(postProcess, forKey: .postProcess)
        }
        if atmosphere != AtmosphereSettings() {
            try c.encode(atmosphere, forKey: .atmosphere)
        }
        try c.encodeIfPresent(sunSky, forKey: .sunSky)
        if softAurora { try c.encode(true, forKey: .softAurora) }
        if waterLight != 0 { try c.encode(waterLight, forKey: .waterLight) }
        if fullSkyLight { try c.encode(true, forKey: .fullSkyLight) }
        if sunShafts != 0 { try c.encode(sunShafts, forKey: .sunShafts) }
        try c.encodeIfPresent(weather, forKey: .weather)
    }
}

public enum MovieOutputFormat: String, CaseIterable, Codable, Sendable, Hashable {
    case pngSequence
    case mp4H264
    case mp4HEVC
    case proRes422
    case proRes4444

    public var fileExtension: String {
        switch self {
        case .pngSequence: return "png"
        case .mp4H264, .mp4HEVC: return "mp4"
        case .proRes422, .proRes4444: return "mov"
        }
    }

    public var displayName: String {
        switch self {
        case .pngSequence: return "PNG Sequence"
        case .mp4H264: return "MP4 (H.264)"
        case .mp4HEVC: return "MP4 (HEVC / H.265)"
        case .proRes422: return "QuickTime (Apple ProRes 422)"
        case .proRes4444: return "QuickTime (Apple ProRes 4444 + Alpha)"
        }
    }
}

/// A file name and a format that do not belong together.
public struct FileEndingError: Error, Equatable, Sendable, LocalizedError {
    public let message, suggestion: String
    public var errorDescription: String? { message }
}

extension MovieOutputFormat {
    /// Endings of pictures and movies that MacPoly does not render to. Any other unknown ending may be part of a name, such as "Shot.v2".
    private static let foreignEndings: Set<String> = [
        "jpg", "jpeg", "heic", "heif", "webp", "gif", "bmp", "tga", "tif", "tiff", "exr", "hdr", "dng", "psd",
        "avi", "mkv", "webm", "m4v", "mpg", "mpeg", "wmv", "flv", "3gp", "ogv"
    ]

    /// The format for this file: the one asked for, or else the one its ending stands for. Nil when neither says anything.
    public static func chosen(_ asked: Self?, for path: String, among allowed: [Self] = allCases) throws(FileEndingError) -> Self? {
        let ending = (path as NSString).pathExtension.lowercased()
        let usual: [Self] = [.pngSequence, .mp4H264, .proRes422, .mp4HEVC, .proRes4444]
        let endings = usual.filter(allowed.contains).map(\.fileExtension).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let list = endings.map { ".\($0)" }.joined(separator: " or ")
        guard let named = usual.first(where: { $0.fileExtension == ending }) else {
            guard foreignEndings.contains(ending) else { return asked }
            throw FileEndingError(message: "MacPoly cannot render to a .\(ending) file.", suggestion: "End the file name in \(asked.map { ".\($0.fileExtension)" } ?? list).")
        }
        if let asked {
            guard asked.fileExtension == ending else {
                if asked == .pngSequence {
                    throw FileEndingError(message: "The file name ends in .\(ending), but PNG was asked for.",
                                          suggestion: "Use a .png file or a folder, or leave out the format to go by the file name.")
                }
                throw FileEndingError(message: "The file name ends in .\(ending), but \(asked.displayName) is written as .\(asked.fileExtension).",
                                      suggestion: "End the file name in .\(asked.fileExtension), or leave out the format to go by the file name.")
            }
            return asked
        }
        guard allowed.contains(named) else {
            throw FileEndingError(message: "The file name ends in .\(ending), but this makes a \(list) file.", suggestion: "End the file name in \(list).")
        }
        return named
    }
}

public enum RenderEngineKind: String, CaseIterable, Codable, Sendable, Hashable {
    case raster
    case pathTracer

    public var displayName: String {
        switch self {
        case .raster: return "Metal Raster (Real-Time)"
        case .pathTracer: return "Metal Path Tracer (Ray Traced)"
        }
    }
}

public struct PathTracerSettings: Sendable, Hashable, Codable {
    public var samplesPerPixel: Int
    public var maxBounces: Int
    public var enableDenoiser: Bool
    /// Thin-lens aperture f-stop (0 = sharp pinhole; e.g. 2.8 = shallow DoF).
    public var apertureFStop: Double
    public var focusDistance: Double
    public var enableAOVExport: Bool
    /// Shutter fraction in [0, 1] for camera motion blur (0 = off, 0.5 = 180° cinema shutter).
    public var motionBlurShutter: Double
    /// Uses the f-stop above even when the camera has its own. Zero keeps everything sharp.
    public var overridesCameraFStop: Bool
    /// Uses the focus distance above even when the camera has its own.
    public var overridesCameraFocusDistance: Bool
    /// Whether the finished picture has the glow of the scene's look, when the scene has one.
    public var sceneGlow: Bool
    /// The most light a single bounce may add to a picture, in multiples of white. Rare paths, such as sunlight that polished metal throws
    /// on a wall, otherwise leave stray bright dots. Lights, fire and the surfaces the camera sees directly stay as bright as they are.
    /// Zero sets no limit.
    public var bounceLimit: Double
    /// The largest limit that can be set.
    public static let maxBounceLimit = 1000.0
    /// What the switch in the app sets.
    public static let usualBounceLimit = 2.0

    public init(
        samplesPerPixel: Int = 32,
        maxBounces: Int = 6,
        enableDenoiser: Bool = true,
        apertureFStop: Double = 0.0,
        focusDistance: Double = 6.0,
        enableAOVExport: Bool = false,
        motionBlurShutter: Double = 0.0,
        overridesCameraFStop: Bool = false,
        overridesCameraFocusDistance: Bool = false,
        sceneGlow: Bool = true,
        bounceLimit: Double = 0
    ) {
        self.samplesPerPixel = max(1, min(4096, samplesPerPixel))
        self.maxBounces = max(1, min(16, maxBounces))
        self.enableDenoiser = enableDenoiser
        self.apertureFStop = max(0.0, apertureFStop)
        self.focusDistance = max(0.05, focusDistance)
        self.enableAOVExport = enableAOVExport
        self.motionBlurShutter = max(0.0, min(1.0, motionBlurShutter))
        self.overridesCameraFStop = overridesCameraFStop
        self.overridesCameraFocusDistance = overridesCameraFocusDistance
        self.sceneGlow = sceneGlow
        self.bounceLimit = max(0, min(Self.maxBounceLimit, bounceLimit))
    }

    private enum CodingKeys: String, CodingKey {
        case samplesPerPixel, maxBounces, enableDenoiser, apertureFStop, focusDistance, enableAOVExport, motionBlurShutter
        case overridesCameraFStop, overridesCameraFocusDistance, sceneGlow, bounceLimit
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        samplesPerPixel = max(1, min(4096, try c.decodeIfPresent(Int.self, forKey: .samplesPerPixel) ?? 32))
        maxBounces = max(1, min(16, try c.decodeIfPresent(Int.self, forKey: .maxBounces) ?? 6))
        enableDenoiser = try c.decodeIfPresent(Bool.self, forKey: .enableDenoiser) ?? true
        apertureFStop = max(0.0, try c.decodeIfPresent(Double.self, forKey: .apertureFStop) ?? 0.0)
        focusDistance = max(0.05, try c.decodeIfPresent(Double.self, forKey: .focusDistance) ?? 6.0)
        enableAOVExport = try c.decodeIfPresent(Bool.self, forKey: .enableAOVExport) ?? false
        motionBlurShutter = max(0.0, min(1.0, try c.decodeIfPresent(Double.self, forKey: .motionBlurShutter) ?? 0.0))
        overridesCameraFStop = try c.decodeIfPresent(Bool.self, forKey: .overridesCameraFStop) ?? false
        overridesCameraFocusDistance = try c.decodeIfPresent(Bool.self, forKey: .overridesCameraFocusDistance) ?? false
        sceneGlow = try c.decodeIfPresent(Bool.self, forKey: .sceneGlow) ?? true
        bounceLimit = max(0, min(Self.maxBounceLimit, try c.decodeIfPresent(Double.self, forKey: .bounceLimit) ?? 0))
    }

    /// Leaves the overrides, glow and bounce limit out unless they were changed, so stored checkpoints and render keys stay valid.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(samplesPerPixel, forKey: .samplesPerPixel)
        try c.encode(maxBounces, forKey: .maxBounces)
        try c.encode(enableDenoiser, forKey: .enableDenoiser)
        try c.encode(apertureFStop, forKey: .apertureFStop)
        try c.encode(focusDistance, forKey: .focusDistance)
        try c.encode(enableAOVExport, forKey: .enableAOVExport)
        try c.encode(motionBlurShutter, forKey: .motionBlurShutter)
        if overridesCameraFStop { try c.encode(true, forKey: .overridesCameraFStop) }
        if overridesCameraFocusDistance { try c.encode(true, forKey: .overridesCameraFocusDistance) }
        if !sceneGlow { try c.encode(false, forKey: .sceneGlow) }
        if bounceLimit > 0 { try c.encode(bounceLimit, forKey: .bounceLimit) }
    }
}

public struct RenderSettings: Sendable, Hashable, Codable {
    public static let minDimension: Int = 16
    /// The largest side of movies, image sequences and quick pictures.
    public static let maxDimension: Int = 4096
    /// The largest side of a single realistic picture, which is rendered in tiles.
    public static let maxLargeDimension: Int = 16384

    public var width: Int
    public var height: Int
    /// Spatial sampling count: 1 or 4 (`REND-02`).
    public var samplesPerPixel: Int
    public var transparentBackground: Bool
    public var activeCameraID: ObjectID?
    public var activeClipID: ClipID?
    /// Saved Realistic settings. Nil in projects that never changed them.
    public var realistic: PathTracerSettings?
    /// Whether the app renders a scene without lights of its own in the light of the view. Nil in projects that never chose.
    /// The command line and agents name a light themselves.
    public var viewLight: Bool?

    public init(
        width: Int = 1920,
        height: Int = 1080,
        samplesPerPixel: Int = 4,
        transparentBackground: Bool = false,
        activeCameraID: ObjectID? = nil,
        activeClipID: ClipID? = nil,
        realistic: PathTracerSettings? = nil,
        viewLight: Bool? = nil
    ) {
        self.width = width
        self.height = height
        self.samplesPerPixel = samplesPerPixel
        self.transparentBackground = transparentBackground
        self.activeCameraID = activeCameraID
        self.activeClipID = activeClipID
        self.realistic = realistic
        self.viewLight = viewLight
    }

    /// The settings a Realistic picture uses when the caller chooses only some of them.
    /// The app, the command line and MCP all start from the values saved in the project.
    /// A chosen f-stop or focus distance also wins over the camera's own.
    public func pathTracing(samples: Int? = nil, bounces: Int? = nil, denoise: Bool? = nil, fStop: Double? = nil,
                            focusDistance: Double? = nil, glow: Bool? = nil, bounceLimit: Double? = nil) -> PathTracerSettings {
        let saved = realistic ?? PathTracerSettings()
        return PathTracerSettings(samplesPerPixel: samples ?? saved.samplesPerPixel, maxBounces: bounces ?? saved.maxBounces,
                                  enableDenoiser: denoise ?? saved.enableDenoiser, apertureFStop: fStop ?? saved.apertureFStop,
                                  focusDistance: focusDistance ?? saved.focusDistance, enableAOVExport: saved.enableAOVExport,
                                  motionBlurShutter: saved.motionBlurShutter, overridesCameraFStop: fStop != nil,
                                  overridesCameraFocusDistance: focusDistance != nil, sceneGlow: glow ?? saved.sceneGlow,
                                  bounceLimit: bounceLimit ?? saved.bounceLimit)
    }

    public var aspectRatio: Double {
        Double(max(width, 1)) / Double(max(height, 1))
    }

    /// Whether only a single realistic picture can have this size.
    public var isLarge: Bool { max(width, height) > Self.maxDimension }

    public func validate() throws {
        guard (Self.minDimension...Self.maxLargeDimension).contains(width) else {
            throw PolyCoreError.invalidOperation("Render width \(width) must be between \(Self.minDimension) and \(Self.maxLargeDimension).")
        }
        guard (Self.minDimension...Self.maxLargeDimension).contains(height) else {
            throw PolyCoreError.invalidOperation("Render height \(height) must be between \(Self.minDimension) and \(Self.maxLargeDimension).")
        }
        guard samplesPerPixel == 1 || samplesPerPixel == 4 else {
            throw PolyCoreError.invalidOperation("Samples per pixel must be 1 or 4 (got \(samplesPerPixel)).")
        }
    }

    public static let hd1080 = RenderSettings(width: 1920, height: 1080, samplesPerPixel: 4)
    public static let uhd4K = RenderSettings(width: 3840, height: 2160, samplesPerPixel: 4)
}
