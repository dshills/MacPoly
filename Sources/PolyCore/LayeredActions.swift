import Foundation

/// The time base counts samples per second, including fractional video rates.
/// Always map absolute indices. Intermediate products use 128 bits and round only once.
public struct RationalRate: Sendable, Hashable, Codable {
    public let numerator: Int
    public let denominator: Int

    public init(_ numerator: Int, _ denominator: Int = 1) throws {
        guard (1...1_000_000).contains(numerator), (1...1_000_000).contains(denominator) else {
            throw PolyCoreError.invalidAnimationParameter("Rate must have positive terms at most 1,000,000.")
        }
        self.numerator = numerator
        self.denominator = denominator
    }

    private enum CodingKeys: String, CodingKey { case numerator, denominator }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(c.decode(Int.self, forKey: .numerator), c.decode(Int.self, forKey: .denominator))
    }

    public var value: Double { Double(numerator) / Double(denominator) }

    public func ticks(at index: Int64) -> Int64 {
        roundedQuotient(Int128(index) * Int128(denominator) * Int128(TimeClock.ticksPerSecond), Int128(numerator))
    }

    public func convert(_ index: Int64, to output: RationalRate) -> Int64 {
        roundedQuotient(Int128(index) * Int128(denominator) * Int128(output.numerator),
                        Int128(numerator) * Int128(output.denominator))
    }

    public func nearestIndex(at ticks: Int64) -> Int64 {
        roundedQuotient(Int128(ticks) * Int128(numerator), Int128(denominator) * Int128(TimeClock.ticksPerSecond))
    }
}

func roundedQuotient(_ product: Int128, _ divisor: Int128) -> Int64 {
    let parts = product.quotientAndRemainder(dividingBy: divisor)
    let twice = abs(parts.remainder) * 2
    let up = twice > divisor || (twice == divisor && !parts.quotient.isMultiple(of: 2))
    return Int64(clamping: parts.quotient + (up ? product.signum() : 0))
}

public enum ActionMix: String, Codable, Hashable, Sendable, CaseIterable {
    case replace, add, subtract, multiply
}

/// Rebind object channels without rewriting the source action. Rig and shape channels
/// require explicit retargeting since their sub-entities have distinct stable IDs.
public struct ActionSlot: Sendable, Hashable, Codable {
    public var source: ObjectID
    public var target: ObjectID
    public init(source: ObjectID, target: ObjectID) {
        self.source = source
        self.target = target
    }

    public func remap(_ channel: TrackTarget) -> TrackTarget? {
        guard channel.objectID == source else { return nil }
        switch channel {
        case .objectTranslation: return .objectTranslation(target)
        case .objectRotation: return .objectRotation(target)
        case .objectScale: return .objectScale(target)
        case .lightIntensity: return .lightIntensity(target)
        case .cameraFocalLength: return .cameraFocalLength(target)
        default: return nil
        }
    }
}

public struct ActionSample: Sendable, Hashable {
    public let clipID: ClipID
    public let tick: Int64
    public let influence: Double
    public let mix: ActionMix
    public let slot: ActionSlot?

    public func blend(_ value: Double, over base: Double) -> Double {
        switch mix {
        case .replace: return influence == 1 ? value : base + influence * (value - base)
        case .add: return base + influence * value
        case .subtract: return base - influence * value
        case .multiply: return base * (1 + influence * (value - 1))
        }
    }

    public func blend(_ value: SIMD3<Double>, over base: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(blend(value.x, over: base.x), blend(value.y, over: base.y), blend(value.z, over: base.z))
    }

    public func blend(_ value: Quatd, over base: Quatd) -> Quatd {
        switch mix {
        case .replace: return influence == 1 ? value : .slerp(base, value, t: influence)
        case .subtract, .add, .multiply:
            let delta = Quatd.slerp(.identity, mix == .subtract ? value.inverse : value, t: influence)
            return (base * delta).normalized() ?? base
        }
    }
}

public struct ActionInfluenceKey: Sendable, Hashable, Codable {
    /// Ticks relative to strip start.
    public var offset: Int64
    public var value: Double
    public init(offset: Int64, value: Double) { self.offset = offset; self.value = value }
}

