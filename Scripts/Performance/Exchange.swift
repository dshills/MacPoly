import CryptoKit
import Foundation
import PolyCore
import PolyExchange

// Time full preflight, evaluation, formatting and in-memory data creation.
// The digest and disk write are intentionally outside the timer.
var doc = DocumentSnapshot.makeEmpty(name: "Grid")
doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
let grid = MeshHandle.sinusoidGrid(quadsX: 100, quadsZ: 50, sizeX: 20, sizeZ: 10,
                                    amplitude: 0.15, seed: 421)
doc.meshes[grid.meshID] = grid
let id = ObjectID()
doc.objects[id] = SceneObject(
    id: id, name: "Grid", collectionID: doc.rootCollectionID,
    transform: Transform(translation: [1.125, 1, 0], scale: [-1.25, 1, 1]),
    kind: .mesh(MeshObjectData(meshID: grid.meshID)))
doc.objectOrder = [id]
doc.collections[doc.rootCollectionID]?.objectIDs = [id]
let expected = try exportOBJ(snapshot: doc).data
var ms = [Double]()
for _ in 0..<5 {
    try autoreleasepool {
        let start = DispatchTime.now().uptimeNanoseconds
        let data = try exportOBJ(snapshot: doc).data
        ms.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
        precondition(data == expected)
    }
}
print("10,000 triangles, reflected OBJ, median ms", ms.sorted()[2], "bytes", expected.count)
print("OBJ SHA256", SHA256.hash(data: expected))
try expected.write(to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("grid.obj"))
