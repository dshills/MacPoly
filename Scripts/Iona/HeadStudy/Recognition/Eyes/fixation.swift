import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

let a = CommandLine.arguments
func open(_ p: String) throws -> DocumentSnapshot {
  let back = try PackageReader().read(at: URL(fileURLWithPath: p))
  precondition(!back.requiresRepair && !back.snapshot.isReadOnly)
  return back.snapshot
}
let s = try open(a[1])
let old = try open(a[2])
precondition(
  s.renderSettings == old.renderSettings && s.grooms == old.grooms
    && s.objects.count == old.objects.count)
precondition(s.meshes.mapValues(\.contentHashHex) == old.meshes.mapValues(\.contentHashHex))
let clip = s.shownClip!
precondition(clip.tracks.count == 21 && clip.endFrame == 71 && clip.fps == 24)
let head = s.objectOrder[0]
let pivots = s.objectOrder.filter { s.objects[$0]!.name.hasSuffix(" gaze") }
precondition(pivots.count == 2)
let z = s.objects[s.renderSettings.activeCameraID!]!.transform.translation.z + 0.105
var peak = 0.0
var half = 0.0
for i in 0...142 {
  let tick = TimeClock.frameToTicks(frame: i, fps: 48)
  let pose = AnimationEvaluator.evaluate(snapshot: s, clipID: clip.id, tick: tick)
  let initial = AnimationEvaluator.evaluate(snapshot: old, clipID: clip.id, tick: tick)
  precondition(initial.shapeKeyWeights == pose.shapeKeyWeights)
  precondition(initial.objectTransforms[head] == pose.objectTransforms[head])
  let h = pose.objectTransforms[head]!
  let hit = pivots.map { id -> SIMD3<Double> in
    let p = pose.objectTransforms[id]!
    let x = h.translation + h.rotation.rotate(p.translation)
    let d = h.rotation.rotate(p.rotation.rotate([0, 0, 1]))
    precondition(d.z > 0.9)
    return x + d * ((z - x.z) / d.z)
  }
  let gap = simd_distance(hit[0], hit[1]) * 1000
  if i % 2 == 0 { peak = max(peak, gap) } else { half = max(half, gap) }
}
print(
  "Verified", s.meshes.count, "mesh hashes,", s.grooms.count,
  "grooms, camera settings and 143 native head transforms and shape weight samples")
print("Separation on the fixation plane (mm). Keyed max", peak, "interpolated max", half)
precondition(peak < 0.00001 && half < 0.15)
print("Reopened", s.semanticHash())
