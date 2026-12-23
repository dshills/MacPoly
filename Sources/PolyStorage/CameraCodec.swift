import Foundation
import PolyCore

/// Camera lenses in `scene.json` and Realistic settings in `render.json`.
extension PackageCodec {
    static func encodeOptics(_ optics: CameraOptics) -> CanonicalJSONValue {
        var value: [String: CanonicalJSONValue] = [
            "sensorHeightMM": .double(optics.sensorHeightMM),
            "fit": .string(optics.fit.rawValue),
            "shiftX": .double(optics.shiftX),
            "shiftY": .double(optics.shiftY)
        ]
        if let focus = optics.focus {
            value["focus"] = .object([
                "enabled": .bool(focus.isEnabled),
                "distance": .double(focus.distance),
                "objectID": focus.objectID.map { .string($0.uuidString) } ?? .null,
                "fStop": .double(focus.fStop),
                "blades": .int64(Int64(focus.blades)),
                "bladeRotationDegrees": .double(focus.bladeRotationDegrees)
            ])
        }
        return .object(value)
    }

    /// Packages without a lens record ignored their sensor width, so it stays at 36 mm.
    static func decodeOptics(_ camera: [String: CanonicalJSONValue], member: String) throws -> CameraOptics {
        guard let stored = camera["optics"], !stored.isNull else { return .standard }
        func fail(_ detail: String) -> StorageError { .schemaValidationFailed(member: member, detail: detail) }
        guard let value = stored.objectValue,
              let width = camera["sensorWidthMM"]?.doubleValue, let height = value["sensorHeightMM"]?.doubleValue,
              let fit = value["fit"]?.stringValue.flatMap(SensorFit.init(rawValue:)),
              let shiftX = value["shiftX"]?.doubleValue, let shiftY = value["shiftY"]?.doubleValue else {
            throw fail("Invalid camera lens.")
        }
        var optics = CameraOptics(sensorWidthMM: width, sensorHeightMM: height, fit: fit, shiftX: shiftX, shiftY: shiftY)
        if let stored = value["focus"], !stored.isNull {
            guard let focus = stored.objectValue, let enabled = focus["enabled"]?.boolValue,
                  let distance = focus["distance"]?.doubleValue, let fStop = focus["fStop"]?.doubleValue,
                  let blades = focus["blades"]?.intValue, let rotation = focus["bladeRotationDegrees"]?.doubleValue else {
                throw fail("Invalid camera focus.")
            }
            var target: ObjectID?
            if let id = focus["objectID"], !id.isNull {
                guard let uuid = id.stringValue.flatMap(UUID.init(uuidString:)) else { throw fail("Invalid focus object.") }
                target = ObjectID(rawValue: uuid)
            }
            optics.focus = CameraFocus(isEnabled: enabled, distance: distance, objectID: target, fStop: fStop,
                                       blades: blades, bladeRotationDegrees: rotation)
        }
        do { try optics.validate() } catch { throw fail(error.localizedDescription) }
        return optics
    }

    static func encodeRealistic(_ settings: PathTracerSettings) -> CanonicalJSONValue {
        .object([
            "samples": .int64(Int64(settings.samplesPerPixel)),
            "bounces": .int64(Int64(settings.maxBounces)),
            "denoise": .bool(settings.enableDenoiser),
            "fStop": .double(settings.apertureFStop),
            "focusDistance": .double(settings.focusDistance),
            "passes": .bool(settings.enableAOVExport),
            "shutter": .double(settings.motionBlurShutter)
        ])
    }

    static func decodeRealistic(_ stored: CanonicalJSONValue?, member: String) throws -> PathTracerSettings? {
        guard let stored, !stored.isNull else { return nil }
        guard let value = stored.objectValue,
              let samples = value["samples"]?.intValue, (1...4096).contains(samples),
              let bounces = value["bounces"]?.intValue, (1...16).contains(bounces),
              let denoise = value["denoise"]?.boolValue, let passes = value["passes"]?.boolValue,
              let fStop = value["fStop"]?.doubleValue, fStop.isFinite, fStop >= 0,
              let distance = value["focusDistance"]?.doubleValue, distance.isFinite, distance >= 0.05,
              let shutter = value["shutter"]?.doubleValue, (0...1).contains(shutter) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid Realistic settings.")
        }
        return PathTracerSettings(samplesPerPixel: samples, maxBounces: bounces, enableDenoiser: denoise,
                                  apertureFStop: fStop, focusDistance: distance, enableAOVExport: passes,
                                  motionBlurShutter: shutter)
    }
}
