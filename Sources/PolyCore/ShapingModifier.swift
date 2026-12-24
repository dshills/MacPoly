import Foundation
import PolyGeometry
import simd

/// Raises the surface by a picture. Black stays in place and white moves by the whole height.
public struct PictureReliefSettings: Sendable, Hashable, Codable {
    public enum Direction: String, CaseIterable, Codable, Hashable, Sendable { case outward, x, y, z }
    public var image: ImageID?
    /// Meters between black and white.
    public var height: Double
    /// The gray that stays in place, from 0 for black to 1 for white.
    public var level: Double
    public var direction: Direction
    /// Nil follows the map that the picture is rendered with.
    public var uvLayer: UInt32?
    public var repeats: Double

    public init(image: ImageID?, height: Double = 0.1, level: Double = 0, direction: Direction = .outward,
                uvLayer: UInt32? = nil, repeats: Double = 1) {
        self.image = image
        self.height = height
        self.level = level
        self.direction = direction
        self.uvLayer = uvLayer
        self.repeats = repeats
    }
}

public struct WaveSettings: Sendable, Hashable, Codable {
    public enum Shape: String, CaseIterable, Codable, Hashable, Sendable { case rows, rings }
    public var shape: Shape
    public var height: Double
    /// Meters from one crest to the next.
    public var length: Double
    /// Meters per second. Zero holds the waves still.
    public var speed: Double
    /// Moves the waves by hand, in crests.
    public var shift: Double
    /// Where rows travel to, around the up axis.
    public var angleDegrees: Double
    public var up: Axis3D
    /// Meters over which the waves die out. Zero keeps them everywhere.
    public var fade: Double
    /// Rings start here instead of at the object's own origin.
    public var center: ObjectID?

    public init(shape: Shape = .rows, height: Double = 0.05, length: Double = 0.5, speed: Double = 0.5, shift: Double = 0,
                angleDegrees: Double = 0, up: Axis3D = .y, fade: Double = 0, center: ObjectID? = nil) {
        self.shape = shape
        self.height = height
        self.length = length
        self.speed = speed
        self.shift = shift
        self.angleDegrees = angleDegrees
        self.up = up
        self.fade = fade
        self.center = center
    }

    /// Waves that suit an object of this size.
    public static func suggested(for bounds: BoundingBox3d, shape: Shape = .rows) -> Self {
        let size = bounds.isValid ? simd_reduce_max(bounds.max - bounds.min) : 2
        let length = max(1e-3, size / 4)
        return .init(shape: shape, height: length * 0.12, length: length, speed: length)
    }
}

/// Stretches the mesh along a smooth path from one object to another, for hoses, cables and bridges.
public struct SpanSettings: Sendable, Hashable, Codable {
    public var from: ObjectID?
    public var to: ObjectID?
    /// The direction of the mesh that runs along the path.
    public var axis: Axis3D
    /// The direction in which the path leaves the first object, and that in which it arrives at the second.
    public var leaving: TrackAimAxis
    public var arriving: TrackAimAxis
    /// How far the path follows those directions. Zero runs straight.
    public var bend: Double
    /// Meters that the middle hangs down.
    public var sag: Double
    public var rollDegrees: Double
    /// Off keeps the length of the mesh.
    public var stretch: Bool

    public init(from: ObjectID?, to: ObjectID?, axis: Axis3D = .x, leaving: TrackAimAxis = .posX, arriving: TrackAimAxis = .posX,
                bend: Double = 0.4, sag: Double = 0, rollDegrees: Double = 0, stretch: Bool = true) {
        self.from = from
        self.to = to
        self.axis = axis
        self.leaving = leaving
        self.arriving = arriving
        self.bend = bend
        self.sag = sag
        self.rollDegrees = rollDegrees
        self.stretch = stretch
    }
}

