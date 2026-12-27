import Foundation
import PolyCore
import simd

// A shoulder-length set of interleaved locks. Each strand has its own root,
// arclength UVs, width and orientation. Units are 1/1000 of head height.
struct Flax {
    let unit: Double
    let origin: V
    private let swept: Bool
    private let fine: Bool
    private let asymmetrical: Bool
    // Long guides use the shoulder sweep. The new crown and mantle
    // have their own authored paths, independent of sampling resolution.
    private enum Guide { case fringe, underlayer, wave, draped }
    private var rng = Sweep()
    private var points = [V]()
    private var indices = [UInt32]()
    private var uv = [SIMD2<Float>]()
    private var normals = [SIMD3<Float>]()
    private var slots = [UInt32]()
    init(unit: Double, origin: V, swept: Bool = false, fine: Bool = false, asymmetrical: Bool = false) {
        self.swept = swept
        self.fine = fine
        self.asymmetrical = asymmetrical
        self.unit = unit
        self.origin = origin
    }

    // Interpolate from the small curl above the temple, over the crown
    // and around the ears. The foremost layers fall across the shoulder.
    private let sheets: [[V]] = [
        [
            [0, 750, 344], [22, 765, 369], [91, 798, 369], [157, 768, 342], [203, 695, 320], [221, 622, 320],
            [232, 503, 327], [272, 390, 335], [376, 291, 373], [372, 179, 405], [285, 99, 415], [258, -11, 441],
            [357, -157, 480], [461, -300, 437], [394, -430, 449], [266, -576, 469], [314, -716, 485],
            [433, -870, 466], [360, -1010, 474],
        ],
        [
            [0, 830, 294], [28, 866, 316], [103, 903, 298], [192, 855, 268], [249, 768, 241], [264, 660, 252],
            [289, 528, 258], [341, 433, 296], [431, 312, 329], [422, 190, 376], [342, 79, 421], [341, -41, 474],
            [434, -174, 441], [487, -291, 385], [455, -432, 411], [323, -583, 448], [346, -729, 455],
            [469, -883, 408], [433, -1023, 438],
        ],
        [
            [0, 934, 158], [46, 984, 164], [131, 985, 139], [219, 938, 131], [291, 834, 126], [320, 713, 119],
            [363, 569, 119], [388, 452, 158], [446, 325, 198], [455, 173, 262], [428, 29, 314], [391, -82, 357],
            [451, -221, 396], [519, -348, 365], [472, -481, 347], [418, -629, 368], [469, -774, 370],
            [539, -908, 373], [474, -1050, 405],
        ],
        [
            [0, 983, -38], [62, 1029, -36], [156, 1014, -50], [262, 920, -43], [329, 805, -67], [365, 695, -70],
            [402, 572, -68], [426, 443, -87], [428, 293, -117], [412, 171, -134], [368, 65, -198],
            [342, -32, -278], [337, -218, -362], [368, -326, -374], [444, -463, -406], [366, -619, -423],
            [333, -746, -418], [385, -873, -436], [446, -1032, -427],
        ],
        [
            [0, 925, -245], [52, 969, -271], [146, 956, -283], [225, 868, -311], [277, 772, -330],
            [309, 657, -335], [328, 512, -354], [365, 383, -373], [352, 262, -390], [299, 112, -388],
            [237, -23, -394], [234, -157, -411], [271, -284, -399], [336, -401, -411], [275, -540, -423],
            [247, -681, -445], [296, -811, -463], [347, -943, -450], [294, -1123, -451],
        ],
        [
            [0, 772, -411], [24, 794, -445], [75, 798, -464], [105, 727, -480], [130, 624, -492],
            [129, 525, -498], [134, 395, -512], [124, 295, -511], [93, 182, -494], [52, 57, -469],
            [26, -70, -459], [34, -167, -451], [60, -280, -463], [76, -393, -472], [39, -537, -484],
            [14, -670, -489], [41, -790, -505], [63, -945, -508], [22, -1094, -499],
        ],
    ]

