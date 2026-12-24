import Foundation
import simd

/// How the canvas is lit and framed while working. Never saved in a project or used for a finished picture.
public enum StageLook: String, CaseIterable, Sendable, Codable {
    case gallery, goldenHour, showroom
}

/// The values of one look, in linear light.
public struct StageLight: Sendable, Equatable {
    /// A soft light panel that shows only in reflections and in the light from all around.
    public struct Panel: Sendable, Equatable {
        public var direction: SIMD3<Float>
        public var halfSize: SIMD2<Float>
        public var color: SIMD3<Float>
        public var softness: Float = 0.10
    }

    public var zenith: SIMD3<Float>
    public var horizon: SIMD3<Float>
    /// Extra light on the horizon toward the key light, such as the last glow of a sunset.
    public var glow: SIMD3<Float>
    public var ground: SIMD3<Float>
    /// Direction from the scene to the key light.
    public var toKey: SIMD3<Float>
    public var keyColor: SIMD3<Float>
    public var keyIntensity: Float
    public var ambient: Float
    /// Width of the shadow's edge for each meter between the object and the ground.
    public var shadowSoftness: Float
    public var shadowTint: SIMD3<Float>
    /// Strength of the pool of light on the ground, 0 for an even ground.
    public var pool: Float
    /// How much of the background shows as a sheen on the ground at a flat angle.
    public var sheen: Float
    public var panels: [Panel]

