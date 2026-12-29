import CryptoKit
import Foundation
import PolyAutomation
import PolyCore
import simd

/// Authoring settings, independent of generated resource IDs and the host scene.
/// Lengths are meters, colors are linear RGB, and left/right are the wearer's.
public struct StudioCharacter: Codable, Equatable, Sendable {
    public enum Preset: String, CaseIterable, Identifiable, Sendable {
        case mira = "Mira", theo = "Theo", aya = "Aya", kai = "Kai"
        public var id: String { rawValue }
    }

    public enum Outfit: String, Codable, CaseIterable, Sendable {
        case fitted, shorts, layered, pleated
    }

    public static let motions: [HumanMove] = [.idle, .wave, .walk, .nod, .cheer, .dance, .point, .shakeHead, .run, .jump]
    public static let heights = 1.3...2.25, widths = 0.62...1.5
    public var headRange: ClosedRange<Double> { 0.10...max(0.10, min(0.25, 0.78 - legs)) }
    public var legRange: ClosedRange<Double> { 0.36...max(0.36, min(0.59, 0.78 - head)) }
    public private(set) var version = 1
    private var requiredRecipeVersion: Int {
        // The version 9 reader knows the study but would discard the strands.
        if portraitStudy == true { return strandHair == nil ? 9 : 10 }
        if strandHair != nil { return 8 }
        if portraitMaterials == true { return 7 }
        if hasGuideLocks { return 6 }
        if upperBodyDynamics != nil { return 5 }
        if lowerBodyDynamics != nil { return 4 }
        guard let dynamics = breastDynamics else { return 1 }
        return dynamics.mask == nil ? 2 : 3
    }
    /// Omission preserves the original recipe, including any independent dynamics or guide locks.
    public var portraitMaterials: Bool? {
        didSet {
            if portraitMaterials == false { portraitMaterials = nil }
            version = requiredRecipeVersion
        }
    }
    /// Reversible natural rest sculpt. Older readers must decline the new shape,
    /// while a disabled study keeps the original recipe and its minimum reader.
    public var portraitStudy: Bool? {
        didSet {
            if portraitStudy == false { portraitStudy = nil }
            if portraitStudy == nil {
                self[contour: true].cheekDepth = 0
                self[contour: false].cheekDepth = 0
            }
            version = requiredRecipeVersion
        }
    }
    public var supportsPortraitMaterials: Bool { face.style == .natural && detail != .lowPoly }

    public var upperBodyDynamics: UpperBodyDynamics? {
        didSet { version = requiredRecipeVersion }
    }
    var hasBodyDynamics: Bool {
        breastDynamics != nil || lowerBodyDynamics != nil || upperBodyDynamics != nil
    }
    public var lowerBodyDynamics: LowerBodyDynamics? {
        didSet { version = requiredRecipeVersion }
    }
    public var breastDynamics: BreastDynamics? {
        didSet { version = requiredRecipeVersion }
    }
    public var name = "Mira"
    public var height = 1.72, head = 0.148, legs = 0.523, width = 0.82
    public var tone = 0.0

    // An absent profile preserves the original version-one shape and encoding.
    private var profileDepths: SIMD3<Double>?
    var bodyProfile: SIMD3<Double> {
        get { profileDepths ?? .zero }
        set { profileDepths = newValue == .zero ? nil : newValue }
    }
    public var hasBodyProfile: Bool { profileDepths != nil }

    // Offset budget for the inside of the lower fold. An absent value
    // preserves existing recipes, geometry and fit signatures exactly.
    private var hemAllowance: Int?
    public static let hemRange = 0...6
    public var hemRoomMM: Int {
        get { hemAllowance ?? 0 }
        set { hemAllowance = newValue == 0 ? nil : newValue }
    }

    public var detail = CharacterBody.Detail.medium
    public var hand = HandModel.Look.ordinary
    public var face = FaceShape.Preset.atelier.face

    /// Anatomical side, independent of where the character appears on screen.
    public enum FacePin: Int, CaseIterable, Sendable {
        case leftCheek, leftJaw, rightCheek, rightJaw
        case nose, chin
        public var profile: Bool { self == .nose || self == .chin }
        public var left: Bool { self == .leftCheek || self == .leftJaw }
        public var cheek: Bool { self == .leftCheek || self == .rightCheek }
    }

    /// Additional depth only. Keep the shared nose size, chin shape and
    /// existing recipes intact, including the absence of any rest edits.
    public struct ProfileSculpt: Codable, Equatable, Sendable {
        public var nose = 0.0, chin = 0.0
        public init() {}
    }

    private var profileSculpt: ProfileSculpt?
    public var faceDepth: ProfileSculpt {
        get { profileSculpt ?? .init() }
        set { profileSculpt = newValue == .init() ? nil : newValue }
    }

    /// Signed offsets from the shared FaceShape, in the character's own frame.
    /// A missing pair is exactly the original version-one document.
    public struct Contour: Codable, Sendable, Equatable {
        public var cheek = 0.0
        public var jaw = 0.0
        private var depth: Double?
        public var cheekDepth: Double {
            get { depth ?? 0 }
            set { depth = newValue == 0 ? nil : newValue }
        }
        public init() {}
        public var cheekWidth: Double { 0.032 * cheek }
        public var jawWidth: Double { 0.038 * jaw }
    }

    private struct Contours: Codable, Sendable, Equatable {
        var left = Contour(), right = Contour()
    }

    private var contours: Contours?
    public var hasContours: Bool { contours != nil }

    public subscript(contour left: Bool) -> Contour {
        get { (left ? contours?.left : contours?.right) ?? Contour() }
        set {
            var pair = contours ?? Contours()
            if left { pair.left = newValue } else { pair.right = newValue }
            contours = pair == Contours() ? nil : pair
        }
    }

    public var skin = SIMD3(0.74, 0.38, 0.23), eyes = SIMD3(0.034, 0.24, 0.22)
    public var hair = SIMD3(0.165, 0.045, 0.022), top = SIMD3(0.024, 0.275, 0.265)
    public var bottom = SIMD3(0.046, 0.062, 0.104), shoes = SIMD3(0.105, 0.058, 0.042)
    public var roughness = 0.52, scatter = 0.09
    public var strandHair: StrandHair? {
        didSet { version = requiredRecipeVersion }
    }
    public var wearsHair = true
    public var layers: LayeredCut? = .layered
    public var cut = HairStyle.Cut.swept
    public var length = 1.0, volume = 1.0, curl = 0.18, part = 0.0
    public var fringe = 0.18, swing = 0.0, stiffness = 0.35
    public var smile = 0.18, brows = 0.0, blink = 0.0, jaw = 0.0, gaze = 0.0
    public var teeth = false

    /// Older recipes use one Look pad. Its X increases towards screen right
    /// in front view (the figure's left). Store a second pad only when split.
    private var rightLook: SIMD2<Double>?

    public func look(left: Bool) -> SIMD2<Double> {
        if !left, let rightLook { return rightLook }
        return [gaze, fittings.lookUp]
    }

    public mutating func look(_ value: SIMD2<Double>, left: Bool? = nil) {
        let l = left == false ? look(left: true) : value
        let r = left == true ? look(left: false) : value
        gaze = l.x
        fittings.lookUp = l.y
        rightLook = l == r ? nil : r
    }

    public mutating func resetEyes(left: Bool? = nil) {
        look(.zero, left: left)
        if left != false { self[.squint, left: true] = 0 }
        if left != true { self[.squint, left: false] = 0 }
    }

    /// Absolute slider values in the character's own left/right space.
    /// Interpolate these first. A native smile pad stores a difference and
    /// a common value, which cannot be interpolated through a side swap.
    public struct FacePose: Equatable, Codable, Sendable {
        public var smileL = 0.0, smileR = 0.0
        public var lidL = 0.0, lidR = 0.0
        public var browL = 0.0, browR = 0.0
        public var jaw = 0.0

        fileprivate var valid: Bool {
            [smileL, smileR, lidL, lidR, jaw].allSatisfy { (0...1).contains($0) }
                && (-1...1).contains(browL) && (-1...1).contains(browR)
        }

        fileprivate func blended(to end: Self, at t: Double) -> Self {
            func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
            return Self(smileL: mix(smileL, end.smileL), smileR: mix(smileR, end.smileR),
                        lidL: mix(lidL, end.lidL), lidR: mix(lidR, end.lidR),
                        browL: mix(browL, end.browL), browR: mix(browR, end.browR), jaw: mix(jaw, end.jaw))
        }
    }

    // The same timing rule is used for hand and expression keys. Reserve
    // distinct frames when a faster motion rounds several adjacent times.
    private static func projectedFrames(_ frames: [Int], from last: Int, to end: Int) -> [Int] {
        guard (1...10_000).contains(end), end >= frames.count - 1 else { return [] }
        if last == end { return frames }
        var next = 0
        return frames.enumerated().map { i, time in
            let ideal = Int((Double(time) / Double(last) * Double(end)).rounded())
            let frame = min(end - frames.count + 1 + i, max(next, ideal))
            next = frame + 1
            return frame
        }
    }

    /// A nil gesture samples the unmodified motion, even over a static hand.
    /// A digit restriction affects only that chain, leaving the others live.
    public struct HandCue: Codable, Equatable, Sendable {
        public var gesture: HandPose.Ready?
        public var fingers: Fingers
        public var only: HandModel.Finger?

        public init(_ gesture: HandPose.Ready?, fingers: Fingers = .init(), only: HandModel.Finger? = nil) {
            self.gesture = gesture
            self.fingers = fingers
            self.only = only
        }

        fileprivate var valid: Bool {
            gesture != .hip && fingers.valid && (gesture != nil || fingers == Fingers())
                && [fingers.curl, fingers.spread, fingers.thumb].allSatisfy { (-1...1).contains($0) }
        }

        var articulated: HandPose? {
            gesture.map { fingers.articulated($0.pose.adjusted(curl: fingers.curl, spread: fingers.spread, thumb: fingers.thumb)) }
        }
    }

    public struct MotionKey<Cue: Equatable & Codable & Sendable>: Codable, Equatable, Sendable {
        public let frame: Int
        public var cue: Cue
    }

    private struct MotionTrack<Cue: Equatable & Codable & Sendable>: Codable, Equatable, Sendable {
        let last: Int
        var keys: [MotionKey<Cue>]
        var valid: Bool {
            (1...10_000).contains(last) && (1...StudioCharacter.keyLimit).contains(keys.count)
                && keys.allSatisfy { (0...last).contains($0.frame) }
                && zip(keys, keys.dropFirst()).allSatisfy { $0.frame < $1.frame }
        }

        func projected(_ end: Int) -> [MotionKey<Cue>] {
            guard valid else { return [] }
            let frames = StudioCharacter.projectedFrames(keys.map(\.frame), from: last, to: end)
            return zip(frames, keys).map { MotionKey(frame: $0, cue: $1.cue) }
        }
    }

    public enum MotionEdit<Cue: Sendable>: Sendable {
        case add(Cue)
        case replace(frame: Int, with: Cue)
        case delete
        case clear
    }

    private static let keyLimit = 8
    public static let maxHandKeys = keyLimit
    public static let maxPoseKeys = keyLimit

    /// A move and value change are one edit. Frame is the destination.
    /// Reserve distinct frames and reject collisions within the same track.
    private static func editTrack<Cue>(_ stored: inout [String: MotionTrack<Cue>]?, id: String, edit: MotionEdit<Cue>,
                                       frame: Int, last: Int, validate: (Cue) -> Bool) throws {
        var tracks = stored ?? [:]
        if case .clear = edit {
            tracks[id] = nil
            stored = tracks.isEmpty ? nil : tracks
            return
        }
        guard (1...10_000).contains(last), (0...last).contains(frame) else {
            throw PolyCoreError.invalidOperation("Choose a playable frame.")
        }
        var keys = tracks[id]?.projected(last) ?? []
        guard keys.count == (tracks[id]?.keys.count ?? 0) else {
            throw PolyCoreError.invalidOperation("This clip is too short for the saved keys.")
        }
        let taken = keys.firstIndex { $0.frame == frame }
        switch edit {
        case .add(let cue):
            guard taken == nil else { throw PolyCoreError.invalidOperation("A key already exists here. Choose Edit.") }
            guard keys.count < keyLimit else { throw PolyCoreError.invalidOperation("Delete a key before adding another.") }
            keys.append(.init(frame: frame, cue: cue))
        case .replace(let time, let cue):
            guard let i = keys.firstIndex(where: { $0.frame == time }) else {
                throw PolyCoreError.invalidOperation("Choose an existing key.")
            }
            guard taken == nil || taken == i else { throw PolyCoreError.invalidOperation("Move to an empty frame.") }
            keys[i] = .init(frame: frame, cue: cue)
        case .delete:
            guard let taken else { throw PolyCoreError.invalidOperation("No key at this frame.") }
            tracks[id]?.keys.remove(at: taken)
            if tracks[id]?.keys.isEmpty == true { tracks[id] = nil }
            stored = tracks.isEmpty ? nil : tracks
            return
        case .clear: return
        }
        guard keys.allSatisfy({ validate($0.cue) }) else { throw PolyCoreError.invalidOperation("Check the selected joints and angles.") }
        if case .replace(let old, _) = edit, old == frame, let taken {
            // Editing a key at a different speed must not shift its neighbors.
            tracks[id]?.keys[taken].cue = keys[taken].cue
        } else {
            tracks[id] = MotionTrack(last: last, keys: keys.sorted { $0.frame < $1.frame })
        }
        stored = tracks
    }

    public typealias HandKey = MotionKey<HandCue>
    public typealias HandEdit = MotionEdit<HandCue>
    private var handTracks: [String: MotionTrack<HandCue>]?

    private static func sideTrack(_ move: HumanMove, left: Bool) -> String {
        move.rawValue + (left ? ".left" : ".right")
    }

