import Foundation
import PolyCore
import simd

// Profile and cross sections in thousandths of Iona's head height.
// Each row follows the existing quad strip on both sides of the midline.
struct NasalStudy {
    let unit: Double
    let origin: V
    private struct Section {
        let center: UInt64
        let v: Double
        let points: [V]
        init(_ center: UInt64, _ v: Double, _ pts: [V]) {
            self.center = center
            self.v = v
            points = pts
        }
    }
    private let sections: [Section] = [
        Section(344, 498, [[0, 494, 388], [10, 493, 386], [22, 492, 381], [34, 491, 373]]),
        Section(20099, 479, [[0, 472, 397], [10, 471, 395], [22, 471, 386], [34, 471, 374]]),
        Section(5045, 461, [[0, 450, 405], [10, 449, 402], [22, 449, 390], [34, 450, 376], [44, 453, 367]]),
        Section(20093, 443, [[0, 428, 413], [11, 428, 410], [23, 429, 396], [35, 431, 379], [47, 434, 369]]),
        Section(328, 427, [[0, 406, 420], [11, 406, 417], [23, 407, 401], [36, 410, 385], [54, 416, 372]]),
        Section(
            19983, 411,
            [[0, 385, 428], [12, 385, 425], [24, 386, 409], [37, 391, 391], [54, 396, 376], [73, 399, 372]]),
        Section(
            5015, 397,
            [[0, 365, 438], [13, 365, 435], [26, 368, 418], [38, 373, 399], [54, 378, 380], [72, 384, 373]]),
        Section(
            19977, 382,
            [
                [0, 346, 444], [14, 349, 440], [27, 353, 424], [39, 357, 406], [52, 361, 393], [69, 369, 373],
                [94, 376, 370],
            ]),
        Section(
            312, 366,
            [
                [0, 331, 443.5], [14, 335, 438], [28, 337, 422], [41, 343, 415], [53, 345, 406], [64, 354, 375],
                [89, 362, 369],
            ]),
        Section(
            19849, 350,
            [
                [0, 316, 438.8], [14, 323, 428.5], [29, 327, 417], [42, 329, 417], [54, 334, 406], [62, 340, 374],
                [87, 347, 367],
            ]),
        Section(
            4980, 336,
            [
                [0, 302, 430], [13, 312, 415], [29, 315, 407], [43, 316, 413], [53, 320, 401], [61, 327, 373],
                [87, 333, 364],
            ]),
        Section(
            19842, 323,
            [
                [0, 291, 407], [14, 302, 391], [27, 301, 393], [40, 306, 397], [52, 307, 381], [63, 315, 370],
                [88, 319, 361],
            ]),
        Section(
            296, 312,
            [
                [0, 290, 384], [13, 294, 381], [27, 295, 380], [41, 295, 377], [54, 298, 372], [70, 303, 365],
                [95, 307, 360],
            ]),
        Section(
            20847, 300,
            [[0, 286, 376], [13, 287, 377], [27, 289, 377], [42, 291, 373], [57, 293, 370], [75, 296, 365]]),
    ]

