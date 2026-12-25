import Foundation
import simd

/// A limb of two bones that can be bent so that its end reaches a place: hip, knee and ankle, or shoulder, elbow and wrist.
/// People and animals use the same one. A hind leg that stands on its toes is one too, with the long bone above the paw as the foot.
struct LimbSolver {
    /// Where the three joints are at rest.
    let root, middle, end: SIMD3<Double>
    /// The body's own directions, for a limb that lies in line with its pole.
    let side, up, forward: SIMD3<Double>

    /// Turns that carry the limb from rest so that it ends at `goal`, bent toward the pole as the armature's own IK does.
    /// A goal out of reach is approached as far as the limb goes, and `end` says where that is.
    func solve(from start: SIMD3<Double>, to goal: SIMD3<Double>, pole: (rest: SIMD3<Double>, now: SIMD3<Double>)) -> (upper: Quatd, lower: Quatd, end: SIMD3<Double>) {
        let l1 = simd_distance(root, middle), l2 = simd_distance(middle, end)
        func bend(_ root: SIMD3<Double>, _ dir: SIMD3<Double>, _ pole: SIMD3<Double>) -> SIMD3<Double> {
            let out = (pole - root) - dir * simd_dot(pole - root, dir)
            return out.normalized() ?? forward
        }
        func frame(_ bone: SIMD3<Double>, _ hinge: SIMD3<Double>) -> Quatd {
            let y = bone.normalized() ?? up, x = (hinge - y * simd_dot(hinge, y)).normalized() ?? side
            return .fromRotationMatrix(simd_double3x3(columns: (x, y, simd_cross(x, y))))
        }
        let toGoal = goal - start, dir = toGoal.normalized() ?? -up
        let d = min(max(simd_length(toGoal), abs(l1 - l2) * 1.001 + 1e-9), (l1 + l2) * 0.99999)
        let way = bend(start, dir, pole.now), cosine = (l1 * l1 + d * d - l2 * l2) / (2 * l1 * d)
        let joint = start + dir * (l1 * cosine) + way * (l1 * max(0, 1 - cosine * cosine).squareRoot()), tip = start + dir * d
        let hinge = simd_cross(dir, way)
        let home = (end - root).normalized() ?? -up, still = simd_cross(home, bend(root, home, pole.rest))
        let upper = frame(joint - start, hinge) * frame(middle - root, still).inverse
        let lower = frame(tip - joint, hinge) * frame(end - middle, still).inverse
        return (upper, lower, tip)
    }
}
