import Foundation
import PolyCore
import simd

/// `KHR_lights_punctual` parameters for one scene light.
///
/// The extension measures directional lights in lux and local lights in candela,
/// emits along the node's local -Z axis and gives cone half-angles in radians.
/// MacPoly uses the same axis and half-angles. Its default units also match, so
/// only a scene with calibrated lighting (W/m² and total watts) needs conversion.
struct PunctualLight: Equatable, Sendable {
    static let extensionName = "KHR_lights_punctual"
    /// Peak luminous efficacy, used by glTF exporters to relate radiant and luminous units.
    static let lumensPerWatt = 683.0
    /// The extension requires inner < outer, both representable as Float32.
    private static let coneGap = 1e-6

    enum Shape: Equatable, Sendable {
        case directional
        case point
        case spot(inner: Double, outer: Double)
    }

    var shape: Shape
    var color: SIMD3<Double>
    var intensity: Double
    var range: Double?

    /// Nil for kinds without a punctual form, which are rectangular area lights.
    init?(_ light: LightData, intensity authored: Double, calibrated: Bool) {
        var intensity = max(0, light.shaping.exposureStops == 0 ? authored : authored * light.shaping.gain)
        switch light.kind {
        case .directional:
            shape = .directional
            if calibrated { intensity *= Self.lumensPerWatt }
        case .point:
            shape = .point
            if calibrated { intensity *= Self.lumensPerWatt / (4 * .pi) }
        case .spot(let innerDegrees, let outerDegrees):
            let outer = min(max(outerDegrees * .pi / 180, Self.coneGap), .pi / 2)
            let inner = max(0, min(innerDegrees * .pi / 180, outer - Self.coneGap))
            shape = .spot(inner: inner, outer: outer)
            if calibrated {
                // Same solid angle as the native renderer's smooth cone falloff.
                let mean = (cos(inner) + cos(outer)) / 2
                intensity *= Self.lumensPerWatt / (2 * .pi * max(1e-6, 1 - mean))
            }
        case .area:
            return nil
        }
        // Colors are factors in [0, 1]. Move any excess into the intensity so the
        // emitted radiance is unchanged.
        let tint = simd_max(light.effectiveColor, .zero)
        let peak = max(1, simd_reduce_max(tint))
        color = tint / peak
        self.intensity = intensity * peak
        if case .directional = shape { range = nil } else { range = light.range }
    }

    func json(name: String) -> [String: Any] {
        var result: [String: Any] = [
            "name": name, "color": [color.x, color.y, color.z], "intensity": intensity
        ]
        switch shape {
        case .directional: result["type"] = "directional"
        case .point: result["type"] = "point"
        case .spot(let inner, let outer):
            result["type"] = "spot"
            result["spot"] = ["innerConeAngle": inner, "outerConeAngle": outer]
        }
        if let range { result["range"] = range }
        return result
    }

    /// Reads the root extension into native lights in the default lux/candela units.
    static func parse(root: [String: Any]) throws -> [LightData] {
        guard let value = (root["extensions"] as? [String: Any])?[extensionName] else { return [] }
        guard let entries = (value as? [String: Any])?["lights"] as? [[String: Any]] else {
            throw ExchangeError.invalidInput("\(extensionName) needs a lights array.")
        }
        return try entries.enumerated().map { index, entry in
            func number(_ object: [String: Any], _ key: String, _ fallback: Double) throws -> Double {
                guard let raw = object[key] else { return fallback }
                guard let value = (raw as? NSNumber)?.doubleValue, value.isFinite, value >= 0 else {
                    throw ExchangeError.invalidInput("glTF light[\(index)] has an invalid '\(key)'.")
                }
                return value
            }
            var light = LightData(kind: .point, intensity: try number(entry, "intensity", 1))
            if let raw = entry["color"] {
                guard let c = (raw as? [NSNumber])?.map(\.doubleValue), c.count == 3,
                      c.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
                    throw ExchangeError.invalidInput("glTF light[\(index)] has an invalid 'color'.")
                }
                light.color = [c[0], c[1], c[2]]
            }
            switch entry["type"] as? String {
            case "directional": light.kind = .directional
            case "point": break
            case "spot":
                let cone = entry["spot"] as? [String: Any] ?? [:]
                let inner = try number(cone, "innerConeAngle", 0)
                let outer = try number(cone, "outerConeAngle", .pi / 4)
                // Allow Float32 rounding of π/2.
                guard inner <= outer, outer <= .pi / 2 + 1e-6 else {
                    throw ExchangeError.invalidInput("glTF light[\(index)] has invalid cone angles.")
                }
                let outerDegrees = min(90, outer * 180 / .pi)
                light.kind = .spot(innerConeDegrees: min(outerDegrees, inner * 180 / .pi), outerConeDegrees: outerDegrees)
            default:
                throw ExchangeError.invalidInput("glTF light[\(index)] has an unknown type.")
            }
            if light.kind != .directional, entry["range"] != nil {
                let range = try number(entry, "range", 0)
                guard range > 0 else { throw ExchangeError.invalidInput("glTF light[\(index)] has an invalid 'range'.") }
                light.range = range
            }
            return light
        }
    }

    /// The light index on a node, checked against the root array.
    static func index(node: [String: Any], name: String, count: Int) throws -> Int? {
        guard let value = (node["extensions"] as? [String: Any])?[extensionName] else { return nil }
        guard let number = (value as? [String: Any])?["light"] as? NSNumber,
              let index = Int(exactly: number.doubleValue), (0..<count).contains(index) else {
            throw ExchangeError.invalidInput("glTF node '\(name)' references an out-of-bounds light.")
        }
        return index
    }
}