/// Adds the faces of a mesh one after another.
public struct BuildSettings: Sendable, Hashable, Codable {
    public enum Order: String, CaseIterable, Codable, Hashable, Sendable { case rise, scatter, asMade }
    public var order: Order
    public var axis: Axis3D
    public var reversed: Bool
    /// Connected parts, such as the bricks of a wall, appear whole.
    public var wholeParts: Bool
    public var seed: UInt32
    /// The share that is there, from 0 to 1. Used while `seconds` is zero.
    public var progress: Double
    /// Builds by itself on the timeline, over this many seconds.
    public var seconds: Double
    public var start: Double

    public init(order: Order = .rise, axis: Axis3D = .y, reversed: Bool = false, wholeParts: Bool = false, seed: UInt32 = 1,
                progress: Double = 0.5, seconds: Double = 0, start: Double = 0) {
        self.order = order
        self.axis = axis
        self.reversed = reversed
        self.wholeParts = wholeParts
        self.seed = seed
        self.progress = progress
        self.seconds = seconds
        self.start = start
    }

    public func share(at time: Double) -> Double {
        seconds > 0 ? min(1, max(0, (time - start) / seconds)) : min(1, max(0, progress))
    }
}

/// Moves the mesh with another one, such as clothing with a posed body.
public struct FollowSettings: Sendable, Hashable, Codable {
    public enum Manner: String, CaseIterable, Codable, Hashable, Sendable {
        /// Each point keeps to the nearest place on the other surface.
        case surface
        /// A simple closed mesh around this one bends it as a whole.
        case cage
        /// The other object's movement, turn and scale.
        case object
    }
    public var target: ObjectID?
    public var manner: Manner
    /// Where the other object was in the space of this one when they were fitted: four columns of three numbers.
    public var fit: [Double]
    public var strength: Double
    /// Meters from the surface within which points follow. Zero has no limit.
    public var reach: Double
    /// Rounds that soften creases in the pose. The shape at rest keeps its detail.
    public var smoothing: Int

    public init(target: ObjectID?, manner: Manner = .surface, place: simd_double4x4? = nil, strength: Double = 1, reach: Double = 0, smoothing: Int = 4) {
        self.target = target
        self.manner = manner
        fit = []
        self.strength = strength
        self.reach = reach
        self.smoothing = smoothing
        if let place { self.place = place }
    }

    public var place: simd_double4x4 {
        get {
            guard fit.count == 12 else { return simd_double4x4(0) }
            func column(_ i: Int, _ w: Double) -> SIMD4<Double> { SIMD4(fit[i * 3], fit[i * 3 + 1], fit[i * 3 + 2], w) }
            return simd_double4x4(column(0, 0), column(1, 0), column(2, 0), column(3, 1))
        }
        set { fit = (0..<4).flatMap { c in (0..<3).map { newValue[c][$0] } } }
    }

    /// Fitted where both objects stand now. The followed mesh counts as it is at rest, before its bones move it.
    public static func fitted(to target: ObjectID, host: ObjectID, in snapshot: DocumentSnapshot, manner: Manner? = nil) -> Self {
        let isMesh = snapshot.objects[target]?.kind.meshData.flatMap { snapshot.meshes[$0.meshID] }.map { $0.faceCount > 0 } ?? false
        return .init(target: target, manner: manner ?? (isMesh ? .surface : .object),
                     place: snapshot.worldMatrix(objectID: host).inverse * snapshot.worldMatrix(objectID: target))
    }

    /// Text that changes when the points have to be fitted again.
    public var fitSignature: String { "\(manner.rawValue) \(fit) \(reach) \(smoothing)" }
}

/// Grows a round body around the edges of a mesh, for creatures, branches and pipes.
public struct BodySettings: Sendable, Hashable, Codable {
    public var radius: Double
    /// Faces around the thinnest part. More make a finer surface.
    public var detail: Int
    /// Rounds that blend the places where limbs meet.
    public var smoothing: Int

    public init(radius: Double = 0.1, detail: Int = 10, smoothing: Int = 6) {
        self.radius = radius
        self.detail = detail
        self.smoothing = smoothing
    }

