// Read the editable document independently of the GLB exporter.
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

private struct Tree: Encodable {
    let matrix: [Double]
    let tint: [Double]
    let bounds: [Double]
}

@main private enum Forest {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else { throw CocoaError(.fileReadInvalidFileName) }
        let source = URL(fileURLWithPath: CommandLine.arguments[1])
        let directory = URL(fileURLWithPath: CommandLine.arguments[2])
        let scene = try PackageReader().read(at: source).snapshot
        for (frame, count) in [(0, 645), (10, 731)] {
            let packet = SceneEvaluator(mode: .reference).evaluate(snapshot: scene, frame: frame, quality: .full)
            guard !packet.hasBlockingErrors, packet.instanceBatches.count == 1,
                  let batch = packet.instanceBatches.first, batch.placements.count == count,
                  batch.prototype.name == "Autumn Island",
                  let mesh = packet.meshes[batch.prototype.contentKey]?.meshHandle, mesh.faceCount == 26 else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "Expected \(count) Autumn Island trees"])
            }
            let points = mesh.vertices.map { SIMD4<Double>($0.position.x, $0.position.y, $0.position.z, 1) }
            var trees: [String: Tree] = [:]
            for placement in batch.placements {
                let world = batch.prototype.worldMatrix * placement.localMatrix.placementMatrix
                var low = SIMD4<Double>(repeating: .infinity), high = -low
                for vertex in points {
                    let p = world * vertex
                    low = simd_min(low, p)
                    high = simd_max(high, p)
                }
                let matrix = (0..<4).flatMap { col in (0..<4).map { world[col][$0] } }
                let tint = (0..<4).map { Double(placement.color[$0]) }
                trees[String(placement.stableID)] = Tree(matrix: matrix, tint: tint,
                    bounds: [low.x, low.y, low.z, high.x, high.y, high.z])
            }
            guard trees.count == count else { throw CocoaError(.fileReadCorruptFile) }
            let data = try JSONEncoder().encode(trees)
            try data.write(to: directory.appendingPathComponent("native-\(frame).json"), options: .withoutOverwriting)
        }
    }
}
