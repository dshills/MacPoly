import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

let args = CommandLine.arguments
guard args.count == 5 else { throw PolyCoreError.invalidOperation("browpass original.macpoly output.macpoly Input-Front.json Input-Front.png") }
let original = try PackageReader().read(at: URL(fileURLWithPath:args[1])).snapshot
guard let id = original.objects.values.first(where: { $0.name == "Iona" })?.id,
      StudioCranialDepth(in:original,person:id) != nil else { throw PolyCoreError.invalidOperation("Expected fitted Iona") }
var scene = original
try fit(&scene,id,Arch(args[3],args[4]))
let url = URL(fileURLWithPath:args[2])
_ = try PackageWriter().write(snapshot:scene,to:url)
let saved = try PackageReader().read(at:url).snapshot
precondition(saved.semanticHash() == scene.semanticHash() && saved.clips == original.clips)
precondition(StudioCranialDepth(in:saved,person:id) != nil)
let old = original.objects[id]!.kind.meshData!, new = saved.objects[id]!.kind.meshData!
precondition(old.shapeKeys.count == new.shapeKeys.count)
for (a,b) in zip(old.shapeKeys,new.shapeKeys) {
    precondition(a.id == b.id && a.weight == b.weight && a.vertexDeltas.allSatisfy { b.vertexDeltas[$0.key] == $0.value })
}
precondition(old.skinBinding!.vertexWeights.allSatisfy { new.skinBinding!.vertexWeights[$0.key] == $0.value })
print("Reopened",url.path)