    /// The two eyes share neither timing nor values. A missing endpoint
    /// comes from the standing eye. Loops return to the actual first sample.
    public struct EyeCue: Equatable, Codable, Sendable {
        public var gaze: SIMD2<Double>
        public var squint: Double
        public init(gaze: SIMD2<Double> = .zero, squint: Double = 0) {
            self.gaze = gaze
            self.squint = squint
        }
        fileprivate var valid: Bool {
            (-1...1).contains(gaze.x) && (-1...1).contains(gaze.y) && (0...1).contains(squint)
        }
    }

    public typealias EyeKey = MotionKey<EyeCue>
    public typealias EyeEdit = MotionEdit<EyeCue>
    public static let maxEyeKeys = keyLimit
    private var eyeTracks: [String: MotionTrack<EyeCue>]?

    public func baseEye(left: Bool) -> EyeCue {
        EyeCue(gaze: look(left: left), squint: self[.squint, left: left])
    }

    public var keyedEyes: [HumanMove] {
        Self.motions.filter { move in
            [true, false].contains { eyeTracks?[Self.sideTrack(move, left: $0)] != nil }
        }
    }

    public func eyeKeys(left: Bool, last: Int) -> [EyeKey] {
        eyeTracks?[Self.sideTrack(motion, left: left)]?.projected(last) ?? []
    }

    public mutating func editEye(_ edit: EyeEdit, left: Bool, frame: Int, last: Int) throws {
        let id = Self.sideTrack(motion, left: left)
        try Self.editTrack(&eyeTracks, id: id, edit: edit, frame: frame, last: last, validate: \.valid)
    }

    private func eyeAnchors(left: Bool, last: Int) -> [EyeKey] {
        var points = eyeKeys(left: left, last: last)
        let start = baseEye(left: left)
        if points.first?.frame != 0 { points.insert(.init(frame: 0, cue: start), at: 0) }
        if motion.loops { points.append(.init(frame: last + 1, cue: points[0].cue)) }
        else if points.last?.frame != last { points.append(.init(frame: last, cue: start)) }
        return points
    }

    private static func sampleEye(_ points: [EyeKey], frame: Int) -> EyeCue {
        guard let i = points.firstIndex(where: { $0.frame >= frame }) else { return points.last!.cue }
        let b = points[i]
        guard i > 0, b.frame != frame else { return b.cue }
        let a = points[i - 1]
        let t = Double(frame - a.frame) / Double(b.frame - a.frame)
        return EyeCue(gaze: a.cue.gaze + (b.cue.gaze - a.cue.gaze) * t,
                      squint: a.cue.squint + (b.cue.squint - a.cue.squint) * t)
    }

    public func eyeSample(left: Bool, frame: Int, last: Int) -> EyeCue {
        guard (1...10_000).contains(last) else { return baseEye(left: left) }
        return Self.sampleEye(eyeAnchors(left: left, last: last), frame: frame)
    }

    public func keyedHands(left: Bool) -> [HumanMove] {
        Self.motions.filter { handTracks?[Self.sideTrack($0, left: left)] != nil }
    }

    public func handKeys(left: Bool, last: Int) -> [HandKey] {
        handTracks?[Self.sideTrack(motion, left: left)]?.projected(last) ?? []
    }

    public mutating func editHand(_ edit: HandEdit, left: Bool, frame: Int, last: Int) throws {
        let id = Self.sideTrack(motion, left: left)
        try Self.editTrack(&handTracks, id: id, edit: edit, frame: frame, last: last, validate: \.valid)
    }

    public enum PoseRegion: String, CaseIterable, Sendable, Codable {
        case leftArm, rightArm, spine, leftWrist, rightWrist, head
        case leftLeg, rightLeg, leftFoot, rightFoot

        public var lowerBody: Bool { self == .leftLeg || self == .rightLeg || self == .leftFoot || self == .rightFoot }
        public var leftLegSide: Bool { self == .leftLeg || self == .leftFoot }

        public var title: String {
            switch self {
            case .leftArm: "Left arm"
            case .rightArm: "Right arm"
            case .leftWrist: "Left wrist"
            case .rightWrist: "Right wrist"
            case .leftLeg: "Left leg"
            case .rightLeg: "Right leg"
            case .leftFoot: "Left foot"
            case .rightFoot: "Right foot"
            case .spine: "Spine"
            case .head: "Head"
            }
        }

        public var axes: [PoseAxis] {
            switch self {
            case .leftArm, .rightArm: [.lift, .swing, .elbow]
            case .leftWrist, .rightWrist: [.bend, .roll]
            case .spine: [.turn, .lean]
            case .head: [.turn, .nod, .tilt]
            case .leftLeg, .rightLeg: [.raise, .stride, .outward]
            case .leftFoot, .rightFoot: [.pitch, .toeOut]
            }
        }

        public func limits(_ axis: PoseAxis) -> ClosedRange<Double> {
            switch axis {
            case .lift, .swing: -40...40
            case .elbow: -45...45
            case .bend: -55...55
            case .roll: -85...85
            case .turn: self == .head ? -65...65 : -38...38
            case .nod: -30...35
            case .tilt: -18...18
            case .lean: -18...28
            case .raise: 0...30
            case .stride: -30...30
            case .outward: -10...20
            case .pitch, .toeOut: -35...35
            }
        }

        fileprivate func accepts(_ cue: PoseCue) -> Bool {
            func valid(_ values: [String: Double], length: Bool) -> Bool {
                values.allSatisfy { name, value in
                    guard let axis = PoseAxis(rawValue: name), axis.isLength == length, axes.contains(axis) else { return false }
                    return limits(axis).contains(value)
                }
            }
            return valid(cue.degrees, length: false) && valid(cue.centimeters ?? [:], length: true)
        }
    }

    public enum PoseAxis: String, Codable, Sendable {
        case lift, swing, elbow, bend, roll, turn, nod, tilt, lean
        case raise, stride, outward, pitch, toeOut

        public var isLength: Bool { self == .raise || self == .stride || self == .outward }

        public var label: String {
            switch self {
            case .lift: "Arm lift"
            case .swing: "Arm swing"
            case .elbow: "Elbow bend"
            case .bend: "Wrist bend"
            case .roll: "Wrist roll"
            case .turn: "Turn"
            case .nod: "Nod"
            case .tilt: "Tilt"
            case .lean: "Forward lean"
            case .raise: "Step height"
            case .stride: "Forward"
            case .outward: "Outward"
            case .pitch: "Heel up"
            case .toeOut: "Turn out"
            }
        }
    }

    /// Signed offsets from the moving clip. An empty cue pins the source
    /// at this frame. Angles never replace the underlying arm or hand pose.
    public struct PoseCue: Codable, Equatable, Sendable {
        fileprivate var degrees: [String: Double] = [:]
        fileprivate var centimeters: [String: Double]?
        public init() {}
        public subscript(_ axis: PoseAxis) -> Double {
            get { (axis.isLength ? centimeters?[axis.rawValue] : degrees[axis.rawValue]) ?? 0 }
            set {
                if axis.isLength {
                    var lengths = centimeters ?? [:]
                    lengths[axis.rawValue] = newValue == 0 ? nil : newValue
                    centimeters = lengths.isEmpty ? nil : lengths
                } else { degrees[axis.rawValue] = newValue == 0 ? nil : newValue }
            }
        }
        public var isSource: Bool { degrees.isEmpty && (centimeters?.isEmpty ?? true) }
    }

    public typealias PoseKey = MotionKey<PoseCue>
    public typealias PoseEdit = MotionEdit<PoseCue>
    private var poseTracks: [String: MotionTrack<PoseCue>]?

    private static func poseTrack(_ move: HumanMove, _ region: PoseRegion) -> String {
        move.rawValue + "." + region.rawValue
    }

    public var keyedPoses: [HumanMove] {
        Self.motions.filter { move in
            PoseRegion.allCases.contains { poseTracks?[Self.poseTrack(move, $0)] != nil }
        }
    }

    public func poseKeys(_ region: PoseRegion, last: Int) -> [PoseKey] {
        poseTracks?[Self.poseTrack(motion, region)]?.projected(last) ?? []
    }

    public mutating func editPose(_ edit: PoseEdit, region: PoseRegion, frame: Int, last: Int) throws {
        let id = Self.poseTrack(motion, region)
        try Self.editTrack(&poseTracks, id: id, edit: edit, frame: frame, last: last, validate: region.accepts)
    }

    /// A constant change to one arm on the active move. Store ordinary
    /// pose keys so Motion can edit them and earlier readers can play them.
    public struct ArmAdjustment: Equatable, Sendable {
        public var left = true
        public var lift = 0.0
        public var bend = 0.0
        public init() {}
        public var unchanged: Bool { lift == 0 && bend == 0 }
    }

    public func adjustingArm(_ offset: ArmAdjustment, last: Int) throws -> Self {
        guard (1...10_000).contains(last) else { throw PolyCoreError.invalidOperation("Wait for the clip.") }
        var copy = self
        func shift(_ region: PoseRegion, _ axis: PoseAxis, _ degrees: Double) throws {
            guard degrees != 0 else { return }
            let id = Self.poseTrack(motion, region)
            // Keep the track's authored time scale. Make implicit source
            // endpoints explicit, including just the start for a loop.
            let track = poseTracks?[id]
            let end = track?.last ?? last
            var keys = Self.offsets(track?.keys ?? [], last: end, looping: motion.loops)
            if motion.loops { keys.removeLast() }
            guard keys.count <= Self.maxPoseKeys else {
                throw PolyCoreError.invalidOperation("Free space for endpoint keys on \(region.title) in Motion.")
            }
            for i in keys.indices {
                keys[i].cue[axis] += degrees
                guard region.accepts(keys[i].cue) else {
                    throw PolyCoreError.invalidOperation("Reduce the offset. \(region.title) would exceed its pose limits.")
                }
            }
            let changed = MotionTrack(last: end, keys: keys)
            let projected = changed.projected(last)
            let expected = Self.offsets(poseKeys(region, last: last), last: last, looping: motion.loops)
            guard projected.count == keys.count, projected.map(\.frame) == expected.prefix(keys.count).map(\.frame) else {
                throw PolyCoreError.invalidOperation("This speed leaves too little room for the endpoint keys.")
            }
            var tracks = copy.poseTracks ?? [:]
            tracks[id] = changed
            copy.poseTracks = tracks
        }
        try shift(offset.left ? .leftArm : .rightArm, .lift, offset.lift)
        try shift(offset.left ? .leftWrist : .rightWrist, .bend, offset.bend)
        return copy
    }

    private static func offsets(_ keys: [PoseKey], last: Int, looping: Bool) -> [PoseKey] {
        var points = keys
        if points.first?.frame != 0 { points.insert(.init(frame: 0, cue: .init()), at: 0) }
        if looping { points.append(.init(frame: last + 1, cue: points[0].cue)) }
        else if points.last?.frame != last { points.append(.init(frame: last, cue: .init())) }
        return points
    }

    private static func poseSample(_ points: [PoseKey], region: PoseRegion, frame: Int) -> PoseCue {
        guard let i = points.firstIndex(where: { $0.frame >= frame }) else { return .init() }
        let b = points[i]
        guard i > 0, b.frame != frame else { return b.cue }
        let a = points[i - 1], t = Double(frame - a.frame) / Double(b.frame - a.frame)
        var result = PoseCue()
        for axis in region.axes { result[axis] = a.cue[axis] + t * (b.cue[axis] - a.cue[axis]) }
        return result
    }

    public func poseOffset(_ region: PoseRegion, frame: Int, last: Int) -> PoseCue {
        let keys = poseKeys(region, last: last)
        guard !keys.isEmpty else { return .init() }
        let points = Self.offsets(keys, last: last, looping: motion.loops)
        return Self.poseSample(points, region: region, frame: frame)
    }

    public struct FaceKey: Equatable, Codable, Sendable {
        public let frame: Int
        public var pose: FacePose
    }

    private struct FaceTrack: Equatable, Codable, Sendable {
        let last: Int
        var keys: [FaceKey]

        var valid: Bool {
            (1...10_000).contains(last) && (1...StudioCharacter.maxFaceKeys).contains(keys.count)
                && keys.allSatisfy { (0...last).contains($0.frame) && $0.pose.valid }
                && zip(keys, keys.dropFirst()).allSatisfy { $0.frame < $1.frame }
        }

        /// Preserve relative timing on a speed change. Reserve one distinct
        /// frame per pose even if several keys round to the same frame.
        func projected(_ end: Int) -> [FaceKey] {
            guard valid else { return [] }
            let frames = StudioCharacter.projectedFrames(keys.map(\.frame), from: last, to: end)
            return zip(frames, keys).map { FaceKey(frame: $0, pose: $1.pose) }
        }
    }

    public static let maxFaceKeys = 8
    private var faceTracks: [String: FaceTrack]?
    public var keyedMotions: [HumanMove] { Self.motions.filter { faceTracks?[$0.rawValue] != nil } }
    public var baseFacePose: FacePose {
        FacePose(smileL: self[.smile, left: true], smileR: self[.smile, left: false],
                 lidL: self[.eyelid, left: true], lidR: self[.eyelid, left: false],
                 browL: brows, browR: brows, jaw: jaw)
    }

    public func faceKeys(last: Int) -> [FaceKey] {
        guard (1...10_000).contains(last) else { return [] }
        return faceTracks?[motion.rawValue]?.projected(last) ?? []
    }

    private func anchors(_ keys: [FaceKey], last: Int, loops: Bool) -> [FaceKey] {
        var points = keys
        if points.first?.frame != 0 { points.insert(.init(frame: 0, pose: baseFacePose), at: 0) }
        if loops {
            points.append(.init(frame: last + 1, pose: points[0].pose))
        } else if points.last?.frame != last {
            points.append(.init(frame: last, pose: baseFacePose))
        }
        return points
    }

