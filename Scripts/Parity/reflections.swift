// Run with xcrun swift Scripts/Parity/reflections.swift. No GPU or project libraries.
// HypercarStudioReveal, frame 0, 3840 x 2160, M1 Pro and M1 mini.
// Each capture holds a ray, the xyz of four model columns and two local
// triangles. Apply the captured Float values in Double. Transforming into
// Float first can put the ray on the wrong side of the common edge.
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
    let basis = simd_double3x3(columns: (v[2], v[3], v[4]))
    let vertices = v.dropFirst(6).map { basis * $0 + v[5] }
    let left = Face(id: ids.0, vertices: Array(vertices[0...2]))
    let right = Face(id: ids.1, vertices: Array(vertices[3...5]))
    if ids.0 == 87 {
        // Same pixel and sample on M4 Pro. The previous reflection starts
        // a few Float ULPs away. Both planes now miss their triangles.
        let otherOrigin = Vector(SIMD3<Float>(-1.85901141, -1.25899994, -3.37900639))
        let otherDirection = Vector(SIMD3<Float>(0.168991834, 0.98386842, -0.0586914197))
        for face in [left, right] {
            let hit = face.intersectPlane(origin: otherOrigin, direction: otherDirection)
            precondition(hit.distance > 0 && hit.leastWeight < -0.00006)
        }
    }
    if ids.0 == 849 {
        // Negative control. Rounding after translation reverses containment.
        for face in [left, right] {
            let rounded = Face(id: face.id, vertices: face.vertices.map { Vector(SIMD3<Float>($0)) })
            let plane = rounded.intersectPlane(origin: origin, direction: direction)
            precondition((plane.leastWeight >= 0) == (face.id == 849))
        }
    }
    // Exactly one reversed edge, even at a split in the shading normals.
    let shared = left.vertices.indices.filter { i in
        right.vertices.indices.contains { j in
            left.vertices[i] == right.vertices[(j + 1) % 3] && left.vertices[(i + 1) % 3] == right.vertices[j]
        }
    }
    precondition(shared.count == 1)
    for order in [[left, right], [right, left]] {
        let planes = order.map { ($0.id, $0.intersectPlane(origin: origin, direction: direction)) }
        for (id, hit) in planes {
            if id == 762 {
                // The shallow ray reaches this plane 17.50 Float ULPs beyond
                // the hardware tie. Check against the exact rational solve.
                precondition(abs(hit.distance - 1.490680397064098) < 1e-12)
                precondition(abs(hit.leastWeight - 2.1711327135e-6) < 1e-12)
            } else {
                precondition(abs(hit.distance - Double(metalDepth)) <= 4 * Double(metalDepth.ulp))
            }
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
        let preferred = onSurface.first ?? planes.first { $0.1.facing < 0 }!
        if expected == .oneFace {
            let morePerpendicular = planes.min { $0.1.facing < $1.1.facing }!
            precondition(morePerpendicular.0 != preferred.0)
        }
        precondition(preferred.0 == expectedEntry && preferred.1.facing < 0)
        print(pixel, "order", order.map(\.id), "intersections", onSurface.map { $0.0 },
              "preferred if Metal reports both", preferred.0)
    }
}

check("3189,1016 sample 0", (849, 862), 2.964106798, .oneFace, 862, [
    [-4.73428106, -1.37875867, -11.3914394],
    [-0.381232262, 0.109810196, -0.917934477],
    [1, 0, 0],
    [0, 1, 0],
    [0, 0, 1],
    [-3.75, -1.38, -4.75],
    [-2.11429429, 5.17999983, -9.36229515],
    [-2.12910271, 0.0199999996, -9.33819675],
    [-2.11429429, 0.0199999996, -9.36229515],
    [-2.12822843, 5.17999983, -9.4206543],
    [-2.11429429, 5.17999983, -9.36229515],
    [-2.11429429, 0.0199999996, -9.36229515]
])

