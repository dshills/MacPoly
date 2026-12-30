import Foundation
import PolyCore
import simd

typealias UV = SIMD2<Double>

// Value noise in mm across the face rather than across the chart seams.
func noise(_ x: Double, _ y: Double) -> Double {
  let a = floor(x)
  let b = floor(y)
  let u = smooth(0, 1, x - a)
  let v = smooth(0, 1, y - b)
  func h(_ i: Double, _ j: Double) -> Double {
    let r = sin(i * 97.31 + j * 335.75) * 23301.882
    return (r - floor(r)) * 2 - 1
  }
  let l = h(a, b) + (h(a + 1, b) - h(a, b)) * u
  let r = h(a, b + 1) + (h(a + 1, b + 1) - h(a, b + 1)) * u
  return l + (r - l) * v
}
func edge(_ rim: [V], _ x: Double, _ upper: Bool) -> Double {
  var a = rim[27]
  for step in 1...18 {
    let b = rim[(27 + (upper ? step : -step)) % 34]
    if abs(b.x) >= x {
      let t = sat((x - abs(a.x)) / (abs(b.x) - abs(a.x)))
      return a.y + (b.y - a.y) * t
    }
    a = b
  }
  return a.y
}
struct Tone {
  var tint: V
  var height: Double
}
func fold(_ d: Double, _ w: Double) -> Double {
  bell(d / w) - 0.5 * bell((d + w * 1.4) / (w * 1.35))
}
func layer(_ p: V, _ rim: [V]) -> Tone {
  let x = abs(p.x)
  let y = p.y
  let side = p.x > 0 ? 1.0 : -1.0
  let top = edge(rim, x, true) - y
  let bottom = edge(rim, x, false) - y
  let u = (x - 31.45) / 13.0
  let center = 1 - smooth(0.54, 0.99, abs(u))
  let corner = 1 - smooth(0.80, 1.13, abs(u))
  let m = 1 - smooth(0.58, 1.0, hypot((x - 32) / 23, (y + 7) / 15))
  let a = noise(p.x * 0.52, p.y * 0.51)
  let b = noise(p.x * 1.37, p.y * 1.82)
  let c = noise(p.x * 3.8, p.y * 5.3)
  let fleck = noise(p.x * 6.7, p.y * 7.7)
  let red = noise(p.x * 0.27, p.y * 0.29)
  let waver = 0.18 * a + 0.074 * b + 0.043 * c
  let band = top + 0.40 + waver * 0.4
  let roots =
    corner * (0.66 * bell(band / 0.59) + 0.34 * bell(band / 1.58)) * (1 + 0.18 * b + 0.15 * c)
  let lowerRoots = corner * bell((bottom - 0.74 + waver * 0.3) / 0.72)
  let lid = top + 3.66 - 1.58 * u * u + 0.27 * u + 0.1 * side + 0.64 * waver
  let line = fold(lid, 0.44) * center * (1 + 0.27 * a)
  let socket = bell((lid - 0.64) / 1.9) * corner
  let lower = bottom - 2.42 - 0.45 * u + 0.42 * u * u + waver
  let groove = center * fold(lower, 0.19) * (0.58 + 0.37 * a + 0.22 * b)
  let thin = bell((bottom - 3.8) / 3.05) * center
  let secondary = fold(lower - 1.23 + 0.45 * u + 0.19 * a, 0.15) * center * (0.42 + 0.37 * b)
  let fan = smooth(40, 45.6, x) * (1 - smooth(46, 53, x))
  let angle = y + 7.21 - 0.23 * side
  let plume = angle + 0.33 * (x - 44) + 0.28 * a + 0.1 * b
  let fanLines =
    fan
    * (fold(plume, 0.18) + 0.65 * fold(plume + 1 + 0.22 * (x - 44), 0.19) + 0.74
      * fold(angle - 0.2 * (x - 44) + waver, 0.16))
  let under = thin * (1.0 + 0.36 * red + 0.33 * a)
  var color = V(-27, -29, -28) * roots + V(-7, -9, -8) * lowerRoots
  color += V(-6, -9, -10) * socket + V(-11, -11, -10) * line
  color += V(-5, -9, -5) * under + V(-4, -7, -6) * fan
  color += V(4, -1, -3) * red + V(2, -2, -2) * a
  let variation: Double = 2.4 * b + 3.6 * c + 4 * fleck
  let grooves: Double = 12 * groove + 8 * secondary + 8 * fanLines
  color += V(repeating: variation - grooves)
  let relief =
    0.014 * c + 0.008 * fleck + 0.007 * b - 0.057 * line - 0.038 * groove - 0.029 * secondary
    - 0.030 * fanLines
  return Tone(tint: m * color, height: relief * m)
}
func skin(_ scene: inout DocumentSnapshot) throws {
  let body = scene.objects[scene.objectOrder.first!]!.kind.meshData!
  let mesh = scene.meshes[body.meshID]!
  let rest = body.shapeKeys.first { $0.name == "Rest" }!
  let positions = mesh.vertices.map {
    (V(pgVec3d: $0.position) + (rest.vertexDeltas[$0.id] ?? .zero)) * 1000
  }
  let rims = (0...1).map {
    Array(
      positions[(positions.count - 272 + 136 * $0 + 34)..<(positions.count - 272 + 136 * $0 + 68)])
  }
  let mat = scene.materials.values.first { $0.name == "Head-4096" }!
  let tint = mat.baseColorTexture!.imageID
  let normal = mat.normalTexture!.imageID
  let image = scene.images[tint]!
  let bump = scene.images[normal]!
  let norms = ColorService.decodeRGBA8(data: bump.encodedBytes, isSRGB: false)!
  var nmap = norms.bytes
  var painted = 0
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
    if original.allSatisfy({ $0.z < -30 || $0.y > 12 || $0.y < -27 }) { continue }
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
          guard p.z > -10, hypot((abs(p.x) - 32) / 23, (p.y + 7) / 15) < 1 else { continue }
          let rim = rims[p.x < 0 ? 0 : 1]
          let tex = layer(p, rim)
          let tangent = simd_normalize(
            ((original[j] - original[0]) * e.y - (original[j + 1] - original[0]) * d.y) / den)
          let bitan = simd_normalize(
            ((original[j + 1] - original[0]) * d.x - (original[j] - original[0]) * e.x) / den)
          guard tangent.x.isFinite, bitan.x.isFinite else { continue }
          precondition(norms.width == w && norms.height == h)
          func slope(_ t: V) -> Double {
            (layer(p + t * 0.064, rim).height - layer(p - t * 0.064, rim).height) / 0.128
          }
          let n =
            V(Double(norms.bytes[k]), Double(norms.bytes[k + 1]), Double(norms.bytes[k + 2]))
            / 127.5 - V(repeating: 1)
          let shifted = simd_normalize(n + V(-slope(tangent), slope(bitan), 0))
          for i in 0..<3 {
            pixels[k + i] = UInt8(
              clamping: Int((Double(source.bytes[k + i]) + tex.tint[i]).rounded()))
            nmap[k + i] = UInt8(clamping: Int(((1 + shifted[i]) * 127.5).rounded()))
          }
          painted += 1
        }
      }
    }
  }
  print("texels", painted, w, h)
  precondition(painted > 25000)
  for (id, name, bytes) in [
    (tint, "Mira • orbital skin", pixels), (normal, "Mira • eyelid microrelief", nmap),
  ] {
    let data = try MeshHandle.encodeRGBA8ToPNG(
      rgba8: Data(bytes), width: w, height: h, isSRGB: id == tint
    ).get()
    scene.images[id] = ImageResource(
      id: id, name: name, format: .png, width: w, height: h, encodedBytes: data)
  }
}
