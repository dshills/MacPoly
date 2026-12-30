import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

func adjust(_ scene: DocumentSnapshot) throws -> [DocumentCommand] {
  var edits = [DocumentCommand]()
  let obj = scene.objects.values.first { $0.name == "Head II" }!
  let keys = obj.kind.meshData!.shapeKeys
  let target: [String: Double] = [
    "Lid opening": -0.60, "Eye tilt": -0.085, "Orbital depth": 0.50, "Mouth width": -0.065,
    "Lower face length": 0.125, "Jaw width": 0.365, "Neck width": 0.22, "Alar width": 0.105,
    "Nose projection": 0.095, "Brow ridge": 0.105, "Lip fullness": -0.265,
  ]
  for var m in scene.materials.values.sorted(by: { $0.name < $1.name }) {
    switch m.name {
    case "Complexion":
      m.baseColorFactor = [0.94, 0.806, 0.716, 1]
      m.normalScale = 1.065
      m.subsurfaceFactor = 0.295
    case "Sclera": m.baseColorFactor = [0.39, 0.369, 0.35, 1]
    case "Brow": m.baseColorFactor = [0.021, 0.018, 0.016, 1]
    case "Brow silk": m.baseColorFactor = [0.132, 0.115, 0.10, 1]
    default: continue
    }
    edits.append(.updateMaterial(material: m))
  }
  try require(edits.count == 4, "Unexpected portrait material set.")
  var changed = keys
  let verts = scene.meshes[obj.kind.meshData!.meshID]!.vertices
  for (label, name) in [("Nostril rims", "ala"), ("Mouth surround", "mouth")] {
    let idx = keys.firstIndex { $0.name == label }!
    var offset = keys[idx].vertexDeltas
    let raw = try Data(contentsOf: URL(fileURLWithPath: name + ".delta"))
    precondition(verts.count == 199795 && raw.count == verts.count * 24)
    raw.withUnsafeBytes { buf in
      let f = buf.bindMemory(to: Double.self)
      for i in verts.indices {
        let delta = SIMD3(f[i * 3], f[i * 3 + 1], f[i * 3 + 2])
        if delta == .zero { continue }
        let id = verts[i].id
        offset[id, default: .zero] += delta
      }
    }
    // A 2 µm authoring grid on these two fields keeps them eligible for indexed storage.
    // The package stores the authored Doubles exactly.
    changed[idx].vertexDeltas = offset.mapValues {
      SIMD3(($0.x * 500000).rounded(), ($0.y * 500000).rounded(), ($0.z * 500000).rounded())
        / 500000
    }
  }
  edits.append(.setShapeKeys(objectID: obj.id, keys: changed, label: "Balance the profile"))
  for name in target.keys.sorted() {
    let key = keys.first { $0.name == name }!
    edits.append(.setShapeKeyWeight(objectID: obj.id, shapeKeyID: key.id, weight: target[name]!))
  }
  return edits
}