check("1903,2108 sample 0", (25, 168), 1.10970521, .entryAndExit, 168, [
    [-2.10117817, -1.25899994, -2.58679461],
    [-0.603921771, 0.240649223, -0.75984627],
    [2.22044605e-16, -1, 0],
    [2.22044605e-16, 0, 1],
    [-1, -2.22044605e-16, 2.22044605e-16],
    [-2.95000005, -0.904999971, -3.43000007],
    [0.0546699986, 0, -0.0946912169],
    [0.0840165094, 0, -0.180173993],
    [0.0993999988, 0, -0.172165856],
    [0.0993999988, 0, -0.172165856],
    [0.0840165094, 0, -0.180173993],
    [0.0840165094, 0.0120000001, -0.180173993]
])

check("2674,1020 sample 1", (1155, 1474), 2.560124159, .miss, 1474, [
    [-2.83194089, -0.675663888, -5.11125135],
    [0.653695643, -0.228245214, -0.721516609],
    [1, 0, 0],
    [0, 1, 0],
    [0, 0, 1],
    [-3.75, -1.38, -4.75],
    [2.68578386, 0.104999997, -2.11730123],
    [2.58918238, 0.119999997, -2.21137071],
    [2.67400408, 0.119999997, -2.10801482],
    [2.67400408, 0.119999997, -2.10801482],
    [2.58918238, 0.119999997, -2.21137071],
    [2.43329906, 0.119999997, -2.07823372]
])

check("1631,1552 sample 0 bounce 2", (87, 62), 3.22413492, .entryAndExit, 62, [
    [-1.85901177, -1.25899994, -3.37900615],
    [0.168991834, 0.98386842, -0.0586914085],
    [0.939692616, -0.342020154, 0],
    [0.342020154, 0.939692616, 0],
    [0, 0, 1],
    [-1.45000005, 1.91999996, -4.75],
    [0.127071068, 0.0470710695, -3.19000006],
    [0.129999995, 0.0399999991, 3.19000006],
    [0.129999995, 0.0399999991, -3.19000006],
    [0.129999995, 0.0399999991, -3.19000006],
    [0.129999995, 0.0399999991, 3.19000006],
    [0.129999995, 0.00999999978, 3.19000006]
])

check("3187,159 sample 3", (762, 765), 1.49067831, .oneFace, 762, [
    [-5.96398354, 1.13547528, -14.0663548],
    [0.712165356, -0.692045212, -0.117872879],
    [1, 0, 0],
    [0, 1, 0],
    [0, 0, 1],
    [-3.75, -1.38, -4.75],
    [-0.49438715, 5.17999983, -9.54357529],
    [-1.15237403, 5.17999983, -9.49206543],
    [-1.15237403, 0.0199999996, -9.49206543],
    [-1.15237403, 5.17999983, -9.49206543],
    [-1.1738739, 0.0199999996, -9.51044369],
    [-1.15237403, 0.0199999996, -9.49206543]
])

// Watch 1920x1080, (814,328), sample 1. Raw M1 depths disagree by one
// Float step. Solve again from the captured ray and local positions.
do {
    let origin = Vector.zero
    let direction = Vector(SIMD3<Float>(-0.394261509, -0.58120048, -0.711873531))
    let x = Vector(SIMD3<Float>(0.587785244, 0, -0.809017003))
    let basis = simd_double3x3(columns: (x, [0, 1, 0], [-x.z, 0, x.x]))
    let offset = Vector(SIMD3<Float>(-1.75, -2.95000005, -3.45000005))
    let coordinates: [SIMD3<Float>] = [
        [-0.011896885, 0.018, -0.411144346], [-0.031, 0.013, -0.215], [-0.007, 0.013, -0.409999996],
        [0.00993813109, 0.014, -0.410686612], [-0.00993813109, 0.014, -0.410686612], [-0.0340293832, 0.014, -0.214945167]
    ]
    let vertices = coordinates.map { basis * Vector($0) + offset }
    let a = Face(id: 103, vertices: Array(vertices.prefix(3))).intersectPlane(origin: origin, direction: direction)
    let b = Face(id: 24, vertices: Array(vertices.suffix(3))).intersectPlane(origin: origin, direction: direction)
    print("Watch 814,328", a.distance, b.distance, a.distance - b.distance)
    precondition(min(a.leastWeight, b.leastWeight) > 0.1)
    precondition(abs((a.distance - b.distance) - 1.43288427e-7) < 1e-12)
    precondition(Float(a.distance).bitPattern == 0x40a1a6d1 && Float(b.distance).bitPattern == 0x40a1a6d1)
}