    func sculpt(_ scene: inout DocumentSnapshot, _ body: MeshObjectData) throws {
        guard let mesh = scene.meshes[body.meshID], mesh.vertexCount == 39170,
            let sk = body.materialSlots[0], let skin = scene.materials[sk],
            let map = skin.baseColorTexture, scene.images[map.imageID]?.name == "Pearl • jaw",
            let layer = map.uvLayerID, var uv = mesh.uvCoordinates(layerID: layer)
        else { throw PolyCoreError.invalidOperation("Start with Iona's chin study.") }
        let vertices = mesh.vertices
        let corners = mesh.corners
        let ix = Dictionary(uniqueKeysWithValues: vertices.indices.map { (vertices[$0].id, $0) })
        var neighbors = [Int: Set<Int>]()
        var diagonal = [Int: Set<Int>]()
        var locked = Set<Int>()
        for f in mesh.faces {
            let a = Int(f.cornerStart)
            let n = Int(f.cornerCount)
            for j in 0..<n {
                let i = ix[corners[a + j].vertexID]!
                if f.materialSlot != 0 {
                    locked.insert(i)
                    continue
                }
                let x = ix[corners[a + (j + n - 1) % n].vertexID]!
                let y = ix[corners[a + (j + 1) % n].vertexID]!
                neighbors[i, default: []].formUnion([x, y])
                diagonal[x, default: []].insert(y)
                diagonal[y, default: []].insert(x)
            }
        }
        let old = vertices.map { V(pgVec3d: $0.position) }
        var changed = old
        var projected = [Int: SIMD2<Float>]()
        for row in sections {
            guard let i = ix[row.center], let ring = neighbors[i], ring.count == 4 else {
                throw PolyCoreError.invalidOperation("Missing bridge or alar ring.")
            }
            for s in [-1.0, 1.0] {
                var prior = i
                var k = i
                for (j, p) in row.points.enumerated() {
                    if j == 1 { k = ring.max { s * old[$0].x < s * old[$1].x }! }
                    if j > 1 {
                        let next = neighbors[k]!.filter { $0 != prior && !diagonal[prior]!.contains($0) }
                        guard next.count == 1, let value = next.first else {
                            throw PolyCoreError.invalidOperation("Ambiguous nose strip.")
                        }
                        prior = k
                        k = value
                    }
                    guard j > 0 || s < 0 else { continue }
                    precondition(projected[k] == nil && !locked.contains(k))
                    let amount = ease(279, 307, p.y) * ease(515, 475, p.y)
                    let drift = bell((p.y - 324) / 53) * ease(73, 23, p.x)
                    let target = V(s * p.x - 1.4 * drift, p.y + 0.86 * s * drift * ease(0, 28, p.x), p.z)
                    changed[k] = mix(old[k], origin + target * (unit / 1000), amount)
                    projected[k] = SIMD2(Float(0.5 + s * p.x / 800), Float(1 - row.v / 800))
                }
            }
        }
        for j in corners.indices {
            if let value = projected[ix[corners[j].vertexID]!] { uv[j] = value }
        }
        guard let result = mesh.deformed(to: changed) else {
            throw PolyCoreError.invalidOperation("Nasal sculpt folded.")
        }
        precondition(
            result.vertices.map(\.id) == vertices.map(\.id)
                && result.corners.map(\.vertexID) == corners.map(\.vertexID))
        scene.meshes[body.meshID] = try result.replacingUVLayer(layer, coordinates: uv)
        print("Nose", projected.count)
        try finish(&scene, sk)
    }
    private func finish(_ scene: inout DocumentSnapshot, _ sk: MaterialID) throws {
        for color in [true, false] {
            let skin = scene.materials[sk]!
            let binding = color ? skin.baseColorTexture : skin.metallicRoughnessTexture
            guard let tex = binding, let src = scene.images[tex.imageID],
                let image = ColorService.decodeRGBA8(data: src.encodedBytes, isSRGB: color)
            else {
                throw PolyCoreError.invalidOperation("Missing skin texture.")
            }
            let n = image.width
            let m = image.height
            var b = image.bytes
            for j in 0..<m {
                let v = 800 * (1 - (Double(j) + 0.5) / Double(m))
                guard v > 289 && v < 492 else { continue }
                for i in 0..<n {
                    let x = ((Double(i) + 0.5) / Double(n) - 0.5) * 800
                    let u = abs(x)
                    let mask =
                        ease(289, 311, v) * ease(492, 438, v) * ease(94, 58, u)
                        * ease(89, 44, u + max(0, v - 389) * 0.46)
                    if mask <= 0 { continue }
                    let a = (j * n + i) * 4
                    let tip = bell((x - 4) / 9) * bell((v - 386) / 9)
                    let bridge = bell((x + 1) / 12) * bell((v - 422) / 45)
                    let pores = sin(2.9 * x + v * 2.1) * cos(2.11 * v - 3.77 * x) + sin(3.59 * v + cos(2.71 * x))
                    if color {
                        let old = V(Double(b[a]), Double(b[a + 1]), Double(b[a + 2])) / 255
                        let h = v - 0.286 * (u - 29)
                        let edge = 313 + 0.015 * (u - 24) * (u - 24)
                        let fold = bell((v - edge) / 3.6) * ease(9, 26, u) * ease(62, 50, u)
                        let wing = bell((u - 57 + 0.002 * (v - 345) * (v - 345)) / 4.5) * bell((v - 350) / 28)
                        let t = (u - 30.1) / 9.65
                        let r = (h + 2.0 * t * t - 335.5) / 5.77
                        let d = t * t + r * r
                        let opening = exp(-d * 1.09)
                        let rim = bell((sqrt(d) - 1.34) / 0.38) * ease(334, 346, h)
                        let warmth = bell((v - 354) / 38) * bell(u / 62)
                        var c = V(1, 0.993, 0.997) - V(0.001, 0.080, 0.077) * warmth
                        c += V(repeating: 0.028 * pores + 0.042 * rim + 0.12 * tip)
                        c *= 1 - 0.078 * wing - 0.115 * fold
                        c = mix(c, V(0.19, 0.093, 0.084), 0.71 * opening + 0.10 * exp(-d * 0.37))
                        c += V(0, 0.059, 0.051) * bell(x / 12) * bell((v - 337) / 16)
                        c *=
                            1 - 0.068 * bell((u - 24) / 16) * bell((v - 424) / 47) + 0.115 * bell((u - 31) / 8)
                            * bell((v - 360) / 27)
                        let out = mix(old, c, mask)
                        for ch in 0...2 { b[a + ch] = UInt8(clamp(out[ch]) * 255 + 0.5) }
                    } else {
                        let weight = 0.46 * tip - 0.194 * bridge + 0.024 * pores
                        b[a + 1] = UInt8(clamp(Double(b[a + 1]) / 255 * (1 - mask * weight)) * 255 + 0.5)
                    }
                }
            }
            let data = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(b), width: n, height: m, isSRGB: color).get()
            let map = ImageResource(
                name: color ? "Pearl • alar rims" : "Pearl • nose finish", format: .png, width: n, height: m,
                encodedBytes: data)
            scene.images[map.id] = map
            if color {
                scene.materials[sk]!.baseColorTexture?.imageID = map.id
            } else {
                scene.materials[sk]!.metallicRoughnessTexture?.imageID = map.id
            }
        }
    }
}
