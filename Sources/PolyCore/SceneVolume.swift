import Foundation
import simd

/// Smoke, fire or fog in a box around an object. The object itself stays an Empty, so files keep their object kinds.
public struct SceneVolume: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case smoke, fire, fog }

    public var kind: Kind
    /// Sides of the box in metres, centred on the object, before its scale.
    public var size: SIMD3<Double>
    public var look: VolumeLook
    /// How smoke and fire move. Nil for fog.
    public var simulation: GasSettings?
    /// The shape of fog. Nil for smoke and fire.
    public var fog: FogShape?

    /// The box of a new volume. Smoke and fire that swirl need more room at the sides than fog, or they touch them within a few seconds.
    public static func defaultSize(for kind: Kind) -> SIMD3<Double> { kind == .fog ? [2, 3, 2] : [2.5, 3, 2.5] }

    public init(kind: Kind, size: SIMD3<Double>? = nil, look: VolumeLook? = nil, simulation: GasSettings? = nil, fog: FogShape? = nil) {
        self.kind = kind
        self.size = size ?? Self.defaultSize(for: kind)
        self.look = look ?? VolumeLook(for: kind)
        self.simulation = kind == .fog ? nil : simulation ?? GasSettings(for: kind)
        self.fog = kind == .fog ? fog ?? FogShape() : nil
    }

    public static let sizeRange = 0.1...100.0
    public static let maximumCells = 2_097_152
    public static let maximumSide = 256
    public static let maximumFrames = 2_000
    public static let maximumSources = 16
    /// How many volumes one picture shows.
    public static let maximumVisible = 8

    /// Cells along each side of the box. Nil for fog.
    public var dimensions: SIMD3<Int32>? { simulation?.dimensions(for: size) }
    public var needsBake: Bool { simulation != nil }
    /// Smoke, fire, and fog in the shape of a mesh are stored cell by cell.
    public var holdsCells: Bool { simulation != nil || fog?.isShaped == true }

    func validate(owner: ObjectID, in snapshot: DocumentSnapshot) throws {
        let name = snapshot.objects[owner]?.name ?? "?"
        func fail(_ message: String) -> PolyCoreError { .invalidOperation("‘\(name)’: " + message) }
        guard case .empty? = snapshot.objects[owner]?.kind else { throw fail("Only an empty object can hold smoke, fire or fog.") }
        guard (0..<3).allSatisfy({ Self.sizeRange.contains(size[$0]) }) else { throw fail("Each side of the box is from 0.1 to 100 metres long.") }
        guard (simulation == nil) == (kind == .fog), (fog == nil) == (kind != .fog) else {
            throw fail("Smoke and fire need simulation settings, and fog needs a fog shape.")
        }
        if let problem = look.problem ?? simulation?.problem(owner: owner, size: size) ?? fog?.problem { throw fail(problem) }
    }
}

/// What a volume looks like. Changing it never needs a new bake.
public struct VolumeLook: Codable, Hashable, Sendable {
    /// Light removed per metre where the baked density is 1. For fog, everywhere inside the box.
    public var density: Double
    /// The share of removed light that scatters on, in linear red, green and blue from 0 to 1. The rest is absorbed.
    public var color: SIMD3<Double>
    /// Where light scatters to: 1 goes straight on, 0 goes everywhere, -1 goes back.
    public var anisotropy: Double
    /// Brightness of the flames. 0 is dark.
    public var glow: Double
    /// Colour of the hottest flames, in kelvin.
    public var temperature: Double
    /// Fine tongues that are added to flames when they are drawn, from 0 to 1. 0 shows only what was solved.
    public var flameDetail: Double
    /// How strongly flames light what is around them, where 1 looks natural. Real flames are far brighter than a picture can show, so this is
    /// more than what they are drawn with. At 0 the quick views leave their surroundings alone, and Realistic rendering uses the light as drawn.
    public var firelight: Double

