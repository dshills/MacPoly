import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

func drape(_ s: DocumentSnapshot, _ folder: String) throws -> [DocumentCommand] {
  var edits = try settleHair(s)
  for (name, file) in [("Head II", "head"), ("Cotton • neckline", "cotton")] {
    let id = s.objects.values.first { $0.name == name }!.kind.meshData!.meshID
    let mesh = s.meshes[id]!
    let bytes = try Data(contentsOf: URL(fileURLWithPath: folder + "/" + file + ".bin"))
    precondition(bytes.count == mesh.vertexCount * 24)
    let points = bytes.withUnsafeBytes { buf in
      let p = buf.bindMemory(to: Double.self)
      return mesh.vertices.enumerated().map { i, v in
        SIMD3(v.position.x, v.position.y, v.position.z)
          + SIMD3(p[i * 3], p[i * 3 + 1], p[i * 3 + 2])
      }
    }
    let fresh = try mesh.moving(to: points).get()
    precondition(
      fresh.vertices.map(\.id) == mesh.vertices.map(\.id)
        && fresh.faces.map(\.id) == mesh.faces.map(\.id))
    edits.append(.replaceMesh(meshID: id, newMesh: fresh, label: "Settle the neckline"))
  }
  return edits
}
func occiput(_ point: SIMD3<Double>) -> SIMD3<Double> {
  let p = point * 1000
  func ease(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = max(0, min(1, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)
  }
  let posterior = ease(-16, -70, p.z)
  let lateral = ease(78, 29, abs(p.x))
  let band = exp(-pow((p.y + 47) / 73, 2)) * ease(-124, -80, p.y)
  return point - SIMD3(0, 0, 0.019 * posterior * lateral * band)
}

func settleHair(_ s: DocumentSnapshot) throws -> [DocumentCommand] {
  var edits = [DocumentCommand]()
  for id in s.objectOrder {
    guard let g = s.grooms[id] else { continue }
    let meshID = s.objects[id]!.kind.meshData!.meshID
    let emitter = s.meshes[meshID]!
    let points = try g.deformed(on: emitter, includeChildren: false).flatMap(\.points)
    let target = points.map(occiput)
    let moved = try emitter.moving(
      to: emitter.vertices.map { v in occiput([v.position.x, v.position.y, v.position.z]) }
    ).get()
    let next = try g.applyingSolvedGuides(target, on: moved)
    let lines = try next.deformed(on: moved, includeChildren: false).flatMap(\.points)
    let error = zip(lines, target).map { simd_distance($0, $1) }.max()!
    print("groom:", g.guides.count, error)
    precondition(error < 1e-6 && g.guides.map(\.root) == next.guides.map(\.root))
    edits.append(.replaceMesh(meshID: meshID, newMesh: moved, label: "Follow the nape"))
    edits.append(.setGroom(objectID: id, groom: next))
  }
  return edits
}
func require(_ condition: Bool, _ message: String) throws {
  guard condition else { throw PolyCoreError.invalidOperation(message) }
}
