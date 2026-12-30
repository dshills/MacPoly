import Foundation
import PolyCore
import PolyStorage

let urls = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
try require(urls.count == 3, "Expected source, groom directory and destination.")
let input = try PackageReader().read(at: urls[0])
try require(
  !input.requiresRepair && !input.snapshot.isReadOnly
    && !FileManager.default.fileExists(atPath: urls[2].path),
  "Expected intact input and a new output path.")
let scene = input.snapshot
let edits = try silver(scene, directory: urls[1]) + adjust(scene)
let history = TransactionHistory(initialSnapshot: scene)
let change = history.commit(command: .batch(commands: edits, label: "Study Kenji’s silhouette"))
guard change.isCommitted else {
  print(change)
  exit(1)
}
let out = history.currentSnapshot
var restored = out
restored.materials = scene.materials
restored.grooms = scene.grooms
for id in scene.objectOrder where scene.objects[id]?.name == "Head II" {
  restored.objects[id] = scene.objects[id]
}
try require(
  restored.semanticHash() == scene.semanticHash(),
  "Unexpected changes outside head, hair and materials.")
let original = scene.objects[scene.objectOrder[0]]!.kind.meshData!
let final = out.objects[out.objectOrder[0]]!.kind.meshData!
try require(
  original.shapeKeys.count == 66 && original.shapeKeys.map(\.id) == final.shapeKeys.map(\.id),
  "Control identity changed.")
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
