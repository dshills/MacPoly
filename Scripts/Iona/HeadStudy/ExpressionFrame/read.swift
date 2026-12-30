import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

for n in CommandLine.arguments.dropFirst(2) {
  try autoreleasepool {
    let input = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(
      n + ".macpoly")
    let out = URL(fileURLWithPath: n)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let s = try PackageReader().read(at: input).snapshot
    let count = ProcessInfo.processInfo.environment["MP_SCAN_RELIEF"] == "1" ? 67 : 66
    let b = s.objects.values.first { $0.kind.meshData?.shapeKeys.count == count }!.kind.meshData!
    let m = s.meshes[b.meshID]!
    let verts = m.vertices
    let index = Dictionary(uniqueKeysWithValues: verts.enumerated().map { ($1.id, $0) })
    var coords = verts.map { SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) }
    let pose = AnimationEvaluator.evaluate(snapshot: s, clipID: s.shownClip!.id, frame: 0)
    let tags = Set(
      s.shownClip!.tracks.compactMap { track -> ShapeKeyID? in
        if case .shapeKeyWeight(_, let key) = track.target { return key }
        return nil
      })
    for k in b.shapeKeys {
      let w = pose.shapeKeyWeights[k.id] ?? k.weight
      for (id, d) in k.vertexDeltas { coords[index[id]!] += w * d }
      if tags.contains(k.id) || k.name == "Lid contact" {
        var field = Array(repeating: SIMD3<Double>.zero, count: verts.count)
        for (id, d) in k.vertexDeltas { field[index[id]!] = d }
        try field.flatMap { [$0.x, $0.y, $0.z] }.withUnsafeBytes {
          try Data($0).write(to: out.appendingPathComponent(k.name + ".key"))
        }
        precondition(w == 0)
      }
    }
    try coords.flatMap { [$0.x, $0.y, $0.z] }.withUnsafeBytes {
      try Data($0).write(to: out.appendingPathComponent("base"))
    }

    let clip = s.shownClip!
    let blink = b.shapeKeys.first { $0.name == "Blink" }!.id
    let driver = b.shapeKeys.first { $0.name == "Lid contact" }!.id
    var samples = [String: [Double]]()
    var peak = 0.0
    for i in 0...2 * clip.endFrame {
      let pose = AnimationEvaluator.evaluate(
        snapshot: s, clipID: clip.id, tick: TimeClock.frameToTicks(frame: i, fps: clip.fps * 2))
      for key in b.shapeKeys where tags.contains(key.id) || key.id == driver {
        samples[key.name, default: []].append(pose.shapeKeyWeights[key.id] ?? key.weight)
      }
      let w = pose.shapeKeyWeights[blink] ?? 0
      let value = pose.shapeKeyWeights[driver] ?? 0
      precondition(abs(value - (3 + 5.35 * w) * w * w * (1 - w)) < 1e-10)
      peak = max(value, peak)
    }
    precondition(peak > 0.9)
    try JSONEncoder().encode(samples).write(to: out.appendingPathComponent("tracks.json"))
    print(n, coords.count, clip.fps, clip.endFrame, samples.count, peak)
    fflush(stdout)
  }
}
