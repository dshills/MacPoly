import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

for n in CommandLine.arguments.dropFirst(2) {
  try autoreleasepool {
    let input = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(
      n + ".macpoly")
    let out = URL(fileURLWithPath: n)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let s = try PackageReader().read(at: input).snapshot
    let b = s.objects[s.objectOrder[0]]!.kind.meshData!
    let m = s.meshes[b.meshID]!
    let verts = m.vertices
    let index = Dictionary(uniqueKeysWithValues: verts.enumerated().map { ($1.id, $0) })
    var coords = verts.map { SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) }
    let pose = AnimationEvaluator.evaluate(snapshot: s, clipID: s.shownClip!.id, frame: 0)
    let tags = Set(
      s.shownClip!.tracks.compactMap { track -> ShapeKeyID? in
        if case .shapeKeyWeight(_, let key) = track.target { return key }
        return nil
      })
    for k in b.shapeKeys {
      let w = pose.shapeKeyWeights[k.id] ?? k.weight
      for (id, d) in k.vertexDeltas { coords[index[id]!] += w * d }
      if tags.contains(k.id) {
        var field = Array(repeating: SIMD3<Double>.zero, count: verts.count)
        for (id, d) in k.vertexDeltas { field[index[id]!] = d }
        try field.flatMap { [$0.x, $0.y, $0.z] }.withUnsafeBytes {
          try Data($0).write(to: out.appendingPathComponent(k.name + ".key"))
        }
        precondition(w == 0)
      }
    }
    try coords.flatMap { [$0.x, $0.y, $0.z] }.withUnsafeBytes {
      try Data($0).write(to: out.appendingPathComponent("base"))
    }
    print(n, coords.count)
    fflush(stdout)
  }
}