public struct ActionStrip: Sendable, Hashable, Codable, Identifiable {
    public let id: UUID
    public var clipID: ClipID
    public var start: Int64
    public var end: Int64
    public var sourceStart: Int64
    public var sourceEnd: Int64
    public var repeats: Int
    /// Original Blender display clock for repeats whose quarter-frame
    /// boundaries can fall between native ticks. Native strips omit this.
    public var repeatFrameRate: Int?
    public var reversed: Bool
    public var mix: ActionMix
    public var influence: Double
    public var influenceKeys: [ActionInfluenceKey]
    public var blendIn: Int64
    public var blendOut: Int64
    public var muted: Bool
    public var slot: ActionSlot?

    public init(id: UUID = UUID(), clip: AnimationClip, start: Int64? = nil, end: Int64? = nil,
                repeats: Int = 1, reversed: Bool = false, mix: ActionMix = .replace,
                influence: Double = 1, influenceKeys: [ActionInfluenceKey] = [],
                blendIn: Int64 = 0, blendOut: Int64 = 0, muted: Bool = false, slot: ActionSlot? = nil) {
        self.id = id
        clipID = clip.id
        sourceStart = clip.startTick
        sourceEnd = clip.terminalKeyTick ?? clip.endTick
        self.start = start ?? sourceStart
        self.end = end ?? Int64(clamping: Int128(self.start) + max(1, Int128(sourceEnd) - Int128(sourceStart)))
        self.repeats = repeats
        self.reversed = reversed
        self.mix = mix
        self.influence = influence
        self.influenceKeys = influenceKeys
        self.blendIn = blendIn
        self.blendOut = blendOut
        self.muted = muted
        self.slot = slot
    }

    /// A repeat boundary starts the next cycle. The strip's very last tick retains
    /// the authored finish key when the layer selects this strip at a join.
    fileprivate func sample(_ tick: Int64, tweak: Bool) -> ActionSample? {
        guard tick >= start, tick <= end, start < end, sourceStart <= sourceEnd,
              (1...4096).contains(repeats), tweak || !muted else { return nil }
        let duration = Int128(end) - Int128(start)
        let length = Int128(sourceEnd) - Int128(sourceStart)
        guard duration <= Int128(Int64.max), length <= Int128(Int64.max) else { return nil }
        let local = Int128(tick) - Int128(start)
        let mapped = sourceTick(at: tick)
        var weight = influence
        if blendIn > 0 { weight *= min(1, Double(local) / Double(blendIn)) }
        if blendOut > 0 { weight *= min(1, Double(duration - local) / Double(blendOut)) }
        if var a = influenceKeys.first {
            for b in influenceKeys.dropFirst() {
                if local <= b.offset, b.offset > a.offset {
                    let u = max(0, Double(local - Int128(a.offset)) / Double(Int128(b.offset) - Int128(a.offset)))
                    a.value += u * (b.value - a.value)
                    break
                }
                a = b
            }
            weight *= a.value
        }
        guard tweak || weight > 0 else { return nil }
        return ActionSample(clipID: clipID, tick: mapped, influence: tweak ? 1 : weight,
                            mix: tweak ? .replace : mix, slot: slot)
    }
}

public struct ActionLayer: Sendable, Hashable, Codable, Identifiable {
    public let id: UUID
    public var name: String
    public var muted: Bool
    public var solo: Bool
    public var strips: [ActionStrip]
    /// At a shared tick, Blender NLA gives the ending strip priority.
    /// Omitted in native and legacy layers, which prefer the starting strip.
    public var preferEndingStrip: Bool?
    public init(id: UUID = UUID(), name: String, muted: Bool = false, solo: Bool = false, strips: [ActionStrip]) {
        self.id = id
        self.name = name
        self.muted = muted
        self.solo = solo
        self.strips = strips
    }
}