    public init(density: Double = 6, color: SIMD3<Double> = [0.8, 0.8, 0.8], anisotropy: Double = 0.2, glow: Double = 0, temperature: Double = 1_900,
                flameDetail: Double = 0.55, firelight: Double = 0) {
        self.density = density
        self.color = color
        self.anisotropy = anisotropy
        self.glow = glow
        self.temperature = temperature
        self.flameDetail = flameDetail
        self.firelight = firelight
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(density: try c.decode(Double.self, forKey: .density), color: try c.decode(SIMD3<Double>.self, forKey: .color),
                  anisotropy: try c.decode(Double.self, forKey: .anisotropy), glow: try c.decode(Double.self, forKey: .glow),
                  temperature: try c.decode(Double.self, forKey: .temperature))
        // Added later, so a file may not have it.
        flameDetail = try c.decodeIfPresent(Double.self, forKey: .flameDetail) ?? flameDetail
        // Fire from before it stays as it was drawn then.
        firelight = try c.decodeIfPresent(Double.self, forKey: .firelight) ?? 0
    }

    private enum CodingKeys: String, CodingKey { case density, color, anisotropy, glow, temperature, flameDetail, firelight }

    /// Volumes without firelight keep the bytes they always had, so that older versions still open them.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(density, forKey: .density)
        try c.encode(color, forKey: .color)
        try c.encode(anisotropy, forKey: .anisotropy)
        try c.encode(glow, forKey: .glow)
        try c.encode(temperature, forKey: .temperature)
        try c.encode(flameDetail, forKey: .flameDetail)
        if firelight != 0 { try c.encode(firelight, forKey: .firelight) }
    }

    public init(for kind: SceneVolume.Kind) {
        switch kind {
        case .smoke: self.init()
        case .fire: self.init(density: 4, color: [0.35, 0.35, 0.35], glow: 30, temperature: 2_200, firelight: 1)
        case .fog: self.init(density: 0.15, color: [0.95, 0.95, 0.95], anisotropy: 0.4)
        }
    }

    var problem: String? {
        guard (0...1_000).contains(density) else { return "Choose a density from 0 to 1,000." }
        guard (0..<3).allSatisfy({ (0...1).contains(color[$0]) }) else { return "Each part of the color is from 0 to 1." }
        guard (-0.95...0.95).contains(anisotropy) else { return "Choose a light direction from -0.95 to 0.95." }
        guard (0...10_000).contains(glow), (500...20_000).contains(temperature) else {
            return "Choose a glow from 0 to 10,000 and a temperature from 500 to 20,000 kelvin."
        }
        guard (0...1).contains(flameDetail) else { return "Choose a flame detail from 0 to 1." }
        guard (0...3).contains(firelight) else { return "Choose a firelight from 0 to 3." }
        return nil
    }
}

/// How smoke and fire are solved. Any change needs a new bake.
public struct GasSettings: Codable, Hashable, Sendable {
    public enum Side: String, Codable, CaseIterable, Sendable { case left, right, bottom, top, back, front }

    /// Cells along the longest side of the box. The other sides get cells of about the same size.
    public var cells: Int
    public var startFrame: Int
    public var endFrame: Int
    /// How fast the hottest gas speeds up, in metres per second squared.
    public var buoyancy: Double
    /// How fast smoke of density 1 pulls itself down, in metres per second squared.
    public var weight: Double
    /// Keeps small whirls alive.
    public var swirl: Double
    /// Strength of a random push that changes with `seed`, in metres per second squared.
    public var turbulence: Double
    /// The share of smoke that disappears per second, and of heat that is lost.
    public var fade: Double
    public var cooling: Double
    /// Fuel burnt per second. 0 never burns.
    public var burn: Double
    public var emitters: [GasEmitter]
    public var obstacles: [GasObstacle]
    /// Smoke leaves through open sides and stops at the others. The sides belong to the box and turn with it.
    public var openSides: Set<Side>
    public var seed: UInt32

    public init(cells: Int = 64, startFrame: Int = 0, endFrame: Int = 119, buoyancy: Double = 4, weight: Double = 0.2, swirl: Double = 0.3,
                turbulence: Double = 0.3, fade: Double = 0.1, cooling: Double = 0.4, burn: Double = 0, emitters: [GasEmitter] = [],
                obstacles: [GasObstacle] = [], openSides: Set<Side> = Set(Side.allCases).subtracting([.bottom]), seed: UInt32 = 1) {
        self.cells = cells
        self.startFrame = startFrame
        self.endFrame = endFrame
        self.buoyancy = buoyancy
        self.weight = weight
        self.swirl = swirl
        self.turbulence = turbulence
        self.fade = fade
        self.cooling = cooling
        self.burn = burn
        self.emitters = emitters
        self.obstacles = obstacles
        self.openSides = openSides
        self.seed = seed
    }

