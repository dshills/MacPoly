import Foundation
import PolyGeometry
import simd

/// How a scene object behaves as a game asset: the simpler meshes that stand in for
/// it at a distance and the shapes that stand in for it in physics.
///
/// The object itself is always the most detailed level. The specification never
/// changes what MacPoly renders. Exporters realize it for the target engine.
public struct GameAssetSpec: Codable, Hashable, Sendable {
    /// LOD1 onwards, most detailed first.
    public var levels: [DetailLevel]
    /// Below this fraction of the screen height nothing is drawn. Zero never culls.
    /// Belongs to the detail levels, so it needs at least one.
    public var cullCoverage: Double
    public var collisions: [CollisionShape]
    /// Which mesh the fitted hulls belong to. They take a while to make, so a change marks them instead of moving them.
    public var hullsFittedTo: String?
    /// How many pixels the longest side of the object covers on screen at its closest. Its images need no more points than that. Nil means `usualScreenPixels`.
    public var screenPixels: Int?

    /// As tall as a Full HD screen.
    public static let usualScreenPixels = 1080
    public static let screenPixelRange = 16...8192
    public static let maximumLevels = 7
    public static let maximumCollisions = 64

    public init(levels: [DetailLevel] = [], cullCoverage: Double = 0, collisions: [CollisionShape] = [], hullsFittedTo: String? = nil,
                screenPixels: Int? = nil) {
        self.levels = levels
        self.cullCoverage = cullCoverage
        self.collisions = collisions
        self.hullsFittedTo = hullsFittedTo
        self.screenPixels = screenPixels
    }

    public var isEmpty: Bool { !hasParts && screenPixels == nil }
    /// Whether there is anything to export beside the object itself.
    public var hasParts: Bool { !levels.isEmpty || !collisions.isEmpty }
    /// Whether a level shows flat cards drawn from the object.
    public var hasFarPicture: Bool { levels.contains { $0.picture != nil } }
    public var hasFittedHulls: Bool { collisions.contains { $0.geometry.isFittedHull } }

    /// True when the mesh changed after the hulls were fitted. Projects from before this was noted say false.
    public func hasOutdatedHulls(for mesh: MeshHandle) -> Bool {
        guard let hullsFittedTo, hasFittedHulls else { return false }
        return hullsFittedTo != Self.fingerprint(of: mesh)
    }

    /// The same for the same shape, whatever the order of its points. Differences below a hundredth of a millimeter do not count.
    public static func fingerprint(of mesh: MeshHandle) -> String {
        withExtendedLifetime(mesh) {
            var sum: UInt64 = 0
            for vertex in mesh.vertices {
                let p = vertex.position
                var hash: UInt64 = 0xcbf2_9ce4_8422_2325
                for value in [p.x, p.y, p.z] {
                    let step = (value * 1e5).rounded()
                    hash = (hash ^ UInt64(bitPattern: abs(step) < 9e18 ? Int64(step) : 0)) &* 0x9e37_79b9_7f4a_7c15
                    hash ^= hash >> 29
                }
                sum &+= hash
            }
            return "\(mesh.vertexCount)-\(mesh.faceCount)-\(mesh.cornerCount)-" + String(sum, radix: 16)
        }
    }

    /// Scene objects that exist only to describe this asset.
    public var sourceObjectIDs: [ObjectID] {
        levels.compactMap(\.source.objectID) + collisions.compactMap(\.geometry.sourceObjectID)
    }

    /// Halves the screen size and reduces triangles by the same factor at each step.
    public static func generatedLevels(ratios: [Double] = [0.5, 0.25, 0.125]) -> [DetailLevel] {
        ratios.enumerated().map { index, ratio in
            DetailLevel(source: .reduced(ratio: ratio), screenCoverage: 0.5 / Double(1 << index))
        }
    }