    public static func suggested(for bounds: BoundingBox3d) -> Self {
        .init(radius: bounds.isValid ? max(1e-4, simd_length(bounds.max - bounds.min) * 0.05) : 0.1)
    }
}

/// Lays a UV map from the view of a camera, or straight down on an object's front, so that a picture falls on the mesh from there.
public struct PictureProjectionSettings: Sendable, Hashable, Codable {
    public var source: ObjectID?
    /// Width of the picture in meters. A camera uses its own view.
    public var width: Double
    /// Width of the picture divided by its height.
    public var aspect: Double
    public var rollDegrees: Double
    /// The map that is replaced. Nil is the one that pictures are rendered with.
    public var uvLayer: UInt32?

    public init(source: ObjectID?, width: Double = 1, aspect: Double = 1, rollDegrees: Double = 0, uvLayer: UInt32? = nil) {
        self.source = source
        self.width = width
        self.aspect = aspect
        self.rollDegrees = rollDegrees
        self.uvLayer = uvLayer
    }
}

/// Modifiers that arrived together with vertex groups.
public enum ShapingModifier: Sendable, Hashable, Codable {
    case relief(PictureReliefSettings)
    case waves(WaveSettings)
    /// Leaves out the faces inside the modifier's area.
    case hide
    case triangulate
    case span(SpanSettings)
    case build(BuildSettings)
    case follow(FollowSettings)
    case body(BodySettings)
    case project(PictureProjectionSettings)

    public var name: String {
        switch self {
        case .relief: return "Picture Relief"
        case .waves(let s): return s.shape == .rows ? "Waves" : "Ripples"
        case .hide: return "Hide Part"
        case .triangulate: return "Triangulate"
        case .span: return "Bend Between"
        case .build: return "Build Up"
        case .follow: return "Follow"
        case .body: return "Body from Edges"
        case .project: return "Project Picture"
        }
    }

    public var objects: [ObjectID] {
        switch self {
        case .waves(let s): return s.shape == .rings ? [s.center].compactMap { $0 } : []
        case .span(let s): return [s.from, s.to].compactMap { $0 }
        case .follow(let s): return [s.target].compactMap { $0 }
        case .project(let s): return [s.source].compactMap { $0 }
        case .relief, .hide, .triangulate, .build, .body: return []
        }
    }

    public var images: [ImageID] {
        if case .relief(let s) = self { return [s.image].compactMap { $0 } }
        return []
    }

    /// Whether the result changes while the timeline plays, without any keys.
    public var isTimed: Bool {
        switch self {
        case .waves(let s): return s.speed != 0 && s.height != 0
        case .build(let s): return s.seconds > 0
        default: return false
        }
    }

    /// The same settings with other objects, for copies that were made together.
    public func retargeting(_ copies: [ObjectID: ObjectID]) -> ShapingModifier {
        func moved(_ id: ObjectID?) -> ObjectID? { id.map { copies[$0] ?? $0 } }
        switch self {
        case .waves(var s):
            s.center = moved(s.center)
            return .waves(s)
        case .span(var s):
            s.from = moved(s.from)
            s.to = moved(s.to)
            return .span(s)
        case .follow(var s):
            s.target = moved(s.target)
            return .follow(s)
        case .project(var s):
            s.source = moved(s.source)
            return .project(s)
        case .relief, .hide, .triangulate, .build, .body: return self
        }
    }

    public func validate() throws {
        for number in numbers {
            let value = self[number.key] ?? .nan
            guard value.isFinite, number.range.contains(value) else {
                throw PolyCoreError.invalidOperation("\(name): \(number.label) goes from \(Self.text(number.range.lowerBound)) to \(Self.text(number.range.upperBound)).")
            }
        }
        switch self {
        case .follow(let s):
            guard (0...100).contains(s.smoothing), s.fit.isEmpty || (s.fit.count == 12 && s.fit.allSatisfy(\.isFinite)) else {
                throw PolyCoreError.invalidOperation("Follow: Smoothing goes from 0 to 100.")
            }
        case .body(let s):
            guard (4...48).contains(s.detail), (0...100).contains(s.smoothing) else {
                throw PolyCoreError.invalidOperation("Body from Edges: Detail goes from 4 to 48 and Smoothing from 0 to 100.")
            }
        default: break
        }
        if case .span(let s) = self, s.from != nil, s.from == s.to {
            throw PolyCoreError.invalidOperation("Bend Between needs two different objects.")
        }
    }

