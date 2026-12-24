import Foundation
import simd

public enum GroomBrushKind: String, CaseIterable, Sendable {
    case comb, grow, trim, smooth, density, radius
}

public struct GroomBrush: Sendable {
    public var kind: GroomBrushKind
    public var radius: Double
    public var strength: Double
    public var invert: Bool
    public var symmetryX: Bool

    public init(kind: GroomBrushKind = .comb, radius: Double = 0.25, strength: Double = 0.5,
                invert: Bool = false, symmetryX: Bool = false) {
        self.kind = kind
        self.radius = radius
        self.strength = strength
        self.invert = invert
        self.symmetryX = symmetryX
    }
}

public extension GroomResource {
    /// One transaction per stroke. Coordinates, brush radius and delta are
    /// emitter local. Mirror the closest dab only, including on the symmetry plane.
    func applying(_ brush: GroomBrush, samples: [SculptSample], on mesh: MeshHandle) throws -> Self {
        guard !guides.isEmpty else { throw GroomError.noGuides }
        guard brush.radius.isFinite, brush.radius > 0, (0...1).contains(brush.strength),
              !samples.isEmpty else { throw GroomError.invalidSettings }
        let frames = try guides.map { try GroomFrame(mesh: mesh, guide: $0) }
        var updated = guides
        var changed = false
        for sample in samples {
            try sample.validate()
            let reflected = sample.position * SIMD3(-1, 1, 1)
            for i in guides.indices {
                let frame = frames[i]
                let distance = simd_distance_squared(frame.origin, sample.position)
                let mirrored = brush.symmetryX ? simd_distance_squared(frame.origin, reflected) : .infinity
                let falloff = 1 - sqrt(min(distance, mirrored)) / brush.radius
                guard falloff > 0 else { continue }
                let amount = Float(brush.strength * sample.pressure * falloff * falloff * (3 - 2 * falloff))
                guard amount > 0 else { continue }
                let signed = brush.invert ? -amount : amount
                var guide = updated[i]
                switch brush.kind {
                case .density:
                    guide.density = min(1, max(0, guide.density + signed))
                case .radius:
                    guide.radius = min(100, max(1e-7, guide.radius * (1 + signed * 0.5)))
                case .comb:
                    var delta = sample.delta
                    if mirrored < distance { delta.x *= -1 }
                    let local = SIMD3<Float>(frame.basis.transpose * delta)
                    for k in guide.points.indices {
                        let t = Float(k+1) / Float(guide.points.count)
                        guide.points[k] += local * (signed * t * t)
                    }
                case .grow, .trim:
                    let factor = 1 + signed * (brush.kind == .grow ? 0.25 : -0.25)
                    if simd_length(guide.points[0]) * factor > 1e-7 {
                        for k in guide.points.indices { guide.points[k] *= factor }
                    }
                case .smooth:
                    let original = guide.points
                    for k in 0..<(original.count - 1) {
                        let before: SIMD3<Float> = k == 0 ? .zero : original[k-1]
                        guide.points[k] += ((before + original[k+1]) * 0.5 - original[k]) * amount
                    }
                }
                if guide != updated[i] { updated[i] = guide; changed = true }
            }
        }
        if !changed { return self }
        return try Self(guides: updated, children: children, clump: clump, materialSlot: materialSlot, shape: shape)
    }
}