    func remappingSources(_ map: [ObjectID: ObjectID]) -> GameAssetSpec {
        var copy = self
        for i in copy.levels.indices {
            copy.levels[i].id = UUID()
            if case .authored(let id) = copy.levels[i].source { copy.levels[i].source = .authored(map[id] ?? id) }
        }
        for i in copy.collisions.indices {
            copy.collisions[i].id = UUID()
            let geometry = copy.collisions[i].geometry
            if let id = geometry.sourceObjectID, let target = map[id] {
                copy.collisions[i].geometry = geometry.replacingSource(target)
            }
        }
        return copy
    }

    /// Nil when nothing remains.
    func removingSources(_ removed: Set<ObjectID>) -> GameAssetSpec? {
        var copy = self
        copy.levels.removeAll { $0.source.objectID.map(removed.contains) ?? false }
        copy.collisions.removeAll { $0.geometry.sourceObjectID.map(removed.contains) ?? false }
        if copy.levels.isEmpty { copy.cullCoverage = 0 }
        return copy.isEmpty ? nil : copy
    }

    public func validate(owner: ObjectID, in snapshot: DocumentSnapshot) throws {
        guard let object = snapshot.objects[owner] else { throw PolyCoreError.objectNotFound(owner) }
        func fail(_ message: String) -> PolyCoreError { .invalidOperation("‘\(object.name)’: " + message) }
        guard object.kind.meshData != nil else { throw fail("Detail levels and collision need a mesh object.") }
        guard levels.count <= Self.maximumLevels, collisions.count <= Self.maximumCollisions else {
            throw fail("Use at most \(Self.maximumLevels) extra detail levels and \(Self.maximumCollisions) collision shapes.")
        }
        guard levels.count(where: { $0.picture != nil }) <= 1 else { throw fail("Use one far-away picture.") }
        guard Set(levels.map(\.id)).count == levels.count, Set(collisions.map(\.id)).count == collisions.count else {
            throw fail("Duplicate detail level or collision ID.")
        }
        guard screenPixels.map(Self.screenPixelRange.contains) ?? true else {
            throw fail("The largest size on screen must be from \(Self.screenPixelRange.lowerBound) to \(Self.screenPixelRange.upperBound) pixels.")
        }
        guard cullCoverage.isFinite, (0..<1).contains(cullCoverage) else { throw fail("Culling size must be from 0 to below 1.") }
        guard cullCoverage == 0 || !levels.isEmpty else { throw fail("Add a detail level before setting a culling size.") }
        var previous = 1.0
        for (index, level) in levels.enumerated() {
            guard level.screenCoverage.isFinite, level.screenCoverage > cullCoverage, level.screenCoverage < previous else {
                throw fail("LOD\(index + 1) needs a screen size below the previous level and above the culling size.")
            }
            previous = level.screenCoverage
            if case .reduced(let ratio, _) = level.source, !(ratio.isFinite && (0.02...0.99).contains(ratio)) {
                throw fail("LOD\(index + 1) needs a triangle ratio from 0.02 to 0.99.")
            }
            if let picture = level.picture {
                guard level.source.objectID != nil, FarPicture.cardRange.contains(picture.cards), Self.screenPixelRange.contains(picture.pixels) else {
                    throw fail("LOD\(index + 1) needs an object with 1 to 3 cards for its far-away picture.")
                }
            }
        }
        let authored = levels.compactMap(\.source.objectID)
        guard Set(authored).count == authored.count else { throw fail("Each authored detail level needs its own object.") }
        for id in sourceObjectIDs {
            guard id != owner, let source = snapshot.objects[id], source.kind.meshData != nil else {
                throw fail("Choose another existing mesh object as the source.")
            }
            guard source.gameAsset?.hasParts != true else {
                throw fail("‘\(source.name)’ has its own detail levels or collision and cannot be a source.")
            }
        }
        for shape in collisions {
            do { try shape.validate() } catch { throw fail(error.localizedDescription) }
        }
    }
}

/// A simpler mesh for the same object.
public struct DetailLevel: Codable, Hashable, Sendable, Identifiable {
    public enum Source: Hashable, Sendable {
        /// Decimated from the evaluated object whenever it is exported.
        case reduced(ratio: Double, preserveBoundaries: Bool = true)
        /// The mesh of another object. It shares the owner's pivot, so the source can
        /// stay beside the original in the scene. Its placement is ignored.
        case authored(ObjectID)

