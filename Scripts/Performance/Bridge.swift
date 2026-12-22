import Foundation
import PolyCore

// Two separated open cylinders, joining the two inner rims.
let count = 2048
let a = MeshHandle.cylinder(segments: UInt32(count), capEnds: false)
let mesh = try a.join(secondary: a, secondaryToPrimary: Transform(translation: [0,3,0]).matrix).get().mesh
let pos = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, $0.position.y) })
func rim(_ y: Double) -> [UInt64] {
    mesh.edges.filter { pos[$0.v0] == y && pos[$0.v1] == y }.map(\.id)
}
let first = rim(1), second = rim(2)
precondition(first.count == count && second.count == count)
var samples = [Double]()
for i in -1..<5 {
    let start = DispatchTime.now().uptimeNanoseconds
    let output = try mesh.bridgeLoops(loopAEdges: first, loopBEdges: second).get()
    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    precondition(output.mesh.faceCount == mesh.faceCount + count && output.mesh.validate().isValid)
    if i >= 0 { samples.append(elapsed) }
}
print(count, "quads, median ms", samples.sorted()[2])
#if !BASELINE
let cut = try mesh.bridgeLoops(loopAEdges: first, loopBEdges: second, cuts: 3).get()
precondition(cut.remap.createdVertices.count == count * 3 && cut.remap.createdFaces.count == count * 4)
print("3 cuts,", cut.remap.createdFaces.count, "quads")
#endif
