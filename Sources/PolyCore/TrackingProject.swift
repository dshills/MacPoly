import Foundation
import simd

public struct TrackingError: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

/// Camera looks down local −Z. Image coordinates start at the top left,
/// pixel centers are at half-integers and focal length is in square pixels.
public struct TrackingCamera: Sendable, Codable, Equatable {
    public let width: Int
    public let height: Int
    public var focal: Double
    public var principal: SIMD2<Double>
    public var radial: SIMD2<Double>

    public init(width: Int, height: Int, focal: Double, principal: SIMD2<Double>? = nil, radial: SIMD2<Double> = .zero) {
        self.width = width
        self.height = height
        self.focal = focal
        self.principal = principal ?? SIMD2(Double(width),Double(height)) * 0.5
        self.radial = radial
    }

    public var center: SIMD2<Double> { SIMD2(Double(width),Double(height)) * 0.5 }
    public var focalLengthMM: Double { 36 * focal / Double(width) }

    public func validate() throws {
        guard (8...16384).contains(width), (8...16384).contains(height),
              (1...1e6).contains(focal), simd_length_squared(principal - center) <= simd_length_squared(center),
              simd_length_squared(radial) <= 100 else { throw TrackingError("Check the plate dimensions and camera calibration.") }
        // Require the radial function to be invertible inside the rectified canvas.
        let limit = simd_length_squared(center / focal)
        let turning = radial.y > 0 ? min(limit,max(0,-3 * radial.x / (10 * radial.y))) : 0
        for r in [0, turning, limit] {
            guard 1 + r * (3 * radial.x + 5 * radial.y * r) > 1e-6 else {
                throw TrackingError("The lens folds inside the image. Reduce radial distortion.")
            }
        }
    }

    public func distorted(_ normalized: SIMD2<Double>) -> SIMD2<Double> {
        let r = simd_length_squared(normalized)
        return principal + normalized * (focal * (1 + r * (radial.x + radial.y * r)))
    }

    public func normalized(_ pixel: SIMD2<Double>) throws -> SIMD2<Double> {
        let delta = (pixel - principal) / focal
        let radius = simd_length(delta)
        guard radius.isFinite else { throw TrackingError("Invalid image coordinate.") }
        if radius == 0 || radial == .zero { return delta }
        var x = radius
        for _ in 0..<24 {
            let x2 = x*x
            let residual = x * (1 + x2 * (radial.x + radial.y * x2)) - radius
            if abs(residual) < 1e-12 { return delta * (x / radius) }
            let derivative = 1 + x2 * (3 * radial.x + 5 * radial.y * x2)
            guard derivative > 1e-9 else { break }
            x -= residual / derivative
        }
        throw TrackingError("The plate sample lies outside the calibrated lens.")
    }

    public func project(_ point: SIMD3<Double>, pose: Transform) throws -> SIMD3<Double> {
        let p = pose.rotation.conjugate.rotate(point - pose.translation)
        guard pose.rotation.isNormalized, p.z < -1e-8 else { throw TrackingError("Point behind camera or invalid camera rotation.") }
        let pixel = distorted(SIMD2(p.x,-p.y) / -p.z)
        guard simd_length_squared(pixel).isFinite else { throw TrackingError("Invalid projected point.") }
        return SIMD3(pixel,-p.z)
    }
}

public struct MarkerSample: Sendable, Codable, Equatable {
    public var frame: Int
    public var pixel: SIMD2<Double>
    public var confidence: Double
    public init(frame: Int, pixel: SIMD2<Double>, confidence: Double = 1) {
        self.frame = frame
        self.pixel = pixel
        self.confidence = confidence
    }
}

public struct TrackingMarker: Identifiable, Sendable, Codable, Equatable {
    public let id: UUID
    public var name: String
    /// World position for camera solving, or local position for object solving.
    /// A marker without a known position can still drive a planar warp.
    public var position: SIMD3<Double>?
    public var heldOut: Bool
    public var enabled: Bool
    public var samples: [MarkerSample]

    public init(id: UUID = UUID(), name: String, position: SIMD3<Double>? = nil,
                heldOut: Bool = false, enabled: Bool = true, samples: [MarkerSample] = []) {
        self.id = id
        self.name = name
        self.position = position
        self.heldOut = heldOut
        self.enabled = enabled
        self.samples = samples
    }

    public func sample(at frame: Int) -> MarkerSample? {
        var low = 0, high = samples.count
        while low < high {
            let mid = (low + high) / 2
            if samples[mid].frame < frame { low = mid + 1 } else { high = mid }
        }
        guard low < samples.count, samples[low].frame == frame else { return nil }
        return samples[low]
    }

