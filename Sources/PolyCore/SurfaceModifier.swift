import Foundation
import simd

/// Distances are measured in the receiving object's local coordinate space.
public struct ShrinkwrapSettings: Sendable, Hashable, Codable {
    public var target: ObjectID?
    public var projectionAxis: Axis3D?
    public var negativeDirection: Bool
    public var bidirectional: Bool
    public var offset: Double
    public var maxDistance: Double
    public var strength: Double

    public init(target: ObjectID?, projectionAxis: Axis3D? = nil, negativeDirection: Bool = false,
                bidirectional: Bool = true, offset: Double = 0, maxDistance: Double = 0, strength: Double = 1) {
        self.target = target
        self.projectionAxis = projectionAxis
        self.negativeDirection = negativeDirection
        self.bidirectional = bidirectional
        self.offset = offset
        self.maxDistance = maxDistance
        self.strength = strength
    }

    public var direction: SIMD3<Double>? {
        projectionAxis.map { negativeDirection ? -$0.unitVector : $0.unitVector }
    }
}

public struct AttributeTransferSettings: Sendable, Hashable, Codable {
    public var target: ObjectID?
    public var channels: SurfaceTransferChannels
    public var maxDistance: Double

    public init(target: ObjectID?, channels: SurfaceTransferChannels = .uv, maxDistance: Double = 0) {
        self.target = target
        self.channels = channels
        self.maxDistance = maxDistance
    }
}

public struct LatticeSettings: Sendable, Hashable, Codable {
    public var source: LatticeSource
    public var transform: Transform
    public var strength: Double

    public init(source: LatticeSource, transform: Transform, strength: Double = 1) {
        self.source = source
        self.transform = transform
        self.strength = strength
    }
}

public struct WeightedNormalSettings: Sendable, Hashable, Codable {
    public enum Mode: String, CaseIterable, Codable, Hashable, Sendable {
        case faceArea, cornerAngle, faceAreaAndAngle
    }
    public var mode: Mode
    public var weight: Double
    public var threshold: Double
    public var keepSharp: Bool

    public init(mode: Mode = .faceArea, weight: Double = 50, threshold: Double = 0.01, keepSharp: Bool = true) {
        self.mode = mode
        self.weight = weight
        self.threshold = threshold
        self.keepSharp = keepSharp
    }
}

public struct WeldSettings: Sendable, Hashable, Codable {
    public var distance: Double
    public var connectedOnly: Bool

    public init(distance: Double = 0.001, connectedOnly: Bool = false) {
        self.distance = distance
        self.connectedOnly = connectedOnly
    }
}

public enum SurfaceModifier: Sendable, Hashable, Codable {
    case shrinkwrap(ShrinkwrapSettings)
    case transfer(AttributeTransferSettings)
    case lattice(LatticeSettings)
    case weightedNormal(WeightedNormalSettings)
    case weld(WeldSettings)
    case curve(CurveDeformSettings)
    case curveArray(CurveArraySettings)
    case shape(ShapingModifier)

    public var name: String {
        switch self {
        case .shrinkwrap: return "Shrinkwrap"
        case .transfer: return "Transfer Attributes"
        case .lattice: return "Lattice"
        case .weightedNormal: return "Weighted Normal"
        case .weld: return "Weld"
        case .curve: return "Curve"
        case .curveArray: return "Array"
        case .shape(let s): return s.name
        }
    }

    public var target: ObjectID? {
        switch self {
        case .shrinkwrap(let s): return s.target
        case .transfer(let s): return s.target
        case .curve(let s): return s.target
        case .curveArray(let s): return s.target
        case .shape(let s): return s.objects.first
        case .lattice, .weightedNormal, .weld: return nil
        }
    }

    public func validate() throws {
        switch self {
        case .curve(let s): try s.validate()
        case .curveArray(let s): try s.validate()
        case .shape(let s): try s.validate()
        case .shrinkwrap(let s):
            guard s.offset.isFinite, s.maxDistance.isFinite, s.maxDistance >= 0,
                  (0...1).contains(s.strength) else {
                throw PolyCoreError.invalidOperation("Shrinkwrap needs finite distances and strength between zero and one.")
            }
        case .transfer(let s):
            let all: SurfaceTransferChannels = [.uv, .mask, .normal, .materialSlot]
            guard !s.channels.isEmpty, s.channels.isSubset(of: all), s.maxDistance >= 0, s.maxDistance.isFinite else {
                throw PolyCoreError.invalidOperation("Select at least one supported attribute and a nonnegative distance.")
            }
        case .weightedNormal(let s):
            guard (1...100).contains(s.weight), s.threshold.isFinite, s.threshold >= 0 else {
                throw PolyCoreError.invalidOperation("Use weight from 1 to 100 and a nonnegative threshold.")
            }
        case .weld(let s):
            guard s.distance.isFinite, s.distance > 0 else {
                throw PolyCoreError.invalidOperation("Weld requires a positive distance.")
            }
        case .lattice(let s):
            try s.source.validate()
            try s.transform.validate()
            guard (0...1).contains(s.strength) else {
                throw PolyCoreError.invalidOperation("Lattice strength must be between zero and one.")
            }
        }
    }

    public func encoded() throws -> Data {
        try validate()
        let writer = JSONEncoder()
        writer.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try writer.encode(self)
    }

    public var contentSignature: String {
        guard let bytes = try? encoded() else { return "invalid" }
        return String(decoding: bytes, as: UTF8.self)
    }
}

public extension ModifierKind {
    var isSurfaceModifier: Bool {
        if case .surface = self { return true }
        return false
    }

    var targetObjectID: ObjectID? {
        switch self {
        case .surface(let op): return op.target
        case .boolean(_, let target): return target
        // Listed one by one, so that a new kind has to say whether it uses an object.
        case .mirror, .array, .bevel, .solidify, .subdivide, .simpleDeform, .displace, .remesh, .decimate, .smooth, .wireframe, .screw,
             .hairStrands, .particleEmitter: return nil
        }
    }
}
