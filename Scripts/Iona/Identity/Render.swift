import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

@testable import PolyMetal

let a = CommandLine.arguments
let trace = try MetalPathTracer()
for name in a.dropFirst(6) {
  try autoreleasepool {
    let scene = try PackageReader().read(at: URL(fileURLWithPath: a[1] + "/" + name + ".macpoly"))
      .snapshot
    let ev = SceneEvaluator()
    for i in a[5].split(separator: ",").map({ Int($0)! }) {
      let label = i == 0 ? "Front" : "Side"
      let w = Int(a[3])!
      let s = Int(a[4])!
      let cam = scene.objects.values.first {
        $0.name.hasPrefix(i == 0 ? "16   Portrait front" : "17   Portrait profile")
      }!.id
      let take = scene.clips.values.first {
        $0.name == (i == 0 ? "Portrait • Front" : "Portrait • Profile")
      }!
      let packet = ev.evaluate(
        snapshot: scene, clipID: take.id, frame: 0, quality: .full, cameraObjectID: cam,
        aspectRatio: 0.8)
      print(
        "Shot", name, label, packet.activeCamera.name, packet.stats.visibleTriangleCount,
        Set(packet.diagnostics.map(\.code)), Date())
      fflush(stdout)
      precondition(!packet.hasBlockingErrors)
      let settings = PathTracerSettings(samplesPerPixel: s, maxBounces: 3, enableDenoiser: true)
      let pic = try trace.renderPortrait(
        packet: packet, width: w, height: w * 5 / 4, settings: settings, finish: .oidnAgx,
        isCancelled: { false })
      try pic.pngData.write(to: URL(fileURLWithPath: a[2] + "/" + name + "-" + label + ".png"))
      print("Done", name, label, w, s, Date())
      fflush(stdout)
    }
  }
}
