import Foundation
import simd

/// What a bake was made from, so that a later change can be noticed, and how, so that it can be made again.
/// Projects from before this was kept have none, and their bakes are never called old.
public struct BakeRecord: Codable, Hashable, Sendable {
    /// The form of an object at the time of the bake, and where it stood.
    public struct Source: Codable, Hashable, Sendable {
        public var object: ObjectID
        public var shape: String
        /// Three rows of a matrix: into the world for baked light, into the space of the light model for a detailed one.
        public var place: [Double]

        public init(object: ObjectID, shape: String, place: [Double]) {
            self.object = object
            self.shape = shape
            self.place = place
        }

        public func matches(_ other: Source) -> Bool {
            guard shape == other.shape, place.count == other.place.count else { return false }
            return zip(place, other.place).allSatisfy { abs($0 - $1) <= 2e-5 * max(1, abs($0)) }
        }
    }

    public struct Part: Codable, Hashable, Sendable {
        /// The object that shows the bake. Its place only counts for light.
        public var low: Source
        public var high: [Source]

        public init(low: Source, high: [Source] = []) {
            self.low = low
            self.high = high
        }
    }

    public indirect enum Recipe: Codable, Hashable, Sendable {
        case light(LightBakeSettings)
        case detail(DetailBakeSettings)

        private enum CodingKeys: String, CodingKey { case light, detail }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let settings = try c.decodeIfPresent(LightBakeSettings.self, forKey: .light) { self = .light(settings) }
            else { self = .detail(try c.decode(DetailBakeSettings.self, forKey: .detail)) }
        }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .light(let settings): try c.encode(settings, forKey: .light)
            case .detail(let settings): try c.encode(settings, forKey: .detail)
            }
        }
    }

    public var parts: [Part]
    /// The lamps and the sky, for baked light.
    public var lamps: String?
    public var recipe: Recipe

    public init(parts: [Part], lamps: String? = nil, recipe: Recipe) {
        self.parts = parts
        self.lamps = lamps
        self.recipe = recipe
    }

    public static let maximumSources = 4096

    public func validate() throws {
        let sources = parts.flatMap { [$0.low] + $0.high }
        guard !parts.isEmpty, parts.count <= TextureSetSettings.maximumObjects, sources.count <= Self.maximumSources,
              sources.allSatisfy({ $0.shape.utf8.count <= 200 && ($0.place.isEmpty || $0.place.count == 12) && $0.place.allSatisfy(\.isFinite) }),
              (lamps?.utf8.count ?? 0) <= 200 else { throw PolyCoreError.invalidOperation("Invalid record of a bake.") }
        switch recipe {
        case .light(let settings): try settings.validate()
        case .detail(let settings): try settings.validate()
        }
    }

    // MARK: Marks

    /// Rounded, so that saving changes nothing.
    public static func rows(_ m: simd_double4x4) -> [Double] {
        (0..<3).flatMap { row in (0..<4).map { column in
            let value = (m[column][row] * 1e6).rounded() / 1e6
            return value == 0 ? 0 : value
        } }
    }

    /// The same for the same place in the world.
    public static func placeMark(_ m: simd_double4x4) -> String {
        var hash = Stir()
        for value in rows(m) { hash.add(value, step: 1e4) }
        return String(hash.value, radix: 16)
    }

    /// The same for the same shape with the same UV map. Pass nil for a detailed model, whose map does not matter.
    public static func shape(of mesh: MeshHandle, uvLayer: UInt32?) -> String {
        var mark = GameAssetSpec.fingerprint(of: mesh)
        guard let uvLayer, let map = mesh.uvCoordinates(layerID: uvLayer) else { return mark }
        withExtendedLifetime(mesh) {
            var sum: UInt64 = 0
            var places = [UInt64: UInt64](minimumCapacity: mesh.vertexCount)
            for vertex in mesh.vertices {
                var hash = Stir()
                for value in [vertex.position.x, vertex.position.y, vertex.position.z] { hash.add(value, step: 1e5) }
                places[vertex.id] = hash.value
            }
            for (i, corner) in mesh.corners.enumerated() where i < map.count {
                var hash = Stir(value: places[corner.vertexID] ?? 0)
                hash.add(Double(map[i].x), step: 1e5); hash.add(Double(map[i].y), step: 1e5)
                sum &+= hash.value
            }
            mark += "-" + String(sum, radix: 16)
        }
        return mark
    }

    fileprivate struct Stir {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325

        mutating func add(_ bits: UInt64) {
            value = (value ^ bits) &* 0x9e37_79b9_7f4a_7c15
            value ^= value >> 29
        }

        mutating func add(_ number: Double, step: Double) {
            let n = (number * step).rounded()
            add(UInt64(bitPattern: abs(n) < 9e18 ? Int64(n) : 0))
        }

        mutating func add(_ text: String) { for byte in text.utf8 { add(UInt64(byte)) } }
    }
}

