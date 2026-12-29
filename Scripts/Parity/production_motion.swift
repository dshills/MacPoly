import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

/// Reopen the package from disk and evaluate the actual layered action.
@main enum ProductionMotion {
    struct Report: Encodable {
        let strip: UUID
        let timing: [Int64]
        let reversed: Bool
        let sourceKeys: [Int64]
        let samples: [[Double]]
    }

    static func main() throws {
        let file = URL(fileURLWithPath: CommandLine.arguments[1])
        let doc = try PackageReader().read(at: file).snapshot
        let grouped = CommandLine.arguments.dropFirst(2).first == "--groups"
        guard let id = doc.renderSettings.activeClipID, let clip = doc.clips[id],
              clip.startFrame == 1, clip.endFrame == (grouped ? 13 : 84), clip.fps == 25,
              let actor = doc.objects.values.first(where: { $0.name == "Carriage" }) else {
            throw PolyCoreError.invalidOperation("Missing carriage or unexpected timeline.")
        }
        var samples = [[Double]]()
        for quarter in 4...(clip.endFrame * 4) {
            let t = Int64(quarter) * (TimeClock.ticksPerSecond / 100)
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: doc, clipID: id, tick: t)
            guard !result.hasErrors,
                  let matrix = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: result.pose)[actor.id],
                  matrix.columns.0.x == 1.5, matrix.columns.1.y == 0.75, matrix.columns.2.z == 2 else {
                throw PolyCoreError.invalidOperation("Invalid carriage pose or scale.")
            }
            let position = matrix.columns.3
            samples.append([position.x, -position.z, position.y])
        }
        if grouped {
            print(String(decoding: try JSONEncoder().encode(samples), as: UTF8.self))
            return
        }
        guard doc.clips.count == 2, let layers = clip.action?.layers, layers.count == 1,
              layers[0].strips.count == 1, let strip = layers[0].strips.first,
              let source = doc.clips[strip.clipID], source.tracks.count == 1,
              actor.transform.translation == .zero else {
            throw PolyCoreError.invalidOperation("Expected an editable carriage action with zero rest location.")
        }
        let report = Report(strip: strip.id, timing: [strip.start, strip.end, Int64(strip.repeats),
                                                     strip.sourceStart, strip.sourceEnd],
                            reversed: strip.reversed, sourceKeys: source.tracks[0].keyframes.map(\.tick),
                            samples: samples)
        print(String(decoding: try JSONEncoder().encode(report), as: UTF8.self))
    }
}