    private static func text(_ value: Double) -> String { value.formatted(.number.precision(.significantDigits(1...4)).grouping(.never)) }
}

/// One number of a modifier that a person can type, drag or key.
public struct ModifierNumber: Sendable, Hashable {
    public enum Unit: Sendable, Hashable { case meters, degrees, seconds, share, plain }
    public let key: String
    public let label: String
    public let range: ClosedRange<Double>
    public let unit: Unit

    init(_ key: String, _ label: String, _ range: ClosedRange<Double>, _ unit: Unit = .meters) {
        self.key = key
        self.label = label
        self.range = range
        self.unit = unit
    }
}

public extension ShapingModifier {
    var numbers: [ModifierNumber] {
        switch self {
        case .relief:
            return [.init("height", "Height", -100...100), .init("level", "Level", 0...1, .share), .init("repeats", "Repeats", 0.001...1000, .plain)]
        case .waves:
            return [.init("height", "Height", -100...100), .init("length", "Length", 0.0001...10_000), .init("speed", "Speed", -1000...1000),
                    .init("shift", "Shift", -1e6...1e6, .plain), .init("angle", "Direction", -36_000...36_000, .degrees), .init("fade", "Fade out over", 0...1e6)]
        case .span:
            return [.init("bend", "Bend", 0...4, .plain), .init("sag", "Sag", -1000...1000), .init("roll", "Roll", -36_000...36_000, .degrees)]
        case .build:
            return [.init("progress", "Built", 0...1, .share), .init("seconds", "Duration", 0...100_000, .seconds), .init("start", "Starts at", -100_000...100_000, .seconds)]
        case .follow: return [.init("strength", "Strength", 0...1, .share), .init("reach", "Reach", 0...1e6)]
        case .body: return [.init("radius", "Radius", 0.0001...1000)]
        case .project:
            return [.init("width", "Width", 0.0001...1e6), .init("aspect", "Width to height", 0.001...1000, .plain), .init("roll", "Roll", -36_000...36_000, .degrees)]
        case .hide, .triangulate: return []
        }
    }

    subscript(key: String) -> Double? {
        get {
            switch self {
            case .relief(let s): return Self.reliefPaths[key].map { s[keyPath: $0] }
            case .waves(let s): return Self.wavePaths[key].map { s[keyPath: $0] }
            case .span(let s): return Self.spanPaths[key].map { s[keyPath: $0] }
            case .build(let s): return Self.buildPaths[key].map { s[keyPath: $0] }
            case .follow(let s): return Self.followPaths[key].map { s[keyPath: $0] }
            case .body(let s): return key == "radius" ? s.radius : nil
            case .project(let s): return Self.projectPaths[key].map { s[keyPath: $0] }
            case .hide, .triangulate: return nil
            }
        }
        set {
            guard let newValue else { return }
            func changed<S>(_ settings: S, _ paths: [String: WritableKeyPath<S, Double> & Sendable]) -> S {
                var copy = settings
                if let path = paths[key] { copy[keyPath: path] = newValue }
                return copy
            }
            switch self {
            case .relief(let s): self = .relief(changed(s, Self.reliefPaths))
            case .waves(let s): self = .waves(changed(s, Self.wavePaths))
            case .span(let s): self = .span(changed(s, Self.spanPaths))
            case .build(let s): self = .build(changed(s, Self.buildPaths))
            case .follow(let s): self = .follow(changed(s, Self.followPaths))
            case .body(let s): self = .body(changed(s, ["radius": \.radius]))
            case .project(let s): self = .project(changed(s, Self.projectPaths))
            case .hide, .triangulate: break
            }
        }
    }

