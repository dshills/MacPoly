import Foundation
import PolyCore
import simd

/// Picking up and letting go at a frame. Both only add keys, so everything before that frame plays as it did.
public extension BoneAttachmentMotion {
    /// Everything that a script can ask, as one undo step. Picking up and letting go make an animation when there is none.
    static func command(for request: BoneAttachmentRequest, in original: DocumentSnapshot) throws -> (command: DocumentCommand, notes: [String]) {
        var scene = original, moment = Moment.first(of: scene), setup: DocumentCommand?
        if let clip = request.clipID { moment.clipID = clip }
        moment.frame = request.frame
        func link() throws -> BoneLink {
            guard let rig = request.skeletonID, let joint = request.jointID else { throw PolyCoreError.invalidOperation("Choose a bone.") }
            return try BoneAttachmentMotion.link(rig, joint, in: scene)
        }
        let place: Place = request.movesIntoHand ? .hand : request.movesOntoBone ? .bone : .keep, change: BoneAttachmentChange
        switch request.action {
        case .attach: change = try attach(request.objectIDs, to: link(), place: place, in: scene, at: moment)
        case .detach: change = try detach(request.objectIDs, in: scene, at: moment)
        case .pickUp, .letGo:
            (scene, moment, setup) = try withAnimation(scene, moment)
            change = request.action == .pickUp ? try pickUp(request.objectIDs, with: link(), place: place, in: scene, at: moment)
                : try letGo(request.objectIDs, in: scene, at: moment)
        }
        return (.batch(commands: [setup, .changeAttachments(change)].compactMap { $0 }, label: change.label), change.notes)
    }

    /// The bone takes the objects at this frame and holds them from there on. A bone that holds one now hands it over.
    static func pickUp(_ ids: [ObjectID], with link: BoneLink, place: Place = .keep, in scene: DocumentSnapshot, at moment: Moment) throws -> BoneAttachmentChange {
        guard scene.bone(link) != nil else { throw PolyCoreError.invalidOperation("Choose a bone that exists.") }
        let (clip, tick) = try cue(moment, in: scene)
        let ids = try topmost(ids, in: scene).filter { $0 != link.characterID }
        guard !ids.isEmpty else { throw PolyCoreError.invalidOperation("Choose the object to pick up, not the character itself.") }
        try refuseOtherClips(ids, moment, in: scene)
        let shown = try Shown(scene, moment), frame = try shown.bone(link)
        var change = BoneAttachmentChange(label: "Pick Up", placements: ids.compactMap { scene.objects[$0].map(BoneAttachmentChange.Placement.init) }, in: scene)
        change.notes += whereabouts(clip, moment, in: scene)
        for index in change.placements.indices { try release(&change, index, held: held(shown, change.placements[index].objectID), clip: clip, tick: tick) }
        let bare = try Shown(applying(change, to: scene), moment)
        var goals = [ObjectID: simd_double4x4]()
        for index in change.placements.indices {
            let id = change.placements[index].objectID, world = try shown.world(id)
            guard let object = scene.objects[id] else { continue }
            let goal = try self.goal(place, link, shown, id, world, &change.notes)
            goals[id] = goal
            let constraint = try hold(link, frame: frame, goal: goal, own: bare.world(id), base: bare.base(of: object), influence: 0, in: scene)
            change.placements[index].constraints.append(constraint)
            var keys = [Keyframe]()
            if clip.startTick < tick { keys.append(Keyframe(tick: clip.startTick, value: .scalar(0), interpolation: .step)) }
            keys.append(Keyframe(tick: tick, value: .scalar(1), interpolation: .step))
            // Two bones cannot hold it at once, so this one lets go where the next one takes over.
            if let next = nextHold(of: id, after: tick, clip: clip.id, in: change) {
                keys.append(Keyframe(tick: next, value: .scalar(0), interpolation: .step))
                change.notes.append("Another bone takes “\(object.name)” at frame \(Int(clip.frame(atTick: next).rounded())), as before.")
            }
            change.influence.append(PropertyCurve(clipID: clip.id, target: AnimatedPath(id.rawValue, .constraintInfluence, element: constraint.id), keys: keys))
        }
        try check(change, in: scene, at: moment, goals: goals)
        return change
    }

