import Foundation
import PolyCore
import PolyEvaluation

func stage(_ s: DocumentSnapshot) -> [DocumentCommand] {
  var cmds = [DocumentCommand]()
  let illuminants: [(String, SIMD3<Double>, Double, Double, Double)]
  illuminants = [
    ("02  Bounce", [0.0, 0.27, 0.76], 4.7, 0.42, 0.27),
    ("05  Catch", [0.0, 0.25, 0.88], 1.15, 0.115, 0.065),
  ]
  for (name, pos, pow, w, h) in illuminants {
    let obj = s.objects.values.first { $0.name == name }!
    var light = obj.kind.lightData!
    light.intensity = pow
    light.kind = .area(width: w, height: h)
    cmds.append(
      .setTransform(
        objectID: obj.id,
        transform: CameraMath.cameraWorldTransform(eye: pos, target: [0, 0.008, 0.060])))
    cmds.append(.updateLight(objectID: obj.id, light: light))
  }
  return cmds
}
