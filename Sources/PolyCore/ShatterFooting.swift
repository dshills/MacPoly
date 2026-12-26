import Foundation

/// Whether a shattered object can carry itself, and what it takes. `Shatter.footing` finds it out by trying.
public struct ShatterFooting: Hashable, Sendable {
    /// N/m², on the scale of `ShatterGroup.strength`: what was tried.
    public let strength: Double
    /// The same as `strength` when the object stands with it. Otherwise more, and tried as well. Nil when no strength is enough.
    public let enough: Double?

    public init(strength: Double, enough: Double?) { (self.strength, self.enough) = (strength, enough) }

    public var stands: Bool { enough == strength }

    /// Whether the object stands with another strength, as far as this trial tells. Nil when only another trial can tell.
    public func stands(at other: Double) -> Bool? {
        if let enough, other >= enough { return true }
        return stands || other > strength ? nil : false
    }

    /// Two digits, never less than the value.
    public static func rounded(_ value: Double) -> Double {
        guard value > 0, value.isFinite else { return 0 }
        let step = pow(10, floor(log10(value)) - 1)
        return min((value / step).rounded(.up) * step, ShatterGroup.strengthRange.upperBound)
    }

    /// For tools and scripts. Nil when the object stands.
    public var warning: String? {
        guard !stands else { return nil }
        func plain(_ value: Double) -> String { String(format: value < 10 ? "%.2g" : "%.0f", value) }
        return "This can't carry its own weight. With a strength of \(plain(strength)) N/m² it falls apart when it is set down, even if nothing hits it. \(enough.map { "Set the strength to \(plain($0)) or more to let it stand." } ?? "No strength that you can set is enough. Use fewer pieces.")"
    }
}
