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
typealias V = SIMD3<Double>
precondition(s.meshes.mapValues(\.contentHashHex) == old.meshes.mapValues(\.contentHashHex))
precondition(
  s.renderSettings == old.renderSettings && s.clips == old.clips && s.materials == old.materials)
let clip = s.shownClip!
let changed = Set(s.grooms.keys.filter { s.grooms[$0] != old.grooms[$0] })
precondition(changed.count == 2 && s.grooms.count == old.grooms.count)
print(
  "meshes", s.meshes.count, "unchanged, retained tracks", clip.tracks.count, "grooms",
  s.grooms.count, "edited", changed.count)
for id in s.objectOrder {
  let obj = s.objects[id]!
  if obj.name != "Upper lashes" { precondition(obj == old.objects[id]!) }
  if !changed.contains(id) { continue }
  let b = obj.kind.meshData!
  let original = old.objects[id]!.kind.meshData!
  let upper = obj.name == "Upper lashes"
  let m = s.meshes[b.meshID]!
  let g = s.grooms[id]!
  let prev = old.grooms[id]!
  for (guide, other) in zip(g.guides, prev.guides) {
    precondition(guide.root == other.root && guide.id == other.id)
  }
  let radii = g.guides.map { Double($0.radius) * 1e6 }.sorted()
  print(
    obj.name, prev.guides.count, g.guides.count, "root radius µm", radii.first!,
    radii[radii.count / 2], radii.last!)
  let vs = m.vertices
  let indexes = Dictionary(uniqueKeysWithValues: vs.enumerated().map { ($1.id, $0) })
  var maxDist = 0.0
  var maxLength = 0.0
  var n = 0
  for i in 0...142 {
    let tick = TimeClock.frameToTicks(frame: i, fps: 48)
    let pose = AnimationEvaluator.evaluate(snapshot: s, clipID: clip.id, tick: tick)
    let positions = vs.map { v -> V in
      var p = V(pgVec3d: v.position)
      for key in b.shapeKeys {
        if let d = key.vertexDeltas[v.id] { p += d * (pose.shapeKeyWeights[key.id] ?? key.weight) }
      }
      return p
    }
    let moved = try m.rebuildingWithPositions(positions).get()
    let hairs = try g.deformed(on: moved)
    precondition(hairs.count == g.guides.count)
    var lifts = [Double]()
    for (hair, guide) in zip(hairs, g.guides) {
      let root = guide.root
      let p = (0..<3).reduce(V.zero) {
        $0 + positions[indexes[root.vertexIDs[$1]]!] * root.barycentric[$1]
      }
      precondition(hair.points.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
      maxDist = max(maxDist, simd_distance(p, hair.points[0]))
      let len = zip(hair.points, hair.points.dropFirst()).reduce(0.0) {
        $0 + simd_distance($1.0, $1.1)
      }
      maxLength = max(maxLength, len)
      lifts.append((hair.points.last!.y - p.y) * 1000)
      n += 1
    }
    if [24, 52, 88].contains(i) {
      let lift = lifts.sorted()[lifts.count / 2]
      print("frame", i / 2, "median tip lift mm", lift)
      if upper { precondition(i == 24 ? lift < -0.5 : lift > 0.5) }
    }
  }
  print("roots", n, "max error m", maxDist, "max length mm", maxLength * 1000)
  precondition(maxDist < 1e-10 && maxLength < 0.015)
  for (l, r) in zip(b.shapeKeys, original.shapeKeys) where l.name != "Blink" {
    precondition(l == r)
  }
}