    public func facePose(frame: Int, last: Int) -> FacePose {
        let keys = faceKeys(last: last)
        guard !keys.isEmpty else { return baseFacePose }
        let points = anchors(keys, last: last, loops: motion.loops)
        return Self.sample(points, min(last, max(0, frame)))
    }

    private static func sample(_ points: [FaceKey], _ frame: Int) -> FacePose {
        var left = points[0]
        for right in points.dropFirst() {
            if right.frame == frame { return right.pose }
            if right.frame > frame {
                return left.pose.blended(to: right.pose, at: Double(frame - left.frame) / Double(right.frame - left.frame))
            }
            left = right
        }
        return left.pose
    }

    public enum FaceEdit: Sendable { case add(FacePose), replace(FacePose), delete }

    public mutating func editFace(_ edit: FaceEdit, frame: Int, last: Int) throws {
        guard (1...10_000).contains(last), (0...last).contains(frame) else {
            throw PolyCoreError.invalidOperation("Choose a playable frame.")
        }
        var keys = faceKeys(last: last)
        guard keys.count == (faceTracks?[motion.rawValue]?.keys.count ?? 0) else {
            throw PolyCoreError.invalidOperation("This motion is too short for the saved face poses.")
        }
        let existing = keys.firstIndex { $0.frame == frame }
        switch edit {
        case .add(let pose):
            guard existing == nil else { throw PolyCoreError.invalidOperation("A pose is already here. Use Replace.") }
            guard keys.count < Self.maxFaceKeys else { throw PolyCoreError.invalidOperation("Remove a pose before adding another.") }
            keys.append(.init(frame: frame, pose: pose))
            keys.sort { $0.frame < $1.frame }
        case .replace(let pose):
            guard let existing else { throw PolyCoreError.invalidOperation("There is no pose here to replace.") }
            if keys[existing].pose == pose { return }
            keys[existing].pose = pose
        case .delete:
            guard let existing else { throw PolyCoreError.invalidOperation("There is no pose here to delete.") }
            keys.remove(at: existing)
        }
        guard keys.allSatisfy({ $0.pose.valid }) else { throw PolyCoreError.invalidOperation("A face value is outside its range.") }
        var tracks = faceTracks ?? [:]
        // Replacing a pose at a different speed must not round the timing
        // of its neighbors. Only adding a new time needs a fresh grid.
        if let existing, var track = tracks[motion.rawValue] {
            if keys.count == track.keys.count { track.keys[existing].pose = keys[existing].pose }
            else { track.keys.remove(at: existing) }
            tracks[motion.rawValue] = track.keys.isEmpty ? nil : track
        } else {
            tracks[motion.rawValue] = FaceTrack(last: last, keys: keys)
        }
        faceTracks = tracks.isEmpty ? nil : tracks
    }

    /// Express a turn about one axis as a linear combination of the two
    /// existing endpoint morphs. Match the sin and (1 - cos) coefficients
    /// independently. A small negative weight keeps the iris on the ball.
    private struct EyeRotation {
        let horizontal, up, down: Double

        init(drawn: Bool) {
            horizontal = drawn ? 0.26 : 0.34
            up = drawn ? -0.10 : -0.19
            down = drawn ? 0.13 : 0.22
        }

        private func blend(_ a: Double, _ b: Double, _ angle: Double) -> SIMD2<Double> {
            let p = SIMD2(sin(a), sin(b)), q = SIMD2(1 - cos(a), 1 - cos(b))
            let d = p.x * q.y - p.y * q.x
            let s = sin(angle), c = 1 - cos(angle)
            return SIMD2(s * q.y - c * p.y, c * p.x - s * q.x) / d
        }

        func weights(_ gaze: SIMD2<Double>) -> [Double] {
            let yaw = gaze.x * horizontal
            let pitch = abs(gaze.y) * (gaze.y >= 0 ? up : down)
            let h = blend(horizontal, -horizontal, yaw), v = blend(up, down, pitch)
            // Apply yaw to the vertical displacement. An X rotation has
            // zero X displacement, so only its Z term needs to be carried.
            return [h.x, h.y, v.x, v.y, v.x * sin(yaw), v.x * (cos(yaw) - 1),
                    v.y * sin(yaw), v.y * (cos(yaw) - 1)]
        }
    }

    private func animateEyes(_ scene: inout DocumentSnapshot, on body: ObjectID, neutral: MeshObjectData,
                             clips: [(HumanMove, ClipID)]) throws {
        guard let tracks = eyeTracks else { return }
        let sides = [true, false].filter { left in
            clips.contains { tracks[Self.sideTrack($0.0, left: left)] != nil }
        }
        guard !sides.isEmpty else { return }
        guard let data = scene.objects[body]?.kind.meshData,
              let pad = data.faceControls.first(where: { $0.name == "Squint" }) else {
            throw PolyCoreError.invalidOperation("The figure has no squint control.")
        }
        var animation = scene.propertyAnimation ?? .init()
        var keys = data.shapeKeys, controls = data.faceControls
        let rotation = EyeRotation(drawn: face.style == .anime)
        var channels = [Bool: [ShapeKeyID]]()
        for left in sides {
            let side = left ? "Left" : "Right"
            var ids = [ShapeKeyID]()
            for axis in [left ? "Out" : "In", left ? "In" : "Out", "Up", "Down"] {
                let name = "eyeLook" + axis + side
                guard let raw = neutral.shapeKeys.first(where: { $0.name == name }),
                      let i = keys.firstIndex(where: { $0.id == raw.id }) else {
                    throw PolyCoreError.invalidOperation("The eye is missing \(name).")
                }
                keys[i] = raw
                ids.append(raw.id)
            }
            // Never leave the static Look contribution on a sampled side.
            // The unkeyed eye keeps its original slider and fitted deltas.
            for i in controls.indices { controls[i].links.removeAll { ids.contains($0.shapeKeyID) } }
            for axis in [2, 3] {
                let source = keys.key(ids[axis])!
                let direction = axis == 2 ? "Up" : "Down"
                for x in [true, false] {
                    let shape = ShapeKey(name: "eyeArc" + direction + (x ? "X" : "Z") + side,
                                         vertexDeltas: source.vertexDeltas.mapValues { x ? SIMD3($0.z, 0, 0) : [0, 0, $0.z] })
                    keys.append(shape)
                    ids.append(shape.id)
                }
            }
            let rest = rotation.weights(look(left: left))
            for (i, id) in ids.enumerated() {
                let index = keys.firstIndex { $0.id == id }!
                keys[index].range = -2...2
                keys[index].weight = rest[i]
            }
            channels[left] = ids
        }
        controls.removeAll { $0.links.isEmpty }
        for (move, clipID) in clips {
            guard let clip = scene.clips[clipID], clip.startFrame == 0, (1...10_000).contains(clip.endFrame) else {
                throw PolyCoreError.invalidOperation("This clip has no supported eye timeline.")
            }
            let last = clip.endFrame, end = clip.terminalKeyFrame ?? last
            var active = self
            active.motion = move
            let automatic = automaticLids(move, clip: clip)
            let authored = active.faceKeys(last: last)
            let faces = active.anchors(authored, last: last, loops: move.loops)
            func curve(_ channel: AnimatedChannel, _ id: UUID, _ values: [Double]) {
                let path = AnimatedPath(body.rawValue, channel, element: id)
                let points = values.enumerated().map { i, value in
                    Keyframe(tick: clip.tick(atFrame: i), value: .scalar(value == 0 ? 0 : value), interpolation: .linear)
                }
                animation.curves.append(.init(clipID: clipID, target: path, keys: points))
            }
            var tight = Array(repeating: SIMD2(baseEye(left: true).squint, baseEye(left: false).squint), count: end + 1)
            var changed = false
            for left in sides where tracks[Self.sideTrack(move, left: left)] != nil {
                try Task.checkCancellation()
                guard !active.eyeKeys(left: left, last: last).isEmpty else {
                    throw PolyCoreError.invalidOperation("This clip is too short for the saved eye keys.")
                }
                changed = true
                let points = active.eyeAnchors(left: left, last: last)
                let base = baseEye(left: left)
                var weights = [[Double]]()
                for frame in 0...end {
                    let sample = Self.sampleEye(points, frame: frame)
                    weights.append(rotation.weights(sample.gaze))
                    let face = Self.sample(faces, frame)
                    let lid = min(1, (left ? face.lidL : face.lidR) + (automatic?[frame] ?? 0))
                    // The blink target already subtracts the base squint.
                    // Give the current squint only the remaining open space.
                    tight[frame][left ? 0 : 1] = sample.squint + (base.squint - sample.squint) * lid
                }
                for (index, id) in channels[left]!.enumerated() {
                    curve(.shapeWeight, id.rawValue, weights.map { $0[index] })
                }
            }
            if changed {
                curve(.faceControlX, pad.id, tight.map { $0.x - $0.y })
                curve(.faceControlY, pad.id, tight.map { min($0.x, $0.y) })
            }
        }
        let edit = DocumentCommand.batch(commands: [
            .setShapeKeys(objectID: body, keys: keys, label: "Fit eye arcs"),
            .setFaceControls(objectID: body, controls: controls, label: "Key independent eyes"),
            .setPropertyAnimation(animation)
        ], label: "Eye performance")
        scene = try DocumentReducer.apply(command: edit, to: scene, selection: .init(), nextRevision: scene.revision).get().snapshot
    }

