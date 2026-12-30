import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

func ease(_ a: Double, _ b: Double, _ x: Double) -> Double {
  let t = min(1, max(0, (x - a) / (b - a)))
  return t * t * (3 - 2 * t)
}
func bell(_ x: Double) -> Double { exp(-x * x) }
func blur(_ arr: [Double], _ w: Int, _ r: Int) -> [Double] {
  let h = arr.count / w
  var a = arr
  var b = a
  for _ in 0..<3 {
    for i in 0..<h {
      let k = i * w
      var s = a[k] * Double(r)
      for j in 0...r { s += a[k + j] }
      for j in 0..<w {
        b[k + j] = s / Double(2 * r + 1)
        s += a[k + min(j + r + 1, w - 1)] - a[k + max(0, j - r)]
      }
    }
    for j in 0..<w {
      var s = b[j] * Double(r)
      for i in 0...r { s += b[j + i * w] }
      for i in 0..<h {
        a[j + i * w] = s / Double(2 * r + 1)
        s += b[j + min(i + r + 1, h - 1) * w] - b[j + max(0, i - r) * w]
      }
    }
  }
  return a
}
func bake(_ img: ImageResource, _ scan: ImageResource, normal: Bool, gain: Double) throws
  -> ImageResource
{
  let v = ColorService.decodeRGBA8(data: img.encodedBytes, isSRGB: !normal)!
  let s = ColorService.decodeRGBA8(data: scan.encodedBytes, isSRGB: !normal)!
  let w = 2304
  let h = 2048
  precondition(v.width == w && v.height == h && s.width == 4096 && s.height == 4096)
  var pixels = v.bytes
  let x0 = 460
  let y0 = 130
  let nx = 1384
  let ny = 1350
  let size = nx * ny
  var mask = [Double](repeating: 0, count: size)
  var paint = [[Double]](repeating: mask, count: 3)
  // Corresponding vertical cross sections of the two UV layouts. Units in
  // the layout diagram are fractions of chart extent, with 410 units to a tile.
  let a: [Double] = [0, 43, 70, 93, 120, 138, 164, 177, 193, 215, 229, 247, 266, 303, 410]
  let b: [Double] = [12, 45, 72, 99, 122, 134, 159, 170, 179, 191, 200, 212, 228, 266, 369]
  for y in 0..<ny {
    let t = Double(y + y0) * 410 / Double(h)
    let j = a.firstIndex(where: { $0 > t })! - 1
    let k = (t - a[j]) / (a[j + 1] - a[j])
    let vertical = b[j] + k * (b[j + 1] - b[j])
    for x in 0..<nx {
      let u = Double(x + x0) * 410 / Double(w) - 204
      let r = abs(u)
      let i = y * nx + x
      let lower = ease(173, 222, t)
      let coeff = 0.486 + 0.071 * ease(52, 110, r) + 0.041 * lower
      let su = 205 + u * coeff
      let sv =
        vertical - 3.2 * bell((t - 135) / 28) * bell((r - 54) / 29) - 2 * lower * ease(15, 65, r)
      let eye = hypot((r - 53) / 37, (t - 119) / 17)
      let brow = hypot((r - 55) / 42, (t - 96) / 14)
      let upperLip = hypot(u / 51, (t - 216) / 14)
      let nose = hypot(u / 31, (t - 173) / 11)
      let m =
        ease(100, 82, r) * ease(40, 70, t) * ease(293, 254, t)
        * ease(1.03, 1.64, eye) * ease(1.04, 1.65, brow) * ease(0.96, 1.55, upperLip)
        * ease(0.72, 1.52, nose)
      mask[i] = m
      let px = su * 4096 / 410 - 0.5
      let py = sv * 4096 / 410 - 0.5
      let l = Int(px)
      let row = Int(py)
      let dx = px - Double(l)
      let dy = py - Double(row)
      for c in 0...2 {
        let z = (l + row * 4096) * 4 + c
        let l0 = Double(s.bytes[z]) * (1 - dx) + Double(s.bytes[z + 4]) * dx
        let l1 = Double(s.bytes[z + 16384]) * (1 - dx) + Double(s.bytes[z + 16388]) * dx
        paint[c][i] = l0 * (1 - dy) + l1 * dy
      }
    }
  }
  for c in 0..<3 {
    let native = (0..<size).map { i in Double(pixels[4 * ((i / nx + y0) * w + i % nx + x0) + c]) }
    let broad = blur(paint[c], nx, 58)
    let small = blur(paint[c], nx, 6)
    let own = blur(native, nx, 8)
    for i in 0..<size where mask[i] > 0 {
      let p = paint[c][i]
      let alpha = mask[i]
      let value: Double
      if normal {
        value =
          c == 2
          ? p
          : 127.5 + 0.32 * (native[i] - 127.5) + gain * 1.42 * (p - small[i]) + 0.55
            * (small[i] - broad[i])
      } else {
        let variation = (p - small[i]) * 1.18 + (small[i] - broad[i]) * 0.86
        value = own[i] + 0.26 * (native[i] - own[i]) + gain * max(-53, min(39, variation))
      }
      let v = native[i] + alpha * (value - native[i])
      pixels[4 * ((i / nx + y0) * w + i % nx + x0) + c] = UInt8(clamping: Int(v.rounded()))
    }
  }
  let png = try MeshHandle.encodeRGBA8ToPNG(
    rgba8: Data(pixels), width: w, height: h, isSRGB: !normal
  ).get()
  let digest = ImageResource.computeSHA256Hex(png)
  var bytes = img.id.rawValue.uuid
  bytes.4 ^= 0x7a
  bytes.9 ^= 0xb4
  return ImageResource(
    id: ImageID(rawValue: UUID(uuid: bytes)),
    name: "Infinite • L. Perry-Smith • CC BY 3.0 • " + (normal ? "Relief" : "Complexion"),
    sha256: digest, format: .png, width: w, height: h, encodedBytes: png,
    originalRelativePath: "images/\(digest).png")
}
