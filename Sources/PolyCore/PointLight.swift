import Foundation
import simd

/// Light and shadow that were traced once and kept in the points of a mesh, without an image and without a second UV map.
///
/// It lies in a color layer that people do not see, so that painted colors stay as they are. Being part of the mesh, it goes along with
/// copies, joins and other projects. The name of the layer holds what it was traced for. Joined shapes can have several such layers.
/// Corners that a layer does not know are white in it, so all of them multiplied give the light of every part.
public struct PointLightMark: Sendable, Hashable {
    static let prefix = "~light:"
    static let keptName = prefix + "kept"

    public var samples: Int
    public var bounces: Int
    public var lamps: String
    public var shape: String
    public var place: String

    public init(samples: Int, bounces: Int, lamps: String, shape: String, place: String) {
        self.samples = samples
        self.bounces = bounces
        self.lamps = lamps
        self.shape = shape
        self.place = place
    }

    var layerName: String { Self.prefix + "\(samples):\(bounces):\(lamps):\(shape):\(place)" }

    init?(layerName: String) {
        guard layerName.hasPrefix(Self.prefix) else { return nil }
        let parts = layerName.dropFirst(Self.prefix.count).split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5, let samples = Int(parts[0]), let bounces = Int(parts[1]),
              LightBakeSettings.sampleCounts.contains(samples), LightBakeSettings.bounceCounts.contains(bounces) else { return nil }
        self.init(samples: samples, bounces: bounces, lamps: parts[2], shape: parts[3], place: parts[4])
    }

    /// Rays and bounces to trace it again.
    public var settings: LightBakeSettings { LightBakeSettings(samples: samples, bounces: bounces) }
}

public extension MeshHandle {
    private var lightLayers: [MeshLayerInfo] { allColorLayers.filter { $0.name.hasPrefix(PointLightMark.prefix) } }

    var hasPointLight: Bool { hasCustomLayers && !lightLayers.isEmpty }

    /// What the light was traced for. Empty for light that is kept without comparing.
    var pointLightMarks: [PointLightMark] { hasCustomLayers ? lightLayers.compactMap { PointLightMark(layerName: $0.name) } : [] }

    /// Light for every corner, as what a white surface there would send back.
    var pointLight: [SIMD3<Float>]? {
        guard hasCustomLayers else { return nil }
        var result: [SIMD3<Float>]?
        for layer in lightLayers {
            guard let values = cornerColors(layerID: layer.id) else { continue }
            if let known = result { result = zip(known, values).map { $0 * $1.lowThree } } else { result = values.map(\.lowThree) }
        }
        return result
    }

    /// Replaces all light in the points, or takes it away. Without a mark it is never called out of date.
    func settingPointLight(_ light: [SIMD3<Float>]?, mark: PointLightMark? = nil) throws -> MeshHandle {
        var next = self
        for layer in lightLayers { next = try next.removingRawColorLayer(layer.id) }
        guard let light else { return next }
        guard next.canAddColorLayer else {
            throw PolyCoreError.invalidOperation("This shape has too many color layers to hold light as well. Delete one of them first.")
        }
        return try next.addingRawColorLayer(name: mark?.layerName ?? PointLightMark.keptName, colors: light.map { SIMD4($0, 1) })
    }

    /// The color layers as files for games carry them, the one that shows first. Light darkens or brightens that one.
    /// `scale` keeps bright light within what a file can hold. Nil when a layer is incomplete.
    func deliveredColors(lightScale scale: Float) -> [(name: String, values: [SIMD4<Float>])]? {
        var result = [(name: String, values: [SIMD4<Float>])]()
        for layer in colorLayers.sorted(by: { $0.render != $1.render ? $0.render : $0.id < $1.id }) {
            guard let values = cornerColors(layerID: layer.id) else { return nil }
            result.append((layer.name, values))
        }
        guard let light = pointLight else { return result }
        if result.isEmpty { result = [("Light", [SIMD4<Float>](repeating: .one, count: light.count))] }
        guard result[0].values.count == light.count else { return nil }
        result[0].values = zip(result[0].values, light).map { $0 * SIMD4($1 * scale, 1) }
        return result
    }
}

private extension SIMD4<Float> {
    var lowThree: SIMD3<Float> { SIMD3(x, y, z) }
}

public extension MaterialResource {
    /// Glow and glass are lost in an unlit material.
    var needsEngineLight: Bool { emissiveFactor.max() > 0 || transmissionFactor > 0 }
}

public extension DocumentSnapshot {
    var hasPointLight: Bool { meshes.values.contains(where: \.hasPointLight) }

    /// Light in images or in points.
    var hasBakedLight: Bool { materials.values.contains { $0.bakedLight != nil } || hasPointLight }

    /// What full white in the colors of an exported file stands for. One, unless light is brighter than that somewhere.
    /// Counts the whole project, so that objects from separate files fit together.
    var pointLightPeak: Double {
        Double(meshes.values.reduce(Float(1)) { max($0, $1.pointLight?.reduce(0) { max($0, $1.max()) } ?? 0) })
    }

    /// What to know about light in the colors of a file with these objects, or with all of them. Nil when they have none.
    /// With `unlit`, the file gives them materials that no lamp of the engine changes.
    func pointLightNote(_ ids: Set<ObjectID>? = nil, unlit: Bool = false) -> String? {
        let data = objects.filter { ids?.contains($0.key) ?? true }.compactMap { $0.value.kind.meshData }.filter { meshes[$0.meshID]?.hasPointLight == true }
        guard !data.isEmpty else { return unlit ? "Nothing here has light in its points, so no material became unlit." : nil }
        let peak = pointLightPeak, more = peak > 1.0005 ? " Multiply by \(peak.formatted(.number.precision(.significantDigits(3)).locale(Locale(identifier: "en_US_POSIX")))) for its full strength." : ""
        if unlit {
            let kept = Set(data.flatMap { $0.materialSlots.compactMap { $0 } }).compactMap { materials[$0] }.filter(\.needsEngineLight).map(\.name).sorted()
            return "Light in the points is part of the vertex colors, and unlit materials (KHR_materials_unlit) keep lamps in the engine away from it.\(more)"
                + (kept.isEmpty ? "" : " An unlit material cannot glow or be glass, so these stay as they are: \(kept.joined(separator: ", ")).")
        }
        return "Light in the points is part of the vertex colors. Show these objects with an unlit material, or lamps in the engine light them twice.\(more)"
    }
}
