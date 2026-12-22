import Foundation
import PolyCore

// The baseline counts independent component picks. The model supplies the
// intended edge IDs directly, excluding hit tests, input latency and drawing.
let copies = 10_000
var points = [SIMD3<Double>]()
var cells = [UInt32]()
for i in 0..<copies {
    let x = Double(i % 100) * 4, y = Double(i / 100) * 4
    points += [[x, y, 0], [x + 2, y, 0], [x, y + 1, 0]]
    let v = UInt32(i * 3)
    cells += [v, v + 1, v + 2]
}
let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 3, count: copies),
                                       faceVertexIndices: cells).get().mesh
let horizontal = Set(mesh.vertices.enumerated().compactMap { i, vertex in i % 3 == 2 ? nil : vertex.id })
let wanted = Set(mesh.edges.compactMap { horizontal.contains($0.v0) && horizontal.contains($0.v1) ? $0.id : nil })
precondition(wanted.count == copies)
let seed = wanted.min()!
var scene = DocumentSnapshot.makeEmpty()
let object = SceneObject(name: "Fins", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
scene.meshes[mesh.meshID] = mesh
scene.objects[object.id] = object
scene.objectOrder = [object.id]
let start = SelectionState(mode: .edit, domain: .edge, selectedObjectIDs: [object.id], activeObjectID: object.id,
                           selectedEdgeIDs: [seed], activeElementID: seed)
#if BASELINE
var manual = start
var picks = 0
for id in wanted where id != seed { manual.selectedEdgeIDs.insert(id); picks += 1 }
precondition(manual.selectedEdgeIDs == wanted)
print(mesh.edgeCount, "edges,", wanted.count, "matches,", picks, "additional individual picks")
#else
var times = [Double]()
for i in -1..<9 {
    var state = start
    let t = DispatchTime.now().uptimeNanoseconds
    try state.selectSimilar(in: scene, by: .edgeLength, tolerance: 0.001)
    if i >= 0 { times.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6) }
    precondition(state.selectedEdgeIDs == wanted && state.activeElementID == seed)
}
print(mesh.edgeCount, "edges,", wanted.count, "matches, 1 selection command, median ms", times.sorted()[4])
#endif
