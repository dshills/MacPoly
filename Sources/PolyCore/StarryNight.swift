import Foundation
import simd

/// The night side of a calculated sky. Its moon is full and stands across from the sun, as every full moon does,
/// so it rises while the sun sets. The scene's sun light shines from it at night.
public extension SunSky {
    /// Height of the sun in degrees where the first stars come out, and where the night is complete.
    static let duskRange = -12.0 ... -4.0

    /// A date that cannot be is no night. It is refused later, when the sky is checked.
    var isNight: Bool {
        if case .moment(let moment) = placement, (try? moment.validate()) == nil { return false }
        return sunAngles.elevation < Self.duskRange.upperBound
    }

    /// Moves the sun. Going from day into night brings out the stars. A night that has none stays that way while the sun moves within it.
    mutating func move(to next: Placement) {
        let wasNight = isNight
        placement = next
        if !wasNight || !isNight { starryNight = isNight }
    }

    /// 0 by day and in a night without stars, 1 deep in a starry night.
    var nightAmount: Double {
        guard starryNight else { return 0 }
        let range = Self.duskRange, t = min(1, max(0, (range.upperBound - sunAngles.elevation) / (range.upperBound - range.lowerBound)))
        return t * t * (3 - 2 * t)
    }

    /// Unit vector from the scene to the moon.
    var directionToMoon: SIMD3<Double> { -directionToSun }

    /// Color and strength of moonlight, where white light of 1 stands for a high sun in clear air. Far brighter than a real moon, so that a scene can be seen.
    var moonlight: SIMD3<Double> { SIMD3(0.46, 0.60, 0.95) * (0.16 * nightAmount) }
}
