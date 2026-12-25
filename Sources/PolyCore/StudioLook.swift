import Foundation
import simd

/// One click looks for the whole scene: a sky, its brightness, the air and the finish of the picture.
public enum StudioLook: String, CaseIterable, Sendable {
    case mediterraneanSunset, cyberNoir, nordicForest, marsFrontier, palaceCandlelight, studioClean
}

public extension EnvironmentSettings {
    /// This look in place of the current sky, a calculated one included. A picture of their own stays.
    func with(_ look: StudioLook) -> EnvironmentSettings {
        var next = self
        next.sunSky = nil
        var pp = postProcess
        let atm: AtmosphereSettings
        pp.toneMapper = .agx
        pp.ssaoEnabled = true
        pp.bloomEnabled = true
        pp.fxaaEnabled = true
        switch look {
        case .mediterraneanSunset:
            next.preset = .sunset; next.exposureStops = -0.25; next.ambientIntensity = 0.36; next.hdriVisibleInBackground = true
            pp.colorLook = .goldenHour; pp.filmGrain = 0.10; pp.anamorphicGlare = 0.44; pp.chromaticAberration = 0.08; pp.vignetteIntensity = 0.22
            atm = AtmosphereSettings(fogDensity: 0.008, fogColor: SIMD3(0.86, 0.56, 0.34), fogHeightFalloff: 0.09, fogBaseHeight: 2.0, fogStartDistance: 12.0, fogMaxOpacity: 0.46)
        case .cyberNoir:
            next.preset = .cosmicNebula; next.exposureStops = -0.50; next.ambientIntensity = 0.08; next.hdriVisibleInBackground = true
            pp.colorLook = .cyberNoir; pp.filmGrain = 0.14; pp.anamorphicGlare = 0.52; pp.chromaticAberration = 0.14; pp.vignetteIntensity = 0.30
            atm = AtmosphereSettings(fogDensity: 0.014, fogColor: SIMD3(0.05, 0.09, 0.18), fogHeightFalloff: 0.10, fogBaseHeight: 1.8, fogStartDistance: 8.0, fogMaxOpacity: 0.58)
        case .nordicForest:
            next.preset = .emeraldForest; next.exposureStops = -0.28; next.ambientIntensity = 0.36; next.hdriVisibleInBackground = true
            pp.colorLook = .fujiVelvia; pp.filmGrain = 0.10; pp.anamorphicGlare = 0.34; pp.chromaticAberration = 0.08; pp.vignetteIntensity = 0.22
            atm = AtmosphereSettings(fogDensity: 0.010, fogColor: SIMD3(0.30, 0.42, 0.38), fogHeightFalloff: 0.09, fogBaseHeight: 2.2, fogStartDistance: 12.0, fogMaxOpacity: 0.48)
        case .marsFrontier:
            next.preset = .marsDustSky; next.exposureStops = -0.45; next.ambientIntensity = 0.30; next.hdriVisibleInBackground = true
            pp.colorLook = .kodak2383; pp.filmGrain = 0.12; pp.anamorphicGlare = 0.38; pp.chromaticAberration = 0.10; pp.vignetteIntensity = 0.26
            atm = AtmosphereSettings(fogDensity: 0.011, fogColor: SIMD3(0.58, 0.24, 0.11), fogHeightFalloff: 0.08, fogBaseHeight: 2.4, fogStartDistance: 9.5, fogMaxOpacity: 0.54)
        case .palaceCandlelight:
            next.preset = .studio; next.exposureStops = -0.22; next.ambientIntensity = 0.10; next.hdriVisibleInBackground = false
            pp.colorLook = .kodak2383; pp.filmGrain = 0.12; pp.anamorphicGlare = 0.48; pp.chromaticAberration = 0.10; pp.vignetteIntensity = 0.28
            atm = AtmosphereSettings()
        case .studioClean:
            next.preset = .studio; next.exposureStops = 0.0; next.ambientIntensity = 0.45; next.hdriVisibleInBackground = false
            pp.toneMapper = .neutral; pp.colorLook = .neutral; pp.filmGrain = 0.0; pp.anamorphicGlare = 0.0; pp.chromaticAberration = 0.0; pp.vignetteIntensity = 0.12
            atm = AtmosphereSettings()
        }
        next.postProcess = pp
        next.atmosphere = atm
        return next
    }
}
