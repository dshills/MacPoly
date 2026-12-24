import Foundation
import simd

/// The part of a mesh above a height, such as snow on a roof. It is measured on the mesh as it reaches the modifier,
/// so it stays in place when the shape changes.
public struct HeightArea: Sendable, Hashable, Codable {
    public var axis: Axis3D
    /// Meters in the object's own space, from where the area begins to where it is full.
    public var from: Double
    public var to: Double

    public init(axis: Axis3D = .y, from: Double, to: Double) {
        self.axis = axis
        self.from = from
        self.to = to
    }

    /// The upper half, with a soft edge.
    public static func suggested(for bounds: BoundingBox3d, axis: Axis3D = .y) -> Self {
        guard bounds.isValid else { return .init(axis: axis, from: 0, to: 0.1) }
        let low = simd_dot(bounds.min, axis.unitVector), size = simd_dot(bounds.max, axis.unitVector) - low
        return .init(axis: axis, from: low + size * 0.45, to: low + size * 0.6)
    }

    public func weight(at point: SIMD3<Double>) -> Float {
        VertexWeights.ramp(simd_dot(point, axis.unitVector), from: from, to: to)
    }
}

/// The part of a mesh near another object. A mesh counts from its surface and anything else from its origin.
public struct NearArea: Sendable, Hashable, Codable {
    public var object: ObjectID
    public var full: Double
    public var end: Double

    public init(object: ObjectID, full: Double = 0.2, end: Double = 1) {
        self.object = object
        self.full = full
        self.end = end
    }

    public func weight(at distance: Double) -> Float { 1 - VertexWeights.ramp(distance, from: full, to: end) }
}

/// The bright part of a picture on the mesh.
public struct PictureArea: Sendable, Hashable, Codable {
    public var image: ImageID
    public var uvLayer: UInt32?

    public init(image: ImageID, uvLayer: UInt32? = nil) {
        self.image = image
        self.uvLayer = uvLayer
    }
}

public extension ModifierReach.Source {
    /// Measured on the mesh instead of kept with its points.
    var isMeasured: Bool {
        switch self {
        case .height, .near, .picture: return true
        case .group, .bone, .mask: return false
        }
    }

    /// Text that differs whenever the settings do.
    var signature: String {
        switch self {
        case .height(let a): return "height \(a.axis.rawValue) \(a.from) \(a.to)"
        case .near(let a): return "near \(a.object.uuidString) \(a.full) \(a.end)"
        case .picture(let a): return "picture \(a.image.uuidString) \(a.uvLayer.map(String.init) ?? "render")"
        case .group(let id): return "group \(id.uuidString)"
        case .bone(let id): return "bone \(id.uuidString)"
        case .mask: return "mask"
        }
    }

    func validate(in snapshot: DocumentSnapshot, host: ObjectID?) throws {
        switch self {
        case .height(let area):
            guard area.from.isFinite, area.to.isFinite, max(abs(area.from), abs(area.to)) <= 1e6 else {
                throw PolyCoreError.invalidOperation("Set the heights where the area begins and is full.")
            }
        case .near(let area):
            guard area.full.isFinite, area.end.isFinite, area.full >= 0, area.end >= 0, max(area.full, area.end) <= 1e6 else {
                throw PolyCoreError.invalidOperation("Distances for the area start at zero.")
            }
            guard snapshot.objects[area.object] != nil, area.object != host else {
                throw PolyCoreError.invalidOperation("Choose another object to measure the distance from.")
            }
        case .picture(let area):
            guard snapshot.images[area.image] != nil else { throw PolyCoreError.invalidOperation("Choose a picture for the area.") }
        case .group, .bone, .mask: break
        }
    }
}

extension VertexWeights {
    /// Soft at both ends. Equal ends make a hard edge.
    static func ramp(_ x: Double, from: Double, to: Double) -> Float {
        guard from != to else { return x >= from ? 1 : 0 }
        let t = min(1, max(0, (x - from) / (to - from)))
        return Float(t * t * (3 - 2 * t))
    }
}
