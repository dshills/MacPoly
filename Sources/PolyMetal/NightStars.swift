import Foundation
import PolyCore
import simd

/// Which stars belong to a sky. The shaders draw them for each pixel, because the sky's own picture is far too small for sharp stars.
enum NightStars {
    /// The number the shaders know this sky by. Zero has no stars.
    static func number(of preset: EnvironmentPreset) -> UInt32 {
        switch preset {
        case .auroraNight: 1
        case .cosmicNebula: 2
        case .marsDustSky: 3
        case .imperialTwilight: 4
        case .bioluminescentTwilight: 5
        default: 0
        }
    }

    /// The number of a calculated night sky: how far the night has come, and where its moon stands. A picture setting holds it as a
    /// Float, which counts in halves up to 2^23, so 22 bits and a mark fit.
    static func number(of sky: SunSky) -> UInt32 {
        let night = UInt32((sky.nightAmount * 31).rounded())
        guard night > 0 else { return 0 }
        let moon = sky.directionToMoon
        let height = UInt32((asin(min(1, max(0, moon.y))) / (.pi / 2) * 255).rounded())
        let turn = UInt32(((atan2(moon.x, -moon.z) / (2 * .pi) + 1) * 512).rounded()) & 511
        return 1 << 22 | night << 17 | height << 9 | turn
    }

    /// A sky from a file has whatever stars its picture holds. A calculated sky borrows a preset for its fill colors only.
    static func number(for environment: EnvironmentSettings, images: [ImageID: ImageResource]) -> UInt32 {
        if let sky = environment.sunSky { return number(of: sky) }
        if let image = environment.hdriImageID.flatMap({ images[$0] }), !image.isMissingOrCorrupt, !image.encodedBytes.isEmpty { return 0 }
        return number(of: environment.preset)
    }

    /// For the shaders, "the sky can be seen" and the number of its stars share one value: 0 is hidden, 1 has no stars, 2 the first kind.
    static func visible(_ isVisible: Bool, _ environment: EnvironmentSettings, images: [ImageID: ImageResource]) -> Float {
        isVisible ? 1 + Float(number(for: environment, images: images)) : 0
    }

    /// The angle one pixel covers in the middle of the picture.
    static func pixel(_ viewProjection: simd_float4x4, height: Float) -> Float {
        let up = SIMD3(viewProjection.columns.0.y, viewProjection.columns.1.y, viewProjection.columns.2.y)
        return 2 / (max(height, 1) * max(simd_length(up), 1e-6))
    }

    /// The function `nightStars`, for shaders that are compiled on their own.
    static let shader: String = text(in: ShaderSources.macPolyShadersMSL)

    static func text(in source: String) -> String {
        guard let start = source.range(of: "// ---- Night stars ----"), let end = source.range(of: "// ---- End of night stars ----") else { return "" }
        return String(source[start.lowerBound..<end.upperBound]) + "\n"
    }
}