extension DocumentSnapshot {
    /// Every lamp that counts for baked light, and the sky. Names each value by hand, so that new settings of a lamp do not make old bakes look changed.
    public var lampMark: String {
        var sum: UInt64 = 0
        for (id, object) in objects {
            guard case .light(let light) = object.kind, object.renderVisible, light.intensity > 0 else { continue }
            var hash = BakeRecord.Stir()
            hash.add(id.uuidString)
            for value in BakeRecord.rows(worldMatrix(objectID: id)) { hash.add(value, step: 1e4) }
            for value in [light.color.x, light.color.y, light.color.z, light.intensity, light.range ?? -1] { hash.add(value, step: 1e6) }
            hash.add(light.castsShadows ? 1 : 0)
            switch light.kind {
            case .directional: hash.add(1)
            case .point: hash.add(2)
            case .spot(let inner, let outer): hash.add(3); hash.add(inner, step: 1e4); hash.add(outer, step: 1e4)
            case .area(let width, let height): hash.add(4); hash.add(width, step: 1e5); hash.add(height, step: 1e5)
            }
            // Left out for a plain lamp, so that bakes from before lamps had these keep their mark. A group only mixes finished pictures.
            var shaping = light.shaping
            shaping.group = nil
            if shaping != .standard {
                hash.add("shaping")
                for value in [shaping.sourceRadius, shaping.sunAngleDegrees, shaping.temperatureKelvin ?? -1, shaping.exposureStops] { hash.add(value, step: 1e5) }
                hash.add(shaping.outline.rawValue)
                let reach = switch shaping.reach { case .everything: "all"; case .only: "only"; case .except: "except" }
                hash.add(reach + shaping.reach.objects.map(\.uuidString).joined())
                switch shaping.pattern {
                case nil: break
                case .picture(let id): hash.add("picture" + (images[id]?.sha256 ?? id.uuidString))
                case .profile(let profile): hash.add("profile\(profile.columns)" + ImageResource.computeSHA256Hex(profile.packed))
                }
            }
            sum &+= hash.value
        }
        var sky = BakeRecord.Stir()
        sky.add(environment.hdriImageID.flatMap { images[$0]?.sha256 } ?? (environment.showsSoftAurora ? "soft-aurora" : environment.preset.rawValue))
        sky.add(environment.ambientIntensity, step: 1e6)
        if environment.ambientIntensity > 0 {
            sky.add(environment.hdriRotationDegrees, step: 1e4)
            if environment.fullSkyLight { sky.add("full sky light") }
            if environment.nightLift > 1 { sky.add(environment.nightLift, step: 1e4) }
        }
        if let sun = environment.sunSky {
            sky.add("sun and sky")
            for value in [sun.sunAngles.elevation, sun.sunAngles.azimuth, sun.northDegrees, sun.haze] { sky.add(value, step: 1e4) }
            if sun.starryNight { sky.add("starry night") }
        }
        return String(sum &+ sky.value, radix: 16)
    }
}

// MARK: - Stored settings

extension DetailBakeSettings: Codable {
    private enum CodingKeys: String, CodingKey { case name, maps, size, padding, distance, occlusionSamples, packs, trims, splits }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(name: try c.decode(String.self, forKey: .name), maps: Set(try c.decode([DetailMap].self, forKey: .maps)), size: try c.decode(Int.self, forKey: .size),
                  padding: try c.decode(Int.self, forKey: .padding), distance: try c.decodeIfPresent(Double.self, forKey: .distance),
                  occlusionSamples: try c.decode(Int.self, forKey: .occlusionSamples), packs: try c.decode(Bool.self, forKey: .packs),
                  trims: try c.decode(Bool.self, forKey: .trims), splits: try c.decode(Bool.self, forKey: .splits))
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        // A set has no order, and the same project has to give the same file.
        try c.encode(DetailMap.allCases.filter(maps.contains), forKey: .maps)
        try c.encode(size, forKey: .size)
        try c.encode(padding, forKey: .padding)
        try c.encodeIfPresent(distance, forKey: .distance)
        try c.encode(occlusionSamples, forKey: .occlusionSamples)
        try c.encode(packs, forKey: .packs)
        try c.encode(trims, forKey: .trims)
        try c.encode(splits, forKey: .splits)
    }
}
