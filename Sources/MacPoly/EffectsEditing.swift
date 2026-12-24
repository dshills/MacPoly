import Foundation
import PolyCore
import PolyEvaluation
import simd

// What the particle, force and shatter controls decide, without interface code, so that the unit tests can check it.

extension ParticleStarter {
    var title: String { rawValue.capitalized }

    var line: String {
        switch self {
        case .sparks: "Bright spray that falls and bounces"
        case .droplets: "A jet of water that rises and falls"
        case .snow: "Flakes that drift and settle"
        case .bubbles: "Float up slowly and pop"
        case .embers: "Glowing specks that rise and fade"
        case .burst: "All at once, like a blast"
        }
    }

    var symbol: String {
        switch self {
        case .sparks: "sparkles"
        case .droplets: "drop.fill"
        case .snow: "snowflake"
        case .bubbles: "bubbles.and.sparkles"
        case .embers: "flame"
        case .burst: "burst.fill"
        }
    }
}

extension ParticleEmitter.Origin {
    var title: String { switch self { case .faces: "Surface"; case .points: "Points"; case .volume: "Inside" } }
    var line: String {
        switch self {
        case .faces: "Particles start anywhere on the surface"
        case .points: "Particles start at the points of the mesh"
        case .volume: "Particles start anywhere inside. The shape must be closed."
        }
    }
}

extension ParticleEmitter.Hit {
    var title: String { switch self { case .ignore: "Pass"; case .bounce: "Bounce"; case .stick: "Stick"; case .die: "Vanish" } }
    var line: String {
        switch self {
        case .ignore: "Particles pass through everything"
        case .bounce: "Particles bounce off obstacles, falling objects and the floor"
        case .stick: "Particles stay where they land"
        case .die: "Particles vanish when they hit something"
        }
    }
}

extension ForceField.Kind {
    var title: String { rawValue.capitalized }

    var line: String {
        switch self {
        case .wind: "Blows everything one way"
        case .vortex: "Spins everything around, like a whirlpool"
        case .attraction: "Pulls everything in, or pushes it away"
        case .turbulence: "Swirls everything about at random"
        }
    }

    var symbol: String {
        switch self {
        case .wind: "wind"
        case .vortex: "tornado"
        case .attraction: "smallcircle.filled.circle"
        case .turbulence: "water.waves"
        }
    }

    /// Attraction is a pull. The others move the air.
    var unit: String { self == .attraction ? "m/s²" : "m/s" }
    var sliderEnd: Double { switch self { case .wind: 30; case .vortex, .turbulence: 20; case .attraction: 50 } }

    /// What Rotate does for it. Nil when it works the same whichever way it is turned.
    var turning: String? {
        switch self {
        case .wind: "Rotate aims it."
        case .vortex: "Rotate tips it over."
        case .attraction, .turbulence: nil
        }
    }
}

extension ForceField.Target {
    var title: String { switch self { case .particles: "Particles"; case .rigid: "Falling"; case .cloth: "Cloth"; case .soft: "Soft" } }
    var line: String {
        switch self {
        case .particles: "Particles that a shape gives off"
        case .rigid: "Objects that fall and bump into things"
        case .cloth: "Cloth"
        case .soft: "Soft bodies"
        }
    }
    static let shown: [Self] = [.particles, .rigid, .cloth, .soft]
}

extension ForceField {
    /// Everything in the scene that this force can move.
    func reaches(_ snapshot: DocumentSnapshot) -> Bool {
        snapshot.objects.values.contains { object in
            if affects.contains(.particles), object.particles?.isEnabled == true { return true }
            guard let physics = object.physics, physics.isEnabled else { return false }
            return switch physics.kind {
            case .rigid: affects.contains(.rigid)
            case .cloth: affects.contains(.cloth)
            case .soft: affects.contains(.soft)
            case .obstacle: false
            }
        }
    }

    /// Why nothing happens yet. Nil when something can feel the force.
    func problem(in snapshot: DocumentSnapshot) -> String? {
        if affects.isEmpty { return "It moves nothing. Choose at least one kind of thing above." }
        if strength == 0 { return "Its strength is 0, so nothing moves." }
        if !reaches(snapshot) { return "Nothing here feels it yet. Select a shape and give it Particles, or choose Falls, Cloth or Soft in Physics." }
        return nil
    }
}

/// How firmly shattered pieces hold on to each other, in words.
enum ShatterFeel: String, CaseIterable {
    case crumbly, brittle, firm, tough

