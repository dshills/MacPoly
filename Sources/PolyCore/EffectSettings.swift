import Foundation
import simd

// The settings of particles, forces and shattering by name. The agent tools and the script commands both read them here,
// so they accept and refuse the same. Angles are in degrees.

public typealias EffectRefusal = VolumeRefusal

public protocol EffectSettingsSource: VolumeSettingsSource {
    func text(_ key: String) throws -> String?
    /// A whole number from 0.
    func seed() throws -> UInt64?
    /// Rows of numbers, each with one of these lengths.
    func rows(_ key: String, _ lengths: ClosedRange<Int>, _ what: String) throws -> [[Double]]?
}

extension DocumentSnapshot {
    /// What particles are measured by: the frames that play, and how many of them there are in a second.
    public var effectFrames: (range: ClosedRange<Int>, fps: Double) {
        if let clip = shownClip { return (shownFrames, clip.preciseFPS) }
        let world = physics?.world ?? PhysicsWorld()
        return (min(world.startFrame, shownFrames.lowerBound)...max(world.startFrame, world.endFrame, shownFrames.upperBound), 24)
    }

    /// The particles of an object as they are now, fresh ones, or those of a starter.
    public func particles(of id: ObjectID, starter: ParticleStarter?) -> ParticleEmitter {
        let old = objects[id]?.particles, (frames, fps) = effectFrames
        if let starter { return starter.settings(scale: emitterScale(of: id), frames: frames, fps: fps, keeping: old) }
        return old ?? ParticleEmitter(startFrame: frames.lowerBound, endFrame: min(frames.upperBound, frames.lowerBound + ParticleEmitter.maximumFrames - 1))
    }
}

extension ParticleEmitter {
    /// These particles with the settings that are named. `object` and `collection` find what the particles look like.
    /// The project checks the values when they arrive.
    public func applying(_ s: some EffectSettingsSource, object: (String) throws -> ObjectID, collection: (String) throws -> CollectionID) throws -> ParticleEmitter {
        var p = self
        p.look = try Self.look(s, object: object, collection: collection) ?? p.look
        p.isEnabled = try s.flag("enabled") ?? p.isEnabled
        p.showsEmitter = try s.flag("showEmitter") ?? p.showsEmitter
        p.origin = try s.choice("origin", Origin.self) ?? p.origin
        p.startFrame = try s.whole("startFrame") ?? p.startFrame
        p.endFrame = try s.whole("endFrame") ?? p.endFrame
        p.rate = try s.number("rate") ?? p.rate
        p.burst = try s.whole("burst") ?? p.burst
        for (key, path, unit) in [("speed", \ParticleEmitter.speed, 1.0), ("life", \.life, 1), ("size", \.size, 1), ("turn", \.turn, .pi / 180)] {
            if let value = try s.number(key) { p[keyPath: path].value = value * unit }
            if let value = try s.number("\(key)Variation") { p[keyPath: path].variation = value }
        }
        if let degrees = try s.number("spreadDegrees") { p.spread = degrees == 180 ? .pi : degrees * .pi / 180 }
        p.inherit = try s.number("inherit") ?? p.inherit
        p.gravity = try s.number("gravity") ?? p.gravity
        p.drag = try s.number("drag") ?? p.drag
        p.hit = try s.choice("hit", Hit.self) ?? p.hit
        p.bounce = try s.number("bounce") ?? p.bounce
        p.friction = try s.number("friction") ?? p.friction
        if let rows = try s.rows("sizeOverLife", 2...2, "life and factor for each point") { p.sizeOverLife = rows.map { SIMD2($0[0], $0[1]) } }
        if let rows = try s.rows("colorOverLife", 4...5, "life, red, green, blue and alpha for each point") {
            p.colorOverLife = rows.map { .init(position: $0[0], color: SIMD4($0[1], $0[2], $0[3], $0.count == 5 ? $0[4] : 1)) }
        }
        p.seed = try s.seed() ?? p.seed
        p.substeps = try s.whole("substeps") ?? p.substeps
        return p
    }

