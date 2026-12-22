import Foundation
import PolyCore
import PolyGeometry

// Select the central 128×128 faces of a 256×256 quad grid. Derive both
// expected sets from positions, independently of the incidence algorithm.
// The older domain switches include internal edges and miss enclosed faces.
// Compare how many corrections each result needs, separate from timing.
let grid = MeshHandle.plane(width: 256, depth: 256, segX: 256, segZ: 256)
let p = Dictionary(uniqueKeysWithValues: grid.vertices.map { ($0.id, $0.position) })
func inside(_ v: PGVec3d) -> Bool { abs(v.x) <= 64 && abs(v.z) <= 64 }
let faces = Set(grid.faces.filter { face in
    (0..<Int(face.cornerCount)).allSatisfy { inside(p[grid.corners[Int(face.cornerStart) + $0].vertexID]!) }
}.map(\.id))
let rim = Set(grid.edges.filter { edge in
    let a = p[edge.v0]!, b = p[edge.v1]!
    return inside(a) && inside(b) && ((a.x == b.x && abs(a.x) == 64) || (a.z == b.z && abs(a.z) == 64))
}.map(\.id))
precondition(faces.count == 16384 && rim.count == 512)
func check(_ name: String, expected: Set<UInt64>, work: () throws -> Set<UInt64>) rethrows {
    var timings = [Double]()
    var changes = 0
    for run in 0...9 {
        let start = DispatchTime.now().uptimeNanoseconds
        let result = try work()
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        if run > 0 { timings.append(elapsed) }
        changes = result.symmetricDifference(expected).count
        #if !BASELINE
        precondition(changes == 0)
        #endif
    }
    print(name, "differences", changes, "median ms", timings.sorted()[4])
}
#if BASELINE
try check("Face to edge", expected: rim) { Set(try grid.convertSelection(from: .face, ids: Array(faces), to: .edge).get()) }
try check("Edge to face", expected: faces) { Set(try grid.convertSelection(from: .edge, ids: Array(rim), to: .face).get()) }
#else
try check("Face to edge", expected: rim) { try grid.boundaryLoop(faceIDs: faces) }
try check("Edge to face", expected: faces) { try grid.loopRegion(edgeIDs: rim, larger: false) }
#endif
