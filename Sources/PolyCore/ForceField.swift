import Foundation

/// A force that an empty object puts into the scene around it. The object's place and turn aim it, its scale does not count.
public struct ForceField: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// Air that blows along the object's −Z axis, the way lights and cameras point.
        case wind
        /// Air that turns about the object's Y axis, counterclockwise seen from above.
        case vortex
        /// Pulls toward the object. A negative strength pushes away.
        case attraction
        /// Air that swirls irregularly and changes over time.
        case turbulence
    }

    public enum Target: String, Codable, CaseIterable, Sendable, Comparable {
        case particles, rigid, cloth, soft

        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    public var kind: Kind
    /// Wind, vortex and turbulence: metres per second of moving air. Attraction: metres per second squared.
    public var strength: Double
    /// Metres. Nothing is felt further away. Nil has no end.
    public var radius: Double?
    /// How the force fades toward the radius: `(1 − distance / radius)` to this power. 0 is even all the way.
    /// It has no effect without a radius.
    public var falloff: Double
    /// Turbulence only: metres across one swirl.
    public var scale: Double
    /// Turbulence only.
    public var seed: UInt64
    public var affects: Set<Target>

    public init(kind: Kind = .wind, strength: Double = 5, radius: Double? = nil, falloff: Double = 1, scale: Double = 1, seed: UInt64 = 1,
                affects: Set<Target> = Set(Target.allCases)) {
        self.kind = kind
        self.strength = strength
        self.radius = radius
        self.falloff = falloff
        self.scale = scale
        self.seed = seed
        self.affects = affects
    }

    private enum CodingKeys: String, CodingKey { case kind, strength, radius, falloff, scale, seed, affects }

    /// A set has no order of its own, and the same field must always give the same bytes.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(strength, forKey: .strength)
        try c.encodeIfPresent(radius, forKey: .radius)
        try c.encode(falloff, forKey: .falloff)
        try c.encode(scale, forKey: .scale)
        try c.encode(seed, forKey: .seed)
        try c.encode(affects.sorted(), forKey: .affects)
    }

    func validate(owner: SceneObject) throws {
        func fail(_ message: String) -> PolyCoreError { .invalidOperation("Force ‘\(owner.name)’: " + message) }
        guard case .empty = owner.kind else { throw fail("A force field needs an empty object. Add a Force instead.") }
        guard (-10_000...10_000).contains(strength) else { throw fail("Strength must be from −10,000 to 10,000.") }
        guard (0.001...1_000_000).contains(radius ?? 1) else { throw fail("The radius must be from 0.001 to 1,000,000 m.") }
        guard (0...10).contains(falloff), (0.001...10_000).contains(scale) else {
            throw fail("Falloff must be from 0 to 10, and the size of the swirls from 0.001 to 10,000 m.")
        }
    }
}
