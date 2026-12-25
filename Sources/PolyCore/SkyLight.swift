import Foundation
import simd

/// The sun or moon of a built-in sky, and the ground that suits it.
public struct SkyLight: Sendable, Equatable {
    /// Toward the light, as the sky is drawn without rotation. Low suns stand a little higher here, or shadows would never end.
    public var toSun: SIMD3<Double>
    public var color: SIMD3<Double>
    /// Lux.
    public var intensity: Double
    /// Linear color of the ground on the working canvas.
    public var ground: SIMD3<Double>

    init(_ toSun: SIMD3<Double>, _ color: SIMD3<Double>, _ intensity: Double, ground: SIMD3<Double>) {
        self.toSun = simd_normalize(toSun)
        self.color = color
        self.intensity = intensity
        self.ground = ground
    }

    /// Turns the sky so that its sun stands to the left of the usual view and a little toward it. Shapes get a light and a dark side.
    public var suggestedRotation: Double {
        let turn = (atan2(toSun.z, toSun.x) - atan2(0.30, -0.80)) * 180 / .pi
        return (turn < 0 ? turn + 360 : turn).rounded()
    }

    /// Toward the light in the world, with the sky turned by so many degrees.
    public func direction(rotation: Double) -> SIMD3<Double> {
        let turn = -rotation * .pi / 180
        return SIMD3(toSun.x * cos(turn) - toSun.z * sin(turn), toSun.y, toSun.x * sin(turn) + toSun.z * cos(turn))
    }

    var data: LightData { LightData(kind: .directional, color: color, intensity: intensity, castsShadows: true) }

    /// A light shines along its own -Z.
    func turned(rotation: Double) -> Quatd {
        let to = direction(rotation: rotation)
        return .fromEulerXYZDegrees(SIMD3(-asin(to.y) * 180 / .pi, atan2(to.x, to.z) * 180 / .pi, 0))
    }
}

extension EnvironmentPreset {
    /// Nil for the studio and for no sky at all.
    public var light: SkyLight? {
        switch self {
        case .studio, .transparent: nil
        case .keyFillRim: SkyLight(SIMD3(0.50, 0.75, 0.45), SIMD3(1, 0.97, 0.93), 4.2, ground: SIMD3(0.10, 0.10, 0.11))
        case .daylight: SkyLight(SIMD3(0.44, 0.62, 0.65), SIMD3(1, 0.95, 0.86), 4.4, ground: SIMD3(0.36, 0.32, 0.26))
        case .sunset: SkyLight(SIMD3(0.72, 0.30, 0.68), SIMD3(1, 0.58, 0.30), 4.8, ground: SIMD3(0.16, 0.10, 0.085))
        case .courtyard: SkyLight(SIMD3(0.52, 0.72, 0.46), SIMD3(1, 0.94, 0.84), 4.0, ground: SIMD3(0.40, 0.34, 0.27))
        case .auroraNight: SkyLight(SIMD3(-0.52, 0.48, -0.70), SIMD3(0.50, 0.88, 0.84), 2.8, ground: SIMD3(0.05, 0.09, 0.12))
        case .cosmicNebula: SkyLight(SIMD3(-0.50, 0.55, 0.45), SIMD3(0.82, 0.66, 1), 2.2, ground: SIMD3(0.06, 0.05, 0.10))
        case .marsDustSky: SkyLight(SIMD3(0.58, 0.32, -0.78), SIMD3(1, 0.74, 0.54), 3.8, ground: SIMD3(0.36, 0.17, 0.09))
        case .emeraldForest: SkyLight(SIMD3(0.54, 0.45, -0.73), SIMD3(1, 0.93, 0.72), 3.8, ground: SIMD3(0.13, 0.17, 0.08))
        case .alpineDawn: SkyLight(SIMD3(0.44, 0.32, -0.88), SIMD3(1, 0.68, 0.52), 4.2, ground: SIMD3(0.34, 0.26, 0.30))
        case .imperialTwilight: SkyLight(SIMD3(-0.46, 0.42, -0.80), SIMD3(0.72, 0.70, 1), 2.4, ground: SIMD3(0.11, 0.07, 0.10))
        case .tropicalLagoon: SkyLight(SIMD3(0.36, 0.50, -0.80), SIMD3(1, 0.96, 0.88), 4.4, ground: SIMD3(0.42, 0.38, 0.29))
        case .cyberRainStorm: SkyLight(SIMD3(0.45, 0.60, -0.50), SIMD3(0.76, 0.60, 1), 2.2, ground: SIMD3(0.05, 0.05, 0.09))
        case .andeanCloudSea: SkyLight(SIMD3(0.54, 0.34, -0.81), SIMD3(1, 0.82, 0.62), 4.2, ground: SIMD3(0.38, 0.32, 0.27))
        case .goldenSaharaDunes: SkyLight(SIMD3(-0.38, 0.32, -0.91), SIMD3(1, 0.66, 0.38), 4.8, ground: SIMD3(0.46, 0.28, 0.15))
        case .bioluminescentTwilight: SkyLight(SIMD3(-0.24, 0.45, -0.91), SIMD3(0.56, 0.80, 1), 2.2, ground: SIMD3(0.04, 0.09, 0.12))
        case .sunlitCoralAtoll: SkyLight(SIMD3(0.42, 0.50, -0.77), SIMD3(1, 0.97, 0.90), 4.6, ground: SIMD3(0.48, 0.44, 0.35))
        case .snowyMountainPeak: SkyLight(SIMD3(0.55, 0.52, -0.65), SIMD3(1, 0.95, 0.88), 4.2, ground: SIMD3(0.62, 0.67, 0.76))
        case .enchantedBiolumForest: SkyLight(SIMD3(-0.32, 0.56, -0.76), SIMD3(0.58, 0.88, 0.96), 2.2, ground: SIMD3(0.03, 0.08, 0.07))
        }
    }
}

