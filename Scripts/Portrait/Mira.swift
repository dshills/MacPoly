// A second adult portrait on the fitted study topology. All sculpt distances
// are in millimeters in the original head space. Leave both sockets fixed.
import Foundation
import PolyCore
import PolyStorage
import simd

typealias V = SIMD3<Double>
typealias UV = SIMD2<Double>

func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = min(1, max(0, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)
}
func fall(_ x: Double) -> Double { exp(-x * x) }
func sculpt(_ point: V) -> V {
    let x = abs(point.x)
    let y = point.y
    let z = point.z
    let front = smooth(-90, 10, z)
    let jaw = fall((y + 103) / 46)
    let neck = smooth(-90, -144, y) * smooth(-275, -184, y)
    let brow = fall((y - 17) / 15) * fall((x - 24) / 36)
    let nose = fall(x / 17) * fall((y + 33) / 21)
    let lip = fall((y + 71) / 13) * fall(x / 26)
    let cheek = fall((x - 38) / 26) * fall((y + 34) / 20)
    let eye = hypot((x - 31.45) / 14, (y + 6.7) / 6)
    let movable = max(smooth(0.99, 1.9, eye), smooth(6, -10, z))
    let lower = smooth(-21, -116, y) * smooth(-200, -124, y)
    let chin = fall((y + 112) / 25)
    let bridge = fall(x / 12) * fall((y + 7) / 23)

    var change = V.zero
    change.x = -point.x * (0.108 * jaw + 0.105 * neck + 0.04 + 0.033 * chin * front)
    change.x -= point.x * front * (0.24 * nose + 0.07 * bridge - 0.04 * lip)
    change.x += point.x * 0.03 * cheek * front
    change.y = 11 * lower + 2.9 * brow * front + 3.2 * nose * front
    change.y += front * lip * (0.115 * (y + 71) + 3.8 * fall((x - 25) / 8))
    change.z = front * (-4.2 * brow - 4.6 * nose - 3.3 * bridge + 3.6 * cheek + 3.9 * lip - 4.5 * chin)
    change.z -= 9 * neck * front
    return point + change * movable
}

// Mix the base pigment with local tints in head space. Keep scan detail
// around the lips and brows and attenuate stubble along the jaw and neck.
func pigment(_ c: V, _ p: V) -> V {
    let x = abs(p.x)
    let y = p.y
    let facing = smooth(-120, -25, p.z)
    let blush = fall((x - 40) / 23) * fall((y + 36) / 16)
    let bow = 1.35 * fall((x - 5) / 3.5)
    let top = -62.7 + bow - 7.6 * pow(x / 23, 1.55)
    let bottom = -79.7 + 9 * pow(x / 23, 1.9)
    let lip = smooth(25, 20, x) * smooth(top + 1.15, top - 1.35, y) * smooth(bottom - 1.2, bottom + 1.7, y)
    let beard = max(smooth(-39, -60, y), smooth(41, 60, x) * smooth(-2, -36, y))
    let shadow = beard * smooth(-179, -126, y) * smooth(98, 68, x)
    let arch = 10.0 + 4.9 * fall((x - 40) / 12)
    let brow = smooth(7, 13, x) * smooth(67, 55, x) * smooth(-2, 3, y) * smooth(25, 17, y)
    let shape = smooth(4.7 - 2 * smooth(32, 59, x), 1.0, abs(y - arch))
    let eye = fall((x - 32) / 16) * fall((y - 0.5) / 5)
    let tone = V(215, 165, 149) + (c - V(202, 157, 143)) * 0.255
    let temple = smooth(40, 49, x) * smooth(66, 56, x) * smooth(-5, 0, y) * smooth(9, 6, y)
    let replace = max(shadow, max(temple, brow * (1 - shape * 0.82)))
    var rgb = c + (tone - c) * replace
    rgb += V(2, -8, -4) * blush
    rgb += (V(176, 78, 84) + (c - V(190, 109, 105)) * 0.61 - rgb) * lip
    rgb -= V(22, 27, 20) * eye
    rgb -= V(11, 12, 10) * brow * shape
    return c + (rgb - c) * facing
}

