// Compiled once per build by example_compare.py. All IDs come from the evaluated scene.
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

private struct Sample: Encodable {
    let frame: Int
    let matrices: [String: [Double]]
    let diagnostics: [String]
    let milliseconds: Double
}

private func components(_ matrix: simd_double4x4) -> [Double] {
    (0..<4).flatMap { column in (0..<4).map { row in matrix[column][row] } }
}

private func samples(at url: URL) throws -> [Sample] {
    let scene = try PackageReader().read(at: url).snapshot
    let evaluator = SceneEvaluator()
    _ = evaluator.evaluate(snapshot: scene, frame: 0)
    return stride(from: 0, through: 96, by: 8).map { frame in
        let start = ContinuousClock.now
        let packet = evaluator.evaluate(snapshot: scene, frame: frame)
        let elapsed = start.duration(to: .now).components
        var matrices = [String: [Double]]()
        for (id, matrix) in packet.worldMatrices {
            matrices["object \(id)"] = components(matrix)
        }
        var diagnostics = packet.diagnostics.map { "\($0.severity.rawValue) \($0.code) \($0.targetEntity ?? "")" }
        for rig in packet.skeletons {
            if let failure = rig.failure { diagnostics.append("skeleton \(rig.id) \(failure.code)") }
            for (joint, matrix) in rig.jointWorldMatrices {
                matrices["skeleton \(rig.id) joint \(joint)"] = components(matrix)
            }
        }
        return Sample(frame: frame, matrices: matrices, diagnostics: diagnostics.sorted(),
                      milliseconds: Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15)
    }
}

do {
    let url = URL(fileURLWithPath: CommandLine.arguments[1])
    let samples = try samples(at: url)
    // JSONEncoder also rejects NaN and infinite matrix entries.
    FileHandle.standardOutput.write(try JSONEncoder().encode(samples))
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
