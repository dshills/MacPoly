import Foundation
import simd

/// Particles that a mesh object gives off. The project stores only these settings: PolyEvaluation solves the
/// particles again whenever they are needed, and gets the same bits every time.
public struct ParticleEmitter: Codable, Hashable, Sendable {
    /// Where on the evaluated mesh particles are born.
    public enum Origin: String, Codable, CaseIterable, Sendable {
        /// Anywhere on the surface, evenly by area.
        case faces
        case points
        /// Anywhere inside. Needs a closed mesh.
        case volume
    }

    /// What a particle looks like. Objects show their own evaluated mesh with their own materials.
    public enum Look: Hashable, Sendable {
        /// A round ball in the material of the emitter's first slot.
        case ball
        /// Each particle picks one of these.
        case objects([ObjectID])
        /// Each particle picks one of the mesh objects in this collection and the collections in it.
        case collection(CollectionID)
    }

    /// What happens when a particle meets a physics obstacle, a solved rigid body or the floor.
    public enum Hit: String, Codable, CaseIterable, Sendable {
        case ignore, bounce, stick, die
    }

    /// Every particle gets its own value from `value × (1 − variation)` to `value × (1 + variation)`.
    public struct Varied: Codable, Hashable, Sendable {
        public var value: Double
        /// From 0, all the same, to 1.
        public var variation: Double

        public init(_ value: Double, variation: Double = 0) {
            self.value = value
            self.variation = variation
        }
    }

    /// Linear RGBA at a moment of a particle's life. Alpha is the opacity.
    public struct ColorStop: Codable, Hashable, Sendable {
        /// From 0 at birth to 1 at the end.
        public var position: Double
        public var color: SIMD4<Double>

        public init(position: Double, color: SIMD4<Double>) {
            self.position = position
            self.color = color
        }
    }

    public var isEnabled: Bool
    /// Whether the emitting mesh itself is drawn as well.
    public var showsEmitter: Bool
    public var origin: Origin
    public var look: Look
    /// Particles are born from the start of the first frame to the end of the last.
    public var startFrame: Int
    public var endFrame: Int
    /// Particles per second.
    public var rate: Double
    /// Particles born at once at the start of the first frame.
    public var burst: Int
    /// Metres per second along the surface normal.
    public var speed: Varied
    /// Seconds.
    public var life: Varied
    /// Metres across the longest side.
    public var size: Varied
    /// Radians per second about an axis of the particle's own. Turning particles also start at a turn of their own.
    public var turn: Varied
    /// Radians away from the normal, from 0, straight out, to π, in every direction.
    public var spread: Double
    /// How much of the surface's own motion a particle keeps.
    public var inherit: Double
    /// Share of the scene's gravity. Negative values rise.
    public var gravity: Double
    /// How quickly a particle takes on the speed of the air, per second. Wind reaches particles only through this.
    public var drag: Double
    /// Speed kept across the surface it hits, from 0 to 1.
    public var bounce: Double
    public var friction: Double
    /// Life from 0 to 1 and a factor on the size, in ascending order. Empty keeps the size.
    public var sizeOverLife: [SIMD2<Double>]
    /// In ascending order. Empty keeps the material's own color.
    public var colorOverLife: [ColorStop]
    public var hit: Hit
    public var seed: UInt64
    /// Steps per frame.
    public var substeps: Int

