import Foundation
import simd

/// Small rotation and matrix helpers of the rigid body solver.
enum RigidMath {
    static let identity = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)

    /// The rotation that a constant angular velocity makes, given as angle times axis.
    @inline(__always)
    static func rotation(_ turn: SIMD3<Double>) -> simd_quatd {
        let squared = simd_length_squared(turn)
        // The series is exact to the last digit below this angle and avoids two slow calls for nearly every body.
        if squared < 1e-4 {
            let s = 0.5 - squared * (1 / 48 - squared / 3840)
            return simd_quatd(vector: SIMD4(turn * s, 1 - squared * (0.125 - squared / 384)))
        }
        let angle = squared.squareRoot()
        return simd_quatd(vector: SIMD4(turn * (sin(angle / 2) / angle), cos(angle / 2)))
    }

    /// Angle times axis of the shorter way round.
    static func turn(_ rotation: simd_quatd) -> SIMD3<Double> {
        let v = rotation.vector.w < 0 ? -rotation.vector : rotation.vector
        let xyz = SIMD3(v.x, v.y, v.z), length = simd_length(xyz)
        return length < 1e-12 ? xyz * 2 : xyz * (2 * atan2(length, v.w) / length)
    }

    static func normalized(_ q: simd_quatd) -> simd_quatd {
        let length = simd_length(q.vector)
        return length > 0 && length.isFinite ? simd_quatd(vector: q.vector / length) : identity
    }

    /// Two unit vectors that make a right-handed frame with `n`.
    @inline(__always)
    static func basis(_ n: SIMD3<Double>) -> (SIMD3<Double>, SIMD3<Double>) {
        let a = abs(n.x) < 0.57735 ? SIMD3<Double>(0, n.z, -n.y) : SIMD3<Double>(n.y, -n.x, 0)
        let t = a / simd_length(a)
        return (t, simd_cross(n, t))
    }

    /// Principal axes and values of a symmetric matrix by Jacobi rotations.
    static func principal(_ matrix: simd_double3x3) -> (axes: simd_quatd, values: SIMD3<Double>) {
        var m = matrix, axes = matrix_identity_double3x3
        for _ in 0..<24 {
            var p = 0, q = 1
            if abs(m[0][2]) > abs(m[p][q]) { (p, q) = (0, 2) }
            if abs(m[1][2]) > abs(m[p][q]) { (p, q) = (1, 2) }
            let off = m[p][q]
            if abs(off) <= 1e-15 * (abs(m[0][0]) + abs(m[1][1]) + abs(m[2][2])) { break }
            let theta = (m[q][q] - m[p][p]) / (2 * off)
            let t = (theta < 0 ? -1.0 : 1.0) / (abs(theta) + (theta * theta + 1).squareRoot())
            let c = 1 / (t * t + 1).squareRoot(), s = t * c
            var j = matrix_identity_double3x3
            j[p][p] = c; j[q][q] = c; j[p][q] = -s; j[q][p] = s
            m = j.transpose * m * j
            axes = axes * j
        }
        if axes.determinant < 0 { axes[2] = -axes[2] }
        return (normalized(simd_quatd(axes)), SIMD3(m[0][0], m[1][1], m[2][2]))
    }
}

extension PhysicsPose {
    /// This pose seen from `frame`.
    @inline(__always)
    func relative(to frame: PhysicsPose) -> PhysicsPose {
        PhysicsPose(position: frame.local(position), rotation: frame.rotation.inverse * rotation)
    }

    /// The world pose of something fixed to this pose.
    @inline(__always)
    func placing(_ child: PhysicsPose) -> PhysicsPose {
        PhysicsPose(position: point(child.position), rotation: rotation * child.rotation)
    }

    var isFinite: Bool {
        (position.x + position.y + position.z).isFinite && simd_length(rotation.vector).isFinite && simd_length(rotation.vector) > 1e-6
    }
}

/// A straight move with a steady turn between two poses.
struct RigidSweep {
    var start: PhysicsPose
    var motion: SIMD3<Double>
    /// World space, angle times axis.
    var turn: SIMD3<Double>

    init(from start: PhysicsPose, to end: PhysicsPose) {
        self.start = start
        motion = end.position - start.position
        turn = RigidMath.turn(end.rotation * start.rotation.inverse)
    }

    func pose(at fraction: Double) -> PhysicsPose {
        PhysicsPose(position: start.position + motion * fraction,
                    rotation: (RigidMath.rotation(turn * fraction) * start.rotation).normalized)
    }

    /// No point of a shape with this radius travels further.
    func travel(radius: Double) -> Double {
        let angle = simd_length(turn)
        return simd_length(motion) + (angle > 0 ? angle * radius : 0)
    }
}
