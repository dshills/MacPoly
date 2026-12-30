// Run with xcrun swift Scripts/Parity/wing.swift. No renderer or app libraries needed.
// HypercarStudioReveal, 1920 × 1080, pixel (1212, 295), frame 0, sample index 2.
// RearWing, object 25, material slot 0. Preserve the display mesh's Float positions,
// winding and camera-relative translation. Evaluate intersections in Double.
import simd

typealias Point = SIMD3<Double>

struct Triangle {
    let id: Int
    let a, b, c: SIMD3<Float>

    func intersect(_ ray: Point) -> Hit? {
        let p = Point(a) + Point(SIMD3<Float>(-3.75, -1.26, -4.75))
        let u = Point(b) - Point(a), v = Point(c) - Point(a)
        let normal = cross(u, v)
        let det = dot(normal, ray)
        guard det != 0 else { return nil }
        let distance = dot(normal, p) / det
        let offset = ray * distance - p
        let beta = dot(cross(offset, v), normal) / dot(normal, normal)
        let gamma = dot(cross(u, offset), normal) / dot(normal, normal)
        let weights = Point(1 - beta - gamma, beta, gamma)
        guard distance > 0, weights.min() >= 0 else { return nil }
        return Hit(id: id, distance: distance, weights: weights, outward: normalize(normal))
    }
}

struct Hit {
    let id: Int
    let distance: Double
    let weights, outward: Point
}

let upper: SIMD3<Float> = [-0.4271213, 1.1349505, -1.8614267]
let lower: SIMD3<Float> = [-0.4271213, 1.0929451, -1.8448118]
let rear = Triangle(id: 1915, a: [-0.428, 1.1340765, -1.8633622], b: lower, c: upper)
let front = Triangle(id: 1986, a: upper, b: lower, c: [-0.425, 1.0932422, -1.8439844])

// The CPU reconstruction of the Float inverse view-projection ray, pinned before
// promotion. Rounding the analytical camera ray instead gives different inputs.
let direction: SIMD3<Float> = [-0.53454274, -0.018853582, -0.84493107]
let ray = Point(direction)

// Independent 41 mm pinhole projection from the saved camera with the same R2
// jitter (seed 0x9E3779B9). At this silhouette the Double ray misses both faces.
// Even moving the reconstructed x component by one Float step can do that.
let rotation = simd_quatd(vector: [-0.06146532488810106, 0.3319103607365937,
                                  0.02167879997182999, 0.9410566167366796])
let jitter = SIMD2<Double>(SIMD2<Float>(0.05430603, 0.24397516))
let pitch = 36.0 / (1920 * 41)
let pinhole = normalize(rotation.act(Point((1212 + jitter.x - 960) * pitch, (540 - 295 - jitter.y) * pitch, -1)))
let neighbor = Point(SIMD3<Float>(direction.x.nextDown, direction.y, direction.z))

// Recorded M1 Pro single-sample passes before the fix. Both reported depth
// 7.81438160 and object 25. Normals face the viewer, so the exit is flipped.
// Allow a few degrees for interpolated normals and the carbon weave bump.
let lit = normalize(Point(-0.40209961, 0.33496094, 0.85205078))
let black = normalize(Point(0.90380859, -0.16430664, -0.39453125))
let depth = Float(7.81438160)

for order in [[rear, front], [front, rear]] {
    for miss in [pinhole, neighbor] {
        precondition(order.allSatisfy { $0.intersect(miss) == nil }, "A silhouette miss must stay a miss")
    }
    let hits = order.compactMap { $0.intersect(ray) }.sorted { $0.distance < $1.distance }
    precondition(hits.count == 2)
    let entry = hits[0], exit = hits[1]
    precondition(entry.id == 1986 && dot(entry.outward, ray) < 0)
    precondition(exit.id == 1915 && dot(exit.outward, ray) > 0)
    precondition(abs(entry.weights.z - 0.000070833545) < 1e-9 && abs(exit.weights.x - 0.000196211481) < 1e-9)
    precondition(Float(entry.distance).nextUp == Float(exit.distance))
    precondition(hits.allSatisfy { abs(Float($0.distance) - depth) <= 2 * depth.ulp })
    let litMatch = dot(lit, entry.outward), blackMatch = dot(black, -exit.outward)
    precondition(litMatch > 0.998 && blackMatch > 0.998)
    precondition(dot(lit, -exit.outward) < 0 && dot(black, entry.outward) < 0)
    print("Order", order.map(\.id), "enters", entry.id, "at", entry.distance, "exits", exit.id, "at", exit.distance)
    print("M1 Pro normal dot products for lit entry and black exit", litMatch, blackMatch)
}
print("Double pinhole and adjacent Float ray miss. M1 Pro lit matches entry and black matches exit.")
