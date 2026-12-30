import Foundation
import PolyCore
import PolyStorage

let urls = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
try require(urls.count == 3, "Expected source, displacement directory and destination.")
let input = try PackageReader().read(at: urls[0])
try require(
  !input.requiresRepair && !input.snapshot.isReadOnly
    && !FileManager.default.fileExists(atPath: urls[2].path),
  "Expected intact input and a new output path.")
let scene = input.snapshot
let edits = try drape(scene, urls[1].path) + rig(scene)
let history = TransactionHistory(initialSnapshot: scene)
let change = history.commit(
  command: .batch(commands: edits, label: "Settle the collar, nape and portrait lighting"))
guard change.isCommitted else {
  print(change)
  exit(1)
}
let out = history.currentSnapshot
var restored = out
for id in scene.objectOrder {
  let o = scene.objects[id]!
  if let data = o.kind.meshData {
    restored.meshes[data.meshID] = scene.meshes[data.meshID]
  }
  if let g = scene.grooms[id] {
    let next = out.grooms[id]!
    try require(
      next.guides.map(\.id) == g.guides.map(\.id)
        && next.guides.map(\.root) == g.guides.map(\.root), "Groom identity changed.")
    restored.grooms[id] = g
  }
  if o.kind.lightData != nil { restored.objects[id] = o }
}
let cotton = scene.materials.values.first { $0.name == "Cotton" }!
restored.materials[cotton.id] = cotton
try require(
  restored.semanticHash() == scene.semanticHash(),
  "Unexpected changes to expression, animation or materials.")
let hash = out.semanticHash()
_ = try history.undo().get()
try require(history.currentSnapshot.semanticHash() == scene.semanticHash(), "Undo failed.")
_ = try history.redo().get()
try require(history.currentSnapshot.semanticHash() == hash, "Redo failed.")
_ = try PackageWriter().write(snapshot: out, to: urls[2])
let check = try PackageReader().read(at: urls[2])
try require(
  !check.requiresRepair && !check.snapshot.isReadOnly && check.snapshot.semanticHash() == hash
    && check.snapshot.grooms == out.grooms, "Reopen failed.")
print(hash, "undo, redo and reopen passed")
