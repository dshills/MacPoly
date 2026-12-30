import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let dst = URL(fileURLWithPath: CommandLine.arguments[2])
for name in ["Kenji"] {
  try autoreleasepool {
    let input = try PackageReader().read(
      at: root.appendingPathComponent("Projects/" + name + ".macpoly"))
    let s = input.snapshot
    let id = s.objects.values.first { $0.name == "Head II" }!.id
    let front = s.objects.values.first { $0.name == "Front" }!
    let fig = try StudioCharacter.makePortraitBody(id, in: s)
    let a = fig.scene
    let new = a.objects[id]!.kind.meshData!
    precondition(new.shapeKeys.count == 66 && PortraitProportions(in: a, portrait: id) != nil)
    _ = try StudioPortraitOrbit(yaw: 35, pitch: 8, zoom: 1.25).preview(
      in: a, camera: front.id, clipID: a.shownClip!.id)
    let url = dst.appendingPathComponent(name + ".macpoly")
    precondition(!FileManager.default.fileExists(atPath: url.path))
    _ = try PackageWriter().write(snapshot: a, to: url)
    let check = try PackageReader().read(at: url)
    precondition(
      !check.requiresRepair && !check.snapshot.isReadOnly
        && a.semanticHash() == check.snapshot.semanticHash())
    print(name, a.semanticHash(), "fitted body, orbit, saved & reopened")
    fflush(stdout)
  }
}