        public var objectID: ObjectID? {
            if case .authored(let id) = self { return id }
            return nil
        }
    }

    public var id: UUID
    public var source: Source
    /// This level replaces the previous one when the object's bounds cover less than
    /// this fraction of the screen height.
    public var screenCoverage: Double
    /// Set when the authored object is a set of flat cards that MacPoly drew from the owner.
    public var picture: FarPicture?

    public init(id: UUID = UUID(), source: Source, screenCoverage: Double, picture: FarPicture? = nil) {
        self.id = id
        self.source = source
        self.screenCoverage = screenCoverage
        self.picture = picture
    }
}

/// Flat cards with pictures of an object from several sides, which stand in for it far away. This remembers how they were drawn.
public struct FarPicture: Codable, Hashable, Sendable {
    public static let cardRange = 1...3

    /// Upright cards, each with a picture for its front and its back.
    public var cards: Int
    /// One more card for a camera that looks down.
    public var fromAbove: Bool
    /// Points of the images along the longest side of the object.
    public var pixels: Int
    /// Fingerprint of the look that was drawn. Another one means that the cards are out of date.
    public var madeFrom: String

    public init(cards: Int, fromAbove: Bool, pixels: Int, madeFrom: String) {
        self.cards = cards
        self.fromAbove = fromAbove
        self.pixels = pixels
        self.madeFrom = madeFrom
    }
}

public enum CollisionGeometry: Hashable, Sendable {
    /// Full edge lengths in metres.
    case box(size: SIMD3<Double>)
    case sphere(radius: Double)
    /// Along local Y. The height includes both caps.
    case capsule(radius: Double, height: Double)
    /// The hull of the owner, or of a separate object modelled in place.
    case convexHull(source: ObjectID? = nil)
    /// Exact triangles. Engines accept these for static bodies only.
    case mesh(source: ObjectID? = nil)
    /// The convex solid around these corners. Several of them follow a hollow shape.
    case fittedHull(points: [SIMD3<Double>])

    public var sourceObjectID: ObjectID? {
        switch self {
        case .convexHull(let id), .mesh(let id): return id
        default: return nil
        }
    }

    public var displayName: String {
        switch self {
        case .box: return "Box"
        case .sphere: return "Sphere"
        case .capsule: return "Capsule"
        case .convexHull: return "Convex Hull"
        case .mesh: return "Mesh"
        case .fittedHull: return "Fitted Hull"
        }
    }

    public var isFittedHull: Bool {
        if case .fittedHull = self { return true }
        return false
    }

    func replacingSource(_ id: ObjectID) -> CollisionGeometry {
        switch self {
        case .convexHull: return .convexHull(source: id)
        case .mesh: return .mesh(source: id)
        default: return self
        }
    }
}

/// One solid of an object's physics body, in the owner's local space.
public struct CollisionShape: Hashable, Sendable, Identifiable {
    public var id: UUID
    public var geometry: CollisionGeometry
    /// Places the shape relative to the owner's pivot. Scale stays one: sizes belong to the geometry.
    public var transform: Transform
    /// A box, sphere or capsule that is fitted to the mesh again whenever it is used. Off for a size set by hand.
    /// The stored size is then only the one from the last fit.
    public var followsMesh: Bool

    public init(id: UUID = UUID(), geometry: CollisionGeometry, transform: Transform = .identity, followsMesh: Bool = false) {
        self.id = id
        self.geometry = geometry
        self.transform = transform
        self.followsMesh = followsMesh
    }

    /// The same shape around these points if it follows the mesh, and itself otherwise.
    public func refitted(to points: @autoclosure () -> [SIMD3<Double>]) -> CollisionShape {
        guard followsMesh else { return self }
        let kind: Fit
        switch geometry {
        case .box: kind = .box
        case .sphere: kind = .sphere
        case .capsule: kind = .capsule
        case .convexHull, .mesh, .fittedHull: return self
        }
        guard var fresh = try? Self.fitting(kind, to: points()) else { return self }
        fresh.id = id
        return fresh
    }