// Hypercar 4K, (351,1551), sample 1. Both triangles contain the ray.
// The M1 Pro reports an identical depth even though the nearer triangle
// lies outside the edge band and the farther triangle lies inside it.
do {
    let direction = Vector(SIMD3<Float>(-0.835859299, -0.221935153, -0.502079666))
    let translation = Vector(SIMD3<Float>(-3.75, -1.25999999, -4.75))
    let coordinates: [SIMD3<Float>] = [
        [-0.367844433, 0.161748126, 2.27208948], [-0.329529345, 0.161747634, 2.27781868],
        [-0.724221587, 0.166978821, 2.14866209], [-0.775790632, 0.169193327, 2.10775065]
    ]
    let v = coordinates.map { Vector($0) + translation }
    let entry = Face(id: 24, vertices: [v[0], v[1], v[2]]).intersectPlane(origin: .zero, direction: direction)
    let exit = Face(id: 25, vertices: [v[0], v[2], v[3]]).intersectPlane(origin: .zero, direction: direction)
    precondition(entry.facing < 0 && exit.facing > 0)
    precondition(entry.leastWeight > 0.001 && (0.00066...0.00067).contains(exit.leastWeight))
    precondition(abs(entry.distance - 4.947366300247607) < 1e-12)
    precondition(abs(exit.distance - 4.94736699310774) < 1e-12)
    print("Hypercar 351,1551 sample 1, entry 24 before exit 25", entry.distance, exit.distance)
}

// Hypercar 4K, (1880,1439), sample 1. The camera vector and Float dot
// product were identical on M1 Pro and M4 Pro before normalization.
do {
    let raw = Vector(SIMD3<Float>(-622.5999145507812, -211.71287536621094, -758.5481567382812))
    let squared = dot(raw, raw)
    precondition(Float(squared) == 1007848.3125)
    let unit = raw / sqrt(squared)
    let old = Vector(SIMD3<Float>(-0.620171070098877, -0.21088695526123047, -0.755588948726654))
    let corrected = Vector(SIMD3<Float>(-0.6201710104942322, -0.21088692545890808, -0.7555888891220093))
    let reciprocal = Float(1 / sqrt(Double(Float(squared))))
    precondition(Vector(SIMD3<Float>(raw) * reciprocal) == corrected)
    precondition(length(corrected - unit) < length(old - unit))
    // Test the actual reflected rays. Each intersects both triangles in
    // Double, even though the earlier M1 traversal continued to the caliper.
    let axes = simd_double3x3(columns: (
        [0, -1, 0], Vector(SIMD3<Float>(0.95105654, 0, 0.309017)),
        Vector(SIMD3<Float>(-0.309017, 0, 0.95105654))))
    let offset = Vector(SIMD3<Float>(-2.905, -0.905, -3.43))
    let local: [SIMD3<Float>] = [
        [0.128807202, 0.049103603, 0.0194772203], [0.0948122293, 0.0437853374, 0.0446234532],
        [0.103824638, 0.0437853374, 0.0141794235], [0.128807202, 0.0687911063, 0.0194772203]
    ]
    let v = local.map { axes * Vector($0) + offset }
    let entry = Face(id: 2434, vertices: [v[3], v[0], v[2]])
    let exit = Face(id: 2425, vertices: [v[0], v[1], v[2]])
    let rays: [(Float, SIMD3<Float>)] = [
        (-0.953973293, [-0.676735699, -0.713006377, 0.183441594]),
        (-0.953973174, [-0.676735640, -0.713006318, 0.183441654])
    ]
    for (y, direction) in rays {
        let origin = Vector(SIMD3<Float>(-2.8054204, y, -3.41700006))
        let front = entry.intersectPlane(origin: origin, direction: Vector(direction))
        let back = exit.intersectPlane(origin: origin, direction: Vector(direction))
        precondition(front.facing < 0 && back.facing > 0)
        precondition(front.distance > 0 && front.distance < back.distance)
        precondition((1.0e-5...1.7e-5).contains(front.leastWeight))
        precondition((1.8e-6...3.2e-6).contains(back.leastWeight))
    }
    print("Hypercar 1880,1439 sample 1, entry 2434 before exit 2425, camera errors",
          length(old - unit), length(corrected - unit))
}

