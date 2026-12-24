import PolyMetal
import simd
import SwiftUI

/// The sky of the Golden Hour stage, behind pictures of assets. Pale and dark things both stand out against it.
struct AssetDusk: View {
    @Environment(\.studioColors) private var colors
    private static let light = gradient(dark: false), dark = gradient(dark: true)

    var body: some View { colors.isLight ? Self.light : Self.dark }

    private static func gradient(dark: Bool) -> LinearGradient {
        let stage = StageLight.values(.goldenHour, dark: dark), exposure: Float = dark ? 1 : 0.55
        // Looking a little to the side of the sun, from high up down to the horizon.
        let flat = simd_normalize(SIMD3(stage.toKey.x, 0, stage.toKey.z)), side = SIMD3(-flat.z, 0, flat.x), ahead = flat * 0.57 + side * 0.82
        let stops = [(0.0, Float(0.6)), (0.45, 0.24), (0.8, 0.07), (1, 0)].map { place, up in
            let light = stage.sky(simd_normalize(ahead * (1 - up * up).squareRoot() + SIMD3(0, up, 0))) * exposure
            return Gradient.Stop(color: Color(.sRGBLinear, red: Double(light.x), green: Double(light.y), blue: Double(light.z)), location: place)
        }
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
    }
}
