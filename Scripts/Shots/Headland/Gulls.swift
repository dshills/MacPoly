// A gliding trio, with different wing beats, changing bank and depth.
func terns() throws {
    let birds = group("05   •   Passage")
    let mats = [
        material("Pearl feathers", [0.70, 0.65, 0.52]), material("Ink flight feathers", [0.016, 0.014, 0.023]),
    ]
    for i in 0..<3 {
        var bird = Geo()
        let frames = poses.map { pose -> [V] in
            let t = pose.t
            let k = Double(i)
            let a = 1.78 + k * 2.5
            let r = 29 - 1.74 * t + 1.45 * k
            let az = 1.11 - 0.141 * t + 0.109 * k
            let c = V(r * cos(az), 3.07 - 0.24 * k + 0.25 * sin(1.5 * t + a), r * sin(az))
            let heading = az - atan2(1.74, r * 0.141)
            let bank = 0.28 * sin(t * 1.82 + a) + 0.13 * cos(3 * t + a)
            let beat = pow(max(0, sin(t * 1.83 + a)), 1.7) * sin(14 * t + 2 * a)
            func point(_ x: Double, _ y: Double, _ z: Double) -> V {
                let u = x * cos(bank) - y * sin(bank)
                return c
                    + V(
                        cos(heading) * u - sin(heading) * z, x * sin(bank) + y * cos(bank),
                        sin(heading) * u + cos(heading) * z)
            }
            var shape = [
                point(0, 0, -0.232), point(0, 0.056, -0.055), point(-0.052, 0, 0.011), point(0, -0.052, -0.04),
                point(0.052, 0, 0.011), point(0, 0.002, 0.23), point(-0.092, 0.006, 0.229),
                point(0.092, 0.006, 0.229),
            ]
            for side in [-1.0, 1.0] {
                for j in 0...8 {
                    let u = Double(j) / 8
                    let w = (1.01 - u * u) * 0.082
                    let y = 0.127 * sin(2.97 * u) + u * (0.035 + 0.248 * beat)
                    let z = 0.22 * u * u - 0.164 * sin(u * 2.9)
                    let x = 0.64 * u * side
                    shape += [point(x, y, z - w), point(x, y + 0.26 * w, z), point(x, y - 0.08 * w, z + w)]
                }
            }
            return shape + [shape[2], shape[4]]
        }
        for i in 1...4 {
            let b = i % 4 + 1
            bird.tri(0, b, i, 1)
            bird.tri(5, i, b)
        }
        bird.tri(6, 62, 63)
        bird.tri(63, 7, 6)
        for side in 0..<2 {
            for j in 0..<8 {
                for l in 0...1 {
                    let a = 8 + side * 27 + j * 3 + l
                    let s = j >= 6 ? 1 : 0
                    if side == 0 {
                        bird.quad(a, a + 3, a + 4, a + 1, s)
                    } else {
                        bird.quad(a, a + 1, a + 4, a + 3, s)
                    }
                }
            }
        }
        bird.p = frames[0]
        try bird.add("Arctic tern   /   \(i+1)", birds, mats, frames)
    }
}
try terns()
