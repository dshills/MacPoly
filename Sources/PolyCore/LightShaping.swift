import Foundation
import simd

/// The outline of an area light.
public enum LightOutline: String, Sendable, Hashable, Codable, CaseIterable {
    case rectangle, ellipse
}

/// Which objects a light falls on. Objects keep their place here when they are renamed or reordered.
public enum LightReach: Sendable, Hashable, Codable {
    case everything
    /// An empty list means that the light falls on nothing.
    case only([ObjectID])
    case except([ObjectID])

    public var objects: [ObjectID] {
        switch self {
        case .everything: []
        case .only(let ids), .except(let ids): ids
        }
    }

    public func includes(_ object: ObjectID) -> Bool {
        switch self {
        case .everything: true
        case .only(let ids): ids.contains(object)
        case .except(let ids): !ids.contains(object)
        }
    }

    /// Sorted, without repeats. Leaving out nothing is the same as falling on everything.
    public func mapping(_ change: ([ObjectID]) -> [ObjectID]) -> LightReach {
        switch self {
        case .everything: return .everything
        case .only(let ids): return .only(Array(Set(change(ids))).sorted())
        case .except(let ids):
            let rest = Array(Set(change(ids))).sorted()
            return rest.isEmpty ? .everything : .except(rest)
        }
    }
}

/// Size, warmth, strength and reach of one light, on top of its kind, color and intensity.
public struct LightShaping: Sendable, Hashable, Codable {
    public static let radiusRange = 0.0...1000.0
    public static let sunAngleRange = 0.0...90.0
    public static let temperatureRange = 1700.0...20_000.0
    public static let exposureRange = -20.0...20.0
    public static let groupLengthLimit = 64
    /// The width of the real sun in the sky, in degrees.
    public static let realSunAngle = 0.53
    /// The width that a new sun starts with, in degrees. About three real suns, so that soft edges show on small things too.
    public static let newSunAngle = 1.5
    /// Whether nobody has shaped this sun: it is as old projects have it, or as new ones start.
    public var isUntouchedSun: Bool { self == .standard || self == LightShaping(sunAngleDegrees: Self.newSunAngle) }
    /// The radius that a new bulb or spot starts with, in meters.
    public static let newLampRadius = 0.05
    /// The temperature that leaves the color of a light as it is.
    public static let neutralKelvin = 6500.0
    /// Lights exactly like a light from before these settings were stored.
    public static let standard = LightShaping()

    /// Radius in meters of the ball that a point or spot light shines from. Zero gives hard shadows.
    public var sourceRadius: Double
    /// Width of a sun in the sky, in degrees. Zero gives hard shadows.
    public var sunAngleDegrees: Double
    public var outline: LightOutline
    /// Nil uses the color alone. A temperature multiplies it, without making the light brighter or darker.
    public var temperatureKelvin: Double?
    /// Each step up doubles the light.
    public var exposureStops: Double
    public var reach: LightReach
    /// Lights with the same group name can be mixed together after rendering.
    public var group: String?
    /// A measured lamp or a picture that shapes the light.
    public var pattern: LightPattern?

    public init(sourceRadius: Double = 0, sunAngleDegrees: Double = 0, outline: LightOutline = .rectangle,
                temperatureKelvin: Double? = nil, exposureStops: Double = 0, reach: LightReach = .everything, group: String? = nil,
                pattern: LightPattern? = nil) {
        self.sourceRadius = sourceRadius
        self.sunAngleDegrees = sunAngleDegrees
        self.outline = outline
        self.temperatureKelvin = temperatureKelvin
        self.exposureStops = exposureStops
        self.reach = reach
        self.group = group
        self.pattern = pattern
    }

    /// Formats with point lights only cannot store this.
    public var losesDetailAsPoint: Bool {
        sourceRadius > 0 || sunAngleDegrees > 0 || outline != .rectangle || reach != .everything || pattern != nil
    }

    /// Multiplies the intensity.
    public var gain: Double { exposureStops == 0 ? 1 : exp2(exposureStops) }

    /// Multiplies the linear color.
    public var tint: SIMD3<Double> { temperatureKelvin.map(Self.tint(kelvin:)) ?? SIMD3(1, 1, 1) }

    /// The linear sRGB color of a glowing body, relative to one at 6,500 K and equally bright to the eye.
    public static func tint(kelvin: Double) -> SIMD3<Double> {
        guard kelvin.isFinite, kelvin != neutralKelvin else { return SIMD3(1, 1, 1) }
        let raw = simd_max(glow(kelvin) / glow(neutralKelvin), .zero)
        return raw / simd_dot(raw, SIMD3(0.2126, 0.7152, 0.0722))
    }