    public init(for kind: SceneVolume.Kind) {
        // Calmer smoke rises as a straight column, and wilder smoke fills its box within seconds. Saved objects carry their own values.
        self.init(swirl: 0.8, turbulence: 1)
        if kind == .fire { (buoyancy, fade, cooling, burn, swirl, turbulence) = (7, 0.6, 1.2, 3, 1.5, 2) }
    }

    private enum CodingKeys: String, CodingKey {
        case cells, startFrame, endFrame, buoyancy, weight, swirl, turbulence, fade, cooling, burn, emitters, obstacles, openSides, seed
    }

    /// A set has no order of its own, and the same settings must always give the same bytes.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(cells, forKey: .cells)
        try c.encode(startFrame, forKey: .startFrame)
        try c.encode(endFrame, forKey: .endFrame)
        try c.encode(buoyancy, forKey: .buoyancy)
        try c.encode(weight, forKey: .weight)
        try c.encode(swirl, forKey: .swirl)
        try c.encode(turbulence, forKey: .turbulence)
        try c.encode(fade, forKey: .fade)
        try c.encode(cooling, forKey: .cooling)
        try c.encode(burn, forKey: .burn)
        try c.encode(emitters, forKey: .emitters)
        try c.encode(obstacles, forKey: .obstacles)
        try c.encode(Side.allCases.filter(openSides.contains), forKey: .openSides)
        try c.encode(seed, forKey: .seed)
    }

    public var frameCount: Int { endFrame - startFrame + 1 }

    public func dimensions(for size: SIMD3<Double>) -> SIMD3<Int32> {
        let longest = simd_reduce_max(size), count = Double(max(8, min(SceneVolume.maximumSide, cells)))
        guard longest.isFinite, longest > 0 else { return [8, 8, 8] }
        func side(_ axis: Int) -> Int32 { Int32(max(4, min(count, (size[axis] / longest * count).rounded()))) }
        return [side(0), side(1), side(2)]
    }

    func problem(owner: ObjectID, size: SIMD3<Double>) -> String? {
        guard (8...SceneVolume.maximumSide).contains(cells) else { return "Use from 8 to 256 cells along the longest side." }
        let d = dimensions(for: size), total = Int(d.x) * Int(d.y) * Int(d.z)
        guard total <= SceneVolume.maximumCells else {
            return "\(d.x) × \(d.y) × \(d.z) cells are too many. Use a lower detail, at most 2,097,152 cells in all."
        }
        guard (-1_000_000...1_000_000).contains(startFrame), endFrame >= startFrame, endFrame <= 2_000_000,
              frameCount <= SceneVolume.maximumFrames else { return "Choose from 1 to 2,000 frames." }
        guard abs(buoyancy) <= 1_000, abs(weight) <= 1_000, (0...10).contains(swirl), (0...1_000).contains(turbulence),
              (0...100).contains(fade), (0...100).contains(cooling), (0...100).contains(burn) else {
            return "Check the rise, weight, swirl, turbulence, fade, cooling and burn values."
        }
        for (ids, word) in [(emitters.map(\.objectID), "emitters"), (obstacles.map(\.objectID), "obstacles")] {
            guard ids.count <= SceneVolume.maximumSources else { return "Use at most 16 \(word)." }
            guard Set(ids).count == ids.count else { return "The same object is listed twice in the \(word)." }
            guard !ids.contains(owner) else { return "A volume cannot be one of its own \(word)." }
        }
        guard Set(emitters.map(\.objectID)).isDisjoint(with: obstacles.map(\.objectID)) else {
            return "An object cannot be an emitter and an obstacle at the same time."
        }
        return emitters.lazy.compactMap(\.problem).first
    }
}

