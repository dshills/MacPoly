import Foundation
import PolyCore

extension EvaluatedPose {
    /// Where the knob of a face slider is in this pose, after its curves and drivers.
    public func value(of control: FaceControl, on objectID: ObjectID) -> SIMD2<Double> {
        func axis(_ channel: AnimatedChannel, _ rest: Double) -> Double {
            propertyValues[AnimatedPath(objectID.rawValue, channel, element: control.id)] ?? rest
        }
        return control.limited([axis(.faceControlX, control.value.x), axis(.faceControlY, control.value.y)])
    }

    /// Face sliders add to the weight a key already has. Several sliders can move the same key.
    mutating func applyFaceControls(of snapshot: DocumentSnapshot) {
        for object in snapshot.objects.values {
            guard let data = object.kind.meshData, !data.faceControls.isEmpty else { continue }
            var added = [ShapeKeyID: Double]()
            for control in data.faceControls {
                let knob = value(of: control, on: object.id)
                for link in control.links { added[link.shapeKeyID, default: 0] += link.direction.amount(knob) * link.amount }
            }
            for key in data.shapeKeys {
                guard let extra = added[key.id], extra != 0 else { continue }
                shapeKeyWeights[key.id] = key.limited((shapeKeyWeights[key.id] ?? key.weight) + extra)
            }
        }
    }
}
