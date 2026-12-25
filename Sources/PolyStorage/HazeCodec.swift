import PolyCore

/// Haze and fog of the air, in the environment of `scene.json`.
extension PackageCodec {
    static func encodeHaze(_ haze: AtmosphereSettings) -> CanonicalJSONValue {
        .object([
            "fogDensity": .double(haze.fogDensity),
            "fogColor": .vec3(haze.fogColor),
            "fogHeightFalloff": .double(haze.fogHeightFalloff),
            "fogBaseHeight": .double(haze.fogBaseHeight),
            "fogStartDistance": .double(haze.fogStartDistance),
            "fogMaxOpacity": .double(haze.fogMaxOpacity)
        ])
    }

    static func decodeHaze(_ stored: CanonicalJSONValue?, member: String) throws -> AtmosphereSettings {
        guard let stored, !stored.isNull else { return AtmosphereSettings() }
        func fail(_ name: String) -> StorageError {
            .schemaValidationFailed(member: member, detail: "Invalid 'environment.atmosphere\(name)'.")
        }
        guard let values = stored.objectValue else { throw fail("") }
        func number(_ name: String, _ range: ClosedRange<Double>) throws -> Double {
            guard let value = values[name]?.doubleValue, range.contains(value) else { throw fail("." + name) }
            return value
        }
        let most = Double.greatestFiniteMagnitude
        guard let color = values["fogColor"] else { throw fail(".fogColor") }
        return AtmosphereSettings(
            fogDensity: try number("fogDensity", 0...most),
            fogColor: try color.asVec3(member: member, path: "$.environment.atmosphere.fogColor"),
            fogHeightFalloff: try number("fogHeightFalloff", 0...most),
            fogBaseHeight: try number("fogBaseHeight", -most...most),
            fogStartDistance: try number("fogStartDistance", 0...most),
            fogMaxOpacity: try number("fogMaxOpacity", 0...1)
        )
    }
}
