import Foundation
import PolyCore
import PolyStorage
import simd

func require(_ condition: Bool, _ message: String) throws {
  guard condition else { throw PolyCoreError.invalidOperation(message) }
}

func silver(_ s: DocumentSnapshot, directory: URL) throws -> [DocumentCommand] {
  let hosts = s.objectOrder.filter { s.grooms[$0] != nil }
  let tags = ["shadow", "body", "glints", "silver"]
  try require(hosts.count == 4, "Expected the four original groom layers.")
  let config = try String(
    contentsOf: directory.appendingPathComponent("recipe.txt"), encoding: .utf8
  )
  .split(whereSeparator: { $0.isWhitespace }).compactMap { Double($0) }
  try require(
    config.count == 28 && config.allSatisfy(\.isFinite),
    "Expected four groom settings and colors for each layer.")
  var commands = [DocumentCommand]()
  for (i, id) in hosts.enumerated() {
    let g = s.grooms[id]!
    let data = s.objects[id]!.kind.meshData!
    let emitter = s.meshes[data.meshID]!
    var m = s.materials[data.materialSlots[Int(g.materialSlot)]!]!
    try require(
      m.name == "Hair • " + tags[i] && g.guides.count == [3181, 1981, 834, 169][i],
      "Unexpected groom.")
    let bytes = try Data(contentsOf: directory.appendingPathComponent("cut-\(i).bin"))
    try require(bytes.count == g.guides.count * 13 * 24, "Unexpected strand layout.")
    let points = bytes.withUnsafeBytes { buf -> [SIMD3<Double>] in
      let v = buf.bindMemory(to: Double.self)
      return stride(from: 0, to: v.count, by: 3).map { SIMD3(v[$0], v[$0 + 1], v[$0 + 2]) }
    }
    let a = Array(config[7 * i..<7 * i + 7])
    var shape = g.shape
    shape.frizz = Float(a[2])
    let next = try g.applyingSolvedGuides(points, on: emitter).configured(
      children: Int(a[0]), clump: Float(a[1]), materialSlot: g.materialSlot, shape: shape)
    try require(
      next.guides.map(\.root) == g.guides.map(\.root)
        && next.guides.map(\.id) == g.guides.map(\.id), "Groom anchors changed.")
    let actual = try next.deformed(on: emitter, includeChildren: false).flatMap(\.points)
    let drift = zip(actual, points).map { simd_distance($0, $1) }.max()!
    try require(drift < 1e-6, "Guide drift.")
    print(m.name, next.segmentCount, drift)
    m.baseColorFactor = SIMD4(a[4], a[5], a[6], 1)
    m.hairRoughness = a[3]
    commands.append(.setGroom(objectID: id, groom: next))
    commands.append(.updateMaterial(material: m))
  }
  return commands
}
