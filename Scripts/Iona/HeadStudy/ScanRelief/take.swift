import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

@main struct Review {
  static func main() throws {
    let a = CommandLine.arguments
    let out = URL(fileURLWithPath: a[2])
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let input = try PackageReader().read(at: URL(fileURLWithPath: a[1]))
    let scene = input.snapshot
    precondition(!input.requiresRepair && !scene.isReadOnly)
    let front = scene.objects.values.first { $0.name == "Portrait • motion" }!
    let clip = scene.shownClip!
    let tracer = try MetalPathTracer()
    let evaluator = SceneEvaluator()
    for i in 0...clip.endFrame {
      try autoreleasepool {
        let packet = evaluator.evaluate(
          snapshot: scene, clipID: clip.id, frame: i, quality: .full, cameraObjectID: front.id,
          aspectRatio: 0.75)
        let warnings = Set(packet.diagnostics.map(\.code))
        precondition(
          !packet.hasBlockingErrors && warnings.subtracting(["MATERIAL_APPROXIMATION"]).isEmpty)
        let pic = try tracer.renderPortrait(
          packet: packet, width: 480, height: 640,
          settings: .init(samplesPerPixel: 12, maxBounces: 4, enableDenoiser: true),
          finish: .oidnAgx)
        try pic.pngData.write(to: out.appendingPathComponent(String(format: "%02d.png", i)))
        print(i, warnings, Date())
        fflush(stdout)
      }
    }
  }
}
