// A local look variant of the animated study. Uses the supplied portrait as
// a pigment source only. No image plane, baked view, eyes or hair silhouette.
import Foundation
import ImageIO
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

typealias V = SIMD3<Double>
func clamp(_ x: Double) -> Double { max(0, min(1, x)) }
func ease(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = clamp((x - a) / (b - a))
    return t * t * (3 - 2 * t)
}
func bell(_ t: Double) -> Double { exp(-t * t) }
func mix(_ x: V, _ y: V, _ t: Double) -> V { x + (y - x) * clamp(t) }
func lum(_ c: V) -> Double { simd_dot(c, [0.25, 0.60, 0.15]) }

struct Plate {
    let pixels: [UInt8]
    init(_ file: URL) throws {
        guard let img = ColorService.decodeRGBA8(data: try Data(contentsOf: file), isSRGB: true),
            img.width == 1024, img.height == 1280
        else { throw PolyCoreError.invalidOperation("Expected the 1024 × 1280 portrait.") }
        pixels = img.bytes
    }
    func sample(_ x: Double, _ y: Double) -> V {
        let i = min(1022, max(0, Int(x)))
        let j = min(1278, max(0, Int(y)))
        func at(_ i: Int, _ j: Int) -> V {
            let p = (i + j * 1024) * 4
            return V(Double(pixels[p]), Double(pixels[p + 1]), Double(pixels[p + 2])) / 255
        }
        return mix(
            mix(at(i, j), at(i + 1, j), x - Double(i)), mix(at(i, j + 1), at(i + 1, j + 1), x - Double(i)),
            y - Double(j))
    }

