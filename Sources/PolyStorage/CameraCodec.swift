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
        if optics.squeeze != 1 { value["squeeze"] = .double(optics.squeeze) }
        if let focus = optics.focus {
            value["focus"] = .object([
                "enabled": .bool(focus.isEnabled),
                "distance": .double(focus.distance),
                "objectID": focus.objectID.map { .string($0.uuidString) } ?? .null,
                "fStop": .double(focus.fStop),
                "point": .array([focus.localPoint.x, focus.localPoint.y, focus.localPoint.z].map { .double($0) }),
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
        if let stored = value["squeeze"] {
            guard let squeeze = stored.doubleValue else { throw fail("Invalid lens squeeze.") }
            optics.squeeze = squeeze
        }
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
            guard let point = focus["point"]?.arrayValue?.compactMap(\.doubleValue), point.count == 3 else { throw fail("Invalid focus point.") }
            optics.focus = CameraFocus(isEnabled: enabled, distance: distance, objectID: target,
                                       localPoint: SIMD3(point[0], point[1], point[2]), fStop: fStop,
                                       blades: blades, bladeRotationDegrees: rotation)
        }
        do { try optics.validate() } catch { throw fail(error.localizedDescription) }
        return optics
    }

    static func encodeViewfinder(_ view: CameraViewfinder) -> CanonicalJSONValue {
        .object([
            "guides": .array(CameraGuide.allCases.filter(view.guides.contains).map { .string($0.rawValue) }),
            "surround": .double(view.surround),
            "backdrops": .array(view.backdrops.map { item in
                var value: [String: CanonicalJSONValue] = [
                    "id": .string(item.id.uuidString), "name": .string(item.name), "opacity": .double(item.opacity),
                    "inFront": .bool(item.isInFront), "fit": .string(item.fit.rawValue), "visible": .bool(item.isVisible),
                    "startFrame": .int64(Int64(item.startFrame))
                ]
                switch item.source {
                case .picture(let id): value["imageID"] = .string(id.uuidString)
                case .movie(let path): value["moviePath"] = .string(path)
                }
                return .object(value)
            })
        ])
    }

    static func decodeViewfinder(_ stored: CanonicalJSONValue?, member: String) throws -> CameraViewfinder {
        guard let stored, !stored.isNull else { return .standard }
        func fail(_ detail: String) -> StorageError { .schemaValidationFailed(member: member, detail: detail) }
        guard let value = stored.objectValue, let surround = value["surround"]?.doubleValue,
              let names = value["guides"]?.arrayValue, let list = value["backdrops"]?.arrayValue else {
            throw fail("Invalid camera view.")
        }
        let guides = try names.map { name in
            guard let guide = name.stringValue.flatMap(CameraGuide.init(rawValue:)) else { throw fail("Unknown camera guide.") }
            return guide
        }
        let backdrops = try list.map { entry -> CameraBackdrop in
            guard let item = entry.objectValue, let id = item["id"]?.stringValue.flatMap(UUID.init(uuidString:)),
                  let name = item["name"]?.stringValue, let opacity = item["opacity"]?.doubleValue,
                  let inFront = item["inFront"]?.boolValue, let fit = item["fit"]?.stringValue.flatMap(CameraBackdrop.Fit.init(rawValue:)),
                  let visible = item["visible"]?.boolValue, let start = item["startFrame"]?.intValue else {
                throw fail("Invalid camera background.")
            }
            let source: CameraBackdrop.Source
            switch (item["imageID"]?.stringValue.flatMap(UUID.init(uuidString:)), item["moviePath"]?.stringValue) {
            case (let image?, nil): source = .picture(ImageID(rawValue: image))
            case (nil, let path?): source = .movie(path: path)
            default: throw fail("Invalid camera background source.")
            }
            return CameraBackdrop(id: id, name: name, source: source, opacity: opacity, isInFront: inFront, fit: fit,
                                  isVisible: visible, startFrame: start)
        }
        let view = CameraViewfinder(guides: Set(guides), surround: surround, backdrops: backdrops)
        do { try view.validate() } catch { throw fail(error.localizedDescription) }
        return view
    }

    static func encodeRealistic(_ settings: PathTracerSettings) -> CanonicalJSONValue {
        var stored: [String: CanonicalJSONValue] = [
            "samples": .int64(Int64(settings.samplesPerPixel)),
            "bounces": .int64(Int64(settings.maxBounces)),
            "denoise": .bool(settings.enableDenoiser),
            "fStop": .double(settings.apertureFStop),
            "focusDistance": .double(settings.focusDistance),
            "passes": .bool(settings.enableAOVExport),
            "shutter": .double(settings.motionBlurShutter)
        ]
        if !settings.sceneGlow { stored["sceneGlow"] = .bool(false) }
        if settings.bounceLimit > 0 { stored["bounceLimit"] = .double(settings.bounceLimit) }
        return .object(stored)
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
        if let glow = value["sceneGlow"], glow.boolValue == nil {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid Realistic scene glow.")
        }
        var limit = 0.0
        if let stored = value["bounceLimit"] {
            guard let number = stored.doubleValue, (0...PathTracerSettings.maxBounceLimit).contains(number) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid Realistic settings.")
            }
            limit = number
        }
        return PathTracerSettings(samplesPerPixel: samples, maxBounces: bounces, enableDenoiser: denoise,
                                  apertureFStop: fStop, focusDistance: distance, enableAOVExport: passes,
                                  motionBlurShutter: shutter, sceneGlow: value["sceneGlow"]?.boolValue ?? true,
                                  bounceLimit: limit)
    }
}
