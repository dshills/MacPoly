// Sculpt the fitted Daylight portraits in millimetres. The two additive shape
// keys retain the calibrated topology required by Studio's cranial and eye tools.
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

typealias V = SIMD3<Double>
let origin = V(0, 1.4792, 0)
let contourNames = ["Nasal contour", "Cheek contour"]
let polish = CommandLine.arguments.dropFirst().first == "--polish"
let names = polish ? ["Nostril roll", "Upper cheek blend"] : contourNames
func fail(_ s: String) -> PolyCoreError { .invalidOperation(s) }
func bell(_ x: Double) -> Double { exp(-x * x) }
func ease(_ a: Double, _ b: Double, _ x: Double) -> Double {
  let t = min(1, max(0, (x - a) / (b - a)))
  return t * t * (3 - 2 * t)
}
// Relax the two tangent directions separately on the fitted skin. Quad rows
// are irregularly spaced near the nostrils. A uniform blur here shifts the
// bridge and pulls the lower eyelid down. Use opposite edges in the quad fan
// and chord lengths to put the poles on a fairer curve.
func polishSkin(
  _ fitted: [V], _ basis: [V], edges: [Int: Set<Int>], pinned: Set<Int>,
  adjacent: [Int: [Int: Set<Int>]]
) -> [Int: V] {
  var pairs = [Int: [(Int, Int)]]()
  var envelope = [Int: Double]()
  for (i, ring) in edges where ring.count == 4 && !pinned.contains(i) {
    let p = basis[i]
    let x = abs(p.x)
    let y = p.y
    let upper = ease(112, 99, y)
    let lower = ease(69.7, 76, y)
    let wing = bell((x - 14.9) / 6.8) * bell((y - 82.4) / 10.3)
    let root = bell((x - 12) / 7) * bell((y - 96) / 10)
    let roll = bell((x - 3) / 5.6) * bell((y - 76) / 4.6)
    let cheek = bell((x - 32) / 18.5) * bell((y - 92 - (x - 29) * 0.25) / 17)
    let amount = min(1, wing * 1.24 + 0.52 * root + 0.77 * roll + 0.82 * cheek)
    let mask = amount * upper * lower * ease(59, 45, x) * ease(53, 81, p.z)
    guard mask > 0.004 else { continue }
    var axes = [(Int, Int)]()
    for a in ring.sorted() {
      guard let links = adjacent[i]?[a], links.count == 2,
        let b = ring.first(where: { $0 != a && !links.contains($0) }),
        b > a
      else { continue }
      axes.append((a, b))
    }
    guard axes.count == 2 else { continue }
    pairs[i] = axes
    envelope[i] = mask
  }
  var current = fitted
  for _ in 0..<6 {
    var next = current
    for (i, axes) in pairs {
      let p = current[i]
      var shift = V.zero
      for (a, b) in axes {
        let u = current[a] - p
        let v = current[b] - p
        let l = simd_length(u)
        let r = simd_length(v)
        guard l > 0.0001, r > 0.0001 else { continue }
        let chord = (r * u + l * v) / (l + r)
        let tangent = (u + v) * 0.5 - chord
        let lateral = abs(current[a].x - current[b].x) / (l + r)
        let gain = 0.21 + 0.24 * lateral
        shift += (chord + tangent * 0.32) * gain
      }
      next[i] += shift * envelope[i]!
    }
    current = next
  }
  var result = [Int: V]()
  for (i, mask) in envelope {
    let p = basis[i]
    let x = abs(p.x)
    let y = p.y
    var move = current[i] - fitted[i]
    // Keep a supported rim above the nostril and the cheek's forward
    // volume. The columella turns under rather than ending at a point.
    let pad = bell((x - 28) / 16) * bell((y - 94) / 13)
    let rim = bell((x - 10) / 4.7) * bell((y - 80.8) / 5.8)
    let arch = bell((x - 4.6) / 3.7) * bell((y - 76.2) / 3.0)
    let base = bell(x / 3.7) * bell((y - 74.0) / 3.0)
    move.z += mask * (1.15 * pad + 0.96 * rim + 1.65 * arch - 0.52 * base)
    move.y += mask * (0.83 * base - 0.72 * arch)
    // Relax the outer flank more than the inner rim. Otherwise the
    // unequal spans across the nostril can close up into a narrow slit.
    let aperture = bell((x - 8.1) / 5.8) * bell((y - 77.9) / 5.1)
    let support = bell((x - 11.5) / 3.8) * bell((y - 81.5) / 4.6)
    let ala = bell((x - 14.6) / 4.2) * bell((y - 81.3) / 6.5)
    move *= 1 - 0.82 * aperture - 0.46 * base
    move.z += mask * (0.79 * support - 0.34 * ala)
    move.y -= 0.32 * mask * ala
    let length = simd_length(move)
    if length > 2.2 { move *= 2.2 / length }
    result[i] = move
  }
  return result
}