    func validate() throws {
        try transform.validate()
        guard transform.scale == .one else {
            throw PolyCoreError.invalidOperation("Set the collision size instead of scaling its placement.")
        }
        let valid: Bool
        switch geometry {
        case .box(let size): valid = size.isFinite && simd_reduce_min(size) > 1e-6
        case .sphere(let radius): valid = radius.isFinite && radius > 1e-6
        case .capsule(let radius, let height):
            valid = radius.isFinite && radius > 1e-6 && height.isFinite && height >= radius * 2
        case .convexHull, .mesh:
            guard transform == .identity else {
                throw PolyCoreError.invalidOperation("Hull and mesh collision follow their source geometry. Move the source instead.")
            }
            valid = true
        case .fittedHull(let points):
            guard (4...ConvexHull.gameVertexLimit).contains(points.count), points.allSatisfy(\.isFinite), Self.spansVolume(points) else {
                throw PolyCoreError.invalidOperation("A fitted hull needs 4 to \(ConvexHull.gameVertexLimit) corners that do not lie in one plane. Fit it again.")
            }
            valid = true
        }
        guard valid else {
            throw PolyCoreError.invalidOperation("Collision sizes must be positive. A capsule is at least as tall as it is wide.")
        }
    }

    /// Cheaper than building the hull, because every edit checks this.
    private static func spansVolume(_ points: [SIMD3<Double>]) -> Bool {
        let a = points[0]
        guard let b = points.max(by: { simd_distance_squared($0, a) < simd_distance_squared($1, a) }) else { return false }
        let line = b - a, extent = simd_length(line)
        guard extent > 1e-6 else { return false }
        let normal = points.map { simd_cross(line, $0 - a) }.max { simd_length_squared($0) < simd_length_squared($1) } ?? .zero
        guard simd_length(normal) > extent * extent * 1e-7 else { return false }
        return points.contains { abs(simd_dot(simd_normalize(normal), $0 - a)) > extent * 1e-7 }
    }
}

// MARK: - Fitting

public extension CollisionShape {
    enum Fit: String, CaseIterable, Sendable, Codable {
        case box, sphere, capsule, convexHull = "convex", mesh

        public var displayName: String {
            switch self {
            case .box: return "Box"
            case .sphere: return "Sphere"
            case .capsule: return "Capsule"
            case .convexHull: return "Convex Hull"
            case .mesh: return "Mesh"
            }
        }
    }

    /// The smallest shape of this kind that encloses every point, up to its axis choice.
    static func fitting(_ kind: Fit, to points: [SIMD3<Double>]) throws -> CollisionShape {
        guard let first = points.first, points.allSatisfy(\.isFinite) else {
            throw PolyCoreError.invalidOperation("Add geometry before fitting a collision shape.")
        }
        var low = first, high = first
        for p in points { low = simd_min(low, p); high = simd_max(high, p) }
        let centre = (low + high) / 2, size = high - low
        // Flat geometry still needs a solid. One millimetre is thin but stable in physics engines.
        let thickness = 1e-3
        let place = Transform(translation: centre)
        switch kind {
        case .convexHull: return .init(geometry: .convexHull())
        case .mesh: return .init(geometry: .mesh())
        case .box: return .init(geometry: .box(size: simd_max(size, .init(repeating: thickness))), transform: place, followsMesh: true)
        case .sphere:
            let radius = points.map { simd_distance($0, centre) }.max() ?? 0
            return .init(geometry: .sphere(radius: max(radius, thickness)), transform: place, followsMesh: true)
        case .capsule:
            let axis = size.y >= size.x && size.y >= size.z ? 1 : (size.x >= size.z ? 0 : 2)
            let offsets = points.map { p -> (along: Double, across: Double) in
                var d = p - centre
                let along = abs(d[axis])
                d[axis] = 0
                return (along, simd_length(d))
            }
            let radius = max(offsets.map(\.across).max() ?? 0, thickness)
            // Each point needs the nearer cap centre to lie within one radius of it.
            let half = offsets.map { $0.along - max(0, radius * radius - $0.across * $0.across).squareRoot() }.max() ?? 0
            let turn: Quatd
            switch axis {
            case 0: turn = Quatd(axis: [0, 0, 1], angleRadians: -.pi / 2)
            case 2: turn = Quatd(axis: [1, 0, 0], angleRadians: .pi / 2)
            default: turn = .identity
            }
            return .init(geometry: .capsule(radius: radius, height: 2 * (max(0, half) + radius)),
                         transform: Transform(translation: centre, rotation: turn), followsMesh: true)
        }
    }

