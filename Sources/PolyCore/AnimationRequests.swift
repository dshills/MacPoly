import Foundation

// Edits of keys, curves, markers and clips by name. The animation tools and the script commands both fill in a request
// and read it here, so they accept and refuse the same.

public struct AnimationRefusal: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

extension AnimationClip {
    /// Whole frames land exactly on the clip's frames.
    public func ticks(inFrames frames: Double) throws -> Int64 {
        guard frames.isFinite, abs(frames) <= 100_000_000 else { throw AnimationRefusal("Frames must be within 100,000,000 of zero.") }
        let ticks = (frames / preciseFPS * Double(TimeClock.ticksPerSecond)).rounded()
        // A clip may play one frame in many days.
        guard abs(ticks) <= 0x1p60 else { throw AnimationRefusal("Frame \(frames.formatted()) is outside the time range at this frame rate. Use an earlier frame or a higher rate.") }
        return Int(exactly: frames).map(tick(atFrame:)) ?? Int64(ticks)
    }

    /// Absolute strip positioning only. Offsets, source keys and unselected
    /// strips keep the usual frame conversion, including its rounding rule.
    public func ticks(inFrames frames: Double, forStrips ids: Set<UUID>) throws -> Int64 {
        let usual = try ticks(inFrames: frames)
        guard let action, action.frameRate == nil, (1...120).contains(fps),
              !ids.isEmpty, Int(exactly: frames) == nil,
              let eighth = Int64(exactly: frames * 8) else { return usual }
        let exact = try RationalRate(8 * fps).ticks(at: eighth)
        guard usual != exact else { return usual }
        for layer in action.layers {
            for strip in layer.strips where strip.repeatFrameRate == fps && ids.contains(strip.id) {
                // A half-cycle can also land on a half-tick. Preserve that
                // tie before a Trim or Split sees an adjacent tick instead.
                if strip.isRepeatMidpoint(atEighthFrame: eighth) ||
                    (eighth.isMultiple(of: 2) && strip.isRepeatBoundary(at: exact)) { return exact }
            }
        }
        return usual
    }

    fileprivate func ticks(_ name: String, _ frames: Double?) throws -> Int64 {
        guard let frames else { throw AnimationRefusal("Give a number for \(name).") }
        return try ticks(inFrames: frames)
    }
}

// MARK: - Keys and curves

/// One curve modifier, with its settings by name.
public struct CurveModifierRequest: Sendable {
    public var kind: String
    public var settings: [String: Double]
    public init(kind: String, settings: [String: Double]) {
        self.kind = kind
        self.settings = settings
    }

    func modifier(in clip: AnimationClip) throws -> ActionModifier {
        let known: Set<String> = switch kind {
        case "affine": ["scale", "offset"]
        case "limit": ["minimum", "maximum"]
        case "wave": ["amplitude", "hertz"]
        case "noise": ["amplitude", "hertz", "seed"]
        case "stepped": ["frames"]
        default: throw AnimationRefusal("Modifier types are affine, limit, wave, noise and stepped.")
        }
        if let extra = Set(settings.keys).subtracting(known).min() {
            throw AnimationRefusal("The modifier \(kind) has no setting '\(extra.prefix(64))'. Supported: \(known.sorted().joined(separator: ", ")).")
        }
        func number(_ key: String) throws -> Double {
            guard let value = settings[key] else { throw AnimationRefusal("Give a number for \(key).") }
            return value
        }
        switch kind {
        case "affine": return .affine(scale: settings["scale"] ?? 1, offset: settings["offset"] ?? 0)
        case "limit": return .limit(minimum: try number("minimum"), maximum: try number("maximum"))
        case "wave": return .wave(amplitude: try number("amplitude"), hertz: try number("hertz"))
        case "noise":
            guard let seed = Int64(exactly: settings["seed"] ?? 0) else { throw AnimationRefusal("seed is a whole number.") }
            return .noise(amplitude: try number("amplitude"), hertz: try number("hertz"), seed: seed)
        default: return .stepped(ticks: try clip.ticks("frames", settings["frames"]))
        }
    }
}

