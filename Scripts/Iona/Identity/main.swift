import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
import simd

typealias V = SIMD3<Double>
let origin = V(0, 1.4792, 0)
func clip(_ a: Double, _ b: Double, _ t: Double) -> Double { min(b, max(a, t)) }
func limit(_ d: Double, _ scale: Double) -> Double { clip(-scale, scale, d) }
func step(_ a: Double, _ b: Double, _ t: Double) -> Double {
  let q = clip(0, 1, (t - a) / (b - a))
  return q * q * (3 - 2 * q)
}
func bell(_ x: Double) -> Double { exp(-x * x) }
func require(_ value: Bool, _ message: String) throws {
  guard value else { throw PolyCoreError.invalidOperation(message) }
}
struct Measure: Decodable {
  let occluded: Bool
  let src, ref: [String: Double]
  let photo, render: [Double]
  func error(_ k: String) -> Double { ref[k]! - src[k]! }
  func correction(_ k: String, _ gain: Double, _ bound: Double) -> Double {
    limit(gain * error(k), bound)
  }
  func fraction(_ k: String, _ gain: Double, _ bound: Double) -> Double {
    correction(k, gain / src[k]!, bound)
  }
}

// All four displacements are corrections to the registered portrait, measured in mm.
// Shared anchor space keeps adjacent skin, tear strips and brow fibres together.
struct Field {
  var m: Measure
  let spacing, opening, tilt, width, brow, slope, orbital: Double
  let wing, tip, nasal, relief, bridge: Double
  let lift, breadth, volume, muzzle, jaw, cheek, angle, chin, height, depth: Double
  init(_ a: Measure) {
    m = a
    let c = a.correction
    spacing = c("eye", 0.43, 2.2)
    width = a.fraction("ew", 0.87, 0.105)
    opening = c("eh", 0.74, 1.1)
    tilt = c("tilt", 0.66, 1.6)
    brow = c("brow", 0.80, 3.6)
    slope = limit(0.77 * (a.error("outer") - a.error("inner")), 3.2)
    // Cancel the common profile offset. Perspective changes the projected
    // location of the eye relative to *all* features on the midline.
    let common = (a.error("bridge") + a.error("ridge")) * 0.5
    orbital = limit(-0.15 * common, 1.35)
    wing = a.fraction("nose", 0.90, 0.14)
    tip = c("tip", -0.81, 5.6)
    nasal = c("base", -0.78, 5.0)
    relief = limit(0.65 * (a.error("tipZ") - common) + 0.09 * common, 3.8)
    bridge = limit(0.49 * (a.error("bridge") - common), 1.6)
    lift = c("lip", -0.66, 2.4)
    breadth = a.fraction("lw", 0.8, 0.13)
    volume = a.fraction("lh", 0.75, 0.22)
    muzzle = limit(0.51 * (a.error("lipZ") - common), 2.15)
    jaw = c("jaw", 0.4, 4.1)
    cheek = c("cheek", 0.38, 3.8)
    angle = c("angle", 0.38, 4.5)
    chin = c("chin", 0.38, 4.0)
    height = c("height", 0.75, 5.8)
    depth = limit(0.72 * (a.error("chinZ") - common), 5)
  }
  func movement(_ p: V) -> [V] {
    let x = abs(p.x)
    let y = p.y
    let z = p.z
    let s = p.x < 0 ? -1.0 : 1.0
    let front = step(25, 65, z)
    let orbit =
      step(2, 15, x) * step(71, 48, x) * step(88, 113, y) * step(165, 140, y) * step(42, 62, z)
    let t = clip(-0.65, 0.65, (x - 32) / 30)
    let lid = step(109, 117, y) * step(134, 126, y)
    let eyeY = tilt * t * lid + (brow + t * slope) * step(125, 135, y)
    let eye = V(s * (spacing + limit((x - 32) * width, 2)), eyeY, orbital) * orbit
    let noseZone = step(32, 13, x) * step(58, 70, y) * step(125, 95, y) * step(67, 87, z)
    let ny = nasal + (tip - nasal) * step(70, 83, y)
    let nz = bridge + (relief - bridge) * step(114, 85, y) * step(21, 6, x)
    let nose = V(p.x * wing * step(104, 78, y), ny, nz) * noseZone
    let mouthZone = step(47, 25, x) * step(28, 42, y) * step(73, 59, y) * step(50, 78, z)
    let lip =
      V(p.x * breadth, lift + limit(y - 52, 10) * volume * step(25, 15, x), muzzle) * mouthZone
    let low = step(-19, 8, y) * step(114, 85, y) * step(-13, 38, z)
    let band =
      chin + (angle - chin) * step(12, 30, y) + (jaw - angle) * step(30, 51, y) + (cheek - jaw)
      * step(51, 86, y)
    let side = step(11, 39, x) * step(78, 65, x)
    var outline = V(
      s * band * low * side, -height * step(50, 12, y) * low,
      depth * step(51, 26, y) * step(51, 27, x) * front * low)
    // The ear lobe previously ended at the height of the pupil. Anchor
    // its top near the brow and use the measured nasal base for length.
    let ear = step(65, 77, x) * step(31, 11, abs(z)) * step(166, 146, y) * step(74, 106, y)
    let bottom = clip(11, 18, (m.ref["base"]! - 15) * 0.49)
    outline.y -= ear * (9 + bottom * step(150, 107, y))
    // Keep the helix in proportion as the pinna lengthens. Tilt its top
    // back and shape the antihelix inside the existing rim.
    outline.z += ear * (0.46 * z + 0.15 * (127 - y))
    let fold = bell((z + 2.2 - 0.02 * (y - 130)) / 2.5) * bell((y - 131) / 9)
    let bowl = bell((z - 3.4) / 2.5) * bell((y - 126) / 5)
    outline.x += s * ear * (2.1 * fold - 1.25 * bowl - 0.9)
    if !m.occluded {
      // On a clear side view the mandibular angle and lower
      // face give us constraints for the jaw-to-neck transition.
      let breadth = step(85, 112, m.ref["angle"]!)
      let posterior = step(70, 20, z) * step(-65, -10, z)
      let throat = step(-38, -2, y) * step(64, 14, y) * step(82, 61, x)
      outline.x -= s * (3.0 + 5.5 * breadth) * throat * posterior * step(8, 48, x)
      outline.z -= 5.5 * throat * step(0, 33, z) * step(71, 43, z)
      let plane = bell((x - 51) / 19) * bell((y - 63) / 23) * step(10, 49, z)
      outline.z -= (1.9 + 2.4 * breadth) * plane
      outline.x -= s * plane * (1.5 + 1.4 * breadth)
      outline.y -= 2.8 * breadth * step(30, 8, y) * step(-10, 8, y) * step(47, 73, z)
      // Turn the ear opening toward the viewer around its attachment.
      // Roll the lobe in, leave a notch at the tragus and separate
      // the Y-shaped inner fold from the shadow of the outer rim.
      let lobe = step(122, 109, y)
      let signX = x - 78
      let pinna = step(69, 77, x) * step(23, 11, abs(z)) * step(157, 145, y) * step(89, 107, y)
      let rim = bell((y - 134) / 11)
      let curl = bell((z - 4) / 3) * bell((y - 128) / 4)
      let bowl = bell((y - 127) / 5.7) * bell((z - 2.1) / 4.1)
      let ridge = bell((z + 2.6) / 1.8) * bell((y - 130) / 8)
      let fork = bell((z - 0.40 * (y - 133) + 2) / 1.7) * bell((y - 136) / 5)
      let notch = bell((y - 120) / 2.7) * bell((z - 6.5) / 2.9)
      outline.x +=
        s * pinna
        * (-0.57 * z - 0.25 * signX - 1.8 * lobe - 1.1 * notch - 2.6 * bowl + 1.4 * fork + 0.9
          * ridge + 1.9 * curl)
      outline.z += pinna * (0.54 * signX - 0.21 * z - 1.6 * notch + 0.7 * rim)
      outline.y += pinna * (1.8 * lobe - 1.9 * rim)
    }
    return [eye, nose, lip, outline].map { $0 / 1000 }
  }
}

