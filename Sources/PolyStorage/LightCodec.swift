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
            "group": shaping.group.map { .string($0) } ?? .null,
            "pattern": encodeLightPattern(shaping.pattern)
        ])
    }

    private static func encodeLightPattern(_ pattern: LightPattern?) -> CanonicalJSONValue {
        switch pattern {
        case nil: .null
        case .picture(let id): .object(["pictureID": .string(id.uuidString)])
        case .profile(let profile): .object([
            "name": .string(profile.name), "columns": .int64(Int64(profile.columns)), "levels": .string(profile.packed.base64EncodedString())
        ])
        }
    }

    private static func decodeLightPattern(_ stored: CanonicalJSONValue?) throws -> LightPattern? {
        guard let stored, !stored.isNull else { return nil }
        if let uuid = stored.objectValue?["pictureID"]?.stringValue.flatMap(UUID.init(uuidString:)) { return .picture(ImageID(rawValue: uuid)) }
        guard let value = stored.objectValue, let name = value["name"]?.stringValue, let columns = value["columns"]?.intValue,
              let levels = value["levels"]?.stringValue.flatMap({ Data(base64Encoded: $0) }) else {
            throw PolyCoreError.invalidOperation("Invalid light profile.")
        }
        return .profile(try LightProfile(name: name, columns: columns, packed: levels))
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
        let pattern: LightPattern?
        do { pattern = try decodeLightPattern(value["pattern"]) } catch { throw fail(error.localizedDescription) }
        let shaping = LightShaping(sourceRadius: radius, sunAngleDegrees: angle, outline: outline, temperatureKelvin: kelvin,
                                   exposureStops: exposure, reach: reach, group: group, pattern: pattern)
        do { try shaping.validate() } catch { throw fail(error.localizedDescription) }
        return shaping
    }

    static func encodeSunSky(_ sky: SunSky) -> CanonicalJSONValue {
        var value: [String: CanonicalJSONValue] = [
            "northDegrees": .double(sky.northDegrees), "haze": .double(sky.haze),
            "sunLightID": sky.sunLightID.map { .string($0.uuidString) } ?? .null
        ]
        if sky.starryNight { value["starryNight"] = .bool(true) }
        switch sky.placement {
        case .angles(let elevation, let azimuth):
            value["elevation"] = .double(elevation)
            value["azimuth"] = .double(azimuth)
        case .moment(let moment):
            value["moment"] = .object([
                "latitude": .double(moment.latitude), "longitude": .double(moment.longitude), "utcOffsetHours": .double(moment.utcOffsetHours),
                "year": .int64(Int64(moment.year)), "month": .int64(Int64(moment.month)), "day": .int64(Int64(moment.day)), "hour": .double(moment.hour)
            ])
        }
        return .object(value)
    }

    static func decodeSunSky(_ stored: CanonicalJSONValue?, member: String) throws -> SunSky? {
        guard let stored, !stored.isNull else { return nil }
        func fail(_ detail: String) -> StorageError { .schemaValidationFailed(member: member, detail: detail) }
        guard let value = stored.objectValue, let north = value["northDegrees"]?.doubleValue, let haze = value["haze"]?.doubleValue else {
            throw fail("Invalid sun and sky.")
        }
        let placement: SunSky.Placement
        if let elevation = value["elevation"]?.doubleValue, let azimuth = value["azimuth"]?.doubleValue {
            placement = .angles(elevation: elevation, azimuth: azimuth)
        } else if let m = value["moment"]?.objectValue, let latitude = m["latitude"]?.doubleValue, let longitude = m["longitude"]?.doubleValue,
                  let offset = m["utcOffsetHours"]?.doubleValue, let year = m["year"]?.intValue, let month = m["month"]?.intValue,
                  let day = m["day"]?.intValue, let hour = m["hour"]?.doubleValue {
            placement = .moment(SunMoment(latitude: latitude, longitude: longitude, utcOffsetHours: offset, year: year, month: month, day: day, hour: hour))
        } else {
            throw fail("Invalid place of the sun.")
        }
        var sun: ObjectID?
        if let raw = value["sunLightID"], !raw.isNull {
            guard let uuid = raw.stringValue.flatMap(UUID.init(uuidString:)) else { throw fail("Invalid sun light.") }
            sun = ObjectID(rawValue: uuid)
        }
        var starry = false
        if let raw = value["starryNight"], !raw.isNull {
            guard let on = raw.boolValue else { throw fail("Invalid starry night.") }
            starry = on
        }
        let sky = SunSky(placement: placement, northDegrees: north, haze: haze, sunLightID: sun, starryNight: starry)
        do { try sky.validate() } catch { throw fail(error.localizedDescription) }
        return sky
    }
}