public struct ActionMarker: Sendable, Hashable, Codable, Identifiable {
    public let id: UUID
    public var name: String
    public var tick: Int64
    /// From this marker on, the shot uses this camera.
    public var camera: ObjectID?
    public init(id: UUID = UUID(), name: String, tick: Int64, camera: ObjectID? = nil) {
        self.id = id
        self.name = name
        self.tick = tick
        self.camera = camera
    }
}

public enum ActionModifier: Sendable, Hashable, Codable {
    case affine(scale: Double, offset: Double)
    case limit(minimum: Double, maximum: Double)
    case wave(amplitude: Double, hertz: Double)
    /// Smooth random motion. The same seed gives the same motion.
    case noise(amplitude: Double, hertz: Double, seed: Int64)
    /// Holds the curve and the modifiers above it for this long at a time.
    case stepped(ticks: Int64)

    /// Whether files that hold this modifier need a reader that knows it.
    public var isAnimationEditing: Bool {
        switch self {
        case .noise, .stepped: true
        default: false
        }
    }

    public var displayName: String {
        switch self {
        case .affine: "Scale and Offset"
        case .limit: "Limit"
        case .wave: "Wave"
        case .noise: "Noise"
        case .stepped: "Stepped Time"
        }
    }

    /// The time at which this modifier reads what is above it.
    public func inputTick(_ tick: Int64) -> Int64 {
        guard case .stepped(let step) = self, step > 1 else { return tick }
        let part = tick % step
        let held = tick.subtractingReportingOverflow(part < 0 ? part + step : part)
        return held.overflow ? tick : held.partialValue
    }

    /// Noise moves each axis on its own. Every other modifier treats the axes alike.
    public func apply(_ value: Double, at tick: Int64, axis: Int = 0) -> Double {
        switch self {
        case .noise(let amplitude, let hertz, let seed):
            return value + amplitude * CurveNoise.value(TimeClock.ticksToSeconds(tick) * hertz, seed: seed &+ Int64(axis) &* 7_919)
        case .stepped: return value
        case .affine(let scale, let offset): return scale * value + offset
        case .limit(let low, let high): return min(max(value, low), high)
        case .wave(let amplitude, let hertz):
            return value + amplitude * sin(2 * .pi * TimeClock.ticksToSeconds(tick) * hertz)
        }
    }
}

/// Cubic handles are horizontal fractions of each adjacent segment. A third on
/// both sides exactly recovers the original Hermite curve.
public struct ActionHandle: Sendable, Hashable, Codable {
    public var keyID: KeyID
    public var incoming: Double
    public var outgoing: Double
    public init(keyID: KeyID, incoming: Double = 1 / 3, outgoing: Double = 1 / 3) {
        self.keyID = keyID
        self.incoming = incoming
        self.outgoing = outgoing
    }
}

public struct ActionChannel: Sendable, Hashable, Codable {
    public var trackID: TrackID
    public var group: String
    public var handles: [ActionHandle]
    public var modifiers: [ActionModifier]
    /// Nil when no segment is eased.
    public var eases: [KeyEase]?
    public init(trackID: TrackID, group: String = "", handles: [ActionHandle] = [], modifiers: [ActionModifier] = [],
                eases: [KeyEase]? = nil) {
        self.trackID = trackID
        self.group = group
        self.handles = handles
        self.modifiers = modifiers
        self.eases = eases
    }

    /// Whether files that hold this channel need a reader that knows eases and the newer modifiers.
    public var usesAnimationEditing: Bool { eases != nil || modifiers.contains(where: \.isAnimationEditing) }

    /// Whether every item belongs to a key of its own, in the order of the keys. This needs no hashing.
    fileprivate static func follow<Item>(_ items: [Item], _ id: KeyPath<Item, KeyID>, _ keys: [Keyframe],
                                         _ fits: (Keyframe) -> Bool = { _ in true }) -> Bool {
        var i = 0
        for item in items {
            while i < keys.count, keys[i].id != item[keyPath: id] { i += 1 }
            guard i < keys.count, fits(keys[i]) else { return false }
            i += 1
        }
        return true
    }

