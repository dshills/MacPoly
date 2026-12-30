import Foundation
import simd

private func fail(_ message: String) -> PolyCoreError { .invalidAnimationParameter(message) }

/// Both editing paths transform a selected key the same way. Each caller
/// still owns its time limits and collision policy.
enum KeyTimeChange {
    case move(Int64)
    case scale(pivot: Int64, factor: Double)

    func applied(to original: Keyframe) throws -> Keyframe? {
        var key = original
        switch self {
        case .move(let delta):
            let (tick, overflow) = key.tick.addingReportingOverflow(delta)
            guard !overflow else { return nil }
            key.tick = tick
        case .scale(let pivot, let factor):
            let (offset, tooFar) = key.tick.subtractingReportingOverflow(pivot)
            guard !tooFar, let scaled = Int64(exactly: (Double(offset) * factor).rounded(.toNearestOrEven)) else { return nil }
            let (tick, overflow) = pivot.addingReportingOverflow(scaled)
            guard !overflow else { return nil }
            key.tick = tick

            // Rotation uses shortest-arc interpolation. Its stored tangents are
            // opaque metadata. Scalar and vector slopes are units per second,
            // while handle weights are fractions of the segment and stay put.
            if case .quat = key.value { return key }
            func slope(_ value: Double) throws -> Double {
                let result = value / factor
                guard result.isFinite else { throw fail("A handle slope would be too large. Stretch the keys less.") }
                return result
            }
            key.inTangent = try key.inTangent?.map(slope)
            key.outTangent = try key.outTangent?.map(slope)
        }
        return key
    }
}

public extension DocumentSnapshot {
    /// Every curve of a clip: its tracks in stored order, then the property curves that play with it.
    func animationCurves(clipID: ClipID) -> [AnimationCurve] {
        guard let clip = clips[clipID] else { return [] }
        let channels = Dictionary((clip.action?.channels ?? []).map { ($0.trackID, $0) }) { a, _ in a }
        // A drag asks for all curves at every step, so the bones of a rig are looked up only once.
        var bones = [SkeletonID: [JointID: String]]()
        func label(_ target: CurveTarget) -> String {
            guard let (rig, joint) = target.joint else { return curveLabel(target) }
            if bones[rig] == nil { bones[rig] = Dictionary((skeletons[rig]?.joints ?? []).map { ($0.id, $0.name) }) { a, _ in a } }
            return curveLabel(target, element: bones[rig]?[joint])
        }
        return clip.tracks.map { track in
            AnimationCurve(id: .track(track.id), target: .track(track.target), label: label(.track(track.target)),
                           keys: track.keyframes, extrapolation: track.extrapolation, channel: channels[track.id])
        } + (propertyAnimation?.curves ?? []).filter { $0.clipID == clipID }.map { curve in
            AnimationCurve(id: .property(curve.id), target: .property(curve.target), label: label(.property(curve.target)),
                           keys: curve.keys, extrapolation: curve.extrapolation, channel: curve.channel)
        }
    }

    /// Why the keys of a clip cannot be edited, or nil. Clips solved by physics refuse, because a new run replaces them.
    /// Their markers stay editable, see `clipsSharingMarkers`.
    func keyEditRefusal(clipID: ClipID) -> String? {
        if isReadOnly { return PolyCoreError.readOnlyDocument.localizedDescription }
        guard isSolvedClip(clipID) else { return nil }
        let source = sourceClip(ofSolved: clipID).map { "Edit its source ‘\($0.name)’, or make an editable copy." } ?? "Make an editable copy to change it."
        return "Physics made ‘\(clips[clipID]?.name ?? "this animation")’, and a new run replaces it. \(source)"
    }

    /// The document after an edit. Everything the edit cannot do is refused with the reason, and nothing changes.
    func applying(_ edit: KeyCurveEdit, clipID: ClipID) throws -> DocumentSnapshot {
        guard let clip = clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
        if let reason = keyEditRefusal(clipID: clipID) { throw PolyCoreError.invalidOperation(reason) }
        var next = self
        next.clips[clipID] = nil
        next.propertyAnimation = nil
        var work = CurveWorkspace(clip: clip, properties: propertyAnimation, scene: self)
        try work.apply(edit)
        next.clips[clipID] = work.finishedClip()
        next.propertyAnimation = work.properties?.isEmpty == true ? nil : work.properties
        return next
    }

    /// Keys of a clip that are missing from an edited document. For a move, a stretch or a paste, these are the keys it replaces.
    func keysLost(in next: DocumentSnapshot, clipID: ClipID) -> Set<KeyRef> {
        let after = Dictionary(next.animationCurves(clipID: clipID).map { ($0.id, $0.keys) }) { a, _ in a }
        var lost = Set<KeyRef>()
        for curve in animationCurves(clipID: clipID) {
            let keys = after[curve.id] ?? []
            guard keys != curve.keys else { continue }
            let kept = Set(keys.map(\.id))
            for key in curve.keys where !kept.contains(key.id) { lost.insert(.init(curve: curve.id, key: key.id)) }
        }
        return lost
    }

    /// Keys an edit added, such as pasted keys that should be selected next.
    func keysAdded(in next: DocumentSnapshot, clipID: ClipID) -> Set<KeyRef> { next.keysLost(in: self, clipID: clipID) }

