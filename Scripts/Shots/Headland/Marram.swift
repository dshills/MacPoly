// Each tussock has its own stiffness, with a traveling gust shared with the mantle.
struct Blade {
    let p: V, h: Double, w: Double, lean: Double, phase: Double, spread: Double
}
func marram() throws {
    let grasses = [
        material("Sea oats", [0.51, 0.269, 0.064], 0.85, [0.066, 0.017, 0.002]),
        material("Dune grass", [0.166, 0.188, 0.061]),
        material("Wheat", [0.77, 0.463, 0.148], 0.75, [0.121, 0.057, 0.008]),
        material("Heather", [0.109, 0.091, 0.028]),
        material("Seed heads", [0.87, 0.62, 0.238], 0.75, [0.38, 0.18, 0.041]),
    ]
    var geo = Geo()
    var blades = [Blade]()
    for _ in 0..<155 {
        let x = 0.84 - rand() * 5.4
        let z = rand() * 3.6 - 2.94
        if z > 0.51 - 0.069 * x * x || z > -0.39 && x < 0.45 { continue }
        let height = 0.24 + rand() * 0.31
        for i in 0..<21 {
            let start = V(x + rand() * 0.18 - 0.09, -0.072 + max(0, -z - 0.42) * 0.089, z + rand() * 0.21 - 0.105)
            let k = blades.count * 10
            blades.append(
                Blade(
                    p: start, h: height * (i == 0 ? 1.37 : 0.51 + rand() * 0.56), w: 0.005 + rand() * 0.009,
                    lean: rand() - 0.44, phase: rand() * tau, spread: rand() - 0.5))
            let mat = Int(4 * rand())
            for j in 0..<4 {
                let a = k + j * 2
                geo.quad(a, a + 1, a + 3, a + 2, i == 0 && j == 3 ? 4 : mat)
            }
        }
    }
    let frames = (0...64).map { f -> [V] in
        let t = Double(f) / 8
        var points = [V]()
        points.reserveCapacity(blades.count * 10)
        for b in blades {
            let g = gust(t + b.p.z * 0.22 + 0.12 * b.p.x)
            let bend = 0.45 + 0.76 * g + 0.13 * sin(6 * t + b.phase)
            for j in 0...4 {
                let u = Double(j) * 0.25
                let h = b.h * u
                let x = h * (b.spread + u * 0.08 * sin(4 * t + b.phase))
                let p = b.p + V(x, h * (1 - 0.33 * bend * u), -h * (0.17 + b.lean + u * bend))
                let side = V(0.44 * cos(b.phase), 0.1, 0.75 + 0.22 * sin(b.phase)) * b.w * (1.07 - u)
                points += [p + side, p - side]
            }
        }
        return points
    }
    geo.p = frames[0]
    try geo.add("Marram   /   western gust", coast, grasses, frames, 8)
}
try marram()
func foam(_ stacks: [(Double, Double, Double, Double)]) throws {
    var foam = Geo()
    for (x, z, h, r) in stacks {
        for _ in 0..<84 {
            let a = rand() * tau
            let rad = r * (0.79 + rand() * 0.72)
            let step = 0.013 + rand() * 0.068
            let thick = 0.013 + pow(rand(), 2) * 0.08
            let k = foam.p.count
            for j in 0...3 {
                let angle = a + step * Double(j)
                let px = x - 0.11 * h + cos(angle) * rad
                let pz = z + sin(angle) * rad * 1.23
                let edge = V(cos(angle), 0, sin(angle)) * thick * r * (j == 0 || j == 3 ? 0.055 : 1)
                let v = V(px, tide + 0.033 + rand() * 0.063, pz)
                foam.p += [v + edge, v - edge]
                let m = k + j * 2
                if j > 0 { foam.quad(m - 2, m - 1, m + 1, m, j % 2) }
            }
        }
    }
    try foam.add(
        "Breaker lace", sea,
        [
            material("Salt spray", [0.55, 0.69, 0.71], 0.56, [0.22, 0.22, 0.18]),
            material("Spindrift", [0.34, 0.52, 0.53], 0.64, [0.12, 0.15, 0.13]),
        ])
}
