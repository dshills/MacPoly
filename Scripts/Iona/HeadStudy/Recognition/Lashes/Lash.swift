import Foundation
import PolyCore
import simd

// Reproducible variates per follicle, independent of scene dictionary ordering.
func rnd(_ i: Int, _ k: Int) -> Double {
  let v = sin(Double(i * 113 + k * 3331) * 57.327) * 14321.811
  return (v - floor(v)) * 2 - 1
}
func lashes(_ scene: inout DocumentSnapshot) throws {
  for id in scene.objectOrder {
    guard var o = scene.objects[id], o.name.hasSuffix(" lashes"), var b = o.kind.meshData,
      let mesh = scene.meshes[b.meshID], let old = scene.grooms[id]
    else { continue }
    let upper = o.name.hasPrefix("Upper")
    let vs = mesh.vertices
    precondition(vs.count == 366)
    let pos = vs.map { V(pgVec3d: $0.position) }
    print(o.name, pos[0], pos[60], pos[61] - pos[0])
    let index = try mesh.makeSurfaceIndex().get()
    var hits = [SurfaceHit]()
    for eye in 0...1 {
      let s = eye == 0 ? -1.0 : 1.0
      var along = old.guides.map { $0.root.restPoint.x * s }.filter { $0 > 0 }.sorted()
      for j in 0..<(upper ? 43 : 14) {
        let widest = (1..<along.count).max {
          along[$0] - along[$0 - 1] < along[$1] - along[$1 - 1]
        }!
        let x =
          along[widest - 1] + (0.5 + 0.18 * rnd(j, eye + 54)) * (along[widest] - along[widest - 1])
        along.insert(x, at: widest)
        let start = 183 * eye
        let k = (start..<(start + 60)).first { pos[$0 + 1].x * s >= x } ?? start + 59
        let t = sat((x * s - pos[k].x) / (pos[k + 1].x - pos[k].x))
        let root =
          mix(pos[k], pos[k + 1], t) + (pos[k + 122] - pos[k]) * (0.57 + 0.38 * rnd(j, eye + 57))
        hits.append(index.nearest(to: root)!)
      }
    }
    var groom = try old.planting(
      on: mesh, hits: hits, length: 0.004, radius: upper ? 0.000055 : 0.000037, segments: 6)
    var thin = try GroomStroke(
      groom, brush: GroomBrush(kind: .radius, radius: 0.0000003, strength: 1, invert: true),
      on: mesh)
    var solved = [V]()
    for (i, g) in groom.guides.enumerated() {
      let p = g.root.restPoint
      let sign = p.x < 0 ? -1.0 : 1.0
      let x = abs(p.x) * 1000
      let u = (x - 31.45) / 13
      let q = i + (upper ? 0 : 700)
      let phase = x * 0.67 + 0.34 * sin(x * 0.77 + sign) + 0.18 * cos(1.35 * x + sign)
      let group = Int(phase.rounded())
      let lean = rnd(group, 33)
      let bunch = (Double(group) - phase)
      let mature = 0.5 + 0.5 * rnd(q, 0)
      let core = smooth(-1.02, -0.31, u) * (1 - 0.30 * u * u)
      let length =
        (upper ? 7.85 : 3.53) * (0.57 + 0.57 * mature + 0.155 * rnd(group, 31)) * core + 0.52
      let gain = (upper ? 0.80 : 0.63) + 0.24 * mature + 0.11 * rnd(q, 8) - 0.13 * (1 - core)
      try thin.add(SculptSample(position: p, normal: [0, 0, 1], pressure: sat((1 - gain) * 2)))
      let angle =
        (upper ? 0.23 : 0.09) + 0.45 * u + 0.16 * lean + (upper ? 0.125 : 0.19) * rnd(q, 1)
      let curl = 0.155 * rnd(q, 2) + 0.08 * rnd(group, 37)
      solved.append(p)
      for j in 1...g.points.count {
        let t = Double(j) / Double(g.points.count)
        let fan = angle * t + (upper ? 0.155 : 0.29) * rnd(q, 3) * t * t * t
        let dx = sign * (fan * length + bunch * 1.49 * t * t * (1.22 - 0.38 * t) * core)
        let dy =
          upper ? t * (-0.065 + 0.43 * t + 0.18 * t * t + curl * t) : t * (-0.38 - 0.45 * t + curl)
        let dz =
          upper
          ? t * (1.18 - 0.44 * t * t - 0.48 * curl * t) : t * (0.93 - 0.32 * t + 0.10 * rnd(q, 4))
        solved.append(p + V(dx, dy * length, dz * length) * 0.001)
      }
    }
    groom = try thin.result()
    scene.grooms[id] = try groom.applyingSolvedGuides(solved, on: mesh)
    print(old.guides.count, groom.guides.count)
    if upper {
      let key = b.shapeKeys.firstIndex { $0.name == "Blink" }!
      let theta = Double.pi * 54 / 180
      let turn = V(
        0, 0.32 * cos(theta) - 0.24 * sin(theta) - 0.32,
        0.32 * sin(theta) + 0.24 * cos(theta) - 0.24)
      for (i, v) in vs.enumerated() {
        let row = (i / 61) % 3
        let base = vs[i - 61 * row].id
        let d = b.shapeKeys[key].vertexDeltas[base] ?? .zero
        b.shapeKeys[key].vertexDeltas[v.id] = d + turn * (Double(row) * 0.0005)
      }
      o.kind = .mesh(b)
      scene.objects[id] = o
    }
  }
}
