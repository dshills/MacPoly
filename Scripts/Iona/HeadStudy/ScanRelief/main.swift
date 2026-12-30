import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

let a = CommandLine.arguments
let scene = try PackageReader().read(at: URL(fileURLWithPath: a[1])).snapshot
let donor = try PackageReader().read(at: URL(fileURLWithPath: a[2])).snapshot
let dest = URL(fileURLWithPath: a[3])
let obj = scene.objects.values.first { $0.kind.meshData?.shapeKeys.count == 66 }!
let data = obj.kind.meshData!
let id = data.materialSlots[0]!
var skin = scene.materials[id]!
let src = donor.materials.values.first!
var cmds = [DocumentCommand]()
for normal in [true, false] {
  let old = scene.images[(normal ? skin.normalTexture! : skin.baseColorTexture!).imageID]!
  let s = donor.images[(normal ? src.normalTexture! : src.baseColorTexture!).imageID]!
  print(old.width, old.height, old.name)
  fflush(stdout)
  let result = try bake(old, s, normal: normal, gain: Double(a[4])!)
  cmds.append(.addImage(image: result))
  if normal {
    skin.normalTexture?.imageID = result.id
  } else {
    skin.baseColorTexture?.imageID = result.id
  }
}
cmds.append(.updateMaterial(material: skin))
if a.count > 5 {
  let mesh = scene.meshes[data.meshID]!
  let verts = mesh.vertices
  let buf = try Data(contentsOf: URL(fileURLWithPath: a[5]))
  let offsets = buf.withUnsafeBytes { raw in
    let f = raw.bindMemory(to: Double.self)
    precondition(f.count == verts.count * 3)
    var result = [UInt64: SIMD3<Double>]()
    for (i, v) in verts.enumerated() {
      let dz = f[i * 3 + 2]
      precondition(dz.isFinite && abs(dz) < 0.0015 && f[i * 3] == 0 && f[i * 3 + 1] == 0)
      let move = (dz * 1e6).rounded() / 1e6
      if move != 0 { result[v.id] = [0, 0, move] }
    }
    return result
  }
  var bytes = obj.id.rawValue.uuid
  bytes.1 ^= 0x72
  bytes.10 ^= 0x4e
  let key = ShapeKey(
    id: ShapeKeyID(rawValue: UUID(uuid: bytes)), name: "Scan relief", weight: 1,
    vertexDeltas: offsets)
  precondition(
    !offsets.isEmpty && !data.shapeKeys.contains { $0.id == key.id || $0.name == key.name })
  cmds.append(
    .setShapeKeys(objectID: obj.id, keys: data.shapeKeys + [key], label: "Register scan relief"))
}
let tx = TransactionHistory(initialSnapshot: scene)
let r = tx.commit(command: .batch(commands: cmds, label: "Register scanned surface"))
guard r.isCommitted else { throw PolyCoreError.invalidOperation("Surface transfer rejected") }
let fitted = tx.currentSnapshot
let hash = fitted.semanticHash()
_ = try tx.undo().get()
precondition(scene.semanticHash() == tx.currentSnapshot.semanticHash())
_ = try tx.redo().get()
precondition(hash == tx.currentSnapshot.semanticHash())
let actor = try StudioCharacter.makePortraitBody(obj.id, in: fitted)
let ready = actor.scene
let head = ready.objects[obj.id]!.kind.meshData!
print("Ready", ready.shownClip!.endFrame, head.shapeKeys.count, ready.shownClip!.name)
fflush(stdout)
precondition(
  head.shapeKeys.count == 67 && head.skinBinding != nil
    && head.shapeKeys.map(\.id) == fitted.objects[obj.id]!.kind.meshData!.shapeKeys.map(\.id))
_ = try PackageWriter().write(snapshot: ready, to: dest)
let reopened = try PackageReader().read(at: dest)
let after = reopened.snapshot
precondition(
  ready.semanticHash() == after.semanticHash() && !reopened.requiresRepair && !after.isReadOnly
    && after.clips == ready.clips && after.grooms == ready.grooms
    && after.objects[obj.id]!.kind.meshData!.shapeKeys == head.shapeKeys)
print(after.semanticHash())
