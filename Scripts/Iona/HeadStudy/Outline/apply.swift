import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

let args = CommandLine.arguments
let src = URL(fileURLWithPath: args[1])
let dst = URL(fileURLWithPath: args[2])
try FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
let nasal = args.dropFirst(3).first == "--nasal"
let channels = nasal ? [("ridge", "Nose planes")] : [("pinna", "Helix span"), ("throat", "Jaw and pinna")]
for n in args.dropFirst(nasal ? 4 : 3) {
  try autoreleasepool {
    let read = try PackageReader().read(at: src.appendingPathComponent(n + ".macpoly"))
    let scene = read.snapshot
    let heads = scene.objectOrder.filter { scene.objects[$0]?.kind.meshData?.shapeKeys.count == 66 }
    guard heads.count == 1, let id = heads.first else {
      throw PolyCoreError.invalidOperation("Expected one fitted head.")
    }
    let verts = scene.meshes[scene.objects[id]!.kind.meshData!.meshID]!.vertices
    var keys = scene.objects[id]!.kind.meshData!.shapeKeys
    let out = dst.appendingPathComponent(n + ".macpoly")
    precondition(
      !FileManager.default.fileExists(atPath: out.path) && verts.count == 199795
        && !read.requiresRepair && !scene.isReadOnly)
    for (file, name) in channels {
      let raw = try Data(contentsOf: URL(fileURLWithPath: n + "/" + file))
      let idx = keys.firstIndex { $0.name == name }!
      precondition(raw.count == verts.count * 24 && keys[idx].weight == 1)
      var offsets = keys[idx].vertexDeltas
      raw.withUnsafeBytes { buf in
        let p = buf.bindMemory(to: Double.self)
        for i in verts.indices {
          let d = SIMD3<Double>(p[i * 3], p[i * 3 + 1], p[i * 3 + 2])
          if simd_length(d) >= 0.0000002 {
            precondition(verts[i].id == UInt64(i + 1) && simd_length(d) < 0.014)
            let pos = (offsets[verts[i].id] ?? .zero) + d
            // Bound decimal expansion while leaving every other offset intact.
            var q = pos
            for j in 0..<3 { q[j] = (pos[j] * 1e7).rounded() / 1e7 }
            precondition(simd_length(q - pos) < 9e-8)
            offsets[verts[i].id] = q
          }
        }
      }
      keys[idx].vertexDeltas = offsets
    }
    let tx = TransactionHistory(initialSnapshot: scene)
    let edit = tx.commit(
      command: .setShapeKeys(objectID: id, keys: keys, label: nasal ? "Fit nasal curvature" : "Fit ear and jaw contours"))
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
      s.clips == scene.clips && s.materials == scene.materials && s.grooms == scene.grooms
        && s.objects[id]!.kind.meshData!.shapeKeys == keys)
    print(n, "verified", hash)
    fflush(stdout)
  }
}