func apply(_ f: Field, _ scene: inout DocumentSnapshot, _ id: ObjectID) throws {
  var body = scene.objects[id]!.kind.meshData!
  let mesh = scene.meshes[body.meshID]!
  let vs = mesh.vertices
  let corners = mesh.corners
  try require(
    vs.count == 59808 && body.materialSlots.count == 21 && mesh.faceCount == 75892,
    "Use a registered foundation portrait.")
  let rest = Dictionary(
    uniqueKeysWithValues: vs.map { ($0.id, (V(pgVec3d: $0.position) - origin) * 1000) })
  var groups = [UInt32: Set<UInt64>]()
  var triangles = [[UInt64]]()
  for face in mesh.faces {
    let ids = (0..<Int(face.cornerCount)).map { corners[Int(face.cornerStart) + $0].vertexID }
    groups[face.materialSlot, default: []].formUnion(ids)
    let p = rest[ids[0]]!
    if face.materialSlot == 0 && abs(p.x) < 65 && p.y > 91 && p.y < 149 && p.z > 44 {
      for j in 2..<ids.count { triangles.append([ids[0], ids[j - 1], ids[j]]) }
    }
  }
  let keyIDs = StudioPhotoFit.ids(id)
  var keys = [ShapeKey]()
  for (i, n) in StudioPhotoFit.names.enumerated() {
    let k =
      body.shapeKeys.first { $0.name == n }
      ?? ShapeKey(id: keyIDs[i], name: n, weight: 1, vertexDeltas: [:])
    try require(
      k.id == keyIDs[i] && k.weight == 1 && !k.isMuted && !k.isSolo, "Incompatible photo channel.")
    keys.append(k)
  }
  let skin = groups[0]!
  let lashes = groups[13]!
  var offsets = Array(repeating: [UInt64: V](), count: 4)
  let jaw = body.shapeKeys.first { $0.name == "jawOpen" }!
  let lids = skin.union(groups[20]!)
  for vertex in vs where !lashes.contains(vertex.id) {
    let v = vertex.id
    let p = rest[v]!
    if p.y < (f.m.occluded ? -20 : -40) || p.y > 170 { continue }
    var delta = f.movement(p)
    if !f.m.occluded && p.z > 58 && p.y > 30 && p.y < 76 {
      // Seal the small resting gap more on shallow vermilions.
      // Use jaw weights to distinguish the two sides of the seam.
      let lower = step(0, 0.014, -(jaw.vertexDeltas[v]?.y ?? 0))
      let bow = bell((p.y - 52) / 8) * step(26, 9, abs(p.x)) * step(65, 85, p.z)
      let relief = step(20, 12, f.m.ref["lh"]!)
      delta[2].y += (lower - 0.5) * bow * (1.3 + relief * 0.9) / 1000
      delta[2].z -= relief * bow * 0.001
    }
    // Preserve spherical iris and corneal proportions. Adjust the soft
    // tissue only. A smooth vertical field keeps both corners joined.
    if lids.contains(v) {
      let x = abs(p.x)
      let aperture =
        step(15, 28, x) * step(49, 37, x) * step(64, 81, p.z) * step(105, 114, p.y)
        * step(136, 126, p.y)
      delta[0].y += f.opening * aperture * clip(-0.40, 0.60, (p.y - 120) / 10) / 1000
    }
    for j in 0..<4 where simd_length(delta[j]) > 1e-9 { offsets[j][v] = delta[j] }
  }
  let fans = vs.map(\.id).filter { lashes.contains($0) }
  try require(fans.count == 2016, "Unrecognized lash geometry.")
  for first in stride(from: 0, to: fans.count, by: 18) {
    let root = fans[first..<first + 3].map { rest[$0]! }.reduce(.zero, +) / 3
    var z = -Double.infinity
    var support = [UInt64]()
    var weights = V.zero
    for t in triangles {
      let a = rest[t[0]]!
      let u = rest[t[1]]! - a
      let v = rest[t[2]]! - a
      let b = root - a
      let det = u.x * v.y - u.y * v.x
      if abs(det) < 1e-10 { continue }
      let r = (b.x * v.y - b.y * v.x) / det
      let s = (b.y * u.x - b.x * u.y) / det
      if r < 0 || s < 0 || r + s > 1 { continue }
      let zz = a.z + r * u.z + s * v.z
      if zz > z {
        z = zz
        support = t
        weights = V(1 - r - s, r, s)
      }
    }
    try require(abs(z - root.z) < 0.3, "Unregistered lash anchor.")
    for j in 0..<4 {
      var d = V.zero
      for k in 0..<3 { d += (offsets[j][support[k]] ?? .zero) * weights[k] }
      if d != .zero { for v in fans[first..<first + 18] { offsets[j][v] = d } }
    }
  }
  for j in 0..<4 {
    for (v, d) in offsets[j] { keys[j].vertexDeltas[v, default: .zero] += d }
    if let i = body.shapeKeys.firstIndex(where: { $0.id == keys[j].id }) {
      body.shapeKeys[i] = keys[j]
    } else {
      body.shapeKeys.append(keys[j])
    }
  }
  scene.objects[id]!.kind = .mesh(body)
  print(
    "Photo deltas", offsets.map { $0.count }, "lip, nose, chin, lids", f.lift, f.tip, f.depth,
    f.opening)
}