    /// A new preview, insertion and delivery each allocate different object IDs.
    /// Use the draft name before scene disambiguation so editing clothing, gaze
    /// or materials never changes the blink phase. Never use this seed as an ID.
    private var blinkSeed: UUID {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        let bytes = SHA256.hash(data: Data(label.utf8))
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    private func automaticLids(_ move: HumanMove, clip: AnimationClip) -> [Double]? {
        guard autoBlink, faceTracks?[move.rawValue] == nil else { return nil }
        let seed = blinkSeed
        return (0...(clip.terminalKeyFrame ?? clip.endFrame)).map { frame in
            Blinking.amount(at: Double(frame) / clip.preciseFPS, length: clip.blinkLength,
                            fps: clip.preciseFPS, owner: seed)
        }
    }

    /// Apply only to this figure's newly created clips. Rebuild native
    /// property curves from the recipe, never from the previous preview.
    private func animateFace(_ scene: inout DocumentSnapshot, on body: ObjectID,
                             clips: [(HumanMove, ClipID)]) throws {
        guard autoBlink || clips.contains(where: { faceTracks?[$0.0.rawValue] != nil }) else { return }
        guard let data = scene.objects[body]?.kind.meshData else { throw PolyCoreError.invalidOperation("The face mesh is missing.") }
        var animation = scene.propertyAnimation ?? .init()
        // Studio samples blinks on each unkeyed motion. Do not add a second,
        // object-timed blink over those curves or over authored facial poses.
        if data.blinking != nil {
            scene = try DocumentReducer.apply(command: .setBlinking(objectID: body, blinking: nil), to: scene,
                                              selection: .init(), nextRevision: scene.revision).get().snapshot
        }
        for (move, clipID) in clips {
            guard let clip = scene.clips[clipID], clip.startFrame == 0, (1...10_000).contains(clip.endFrame) else {
                throw PolyCoreError.invalidOperation("This clip has no supported facial timeline.")
            }
            func curve(_ channel: AnimatedChannel, _ element: UUID, _ keys: [Keyframe]) {
                let path = AnimatedPath(body.rawValue, channel, element: element)
                animation.curves.append(.init(clipID: clipID, target: path, keys: keys))
            }
            let end = clip.endFrame, final = clip.terminalKeyFrame ?? end
            guard let track = faceTracks?[move.rawValue] else {
                if let blink = data.blinking, let amounts = automaticLids(move, clip: clip) {
                    let keys = amounts.enumerated().map { frame, closed in
                        Keyframe(tick: clip.tick(atFrame: frame), value: .scalar(closed), interpolation: .linear)
                    }
                    for id in blink.keys { curve(.shapeWeight, id.rawValue, keys) }
                }
                continue
            }
            let keys = track.projected(end)
            guard !keys.isEmpty else { throw PolyCoreError.invalidOperation("The clip is too short for the saved face poses.") }
            let points = anchors(keys, last: end, loops: clip.terminalKeyFrame != nil)
            // Keep straight segments sparse. Pad axes and brow channels have
            // corners at side crossovers and zero. Keep both adjacent whole
            // frames there so scrubbing and the GLB bake agree on every frame.
            let poses = (0...final).map { Self.sample(points, $0) }
            func samples(_ read: (FacePose) -> Double) -> [Keyframe] {
                let values = poses.map(read)
                return values.indices.compactMap { i in
                    if i > 0, i < final, abs(values[i+1] - 2 * values[i] + values[i-1]) < 1e-10 { return nil }
                    // Jaw and brow drivers can produce -0. Package JSON reads it
                    // back as +0, but the scene digest includes the encoded keys.
                    let value = values[i]
                    return Keyframe(tick: clip.tick(atFrame: i), value: .scalar(value == 0 ? 0 : value))
                }
            }
            func pad(_ name: String, x: ((FacePose) -> Double)? = nil, y: (FacePose) -> Double) throws {
                guard let control = data.faceControls.first(where: { $0.name == name }) else {
                    throw PolyCoreError.invalidOperation("This rig lacks the \(name) control.")
                }
                if let x { curve(.faceControlX, control.id, samples(x)) }
                curve(.faceControlY, control.id, samples(y))
            }
            try pad("Smile", x: { $0.smileL - $0.smileR }, y: { min($0.smileL, $0.smileR) })
            try pad("Blink", x: { $0.lidL - $0.lidR }, y: { min($0.lidL, $0.lidR) })
            try pad("Open Mouth", y: { -$0.jaw })
            try pad("Brows", y: { _ in 0 })
            func brow(_ expression: FaceExpression, _ value: (FacePose) -> Double) throws {
                guard let key = data.shapeKeys.first(where: { $0.name == expression.rawValue }) else {
                    throw PolyCoreError.invalidOperation("This rig lacks the \(expression.rawValue) morph.")
                }
                curve(.shapeWeight, key.id.rawValue, samples(value))
            }
            try brow(.browInnerUp) { max(0, min($0.browL, $0.browR)) }
            try brow(.browOuterUpLeft) { max(0, $0.browL) }
            try brow(.browOuterUpRight) { max(0, $0.browR) }
            try brow(.browDownLeft) { max(0, -$0.browL) }
            try brow(.browDownRight) { max(0, -$0.browR) }
        }
        scene = try DocumentReducer.apply(command: .setPropertyAnimation(animation), to: scene,
                                          selection: .init(), nextRevision: scene.revision).get().snapshot
    }

    public var outfit = Outfit.fitted
    public var hem = 0.52, flare = 0.48, drape = 0.64
    public var motion = HumanMove.idle
    public var speed = 1.0
    public var autoBlink = true
    public var posture: Posture?
    public var motionFit: MotionFit?

    public func sameFitMotion(as old: Self) -> Bool {
        breastDynamics == old.breastDynamics && lowerBodyDynamics == old.lowerBodyDynamics
            && upperBodyDynamics == old.upperBodyDynamics
            && motion == old.motion && speed == old.speed && controls.style == old.controls.style
            && poseTracks == old.poseTracks && handTracks == old.handTracks
            && controls.left == old.controls.left && controls.right == old.controls.right
            && fittings.leftHand == old.fittings.leftHand && fittings.rightHand == old.fittings.rightHand
    }
    private var bootFit: MotionFit?
    private var gloveFit: MotionFit?

    public var hasGarmentFit: Bool { motionFit != nil || bootFit != nil || gloveFit != nil }

    public subscript(fit kind: Garment.Kind) -> MotionFit? {
        get {
            switch kind {
            case .shirt, .jacket: motionFit
            case .boots: bootFit
            case .gloves: gloveFit
            default: nil
            }
        }
        set {
            switch kind {
            case .shirt, .jacket: motionFit = newValue
            case .boots: bootFit = newValue
            case .gloves: gloveFit = newValue
            default: break
            }
        }
    }

    public mutating func clearGarmentFits() {
        motionFit = nil
        bootFit = nil
        gloveFit = nil
    }

    public var stance: Posture {
        get { posture ?? Posture() }
        set { posture = newValue }
    }
    private var adjustments: Adjustments?
    public var controls: Adjustments {
        get { adjustments ?? Adjustments() }
        set { adjustments = newValue == Adjustments() ? nil : newValue }
    }

    /// Face pads add a common amount and a signed one-sided contribution.
    /// UI values always refer to the wearer's left and right.
    public enum Pair: Sendable, Hashable { case smile, eyelid, squint }
    public subscript(_ pair: Pair, left left: Bool) -> Double {
        get {
            let common: Double, side: Double
            switch pair {
            case .smile: (common, side) = (smile, fittings.asymmetricSmile)
            case .eyelid: (common, side) = (blink, fittings.wink)
            case .squint: (common, side) = (fittings.squint, controls.squintSide)
            }
            return min(1, common + max(0, left ? side : -side))
        }
        set {
            let a = left ? newValue : self[pair, left: true]
            let b = left ? self[pair, left: false] : newValue
            switch pair {
            case .smile: smile = min(a, b); fittings.asymmetricSmile = a - b
            case .eyelid: blink = min(a, b); fittings.wink = a - b
            case .squint: fittings.squint = min(a, b); controls.squintSide = a - b
            }
        }
    }
    private var grooming: [String: [String: Groom]]? {
        didSet { version = requiredRecipeVersion }
    }
    public var hasGuideLocks: Bool {
        grooming?.values.contains { $0.values.contains { $0.lockedGuides != nil } } == true
    }
    private var tiers: Skirt?
    public var skirt: Skirt {
        get { tiers ?? Skirt() }
        set { tiers = newValue == Skirt() ? nil : newValue }
    }

    /// Each cut keeps its own named edits. The identifiers of individual
    /// generated meshes, layers and bones are never part of the recipe.
    public subscript(groom name: String) -> Groom {
        get { layers.flatMap { grooming?[$0.rawValue]?[name] } ?? Groom() }
        set {
            guard let key = layers?.rawValue else { return }
            var saved = grooming ?? [:], edits = saved[key] ?? [:]
            edits[name] = newValue == Groom() ? nil : newValue
            saved[key] = edits.isEmpty ? nil : edits
            grooming = saved.isEmpty ? nil : saved
        }
    }

    private var customization: Fittings?
    public var fittings: Fittings {
        get { customization ?? Fittings() }
        set { customization = newValue == Fittings() ? nil : newValue }
    }

    public init(_ preset: Preset = .mira) {
        name = preset.rawValue
        switch preset {
        case .mira:
            face[.eyeWidth] = -0.30
            face[.eyeHeight] = -0.04
            face[.iris] = 0.06
        case .theo:
            face = FaceShape(.natural, [.jaw: 0.35, .cheeks: -0.18, .noseSize: 0.22])
            height = 1.84; head = 0.135; legs = 0.50; width = 1.04
            layers = nil; cut = .short
            skin = [0.42, 0.19, 0.108]; hair = [0.036, 0.017, 0.012]; eyes = [0.24, 0.118, 0.028]
            top = [0.18, 0.25, 0.40]; bottom = [0.065, 0.056, 0.045]
        case .aya:
            face = FaceShape.Preset.gentle.face
            height = 1.62; width = 0.77; head = 0.177
            layers = .highPonytail; outfit = .layered
            hair = [0.032, 0.024, 0.056]; skin = [0.88, 0.55, 0.40]
            eyes = [0.18, 0.34, 0.55]; top = [0.55, 0.12, 0.086]; bottom = [0.16, 0.05, 0.08]
        case .kai:
            face = FaceShape(.natural, [.jaw: -0.21, .faceWidth: -0.15, .eyeTilt: 0.28])
            height = 1.69; head = 0.14; legs = 0.495; width = 0.94
            layers = nil; cut = .curly; curl = 0.74; outfit = .shorts
            skin = [0.29, 0.109, 0.065]; hair = [0.027, 0.014, 0.009]
            eyes = [0.18, 0.076, 0.034]; top = [0.76, 0.32, 0.052]
        }
    }

    public var body: CharacterBody {
        var body = CharacterBody(.realistic, height: height, head: head, legs: legs, width: width,
                                 detail: detail, face: face, hand: hand,
                                 colors: [.skin: skin, .eyes: eyes, .hair: hair, .top: top, .bottom: bottom, .shoes: shoes])
        body.bareLegs = outfit != .fitted
        body.muscleTone = tone
        return body
    }

    public func validate() throws {
        try strandHair?.validate()
        try breastDynamics?.validate()
        try lowerBodyDynamics?.validate()
        try upperBodyDynamics?.validate()
        if hasBodyDynamics && detail == .lowPoly {
            throw PolyCoreError.invalidOperation("Choose medium or higher detail for Body Dynamics.")
        }
        guard version == requiredRecipeVersion else { throw PolyCoreError.invalidOperation("Unsupported Studio document version \(version).") }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 80,
              name.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw PolyCoreError.invalidOperation("Give the character a name of 1 to 80 characters.")
        }
        if let problem = body.problem { throw PolyCoreError.invalidOperation(problem) }
        if let portraitStudy, !portraitStudy || !supportsPortraitMaterials {
            throw PolyCoreError.invalidOperation("The portrait study needs a detailed natural face.")
        }
        if let portraitMaterials, !portraitMaterials || !supportsPortraitMaterials {
            throw PolyCoreError.invalidOperation("Portrait materials require a natural face at medium or high detail.")
        }
        guard Self.hemRange.contains(hemRoomMM) else {
            throw PolyCoreError.invalidOperation("Hem room must be between 0 and 6 mm.")
        }
        if let depth = profileDepths, ![depth.x, depth.y, depth.z].allSatisfy({ (-1...1).contains($0) }) {
            throw PolyCoreError.invalidOperation("Chest, waist and hip depths must be between −1 and 1.")
        }
        if let depth = profileSculpt, !(-1...1).contains(depth.nose) || !(-1...1).contains(depth.chin) {
            throw PolyCoreError.invalidOperation("Nose and chin depth offsets must be between −1 and 1.")
        }
        if let contours {
            for side in [contours.left, contours.right] {
                guard (-1...1).contains(side.cheekDepth), side.cheekDepth == 0 || portraitStudy == true else {
                    throw PolyCoreError.invalidOperation("Cheek depth needs the portrait study and a value between −1 and 1.")
                }
                guard (-1...1).contains(side.cheek), (-1...1).contains(side.jaw) else {
                    throw PolyCoreError.invalidOperation("Cheek and jaw offsets must be between −1 and 1.")
                }
            }
        }
        _ = try posture?.pose()
        if let problem = skirt.fitted(to: body).problem { throw PolyCoreError.invalidOperation(problem) }
        for (cut, edits) in grooming ?? [:] {
            guard let style = LayeredCut(rawValue: cut), edits.count <= HairStyle.mostLayers,
                  edits.allSatisfy({ !$0.key.isEmpty && $0.key.count <= HairLayer.longestName && $0.value.valid }) else {
                throw PolyCoreError.invalidOperation("Check the hair layers and their guide settings.")
            }
            var template = HairStyle(.long)
            template.drawn = style
            template.layers = style.validationLayers
            _ = try grooming(template, edits: edits)
        }
        if let tracks = poseTracks {
            var allowed = [String: PoseRegion]()
            for move in Self.motions {
                for region in PoseRegion.allCases { allowed[Self.poseTrack(move, region)] = region }
            }
            guard !tracks.isEmpty, tracks.allSatisfy({ id, track in
                guard let region = allowed[id], track.valid else { return false }
                return track.keys.allSatisfy { region.accepts($0.cue) }
            }) else { throw PolyCoreError.invalidOperation("Invalid pose track, joint angle or motion timing.") }
        }
        if let tracks = eyeTracks {
            let names = Set(Self.motions.flatMap { move in [true, false].map { Self.sideTrack(move, left: $0) } })
            guard !tracks.isEmpty, tracks.allSatisfy({ names.contains($0.key) && $0.value.valid && $0.value.keys.allSatisfy { $0.cue.valid } }) else {
                throw PolyCoreError.invalidOperation("Invalid gaze, squint or eye timing.")
            }
        }
        if let tracks = handTracks {
            let names = Set(Self.motions.flatMap { move in [true, false].map { Self.sideTrack(move, left: $0) } })
            guard !tracks.isEmpty, tracks.allSatisfy({ names.contains($0.key) && $0.value.valid && $0.value.keys.allSatisfy { $0.cue.valid } }) else {
                throw PolyCoreError.invalidOperation("Invalid gesture, motion or finger timing.")
            }
        }
        if let tracks = faceTracks {
            guard !tracks.isEmpty, tracks.count <= Self.motions.count, tracks.allSatisfy({ name, track in
                Self.motions.contains { $0.rawValue == name } && track.valid
            }) else { throw PolyCoreError.invalidOperation("Invalid expression timing, motion or values.") }
        }
        let unit = [roughness, scatter, curl, fringe, swing, stiffness, smile, blink, jaw, hem, flare, drape]
        guard motionFit?.clip == nil || motionFit?.clip == motion, bootFit?.clip == nil, gloveFit?.clip == nil,
              motionFit?.valid != false, motionFit == nil || fittings.outerwear != .none,
              bootFit?.valid != false, bootFit == nil || fittings.boots,
              gloveFit?.valid != false, gloveFit == nil || fittings.gloves,
              controls.valid, fittings.valid, Self.heights.contains(height), Self.widths.contains(width), headRange.contains(head), legRange.contains(legs),
              FaceShape.Setting.allCases.allSatisfy({ face[$0] == 0 || face.supportedSettings.contains($0) }),
              unit.allSatisfy({ (0...1).contains($0) }), [part, brows, gaze, rightLook?.x ?? 0, rightLook?.y ?? 0].allSatisfy({ (-1...1).contains($0) }),
              (0.3...3).contains(length), (0.3...2.5).contains(volume), (0.5...1.5).contains(speed),
              [.medium, .high].contains(detail), Self.motions.contains(motion) else {
            throw PolyCoreError.invalidOperation("The Studio document has unsupported settings.")
        }
    }

