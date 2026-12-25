import Foundation
import PolyCore
import simd

public extension MotionKeys {
    /// Works out the keys and checks them on a copy, frame by frame. It never changes the document and stops when its task is cancelled.
    /// - Parameter progress: From 0 to 1, on the calling thread.
    static func make(_ chosen: Set<Source>, in scene: DocumentSnapshot, options: Options = .init(),
                     progress: (Double) -> Void = { _ in }) throws -> Result {
        guard !scene.isReadOnly else { throw PolyCoreError.readOnlyDocument }
        guard !chosen.isEmpty else { throw Refusal("Nothing moves the chosen objects except their own keys. Choose an object with a constraint, a driver, a bone attachment or physics.") }
        if let tolerance = options.tolerance, !(tolerance.isFinite && tolerance >= 1e-5) {
            throw Refusal("Choose a distance of at least 0.01 mm, or a key on every frame.")
        }
        var maker = try MotionKeyMaker(chosen, scene: scene, options: options)
        return try maker.run(progress)
    }
}

/// The scene as the canvas shows it at one tick: objects, solved bones and shapes.
private struct MotionLook {
    let pose: EvaluatedPose
    let worlds: [ObjectID: simd_double4x4]
    let rigs: [SkeletonID: EvaluatedSkeleton]
    let weights: [ShapeKeyID: Double]

    init(_ scene: DocumentSnapshot, _ clipID: ClipID?, _ tick: Int64) throws {
        try Task.checkCancellation()
        let shown = try BoneAttachmentMotion.Shown(scene, clipID: clipID, tick: tick)
        var rigs = [SkeletonID: EvaluatedSkeleton](), weights = [ShapeKeyID: Double]()
        for id in scene.skeletons.keys { rigs[id] = try shown.skeleton(id) }
        for object in scene.objects.values {
            guard let data = object.kind.meshData, !data.shapeKeys.isEmpty else { continue }
            let rig = data.skinBinding?.skeletonID
            let values = SkinningEvaluator.drivenWeights(shapeKeys: data.shapeKeys, skeleton: rig.flatMap { scene.skeletons[$0] },
                                                         evaluated: rig.flatMap { rigs[$0] }, pose: shown.pose)
            for (key, value) in zip(data.shapeKeys, values) { weights[key.id] = value }
        }
        (pose, worlds, self.rigs, self.weights) = (shown.pose, shown.plan.matrices, rigs, weights)
    }
}

private struct MotionKeyMaker {
    /// An animation as it is shown before, and the one that gets the keys. They differ only for a physics result, which is read-only.
    struct Job {
        var shown: ClipID, written: ClipID
        var ticks: [Int64], frames: [Int]
        /// Positions in `ticks` where the sources count. The rest shows the object's own keys.
        var range: ClosedRange<Int>
    }

    /// One value that gets keys: a track, or a property that has no track.
    enum Channel: Hashable {
        case track(TrackTarget)
        case property(AnimatedPath)
    }

    struct Miss {
        /// Largest distance in metres, and the frame.
        var distance = 0.0, frame = 0
        /// Largest share of what is allowed. At most 1 is fine.
        var share = 0.0
        var worstFrame = 0, name = "", object: ObjectID?
    }

    /// How finely “the same” is measured when every frame has a key: a hundredth of a millimetre.
    static let exact = 1e-5
    static let maximumValues = 1_000_000

    let options: Options
    /// With every source at work.
    var before: DocumentSnapshot
    /// With the sources gone and the keys that are done so far.
    var after: DocumentSnapshot
    var commands = [DocumentCommand](), closing = [DocumentCommand](), notes = [String]()
    var jobs = [Job]()
    /// Objects whose constraints go. Their place in the world is what counts.
    var ruled = Set<ObjectID>(), rigs = Set<SkeletonID>(), solid = [ObjectID](), drivers = Set<AnimatedPath>(), blinks = Set<ObjectID>()
    var unchanged = [String]()
    let allowed: Double

    typealias Options = MotionKeys.Options
    typealias Refusal = MotionKeys.Refusal

    // MARK: - Preparation

