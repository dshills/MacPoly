import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

typealias V = SIMD3<Double>
func sat(_ x: Double) -> Double { max(0, min(1, x)) }
func smooth(_ lo: Double, _ hi: Double, _ x: Double) -> Double {
  let t = sat((x - lo) / (hi - lo))
  return t * t * (3 - 2 * t)
}
func bell(_ x: Double) -> Double { exp(-x * x) }
func mix(_ a: V, _ b: V, _ t: Double) -> V { a + (b - a) * t }
let args = CommandLine.arguments
let before = try PackageReader().read(at: URL(fileURLWithPath: args[1])).snapshot
print("original", before.semanticHash())
guard before.semanticHash() == "4230ea4673b998a76fd4aa60621f439183f390ce6b06984b2c92662f5aeab7ea" else {
  throw PolyCoreError.invalidOperation("Expected the Studio 58 Mira eye study.")
}
var scene = before
let dest = URL(fileURLWithPath: args[2])
precondition(!FileManager.default.fileExists(atPath: dest.path))
try lashes(&scene)
try skin(&scene)
_ = try PackageWriter().write(snapshot: scene, to: dest)
let back = try PackageReader().read(at: dest)
precondition(
  !back.requiresRepair && !back.snapshot.isReadOnly
    && back.snapshot.semanticHash() == scene.semanticHash())
precondition(
  scene.clips == before.clips && scene.renderSettings == before.renderSettings
    && scene.meshes.mapValues(\.contentHashHex) == before.meshes.mapValues(\.contentHashHex))
print(scene.semanticHash())
