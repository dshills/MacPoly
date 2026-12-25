import Foundation
import PolyCore
import simd

extension EvaluatedPose {
    /// Where the knob of a face slider is in this pose, after its curves and drivers.
    public func value(of control: FaceControl, on objectID: ObjectID) -> SIMD2<Double> {
        func axis(_ channel: AnimatedChannel, _ rest: Double) -> Double {
            propertyValues[AnimatedPath(objectID.rawValue, channel, element: control.id)] ?? rest
        }
        return control.limited([axis(.faceControlX, control.value.x), axis(.faceControlY, control.value.y)])
    }

    /// How far an object that blinks by itself has closed its eyes at this time, from 0 to 1.
    public func blinkAmount(of objectID: ObjectID, in snapshot: DocumentSnapshot) -> Double {
        guard let clip = clipID.flatMap({ snapshot.clips[$0] }) else {
            // Playback loops through these frames, and the eyes are open where the loop joins up.
            let frames = snapshot.framesWithoutClip, length = Double(frames.count) / 24
            let time = (TimeClock.ticksToSeconds(evaluatedTick) - Double(frames.lowerBound) / 24).truncatingRemainder(dividingBy: length)
            return Blinking.amount(at: time < 0 ? time + length : time, length: length, fps: 24, owner: objectID.rawValue)
        }
        return Blinking.amount(at: TimeClock.ticksToSeconds(evaluatedTick - clip.startTick), length: clip.blinkLength,
                               fps: clip.preciseFPS, owner: objectID.rawValue)
    }

    /// Face sliders and automatic blinking add to the weight a key already has. Several sliders can move the same key.
    mutating func applyFaceControls(of snapshot: DocumentSnapshot) {
        for object in snapshot.objects.values {
            guard let data = object.kind.meshData, !data.faceControls.isEmpty || data.blinking != nil else { continue }
            var added = [ShapeKeyID: Double]()
            for control in data.faceControls {
                let knob = value(of: control, on: object.id)
                for link in control.links { added[link.shapeKeyID, default: 0] += link.direction.amount(knob) * link.amount }
            }
            if let blinking = data.blinking {
                let closed = blinkAmount(of: object.id, in: snapshot)
                for id in blinking.keys { added[id, default: 0] += closed * (data.shapeKeys.key(id)?.range.upperBound ?? 1) }
            }
            for key in data.shapeKeys {
                // A slider at rest still names its keys, so that a bake holds them on every frame.
                guard let extra = added[key.id] else { continue }
                let own = shapeKeyWeights[key.id] ?? key.weight
                ownShapeWeights[key.id] = own
                shapeKeyWeights[key.id] = key.limited(own + extra)
            }
        }
    }
}

public extension EvaluatedSkeleton {
    /// Carries a point of a bound mesh, given in world space at rest, along with one bone.
    func carrier(of joint: JointID) -> simd_double4x4? {
        guard let world = jointWorldMatrices[joint], let inverse = jointInverseBindMatrices[joint] else { return nil }
        return world * inverse
    }
}