    public func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= 256 * 1024 else { throw PolyCoreError.invalidOperation("This Studio document exceeds 256 KB.") }
        return data
    }

    public static func read(_ data: Data) throws -> Self {
        guard data.count <= 256 * 1024 else { throw PolyCoreError.invalidOperation("This Studio document exceeds 256 KB.") }
        let value = try JSONDecoder().decode(Self.self, from: data)
        try value.validate()
        // Check the actual generated cut before an open replaces the
        // current draft and its undo history. make() validates the offsets.
        if value.hasGarmentFit { _ = try value.make(animated: false) }
        return value
    }

    public struct Result: Sendable {
        public let scene: DocumentSnapshot
        public let bodyID: ObjectID
        public let skeletonID: SkeletonID
        public let clipID: ClipID?
        public let command: DocumentCommand
        fileprivate let fittedLayers: [HairLayer]
    }

    /// Work on the generated action before secondary hair motion. Preserve
    /// the rig, static pose, constraints, translations and all other channels.
    private func animateUpperBody(_ scene: inout DocumentSnapshot, rig id: SkeletonID,
                                  clips: [(HumanMove, ClipID)]) throws {
        guard let poseTracks, let rig = scene.skeletons[id] else { return }
        let body = try HumanBones(rig), rest = rig.restWorldMatrices()
        let joints = Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0) })
        for (move, clipID) in clips {
            guard var clip = scene.clips[clipID], clip.startFrame == 0,
                  clip.terminalKeyFrame == nil || clip.terminalKeyFrame == clip.endFrame + 1 else {
                throw PolyCoreError.invalidOperation("Pose keys need a Studio motion starting at frame zero.")
            }
            for region in PoseRegion.allCases where !region.lowerBody {
                guard let track = poseTracks[Self.poseTrack(move, region)] else { continue }
                let keys = track.projected(clip.endFrame)
                guard !keys.isEmpty else { throw PolyCoreError.invalidOperation("Too few frames for the pose keys.") }
                let points = Self.offsets(keys, last: clip.endFrame, looping: clip.terminalKeyFrame != nil)
                let frames = 0...(clip.terminalKeyFrame ?? clip.endFrame)
                let samples = frames.map { Self.poseSample(points, region: region, frame: $0) }
                func write(_ joint: JointID, axes: [PoseAxis], turn: (Quatd, PoseCue) -> Quatd) throws {
                    guard keys.contains(where: { key in axes.contains { key.cue[$0] != 0 } }) else { return }
                    try Task.checkCancellation()
                    let target = TrackTarget.jointRotation(id, joint)
                    let index = clip.tracks.firstIndex { $0.target == target }
                    let original = index.map { clip.tracks[$0] }
                    guard let fallback = rig.poseOverrides[joint]?.rotation ?? joints[joint]?.restLocalTransform.rotation else {
                        throw PolyCoreError.invalidOperation("The selected joint is missing.")
                    }
                    var values = [Keyframe](), previous: Quatd?
                    for f in frames {
                        let tick = clip.tick(atFrame: f == clip.terminalKeyFrame ? 0 : f)
                        let source = original.map { AnimationEvaluator.sampleQuaternion(track: $0, at: tick, defaultValue: fallback) } ?? fallback
                        let q = axes.contains(where: { samples[f][$0] != 0 }) ? turn(source, samples[f]) : source
                        guard let unit = q.normalized() else { throw PolyCoreError.invalidOperation("Invalid joint rotation.") }
                        let next = previous.map { unit.ensuredSignContinuity(relativeTo: $0) } ?? unit
                        values.append(.init(tick: clip.tick(atFrame: f), value: .quat(next), interpolation: .linear))
                        previous = next
                    }
                    if let index { clip.tracks[index].keyframes = values }
                    else { clip.tracks.append(.init(target: target, keyframes: values)) }
                }

                let left = region == .leftArm || region == .leftWrist
                let side = body.side(isLeft: left), sign = left ? 1.0 : -1.0
                switch region {
                case .leftLeg, .rightLeg, .leftFoot, .rightFoot: continue
                case .leftWrist, .rightWrist:
                    guard let hand = side.fullHand, let world = rest[side.hand] else {
                        throw PolyCoreError.invalidOperation("Wrist keys require articulated hands.")
                    }
                    // Match Picture Pose's bone axes and handedness.
                    let axis = world.inverse.transformDirection(hand.axes.columns.0)
                    let across = world.inverse.transformDirection(hand.axes.columns.2)
                    try write(side.hand, axes: region.axes) { source, cue in
                        source * Quatd(axis: axis, angleDegrees: sign * cue[.roll])
                            * Quatd(axis: across, angleDegrees: -sign * cue[.bend])
                    }
                case .leftArm, .rightArm:
                    guard let parent = joints[side.upperArm]?.parentJointID, let world = rest[parent],
                          let upper = joints[side.forearm]?.restLocalTransform.translation.normalized(),
                          let lower = joints[side.hand]?.restLocalTransform.translation.normalized() else {
                        throw PolyCoreError.invalidOperation("Arm keys require a complete arm chain.")
                    }
                    let front = world.inverse.transformDirection(body.forward)
                    let across = world.inverse.transformDirection(body.side)
                    try write(side.upperArm, axes: [.lift, .swing]) { source, cue in
                        Quatd(axis: front, angleDegrees: sign * cue[.lift])
                            * Quatd(axis: across, angleDegrees: -cue[.swing]) * source
                    }
                    try write(side.forearm, axes: [.elbow]) { source, cue in
                        // Bend in the moving elbow plane. Stop at straight
                        // or 150° without flattening a deeper source pose.
                        let a = source.inverse.rotate(upper)
                        let cross = simd_cross(a, lower)
                        let angle = atan2(simd_length(cross), simd_dot(a, lower)) * 180 / .pi
                        let change = min(max(0, 150 - angle), max(-angle, cue[.elbow]))
                        let hinge = cross.normalized() ?? SIMD3<Double>(1, 0, 0)
                        return source * Quatd(axis: hinge, angleDegrees: change)
                    }
                case .head, .spine:
                    let chain = region == .head ? [body.neck, body.head] : [body.spine, body.chest]
                    let links = chain.compactMap { $0 }
                    for joint in links {
                        guard let world = rest[joint] else { throw PolyCoreError.invalidOperation("Missing torso joint.") }
                        let up = world.inverse.transformDirection(body.up)
                        let front = world.inverse.transformDirection(body.forward)
                        let across = world.inverse.transformDirection(body.side)
                        try write(joint, axes: region.axes) { source, cue in
                            let delta = Quatd(axis: up, angleDegrees: cue[.turn])
                                * Quatd(axis: front, angleDegrees: cue[.tilt])
                                * Quatd(axis: across, angleDegrees: cue[.nod] + cue[.lean])
                            return source * Quatd.slerp(.identity, delta, t: 1 / Double(links.count))
                        }
                    }
                }
            }
            scene.clips[clipID] = clip
            // A full-weight IK goal would otherwise pull an edited arm
            // back to the source. A torso turn carries both goals with it.
            func keyed(_ region: PoseRegion) -> Bool {
                poseTracks[Self.poseTrack(move, region)]?.keys.contains { !$0.cue.isSource } == true
            }
            let arms = [true, false].filter { keyed(.spine) || keyed($0 ? .leftArm : .rightArm) }
            if !arms.isEmpty { try alignArmGoals(&scene, clip: clip, body: body, sides: arms) }
        }
    }

    /// Source support and resolved ankle travel in the figure's own space.
    /// The lowest of three sole landmarks estimates contact on a flat floor.
    public struct FootFrame: Sendable, Equatable {
        public let protected: Bool
        public let influence: Double
        public let limited: Bool
        public let delta: SIMD3<Double>
    }

    /// Keep the source knee guides, pelvis, opposite leg and toe articulation.
    /// Bake the forward pose as well as the goal so native IK, skinning and
    /// interchange see the same ankle position and foot orientation.
    private func animateLegs(_ scene: inout DocumentSnapshot, rig id: SkeletonID, motion move: HumanMove,
                             clipID: ClipID, inspect: Bool) throws -> [Bool: [FootFrame]] {
        let regions = PoseRegion.allCases.filter { $0.lowerBody }
        let tracks = regions.compactMap { region -> (PoseRegion, MotionTrack<PoseCue>)? in
            guard let track = poseTracks?[Self.poseTrack(move, region)] else { return nil }
            return (region, track)
        }
        guard inspect || !tracks.isEmpty else { return [:] }
        guard let rig = scene.skeletons[id], let clip = scene.clips[clipID], clip.startFrame == 0 else {
            throw PolyCoreError.invalidOperation("Leg keys require a Studio motion.")
        }
        let body = try HumanBones(rig), rest = rig.restWorldMatrices()
        let size = BodyMeasure(body, in: scene)
        let order = Array(rig.joints.indices)
        let joints = Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0) })
        var points = [PoseRegion: [PoseKey]]()
        for (region, track) in tracks {
            let keys = track.projected(clip.endFrame)
            guard !keys.isEmpty else { throw PolyCoreError.invalidOperation("Too few frames for the leg keys.") }
            points[region] = Self.offsets(keys, last: clip.endFrame, looping: clip.terminalKeyFrame != nil)
        }
        let preserve = [.walk, .run, .dance, .jump].contains(move)
        var frames = [Bool: [FootFrame]](), poses = [(frame: Int, change: PoseChange)]()
        var changed = false
        for f in 0...clip.endFrame {
            try Task.checkCancellation()
            let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: clipID, frame: f)
            var locals = PoseDrag.locals(of: rig, pose: pose)
            let worlds = SkinningEvaluator.computeWorldMatrices(orderedIndices: order, joints: rig.joints, localTransforms: locals)
            var change = PoseChange()
            for left in [true, false] {
                let side = body.side(isLeft: left), sign = left ? 1.0 : -1.0
                let leg: PoseRegion = left ? .leftLeg : .rightLeg
                let foot: PoseRegion = left ? .leftFoot : .rightFoot
                let toes = side.toes ?? side.foot
                guard var goal = rig.ikConstraints.first(where: { $0.endEffectorJointID == side.foot }),
                      goal.chainLength == 2, goal.weight == 1,
                      let bind = rest[side.foot], let end = rest[toes], let toe = worlds[toes],
                      let current = worlds[side.foot], let thigh = worlds[side.thigh], let shin = worlds[side.shin] else {
                    throw PolyCoreError.invalidOperation("Leg keys need a two-bone Studio leg with full IK.")
                }
                let base = bind.transformPoint(.zero), ankle = current.transformPoint(.zero)
                var heel = base - body.forward * size.heel, tip = base + body.forward * size.toe
                var ball = end.transformPoint(.zero)
                heel.y = size.floor; tip.y = size.floor; ball.y = size.floor
                let shoe = current * bind.inverse, front = toe * end.inverse
                let markers = [shoe.transformPoint(heel), front.transformPoint(ball), front.transformPoint(tip)]
                let low = markers.map(\.y).min()! - size.floor
                // Leave the source completely alone at contacts, including
                // rolling toes. Ease the offset in over the next centimeter.
                let gain = preserve ? min(1, max(0, (low - 0.002) / 0.01)) : 1.0
                let step = Self.poseSample(points[leg] ?? [], region: leg, frame: f)
                let tilt = Self.poseSample(points[foot] ?? [], region: foot, frame: f)
                var delta = SIMD3<Double>.zero, limited = false
                if gain > 0 && (!step.isSource || !tilt.isSource) {
                    let height = step[.raise] * gain / 100
                    // A stationary foot can pivot but must first lift to slide.
                    let free = preserve ? 1 : min(1, max(0, (height + low) / 0.02))
                    let slide = body.forward * step[.stride] + body.side * (sign * step[.outward])
                    delta = body.up * height + slide * (gain * free / 100)
                    limited = free < 0.999 && simd_length(slide) > 1e-7
                    let pitch = tilt[.pitch] * gain
                    let roll = Quatd(axis: body.side, angleDegrees: pitch)
                    let turn = Quatd(axis: body.up, angleDegrees: sign * tilt[.toeOut] * gain)
                    let rotate = turn * roll
                    let pivot = (pitch > 0 ? markers[2] : markers[0]) - ankle
                    delta += turn.rotate(pivot - roll.rotate(pivot)) * (1 - free)
                    let lowest = markers.map { (ankle + delta + rotate.rotate($0 - ankle)).y }.min()!
                    delta.y += max(0, size.floor - lowest)

                    // Prefer the requested height. Shorten the horizontal step
                    // at full extension rather than stretching bones or moving hips.
                    let hip = thigh.transformPoint(.zero), knee = shin.transformPoint(.zero)
                    let reach = simd_distance(hip, knee) + simd_distance(knee, ankle)
                    if simd_distance(hip, ankle + delta) > reach + 1e-10 {
                        let raised = body.up * delta.y, across = delta - raised
                        var a = 0.0, b = 1.0
                        for _ in 0..<24 {
                            let t = (a + b) / 2
                            if simd_distance(hip, ankle + raised + across * t) <= reach { a = t } else { b = t }
                        }
                        delta = raised + across * a
                        limited = true
                    }
                    if let pole = goal.poleObjectID {
                        let objects = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
                        guard let world = objects[pole] else { throw PolyCoreError.invalidOperation("Missing knee guide.") }
                        let own = rig.place(in: objects)?.inverse ?? matrix_identity_double4x4
                        goal.poleTargetPosition = (own * world).transformPoint(.zero)
                        goal.poleObjectID = nil
                    }
                    goal.targetObjectID = nil
                    goal.targetWorldPosition = ankle + delta
                    try SkinningEvaluator.solveIK(goal, skeleton: rig, jointByID: joints, objectWorldMatrices: [:],
                                                   localTransforms: &locals, worldByID: worlds)
                    let solved = SkinningEvaluator.computeWorldMatrices(orderedIndices: order, joints: rig.joints,
                                                                        localTransforms: locals)
                    guard let parent = solved[side.shin], let target = solved[side.foot] else {
                        throw PolyCoreError.invalidOperation("Missing ankle after the leg solve.")
                    }
                    let actual = target.transformPoint(.zero) - ankle
                    if simd_distance(delta, actual) > 1e-6 { limited = true }
                    delta = actual
                    let wanted = rotate * SkinningEvaluator.extractRotation(current)
                    locals[side.foot]?.turn(to: wanted, below: parent, share: 1)
                    changed = true
                }
                frames[left, default: []].append(FootFrame(protected: gain == 0, influence: gain, limited: limited, delta: delta))
                if points[leg] != nil || points[foot] != nil {
                    for bone in [side.thigh, side.shin, side.foot] { change.bones[bone] = locals[bone] }
                    change.goals[goal.id] = ankle + delta
                }
            }
            poses.append((f, change))
        }
        if changed {
            let keys = PoseKeys(poses: poses, isSmooth: false, loopFrame: clip.terminalKeyFrame)
            let command = try scene.poseKeysCommand(keys, skeletonID: id, clip: clip, label: "Key legs and feet")
            scene = try DocumentReducer.apply(command: command, to: scene, selection: .init(), nextRevision: scene.revision).get().snapshot
        }
        return frames
    }

    /// Use the generated rig's forward pose to place its existing hand
    /// targets and guide the elbows. Keep solver weights, bone lengths,
    /// constraints and the armature-to-scene placement under native control.
    private func alignArmGoals(_ scene: inout DocumentSnapshot, clip: AnimationClip,
                               body: HumanBones, sides: [Bool]) throws {
        guard let rig = scene.skeletons[body.skeleton.id] else {
            throw PolyCoreError.invalidOperation("The pose rig is missing.")
        }
        let chains = sides.flatMap { left in
            let arm = body.side(isLeft: left)
            return rig.ikConstraints.filter { $0.endEffectorJointID == arm.hand && $0.weight > 0 }
                .map { (arm, $0) }
        }
        guard !chains.isEmpty else { return }
        let order = Array(rig.joints.indices)
        var poses = [(frame: Int, change: PoseChange)]()
        for frame in clip.startFrame...clip.endFrame {
            try Task.checkCancellation()
            let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: clip.id, frame: frame)
            let locals = PoseDrag.locals(of: rig, pose: pose)
            let forward = SkinningEvaluator.computeWorldMatrices(orderedIndices: order, joints: rig.joints, localTransforms: locals)
            var change = PoseChange()
            for (arm, goal) in chains {
                guard goal.chainLength == 2, let hand = forward[arm.hand], let elbow = forward[arm.forearm] else {
                    throw PolyCoreError.invalidOperation("Pose keys require a two-bone arm.")
                }
                change.goals[goal.id] = hand.transformPoint(.zero)
                change.poles[goal.id] = elbow.transformPoint(.zero)
            }
            poses.append((frame, change))
        }
        let keys = PoseKeys(poses: poses, isSmooth: false, loopFrame: clip.terminalKeyFrame)
        let command = try scene.poseKeysCommand(keys, skeletonID: rig.id, clip: clip, label: "Follow arm pose")
        scene = try DocumentReducer.apply(command: command, to: scene, selection: .init(), nextRevision: scene.revision).get().snapshot
    }

    /// Layer hand cues over the same motions used by the preview and
    /// insertion. Keep both the generated tracks and the user's static pose
    /// available while resolving an explicit return to the source motion.
    private func withHandKeys(_ source: DocumentSnapshot, rig id: SkeletonID,
                              clips: [(HumanMove, ClipID)]) throws -> DocumentSnapshot {
        var scene = try posingHands(source, rig: id)
        guard let handTracks, !clips.isEmpty, let skeleton = source.skeletons[id] else { return scene }
        let bones = try HumanBones(skeleton)
        for (move, clipID) in clips {
            for left in [true, false] {
                guard let track = handTracks[Self.sideTrack(move, left: left)] else { continue }
                guard let hand = bones.side(isLeft: left).fullHand, hand.digits.count == 5,
                      let original = source.clips[clipID], var clip = scene.clips[clipID],
                      clip.startFrame == 0, clip.terminalKeyFrame == nil || clip.terminalKeyFrame == clip.endFrame + 1 else {
                    throw PolyCoreError.invalidOperation("This motion needs a complete hand rig and a supported frame range.")
                }
                let keys = track.projected(clip.endFrame)
                guard !keys.isEmpty else { throw PolyCoreError.invalidOperation("The clip is too short for the saved hand keys.") }
                let base = left ? fittings.leftHand : fittings.rightHand
                let fingers = left ? controls.left : controls.right
                let still = HandCue(base, fingers: fingers).articulated.map { hand.locals($0, in: skeleton) }
                let authored = keys.map { key in key.cue.articulated.map { hand.locals($0, in: skeleton) } }
                let final = clip.terminalKeyFrame ?? clip.endFrame
                for digit in HandModel.Finger.allCases {
                    try Task.checkCancellation()
                    let indices = keys.indices.filter { keys[$0].cue.only == nil || keys[$0].cue.only == digit }
                    guard !indices.isEmpty else { continue }
                    // A return to source over an unposed hand needs no bake.
                    if still == nil && indices.allSatisfy({ authored[$0] == nil }) { continue }
                    for joint in hand.digits[digit.rawValue] {
                        let target = TrackTarget.jointRotation(id, joint)
                        let raw = original.tracks.first { $0.target == target }
                        guard let rest = skeleton.joints.first(where: { $0.id == joint }) else {
                            throw PolyCoreError.invalidOperation("A finger joint is missing.")
                        }
                        let fallback = skeleton.poseOverrides[joint]?.rotation ?? rest.restLocalTransform.rotation
                        var anchors: [(time: Int, turn: Quatd?)] = indices.map { (keys[$0].frame, authored[$0]?[joint]?.rotation) }
                        if anchors.first?.time != 0 { anchors.insert((0, still?[joint]?.rotation), at: 0) }
                        if clip.terminalKeyFrame != nil { anchors.append((final, anchors[0].turn)) }
                        else if anchors.last?.time != final { anchors.append((final, still?[joint]?.rotation)) }

                        // Sample the moving source at each frame of a blend.
                        // Two source anchors reproduce the source between them.
                        var values = [Keyframe](), previous: Quatd?
                        var right = 1
                        for frame in 0...final {
                            while frame > anchors[right].time { right += 1 }
                            let a = anchors[right - 1], b = anchors[right]
                            let t = Double(frame - a.time) / Double(b.time - a.time)
                            let tick = clip.tick(atFrame: frame)
                            var live = fallback
                            if let raw, a.turn == nil || b.turn == nil {
                                let sourceTick = frame == clip.terminalKeyFrame ? clip.tick(atFrame: 0) : tick
                                live = AnimationEvaluator.sampleQuaternion(track: raw, at: sourceTick, defaultValue: fallback)
                            }
                            let turn = Quatd.slerp(a.turn ?? live, b.turn ?? live, t: t)
                            let q = previous.map { turn.ensuredSignContinuity(relativeTo: $0) } ?? turn
                            values.append(Keyframe(tick: tick, value: .quat(q), interpolation: .linear))
                            previous = q
                        }
                        if let i = clip.tracks.firstIndex(where: { $0.target == target }) {
                            clip.tracks[i].keyframes = values
                        } else {
                            clip.tracks.append(AnimationTrack(target: target, keyframes: values))
                        }
                    }
                }
                scene.clips[clipID] = clip
            }
        }
        return scene
    }

    public func sceneName(in scene: DocumentSnapshot) -> String {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let taken = Set(scene.objects.values.map(\.name))
        let counted = NumberedName.counted(label, among: taken)
        guard counted.count > 80, label.count <= 80 else { return counted }
        let names = Set(taken.map { $0.lowercased() })
        var number = 2
        while true {
            let suffix = " \(number)"
            let candidate = String(label.prefix(80 - suffix.count)) + suffix
            if !names.contains(candidate.lowercased()) { return candidate }
            number += 1
        }
    }

    /// The same graph powers the draft, the one-step insertion and delivery. A static
    /// preview omits clip solving. Delivery includes idle plus the selected performance.
    public func make(in base: DocumentSnapshot = .makeEmpty(), at place: SIMD3<Double> = .zero,
                     animated: Bool = true) throws -> Result {
        try validate()
        try Task.checkCancellation()
        let id = ObjectID(), label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let made = try NewFigure.add(body, name: label, objectID: id, at: place, blinks: autoBlink,
                                     moves: .init(moves: []), hair: nil, to: base)
        var scene = base
        func apply(_ command: @autoclosure () throws -> DocumentCommand) throws {
            try Task.checkCancellation()
            scene = try DocumentReducer.apply(command: command(), to: scene, selection: .init(),
                                               nextRevision: base.revision).get().snapshot
        }
        try apply(made.command)
        if scene.objects[id]?.figure == nil { try apply(.setFigure(objectID: id, FigureShape(body))) }
        if let meshID = scene.objects[id]?.kind.meshData?.meshID, let original = scene.meshes[meshID] {
            var shaped = try torso(original)
            if controls.resizesLimbs {
                guard var rig = scene.skeletons[made.skeletonID], let skin = scene.objects[id]?.kind.meshData?.skinBinding else {
                    throw PolyCoreError.invalidOperation("The Studio figure is missing its skin or skeleton.")
                }
                var keys = scene.objects[id]?.kind.meshData?.shapeKeys ?? []
                shaped = try resizeLimbs(shaped, skin: skin, keys: &keys, rig: &rig, at: place)
                scene.skeletons[rig.id] = rig
                if tone > 0 { try apply(.setShapeKeys(objectID: id, keys: keys, label: "Fit bend corrections")) }
            }
            if shaped !== original {
                try apply(.replaceMesh(meshID: meshID, newMesh: shaped, label: "Shape body"))
            }
        }
        let layersToFit = garments
        if !layersToFit.isEmpty { try apply(scene.dressCommand(layersToFit, on: id).command) }
        if !hasBodyProfile && hemRoomMM == 0 {
            for command in try fitCommands(in: scene, on: id) { try apply(command) }
        }
        if outfit == .layered {
            try apply(scene.ruffleCommand(skirt.fitted(to: body), on: id).command)
        }
        if outfit == .pleated {
            try apply(scene.studioGarmentCommand(for: id, length: hem, flare: flare, drape: drape, color: bottom))
        }
        if teeth { try apply(scene.studioDentitionCommand(for: id)) }
        if face.style == .natural { try apply(naturalEyes(in: scene, on: id)) }
        var fittedLayers = [HairLayer]()
        if wearsHair && strandHair == nil {
            try Task.checkCancellation()
            var style: HairStyle
            if let layers {
                style = try scene.drawnStyle(layers, on: id)
                fittedLayers = style.layers ?? []
                if let edits = grooming?[layers.rawValue] {
                    style = try grooming(style, edits: edits)
                }
                style.overEyes = fringe
                style.tones = fittings.tones
                style.swing = HairSwing(swing: swing, stiffness: stiffness)
            } else {
                style = HairStyle(cut, length: length, volume: volume, part: part, curl: curl, color: hair)
            }
            try apply(scene.hairCommand(style, on: id).command)
        }
        if hasBodyProfile || hemRoomMM != 0 {
            scene = try shapingProfile(scene, on: id)
            scene = try shapingHem(scene, on: id)
            for command in try fitCommands(in: scene, on: id) { try apply(command) }
        }
        if let command = try sculpt(in: scene, on: id) { try apply(command) }
        guard let data = scene.objects[id]?.kind.meshData, let rig = scene.skeletons[made.skeletonID] else {
            throw PolyCoreError.invalidOperation("The Studio figure is missing its skin or skeleton.")
        }
        // Sparse actions inherit any unkeyed joint from the standing rig.
        // Use the same neutral base as Preview and key custom joints only in Picture Pose.
        scene.skeletons[rig.id] = try posedRig(rig, in: scene, usePosture: !animated)
        try apply(expression(on: id, data: data))
        if portraitStudy == true { refitStudy(in: &scene, body: id) }
        for case let slot? in data.materialSlots {
            guard var material = scene.materials[slot], material.name == "\(label) \(CharacterBody.Part.skin.title)" else { continue }
            material.roughnessFactor = roughness
            material.subsurfaceFactor = scatter
            material.subsurfaceColor = skin
            try apply(.updateMaterial(material: material))
        }
        var clipID: ClipID?
        var madeClips = [(HumanMove, ClipID)]()
        if animated {
            let moves = motion == .idle ? [motion] : [motion, .idle]
            let clips = try scene.humanMovesCommand(.init(moves: moves, style: controls.style, speed: speed), skeletonID: rig.id, name: label)
            try apply(clips.command)
            clipID = clips.moves.first?.clipID
            madeClips = zip(moves, clips.moves).map { ($0, $1.clipID) }
            try animateUpperBody(&scene, rig: rig.id, clips: madeClips)
            for (move, clip) in madeClips {
                _ = try animateLegs(&scene, rig: rig.id, motion: move, clipID: clip, inspect: false)
            }
            try animateFace(&scene, on: id, clips: madeClips)
            try animateEyes(&scene, on: id, neutral: data, clips: madeClips)
            if let clipID { try animateFit(&scene, on: id, clipID: clipID) }
            if let posture {
                let pose = try scene.picturePoseCommand(posture.pose(), skeletonID: rig.id, height: height, name: label)
                try apply(pose.command)
            }
            scene = try HairMotion.onNewFigure(rig.id, in: scene)
        }
        scene = try withHandKeys(scene, rig: rig.id, clips: madeClips)
        if let setup = try dynamicsSetup(in: scene, body: id) {
            let created = scene.clips.keys.filter { base.clips[$0] == nil }.sorted()
            scene = try setup.animated(created, idle: Set(madeClips.filter { $0.0 == .idle }.map { $0.1 }))
        }
        // Bind after all fitting, shapes and motion have been authored. Only the new figure is decorated.
        if portraitMaterials == true {
            scene = try Preview.FrameSource(scene: scene, bodyID: id, skeletonID: rig.id,
                                            fittedLayers: fittedLayers, study: portraitStudy == true).portraitScene()
        }
        scene = try addingStrands(to: scene, on: id, clips: madeClips.map { $0.1 })
        scene.renderSettings.activeClipID = base.clips.isEmpty ? clipID : base.renderSettings.activeClipID
        let command = DocumentCommand.batch(commands: [
            .requireRevision(documentID: base.documentID, revision: base.revision),
            base.change(to: scene, label: "Add \(label)"), .selectObjects(ids: [id])
        ], label: "Add \(label)")
        return Result(scene: scene, bodyID: id, skeletonID: rig.id, clipID: clipID, command: command, fittedLayers: fittedLayers)
    }

    /// Natural irises, pupils and whites share vertices on a closed ball.
    /// Rotate every ring about the fitted eye, never translate a painted cap.
    /// Derive the lids from the shaped blink of this particular face.
    private func naturalEyes(in scene: DocumentSnapshot, on id: ObjectID) throws -> DocumentCommand {
        guard let object = scene.objects[id], let data = object.kind.meshData,
              let mesh = scene.meshes[data.meshID] else { throw PolyCoreError.objectNotFound(id) }
        let names = Set([CharacterBody.Part.eyes, .pupils, .eyeWhites].map { object.name + " " + $0.title })
        let slots = Set(data.materialSlots.enumerated().compactMap { index, material -> UInt32? in
            guard let material, let name = scene.materials[material]?.name, names.contains(name) else { return nil }
            return UInt32(index)
        })
        guard slots.count == 3 else { throw PolyCoreError.invalidOperation("Missing natural eye surfaces.") }
        let corners = mesh.corners
        var ids = Set<UInt64>()
        for face in mesh.faces where slots.contains(face.materialSlot) {
            let start = Int(face.cornerStart)
            for i in start..<(start + Int(face.cornerCount)) { ids.insert(corners[i].vertexID) }
        }
        let eyes = Dictionary(uniqueKeysWithValues: mesh.vertices.filter { ids.contains($0.id) }.map {
            ($0.id, SIMD3<Double>(pgVec3d: $0.position))
        })
        var keys = data.shapeKeys, pads = data.faceControls
        var look = [FaceControl.Link](), squint = [FaceControl.Link]()
        for left in [true, false] {
            let side = left ? "Left" : "Right"
            let points = eyes.filter { ($0.value.x > 0) == left }
            guard let front = points.values.max(by: { $0.z < $1.z }),
                  let back = points.values.min(by: { $0.z < $1.z }), front.z > back.z,
                  let blink = keys.first(where: { $0.name == "eyeBlink" + side }), !blink.vertexDeltas.isEmpty else {
                throw PolyCoreError.invalidOperation("Missing \(side.lowercased()) eye or eyelid.")
            }
            let center = (front + back) * 0.5
            func turn(_ name: String, _ direction: FaceControl.Direction, _ radians: Double, _ axis: SIMD3<Double>) {
                let rotation = simd_quatd(angle: radians, axis: axis)
                let deltas = points.mapValues { rotation.act($0 - center) - ($0 - center) }
                let key = ShapeKey(name: "eyeLook" + name + side, vertexDeltas: deltas)
                keys.append(key)
                look.append(.init(key.id, direction))
            }
            let angles = EyeRotation(drawn: false)
            turn(left ? "Out" : "In", .right, angles.horizontal, [0,1,0])
            turn(left ? "In" : "Out", .left, -angles.horizontal, [0,1,0])
            turn("Up", .up, angles.up, [1,0,0])
            turn("Down", .down, angles.down, [1,0,0])

            // A squint raises the lower lid more than a partial blink.
            let tight = blink.vertexDeltas.mapValues { delta in
                delta * (delta.y > 0 ? 0.68 : 0.32)
            }
            let key = ShapeKey(name: "eyeSquint" + side, vertexDeltas: tight)
            keys.append(key)
            squint += [.init(key.id, .up), .init(key.id, left ? .right : .left)]
        }
        let u = height * head
        pads.append(.init(name: "Look", position: [1.17*u, height - 0.12*u, 0.2*u], links: look))
        pads.append(.init(name: "Squint", position: [1.17*u, height - 0.40*u, 0.2*u], links: squint))
        return .batch(commands: [.setShapeKeys(objectID: id, keys: keys, label: "Natural eye shapes"),
                                 .setFaceControls(objectID: id, controls: pads, label: "Eye controls")], label: "Fit eyes")
    }

    /// A linear fraction of a turn cuts through the ball. At half gaze that
    /// chord can bury the illustrated iris under the white. For a rotation of
    /// angle a, the chord to t*a equals the original chord turned by (t-1)*a/2
    /// and scaled by sin(t*a/2)/sin(a/2). Factor out t, which the face control
    /// supplies. Turn the vertical displacement by the yaw for a composed
    /// rotation. Both layers get the same transform, even on diagonal looks.
    private func fitGaze(_ keys: inout [ShapeKey], left: Bool) {
        let gaze = look(left: left)
        guard gaze != .zero else { return }
        let side = left ? "Left" : "Right"
        let angles = EyeRotation(drawn: face.style == .anime)
        let h = angles.horizontal * (gaze.x > 0 ? 1.0 : -1.0)
        let v = gaze.y > 0 ? angles.up : angles.down
        let yaw = simd_quatd(angle: h * abs(gaze.x), axis: [0,1,0])
        func arc(_ name: String, _ fraction: Double, angle: Double, axis: SIMD3<Double>, vertical: Bool) {
            let t = abs(fraction)
            guard t > 1e-12, let i = keys.firstIndex(where: { $0.name == "eyeLook" + name + side }) else { return }
            let half = angle * 0.5
            let scale = sin(t * half) / (t * sin(half))
            let turn = simd_quatd(angle: (t - 1) * half, axis: axis)
            let rotation = vertical ? yaw * turn : turn
            keys[i].vertexDeltas = keys[i].vertexDeltas.mapValues { rotation.act($0) * scale }
        }
        arc((gaze.x > 0) == left ? "Out" : "In", gaze.x, angle: h, axis: [0,1,0], vertical: false)
        arc(gaze.y > 0 ? "Up" : "Down", gaze.y, angle: v, axis: [1,0,0], vertical: true)
    }

    /// Distances use head-height units. Keep both footprints clear of
    /// the lips even after a change in face length or feature height.
    private struct ProfileRegion {
        let nose, chin, lipTop, lipBottom: Double
        init(_ pins: FaceLandmarks, illustrated: Bool) {
            nose = 1 - pins.nose.y
            chin = 1 - pins.chin.y + (illustrated ? 0.039 : 0.062)
            lipTop = 1 - (pins.upperLip ?? pins.mouthLeft).y + 0.014
            lipBottom = 1 - (pins.lowerLip ?? pins.mouthLeft).y - 0.018
        }

        /// A compact, smooth displacement along Z. No influence on the
        /// opposite feature, eye corners, teeth or lateral contours.
        func weight(_ p: SIMD3<Double>, nose tip: Bool) -> Double {
            guard p.z > 0.16, abs(p.x) < 0.105 else { return 0 }
            let y = tip ? nose : chin
            let radius = tip ? (p.y < y ? min(0.085, y - lipTop) : 0.103)
                             : (p.y > y ? min(0.088, lipBottom - y) : 0.09)
            guard radius > 0, abs(p.y - y) < radius else { return 0 }
            func fade(_ t: Double) -> Double {
                let v = max(0, min(1, t))
                return v * v * (3 - 2 * v)
            }
            return fade((p.z - 0.16) / 0.12) * fade(1 - abs(p.x) / (tip ? 0.087 : 0.105))
                * fade(1 - abs(p.y - y) / radius)
        }
    }

    /// Modify only rest positions, after fitting accessories to the shared head.
    /// Rig weights, relative expression deltas and vertex identities stay intact.
    private func sculpt(in scene: DocumentSnapshot, on id: ObjectID) throws -> DocumentCommand? {
        guard contours != nil || profileSculpt != nil || portraitStudy == true else { return nil }
        guard let data = scene.objects[id]?.kind.meshData, let mesh = scene.meshes[data.meshID] else {
            throw PolyCoreError.objectNotFound(id)
        }
        let unit = head * height, chin = height * (1 - head)
        let pins = FaceLandmarks.project(face, height: 1)
        let profile = ProfileRegion(pins, illustrated: face.style == .anime)
        let cheek = 1 - (pins.cheek?.y ?? 0.69), jaw = 1 - (pins.jaw?.y ?? 0.84)
        let top = min(cheek + 0.105, 1 - (pins.lowerLid?.y ?? 0.55) - 0.012)
        func smooth(_ t: Double) -> Double {
            let v = max(0, min(1, t))
            return v * v * (3 - 2 * v)
        }
        let rest = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        let surface = portraitStudy == true
            ? NaturalStudy(amount: 1, bare: !wearsHair, fine: detail == .high).shaped(rest, on: mesh, chin: chin, unit: unit)
            : rest
        // Evaluate artist offsets after the rest sculpt. Each gesture starts
        // from the same base and cannot diffuse into the protected half.
        let positions = surface.map { p -> SIMD3<Double> in
            let y = (p.y - chin) / unit
            let x = abs(p.x) / unit, z = p.z / unit
            if let depth = profileSculpt, x < 0.105, y > -0.12, y < 0.56 {
                let point = SIMD3(x, y, z)
                let shift = depth.nose * profile.weight(point, nose: true) + depth.chin * profile.weight(point, nose: false)
                return p + SIMD3(0, 0, unit * 0.034 * shift)
            }
            guard let contours, y > jaw - 0.13, y < top else { return p }
            // Anchor the mouth, midline and back of the skull. Feather into the lower lid.
            guard x > 0.105, x < 0.43, z > -0.045 else { return p }
            let side = p.x > 0 ? contours.left : contours.right
            guard side != Contour() else { return p }
            let weight = unit * smooth((x - 0.105) / 0.115) * smooth((0.43 - x) / 0.105)
                * smooth((z + 0.045) / 0.14) * smooth((top - y) / 0.075)
            let c = smooth(1 - abs(y - cheek) / 0.125)
            let j = smooth(1 - abs(y - jaw) / 0.13)
            let width = weight * (side.cheekWidth * c + side.jawWidth * j)
            return p + SIMD3(p.x > 0 ? width : -width, 0, weight * 0.018 * (side.cheek + side.cheekDepth) * c)
        }
        return .replaceMesh(meshID: data.meshID, newMesh: try mesh.rebuildingWithPositions(positions).get(),
                            label: "Sculpt facial landmarks")
    }

    /// Transfer the lid arc to the larger optical disc before attaching lashes.
    /// Keep key IDs, key times, gaze, and the lower, stationary rim untouched.
    private func refitStudy(in scene: inout DocumentSnapshot, body: ObjectID) {
        guard var object = scene.objects[body], var data = object.kind.meshData,
              let mesh = scene.meshes[data.meshID] else { return }
        let unit = height * head
        let positions = Dictionary(uniqueKeysWithValues: mesh.vertices.map {
            ($0.id, SIMD3<Double>(pgVec3d: $0.position))
        })
        for i in data.shapeKeys.indices where data.shapeKeys[i].name.hasPrefix("eyeBlink") {
            var shifts = data.shapeKeys[i].vertexDeltas
            for (id, delta) in shifts where delta.y < 0 {
                guard let p = positions[id] else { continue }
                let travel = min(1, -delta.y / (0.028 * unit))
                let offset = (abs(p.x) / unit - 0.133) / 0.045
                shifts[id] = delta + SIMD3(0, -0.002, 0.012) * (unit * travel * exp(-offset * offset))
            }
            data.shapeKeys[i].vertexDeltas = shifts
        }
        if !wearsHair, data.materialSlots.count > 1, let cap = data.materialSlots[1],
           let name = scene.materials[cap]?.name, let skin = data.materialSlots[0], let base = scene.materials[skin] {
            scene.materials[cap] = base.copied(id: cap, name: name)
        }
        object.kind = .mesh(data)
        scene.objects[body] = object
    }

    private func expression(on id: ObjectID, data: MeshObjectData) -> DocumentCommand {
        var controls = data.faceControls
        let values = ["Smile": SIMD2(fittings.asymmetricSmile, smile), "Open Mouth": [0, -jaw], "Blink": [fittings.wink, blink],
                      "Brows": [0, brows], "Look": [gaze, fittings.lookUp], "Squint": [self.controls.squintSide, fittings.squint]]
        for i in controls.indices {
            if let value = values[controls[i].name] { controls[i].value = value }
        }
        if let rightLook, let i = controls.firstIndex(where: { $0.name == "Look" }) {
            let right = Set(data.shapeKeys.filter { $0.name.hasPrefix("eyeLook") && $0.name.hasSuffix("Right") }.map(\.id))
            let links = controls[i].links.filter { right.contains($0.shapeKeyID) }
            controls[i].links.removeAll { right.contains($0.shapeKeyID) }
            controls[i].name = "Look L"
            let point = controls[i].position + SIMD3<Double>(0.32 * height * head, 0, 0)
            controls.append(FaceControl(name: "Look R", position: point, links: links, value: rightLook))
        }

        // A blink closes the remaining aperture. At full closure its endpoint
        // is exactly the original blink, including for keyed and automatic lids.
        // Start from the neutral cached shapes on every edit.
        var commands = [DocumentCommand]()
        var keys = data.shapeKeys
        for left in [true, false] {
            fitGaze(&keys, left: left)
            let strength = self[.squint, left: left], side = left ? "Left" : "Right"
            guard strength > 0, let blink = keys.firstIndex(where: { $0.name == "eyeBlink" + side }),
                  let squint = keys.first(where: { $0.name == "eyeSquint" + side }) else { continue }
            for (vertex, delta) in squint.vertexDeltas {
                keys[blink].vertexDeltas[vertex, default: .zero] -= delta * strength
            }
        }
        if keys != data.shapeKeys { commands.append(.setShapeKeys(objectID: id, keys: keys, label: "Fit gaze and lids")) }
        commands.append(.setFaceControls(objectID: id, controls: controls, label: "Expression"))
        return .batch(commands: commands, label: "Expression")
    }

    /// A preview owns at most one standing character and one performance. Both
    /// are immutable bases, so changing a slider cannot accumulate deformation.
    public struct Preview: Sendable {
        public struct FrameSource: Sendable {
            public let scene: DocumentSnapshot
            public let bodyID: ObjectID
            public let skeletonID: SkeletonID
            public var clipID: ClipID? { scene.renderSettings.activeClipID }
            public let fittedLayers: [HairLayer]
            public fileprivate(set) var steps: [Bool: [FootFrame]] = [:]

            var study = false

            /// Apply an approximate width change to the dressed rest pose.
            /// Every drag sample starts at the same source. Release performs
            /// the normal cut and garment fit, independent of this image.
            public func previewWidths(from origin: StudioCharacter, to value: StudioCharacter) throws -> Self {
                guard let binding = scene.objects[bodyID]?.kind.meshData?.skinBinding, clipID == nil else { return self }
                var delta = origin
                delta.fittings.chest = 0
                delta.fittings.shoulders = value.fittings.shoulders - origin.fittings.shoulders
                delta.fittings.waist = value.fittings.waist - origin.fittings.waist
                delta.fittings.hips = value.fittings.hips - origin.fittings.hips
                var edits = [DocumentCommand]()
                for id in scene.objectOrder {
                    guard let obj = scene.objects[id], let data = obj.kind.meshData,
                          id == bodyID || (obj.parentID == bodyID && obj.hair == nil
                            && data.skinBinding?.skeletonID == binding.skeletonID),
                          let mesh = scene.meshes[data.meshID] else { continue }
                    try Task.checkCancellation()
                    let draft = try delta.torso(mesh)
                    if draft !== mesh {
                        edits.append(.replaceMesh(meshID: data.meshID, newMesh: draft, label: "Preview width"))
                    }
                }
                let result = try DocumentReducer.apply(command: .batch(commands: edits, label: "Preview widths"),
                                                       to: scene, selection: .init(), nextRevision: scene.revision).get()
                return Self(scene: result.snapshot, bodyID: bodyID, skeletonID: skeletonID, fittedLayers: fittedLayers, study: study)
            }
        }
        // One private result per preview. Exclude only material properties that
        // we can reapply without changing object IDs, pose tracks or the cut.
        private var response: (StudioCharacter, Bool, Bool, FrameSource)?
        private var geometry: StudioCharacter?
        private var standing: FrameSource?
        private var performance: (HumanMove, HumanMove.Style, Double, DocumentSnapshot)?
        private var posed: ([String: MotionTrack<PoseCue>]?, DocumentSnapshot, [Bool: [FootFrame]])?
        public init() {}

        /// Bind to the unsculpted cage, then follow these vertex IDs through
        /// the displayed expression and asymmetric rest offsets. Prefer the
        /// front of each contour over a point on the grazing silhouette.
        public func contourVertices(profile: Bool = false) -> [FacePin: [UInt64]] {
            guard let recipe = geometry, let standing,
                  let data = standing.scene.objects[standing.bodyID]?.kind.meshData,
                  let mesh = standing.scene.meshes[data.meshID] else { return [:] }
            let pins = FaceLandmarks.project(recipe.face, height: 1)
            let u = recipe.head * recipe.height, chin = recipe.height - u
            let origin = SIMD3<Double>(0, chin, 0)
            let region = ProfileRegion(pins, illustrated: recipe.face.style == .anime)
            var ranked = [FacePin: [(id: UInt64, score: Double)]]()
            defer { withExtendedLifetime(mesh) {} }
            for vertex in mesh.vertices {
                let p = (SIMD3<Double>(pgVec3d: vertex.position) - origin) / u
                if profile {
                    // Look from −X. Track the same high-influence point
                    // near the tip even as the silhouette moves past it.
                    guard p.x > -0.095, p.x < 0.00001, p.z > 0.2, p.y < 0.54, p.y > -0.06 else { continue }
                    let nose = p.y > region.lipTop
                    let weight = region.weight(p, nose: nose)
                    guard weight > 0.12 else { continue }
                    let score = -p.z - 0.06 * weight
                    ranked[nose ? .nose : .chin, default: []].append((vertex.id, score))
                    continue
                }
                guard (0.12...0.40).contains(abs(p.x)), (0.03...0.46).contains(p.y), p.z > 0.09 else { continue }
                for cheek in [true, false] {
                    guard let target = cheek ? pins.cheek : pins.jaw else { continue }
                    let dy = p.y - (1 - target.y)
                    let dx = abs(p.x) - (target.x - 0.5) * 0.88
                    let dz = p.z - 0.19
                    guard abs(dy) < 0.063, abs(dx) < 0.095 else { continue }
                    let key: FacePin = p.x > 0 ? (cheek ? .leftCheek : .leftJaw) : (cheek ? .rightCheek : .rightJaw)
                    ranked[key, default: []].append((vertex.id, dx*dx + 4*dy*dy + 0.2*dz*dz))
                }
            }
            return ranked.mapValues { values in
                values.sorted { $0.score == $1.score ? $0.id < $1.id : $0.score < $1.score }.prefix(profile ? 1 : 12).map(\.id)
            }
        }

        // Finish the large value copies for cache comparison and standing pose
        // before entering the rig builder on a cooperative worker's Debug stack.
        private static func geometryKey(for recipe: StudioCharacter) -> StudioCharacter {
            var key = recipe
            key.name = "Studio"
            // Clothing inspection suppresses blinks. Reuse the standing rig and
            // its garment IDs when switching between inspection and playback.
            key.autoBlink = true
            key.portraitMaterials = nil
            key.breastDynamics = nil
            key.lowerBodyDynamics = nil
            key.upperBodyDynamics = nil
            key.clearGarmentFits()
            key.contours = nil
            key.profileSculpt = nil
            key.portraitStudy = nil
            key.profileDepths = nil
            key.hemRoomMM = 0
            key.motion = .idle; key.speed = 1
            key.posture = nil
            key.faceTracks = nil; key.eyeTracks = nil; key.handTracks = nil; key.poseTracks = nil
            key.smile = 0; key.brows = 0; key.blink = 0; key.jaw = 0; key.resetEyes()
            key.fittings.asymmetricSmile = 0; key.fittings.wink = 0
            key.fittings.leftHand = nil; key.fittings.rightHand = nil
            key.controls.left = .init(); key.controls.right = .init()
            key.controls.style = .natural
            key.skin = .zero; key.eyes = .zero; key.roughness = 0; key.scatter = 0
            if recipe.fittings.outerwear == .none { key.top = .zero }
            if !recipe.fittings.gloves && !recipe.fittings.boots { key.shoes = .zero }
            if recipe.outfit == .fitted || recipe.outfit == .shorts { key.bottom = .zero }
            return key
        }

        private static func standingRecipe(for recipe: StudioCharacter, name: String) -> StudioCharacter {
            var original = recipe
            original.name = name
            original.autoBlink = true
            if original.strandHair != nil { original.wearsHair = false; original.strandHair = nil }
            original.portraitMaterials = nil
            original.breastDynamics = nil
            original.lowerBodyDynamics = nil
            original.upperBodyDynamics = nil
            original.resetEyes()
            original.clearGarmentFits()
            original.contours = nil
            original.profileSculpt = nil
            original.portraitStudy = nil
            original.profileDepths = nil
            original.hemRoomMM = 0
            original.posture = nil
            original.fittings.leftHand = nil
            original.fittings.rightHand = nil
            return original
        }

        public mutating func prepare(_ recipe: StudioCharacter, animated: Bool, inspectLegs: Bool = false) throws -> FrameSource {
            try recipe.validate()
            try Task.checkCancellation()
            let key = Self.geometryKey(for: recipe)
            if geometry != key || standing == nil {
                let original = Self.standingRecipe(for: recipe, name: key.name)
                let made = try original.make(animated: false)
                try Task.checkCancellation()
                standing = FrameSource(scene: made.scene, bodyID: made.bodyID, skeletonID: made.skeletonID, fittedLayers: made.fittedLayers)
                performance = nil
                posed = nil
                geometry = key
            }
            return try prepareFrame(recipe, animated: animated, inspectLegs: inspectLegs)
        }

        private mutating func prepareFrame(_ recipe: StudioCharacter, animated: Bool, inspectLegs: Bool) throws -> FrameSource {
            guard let standing, let object = standing.scene.objects[standing.bodyID], let data = object.kind.meshData else {
                throw PolyCoreError.invalidOperation("Missing preview body.")
            }
            func appearance(in scene: DocumentSnapshot) -> [DocumentCommand] {
                var commands = [DocumentCommand]()
                let colors = recipe.body.colors
                for case let id? in data.materialSlots {
                    guard var material = scene.materials[id], material.colorLink == nil,
                          let part = CharacterBody.Part.allCases.first(where: { material.name == "\(object.name) \($0.title)" }),
                          let tint = colors[part] else { continue }
                    material.baseColorFactor = SIMD4(tint, 1)
                    if part == .skin {
                        material.roughnessFactor = recipe.roughness
                        material.subsurfaceFactor = recipe.scatter
                        material.subsurfaceColor = recipe.skin
                    }
                    if material != scene.materials[id] { commands.append(.updateMaterial(material: material)) }
                }
                return commands
            }
            var motionKey = recipe
            if recipe.portraitStudy != true {
                motionKey.skin = .zero
                motionKey.eyes = .zero
                motionKey.roughness = 0
                motionKey.scatter = 0
            }
            if let (saved, playing, inspecting, cached) = response, saved == motionKey,
               playing == animated, inspecting == inspectLegs, standing.bodyID == cached.bodyID {
                if recipe.portraitStudy == true { return cached }
                let changes = appearance(in: cached.scene)
                guard !changes.isEmpty else { return cached }
                let paint = DocumentCommand.batch(commands: changes, label: "Preview Studio colors")
                let updated = try DocumentReducer.apply(command: paint, to: cached.scene, selection: .init()).get().snapshot
                return FrameSource(scene: updated, bodyID: cached.bodyID, skeletonID: cached.skeletonID,
                                   fittedLayers: cached.fittedLayers, steps: cached.steps)
            }
            response = nil
            var scene = standing.scene
            var steps = [Bool: [FootFrame]]()
            if animated {
                if let (move, style, speed, cached) = performance,
                   move == recipe.motion, style == recipe.controls.style, speed == recipe.speed {
                    scene = cached
                } else {
                    let clips = try scene.humanMovesCommand(.init(moves: [recipe.motion], style: recipe.controls.style, speed: recipe.speed),
                                                            skeletonID: standing.skeletonID, name: object.name)
                    scene = try DocumentReducer.apply(command: clips.command, to: scene, selection: .init()).get().snapshot
                    scene.renderSettings.activeClipID = clips.moves.first?.clipID
                    performance = (recipe.motion, recipe.controls.style, recipe.speed, scene)
                    posed = nil
                }
                if let (tracks, cached, frames) = posed, tracks == recipe.poseTracks, !inspectLegs || !frames.isEmpty {
                    scene = cached
                    steps = frames
                } else {
                    if let clip = scene.renderSettings.activeClipID {
                        try recipe.animateUpperBody(&scene, rig: standing.skeletonID, clips: [(recipe.motion, clip)])
                        steps = try recipe.animateLegs(&scene, rig: standing.skeletonID, motion: recipe.motion,
                                                       clipID: clip, inspect: inspectLegs)
                    }
                    scene = try HairMotion.onNewFigure(standing.skeletonID, in: scene)
                    posed = (recipe.poseTracks, scene, steps)
                }
            }
            if !animated, recipe.posture != nil, let rig = scene.skeletons[standing.skeletonID] {
                scene.skeletons[rig.id] = try recipe.posedRig(rig, in: scene)
            }
            scene = try recipe.shapingProfile(scene, on: standing.bodyID)
            scene = try recipe.shapingHem(scene, on: standing.bodyID)
            var commands = [DocumentCommand]()
            if let sculpt = try recipe.sculpt(in: scene, on: standing.bodyID) { commands.append(sculpt) }
            // Apply after the standing, performance and pose caches. A blink-free
            // inspection must neither inherit nor remove the playback blink source.
            if !recipe.autoBlink, data.blinking != nil {
                commands.append(.setBlinking(objectID: standing.bodyID, blinking: nil))
            }
            commands.append(recipe.expression(on: standing.bodyID, data: data))
            commands += try recipe.fitCommands(in: scene, on: standing.bodyID)
            commands += appearance(in: scene)
            try Task.checkCancellation()
            let change = DocumentCommand.batch(commands: commands, label: "Preview Studio appearance")
            scene = try DocumentReducer.apply(command: change, to: scene, selection: .init()).get().snapshot
            if recipe.portraitStudy == true { recipe.refitStudy(in: &scene, body: standing.bodyID) }
            if animated, let clip = scene.renderSettings.activeClipID {
                try recipe.animateFace(&scene, on: standing.bodyID, clips: [(recipe.motion, clip)])
                try recipe.animateEyes(&scene, on: standing.bodyID, neutral: data, clips: [(recipe.motion, clip)])
                try recipe.animateFit(&scene, on: standing.bodyID, clipID: clip)
            }
            let clips = animated ? scene.renderSettings.activeClipID.map { [(recipe.motion, $0)] } ?? [] : []
            scene = try recipe.withHandKeys(scene, rig: standing.skeletonID, clips: clips)
            if let setup = try recipe.dynamicsSetup(in: scene, body: standing.bodyID) {
                scene = try setup.animated(clips.map { $0.1 }, idle: Set(clips.filter { $0.0 == .idle }.map { $0.1 }))
            }
            var output = FrameSource(scene: scene, bodyID: standing.bodyID, skeletonID: standing.skeletonID,
                                     fittedLayers: standing.fittedLayers, steps: steps, study: recipe.portraitStudy == true)
            try Task.checkCancellation()
            if recipe.portraitMaterials == true { output = try output.withPortraitMaterials() }
            if recipe.wearsHair, recipe.strandHair != nil {
                let dressed = try recipe.addingStrands(to: output.scene, on: standing.bodyID, clips: clips.map { $0.1 })
                output = FrameSource(scene: dressed, bodyID: standing.bodyID, skeletonID: standing.skeletonID,
                                     fittedLayers: [], steps: steps, study: recipe.portraitStudy == true)
            }
            if recipe.hasBodyDynamics || recipe.strandHair != nil { response = (motionKey, animated, inspectLegs, output) }
            return output
        }
    }
}
