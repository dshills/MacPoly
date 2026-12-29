import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

@testable import PolyMetal

typealias V = SIMD3<Double>
let argv = CommandLine.arguments
for a in CommandLine.arguments.dropFirst(3) {
  try autoreleasepool {
    let path = URL(fileURLWithPath: argv[1]).appendingPathComponent(a + "/" + a + ".macpoly")
    let root = URL(fileURLWithPath: argv[2]).appendingPathComponent(a)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let s = try PackageReader().read(at: path).snapshot
    let b = s.objects[s.objectOrder[0]]!.kind.meshData!
    let m = s.meshes[b.meshID]!
    precondition(b.shapeKeys.count == 57 && b.materialSlots.count == 13)
    let vs = m.vertices
    var xyz = vs.map { V($0.position.x, $0.position.y, $0.position.z) }
    print(
      a, vs.count, vs.first!.id, vs[vs.count - 723].id, vs.last!.id,
      b.shapeKeys.filter { $0.weight != 0 }.count)
    var motion = [Double]()
    let keys = b.shapeKeys
    for k in keys {
      for (idx, v) in vs.enumerated() {
        if let d = k.vertexDeltas[v.id] {
          xyz[idx] += k.weight * d
          if idx < 437 * 344 { motion += [Double(idx), d.x, d.y, d.z] }
        }
      }
      motion += [-1, k.weight, 0, 0]
    }
    let flat = xyz.flatMap { [$0.x, $0.y, $0.z] }
    try flat.withUnsafeBytes { try Data($0).write(to: root.appendingPathComponent("positions")) }
    try motion.withUnsafeBytes { try Data($0).write(to: root.appendingPathComponent("motion")) }
    try keys.map(\.name).joined(separator: "|").write(
      to: root.appendingPathComponent("list"), atomically: true, encoding: .utf8)
  }
}
