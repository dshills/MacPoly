import Foundation
import PolyCore
import PolyEvaluation

// Only for the established 2304x2048 Head II chart. Decompose its orbital
// pigment before relighting so the modeled folds and hairs cast their own shadows.
func pigment(_ input: ImageResource) throws -> ImageResource {
  let w = 2304
  let h = 2048
  let map = ColorService.decodeRGBA8(data: input.encodedBytes, isSRGB: true)!
  precondition(map.width == w && map.height == h && !input.isMissingOrCorrupt)
  var pixels = map.bytes
  let row = 245
  let end = 896
  // Separable box passes in the band around the orbits. Mirror eyes share a
  // UV envelope. All local colour estimates come from this subject's chart.
  func blur(_ src: [Double], _ radius: Int) -> [Double] {
    var a = src
    var b = src
    for _ in 0..<3 {
      for y in 0..<(end - row) {
        let start = y * w
        var sum = 0.0
        for x in -radius...radius { sum += a[start + max(0, x)] }
        for x in 0..<w {
          b[start + x] = sum / Double(2 * radius + 1)
          sum += a[start + min(w - 1, x + radius + 1)] - a[start + max(0, x - radius)]
        }
      }
      for x in 0..<w {
        var sum = 0.0
        for y in -radius...radius { sum += b[max(0, y) * w + x] }
        for y in 0..<(end - row) {
          a[y * w + x] = sum / Double(2 * radius + 1)
          sum += b[min(end - row - 1, y + radius + 1) * w + x] - b[max(0, y - radius) * w + x]
        }
      }
    }
    return a
  }
  func ease(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = min(1, max(0, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)
  }
  for channel in 0..<3 {
    let signal = (row * w..<end * w).map { Double(pixels[4 * $0 + channel]) }
    let texture = blur(signal, 2)
    let tone = blur(texture, 35)
    for y in row..<end {
      let v = (Double(y) + 0.5) / Double(h)
      for x in 250..<(w - 250) {
        let u = abs((Double(x) + 0.5) / Double(w) - 0.5)
        let lower =
          ease(0.284, 0.307, v) * ease(0.376, 0.333, v) * ease(0.031, 0.08, u)
          * ease(0.25, 0.193, u)
        let brow =
          ease(0.167, 0.198, v) * ease(0.251, 0.220, v) * ease(0.015, 0.053, u)
          * ease(0.285, 0.22, u)
        let gain = 0.66 * lower + 0.38 * brow
        if gain <= 0 { continue }
        let i = (y - row) * w + x
        let residual = signal[i] - texture[i]
        let change = tone[i] - texture[i]
        let c = signal[i] + gain * (min(64, max(-30, change)) - 0.16 * residual)
        pixels[4 * (y * w + x) + channel] = UInt8(clamping: Int(c.rounded()))
      }
    }
  }
  let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: w, height: h, isSRGB: true)
    .get()
  return ImageResource(
    id: input.id, name: input.name, sha256: ImageResource.computeSHA256Hex(png), format: .png,
    width: w, height: h, encodedBytes: png,
    originalRelativePath: "images/\(ImageResource.computeSHA256Hex(png)).png")
}
