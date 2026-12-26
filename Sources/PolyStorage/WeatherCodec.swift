import PolyCore

/// Rain and snow, in the environment of `scene.json`.
extension PackageCodec {
    static func encodeWeather(_ weather: WeatherSettings) -> CanonicalJSONValue {
        .object([
            "kind": .string(weather.kind.rawValue), "amount": .double(weather.amount), "windSpeed": .double(weather.windSpeed),
            "windDirection": .double(weather.windDirection), "wetness": .double(weather.wetness), "scale": .double(weather.scale)
        ])
    }

    static func decodeWeather(_ stored: CanonicalJSONValue?, member: String) throws -> WeatherSettings? {
        guard let stored, !stored.isNull else { return nil }
        func fail(_ name: String) -> StorageError { .schemaValidationFailed(member: member, detail: "Invalid 'environment.weather\(name)'.") }
        guard let values = stored.objectValue else { throw fail("") }
        guard let kind = values["kind"]?.stringValue.flatMap(WeatherSettings.Kind.init) else { throw fail(".kind") }
        func number(_ name: String) throws -> Double {
            guard let value = values[name]?.doubleValue else { throw fail("." + name) }
            return value
        }
        let weather = WeatherSettings(kind: kind, amount: try number("amount"), windSpeed: try number("windSpeed"),
                                      windDirection: try number("windDirection"), wetness: try number("wetness"), scale: try number("scale"))
        guard weather.isValid else { throw fail("") }
        return weather
    }
}
