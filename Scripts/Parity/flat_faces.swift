import Foundation
import PolyCore
import PolyGeometry

private struct Reference: Decodable {
    struct Sample: Decodable {
        var points: [[Double]]
        var faces: [[UInt32]]
        var rows: [Trial]
    }
    struct Trial: Decodable {
        var angle: Double
        var seeds, selected: [Int]
        var ms: [Double]
    }
    var cases: [Sample]
}

@main enum Probe {
    static func main() throws {
        let file = URL(fileURLWithPath: CommandLine.arguments[1])
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: file))
        var report = [[String:Any]]()
        for sample in reference.cases {
            let mesh = try MeshHandle.buildFromRaw(positions: sample.points.map { SIMD3<Double>($0) },
                faceCornerCounts: sample.faces.map { UInt32($0.count) },
                faceVertexIndices: sample.faces.flatMap { $0 }).get().mesh
            let keys = mesh.faces.map(\.id)
            let lookup = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, $0) })
            for row in sample.rows {
                let seeds = Set(row.seeds.map { keys[$0] })
                var samples = [Double](), result = Set<UInt64>()
                for i in 0..<12 {
                    let start = DispatchTime.now().uptimeNanoseconds
                    #if BASELINE
                    result = Set(try mesh.selectConnected(domain: .face, ids: Array(seeds)).get())
                    #else
                    result = try mesh.linkedFlatFaces(from: seeds, angleDegrees: row.angle)
                    #endif
                    if i > 0 { samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6) }
                }
                let actual = result.map { lookup[$0]! }.sorted()
                let mismatch = result.count == row.selected.count && actual == row.selected ? 0 :
                               Set(actual).symmetricDifference(row.selected).count
                print(keys.count, row.angle, "count", result.count, "mismatch", mismatch,
                      "native ms", samples.sorted()[5], "Blender ms", row.ms.sorted()[5])
                #if !BASELINE
                precondition(mismatch == 0)
                #endif
                report.append(["angle": row.angle, "seeds": row.seeds, "selected": actual, "errors": mismatch, "ms": samples])
            }
        }
        let data = try JSONSerialization.data(withJSONObject: report, options: .sortedKeys)
        try data.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    }
}
