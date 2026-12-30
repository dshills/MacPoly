import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

let args = CommandLine.arguments
let actor = try PackageReader().read(at: URL(fileURLWithPath: args[1])).snapshot
let old = try PackageReader().read(at: URL(fileURLWithPath: args[2])).snapshot
let id = actor.objectOrder.first!
let data = actor.objects[id]!.kind.meshData!
let slot = data.materialSlots.first!!
let material = old.materials[slot]!
let key = data.shapeKeys.last!
precondition(key.name == "Scan relief" && key.weight == 1)
var keys = data.shapeKeys
keys[keys.count - 1].weight = 0
let neutral = try DocumentReducer.apply(
  command: .setShapeKeys(objectID: id, keys: keys, label: "Turn relief off"), to: actor,
  selection: .init()
).get().snapshot
let initial = try DocumentReducer.apply(
  command: .updateMaterial(material: material), to: neutral, selection: .init()
).get().snapshot
for (n, s) in [("Before", initial), ("Surface", neutral)] {
  precondition(s.clips == actor.clips && s.grooms == actor.grooms)
  let url = URL(fileURLWithPath: args[3] + "/" + n + ".macpoly")
  _ = try PackageWriter().write(snapshot: s, to: url)
  let reopened = try PackageReader().read(at: url)
  precondition(s.semanticHash() == reopened.snapshot.semanticHash() && !reopened.requiresRepair)
  print(n, s.semanticHash())
}
