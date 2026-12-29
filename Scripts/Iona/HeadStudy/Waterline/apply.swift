import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

@testable import PolyMetal

typealias V = SIMD3<Double>
let argv = CommandLine.arguments
let path = URL(fileURLWithPath: argv[1])
let folder = URL(fileURLWithPath: argv[2])
var scene = try PackageReader().read(at: path).snapshot
let base = scene
let id = scene.objectOrder[0]
var body = scene.objects[id]!.kind.meshData!
let mesh = scene.meshes[body.meshID]!
func file(_ k: String) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(k)) }
func slot(_ n: Int) -> MaterialID { body.materialSlots[n]! }
let xyz = try file("film").withUnsafeBytes { Array($0.bindMemory(to: Double.self)) }
let deltas = try file("keys").withUnsafeBytes { Array($0.bindMemory(to: Double.self)) }
let names = String(decoding: try file("list"), as: UTF8.self).components(separatedBy: "|")
let count = 490
precondition(
  body.materialSlots.count == 13 && xyz.count == 3 * count
    && deltas.count == names.count * 3 * count)
func vector(_ v: [Double], _ j: Int) -> V { V(v[j * 3], v[j * 3 + 1], v[j * 3 + 2]) }
let pts = (0..<count).map { vector(xyz, $0) }
let next = mesh.nextElementID
var faces = [[UInt64]]()
for side in 0..<2 {
  for row in 0..<4 {
    for j in 0..<48 {
      let a = next + UInt64(245 * side + 49 * row + j)
      let b = a + 1
      let c = a + 50
      let d = a + 49
      faces.append(side == 0 ? [a, b, c] : [c, b, a])
      faces.append(side == 0 ? [a, c, d] : [d, c, a])
    }
  }
}
var model = try mesh.addingPolygons(points: pts, faces: faces)
let added = model.faces.suffix(faces.count).map(\.id)
model = try model.setFaceAttributes(faceIDs: added, smooth: true, materialSlot: 13).get().mesh
precondition(model.meshID == mesh.meshID && model.faceCount == mesh.faceCount + 768)
for i in body.shapeKeys.indices {
  var key = body.shapeKeys[i]
  guard let k = names.firstIndex(of: key.name) else { fatalError("missing key " + key.name) }
  for j in 0..<count {
    let d = vector(deltas, k * count + j)
    if d != .zero { key.vertexDeltas[next + UInt64(j)] = d }
  }
  body.shapeKeys[i] = key
}
let binding = scene.materials[slot(2)]!.baseColorTexture!
let png = try MeshHandle.encodeRGBA8ToPNG(
  rgba8: try file("iris.rgba"), width: 1024, height: 512, isSRGB: true
).get()
scene.images[binding.imageID] = ImageResource(
  id: binding.imageID, name: "Iris fibers", format: .png, width: 1024, height: 512,
  encodedBytes: png)
var tear = MaterialResource(
  name: "Tear film", baseColorFactor: [0.84, 0.57, 0.48, 1], roughnessFactor: 0.093,
  doubleSided: true)
tear.ior = 1.364
tear.transmissionFactor = 0.78
scene.materials[tear.id] = tear
body.materialSlots.append(tear.id)
scene.objects[id]!.kind = .mesh(body)
scene.meshes[body.meshID] = model
print("Ready", path.lastPathComponent, Date())
fflush(stdout)
let output = URL(fileURLWithPath: argv[3])
precondition(!FileManager.default.fileExists(atPath: output.path))
_ = try PackageWriter().write(snapshot: scene, to: output)
let result = try PackageReader().read(at: output)
let q = result.snapshot
precondition(!result.requiresRepair && q.semanticHash() == scene.semanticHash() && !q.isReadOnly)
precondition(q.grooms == base.grooms && q.clips == base.clips)
precondition(q.objects == scene.objects && q.materials == scene.materials)
for (k, ob) in base.objects where k != id { precondition(q.objects[k] == ob) }
for (k, mat) in base.materials { precondition(q.materials[k] == mat) }
for (key, prior) in base.meshes {
  let m = q.meshes[key]!
  precondition(
    m.faceCount == prior.faceCount + (key == body.meshID ? 768 : 0)
      && m.vertexCount == prior.vertexCount + (key == body.meshID ? 490 : 0))
  for (a, b) in zip(m.vertices, prior.vertices) {
    precondition(
      a.id == b.id && a.position.x == b.position.x && a.position.y == b.position.y
        && a.position.z == b.position.z)
  }
  for (a, b) in zip(m.corners, prior.corners) { precondition(a.vertexID == b.vertexID) }
}
let old = base.objects[id]!.kind.meshData!
for (a, b) in zip(old.shapeKeys, body.shapeKeys) {
  var restored = b
  for j in 0..<490 { restored.vertexDeltas.removeValue(forKey: next + UInt64(j)) }
  precondition(restored == a)
}
print(
  "Reopened", path.lastPathComponent,
  "verified geometry, keys, hair, lighting, cameras, maps & animation", q.semanticHash())