// Coordinates refer to Iona's calibrated rest cage, measured from the chin.
// These are scene shape keys, with no modifications to a Studio recipe.
func sculpt(_ scene: inout DocumentSnapshot) throws {
  guard var actor = scene.objects.values.first(where: { $0.name == "Iona" }),
    var data = actor.kind.meshData,
    let mesh = scene.meshes[data.meshID], [39170, 59808].contains(mesh.vertexCount),
    let nasal = data.shapeKeys.first(where: { $0.name == "Nose projection" }),
    data.shapeKeys.allSatisfy({
      !names.contains($0.name) && $0.basis == nil && $0.area == nil && !$0.isSolo && !$0.isMuted
    }),
    let slot = data.materialSlots[0], let map = scene.materials[slot]?.normalTexture?.imageID,
    scene.images[map]?.name.hasPrefix("Daylight") == true
  else { throw fail("Expected a Daylight portrait with its original shape stack.") }
  if polish {
    let start = data.shapeKeys.suffix(2)
    guard start.map(\.name) == contourNames, start.allSatisfy({ $0.weight == 1 }) else {
      throw fail("Polish requires both contour keys at full weight.")
    }
  }
  let vertices = mesh.vertices
  let corners = mesh.corners
  let index = Dictionary(uniqueKeysWithValues: vertices.indices.map { (vertices[$0].id, $0) })
  let rest = vertices.map { (V(pgVec3d: $0.position) - origin) * 1000 }
  let basis = vertices.indices.map {
    rest[$0] + (nasal.vertexDeltas[vertices[$0].id] ?? .zero) * 1000
  }
  var fitted = rest
  for key in data.shapeKeys where key.weight != 0 {
    for (id, delta) in key.vertexDeltas {
      if let i = index[id] { fitted[i] += delta * (key.weight * 1000) }
    }
  }
  var edges = [Int: Set<Int>]()
  var diagonal = [Int: Set<Int>]()
  var adjacent = [Int: [Int: Set<Int>]]()
  var pinned = Set<Int>()
  for face in mesh.faces {
    let n = Int(face.cornerCount)
    let start = Int(face.cornerStart)
    for j in 0..<n {
      let i = index[corners[start + j].vertexID]!
      let p = basis[i]
      if abs(p.x) > 66 || p.y < 56 || p.y > 131 || p.z < 40 { continue }
      guard face.materialSlot == 0, n == 4 else {
        pinned.insert(i)
        continue
      }
      for a in [1, 3] {
        edges[i, default: []].insert(index[corners[start + (j + a) % 4].vertexID]!)
      }
      if polish {
        let a = index[corners[start + (j + 1) % 4].vertexID]!
        let b = index[corners[start + (j + 3) % 4].vertexID]!
        adjacent[i, default: [:]][a, default: []].insert(b)
        adjacent[i, default: [:]][b, default: []].insert(a)
      }
      diagonal[i, default: []].insert(index[corners[start + (j + 2) % 4].vertexID]!)
    }
  }
  var nose = [UInt64: V]()
  var cheeks = [UInt64: V]()
  func store(_ i: Int, _ delta: V) {
    let x = abs(basis[i].x)
    let split = ease(11, 23, x)
    let id = vertices[i].id
    if simd_length(delta) * (1 - split) > 0.001 { nose[id] = delta * ((1 - split) * 0.001) }
    if simd_length(delta) * split > 0.001 { cheeks[id] = delta * (split * 0.001) }
  }
  if polish {
    let field = polishSkin(fitted, basis, edges: edges, pinned: pinned, adjacent: adjacent)
    for (i, delta) in field { store(i, delta) }
  } else {
    // Build a reference from the actual fitted face, but use neutral topology
    // coordinates for the masks so a taller bridge or wider nose stays aligned.
    let ids = edges.keys.sorted().filter { !pinned.contains($0) }
    var smooth = fitted
    for _ in 0..<3 {
      var next = smooth
      for i in ids {
        let ring = edges[i]!.sorted()
        let cross = diagonal[i]!.sorted()
        let e = ring.reduce(V.zero) { $0 + smooth[$1] } / Double(ring.count)
        let d = cross.reduce(V.zero) { $0 + smooth[$1] } / Double(cross.count)
        next[i] = (smooth[i] * 16 + e * 16 + d) / 33
      }
      smooth = next
    }
    for i in ids {
      let p = basis[i]
      let x = abs(p.x)
      let y = p.y
      let outer = ease(63, 44, x) * ease(50, 78, p.z)
      let upper = ease(112, 100, y) + (1 - ease(112, 100, y)) * ease(17, 8, x) * ease(123, 108, y)
      let lower = ease(68, 82, y) + (1 - ease(68, 82, y)) * ease(8, 22, x) * ease(58, 78, y)
      let mask = upper * lower * outer
      if mask < 0.0001 { continue }
      let wing = bell((x - 14.8) / 4.8) * bell((y - 82) / 6.8)
      let flank = bell((x - 11) / 6.4) * bell((y - 97) / 14)
      let pad = bell((x - 27) / 16) * bell((y - 89 - (x - 26) * 0.23) / 14)
      let arch = bell((x - 42) / 14) * bell((y - 95) / 12)
      let hollow = bell((x - 18) / 7.8) * bell((y - 83) / 13)
      let tip = bell(x / 4.6) * bell((y - 84) / 7)
      let shoulder = bell((x - 5.4) / 3.6) * bell((y - 85) / 6)
      let midline = ease(0, 7, x)
      let blend = min(1, 0.20 + 0.35 * midline + 0.53 * wing + 0.16 * flank)
      let diff = smooth[i] - fitted[i]
      var delta = V(diff.x * 0.46, diff.y * 0.46, diff.z) * blend
      delta.z +=
        2.65 * pad + 1.28 * arch + 1.75 * hollow + 1.38 * flank + 1.3 * shoulder + 0.54 * tip
      delta.x += (p.x < 0 ? -1.0 : 1.0) * (0.46 * arch + 0.35 * pad) * midline
      delta.y += 0.48 * pad
      delta *= mask
      // Roll the lower tip over the columella instead of carrying the
      // summit down to a point. Leave the attachment above the lip fixed.
      let base = bell(x / 3.2) * bell((y - 74.2) / 2.9) * ease(71.7, 73.6, y)
      let rail = bell((x - 3.4) / 2.4) * bell((y - 77.7) / 3.6) * ease(73, 76, y)
      delta += V(0, 1.16, -1.52) * base + V(0, -0.25, 1.06) * rail
      // Compensate for the straight under-eye ledge and ease the bridge
      // into the malar surface without moving the lid boundary.
      delta.z += mask * (0.78 * bell((x - 23) / 11) * bell((y - 101) / 8) + 0.46 * flank)
      let length = simd_length(delta)
      if length > 3.7 { delta *= 3.7 / length }
      store(i, delta)
    }
  }
  for (j, changes) in [nose, cheeks].enumerated() {
    guard !changes.isEmpty else { throw fail("Empty correction") }
    data.shapeKeys.append(ShapeKey(name: names[j], weight: 1, vertexDeltas: changes))
    print(names[j], changes.count, changes.values.map { simd_length($0) }.max()! * 1000)
  }
  actor.kind = .mesh(data)
  scene.objects[actor.id] = actor
}

