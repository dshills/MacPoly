import Foundation

/// Rain or snow over the whole scene. Every drop is worked out from the moment and its number while the picture is drawn, so there is
/// nothing to simulate and nothing to store, and the same frame always shows the same weather.
public struct WeatherSettings: Sendable, Hashable, Codable {
    public enum Kind: String, CaseIterable, Sendable, Hashable, Codable { case rain, snow }

    public static let windSpeeds = 0.0...40.0, scales = 0.001...1_000.0

    public var kind: Kind
    /// From 0, a few drops, to 1, a downpour or a snowstorm.
    public var amount: Double
    /// Meters per second.
    public var windSpeed: Double
    /// Where the wind blows to, in degrees clockwise from -Z as seen from above. 90 is +X.
    public var windDirection: Double
    /// How wet surfaces under the open sky look, from 0 to 1. It never changes a material.
    public var wetness: Double
    /// 1 in a scene of real size. Smaller in a miniature, so that drops do not look like ropes there.
    public var scale: Double

    public init(kind: Kind, amount: Double = 0.55, windSpeed: Double = 2, windDirection: Double = 90, wetness: Double? = nil, scale: Double = 1) {
        self.kind = kind
        self.amount = amount
        self.windSpeed = windSpeed
        self.windDirection = windDirection
        self.wetness = wetness ?? Self.usualWetness(kind, amount: amount)
        self.scale = scale
    }

    /// Rain makes the ground wet, heavy rain more so. Snow leaves it dry.
    public static func usualWetness(_ kind: Kind, amount: Double) -> Double { kind == .rain ? min(1, 0.45 + 0.55 * amount) : 0 }

    public var isValid: Bool {
        (0...1).contains(amount) && Self.windSpeeds.contains(windSpeed) && (0...360).contains(windDirection)
            && (0...1).contains(wetness) && Self.scales.contains(scale)
    }

    /// The horizontal wind in meters per second along x and z.
    public var wind: SIMD2<Double> {
        let angle = windDirection * .pi / 180
        return SIMD2(sin(angle), -cos(angle)) * windSpeed
    }

    var fingerprint: String {
        ([kind.rawValue] + [amount, windSpeed, windDirection, wetness, scale].map { String($0.bitPattern) }).joined(separator: "|")
    }
}

/// The words people use for weather, for tools, scripts and the app alike.
public extension WeatherSettings {
    enum Amount: String, CaseIterable, Sendable {
        case light, medium, heavy
        public var value: Double { switch self { case .light: 0.25; case .medium: 0.55; case .heavy: 0.9 } }
    }

    /// The closest word for this amount.
    var amountWord: Amount { Amount.allCases.min { abs($0.value - amount) < abs($1.value - amount) }! }

    /// A storm is heavy rain in strong wind.
    static let stormWind = 13.0
    var isStorm: Bool { kind == .rain && amount >= 0.8 && windSpeed >= 9 }

    /// The weather in a few words, such as "Heavy rain with strong wind and wet ground".
    var summary: String {
        let wind = windSpeed < 0.5 ? "no wind" : windSpeed < 4 ? "a light wind" : windSpeed < 9 ? "a fresh wind" : "strong wind"
        return "\(amountWord.rawValue.capitalized) \(kind.rawValue) with \(wind)" + (wetness > 0 ? " and wet ground" : "")
    }
}

public extension DocumentSnapshot {
    /// How large weather is in this scene. Drops keep their real size unless everything in it would fit on a table.
    /// `span` is the longest side of the scene in meters.
    static func weatherScale(span: Double) -> Double {
        guard span.isFinite, span > 0, span < 1.2 else { return 1 }
        return max(span / 1.2, WeatherSettings.scales.lowerBound)
    }

    /// One undo step that starts, changes or, with nil, stops the weather. Nil when nothing would change.
    func commandToSet(weather: WeatherSettings?) -> DocumentCommand? {
        guard weather != environment.weather else { return nil }
        var next = environment
        next.weather = weather
        return .updateEnvironment(next)
    }
}