/// An edit of keys or curves. Which settings it needs depends on the operation.
public struct CurveRequest: Sendable {
    public var operation: String

    // Which keys. All that is given has to fit.
    /// An object, a skeleton or a material.
    public var owner: UUID?
    /// UUIDs, or labels such as Position.
    public var curves: [String]?
    public var keys: [String]?
    public var fromFrame, toFrame: Double?

    // move, scaleTime, duplicate
    public var frames, value: Double?
    public var axes: [Int]?
    public var pivotFrame, factor: Double?
    // handle
    public var side: String?
    public var axis: Int?
    public var slope, weight: Double?
    public var aligned: Bool?
    // interpolation, ease, extrapolation
    public var interpolation, ease, direction, extrapolation: String?
    /// The list replaces the modifiers of the curve, or goes below them.
    public var modifiers: [CurveModifierRequest]?
    public var keepsModifiers = false
    // insert
    public var frame: Double?
    public var newValue: [Double]?
    /// Without a channel the key goes on the one curve in `curves`.
    public var channel, bone, key: String?
    public var element: UUID?
    // copy, cut
    public var toTimeFrame: Double?
    public var toClip: ClipID?
    public var toObject: ObjectID?

    public init(operation: String) { self.operation = operation }
}

public struct PreparedCurveEdit: Sendable {
    public let command: DocumentCommand
    public let label: String
    /// The clip that gets the keys.
    public let target: ClipID
    /// The chosen curves.
    public let curves: [CurveID]
    /// Channels that have no place where the keys go.
    public let skipped: [String]
}