    // MARK: - Clipboard

    func copyingKeys(_ refs: Set<KeyRef>, clipID: ClipID) throws -> KeyClipboard {
        guard clips[clipID] != nil else { throw PolyCoreError.clipNotFound(clipID) }
        guard !refs.isEmpty else { throw fail("Select at least one key.") }
        guard refs.count <= KeyClipboard.maximumKeys else {
            throw fail("You can copy at most \(KeyClipboard.maximumKeys.formatted()) keys at a time. Select fewer keys.")
        }
        let chosen = keysByCurve(refs)
        var channels = [KeyClipboard.Channel](), first = Int64.max, count = 0
        for curve in animationCurves(clipID: clipID) {
            guard let ids = chosen[curve.id] else { continue }
            let keys = curve.keys.filter { ids.contains($0.id) }
            count += keys.count
            first = min(first, keys.map(\.tick).min() ?? .max)
            channels.append(.init(target: curve.target, name: curveName(curve.target), element: elementName(curve.target), keys: keys,
                                  handles: curve.channel?.handles.filter { ids.contains($0.keyID) } ?? [],
                                  eases: curve.channel?.eases?.filter { ids.contains($0.keyID) } ?? []))
        }
        guard count == refs.count else { throw fail("Some of the selected keys are no longer in this clip. Select them again.") }
        for i in channels.indices {
            for k in channels[i].keys.indices {
                let moved = channels[i].keys[k].tick.subtractingReportingOverflow(first)
                guard !moved.overflow else { throw fail("The selected keys are too far apart in time to copy together.") }
                channels[i].keys[k].tick = moved.partialValue
            }
        }
        return KeyClipboard(channels: channels)
    }

    /// The channels a paste would leave out, each with the reason. Empty when everything fits.
    func channelsSkipped(pasting clipboard: KeyClipboard, onto object: ObjectID?) -> [String] {
        clipboard.channels.compactMap { channel in
            if case .failure(let reason) = pasteTarget(channel, onto: object) { "\(channel.name): \(reason.text)" } else { nil }
        }
    }

    // MARK: - Names

    /// The owner and the channel, such as "Lamp · Light Intensity".
    func curveName(_ target: CurveTarget) -> String {
        let owner = target.owner
        let name = objects[ObjectID(rawValue: owner)]?.name ?? skeletons[SkeletonID(rawValue: owner)]?.name
            ?? materials[MaterialID(rawValue: owner)]?.name ?? "Missing item"
        return "\(name) · \(curveLabel(target))"
    }

    func curveLabel(_ target: CurveTarget) -> String { curveLabel(target, element: elementName(target)) }

    private func curveLabel(_ target: CurveTarget, element: String?) -> String {
        switch target {
        case .track(let track):
            switch track {
            case .objectTranslation: return "Position"
            case .objectRotation: return "Rotation"
            case .objectScale: return "Scale"
            case .lightIntensity: return "Light Intensity"
            case .cameraFocalLength: return "Focal Length"
            case .jointTranslation: return "\(element ?? "Missing Bone") Position"
            case .jointRotation: return "\(element ?? "Missing Bone") Rotation"
            case .jointScale: return "\(element ?? "Missing Bone") Scale"
            case .shapeKeyWeight: return "\(element ?? "Missing Shape") Weight"
            }
        case .property(let path):
            switch path.channel {
            case .geometryInput, .shaderInput, .custom: return path.key ?? path.channel.displayName
            case .faceControlX, .faceControlY:
                guard let control = faceControl(path) else { return "Missing Slider" }
                let (x, y) = control.reach, both = x.lowerBound < x.upperBound && y.lowerBound < y.upperBound
                return both ? "\(control.name) · \(path.channel.displayName)" : control.name
            case .modifierNumber:
                let label = objects[ObjectID(rawValue: path.owner)]?.kind.meshData?.modifiers.first { $0.id.rawValue == path.element }?
                    .numbers.first { $0.key == path.key }?.label
                return "\(element ?? "Missing Modifier") · \(label ?? path.channel.displayName)"
            default: return [element, path.channel.displayName].compactMap { $0 }.joined(separator: " · ")
            }
        }
    }

    private func faceControl(_ path: AnimatedPath) -> FaceControl? {
        objects[ObjectID(rawValue: path.owner)]?.kind.meshData?.faceControls.first { $0.id == path.element }
    }

    /// The values that a shape or a face slider can take now, or nil for everything else.
    internal func valueRange(_ target: CurveTarget) -> ClosedRange<Double>? {
        func shape(_ object: ObjectID, _ id: UUID?) -> ClosedRange<Double>? {
            objects[object]?.kind.meshData?.shapeKeys.first { $0.id.rawValue == id }?.range
        }
        switch target {
        case .track(.shapeKeyWeight(let object, let id)): return shape(object, id.rawValue)
        case .property(let path) where path.channel == .shapeWeight: return shape(ObjectID(rawValue: path.owner), path.element)
        case .property(let path) where path.channel == .faceControlX: return faceControl(path)?.reach.x
        case .property(let path) where path.channel == .faceControlY: return faceControl(path)?.reach.y
        default: return nil
        }
    }

