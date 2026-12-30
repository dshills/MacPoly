import Foundation
import PolyCore
import PolyStorage

let s = try PackageReader().read(at: URL(fileURLWithPath: CommandLine.arguments[1])).snapshot
for id in s.objectOrder {
  let o = s.objects[id]!
  guard let b = o.kind.meshData, let m = s.meshes[b.meshID] else { continue }
  let vs = m.vertices
  let a = vs.flatMap { [$0.position.x, $0.position.y, $0.position.z] }
  print(o.name, vs.count, m.faces.count)
  let n = o.name.hasPrefix("Infinite") ? "Head" : o.name
  guard ["Head", "Brow guides", "Left wet margin", "Right wet margin", "Upper lashes", "Lower lashes"].contains(n) else { continue }
  try a.withUnsafeBytes { try Data($0).write(to: URL(fileURLWithPath: n + ".bin")) }
  if n == "Head" {
    let ix = Dictionary(uniqueKeysWithValues: vs.enumerated().map { ($1.id, Int32($0)) })
    let cs = m.corners
    let tr = m.faces.flatMap { f in
      (1..<(Int(f.cornerCount) - 1)).flatMap { j in
        [0, j, j + 1].map { ix[cs[Int(f.cornerStart) + $0].vertexID]! }
      }
    }
    try tr.withUnsafeBytes { try Data($0).write(to: URL(fileURLWithPath: "tri.bin")) }
  }
}
