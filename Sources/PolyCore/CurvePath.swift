import Foundation
import simd

/// A curve measured by arc length, with an orientation at every distance that
/// turns no more than the curve itself. The Curve modifier and the Array
/// modifier's curve mode both read positions from this table.
///
/// Conventions
/// - Distances and results are in the space of the object being changed. The
///   caller passes `inverse(host world) * curve world`, as Shrinkwrap does for
///   its target, so the result lies on the curve wherever either object is.
/// - Orientation starts from the same up direction as the curve's own sweep:
///   Y, or X where the curve starts along Y. Point tilt is included. A closed
///   curve spreads the angle left over at its seam evenly over its length.
/// - An open curve continues straight past both ends. A closed curve repeats.
/// - The exact curve is followed, not the facets of its display resolution.
///   Polyline corners turn within the nearest eighth of each side.
public struct CurvePath: Sendable {
    public struct Frame: Sendable {
        public let position: SIMD3<Double>
        public let tangent: SIMD3<Double>
        public let normal: SIMD3<Double>
        public var binormal: SIMD3<Double> { simd_cross(tangent, normal) }
    }

    private struct Sample {
        let distance: Double
        let position: SIMD3<Double>
        let orientation: simd_quatd
    }

    public let length: Double
    public let closed: Bool
    private let straightSides: Bool
    private let samples: [Sample]

    public init(_ source: CurveSource, transform: simd_double4x4 = matrix_identity_double4x4) throws {
        guard transform.isFinite, abs(simd_determinant(transform.upperLeft3x3)) > 1e-18 else {
            throw PolyCoreError.invalidOperation("The curve or this object has a zero or invalid scale.")
        }
        straightSides = source.basis == .poly
        closed = source.closed
        let density = straightSides ? 8 : max(4, min(64, 65_536 / max(1, source.segmentCount)))
        var table: [Sample] = []
        var distance = 0.0
        var priorTangent = SIMD3<Double>.zero
        for frame in try source.frames(samplesPerSegment: density) {
            let position = transform.transformPoint(frame.position)
            let tangent = simd_normalize(transform.transformDirection(frame.tangent))
            let side = transform.transformDirection(frame.normal)
            let normal = simd_normalize(side - tangent * simd_dot(side, tangent))
            // A proper rotation even when one object is mirrored, so faces never turn inside out.
            var orientation = simd_quatd(simd_double3x3(tangent, normal, simd_cross(tangent, normal)))
            if let prior = table.last {
                let chord = simd_distance(prior.position, position)
                // The chord of a circular arc that turns by this angle.
                let half = straightSides ? 0 : acos(min(1, max(-1, simd_dot(priorTangent, tangent)))) / 2
                distance += half > 1e-6 ? chord * half / sin(half) : chord
                if simd_dot(prior.orientation, orientation) < 0 { orientation = -orientation }
            }
            guard position.isFinite, orientation.vector.x.isFinite, orientation.vector.w.isFinite, distance.isFinite else {
                throw PolyCoreError.invalidOperation("The curve has a point without a direction. Check its points and handles.")
            }
            priorTangent = tangent
            table.append(Sample(distance: distance, position: position, orientation: orientation))
        }
        guard distance > 1e-6 else {
            throw PolyCoreError.invalidOperation("The curve is too short to follow. Move its points apart.")
        }
        length = distance
        samples = table
    }

    public func frame(at requested: Double) -> Frame {
        var distance = requested
        if closed {
            distance -= (distance / length).rounded(.down) * length
            if distance >= length { distance = 0 }
        }
        if distance <= 0 { return extended(samples[0], by: distance) }
        if distance >= length { return extended(samples[samples.count - 1], by: distance - length) }
        var low = 0, high = samples.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if samples[middle].distance <= distance { low = middle } else { high = middle }
        }
        let a = samples[low], b = samples[high]
        let span = b.distance - a.distance
        let t = (distance - a.distance) / span
        let position: SIMD3<Double>
        if straightSides {
            position = a.position + (b.position - a.position) * t
        } else {
            let start = a.orientation.act(SIMD3(1, 0, 0)) * span, end = b.orientation.act(SIMD3(1, 0, 0)) * span
            let u = 1 - t
            position = a.position * (u * u * (1 + 2 * t)) + start * (t * u * u)
                + b.position * (t * t * (3 - 2 * t)) - end * (t * t * u)
        }
        return Self.frame(position, simd_slerp(a.orientation, b.orientation, t))
    }

    private func extended(_ sample: Sample, by distance: Double) -> Frame {
        Self.frame(sample.position + sample.orientation.act(SIMD3(1, 0, 0)) * distance, sample.orientation)
    }

    private static func frame(_ position: SIMD3<Double>, _ orientation: simd_quatd) -> Frame {
        Frame(position: position, tangent: orientation.act(SIMD3(1, 0, 0)), normal: orientation.act(SIMD3(0, 1, 0)))
    }
}

public extension Axis3D {
    /// The object directions laid along a curve's tangent, normal and binormal.
    /// Chosen to match the up direction above, so that a straight curve along
    /// this axis leaves an object as it was.
    var curveBasis: simd_double3x3 {
        let up = self == .y ? SIMD3<Double>(1, 0, 0) : SIMD3<Double>(0, 1, 0)
        return simd_double3x3(unitVector, up, simd_cross(unitVector, up))
    }
}