    /// The bone, shape, modifier or constraint a curve belongs to.
    private func elementName(_ target: CurveTarget) -> String? {
        if let (rig, joint) = target.joint { return skeletons[rig]?.joints.first { $0.id == joint }?.name }
        switch target {
        case .track(.shapeKeyWeight(let object, let shape)):
            return objects[object]?.kind.meshData?.shapeKeys.first { $0.id == shape }?.name
        case .track: return nil
        case .property(let path):
            let host = objects[ObjectID(rawValue: path.owner)]
            switch path.channel {
            case .shapeWeight: return host?.kind.meshData?.shapeKeys.first { $0.id.rawValue == path.element }?.name
            case .faceControlX, .faceControlY: return faceControl(path)?.name
            case .constraintInfluence: return host?.constraints.first { $0.id == path.element }?.name
            case .modifierNumber: return host?.kind.meshData?.modifiers.first { $0.id.rawValue == path.element }?.name
            default: return nil
            }
        }
    }

    // MARK: - Where a paste goes

    internal struct PasteRefusal: Error {
        let text: String
        init(_ text: String) { self.text = text }
    }

    internal func pasteTarget(_ channel: KeyClipboard.Channel, onto object: ObjectID?) -> Result<CurveTarget, PasteRefusal> {
        var target = channel.target
        if let object, object.rawValue != target.owner {
            switch matching(channel, on: object) {
            case .success(let found): target = found
            case .failure(let reason): return .failure(reason)
            }
        }
        if effectiveLocked(objectID: ObjectID(rawValue: target.owner)) { return .failure(.init("the object is locked")) }
        guard accepts(target) else { return .failure(.init("the channel is no longer in the project")) }
        guard channel.keys.allSatisfy({ key in
            switch key.value {
            case .scalar: target.componentCount == 1
            case .vec3: target.componentCount == 3
            case .quat: target.componentCount == 4
            }
        }) else { return .failure(.init("the copied values do not fit the channel")) }
        return .success(target)
    }

    private func accepts(_ target: CurveTarget) -> Bool {
        switch target {
        case .property(let path):
            return path.channel != .jointAngle && (try? path.defaultValue(in: self, custom: propertyAnimation?.custom ?? [])) != nil
        case .track(let track):
            if let (rig, joint) = target.joint { return skeletons[rig]?.joints.contains { $0.id == joint } == true }
            guard let object = objects[track.objectID] else { return false }
            switch (track, object.kind) {
            case (.lightIntensity, .light): return true
            case (.cameraFocalLength, .camera(let camera)):
                if case .perspective = camera.projection { return true } else { return false }
            case (.shapeKeyWeight(_, let shape), .mesh(let mesh)): return mesh.shapeKeys.contains { $0.id == shape }
            case (.objectTranslation, _), (.objectRotation, _), (.objectScale, _): return true
            default: return false
            }
        }
    }

    /// The same channel on another object. Bones and shapes match by name, material curves go to the first material.
    private func matching(_ channel: KeyClipboard.Channel, on id: ObjectID) -> Result<CurveTarget, PasteRefusal> {
        let rig = skeletons[SkeletonID(rawValue: id.rawValue)]
            ?? objects[id]?.kind.meshData?.skinBinding.flatMap { skeletons[$0.skeletonID] }
        guard objects[id] != nil || rig != nil else { return .failure(.init("the chosen object is no longer in the project")) }
        let name = objects[id]?.name ?? rig?.name ?? ""
        let missing = PasteRefusal("‘\(name)’ has no matching channel")
        if channel.target.joint != nil {
            guard let rig, let joint = rig.joints.first(where: { $0.name == channel.element })?.id else {
                return .failure(.init("‘\(name)’ has no bone named ‘\(channel.element ?? "?")’"))
            }
            switch channel.target {
            case .track(.jointTranslation): return .success(.track(.jointTranslation(rig.id, joint)))
            case .track(.jointRotation): return .success(.track(.jointRotation(rig.id, joint)))
            case .track(.jointScale): return .success(.track(.jointScale(rig.id, joint)))
            case .property(let path): return .success(.property(.init(rig.id.rawValue, path.channel, element: joint.rawValue, key: path.key)))
            default: return .failure(missing)
            }
        }
        guard let object = objects[id] else { return .failure(missing) }
        let shape = object.kind.meshData?.shapeKeys.first { $0.name == channel.element }?.id
        let found: CurveTarget
        switch channel.target {
        case .track(.objectTranslation): found = .track(.objectTranslation(id))
        case .track(.objectRotation): found = .track(.objectRotation(id))
        case .track(.objectScale): found = .track(.objectScale(id))
        case .track(.lightIntensity): found = .track(.lightIntensity(id))
        case .track(.cameraFocalLength): found = .track(.cameraFocalLength(id))
        case .track(.shapeKeyWeight):
            guard let shape else { return .failure(.init("‘\(name)’ has no shape named ‘\(channel.element ?? "?")’")) }
            found = .track(.shapeKeyWeight(id, shape))
        case .track: return .failure(missing)
        case .property(let path):
            var element = path.element, owner = id.rawValue
            if path.channel == .shapeWeight { element = shape?.rawValue }
            if path.channel.isFaceControl { element = object.kind.meshData?.faceControls.first { $0.name == channel.element }?.id }
            if path.channel == .constraintInfluence { element = object.constraints.first { $0.name == channel.element }?.id }
            if path.channel == .modifierNumber { element = object.kind.meshData?.modifiers.first { $0.name == channel.element }?.id.rawValue }
            if !path.channel.isObjectProperty {
                guard let material = object.kind.meshData?.materialSlots.first ?? nil else { return .failure(missing) }
                owner = material.rawValue
            }
            found = .property(.init(owner, path.channel, element: element, key: path.key))
        }
        return accepts(found) ? .success(found) : .failure(missing)
    }
}

