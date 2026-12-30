// Build four disposable packages with identical object, mesh and material IDs.
// Only one surface control changes. The two cameras frame the same cube.
import Foundation
import PolyCore
import PolyStorage

enum FixtureError: Error { case invalidSetup, changedOnReopen }

var scene = DocumentSnapshot.makeDefault()
guard CommandLine.arguments.count == 2, let a = scene.renderSettings.activeCameraID,
      scene.materials.count == 1, let material = scene.materials.keys.first else {
    throw FixtureError.invalidSetup
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
let b = ObjectID()
for (id, mm) in [(a, 36.0), (b, 72.0)] {
    let optics = CameraOptics(sensorWidthMM: mm, focus: CameraFocus(distance: 1, fStop: 1))
    scene.objects[id] = SceneObject(id: id, name: id == a ? "A" : "B", collectionID: scene.rootCollectionID,
        childOrder: id == a ? 1 : 3, transform: Transform(translation: [0, 0, 4]),
        kind: .camera(CameraData(projection: .perspective(focalLengthMM: mm), optics: optics)))
}
scene.objectOrder.append(b)
scene.collections[scene.rootCollectionID]?.objectIDs.append(b)

for name in ["plain", "glass", "coat", "skin"] {
    var edited = scene
    if name == "glass" { edited.materials[material]?.transmissionFactor = 1 }
    if name == "coat" { edited.materials[material]?.clearcoatFactor = 1 }
    if name == "skin" { edited.materials[material]?.subsurfaceFactor = 1 }
    let url = folder.appendingPathComponent(name + ".macpoly")
    _ = try PackageWriter().write(snapshot: edited, to: url)
    let saved = try PackageReader().read(at: url).snapshot
    guard saved.materials == edited.materials, saved.objects[a] == edited.objects[a],
          saved.objects[b] == edited.objects[b] else { throw FixtureError.changedOnReopen }
}
