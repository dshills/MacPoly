// Run with xcrun swift Scripts/Parity/reflections.swift. No GPU or project libraries.
// HypercarStudioReveal, frame 0, 3840 x 2160, first reflected ray. Capture the
// ray and transformed triangle vertices from the M1 Pro as Float. Reconstruct
// plane intersections in Double, independently of Metal's reported hit weights.
import simd

typealias Vector = SIMD3<Double>

struct Face {
    let id: Int
    let vertices: [Vector]

    func intersectPlane(origin: Vector, direction: Vector) -> (distance: Double, leastWeight: Double, facing: Double) {
        let a = vertices[0], u = vertices[1] - a, v = vertices[2] - a
        let n = cross(u, v)
        let t = dot(n, a - origin) / dot(n, direction)
        let p = origin + t * direction - a
        let b = dot(n, cross(p, v)) / dot(n, n)
        let c = dot(n, cross(u, p)) / dot(n, n)
        return (t, min(1 - b - c, b, c), dot(normalize(n), direction))
    }
}

enum Geometry {
    case oneFace, entryAndExit, miss
}

func check(_ pixel: String, _ ids: (Int, Int), _ metalDepth: Float, _ expected: Geometry,
           _ expectedEntry: Int, _ data: [SIMD3<Float>]) {
    let v = data.map { Vector($0) }
    let origin = v[0], direction = v[1]
    let left = Face(id: ids.0, vertices: Array(v[2...4]))
    let right = Face(id: ids.1, vertices: Array(v[5...7]))
    // Exactly one reversed edge, even at a split in the shading normals.
    let shared = left.vertices.indices.filter { i in
        right.vertices.indices.contains { j in
            left.vertices[i] == right.vertices[(j + 1) % 3] && left.vertices[(i + 1) % 3] == right.vertices[j]
        }
    }
    precondition(shared.count == 1)
    for order in [[left, right], [right, left]] {
        let planes = order.map { ($0.id, $0.intersectPlane(origin: origin, direction: direction)) }
        for (_, hit) in planes {
            precondition(abs(hit.distance - Double(metalDepth)) <= 4 * Double(metalDepth.ulp))
            precondition(abs(hit.leastWeight) < 0.000025)
        }
        let onSurface = planes.filter { $0.1.leastWeight >= 0 }.sorted { $0.1.distance < $1.1.distance }
        switch expected {
        case .oneFace:
            precondition(planes.allSatisfy { $0.1.facing < 0 })
            precondition(onSurface.count == 1 && onSurface[0].0 == expectedEntry)
        case .entryAndExit:
            precondition(onSurface.count == 2 && onSurface[0].0 == expectedEntry)
            precondition(onSurface[0].1.facing < 0 && onSurface[1].1.facing > 0)
        case .miss:
            // The reconstructed ray clears the rim. Preserve a miss. If the
            // device reports two coincident hits, only one faces the ray.
            precondition(onSurface.isEmpty && planes.filter { $0.1.facing < 0 }.count == 1)
        }
        let preferred = planes.min { $0.1.facing < $1.1.facing }!
        precondition(preferred.0 == expectedEntry && preferred.1.facing < 0)
        print(pixel, "order", order.map(\.id), "intersections", onSurface.map { $0.0 },
              "preferred if Metal reports both", preferred.0)
    }
}

check("3189,1016 sample 0", (849, 862), 2.964106798, .oneFace, 849, [
    [-4.73428106, -1.37875867, -11.3914394],
    [-0.381232262, 0.109810196, -0.917934477],
    [-5.86429405, 3.79999971, -14.1122952],
    [-5.87910271, -1.36000001, -14.0881968],
    [-5.86429405, -1.36000001, -14.1122952],
    [-5.87822819, 3.79999971, -14.1706543],
    [-5.86429405, 3.79999971, -14.1122952],
    [-5.86429405, -1.36000001, -14.1122952]
])

check("1903,2108 sample 0", (25, 168), 1.109705210, .entryAndExit, 168, [
    [-2.10117817, -1.25899994, -2.58679461],
    [-0.603921771, 0.240649223, -0.75984627],
    [-2.85530877, -0.959669948, -3.43000007],
    [-2.76982594, -0.989016473, -3.43000007],
    [-2.77783418, -1.00440001, -3.43000007],
    [-2.77783418, -1.00440001, -3.43000007],
    [-2.76982594, -0.989016473, -3.43000007],
    [-2.76982594, -0.989016473, -3.41799998]
])

check("2674,1020 sample 1", (1155, 1474), 2.560124159, .miss, 1474, [
    [-2.83194089, -0.675663888, -5.11125135],
    [0.653695643, -0.228245214, -0.721516609],
    [-1.06421614, -1.27499998, -6.86730099],
    [-1.16081762, -1.25999999, -6.96137047],
    [-1.07599592, -1.25999999, -6.85801506],
    [-1.07599592, -1.25999999, -6.85801506],
    [-1.16081762, -1.25999999, -6.96137047],
    [-1.31670094, -1.25999999, -6.82823372]
])
