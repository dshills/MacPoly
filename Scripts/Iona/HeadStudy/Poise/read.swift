import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

func write(_ points: [SIMD3<Double>], to file: String) throws {
  try points.flatMap { [$0.x, $0.y, $0.z] }.withUnsafeBytes {
    try Data($0).write(to: URL(fileURLWithPath: file), options: .withoutOverwriting)
  }
}
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let read = try PackageReader().read(at: url)
let scene = read.snapshot
guard !read.requiresRepair, !scene.isReadOnly, let clip = scene.shownClip,
  let head = scene.objects[scene.objectOrder[0]]?.kind.meshData,
  head.shapeKeys.count == 66, let mesh = scene.meshes[head.meshID], mesh.vertices.count == 199795
else {
  throw PolyCoreError.invalidOperation("Start from an unmodified contact portrait.")
}
let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: clip.id, frame: 0)
let verts = mesh.vertices
let index = Dictionary(uniqueKeysWithValues: verts.enumerated().map { ($1.id, $0) })
var coords = verts.map { SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) }
for k in head.shapeKeys {
  let w = pose.shapeKeyWeights[k.id] ?? k.weight
  for (id, d) in k.vertexDeltas { coords[index[id]!] += w * d }
}
try write(coords, to: "base")
try write(verts.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }, to: "raw")
guard scene.grooms.count == 4,
  let shirt = scene.objects.values.first(where: { $0.name == "Cotton • neckline" })?.kind.meshData,
  let cloth = scene.meshes[shirt.meshID], cloth.vertexCount == 4472
else {
  throw PolyCoreError.invalidOperation("Expected the four-layer groom and the fitted collar.")
}
try write(cloth.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }, to: "cloth")
