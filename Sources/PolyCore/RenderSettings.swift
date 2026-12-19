import Foundation
import simd

// MARK: - Camera & Light (SURF-03)

public enum CameraProjection: Sendable, Hashable, Codable {
    /// Perspective projection with 36mm horizontal sensor focal length in millimeters.
    case perspective(focalLengthMM: Double)
    /// Orthographic projection with horizontal width in meters.
    case orthographic(width: Double)
}

public struct CameraData: Sendable, Hashable, Codable {
    public var projection: CameraProjection
    public var nearClip: Double
    public var farClip: Double
    public var showSafeFrame: Bool
    public var lockedToView: Bool

    public init(
        projection: CameraProjection = .perspective(focalLengthMM: 36.0),
        nearClip: Double = 0.05,
        farClip: Double = 1000.0,
        showSafeFrame: Bool = true,
        lockedToView: Bool = false
    ) {
        self.projection = projection
        self.nearClip = nearClip
        self.farClip = farClip
        self.showSafeFrame = showSafeFrame
        self.lockedToView = lockedToView
    }

    public func projectionMatrix(aspectRatio: Double) -> simd_double4x4 {
        switch projection {
        case .perspective(let focalLengthMM):
            return CameraMath.perspective(
                focalLengthMM: focalLengthMM,
                aspectRatio: aspectRatio,
                near: nearClip,
                far: farClip
            )
        case .orthographic(let width):
            return CameraMath.orthographic(
                width: width,
                aspectRatio: aspectRatio,
                near: nearClip,
                far: farClip
            )
        }
    }
}

public enum LightKind: Sendable, Hashable, Codable {
    case directional
    case point
    case spot(innerConeDegrees: Double, outerConeDegrees: Double)
}

public struct LightData: Sendable, Hashable, Codable {
    public var kind: LightKind
    /// Linear RGB light color.
    public var color: SIMD3<Double>
    /// Intensity in lux for directional lights, candela for punctual (point/spot) lights.
    public var intensity: Double
    /// Optional finite attenuation range in meters for punctual lights.
    public var range: Double?
    public var castsShadows: Bool

    public init(
        kind: LightKind = .directional,
        color: SIMD3<Double> = SIMD3<Double>(1, 1, 1),
        intensity: Double = 5.0,
        range: Double? = nil,
        castsShadows: Bool = true
    ) {
        self.kind = kind
        self.color = color
        self.intensity = intensity
        self.range = range
        self.castsShadows = castsShadows
    }
}

// MARK: - Environment & Render Settings (SURF-03 / REND-02)

public enum EnvironmentPreset: String, CaseIterable, Codable, Sendable, Hashable {
    case studio
    case daylight
    case keyFillRim
    case transparent
}

public struct EnvironmentSettings: Sendable, Hashable, Codable {
    public var preset: EnvironmentPreset
    /// Linear RGB background color.
    public var backgroundColor: SIMD3<Double>
    /// Exposure compensation in stops (EV).
    public var exposureStops: Double
    public var ambientIntensity: Double
    /// Non-destructive studio preview override preserving authored lighting setup.
    public var studioPreviewOverride: Bool

    public init(
        preset: EnvironmentPreset = .studio,
        backgroundColor: SIMD3<Double> = SIMD3<Double>(0.12, 0.125, 0.135),
        exposureStops: Double = 0.0,
        ambientIntensity: Double = 0.35,
        studioPreviewOverride: Bool = false
    ) {
        self.preset = preset
        self.backgroundColor = backgroundColor
        self.exposureStops = exposureStops
        self.ambientIntensity = ambientIntensity
        self.studioPreviewOverride = studioPreviewOverride
    }
}

public struct RenderSettings: Sendable, Hashable, Codable {
    public static let minDimension: Int = 16
    public static let maxDimension: Int = 4096

    public var width: Int
    public var height: Int
    /// Spatial sampling count: 1 or 4 (`REND-02`).
    public var samplesPerPixel: Int
    public var transparentBackground: Bool
    public var activeCameraID: ObjectID?
    public var activeClipID: ClipID?

    public init(
        width: Int = 1920,
        height: Int = 1080,
        samplesPerPixel: Int = 4,
        transparentBackground: Bool = false,
        activeCameraID: ObjectID? = nil,
        activeClipID: ClipID? = nil
    ) {
        self.width = width
        self.height = height
        self.samplesPerPixel = samplesPerPixel
        self.transparentBackground = transparentBackground
        self.activeCameraID = activeCameraID
        self.activeClipID = activeClipID
    }

    public var aspectRatio: Double {
        Double(max(width, 1)) / Double(max(height, 1))
    }

    public func validate() throws {
        guard (Self.minDimension...Self.maxDimension).contains(width) else {
            throw PolyCoreError.invalidOperation("Render width \(width) must be between \(Self.minDimension) and \(Self.maxDimension).")
        }
        guard (Self.minDimension...Self.maxDimension).contains(height) else {
            throw PolyCoreError.invalidOperation("Render height \(height) must be between \(Self.minDimension) and \(Self.maxDimension).")
        }
        guard samplesPerPixel == 1 || samplesPerPixel == 4 else {
            throw PolyCoreError.invalidOperation("Samples per pixel must be 1 or 4 (got \(samplesPerPixel)).")
        }
    }

    public static let hd1080 = RenderSettings(width: 1920, height: 1080, samplesPerPixel: 4)
    public static let uhd4K = RenderSettings(width: 3840, height: 2160, samplesPerPixel: 4)
}