    init(_ chosen: Set<MotionKeys.Source>, scene: DocumentSnapshot, options: Options) throws {
        self.options = options
        allowed = max(options.tolerance ?? 0, Self.exact)
        (before, after) = (scene, scene)
        for source in chosen {
            switch source {
            case .rules(let id):
                guard scene.objects[id] != nil else { throw PolyCoreError.objectNotFound(id) }
                ruled.insert(id)
            case .bones(let id):
                guard scene.skeletons[id] != nil else { throw Refusal("The figure of these bones is gone.") }
                rigs.insert(id)
            case .driver(let path):
                guard scene.propertyAnimation?.drivers.contains(where: { $0.target == path }) == true else { throw Refusal("One of the chosen drivers is gone.") }
                drivers.insert(path)
            case .blinking(let id):
                guard scene.objects[id]?.kind.meshData?.blinking != nil else { throw Refusal("This face does not blink by itself any more.") }
                blinks.insert(id)
            case .physics: solid = MotionKeys.bodies(in: scene)
            }
        }
        // A driver that stays would push the new keys aside.
        for driver in scene.propertyAnimation?.drivers ?? [] {
            let path = driver.target
            switch path.channel {
            case .locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ:
                if ruled.contains(ObjectID(rawValue: path.owner)) || solid.contains(ObjectID(rawValue: path.owner)) { drivers.insert(path) }
            case .jointX, .jointY, .jointZ: if rigs.contains(SkeletonID(rawValue: path.owner)) { drivers.insert(path) }
            default: break
            }
        }
        for id in ruled.union(solid).union(blinks).union(drivers.map { ObjectID(rawValue: $0.owner) }) where scene.effectiveLocked(objectID: id) {
            throw Refusal("‘\(scene.objects[id]?.name ?? "")’ is locked. Unlock it first.", alsoNeeds: nil)
        }
        let result = scene.physics?.result
        if chosen.contains(.physics) {
            guard result != nil, !solid.isEmpty else { throw Refusal("Physics has not moved anything yet. Run it first.") }
            guard PhysicsRun.status(of: scene) == .current else { throw Refusal("The physics result is out of date. Run physics again, then turn it into keys.") }
        }
        var main = options.clipID ?? scene.renderSettings.activeClipID ?? scene.clips.keys.min()
        if chosen.contains(.physics) { main = result?.clipID }
        if let main, scene.clips[main] == nil { throw PolyCoreError.clipNotFound(main) }
        if let main, main == result?.clipID, !chosen.contains(.physics) {
            throw Refusal("Physics made ‘\(scene.clips[main]?.name ?? "")’, and each run replaces it. Turn physics into keys too, or show another animation.")
        }

        if main == nil {
            let frames = options.frames ?? 0...47
            let clip = AnimationClip(name: "Motion", startFrame: frames.lowerBound, endFrame: frames.upperBound)
            main = clip.id
            var settings = scene.renderSettings
            settings.activeClipID = clip.id
            let command = DocumentCommand.batch(commands: [.createClip(clip: clip), .updateRenderSettings(settings)], label: "Motion")
            commands.append(command)
            before = try Self.apply(command, to: before)
            after = before
        }
        var pairs = [(ClipID, ClipID)]()
        if chosen.contains(.physics), let old = result?.clipID {
            let copy = try scene.editableCopyCommand(of: old)
            commands.append(copy.command)
            before = try Self.apply(copy.command, to: before)
            after = before
            pairs.append((old, copy.clip.id))
            main = old
        }
        let others = scene.clips.keys.filter { $0 != result?.clipID && $0 != main }.sorted()
        if options.otherClips { pairs += others.map { ($0, $0) } }
        if let main, main != result?.clipID { pairs.append((main, main)) }
        if result != nil, !chosen.contains(.physics) { notes.append("The physics result was made with the old rules. Run physics again to renew it.") }

        try switchOff(removing: options.afterwards == .remove, physics: chosen.contains(.physics))
        jobs = try pairs.map { try job(shown: $0.0, written: $0.1, frames: $0.0 == main ? options.frames : nil) }
        let depth = Self.depths(of: jobs.map(\.written), in: before)
        jobs.sort { (depth[$0.written] ?? 0, $0.written) < (depth[$1.written] ?? 0, $1.written) }
    }