    // A local fit to the upper forehead of this particular Iona mesh.
    // Roots start just under the skin. Some follow it closely and turn
    // out into the part, others curl back over the brow before lifting.
    private func forehead(_ x: Double, _ y: Double) -> Double {
        let d = y - 750
        let curvature = 0.00215 + 0.000003 * d + 0.000000008 * x * x
        return 348.5 - 0.41 * d - 0.0021 * d * d - curvature * x * x
    }
    private mutating func hairline(_ side: Double) {
        for i in 0..<880 {
            let s = pow(rng.rand(), 1.15)
            let wisp = i % 6 == 0
            let fine = i % 3 != 1
            let x = -3.4 + 186 * s
            let group = sin(0.134 * x + 3 * side)
            let arch = 26 * bell((x - 96 + 7 * side) / 58)
            let edge = 733 + arch + 11 * bell((x - 53) / 49) - 6 * bell((x - 7) / 18) - 39 * ease(119, 189, x) + 2 * sin(0.074 * x + side) + 3 * group
            let h = edge + 27 * rng.rand() + 7 * rng.signed() - (wisp ? 1 : 0)
            let z = forehead(x, h)
            let rise = (wisp ? 2.0 : 18.0) + 10 * rng.signed() + 6 * group
            let angle = 3.4 + 5 * rng.signed()
            let spread = (wisp ? 8 : 19) + 13 * rng.rand()
            let len = 1 - x / 220
            let sweep = 17 * sin(0.027 * x + side) + 8 * rng.signed()
            let over = 6 * rng.signed() + 18 * len
            let end = wisp ? 4.0 + 1.9 * rng.rand() : 5.1 + 2.8 * rng.rand()
            let p: [V] = [
                [x - 1, h - 3, z - 6], [x, h, z - 0.5],
                [x + angle, h + 0.39 * rise, z + 6], [x + spread, h + rise, z + 12],
                [x + 37, h + rise + 10 * len, z + 13 + over - 0.13 * x],
                [x + 53, h + rise + sweep - 8, z + over - 6],
                [152 + 82 * s, 739 - 72 * s + sweep, 349 - 61 * s + over],
                [191 + 66 * s, 681 - 84 * s + sweep, 336 - 73 * s + over],
                [244 + 67 * s, 535 - 96 * s, 326 - 88 * s + over],
            ]
            let width = (wisp ? 0.22 : fine ? 0.35 : 0.62) + 0.17 * rng.rand()
            ribbon(p: p.map { V(side * $0.x, $0.y, $0.z) }, side: side, layer: s, end: end,
                width: width, phase: group + s * 52, slot: UInt32(2 + 5 * rng.rand()), steps: 28)
        }
        // Low staggered tufts soften the part without hiding the scalp.
        for i in 0..<390 {
            let d = rng.rand() * 2.61
            let p = root(d)
            let phase = 12 * d + side
            let u = V(0, sin(.pi * d / 5), cos(.pi * d / 5))
            let shift = V(0, u.z, -u.y)
            let a = 0.8 + 9 * rng.rand() + 3.8 * rng.signed()
            let r = p + V(side * a + 3 * sin(4 * d) + 1.2 * sin(19 * d) - 2, 0, 0)
            let b = 15 * sin(phase) + 9 * rng.signed()
            let k = 11 * rng.signed() + 2 * sin(17 * d)
            let lift = 13 + 16 * rng.rand()
            let t = V(side, 0, 0)
            let guide = [
                r - u * 9, r, r + t * k + u * 8 + shift * (0.15 * b),
                r + t * (14 + k) + u * lift + shift * (0.6 * b),
                r + t * 48 + u * (lift + 6) + shift * b,
                r + t * 96 + u * (lift + 4) + shift * (b + k),
                r + t * 159 - u * 18 + shift * (b + 10),
            ]
            ribbon(p: guide, side: side, layer: d, end: 3.9 + 2 * rng.rand(),
                width: 0.34 + 0.34 * rng.rand(), phase: phase, slot: UInt32(1 + i % 6), steps: 18)
        }
    }

    // Fine, overlapping locks on the far side of the crown. Taper them
    // down the rear lengths so the part never turns into a hard outline.
    private mutating func crown(_ side: Double) {
        for i in 0..<467 {
            let d = (Double(i) + rng.rand()) / 467
            let x = cos(1.42 * d)
            let z = sin(1.42 * d)
            let b = 16 * sin(d * 21 + side) + 6 * rng.signed()
            let h = 19 * rng.rand()
            let lift = 13 * rng.signed()
            let u = 103 + 217 * d
            let v = 184 + 199 * x
            let angle = 15 * d + side
            var p: [V] = [
                [15, 842, -u], [58, 983 - 93 * d, -u - 11],
                [111 * x + 75, 976 - 128 * d, -u - 51],
                [165 * x + 65, 936 - 144 * d, -u - 95],
                [269 * x + 35, 851 - 142 * d, -u - 124],
                [342 * x + 17, 727 - 112 * d, -u - 144],
                [365 * x + 13, 591 - 101 * d, -u - 169],
                [383 * x + 11, 438 - 87 * d, -u - 166],
                [398 * x + 9, 319 - 52 * d, -u - 133],
                [415 * x + 13, 147, -u - 170],
                [430 * x, 66, -424 - z * 128],
                [391 * x, -89, -512 - z * 124],
                [355 * x, -238, -556 - z * 102],
                [402 * x, -375, -567 - z * 131],
                [v - 23, -521, -610 - z * 139],
                [v - 97, -690, -653 - z * 118],
                [v - 113, -872, -685 - z * 112],
            ]
            for j in p.indices {
                let g = Double(j)
                let swing = angle + g * 1.46
                let fly = i % 6 == 0 ? 19.0 : 4.0
                let wobble = 12 * sin(swing) + fly * rng.signed()
                p[j].x = side * (p[j].x + b + lift + wobble)
                p[j].y += lift + wobble + h
                p[j].z += b + 12 * cos(swing) + fly * rng.signed() - h
            }
            let slot = UInt32(max(1, min(5, Int(3.6 + 1.16 * sin(angle) + rng.signed()))))
            ribbon(p: p, side: side, layer: 3.25 + 1.35 * d, end: 14 + 2 * rng.rand(),
                width: i % 6 == 0 ? 0.41 : 0.91 + rng.rand(), phase: angle, slot: slot, steps: 52, guide: .draped)
        }
    }

