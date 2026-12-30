import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

let s = try PackageReader().read(at: URL(fileURLWithPath: CommandLine.arguments[1])).snapshot
for id in s.objectOrder {
  let o = s.objects[id]!
  if let d = o.kind.meshData {
    let mesh = s.meshes[d.meshID]!
    let verts = mesh.vertices
    print(o.name, verts.count, mesh.faces.count, "keys", d.shapeKeys.count, o.transform.translation)
    if verts.count > 6000 {
      let file = URL(fileURLWithPath: CommandLine.arguments[2] + ".bin")
      let index = Dictionary(uniqueKeysWithValues: verts.enumerated().map { ($1.id, $0) })
      var coords = verts.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
      for key in d.shapeKeys {
        for (v, p) in key.vertexDeltas { coords[index[v]!] += key.weight * p }
      }
      let cs = mesh.corners
      let uv = mesh.uvCoordinates(
        layerID: s.materials[d.materialSlots[0]!]!.baseColorTexture!.uvLayerID)!
      var buf = [Double]()
      for face in mesh.faces {
        let first = Int(face.cornerStart)
        let c = cs[first..<(first + Int(face.cornerCount))]
        for i in 1..<c.count - 1 {
          for j in [first, first + i, first + i + 1] {
            let v = cs[j]
            let ix = index[v.vertexID]!
            let q = coords[ix]
            buf += [q.x, q.y, q.z, Double(uv[j].x), Double(uv[j].y), Double(ix)]
          }
        }
      }
      try buf.withUnsafeBytes { try Data($0).write(to: file) }
      break
    }
  }
}