/// A mesh object that gives off smoke or fuel. A closed mesh fills its inside, an open one its surface.
public struct GasEmitter: Codable, Hashable, Sendable {
    public var objectID: ObjectID
    /// What the object was called, kept when it is deleted so that a message can name it.
    public var name: String?
    public var isEnabled: Bool
    /// Density, heat and fuel added per second. Heat and fuel fill up to 1.
    public var smoke: Double
    public var heat: Double
    public var fuel: Double
    /// Speed away from the surface, in metres per second.
    public var speed: Double
    /// The share of the object's own motion that the gas takes along, from 0 to 1.
    public var inheritsMotion: Double
    /// Frames in which it emits. Nil has no limit on that end.
    public var startFrame: Int?
    public var endFrame: Int?

    public init(objectID: ObjectID, isEnabled: Bool = true, smoke: Double = 4, heat: Double = 4, fuel: Double = 0, speed: Double = 0,
                inheritsMotion: Double = 1, startFrame: Int? = nil, endFrame: Int? = nil) {
        self.objectID = objectID
        self.isEnabled = isEnabled
        self.smoke = smoke
        self.heat = heat
        self.fuel = fuel
        self.speed = speed
        self.inheritsMotion = inheritsMotion
        self.startFrame = startFrame
        self.endFrame = endFrame
    }

    /// What a new emitter of this kind of volume gives off.
    public init(objectID: ObjectID, for kind: SceneVolume.Kind) {
        self.init(objectID: objectID)
        if kind == .fire { (smoke, heat, fuel) = (0.5, 6, 8) }
    }

    var problem: String? {
        guard (0...1_000).contains(smoke), (0...1_000).contains(heat), (0...1_000).contains(fuel), (-100...100).contains(speed),
              (0...1).contains(inheritsMotion) else { return "Check the smoke, heat, fuel, speed and motion of its emitters." }
        for frame in [startFrame, endFrame].compactMap({ $0 }) where frame.magnitude > 2_000_000 { return "An emitter starts or ends out of range." }
        if let startFrame, let endFrame, startFrame > endFrame { return "An emitter ends before it starts." }
        return nil
    }
}

/// A mesh object that smoke flows around. A closed mesh is solid, an open one is a thin wall.
public struct GasObstacle: Codable, Hashable, Sendable {
    public var objectID: ObjectID
    /// What the object was called, kept when it is deleted so that a message can name it.
    public var name: String?
    public var isEnabled: Bool

    public init(objectID: ObjectID, isEnabled: Bool = true) {
        self.objectID = objectID
        self.isEnabled = isEnabled
    }
}

/// Where fog is thick. It is worked out while rendering and needs no bake.
public struct FogShape: Codable, Hashable, Sendable {
    public enum Falloff: String, Codable, CaseIterable, Sendable { case uniform, height }

    public var falloff: Falloff
    /// With height falloff, metres above the bottom of the box over which the fog thins out by 1/e.
    public var height: Double
    /// The share of the box, from each side to its middle, over which the fog fades in. 0 has hard edges.
    public var edge: Double
    /// How much noise thins the fog, from 0 to 1, and the size of its patches in metres.
    public var noise: Double
    public var noiseSize: Double
    /// How the noise moves through the box, in metres per second.
    public var drift: SIMD3<Double>
    public var seed: UInt32
    /// The fog has the shape of a mesh, which is stored like one baked frame. Height and patches still apply.
    public var isShaped: Bool

    public init(falloff: Falloff = .uniform, height: Double = 1, edge: Double = 0.2, noise: Double = 0, noiseSize: Double = 1,
                drift: SIMD3<Double> = .zero, seed: UInt32 = 1, isShaped: Bool = false) {
        self.falloff = falloff
        self.height = height
        self.edge = edge
        self.noise = noise
        self.noiseSize = noiseSize
        self.drift = drift
        self.seed = seed
        self.isShaped = isShaped
    }

