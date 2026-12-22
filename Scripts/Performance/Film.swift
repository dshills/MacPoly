import CryptoKit
import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

// A reproducible 33³ test processor exercises the complete film path without
// requiring a machine-specific color configuration or changing the source file.
func profile() throws -> FilmColorConfiguration {
  var values = [Float]()
  for b in 0...32 {
    for g in 0...32 {
      for r in 0...32 {
        values.append(contentsOf: [Float(r) / 32, Float(g) / 32, Float(b) / 32])
      }
    }
  }
  let bytes = values.withUnsafeBytes { Data($0) }
  let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
  let json: [String: Any] = [
    "version": 1, "workingSpace": "Linear Rec.709", "display": "sRGB", "view": "Test", "look": "",
    "configDigest": digest, "dependencyDigests": ["test.cube": digest], "dimension": 33,
    "roles": ["scene_linear": "Linear Rec.709", "data": "Non-Color"], "exposure": 0,
    "cubeDigest": digest, "cube": bytes.base64EncodedString(),
  ]
  return try JSONDecoder().decode(
    FilmColorConfiguration.self, from: JSONSerialization.data(withJSONObject: json))
}
let save = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let w = 3840
let h = 2160
let path = "Examples/HypercarStudioReveal.macpoly"
var doc = try PackageReader().read(at: URL(fileURLWithPath: path)).snapshot
let renderer = try OffscreenRenderer()
let ev = SceneEvaluator()
let packet = ev.evaluate(snapshot: doc, quality: .full, aspectRatio: Double(w) / Double(h))
precondition(!packet.hasBlockingErrors)
let color = try profile()
try color.validate()
doc.filmColor = color
let graded = ev.evaluate(snapshot: doc, quality: .full, aspectRatio: Double(w) / Double(h))
precondition(graded.filmColor != nil)
var result = [String: [Double]]()
@MainActor func measure<T>(_ label: String, _ n: Int = 5, _ body: () throws -> T) rethrows -> T {
  var last = try body()
  var ms = [Double]()
  for _ in 0..<n {
    let start = DispatchTime.now().uptimeNanoseconds
    let value = try autoreleasepool(invoking: body)
    ms.append(Double(DispatchTime.now().uptimeNanoseconds - start) * 1e-6)
    last = value
  }
  result[label] = ms
  print(label, "median ms", ms.sorted()[n / 2])
  return last
}
func write(_ data: Data, _ name: String) throws {
  try data.write(to: save.appendingPathComponent(name))
}
let plain = try measure("raster", 9) {
  try renderer.renderRGBA8SRGB(packet: packet, width: w, height: h)
}
try write(Data(plain), "raster.rgba")
let png = try measure("png") {
  try OffscreenRenderer.encodeSRGBPNG(
    rgba8Bytes: plain, width: w, height: h, transparentBackground: false)
}
try write(png, "image.png")
let img = try measure("image") { try CompositeIO.image(png) }
let out = try measure("export") { try CompositeIO.png(img) }
try write(out, "composite.png")
let film = try measure("film") { try renderer.renderRGBA8SRGB(packet: graded, width: w, height: h) }
try write(Data(film), "film.rgba")
let film4 = try measure("film4", 3) {
  try renderer.renderRGBA8SRGB(packet: graded, width: w, height: h, samplesPerPixel: 4)
}
try write(Data(film4), "film4.rgba")
let look = try measure("look", 3) { try CompositeIO.png(img, color: color) }
try write(look, "look.png")
// Include a whole export in addition to the single-stage probes.
let full = try measure("framePNG") {
  let rgba = try renderer.renderRGBA8SRGB(packet: packet, width: w, height: h)
  return try OffscreenRenderer.encodeSRGBPNG(
    rgba8Bytes: rgba, width: w, height: h, transparentBackground: false)
}
precondition(full == png)
var signatures = [String: String]()
for (name, bytes) in [("image", png), ("look", look), ("composite", out)] {
  let decoded = ColorService.decodeRGBA8(data: bytes, isSRGB: true)!
  precondition(decoded.width == w && decoded.height == h)
  if name == "image" { precondition(decoded.bytes == plain) }
  signatures[name] = SHA256.hash(data: Data(decoded.bytes)).map { String(format: "%02x", $0) }
    .joined()
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]
try write(encoder.encode(signatures), "decoded.json")
try write(encoder.encode(result), "timings.json")