extension DocumentSnapshot {
    /// What undo has to keep for an edit of curves: the rows that changed. Encoding them instead would take longer than the edit.
    func curveEditBytes(from old: DocumentSnapshot, clipID: ClipID) -> Int {
        var after = Dictionary(animationCurves(clipID: clipID).map { ($0.id, $0) }) { a, _ in a }
        var rows = 0, keys = 0
        for curve in old.animationCurves(clipID: clipID) {
            let next = after.removeValue(forKey: curve.id)
            if let next, next.keys == curve.keys, next.channel == curve.channel, next.extrapolation == curve.extrapolation { continue }
            rows += 1
            keys += max(curve.keys.count, next?.keys.count ?? 0)
        }
        for curve in after.values { rows += 1; keys += curve.keys.count }
        return 1024 + rows * 256 + keys * (MemoryLayout<Keyframe>.stride + MemoryLayout<ActionHandle>.stride)
    }
}

private func keysByCurve(_ refs: Set<KeyRef>) -> [CurveID: Set<KeyID>] {
    var result = [CurveID: Set<KeyID>]()
    for ref in refs { result[ref.curve, default: []].insert(ref.key) }
    return result
}

// MARK: - Applying an edit

/// A clip and its property curves, taken apart while one edit changes them.
private struct CurveWorkspace {
    var clip: AnimationClip
    var properties: PropertyAnimation?
    let scene: DocumentSnapshot
    private var tracks = [TrackID: Int]()
    private var curves = [TrackID: Int]()
    private var channels = [TrackID: Int]()
    private var seed: UUID?
    private var made: UInt64 = 0

    /// Counts up from the seed of the pasted keys, or gives any new ID without one.
    private mutating func newID() -> UUID {
        guard var bytes = seed?.uuid else { return UUID() }
        made += 1
        withUnsafeMutableBytes(of: &bytes) { raw in
            for i in 0..<8 { raw[15 - i] ^= UInt8(truncatingIfNeeded: made >> (8 * UInt64(i))) }
        }
        return UUID(uuid: bytes)
    }

    init(clip: AnimationClip, properties: PropertyAnimation?, scene: DocumentSnapshot) {
        self.clip = clip
        self.properties = properties
        self.scene = scene
        for (i, track) in clip.tracks.enumerated() { tracks[track.id] = i }
        for (i, curve) in (properties?.curves ?? []).enumerated() where curve.clipID == clip.id { curves[curve.id] = i }
        for (i, channel) in (clip.action?.channels ?? []).enumerated() { channels[channel.trackID] = i }
    }

    func finishedClip() -> AnimationClip {
        var clip = clip
        clip.action?.channels.removeAll { $0.group.isEmpty && $0.handles.isEmpty && $0.modifiers.isEmpty && $0.eases == nil }
        if clip.action == ActionSettings() { clip.action = nil }
        return clip
    }

    // MARK: One curve

    /// Hands one curve to `body` and stores it again, checked.
    private mutating func change(_ id: CurveID, _ body: (inout EditedCurve) throws -> Void) throws {
        let missing = fail("The curve [\(id.trackID.uuidString)] is not in this clip. Select it again.")
        var curve: EditedCurve
        switch id {
        case .track(let track):
            guard let i = tracks[track] else { throw missing }
            let channel = channels[track].flatMap { clip.action?.channels[$0] } ?? .init(trackID: track)
            curve = .init(target: .track(clip.tracks[i].target), keys: clip.tracks[i].keyframes,
                          extrapolation: clip.tracks[i].extrapolation, channel: channel)
            clip.tracks[i].keyframes = []
        case .property(let track):
            guard let i = curves[track], let stored = properties?.curves[i] else { throw missing }
            curve = .init(target: .property(stored.target), keys: stored.keys, extrapolation: stored.extrapolation,
                          channel: stored.channel ?? .init(trackID: track))
            properties?.curves[i].keys = []
        }
        let owner = ObjectID(rawValue: curve.target.owner)
        if scene.effectiveLocked(objectID: owner) { throw PolyCoreError.objectLocked(owner) }
        curve.range = scene.valueRange(curve.target)
        let before = curve.target.isScale ? curve : nil
        try body(&curve)
        try curve.settle()
        // A curve that already crossed zero can still be repaired one key at a time.
        if curve.crossesZero, before?.crossesZero == false { throw PolyCoreError.scaleCrossesZero(trackID: id.trackID) }
        let channel = curve.channel
        switch id {
        case .track(let track):
            let i = tracks[track]!
            clip.tracks[i].keyframes = curve.keys
            clip.tracks[i].extrapolation = curve.extrapolation
            if let at = channels[track] {
                clip.action?.channels[at] = channel
            } else if channel != .init(trackID: track) {
                var settings = clip.action ?? ActionSettings()
                channels[track] = settings.channels.count
                settings.channels.append(channel)
                clip.action = settings
            }
        case .property(let track):
            let i = curves[track]!
            properties?.curves[i].keys = curve.keys
            properties?.curves[i].extrapolation = curve.extrapolation
            properties?.curves[i].channel = channel == .init(trackID: track) ? nil : channel
        }
    }

