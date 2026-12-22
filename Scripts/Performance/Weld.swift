import Foundation
import PolyCore

// A small face plus a coincident stack and an unrelated point, as in an
// imported CAD mesh. Keep correctness checks outside the measured interval.
let count = 12_000
var points: [SIMD3<Double>] = [[0,0,0],[1,0,0],[0,1,0],[4,5,6]]
points += Array(repeating: SIMD3<Double>.zero, count: count)
let raw = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [3], faceVertexIndices: [0,1,2]).get().mesh
let mesh = try raw.addingUVLayer(name: "Detail").addingColorLayer(name: "Paint")
var times = [Double]()
for index in -1..<5 {
    let start = DispatchTime.now().uptimeNanoseconds
    let result = try mesh.weldByDistance(distance: 0.001).get()
    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    precondition(result.remap.mergedCount == count && result.mesh.faceCount == 1)
    if index >= 0 { times.append(ms) }
    else {
        print("Merged", result.remap.mergedCount, "vertices left", result.mesh.vertexCount,
              "UV layers", result.mesh.uvLayers.count, "color layers", result.mesh.colorLayers.count)
        #if !BASELINE
        precondition(result.mesh.vertexCount == 4 && result.mesh.uvLayers.count == 2 && result.mesh.colorLayers.count == 1)
        #endif
    }
}
print("Median ms", times.sorted()[2])
