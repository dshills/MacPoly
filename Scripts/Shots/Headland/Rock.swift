// Pin the original coastline stream independently of strand count.
seed = 14_860_935_736_653_099_791
// Wind-scoured, inclined basalt and tilted sediment, with broken collars.
let basalt = [
    material("Basalt", [0.036, 0.046, 0.062]), material("Cobalt slate", [0.064, 0.075, 0.091]),
    material("Lichen", [0.121, 0.104, 0.060]), material("Iron seam", [0.133, 0.076, 0.042]),
    material("Shale", [0.071, 0.063, 0.058]), material("Quartz", [0.24, 0.197, 0.139]),
]
func stone(
    _ g: inout Geo, _ x: Double, _ z: Double, _ y: Double, _ w: Double, _ d: Double, _ h: Double, _ slot: Int,
    _ lean: Double = 0, _ level: Bool = false
) {
    let n = 7
    let k = g.p.count
    let a = rand() * pi
    let rings: [(Double, Double)] = [(0, 0.72), (0.085, 0.97), (0.34, 1.05), (0.875, 1.16), (1, 1)]
    let dx = rand() * 0.14 - 0.07
    for j in 0..<n {
        let b = tau * (Double(j) + 0.18 * rand()) / Double(n) + a
        let s = 0.82 + 0.32 * rand()
        for (i, (dep, scale)) in rings.enumerated() {
            let r = s * scale * (0.9 + 0.18 * rand())
            let px = cos(b) * r * w
            let pz = sin(b) * r * d
            let dy = level ? 0 : (min(d, h) * 0.162 * (rand() - 0.6) + dx * px - 0.15 * pz)
            g.p.append([x + px + dep * h * lean, y + dy - dep * h, z + pz + dep * h * 0.045])
            if i > 0 {
                let a = k + 5 * j + i
                let b = k + 5 * ((j + 1) % n) + i
                g.quad(a - 1, b - 1, b, a, i == 1 && rand() < 0.35 ? 1 : slot)
            }
        }
    }
    for i in 1..<(n - 1) {
        g.tri(k, k + (i + 1) * 5, k + i * 5, slot)
        g.tri(k + 4, k + i * 5 + 4, k + (i + 1) * 5 + 4, slot)
    }
}
func land() throws {
    var ledge = Geo()
    stone(&ledge, -0.05, -0.14, 0.004, 0.92, 0.89, 0.29, 1, 0, true)
    for j in 0..<17 {
        let x = 0.18 - Double(j) * 0.36
        let edge = 0.42 - 0.075 * x * x + 0.22 * sin(x * 5)
        for i in 0..<8 {
            let z = edge - Double(i) * 0.42 - 0.23 * rand()
            let y = -0.059 - 0.034 * rand() + max(0, -z - 0.3) * 0.103 + 0.061 * sin(x * 4 + z * 0.7)
            stone(
                &ledge, x, z, y, 0.29 + rand() * 0.32, 0.42 + rand() * 0.2, 0.37 + rand() * 0.34, Int(rand() * 5), 0,
                true)
            if i == 0 {
                stone(&ledge, x, z, y - 0.23, 0.45, 0.43, 5.9, 0, 0.07)
                for j in 0..<6 {
                    stone(
                        &ledge, x, z + rand() * 0.19, y - 0.14 - Double(j) * 0.13, 0.41, 0.49, 0.15, Int(rand() * 5),
                        0.12)
                }
            }
        }
    }
    for _ in 0..<480 {
        let x = 1 - rand() * 5
        let z = rand() * 3 - 2.49
        let r = 0.014 + pow(rand(), 4) * 0.157
        if z > 0.43 - 0.073 * x * x || hypot(x, z) < 0.37 { continue }
        stone(&ledge, x, z, 0.003 + 0.44 * r + max(0, -z - 0.63) * 0.081, r * 1.3, r, 0.135 + r, Int(rand() * 6))
    }
    try ledge.add("The last shelf", coast, basalt)
    var cliffs = Geo()
    func stack(_ x: Double, _ z: Double, _ rise: Double, _ r: Double) {
        let base = tide - 0.54
        for i in 0..<31 {
            let a = rand() * tau
            let d = i == 0 ? 0 : sqrt(rand())
            let height = rise * (1 - 0.94 * d * d) * (0.69 + 0.36 * rand())
            let w = r * (0.164 + 0.26 * rand())
            stone(
                &cliffs, x + cos(a) * d * r, z + sin(a) * d * r * 1.21, base + height, w, w * 0.85, height + 0.5,
                Int(rand() * 3), -0.135)
        }
    }
    let stacks = [
        (22.0, 26.0, 6.4, 4.5), (19, 30, 4.6, 2.3), (12, 28, 2, 2.8), (14, 24, 4.9, 1.5), (16, 21, 1.5, 2.5),
        (10, 17, 1.2, 1.5), (31, 17, 5, 3), (37, 14, 3, 1.8), (28, 3.2, 6.1, 2.75), (22, 2, 3.2, 1.7),
        (16, 4.5, 1.4, 1.2), (17, -7, 2, 2.7), (17, -11, 6.4, 3.4), (24, -17, 8.6, 5.7), (12, 6, 0.9, 1.1),
        (49, 19, 8, 5), (52, 28, 9, 6), (30, 55, 11, 8), (9, 38, 5, 2.5),
    ]
    for (x, z, rise, r) in stacks {
        stack(x, z, rise, r)
    }
    try cliffs.add("The Needles", sea, basalt)
    try foam(stacks)
    for j in 0...2 {
        var ridge = Geo()
        for i in 0...580 {
            let a = Double(i) * 0.005 - 1
            let r = 70 + Double(j) * 42 + noise(7 * a, Double(j)) * 16
            let n = fBm(8 * a, Double(j) * 34 + 3)
            let h =
                (n - 0.485) * 0.21 + 0.007 * Double(j) - 0.076 * exp(-pow((a - 0.15) * 5, 2)) - 0.081
                * exp(-pow((a + 0.183) * 7, 2))
            ridge.p += [V(r * cos(a), r * h, r * sin(a)), V(r * cos(a), -11, r * sin(a))]
            let k = i * 2
            if i > 0 { ridge.quad(k - 2, k, k + 1, k - 1) }
        }
        try ridge.add(
            "Far islands   /   \(j+1)", sea,
            [material("Mist \(j+1)", [0.052, 0.053, 0.089], 1, [0.058, 0.046, 0.069])])
    }
}
try land()