    /// Triangles or quads in the owner's local space. `source` supplies hull and mesh
    /// geometry, already expressed in that space.
    func polygons(source: () throws -> MeshHandle) throws -> MeshHandle {
        var points = [SIMD3<Double>](), counts = [UInt32](), corners = [UInt32]()
        func face(_ ids: [Int]) {
            counts.append(UInt32(ids.count))
            corners += ids.map(UInt32.init)
        }
        switch geometry {
        case .mesh:
            return try source()
        case .convexHull:
            let mesh = try source()
            // Vertices borrow the mesh's memory.
            let cloud = withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }
            let hull = try ConvexHull(of: cloud)
            points = hull.points
            for t in hull.triangles { face([t.x, t.y, t.z]) }
        case .fittedHull(let corners):
            let hull = try ConvexHull(of: corners)
            points = hull.points
            for t in hull.triangles { face([t.x, t.y, t.z]) }
        case .box(let size):
            for i in 0..<8 {
                points.append(size / 2 * SIMD3(i & 1 == 0 ? -1 : 1, i & 2 == 0 ? -1 : 1, i & 4 == 0 ? -1 : 1))
            }
            for ids in [[0, 4, 6, 2], [1, 3, 7, 5], [0, 1, 5, 4], [2, 6, 7, 3], [0, 2, 3, 1], [4, 5, 7, 6]] { face(ids) }
        case .sphere(let radius):
            Self.capsule(radius: radius, height: radius * 2, points: &points, face: face)
        case .capsule(let radius, let height):
            Self.capsule(radius: radius, height: height, points: &points, face: face)
        }
        let matrix = transform.matrix
        points = points.map { let p = matrix * SIMD4($0, 1); return SIMD3(p.x, p.y, p.z) }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: counts, faceVertexIndices: corners).get().mesh
    }

    private static func capsule(radius: Double, height: Double, points: inout [SIMD3<Double>], face: ([Int]) -> Void) {
        let segments = 16, steps = 4
        let straight = max(0, height / 2 - radius)
        var rings = [(y: Double, r: Double)]()
        for i in 1...steps {
            let angle = Double.pi / 2 * Double(i) / Double(steps)
            rings.append((-straight - radius * cos(angle), radius * sin(angle)))
        }
        // A sphere shares its equator between both halves.
        for i in stride(from: straight > 1e-9 ? steps : steps - 1, through: 1, by: -1) {
            let angle = Double.pi / 2 * Double(i) / Double(steps)
            rings.append((straight + radius * cos(angle), radius * sin(angle)))
        }
        points.append([0, -straight - radius, 0])
        for ring in rings {
            for s in 0..<segments {
                let a = 2 * Double.pi * Double(s) / Double(segments)
                points.append([ring.r * cos(a), ring.y, ring.r * sin(a)])
            }
        }
        points.append([0, straight + radius, 0])
        let top = points.count - 1
        for s in 0..<segments {
            let next = (s + 1) % segments
            face([0, 1 + s, 1 + next])
            for r in 0..<(rings.count - 1) {
                let a = 1 + r * segments, b = a + segments
                face([a + s, b + s, b + next, a + next])
            }
            let last = 1 + (rings.count - 1) * segments
            face([last + s, top, last + next])
        }
    }
}

// MARK: - Coding