    public init(isEnabled: Bool = true, showsEmitter: Bool = true, origin: Origin = .faces, look: Look = .ball, startFrame: Int = 0,
                endFrame: Int = 119, rate: Double = 100, burst: Int = 0, speed: Varied = .init(2, variation: 0.2),
                life: Varied = .init(2, variation: 0.2), size: Varied = .init(0.05, variation: 0.2), turn: Varied = .init(0),
                spread: Double = 0.35, inherit: Double = 0, gravity: Double = 1, drag: Double = 0.1, bounce: Double = 0.4,
                friction: Double = 0.3, sizeOverLife: [SIMD2<Double>] = [], colorOverLife: [ColorStop] = [], hit: Hit = .bounce,
                seed: UInt64 = 1, substeps: Int = 2) {
        self.isEnabled = isEnabled
        self.showsEmitter = showsEmitter
        self.origin = origin
        self.look = look
        self.startFrame = startFrame
        self.endFrame = endFrame
        self.rate = rate
        self.burst = burst
        self.speed = speed
        self.life = life
        self.size = size
        self.turn = turn
        self.spread = spread
        self.inherit = inherit
        self.gravity = gravity
        self.drag = drag
        self.bounce = bounce
        self.friction = friction
        self.sizeOverLife = sizeOverLife
        self.colorOverLife = colorOverLife
        self.hit = hit
        self.seed = seed
        self.substeps = substeps
    }

    public static let maximumSources = 64
    public static let maximumStops = 32
    public static let maximumAlive = 100_000
    /// For all emitters of a scene together.
    public static let maximumAliveInScene = 250_000
    public static let maximumFrames = 10_000

    func validate(owner: ObjectID, in snapshot: DocumentSnapshot) throws {
        guard let object = snapshot.objects[owner] else { throw PolyCoreError.objectNotFound(owner) }
        func fail(_ message: String) -> PolyCoreError { .invalidOperation("Particles of ‘\(object.name)’: " + message) }
        func check(_ item: Varied, _ range: ClosedRange<Double>, _ name: String) throws {
            guard range.contains(item.value), (0...1).contains(item.variation) else {
                throw fail("\(name) must be from \(range.lowerBound.formatted()) to \(range.upperBound.formatted()), with a variation from 0 to 1.")
            }
        }
        guard object.kind.meshData != nil else { throw fail("Only a mesh can give off particles. Choose a mesh object.") }
        guard (-1_000_000...1_000_000).contains(startFrame), endFrame >= startFrame, endFrame <= 2_000_000,
              endFrame - startFrame < Self.maximumFrames else {
            throw fail("Choose from 1 to 10,000 frames, with the last one after the first.")
        }
        guard (0...10_000_000).contains(rate), (0...Self.maximumAlive).contains(burst) else {
            throw fail("The rate must be from 0 to 10,000,000 a second, and a burst from 0 to 100,000.")
        }
        try check(speed, 0...10_000, "Speed")
        try check(life, 0.001...100_000, "Life")
        try check(size, 0.00001...10_000, "Size")
        try check(turn, 0...1_000, "Turning")
        guard (0...Double.pi).contains(spread) else { throw fail("The spread goes from 0 to 180 degrees.") }
        guard (-10...10).contains(inherit), (-100...100).contains(gravity), (0...1_000).contains(drag) else {
            throw fail("Check the inherited motion, gravity and air drag.")
        }
        guard (0...1).contains(bounce), (0...10).contains(friction) else {
            throw fail("Bounce must be from 0 to 1 and friction from 0 to 10.")
        }
        guard (1...64).contains(substeps) else { throw fail("Use from 1 to 64 steps per frame.") }
        guard sizeOverLife.count <= Self.maximumStops, colorOverLife.count <= Self.maximumStops,
              zip(sizeOverLife, sizeOverLife.dropFirst()).allSatisfy({ $0.x < $1.x }),
              zip(colorOverLife, colorOverLife.dropFirst()).allSatisfy({ $0.position < $1.position }) else {
            throw fail("A curve over life takes up to 32 points in ascending order.")
        }
        guard sizeOverLife.allSatisfy({ (0...1).contains($0.x) && (0...100).contains($0.y) }) else {
            throw fail("Size over life runs from 0 to 1, with a factor from 0 to 100.")
        }
        guard colorOverLife.allSatisfy({ stop in
            (0...1).contains(stop.position) && (0..<4).allSatisfy { (0...1).contains(stop.color[$0]) }
        }) else { throw fail("Color over life runs from 0 to 1, with channels from 0 to 1.") }
        switch look {
        case .ball: break
        case .objects(let ids):
            guard !ids.isEmpty, ids.count <= Self.maximumSources, Set(ids).count == ids.count else {
                throw fail("Choose from 1 to 64 different objects to show, or use the ball.")
            }
            guard ids.allSatisfy({ snapshot.objects[$0]?.kind.meshData != nil }) else { throw fail("Particles can only look like existing mesh objects.") }
        case .collection(let id):
            guard snapshot.collections[id] != nil else { throw fail("The collection that its particles look like is missing. Choose another.") }
        }
    }

