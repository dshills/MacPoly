import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

let args = CommandLine.arguments
let src = URL(fileURLWithPath: args[1])
let dst = URL(fileURLWithPath: args[2])
try FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
for n in args.dropFirst(3) {
  try autoreleasepool {
    let read = try PackageReader().read(at: src.appendingPathComponent(n + ".macpoly"))
    let scene = read.snapshot
    let id = scene.objectOrder.first { scene.objects[$0]?.kind.meshData?.shapeKeys.count == 66 }!
    let verts = scene.meshes[scene.objects[id]!.kind.meshData!.meshID]!.vertices
    var keys = scene.objects[id]!.kind.meshData!.shapeKeys
    let out = dst.appendingPathComponent(n + ".macpoly")
    precondition(
      !FileManager.default.fileExists(atPath: out.path) && verts.count == 199795
        && !read.requiresRepair && !scene.isReadOnly)
    for (src, dst) in [
      ("curve", "Eye • rest"), ("relief", "Lower lid roll"),
      ("browshift", "Brow finesse"),
    ] {
      let index = keys.firstIndex { $0.name == dst }!
      precondition(keys[index].weight == 1 && verts.count == 199795)
      let raw = try Data(contentsOf: URL(fileURLWithPath: n + "/" + src))
      var d = keys[index].vertexDeltas
      let old = d.count
      raw.withUnsafeBytes { buf in
        let f = buf.bindMemory(to: Double.self)
        precondition(f.count == 3 * verts.count)
        for i in verts.indices {
          let q = SIMD3(f[i * 3], f[i * 3 + 1], f[i * 3 + 2])
          if q != .zero {
            let id = verts[i].id
            precondition(simd_length(q) < 0.007)
            let pos = (d[id] ?? .zero) + q
            d[id] = (pos * 1e6).rounded(.toNearestOrAwayFromZero) / 1e6
          }
        }
      }
      print(n, dst, old, d.count)
      fflush(stdout)
      keys[index].vertexDeltas = d
    }

    let skinID = scene.objects[id]!.kind.meshData!.materialSlots[0]!
    let original = scene.materials[skinID]!.baseColorTexture!.imageID
    guard let old = PortraitSkinLight(in: scene, portrait: id), !old.enabled else {
      fatalError("Use the unrelit, unmodified study source")
    }
    let revised = try pigment(scene.images[original]!)
    let map = DocumentCommand.relinkImage(imageID: original, newImage: revised)
    let fresh = try DocumentReducer.apply(command: map, to: scene, selection: .init()).get()
      .snapshot
    let light = PortraitSkinLight(in: fresh, portrait: id)!
    let relight = try light.command(in: fresh, portrait: id, enabled: true)
    let commands = [
      map, relight,
      DocumentCommand.setShapeKeys(objectID: id, keys: keys, label: "Fit eye contours"),
    ]
    let tx = TransactionHistory(initialSnapshot: scene)
    let edit = tx.commit(command: .batch(commands: commands, label: "Fit lid arcs and brows"))
    guard edit.isCommitted else {
      print(edit)
      exit(1)
    }
    let result = tx.currentSnapshot
    let hash = result.semanticHash()
    _ = try tx.undo().get()
    precondition(tx.currentSnapshot.semanticHash() == scene.semanticHash())
    _ = try tx.redo().get()
    precondition(tx.currentSnapshot.semanticHash() == hash)
    _ = try PackageWriter().write(snapshot: result, to: out)
    let check = try PackageReader().read(at: out)
    let s = check.snapshot
    precondition(!check.requiresRepair && !s.isReadOnly && s.semanticHash() == hash)
    let pair = PortraitSkinLight(in: s, portrait: id)!
    let restore = try pair.command(in: s, portrait: id, enabled: false)
    let plain = try DocumentReducer.apply(command: restore, to: s, selection: .init()).get()
      .snapshot
    let again = try light.command(in: plain, portrait: id, enabled: true)
    let checkOn = try DocumentReducer.apply(command: again, to: plain, selection: .init()).get()
      .snapshot
    precondition(pair.enabled && checkOn.semanticHash() == hash)
    precondition(plain.images[original] == revised && scene.images.count + 1 == s.images.count)
    precondition(
      s.clips == scene.clips && plain.materials == scene.materials
        && s.propertyAnimation == scene.propertyAnimation && s.grooms == scene.grooms
        && s.objects[id]!.kind.meshData!.shapeKeys == keys)
    print(n, "verified", hash)
    fflush(stdout)
  }
}