// Compare robust samples under the fixed portrait lights. Extract small-
// scale variation from bare skin only, leaving lighting to the renderer.
struct Samples {
  var p: [Double]
  let w, h: Int
  let bytes: [UInt8]
  init(_ file: URL, _ anchor: [Double]) throws {
    guard let map = ColorService.decodeRGBA8(data: try Data(contentsOf: file), isSRGB: true) else {
      throw PolyCoreError.invalidOperation("Need an upright sRGB PNG.")
    }
    w = map.width
    h = map.height
    bytes = map.bytes
    p = anchor
  }
  var span: Double { p[3] - p[2] }
  func at(_ u: Double, _ v: Double) -> V {
    let i = Int(clip(0, Double(w - 2), u))
    let j = Int(clip(0, Double(h - 2), v))
    func sample(_ k: Int) -> V { V(Double(bytes[k]), Double(bytes[k + 1]), Double(bytes[k + 2])) }
    let k = 4 * (w * j + i)
    let l = k + 4 * w
    let a = sample(k) + (sample(k + 4) - sample(k)) * (u - Double(i))
    let b = sample(l) + (sample(l + 4) - sample(l)) * (u - Double(i))
    return a + (b - a) * (v - Double(j))
  }
  func patch(_ u: Double, _ v: Double, _ r: Double) -> V {
    var samples = [V]()
    for i in -3...3 {
      for j in -3...3 where i * i + j * j <= 10 {
        samples.append(at(u + Double(i) * r / 3, v + Double(j) * r / 3))
      }
    }
    return samples.sorted { $0.y < $1.y }[samples.count / 2]
  }
  var cheek: V {
    var total = V.zero
    for side in [0, 1] {
      for t in [0.17, 0.23, 0.31] {
        total += patch(p[side] + (side == 0 ? -0.045 : 0.045) * span, p[2] + t * span, span * 0.033)
      }
    }
    return total / 6
  }
  var lips: V {
    var total = V.zero
    for dx in [-0.15, -0.05, 0.05, 0.15] {
      total += patch(p[11] + dx * p[8], 0.39 * p[4] + 0.61 * p[10], span * 0.011)
      total += patch(p[11] + dx * p[8], 0.38 * p[4] + 0.62 * p[9], span * 0.011)
    }
    return total / 8
  }
  var brow: Double {
    var score = 0.0
    for k in [0, 1] {
      var samples = [Double]()
      for i in -8...8 {
        for j in -10...10 {
          samples.append(at(p[k] + Double(i) * span * 0.013, p[6] + Double(j) * span * 0.006).y)
        }
      }
      samples.sort()
      score += samples[45] / max(1, samples[311])
    }
    return score / 2
  }
}
func pigment(
  _ scene: inout DocumentSnapshot, _ body: MeshObjectData, _ photo: Samples, _ old: Samples
) throws {
  let slots = body.materialSlots
  let a = photo.cheek
  let b = old.cheek
  let c = photo.lips
  let d = old.lips
  func factor(_ target: V, _ base: V) -> V {
    var result = V.zero
    let contrast = log(max(1, target.y) / max(1, base.y))
    for i in 0..<3 {
      let match = log(max(1, target[i]) / max(1, base[i]))
      result[i] = exp(clip(-1.06, 0.26, contrast * 1.92 + (match - contrast) * 1.04))
    }
    return result
  }
  let tone = factor(a, b)
  let lips = factor(c, d)
  let density = clip(0.0, 1.0, (old.brow - photo.brow) * 3.3)
  print("Skin", a, b, tone, "Lips", c, d, lips, "Brow", density)
  func change(_ slot: Int, _ gain: V) {
    let id = slots[slot]!
    var mat = scene.materials[id]!
    for i in 0..<3 { mat.baseColorFactor[i] = min(1, mat.baseColorFactor[i] * gain[i]) }
    scene.materials[id] = mat
  }
  change(0, tone)
  change(6, lips)
  for slot in 14...18 { change(slot, V(repeating: 1 - 0.55 * density)) }
  let lipID = slots[6]!
  scene.materials[lipID]!.roughnessFactor += min(0.16, max(0, (d.y - c.y) * 0.0023))
  let original = scene.materials[slots[0]!]!.baseColorTexture!.imageID
  let map = ColorService.decodeRGBA8(data: scene.images[original]!.encodedBytes, isSRGB: true)!
  let n = map.width
  try require(n == 2048 && n == map.height, "Different atlas layout.")
  var buf = map.bytes
  let p = photo.p
  let center = (p[1] + p[0]) * 0.5
  let scale = (p[1] - p[0]) / 63.4
  let row = [
    (12.0, p[3]), (52.0, p[4]), (72.0, p[5]), (121.0, p[2]), (138.0, p[6]),
    (190.0, p[6] - photo.span * 0.44),
  ]
  for j in 0..<n {
    let y = 192.64 * (1 - (Double(j) + 0.5) / Double(n))
    guard y > 17 && y < 180 else { continue }
    let edge = row.firstIndex { $0.0 > y }!
    let (lo, v0) = row[edge - 1]
    let (hi, v1) = row[edge]
    let v = v0 + (v1 - v0) * ((y - lo) / (hi - lo))
    for i in 0..<n {
      let x = 192.64 * ((Double(i) + 0.5) / Double(n) - 0.5)
      let w = abs(x)
      if w > 64 { continue }
      let eye = hypot((w - 32) / 17, (y - 121) / 7)
      let mouth = hypot(x / 26.5, (y - 52) / 12)
      let nostril = hypot(x / 17, (y - 74) / 9)
      var mask = step(64, 45, w) * step(17, 33, y) * step(180, 150, y)
      mask *= step(1.12, 1.69, eye) * step(1.02, 1.38, mouth) * step(1.01, 1.53, nostril)
      let brow = bell((y - 138) / 4.3) * step(10, 22, w) * step(57, 44, w)
      mask *= step(133, 128, y) + step(143, 148, y)
      let k = (j * n + i) * 4
      var delta = V(repeating: -58 * density * brow)
      if mask > 0.001 {
        let u = center + x * scale
        let raw = photo.at(u, v)
        let r = photo.span * 0.011
        let near =
          (photo.at(u - r, v) + photo.at(u + r, v) + photo.at(u, v + r) + photo.at(u, v - r)) * 0.25
        let r2 = r * 2.65
        let far =
          (photo.at(u - r2, v - r2) + photo.at(u + r2, v - r2) + photo.at(u - r2, v + r2)
            + photo.at(u + r2, v + r2)) * 0.25
        let detail = simd_dot(raw - (near * 0.55 + far * 0.45), V(0.26, 0.59, 0.15))
        let micro = clip(-55, 19, detail * 1.4)
        let trough = bell((y - 107) / 5.5) * bell((w - 35) / 14)
        let socket = bell((y - 129) / 7) * bell((w - 31) / 17)
        let shade = clip(-35, 0, (raw.y - a.y) * 0.38)
        delta += V(repeating: mask * (micro + shade * (trough + socket)))
      }
      for c in 0..<3 {
        buf[k + c] = UInt8(clamping: Int((Double(buf[k + c]) + delta[c]).rounded()))
      }
    }
  }
  let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(buf), width: n, height: n, isSRGB: true)
    .get()
  let im = ImageResource(
    name: "Identity • pigment", format: .png, width: n, height: n, encodedBytes: png)
  scene.images[im.id] = im
  for slot in [0, 6] where scene.materials[slots[slot]!]!.baseColorTexture?.imageID == original {
    scene.materials[slots[slot]!]!.baseColorTexture!.imageID = im.id
  }
}

