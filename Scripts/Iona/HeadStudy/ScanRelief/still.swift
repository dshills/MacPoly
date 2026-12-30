import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

@main struct Shoot {
  static func main() throws {
    let a = CommandLine.arguments
    let w = Int(a[3])!
    let spp = Int(a[4])!
    let out = URL(fileURLWithPath: a[2])
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let input = try PackageReader().read(at: URL(fileURLWithPath: a[1]))
    let scene = input.snapshot
    precondition(!input.requiresRepair && !scene.isReadOnly)
    let tracer = try MetalPathTracer()
    let eval = SceneEvaluator()
    let clip = scene.shownClip!
    print(scene.name, clip.name, clip.endFrame, clip.fps, Date())
    for label in a.dropFirst(5) {
      try autoreleasepool {
        let frame = Int(label) ?? 0
        let view = Int(label) != nil ? "Front" : label
        let id = scene.objects.values.first { $0.name == view }!.id
        let pkt = eval.evaluate(
          snapshot: scene, clipID: clip.id, frame: frame, quality: .full, cameraObjectID: id,
          aspectRatio: 0.75)
        let warnings = Set(pkt.diagnostics.map(\.code))
        print(label, pkt.stats.visibleTriangleCount, warnings, Date())
        fflush(stdout)
        guard !pkt.hasBlockingErrors && warnings.subtracting(["MATERIAL_APPROXIMATION"]).isEmpty
        else { throw PolyCoreError.invalidOperation("Check render") }
        let image = try tracer.renderPortrait(
          packet: pkt, width: w, height: w * 4 / 3,
          settings: .init(samplesPerPixel: spp, maxBounces: 4, enableDenoiser: true),
          finish: .oidnAgx)
        try image.pngData.write(to: out.appendingPathComponent(label + ".png"))
      }
    }
  }
}
