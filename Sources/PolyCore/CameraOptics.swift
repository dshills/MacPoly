import Foundation
import simd

/// Which side of the picture the sensor size describes.
public enum SensorFit: String, Sendable, Hashable, Codable, CaseIterable {
    /// The sensor width spans the longer side of the picture.
    case automatic
    /// The sensor width spans the picture width. Every camera worked this way before lenses were stored.
    case horizontal
    /// The sensor height spans the picture height.
    case vertical
}

/// Depth of field of one camera.
public struct CameraFocus: Sendable, Hashable, Codable {
    public static let distanceRange = 0.05...1e6
    public static let fStopRange = 0.1...1024.0

    public var isEnabled: Bool
    /// Meters from the camera to the plane in focus, measured along the view direction.
    public var distance: Double
    /// Keeps a point on this object in focus. The distance applies when it is nil or missing.
    public var objectID: ObjectID?
    /// The point in focus, in the object's own space.
    public var localPoint: SIMD3<Double>
    public var fStop: Double
    /// Fewer than three blades give a round opening.
    public var blades: Int
    public var bladeRotationDegrees: Double

    public init(isEnabled: Bool = true, distance: Double = 6, objectID: ObjectID? = nil, localPoint: SIMD3<Double> = .zero,
                fStop: Double = 2.8, blades: Int = 0, bladeRotationDegrees: Double = 0) {
        self.isEnabled = isEnabled
        self.distance = distance
        self.objectID = objectID
        self.localPoint = localPoint
        self.fStop = fStop
        self.blades = blades
        self.bladeRotationDegrees = bladeRotationDegrees
    }
}

/// Sensor, lens shift and focus of one camera.
public struct CameraOptics: Sendable, Hashable, Codable {
    public static let sensorRange = 1.0...1000.0
    public static let shiftRange = -10.0...10.0
    public static let squeezeRange = 0.1...10.0
    /// Renders exactly like a camera from before lenses were stored.
    public static let standard = CameraOptics()

    public var sensorWidthMM: Double
    public var sensorHeightMM: Double
    public var fit: SensorFit
    /// Shifts are fractions of the picture side that the sensor fits. Positive values look right and up.
    public var shiftX: Double
    public var shiftY: Double
    /// How many times more width than height a wide-screen (anamorphic) lens fits on the sensor. 1 is an ordinary lens.
    public var squeeze: Double
    /// Nil leaves depth of field to the render settings.
    public var focus: CameraFocus?

    public init(sensorWidthMM: Double = CameraMath.horizontalSensorMM, sensorHeightMM: Double = 24,
                fit: SensorFit = .horizontal, shiftX: Double = 0, shiftY: Double = 0,
                squeeze: Double = 1, focus: CameraFocus? = nil) {
        self.sensorWidthMM = sensorWidthMM
        self.sensorHeightMM = sensorHeightMM
        self.fit = fit
        self.shiftX = shiftX
        self.shiftY = shiftY
        self.squeeze = squeeze
        self.focus = focus
    }

    /// The sensor width that a picture without squeeze would need.
    public var pictureWidthMM: Double { sensorWidthMM * squeeze }

    /// Millimeters of sensor along the side that it fits. Shifts are fractions of this.
    public var fittedSideMM: Double { fit == .vertical ? sensorHeightMM : pictureWidthMM }

    private func fitsWidth(_ aspect: Double) -> Bool {
        switch fit {
        case .horizontal: true
        case .vertical: false
        case .automatic: aspect >= 1
        }
    }

    /// Millimeters of sensor across the picture width.
    public func horizontalSpanMM(aspectRatio: Double) -> Double {
        let aspect = Swift.max(aspectRatio, 1e-6)
        return fitsWidth(aspect) ? pictureWidthMM : fittedSideMM * aspect
    }

    /// Lens shift as fractions of the picture width and height.
    public func pictureShift(aspectRatio: Double) -> SIMD2<Double> {
        let aspect = Swift.max(aspectRatio, 1e-6)
        return fitsWidth(aspect) ? SIMD2(shiftX, shiftY * aspect) : SIMD2(shiftX / aspect, shiftY)
    }

    /// The lens in front of a 36 mm wide picture that sees the same field of view.
    public func fullFrameFocalLengthMM(_ focalLengthMM: Double, aspectRatio: Double) -> Double {
        let span = horizontalSpanMM(aspectRatio: aspectRatio)
        return span == CameraMath.horizontalSensorMM ? focalLengthMM : focalLengthMM * CameraMath.horizontalSensorMM / span
    }