// MidCenturyLounge at 1600 x 900, (706,493), sample 5. Both camera hits
// report 7.053152561187744 on M1. The two faces start in the same direction
// at a shared edge. They overlap in projection, unlike a manifold seam.
do {
    let direction = Vector(SIMD3<Float>(-0.13545021414756775, -0.11544425785541534, -0.9840355515480042))
    let translation = Vector(SIMD3<Float>(-1, -0.9649999737739563, -7.03000020980835))
    let a = Vector(SIMD3<Float>(0.044647205621004105, 0, 0.08944688737392426))
    let b = Vector(SIMD3<Float>(0.044647205621004105, 0.21653245389461517, 0.08944688737392426))
    let spine = Vector(SIMD3<Float>(0.05502871423959732, 0.21653245389461517, 0.09368952363729477))
    let cover = Vector(SIMD3<Float>(0.04714720696210861, 0.21653245389461517, 0.08944688737392426))
    let hits = [spine, cover].map { corner in
        Face(id: corner == spine ? 1 : 17, vertices: [a, corner, b])
            .intersectPlane(origin: -translation, direction: direction)
    }
    precondition(hits.allSatisfy { $0.facing < 0 && $0.leastWeight > 1e-6 && $0.leastWeight < 0.001 })
    let gap = hits[1].distance - hits[0].distance
    precondition(abs(hits[0].distance - 7.05315226891) < 1e-10 && (7.50e-7...7.52e-7).contains(gap))
    print("Lounge 706,493 sample 5, spine 1 before cover 17 by", gap, "m")
}

// MidCenturyLounge (850,660), sample 1. The third secondary ray reaches
// the interiors of two triangles in the same geometry. The hardware gives
// both hits the same depth, but only 1627 carries an overlap mark.
do {
    let origin = Vector(SIMD3<Float>(-0.234798401594162, 0.5864425301551819, -4.135716915130615))
    let ray = Vector(SIMD3<Float>(-0.16104643046855927, -0.940590500831604, -0.29892075061798096))
    let translation = Vector(SIMD3<Float>(-0.46000000834465027, -0.7310000061988831, -4.519999980926514))
    let points: [SIMD3<Float>] = [
        [0.0629633218050003, 0.36184000968933105, 0.08237339556217194],
        [0.052588507533073425, 0.3751387298107147, 0.06879634410142899],
        [0.04982500523328781, 0.3751387298107147, 0.07094414532184601],
        [0.06307386606931686, 0.36184000968933105, 0.08228748291730881],
        [0.05296103656291962, 0.37406134605407715, 0.06976035982370377],
        [0.0507807619869709, 0.37406134605407715, 0.07249832153320312]
    ]
    let far = Face(id: 1633, vertices: points.prefix(3).map { Vector($0) })
    let near = Face(id: 1627, vertices: points.suffix(3).map { Vector($0) })
    let first = near.intersectPlane(origin: origin - translation, direction: ray)
    let second = far.intersectPlane(origin: origin - translation, direction: ray)
    precondition(min(first.leastWeight, second.leastWeight) > 0.025)
    precondition(Float(first.distance).bitPattern == 0x3f81db26 && Float(second.distance).bitPattern == 0x3f81db27)
    precondition((1.048e-7...1.051e-7).contains(second.distance - first.distance))
    print("Lounge 850,660 sample 1, primitive 1627 before 1633 by", second.distance - first.distance, "m")
}

