import Foundation
import simd

public struct MultiresBrush: Codable, Sendable, Hashable {
    public var kind: SculptBrushKind
    public var radius: Double
    public var strength: Double
    public var symmetryX: Bool
    public var invert: Bool
    public var frontFaceOnly: Bool
    /// Only written when set, so brushes saved without it keep their bytes.
    public var options: SculptBrushOptions?

    public init(kind: SculptBrushKind, radius: Double, strength: Double, symmetryX: Bool = false,
                invert: Bool = false, frontFaceOnly: Bool = false, options: SculptBrushOptions? = nil) {
        self.kind = kind
        self.radius = radius
        self.strength = strength
        self.symmetryX = symmetryX
        self.invert = invert
        self.frontFaceOnly = frontFaceOnly
        self.options = options
    }

    public func validate() throws {
        guard radius.isFinite, radius > 0, (0...1).contains(strength) else {
            throw PolyCoreError.invalidOperation("Use a positive radius and brush strength from zero to one.")
        }
        try options?.validate()
    }
}

public struct SculptSample: Sendable, Hashable {
    public var position: SIMD3<Double>
    public var normal: SIMD3<Double>
    public var pressure: Double
    public var tilt: SIMD2<Double>
    public var delta: SIMD3<Double>

    public init(position: SIMD3<Double>, normal: SIMD3<Double>, pressure: Double = 1,
                tilt: SIMD2<Double> = .zero, delta: SIMD3<Double> = .zero) {
        self.position = position
        self.normal = normal
        self.pressure = pressure
        self.tilt = tilt
        self.delta = delta
    }

    public func validate() throws {
        guard position.isFinite, normal.isFinite, delta.isFinite, simd_length_squared(normal) > 1e-18,
              (0...1).contains(pressure), abs(tilt).max() <= 1, tilt.x.isFinite, tilt.y.isFinite else {
            throw PolyCoreError.invalidOperation("Invalid sculpt sample, pressure or tablet tilt.")
        }
    }
}