    /// Linear sRGB at a luminance of 1, from the cubic fit to the Planckian locus by Kim et al. (2002).
    private static func glow(_ kelvin: Double) -> SIMD3<Double> {
        let t = min(max(kelvin, temperatureRange.lowerBound), temperatureRange.upperBound)
        let i = 1000 / t
        let x = t <= 4000
            ? ((-0.2661239 * i - 0.2343589) * i + 0.8776956) * i + 0.179910
            : ((-3.0258469 * i + 2.1070379) * i + 0.2226347) * i + 0.240390
        let y = t <= 2222
            ? ((-1.1063814 * x - 1.34811020) * x + 2.18555832) * x - 0.20219683
            : t <= 4000
                ? ((-0.9549476 * x - 1.37418593) * x + 2.09137015) * x - 0.16748867
                : ((3.0817580 * x - 5.87338670) * x + 3.75112997) * x - 0.37001483
        let X = x / y, Z = (1 - x - y) / y
        return SIMD3(3.2404542 * X - 1.5371385 - 0.4985314 * Z,
                     -0.9692660 * X + 1.8760108 + 0.0415560 * Z,
                     0.0556434 * X - 0.2040259 + 1.0572252 * Z)
    }

    public func validate() throws {
        func check(_ value: Double, _ range: ClosedRange<Double>, _ message: String) throws {
            guard range.contains(value) else { throw PolyCoreError.invalidOperation(message) }
        }
        try check(sourceRadius, Self.radiusRange, "The size of a light must be 0 to 1,000 m.")
        try check(sunAngleDegrees, Self.sunAngleRange, "The width of a sun must be 0 to 90 degrees.")
        try check(exposureStops, Self.exposureRange, "The exposure of a light must be -20 to 20 stops.")
        if let temperatureKelvin {
            try check(temperatureKelvin, Self.temperatureRange, "The temperature of a light must be 1,700 to 20,000 K.")
        }
        if let group {
            guard group == group.trimmingCharacters(in: .whitespacesAndNewlines), (1...Self.groupLengthLimit).contains(group.count),
                  !group.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw PolyCoreError.invalidOperation("Name a light group with 1 to 64 characters, without spaces around them.")
            }
        }
    }

    /// One line of stable text for the document hash.
    public var fingerprint: String {
        let ids = reach.objects.map(\.uuidString).joined(separator: ",")
        let mode = switch reach { case .everything: "all"; case .only: "only"; case .except: "except" }
        let numbers = [sourceRadius, sunAngleDegrees, temperatureKelvin ?? -1, exposureStops].map { String($0.bitPattern, radix: 16) }
        let shape = switch pattern {
        case nil: "plain"
        case .picture(let id): "picture:" + id.uuidString
        case .profile(let profile): "profile:\(profile.columns):" + ImageResource.computeSHA256Hex(profile.packed) + ":" + profile.name
        }
        return (numbers + [outline.rawValue, mode, ids, group.map { "group:" + $0 } ?? "none", shape]).joined(separator: "|")
    }
}

public extension LightData {
    /// Linear color after the temperature.
    var effectiveColor: SIMD3<Double> { shaping.temperatureKelvin == nil ? color : color * shaping.tint }
    /// Intensity after the exposure.
    var effectiveIntensity: Double { shaping.exposureStops == 0 ? intensity : intensity * shaping.gain }
}

public extension DocumentSnapshot {
    /// Any setting that needs the lights feature of a project.
    var usesLightShaping: Bool {
        environment.sunSky != nil || objects.values.contains { object in
            if case .light(let light) = object.kind { return light.shaping != .standard }
            return false
        }
    }
}

extension DocumentSnapshot {
    /// Forgets deleted objects in what each light falls on. Returns the lights that changed.
    mutating func removeFromLightReach(_ gone: Set<ObjectID>) -> [ObjectID] {
        if let sun = environment.sunSky?.sunLightID, gone.contains(sun) { environment.sunSky?.sunLightID = nil }
        var changed = [ObjectID]()
        for (id, object) in objects {
            guard case .light(var light) = object.kind else { continue }
            let next = light.shaping.reach.mapping { ids in ids.filter { !gone.contains($0) } }
            guard next != light.shaping.reach else { continue }
            light.shaping.reach = next
            objects[id]?.kind = .light(light)
            changed.append(id)
        }
        return changed.sorted()
    }

    /// Copies stay lit like their originals. A light that falls only on some objects and is copied with them
    /// falls on the copies instead.
    mutating func copyLightReach(_ copies: [ObjectID: ObjectID]) -> [ObjectID] {
        let newLights = Set(copies.values)
        var changed = [ObjectID]()
        for (id, object) in objects {
            guard case .light(var light) = object.kind, light.shaping.reach != .everything else { continue }
            var moves = false
            if case .only = light.shaping.reach { moves = newLights.contains(id) }
            let next = light.shaping.reach.mapping { ids in
                moves ? ids.map { copies[$0] ?? $0 } : ids + ids.compactMap { copies[$0] }
            }
            guard next != light.shaping.reach else { continue }
            light.shaping.reach = next
            objects[id]?.kind = .light(light)
            changed.append(id)
        }
        return changed.sorted()
    }
}