    // Invert measured landmarks from the subject's frontal reference in head units.
    // Keep the corners and colour on the rest mesh so they travel with its shape keys.
    func pigment(_ x: Double, _ y: Double, base: V) -> V {
        let w = abs(x)
        guard w < 0.261, y > 0.094, y < 0.765 else { return base }
        let side = x < 0 ? -1.0 : 1.0
        let nose = bell((y - 0.353) / 0.043) * bell(x / 0.061)
        let a = w / 0.105
        let lip = bell((y - 0.222) / 0.061) * bell(a / 1.3)
        let e = (w - 0.133) / 0.068
        let eye = bell(e / 1.45) * bell((y - 0.50) / 0.076)
        let horizontal = 512 + x * (892 + 150 * nose + 33 * lip)
        let center = 420.0 - 2 * side
        var v = center + (0.500 - y) * 968
        v -= 10 * lip + 0.8 * eye
        v += 16 * nose
        v += (y - 0.222) * 96 * lip
        let arch = sqrt(max(0, 1 - e * e))
        let rim = 0.5 + 0.007 * e
        let opening = max(0.006, (y > rim ? 0.028 : 0.024) * arch)
        let edge = abs(y - rim) - opening
        let margin = 1 - ease(1.06, 1.25, abs(e))
        // Do not project a second eye or an immobile lash silhouette.
        let protect = margin * ease(0.017, -0.001, edge)
        let brow = bell((y - 0.571) / 0.032) * bell(e / 1.72)
        v += 13 * brow
        let coverage = ease(0.261, 0.199, w) * ease(0.765, 0.668, y) * ease(0.094, 0.152, y) * (1 - protect)
        let tex = sample(horizontal, v)
        let lo =
            (sample(horizontal - 1.6, v) + sample(horizontal + 1.6, v) + sample(horizontal, v - 1.6)
                + sample(horizontal, v + 1.6)) / 4
        let pore = (tex - lo) * 0.85
        // Suppress broad studio-light falloff before relighting. Preserve brow fibres and lip ridges.
        let flat = V(0.955, 0.792, 0.697)
        var projected = flat + (tex - flat) * (0.56 + 0.43 * brow + 0.40 * lip) + pore
        let nostril = bell((w - 0.030) / 0.021) * bell((y - 0.349) / 0.012)
        projected *= 1 - 0.12 * nostril
        let line = 0.224 + 0.004 * a * a - 0.004 * bell(x / 0.020)
        let width = ease(0.115, 0.089, w)
        let lips =
            width * ease(0.265 - 0.032 * a * a, 0.252 - 0.032 * a * a, y)
            * ease(0.169 + 0.043 * a * a, 0.183 + 0.043 * a * a, y)
        var pigment = mix(base, projected, (0.76 + 0.16 * brow) * coverage)
        let shadow = bell((y - 0.519) / 0.030) * bell((w - 0.157) / 0.076)
        let liner = bell((y - rim - 0.019 * arch) / 0.008) * margin
        let blush = bell((y - 0.379) / 0.068) * bell((w - 0.193) / 0.071)
        let matte = bell((y - 0.504) / 0.019) * bell((w - 0.201) / 0.021)
        let root = bell((y - 0.74) / 0.021) * ease(0.10, 0.0, w) * 0.02
        let perimeter: Double = 1 - (0.396 * shadow + 0.54 * liner) - (0.23 * matte + 0.44 * root)
        pigment *= max(0.075, perimeter)
        pigment *= V(1.0, 1 - 0.089 * blush, 1 - 0.066 * blush)
        let cx = 0.50 + 0.008 * e
        let crease = margin * bell((y - cx - 0.032 * arch - 0.008) / 0.0045)
        let lower = margin * bell((y - cx + 0.021 * arch + 0.008) / 0.004)
        let water = margin * bell((y - cx + 0.021 * arch + 0.004) / 0.002)
        pigment *= 1 - 0.081 * brow - 0.175 * crease - 0.205 * lower
        pigment += V(0.18, 0.1, 0.082) * water
        // Protect the eyelid fold from painted brow hairs during closure.
        let arc = 0.572 + 0.021 * bell((w - 0.171) / 0.061) - 0.010 * bell((w - 0.060) / 0.041)
        let extent = ease(0.049, 0.084, w) * ease(0.249, 0.188, w)
        let browMask =
            ease(0.522, 0.546, y) * ease(0.633, 0.602, y) * ease(0.023, 0.062, w) * ease(0.259, 0.225, w)
        let soft = 0.017 - 0.009 * ease(0.135, 0.248, w)
        let tau = (y - arc) / soft
        let tint = V(0.933, 0.760, 0.686) * (1 - 0.68 * shadow - 0.17 * crease)
        pigment = mix(pigment, tint, browMask)
        pigment *= 1 - 0.43 * extent * bell(tau)
        let clean = bell((y - 0.357) / 0.033) * bell(x / 0.076)
        pigment = mix(pigment, V(0.963, 0.786, 0.686) + pore, clean * 0.80)
        let bore = bell((w - 0.031) / 0.014) * bell((y - 0.344 - 0.17 * (w - 0.030)) / 0.008)
        let alar = bell((w - 0.048) / 0.022) * bell((y - 0.339 - 0.41 * (w - 0.048)) / 0.006)
        pigment *= 1 - 0.71 * bore - 0.16 * alar
        let micro = (sin(3313 * x + 1132 * y) * cos(2321 * y + 4342 * x) + sin(3242 * y + sin(6132 * x))) * 0.015
        pigment += V(repeating: micro * coverage)
        let striae = sin(914 * x + 98 * y + sin(297 * x) * 1.6)
        let ridges =
            0.036 * striae + 0.21 * pow(max(0.0, striae), 7.0) * bell((y - 0.205) / 0.008) * bell(x / 0.058)
        let creaseLip = V(0.23, 0.25, 0.24) * bell((y - line) / 0.004)
        let rose = V(0.929, 0.606, 0.574) * (1 + ridges) + (tex - lo) * 1.77
        return mix(pigment, rose - creaseLip, lips)
    }