    static func apply(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: SelectionState(), nextRevision: scene.revision + 1).get().snapshot
    }

    mutating func commit(_ command: DocumentCommand) throws {
        after = try Self.apply(command, to: after)
        commands.append(command)
    }

    private func job(shown: ClipID, written: ClipID, frames: ClosedRange<Int>?) throws -> Job {
        guard let clip = before.clips[shown] else { throw PolyCoreError.clipNotFound(shown) }
        guard clip.action?.tweakStripID == nil || clip.action?.layers.isEmpty == true else {
            throw Refusal("A strip of ‘\(clip.name)’ is open for editing. Close it first.")
        }
        let last = max(clip.terminalKeyFrame ?? clip.endFrame, clip.endFrame)
        let count = Int128(last) - Int128(clip.startFrame) + 1
        let things = before.objects.values.reduce(before.objects.count) { $0 + ($1.kind.meshData?.shapeKeys.count ?? 0) }
            + before.skeletons.values.reduce(0) { $0 + $1.joints.count } + (before.propertyAnimation.map { $0.curves.count + $0.drivers.count } ?? 0)
        guard count > 0, count * Int128(max(1, things)) <= Int128(Self.maximumValues) else {
            throw Refusal("‘\(clip.name)’ is too long for a scene of this size. Shorten it, or work on a part of the scene in a project of its own.")
        }
        let all = Array(clip.startFrame...last)
        var range = 0...(all.count - 1)
        if let frames {
            guard let first = all.firstIndex(of: frames.lowerBound), let end = all.firstIndex(of: frames.upperBound) else {
                throw Refusal("‘\(clip.name)’ runs from frame \(clip.startFrame) to \(last). Choose frames between them.")
            }
            range = first...end
        }
        return Job(shown: shown, written: written, ticks: all.map(clip.tick(atFrame:)), frames: all, range: range)
    }

    /// Animations that others play, in strips or as the own motion of a figure, come first.
    private static func depths(of ids: [ClipID], in scene: DocumentSnapshot) -> [ClipID: Int] {
        var depth = [ClipID: Int]()
        for _ in 0..<max(1, ids.count) {
            var changed = false
            for id in ids {
                guard let clip = scene.clips[id] else { continue }
                let parts = (clip.action?.layers.flatMap { $0.strips.map(\.clipID) } ?? []) + scene.companions(of: clip).map(\.clip.id)
                let own = parts.filter { $0 != id }.map { (depth[$0] ?? 0) + 1 }.max() ?? 0
                if own > depth[id] ?? 0, own <= ids.count { (depth[id], changed) = (own, true) }
            }
            if !changed { break }
        }
        return depth
    }

    /// Takes the sources away. What is seen without an animation stays where it is.
    private mutating func switchOff(removing: Bool, physics: Bool) throws {
        let still = try MotionLook(before, nil, 0)
        var gone = Set<UUID>()
        for id in ruled { gone.formUnion(before.objects[id]?.constraints.map(\.id) ?? []) }
        if var animation = before.propertyAnimation {
            let old = animation
            animation.drivers.removeAll { drivers.contains($0.target) || removing && $0.target.channel == .constraintInfluence && $0.target.element.map(gone.contains) == true }
            if removing { animation.curves.removeAll { $0.target.channel == .constraintInfluence && $0.target.element.map(gone.contains) == true } }
            if animation != old { try commit(.setPropertyAnimation(animation)) }
        }
        var places = [ObjectID: Transform]()
        for id in ruled.sorted() {
            guard let object = before.objects[id] else { continue }
            for rule in object.constraints where removing || rule.enabled {
                var rule = rule
                rule.enabled = false
                try commit(removing ? .removeConstraint(objectID: id, constraintID: rule.id) : .updateConstraint(objectID: id, constraint: rule))
            }
        }
        for id in ruled.union(drivers.filter { Self.isPlace($0.channel) }.map { ObjectID(rawValue: $0.owner) }) {
            guard let object = before.objects[id] else { continue }
            let place = try local(id, still, in: before)
            if Self.differ(.vec3(place.translation), .vec3(object.transform.translation)) || Self.differ(.vec3(place.scale), .vec3(object.transform.scale))
                || Self.differ(.quat(place.rotation), .quat(object.transform.rotation)) { places[id] = place }
        }
        if !places.isEmpty { try commit(.transformObjects(transforms: places, label: "Motion Keys")) }
        for id in rigs.sorted() {
            guard var rig = before.skeletons[id] else { continue }
            for joint in rig.joints {
                let now = try local(joint, of: id, still, in: before), old = rig.poseOverrides[joint.id] ?? joint.restLocalTransform
                if Self.differ(.vec3(now.translation), .vec3(old.translation)) || Self.differ(.quat(now.rotation), .quat(old.rotation))
                    || Self.differ(.vec3(now.scale), .vec3(old.scale)) { rig.poseOverrides[joint.id] = now }
            }
            if removing {
                rig.ikConstraints = []
                rig.rigAuthoring?.relations = nil
                rig.rigAuthoring?.constraints = []
            } else {
                for i in rig.ikConstraints.indices { rig.ikConstraints[i].weight = 0 }
                for i in (rig.rigAuthoring?.relations ?? []).indices { rig.rigAuthoring?.relations?[i].enabled = false }
                for i in (rig.rigAuthoring?.constraints ?? []).indices { rig.rigAuthoring?.constraints[i].influence = 0 }
            }
            try commit(.updateSkeleton(skeleton: rig))
        }
        for id in blinks.sorted() { try commit(.setBlinking(objectID: id, blinking: nil)) }
        guard physics, let result = before.physics?.result, let shown = before.clips[result.clipID] else { return }
        // Cloth and soft bodies move point by point, which keys cannot hold. They stay with physics, and the solid objects push them.
        let soft = before.objects.values.filter { $0.physics.map { $0.isEnabled && $0.isDeformable } == true }.map { "‘\($0.name)’" }.sorted()
        var settings = [ObjectID: ObjectPhysics?]()
        for id in solid {
            guard var own = before.objects[id]?.physics else { continue }
            if soft.isEmpty { own.isEnabled = false } else { own.kind = .obstacle }
            settings[id] = .some(removing && soft.isEmpty ? nil : own)
        }
        let copy = before.clips.keys.first { before.renderSettings.activeClipID == $0 }
        try commit(.setObjectPhysics(settings: settings))
        if soft.isEmpty {
            closing.append(.setPhysicsResult(nil))
            if let copy { closing.append(.updateClipRange(clipID: copy, fps: nil, startFrame: nil, endFrame: nil, terminalKeyFrame: nil, name: shown.name)) }
        } else {
            closing.append(.setPhysicsResult(PhysicsBake(clip: shown, sourceClipID: copy, inputs: "", motions: before.meshMotions)))
            notes.append("\(MotionKeys.list(soft)) \(soft.count == 1 ? "stays" : "stay") with physics, because cloth and soft bodies move point by point. The solid objects now follow their keys and still push \(soft.count == 1 ? "it" : "them").")
        }
    }

    // MARK: - Values

    static func isPlace(_ channel: AnimatedChannel) -> Bool {
        switch channel {
        case .locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ: true
        default: false
        }
    }

    /// Below this, two values are the same.
    static func differ(_ a: KeyframeValue, _ b: KeyframeValue) -> Bool {
        switch (a, b) {
        case (.scalar(let a), .scalar(let b)): abs(a - b) > 1e-7 * max(1, abs(a))
        case (.vec3(let a), .vec3(let b)): simd_distance(a, b) > 1e-7 * max(1, simd_length(a) * 1e-3)
        case (.quat(let a), .quat(let b)): a.angularDistanceRadians(to: b) > 2e-7
        default: true
        }
    }

    /// The object's own transform, as keys have to give it. With its rules gone, that is all that is left to place it.
    func local(_ id: ObjectID, _ look: MotionLook, in scene: DocumentSnapshot) throws -> Transform {
        guard let object = scene.objects[id] else { throw PolyCoreError.objectNotFound(id) }
        guard ruled.contains(id), let world = look.worlds[id] else { return look.pose.objectTransforms[id] ?? object.transform }
        let parent = object.parentID.flatMap { look.worlds[$0] } ?? scene.placementTransform(for: object.collectionID)?.matrix ?? matrix_identity_double4x4
        do { return try BoneAttachmentMotion.transform(parent.inverse * world).value } catch {
            throw Refusal("‘\(object.name)’ is squashed flat or slanted, which keys cannot hold. Give what it follows an even size.")
        }
    }

    func local(_ joint: JointNode, of id: SkeletonID, _ look: MotionLook, in scene: DocumentSnapshot) throws -> Transform {
        guard rigs.contains(id), let rig = look.rigs[id], let world = rig.jointWorldMatrices[joint.id] else {
            let rest = scene.skeletons[id]?.poseOverrides[joint.id] ?? joint.restLocalTransform
            return Transform(translation: look.pose.jointTranslations[joint.id] ?? rest.translation, rotation: look.pose.jointRotations[joint.id] ?? rest.rotation,
                             scale: look.pose.jointScales[joint.id] ?? rest.scale)
        }
        let parent = joint.parentJointID.flatMap { rig.jointWorldMatrices[$0] } ?? rig.place ?? matrix_identity_double4x4
        do { return try BoneAttachmentMotion.transform(parent.inverse * world).value } catch {
            throw Refusal("The bone ‘\(joint.name)’ is squashed flat, which keys cannot hold.")
        }
    }

    /// Every value that the sources may have changed, in an order that is always the same.
    func channels(takingOver parts: [Companion]) -> [Channel] {
        var targets = [TrackTarget](), seen = Set<TrackTarget>(), properties = [Channel]()
        func add(_ target: TrackTarget) { if seen.insert(target).inserted { targets.append(target) } }
        for id in ruled.union(parts.flatMap(\.things)).sorted() {
            add(.objectTranslation(id)); add(.objectRotation(id)); add(.objectScale(id))
        }
        for id in solid { add(.objectTranslation(id)); add(.objectRotation(id)) }
        for id in rigs.union(parts.map(\.rig)).sorted() {
            for joint in before.skeletons[id]?.joints ?? [] {
                add(.jointTranslation(id, joint.id)); add(.jointRotation(id, joint.id)); add(.jointScale(id, joint.id))
            }
        }
        for part in parts {
            guard let id = part.figure else { continue }
            for key in before.objects[id]?.kind.meshData?.shapeKeys ?? [] { add(.shapeKeyWeight(id, key.id)) }
        }
        for id in blinks.sorted() { for key in before.objects[id]?.kind.meshData?.blinking?.keys ?? [] { add(.shapeKeyWeight(id, key)) } }
        for path in drivers.sorted(by: { $0.description < $1.description }) {
            let id = ObjectID(rawValue: path.owner)
            switch path.channel {
            case .locationX, .locationY, .locationZ: add(.objectTranslation(id))
            case .scaleX, .scaleY, .scaleZ: add(.objectScale(id))
            case .jointX, .jointY, .jointZ: if let bone = path.element { add(.jointTranslation(SkeletonID(rawValue: path.owner), JointID(rawValue: bone))) }
            case .shapeWeight: if let key = path.element { add(.shapeKeyWeight(id, ShapeKeyID(rawValue: key))) }
            default: properties.append(.property(path))
            }
        }
        return targets.map(Channel.track) + properties
    }

    /// The values of all channels at one moment. Places are worked out once for their three channels.
    func values(_ channels: [Channel], _ look: MotionLook, in scene: DocumentSnapshot) throws -> [KeyframeValue] {
        var places = [ObjectID: Transform](), bones = [JointID: Transform]()
        func place(_ id: ObjectID) throws -> Transform {
            if let known = places[id] { return known }
            let value = try local(id, look, in: scene)
            places[id] = value
            return value
        }
        var joints = [SkeletonID: [JointID: JointNode]]()
        func bone(_ rig: SkeletonID, _ id: JointID) throws -> Transform {
            if let known = bones[id] { return known }
            if joints[rig] == nil { joints[rig] = Dictionary((scene.skeletons[rig]?.joints ?? []).map { ($0.id, $0) }) { a, _ in a } }
            guard let joint = joints[rig]?[id] else { throw Refusal("A bone that a driver moves is gone.") }
            let value = try local(joint, of: rig, look, in: scene)
            bones[id] = value
            return value
        }
        return try channels.map { channel in
            switch channel {
            case .track(.objectTranslation(let id)): return .vec3(try place(id).translation)
            case .track(.objectRotation(let id)): return .quat(try place(id).rotation)
            case .track(.objectScale(let id)): return .vec3(try place(id).scale)
            case .track(.jointTranslation(let rig, let id)): return .vec3(try bone(rig, id).translation)
            case .track(.jointRotation(let rig, let id)): return .quat(try bone(rig, id).rotation)
            case .track(.jointScale(let rig, let id)): return .vec3(try bone(rig, id).scale)
            case .track(.shapeKeyWeight(let object, let id)):
                // Face sliders add their part again when the keys play.
                let data = scene.objects[object]?.kind.meshData, key = data?.shapeKeys.first { $0.id == id }
                let own = look.pose.ownShapeWeights[id] ?? look.pose.shapeKeyWeights[id] ?? key?.weight ?? 0
                guard blinks.contains(object), let key, data?.blinking?.keys.contains(id) == true else { return .scalar(own) }
                return .scalar(key.limited(own + look.pose.blinkAmount(of: object, in: scene) * key.range.upperBound))
            case .track(.lightIntensity(let id)): return .scalar(look.pose.lightIntensities[id] ?? 0)
            case .track(.cameraFocalLength(let id)): return .scalar(look.pose.cameraFocalLengths[id] ?? 0)
            case .property(let path):
                return .scalar(try look.pose.propertyValues[path] ?? path.defaultValue(in: scene, custom: scene.propertyAnimation?.custom ?? []))
            }
        }
    }

    // MARK: - Work

    mutating func run(_ progress: (Double) -> Void) throws -> MotionKeys.Result {
        var reports = [MotionKeys.ClipReport]()
        let total = Double(max(1, jobs.reduce(0) { $0 + $1.ticks.count }))
        var done = 0.0
        for job in jobs {
            let share = Double(job.ticks.count) / total, start = done
            if let report = try keys(for: job, { progress(min(1, start + share * $0)) }) { reports.append(report) }
            else if let name = before.clips[job.written]?.name { unchanged.append(name) }
            done += share
            progress(min(1, done))
        }
        if !options.otherClips {
            let main = Set(jobs.map(\.written))
            let names = before.clips.values.filter { !main.contains($0.id) && $0.id != before.physics?.result?.clipID }.map { "‘\($0.name)’" }.sorted()
            if !names.isEmpty { notes.append("\(MotionKeys.list(names)) got no keys and may move differently now.") }
        }
        if !blinks.isEmpty { notes.append("The eyes now close by keys. Blinking by itself is off, so that they do not blink twice.") }
        if reports.isEmpty { notes.append("Everything already looked the same without them, so no keys were needed.") }
        if options.tolerance != nil, !reports.isEmpty, reports.allSatisfy({ $0.keys == $0.sampled }) {
            notes.append("Nothing could be thinned out: with fewer keys it would be further off. Allow more to get fewer keys.")
        }
        if let frames = options.frames { notes.append("Outside frames \(frames.lowerBound) to \(frames.upperBound), only the objects' own keys play.") }
        for command in closing { try commit(command) }
        if !drivers.isEmpty {
            notes.append(drivers.count == 1 ? "The driver goes, because keys take its place. Undo brings it back."
                                            : "\(drivers.count) drivers go, because keys take their place. Undo brings them back.")
        }
        return .init(command: .batch(commands: commands, label: "Turn Motion into Keys"), clips: reports, driversRemoved: drivers.count, notes: notes)
    }

    /// Writes the keys of one animation into `after`. Nil when it looks the same without any.
    private mutating func keys(for job: Job, _ progress: (Double) -> Void) throws -> MotionKeys.ClipReport? {
        let count = job.ticks.count
        var looks = [MotionLook](), bare = [MotionLook]()
        for (i, tick) in job.ticks.enumerated() {
            looks.append(try MotionLook(before, job.shown, tick))
            bare.append(try MotionLook(after, job.written, tick))
            if i % 8 == 0 { progress(0.5 * Double(i) / Double(count)) }
        }
        let measure = MotionMeasure(before, looks[0], allowed: allowed, exact: options.tolerance == nil)
        let isBody = job.shown != job.written
        var miss = Miss()
        for i in job.range { measure.compare(looks[i], bare[i], frame: job.frames[i], after: after, into: &miss) }
        guard miss.share > 1 || isBody else { return nil }

        // Outside the chosen frames, the target is what plays without the sources.
        func wanted(_ i: Int) -> MotionLook { job.range.contains(i) ? looks[i] : bare[i] }
        var channels = channels(takingOver: [])
        var goal = [[KeyframeValue]](), now = [[KeyframeValue]]()
        for i in 0..<count {
            goal.append(try values(channels, wanted(i), in: job.range.contains(i) ? before : after))
            now.append(try values(channels, bare[i], in: after))
        }
        func needed() -> [Int] {
            channels.indices.filter { c in
                if isBody, case .track(let target) = channels[c], target.isTransformChannel, solid.contains(target.objectID) { return true }
                return (0..<count).contains { Self.differ(goal[$0][c], now[$0][c]) }
            }
        }
        var picked = needed()
        // A figure that plays its own animation beside this one stops doing so once its bones have keys here. Then all of it needs keys.
        if let clip = after.clips[job.written] {
            let parts = Companion.all(beside: clip, in: after).map(\.part).filter { part in
                picked.contains { if case .track(let target) = channels[$0] { Self.isBone(target, of: part.rig) } else { false } }
            }
            if !parts.isEmpty {
                var alone = after
                for part in parts { alone.skeletons[part.rig]?.carrier?.clipID = nil }
                channels = self.channels(takingOver: parts)
                (goal, now) = ([], [])
                for i in 0..<count {
                    goal.append(try values(channels, wanted(i), in: job.range.contains(i) ? before : after))
                    now.append(try values(channels, try MotionLook(alone, job.written, job.ticks[i]), in: alone))
                }
                picked = needed()
            }
        }
        guard !picked.isEmpty else { throw refusal(miss, job) }

        var lines = [Line]()
        for c in picked {
            var line = Line(channel: channels[c], values: goal.map { $0[c] }, limit: measure.limit(channels[c], looks))
            for i in 1..<max(1, count) {
                if case .quat(let q) = line.values[i], case .quat(let last) = line.values[i - 1] { line.values[i] = .quat(q.ensuredSignContinuity(relativeTo: last)) }
            }
            for edge in [job.range.lowerBound - 1, job.range.upperBound] where edge >= 0 && edge < count - 1 {
                line.cuts.insert(edge)
                if line.distance(edge, edge + 1) > line.limit { line.holds.insert(edge) }
            }
            lines.append(line)
        }
        try findJumps(&lines, job)

        // Playing the result back is the only proof. Where errors add up along a chain, the keys get closer until everything fits.
        let clean = after
        var factor = 1.0, round = 0
        while true {
            let every = options.tolerance == nil || round >= 10
            let kept = lines.map { $0.kept(every ? nil : factor) }
            after = clean
            let written = try write(lines, kept, job)
            var miss = Miss()
            for i in 0..<count {
                measure.compare(wanted(i), try MotionLook(after, job.written, job.ticks[i]), frame: job.frames[i], after: after, into: &miss)
                if i % 8 == 0 { progress(1 - 0.5 * pow(0.6, Double(round) + Double(i) / Double(count))) }
            }
            if miss.share <= 1 {
                commands += written
                return .init(clipID: job.written, name: before.clips[job.written]?.name ?? "", sampled: lines.count * count,
                             keys: kept.reduce(0) { $0 + $1.count }, error: miss.distance, frame: miss.frame)
            }
            if every { throw refusal(miss, job) }
            factor *= min(0.7, max(0.2, 0.8 / miss.share))
            round += 1
        }
    }

    static func isBone(_ target: TrackTarget, of rig: SkeletonID) -> Bool {
        switch target {
        case .jointTranslation(rig, _), .jointRotation(rig, _), .jointScale(rig, _): true
        default: false
        }
    }

    private func refusal(_ miss: Miss, _ job: Job) -> Refusal {
        Refusal("\(miss.name) would move differently at frame \(miss.worstFrame) of ‘\(before.clips[job.shown]?.name ?? "")’, because it depends on what you are turning into keys. Choose it too. Nothing was changed.",
                alsoNeeds: miss.object)
    }

    /// Letting go on cue, or a cut between two places: the value waits until the next frame instead of sliding there.
    private func findJumps(_ lines: inout [Line], _ job: Job) throws {
        var between = [Int: [KeyframeValue]]()
        let channels = lines.map(\.channel)
        for l in lines.indices {
            let line = lines[l]
            guard line.values.count > 1 else { continue }
            let steps = (0..<line.values.count - 1).map { line.distance($0, $0 + 1) }
            for i in steps.indices where job.range.contains(i) && job.range.contains(i + 1) && !line.holds.contains(i) {
                let around = max(i > 0 ? steps[i - 1] : 0, i + 1 < steps.count ? steps[i + 1] : 0)
                guard steps[i] > 4 * line.limit, steps[i] > 6 * around else { continue }
                if between[i] == nil { between[i] = try values(channels, MotionLook(before, job.shown, job.ticks[i + 1] - 1), in: before) }
                guard let last = between[i]?[l], Line.distance(last, line.values[i], line.channel) < 0.25 * steps[i] else { continue }
                lines[l].holds.insert(i)
                lines[l].cuts.insert(i)
            }
        }
    }

    // MARK: - Writing

    struct Line {
        var channel: Channel
        var values: [KeyframeValue]
        /// In the unit of the channel.
        var limit: Double
        /// Frames whose value stays until the next one, and frames where the keys start anew.
        var holds = Set<Int>(), cuts = Set<Int>()

        func distance(_ a: Int, _ b: Int) -> Double { Self.distance(values[a], values[b], channel) }

        static func distance(_ a: KeyframeValue, _ b: KeyframeValue, _ channel: Channel) -> Double {
            switch (a, b) {
            case (.scalar(let a), .scalar(let b)): return abs(a - b)
            case (.quat(let a), .quat(let b)): return a.angularDistanceRadians(to: b)
            case (.vec3(let a), .vec3(let b)):
                switch channel {
                case .track(.objectScale), .track(.jointScale): return simd_reduce_max(simd_abs(a - b) / simd_max(simd_abs(b), SIMD3(repeating: 1e-9)))
                default: return simd_distance(a, b)
                }
            default: return .infinity
            }
        }

        static func blend(_ a: KeyframeValue, _ b: KeyframeValue, _ t: Double) -> KeyframeValue {
            switch (a, b) {
            case (.scalar(let a), .scalar(let b)): .scalar(a + (b - a) * t)
            case (.vec3(let a), .vec3(let b)): .vec3(a + (b - a) * t)
            // The shortest way, as playback turns. A longer turn does not fit and gets a key in between.
            case (.quat(let a), .quat(let b)): .quat(.slerp(a, b, t: t))
            default: a
            }
        }

        /// The frames that keep a key. Nil keeps all.
        func kept(_ factor: Double?) -> [Int] {
            guard let factor else { return Array(values.indices) }
            var result = [Int](), first = 0
            for last in cuts.sorted() + [values.count - 1] where last >= first {
                let part = Array(values[first...last])
                result += PhysicsClipWriter.thinned(part.indices.map(Int64.init), part, limit: limit * factor, blend: Self.blend,
                                                    distance: { Self.distance($0, $1, channel) }).map { $0 + first }
                first = last + 1
            }
            return result
        }
    }

    /// Bones of hair and cloth that swing by themselves. Their keys stay marked as swing, so that they still follow every later change of the pose.
    private func swinging(_ lines: [Line], _ job: Job) -> Set<JointID> {
        let figures = Set(lines.compactMap { line -> SkeletonID? in
            if case .track(let target) = line.channel { CurveTarget.track(target).joint?.skeleton } else { nil }
        })
        return figures.reduce(into: Set<JointID>()) { all, id in
            var bones = before.swingingBones(of: id, clipID: job.shown)
            // Keys by hand can also be in the figure's own animation, which plays beside this one.
            if let own = before.skeletons[id]?.carrier?.clipID { bones.formIntersection(before.swingingBones(of: id, clipID: own)) }
            // What a rule did to such a bone would be lost with the next swing.
            if rigs.contains(id) { bones.subtract((before.skeletons[id]?.relations ?? []).filter(\.isActive).map(\.jointID)) }
            all.formUnion(bones)
        }
    }

    /// Commits the keys to `after` and returns the commands that did it.
    private mutating func write(_ lines: [Line], _ kept: [[Int]], _ job: Job) throws -> [DocumentCommand] {
        guard let clip = after.clips[job.written] else { throw PolyCoreError.clipNotFound(job.written) }
        let swinging = swinging(lines, job)
        var written = [DocumentCommand](), tracks = [AnimationTrack](), curves = [PropertyCurve](), covered = Set<AnimatedPath>()
        let layered = clip.action?.layers.isEmpty == false
        var top = AnimationClip(name: clip.name + " · Keys", fps: clip.fps, startFrame: clip.startFrame, endFrame: clip.endFrame, terminalKeyFrame: clip.terminalKeyFrame)
        if let rate = clip.action?.frameRate { top.action = ActionSettings(frameRate: rate) }
        let home = layered ? top.id : clip.id
        for (line, frames) in zip(lines, kept) {
            let keys = frames.map { Keyframe(tick: job.ticks[$0], value: line.values[$0], interpolation: line.holds.contains($0) ? .step : .linear) }
            switch line.channel {
            case .track(let target):
                // A track that is there already keeps its identity, which is part of the mark.
                let track = AnimationTrack(id: (layered ? nil : clip.tracks.first { $0.target == target }?.id) ?? TrackID(), target: target, keyframes: keys)
                tracks.append(CurveTarget.track(target).joint.map { swinging.contains($0.joint) } == true ? track.markedAsSwing() : track)
                covered.formUnion(Self.paths(target))
            case .property(let path):
                covered.insert(path)
                curves.append(PropertyCurve(clipID: home, target: path, keys: keys))
            }
        }
        func commit(_ command: DocumentCommand) throws {
            after = try Self.apply(command, to: after)
            written.append(command)
        }
        if layered {
            top.tracks = tracks
            try commit(.createClip(clip: top))
            var settings = clip.action!
            // The keys play at their own times, also beyond the ends, where they hold.
            var strip = ActionStrip(clip: top)
            let margin = 3600 * TimeClock.ticksPerSecond
            (strip.start, strip.end) = (job.ticks[0] - margin, job.ticks[job.ticks.count - 1] + margin)
            (strip.sourceStart, strip.sourceEnd) = (strip.start, strip.end)
            settings.layers.append(ActionLayer(name: "Motion Keys", solo: settings.layers.contains { $0.solo && !$0.muted }, strips: [strip]))
            try commit(.setAction(clipID: clip.id, settings: settings))
        } else if !tracks.isEmpty {
            try commit(.setMotionKeys(clipID: clip.id, tracks: tracks))
        }
        // Property curves play after the tracks, so an old one would win over the new keys.
        var animation = after.propertyAnimation ?? PropertyAnimation()
        animation.curves.removeAll { $0.clipID == clip.id && covered.contains($0.target) }
        animation.curves += curves
        if animation != after.propertyAnimation ?? PropertyAnimation() { try commit(.setPropertyAnimation(animation)) }
        return written
    }

    private static func paths(_ target: TrackTarget) -> [AnimatedPath] {
        switch target {
        case .objectTranslation(let id): [.locationX, .locationY, .locationZ].map { AnimatedPath(id.rawValue, $0) }
        case .objectScale(let id): [.scaleX, .scaleY, .scaleZ].map { AnimatedPath(id.rawValue, $0) }
        case .jointTranslation(let rig, let joint): [.jointX, .jointY, .jointZ].map { AnimatedPath(rig.rawValue, $0, element: joint.rawValue) }
        case .shapeKeyWeight(let id, let key): [AnimatedPath(id.rawValue, .shapeWeight, element: key.rawValue)]
        default: []
        }
    }
}

