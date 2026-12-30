// Mira / The returning glance. Material colors are linear before encoding.
// The eye meshes use a planar UV map. The image rows increase with mesh V.
// A restrained lid tint is embedded in the textures for this short take.
// Catchlights are live reflections, with no dots in the texture maps.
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
func srgb(_ x: Double) -> UInt8 {
  UInt8((255 * sat(x > 0.0031308 ? 1.055 * pow(x, 1 / 2.4) - 0.055 : 12.92 * x)).rounded())
}
func pigment(_ a: Double, _ r: Double) -> V {
  let t =
    a + 0.009 * sin(19 * a + 7 * r) + 0.013 * sin(13 * a - 4 * r) + 0.002 * sin(49 * a - 7 * r)
  let weave = cos(65 * t + 3.1 * sin(23 * a) + 7 * r) * sin(35 * t + 3 * r)
  let bundles = sin(21 * t + 2 * r) + 0.65 * sin(36 * t - 4 * r) + 0.55 * cos(13 * t + 5 * r)
  let stria =
    sin(178 * t + 2 * sin(13 * r + 19 * a)) + 0.66 * cos(245 * t - 12 * r) + 0.65
    * sin(133 * t + 12 * r)
  let fold = 0.52 + 0.029 * sin(16 * a) + 0.025 * cos(37 * a) + 0.016 * sin(56 * t)
  let trough = bell((r - fold - 0.053) / 0.055) * smooth(-0.2, 0.81, bundles)
  let fleck = bell((r - fold + 0.02) / 0.041) * smooth(-0.55, 0.2, weave)
  let ring =
    smooth(0.675, 0.9, r)
    * (cos(128 * r + sin(14 * t) + 2 * cos(7 * t)) + 0.52 * sin(83 * r - 3 * cos(5 * t)))
  let texture =
    0.54 + 0.11 * bundles + 0.13 * weave + 0.065 * stria + 0.049 * ring + 0.21 * fleck - 0.32
    * trough
  let hue = mix(V(0.34, 0.262, 0.163), V(0.195, 0.326, 0.347), smooth(fold - 0.066, fold + 0.12, r))
  let base = hue * max(0.09, texture)
  let outer = smooth(0.786, 0.972, r + 0.015 * bundles + 0.007 * stria)
  let inner = smooth(0.35, 0.422, r + weave * 0.018)
  let light = 1.14 - 0.77 * smooth(-0.08, 0.54, -r * sin(a))
  return mix(V(0.003, 0.002, 0.002), mix(base, V(0.033, 0.06, 0.074), outer), inner) * light
}
func white(_ a: Double, _ r: Double) -> V {
  let y = r * sin(a)
  let threads = sin(
    20 * a + 0.45 * sin(40 * r + 16 * a) + 0.22 * sin(109 * r - 24 * a) + cos(18 * r))
  let veins = pow(max(0, threads), 24) * smooth(0.53, 0.95, r) * (0.48 + 0.36 * cos(9 * a + 27 * r))
  let pigment = mix(V(0.538, 0.472, 0.431), V(0.295, 0.145, 0.128), smooth(0.49, 0.91, r))
  let red = mix(pigment, V(0.28, 0.058, 0.032), veins * 0.60)
  let band = smooth(0.401, 0.487, r + 0.002 * cos(72 * a) + 0.003 * sin(49 * a))
  let lift = 1 - 0.74 * smooth(-0.05, 0.20, -y) - 0.16 * smooth(-0.15, -0.33, -y)
  return mix(V(0.156, 0.201, 0.241), red, band) * lift
}
func map(_ id: ImageID, _ name: String, _ paint: (Double, Double) -> V) throws -> ImageResource {
  let n = 768
  var rgba = [UInt8]()
  rgba.reserveCapacity(4 * n * n)
  for j in 0..<n {
    let y = 1 - (Double(j) + 0.5) * 2 / Double(n)
    for i in 0..<n {
      let x = (Double(i) + 0.5) * 2 / Double(n) - 1
      let value = paint(atan2(y, x), hypot(x, y))
      rgba.append(srgb(value.x))
      rgba.append(srgb(value.y))
      rgba.append(srgb(value.z))
      rgba.append(255)
    }
  }
  let bytes = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(rgba), width: n, height: n, isSRGB: true)
    .get()
  return ImageResource(id: id, name: name, format: .png, width: n, height: n, encodedBytes: bytes)
}
let args = CommandLine.arguments
let before = try PackageReader().read(at: URL(fileURLWithPath: args[1])).snapshot
guard before.semanticHash() == "d4bc28536c9fd722b9b42414dde9db3195a989035d2c65633e2c680210808a2a"
else {
  throw PolyCoreError.invalidOperation("Expected the original Studio 57 Mira Recognition project.")
}
var scene = before
let dest = URL(fileURLWithPath: args[2])
precondition(!FileManager.default.fileExists(atPath: dest.path))
// Re-project a single, finite fixation point into both rotating sockets.
// The glance returns behind the blink. Two small re-fixations avoid a
// frame-locked stare as the head settles. Other channels are untouched.
var clip = before.shownClip!
let headID = before.objectOrder[0]
let headKeys = clip.tracks.first { $0.target == .objectRotation(headID) }!.keyframes
let cam = before.objects[before.renderSettings.activeCameraID!]!.transform.translation
var changed = Set<Int>()
for i in clip.tracks.indices {
  guard case .objectRotation(let id) = clip.tracks[i].target,
    let pivot = before.objects[id], pivot.name.hasSuffix(" gaze")
  else { continue }
  precondition(pivot.parentID == headID && clip.tracks[i].keyframes.count == 72)
  changed.insert(i)
  for j in headKeys.indices {
    let f = Double(j)
    let t = smooth(10, 15, f)
    let side = -0.186 - 0.018 * smooth(4, 6, f)
    let shift =
      0.010 - 0.021 * smooth(22, 24, f) + 0.012 * smooth(32, 34, f) - 0.012 * smooth(55, 57, f)
    let down = -0.045 + 0.012 * smooth(4, 6, f)
    let height =
      0.006 - 0.007 * smooth(23, 25, f) + 0.004 * smooth(32, 34, f) - 0.017 * smooth(55, 57, f)
    let world = V(
      cam.x + (1 - t) * side + t * shift, cam.y + (1 - t) * down + t * height, cam.z + 0.105)
    guard case .quat(let q) = headKeys[j].value else { preconditionFailure() }
    let ray = q.inverse.rotate(world) - pivot.transform.translation
    let angles = V(-atan2(ray.y, hypot(ray.x, ray.z)), atan2(ray.x, ray.z), 0)
    let aim = Quatd.fromEulerXYZRadians(angles)
    let check = q.rotate(
      pivot.transform.translation
        + aim.rotate(V(0, 0, sqrt(ray.x * ray.x + ray.y * ray.y + ray.z * ray.z))))
    precondition(abs(check.x - world.x) + abs(check.y - world.y) + abs(check.z - world.z) < 1e-10)
    clip.tracks[i].keyframes[j].value = .quat(aim)
  }
}
precondition(changed.count == 2)
// Pull the corners into a gentler slant and wrap the upper tissue over
// the outer globe. Propagate to the lash strips and the lower meniscus
// by sampling the same cubic support, fade the change out during closure.
let headBody = scene.objects[headID]!.kind.meshData!
let base = scene.meshes[headBody.meshID]!.vertices
var deltas = [[V]]()
for k in 0..<2 {
  var strip = [V]()
  for j in 0..<34 {
    let upper = j <= 9 || j >= 27
    let pt = base[base.count - 272 + k * 136 + 34 + j].position
    let x = (1000 * abs(pt.x) - 31.45) / 13.05
    let t = max(0, 1 - x * x)
    let slant = 0.59 * x - 0.12 * x * x
    let arch = (upper ? 0.27 - 0.78 * smooth(-0.42, 0.84, x) : -0.31 + 0.19 * x) * t
    let y = slant + arch
    let z = 0.10 * t + (upper ? -0.34 : 0.31) * y * t
    strip.append(V(0, y, z) * 0.001)
  }
  deltas.append(strip)
}
func support(_ side: Int, _ u: Double) -> V {
  let j = Int(floor(u))
  let t = u - floor(u)
  let r = deltas[side]
  let w0 = pow(1 - t, 3) / 6
  let w1 = (4 - 6 * t * t + 3 * t * t * t) / 6
  let w2 = (1 + 3 * t + 3 * t * t - 3 * t * t * t) / 6
  let w3 = t * t * t / 6
  return r[(j + 33) % 34] * w0 + r[(j + 34) % 34] * w1 + r[(j + 35) % 34] * w2 + r[(j + 36) % 34]
    * w3
}
for id in scene.objectOrder {
  guard var o = scene.objects[id], var b = o.kind.meshData,
    let rest = b.shapeKeys.firstIndex(where: { $0.name == "Rest" }),
    let blink = b.shapeKeys.firstIndex(where: { $0.name == "Blink" })
  else { continue }
  let vs = scene.meshes[b.meshID]!.vertices
  for (i, v) in vs.enumerated() {
    let delta: V
    if id == headID {
      let j = i - (vs.count - 272)
      if j < 0 { continue }
      delta = deltas[j / 136][j % 34]
    } else if o.name.hasSuffix(" wet margin") {
      delta = support(o.name.hasPrefix("Left") ? 1 : 0, 9 + 18 * Double(i / 8) / 68)
    } else if o.name.hasSuffix(" lashes") {
      let u = Double(i % 61) / 60
      delta = support(i / 183, o.name.hasPrefix("Upper") ? -5.25 + 13.38 * u : 24 - 14 * u)
    } else {
      preconditionFailure(o.name)
    }
    b.shapeKeys[rest].vertexDeltas[v.id, default: .zero] += delta
    b.shapeKeys[blink].vertexDeltas[v.id, default: .zero] -= delta
  }
  o.kind = .mesh(b)
  scene.objects[id] = o
}
scene.clips[clip.id] = clip
// Widen and roll the inner medial section of Mira’s existing 69-ring
// meniscus. Fold it down with the lower lid using the existing blink target.
for id in scene.objectOrder {
  guard var o = scene.objects[id], o.name.hasSuffix(" wet margin"), var body = o.kind.meshData
  else { continue }
  let vs = scene.meshes[body.meshID]!.vertices
  let rest = body.shapeKeys.firstIndex { $0.name == "Rest" }!
  let blink = body.shapeKeys.firstIndex { $0.name == "Blink" }!
  precondition(vs.count == 69 * 8)
  let side: Double = o.name.hasPrefix("Right") ? -1 : 1
  for (i, v) in vs.enumerated() {
    let u = Double(i / 8)
    let h = Double(i % 8) * Double.pi / 4
    let fold = bell((u - 58.7) / 4.3) + 0.31 * bell((u - 63) / 2.2)
    let fade = smooth(48, 53, u) * smooth(67, 63, u)
    let lift = 0.61 * fold * fade
    let offset = V(side * 0.09 * lift, lift * (0.97 + 0.83 * cos(h)), lift * (0.62 + 0.26 * sin(h)))
    guard lift > 0.0001 else { continue }
    body.shapeKeys[rest].vertexDeltas[v.id, default: .zero] += offset * 0.001
    body.shapeKeys[blink].vertexDeltas[v.id, default: .zero] -= offset * 0.00091
  }
  o.kind = .mesh(body)
  scene.objects[id] = o
}
for (id, var m) in before.materials {
  switch m.name {
  case "Iris":
    let tex = m.baseColorTexture!.imageID
    scene.images[tex] = try map(tex, "Mira • blue hazel stroma", pigment)
    m.baseColorFactor = .one
    m.roughnessFactor = 0.79
    m.ior = 1.05
  case "Pupil":
    m.ior = 1.02
    m.baseColorFactor = [0.0005, 0.0002, 0.0002, 1]
  case "Cornea":
    m.roughnessFactor = 0.111
  case "Sclera":
    let tex = m.baseColorTexture!.imageID
    scene.images[tex] = try map(tex, "Mira • scleral transition", white)
    m.baseColorFactor = .one
    m.roughnessFactor = 0.345
    m.ior = 1.34
  case "Tear line":
    m.baseColorFactor = [0.424, 0.147, 0.125, 1]
    m.roughnessFactor = 0.163
  default: continue
  }
  scene.materials[id] = m
}
for id in scene.objectOrder where scene.objects[id]!.name.hasSuffix(" pupil") {
  scene.objects[id]?.transform.scale = [1.037, 1.037, 1]
}
_ = try PackageWriter().write(snapshot: scene, to: dest)
let back = try PackageReader().read(at: dest)
precondition(
  !back.requiresRepair && !back.snapshot.isReadOnly
    && back.snapshot.semanticHash() == scene.semanticHash())
precondition(scene.grooms == before.grooms && scene.renderSettings == before.renderSettings)
print(scene.semanticHash())
