import CryptoKit
import Foundation
import simd

public struct DrawingError: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

/// Screen points use pixels with an upper-left origin. Positive z is metric
/// depth. A zero z screen point is a foreground overlay. World points use
/// metres in the scene coordinate system.
public enum DrawingSpace: String, Codable, Sendable { case screen, world }
public enum DrawingInterpolation: String, Codable, CaseIterable, Sendable { case hold, linear, ease }
public enum DrawingMask: String, Codable, CaseIterable, Sendable { case none, inside, outside }

public struct DrawingPoint: Codable, Equatable, Sendable {
    public var position: SIMD3<Double>
    public var pressure: Double
    public init(_ position: SIMD3<Double>, pressure: Double = 1) {
        self.position = position
        self.pressure = pressure
    }
}

/// Material colours are unassociated linear Rec.709 RGBA. Width is the full
/// brush diameter in output pixels at unit pressure.
public struct DrawingMaterial: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var color: SIMD4<Float>
    public var fill: SIMD4<Float>?
    public var width: Double
    public init(id: UUID = UUID(), name: String = "Ink", color: SIMD4<Float> = [0.02,0.04,0.08,1],
                fill: SIMD4<Float>? = nil, width: Double = 5) {
        self.id = id
        self.name = name
        self.color = color
        self.fill = fill
        self.width = width
    }
}

public struct DrawingStroke: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var material: UUID
    public var space: DrawingSpace
    public var points: [DrawingPoint]
    public var closed: Bool
    public init(id: UUID = UUID(), material: UUID, space: DrawingSpace = .screen,
                points: [DrawingPoint], closed: Bool = false) {
        self.id = id
        self.material = material
        self.space = space
        self.points = points
        self.closed = closed
    }
}

public struct DrawingExposure: Identifiable, Codable, Equatable, Sendable {
    public var id: Int { frame }
    public var frame: Int
    public var interpolation: DrawingInterpolation
    public var strokes: [DrawingStroke]
    public init(frame: Int, interpolation: DrawingInterpolation = .hold, strokes: [DrawingStroke] = []) {
        self.frame = frame
        self.interpolation = interpolation
        self.strokes = strokes
    }
}

/// Evaluated after interpolation. These effects leave the original points intact.
public struct DrawingEffects: Codable, Equatable, Sendable {
    public var smoothing: Int = 0
    public var thickness: Double = 1
    public var offset: SIMD2<Double> = .zero
    public var trim: Double = 1
    public init() {}
}

public struct DrawingLayer: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var visible = true
    public var locked = false
    public var opacity: Float = 1
    public var mask = DrawingMask.none
    public var effects = DrawingEffects()
    public var exposures: [DrawingExposure]

    public init(id: UUID = UUID(), name: String = "Ink", exposures: [DrawingExposure] = []) {
        self.id = id
        self.name = name
        self.exposures = exposures
    }

    /// Incompatible contours hold until the next exposure. Identity survives
    /// duplicating an exposure, so reordering strokes cannot exchange paths.
    public func strokes(at frame: Int) -> [DrawingStroke] {
        guard let index = exposures.lastIndex(where: { $0.frame <= frame }) else { return [] }
        let current = exposures[index]
        guard current.frame < frame, index+1 < exposures.count, current.interpolation != .hold else {
            return current.strokes
        }
        let next = exposures[index+1]
        let f = (Double(frame)-Double(current.frame)) / (Double(next.frame)-Double(current.frame))
        let t = current.interpolation == .ease ? f*f*(3 - 2*f) : f
        let targets = Dictionary(next.strokes.map { ($0.id,$0) }, uniquingKeysWith: { first,_ in first })
        return current.strokes.map { source in
            guard let other = targets[source.id], source.space == other.space,
                  source.closed == other.closed, source.points.count == other.points.count else { return source }
            var value = source
            for i in value.points.indices {
                let a = source.points[i], b = other.points[i]
                value.points[i].position = a.position + (b.position - a.position) * t
                value.points[i].pressure = a.pressure + (b.pressure - a.pressure) * t
            }
            return value
        }
    }

    /// Insert an editable key from the evaluated exposure or a blank cel.
    /// Existing keys are never replaced implicitly.
    @discardableResult
    public mutating func expose(at frame: Int, blank: Bool = false) throws -> Int {
        guard !locked else { throw DrawingError("Unlock the layer before editing.") }
        if let index = exposures.firstIndex(where: { $0.frame == frame }) { return index }
        let index = exposures.firstIndex(where: { $0.frame > frame }) ?? exposures.count
        let strokes = blank ? [] : strokes(at: frame)
        let mode = index > 0 ? exposures[index-1].interpolation : .hold
        exposures.insert(.init(frame: frame, interpolation: mode, strokes: strokes), at: index)
        return index
    }
}

