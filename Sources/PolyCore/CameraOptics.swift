import Foundation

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
    /// Keeps this object's origin in focus. The distance applies when it is nil or missing.
    public var objectID: ObjectID?
    public var fStop: Double
    /// Fewer than three blades give a round opening.
    public var blades: Int
    public var bladeRotationDegrees: Double

    public init(isEnabled: Bool = true, distance: Double = 6, objectID: ObjectID? = nil, fStop: Double = 2.8,
                blades: Int = 0, bladeRotationDegrees: Double = 0) {
        self.isEnabled = isEnabled
        self.distance = distance
        self.objectID = objectID
        self.fStop = fStop
        self.blades = blades
        self.bladeRotationDegrees = bladeRotationDegrees
    }
}

/// Sensor, lens shift and focus of one camera.
public struct CameraOptics: Sendable, Hashable, Codable {
    public static let sensorRange = 1.0...1000.0
    public static let shiftRange = -10.0...10.0
    /// Renders exactly like a camera from before lenses were stored.
    public static let standard = CameraOptics()

    public var sensorWidthMM: Double
    public var sensorHeightMM: Double
    public var fit: SensorFit
    /// Shifts are fractions of the picture side that the sensor fits. Positive values look right and up.
    public var shiftX: Double
    public var shiftY: Double
    /// Nil leaves depth of field to the render settings.
    public var focus: CameraFocus?

    public init(sensorWidthMM: Double = CameraMath.horizontalSensorMM, sensorHeightMM: Double = 24,
                fit: SensorFit = .horizontal, shiftX: Double = 0, shiftY: Double = 0, focus: CameraFocus? = nil) {
        self.sensorWidthMM = sensorWidthMM
        self.sensorHeightMM = sensorHeightMM
        self.fit = fit
        self.shiftX = shiftX
        self.shiftY = shiftY
        self.focus = focus
    }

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
        if fitsWidth(aspect) { return sensorWidthMM }
        return (fit == .vertical ? sensorHeightMM : sensorWidthMM) * aspect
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
        guard let focus else { return }
        guard CameraFocus.distanceRange.contains(focus.distance) else {
            throw PolyCoreError.invalidOperation("Choose a focus distance of at least 0.05 m.")
        }
        guard CameraFocus.fStopRange.contains(focus.fStop) else {
            throw PolyCoreError.invalidOperation("Choose an f-stop between 0.1 and 1024.")
        }
        guard (0...16).contains(focus.blades), focus.bladeRotationDegrees.isFinite else {
            throw PolyCoreError.invalidOperation("Choose up to 16 aperture blades and a finite rotation.")
        }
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
    /// True when a camera or one of its curves needs the lens reader.
    var usesCameraOptics: Bool {
        objects.values.contains { $0.kind.cameraData.map { $0.optics != .standard } ?? false } ||
            (propertyAnimation.map { animation in
                animation.curves.contains { $0.target.channel.isCameraLens } ||
                    animation.drivers.contains { $0.target.channel.isCameraLens ||
                        $0.variables.values.contains { $0.channel.isCameraLens } }
            } ?? false)
    }
}