extension DetailLevel.Source: Codable {
    private enum CodingKeys: String, CodingKey { case type, ratio, preserveBoundaries, objectID }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "reduced":
            self = .reduced(ratio: try c.decode(Double.self, forKey: .ratio),
                            preserveBoundaries: try c.decode(Bool.self, forKey: .preserveBoundaries))
        case "authored": self = .authored(try c.decode(ObjectID.self, forKey: .objectID))
        case let other: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown detail level source '\(other)'.")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .reduced(let ratio, let preserve):
            try c.encode("reduced", forKey: .type)
            try c.encode(ratio, forKey: .ratio)
            try c.encode(preserve, forKey: .preserveBoundaries)
        case .authored(let id):
            try c.encode("authored", forKey: .type)
            try c.encode(id, forKey: .objectID)
        }
    }
}

extension CollisionShape: Codable {
    private enum CodingKeys: String, CodingKey { case id, geometry, translation, rotation, followsMesh }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let q = try c.decode([Double].self, forKey: .rotation)
        guard q.count == 4 else {
            throw DecodingError.dataCorruptedError(forKey: .rotation, in: c, debugDescription: "Use an XYZW quaternion.")
        }
        self.init(id: try c.decode(UUID.self, forKey: .id), geometry: try c.decode(CollisionGeometry.self, forKey: .geometry),
                  transform: Transform(translation: try c.decode(SIMD3<Double>.self, forKey: .translation),
                                       rotation: Quatd(x: q[0], y: q[1], z: q[2], w: q[3])),
                  followsMesh: try c.decodeIfPresent(Bool.self, forKey: .followsMesh) ?? false)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(geometry, forKey: .geometry)
        try c.encode(transform.translation, forKey: .translation)
        let q = transform.rotation
        try c.encode([q.x, q.y, q.z, q.w], forKey: .rotation)
        if followsMesh { try c.encode(true, forKey: .followsMesh) }
    }
}

extension CollisionGeometry: Codable {
    private enum CodingKeys: String, CodingKey { case type, size, radius, height, objectID, points }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "box": self = .box(size: try c.decode(SIMD3<Double>.self, forKey: .size))
        case "sphere": self = .sphere(radius: try c.decode(Double.self, forKey: .radius))
        case "capsule": self = .capsule(radius: try c.decode(Double.self, forKey: .radius), height: try c.decode(Double.self, forKey: .height))
        case "convex": self = .convexHull(source: try c.decodeIfPresent(ObjectID.self, forKey: .objectID))
        case "mesh": self = .mesh(source: try c.decodeIfPresent(ObjectID.self, forKey: .objectID))
        case "hull": self = .fittedHull(points: try c.decode([SIMD3<Double>].self, forKey: .points))
        case let other: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown collision type '\(other)'.")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .box(let size):
            try c.encode("box", forKey: .type)
            try c.encode(size, forKey: .size)
        case .sphere(let radius):
            try c.encode("sphere", forKey: .type)
            try c.encode(radius, forKey: .radius)
        case .capsule(let radius, let height):
            try c.encode("capsule", forKey: .type)
            try c.encode(radius, forKey: .radius)
            try c.encode(height, forKey: .height)
        case .convexHull(let id):
            try c.encode("convex", forKey: .type)
            try c.encodeIfPresent(id, forKey: .objectID)
        case .mesh(let id):
            try c.encode("mesh", forKey: .type)
            try c.encodeIfPresent(id, forKey: .objectID)
        case .fittedHull(let points):
            try c.encode("hull", forKey: .type)
            try c.encode(points, forKey: .points)
        }
    }
}

// MARK: - Document

public extension DocumentSnapshot {
    /// True when any object carries detail levels or collision.
    @discardableResult
    func validateGameAssets() throws -> Bool {
        var found = false
        for object in objects.values {
            guard let spec = object.gameAsset else { continue }
            guard !spec.isEmpty else { throw PolyCoreError.invalidOperation("‘\(object.name)’ has an empty game asset record.") }
            try spec.validate(owner: object.id, in: self)
            found = true
        }
        return found
    }
}