    public mutating func put(_ sample: MarkerSample) {
        if let last = samples.last, last.frame >= sample.frame {
            samples.removeAll { $0.frame == sample.frame }
            samples.insert(sample,at: samples.firstIndex { $0.frame > sample.frame } ?? samples.count)
        } else { samples.append(sample) }
    }
}

public struct MaskShape: Codable, Equatable, Sendable {
    public var frame: Int
    public var vertices: [SIMD2<Double>]
    public var feather: Double
    public var opacity: Double
    public init(frame: Int, vertices: [SIMD2<Double>], feather: Double = 2, opacity: Double = 1) {
        self.frame = frame
        self.vertices = vertices
        self.feather = feather
        self.opacity = opacity
    }
}

public struct TrackingMask: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    /// Vertices are in reference-frame pixels. Empty IDs leave the matte untracked.
    public var reference: Int
    public var markerIDs: [UUID]
    public var shapes: [MaskShape]
    public init(id: UUID = UUID(), name: String, reference: Int, markerIDs: [UUID], shapes: [MaskShape]) {
        self.id = id
        self.name = name
        self.reference = reference
        self.markerIDs = markerIDs
        self.shapes = shapes
    }
}

public struct TrackingProject: Codable, Equatable, Sendable {
    public let version: Int
    public var camera: TrackingCamera
    public var rate: RationalRate
    public var sourceName: String
    public var sourceDigest: String
    public var markers: [TrackingMarker]
    public var masks: [TrackingMask]
    public var initialCamera: Transform

    public init(camera: TrackingCamera, rate: RationalRate, sourceName: String = "", sourceDigest: String = "",
                markers: [TrackingMarker] = [], masks: [TrackingMask] = [], initialCamera: Transform = .identity) {
        self.version = 1
        self.camera = camera
        self.rate = rate
        self.sourceName = sourceName
        self.sourceDigest = sourceDigest
        self.markers = markers
        self.masks = masks
        self.initialCamera = initialCamera
    }

    public func validate() throws {
        try camera.validate()
        let ids = Set(markers.map(\.id))
        guard version == 1, (1...240).contains(rate.value), sourceName.utf8.count <= 1024,
              sourceDigest.utf8.count <= 256, markers.count <= 4096, masks.count <= 256,
              initialCamera.rotation.isNormalized, initialCamera.scale == SIMD3(repeating:1),
              simd_length_squared(initialCamera.translation) <= 1e18,
              ids.count == markers.count, Set(masks.map(\.id)).count == masks.count else {
            throw TrackingError("Check tracking resource limits, frame rate, IDs or initial pose.")
        }
        var total = 0
        for marker in markers {
            guard marker.name.utf8.count <= 256, simd_length_squared(marker.position ?? .zero) <= 1e18 else {
                throw TrackingError("Invalid tracking marker metadata.")
            }
            var last = -1
            for sample in marker.samples {
                total += 1
                guard sample.frame > last, sample.frame <= 10_000_000,
                      (0...1).contains(sample.confidence), simd_length_squared(sample.pixel) < 1e12, total <= 1_000_000 else {
                    throw TrackingError("Samples require ordered unique frames and valid pixels and confidence.")
                }
                last = sample.frame
            }
        }
        for mask in masks {
            guard mask.name.utf8.count <= 256, (0...10_000_000).contains(mask.reference), !mask.shapes.isEmpty,
                  mask.markerIDs.count <= 4096, Set(mask.markerIDs).count == mask.markerIDs.count,
                  Set(mask.markerIDs).isSubset(of: ids) else { throw TrackingError("Invalid mask or missing tracked marker.") }
            var last = -1
            for shape in mask.shapes {
                total += shape.vertices.count
                guard shape.frame > last, shape.frame <= 10_000_000, (3...4096).contains(shape.vertices.count),
                      shape.vertices.count == mask.shapes.first?.vertices.count,
                      (0...4096).contains(shape.feather), (0...1).contains(shape.opacity),
                      shape.vertices.allSatisfy({ simd_length_squared($0) < 1e12 }), total <= 1_000_000 else {
                    throw TrackingError("Animated masks need ordered frames and matching finite vertices.")
                }
                last = shape.frame
            }
        }
    }

    public func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

public extension TrackingCamera {
    func unproject(_ sample: SIMD3<Double>, pose: Transform) throws -> SIMD3<Double> {
        guard sample.z.isFinite, sample.z > 0, pose.rotation.isNormalized else { throw TrackingError("Choose a positive drawing depth.") }
        let q = try normalized([sample.x,sample.y])
        return pose.translation + pose.rotation.rotate(SIMD3(q.x,-q.y,-1) * sample.z)
    }
}
