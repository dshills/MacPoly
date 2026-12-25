import Foundation
import PolyCore
import simd

/// Optional glTF representation for rigid root motion that a reader bakes again at 30 Hz.
/// A helper rotates the local translation. Its inverse cancels in the child's orientation.
/// The standard export and the source package retain their original hierarchy.
struct RigidMotionPivot {
    let parent: [Transform]
    let child: [Transform]

    init(object: SceneObject, samples: [ConstrainedMotion.Sample]) throws {
        typealias V = SIMD3<Double>
        let issue = ExchangeError.invalidInput(
            "Cannot add a 30 Hz motion pivot to ‘\(object.name)’. Use a fixed-axis orbit about the origin or one quadratic path segment on a rigid root. Otherwise disable pivots and test a higher import rate.")
        let active = object.constraints.filter { $0.enabled && $0.influence > 0 }
        guard object.parentID == nil, active.count == 1, active[0].influence == 1,
              let first = samples.first, let last = samples.last, samples.count >= 3,
              first.transform.scale.min() > 0 else { throw issue }
        let duration = TimeClock.ticksToSeconds(last.tick - first.tick)
        guard (0.1...10).contains(duration) else { throw issue }
        let start = first.transform.translation
        let axis: V, omega: Double, offset: V
        let center: (Double, V) throws -> V

        switch active[0].kind {
        case .orbitAround(nil, let radius, let degrees, let plane, _) where active[0].targetBone == nil:
            guard (0.001...16).contains(radius), (1...180).contains(abs(degrees)) else { throw issue }
            switch plane {
            case .x: axis = [1, 0, 0]
            case .y: axis = [0, -1, 0]
            case .z: axis = [0, 0, 1]
            }
            omega = degrees * .pi / 180
            offset = start
            center = { _, _ in .zero }
        case .followPath(let points, false, let speed, let phase, false):
            // One unclamped Catmull-Rom span with a vanishing cubic term.
            guard points.count >= 2 else { throw issue }
            let n = points.count - 1
            let p = (phase + speed * TimeClock.ticksToSeconds(first.tick)) * Double(n)
            let q = (phase + speed * TimeClock.ticksToSeconds(last.tick)) * Double(n)
            guard min(p,q) >= 0, max(p,q) <= Double(n) else { throw issue }
            let j = Int(floor((p+q)/2))
            guard j < n, min(p,q) >= Double(j) - 1e-12, max(p,q) <= Double(j+1) + 1e-12 else { throw issue }
            let a = points[max(0,j-1)], b = points[j], c = points[j+1], d = points[min(n,j+2)]
            guard simd_length((d-a) + 3*(b-c)) <= 1e-10 else { throw issue }
            let rate = speed * Double(n)
            let acceleration = ((2*a - 5*b) + (4*c - d)) * (rate * rate)
            let magnitude = simd_length(acceleration)
            guard (0.001...2).contains(magnitude) else { throw issue }
            let unit = acceleration / magnitude
            axis = simd_normalize(simd_cross(unit, abs(unit.x) < 0.8 ? V(1,0,0) : V(0,1,0)))
            // Inverse-rotating the offset contributes -a to the interpolated
            // chord error, cancelling the quadratic's +a to second order.
            omega = 1
            offset = acceleration / (omega * omega)
            let velocity = (last.transform.translation-start)/duration - acceleration*(duration/2)
            center = { t, position in
                guard simd_distance(start + velocity*t + acceleration*(t*t/2), position) <= 1e-8 else { throw issue }
                return position - offset
            }
        default:
            throw issue
        }

        var parents = [Transform](), children = [Transform]()
        var previous = first.tick
        for (tick,tr) in samples {
            let t = TimeClock.ticksToSeconds(tick - first.tick)
            guard TimeClock.ticksToSeconds(tick - previous) <= 1.0/24 + 1e-6,
                  simd_length(tr.translation) <= 16,
                  simd_distance(tr.scale, first.transform.scale) < 1e-10,
                  simd_distance(tr.rotation.xyzw, first.transform.rotation.xyzw) < 1e-10 else { throw issue }
            let r = Quatd(axis: axis, angleRadians: omega*t)
            let origin = try center(t, tr.translation)
            let local = r.conjugate.rotate(tr.translation-origin)
            if case .orbitAround = active[0].kind, simd_distance(local,offset) > 1e-8 { throw issue }
            parents.append(Transform(translation: origin, rotation: r))
            children.append(Transform(translation: local, rotation: r.conjugate*tr.rotation, scale: tr.scale))
            previous = tick
        }
        parent = parents
        child = children
    }
}
