import PolyCore
import PolyEvaluation

extension PathTracerSettings {
    /// The camera's own focus wins unless the caller chose one for this picture.
    /// Every path-traced picture passes through here, so all callers agree.
    func focused(by camera: EvaluatedCamera) -> PathTracerSettings {
        guard !overridesCameraFocus, let focus = camera.optics.focus else { return self }
        var result = self
        result.apertureFStop = focus.isEnabled ? focus.fStop : 0
        result.focusDistance = focus.distance
        return result
    }
}