/// Measures how far two looks at the same frame are apart, and what that allows a single value to be off.
private struct MotionMeasure {
    let allowed: Double, exact: Bool
    private var corners = [(id: ObjectID, name: String, points: [SIMD3<Double>])]()
    private var children = [ObjectID: [ObjectID]]()
    private var reach = [ShapeKeyID: (length: Double, name: String, object: ObjectID)]()
    private var rigNames = [SkeletonID: String]()
    private var boneReach = [JointID: Double]()
    private var parents = [ObjectID: ObjectID]()

    init(_ scene: DocumentSnapshot, _ look: MotionLook, allowed: Double, exact: Bool) {
        (self.allowed, self.exact) = (allowed, exact)
        for id in scene.objects.keys.sorted() {
            guard let object = scene.objects[id] else { continue }
            var box = BoundingBox3d(min: SIMD3(repeating: -0.5), max: SIMD3(repeating: 0.5))
            if let mesh = object.kind.meshData.flatMap({ scene.meshes[$0.meshID] }), mesh.bounds.isValid { box = mesh.bounds }
            corners.append((id, object.name, (0..<8).map {
                SIMD3($0 & 1 == 0 ? box.min.x : box.max.x, $0 & 2 == 0 ? box.min.y : box.max.y, $0 & 4 == 0 ? box.min.z : box.max.z)
            }))
            if let parent = object.parentID { children[parent, default: []].append(id); parents[id] = parent }
            for key in object.kind.meshData?.shapeKeys ?? [] {
                reach[key.id] = (key.vertexDeltas.values.reduce(0) { max($0, simd_length($1)) }, key.name, id)
            }
        }
        for (id, rig) in scene.skeletons {
            rigNames[id] = rig.name
            let ends = Dictionary((look.rigs[id]?.bones ?? []).map { ($0.jointID, simd_distance($0.headWorld, $0.tailWorld)) }) { a, _ in a }
            let heads = look.rigs[id]?.jointWorldMatrices ?? [:]
            for i in ((try? rig.jointOrder()) ?? []).reversed() {
                let joint = rig.joints[i], own = max(boneReach[joint.id] ?? 0, ends[joint.id] ?? 0)
                boneReach[joint.id] = own
                guard let parent = joint.parentJointID, let a = heads[parent], let b = heads[joint.id] else { continue }
                boneReach[parent] = max(boneReach[parent] ?? 0, own + simd_distance(a.transformPoint(.zero), b.transformPoint(.zero)))
            }
        }
    }

