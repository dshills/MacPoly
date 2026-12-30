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
    for dst in ["Gaze", "Look leftward", "Look down", "Blink", "Lid contact", "Eye • rest"] {
      let src = dst + ".trial"
      let index = keys.firstIndex { $0.name == dst }!
      precondition(keys[index].weight == (dst == "Eye • rest" ? 1 : 0) && verts.count == 199795)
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

    let meshID = scene.objects[id]!.kind.meshData!.meshID
    let template = scene.meshes[meshID]!
    let payload = try Data(contentsOf: URL(fileURLWithPath: n + "/rest.trial"))
    let coords = payload.withUnsafeBytes { buf in
      let f = buf.bindMemory(to: Double.self)
      precondition(f.count == 3 * verts.count)
      return verts.enumerated().map { i, v in
        SIMD3(v.position.x, v.position.y, v.position.z)
          + SIMD3(f[i * 3], f[i * 3 + 1], f[i * 3 + 2])
      }
    }
    let moved = try template.moving(to: coords).get()
    precondition(moved.faces.map(\.id) == template.faces.map(\.id))
    let commands =
      [
        DocumentCommand.replaceMesh(
          meshID: meshID, newMesh: moved, label: "Shape brow and lid margins"),
        .setShapeKeys(objectID: id, keys: keys, label: "Carry motion through socket"),
      ] + stage(scene)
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
    precondition(
      s.clips == scene.clips && s.materials == scene.materials && s.images == scene.images
        && s.propertyAnimation == scene.propertyAnimation && s.grooms == scene.grooms
        && s.objects[id]!.kind.meshData!.shapeKeys == keys)
    print(n, "verified", hash)
    fflush(stdout)
  }
}
