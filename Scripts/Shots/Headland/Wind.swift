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