    var title: String { rawValue.capitalized }
    /// N/m².
    var strength: Double { switch self { case .crumbly: 10_000; case .brittle: 100_000; case .firm: 1_000_000; case .tough: 100_000_000 } }
    var line: String {
        switch self {
        case .crumbly: "Falls apart at a touch, like dry sand"
        case .brittle: "Holds a little, then breaks into lumps"
        case .firm: "Needs a hard hit, like weak mortar"
        case .tough: "Hardly breaks at all"
        }
    }
    static func matching(_ strength: Double) -> Self? { allCases.first { abs($0.strength - strength) <= 1e-9 * $0.strength } }

    /// The slider runs over powers of ten, with the usual strength in the middle.
    static let slider = 2.0...8.0
    static func position(of strength: Double) -> Double { min(max(log10(max(strength, 1)), slider.lowerBound), slider.upperBound) }
    /// Two digits are enough for something that is judged by eye.
    static func strength(at position: Double) -> Double {
        let value = pow(10, position), step = pow(10, floor(position) - 1)
        return (value / step).rounded() * step
    }
}

/// The size of a particle over its life, in shapes that have a name.
enum ParticleGrowth: String, CaseIterable {
    case steady, shrink, grow, swell

    var title: String { rawValue.capitalized }
    var line: String {
        switch self {
        case .steady: "Keeps its size"
        case .shrink: "Starts at full size and shrinks to nothing"
        case .grow: "Starts from nothing and grows"
        case .swell: "Grows, then shrinks again"
        }
    }
    var points: [SIMD2<Double>] {
        switch self {
        case .steady: []
        case .shrink: [[0, 1], [1, 0]]
        case .grow: [[0, 0], [1, 1]]
        case .swell: [[0, 0], [0.4, 1], [1, 0]]
        }
    }
    static func matching(_ points: [SIMD2<Double>]) -> Self? { allCases.first { $0.points == points } }
}

/// The points of a curve over a particle's life. They stay in order and at different moments, as the document asks.
enum LifeCurve {
    static let limit = ParticleEmitter.maximumStops
    static let gap = 0.002

    static func value(_ points: [SIMD2<Double>], at x: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 1 }
        if x <= first.x { return first.y }
        if x >= last.x { return last.y }
        let i = points.firstIndex { $0.x > x }!, a = points[i - 1], b = points[i]
        return a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x)
    }

    /// The moved point stays between its neighbors.
    static func moving(_ points: [SIMD2<Double>], _ i: Int, to place: SIMD2<Double>, top: Double) -> [SIMD2<Double>] {
        guard points.indices.contains(i), place.x.isFinite, place.y.isFinite else { return points }
        var next = points
        let low = i > 0 ? points[i - 1].x + gap : 0, high = i + 1 < points.count ? points[i + 1].x - gap : 1
        next[i] = [low <= high ? min(max(place.x, low), high) : points[i].x, min(max(place.y, 0), top)]
        return next
    }

    /// Nil when there is no room.
    static func adding(_ points: [SIMD2<Double>], at x: Double) -> (points: [SIMD2<Double>], index: Int)? {
        let points = points.isEmpty ? [SIMD2(0, 1), SIMD2(1, 1)] : points
        guard points.count < limit, (0...1).contains(x), points.allSatisfy({ abs($0.x - x) >= gap }) else { return nil }
        let i = points.firstIndex { $0.x > x } ?? points.count
        var next = points
        next.insert([x, value(points, at: x)], at: i)
        return (next, i)
    }

    static func widestGap(_ points: [SIMD2<Double>]) -> Double {
        let edges = [0] + points.map(\.x) + [1]
        let widest = zip(edges, edges.dropFirst()).max { $0.1 - $0.0 < $1.1 - $1.0 } ?? (0, 1)
        return (widest.0 + widest.1) / 2
    }

    static func ramp(_ stops: [ParticleEmitter.ColorStop]) -> ShaderColorRamp {
        ShaderColorRamp(stops: stops.map { .init($0.position, $0.color) })
    }

    /// Color stops may touch in the ramp editor but not in the document.
    static func stops(_ ramp: ShaderColorRamp) -> [ParticleEmitter.ColorStop] {
        var result = [ParticleEmitter.ColorStop]()
        let all = ramp.stops
        for (i, stop) in all.enumerated() {
            let low = result.last.map { $0.position + 1e-4 } ?? 0
            // Leaves room for the ones that follow.
            let position = min(max(stop.position, low), 1 - Double(all.count - 1 - i) * 1e-4)
            result.append(.init(position: position, color: simd_clamp(stop.color, .zero, .one)))
        }
        return result
    }
}

