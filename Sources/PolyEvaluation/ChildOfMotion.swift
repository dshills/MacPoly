import Foundation
import simd
import PolyCore

public enum ChildOfMotion {
    /// Bind to the evaluated target at this pose, including all parents and
    /// earlier dependencies. The authored owner transform never changes.
    public static func inverse(snapshot: DocumentSnapshot, target: ObjectID,
                               clipID: ClipID?, frame: Int) throws -> ChildOfInverse {
        guard frame.magnitude <= UInt(Int64.max / TimeClock.ticksPerSecond) else {
            throw PolyCoreError.invalidAnimationParameter("Frame outside supported motion range.")
        }
        let sample = AnimationEvaluator.evaluateWithDiagnostics(snapshot: snapshot, clipID: clipID, frame: frame)
        guard !sample.hasErrors else {
            throw PolyCoreError.invalidAnimationParameter(sample.diagnostics.map(\.message).joined(separator: " "))
        }
        let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: snapshot, pose: sample.pose)
        guard let matrix = world[target] else { throw PolyCoreError.objectNotFound(target) }
        return try ChildOfInverse(targetWorld: matrix)
    }

    /// Polar interpolation preserves shear. The stretch factor carries the
    /// reflection so the orthogonal factor can be interpolated on SO(3).
    static func blend(from a: simd_double4x4, to b: simd_double4x4, influence w: Double) throws -> simd_double4x4 {
        if w == 0 { return a }
        if w == 1 { return b }
        let (qa, sa) = try polar(a)
        let (qb, sb) = try polar(b)
        let stretch = sa * (1 - w) + sb * w
        let dot = simd_dot(qa.vector, qb.vector)
        let rotation: simd_double3x3
        if abs(dot) >= 0.9999 {
            // Blender's near-coincident branch lerps the shortest-arc
            // quaternion components directly, without renormalization.
            let end = dot < 0 ? -qb.vector : qb.vector
            let v = qa.vector + (end - qa.vector) * w
            // Keep the diagonal in 1 - 2(y² + z²) form. SIMD uses
            // x² + w² - y² - z², equal only for a unit quaternion.
            rotation = simd_double3x3(simd_quatd(vector: v)) + matrix_identity_double3x3 * (1 - simd_length_squared(v))
        } else {
            rotation = simd_double3x3(simd_slerp(qa, qb, w))
        }
        let basis = rotation * stretch
        return simd_double4x4(columns: (
            SIMD4(basis[0], 0), SIMD4(basis[1], 0), SIMD4(basis[2], 0), a[3] + (b[3] - a[3]) * w
        ))
    }

    private static func polar(_ world: simd_double4x4) throws -> (simd_quatd, simd_double3x3) {
        let basis = simd_double3x3(columns: (SIMD3(world[0].x, world[0].y, world[0].z),
                                            SIMD3(world[1].x, world[1].y, world[1].z),
                                            SIMD3(world[2].x, world[2].y, world[2].z)))
        let norm = max(simd_length(basis[0]), simd_length(basis[1]), simd_length(basis[2]))
        var rotation = basis * (1 / norm)
        for _ in 0..<64 {
            let next = (rotation + rotation.inverse.transpose) * 0.5
            let delta = next - rotation
            rotation = next
            let error = simd_length_squared(delta[0]) + simd_length_squared(delta[1]) + simd_length_squared(delta[2])
            guard error.isFinite else { break }
            if error < 1e-24 {
                if rotation.determinant < 0 { rotation = rotation * -1.0 }
                return (simd_quatd(rotation), rotation.transpose * basis)
            }
        }
        throw PolyCoreError.invalidOperation("Child Of cannot interpolate a singular or ill-conditioned basis.")
    }
}