    /// Drops handles and eases of keys that are gone, and eases of segments that are no longer linear.
    public mutating func prune(to keys: [Keyframe]) {
        guard !handles.isEmpty || eases != nil else { return }
        // Nothing to drop is the common case, once for every step of a drag.
        if Self.follow(handles, \.keyID, keys), Self.follow(eases ?? [], \.keyID, keys, { $0.interpolation == .linear }) {
            if eases?.isEmpty == true { eases = nil }
            return
        }
        var linear = [KeyID: Bool](minimumCapacity: keys.count)
        for key in keys { linear[key.id] = key.interpolation == .linear }
        handles.removeAll { linear[$0.keyID] == nil }
        eases?.removeAll { linear[$0.keyID] != true }
        if eases?.isEmpty == true { eases = nil }
    }
}

public struct ActionSettings: Sendable, Hashable, Codable {
    public var frameRate: RationalRate?
    public var layers: [ActionLayer]
    public var channels: [ActionChannel]
    public var markers: [ActionMarker]
    public var tweakStripID: UUID?

    public init(frameRate: RationalRate? = nil, layers: [ActionLayer] = [],
                channels: [ActionChannel] = [], markers: [ActionMarker] = [], tweakStripID: UUID? = nil) {
        self.frameRate = frameRate
        self.layers = layers
        self.channels = channels
        self.markers = markers
        self.tweakStripID = tweakStripID
    }
}

public extension AnimationClip {
    var preciseFPS: Double { action?.frameRate?.value ?? Double(fps) }

    func tick(atFrame frame: Int) -> Int64 {
        action?.frameRate?.ticks(at: Int64(frame)) ?? TimeClock.frameToTicks(frame: frame, fps: fps)
    }

    func frame(atTick tick: Int64) -> Double { TimeClock.ticksToSeconds(tick) * preciseFPS }

    func nearestFrame(atTick tick: Int64) -> Int {
        action?.frameRate.map { Int($0.nearestIndex(at: tick)) } ?? TimeClock.nearestFrame(forTicks: tick, fps: fps)
    }

    var requiresActionBake: Bool {
        if tracks.contains(where: repeatsInRange) { return true }
        guard let action else { return false }
        return !action.layers.isEmpty || action.channels.contains { !$0.handles.isEmpty || !$0.modifiers.isEmpty || $0.eases != nil }
    }

    /// Files that hold plain keys would lose the motion outside them.
    private func repeatsInRange(_ track: AnimationTrack) -> Bool {
        switch track.extrapolation {
        case .constant: return false
        case .continueSlope, .cycleOffset: return true
        case .cycle, .pingPong:
            guard track.keyframes.count > 1, let first = track.keyframes.first, let last = track.keyframes.last else { return false }
            return first.tick > tick(atFrame: startFrame) || last.tick < tick(atFrame: terminalKeyFrame ?? endFrame)
        }
    }

    /// A self-reference means this clip's raw channels, never recursive evaluation.
    func layered() -> ActionSettings {
        var settings = action ?? ActionSettings()
        if settings.layers.isEmpty {
            settings.layers = [ActionLayer(name: name, strips: [ActionStrip(clip: self)])]
        }
        return settings
    }

    func actionSamples(at tick: Int64) -> [ActionSample] {
        guard let action, !action.layers.isEmpty else {
            return [ActionSample(clipID: id, tick: tick, influence: 1, mix: .replace, slot: nil)]
        }
        let solo = action.layers.contains { $0.solo && !$0.muted }
        var result: [ActionSample] = []
        for layer in action.layers {
            let tweaking = action.tweakStripID != nil
            guard tweaking || (!layer.muted && (!solo || layer.solo)) else { continue }
            let preferEnd = layer.preferEndingStrip == true
            let adjacent = !tweaking && layer.strips.contains {
                !$0.muted && (preferEnd ? $0.end : $0.start) == tick
            }
            for strip in layer.strips {
                if tweaking && action.tweakStripID != strip.id { continue }
                if adjacent && (preferEnd ? strip.start : strip.end) == tick { continue }
                if let sample = strip.sample(tick, tweak: tweaking) { result.append(sample) }
            }
        }
        return result
    }
}