    /// The bones let the objects go at this frame. Each stays where it is then, until its own next key.
    static func letGo(_ ids: [ObjectID], in scene: DocumentSnapshot, at moment: Moment) throws -> BoneAttachmentChange {
        let (clip, tick) = try cue(moment, in: scene)
        let shown = try Shown(scene, moment)
        var seen = Set<ObjectID>()
        for id in ids where scene.objects[id] == nil { throw PolyCoreError.objectNotFound(id) }
        try refuseOtherClips(ids, moment, in: scene)
        let ids = ids.filter { seen.insert($0).inserted && !held(shown, $0).isEmpty }
        guard !ids.isEmpty else { throw PolyCoreError.invalidOperation("No bone holds this at frame \(moment.frame). Go to a frame where one does.") }
        var change = BoneAttachmentChange(label: "Let Go", placements: ids.compactMap { scene.objects[$0].map(BoneAttachmentChange.Placement.init) }, in: scene)
        change.notes += whereabouts(clip, moment, in: scene)
        for index in change.placements.indices { try release(&change, index, held: held(shown, change.placements[index].objectID), clip: clip, tick: tick) }
        let bare = try Shown(applying(change, to: scene), moment)
        for id in ids {
            guard let object = scene.objects[id] else { continue }
            if let name = strip(moving: id, in: moment, besides: clip.id, of: scene) {
                throw PolyCoreError.invalidOperation("The strip “\(name)” moves “\(object.name)” by itself, so it cannot stay where it is let go. Take its keys out of that strip first.")
            }
            guard !movesByProperties(id, in: scene) else {
                throw PolyCoreError.invalidOperation("Property keys or a driver move “\(object.name)”, so it cannot stay where it is let go. Remove those first.")
            }
            let base = try bare.base(of: object), own = bare.pose.objectTransforms[id] ?? object.transform
            let correction = try base.inverse * shown.world(id) * bare.world(id).inverse * base
            let place = try transform(correction * own.matrix)
            if !place.exact { change.notes.append("“\(object.name)” was slanted by its character. An object of its own cannot be, so its shape changes a little when it is let go.") }
            for target in [TrackTarget.objectTranslation(id), .objectRotation(id), .objectScale(id)] {
                let old = clip.tracks.first { $0.target == target }
                let channel = old.flatMap { track in clip.action?.channels.first { $0.trackID == track.id } }
                change.tracks[clip.id, default: []].append(cut(old, target, still: object.transform, place: place.value, clip: clip, tick: tick, channel: channel))
            }
        }
        let after = try Shown(applying(change, to: scene), moment)
        for id in ids where jump(id, from: try shown.world(id), to: try after.world(id), in: scene) > 1e-6 {
            let name = scene.objects[id]?.name ?? "the object"
            guard !change.notes.contains(where: { $0.hasPrefix("“\(name)” was slanted") }) else { continue }
            throw PolyCoreError.invalidOperation("“\(name)” would jump, because a layered action or curve modifiers also move it at this frame. Change those first.")
        }
        return change
    }