/// The selected objects that one section edits together.
struct EffectSelection<Value: Equatable> {
    let objects: [SceneObject]
    let locked: String?
    private let read: (SceneObject) -> Value?

    /// - Parameter fits: Whether an object could have these settings.
    init(_ snapshot: DocumentSnapshot, selected: [ObjectID], active: ObjectID?, fits: (SceneObject) -> Bool, read: @escaping (SceneObject) -> Value?) {
        var ids = selected
        if let active, !ids.contains(active) { ids.append(active) }
        objects = ids.compactMap { snapshot.objects[$0] }.filter(fits)
        locked = objects.first { snapshot.effectiveLocked(objectID: $0.id) }?.name
        self.read = read
    }

    var ids: [ObjectID] { objects.map(\.id) }
    var settings: [Value] { objects.compactMap(read) }
    var isUsed: Bool { !settings.isEmpty }

    /// The value that all of them share. Nil when they differ.
    func common<T: Equatable>(_ path: KeyPath<Value, T>) -> T? {
        guard let first = settings.first?[keyPath: path] else { return nil }
        return settings.allSatisfy { $0[keyPath: path] == first } ? first : nil
    }

    func changing(_ change: (inout Value) -> Void) -> [ObjectID: Value?] {
        var result = [ObjectID: Value?]()
        for object in objects {
            guard let old = read(object) else { continue }
            var next = old
            change(&next)
            if next != old { result[object.id] = .some(next) }
        }
        return result
    }

    var removing: [ObjectID: Value?] {
        Dictionary(uniqueKeysWithValues: objects.filter { read($0) != nil }.map { ($0.id, .none) })
    }

    var note: String? {
        guard objects.count > 1, isUsed else { return nil }
        let without = objects.count - settings.count
        if without > 0 { return "\(settings.count) of \(objects.count) objects \(settings.count == 1 ? "has" : "have") this. Choose one above to make them all the same." }
        return objects.count == 2 ? "Changes apply to both objects." : "Changes apply to all \(objects.count) objects."
    }
}

extension EffectSelection where Value == ParticleEmitter {
    init(particles snapshot: DocumentSnapshot, selected: [ObjectID], active: ObjectID?) {
        self.init(snapshot, selected: selected, active: active, fits: { $0.kind.meshData != nil }, read: \.particles)
    }

    /// The look that all of them follow. Nil when they differ or something was changed.
    var starter: ParticleStarter? {
        guard settings.count == objects.count, let first = settings.first.flatMap(ParticleStarter.matching) else { return nil }
        return settings.allSatisfy { ParticleStarter.matching($0) == first } ? first : nil
    }

    func choosing(_ starter: ParticleStarter, in snapshot: DocumentSnapshot, frames: ClosedRange<Int>, fps: Double) -> [ObjectID: ParticleEmitter?] {
        Dictionary(uniqueKeysWithValues: objects.map {
            ($0.id, starter.settings(scale: snapshot.emitterScale(of: $0.id), frames: frames, fps: fps, keeping: $0.particles))
        })
    }
}

extension EffectSelection where Value == ForceField {
    init(forces snapshot: DocumentSnapshot, selected: [ObjectID], active: ObjectID?) {
        self.init(snapshot, selected: selected, active: active, fits: { if case .empty = $0.kind { true } else { false } }, read: \.forceField)
    }

    var kind: ForceField.Kind? { settings.count == objects.count ? common(\.kind) : nil }

    func choosing(_ kind: ForceField.Kind) -> [ObjectID: ForceField?] {
        Dictionary(uniqueKeysWithValues: objects.map { ($0.id, $0.forceField?.changing(to: kind) ?? .starting(as: kind)) })
    }
}

/// New objects from the Add panel, each in one undo step.
enum EffectPlacement {
    static func force(_ kind: ForceField.Kind, name: String, near target: ObjectID?, in snapshot: DocumentSnapshot) -> SceneObject {
        let box = target.flatMap { snapshot.authoredBounds(of: $0) }.flatMap { $0.extents.isFinite ? $0 : nil }
        let middle = box?.center ?? [0, 1, 0], half = (box?.extents ?? [2, 2, 2]) / 2
        // Beside what it is for, close enough to see both.
        let place: SIMD3<Double> = switch kind {
        case .wind: middle - [half.x + 2, 0, 0]
        case .vortex: middle
        case .attraction, .turbulence: middle + [0, half.y + 1.5, 0]
        }
        // Wind leaves along −Z, so a quarter turn sends it along +X, toward the middle.
        let turn = kind == .wind ? Quatd(axis: [0, 1, 0], angleRadians: -.pi / 2) : .identity
        var object = SceneObject(name: name, collectionID: snapshot.rootCollectionID, transform: Transform(translation: place, rotation: turn), kind: .empty)
        object.forceField = .starting(as: kind)
        return object
    }

