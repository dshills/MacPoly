// Capture native states at whole frames and on both sides of each simulation step.
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

private struct Tree: Codable, Equatable {
    let matrix: [Double]
    let tint: [Double]
}

private struct Sample: Encodable {
    let tick: Int64
    let ids: [String]
}

@main private enum ForestGrowth {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else { throw CocoaError(.fileReadInvalidFileName) }
        let project = URL(fileURLWithPath: CommandLine.arguments[1])
        let out = URL(fileURLWithPath: CommandLine.arguments[2])
        let scene = try PackageReader().read(at: project).snapshot
        let last = try JSONDecoder().decode([String: Tree].self, from: Data(contentsOf:
            out.appendingPathComponent("final.json")))
        guard scene.renderSettings.activeClipID == nil, last.count == 731 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let step = TimeClock.frameToTicks(frame: 1, fps: 24)
        var ticks = (0...40).map { Int64($0) * step / 4 }
        for i in 0..<10 {
            let half = Int64(i) * step + step / 2
            ticks += [half - 1, half + 1, half - step/1000, half + step/1000]
        }
        let live = SceneEvaluator()
        var samples: [Sample] = []
        var prototype: String?
        for tick in ticks {
            let ref = SceneEvaluator(mode: .reference).evaluate(snapshot: scene, tick: tick, quality: .full)
            let cached = live.evaluate(snapshot: scene, tick: tick, quality: .full)
            guard !ref.hasBlockingErrors, !cached.hasBlockingErrors,
                  ref.evaluatedTick == tick, cached.evaluatedTick == tick,
                  ref.instanceBatches.count == 1, cached.instanceBatches.count == 1,
                  let batch = ref.instanceBatches.first, let replay = cached.instanceBatches.first,
                  batch.placements == replay.placements, batch.prototype.worldMatrix == replay.prototype.worldMatrix,
                  batch.prototype.contentKey == replay.prototype.contentKey,
                  prototype == nil || prototype == batch.prototype.contentKey else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "Unexpected batch at tick \(tick)"])
            }
            prototype = batch.prototype.contentKey
            var ids: [String] = []
            for placement in batch.placements {
                let world = batch.prototype.worldMatrix * placement.localMatrix.placementMatrix
                let tree = Tree(matrix: (0..<4).flatMap { col in (0..<4).map { world[col][$0] } },
                                tint: (0..<4).map { Double(placement.color[$0]) })
                let id = String(placement.stableID)
                guard last[id] == tree else {
                    throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "Moving or unknown tree \(id)"])
                }
                ids.append(id)
            }
            samples.append(Sample(tick: tick, ids: ids))
            if tick % step == 0 { print("Frame \(tick/step) trees \(ids.count)") }
        }
        try JSONEncoder().encode(samples.sorted { $0.tick < $1.tick }).write(
            to: out.appendingPathComponent("samples.json"), options: .withoutOverwriting)
    }
}