// Only local skin faces can change. Compare both triangulations of every
// affected quad before skinning, including the two independent slider extremes.
func check(_ s: DocumentSnapshot, _ original: DocumentSnapshot) throws {
  guard let actor = s.objects.values.first(where: { $0.name == "Iona" }),
    let data = actor.kind.meshData,
    let old = original.objects[actor.id]?.kind.meshData,
    let mesh = s.meshes[data.meshID], data.shapeKeys.count == old.shapeKeys.count + 2,
    s.clips == original.clips, s.grooms == original.grooms, s.skeletons == original.skeletons,
    s.materials == original.materials, s.renderSettings == original.renderSettings,
    StudioCranialDepth(in: s, person: actor.id) != nil
  else { throw fail("Portrait controls or scene changed") }
  let keys = Array(data.shapeKeys.suffix(2))
  var reset = data
  reset.shapeKeys.removeLast(2)
  guard reset == old, keys.map(\.name) == names, keys.allSatisfy({ $0.weight == 1 }) else {
    throw fail("Unexpected rig edit")
  }
  let moved = Set(keys.flatMap { $0.vertexDeltas.keys })
  let corners = mesh.corners
  var tris = [[UInt64]]()
  var active = Set<UInt64>()
  for face in mesh.faces {
    let start = Int(face.cornerStart)
    let ids = (start..<start + Int(face.cornerCount)).map { corners[$0].vertexID }
    if !ids.contains(where: { moved.contains($0) }) { continue }
    guard face.materialSlot == 0, ids.count == 4 else { throw fail("Protected surface changed") }
    active.formUnion(ids)
    for j in 0..<4 { tris.append([ids[j], ids[(j + 1) % 4], ids[(j + 2) % 4]]) }
  }
  let vs = mesh.vertices
  let local = vs.filter { active.contains($0.id) }
  let base = Dictionary(
    uniqueKeysWithValues: local.map { ($0.id, (V(pgVec3d: $0.position) - origin) * 1000) })
  let weights = AnimationEvaluator()
  var worst = 1.0
  var area = 1.0
  var peak = 0.0
  guard let clip = s.renderSettings.activeClipID else { throw fail("Missing active light take") }
  for f in [0] + Array(24...68) {
    let pose = weights.evaluate(snapshot: s, clipID: clip, frame: f)
    var before = base
    for k in old.shapeKeys {
      let w = pose.shapeKeyWeights[k.id] ?? k.weight
      if w == 0 { continue }
      for i in active { if let step = k.vertexDeltas[i] { before[i]! += step * (1000 * w) } }
    }
    for variant in [1, 2, 3] {
      var after = before
      for i in keys.indices where (variant & (1 << i)) != 0 {
        for (id, d) in keys[i].vertexDeltas { after[id]! += d * 1000 }
      }
      for i in active { peak = max(peak, simd_length(after[i]! - before[i]!)) }
      for t in tris {
        func normal(_ p: [UInt64: V]) -> V { simd_cross(p[t[1]]! - p[t[0]]!, p[t[2]]! - p[t[0]]!) }
        let a = normal(before)
        let b = normal(after)
        let q = simd_dot(simd_normalize(a), simd_normalize(b))
        let r = simd_length(b) / simd_length(a)
        guard q.isFinite && q > 0 && r > 0.1 else {
          throw fail("Invalid corner at frame \(f) \(t) \(q) \(r)")
        }
        worst = min(worst, q)
        area = min(area, r)
      }
    }
  }
  print(
    "PASS", moved.count, "vertices", tris.count / 4, "skin quads, max shift mm", peak,
    "min normal cosine",
    worst, "min area ratio", area)
}

func run() throws {
  let args = CommandLine.arguments.dropFirst(polish ? 2 : 1)
  guard args.count == 2 else {
    throw fail("Use contourpass [--polish] input.macpoly fresh-output.macpoly")
  }
  let url = URL(fileURLWithPath: args.first!)
  let dest = URL(fileURLWithPath: args.last!)
  guard !FileManager.default.fileExists(atPath: dest.path) else {
    throw fail("Choose a fresh destination.")
  }
  let source = try PackageReader().read(at: url).snapshot
  guard !source.isReadOnly, let id = source.renderSettings.activeClipID,
    source.clips[id]?.name == "Light • Studio"
  else {
    throw fail("Expected an editable Daylight project with its studio take.")
  }
  var target = source
  try sculpt(&target)
  try check(target, source)
  try FileManager.default.createDirectory(
    at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
  _ = try PackageWriter().write(snapshot: target, to: dest)
  let saved = try PackageReader().read(at: dest).snapshot
  guard !saved.isReadOnly, saved.semanticHash() == target.semanticHash() else {
    throw fail("Reopen mismatch")
  }
  try check(saved, source)
  print("PASS", url.lastPathComponent, saved.semanticHash())
}
do { try run() } catch {
  print("FAIL", error)
  exit(1)
}