public extension AnimationClip {
    func validateAction() throws {
        guard let action else { return }
        func fail(_ detail: String) -> PolyCoreError {
            .invalidAnimationParameter("Action '\(name)' [\(id.uuidString)]: \(detail)")
        }
        guard (1...120).contains(preciseFPS), startFrame <= endFrame,
              [startFrame, endFrame, terminalKeyFrame ?? endFrame].allSatisfy({ $0.magnitude <= 1_000_000_000 }),
              (terminalKeyFrame ?? endFrame) >= endFrame, action.layers.count <= 256,
              action.markers.count <= 16_384, action.channels.count <= tracks.count,
              Set(action.markers.map(\.id)).count == action.markers.count,
              Set(action.layers.map(\.id)).count == action.layers.count else {
            throw fail("Invalid frame rate, range, duplicate ID or excessive channel, marker or layer count.")
        }
        let maxTick = UInt64(100_000_000_000_000_000)
        var strips = Set<UUID>()
        for layer in action.layers {
            for strip in layer.strips {
                guard strips.insert(strip.id).inserted, strips.count <= 4096,
                      [strip.start, strip.end, strip.sourceStart, strip.sourceEnd].allSatisfy({ $0.magnitude <= maxTick }),
                      strip.start < strip.end, strip.sourceStart <= strip.sourceEnd,
                      (1...4096).contains(strip.repeats), (0...1).contains(strip.influence),
                      strip.repeatFrameRate.map({ (1...120).contains($0) && !TimeClock.ticksPerSecond.isMultiple(of: Int64($0) * 4) }) ?? true,
                      strip.blendIn >= 0, strip.blendOut >= 0,
                      strip.blendIn <= strip.end - strip.start, strip.blendOut <= strip.end - strip.start,
                      strip.influenceKeys.count <= 4096 else {
                    throw fail("Invalid strip timing or influence in '\(layer.name)' [\(strip.id)].")
                }
                var last: Int64 = -1
                for key in strip.influenceKeys {
                    guard key.offset > last, key.offset <= strip.end - strip.start, (0...1).contains(key.value) else {
                        throw fail("Influence keys must be sorted, unique and in range [\(strip.id)].")
                    }
                    last = key.offset
                }
            }
        }
        if let tweak = action.tweakStripID, !strips.contains(tweak) {
            throw fail("Missing tweak strip [\(tweak)].")
        }
        var seen = Set<TrackID>()
        let byID = Dictionary(grouping: tracks, by: \.id)
        for channel in action.channels {
            guard let track = byID[channel.trackID]?.first, seen.insert(track.id).inserted,
                  channel.modifiers.count <= 32, channel.handles.count <= track.keyframes.count else {
                throw fail("Missing, duplicate or oversized channel [\(channel.trackID.uuidString)].")
            }
            try channel.validate(keys: track.keyframes, isQuaternion: track.target.expectedComponentCount == 4)
        }
    }

    /// Deleting a key or replacing it with a different ID must not leave a dangling handle.
    mutating func pruneDeletedHandles() {
        guard var settings = action, !settings.channels.isEmpty else { return }
        let keys = Dictionary(tracks.map { ($0.id, $0.keyframes) }) { a, _ in a }
        settings.channels.removeAll { keys[$0.trackID] == nil }
        for i in settings.channels.indices { settings.channels[i].prune(to: keys[settings.channels[i].trackID] ?? []) }
        action = settings
    }
}

