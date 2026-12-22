import Foundation
import PolyCore

// Use identical, independently indexed UVs and RGBA on every input.
// Timings cover kernel calls, not validation of the result or UI refresh.
func painted(_ mesh: MeshHandle) throws -> MeshHandle {
    let uv = (0..<mesh.cornerCount).map { SIMD2<Float>(Float($0 % 101)/100, Float($0 % 23)/22) }
    let colors = uv.map { SIMD4<Float>($0.x,$0.y,0.2,1) }
    return try mesh.addingUVLayer(name: "Detail", coordinates: uv)
        .addingColorLayer(name: "Tint", colors: colors)
        .settingRenderUVLayer(1)
}

let grid = try painted(.plane(width: 100, depth: 100, segX: 100, segZ: 100))
let cube = try painted(.cube())
let face = cube.faces.first!.id
let region = grid.faces.prefix(5000).map(\.id)
var passes = 0, trials = 0

@MainActor func measure(_ name: String, _ op: () throws -> [MeshHandle]) throws {
    var times = [Double]()
    var output = [MeshHandle]()
    for i in -1..<7 {
        let start = DispatchTime.now().uptimeNanoseconds
        let result = try op()
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        if i >= 0 { times.append(elapsed) }
        output = result
    }
    let ok = output.allSatisfy { mesh in
        mesh.uvLayers == cube.uvLayers && mesh.colorLayers == cube.colorLayers &&
        mesh.renderUVLayerID == cube.renderUVLayerID && mesh.activeUVLayerID == cube.activeUVLayerID &&
        mesh.cornerColors()?.count == mesh.cornerCount && mesh.uvCoordinates(layerID: 1)?.count == mesh.cornerCount
    }
    precondition(output.allSatisfy { $0.validate().isValid })
    if ok { passes += 1 }
    trials += 1
    print(name, "ms", String(format:"%.4f", times.sorted()[3]), "layers", ok ? "intact" : "missing")
}

try measure("Apply scale") { [try grid.applyTransform(Transform(scale: [2,1,1]).matrix).get().mesh] }
try measure("Reflect") { [try grid.applyTransform(Transform(scale: [-1,1,1]).matrix).get().mesh] }
try measure("Move corner") { [try grid.transformVertices(vertexIDs: [grid.vertices[0].id],
    transform: Transform(translation: [0,0.1,0]).matrix, pivot: .zero).get().mesh] }
try measure("Flip normals") { [try grid.flipNormals().get().mesh] }
try measure("Recalculate") { [try grid.recalculateNormals().get().mesh] }
try measure("Extrude") { [try cube.extrudeRegion(faceIDs:[face], distance:0.2).get().mesh] }
try measure("Inset") { [try cube.insetFaces(faceIDs:[face], thickness:0.2).get().mesh] }
try measure("Loop cut") { [try grid.loopCut(startEdgeID:grid.edges[0].id, cutCount:3, slide:0.25).get().mesh] }
try measure("Bevel") { [try cube.bevelEdges(edgeIDs:cube.edges.map(\.id),width:0.1,segments:3).get().mesh] }
try measure("Separate") {
    let parts = try grid.separateFaces(faceIDs:region).get()
    return [parts.remaining,parts.separated]
}
try measure("Join") { [try grid.join(secondary:grid,secondaryToPrimary:Transform(translation:[110,0,0]).matrix).get().mesh] }
print("Operations retaining both UV maps and tint", passes, "of", trials)
#if !BASELINE
precondition(passes == trials)
#endif