extension EnvironmentSettings {
    /// Chooses a sky the way a person means it: it can be seen, and its sun comes from the side.
    /// A rotation that somebody set stays. The studio and no sky have nothing to see.
    public mutating func choose(_ next: EnvironmentPreset) {
        if hdriRotationDegrees == 0 || hdriRotationDegrees == preset.light?.suggestedRotation { hdriRotationDegrees = next.light?.suggestedRotation ?? 0 }
        // Choosing the sky that is there already does not change its brightness.
        if next != preset || sunSky != nil { softAurora = next == .auroraNight }
        preset = next
        sunSky = nil
        hdriVisibleInBackground = next.light != nil
    }

    /// Whether the gentle northern lights are the sky of this scene.
    public var showsSoftAurora: Bool { softAurora && preset == .auroraNight && sunSky == nil && hdriImageID == nil }

    /// The light that belongs to this sky. A sky nobody can see, a calculated sky and a picture of their own have none.
    var sun: (data: LightData, rotation: Quatd)? {
        guard sunSky == nil, hdriVisibleInBackground, hdriImageID == nil, let light = preset.light else { return nil }
        return (light.data, light.turned(rotation: hdriRotationDegrees))
    }
}

extension DocumentSnapshot {
    private static let keyLight = (data: LightData(kind: .directional, color: SIMD3(1, 0.98, 0.95), intensity: 5, castsShadows: true),
                                   rotation: Quatd.fromEulerXYZDegrees(SIMD3(-45, 35, 0)))

    /// Sets the environment. The key light of a new project becomes the sun of the sky, and a key light again without one,
    /// so that finished pictures get the same light as the canvas. A light that somebody changed or added stays as it is.
    public func settingEnvironment(_ next: EnvironmentSettings) -> DocumentCommand {
        let change = DocumentCommand.updateEnvironment(next)
        let old = environment.sun ?? Self.keyLight, new = next.sun ?? Self.keyLight
        let lights = objects.values.filter { if case .light = $0.kind { true } else { false } }
        guard lights.count == 1, let lamp = lights.first, case .light(let data) = lamp.kind, old.data != new.data || old.rotation != new.rotation,
              [old, Self.keyLight].contains(where: { $0.data == data && $0.rotation == lamp.transform.rotation }) else { return change }
        var transform = lamp.transform
        transform.rotation = new.rotation
        return .batch(commands: [change, .updateLight(objectID: lamp.id, light: new.data), .setTransform(objectID: lamp.id, transform: transform)],
                      label: "Edit Environment")
    }
}
