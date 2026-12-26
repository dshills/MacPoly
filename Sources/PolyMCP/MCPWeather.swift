import Foundation
import PolyCore
import PolyEvaluation

/// Rain, snow and storms from one word.
extension MCPToolRegistry {
    static let weatherSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        func wordOrNumber(_ words: [String], _ text: String) -> JSONValue {
            .object(["anyOf": .array([.object(["type": .string("string"), "enum": .array(words.map(JSONValue.string))]), .object(["type": .string("number")])]),
                     "description": .string(text)])
        }
        return [
            MCPToolSchema(name: "weather",
                description: "Make it rain or snow over the whole scene, in the live view, pictures and movies. Only kind is needed. It stays outside of roofs and windows, follows the camera, and rain leaves the street wet and shiny. Call it again to change the weather, or with stop to end it. Nothing has to be simulated.",
                inputSchema: S.object(properties: [
                    "kind": S.string("rain, snow, or storm for heavy rain in strong wind. stop brings back fair weather. inspect only reports it.", enumValues: ["rain", "snow", "storm", "stop", "inspect"]),
                    "amount": wordOrNumber(WeatherSettings.Amount.allCases.map(\.rawValue), "How much falls: light, medium, heavy, or a number from 0 to 1. The default is medium."),
                    "wind": wordOrNumber(windWords.map(\.word), "How strong the wind is: none, light, fresh, strong, or meters per second from 0 to 40. The default is light."),
                    "windDirection": wordOrNumber(["left", "right", "toward", "away"], "Where the wind blows to, as the camera sees it, or degrees clockwise from -Z seen from above, 0 to 360. The default is right."),
                    "wetGround": S.boolean("Darker, shinier ground with puddles wherever rain gets to. On for rain. No material is changed."),
                    "sceneScale": S.number("How large the scene is built. 1 is real size, 0.1 a model a tenth as large. Chosen from the scene when left out.")
                ], required: ["kind"]))
        ]
    }()

    private static let windWords: [(word: String, speed: Double)] = [("none", 0), ("light", 2), ("fresh", 6), ("strong", WeatherSettings.stormWind)]

    func handleWeather(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func fail(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_WEATHER", message: message) }
        let known: Set = ["kind", "amount", "wind", "windDirection", "wetGround", "sceneScale"]
        if let other = args.keys.filter({ !known.contains($0) }).sorted().first {
            throw fail("There is no setting '\(other)'. Choose from \(known.sorted().joined(separator: ", ")).")
        }
        /// A word from the list, or a number in the range.
        func value(_ key: String, _ words: [(String, Double)], in range: ClosedRange<Double>) throws -> Double? {
            guard let raw = args[key] else { return nil }
            if let word = raw.stringValue?.lowercased(), let known = words.first(where: { $0.0 == word }) { return known.1 }
            guard let number = raw.doubleValue, range.contains(number) else {
                let choices = words.isEmpty ? "" : words.map(\.0).joined(separator: ", ") + ", or "
                throw fail("Give '\(key)' as \(choices)a number from \(range.lowerBound.formatted(.number.locale(Locale(identifier: "en_US")).grouping(.never))) to \(Int(range.upperBound)).")
            }
            return number
        }

        let snapshot = await host.readSnapshot(), old = snapshot.environment.weather
        let word = try requireString("kind", in: args)
        switch word {
        case "inspect": return .json(Self.weatherReport(old))
        case "stop":
            if let command = snapshot.commandToSet(weather: nil) { _ = try await host.applyCommand(command, label: "Stop the Weather") }
            return .json(Self.weatherReport(nil))
        case "rain", "snow", "storm": break
        default: throw fail("Choose rain, snow, storm, stop or inspect as the kind.")
        }
        let kind: WeatherSettings.Kind = word == "snow" ? .snow : .rain
        let amount = try value("amount", WeatherSettings.Amount.allCases.map { ($0.rawValue, $0.value) }, in: 0...1)
        let wind = try value("wind", Self.windWords.map { ($0.word, $0.speed) }, in: WeatherSettings.windSpeeds)
        let scale = try value("sceneScale", [], in: WeatherSettings.scales)
        if let raw = args["wetGround"], raw.boolValue == nil { throw fail("Give 'wetGround' as true or false.") }

        // What this call leaves out stays as it was.
        var next = old ?? WeatherSettings(kind: kind)
        let wasUsual = next.wetness == WeatherSettings.usualWetness(next.kind, amount: next.amount)
        if word == "storm" {
            next.amount = 0.95
            next.windSpeed = Self.windWords.last!.speed
        } else if old?.isStorm == true {
            // Asking for rain or snow after a storm means the storm is over.
            (next.amount, next.windSpeed) = (WeatherSettings.Amount.medium.value, 2)
        }
        let turned = next.kind != kind
        next.kind = kind
        if let amount { next.amount = amount }
        if let wind { next.windSpeed = wind }
        if let wet = args["wetGround"]?.boolValue {
            next.wetness = wet ? WeatherSettings.usualWetness(.rain, amount: next.amount) : 0
        } else if turned || wasUsual {
            next.wetness = WeatherSettings.usualWetness(kind, amount: next.amount)
        }
        if old == nil || args["windDirection"]?.stringValue != nil {
            // The view of the camera, and the size of what is there.
            let packet = SceneEvaluator().evaluate(snapshot: snapshot), ahead = packet.activeCamera.forward
            let heading = hypot(ahead.x, ahead.z) > 1e-6 ? atan2(ahead.x, -ahead.z) * 180 / .pi : 0
            func turn(_ by: Double) -> Double { ((heading + by).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) }
            next.windDirection = try value("windDirection", [("left", turn(270)), ("right", turn(90)), ("toward", turn(180)), ("away", turn(0))], in: 0...360) ?? turn(90)
            if old == nil, packet.sceneBounds.isValid { next.scale = DocumentSnapshot.weatherScale(span: (packet.sceneBounds.max - packet.sceneBounds.min).max()) }
        } else if let degrees = try value("windDirection", [], in: 0...360) {
            next.windDirection = degrees
        }
        if let scale { next.scale = scale }
        if let command = snapshot.commandToSet(weather: next) {
            _ = try await host.applyCommand(command, label: old == nil ? (word == "storm" ? "Start a Storm" : kind == .rain ? "Make It Rain" : "Make It Snow") : "Change the Weather")
        }
        return .json(Self.weatherReport(next))
    }

    private static func weatherReport(_ weather: WeatherSettings?) -> JSONValue {
        guard let weather else {
            return .object(["weather": .string("fair"), "message": .string("The weather is fair. Call weather with rain, snow or storm to change that.")])
        }
        return .object([
            "weather": .string(weather.isStorm ? "storm" : weather.kind.rawValue), "amount": .double(weather.amount), "wind": .double(weather.windSpeed),
            "windDirection": .double(weather.windDirection), "wetGround": .bool(weather.wetness > 0), "sceneScale": .double(weather.scale),
            "message": .string("\(weather.summary). To change it, call weather again with amount, wind, windDirection or wetGround; stop ends it.")
        ])
    }
}