// Evaluate the material once per covered texel, using the scan's per-corner
// UVs. Shade in the original coordinates so the color follows the sculpt.
func bake(_ image: ImageResource, mesh: MeshHandle, positions: [V]) throws -> ImageResource {
    guard let source = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: true) else {
        throw PolyCoreError.invalidOperation("Cannot read the skin color")
    }
    let w = source.width
    let h = source.height
    var pixels = source.bytes
    let index = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
    let corners = mesh.corners
    func area(_ a: UV, _ b: UV) -> Double { a.x * b.y - a.y * b.x }
    for face in mesh.faces {
        let start = Int(face.cornerStart)
        let ring = corners[start..<(start + Int(face.cornerCount))]
        let uv = ring.map { UV(Double($0.uv.x) * Double(w) - 0.5, Double($0.uv.y) * Double(h) - 0.5) }
        let original = ring.map { positions[index[$0.vertexID]!] }
        if original.allSatisfy({ $0.z < -80 || $0.y > 40 || $0.y < -180 }) { continue }
        for j in 1..<(ring.count - 1) {
            let a = uv[0]
            let b = uv[j]
            let c = uv[j + 1]
            let d = b - a
            let e = c - a
            let den = area(d, e)
            if abs(den) < 1e-8 { continue }
            let lo = simd_min(a, simd_min(b, c))
            let hi = simd_max(a, simd_max(b, c))
            let x0 = max(0, Int(ceil(lo.x)))
            let x1 = min(w - 1, Int(floor(hi.x)))
            let y0 = max(0, Int(ceil(lo.y)))
            let y1 = min(h - 1, Int(floor(hi.y)))
            if x0 > x1 || y0 > y1 { continue }
            for y in y0...y1 {
                for x in x0...x1 {
                    let q = UV(Double(x), Double(y)) - a
                    let u = area(q, e) / den
                    let v = area(d, q) / den
                    if u < 0 || v < 0 || u + v > 1 { continue }
                    let p = original[0] * (1 - u - v) + original[j] * u + original[j + 1] * v
                    let k = 4 * (y * w + x)
                    let color = V(Double(source.bytes[k]), Double(source.bytes[k + 1]), Double(source.bytes[k + 2]))
                    let shaded = pigment(color, p)
                    for i in 0..<3 { pixels[k + i] = UInt8(clamping: Int(shaded[i].rounded())) }
                }
            }
        }
    }
    let data = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: w, height: h, isSRGB: true).get()
    return ImageResource(name: "Mira skin", format: .png, width: w, height: h, encodedBytes: data)
}

guard CommandLine.arguments.count == 3 else {
    throw PolyCoreError.invalidOperation("Expected Optical.macpoly and output directory")
}
let file = URL(fileURLWithPath: CommandLine.arguments[1])
let dest = URL(fileURLWithPath: CommandLine.arguments[2])
var doc = try PackageReader().read(at: file).snapshot
let referenceID = MeshID(UUID(uuidString: "00000000-0000-0000-0000-000000000000")!)
guard !doc.isReadOnly, let skin = doc.materials.values.first(where: { $0.skinProfile != nil }),
    let old = skin.baseColorTexture?.imageID, let image = doc.images[old],
    let obj = doc.objects.values.first(where: {
        if case .mesh(let data) = $0.kind { return data.materialSlots.first == skin.id }
        return false
    }),
    case .mesh(let data) = obj.kind, let head = doc.meshes[data.meshID],
    head.clone(withNewID: referenceID).contentHashHex
        == "c1fd94e9288b78334bd890a1f57314b8737f05218fc8c6dfb72d45a0602e5a4d"
else {
    throw PolyCoreError.invalidOperation("Expected a fitted portrait study")
}
let positions = head.vertices.map { V(pgVec3d: $0.position) * 1000 }
// Eyes.swift appends four 34-point rings per socket after the scan
// vertices. Preserve the exact eyelid vertices that support the wet strips.
let border = positions.count - 2 * 4 * 34
var moved = head.vertices.map { V(pgVec3d: $0.position) }
for i in 0..<border { moved[i] = sculpt(positions[i]) * 0.001 }
let newHead = try head.rebuildingWithPositions(moved).get()
precondition(newHead.vertices.map(\.id) == head.vertices.map(\.id))
doc.meshes[head.meshID] = newHead
doc.name = "Mira"
doc.documentID = DocumentID()
let tint = try bake(image, mesh: head, positions: positions)
doc.images[old] = nil
doc.images[tint.id] = tint
doc.materials[skin.id]?.baseColorTexture = .init(imageID: tint.id)
doc.materials[skin.id]?.normalScale = 0.64
doc.materials[skin.id]?.roughnessFactor = 0.41
let url = dest.appending(path: "Mira.macpoly")
guard !FileManager.default.fileExists(atPath: url.path) else {
    throw PolyCoreError.invalidOperation("Output already exists")
}
_ = try PackageWriter().write(snapshot: doc, to: url)
let back = try PackageReader().read(at: url).snapshot
precondition(!back.isReadOnly && doc.objects == back.objects && doc.materials == back.materials)
precondition(doc.images.mapValues(\.encodedBytes) == back.images.mapValues(\.encodedBytes))
precondition(doc.meshes.mapValues(\.contentHashHex) == back.meshes.mapValues(\.contentHashHex))
print("Reopened Mira")