    /// The same settings with copies of the objects it shows.
    func remapping(_ copies: [ObjectID: ObjectID]) -> Self {
        guard case .objects(let ids) = look else { return self }
        var result = self
        result.look = .objects(ids.map { copies[$0] ?? $0 })
        return result
    }
}

extension ParticleEmitter.Look: Codable {
    private enum CodingKeys: String, CodingKey { case kind, objects, collection }
    private enum Kind: String, Codable { case ball, objects, collection }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(Kind.self, forKey: .kind) {
        case .ball: self = .ball
        case .objects: self = .objects(try c.decode([ObjectID].self, forKey: .objects))
        case .collection: self = .collection(try c.decode(CollectionID.self, forKey: .collection))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .ball: try c.encode(Kind.ball, forKey: .kind)
        case .objects(let ids):
            try c.encode(Kind.objects, forKey: .kind)
            try c.encode(ids, forKey: .objects)
        case .collection(let id):
            try c.encode(Kind.collection, forKey: .kind)
            try c.encode(id, forKey: .collection)
        }
    }
}

// MARK: - Particles, force fields and shattered pieces in a document

extension DocumentSnapshot {
    /// Whether the document has particles, force fields or shattered pieces.
    public var usesEffects: Bool {
        !shatterGroups.isEmpty || objects.values.contains { $0.particles != nil || $0.forceField != nil }
    }

    /// The mesh objects that particles look like when they show this collection.
    public func particleSources(in collection: CollectionID, of emitter: ObjectID) -> [ObjectID] {
        objects.values.filter {
            $0.id != emitter && $0.kind.meshData != nil && ($0.collectionID == collection || isCollection($0.collectionID, inside: collection))
        }.map(\.id).sorted()
    }

    public func validateEffects() throws {
        for (id, object) in objects {
            try object.particles?.validate(owner: id, in: self)
            try object.forceField?.validate(owner: object)
            if object.forceField != nil, let volume = object.volume {
                throw PolyCoreError.invalidOperation("‘\(object.name)’ is \(volume.kind.title.lowercased()) and cannot be a force as well. Add a force of its own.")
            }
        }
        try ShatterGroup.validate(shatterGroups, in: self)
    }

    /// Drops references to objects and collections that no longer exist, after every change. When the looks of particles are deleted, `removeLinks` has
    /// dropped and reported them before this. Here go deleted collections, objects that are no longer meshes, and the bonds of shattered pieces.
    mutating func pruneEffects() {
        for (id, object) in objects {
            switch object.particles?.look {
            case .objects(let ids)?:
                let kept = ids.filter { objects[$0]?.kind.meshData != nil }
                if kept.count != ids.count { objects[id]?.particles?.look = kept.isEmpty ? .ball : .objects(kept) }
            case .collection(let collection)? where collections[collection] == nil: objects[id]?.particles?.look = .ball
            default: break
            }
        }
        for index in shatterGroups.indices {
            if let original = shatterGroups[index].original, objects[original] == nil {
                shatterGroups[index].original = nil
                // It says how the original was, and nothing can be put back any more.
                shatterGroups[index].before = nil
            }
            if let target = shatterGroups[index].before?.physics?.fabric.pinTarget, objects[target] == nil {
                shatterGroups[index].before?.physics?.fabric.pinTarget = nil
            }
            shatterGroups[index].bonds.removeAll { objects[$0.a]?.kind.meshData == nil || objects[$0.b]?.kind.meshData == nil }
        }
        shatterGroups.removeAll { $0.bonds.isEmpty }
    }
}