let args = CommandLine.arguments
try require(args.count >= 6, "Use FOUNDATION WORK BEFORE OUTPUT NAME [NAME ...]")
for name in args.dropFirst(5) {
  try autoreleasepool {
    try require(
      !name.isEmpty && name == URL(fileURLWithPath: name).lastPathComponent, "Give a file name.")
    print("Start", name, Date())
    fflush(stdout)
    let work = URL(fileURLWithPath: args[2])
    let path = URL(fileURLWithPath: args[4] + "/" + name + ".macpoly")
    try require(
      !FileManager.default.fileExists(atPath: path.path), "Refusing to overwrite a project.")
    let fit = try JSONDecoder().decode(
      Measure.self, from: Data(contentsOf: work.appendingPathComponent("fit/" + name + ".json")))
    let source = try PackageReader().read(
      at: URL(fileURLWithPath: args[1] + "/" + name + ".macpoly")
    ).snapshot
    guard !source.isReadOnly,
      let id = source.objectOrder.first(where: {
        source.objects[$0]?.kind.meshData?.materialSlots.count == 21
      }),
      let body = source.objects[id]?.kind.meshData, !source.effectiveLocked(objectID: id),
      let mat = body.materialSlots[0], let tex = source.materials[mat]?.baseColorTexture,
      source.images[tex.imageID]?.name != "Identity • pigment",
      StudioPortraitFoundation.controls(in: body.shapeKeys).count == 26
    else {
      throw PolyCoreError.invalidOperation("Use the unmodified foundation project.")
    }
    var scene = source
    try apply(Field(fit), &scene, id)
    let front = try Samples(work.appendingPathComponent("refs/" + name + "-Front.png"), fit.photo)
    let rendered = try Samples(
      URL(fileURLWithPath: args[3] + "/" + name + "-Front.png"), fit.render)
    try pigment(&scene, body, front, rendered)
    let next = scene.objects[id]!.kind.meshData!
    try require(
      scene.grooms == source.grooms && scene.meshes == source.meshes
        && scene.skeletons == source.skeletons
        && scene.clips == source.clips && scene.propertyAnimation == source.propertyAnimation
        && next.skinBinding == body.skinBinding
        && next.faceControls == body.faceControls
        && StudioPortraitFoundation.controls(in: next.shapeKeys).count == 26,
      "Rig or sculpt changed.")
    try require(
      next.shapeKeys.filter { StudioPhotoFit.names.contains($0.name) }.count == 4,
      "Missing fit channel.")
    let digest = scene.semanticHash()
    _ = try PackageWriter().write(snapshot: scene, to: path, options: .init(isSaveCopy: true))
    let reopened = try PackageReader().read(at: path)
    let ready = reopened.snapshot
    try require(
      !ready.isReadOnly && !reopened.requiresRepair && ready.semanticHash() == digest
        && ready.documentID != source.documentID
        && StudioCranialDepth(in: ready, person: id) != nil, "Reopen failed.")
    let history = TransactionHistory(initialSnapshot: ready)
    let photo = next.shapeKeys.filter { StudioPhotoFit.names.contains($0.name) }
    for k in photo {
      let result = history.commit(
        command: .setShapeKeyWeight(objectID: id, shapeKeyID: k.id, weight: 0.5))
      func current() -> Double? {
        history.currentSnapshot.objects[id]?.kind.meshData?.shapeKeys.first { $0.id == k.id }?
          .weight
      }
      try require(result.isCommitted && current() == 0.5, "Uneditable photo fit.")
      _ = try history.undo().get()
      try require(current() == 1, "Cannot undo fit.")
      _ = try history.redo().get()
      try require(current() == 0.5, "Cannot redo fit.")
      _ = try history.undo().get()
    }
    try require(history.currentSnapshot.semanticHash() == digest, "Undo changed portrait.")
    print("PASS", name, digest, ready.documentID, Date())
    fflush(stdout)
  }
}