    /// Hands each curve with chosen keys to `body`, with a mark for every chosen key.
    private mutating func each(_ refs: Set<KeyRef>, _ body: (inout EditedCurve, [Bool]) throws -> Void) throws {
        guard !refs.isEmpty else { throw fail("Select at least one key.") }
        var rows = [(id: CurveID, chosen: [Bool])](), found = 0
        func look(_ id: CurveID, _ keys: [Keyframe]) {
            var chosen = [Bool](repeating: false, count: keys.count), any = false
            for i in keys.indices where refs.contains(.init(curve: id, key: keys[i].id)) {
                chosen[i] = true
                any = true
                found += 1
            }
            if any { rows.append((id, chosen)) }
        }
        for track in clip.tracks { look(.track(track.id), track.keyframes) }
        for curve in properties?.curves ?? [] where curve.clipID == clip.id { look(.property(curve.id), curve.keys) }
        guard found == refs.count else {
            let present = Set(clip.tracks.flatMap { $0.keyframes.map(\.id) } + (properties?.curves ?? []).flatMap { $0.keys.map(\.id) })
            throw PolyCoreError.keyframeNotFound(refs.first { !present.contains($0.key) }?.key ?? refs.first!.key)
        }
        for row in rows { try change(row.id) { try body(&$0, row.chosen) } }
    }

    // MARK: The edits

    mutating func apply(_ edit: KeyCurveEdit) throws {
        switch edit {
        case .move(let refs, let ticks, let value, let axes):
            guard value.isFinite, axes.allSatisfy((0..<3).contains) else {
                throw fail("Move keys by a finite value along X, Y or Z.")
            }
            try each(refs) { curve, keys in
                if value != 0 { curve.offset(keys, by: value, axes: axes) }
                if ticks != 0 { try curve.retime(keys, by: .move(ticks)) }
            }
        case .scaleTime(let refs, let pivot, let factor):
            guard factor.isFinite, factor > 0 else { throw fail("Stretch keys by a factor above zero.") }
            try each(refs) { curve, keys in
                try curve.retime(keys, by: .scale(pivot: pivot, factor: factor))
            }
        case .tangent(let ref, let axis, let incoming, let slope, let weight, let aligned):
            guard slope.isFinite, (0...1).contains(weight) else {
                throw fail("A handle needs a finite slope and a weight between 0 and 1.")
            }
            try each([ref]) { curve, _ in
                try curve.turnHandle(ref.key, axis: axis, incoming: incoming, slope: slope, weight: weight, aligned: aligned)
            }
        case .interpolation(let refs, let mode):
            let chosen = keysByCurve(refs)
            if mode == .cubicHermite, !chosen.isEmpty, chosen.keys.allSatisfy(isRotation) {
                throw fail("Rotation takes the shortest turn and has no handles. Choose Linear or Step, or ease the segment.")
            }
            try each(refs) { curve, keys in curve.interpolate(curve.ids(keys), mode) }
        case .ease(let refs, let ease):
            try each(refs) { curve, keys in curve.ease(curve.ids(keys), ease) }
        case .modifiers(let id, let modifiers):
            try change(id) { curve in
                if curve.target.isRotation, modifiers.contains(where: { if case .stepped = $0 { false } else { true } }) {
                    throw fail("Rotation takes only Stepped Time. Remove the other modifiers.")
                }
                curve.channel.modifiers = modifiers
            }
        case .extrapolation(let id, let extrapolation):
            try change(id) { curve in
                guard !curve.target.isRotation || extrapolation.worksOnRotation else {
                    throw fail("Rotation cannot use \(extrapolation.displayName). Choose Constant, Cycle or Ping-Pong.")
                }
                curve.extrapolation = extrapolation
            }
        case .delete(let refs):
            try each(refs) { curve, keys in curve.keys = zip(curve.keys, keys).filter { !$1 }.map(\.0) }
            removeEmptyCurves()
        case .paste(let clipboard, let tick, let object):
            try paste(clipboard, at: tick, onto: object)
        }
    }

    private func isRotation(_ id: CurveID) -> Bool {
        guard case .track(let track) = id, let i = tracks[track] else { return false }
        return clip.tracks[i].target.expectedComponentCount == 4
    }

    private mutating func removeEmptyCurves() {
        let gone = Set(clip.tracks.filter(\.keyframes.isEmpty).map(\.id))
        clip.tracks.removeAll { gone.contains($0.id) }
        clip.action?.channels.removeAll { gone.contains($0.trackID) }
        properties?.curves.removeAll { $0.clipID == clip.id && $0.keys.isEmpty }
    }

