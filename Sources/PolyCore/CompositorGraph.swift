import Foundation
import simd

// MARK: - V9.5 Blender Parity: Post-Render Node Compositor Model

public enum CompositorNodeKind: Sendable, Hashable, Codable {
    /// 3-Way ASC-CDL Color Balance (Lift shadows, Gamma midtones, Gain highlights).
    case colorBalance(lift: SIMD3<Double>, gamma: SIMD3<Double>, gain: SIMD3<Double>)
    /// HSV Hue shift (degrees), Saturation multiplier, Value/Brightness multiplier.
    case hueSaturation(hueDegrees: Double, saturation: Double, value: Double)
    /// Bright-pass separable Gaussian Glare / Bloom glow.
    case glareBloom(threshold: Double, intensity: Double, radius: Int)
    /// 3x3 Unsharp-Mask optical Sharpen.
    case sharpen(intensity: Double)
    /// Radial Barrel Distortion + Chromatic Dispersion fringing.
    case lensDistortion(barrel: Double, dispersion: Double)
    /// Smooth optical edge Vignette.
    case vignette(intensity: Double, softness: Double)
    /// Photographic Exposure (EV stops) & S-Curve Contrast.
    case exposureContrast(exposureEV: Double, contrast: Double)

    public var displayName: String {
        switch self {
        case .colorBalance: return "Color Balance (L/G/G)"
        case .hueSaturation: return "Hue / Saturation"
        case .glareBloom: return "Glare / Bloom"
        case .sharpen: return "Sharpen"
        case .lensDistortion: return "Lens Distortion"
        case .vignette: return "Optical Vignette"
        case .exposureContrast: return "Exposure / Contrast"
        }
    }

    public var schemaName: String {
        switch self {
        case .colorBalance: return "colorBalance"
        case .hueSaturation: return "hueSaturation"
        case .glareBloom: return "glareBloom"
        case .sharpen: return "sharpen"
        case .lensDistortion: return "lensDistortion"
        case .vignette: return "vignette"
        case .exposureContrast: return "exposureContrast"
        }
    }
}

public struct CompositorNode: Sendable, Hashable, Codable, Identifiable {
    public let id: UUID
    public var name: String
    public var enabled: Bool
    public var kind: CompositorNodeKind

    public init(id: UUID = UUID(), name: String? = nil, enabled: Bool = true, kind: CompositorNodeKind) {
        self.id = id
        self.name = name ?? kind.displayName
        self.enabled = enabled
        self.kind = kind
    }
}

public struct CompositorPipeline: Sendable, Hashable, Codable {
    public var enabled: Bool
    public var nodes: [CompositorNode]

    public init(enabled: Bool = true, nodes: [CompositorNode] = []) {
        self.enabled = enabled
        self.nodes = nodes
    }

    public static var studioDefault: CompositorPipeline {
        CompositorPipeline(enabled: true, nodes: [
            CompositorNode(kind: .exposureContrast(exposureEV: 0.05, contrast: 1.06)),
            CompositorNode(kind: .colorBalance(
                lift: SIMD3(0.0, 0.0, 0.0),
                gamma: SIMD3(1.0, 1.0, 1.0),
                gain: SIMD3(1.0, 1.0, 1.0)
            )),
            CompositorNode(kind: .glareBloom(threshold: 0.78, intensity: 0.25, radius: 6)),
            CompositorNode(kind: .sharpen(intensity: 0.18)),
            CompositorNode(kind: .vignette(intensity: 0.16, softness: 0.55))
        ])
    }

    public static func preset(_ name: String) -> CompositorPipeline {
        switch name.lowercased() {
        case "tealorange", "cinema":
            return CompositorPipeline(enabled: true, nodes: [
                CompositorNode(kind: .colorBalance(
                    lift: SIMD3(-0.02, 0.01, 0.04),
                    gamma: SIMD3(1.02, 1.0, 0.96),
                    gain: SIMD3(1.08, 1.01, 0.90)
                )),
                CompositorNode(kind: .hueSaturation(hueDegrees: 0.0, saturation: 1.14, value: 1.0)),
                CompositorNode(kind: .glareBloom(threshold: 0.72, intensity: 0.32, radius: 8)),
                CompositorNode(kind: .lensDistortion(barrel: 0.015, dispersion: 0.008)),
                CompositorNode(kind: .vignette(intensity: 0.24, softness: 0.5))
            ])
        case "crisp", "architectural":
            return CompositorPipeline(enabled: true, nodes: [
                CompositorNode(kind: .exposureContrast(exposureEV: 0.12, contrast: 1.12)),
                CompositorNode(kind: .hueSaturation(hueDegrees: 0.0, saturation: 1.06, value: 1.0)),
                CompositorNode(kind: .sharpen(intensity: 0.35)),
                CompositorNode(kind: .vignette(intensity: 0.08, softness: 0.65))
            ])
        case "dreamy", "bloom":
            return CompositorPipeline(enabled: true, nodes: [
                CompositorNode(kind: .colorBalance(
                    lift: SIMD3(0.03, 0.01, 0.04),
                    gamma: SIMD3(1.04, 1.02, 1.05),
                    gain: SIMD3(1.06, 1.02, 1.08)
                )),
                CompositorNode(kind: .glareBloom(threshold: 0.58, intensity: 0.55, radius: 10)),
                CompositorNode(kind: .vignette(intensity: 0.20, softness: 0.6))
            ])
        case "noir":
            return CompositorPipeline(enabled: true, nodes: [
                CompositorNode(kind: .hueSaturation(hueDegrees: 0.0, saturation: 0.12, value: 1.0)),
                CompositorNode(kind: .exposureContrast(exposureEV: -0.05, contrast: 1.32)),
                CompositorNode(kind: .sharpen(intensity: 0.28)),
                CompositorNode(kind: .vignette(intensity: 0.38, softness: 0.45))
            ])
        default:
            return .studioDefault
        }
    }
}
