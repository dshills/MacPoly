import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

@main struct Show {
  static func main() throws {
    let a = CommandLine.arguments
    let scene = try PackageReader().read(at: URL(fileURLWithPath: a[1])).snapshot
    let dir = URL(fileURLWithPath: a[2])
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let w = Int(a[3])!
    let spp = Int(a[4])!
    let tracer = try MetalPathTracer()
    let evaluator = SceneEvaluator()
    let labels =
      a[5] == "movie" ? (0...71).map { String(format: "%02d", $0) } : Array(a.dropFirst(5))
    for label in labels {
      try autoreleasepool {
        let parts = label.components(separatedBy: "@")
        let name = parts.count > 1 ? parts[1] : "Portrait Camera"
        let cam = scene.objectOrder.first { scene.objects[$0]!.name == name }!
        let f = Int(parts[0])!
        let p = evaluator.evaluate(
          snapshot: scene, clipID: scene.renderSettings.activeClipID, frame: f, quality: .full,
          cameraObjectID: cam, aspectRatio: 0.8)
        print(label, p.stats.visibleTriangleCount, p.diagnostics.map { $0.code }, Date())
        fflush(stdout)
        if p.hasBlockingErrors { throw PolyCoreError.invalidOperation("Blocked") }
        let image = try tracer.renderPortrait(
          packet: p, width: w, height: w * 5 / 4,
          settings: .init(samplesPerPixel: spp, maxBounces: 5, enableDenoiser: true),
          finish: .oidnAgx)
        try image.pngData.write(to: dir.appendingPathComponent(label + ".png"))
      }
    }
  }
}