    /// A small nozzle, or a wide sheet above the scene for snow, that already gives off particles.
    static func emitter(_ starter: ParticleStarter, name: String, in snapshot: DocumentSnapshot, frames: ClosedRange<Int>, fps: Double) -> (object: SceneObject, mesh: MeshHandle) {
        let isSnow = starter == .snow
        let mesh: MeshHandle = isSnow ? .plane(width: 6, depth: 6) : .uvSphere(radius: 0.2, segments: 32, rings: 16)
        // Snow leaves the lower side of its sheet.
        let transform = isSnow ? Transform(translation: [0, 5, 0], rotation: Quatd(axis: [1, 0, 0], angleRadians: .pi))
            : Transform(translation: [0, starter == .burst ? 1.2 : 0.2, 0])
        var object = SceneObject(name: name, collectionID: snapshot.rootCollectionID, transform: transform, kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
        var settings = starter.settings(scale: 1, frames: frames, fps: fps)
        settings.showsEmitter = !isSnow
        object.particles = settings
        return (object, mesh)
    }
}

/// What solving the particles of a scene is doing, in words.
enum ParticleRunState: Equatable {
    /// Nothing was asked for yet.
    case waiting
    case solving(Double)
    case stopped(Double)
    case ready
    case failed(PhysicsFailure)

    init(_ items: [ParticleStore.Progress], wasStopped: Bool) {
        if let item = items.first(where: { $0.problem != nil }) {
            self = .failed(.init(message: item.problem ?? "", objectID: item.emitter))
        } else if items.isEmpty { self = .waiting } else {
            let done = items.reduce(0) { $0 + min(max($1.fraction.isFinite ? $1.fraction : 0, 0), 1) } / Double(items.count)
            if items.contains(where: \.isSolving) { self = .solving(done) } else if done >= 1 { self = .ready } else { self = wasStopped ? .stopped(done) : .waiting }
        }
    }

    var title: String {
        switch self {
        case .waiting: "Ready to play"
        case .solving: "Solving particles…"
        case .stopped: "Stopped"
        case .ready: "Up to date"
        case .failed: "Particles could not be solved"
        }
    }

    var detail: String {
        switch self {
        case .waiting: "Press Play or move the playhead to see them. There is nothing to simulate first."
        case .solving: "You can keep working. The canvas shows the nearest finished moment until then."
        case .stopped(let done): "\(Self.percent(done)) is ready. Go On works out the rest."
        case .ready: "The particles match the scene."
        case .failed(let failure): failure.message
        }
    }

    var symbol: String {
        switch self {
        case .waiting: "play.circle"
        case .solving: "gearshape.2"
        case .stopped: "pause.circle"
        case .ready: "checkmark.circle.fill"
        case .failed: "xmark.octagon.fill"
        }
    }

    static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded(.down)))%" }
}

extension ShatterGroup {
    /// The pieces that hold on to each other, in a steady order.
    var pieces: [ObjectID] { Set(bonds.flatMap { [$0.a, $0.b] }).sorted() }

    /// Deletes the pieces and brings the original back as it was. Shattering hid it and turned its physics off.
    func puttingBack(_ original: SceneObject) -> [DocumentCommand] {
        var commands: [DocumentCommand] = [.deleteObjects(objectIDs: pieces, keepChildren: true),
                                           .setVisibility(objectIDs: [original.id], viewportVisible: true),
                                           .setRenderIncluded(objectIDs: [original.id], renderVisible: true)]
        if var settings = original.physics, !settings.isEnabled {
            settings.isEnabled = true
            commands.append(.setObjectPhysics(settings: [original.id: settings]))
        }
        return commands + [.selectObjects(ids: [original.id])]
    }
}

extension PhysicsFailure {
    /// Auto-Repair Mesh closes holes and turns faces outward. The other reasons need another remedy, which the message names.
    var isRepairable: Bool { message.contains("Auto-Repair") || message.contains("Recalculate Normals") }
}