    private enum CodingKeys: String, CodingKey { case falloff, height, edge, noise, noiseSize, drift, seed, isShaped }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(falloff: try c.decode(Falloff.self, forKey: .falloff), height: try c.decode(Double.self, forKey: .height),
                  edge: try c.decode(Double.self, forKey: .edge), noise: try c.decode(Double.self, forKey: .noise),
                  noiseSize: try c.decode(Double.self, forKey: .noiseSize), drift: try c.decode(SIMD3<Double>.self, forKey: .drift),
                  seed: try c.decode(UInt32.self, forKey: .seed), isShaped: try c.decodeIfPresent(Bool.self, forKey: .isShaped) ?? false)
    }

    /// Fog without a shape is written as it always was, so earlier versions still open it.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(falloff, forKey: .falloff)
        try c.encode(height, forKey: .height)
        try c.encode(edge, forKey: .edge)
        try c.encode(noise, forKey: .noise)
        try c.encode(noiseSize, forKey: .noiseSize)
        try c.encode(drift, forKey: .drift)
        try c.encode(seed, forKey: .seed)
        if isShaped { try c.encode(true, forKey: .isShaped) }
    }

    var problem: String? {
        guard (0.001...1_000).contains(height), (0...1).contains(edge), (0...1).contains(noise), (0.01...1_000).contains(noiseSize) else {
            return "Check the height, edge and noise of the fog."
        }
        guard drift.isFinite, simd_length(drift) <= 1_000 else { return "The fog drifts too fast." }
        return nil
    }
}

extension DocumentSnapshot {
    public var usesVolumes: Bool { !volumeBakes.isEmpty || objects.values.contains { $0.volume != nil } }

    /// Baked smoke and fire in the whole project.
    public var volumeBytes: Int { volumeBakes.values.reduce(0) { $0 + $1.byteCount } }

    /// A missing emitter or obstacle is not an error here. `VolumeRun.problems` names it before a bake.
    public func validateVolumes() throws {
        for id in objects.keys.sorted() { try objects[id]?.volume?.validate(owner: id, in: self) }
        for id in volumeBakes.keys.sorted() where objects[id]?.volume?.holdsCells != true {
            throw PolyCoreError.invalidOperation("Baked smoke needs a smoke or fire object, or fog in the shape of a mesh.")
        }
        guard volumeBytes <= VolumeBake.maximumBytes else {
            throw PolyCoreError.invalidOperation("Baked smoke and fire would take more than 1 GB in this project. Clear another bake, or use fewer cells or frames.")
        }
    }

    /// Drops bakes without their smoke, and keeps the names of emitters and obstacles that `before` still had.
    mutating func pruneVolumes(before: DocumentSnapshot) {
        volumeBakes = volumeBakes.filter { id, bake in
            guard let volume = objects[id]?.volume, volume.holdsCells else { return false }
            // The shape of fog is no smoke, and smoke is no shape for fog.
            guard let old = before.objects[id]?.volume, (old.fog == nil) != (volume.fog == nil) else { return true }
            return before.volumeBakes[id] != bake
        }
        for (id, object) in objects {
            guard var settings = object.volume?.simulation else { continue }
            func name(_ source: ObjectID, _ known: String?) -> String? { objects[source] == nil ? before.objects[source]?.name ?? known : nil }
            for index in settings.emitters.indices { settings.emitters[index].name = name(settings.emitters[index].objectID, settings.emitters[index].name) }
            for index in settings.obstacles.indices { settings.obstacles[index].name = name(settings.obstacles[index].objectID, settings.obstacles[index].name) }
            if settings != object.volume?.simulation { objects[id]?.volume?.simulation = settings }
        }
    }
}

extension SceneVolume {
    /// Every object that gives off or stops smoke.
    public var sourceIDs: [ObjectID] { (simulation?.emitters.map(\.objectID) ?? []) + (simulation?.obstacles.map(\.objectID) ?? []) }

    /// The same volume with emitters and obstacles replaced by their copies.
    func remapping(_ map: (ObjectID) -> ObjectID) -> SceneVolume {
        var copy = self
        for index in simulation?.emitters.indices ?? 0..<0 { copy.simulation!.emitters[index].objectID = map(simulation!.emitters[index].objectID) }
        for index in simulation?.obstacles.indices ?? 0..<0 { copy.simulation!.obstacles[index].objectID = map(simulation!.obstacles[index].objectID) }
        return copy
    }
}