    public static func values(_ look: StageLook, dark: Bool) -> StageLight {
        func unit(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { simd_normalize(SIMD3(x, y, z)) }
        switch (look, dark) {
        case (.gallery, false):
            return StageLight(
                zenith: SIMD3(0.80, 0.79, 0.77), horizon: SIMD3(0.70, 0.67, 0.62), glow: SIMD3(0.10, 0.07, 0.03),
                ground: SIMD3(0.62, 0.58, 0.52), toKey: unit(-0.55, 0.78, 0.42), keyColor: SIMD3(1.0, 0.94, 0.85),
                keyIntensity: 2.7, ambient: 0.55, shadowSoftness: 0.22, shadowTint: SIMD3(0.40, 0.38, 0.42),
                pool: 0.35, sheen: 0.04,
                panels: [Panel(direction: unit(-0.70, 0.55, 0.45), halfSize: SIMD2(0.42, 0.62), color: SIMD3(4.6, 4.2, 3.7)),
                         Panel(direction: unit(0.10, 0.98, -0.15), halfSize: SIMD2(0.60, 0.40), color: SIMD3(1.8, 1.8, 1.8))])
        case (.gallery, true):
            return StageLight(
                zenith: SIMD3(0.012, 0.012, 0.014), horizon: SIMD3(0.040, 0.037, 0.035), glow: SIMD3(0.030, 0.018, 0.008),
                ground: SIMD3(0.075, 0.068, 0.062), toKey: unit(-0.35, 0.88, 0.32), keyColor: SIMD3(1.0, 0.86, 0.68),
                keyIntensity: 4.2, ambient: 0.40, shadowSoftness: 0.16, shadowTint: SIMD3(0.16, 0.15, 0.18),
                pool: 0.80, sheen: 0.05,
                panels: [Panel(direction: unit(-0.45, 0.80, 0.40), halfSize: SIMD2(0.36, 0.36), color: SIMD3(6.0, 5.0, 3.8)),
                         Panel(direction: unit(0.85, 0.25, -0.45), halfSize: SIMD2(0.16, 0.70), color: SIMD3(1.0, 1.3, 1.8))])
        case (.goldenHour, false):
            return StageLight(
                zenith: SIMD3(0.24, 0.40, 0.66), horizon: SIMD3(0.92, 0.66, 0.46), glow: SIMD3(0.95, 0.42, 0.12),
                ground: SIMD3(0.46, 0.34, 0.24), toKey: unit(-0.80, 0.34, 0.30), keyColor: SIMD3(1.0, 0.70, 0.42),
                keyIntensity: 4.6, ambient: 0.55, shadowSoftness: 0.08, shadowTint: SIMD3(0.36, 0.38, 0.54),
                pool: 0, sheen: 0.06,
                panels: [Panel(direction: unit(-0.80, 0.34, 0.30), halfSize: SIMD2(0.12, 0.12), color: SIMD3(18, 11, 5.5))])
        case (.goldenHour, true):
            return StageLight(
                zenith: SIMD3(0.010, 0.020, 0.060), horizon: SIMD3(0.090, 0.095, 0.180), glow: SIMD3(0.42, 0.14, 0.06),
                ground: SIMD3(0.050, 0.050, 0.070), toKey: unit(-0.70, 0.46, 0.35), keyColor: SIMD3(1.0, 0.62, 0.40),
                keyIntensity: 2.8, ambient: 0.75, shadowSoftness: 0.10, shadowTint: SIMD3(0.26, 0.28, 0.46),
                pool: 0.25, sheen: 0.10,
                panels: [Panel(direction: unit(-0.80, 0.22, 0.30), halfSize: SIMD2(0.70, 0.14), color: SIMD3(3.4, 1.6, 0.8)),
                         Panel(direction: unit(0.60, 0.65, -0.40), halfSize: SIMD2(0.50, 0.40), color: SIMD3(0.35, 0.55, 1.1))])
        case (.showroom, false):
            return StageLight(
                zenith: SIMD3(0.42, 0.45, 0.50), horizon: SIMD3(0.66, 0.69, 0.73), glow: .zero,
                ground: SIMD3(0.46, 0.48, 0.52), toKey: unit(0.45, 0.82, 0.40), keyColor: SIMD3(1.0, 0.99, 0.97),
                keyIntensity: 2.9, ambient: 0.50, shadowSoftness: 0.12, shadowTint: SIMD3(0.34, 0.36, 0.42),
                pool: 0.40, sheen: 0.22,
                panels: [Panel(direction: unit(0.75, 0.50, 0.42), halfSize: SIMD2(0.26, 0.80), color: SIMD3(7.0, 7.0, 7.0), softness: 0.04),
                         Panel(direction: unit(-0.80, 0.40, 0.20), halfSize: SIMD2(0.14, 0.85), color: SIMD3(4.0, 4.2, 4.6), softness: 0.04)])
        case (.showroom, true):
            return StageLight(
                zenith: SIMD3(0.004, 0.005, 0.007), horizon: SIMD3(0.060, 0.072, 0.100), glow: .zero,
                ground: SIMD3(0.040, 0.043, 0.050), toKey: unit(0.42, 0.84, 0.35), keyColor: SIMD3(0.95, 0.97, 1.0),
                keyIntensity: 3.8, ambient: 0.85, shadowSoftness: 0.10, shadowTint: SIMD3(0.12, 0.12, 0.15),
                pool: 0.85, sheen: 0.55,
                panels: [Panel(direction: unit(0.90, 0.35, -0.25), halfSize: SIMD2(0.12, 0.95), color: SIMD3(9.0, 9.4, 10), softness: 0.03),
                         Panel(direction: unit(-0.92, 0.30, -0.20), halfSize: SIMD2(0.12, 0.95), color: SIMD3(8.0, 6.6, 5.4), softness: 0.03),
                         Panel(direction: unit(0.0, 0.97, 0.22), halfSize: SIMD2(0.70, 0.18), color: SIMD3(4.0, 4.0, 4.2), softness: 0.05)])
        }
    }

    /// The background in one direction. The stage shader has the same formula.
    public func sky(_ direction: SIMD3<Float>) -> SIMD3<Float> {
        let up = max(direction.y, 0)
        let low = powf(1 - up, 5)
        let flat = SIMD3(direction.x, 0, direction.z), key = SIMD3(toKey.x, 0, toKey.z)
        let lengths = simd_length(flat) * simd_length(key)
        let facing = lengths > 1e-5 ? max(simd_dot(flat, key) / lengths, 0) : 0
        return simd_mix(zenith, horizon, SIMD3(repeating: low)) + glow * (low * facing * facing)
    }

    /// Light arriving from one direction: the sky, the panels, and the ground below.
    public func radiance(_ direction: SIMD3<Float>) -> SIMD3<Float> {
        if direction.y < 0 {
            let t = min(-direction.y / 0.25, 1)
            return simd_mix(sky(SIMD3(direction.x, 0, direction.z)), ground, SIMD3(repeating: t * t * (3 - 2 * t)))
        }
        var light = sky(direction)
        for panel in panels {
            let depth = simd_dot(direction, panel.direction)
            guard depth > 0.05 else { continue }
            let hint: SIMD3<Float> = abs(panel.direction.y) > 0.9 ? SIMD3(0, 0, 1) : SIMD3(0, 1, 0)
            let right = simd_normalize(simd_cross(hint, panel.direction)), up = simd_cross(panel.direction, right)
            let place = simd_abs(SIMD2(simd_dot(direction, right), simd_dot(direction, up)) / depth)
            let t = simd_clamp((place - panel.halfSize + panel.softness) / (2 * panel.softness), SIMD2(repeating: 0), SIMD2(repeating: 1))
            let edge = SIMD2<Float>(repeating: 1) - t * t * (SIMD2(repeating: 3) - 2 * t)
            light += panel.color * (edge.x * edge.y)
        }
        return light
    }

    /// Panorama for reflections, laid out like `HDRILoader`'s: linear RGBA rows from straight up to straight down.
    public func panorama(width: Int = 256, height: Int = 128) -> [Float] {
        var pixels = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            let theta = (Float(y) + 0.5) / Float(height) * .pi
            for x in 0..<width {
                let phi = ((Float(x) + 0.5) / Float(width) - 0.5) * 2 * .pi
                let color = radiance(SIMD3(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi)))
                let at = (y * width + x) * 4
                (pixels[at], pixels[at + 1], pixels[at + 2]) = (color.x, color.y, color.z)
            }
        }
        return pixels
    }
}