public extension DocumentSnapshot {
    func validateActions() throws {
        try validateMarkerCameras()
        for clip in clips.values {
            guard let action = clip.action else { continue }
            try clip.validateAction()
            var sampleCost = 0
            for layer in action.layers {
                for strip in layer.strips {
                    guard let source = clips[strip.clipID] else {
                        throw PolyCoreError.invalidAnimationParameter(
                            "The action that a strip in ‘\(layer.name)’ of ‘\(clip.name)’ plays is gone. Remove that strip.")
                    }
                    sampleCost += source.tracks.count
                    guard sampleCost <= 100_000 else {
                        throw PolyCoreError.invalidAnimationParameter("Too many channel evaluations in '\(clip.name)'.")
                    }
                    if let slot = strip.slot {
                        guard objects[slot.source] != nil, let destination = objects[slot.target] else {
                            throw PolyCoreError.invalidAnimationParameter("An object that a strip in ‘\(layer.name)’ of ‘\(clip.name)’ needs is gone. Remove that strip.")
                        }
                        for track in source.tracks where track.target.objectID == slot.source {
                            switch (track.target, destination.kind) {
                            case (.lightIntensity, .light), (.cameraFocalLength, .camera),
                                 (.objectTranslation, _), (.objectRotation, _), (.objectScale, _): break
                            default: throw PolyCoreError.invalidAnimationParameter(
                                "A strip in ‘\(layer.name)’ of ‘\(clip.name)’ plays motion that ‘\(destination.name)’ cannot take.")
                            }
                        }
                    }
                }
            }
        }
    }
}


public extension ActionChannel {
    func validate(keys: [Keyframe], isQuaternion: Bool) throws {
        func fail(_ message: String) -> PolyCoreError {
            .invalidAnimationParameter("Channel [\(trackID.uuidString)]: \(message)")
        }
        guard modifiers.count <= 32, handles.count <= keys.count, (eases?.count ?? 0) <= keys.count else {
            throw fail("Too many modifiers, handles or eases.")
        }
        func steps(_ modifier: ActionModifier) -> Bool { if case .stepped = modifier { true } else { false } }
        if isQuaternion && (!modifiers.allSatisfy(steps) || !handles.isEmpty) {
            throw fail("Quaternion channels use shortest-path interpolation and cannot take scalar modifiers.")
        }
        if let handle = handles.first(where: { !(0...1).contains($0.incoming) || !(0...1).contains($0.outgoing) }) {
            throw fail("Invalid weighted handle [\(handle.keyID.uuidString)].")
        }
        if !Self.follow(handles, \.keyID, keys) || !Self.follow(eases ?? [], \.keyID, keys) {
            let keys = Set(keys.map(\.id))
            var handled = Set<KeyID>(), eased = Set<KeyID>()
            for handle in handles where !keys.contains(handle.keyID) || !handled.insert(handle.keyID).inserted {
                throw fail("Invalid weighted handle [\(handle.keyID.uuidString)].")
            }
            for ease in eases ?? [] where !keys.contains(ease.keyID) || !eased.insert(ease.keyID).inserted {
                throw fail("Missing or repeated key for an ease [\(ease.keyID.uuidString)].")
            }
        }
        for modifier in modifiers {
            switch modifier {
            case .noise(let amplitude, let hertz, _) where amplitude.isFinite && abs(hertz) <= 1e6: break
            case .stepped(let ticks) where (1...(1 << 60)).contains(ticks): break
            case .limit(let lo, let hi) where lo.isFinite && hi.isFinite && lo <= hi: break
            case .wave(let amplitude, let hertz) where amplitude.isFinite && abs(hertz) <= 1e6: break
            case .affine(let scale, let offset) where scale.isFinite && offset.isFinite: break
            default: throw fail("Invalid curve modifier [\(trackID.uuidString)].")
            }
        }
    }
}

public extension AnimationClip {
    /// Conservative inventory for export and dependency checks. Includes muted
    /// controls so toggling a strip cannot introduce an undeclared dependency.
    func actionTargets(in snapshot: DocumentSnapshot) -> Set<TrackTarget> {
        guard let layers = action?.layers, !layers.isEmpty else {
            return Set(tracks.compactMap { $0.keyframes.isEmpty ? nil : $0.target })
        }
        var result = Set<TrackTarget>()
        for layer in layers {
            for strip in layer.strips {
                for track in snapshot.clips[strip.clipID]?.tracks ?? [] where !track.keyframes.isEmpty {
                    if let slot = strip.slot {
                        if let target = slot.remap(track.target) { result.insert(target) }
                    } else { result.insert(track.target) }
                }
            }
        }
        return result
    }
}
