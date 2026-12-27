// Generate a floating point sky for both illumination and the distant plate.
func hash2(_ x: Int, _ y: Int) -> Double {
    var n = UInt64(bitPattern: Int64(x &* 134_568_981 + y &* 98_765_431))
    n = (n ^ (n >> 15)) &* 0xbf58_476d_1ce4_e5b9
    n = (n ^ (n >> 29)) &* 0x94d0_49bb_1331_11eb
    return Double(n >> 32) / 4_294_967_296
}
func noise(_ x: Double, _ y: Double) -> Double {
    let i = Int(floor(x))
    let j = Int(floor(y))
    let a = ease(x - Double(i))
    let b = ease(y - Double(j))
    let l = hash2(i, j) * (1 - a) + hash2(i + 1, j) * a
    let h = hash2(i, j + 1) * (1 - a) + hash2(i + 1, j + 1) * a
    return l + (h - l) * b
}
func fBm(_ x: Double, _ y: Double) -> Double {
    var a = x
    var b = y
    var v = 0.0
    var w = 0.5
    for _ in 0..<8 {
        v += noise(a, b) * w
        w *= 0.52
        (a, b) = (a * 1.91 + b * 0.71 + 6, b * 1.91 - a * 0.71 + 19)
    }
    return v
}
func sunlight(_ u: Double, _ h: Double) -> V {
    let x = u - 0.18
    let y = h - 0.062
    let r = sqrt(x * x + y * y)
    let horizon: V = [1.30, 0.47, 0.14]
    let pink: V = [0.67, 0.264, 0.217]
    let blue: V = [0.09, 0.235, 0.41]
    var c = blend(horizon, pink, ease(h * 9))
    c = blend(c, blue, 1 - exp(-5.4 * h))
    c = blend(c, V(0.11, 0.24, 0.48), ease(h * 1.8))
    if h < 0 { c = blend(horizon, [0.065, 0.135, 0.175], ease(-h * 12)) }
    if h > 0 && h < 0.65 && abs(x) < 1.7 {
        let a = u * 3.6 + 21
        let b = 3 * log(h + 0.084) + 8.2
        let j = fBm(a, b)
        let n = fBm(a + 0.38 * j, b + 0.58 * j + u * 0.42)
        let d = n * 0.8 + j * 0.2
        let coverage = ease((d - 0.407) * 6.8) * ease(h * 68) * ease((0.65 - h) * 6) * ease((1.7 - abs(x)) * 3)
        let edge = ease((d - 0.49) * 6.4)
        let cloud = blend([1.28, 0.53, 0.24], [0.11, 0.112, 0.195], edge) * (0.92 + h * 0.41)
        c = blend(c, cloud, coverage * (0.94 - exp(-r * 18) * 0.6))
    }
    c += V(1, 0.54, 0.17) * (0.109 / (r + 0.022)) * exp(-2 * r)
    c += V(14, 10, 6) * ease((0.0195 - r) * 620)
    return c
}
func panorama() throws -> ImageResource {
    let w = 4096
    let h = w / 2
    let cache = file("Firelight.hdr")
    if !FileManager.default.fileExists(atPath: cache.path) {
        var data = Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y \(h) +X \(w)\n".utf8)
        var bytes = [UInt8]()
        bytes.reserveCapacity(4 * w * h)
        for j in 0..<h {
            let elev = pi * (0.5 - (Double(j) + 0.5) / Double(h))
            for i in 0..<w {
                let c = sunlight(tau * ((Double(i) + 0.5) / Double(w) - 0.5), elev)
                let e = Int(floor(log2(c.max()))) + 1
                let v = c * exp2(Double(8 - e))
                bytes.append(UInt8(clamping: Int(v.x)))
                bytes.append(UInt8(clamping: Int(v.y)))
                bytes.append(UInt8(clamping: Int(v.z)))
                bytes.append(UInt8(e + 128))
            }
        }
        data.append(contentsOf: bytes)
        try data.write(to: cache)
    }
    return ImageResource(
        name: "December squall.hdr", format: .hdr, width: w, height: h, encodedBytes: try Data(contentsOf: cache))
}
let sky = try panorama()
doc.images[sky.id] = sky
doc.environment.hdriImageID = sky.id
doc.environment.hdriVisibleInBackground = true
doc.environment.hdriBackgroundBlur = 0
doc.environment.postProcess.bloomEnabled = true
doc.environment.postProcess.bloomThreshold = 1.24
doc.environment.postProcess.bloomIntensity = 0.15
doc.environment.postProcess.vignetteIntensity = 0.25
doc.environment.postProcess.ssaoEnabled = true
doc.environment.postProcess.ssaoRadius = 0.16
doc.environment.postProcess.ssaoIntensity = 0.73
doc.environment.postProcess.fxaaEnabled = true
doc.environment.atmosphere.fogColor = [0.60, 0.29, 0.18]
doc.environment.atmosphere.fogDensity = 0.007
doc.environment.atmosphere.fogStartDistance = 9
doc.environment.atmosphere.fogMaxOpacity = 0.92
doc.environment.atmosphere.fogHeightFalloff = 0
