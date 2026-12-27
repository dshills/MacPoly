// Sample the actual rig so the new cloth and hair follow the performance.
struct Anchor {
    var head, shoulder: simd_double4x4
    var t: Double
    func point(_ p: V, _ m: simd_double4x4) -> V {
        let v = m * SIMD4(p, 1)
        return V(v.x, v.y, v.z)
    }
}
let poses = try (0...96).map { i -> Anchor in
    let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: cid, frame: min(i * 2, end))
    let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: pose)
    let bones = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds).jointWorldMatrices
    return Anchor(
        head: bones[human.head]! * bind[human.head]!.inverse,
        shoulder: bones[human.chest]! * bind[human.chest]!.inverse, t: Double(i) / 12)
}
func gust(_ t: Double) -> Double {
    0.48 + 0.24 * sin(2.15 * t - 1.6) + 0.17 * sin(3.4 * t + 1.8) + 0.10 * sin(5.3 * t)
}
let dye = [
    material("Madder • wool", [0.59, 0.026, 0.006], 0.75, [0.045, 0.002, 0.001]),
    material("Cardinal • lining", [0.28, 0.009, 0.008], 0.68, [0.024, 0.001, 0]),
    material("Spun gold", [0.91, 0.45, 0.069], 0.42, [0.135, 0.046, 0.004], 0.26),
    material("Vermilion", [0.84, 0.065, 0.009], 0.71, [0.075, 0.003, 0.001]),
]
func mantle() throws {
    var cloth = Geo()
    let n = 64
    let m = 56
    for j in 0..<m {
        for i in 0..<n {
            let a = j * (n + 1) + i
            let edge = min(i, n - 1 - i)
            var slot = 0
            if edge < 4 || j > m - 7 { slot = 1 }
            if edge == 1 || edge == 4 || j == m - 2 || j == m - 7 || (j == m - 5 && i % 4 < 2) { slot = 2 }
            if j == m - 1 || edge == 0 { slot = 3 }
            cloth.quad(a, a + n + 1, a + n + 2, a + 1, slot)
        }
    }
    let frames = poses.map { pose -> [V] in
        var row = [V]()
        for j in 0...m {
            let v = Double(j) / Double(m)
            let t = pose.t
            let force = gust(t - v * 0.32)
            let flap = sin(v * 8 - 5.6 * t) + 0.36 * sin(v * 15 - 7.8 * t)
            for i in 0...n {
                let u = Double(i) * 2 / Double(n) - 1
                let a = u * 1.68
                let fold = sin(15 * u + 1.45 * sin(6 * v - 3.5 * t) + 2 * v)
                let pleat = fold * 0.72 + 0.28 * sin(27 * u + 3 * v - 2 * t)
                let spread = 0.37 * v + 0.041 * sin(v * pi)
                let roll = sin(5 * u + 8 * v - 5 * t)
                let x = 0.195 * sin(a) + u * spread + v * (0.09 * sin(4 * v - 2.2 * t) - 0.06)
                var y = 1.471 - 0.05 * u * u - v * (0.86 - 0.4 * force)
                y += v * (0.086 * flap + 0.072 * roll + 0.045 * pleat + 0.18 * u)
                y -= 0.065 * sin(pi * v) + 0.074 * u * u * v
                let z =
                    -0.133 * cos(a) - 0.006 - (0.96 + 0.25 * force) * v
                    - (0.017 + 0.039 * v) * pleat - 0.081 * sin(v * pi) + v * 0.036 * roll
                row.append(pose.point([x, y, z], pose.shoulder))
            }
        }
        return row
    }
    cloth.p = frames[0]
    try cloth.add("Voyager   /   wind mantle", silk, dye, frames)
    // Folded high collar, with the mantle tucked beneath it.
    var cowl = Geo()
    for j in 0...24 {
        let v = Double(j) / 24
        for i in 0..<72 {
            let a = Double(i) * tau / 72
            let r = 0.246 - 0.149 * pow(v, 1.39) + 0.007 * sin(21 * v + 1.4 * cos(a))
            let h = 1.36 + 0.17 * v + 0.038 * sin(v * pi) - 0.017 * cos(a) * (1 - v) + 0.008 * cos(3 * a + v * 2)
            cowl.p.append(V(sin(a) * r, h, cos(a) * (0.77 * r) - 0.007))
            if j > 0 {
                let a = (j - 1) * 72 + i
                let b = (j - 1) * 72 + (i + 1) % 72
                cowl.quad(a, b, b + 72, a + 72, j == 3 || j == 22 ? 2 : (j < 3 ? 1 : 3))
            }
        }
    }
    let cframes = poses.map { pose in cowl.p.map { pose.point($0, pose.shoulder) } }
    cowl.p = cframes[0]
    try cowl.add("Embroidered cowl", silk, dye, cframes)
}
try mantle()
struct Strand {
    var x, y, z, l, w, phase, fan: Double
}
func tresses() throws {
    let mats = [
        material("Chestnut", [0.093, 0.022, 0.008], 0.45), material("Burnt umber", [0.053, 0.012, 0.005], 0.5),
        material("Russet", [0.167, 0.039, 0.011], 0.44), material("Copper glints", [0.215, 0.068, 0.021], 0.41),
    ]
    var locks = [Strand]()
    var hair = Geo()
    let n = 24
    let m = 5
    for j in 0..<136 {
        let fine = j >= 64
        let a = rand() * 2 - 1
        let b = rand() * 2 - 1
        let width = fine ? 0.00086 + rand() * 0.0021 : 0.012 + rand() * 0.0138
        let lock = Strand(
            x: 0.085 * a, y: 1.623 + 0.079 * b, z: -0.021 - 0.031 * rand(), l: 0.49 + 0.31 * rand(), w: width,
            phase: rand() * tau, fan: a * 0.09 + b * 0.067)
        locks.append(lock)
        let slot = j % 13 == 0 ? 3 : j % 3
        for k in 0..<n {
            for i in 0..<m {
                let a = (j * (n + 1) + k) * m
                let b = a + (i + 1) % m
                hair.quad(a + i, a + i + m, b + m, b, slot)
            }
        }
    }
    let frames = poses.map { pose -> [V] in
        var verts = [V]()
        for lock in locks {
            let root = pose.point([0.57 * lock.x, 1.62 + 0.51 * (lock.y - 1.62), lock.z], pose.head)
            let crown = pose.point([lock.x, lock.y, lock.z], pose.head)
            for j in 0...n {
                let u = Double(j) / Double(n)
                let t = pose.t
                let phase = lock.phase
                let origin = blend(root, crown, ease(u * 6.5))
                let force = gust(t - u * 0.31)
                let wave = sin(5 * u - 4.4 * t + 0.56 * sin(phase))
                let curl = sin(7 * u - 5.3 * t + phase)
                let dx = u * (lock.fan + 0.026 * wave + 0.013 * curl + 0.019 * sin(2.4 * t))
                var dy =
                    0.028 * sin(6 * u - 4.4 * t) * sin(pi * u) + u
                    * (force * 0.155 - 0.139 + 0.043 * wave + 0.013 * curl)
                dy += 0.033 * sin(pi * u) + 0.023 * sin(phase) * u
                let dz = -u * lock.l * (0.93 + 0.085 * force + 0.034 * curl)
                let w = lock.w * (1.018 - pow(u, 1.85))
                for i in 0..<m {
                    let a = Double(i) * tau / Double(m) + phase + u * 1.7
                    verts.append(origin + V(dx + cos(a) * w, dy + sin(a) * w * 0.61, dz))
                }
            }
        }
        return verts
    }
    hair.p = frames[0]
    try hair.add("Seaward   /   136 windblown locks", silk, mats, frames)
}
try tresses()
