import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

typealias V = SIMD3<Double>
let args = CommandLine.arguments
var scene = try PackageReader().read(at: URL(fileURLWithPath: args[1])).snapshot
let head = scene.objectOrder[0]
let source = scene
precondition(scene.objects.count == 35 && scene.grooms.count == 10 && scene.clips.isEmpty)
let last = 71
let fps = 24
let frames = Array(0...last)
func key(_ f: Int) -> Int64 { TimeClock.frameToTicks(frame: f, fps: fps) }
func ease(_ a: Int, _ b: Int, _ f: Int) -> Double {
  let t = min(1, max(0, Double(f - a) / Double(b - a)))
  return t * t * (3 - 2 * t)
}
func curve(_ name: String, _ f: Int) -> Double {
  switch name {
  case "Recognition": return ease(22, 45, f) * (1 - 0.68 * ease(49, 71, f))
  case "Lift": return ease(13, 23, f) * (1 - 0.86 * ease(24, 39, f))
  case "Breathe": return 0.5 - 0.5 * cos(2 * Double.pi * Double(f) / 72)
  case "Blink": return ease(9, 12, f) * (1 - ease(13, 18, f))
  case "Clearance":
    let t = curve("Blink", f)
    return 4 * t * (1 - t)
  default: preconditionFailure(name)
  }
}
var tracks = [AnimationTrack]()
let records = try String(contentsOfFile: "keys.tsv", encoding: .utf8)
for line in records.split(separator: "\n") {
  let row = line.split(separator: "\t").map(String.init)
  let n = row[0]
  let label = row[1]
  let id = n == "Head" ? head : scene.objectOrder.first { scene.objects[$0]!.name == n }!
  var o = scene.objects[id]!
  var b = o.kind.meshData!
  let vs = scene.meshes[b.meshID]!.vertices
  let binary = try Data(contentsOf: URL(fileURLWithPath: row[2]))
  var changes = [UInt64: V]()
  binary.withUnsafeBytes { raw in
    let ds = raw.bindMemory(to: Double.self)
    precondition(ds.count == vs.count * 3)
    for (i, v) in vs.enumerated() {
      let d = V(ds[3 * i], ds[3 * i + 1], ds[3 * i + 2])
      precondition(d.x.isFinite && d.y.isFinite && d.z.isFinite)
      if d != .zero { changes[v.id] = d }
    }
  }
  precondition(!changes.isEmpty)
  let isArtist = label.hasPrefix("Portrait • ")
  let value =
    [
      "Portrait • Jaw width": 0.16, "Portrait • Chin projection": 0.2,
      "Portrait • Lip fullness": 0.24, "Portrait • Mouth width": 0.3,
      "Portrait • Malar volume": 0.23,
    ][label] ?? Double(row[3])!
  let shape = ShapeKey(
    name: label, weight: value, vertexDeltas: changes, range: isArtist ? -1...1 : 0...1)
  b.shapeKeys.append(shape)
  o.kind = .mesh(b)
  scene.objects[id] = o
  if row[4] == "take" {
    let keys = frames.map { f in Keyframe(tick: key(f), value: .scalar(curve(label, f))) }
    tracks.append(AnimationTrack(target: .shapeKeyWeight(id, shape.id), keyframes: keys))
  }
}
for id in scene.objectOrder {
  let name = scene.objects[id]!.name
  if name == "ThreeQuarter" { scene.objects[id]?.name = "Three-quarter" }
  guard name.hasSuffix(" gaze") || id == head else { continue }
  let keys = frames.map { f -> Keyframe in
    let glance = 1 - ease(10, 15, f)
    let smile = curve("Recognition", f)
    let turn = 1 - ease(10, 32, f)
    let v: V
    if id == head {
      v = V(
        3.35 + 1.5 * turn - 1.3 * smile + 1.1 * ease(53, 71, f), -12 * turn + 2.1 * smile,
        -1.2 * turn + 2.4 * smile)
    } else {
      let convergence = name == "Right gaze" ? 1.8 : -1.8
      v = V(
        -3.1 - 1.4 * turn + 1.3 * smile + 2.5 * glance,
        convergence + 12 * turn - 2.1 * smile - 12 * glance, 0)
    }
    return Keyframe(tick: key(f), value: .quat(.fromEulerXYZDegrees(v)))
  }
  tracks.append(AnimationTrack(target: .objectRotation(id), keyframes: keys))
}
let take = AnimationClip(name: "Recognition", fps: fps, endFrame: last, tracks: tracks)
scene.clips[take.id] = take
scene.renderSettings.activeClipID = take.id
scene.objects[head]?.name = "Mira"
scene.name = "Mira • Recognition"

for id in scene.objectOrder {
  guard var obj = scene.objects[id], case .light(var light) = obj.kind else { continue }
  if obj.name == "Portrait Rim" {
    light.intensity = 20
    obj.transform = CameraMath.cameraWorldTransform(
      eye: [0.297, 0.29, -0.325], target: [0, 0, -0.050])
    light.color = [1, 0.84, 0.65]
  }
  if obj.name == "Portrait Key" { light.intensity = 8.9 }
  if obj.name == "Portrait Fill" {
    light.intensity = 3.4
    light.color = [0.74, 0.83, 1]
  }
  obj.kind = .light(light)
  scene.objects[id] = obj
}
for (label, pos, w, h, intensity, col) in [
  ("Eye softbox", V(-0.17, 0.078, 0.52), 0.083, 0.075, 1.16, V(1, 1, 1)),
  ("Left edge", V(-0.36, 0.155, -0.15), 0.143, 0.47, 1.85, V(0.65, 0.78, 1)),
] {
  let t = CameraMath.cameraWorldTransform(eye: pos, target: [0, -0.005, 0.012])
  let l = LightData(kind: .area(width: w, height: h), color: col, intensity: intensity)
  let o = SceneObject(
    name: label, collectionID: scene.rootCollectionID, childOrder: scene.objectOrder.count,
    transform: t, kind: .light(l))
  scene.objects[o.id] = o
  scene.objectOrder.append(o.id)
  scene.collections[scene.rootCollectionID]?.objectIDs.append(o.id)
}
for (id, m) in scene.materials {
  if m.name == "Iris" { scene.materials[id]?.baseColorFactor = [0.28, 0.43, 0.48, 1] }
}

let out = URL(fileURLWithPath: args[2])
_ = try PackageWriter().write(snapshot: scene, to: out)
let back = try PackageReader().read(at: out)
let s = back.snapshot
precondition(
  !back.requiresRepair && !s.isReadOnly && s.semanticHash() == scene.semanticHash()
    && scene.grooms == source.grooms && s.clips == scene.clips)
print(scene.name, s.objects[head]!.kind.meshData!.shapeKeys.count, tracks.count, s.semanticHash())
