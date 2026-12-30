import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

func rig(_ scene: DocumentSnapshot) -> [DocumentCommand] {
  let spec: [(String, SIMD3<Double>, Double, Double, Double)]
  spec = [
    ("04  Edge", [0.54, 0.39, -0.21], 1.35, 0.59, 0.72),
    ("03  Rim", [0.21, 0.59, -0.35], 1.67, 0.44, 0.68),
    ("02  Bounce", [0.26, 0.16, 0.76], 5.3, 0.55, 0.52),
    ("01  Softbox", [-0.56, 0.28, 0.35], 3.62, 0.39, 0.74),
  ]
  var edits = [DocumentCommand]()
  var fabric = scene.materials.values.first { $0.name == "Cotton" }!
  fabric.surfacePattern = .knittedFabric
  fabric.patternScale = 86
  fabric.baseColorFactor = [0.02, 0.025, 0.084, 1]
  edits.append(.updateMaterial(material: fabric))
  for (name, pos, watts, w, h) in spec {
    let o = scene.objects.values.first { $0.name == name }!
    var lamp = o.kind.lightData!
    lamp.intensity = watts
    lamp.kind = .area(width: w, height: h)
    edits.append(
      .setTransform(
        objectID: o.id, transform: CameraMath.cameraWorldTransform(eye: pos, target: [0, 0, 0.025]))
    )
    edits.append(.updateLight(objectID: o.id, light: lamp))
  }
  return edits
}