    func complexion(_ scene: inout DocumentSnapshot, _ body: MeshObjectData) throws {
        let sk = body.materialSlots[0]!
        let lip = body.materialSlots[6]!
        let cap = body.materialSlots[1]!
        var skin = scene.materials[sk]!
        let img = scene.images[skin.baseColorTexture!.imageID]!
        let map = ColorService.decodeRGBA8(data: img.encodedBytes, isSRGB: true)!
        let n = map.width
        var pixels = map.bytes
        let mul = V(0.986, 0.816, 0.725)
        for j in 0..<n {
            for i in 0..<n {
                let k = (j * n + i) * 4
                let q = V(Double(pixels[k]), Double(pixels[k + 1]), Double(pixels[k + 2])) / 255
                let x = ((Double(i) + 0.5) / Double(n) - 0.5) * 0.8
                let y = (1 - (Double(j) + 0.5) / Double(n)) * 0.8
                let p = pigment(x, y, base: q * mul)
                for a in 0...2 { pixels[k + a] = UInt8(clamp(p[a] / mul[a]) * 255 + 0.5) }
            }
        }
        // Brush individual hairs into the rest UV rather than spanning the moving lid.
        var random = Sweep()
        for side in [-1.0, 1.0] {
            for t in 0...26 {
                let q = Double(t) / 26
                let e = -0.69 + 1.55 * q
                let x = 0.133 + 0.071 * e + 0.0015 * random.signed()
                let arc = sqrt(max(0, 1 - e * e))
                let y = 0.5 + 0.006 * e - 0.021 * arc - 0.007
                let len = 0.009 + 0.008 * random.rand()
                for i in 0..<20 {
                    let f = Double(i) / 20
                    let px = 0.5 + side * (x + e * f * 0.008) / 0.8
                    let py = 1 - (y - len * f) / 0.8
                    let index = (Int(py * Double(n)) * n + Int(px * Double(n))) * 4
                    for k in 0..<3 { pixels[index + k] = UInt8(Double(pixels[index + k]) * (0.69 + 0.30 * f)) }
                }
            }
            for _ in 0..<390 {
                let t = random.rand()
                let x = 0.054 + 0.173 * t + 0.007 * random.signed()
                let a = 0.572 + 0.021 * bell((x - 0.171) / 0.061) - 0.010 * bell((x - 0.060) / 0.041)
                let y = a + (0.014 * random.signed() - 0.009) * (1 - 0.62 * t)
                let dx = 0.003 + 0.026 * t + 0.012 * random.rand()
                let dy = 0.019 * (1 - t) - 0.013 * t * t + 0.007 * random.signed()
                let shade = 0.20 + 0.30 * random.rand()
                for h in 0...36 {
                    let f = Double(h) / 36
                    let px = (0.5 + side * (x + dx * f) / 0.8) * Double(n)
                    let py = (1 - (y + dy * f + 0.0038 * sin(.pi * f)) / 0.8) * Double(n)
                    let index = (Int(py) * n + Int(px)) * 4
                    let factor = shade * (1 - 0.55 * f)
                    for ch in 0...2 {
                        let pigment = [47.0, 30, 19][ch]
                        let q = Double(pixels[index + ch])
                        pixels[index + ch] = UInt8(q + (pigment - q) * factor)
                    }
                }
            }
        }
        let bytes = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: n, height: n, isSRGB: true).get()
        let atlas = ImageResource(
            name: "Pearl • skin pigment", format: .png, width: n, height: n, encodedBytes: bytes)
        scene.images[atlas.id] = atlas
        skin.baseColorTexture?.imageID = atlas.id
        skin.baseColorFactor = [0.93, 0.545, 0.398, 1]
        skin.roughnessFactor = 0.45
        skin.normalScale = 0.61
        scene.materials[sk] = skin
        scene.materials[cap]!.baseColorFactor = skin.baseColorFactor
        scene.materials[cap]!.roughnessFactor = skin.roughnessFactor
        scene.materials[lip]!.baseColorTexture = skin.baseColorTexture
        scene.materials[lip]!.baseColorFactor = skin.baseColorFactor
        scene.materials[lip]!.roughnessFactor = 0.217
        scene.materials[lip]!.clearcoatFactor = 0.32
        scene.materials[body.materialSlots[5]!]!.baseColorFactor = [0.113, 0.193, 0.246, 1]
        scene.materials[body.materialSlots[8]!]!.baseColorFactor = [0.39, 0.385, 0.384, 1]
        scene.materials[body.materialSlots[9]!]!.baseColorFactor = [0.0017, 0.003, 0.01, 1]
        scene.materials[body.materialSlots[13]!]!.baseColorFactor = [0.018, 0.007, 0.006, 1]
    }
}