    /// The bone that holds an object at this moment.
    static func holder(of id: ObjectID, in scene: DocumentSnapshot, at moment: Moment) -> BoneLink? {
        guard scene.objects[id]?.isAttachedToBone == true else { return nil }
        let pose = (try? tick(moment, in: scene)).map { AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: moment.clipID, tick: $0).pose }
        return scene.objects[id]?.constraints.last { $0.enabled && $0.kind.attachment != nil && influence(of: $0, on: id, pose) > 0 }?.kind.attachment?.bone
    }

    /// Where an object stands at this moment.
    static func place(of id: ObjectID, in scene: DocumentSnapshot, at moment: Moment) throws -> simd_double4x4? {
        try Shown(scene, moment).plan.matrices[id]
    }

    /// Makes room for a cue. A scene without an animation gets one, because a cue needs a frame. An animation made of strips
    /// plays only those, so it gets a strip on top for what is picked up. The command does this, and is nil when all is there.
    static func withAnimation(_ scene: DocumentSnapshot, _ moment: Moment) throws -> (scene: DocumentSnapshot, moment: Moment, setup: DocumentCommand?) {
        let command: DocumentCommand, next: Moment
        if let id = moment.clipID {
            guard let clip = scene.clips[id], var action = clip.action, !action.layers.isEmpty, action.tweakStripID == nil,
                  scene.keyEditRefusal(clipID: id) == nil else { return (scene, moment, nil) }
            let at = try tick(moment, in: scene)
            guard cueStrip(of: clip, at: at, in: scene) == nil else { return (scene, moment, nil) }
            let last = max(clip.terminalKeyFrame ?? clip.endFrame, clip.endFrame, clip.startFrame + 1)
            guard (clip.startFrame...last).contains(moment.frame) else {
                throw PolyCoreError.invalidOperation("“\(clip.name)” plays frames \(clip.startFrame) to \(last). Choose a frame in it.")
            }
            // A layer for props that is there already is used again, and never joined by a second one.
            let names = Set(action.layers.map(\.name)), solo = action.layers.contains { $0.solo && !$0.muted }
            if var props = cueStrip(of: clip, at: nil, in: scene), let row = action.layers.firstIndex(where: { $0.strips.contains { $0.clipID == props.id } }),
               let column = action.layers[row].strips.firstIndex(where: { $0.clipID == props.id }) {
                let layer = action.layers[row]
                guard !layer.muted, !layer.strips[column].muted, !solo || layer.solo else {
                    throw PolyCoreError.invalidOperation("The layer “\(layer.name)” holds what is picked up, and it is silent. Turn it on in Strips first.")
                }
                // The animation became longer since the first cue.
                props.startFrame = min(props.startFrame, clip.startFrame)
                props.endFrame = max(props.endFrame, last)
                let whole = ActionStrip(clip: props)
                action.layers[row].strips[column].start = whole.start
                action.layers[row].strips[column].end = whole.end
                action.layers[row].strips[column].sourceStart = whole.sourceStart
                action.layers[row].strips[column].sourceEnd = whole.sourceEnd
                command = .batch(commands: [.updateClipRange(clipID: props.id, startFrame: props.startFrame, endFrame: props.endFrame), .setAction(clipID: id, settings: action)], label: "Extend Props Layer")
            } else {
                let props = AnimationClip(name: "\(clip.name) Props", fps: clip.fps, startFrame: clip.startFrame, endFrame: last,
                                          action: action.frameRate.map { ActionSettings(frameRate: $0) })
                // Somebody may have put other keys into the layer with that name. Then this one is told apart from it.
                let name = ["Props"] + (2...(names.count + 2)).map { "Props \($0)" }
                // A soloed layer would silence this one.
                action.layers.append(ActionLayer(name: name.first { !names.contains($0) } ?? "Props", solo: solo, strips: [ActionStrip(clip: props)]))
                command = .batch(commands: [.createClip(clip: props), .setAction(clipID: id, settings: action)], label: "Add Props Layer")
            }
            next = moment
        } else {
            let clip = AnimationClip(name: "Animation", startFrame: min(0, moment.frame), endFrame: max(120, moment.frame + 24))
            command = .createClip(clip: clip)
            next = Moment(clipID: clip.id, frame: moment.frame)
        }
        return (try DocumentReducer.apply(command: command, to: scene, selection: SelectionState(), nextRevision: scene.revision).get().snapshot, next, command)
    }
}

extension BoneAttachmentMotion {
    /// Where the keys of a cue go, and the tick there.
    /// Says where a cue went when the animation is made of strips. Nobody would look for it on another layer.
    private static func whereabouts(_ clip: AnimationClip, _ moment: Moment, in scene: DocumentSnapshot) -> [String] {
        guard clip.id != moment.clipID, let story = moment.clipID.flatMap({ scene.clips[$0] }),
              let layer = story.action?.layers.first(where: { $0.strips.contains { $0.clipID == clip.id } }) else { return [] }
        return ["“\(story.name)” is made of strips, so this is on its layer “\(layer.name)”."]
    }

