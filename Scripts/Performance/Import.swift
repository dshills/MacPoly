import Foundation
import PolyCore
import PolyExchange

// The same OBJ sections exercise the previous per-object importer and
// the new atomic import. UI reevaluation is excluded on both sides.
var text = ""
for i in 0..<240 {
    text += "o Part\(i)\nv \(i) 0 0\nv \(i) 1 0\nv \(i) 0 1\nf -3 -2 -1\n"
}
let data = Data(text.utf8)
let origin = DocumentSnapshot.makeDefault()
func ms(_ start: UInt64) -> Double { Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6 }
var wall = [Double](), publish = [Double](), preview = [Double]()
for run in -1..<5 {
    let h = TransactionHistory(initialSnapshot: origin)
    let boundsStart = DispatchTime.now().uptimeNanoseconds
    let bounds = try previewOBJBounds(data: data)
    let boundsTime = ms(boundsStart)
    let start = DispatchTime.now().uptimeNanoseconds
    let input = try importOBJ(data: data, name: "Trial")
    let scene = input.snapshot
    precondition(scene.objects.count == 240 && bounds == input.bounds)
    #if BASELINE
    let commit = start
    for image in scene.images.values { precondition(h.commit(command: .addImage(image: image)).isCommitted) }
    for mat in scene.materials.values { precondition(h.commit(command: .createMaterial(material: mat)).isCommitted) }
    for id in scene.objectOrder {
        var obj = scene.objects[id]!
        obj.collectionID = origin.rootCollectionID
        let mid = obj.kind.meshData!.meshID
        precondition(h.commit(command: .addObject(object: obj, mesh: scene.meshes[mid],
                                                 meshName: scene.meshNames[mid])).isCommitted)
    }
    #else
    let command = try input.appendCommand(to: origin)
    let commit = DispatchTime.now().uptimeNanoseconds
    precondition(h.commit(command: command).isCommitted)
    #endif
    let main = ms(commit), elapsed = ms(start)
    let count = h.undoCount
    precondition(h.currentSnapshot.objects.count == origin.objects.count + 240)
    let result = h.currentSnapshot.semanticHash()
    #if !BASELINE
    precondition(count == 1)
    #endif
    if run == 0 {
        while h.canUndo { _ = try h.undo().get() }
        precondition(origin.semanticHash() == h.currentSnapshot.semanticHash())
        while h.canRedo { _ = try h.redo().get() }
        precondition(result == h.currentSnapshot.semanticHash())
        print("Undo steps", count)
    }
    if run >= 0 { wall.append(elapsed); publish.append(main); preview.append(boundsTime) }
}
print("240 OBJ objects, median ms, preview",preview.sorted()[2],"total",wall.sorted()[2],"main thread",publish.sorted()[2])
