/// A named quality for Realistic pictures: passes, light bounces and grain clean-up. The lens and saved layers stay as they are.
public struct RealisticPreset: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var passes: Int
    public var bounces: Int
    public var cleansGrain: Bool
    public var id: String { name }

    public init(name: String, passes: Int, bounces: Int, cleansGrain: Bool = true) {
        (self.name, self.passes, self.bounces, self.cleansGrain) = (name, passes, bounces, cleansGrain)
    }

    public init(name: String, from settings: PathTracerSettings) {
        self.init(name: name, passes: settings.samplesPerPixel, bounces: settings.maxBounces, cleansGrain: settings.enableDenoiser)
    }

    /// Draft is what a new project starts with.
    public static let builtIn = [
        RealisticPreset(name: "Draft", passes: 32, bounces: 6),
        RealisticPreset(name: "Good", passes: 96, bounces: 8),
        RealisticPreset(name: "Final", passes: 256, bounces: 12)
    ]

    public func matches(_ settings: PathTracerSettings) -> Bool {
        settings.samplesPerPixel == passes && settings.maxBounces == bounces && settings.enableDenoiser == cleansGrain
    }

    /// The level to show for these settings: the one chosen by name while it still fits, else the first that does.
    /// Two levels can hold the same settings.
    public static func shown(for settings: PathTracerSettings, in levels: [RealisticPreset], chosen: String) -> RealisticPreset? {
        let fitting = levels.filter { $0.matches(settings) }
        return fitting.first { $0.name == chosen } ?? fitting.first
    }

    public func applied(to settings: PathTracerSettings) -> PathTracerSettings {
        var result = settings
        result.samplesPerPixel = passes
        result.maxBounces = bounces
        result.enableDenoiser = cleansGrain
        return result
    }
}
