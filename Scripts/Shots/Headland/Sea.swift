let tide = -4.2
func ocean() throws {
    let nx = 264
    let nz = 166
    var grid = Geo()
    for i in 0...nx {
        let r = 0.8 + 0.098 * Double(i) + 374 * pow(Double(i) / Double(nx), 5.2)
        for j in 0...nz {
            let a = -0.98 + (Double(j) + rand() * 0.68) / Double(nz) * 3.25
            let x = r * cos(a)
            let z = r * sin(a)
            let k = grid.p.count
            grid.p.append([x, tide, z])
            if i > 0 && j > 0 { grid.quad(k - nz - 2, k - nz - 1, k, k - 1) }
        }
    }
    let waves = (0...64).map { f -> [V] in
        let t = Double(f) / 8
        return grid.p.map { p -> V in
            let x = p.x
            let z = p.z
            let swell = 0.088 * sin(1.8 * x + 0.56 * z + t * 1.83) + 0.055 * sin(1.97 * z + 0.83 * x + t * 2.26)
            let wave = sin(7.8 * x + 1.1 * z + sin(z * 3.7 + 0.8 * t) + 3.42 * t)
            let chop = sin(12.3 * x + 2.61 * z + 4.6 * t) * sin(3.36 * z + 0.97 * x + 1.3 * t)
            return p + V(0, swell + (wave + 0.58 * chop) * (0.014 + 0.00044 * min(60, max(x, 0))), 0)
        }
    }
    grid.p = waves[0]
    try grid.add(
        "Running tide", sea, [material("Deep sound", [0.008, 0.088, 0.124], 0.24, [0, 0.018, 0.03], 0.24)], waves, 8)
}
try ocean()
