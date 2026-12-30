import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

@main struct Matched {
  static func main() throws {
    let a = CommandLine.arguments
    let tracer = try MetalPathTracer()
    for name in a.dropFirst(3) {
      let doc = try PackageReader().read(at: URL(fileURLWithPath: a[1] + "/" + name + ".macpoly"))
      let base = doc.snapshot
      let camera = base.objects.values.first { $0.name == "Front" }!
      let out = URL(fileURLWithPath: a[2])
      try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
      let eval = SceneEvaluator()
      var s = base
      for cmd in stage(s) {
        s = try DocumentReducer.apply(command: cmd, to: s, selection: .init()).get().snapshot
      }
      let pkt = eval.evaluate(
        snapshot: s, clipID: s.shownClip!.id, frame: 0, quality: .full, cameraObjectID: camera.id,
        aspectRatio: 0.75)
      let warnings = Set(pkt.diagnostics.map(\.code))
      precondition(
        !pkt.hasBlockingErrors && warnings.subtracting(["MATERIAL_APPROXIMATION"]).isEmpty)
      let w = name == "Kenji" ? 768 : 600
      let result = try tracer.renderPortrait(
        packet: pkt, width: w, height: w * 4 / 3,
        settings: .init(samplesPerPixel: w == 768 ? 32 : 16, maxBounces: 4, enableDenoiser: true),
        finish: .oidnAgx)
      try result.pngData.write(to: out.appendingPathComponent(name + ".png"))
      print(name, warnings, Date())
      fflush(stdout)
    }
  }
}
