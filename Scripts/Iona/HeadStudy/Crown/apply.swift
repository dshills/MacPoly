// Offline authoring pass for the four contact studies. No changes to the reader.
import Foundation
import PolyCore
import PolyStorage
import simd

func check(_ ok: Bool, _ why: String) throws {
  if !ok { throw PolyCoreError.invalidOperation(why) }
}

// The last angular interval spans 1→0. Split the preceding interval in two
// and inset both chart edges to keep bilinear filtering away from the border.
// Find the wrap in UV space. The face layout also has holes at the eyes.
func repair(_ mesh: MeshHandle) throws -> MeshHandle {
  guard var uv = mesh.uvCoordinates(), uv.count == 814368, mesh.renderUVLayerID == 1 else {
    throw PolyCoreError.invalidOperation("Expected the contact head chart.")
  }
  let gridEnd = (436 * 344 - 120) * 4
  var wraps = 0
  var starts = 0
  for i in stride(from: 0, to: gridEnd, by: 4) {
    if uv[i].x == 0 && uv[i + 2].x > 0 && uv[i + 2].x < 0.01 {
      starts += 1
      uv[i].x = uv[i + 2].x * 0.55
      uv[i + 1].x = uv[i].x
    }
    if uv[i].x == 1 && uv[i + 2].x == 0 {
      try check(i >= 4 && uv[i - 2].x == 1 && uv[i - 4].x > 0.99, "Unexpected seam")
      let step = (1 - uv[i - 4].x) * 0.4
      for k in (i - 2)...(i + 1) { uv[k].x = 1 - step * 1.5 }
      for k in (i + 2)...(i + 3) { uv[k].x = 1 - step * 0.5 }
      wraps += 1
    }
  }
  try check(wraps == 436 && starts == wraps, "Unexpected ring count \(wraps)/\(starts)")
  for i in stride(from: 0, to: gridEnd, by: 4) {
    try check(abs(uv[i].x - uv[i + 2].x) < 0.05, "Residual chart crossing")
  }
  // Replacing the entire inactive map also marks 6,384 unrelated corners as mapped.
  // Editing coordinates on the active layer touches changed corners only.
  return try mesh.activatingUVLayer(mesh.renderUVLayerID)
    .replacingActiveUVs(uv).activatingUVLayer(mesh.activeUVLayerID)
}

func process(_ src: URL, _ dst: URL, _ path: String?) throws {
  let read = try PackageReader().read(at: src)
  let s = read.snapshot
  try check(
    !read.requiresRepair && !s.isReadOnly && !FileManager.default.fileExists(atPath: dst.path),
    "Invalid input or occupied destination")
  let faces = s.objects.values.compactMap { $0.kind.meshData }.filter { $0.shapeKeys.count == 66 }
  guard faces.count == 1, let head = faces.first, let m = s.meshes[head.meshID] else {
    throw PolyCoreError.invalidOperation("Expected one contact head. Found \(faces.count)")
  }
  let fixed = try repair(m)
  var commands = [
    DocumentCommand.replaceMesh(meshID: head.meshID, newMesh: fixed, label: "Close the scalp chart")
  ]
  if let path {
    let values = try String(contentsOfFile: path + ".txt", encoding: .utf8).split(whereSeparator: {
      $0.isWhitespace
    }).compactMap { Double($0) }
    try check(
      values.count == 3 && (0...4).contains(values[0]) && values[0].rounded() == values[0]
        && (0...1).contains(values[1]) && (0...1).contains(values[2]),
      "Expected child count, clump and frizz.")
    for (i, id) in s.objectOrder.filter({ s.grooms[$0] != nil }).enumerated() {
      let g = s.grooms[id]!
      let data = s.objects[id]!.kind.meshData!
      let emitter = s.meshes[data.meshID]!
      let bytes = try Data(contentsOf: URL(fileURLWithPath: path + "-\(i).bin"))
      try check(
        bytes.count == g.guides.reduce(0) { $0 + ($1.points.count + 1) * 24 }, "Guide buffer size")
      let points = bytes.withUnsafeBytes { buf -> [SIMD3<Double>] in
        let v = buf.bindMemory(to: Double.self)
        return stride(from: 0, to: v.count, by: 3).map { SIMD3(v[$0], v[$0 + 1], v[$0 + 2]) }
      }
      var shape = g.shape
      shape.frizz = Float(values[2])
      let styled = try g.applyingSolvedGuides(points, on: emitter).configured(
        children: Int(values[0]), clump: Float(values[1]), materialSlot: g.materialSlot,
        shape: shape)
      try check(
        g.guides.map(\.root) == styled.guides.map(\.root)
          && g.guides.map(\.id) == styled.guides.map(\.id), "Guide identity changed.")
      let actual = try styled.deformed(on: emitter, includeChildren: false).flatMap(\.points)
      let error = zip(actual, points).map { simd_distance($0, $1) }.max()!
      try check(error < 0.000001, "Guide drift")
      print("layer", i, "count", g.guides.count, "max drift", error)
      commands.append(.setGroom(objectID: id, groom: styled))
    }
  }
  let h = TransactionHistory(initialSnapshot: s)
  let result = h.commit(command: .batch(commands: commands, label: "Dress the crown"))
  try check(result.isCommitted, "Refused")
  let out = h.currentSnapshot
  var restored = out
  restored.meshes[head.meshID] = m
  restored.grooms = s.grooms
  try check(
    restored.semanticHash() == s.semanticHash(), "Unexpected changes outside chart and grooms")
  _ = try h.undo().get()
  try check(h.currentSnapshot.semanticHash() == s.semanticHash(), "Undo")
  _ = try h.redo().get()
  try check(h.currentSnapshot.semanticHash() == out.semanticHash(), "Redo")
  _ = try PackageWriter().write(snapshot: out, to: dst)
  let reopened = try PackageReader().read(at: dst)
  try check(
    !reopened.requiresRepair && !reopened.snapshot.isReadOnly
      && reopened.snapshot.semanticHash() == out.semanticHash()
      && out.grooms == reopened.snapshot.grooms, "Reopen")
  print(dst.path, "verified", out.semanticHash())
}

do {
  let a = CommandLine.arguments
  try process(URL(fileURLWithPath: a[1]), URL(fileURLWithPath: a[2]), a.count == 4 ? a[3] : nil)
} catch {
  print(error)
  exit(1)
}
