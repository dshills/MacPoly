import Foundation
import PolyCore
import PolyGeometry

private struct Reference: Decodable {
    struct Trial: Decodable {
        var label, mode: String
        var width, height, active, keep, skip, offset: Int
        var selected, result: [Int]
        var ms: [Double]
    }
    var rows: [Trial]
}

@main enum Probe {
    static func main() throws {
        let file = URL(fileURLWithPath: CommandLine.arguments[1])
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: file))
        var report = [[String:Any]]()
        for row in reference.rows {
            let pitch = row.width + 1
            var points = [SIMD3<Double>](), indices = [UInt32]()
            for y in 0...row.height {
                for x in 0...row.width {
                    points.append([Double(x), Double(y), 0])
                    if x < row.width && y < row.height {
                        let i = y * pitch + x
                        indices += [i, i+1, i+1+pitch, i+pitch].map(UInt32.init)
                    }
                }
            }
            let mesh = try MeshHandle.buildFromRaw(positions: points,
                faceCornerCounts: Array(repeating: 4, count: row.width * row.height),
                faceVertexIndices: indices).get().mesh
            let vertices = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
            let domain: ComponentDomain = row.mode == "EDGE" ? .edge : row.mode == "VERT" ? .vertex : .face
            var keys = [UInt64:Int]()
            switch domain {
            case .vertex: keys = vertices
            case .face: keys = Dictionary(uniqueKeysWithValues: mesh.faces.enumerated().map { ($1.id, $0) })
            case .edge:
                for e in mesh.edges {
                    let a = vertices[e.v0]!, b = vertices[e.v1]!
                    keys[e.id] = min(a,b) * points.count + max(a,b)
                }
            }
            let ids = Dictionary(uniqueKeysWithValues: keys.map { ($1, $0) })
            let seed = ids[row.active]!
            let selected = Set(row.selected.map { ids[$0]! })
            var samples = [Double](), result = Set<UInt64>()
            for i in 0..<12 {
                let start = DispatchTime.now().uptimeNanoseconds
                #if BASELINE
                let end = ids[row.selected.last!]!
                result = Set(try mesh.shortestPath(in: domain, from: seed, to: end,
                    options: .init(route: .fewestSteps, faceStep: row.label == "Ring",
                                   selected: row.keep, skipped: row.skip, offset: row.offset + row.keep)))
                #else
                result = try mesh.checkerDeselect(in: domain, selected: selected, active: seed,
                    keep: row.keep, skip: row.skip, offset: row.offset)
                #endif
                if i > 0 { samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6) }
            }
            let actual = result.map { keys[$0]! }.sorted()
            let errors = Set(actual).symmetricDifference(row.result).count
            print(row.label, "retained", result.count, "mismatch", errors,
                  "native ms", samples.sorted()[5], "Blender ms", row.ms.sorted()[5])
            #if !BASELINE
            precondition(errors == 0)
            #endif
            report.append(["label": row.label, "selected": actual, "errors": errors, "ms": samples])
        }
        let data = try JSONSerialization.data(withJSONObject: report, options: .sortedKeys)
        try data.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    }
}
