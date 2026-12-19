import Foundation
import simd

// MARK: - Rational Tick Clock (ANIM-01)

public enum TimeClock {
    /// 27,720,000 ticks per second — divides 24, 25, 30, 48, 50, 60, 90, 120 fps exactly.
    public static let ticksPerSecond: Int64 = 27_720_000
    public static let minFPS: Int = 1
    public static let maxFPS: Int = 120

    /// Converts an absolute integer frame index at `fps` (1...120) to ticks using exact rational math
    /// with round-to-nearest-even (no accumulated drift).
    public static func frameToTicks(frame: Int, fps: Int) -> Int64 {
        precondition(fps >= minFPS && fps <= maxFPS, "fps must be in 1...120")
        if frame == 0 { return 0 }

        let isNegative = frame < 0
        let absFrame = UInt64(frame.magnitude)
        let tps = UInt64(ticksPerSecond)
        let divisor = UInt64(fps)

        let product = absFrame.multipliedFullWidth(by: tps)
        let divResult = divisor.dividingFullWidth(product)
        var quotient = divResult.quotient
        let remainder = divResult.remainder

        // Round to nearest, ties to even: compare 2 * remainder with divisor
        let twiceRemainder = remainder &* 2
        if twiceRemainder > divisor {
            quotient &+= 1
        } else if twiceRemainder == divisor && (quotient & 1) == 1 {
            quotient &+= 1
        }

        let signed = Int64(quotient)
        return isNegative ? -signed : signed
    }

    public static func ticksToSeconds(_ ticks: Int64) -> Double {
        Double(ticks) / Double(ticksPerSecond)
    }

    public static func secondsToTicks(_ seconds: Double) -> Int64 {
        guard seconds.isFinite else { return 0 }
        let scaled = (seconds * Double(ticksPerSecond)).rounded(.toNearestOrEven)
        if scaled >= Double(Int64.max) { return Int64.max }
        if scaled <= Double(Int64.min) { return Int64.min }
        return Int64(scaled)
    }

    public static func ticksToFrame(_ ticks: Int64, fps: Int) -> Double {
        precondition(fps >= minFPS && fps <= maxFPS, "fps must be in 1...120")
        return Double(ticks) * Double(fps) / Double(ticksPerSecond)
    }

    public static func nearestFrame(forTicks ticks: Int64, fps: Int) -> Int {
        Int(ticksToFrame(ticks, fps: fps).rounded(.toNearestOrEven))
    }
}

// MARK: - Tracks & Keyframes (ANIM-01 / ANIM-02)

public enum TrackTarget: Sendable, Hashable, Codable {
    case objectTranslation(ObjectID)
    case objectRotation(ObjectID)
    case objectScale(ObjectID)
    case lightIntensity(ObjectID)
    case cameraFocalLength(ObjectID)
    case jointTranslation(SkeletonID, JointID)
    case jointRotation(SkeletonID, JointID)
    case shapeKeyWeight(ObjectID, ShapeKeyID)

    public var objectID: ObjectID {
        switch self {
        case .objectTranslation(let id),
             .objectRotation(let id),
             .objectScale(let id),
             .lightIntensity(let id),
             .cameraFocalLength(let id),
             .shapeKeyWeight(let id, _):
            return id
        case .jointTranslation(let skelID, _),
             .jointRotation(let skelID, _):
            return ObjectID(rawValue: skelID.rawValue)
        }
    }

    public var isTransformChannel: Bool {
        switch self {
        case .objectTranslation, .objectRotation, .objectScale:
            return true
        case .lightIntensity, .cameraFocalLength, .jointTranslation, .jointRotation, .shapeKeyWeight:
            return false
        }
    }

    public var expectedComponentCount: Int {
        switch self {
        case .objectTranslation, .objectScale, .jointTranslation: return 3
        case .objectRotation, .jointRotation: return 4
        case .lightIntensity, .cameraFocalLength, .shapeKeyWeight: return 1
        }
    }
}

public enum InterpolationMode: String, CaseIterable, Codable, Sendable, Hashable {
    case step
    case linear
    case cubicHermite
}

public enum KeyframeValue: Sendable, Hashable, Codable {
    case scalar(Double)
    case vec3(SIMD3<Double>)
    case quat(Quatd)

    public var isFinite: Bool {
        switch self {
        case .scalar(let v): return v.isFinite
        case .vec3(let v): return v.isFinite
        case .quat(let q): return q.isFinite
        }
    }

    public func matches(target: TrackTarget) -> Bool {
        switch (self, target) {
        case (.vec3, .objectTranslation), (.vec3, .objectScale), (.vec3, .jointTranslation):
            return true
        case (.quat, .objectRotation), (.quat, .jointRotation):
            return true
        case (.scalar, .lightIntensity), (.scalar, .cameraFocalLength), (.scalar, .shapeKeyWeight):
            return true
        default:
            return false
        }
    }
}

public struct Keyframe: Sendable, Hashable, Codable, Identifiable {
    public let id: KeyID
    public var tick: Int64
    public var value: KeyframeValue
    public var interpolation: InterpolationMode
    public var inTangent: [Double]?
    public var outTangent: [Double]?

    public init(
        id: KeyID = KeyID(),
        tick: Int64,
        value: KeyframeValue,
        interpolation: InterpolationMode = .linear,
        inTangent: [Double]? = nil,
        outTangent: [Double]? = nil
    ) {
        self.id = id
        self.tick = tick
        self.value = value
        self.interpolation = interpolation
        self.inTangent = inTangent
        self.outTangent = outTangent
    }
}

public struct AnimationTrack: Sendable, Hashable, Codable, Identifiable {
    public let id: TrackID
    public var target: TrackTarget
    /// Keyframes ordered strictly by ascending `tick`.
    public var keyframes: [Keyframe]

    public init(
        id: TrackID = TrackID(),
        target: TrackTarget,
        keyframes: [Keyframe] = []
    ) {
        self.id = id
        self.target = target
        self.keyframes = keyframes.sorted { $0.tick < $1.tick }
    }
}

public struct AnimationClip: Sendable, Hashable, Codable, Identifiable {
    public let id: ClipID
    public var name: String
    public var fps: Int
    public var startFrame: Int
    public var endFrame: Int
    /// Optional terminal key frame one frame beyond `endFrame` for seamless cycling (e.g. 48 when endFrame is 47).
    public var terminalKeyFrame: Int?
    public var tracks: [AnimationTrack]

    public init(
        id: ClipID = ClipID(),
        name: String,
        fps: Int = 24,
        startFrame: Int = 0,
        endFrame: Int = 47,
        terminalKeyFrame: Int? = nil,
        tracks: [AnimationTrack] = []
    ) {
        self.id = id
        self.name = name
        self.fps = min(max(fps, TimeClock.minFPS), TimeClock.maxFPS)
        self.startFrame = startFrame
        self.endFrame = max(endFrame, startFrame)
        self.terminalKeyFrame = terminalKeyFrame
        self.tracks = tracks
    }

    public var frameCount: Int {
        max(1, endFrame - startFrame + 1)
    }

    public var startTick: Int64 {
        TimeClock.frameToTicks(frame: startFrame, fps: fps)
    }

    public var endTick: Int64 {
        TimeClock.frameToTicks(frame: endFrame, fps: fps)
    }

    public var terminalKeyTick: Int64? {
        terminalKeyFrame.map { TimeClock.frameToTicks(frame: $0, fps: fps) }
    }
}