// Lounge (840,615), sample 10. After both WineGlass_R surfaces, the
// transmitted ray reaches two near-edge interiors at one reported depth.
do {
    let origin = Vector(SIMD3<Float>(-0.18489611148834229, -0.7864784002304077, -4.031575679779053))
    let direction = Vector(SIMD3<Float>(-0.009868119843304157, -0.12414591759443283, -0.9922149181365967))
    let translation = Vector(SIMD3<Float>(-0.30000001192092896, -1.3650000095367432, -7.03000020980835))
    let a = Vector(SIMD3<Float>(0.08617324382066727, 0, 0.08944688737392426))
    let b = Vector(SIMD3<Float>(0.08617324382066727, 0.21653245389461517, 0.08944688737392426))
    let front = Face(id: 6, vertices: [Vector(SIMD3<Float>(0.07579173147678375, 0, 0.09368952363729477)), a, b])
    let back = Face(id: 28, vertices: [Vector(SIMD3<Float>(0.08367323875427246, 0, 0.08944688737392426)), a, b])
    let near = front.intersectPlane(origin: origin - translation, direction: direction)
    let far = back.intersectPlane(origin: origin - translation, direction: direction)
    precondition([near, far].allSatisfy { (1e-6...0.001).contains($0.leastWeight) })
    precondition(Float(near.distance).bitPattern == 0x403ba2a3 && Float(far.distance).bitPattern == 0x403ba2a5)
    precondition((2.938e-7...2.941e-7).contains(far.distance - near.distance))
    print("Lounge 840,615 sample 10, primitive 6 before 28 by", far.distance - near.distance, "m")
}

// Lounge (1114,795), sample 8. A diffuse path reaches two interiors
// sharing the same directed edge. Neither primitive is a stack member.
do {
    let origin = Vector(SIMD3<Float>(1.4829256534576416, -1.4044647216796875, -4.657510280609131))
    let direction = Vector(SIMD3<Float>(-0.42769429087638855, 0.3665542006492615, -0.8262660503387451))
    let translation = Vector(SIMD3<Float>(0.41999998688697815, -0.5450000166893005, -7.03000020980835))
    let a = Vector(SIMD3<Float>(-0.12091424316167831, 0, 0.08541949093341827))
    let b = Vector(SIMD3<Float>(-0.12091424316167831, 0.2148551046848297, 0.08541949093341827))
    let front = Face(id: 6, vertices: [Vector(SIMD3<Float>(-0.13053253293037415, 0, 0.08966212719678879)), a, b])
    let back = Face(id: 28, vertices: [Vector(SIMD3<Float>(-0.12341424077749252, 0, 0.08541949093341827)), a, b])
    let near = front.intersectPlane(origin: origin - translation, direction: direction)
    let far = back.intersectPlane(origin: origin - translation, direction: direction)
    precondition([near, far].allSatisfy { (1e-6...0.001).contains($0.leastWeight) })
    precondition((1.277e-7...1.278e-7).contains(far.distance - near.distance))
    print("Lounge 1114,795 sample 8, primitive 6 before 28 by", far.distance - near.distance, "m")
}

// Lounge (1301,215), sample 3. The unmarked primitive is nearer,
// the opposite of the other captured mixed pair (850,660).
do {
    let origin = Vector(SIMD3<Float>(2.5917506217956543, 2.17900013923645, -4.629064083099365))
    let direction = Vector(SIMD3<Float>(-0.7496268153190613, -0.6609324812889099, 0.03504141420125961))
    let translation = Vector(SIMD3<Float>(-0.46000000834465027, -0.7310000061988831, -4.519999980926514))
    let points: [SIMD3<Float>] = [
        [0.02822750061750412, 0.23447999358177185, 0.03682618960738182],
        [0.019212914630770683, 0.24566371738910675, 0.025052836164832115],
        [0.017014723271131516, 0.24566371738910675, 0.027776427567005157],
        [0.02813509851694107, 0.23447999358177185, 0.036931365728378296],
        [0.01908883824944496, 0.24392278492450714, 0.028797363862395287],
        [0.01677878201007843, 0.24392278492450714, 0.03142674267292023]
    ]
    let back = Face(id: 1451, vertices: points.prefix(3).map { Vector($0) })
    let front = Face(id: 1473, vertices: points.suffix(3).map { Vector($0) })
    let near = front.intersectPlane(origin: origin - translation, direction: direction)
    let far = back.intersectPlane(origin: origin - translation, direction: direction)
    precondition(min(near.leastWeight, far.leastWeight) > 0.02)
    precondition((3.790e-7...3.791e-7).contains(far.distance - near.distance))
    print("Lounge 1301,215 sample 3, primitive 1473 before 1451 by", far.distance - near.distance, "m")
}