    // Fill the space between the short temple layers and the rear sweep.
    // Each lock falls over the ear then turns behind the shoulder. The
    // outermost fibres follow a shallower arc than those next to the neck.
    private mutating func mantle(_ side: Double) {
        for i in 0..<710 {
            let u = (Double(i) + rng.rand()) / 710
            let a = 19 * u + side * 0.73
            let b = sin(a) + 0.42 * sin(4.2 * a)
            let seed = 10 * rng.signed()
            let gap = 12 * rng.signed()
            let loose = i % 7 == 0
            let lift = 10 * b + gap + (loose ? 16 : 0)
            let z = 132 - 398 * u
            let x = 321 + 21 * b - 61 * u
            let k = 24 * b + 33 * cos(1.9 * a) + seed
            let top = 202 - 199 * u + lift * 0.64
            var p: [V] = [
                [56, 868, z], [122, 961 - 92 * u, z + 6],
                [214, 924 - 87 * u, z + 8], [x, 824 - 67 * u, z + 49],
                [x + 34, 722, z + 36], [x + 62, 605, z + 13],
                [x + 73, 503 + k, z + 9], [x + 62, 380 + k, z + 31],
                [x + 108, 294 + k * 0.57, top],
                [434 + k, 210 + k * 0.29, top - 53 - u * 56],
                [412 + k, 139 + lift, top - 181 - u * 40],
                [453 + k, 115 + lift, top - 309 - u * 19],
                [491 + k, 62 + lift, -271 - 165 * u],
                [472 + k, -83 + k, -475 - 86 * u],
                [443 + k, -252, -526 - 73 * u],
                [381 + k, -404, -580 - 73 * u],
                [434 + k, -594, -648 - 68 * u],
                [506 + k, -720, -653 - 68 * u],
                [428 + k, -870, -637 - 68 * u],
                [410 + k, -1040, -673 - 68 * u],
            ]
            for j in p.indices {
                let t = Double(j)
                let fly = loose ? 19.0 : 5.0
                p[j].x += lift + fly * cos(seed + 0.69 * t) + 5 * rng.signed()
                p[j].x *= side
                p[j].y += gap + fly * sin(seed + t)
                p[j].z += fly * cos(1.7 * t + seed) + 5 * rng.signed() + 18 * sin(a + 0.6 * t)
            }
            let shade = min(6, max(1, Int(4.5 - 1.2 * u + 0.87 * b + rng.signed())))
            let width = loose ? 0.35 : 0.72 + 1.31 * rng.rand()
            ribbon(p: p, side: side, layer: 2.85 + u, end: 16 + 2.9 * rng.rand(),
                width: width, phase: a, slot: UInt32(shade), steps: 60, guide: .draped)
        }
    }

    // Neighbouring locks share a broad wave. Within each one fine fibres
    // separate, cross and settle again. Avoid a hard turn at the shoulder.
    private func loosen(_ p: V, _ layer: Double, _ side: Double, _ phase: Double,
        _ seed: Double, _ guide: Guide, _ width: Double, _ t: Double) -> V {
        guard guide == .wave || guide == .underlayer else { return p }
        var q = p
        let y = p.y
        let fan = ease(0, 0.18, t)
        let crown = ease(575, 817, y)
        let fall = ease(650, 166, y)
        let fly = width < 0.5
        let breadth = fly ? 9.0 : 3.4
        let roll = 0.5 * phase + side * 0.64
        let drift = 0.0085 * y + seed
        let amp = (breadth + fall * (fly ? 18 : 6)) * fan
        q.x += side * amp * (0.72 * sin(drift + 0.64 * sin(seed)) + 0.48 * sin(1.7 * drift + seed))
        q.z += amp * (0.61 * cos(drift * 1.19 + seed) + 0.42 * sin(2.2 * drift))
        q.y += amp * (0.63 * sin(seed * 2) + 0.39 * sin(drift))
        let wave = fall * (1 - crown)
        q.x += side * wave * (24 * sin(y / 125 + roll) + 9 * cos(y / 84 + phase))
        q.y += wave * (38 * sin(roll) + 20 * cos(1.74 * phase) + 13 * sin(seed))
        q.z += wave * (37 * sin(roll + 1.52) + 20 * sin(y / 84 + 1.4 * roll))
        let front = guide == .underlayer ? (layer < 1.1 ? 1.0 : 0.0) : (layer < 2.31 ? 1.0 : 0.0)
        let bend = bell((y - 110) / 184)
        q.z += front * bend * (62 + 36 * sin(roll + 3) + 12 * cos(seed))
        q.x += side * front * bend * (9 + 16 * sin(phase))
        let over = ease(382 + 62 * cos(roll), 15 + 42 * sin(phase), y)
        let drop = ease(20, -556, y)
        if front == 0 {
            // The hair behind the ear flows over the back of the collar.
            let back = -464 - 176 * drop - 38 * sin(roll + 1.5)
            let ripple = 37 * sin(y / 97 + roll * 0.53) + 10 * sin(drift)
            let dz = (guide == .underlayer ? -5.0 : 0.0) - 20 * cos(phase)
            let volume = 56 * ease(2.31, 4.5, layer)
            q.z += (back + ripple + dz - volume - q.z) * over
            q.x -= side * 34 * ease(205, -155, y)
        } else {
            q.z -= (77 + 24 * cos(phase)) * bell((y - 236) / 182) * ease(0.83, 2.35, layer)
            let start = 529 + 144 * drop + 33 * cos(roll) + 17 * cos(drift)
            let margin = ease(150, -78, y)
            if q.z < start { q.z += 0.88 * (start - q.z) * margin }
            let light = sin(0.014 * y + 0.65 * layer + side)
            q.x -= side * 30 * fall * (0.62 + light * 0.39)
        }
        if guide == .wave {
            q.x += side * 32 * bell((y - 797) / 160) * bell((layer - 2.94) / 0.91)
            let ridge = 3 * sin(4 * layer) + 1.2 * sin(19 * layer) - 2
            q.x += ridge * (1 - fan)
            q.y -= 6 * crown * fan
        }
        return q
    }