    private static func cue(_ moment: Moment, in scene: DocumentSnapshot) throws -> (clip: AnimationClip, tick: Int64) {
        guard let id = moment.clipID, let clip = scene.clips[id] else { throw PolyCoreError.invalidOperation("Picking up and letting go need an animation. Create one first.") }
        if let reason = scene.keyEditRefusal(clipID: id) { throw PolyCoreError.invalidOperation(reason) }
        let at = try tick(moment, in: scene)
        guard let action = clip.action, !action.layers.isEmpty else { return (clip, at) }
        guard action.tweakStripID == nil else { throw PolyCoreError.invalidOperation("Finish editing the keys of the open strip first.") }
        guard let props = cueStrip(of: clip, at: at, in: scene) else {
            throw PolyCoreError.invalidOperation("“\(clip.name)” is made of strips and has none for picking up yet.")
        }
        if let reason = scene.keyEditRefusal(clipID: props.id) { throw PolyCoreError.invalidOperation(reason) }
        return (props, at)
    }

    /// The clip of the strip that holds only cues, plays at the clip's own time, and belongs to no other strip.
    /// Without a tick it also finds one that is silent or does not reach far enough.
    private static func cueStrip(of clip: AnimationClip, at tick: Int64?, in scene: DocumentSnapshot) -> AnimationClip? {
        guard let action = clip.action else { return nil }
        let solo = action.layers.contains { $0.solo && !$0.muted }
        for layer in action.layers.reversed() where tick == nil || !layer.muted && (!solo || layer.solo) {
            for strip in layer.strips where strip.clipID != clip.id {
                if let tick, strip.muted || !(strip.start...max(strip.start, strip.end)).contains(tick) { continue }
                guard strip.start == strip.sourceStart, strip.end == strip.sourceEnd, strip.repeats == 1, !strip.reversed, strip.mix == .replace,
                      strip.influence == 1, strip.influenceKeys.isEmpty, strip.blendIn == 0, strip.blendOut == 0, strip.slot == nil,
                      let props = scene.clips[strip.clipID], props.action?.layers.isEmpty != false,
                      scene.clips.values.allSatisfy({ $0.action?.layers.allSatisfy { $0.strips.allSatisfy { $0.clipID != props.id || $0.id == strip.id } } != false }) else { continue }
                let curves = scene.propertyAnimation?.curves.filter { $0.clipID == props.id } ?? []
                let held = Set(curves.filter { curve in
                    curve.target.channel == .constraintInfluence
                        && scene.objects[ObjectID(rawValue: curve.target.owner)]?.constraints.contains { $0.id == curve.target.element && $0.kind.attachment != nil } == true
                }.map { ObjectID(rawValue: $0.target.owner) })
                guard curves.allSatisfy({ $0.target.channel == .constraintInfluence && held.contains(ObjectID(rawValue: $0.target.owner)) }),
                      props.tracks.allSatisfy({ $0.target.isTransformChannel && held.contains($0.target.objectID) }) else { continue }
                return props
            }
        }
        return nil
    }

    /// A character that goes on with its own clip also plays the cues and keys of what it holds there. New cues in the shown clip
    /// would cut across them, so they are made where the others are.
    private static func refuseOtherClips(_ ids: [ObjectID], _ moment: Moment, in scene: DocumentSnapshot) throws {
        guard let shown = moment.clipID.flatMap({ scene.clips[$0] }) else { return }
        for (part, clip, _) in Companion.all(beside: shown, in: scene) {
            let clips = Set([clip.id] + (clip.action?.layers.flatMap { $0.strips.map(\.clipID) } ?? []))
            for id in ids where part.things.contains(id) {
                let hasCue = scene.propertyAnimation?.curves.contains { clips.contains($0.clipID) && $0.target.owner == id.rawValue && part.contains($0.target) } == true
                let hasKeys = clips.contains { scene.clips[$0]?.tracks.contains { $0.target.isTransformChannel && $0.target.objectID == id && !$0.keyframes.isEmpty } == true }
                guard hasCue || hasKeys else { continue }
                throw PolyCoreError.invalidOperation("“\(scene.objects[id]?.name ?? "This object")” follows its keys in “\(clip.name)”, which its character plays by itself. Show “\(clip.name)” first, then do this there.")
            }
        }
    }

