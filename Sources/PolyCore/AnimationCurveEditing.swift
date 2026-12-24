import Foundation
import simd

// MARK: - What the key editors show

public enum CurveID: Hashable, Sendable {
    case track(TrackID), property(TrackID)

    public var trackID: TrackID {
        switch self {
        case .track(let id), .property(let id): id
        }
    }
}

public struct KeyRef: Hashable, Sendable {
    public var curve: CurveID
    public var key: KeyID
    public init(curve: CurveID, key: KeyID) {
        self.curve = curve
        self.key = key
    }
}

/// What a curve moves.
public enum CurveTarget: Hashable, Sendable, Codable {
    case track(TrackTarget), property(AnimatedPath)

    /// An object, a skeleton or a material.
    public var owner: UUID {
        switch self {
        case .track(let target): target.objectID.rawValue
        case .property(let path): path.owner
        }
    }

    public var componentCount: Int {
        switch self {
        case .track(let target): target.expectedComponentCount
        case .property: 1
        }
    }

    public var isRotation: Bool { componentCount == 4 }

    /// The skeleton and bone, for curves that move one.
    public var joint: (skeleton: SkeletonID, joint: JointID)? {
        switch self {
        case .track(.jointTranslation(let rig, let joint)), .track(.jointRotation(let rig, let joint)),
             .track(.jointScale(let rig, let joint)): return (rig, joint)
        case .property(let path):
            switch path.channel {
            case .jointX, .jointY, .jointZ, .jointAngle:
                return path.element.map { (SkeletonID(rawValue: path.owner), JointID(rawValue: $0)) }
            default: return nil
            }
        default: return nil
        }
    }

    var isScale: Bool {
        switch self {
        case .track(.objectScale), .track(.jointScale): true
        case .property(let path): [.scaleX, .scaleY, .scaleZ].contains(path.channel)
        default: false
        }
    }

    /// The nearest value this curve may hold.
    func clamped(_ value: Double) -> Double {
        switch self {
        case .track(.shapeKeyWeight): return AnimatedChannel.shapeWeight.nearestValid(value)
        case .track(.lightIntensity): return max(value, 0)
        case .track(.cameraFocalLength): return max(value, 0.1.nextUp)
        case .track: return value
        case .property(let path): return path.channel.nearestValid(value)
        }
    }
}

public extension AnimatedChannel {
    /// The nearest value the property accepts. Scale comes back unchanged, because an edit that takes it to zero is refused.
    func nearestValid(_ value: Double) -> Double {
        switch self {
        case .baseRed, .baseGreen, .baseBlue, .opacity, .metallic, .roughness, .constraintInfluence,
             .lightRed, .lightGreen, .lightBlue: min(max(value, 0), 1)
        case .shapeWeight: min(max(value, ShapeKey.limits.lowerBound), ShapeKey.limits.upperBound)
        case .faceControlX, .faceControlY: min(max(value, -1), 1)
        case .lightIntensity, .emissionRed, .emissionGreen, .emissionBlue: max(value, 0)
        case .cameraFocalLength: max(value, 0.1.nextUp)
        case .cameraSensorWidth, .cameraSensorHeight: value.held(in: CameraOptics.sensorRange)
        case .cameraShiftX, .cameraShiftY: value.held(in: CameraOptics.shiftRange)
        case .cameraFocusDistance: value.held(in: CameraFocus.distanceRange)
        case .cameraFStop: value.held(in: CameraFocus.fStopRange)
        case .bevelWidth: max(value, 1e-6)
        case .thickness: value.magnitude < 1e-6 ? 1e-6 : value
        default: value
        }
    }

    var displayName: String {
        switch self {
        case .constraintInfluence: "Influence"
        case .locationX: "Position X"
        case .locationY: "Position Y"
        case .locationZ: "Position Z"
        case .scaleX: "Scale X"
        case .scaleY: "Scale Y"
        case .scaleZ: "Scale Z"
        case .lightIntensity: "Light Intensity"
        case .lightRed: "Light Red"
        case .lightGreen: "Light Green"
        case .lightBlue: "Light Blue"
        case .cameraFocalLength: "Focal Length"
        case .cameraSensorWidth: "Sensor Width"
        case .cameraSensorHeight: "Sensor Height"
        case .cameraShiftX: "Shift Right"
        case .cameraShiftY: "Shift Up"
        case .cameraFocusDistance: "Focus Distance"
        case .cameraFStop: "F-Stop"
        case .baseRed: "Base Color Red"
        case .baseGreen: "Base Color Green"
        case .baseBlue: "Base Color Blue"
        case .opacity: "Opacity"
        case .roughness: "Roughness"
        case .metallic: "Metallic"
        case .emissionRed: "Emission Red"
        case .emissionGreen: "Emission Green"
        case .emissionBlue: "Emission Blue"
        case .jointX: "Bone Position X"
        case .jointY: "Bone Position Y"
        case .jointZ: "Bone Position Z"
        case .jointAngle: "Bone Angle"
        case .shapeWeight: "Shape Weight"
        case .faceControlX: "Left and Right"
        case .faceControlY: "Up and Down"
        case .bevelWidth: "Bevel Width"
        case .thickness: "Thickness"
        case .deformFactor: "Deform Amount"
        case .modifierNumber: "Modifier Setting"
        case .geometryInput: "Geometry Input"
        case .shaderInput: "Material Input"
        case .custom: "Custom Property"
        }
    }
}

