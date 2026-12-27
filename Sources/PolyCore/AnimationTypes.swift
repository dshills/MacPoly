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
        return roundedQuotient(Int128(frame) * Int128(ticksPerSecond), Int128(fps))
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
    case jointScale(SkeletonID, JointID)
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
             .jointRotation(let skelID, _),
             .jointScale(let skelID, _):
            return ObjectID(rawValue: skelID.rawValue)
        }
    }

    public var isTransformChannel: Bool {
        switch self {
        case .objectTranslation, .objectRotation, .objectScale:
            return true
        case .lightIntensity, .cameraFocalLength, .jointTranslation, .jointRotation, .jointScale, .shapeKeyWeight:
            return false
        }
    }

    public var expectedComponentCount: Int {
        switch self {
        case .objectTranslation, .objectScale, .jointTranslation, .jointScale: return 3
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
        case (.vec3, .objectTranslation), (.vec3, .objectScale), (.vec3, .jointTranslation), (.vec3, .jointScale):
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

public enum TrackExtrapolation: String, CaseIterable, Codable, Sendable, Hashable {
    case constant
    case cycle
    case pingPong
    /// Keeps going at the speed the keys arrive with.
    case continueSlope
    /// Repeats the keys, each time from where the last run ended.
    case cycleOffset

    /// Rotation has no slope to continue and no sum of turns to add.
    public var worksOnRotation: Bool { self != .continueSlope && self != .cycleOffset }

    public var displayName: String {
        switch self {
        case .continueSlope: return "Continue Slope"
        case .cycleOffset: return "Cycle with Offset"
        case .constant: return "Constant"
        case .cycle: return "Cycle"
        case .pingPong: return "Ping-Pong"
        }
    }
}

public enum FCurveEasingPreset: String, CaseIterable, Codable, Sendable, Hashable {
    case step
    case linear
    case easeInOut
    case easeIn
    case easeOut
    case overshoot

    public var displayName: String {
        switch self {
        case .step: return "Step (Hold)"
        case .linear: return "Linear"
        case .easeInOut: return "Ease In-Out"
        case .easeIn: return "Ease In"
        case .easeOut: return "Ease Out"
        case .overshoot: return "Overshoot"
        }
    }
}

public enum TrackAimAxis: String, CaseIterable, Codable, Sendable, Hashable {
    case negZ = "-Z"
    case posZ = "+Z"
    case posX = "+X"
    case negX = "-X"
    case posY = "+Y"
    case negY = "-Y"

    public var displayName: String { rawValue }
}

public enum ObjectConstraintKind: Sendable, Hashable, Codable {
    case childOf(targetObjectID: ObjectID, inverse: ChildOfInverse = .identity)
    /// Kept out of line, so that the other constraints stay as small as they were.
    indirect case attachToBone(BoneAttachment)
    case trackTo(targetObjectID: ObjectID?, trackAxis: TrackAimAxis, upAxis: Axis3D)
    case copyLocation(targetObjectID: ObjectID?, useX: Bool, useY: Bool, useZ: Bool, offset: SIMD3<Double>)
    case copyRotation(targetObjectID: ObjectID?, useX: Bool, useY: Bool, useZ: Bool)
    case copyScale(targetObjectID: ObjectID?, useX: Bool, useY: Bool, useZ: Bool)
    case limitLocation(min: SIMD3<Double>?, max: SIMD3<Double>?)
    case limitRotation(minDegrees: SIMD3<Double>?, maxDegrees: SIMD3<Double>?)
    case orbitAround(targetObjectID: ObjectID?, radius: Double, speedDegreesPerSecond: Double, axis: Axis3D, phaseDegrees: Double)
    case followCurve(targetObjectID: ObjectID, speed: Double, phase: Double, alignToTangent: Bool)
    case followPath(controlPoints: [SIMD3<Double>], cyclic: Bool, speed: Double, phase: Double, alignToTangent: Bool)
    /// Rules between objects, such as keeping a distance. Out of line for the same reason as above.
    indirect case rule(ObjectRule)

    public var displayName: String {
        switch self {
        case .childOf: return "Child Of"
        case .attachToBone: return "Attach to Bone"
        case .trackTo: return "Track To"
        case .copyLocation: return "Copy Location"
        case .copyRotation: return "Copy Rotation"
        case .copyScale: return "Copy Scale"
        case .limitLocation: return "Limit Location"
        case .limitRotation: return "Limit Rotation"
        case .orbitAround: return "Orbit Around"
        case .followCurve: return "Follow Curve"
        case .followPath: return "Follow Path"
        case .rule(let rule): return rule.displayName
        }
    }

    public var schemaName: String {
        switch self {
        case .childOf: return "childOf"
        case .attachToBone: return "attachToBone"
        case .trackTo: return "trackTo"
        case .copyLocation: return "copyLocation"
        case .copyRotation: return "copyRotation"
        case .copyScale: return "copyScale"
        case .limitLocation: return "limitLocation"
        case .limitRotation: return "limitRotation"
        case .orbitAround: return "orbitAround"
        case .followCurve: return "followCurve"
        case .followPath: return "followPath"
        case .rule(let rule): return rule.schemaName
        }
    }
}

public struct ObjectConstraint: Sendable, Hashable, Codable, Identifiable {
    public let id: UUID
    public var name: String
    public var enabled: Bool
    public var influence: Double
    public var kind: ObjectConstraintKind
    /// A bone in place of the target object. See `ObjectConstraintKind.canTargetBone`.
    public var targetBone: BoneLink?

    public init(
        id: UUID = UUID(),
        name: String? = nil,
        enabled: Bool = true,
        influence: Double = 1.0,
        kind: ObjectConstraintKind,
        targetBone: BoneLink? = nil
    ) {
        self.id = id
        self.name = name ?? kind.displayName
        self.enabled = enabled
        self.influence = max(0.0, min(1.0, influence))
        self.kind = kind
        self.targetBone = targetBone
    }
}

public struct AnimationTrack: Sendable, Hashable, Codable, Identifiable {
    public let id: TrackID
    public var target: TrackTarget
    /// Keyframes ordered strictly by ascending `tick`.
    public var keyframes: [Keyframe]
    public var extrapolation: TrackExtrapolation

    public init(
        id: TrackID = TrackID(),
        target: TrackTarget,
        keyframes: [Keyframe] = [],
        extrapolation: TrackExtrapolation = .constant
    ) {
        self.id = id
        self.target = target
        self.keyframes = keyframes.sorted { $0.tick < $1.tick }
        self.extrapolation = extrapolation
    }

    private enum CodingKeys: String, CodingKey {
        case id, target, keyframes, extrapolation
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(TrackID.self, forKey: .id)
        self.target = try c.decode(TrackTarget.self, forKey: .target)
        self.keyframes = try c.decode([Keyframe].self, forKey: .keyframes).sorted { $0.tick < $1.tick }
        self.extrapolation = try c.decodeIfPresent(TrackExtrapolation.self, forKey: .extrapolation) ?? .constant
    }
}

/// What the block heel of a boot added to the keys of one foot in a clip. Exactly this comes off again, whatever else was changed in the meantime.
public struct BlockHeel: Sendable, Hashable, Codable {
    /// What one key got. It belongs to that key, or to a later one at the same time.
    public struct Shift: Sendable, Hashable, Codable {
        public var key: KeyID
        public var tick: Int64
        /// For a goal its way in the armature. For a foot the turn before its own, as x, y, z and w.
        public var change: [Double]
        /// What the tangents of a goal got, per second.
        public var slope: [Double]?

        public init(key: KeyID, tick: Int64, change: [Double], slope: [Double]? = nil) { (self.key, self.tick, self.change, self.slope) = (key, tick, change, slope) }
    }

    public var rig: SkeletonID
    public var foot: JointID
    public var goal: ObjectID
    public var ways: [Shift]
    public var turns: [Shift]

    public init(rig: SkeletonID, foot: JointID, goal: ObjectID, ways: [Shift], turns: [Shift]) { (self.rig, self.foot, self.goal, self.ways, self.turns) = (rig, foot, goal, ways, turns) }

    /// Every shift can be used, and no two say different things about one key or one time.
    public var isValid: Bool {
        func agree(_ shifts: [Shift]) -> Bool {
            var keys = [KeyID: Shift](), ticks = [Int64: Shift]()
            return shifts.allSatisfy { shift in
                let own = keys.updateValue(shift, forKey: shift.key), other = ticks.updateValue(shift, forKey: shift.tick)
                return own.map { $0 == shift } ?? true && other.map { $0.change == shift.change && $0.slope == shift.slope } ?? true
            }
        }
        return ways.allSatisfy { $0.change.count == 3 && $0.change.allSatisfy(\.isFinite) && $0.slope.map { $0.count == 3 && $0.allSatisfy(\.isFinite) } ?? true }
            && turns.allSatisfy { $0.change.count == 4 && abs($0.change.reduce(0) { $0 + $1 * $1 } - 1) < 1e-6 && $0.slope == nil }
            && agree(ways) && agree(turns)
    }

    /// The same records always in the same order, each one once. Records that contradict each other all stay, so that `areValid` finds them.
    static func ordered(_ heels: some Sequence<BlockHeel>) -> [BlockHeel] {
        func once(_ shifts: [Shift]) -> [Shift] {
            var seen = Set<Shift>()
            return shifts.filter { seen.insert($0).inserted }.sorted { ($0.tick, $0.key) < ($1.tick, $1.key) }
        }
        var seen = Set<BlockHeel>()
        return heels.filter { !($0.ways.isEmpty && $0.turns.isEmpty) }
            .map { BlockHeel(rig: $0.rig, foot: $0.foot, goal: $0.goal, ways: once($0.ways), turns: once($0.turns)) }
            .filter { seen.insert($0).inserted }.sorted { ($0.rig, $0.foot, $0.goal) < ($1.rig, $1.foot, $1.goal) }
    }

    /// Each record can be used, and each foot has one. Records that are the same count once.
    public static func areValid(_ heels: [BlockHeel]) -> Bool {
        let all = ordered(heels)
        return all.allSatisfy(\.isValid) && zip(all, all.dropFirst()).allSatisfy { ($0.rig, $0.foot) != ($1.rig, $1.foot) }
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
    public var action: ActionSettings?
    /// The feet whose boots stand on their block heels in this clip, in order, or nil. Everything else, also in files from before, keeps the skin on the ground.
    public private(set) var blockHeels: [BlockHeel]?

    public init(
        id: ClipID = ClipID(),
        name: String,
        fps: Int = 24,
        startFrame: Int = 0,
        endFrame: Int = 47,
        terminalKeyFrame: Int? = nil,
        tracks: [AnimationTrack] = [],
        action: ActionSettings? = nil
    ) {
        self.id = id
        self.name = name
        self.fps = min(max(fps, TimeClock.minFPS), TimeClock.maxFPS)
        self.startFrame = startFrame
        self.endFrame = max(endFrame, startFrame)
        self.terminalKeyFrame = terminalKeyFrame
        self.tracks = tracks
        self.action = action
    }

    public var frameCount: Int {
        max(1, Int(clamping: Int128(endFrame) - Int128(startFrame) + 1))
    }

    public var startTick: Int64 {
        tick(atFrame: startFrame)
    }

    public var endTick: Int64 {
        tick(atFrame: endFrame)
    }

    public var terminalKeyTick: Int64? {
        terminalKeyFrame.map { tick(atFrame: $0) }
    }

    /// The only way to write `blockHeels`, so that the same feet are always stored the same way. Records that contradict each other stay, and are refused where a clip is changed, saved or opened.
    public mutating func setBlockHeels(_ heels: some Sequence<BlockHeel>) {
        let all = BlockHeel.ordered(heels)
        blockHeels = all.isEmpty ? nil : all
    }

    /// The records that a file keeps. A figure that was taken out of a clip leaves nothing of its boots behind.
    public var storedBlockHeels: [BlockHeel] {
        guard let blockHeels else { return [] }
        let targets = Set(tracks.map(\.target))
        // Rebinding a foot can move its original keys to a new goal and remove both
        // old tracks. Keep those corrections by key ID, never by a coincident tick.
        let goals = Set(blockHeels.map(\.goal))
        var rebound: Set<KeyID>?
        return blockHeels.filter { heel in
            if targets.contains(.objectTranslation(heel.goal)) || targets.contains(.jointRotation(heel.rig, heel.foot)) { return true }
            if rebound == nil {
                var keys = Set<KeyID>()
                for track in tracks {
                    guard case .objectTranslation(let id) = track.target, !goals.contains(id) else { continue }
                    keys.formUnion(track.keyframes.map(\.id))
                }
                rebound = keys
            }
            return heel.ways.contains { rebound?.contains($0.key) == true }
        }
    }
}