    private static let reliefPaths: [String: WritableKeyPath<PictureReliefSettings, Double> & Sendable] =
        ["height": \.height, "level": \.level, "repeats": \.repeats]
    private static let wavePaths: [String: WritableKeyPath<WaveSettings, Double> & Sendable] =
        ["height": \.height, "length": \.length, "speed": \.speed, "shift": \.shift, "angle": \.angleDegrees, "fade": \.fade]
    private static let spanPaths: [String: WritableKeyPath<SpanSettings, Double> & Sendable] =
        ["bend": \.bend, "sag": \.sag, "roll": \.rollDegrees]
    private static let followPaths: [String: WritableKeyPath<FollowSettings, Double> & Sendable] =
        ["strength": \.strength, "reach": \.reach]
    private static let projectPaths: [String: WritableKeyPath<PictureProjectionSettings, Double> & Sendable] =
        ["width": \.width, "aspect": \.aspect, "roll": \.rollDegrees]
    private static let buildPaths: [String: WritableKeyPath<BuildSettings, Double> & Sendable] =
        ["progress": \.progress, "seconds": \.seconds, "start": \.start]
}

public extension ModifierKind {
    static func shape(_ operation: ShapingModifier) -> ModifierKind { .surface(.shape(operation)) }

    var shaping: ShapingModifier? {
        if case .surface(.shape(let operation)) = self { return operation }
        return nil
    }

    /// Fits Follow to the place where both objects stand, unless it was fitted before.
    func fittingFollow(host: ObjectID, in snapshot: DocumentSnapshot) -> ModifierKind {
        guard case .follow(var s)? = shaping, s.fit.isEmpty, let target = s.target else { return self }
        s.fit = FollowSettings.fitted(to: target, host: host, in: snapshot).fit
        return .shape(.follow(s))
    }

    var targetObjectIDs: [ObjectID] { shaping?.objects ?? [targetObjectID].compactMap { $0 } }
    var imageIDs: [ImageID] { shaping?.images ?? [] }
}

public extension ModifierSpec {
    /// Every object that the modifier reads, for its shape or for the area it works on.
    var targetObjectIDs: [ObjectID] {
        var ids = kind.targetObjectIDs
        if case .near(let area) = reach?.source, !ids.contains(area.object) { ids.append(area.object) }
        return ids
    }

    var imageIDs: [ImageID] {
        var ids = kind.imageIDs
        if case .picture(let area) = reach?.source { ids.append(area.image) }
        return ids
    }

    /// The numbers that can be keyed, those of the area included.
    var numbers: [ModifierNumber] {
        var list = kind.shaping?.numbers ?? kind.earlierNumbers
        switch reach?.source {
        case .height: list += [.init("area.from", "Area starts at", -1e6...1e6), .init("area.to", "Area is full at", -1e6...1e6)]
        case .near: list += [.init("area.full", "Area is full within", 0...1e6), .init("area.end", "Area ends at", 0...1e6)]
        default: break
        }
        return list
    }

    subscript(number key: String) -> Double? {
        get {
            switch (key, reach?.source) {
            case ("area.from", .height(let area)): return area.from
            case ("area.to", .height(let area)): return area.to
            case ("area.full", .near(let area)): return area.full
            case ("area.end", .near(let area)): return area.end
            default: return kind.shaping.map { $0[key] } ?? kind.earlierNumber(key)
            }
        }
        set {
            guard let newValue else { return }
            switch (key, reach?.source) {
            case ("area.from", .height(var area)): area.from = newValue; reach?.source = .height(area)
            case ("area.to", .height(var area)): area.to = newValue; reach?.source = .height(area)
            case ("area.full", .near(var area)): area.full = newValue; reach?.source = .near(area)
            case ("area.end", .near(var area)): area.end = newValue; reach?.source = .near(area)
            default:
                if var operation = kind.shaping {
                    operation[key] = newValue
                    kind = .shape(operation)
                } else { kind = kind.settingEarlierNumber(key, to: newValue) }
            }
        }
    }
}