/// One row of the key editors: a clip track or a property curve.
public struct AnimationCurve: Sendable, Identifiable {
    public let id: CurveID
    public let target: CurveTarget
    /// What moves, such as "Position" or "Jaw Rotation". The owner is not named.
    public let label: String
    public var keys: [Keyframe]
    public var extrapolation: TrackExtrapolation
    public var channel: ActionChannel?

    public var owner: UUID { target.owner }
    public var componentCount: Int { target.componentCount }
    public var isRotation: Bool { target.isRotation }
}

// MARK: - Edits

public enum KeyCurveEdit: Sendable {
    /// Moves keys in time and value. Values of rotation are degrees about X, Y and Z. Moved keys replace unselected keys they land on.
    case move(Set<KeyRef>, ticks: Int64, value: Double, axes: Set<Int>)
    /// Stretches time about a pivot and keeps the shape of the curve.
    case scaleTime(Set<KeyRef>, pivot: Int64, factor: Double)
    /// Turns one handle. Slope is units a second. Weight is the share of the segment the handle spans, a third by default.
    case tangent(KeyRef, axis: Int, incoming: Bool, slope: Double, weight: Double, aligned: Bool)
    case interpolation(Set<KeyRef>, InterpolationMode)
    /// Eases the segments that start at these keys, or makes them even again with nil.
    case ease(Set<KeyRef>, KeyEaseCurve?)
    case modifiers(CurveID, [ActionModifier])
    case extrapolation(CurveID, TrackExtrapolation)
    /// Puts the first copied key at a tick, on the channels it came from or on one object.
    case paste(KeyClipboard, at: Int64, onto: ObjectID?)
    case delete(Set<KeyRef>)

    public var undoLabel: String {
        switch self {
        case .move: "Move Keys"
        case .scaleTime: "Scale Key Timing"
        case .tangent: "Edit Curve Handle"
        case .interpolation: "Change Interpolation"
        case .ease: "Change Easing"
        case .modifiers: "Edit Curve Modifiers"
        case .extrapolation: "Change What Follows the Keys"
        case .paste: "Paste Keys"
        case .delete: "Delete Keys"
        }
    }
}

/// Copied keys with their handles and eases. The first key is at tick zero.
public struct KeyClipboard: Codable, Hashable, Sendable {
    public static let maximumKeys = 20_000

    public struct Channel: Codable, Hashable, Sendable {
        public var target: CurveTarget
        /// The owner and the channel, for messages.
        public var name: String
        /// The bone or shape the channel moves, to find its match on another object.
        public var element: String?
        public var keys: [Keyframe]
        public var handles: [ActionHandle]
        public var eases: [KeyEase]
    }

    public var channels: [Channel]
    /// With a seed, every paste gives the new keys and curves the same IDs. A script edits a copy first and the project at the end, and both have to match.
    public var seed: UUID?
    public init(channels: [Channel]) { self.channels = channels }
    /// One key ready to paste. It replaces a key at the same time and starts the curve when there is none.
    public init(_ value: KeyframeValue, interpolation: InterpolationMode, on target: CurveTarget, name: String) {
        channels = [.init(target: target, name: name, element: nil, keys: [Keyframe(tick: 0, value: value, interpolation: interpolation)], handles: [], eases: [])]
    }

    public var keyCount: Int { channels.reduce(0) { $0 + $1.keys.count } }
    public var isEmpty: Bool { channels.allSatisfy(\.keys.isEmpty) }
    /// Paste onto another object needs exactly one owner.
    public var owners: Set<UUID> { Set(channels.map(\.target.owner)) }
}

private extension Double {
    func held(in range: ClosedRange<Double>) -> Double { min(max(self, range.lowerBound), range.upperBound) }
}