    private mutating func paste(_ clipboard: KeyClipboard, at start: Int64, onto object: ObjectID?) throws {
        guard !clipboard.isEmpty else { throw fail("Copy some keys first.") }
        guard clipboard.keyCount <= KeyClipboard.maximumKeys else {
            throw fail("You can paste at most \(KeyClipboard.maximumKeys.formatted()) keys at a time.")
        }
        guard object == nil || clipboard.owners.count == 1 else {
            throw fail("The copied keys belong to several objects. Paste them without choosing an object, or copy the keys of one object.")
        }
        seed = clipboard.seed
        var pasted = false
        for channel in clipboard.channels where !channel.keys.isEmpty {
            guard case .success(let target) = scene.pasteTarget(channel, onto: object) else { continue }
            var ids = [KeyID: KeyID]()
            var keys = [Keyframe]()
            for key in channel.keys.sorted(by: { $0.tick < $1.tick }) {
                let tick = key.tick.addingReportingOverflow(start)
                guard !tick.overflow else { throw fail("The pasted keys fall outside the time range. Paste earlier.") }
                guard key.value.isFinite, tick.partialValue > keys.last?.tick ?? .min,
                      [key.inTangent, key.outTangent].allSatisfy({ $0?.allSatisfy(\.isFinite) != false && ($0?.count ?? target.componentCount) == target.componentCount }) else {
                    throw fail("The copied keys of ‘\(channel.name)’ are damaged. Copy them again.")
                }
                let copy = Keyframe(id: KeyID(rawValue: newID()), tick: tick.partialValue, value: key.value, interpolation: key.interpolation,
                                    inTangent: key.inTangent, outTangent: key.outTangent)
                ids[key.id] = copy.id
                keys.append(copy)
            }
            guard ids.count == keys.count else { throw fail("The copied keys of ‘\(channel.name)’ are damaged. Copy them again.") }
            try change(curve(for: target)) { curve in
                curve.keys = merged(kept: curve.keys, over: keys)
                for handle in channel.handles {
                    if let id = ids[handle.keyID] { curve.channel.handles.append(.init(keyID: id, incoming: handle.incoming, outgoing: handle.outgoing)) }
                }
                let eases = channel.eases.compactMap { ease in ids[ease.keyID].map { KeyEase(keyID: $0, curve: ease.curve) } }
                if !eases.isEmpty { curve.channel.eases = (curve.channel.eases ?? []) + eases }
            }
            pasted = true
        }
        guard pasted else {
            throw fail("None of the copied channels fit. " + scene.channelsSkipped(pasting: clipboard, onto: object).prefix(8).joined(separator: ". ") + ".")
        }
    }

    /// The curve for a target, made when the clip has none.
    private mutating func curve(for target: CurveTarget) -> CurveID {
        switch target {
        case .track(let track):
            if let found = clip.tracks.first(where: { $0.target == track }) { return .track(found.id) }
            let made = AnimationTrack(id: TrackID(rawValue: newID()), target: track)
            tracks[made.id] = clip.tracks.count
            clip.tracks.append(made)
            return .track(made.id)
        case .property(let path):
            if let found = properties?.curves.first(where: { $0.clipID == clip.id && $0.target == path }) { return .property(found.id) }
            var all = properties ?? PropertyAnimation()
            let made = PropertyCurve(id: TrackID(rawValue: newID()), clipID: clip.id, target: path, keys: [])
            curves[made.id] = all.curves.count
            all.curves.append(made)
            properties = all
            return .property(made.id)
        }
    }
}

/// Both lists are in time order. A key of `keys` wins over a kept key at the same tick.
private func merged(kept: [Keyframe], over keys: [Keyframe]) -> [Keyframe] {
    var result = [Keyframe](), i = 0
    result.reserveCapacity(kept.count + keys.count)
    for key in keys {
        while i < kept.count, kept[i].tick < key.tick { result.append(kept[i]); i += 1 }
        if i < kept.count, kept[i].tick == key.tick { i += 1 }
        result.append(key)
    }
    result.append(contentsOf: kept[i...])
    return result
}

private struct EditedCurve {
    let target: CurveTarget
    var keys: [Keyframe]
    var extrapolation: TrackExtrapolation
    var channel: ActionChannel
    /// Narrower than what the target could hold, such as the range of one shape key.
    var range: ClosedRange<Double>?

    func ids(_ chosen: [Bool]) -> Set<KeyID> { Set(zip(keys, chosen).filter(\.1).map(\.0.id)) }

    private func limited(_ value: Double) -> Double {
        let value = target.clamped(value)
        return range.map { min(max(value, $0.lowerBound), $0.upperBound) } ?? value
    }

    mutating func offset(_ chosen: [Bool], by delta: Double, axes: Set<Int>) {
        let step = SIMD3(axes.contains(0) ? delta : 0, axes.contains(1) ? delta : 0, axes.contains(2) ? delta : 0)
        guard step != .zero else { return }
        for i in keys.indices where chosen[i] {
            switch keys[i].value {
            case .scalar(let value): if axes.contains(0) { keys[i].value = .scalar(limited(value + delta)) }
            case .vec3(let value): keys[i].value = .vec3(value + step)
            case .quat(let value): keys[i].value = .quat(.fromEulerXYZDegrees(value.toEulerXYZDegrees() + step))
            }
        }
    }