    public func validate() throws {
        guard Self.sensorRange.contains(sensorWidthMM), Self.sensorRange.contains(sensorHeightMM) else {
            throw PolyCoreError.invalidOperation("Choose a sensor size between 1 and 1000 mm.")
        }
        guard Self.shiftRange.contains(shiftX), Self.shiftRange.contains(shiftY) else {
            throw PolyCoreError.invalidOperation("Choose a lens shift between -10 and 10.")
        }
        guard Self.squeezeRange.contains(squeeze) else {
            throw PolyCoreError.invalidOperation("Choose a lens squeeze between 0.1 and 10.")
        }
        guard let focus else { return }
        guard CameraFocus.distanceRange.contains(focus.distance) else {
            throw PolyCoreError.invalidOperation("Choose a focus distance of at least 0.05 m.")
        }
        guard CameraFocus.fStopRange.contains(focus.fStop) else {
            throw PolyCoreError.invalidOperation("Choose an f-stop between 0.1 and 1024.")
        }
        guard focus.localPoint.isFinite, simd_length(focus.localPoint) <= 1e7 else {
            throw PolyCoreError.invalidOperation("Choose a focus point on the object.")
        }
        guard (0...16).contains(focus.blades), focus.bladeRotationDegrees.isFinite else {
            throw PolyCoreError.invalidOperation("Choose up to 16 aperture blades and a finite rotation.")
        }
    }
}

public extension CameraOptics {
    /// Millimeters across the blur disc that still looks sharp in a finished picture.
    func sharpDiscMM(aspectRatio: Double) -> Double {
        let width = horizontalSpanMM(aspectRatio: aspectRatio)
        return (width * width * (1 + 1 / (aspectRatio * aspectRatio))).squareRoot() / 1500
    }

    /// Nearest and farthest distance in meters that still looks sharp. The far end may be infinite.
    func sharpRange(focalLengthMM: Double, aspectRatio: Double) -> ClosedRange<Double>? {
        guard let focus, focus.isEnabled else { return nil }
        let f = focalLengthMM, s = max(focus.distance * 1000, f * 1.001)
        let spread = focus.fStop * sharpDiscMM(aspectRatio: aspectRatio) * (s - f)
        let near = s * f * f / (f * f + spread), rest = f * f - spread
        return near / 1000 ... (rest > 0 ? s * f * f / rest / 1000 : .infinity)
    }

    /// An f-stop that melts the far background into blur 5 percent of the picture wide, within what lenses offer.
    func softFStop(focalLengthMM f: Double, distance: Double, aspectRatio: Double) -> Double {
        let blur = horizontalSpanMM(aspectRatio: aspectRatio) * 0.05
        let stop = f * f / (max(distance * 1000 - f, f) * blur)
        return min(max((stop * 10).rounded() / 10, 1.2), 8)
    }
}

public extension AnimatedChannel {
    /// Lens properties need the reader that knows camera lenses.
    var isCameraLens: Bool {
        switch self {
        case .cameraSensorWidth, .cameraSensorHeight, .cameraShiftX, .cameraShiftY, .cameraFocusDistance, .cameraFStop: true
        default: false
        }
    }
}

public extension CameraOptics {
    func value(of channel: AnimatedChannel) -> Double? {
        switch channel {
        case .cameraSensorWidth: sensorWidthMM
        case .cameraSensorHeight: sensorHeightMM
        case .cameraShiftX: shiftX
        case .cameraShiftY: shiftY
        case .cameraFocusDistance: focus?.distance
        case .cameraFStop: focus?.fStop
        default: nil
        }
    }

    mutating func set(_ value: Double, for channel: AnimatedChannel) {
        switch channel {
        case .cameraSensorWidth: sensorWidthMM = value
        case .cameraSensorHeight: sensorHeightMM = value
        case .cameraShiftX: shiftX = value
        case .cameraShiftY: shiftY = value
        case .cameraFocusDistance: focus?.distance = value
        case .cameraFStop: focus?.fStop = value
        default: break
        }
    }

    static let animatedChannels: [AnimatedChannel] = [.cameraSensorWidth, .cameraSensorHeight, .cameraShiftX,
                                                      .cameraShiftY, .cameraFocusDistance, .cameraFStop]
}

public extension DocumentSnapshot {
    /// True when a camera, one of its curves or the Realistic settings need the lens reader.
    var usesCameraOptics: Bool {
        renderSettings.realistic != nil ||
            objects.values.contains { $0.kind.cameraData.map { $0.optics != .standard || $0.viewfinder != .standard } ?? false } ||
            (propertyAnimation.map { animation in
                animation.curves.contains { $0.target.channel.isCameraLens } ||
                    animation.drivers.contains { $0.target.channel.isCameraLens ||
                        $0.variables.values.contains { $0.channel.isCameraLens } }
            } ?? false)
    }
}
