import Foundation
import PolyCore

/// Size, warmth, exposure, reach and group of a light in `scene.json`.
extension PackageCodec {
    static func encodeLightShaping(_ shaping: LightShaping) -> CanonicalJSONValue {
        let mode = switch shaping.reach { case .everything: "everything"; case .only: "only"; case .except: "except" }
        return .object([
            "sourceRadius": .double(shaping.sourceRadius),
            "sunAngleDegrees": .double(shaping.sunAngleDegrees),
            "outline": .string(shaping.outline.rawValue),
            "temperatureKelvin": shaping.temperatureKelvin.map { .double($0) } ?? .null,
            "exposureStops": .double(shaping.exposureStops),
            "reach": .string(mode),
            "reachObjectIDs": .array(shaping.reach.objects.map { .string($0.uuidString) }),
            "group": shaping.group.map { .string($0) } ?? .null
        ])
    }

    static func decodeLightShaping(_ stored: CanonicalJSONValue?, member: String) throws -> LightShaping {
        guard let stored, !stored.isNull else { return .standard }
        func fail(_ detail: String) -> StorageError { .schemaValidationFailed(member: member, detail: detail) }
        guard let value = stored.objectValue,
              let radius = value["sourceRadius"]?.doubleValue, let angle = value["sunAngleDegrees"]?.doubleValue,
              let outline = value["outline"]?.stringValue.flatMap(LightOutline.init(rawValue:)),
              let exposure = value["exposureStops"]?.doubleValue, let mode = value["reach"]?.stringValue,
              let names = value["reachObjectIDs"]?.arrayValue else { throw fail("Invalid light settings.") }
        let ids = try names.map { name -> ObjectID in
            guard let uuid = name.stringValue.flatMap(UUID.init(uuidString:)) else { throw fail("Invalid object in what a light falls on.") }
            return ObjectID(rawValue: uuid)
        }
        let reach: LightReach
        switch mode {
        case "everything" where ids.isEmpty: reach = .everything
        case "only": reach = .only(ids)
        case "except" where !ids.isEmpty: reach = .except(ids)
        default: throw fail("Invalid choice of what a light falls on.")
        }
        var kelvin: Double?
        if let raw = value["temperatureKelvin"], !raw.isNull {
            guard let number = raw.doubleValue else { throw fail("Invalid light temperature.") }
            kelvin = number
        }
        var group: String?
        if let raw = value["group"], !raw.isNull {
            guard let name = raw.stringValue else { throw fail("Invalid light group.") }
            group = name
        }
        let shaping = LightShaping(sourceRadius: radius, sunAngleDegrees: angle, outline: outline, temperatureKelvin: kelvin,
                                   exposureStops: exposure, reach: reach, group: group)
        do { try shaping.validate() } catch { throw fail(error.localizedDescription) }
        return shaping
    }
}