    mutating func retime(_ chosen: [Bool], by change: KeyTimeChange) throws {
        var moved = [Keyframe](), kept = [Keyframe]()
        moved.reserveCapacity(keys.count)
        for (i, original) in keys.enumerated() {
            guard chosen[i] else { kept.append(original); continue }
            guard let key = try change.applied(to: original), key.tick.magnitude <= 1 << 60 else {
                throw fail("The keys would fall outside the time range. Move them less.")
            }
            if key.tick == moved.last?.tick { throw fail("Two of the selected keys would land on the same time. Stretch them less.") }
            moved.append(key)
        }
        keys = kept.isEmpty ? moved : merged(kept: kept, over: moved)
    }

    mutating func turnHandle(_ id: KeyID, axis: Int, incoming: Bool, slope: Double, weight: Double, aligned: Bool) throws {
        guard !target.isRotation else {
            throw fail("Rotation takes the shortest turn and has no handles. Drag its keys, or ease the segment.")
        }
        guard (0..<target.componentCount).contains(axis) else { throw fail("This curve has no such axis.") }
        guard let i = keys.firstIndex(where: { $0.id == id }) else { throw PolyCoreError.keyframeNotFound(id) }
        // The handle shapes the segment on its side, which starts at this key or the one before.
        let segment = incoming ? i - 1 : i
        if keys.indices.contains(segment), segment + 1 < keys.count, keys[segment].interpolation != .cubicHermite {
            interpolate([keys[segment].id], .cubicHermite)
        }
        func turned(_ tangent: [Double]?) -> [Double] {
            var tangent = tangent?.count == target.componentCount ? tangent! : Array(repeating: 0, count: target.componentCount)
            tangent[axis] = slope
            return tangent
        }
        if incoming || aligned { keys[i].inTangent = turned(keys[i].inTangent) }
        if !incoming || aligned { keys[i].outTangent = turned(keys[i].outTangent) }
        let at = channel.handles.firstIndex { $0.keyID == id }
        var handle = at.map { channel.handles[$0] } ?? .init(keyID: id)
        if incoming { handle.incoming = weight } else { handle.outgoing = weight }
        if let at { channel.handles.remove(at: at) }
        if handle != .init(keyID: id) { channel.handles.append(handle) }
    }

    /// Smooth segments start with handles that never overshoot the keys.
    mutating func interpolate(_ ids: Set<KeyID>, _ mode: InterpolationMode) {
        guard mode != .cubicHermite || !target.isRotation else { return }
        channel.eases?.removeAll { ids.contains($0.keyID) }
        for i in keys.indices where ids.contains(keys[i].id) {
            keys[i].interpolation = mode
            guard mode == .cubicHermite else { continue }
            if keys[i].outTangent == nil { keys[i].outTangent = restingSlope(i) }
            if i + 1 < keys.count, keys[i + 1].inTangent == nil { keys[i + 1].inTangent = restingSlope(i + 1) }
        }
    }

    private func restingSlope(_ i: Int) -> [Double] {
        guard i > 0, i + 1 < keys.count else { return Array(repeating: 0, count: target.componentCount) }
        func slopes(_ a: Keyframe, _ b: Keyframe) -> [Double] {
            let seconds = TimeClock.ticksToSeconds(b.tick - a.tick)
            return zip(a.value.components, b.value.components).map { ($1 - $0) / seconds }
        }
        return zip(slopes(keys[i - 1], keys[i]), slopes(keys[i], keys[i + 1])).map { before, after in
            guard before * after > 0 else { return 0 }
            let middle = (before + after) / 2
            return middle.magnitude <= 3 * min(before.magnitude, after.magnitude) ? middle
                : 3 * (before.magnitude < after.magnitude ? before : after)
        }
    }

    mutating func ease(_ ids: Set<KeyID>, _ curve: KeyEaseCurve?) {
        channel.eases?.removeAll { ids.contains($0.keyID) }
        guard let curve else { return }
        for i in keys.indices where ids.contains(keys[i].id) { keys[i].interpolation = .linear }
        channel.eases = (channel.eases ?? []) + keys.filter { ids.contains($0.id) }.map { .init(keyID: $0.id, curve: curve) }
    }

    /// Brings the curve into a form the document accepts, or refuses it.
    mutating func settle() throws {
        channel.prune(to: keys)
        if target.isRotation {
            var previous: Quatd?
            for i in keys.indices {
                guard case .quat(let raw) = keys[i].value else { continue }
                let turn = previous.map { raw.ensuredSignContinuity(relativeTo: $0) } ?? raw
                if turn != raw { keys[i].value = .quat(turn) }
                previous = turn
            }
        }
        if case .property = target, keys.count > 100_000 { throw fail("A property curve holds at most 100,000 keys. Delete some first.") }
        for key in keys {
            guard key.tick.magnitude <= 1 << 60 else { throw fail("Keys must stay inside the time range.") }
            guard key.value.isFinite else { throw fail("A key would hold a value that is too large. Use a smaller change.") }
        }
        try channel.validate(keys: keys, isQuaternion: target.isRotation)
    }