/// Modifiers from before this file. Bevel width, solidify thickness and taper have key channels of their own.
private extension ModifierKind {
    var earlierNumbers: [ModifierNumber] {
        switch self {
        case .displace: return [.init("strength", "Strength", -20...20), .init("scale", "Scale", 0.0002...1000, .plain)]
        case .smooth: return [.init("factor", "Amount", 0...1, .share)]
        case .simpleDeform(let mode, _, _, _) where mode != .taper: return [.init("angle", "Angle", -3600...3600, .degrees)]
        case .surface(.shrinkwrap): return [.init("strength", "Strength", 0...1, .share), .init("offset", "Offset", -1e6...1e6)]
        case .surface(.lattice): return [.init("strength", "Strength", 0...1, .share)]
        case .surface(.curve): return [.init("offset", "Offset", -1e6...1e6), .init("roll", "Roll", -36_000...36_000, .degrees)]
        default: return []
        }
    }

    func earlierNumber(_ key: String) -> Double? {
        switch (self, key) {
        case (.displace(let strength, _, _, _), "strength"): return strength
        case (.displace(_, let scale, _, _), "scale"): return scale
        case (.smooth(let factor, _), "factor"): return factor
        case (.simpleDeform(let mode, _, let angle, _), "angle") where mode != .taper: return angle
        case (.surface(.shrinkwrap(let s)), "strength"): return s.strength
        case (.surface(.shrinkwrap(let s)), "offset"): return s.offset
        case (.surface(.lattice(let s)), "strength"): return s.strength
        case (.surface(.curve(let s)), "offset"): return s.offset
        case (.surface(.curve(let s)), "roll"): return s.rollDegrees
        default: return nil
        }
    }

    func settingEarlierNumber(_ key: String, to value: Double) -> ModifierKind {
        switch (self, key) {
        case (.displace(_, let scale, let octaves, let seed), "strength"): return .displace(strength: value, scale: scale, octaves: octaves, seed: seed)
        case (.displace(let strength, _, let octaves, let seed), "scale"): return .displace(strength: strength, scale: value, octaves: octaves, seed: seed)
        case (.smooth(_, let iterations), "factor"): return .smooth(factor: value, iterations: iterations)
        case (.simpleDeform(let mode, let axis, _, let factor), "angle") where mode != .taper:
            return .simpleDeform(mode: mode, axis: axis, angleDegrees: value, factor: factor)
        case (.surface(.shrinkwrap(var s)), "strength"): s.strength = value; return .surface(.shrinkwrap(s))
        case (.surface(.shrinkwrap(var s)), "offset"): s.offset = value; return .surface(.shrinkwrap(s))
        case (.surface(.lattice(var s)), "strength"): s.strength = value; return .surface(.lattice(s))
        case (.surface(.curve(var s)), "offset"): s.offset = value; return .surface(.curve(s))
        case (.surface(.curve(var s)), "roll"): s.rollDegrees = value; return .surface(.curve(s))
        default: return self
        }
    }
}

extension ModifierSpec {
    /// Copies made together read their own copies of other objects.
    func retargeting(_ copies: [ObjectID: ObjectID]) -> ModifierSpec {
        var next = self
        next.kind = kind.retargetingCurve(copies)
        if case .near(var area) = reach?.source {
            area.object = copies[area.object] ?? area.object
            next.reach?.source = .near(area)
        }
        return next
    }
}

extension DocumentSnapshot {
    func validateSources(of modifier: ModifierSpec, on host: ObjectID) throws {
        try modifier.reach?.source.validate(in: self, host: host)
        guard modifier.kind.shaping != nil else { return }
        for id in modifier.kind.targetObjectIDs {
            guard objects[id] != nil else { throw PolyCoreError.objectNotFound(id) }
            guard id != host else { throw PolyCoreError.invalidOperation("\(modifier.name) needs another object, not the one it changes.") }
        }
        for id in modifier.kind.imageIDs where images[id] == nil { throw PolyCoreError.imageNotFound(id) }
    }
}