    private static func look(_ s: some EffectSettingsSource, object: (String) throws -> ObjectID, collection: (String) throws -> CollectionID) throws -> Look? {
        guard ["look", "lookObjects", "lookCollection"].filter(s.has).count < 2 else { throw EffectRefusal("Use one of look, lookObjects and lookCollection.") }
        if let look = try s.text("look") {
            guard look == "ball" else { throw EffectRefusal("look can be ball. For copies of objects use lookObjects or lookCollection.") }
            return .ball
        }
        if let names = try s.texts("lookObjects") {
            var ids = [ObjectID]()
            for name in names {
                let id = try object(name)
                if !ids.contains(id) { ids.append(id) }
            }
            return .objects(ids)
        }
        return try s.text("lookCollection").map { .collection(try collection($0)) }
    }
}

extension ForceField {
    /// This force with the settings that are named. A radius of 0 or null reaches everywhere.
    public func applying(_ s: some EffectSettingsSource) throws -> ForceField {
        var f = self
        f.strength = try s.number("strength") ?? f.strength
        if s.isNull("radius") { f.radius = nil } else if let radius = try s.number("radius") { f.radius = radius == 0 ? nil : radius }
        f.falloff = try s.number("falloff") ?? f.falloff
        if f.kind != .turbulence, let stray = ["swirlSize", "seed"].first(where: s.has) { throw EffectRefusal("'\(stray)' is for turbulence.") }
        f.scale = try s.number("swirlSize") ?? f.scale
        f.seed = try s.seed() ?? f.seed
        if let names = try s.texts("affects") {
            let targets = names.compactMap(Target.init)
            guard targets.count == names.count else { throw EffectRefusal("'affects' takes \(Target.allCases.map(\.rawValue).joined(separator: ", ")).") }
            f.affects = Set(targets)
        }
        return f
    }
}

/// How an object is shattered. `Shatter` in PolyEvaluation does it.
public struct ShatterSettings: Hashable, Sendable {
    /// From 2 to 500.
    public var pieces: Int
    public var seed: UInt64
    /// World space. Pieces get smaller toward this point. Nil breaks evenly.
    public var focus: SIMD3<Double>?
    /// From 0, even, to 1, most of the pieces at the focus.
    public var focusStrength: Double
    /// For the broken faces. Nil makes a new material.
    public var insideMaterial: MaterialID?
    /// Holds the pieces together until something hits them.
    public var holds: Bool
    /// N/m². See `ShatterGroup.strength`. Whoever sets it gets exactly that.
    public var strength: Double { didSet { standsByItself = false } }
    /// Nobody chose the strength, so an object that needs more than usual to carry its own weight gets more.
    public private(set) var standsByItself: Bool
    /// Kilograms of all pieces together. Nil keeps a mass that someone gave the object, or else weighs it by its size.
    public var mass: Double?

    public init(pieces: Int = 20, seed: UInt64 = 1, focus: SIMD3<Double>? = nil, focusStrength: Double = 0.7, insideMaterial: MaterialID? = nil,
                holds: Bool = true, strength: Double? = nil, mass: Double? = nil) {
        self.pieces = pieces
        self.seed = seed
        self.focus = focus
        self.focusStrength = focusStrength
        self.insideMaterial = insideMaterial
        self.holds = holds
        self.strength = strength ?? ShatterGroup.defaultStrength
        standsByItself = strength == nil
        self.mass = mass
    }

    /// Default settings with those that are named. `material` finds the one for the broken faces.
    public init(_ s: some EffectSettingsSource, material: (String) throws -> MaterialID) throws {
        // An assignment inside this initializer can bypass strength's didSet.
        self.init(strength: try s.number("strength"))
        pieces = try s.whole("pieces") ?? pieces
        guard ShatterGroup.pieceRange.contains(pieces) else { throw EffectRefusal("Choose from 2 to 500 pieces.") }
        seed = try s.seed() ?? seed
        focus = try s.vector("focus")
        focusStrength = try s.number("focusStrength") ?? focusStrength
        guard (0...1).contains(focusStrength) else { throw EffectRefusal("focusStrength must be from 0 to 1.") }
        insideMaterial = try s.text("insideMaterial").map(material)
        holds = try s.flag("hold") ?? holds
        guard ShatterGroup.strengthRange.contains(strength) else { throw EffectRefusal("Strength must be from 0 to 1,000,000,000,000 N/m².") }
        mass = try s.number("mass")
        if let mass, !ObjectPhysics.massRange.contains(mass) { throw EffectRefusal("Mass must be from 0.0001 to 1,000,000,000 kg.") }
    }
}