public struct DrawingProject: Codable, Equatable, Sendable {
    public var version = 1
    public var width, height: Int
    public var rate: RationalRate
    public var start, end: Int
    public var layers: [DrawingLayer]
    public var materials: [DrawingMaterial]

    public init(width: Int, height: Int, rate: RationalRate, start: Int = 0, end: Int = 239,
                layers: [DrawingLayer] = [.init()], materials: [DrawingMaterial] = [.init()]) {
        self.width = width
        self.height = height
        self.rate = rate
        self.start = start
        self.end = end
        self.layers = layers
        self.materials = materials
    }

    public var requiresMatte: Bool {
        layers.contains { $0.visible && $0.opacity > 0 && $0.mask != .none }
    }

    public var hasWorldStrokes: Bool {
        layers.contains { layer in layer.visible && layer.exposures.contains { $0.strokes.contains { $0.space == .world } } }
    }

    public func validate() throws {
        func named(_ name: String) -> Bool { (1...256).contains(name.utf8.count) }
        func valid(_ c: SIMD4<Float>) -> Bool {
            c.x.isFinite && c.y.isFinite && c.z.isFinite && (0...1).contains(c.w)
        }
        guard version == 1, (1...8192).contains(width), (1...8192).contains(height),
              width * height <= 35_389_440, (0.001...1000).contains(rate.value),
              start.magnitude <= 10_000_000, end.magnitude <= 10_000_000, start <= end,
              (1...256).contains(layers.count), (1...4096).contains(materials.count),
              Set(layers.map(\.id)).count == layers.count, Set(materials.map(\.id)).count == materials.count else {
            throw DrawingError("Check drawing version, canvas, frame range and unique layer and material IDs.")
        }
        let ids = Set(materials.map(\.id))
        for material in materials {
            guard named(material.name), valid(material.color), material.fill.map(valid) ?? true,
                  (0...4096).contains(material.width) else { throw DrawingError("Invalid ink colour or width.") }
        }
        var keyCount = 0, pointCount = 0
        for layer in layers {
            let fx = layer.effects
            guard named(layer.name), (0...1).contains(layer.opacity), (0...12).contains(fx.smoothing),
                  (0...32).contains(fx.thickness), (0...1).contains(fx.trim),
                  abs(fx.offset.x) <= 1e7, abs(fx.offset.y) <= 1e7 else {
                throw DrawingError("Invalid layer or stroke effect.")
            }
            var previous = start - 1
            for key in layer.exposures {
                keyCount += 1
                guard keyCount <= 100_000, key.frame > previous, key.frame <= end,
                      Set(key.strokes.map(\.id)).count == key.strokes.count else {
                    throw DrawingError("Order exposures by frame with unique stroke IDs per key.")
                }
                previous = key.frame
                for stroke in key.strokes {
                    pointCount += stroke.points.count
                    guard pointCount <= 1_000_000, ids.contains(stroke.material),
                          stroke.points.count >= (stroke.closed ? 3 : 1),
                          stroke.points.allSatisfy({ point in
                              let p = point.position
                              return abs(p.x) <= 1e9 && abs(p.y) <= 1e9 && abs(p.z) <= 1e9 &&
                                  (0...1).contains(point.pressure) && (stroke.space == .world || p.z >= 0)
                          }) else { throw DrawingError("Invalid stroke points, material or pressure.") }
                }
            }
        }
    }

    public func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        guard data.count <= 32 << 20 else { throw DrawingError("Drawing exceeds 32 MiB.") }
        return data
    }

    public var digest: String {
        guard let data = try? encoded() else { return "invalid" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func load(_ url: URL) throws -> Self {
        let properties = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard properties.isRegularFile == true, (properties.fileSize ?? .max) <= 32 << 20 else {
            throw DrawingError("Expected a drawing file of at most 32 MiB.")
        }
        let project = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try project.validate()
        return project
    }
}
