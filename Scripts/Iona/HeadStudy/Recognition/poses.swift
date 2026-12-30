import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

let scene = try PackageReader().read(at: URL(fileURLWithPath: CommandLine.arguments[1])).snapshot
let original = try PackageReader().read(at: URL(fileURLWithPath: CommandLine.arguments[2])).snapshot
let take = scene.shownClip!
precondition(scene.grooms == original.grooms && scene.grooms.count == 10)
let extra = Set(scene.objects.keys).subtracting(original.objects.keys)
precondition(extra.count == 2 && extra.allSatisfy { scene.objects[$0]?.kind.lightData != nil })
precondition(
  scene.objects.count == original.objects.count + 2 && scene.meshes.count == original.meshes.count)
for (id, mesh) in scene.meshes {
  precondition(mesh.contentHashHex == original.meshes[id]?.contentHashHex)
}
let samples = (0...take.endFrame * 2).map { i in
  AnimationEvaluator.evaluate(
    snapshot: scene, clipID: take.id, tick: TimeClock.frameToTicks(frame: i, fps: take.fps * 2))
}
for id in scene.objectOrder {
  guard let body = scene.objects[id]?.kind.meshData, !body.shapeKeys.isEmpty else { continue }
  let mesh = scene.meshes[body.meshID]!
  let vs = mesh.vertices
  var xyz = [Double]()
  for pose in samples {
    for v in vs {
      var q = SIMD3(v.position.x, v.position.y, v.position.z)
      for key in body.shapeKeys {
        if let d = key.vertexDeltas[v.id] { q += d * (pose.shapeKeyWeights[key.id] ?? key.weight) }
      }
      xyz.append(contentsOf: [q.x, q.y, q.z])
    }
  }
  let name = scene.objects[id]!.name
  precondition(["Mira", "Brow guides", "Left wet margin", "Right wet margin", "Upper lashes", "Lower lashes"].contains(name))
  try xyz.withUnsafeBytes { try Data($0).write(to: URL(fileURLWithPath: name + ".poses")) }
  print(name, samples.count, vs.count)
}