    private func spline(_ p: [V], _ r: Double) -> V {
        let i = min(p.count - 2, max(0, Int(r)))
        let f = clamp(r - Double(i))
        let g = 1 - f
        let a = p[max(0, i - 1)]
        let b = p[i]
        let c = p[i + 1]
        let d = p[min(i + 2, p.count - 1)]
        let x = a * (g * g * g) + b * (4 - 6 * f * f + 3 * f * f * f)
        let y = c * (4 - 6 * g * g + 3 * g * g * g) + d * (f * f * f)
        return (x + y) / 6
    }

    // The pigment streaks follow the fibres even around a bend. Vary
    // the distance to the lighter ends within and between neighboring locks.
    private func pigment() throws -> ImageResource {
        let w = 2048
        let h = 512
        var data = [UInt8](repeating: 255, count: w * h * 4)
        var gen = Sweep()
        var band = [Double]()
        for _ in 0..<w { band.append(gen.signed()) }
        for x in 0..<w {
            let u = Double(x)
            let offset = 0.041 * sin(u * 0.091) + 0.026 * sin(u * 0.026) + 0.017 * band[x]
            for y in 0..<h {
                let t = Double(y) / Double(h - 1)
                let s = u + 3.4 * sin(19 * t + 0.009 * u) + 1.67 * cos(27 * t + 0.031 * u)
                let k = Int(s + Double(w))
                let f = s + Double(w) - Double(k)
                let noise = band[k % w] * (1 - f) + band[(k + 1) % w] * f
                let r = 0.114 * sin(s * 1.39) + 0.071 * sin(s * 0.728) + 0.219 * noise + 0.031 * gen.signed()
                let root = ease(0.007, 0.254, t - offset)
                let base = mix([0.471, 0.425, 0.411], [0.937, 0.893, 0.825], root)
                let fiber = fine ? mix([0.567, 0.501, 0.469], [0.957, 0.896, 0.818],
                    ease(0.029, 0.227, t - offset)) : base
                let color = (fiber + V(repeating: fine ? 0.59 * r : r)) * (1 + 0.049 * sin(t * 30 + u * 0.012))
                let n = (y * w + x) * 4
                for c in 0..<3 { data[n + c] = UInt8(255 * clamp(color[c]) + 0.5) }
            }
        }
        let bytes = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(data), width: w, height: h, isSRGB: true).get()
        return ImageResource(name: "Flax • root to tip", format: .png, width: w, height: h, encodedBytes: bytes)
    }

    // Forehead wisps, including the short tapered ones right at the part.
    private mutating func down(side: Double) {
        for _ in 0..<164 {
            let s = rng.rand()
            let width = 0.35 + 0.42 * rng.rand()
            let x = 1.7 + pow(s, 1.84) * 150 + 1.8 * rng.signed()
            let a = 748 + 21 * sin(2.61 * s) + 9 * rng.signed()
            let z = 348 - 0.38 * (a - 750) - 0.0021 * x * x
            let h = 15 + 14 * rng.signed()
            let root: [V] = [
                [x, a, z - 6], [x + 1, a + 4, z + 3], [x + 6, a + h, z + 10], [x + 21, a + h + 9, z + 15],
                [x + 39, a + h + 20, z + 14], [x + 80, a + h - 3, z + 19],
                [195 + 37 * s, 719 - 27 * s, 339 - 26 * s],
            ]
            ribbon(
                p: root.map { V(side * $0.x, $0.y, $0.z) }, side: side, layer: s, end: 2.25 + 3.7 * rng.rand(),
                width: width, phase: s * 53, slot: UInt32(1 + 5 * rng.rand()), steps: 22)
        }
    }
    private mutating func fringe(side: Double) {
        for i in 0..<101 {
            let s = pow(rng.rand(), 1.46)
            let start = 1 + 145 * s
            let height = 759 + 16 * bell((s - 0.61) / 0.28) + 12 * rng.signed()
            let lip = 351 - 45 * s * s - 8 * s - (height - 750) * 0.39
            let fall = 24 * rng.signed()
            let p: [V] = [
                [start, height - 4, lip - 6], [start + 6, height + 5, lip + 2],
                [start + 32, height + 11 + fall, lip + 6], [start + 68, height + 14 + fall, lip + 1],
                [174 + 37 * s, 751 - 38 * s + fall, 329 - 26 * s], [198 + 30 * s, 675 + fall, 308],
                [218 + 27 * s, 580, 331], [241 + 22 * s, 488, 340], [299, 385, 357],
            ]
            let path = p.map { V(side * $0.x, $0.y, $0.z) }
            ribbon(
                p: path, side: side, layer: s, end: 2.3 + 4.7 * rng.rand(), width: 0.30 + 0.33 * rng.rand(),
                phase: 11 * s, slot: UInt32(i % 4 + 2), steps: 38)
        }
    }
    private func root(_ depth: Double) -> V {
        let outline: [V] = [
            [0, 751, 348], [0, 791, 328], [0, 830, 302], [0, 889, 245], [0, 934, 181], [0, 976, 83],
            [0, 993, -38], [0, 979, -150], [0, 925, -260], [0, 859, -351], [0, 772, -417],
        ]
        let i = min(9, Int(2 * depth))
        return mix(outline[i], outline[i + 1], depth * 2 - Double(i))
    }

    // Locks rooted farther down the scalp. The underlayer sits behind
    // the shoulders, and the temple layer clears the sweater in front.
    private mutating func layers(side: Double) {
        for i in 0..<435 {
            let u = rng.rand()
            let h = rng.rand()
            let front = i >= 205
            let group = Double(Int(u * 12))
            let phase = group * 1.4 + side + 0.67 * rng.signed()
            let lift = 10 * rng.signed()
            let outer = sin(phase) * 25
            let wave = 0.58 * sin(phase) + 0.14 * rng.signed()
            var path = [V]()
            if !front {
                let a = u * 1.65
                let x = 185 * cos(a)
                let z = 33 - 364 * sin(a)
                let peak = 717 + 34 * h
                let foot = 264 * cos(a)
                let high = 43 - 445 * sin(a)
                let far = 352 * cos(a)
                let spread = 10 + 31 * h
                path = [
                    [x, peak, z], [foot, 644, high], [far * 0.90, 519, high - 17], [far + spread, 433, high - 31],
                    [far + spread, 355, high - 55], [far, 173, -255 - 253 * u],
                ]
                for j in 0...7 {
                    let b = Double(j)
                    path.append([
                        far + 24 + spread * sin(b * 1.25 + wave), 50 - 160 * b,
                        -473 - 115 * u - 41 * sin(1.5 * b + phase),
                    ])
                }
            } else {
                let inner = V(0, 1, 0)
                let x = 236 + u * 97
                let z = 283 - 213 * u
                let fall = 14 * side + 38 * wave
                path = [
                    [x - 57, 695, z - 97], [x - 13, 583, z - 1], [x + 9, 484, z + 23],
                    [x + 51, 396, z + 34], [x + 64, 306, z + 39], [x + 39, 188, z + 80],
                    [x + 3 + 33 * u, 81, 363 - 83 * u], [209 + 162 * u, -42, 439 - 25 * u],
                ]
                for j in 0...7 {
                    let b = Double(j)
                    let curve = sin(b * 1.5 + 0.58 + wave * 2.0)
                    let near = 186 + 186 * u + curve * (30 + 18 * u)
                    let q = V(
                        near, -145 - b * 144, 502 + 159 * ease(0, 2.25, b) - 17 * u + 8 * sin(1.42 * b + phase))
                    path.append(q + inner * fall)
                }
            }
            for j in path.indices {
                let b = Double(j)
                let d = sin(b * 0.96 + phase)
                path[j].x += 7 * rng.signed() + 0.82 * outer + lift + 12 * d
                path[j].x *= side
                path[j].y += 9 * rng.signed() + lift
                path[j].z += 8 * rng.signed() + 0.82 * lift + 10 * d
            }
            let width = (i % 4 == 0 ? 0.85 : front ? 3.9 : 11.5) * (1 + 0.32 * rng.signed())
            let shade = front ? 3.20 + u * 0.62 : 2.68
            let k = UInt32(max(0, min(5, Int(shade + 1.2 * sin(phase) + 0.93 * h))))
            ribbon(
                p: path, side: side, layer: front ? u : 2.52 + 1.23 * u, end: Double(path.count - 1) - 1.6 * h,
                width: fine ? width * (front ? 0.41 : 0.16) : width,
                phase: phase, slot: fine && !front ? min(3, k) : k, steps: 68, guide: .underlayer)
        }
    }

    private mutating func grow(side: Double, index: Int, count: Int) {
        let fine = index % 5 == 1 || index % 5 == 3
        let stray = index % 6 == 0
        let temple = index % 11 == 2
        let width = stray ? 0.35 + 0.31 * rng.rand() : fine ? 0.55 + 0.65 * rng.rand() : 1.46 + 2.57 * rng.rand()
        let stroke = self.fine ? width * (stray ? 0.67 : fine ? 0.69 : 0.51) : width
        let g = (Double(index) + rng.rand()) / Double(count)
        let layer = temple ? g * 0.68 : g < 0.565 ? g * 4.06 : 2.33 + (g - 0.565) * 6.132
        let group = floor(layer * 7)
        let local = layer * 7 - group
        let front = ease(2.33, 0.9, layer)
        let phase = group * 1.673 + side * 0.663
        let fringe = ease(0.40, 0.016, layer)
        let hairline = (0.5 + 0.49 * sin(phase + local * 9 + side)) * fringe
        let start = 111 * hairline
        let out = sin(phase) * 4 + rng.signed() * 9
        let gloss = 0.28 * cos(phase) + 0.39 * rng.signed() + 0.08 * out / 10
        let sweep = rng.signed() * 0.31 + phase
        let end = self.fine ? 15.7 + 3.25 * rng.rand() : 16.1 + 2.9 * rng.rand()
        let spread = stray ? 20 + 44 * rng.rand() : fine ? 10.0 : 5.0
        let part = 2.30 + rng.signed() * 4.0 + sin(2 * layer + side) * 1.82 + side * 1.2 * sin(3 * layer)
        let delay = 19 * side + 23 * sin(6 * layer + side) + 5 * (local - 0.5)
        let fly = stray ? rng.signed() : 0
        var p = [V]()
        for k in sheets[0].indices {
            let ix = min(sheets.count - 2, Int(layer))
            var a = mix(sheets[ix][k], sheets[ix + 1][k], layer - Double(ix))
            let d = Double(k)
            let head = ease(6, 2, d)
            let wave = ease(4, 9, d)
            let gain = ease(0, 2, d)
            let fuzz = spread * gain
            a.x += part * ease(4, 1, d)
            a.x +=
                gain * (out + 4.5 * sin(d * 1.2 + sweep) + wave * 19 * sin(d * 1.57 + 0.72 * layer + 0.51 * side))
            a.x += fuzz * (0.25 * rng.signed() + fly + 0.67 * sin(1.31 * d + sweep))
            a.y += head * gain * (out + 8 * sin(phase) + fuzz * 0.52)
            a.y += wave * (delay + 11 * sin(phase + d * 0.57) * front)
            a.y += fuzz * (0.68 * cos(d + sweep) + 0.23 * rng.signed())
            a.z += gain * (5 * sin(d * 0.8 + phase) + 11 * cos(sweep) + 17 * wave * sin(1.2 * d + phase))
            a.z += fuzz * (0.57 * rng.signed() + 0.76 * cos(d * 1.38 + sweep))
            if k == 0 {
                var foot = root(layer)
                foot.y += hairline * 19 + fringe * 8 * cos(phase + local * 3.9)
                foot.z -= 0.00205 * start * start + 0.41 * (foot.y - root(layer).y)
                let up = V(0, sin(.pi * layer / 5), cos(.pi * layer / 5))
                let deep = foot - up * 7.6
                p.append(V(side * (part - 0.7 + start), deep.y, deep.z))
                a = foot + up * (-0.4 + rng.signed() * 2.1)
                a.x = part + 0.42 + start
            }
            if k == 1 || k == 2 {
                a.x += start * (k == 1 ? 0.85 : 0.47)
                a.z -= hairline * (k == 1 ? 43 : 37)
                a.y -= hairline * (k == 1 ? -3 : 21)
            }
            let curl = ease(4, 10, d)
            if layer < 2.31 {
                let over = ease(260, -154, a.y)
                let bend = ease(25, -461, a.y)
                let pathZ =
                    533 + 193 * bend - 26 * layer + 24 * cos(d * 1.19 + layer * 1.88 + 0.41 * side) + 0.96 * fuzz
                    * fly + 8 * cos(sweep) + 0.43 * fuzz
                a.z += over * (pathZ - a.z) * 0.98
                a.x -= (0.1 * bend + 0.014 * over) * a.x
                a.x += curl * 10 * sin(sweep + 0.9 * d) - 30 * curl * front
                a.x -= 25 * bell((a.y - 180) / 123) * front
                a.x += 23 * bell((a.y - 97) / 130) * ease(0.55, 1.5, layer)
                a.x += side * 14 * curl * cos(0.67 * d)
                a.z += 23 * bell((a.y - 284) / 120) * front
                a.x += 13 * bell((a.y - 528) / 115) * front
            } else {
                a.x -= 107 * ease(470, 15, a.y) * ease(3.4, 4.4, layer)
                a.z -= 185 * ease(263, -155, a.y)
            }
            a.x += 17 * bell((a.y - 615) / 143) * ease(0.35, 2.55, layer)
            a.x += 17 * bell((a.y - 387) / 120) * ease(0.48, 1.6, layer)
            a.x *= side
            p.append(a)
        }
        let shade =
            3.73 + 0.32 * front + gloss * 1.48 + 0.78 * cos(layer * 6.5 + 0.95) + 0.92 * ease(0.55, 0, layer)
        let streak = self.fine
            ? 0.83 * cos(7 * layer + side * 0.51) - 0.55 * ease(1.75, 3, layer) : 0
        let slot = UInt32(max(0, min(6, Int((shade + streak).rounded()))))
        ribbon(p: p, side: side, layer: layer, end: end, width: stroke,
            phase: sweep, slot: slot, steps: self.fine ? 74 : 94, guide: .wave)
    }

    // Sweep away from the temple to expose the eye in profile. Bring
    // strands forward again at different heights to clear the sweater.
    private func sideSweep(_ p: V, _ depth: Double, _ phase: Double, _ guide: Guide, _ side: Double)
        -> V
    {
        let y = p.y
        let t = guide == .underlayer ? depth / 1.9 : depth / 2.35
        let bias = sin(phase * 0.43)
        let start = ease(790, 497, y)
        let front = ease(2.62, 2.13, depth)
        let drop = ease(444, 167, y)
        let shoulder = fine
            ? ease(344 + 47 * bias - 54 * t, -109 - 44 * t, y)
            : ease((side > 0 ? 246 : 157) + 32 * bias - 38 * t, -145 - 36 * t, y)
        let rear = ease(1.68, 2.81, depth)
        let part = 27 * cos(phase * 0.32 + y / 105)
        var q = p
        let tuck = 29 * bell((y - 492) / 151) + 36 * bell((y - 122) / 145)
        q.x += side * start * front * tuck
        if front > 0 {
            let bend = 19 * sin((y - 140) / 128 + phase * 0.082)
            let z =
                229 - 173 * t + 45 * bell((y - 623) / 210) - 113 * drop
                + 0.179 * (p.z - 300) + 14 * bias + bend + 0.43 * part
            let groom = side > 0 ? z + 34 * bell((y - 340) / 124) + 19 : z - 54 * bell((y - 219) / 150)
            q.z += (groom - p.z) * start * front * (1 - shoulder)
        }
        q.x += side * rear * 84 * bell((y - 58) / 240)
        q.z +=
            rear * (37 * sin((y - 15) / 71 + 1.4 * t + 0.3 * bias) + 124 * ease(250, -200, y))
            * ease(808, 393, y)
        q.x += side * 11 * bell((y - 512) / 126) * ease(0, 1.3, depth)
        return q
    }

    // Sweep the camera-facing section around the cheek and over the back
    // of the shoulder. Heights run from the temple to below the collar.
    private let cascade: [V] = [
        [213, 700, 319], [233, 600, 268], [271, 500, 191],
        [324, 400, 129], [386, 300, -10], [375, 200, -80],
        [412, 100, -40], [540, 0, -149], [554, -100, -364],
        [486, -200, -491], [451, -300, -557], [437, -400, -585],
        [469, -500, -614], [438, -600, -654], [368, -700, -682],
        [344, -800, -656], [391, -900, -674], [423, -1000, -715],
        [411, -1100, -703],
    ]

    private func overShoulder(_ p: V, side: Double, layer: Double, guide: Guide,
        phase: Double, seed: Double, width: Double) -> V {
        let front = guide == .underlayer ? layer < 1.1 : layer < 2.31
        guard front && (guide == .underlayer || guide == .wave) else { return p }
        var q = p
        let y = p.y
        let a = 0.54 * phase + side
        let d = guide == .underlayer ? layer * 0.65 + 0.3 : layer / 2.31
        if side < 0 {
            q.z -= bell((y - 37) / 131) * (202 + 34 * cos(a))
            return q
        }
        let curve = 0.009 * y + a
        let fly = width < 0.5 ? 2.1 : 1.0
        let lag = 33 * sin(a) + 17 * cos(phase) + 12 * sin(seed)
        let drop = ease(540, 213, y)
        let t = clamp((700 - y + (lag - 22 * d) * drop) / 1800)
        let c = spline(cascade, t * 18)
        let fade = ease(721, 435, y)
        let crest = 23 * sin(curve) + 12 * sin(seed + 1.4 * curve) * fly
        let spread = 46 * sin(curve * 1.1 + 2 * d) + 12 * cos(seed + 1.4 * curve) * fly
        let curtain = ease(0.74, 0.07, d) * bell((y - 168) / 133)
        let outer = c.x + 93 * d + crest + 0.22 * (p.x - 341) - 150 * curtain
        let depth = c.z - (166 - 63 * ease(122, -170, y)) * d + spread + 127 * curtain
        q.x += (outer - q.x) * fade
        let collar = bell((y - 2) / 99)
        q.x = max(q.x, collar * (486 + 53 * d + 0.6 * crest))
        q.z += (depth - q.z) * fade
        if y < 62 {
            let edge = -416 - 165 * ease(-33, -395, y)
            q.z = mix(q, V(q.x, q.y, min(q.z, edge + 41 * ease(387, 550, q.x) + 0.21 * spread)), ease(45, -181, y)).z
        }
        return q
    }

    // Each skinned vertex needs its own record in scene.json. Spend those
    // records on the bends. Retain the buried root, emergence and final tip.
    private func samples(_ p: [V], steps: Int) -> [Int] {
        var ids = Array(0...steps)
        let count = (steps * 3) / 5 + 1
        while ids.count > count {
            var cheapest = 2
            var cost = Double.infinity
            for j in 2..<(ids.count - 1) {
                let a = p[ids[j - 1]]
                let b = p[ids[j]]
                let c = p[ids[j + 1]]
                let v = c - a
                let vv = max(1e-12, simd_length_squared(v))
                let error = simd_length_squared(b - a - v * clamp(simd_dot(b - a, v) / vv))
                let penalty = ids[j] < 6 ? 2.3 : 1.0
                let score = (error + 0.000035 * vv) * penalty
                if score < cost {
                    cost = score
                    cheapest = j
                }
            }
            ids.remove(at: cheapest)
        }
        return ids
    }

    private mutating func ribbon(
        p: [V], side: Double, layer: Double, end: Double, width: Double, phase: Double, slot: UInt32,
        steps: Int, guide: Guide = .fringe
    ) {
        var path = [V]()
        let seed = fine ? rng.rand() * 24 : 0
        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let r = end * (0.60 * t + 0.40 * t * t)
            let c = spline(p, r)
            let styled = swept && guide != .draped ? sideSweep(c, layer, phase, guide, side) : c
            let curl = fine ? loosen(styled, layer, side, phase, seed, guide, width, t) : styled
            path.append(asymmetrical
                ? overShoulder(curl, side: side, layer: layer, guide: guide, phase: phase, seed: seed, width: width)
                : curl)
        }
        if fine && (guide == .underlayer || guide == .wave) {
            // Soften abrupt changes in curvature where the guides leave
            // the shoulders. Keep the first few root segments fixed.
            for _ in 0..<3 {
                let old = path
                for i in 4..<(path.count - 1) {
                    path[i] = old[i] * 0.5 + (old[i - 1] + old[i + 1]) * 0.25
                }
            }
        }
        let u = 0.022 + 0.956 * rng.rand()
        let grad = 0.78 + rng.rand() * 0.22
        let twist = rng.signed() * 0.26
        let base = UInt32(points.count)
        var flow = 0.0
        var prev = V.zero
        let retained = fine ? samples(path, steps: steps) : Array(0...steps)
        for (index, i) in retained.enumerated() {
            let t = Double(i) / Double(steps)
            let q = path[i]
            if index > 0 { flow += simd_distance(path[retained[index - 1]], q) }
            let tangent = simd_normalize(path[min(steps, i + 1)] - path[max(0, i - 1)])
            let w = min(1.0, layer * 0.25)
            let sweepAngle = swept ? 0.48 * ease(820, 531, q.y) * ease(-124, 282, q.y) : 0.0
            let a = sweepAngle + 0.19 + 0.71 * w + 0.16 * sin(phase * 0.28 + 13 * t) + twist * 0.54
            let z = 1.07 - 2.0 * ease(2.4, 4.8, layer)
            let desired = V(side * a, 0.23 + 0.92 * ease(677, 900, q.y), z)
            var cross = simd_cross(desired, tangent)
            if simd_length(cross) < 0.0001 { cross = prev }
            var axis = simd_normalize(cross)
            if simd_dot(prev, axis) < 0 { axis = -axis }
            if i > 0 {
                axis = simd_normalize(axis + prev * 0.82)
                axis = simd_normalize(axis - simd_dot(axis, tangent) * tangent)
            }
            prev = axis
            let normal = simd_normalize(simd_cross(tangent, axis))
            let tap = 0.035 + 0.965 * ease(1, 0.78, t)
            let rootScale = fine ? (0.41 + 0.59 * ease(0, 0.09, t)) : (0.12 + 0.88 * ease(0, 0.134, t))
            let half = 0.5 * width * tap * rootScale
            for s in [-1.0, 1.0] {
                points.append(origin + (q + s * half * axis) * (unit / 1000))
                let norm = simd_normalize(normal + s * axis * 0.071)
                normals.append(SIMD3<Float>(norm))
                uv.append(SIMD2(Float(u + s * width / 2100), Float(min(0.99, grad * flow / 2220))))
            }
            if i > 0 {
                let j = base + UInt32(index * 2)
                indices += [j - 2, j, j - 1, j - 1, j, j + 1]
                slots += [slot, slot]
            }
        }
    }
    mutating func style(_ scene: inout DocumentSnapshot) throws {
        guard let id = scene.objects.values.first(where: { $0.name.hasSuffix("• Flax") })?.id,
            var obj = scene.objects[id], var hair = obj.kind.meshData, let bind = hair.skinBinding,
            hair.materialSlots.count == 7,
            swept ? bind.vertexWeights.count == 603104 : Set(bind.vertexWeights.values).count == 1,
            let influence = bind.vertexWeights.values.first(where: { $0.weights.x == 1 })
        else {
            throw PolyCoreError.invalidOperation("Expected the skinned Flax study.")
        }
        let tex = try pigment()
        scene.images[tex.id] = tex
        let colors: [V] = fine ? [
            [0.23, 0.15, 0.103], [0.32, 0.23, 0.16], [0.425, 0.31, 0.215],
            [0.568, 0.42, 0.29], [0.690, 0.539, 0.39], [0.808, 0.68, 0.515], [0.955, 0.844, 0.694],
        ] : [
            [0.13, 0.079, 0.052], [0.205, 0.147, 0.095], [0.34, 0.254, 0.163],
            [0.487, 0.35, 0.214], [0.639, 0.476, 0.292], [0.803, 0.662, 0.431], [0.944, 0.832, 0.625],
        ]
        for (i, key) in hair.materialSlots.enumerated() {
            guard let key, var m = scene.materials[key], m.name.hasPrefix("Flax") else {
                throw PolyCoreError.invalidOperation("Missing flax materials.")
            }
            m.baseColorFactor = SIMD4(colors[i], 1)
            m.baseColorTexture = TextureBinding(imageID: tex.id, wrapS: .clampToEdge, wrapT: .clampToEdge)
            m.roughnessFactor = fine ? 0.312 : 0.259
            m.metallicFactor = fine ? 0.034 : 0.090
            m.anisotropy = 0.74
            m.hairRoughness = 0
            scene.materials[key] = m
        }
        for side in [-1.0, 1.0] {
            let count = fine ? 2660 : 1190
            for index in 0..<count { grow(side: side, index: index, count: count) }
            layers(side: side)
            if fine { hairline(side) } else { fringe(side: side) }
        }
        if fine {
            for side in [-1.0, 1.0] { mantle(side) }
            for side in [-1.0, 1.0] { crown(side) }
        } else {
            for side in [-1.0, 1.0] { down(side: side) }
        }
        let raw = try MeshHandle.buildFromRaw(
            id: hair.meshID, positions: points, faceCornerCounts: Array(repeating: 3, count: slots.count),
            faceVertexIndices: indices, cornerUVs: indices.map { uv[Int($0)] },
            cornerNormals: indices.map { normals[Int($0)] }, faceMaterialSlots: slots
        ).get()
        let mesh = raw.mesh
        print("Hair", mesh.vertexCount, raw.status, raw.diagnostics.prefix(2))
        precondition(mesh.vertexCount == points.count && mesh.faceCount == slots.count)
        scene.meshes[mesh.meshID] = mesh
        guard let rig = scene.skeletons[bind.skeletonID] else {
            throw PolyCoreError.invalidOperation("Missing Iona skeleton.")
        }
        let bones = try HumanBones(rig)
        guard let chest = rig.joints.firstIndex(where: { $0.id == bones.chest }),
            let head = rig.joints.firstIndex(where: { $0.id == bones.head }),
            head == Int(influence.jointIndices.x)
        else {
            throw PolyCoreError.invalidOperation("Missing Iona skull binding.")
        }
        // The upper portion follows the skull exactly. Lower fibres drape
        // over the moving shoulders, with a smaller contribution from the head.
        let weights = Dictionary(
            uniqueKeysWithValues: mesh.vertices.map { vertex in
                let q = (V(pgVec3d: vertex.position) - origin) / unit
                let mix = Float(ease(0.26, -0.52, q.y) * (0.674 + 0.085 * sin(q.z * 8)))
                if mix == 0 { return (vertex.id, influence) }
                let w = VertexSkinInfluence(
                    jointIndices: [UInt16(head), UInt16(chest), 0, 0], weights: [1 - mix, mix, 0, 0])
                return (vertex.id, w)
            })
        hair.skinBinding = MeshSkinBinding(
            skeletonID: bind.skeletonID, vertexWeights: weights, useDualQuaternion: bind.useDualQuaternion)
        obj.kind = .mesh(hair)
        scene.objects[id] = obj
    }
}