    /// Whether a scale key is zero, or the curve passes zero between two keys.
    var crossesZero: Bool {
        guard target.isScale else { return false }
        let least = Transform.minScaleMagnitude
        // Playback applies modifiers in order after interpolation. A positive
        // curve can still become singular, even if both endpoint samples are safe.
        func safeRange(_ lower: Double, _ upper: Double) -> Bool {
            guard lower >= least || upper <= -least else { return false }
            var lo = lower, hi = upper
            for modifier in channel.modifiers {
                switch modifier {
                case .affine(let factor, let offset):
                    let a = lo * factor + offset, b = hi * factor + offset
                    lo = min(a, b)
                    hi = max(a, b)
                case .limit(let minimum, let maximum):
                    lo = min(max(lo, minimum), maximum)
                    hi = min(max(hi, minimum), maximum)
                case .wave(let amplitude, let hz):
                    if hz != 0 { lo -= abs(amplitude); hi += abs(amplitude) }
                case .noise(let amplitude, _, _):
                    lo -= abs(amplitude)
                    hi += abs(amplitude)
                case .stepped: break
                }
            }
            return lo.isFinite && hi.isFinite && (lo >= least || hi <= -least)
        }
        let handles = Dictionary(channel.handles.map { ($0.keyID, $0) }) { a, _ in a }
        let eases = Dictionary((channel.eases ?? []).map { ($0.keyID, $0.curve) }) { a, _ in a }
        for i in keys.indices {
            let from = keys[i], a = from.value.components
            guard a.allSatisfy({ $0.magnitude >= least }) else { return true }
            if keys.count == 1 { return !a.allSatisfy { safeRange($0, $0) } }
            guard i + 1 < keys.count else { continue }
            let to = keys[i + 1], b = to.value.components, seconds = TimeClock.ticksToSeconds(to.tick - from.tick)
            for axis in a.indices {
                var low = min(a[axis], b[axis]), high = max(a[axis], b[axis])
                if from.interpolation == .cubicHermite {
                    let out = (from.outTangent?.indices.contains(axis) == true ? from.outTangent![axis] : 0) * (handles[from.id]?.outgoing ?? 1 / 3) * 3
                    let into = (to.inTangent?.indices.contains(axis) == true ? to.inTangent![axis] : 0) * (handles[to.id]?.incoming ?? 1 / 3) * 3
                    let reach = hermiteRange(a[axis], b[axis], out * seconds, into * seconds)
                    low = reach.lowerBound
                    high = reach.upperBound
                } else if from.interpolation == .linear, let range = eases[from.id]?.range {
                    let change = b[axis] - a[axis]
                    low = min(a[axis] + change * range.lowerBound, a[axis] + change * range.upperBound)
                    high = max(a[axis] + change * range.lowerBound, a[axis] + change * range.upperBound)
                }
                guard safeRange(low, high) else { return true }
            }
        }
        return false
    }
}

extension PropertyAnimation {
    /// Validate authored scalar scale edits after structural validation. Preserve
    /// unrelated legacy curves so an existing file can still open and be repaired.
    func validateScaleEdits(since previous: PropertyAnimation?) throws {
        let old = Dictionary(uniqueKeysWithValues: (previous?.curves ?? []).map { ($0.id, $0) })
        for curve in curves where CurveTarget.property(curve.target).isScale && old[curve.id] != curve {
            let edit = EditedCurve(target: .property(curve.target), keys: curve.keys, extrapolation: curve.extrapolation,
                                   channel: curve.channel ?? ActionChannel(trackID: curve.id))
            if edit.crossesZero { throw PolyCoreError.scaleCrossesZero(trackID: curve.id) }
        }
    }
}

extension AnimationTrack {
    /// Direct edits and the curve editor must agree, including a dip between two positive keys.
    func validateScale(in action: ActionSettings?) throws {
        guard CurveTarget.track(target).isScale else { return }
        guard keyframes.allSatisfy({ $0.value.matches(target: target) && $0.value.isFinite && $0.tick.magnitude <= 1 << 60 }) else {
            throw PolyCoreError.invalidAnimationParameter("Scale keys need three finite values and a valid tick.")
        }
        let channel = action?.channels.first { $0.trackID == id } ?? ActionChannel(trackID: id)
        let curve = EditedCurve(target: .track(target), keys: keyframes, extrapolation: extrapolation, channel: channel)
        if curve.crossesZero { throw PolyCoreError.scaleCrossesZero(trackID: id) }
    }
}

/// The values a Hermite segment passes through.
func hermiteRange(_ p0: Double, _ p1: Double, _ m0: Double, _ m1: Double) -> ClosedRange<Double> {
    let a = 2 * p0 - 2 * p1 + m0 + m1, b = -3 * p0 + 3 * p1 - 2 * m0 - m1
    guard a.isFinite, b.isFinite else { return -.infinity ... .infinity }
    var low = min(p0, p1), high = max(p0, p1)
    func visit(_ u: Double) {
        guard u > 0, u < 1 else { return }
        let value = ((a * u + b) * u + m0) * u + p0
        low = min(low, value)
        high = max(high, value)
    }
    if abs(a) > 1e-12 {
        let inside = b * b - 3 * a * m0
        if inside >= 0 {
            visit((-b - inside.squareRoot()) / (3 * a))
            visit((-b + inside.squareRoot()) / (3 * a))
        }
    } else if abs(b) > 1e-12 { visit(-m0 / (2 * b)) }
    return low...high
}

public extension KeyframeValue {
    /// Rotation gives X, Y, Z and W.
    var components: [Double] {
        switch self {
        case .scalar(let v): [v]
        case .vec3(let v): [v.x, v.y, v.z]
        case .quat(let q): [q.x, q.y, q.z, q.w]
        }
    }
}
