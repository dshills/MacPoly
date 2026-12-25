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

    /// A sky from a file has whatever stars its picture holds. A calculated sky borrows a preset for its fill colors only.
    static func number(for environment: EnvironmentSettings, images: [ImageID: ImageResource]) -> UInt32 {
        if environment.sunSky != nil { return 0 }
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