extension DocumentSnapshot {
    /// Reads a request against the keys that are there. The document checks the edit itself when it arrives.
    public func prepare(_ request: CurveRequest, clipID: ClipID) throws -> PreparedCurveEdit {
        guard let clip = clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
        let operation = request.operation, chosen = try curves(for: request, in: clip)
        var target = clip, edits = [(ClipID, KeyCurveEdit)](), skipped = [String]()

        func keys() throws -> Set<KeyRef> { try Self.keys(for: request, on: chosen, in: clip) }
        func oneCurve() throws -> AnimationCurve {
            guard request.curves != nil, chosen.count == 1 else {
                throw AnimationRefusal("Name exactly one curve in curves. Labels match on every object, so name the owner too or use the UUID.")
            }
            return chosen[0]
        }
        func paste(_ refs: Set<KeyRef>, at tick: Int64, onto: ObjectID?) throws {
            var copied = try copyingKeys(refs, clipID: clip.id)
            copied.seed = UUID()
            skipped = channelsSkipped(pasting: copied, onto: onto)
            if operation == "cut" {
                guard skipped.isEmpty else {
                    throw AnimationRefusal("Nothing was cut, because these channels have no place there. \(skipped.joined(separator: " "))")
                }
                edits.append((clip.id, .delete(refs)))
            }
            edits.append((target.id, .paste(copied, at: tick, onto: onto)))
        }
        func mode(_ name: String?) throws -> InterpolationMode {
            guard let mode = name.flatMap(InterpolationMode.init) else { throw AnimationRefusal("Use step, linear or cubicHermite.") }
            return mode
        }

        switch operation {
        case "move":
            guard request.frames != nil || request.value != nil else { throw AnimationRefusal("Give frames, value or both.") }
            edits = [(clip.id, .move(try keys(), ticks: try clip.ticks(inFrames: request.frames ?? 0), value: request.value ?? 0, axes: Set(request.axes ?? [0, 1, 2])))]
        case "scaleTime":
            guard let factor = request.factor else { throw AnimationRefusal("Give a number for factor.") }
            edits = [(clip.id, .scaleTime(try keys(), pivot: try clip.ticks("pivotFrame", request.pivotFrame), factor: factor))]
        case "handle":
            let refs = try keys()
            guard refs.count == 1, let ref = refs.first else { throw AnimationRefusal("Choose exactly one key for its handle.") }
            guard let side = request.side, ["incoming", "outgoing"].contains(side) else { throw AnimationRefusal("Use incoming or outgoing for side.") }
            guard let slope = request.slope else { throw AnimationRefusal("Give a number for slope.") }
            edits = [(clip.id, .tangent(ref, axis: request.axis ?? 0, incoming: side == "incoming", slope: slope,
                                        weight: request.weight ?? 1.0 / 3, aligned: request.aligned ?? true))]
        case "interpolation": edits = [(clip.id, .interpolation(try keys(), try mode(request.interpolation)))]
        case "ease":
            var ease: KeyEaseCurve?
            if request.ease != "none" {
                guard let shape = request.ease.flatMap(KeyEaseCurve.Shape.init), let way = KeyEaseCurve.Direction(rawValue: request.direction ?? "easeInOut") else {
                    throw AnimationRefusal("Use none, \(KeyEaseCurve.Shape.allCases.map(\.rawValue).joined(separator: ", ")), with easeIn, easeOut or easeInOut.")
                }
                ease = .init(shape, way)
            }
            edits = [(clip.id, .ease(try keys(), ease))]
        case "insert":
            let goal: CurveTarget, label: String
            if let channel = request.channel {
                guard request.curves == nil else { throw AnimationRefusal("Give curves or channel, not both.") }
                (goal, label) = (try insertTarget(channel, request), channel)
            } else {
                let curve = try oneCurve()
                (goal, label) = (curve.target, curve.label)
            }
            let v = request.newValue ?? [], single = goal.componentCount == 1
            guard v.count == (single ? 1 : 3) else {
                throw AnimationRefusal("The new value of ‘\(label)’ is \(single ? "a number" : goal.isRotation ? "[x, y, z] in degrees" : "[x, y, z]").")
            }
            let value: KeyframeValue = single ? .scalar(v[0]) : goal.isRotation ? .quat(Quatd.fromEulerXYZDegrees([v[0], v[1], v[2]])) : .vec3([v[0], v[1], v[2]])
            var made = KeyClipboard(value, interpolation: try mode(request.interpolation ?? "linear"), on: goal, name: label)
            made.seed = UUID()
            edits = [(clip.id, .paste(made, at: try clip.ticks("frame", request.frame), onto: nil))]
        case "delete":
            // An empty choice must not mean everything.
            guard request.owner != nil || request.curves != nil || request.keys != nil || request.fromFrame != nil || request.toFrame != nil else {
                throw AnimationRefusal("Choose what to delete by keys, curves, their owner, fromFrame or toFrame.")
            }
            edits = [(clip.id, .delete(try keys()))]
        case "copy", "cut":
            if let id = request.toClip {
                guard let other = clips[id] else { throw PolyCoreError.clipNotFound(id) }
                target = other
            }
            try paste(try keys(), at: try target.ticks("toTimeFrame", request.toTimeFrame), onto: request.toObject)
        case "duplicate":
            let refs = try keys(), shift = try clip.ticks("frames", request.frames)
            let first = chosen.flatMap { curve in curve.keys.filter { refs.contains(.init(curve: curve.id, key: $0.id)) }.map(\.tick) }.min() ?? 0
            let (tick, overflow) = first.addingReportingOverflow(shift)
            guard !overflow else { throw AnimationRefusal("The keys would land outside the time range.") }
            try paste(refs, at: tick, onto: nil)
        case "modifiers":
            guard let list = request.modifiers else { throw AnimationRefusal("modifiers is a list. An empty list removes them.") }
            let curve = try oneCurve()
            edits = [(clip.id, .modifiers(curve.id, (request.keepsModifiers ? curve.channel?.modifiers ?? [] : []) + (try list.map { try $0.modifier(in: clip) })))]
        case "extrapolation":
            guard let mode = request.extrapolation.flatMap(TrackExtrapolation.init) else {
                throw AnimationRefusal("Use \(TrackExtrapolation.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            edits = [(clip.id, .extrapolation(try oneCurve().id, mode))]
        default: throw AnimationRefusal("Unknown operation ‘\(operation.prefix(64))’.")
        }

        let label = ["cut": "Cut Keys", "copy": "Paste Keys", "duplicate": "Duplicate Keys", "insert": "Set Key"][operation] ?? edits[0].1.undoLabel
        let commands = edits.map { DocumentCommand.editCurves(clipID: $0.0, edit: $0.1) }
        return .init(command: commands.count == 1 ? commands[0] : .batch(commands: commands, label: label), label: label,
                     target: target.id, curves: chosen.map(\.id), skipped: skipped)
    }

    /// The channel a first key goes to. Pasting checks that the project still has it.
    private func insertTarget(_ channel: String, _ request: CurveRequest) throws -> CurveTarget {
        guard let owner = request.owner else { throw AnimationRefusal("Name the object, skeleton or material that gets the key.") }
        let object = ObjectID(rawValue: owner), rig = SkeletonID(rawValue: owner)
        var joint: JointID?
        if let name = request.bone {
            guard let found = skeletons[rig] else { throw AnimationRefusal("The owner is no skeleton, so it has no bone ‘\(name.prefix(64))’.") }
            let bones = found.joints.filter { $0.id.uuidString.caseInsensitiveCompare(name) == .orderedSame || $0.name == name }
            guard bones.count == 1 else {
                throw AnimationRefusal(bones.isEmpty ? "‘\(found.name)’ has no bone ‘\(name.prefix(64))’." : "Several bones are named ‘\(name)’. Use the UUID.")
            }
            joint = bones[0].id
        }
        switch channel {
        case "position": return .track(joint.map { .jointTranslation(rig, $0) } ?? .objectTranslation(object))
        case "rotation": return .track(joint.map { .jointRotation(rig, $0) } ?? .objectRotation(object))
        case "scale": return .track(joint.map { .jointScale(rig, $0) } ?? .objectScale(object))
        default:
            guard let property = AnimatedChannel(rawValue: channel) else { throw AnimationRefusal("Unknown channel ‘\(channel.prefix(64))’.") }
            return .property(AnimatedPath(owner, property, element: request.element ?? joint?.rawValue, key: request.key))
        }
    }

    private func curves(for request: CurveRequest, in clip: AnimationClip) throws -> [AnimationCurve] {
        let all = animationCurves(clipID: clip.id).filter { request.owner == nil || $0.owner == request.owner }
        guard let names = request.curves else { return all }
        guard !names.isEmpty else { throw AnimationRefusal("curves is a list of UUIDs or labels.") }
        var ids = Set<CurveID>()
        for name in names {
            let found = all.filter { $0.id.trackID.uuidString.caseInsensitiveCompare(name) == .orderedSame || $0.label.caseInsensitiveCompare(name) == .orderedSame }
            guard !found.isEmpty else { throw AnimationRefusal("No curve ‘\(name.prefix(64))’ here. List them with animation_curves.") }
            ids.formUnion(found.map(\.id))
        }
        return all.filter { ids.contains($0.id) }
    }

    private static func keys(for request: CurveRequest, on curves: [AnimationCurve], in clip: AnimationClip) throws -> Set<KeyRef> {
        let wanted = request.keys.map { Set($0.map { $0.uppercased() }) }
        let from = try request.fromFrame.map(clip.ticks(inFrames:)) ?? .min, to = try request.toFrame.map(clip.ticks(inFrames:)) ?? .max
        guard from <= to else { throw AnimationRefusal("fromFrame must not be after toFrame.") }
        var refs = Set<KeyRef>(), seen = Set<String>()
        for curve in curves {
            for key in curve.keys where (from...to).contains(key.tick) {
                if let wanted {
                    let name = key.id.uuidString.uppercased()
                    guard wanted.contains(name) else { continue }
                    seen.insert(name)
                }
                refs.insert(.init(curve: curve.id, key: key.id))
            }
        }
        if let missing = wanted?.subtracting(seen).min() { throw AnimationRefusal("Key \(missing.prefix(64)) is not among these curves. List the keys with animation_curves.") }
        guard !refs.isEmpty else { throw AnimationRefusal("No keys match. List them with animation_curves.") }
        return refs
    }
}

// MARK: - Markers and clips

public struct MarkerRequest: Sendable {
    /// add, update or remove.
    public var operation: String
    /// The UUID or name of a marker that is there.
    public var marker: String?
    /// For add.
    public var newID = UUID()
    public var name: String?
    public var frame: Double?
    public var camera: ObjectID?
    public var removesCamera = false

    public init(operation: String) { self.operation = operation }
}

extension DocumentSnapshot {
    public func prepare(_ request: MarkerRequest, clipID: ClipID) throws -> DocumentCommand {
        guard let clip = clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
        var markers = clip.action?.markers ?? []
        let tick = try request.frame.map(clip.ticks(inFrames:))
        func index() throws -> Int {
            guard let name = request.marker else { throw AnimationRefusal("Name the marker.") }
            let found = markers.indices.filter { markers[$0].id.uuidString.caseInsensitiveCompare(name) == .orderedSame || markers[$0].name == name }
            guard let first = found.first else { throw AnimationRefusal("No marker ‘\(name.prefix(64))’ in this clip.") }
            guard found.count == 1 else { throw AnimationRefusal("Several markers are named ‘\(name)’. Use the UUID.") }
            return first
        }
        guard request.camera == nil || !request.removesCamera else { throw AnimationRefusal("Give a camera or remove it, not both.") }
        guard request.name?.isEmpty != true else { throw AnimationRefusal("A marker needs a name.") }
        switch request.operation {
        case "add":
            guard let tick else { throw AnimationRefusal("Give the frame of the marker.") }
            guard let name = request.name else { throw AnimationRefusal("A marker needs a name.") }
            markers.append(.init(id: request.newID, name: name, tick: tick, camera: request.camera))
        case "update":
            let at = try index()
            guard request.name != nil || tick != nil || request.camera != nil || request.removesCamera else {
                throw AnimationRefusal("Give a name, a frame or a camera to change.")
            }
            if let name = request.name { markers[at].name = name }
            if let tick { markers[at].tick = tick }
            if request.camera != nil || request.removesCamera { markers[at].camera = request.camera }
        case "remove": markers.remove(at: try index())
        default: throw AnimationRefusal("Use add, update or remove.")
        }
        return .setMarkers(clipID: clipID, markers: markers)
    }

    /// Renames a clip or changes its first and last frame. Nil without anything to change.
    public func clipCommand(clipID: ClipID, name: String?, startFrame: Int?, endFrame: Int?) throws -> DocumentCommand? {
        guard let clip = clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
        for (key, value) in [("startFrame", startFrame), ("endFrame", endFrame)] {
            guard value.map((-1_000_000_000...1_000_000_000).contains) != false else { throw AnimationRefusal("\(key) is a whole number within 1,000,000,000.") }
        }
        guard name != nil || startFrame != nil || endFrame != nil else { return nil }
        // A loop key right after the last frame moves along with it.
        var loop: Int?
        if let old = clip.terminalKeyFrame, let endFrame {
            let gap = old.subtractingReportingOverflow(clip.endFrame), moved = endFrame.addingReportingOverflow(gap.partialValue)
            guard !gap.overflow, !moved.overflow else { throw AnimationRefusal("The loop key of ‘\(clip.name)’ is too far from its last frame to move along.") }
            loop = moved.partialValue
        }
        return .updateClipRange(clipID: clipID, fps: nil, startFrame: startFrame, endFrame: endFrame, terminalKeyFrame: loop, name: name)
    }
}
