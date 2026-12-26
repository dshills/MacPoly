import Foundation
import simd
import PolyCore
import PolyGeometry

private struct Reference: Decodable {
    var profile: [SIMD3<Double>]
    struct Run: Decodable {
        var degrees: Double
        var steps, edges, faces, boundary: Int
        var ms: [Double]
        var points: [SIMD3<Double>]
    }
    var runs: [Run]
}

@main enum Probe {
    static func main() throws {
        let file = URL(fileURLWithPath: CommandLine.arguments[1])
        let ref = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: file))
        let n = ref.profile.count
        let indices = (0..<(n-1)).flatMap { i in [i, i+1, i+n+1, i+n].map(UInt32.init) }
        let source = try MeshHandle.buildFromRaw(positions: ref.profile + ref.profile.map { $0 + [0,0,0.055] },
            faceCornerCounts: Array(repeating: 4, count: n-1), faceVertexIndices: indices).get().mesh
        let ids = Set(source.vertices.prefix(n).map(\.id))
        let edges = source.edges.filter { ids.contains($0.v0) && ids.contains($0.v1) }.map(\.id)
        for row in ref.runs {
            var times = [Double]()
            var output = source
            for i in 0..<12 {
                let start = DispatchTime.now().uptimeNanoseconds
                #if BASELINE
                output = try source.spinFaces(faceIDs: nil, axis: .y, angleDegrees: row.degrees, steps: row.steps).get()
                #else
                output = try source.spinProfile(edgeIDs: edges, axis: .y, degrees: row.degrees, steps: row.steps)
                #endif
                if i > 0 { times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6) }
            }
            let points = output.vertices.map { [$0.position.x,$0.position.y,$0.position.z] }
            let lookup = Dictionary(uniqueKeysWithValues: output.vertices.enumerated().map { ($1.id,$0) })
            var counts = [UInt64:Int]()
            let faces = output.faces.map { face in (0..<face.cornerCount).map { c in
                let corner = output.corners[Int(face.cornerStart + c)]
                counts[corner.edgeID, default: 0] += 1
                return lookup[corner.vertexID]!
            }}
            let boundary = counts.values.filter { $0 == 1 }.count
            let match = points.count == row.points.count && output.edgeCount == row.edges &&
                output.faceCount == row.faces && boundary == row.boundary
            let deviation = row.points.map { p in
                points.lazy.map { simd_distance(p, SIMD3<Double>($0)) }.min()!
            }.max()!
            #if !BASELINE
            precondition(match && deviation < 0.00001 && output.validate().isValid)
            #endif
            print(Int(row.degrees), "points", points.count, "faces", faces.count, "boundary", boundary,
                  "match", match, "error", deviation, "ms", times.sorted()[5], "Blender", row.ms.sorted()[5])
            let data = try JSONSerialization.data(withJSONObject: [
                "points": points, "faces": faces, "boundary": boundary, "maxError": deviation,
                "matchesCounts": match, "ms": times] as [String:Any])
            let folder = URL(fileURLWithPath: CommandLine.arguments[2])
            try data.write(to: folder.appendingPathComponent("\(Int(row.degrees)).json"))
        }
    }
}
