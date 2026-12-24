import Foundation
import PolyCore

/// Camera lenses in the `extras` of a glTF camera. The core camera already has the right field of view.
enum GLBCameraLens {
    private static let key = "macpolyLens"

    static func extras(_ optics: CameraOptics) -> [String: Any]? {
        guard optics != .standard else { return nil }
        var lens: [String: Any] = ["sensorWidthMM": optics.sensorWidthMM, "sensorHeightMM": optics.sensorHeightMM,
                                   "fit": optics.fit.rawValue, "shiftX": optics.shiftX, "shiftY": optics.shiftY]
        if optics.squeeze != 1 { lens["squeeze"] = optics.squeeze }
        if let focus = optics.focus {
            lens["focus"] = ["enabled": focus.isEnabled, "distance": focus.distance, "fStop": focus.fStop,
                             "blades": focus.blades, "bladeRotationDegrees": focus.bladeRotationDegrees] as [String: Any]
        }
        return [key: lens]
    }

    /// Extras are free-form, so anything unexpected leaves the standard lens in place.
    static func optics(_ camera: [String: Any]) -> CameraOptics {
        guard let lens = (camera["extras"] as? [String: Any])?[key] as? [String: Any] else { return .standard }
        func number(_ source: [String: Any], _ name: String) -> Double? { (source[name] as? NSNumber)?.doubleValue }
        guard let width = number(lens, "sensorWidthMM"), let height = number(lens, "sensorHeightMM"),
              let fit = (lens["fit"] as? String).flatMap(SensorFit.init(rawValue:)),
              let x = number(lens, "shiftX"), let y = number(lens, "shiftY") else { return .standard }
        var optics = CameraOptics(sensorWidthMM: width, sensorHeightMM: height, fit: fit, shiftX: x, shiftY: y, squeeze: number(lens, "squeeze") ?? 1)
        if let focus = lens["focus"] as? [String: Any], let distance = number(focus, "distance"), let fStop = number(focus, "fStop") {
            let blades = number(focus, "blades").flatMap { Int(exactly: $0) } ?? 0
            optics.focus = CameraFocus(isEnabled: focus["enabled"] as? Bool ?? true, distance: distance, fStop: fStop,
                                       blades: blades, bladeRotationDegrees: number(focus, "bladeRotationDegrees") ?? 0)
        }
        return (try? optics.validate()) == nil ? .standard : optics
    }
}
