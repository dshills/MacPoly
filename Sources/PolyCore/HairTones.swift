import Foundation
import simd

/// The three tones of drawn hair, for all its layers together: how dark the gaps, roots and undersides are, and where and how brightly the band of light runs across the locks.
/// How wide that band is belongs to each layer, see `HairLayer.shine`, and so do the gaps, see `HairLayer.gaps`.
public struct HairTones: Sendable, Hashable, Codable {
    /// 0 lies low, over the fringe, 1 near the top of the head.
    public var shineHeight = 0.5
    /// 0 is as bright as the hair, 1 is white.
    public var shineStrength = 0.55
    /// 0 is as bright as the hair, 1 is black.
    public var darkness = 0.45

    public init(shineHeight: Double = 0.5, shineStrength: Double = 0.55, darkness: Double = 0.45) {
        (self.shineHeight, self.shineStrength, self.darkness) = (shineHeight, shineStrength, darkness)
    }

    /// How high over the middle of the head the band runs, as the height of a direction.
    var ring: Double { 0.36 + 0.6 * shineHeight }
    /// The shades of the hair color that the band and the dark parts have, see `ColorLink`. The usual numbers give exactly the usual shades.
    var bandShade: Double { shineStrength == 0.55 ? ColorLink.hairShine : 1 + shineStrength }
    var darkShade: Double { darkness == 0.45 ? ColorLink.hairShade : 1 - darkness }

    var problem: String? {
        guard (0...1).contains(shineHeight), (0...1).contains(shineStrength) else { return "The height and strength of the shine go from 0 to 1." }
        return (0...1).contains(darkness) ? nil : "The darkness of the gaps goes from 0, as bright as the hair, to 1, black."
    }
}

public extension HairStyle {
    /// What a new drawn style starts with: the band a third of the way from the top of the head to the fringe.
    static let usualTones = HairTones(shineHeight: 0.25, shineStrength: 0.65, darkness: 0.55)

    /// See `HairTones`. Usual ones are not stored, so that such hair stays as it was.
    var tones: HairTones {
        get { ownTones ?? HairTones() }
        set { ownTones = newValue == HairTones() ? nil : newValue }
    }

    func toned(shineHeight: Double?, shineStrength: Double?, darkness: Double?) throws -> HairStyle {
        guard shineHeight != nil || shineStrength != nil || darkness != nil else { return self }
        guard layers != nil else { throw PolyCoreError.invalidOperation("shineHeight, shineStrength and darkness are for drawn hair. Choose a drawn style first.") }
        var next = self
        next.tones = HairTones(shineHeight: shineHeight ?? tones.shineHeight, shineStrength: shineStrength ?? tones.shineStrength, darkness: darkness ?? tones.darkness)
        if let problem = next.tones.problem { throw PolyCoreError.invalidOperation(problem) }
        return next
    }
}
