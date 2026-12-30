import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

typealias V = SIMD3<Double>

@main struct Rig {
  static func main() throws {
    let a = CommandLine.arguments
    let root = URL(fileURLWithPath: a[1])
    let output = URL(fileURLWithPath: a[2])
    for file in a.dropFirst(3) {
      try autoreleasepool {
        let path = file + ".macpoly"
        let url = output.appendingPathComponent(path)
        precondition(!FileManager.default.fileExists(atPath: url.path))
        let input = try PackageReader().read(at: root.appendingPathComponent(path))
        let scene = input.snapshot
        precondition(!input.requiresRepair && !scene.isReadOnly)
        let id = scene.objectOrder[0]
        let original = scene.objects[id]!.kind.meshData!
        var b = original
        let idx = b.shapeKeys.firstIndex { $0.name == "Blink" }!
        let vs = scene.meshes[b.meshID]!.vertices
        precondition(vs.count == 199795 && b.shapeKeys.count == 65 && b.materialSlots.count == 14)
        let raw = try Data(contentsOf: URL(fileURLWithPath: file + "/shift"))
        var field = b.shapeKeys[idx].vertexDeltas
        raw.withUnsafeBytes { buf in
          let xyz = buf.bindMemory(to: Double.self)
          precondition(xyz.count == vs.count * 3)
          for i in vs.indices {
            let shift = V(xyz[3 * i], xyz[3 * i + 1], xyz[3 * i + 2])
            if shift != .zero { field[vs[i].id, default: .zero] += shift }
          }
        }
        b.shapeKeys[idx].vertexDeltas = field
        let moves = try String(contentsOf: URL(fileURLWithPath: file + "/moves"), encoding: .utf8)
          .split { $0.isWhitespace }.map { Double($0)! }
        precondition(moves.count == 4 && moves.allSatisfy(\.isFinite))
        for (j, tag) in ["Gaze", "Look leftward"].enumerated() {
          let index = b.shapeKeys.firstIndex { $0.name == tag }!
          var z = b.shapeKeys[index].vertexDeltas
          for i in 0...1 {
            let start = 174421 + 8623 * i + 4255
            let cap = 198583 + 361 * i
            let shift = V(0, 0, moves[j * 2 + i])
            for v in start..<(start + 1760) { z[vs[v].id, default: .zero] += shift }
            for v in cap..<(cap + 361) { z[vs[v].id, default: .zero] += shift }
          }
          b.shapeKeys[index].vertexDeltas = z
        }
        let raw2 = try Data(contentsOf: URL(fileURLWithPath: file + "/effect"))
        precondition(raw2.count == vs.count * 24 && moves.count == 4)
        var offsets = [UInt64: V]()
        raw2.withUnsafeBytes { buf in
          let xyz = buf.bindMemory(to: Double.self)
          for i in vs.indices where xyz[3 * i + 2] != 0 {
            offsets[vs[i].id] = V(0, 0, xyz[3 * i + 2])
          }
        }
        // Keep the corrective address stable on repeated builds of this kit.
        let addresses = [
          "Amara": "5203cb90-785f-4a82-aaec-abf9057a7983",
          "Evan": "f16821ab-9542-4e68-a859-8ce26bdd8f13",
          "Kenji": "f6cb8dd0-2978-4cde-9732-557fb12f1367",
          "Priya": "688182da-2a3c-4e51-a1f6-63386cdba5ac",
        ]
        let key = ShapeKey(
          id: ShapeKeyID(rawValue: UUID(uuidString: addresses[file]!)!), name: "Lid contact",
          weight: 0, vertexDeltas: offsets)
        let driver = PropertyDriver(
          target: AnimatedPath(id.rawValue, .shapeWeight, element: key.id.rawValue),
          expression: "(3 + 5.35 * w) * w * w * (1 - w)",
          variables: [
            "w": AnimatedPath(id.rawValue, .shapeWeight, element: b.shapeKeys[idx].id.rawValue)
          ])
        var anim = scene.propertyAnimation ?? .init()
        anim.drivers.append(driver)
        let tx = TransactionHistory(initialSnapshot: scene)
        let start = scene.semanticHash()
        let change = tx.commit(
          command: .batch(
            commands: [
              .setShapeKeys(objectID: id, keys: b.shapeKeys, label: "Close lids"),
              .addShapeKey(objectID: id, shapeKey: key), .setPropertyAnimation(anim),
            ], label: "Seat eyelids against eyes"))
        guard change.isCommitted else {
          print(change)
          fflush(stdout)
          exit(1)
        }
        let result = tx.currentSnapshot
        let hash = result.semanticHash()
        _ = try tx.undo().get()
        precondition(tx.currentSnapshot.semanticHash() == start)
        _ = try tx.redo().get()
        precondition(tx.currentSnapshot.semanticHash() == hash)
        _ = try PackageWriter().write(snapshot: result, to: url)
        let reopened = try PackageReader().read(at: url)
        let s = reopened.snapshot
        precondition(!reopened.requiresRepair && !s.isReadOnly && s.semanticHash() == hash)
        precondition(
          s.clips == scene.clips && s.grooms == scene.grooms && s.materials == scene.materials
            && s.objects[id]!.kind.meshData!.shapeKeys == b.shapeKeys + [key])
        let clip = s.shownClip!
        var peak = 0.0
        var samples = [String: [Double]]()
        for i in 0...144 {
          let pose = AnimationEvaluator.evaluate(
            snapshot: s, clipID: clip.id, tick: TimeClock.frameToTicks(frame: i, fps: 48))
          for k in b.shapeKeys + [key] {
            if let v = pose.shapeKeyWeights[k.id] { samples[k.name, default: []].append(v) }
          }
          let w = pose.shapeKeyWeights[b.shapeKeys[idx].id] ?? 0
          let contact = pose.shapeKeyWeights[key.id] ?? 0
          let expect = (3 + 5.35 * w) * w * w * (1 - w)
          if abs(contact - expect) > 1e-10 {
            print(file, i, w, contact, expect)
            fflush(stdout)
            exit(1)
          }
          peak = max(peak, contact)
        }
        precondition(peak > 0.9)
        try JSONEncoder().encode(samples).write(to: URL(fileURLWithPath: file + "/tracks.json"))
        print(file, "verified", hash, "peak", peak)
        fflush(stdout)
      }
    }
  }
}
