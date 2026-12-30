import Foundation
import PolyCore
import PolyEvaluation

extension PathTracerSettings {
    /// The camera's own focus wins unless the caller chose a value for this picture.
    /// Every path-traced picture passes through here, so all callers agree.
    public func focused(by camera: EvaluatedCamera) -> PathTracerSettings {
        guard let focus = camera.optics.focus else { return self }
        var result = self
        if !overridesCameraFStop { result.apertureFStop = focus.isEnabled ? focus.fStop : 0 }
        if !overridesCameraFocusDistance { result.focusDistance = focus.distance }
        return result
    }

    /// The limit in the light of the scene. A picture that is made brighter also makes its stray dots brighter, so the exposure counts.
    func bounceLimit(at exposureStops: Double) -> Float {
        bounceLimit > 0 ? max(Float(bounceLimit * exp2(-exposureStops)), .leastNormalMagnitude) : 0
    }
}
