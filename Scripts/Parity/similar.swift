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
        var label, kind, compare: String
        var tolerance: Double
        var seeds, result, expected: [Int]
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
            let points = sample.points.map { SIMD3<Double>($0) }
            let mesh = try MeshHandle.buildFromRaw(positions: points,
                faceCornerCounts: sample.faces.map { UInt32($0.count) },
                faceVertexIndices: sample.faces.flatMap { $0 }).get().mesh
            let vertices = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
            let faces = Dictionary(uniqueKeysWithValues: mesh.faces.enumerated().map { ($1.id, $0) })
            var edges = [UInt64:Int]()
            for e in mesh.edges {
                let a = vertices[e.v0]!, b = vertices[e.v1]!
                edges[e.id] = min(a,b) * points.count + max(a,b)
            }
            for row in sample.rows {
                var kinds: [String:MeshSimilarity] = [
                    "EDGE_LENGTH": .edgeLength, "VERT_EDGES": .vertexValence,
                    "FACE_AREA": .faceArea, "FACE_SIDES": .faceSides,
                ]
                #if BASELINE
                kinds["FACE_PERIMETER"] = .faceArea
                kinds["EDGE_FACES"] = .edgeLength
                kinds["VERT_FACES"] = .vertexValence
                #else
                kinds["EDGE_LENGTH"] = .edgeLengthSquared
                kinds["FACE_PERIMETER"] = .facePerimeter
                kinds["EDGE_FACES"] = .edgeFaces
                kinds["VERT_FACES"] = .vertexFaces
                #endif
                let kind = kinds[row.kind]!
                let keys = kind.domain == .face ? faces : kind.domain == .edge ? edges : vertices
                let ids = Dictionary(uniqueKeysWithValues: keys.map { ($1, $0) })
                let selected = Set(row.seeds.map { ids[$0]! })
                var samples = [Double](), result = Set<UInt64>()
                for i in 0..<12 {
                    let start = DispatchTime.now().uptimeNanoseconds
                    #if BASELINE
                    result = try mesh.similarComponents(to: selected, by: kind, tolerance: row.tolerance)
                    #else
                    result = try mesh.similarComponents(to: selected, by: kind, tolerance: row.tolerance,
                                                        comparison: SimilarityComparison(rawValue: row.compare.lowercased())!)
                    #endif
                    if i > 0 { samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6) }
                }
                let actual = result.map { keys[$0]! }.sorted()
                let errors = Set(actual).symmetricDifference(row.expected).count
                let opErrors = Set(actual).symmetricDifference(row.result).count
                print(row.label, "count", result.count, "mismatch", errors, "operator", opErrors,
                      "native ms", samples.sorted()[5], "Blender ms", row.ms.sorted()[5])
                #if !BASELINE
                precondition(errors == 0)
                #endif
                report.append(["label": row.label, "selected": actual, "errors": errors,
                               "operatorDifferences": opErrors, "ms": samples])
            }
        }
        let data = try JSONSerialization.data(withJSONObject: report, options: .sortedKeys)
        try data.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    }
}