    /// Another strip that moves the object. Its keys and those of a drop would mix.
    private static func strip(moving id: ObjectID, in moment: Moment, besides props: ClipID, of scene: DocumentSnapshot) -> String? {
        guard let clip = moment.clipID.flatMap({ scene.clips[$0] }), let layers = clip.action?.layers, !layers.isEmpty else { return nil }
        for strip in layers.flatMap(\.strips) where strip.clipID != props && !strip.muted {
            guard let source = scene.clips[strip.clipID] else { continue }
            if source.tracks.contains(where: { $0.target.isTransformChannel && $0.target.objectID == id && !$0.keyframes.isEmpty }) || strip.slot?.target == id { return source.name }
        }
        return nil
    }

    static func influence(of constraint: ObjectConstraint, on id: ObjectID, _ pose: EvaluatedPose?) -> Double {
        let path = AnimatedPath(id.rawValue, .constraintInfluence, element: constraint.id)
        return pose?.propertyValues[path] ?? constraint.influence
    }

    private static func held(_ shown: Shown, _ id: ObjectID) -> [ObjectConstraint] {
        shown.scene.objects[id]?.constraints.filter { $0.enabled && $0.kind.attachment != nil && influence(of: $0, on: id, shown.pose) > 0 } ?? []
    }

    /// Ends the holds of one object at a tick.
    private static func release(_ change: inout BoneAttachmentChange, _ index: Int, held: [ObjectConstraint], clip: AnimationClip, tick: Int64) throws {
        let id = change.placements[index].objectID
        for constraint in held {
            let path = AnimatedPath(id.rawValue, .constraintInfluence, element: constraint.id)
            let end = Keyframe(tick: tick, value: .scalar(0), interpolation: .step)
            if let at = change.influence.firstIndex(where: { $0.clipID == clip.id && $0.target == path }) {
                var curve = change.influence[at]
                guard curve.channel?.modifiers.isEmpty != false, curve.extrapolation == .constant else {
                    throw PolyCoreError.invalidOperation("The influence of “\(constraint.name)” repeats or has modifiers. Remove those first.")
                }
                // What came after belonged to this hold.
                curve.keys.removeAll { $0.tick >= tick }
                if let last = curve.keys.indices.last { curve.keys[last].interpolation = .step }
                curve.keys.append(end)
                curve.channel?.prune(to: curve.keys)
                change.influence[at] = curve
            } else {
                var keys = [end]
                if clip.startTick < tick { keys.insert(Keyframe(tick: clip.startTick, value: .scalar(constraint.influence), interpolation: .step), at: 0) }
                change.influence.append(PropertyCurve(clipID: clip.id, target: path, keys: keys))
            }
        }
    }

    /// The next tick at which another bone takes the object.
    private static func nextHold(of id: ObjectID, after tick: Int64, clip: ClipID, in change: BoneAttachmentChange) -> Int64? {
        let holds = Set(change.placements.first { $0.objectID == id }?.constraints.filter { $0.enabled && $0.kind.attachment != nil }.map(\.id) ?? [])
        return change.influence.filter { $0.clipID == clip && $0.target.owner == id.rawValue && $0.target.element.map(holds.contains) == true }
            .flatMap(\.keys).filter { $0.tick > tick && $0.value != .scalar(0) }.map(\.tick).min()
    }

    private static func movesByProperties(_ id: ObjectID, in scene: DocumentSnapshot) -> Bool {
        let channels: Set<AnimatedChannel> = [.locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ]
        func moves(_ path: AnimatedPath) -> Bool { path.owner == id.rawValue && channels.contains(path.channel) }
        return scene.propertyAnimation.map { $0.curves.contains { moves($0.target) } || $0.drivers.contains { moves($0.target) } } ?? false
    }