    /// How much bigger the placement makes things, along its longest axis.
    private func size(_ m: simd_double4x4?) -> Double { m.map { m in (0..<3).map { simd_length(SIMD3(m[$0].x, m[$0].y, m[$0].z)) }.max() ?? 1 } ?? 1 }

    /// What one channel may be off, in its own unit, when nothing else is.
    func limit(_ channel: MotionKeyMaker.Channel, _ looks: [MotionLook]) -> Double {
        let some = stride(from: 0, to: looks.count, by: max(1, looks.count / 16)).map { looks[$0] }
        /// From the object's origin to its farthest point, or to that of anything below it.
        func radius(_ id: ObjectID) -> Double {
            var below = Set([id]), open = [id]
            while let next = open.popLast() { for child in children[next] ?? [] where below.insert(child).inserted { open.append(child) } }
            let points = corners.filter { below.contains($0.id) }
            return some.reduce(1e-6) { far, look in
                guard let origin = look.worlds[id]?.transformPoint(.zero) else { return far }
                return points.reduce(far) { far, thing in
                    guard let world = look.worlds[thing.id] else { return far }
                    return thing.points.reduce(far) { max($0, simd_distance(world.transformPoint($1), origin)) }
                }
            }
        }
        switch channel {
        case .track(.objectTranslation(let id)): return allowed / max(1e-6, some.map { look in size(parents[id].flatMap { look.worlds[$0] }) }.max() ?? 1)
        case .track(.objectRotation(let id)), .track(.objectScale(let id)): return allowed / radius(id)
        case .track(.jointTranslation(let rig, _)): return allowed / max(1e-6, some.map { size($0.rigs[rig]?.place) }.max() ?? 1)
        case .track(.jointRotation(_, let id)), .track(.jointScale(_, let id)): return allowed / max(1e-3, boneReach[id] ?? 1)
        case .track(.shapeKeyWeight(let object, let id)): return weightLimit(id, scale: some.map { size($0.worlds[object]) }.max() ?? 1)
        default: return exact ? 1e-6 : 1e-3
        }
    }

