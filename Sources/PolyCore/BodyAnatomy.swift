import Foundation
import simd

extension DetailedBody {
    /// Measurements follow each segment instead of absolute height. Positive x is
    /// lateral on either leg. Positive z faces the viewer in the front view.
    struct Anatomy {
        let s: Size

        private func bell(_ x: Double, _ center: Double, _ spread: Double) -> Double {
            let t = (x - center) / spread
            return exp(-t * t)
        }

        func leg(_ p: V) -> V {
            let t = (p.y - s.ky) / (s.ky - s.ay)
            guard t > -0.86 && t < 0.77 else { return .zero }
            let r = s.legR
            let x = (p.x - mixd(s.kx, s.ax, ease(0, -1, t))) / r
            let z = p.z / r
            let outside = ease(-0.4, 0.4, x)
            let front = ease(-0.3, 0.4, z)
            // Two heads of the calf, separated by a shallow groove. The inside
            // head sits lower, the Achilles narrows towards the ankle.
            let calf = bell(t, mixd(-0.40, -0.30, outside), 0.18)
            let groove = bell(x, 0.03, 0.20) * bell(t, -0.30, 0.19)
            let tendon = bell(t, -0.70, 0.14)
            let shin = bell(x, -0.08, 0.19) * bell(t, -0.40, 0.35)
            // Above the knee, the inner quadriceps ends below its outer partner.
            let inner = bell(t, 0.16, 0.105) * (1 - outside)
            let outer = bell(t, 0.42, 0.20) * outside
            let thigh = bell(t, 0.40, 0.24)
            let knee = bell(t, 0, 0.075)
            let cap = knee * bell(x, 0, 0.41)
            let width = 0.145 * calf - 0.077 * tendon + 0.095 * inner + 0.12 * outer + 0.028 * knee
            let forward = 0.092 * thigh + 0.072 * inner + 0.094 * cap + 0.049 * shin
            let back = 0.145 * calf - 0.060 * groove + 0.065 * thigh - 0.037 * knee
            // Keep the original boot, shorts and crotch seams, even on a short leg.
            let blend = ease(-0.86, -0.63, t) * ease(0.77, 0.55, t) * ease(0, 0.34, p.x / r)
            let gain = r * blend * (s.bareLegs ? 1 : 0.56)
            return V(x * width, 0, mixd(-back, forward, front)) * gain
        }

        func arm(_ p: V) -> V {
            let t = (p.x - s.sx) / s.arm
            guard t > -0.06 && t < 1 else { return .zero }
            let r = s.armR
            let y = (p.y - s.sy) / r, z = p.z / r
            let delta = 0.18 * bell(t, 0.07, 0.103)
            let biceps = 0.175 * bell(t, 0.32, 0.115)
            let triceps = 0.145 * bell(t, 0.265, 0.139)
            let forearm = 0.135 * bell(t, 0.666, 0.104)
            let elbow = 0.093 * bell(t, 0.52, 0.05) * bell(y, 0, 0.6)
            let contour = delta + forearm + mixd(triceps + elbow, biceps, ease(-0.32, 0.32, z))
            let blend = ease(-0.06, 0.035, t) * ease(1, 0.89, t) * ease(2.0, 1.4, abs(y))
            return V(0, y * 0.73, z) * (r * contour * blend)
        }
    }
}

extension DetailedBody.Figure {
    mutating func defineLimbs(_ s: DetailedBody.Size, tone: Double) {
        let anatomy = DetailedBody.Anatomy(s: s)
        for i in points.indices {
            let mirror = SIMD3<Double>(points[i].x < 0 ? -1 : 1, 1, 1)
            let p = points[i] * mirror
            let delta = p.y < s.hip ? anatomy.leg(p) : anatomy.arm(p)
            points[i] += delta * mirror * tone
        }
    }
}

extension CharacterBody {
    /// Linear skinning shortens the outer arc of bent limbs. For a blend w
    /// between rest and a 90° turn, the perpendicular radius scales by
    /// sqrt((1-w)^2 + w^2). Restore that radius at the kneecap and elbow,
    /// tapering to zero at the soft inner fold and unblended weights.
    func bendCorrections(for made: Made, rig: inout SkeletonResource) -> [ShapeKey] {
        var keys = [ShapeKey]()
        let worlds = made.skeleton.restWorldMatrices()
        let size = DetailedBody.Size(h: height, head: head, legs: legs, w: width, slim: face.style == .anime)
        for side in ["L", "R"] {
            for knee in [true, false] {
                let name = (knee ? "Shin." : "Forearm.") + side
                guard let index = rig.joints.firstIndex(where: { $0.name == name }),
                      let world = worlds[rig.joints[index].id] else { continue }
                let joint = rig.joints[index], center = world.transformPoint(.zero)
                let axis: SIMD3<Double> = knee ? [1, 0, 0] : [0, side == "L" ? -1 : 1, 0]
                let local = world.inverse.transformDirection(axis)
                let target = joint.restLocalTransform.rotation * Quatd(axis: local, angleDegrees: 90)
                let radius = knee ? size.legR : size.armR
                var changes = [UInt64: SIMD3<Double>]()
                withExtendedLifetime(made.mesh) {
                    for vertex in made.mesh.vertices {
                        let v = SIMD3(pgVec3d: vertex.position) - center
                        let outward = knee ? v.z : -v.z
                        guard outward > 0, simd_length_squared(v) < 6.25 * radius * radius,
                              let skin = made.binding.vertexWeights[vertex.id],
                              let slot = skin.slots.first(where: { Int(skin.joint($0)) == index }) else { continue }
                        let w = Double(skin.share(slot))
                        guard w > 0.001 && w < 0.999 else { continue }
                        let fade = DetailedBody.ease(0, 0.55 * radius, outward)
                        let recovery = 1 / sqrt(w * w + (1 - w) * (1 - w)) - 1
                        let radial = v - axis * simd_dot(v, axis)
                        changes[vertex.id] = radial * (fade * recovery)
                    }
                }
                guard !changes.isEmpty else { continue }
                let key = ShapeKey(name: (knee ? "Knee bend." : "Elbow bend.") + side, vertexDeltas: changes)
                keys.append(key)
                rig.rigAuthoring?.correctives.append(.init(shapeKeyID: key.id, jointID: joint.id, rotation: target,
                                                          falloffDegrees: 89, amplitude: muscleTone))
            }
        }
        return keys
    }
}