    /// The object's own track with the new place from `tick` on. What plays before that is the same as it was.
    private static func cut(_ old: AnimationTrack?, _ target: TrackTarget, still: Transform, place: Transform, clip: AnimationClip, tick: Int64,
                            channel: ActionChannel?) -> AnimationTrack {
        func value(_ t: Transform) -> KeyframeValue {
            switch target {
            case .objectTranslation: .vec3(t.translation)
            case .objectRotation: .quat(t.rotation)
            default: .vec3(t.scale)
            }
        }
        let drop = Keyframe(tick: tick, value: value(place), interpolation: .step)
        guard var track = old, !track.keyframes.isEmpty else {
            var keys = [drop]
            if clip.startTick < tick { keys.insert(Keyframe(tick: clip.startTick, value: value(still), interpolation: .step), at: 0) }
            return AnimationTrack(target: target, keyframes: keys)
        }
        func sample(_ at: Int64) -> KeyframeValue {
            switch target {
            case .objectRotation: .quat(AnimationEvaluator.sampleQuaternion(track: bare, at: at, defaultValue: still.rotation, channel: segment))
            case .objectTranslation: .vec3(AnimationEvaluator.sampleVec3(track: bare, at: at, defaultValue: still.translation, channel: segment))
            default: .vec3(AnimationEvaluator.sampleVec3(track: bare, at: at, defaultValue: still.scale, channel: segment))
            }
        }
        // Modifiers and repeats act on top of the keys, so the keys themselves are sampled without them.
        var bare = track, segment = channel
        bare.extrapolation = .constant
        segment?.modifiers = []
        let keys = track.keyframes.sorted { $0.tick < $1.tick }
        var before = keys.filter { $0.tick < tick }, added = [Keyframe]()
        if let first = keys.first, before.isEmpty, clip.startTick < tick, first.tick > tick {
            // Until its first key the object stood at that key's place.
            before = [Keyframe(tick: clip.startTick, value: first.value, interpolation: .step)]
        } else if let last = before.last, let next = keys.first(where: { $0.tick >= tick }), last.interpolation != .step, last.tick < tick - 1 {
            let isShaped = channel?.eases?.contains { $0.keyID == last.id } == true || channel?.handles.contains { $0.keyID == last.id || $0.keyID == next.id } == true
            if isShaped {
                var frame = Int(clip.frame(atTick: last.tick).rounded(.down)) + 1
                while clip.tick(atFrame: frame) < tick - 1 {
                    let at = clip.tick(atFrame: frame)
                    if at > last.tick { added.append(Keyframe(tick: at, value: sample(at), interpolation: .linear)) }
                    frame += 1
                }
                added.append(Keyframe(tick: tick - 1, value: sample(tick - 1), interpolation: .step))
            } else {
                var end = Keyframe(tick: tick - 1, value: sample(tick - 1), interpolation: .step)
                if last.interpolation == .cubicHermite, case .vec3(let a) = last.value, case .vec3(let b) = next.value {
                    let span = TimeClock.ticksToSeconds(next.tick - last.tick), u = TimeClock.ticksToSeconds(tick - 1 - last.tick) / span
                    end.inTangent = (0..<3).map { axis in
                        let m0 = last.outTangent.map { $0.indices.contains(axis) ? $0[axis] : 0 } ?? 0, m1 = next.inTangent.map { $0.indices.contains(axis) ? $0[axis] : 0 } ?? 0
                        return (6 * u * u - 6 * u) * (a[axis] - b[axis]) / span + (3 * u * u - 4 * u + 1) * m0 + (3 * u * u - 2 * u) * m1
                    }
                }
                added = [end]
            }
        } else if let at = before.indices.last {
            before[at].interpolation = .step
        }
        track.keyframes = before + added + [drop] + keys.filter { $0.tick > tick }
        return track
    }
}