    private func weightLimit(_ id: ShapeKeyID, scale: Double) -> Double { min(0.01, allowed / max(1e-6, (reach[id]?.length ?? 1) * scale)) }

    func compare(_ a: MotionLook, _ b: MotionLook, frame: Int, after: DocumentSnapshot, into miss: inout MotionKeyMaker.Miss) {
        func note(_ share: Double, _ object: ObjectID?, _ name: @autoclosure () -> String) {
            guard !(share <= miss.share) else { return }
            (miss.share, miss.worstFrame, miss.object, miss.name) = (share.isNaN ? .infinity : share, frame, object, name())
        }
        func apart(_ distance: Double, _ object: ObjectID?, _ name: @autoclosure () -> String) {
            if distance > miss.distance { (miss.distance, miss.frame) = (distance, frame) }
            note(distance / allowed, object, name())
        }
        for thing in corners {
            guard let from = a.worlds[thing.id], let to = b.worlds[thing.id] else { continue }
            if from == to { continue }
            apart(thing.points.reduce(0) { max($0, simd_distance(from.transformPoint($1), to.transformPoint($1))) }, thing.id, "‘\(thing.name)’")
        }
        for (id, rig) in a.rigs {
            guard let other = b.rigs[id], rig.bones.count == other.bones.count else { note(.infinity, nil, "‘\(rigNames[id] ?? "")’"); continue }
            for (one, two) in zip(rig.bones, other.bones) {
                apart(max(simd_distance(one.headWorld, two.headWorld), simd_distance(one.tailWorld, two.tailWorld)), nil,
                      "The bone ‘\(one.name)’ of ‘\(rigNames[id] ?? "")’")
            }
        }
        for (id, weight) in a.weights {
            guard let known = reach[id], let other = b.weights[id], weight != other else { continue }
            let scale = size(a.worlds[known.object]), distance = abs(weight - other) * known.length * scale
            if distance > miss.distance { (miss.distance, miss.frame) = (distance, frame) }
            note(abs(weight - other) / weightLimit(id, scale: scale), known.object, "The shape ‘\(known.name)’")
        }
        // Brightness, materials, sliders and whatever else a driver or a curve sets.
        for (path, value) in a.pose.propertyValues where path.channel != .constraintInfluence && !MotionKeyMaker.isPlace(path.channel) {
            switch path.channel {
            case .jointX, .jointY, .jointZ, .shapeWeight: continue
            default: break
            }
            guard let other = b.pose.propertyValues[path] ?? (try? path.defaultValue(in: after, custom: after.propertyAnimation?.custom ?? [])) else { continue }
            note(abs(value - other) / ((exact ? 1e-6 : 1.01e-3) * max(1, abs(value))), ObjectID(rawValue: path.owner), MotionKeys.words(path, in: after))
        }
    }
}
