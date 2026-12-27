import Foundation
import PolyCore
import simd

public extension AnimationEvaluator {
    /// Sample the evaluated object path in world space with a fixed memory bound.
    static func motionPath(snapshot: DocumentSnapshot, clipID: ClipID, objectID: ObjectID,
                           strideFrames: Int = 1) throws -> [(frame: Int, position: SIMD3<Double>)] {
        guard let clip = snapshot.clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
        guard snapshot.objects[objectID] != nil else { throw PolyCoreError.objectNotFound(objectID) }
        guard (1...1_000_000).contains(strideFrames), clip.endFrame >= clip.startFrame,
              Int128(clip.endFrame) - Int128(clip.startFrame) < Int128(strideFrames) * 4096 else {
            throw PolyCoreError.invalidAnimationParameter("Choose a larger motion-path step (maximum 4096 samples).")
        }
        return try stride(from: clip.startFrame, through: clip.endFrame, by: strideFrames).map { frame in
            let result = evaluateWithDiagnostics(snapshot: snapshot, clipID: clipID, frame: frame)
            guard !result.hasErrors else {
                throw PolyCoreError.invalidAnimationParameter(result.diagnostics.map(\.message).joined(separator: " "))
            }
            let worlds = try evaluatedWorldMatrices(snapshot: snapshot, pose: result.pose)
            guard let point = worlds[objectID]?.columns.3 else { throw PolyCoreError.objectNotFound(objectID) }
            return (frame, SIMD3(point.x, point.y, point.z))
        }
    }

    /// Produce a fresh frame-sampled action, preserving all editable sources.
    /// On export, use it on a copy without the procedural rig and constraints.
    /// The flat motion format contains TRS, joints, shapes and optical channels.
    /// `inWorld` is for files that keep bones apart from the object that carries them. Such a sample says nothing about block heels, which only a scene can take off.
    static func bakedAction(snapshot: DocumentSnapshot, clipID: ClipID, inWorld: Bool = false, includeHalfFrames: Bool = false) throws -> AnimationClip {
        let snapshot = snapshot.withoutCompanions()
        var baked = try sampledAction(snapshot: snapshot, clipID: clipID, inWorld: inWorld, includeHalfFrames: includeHalfFrames && inWorld)
        if !inWorld { baked.setBlockHeels(try bakedHeels(on: baked, of: clipID, in: snapshot)) }
        return baked
    }

    /// What block heels added to each key of a sampled clip: how it differs from the same sample of the same scene on flat feet. So layers, their timing
    /// and their blending count as they are shown, and each new key owns what it has to give back.
    private static func bakedHeels(on baked: AnimationClip, of clipID: ClipID, in snapshot: DocumentSnapshot) throws -> [BlockHeel] {
        guard let clip = snapshot.clips[clipID] else { return [] }
        let played = [clipID] + (clip.action?.layers ?? []).flatMap(\.strips).map(\.clipID)
        let records = played.flatMap { snapshot.standing(snapshot.clips[$0]?.blockHeels ?? []) }
        var flat = snapshot, lowered = Set<SkeletonID>()
        for rig in Set(records.map(\.rig)).sorted() where lower(rig, in: &flat, clips: Set(played)) { lowered.insert(rig) }
        // Without its figure nothing can lower an armature, so what the clip says about it stays.
        var heels = snapshot.standing(clip.blockHeels ?? []).filter { !lowered.contains($0.rig) }
        guard !lowered.isEmpty else { return heels }
        let sampled = try sampledAction(snapshot: flat, clipID: clipID, inWorld: false)
        let high = Dictionary(baked.tracks.map { ($0.target, $0.keyframes) }) { a, _ in a }, low = Dictionary(sampled.tracks.map { ($0.target, $0.keyframes) }) { a, _ in a }
        func pairs(_ target: TrackTarget) -> [(Keyframe, Keyframe)] { zip(high[target] ?? [], low[target] ?? []).filter { $0.tick == $1.tick } }
        for id in lowered.sorted() {
            guard let rig = snapshot.skeletons[id], let rest = flat.skeletons[id] else { continue }
            let place = (snapshot.rigPlace(of: rig) ?? matrix_identity_double4x4).inverse, own = records.filter { $0.rig == id }
            for foot in Set(own.map(\.foot)).sorted() {
                // The goal that leads the foot now comes before one that did. A foot whose goal is gone still turns.
                let goals = own.filter { $0.foot == foot }.map(\.goal), leading = rig.ikConstraints.first { $0.endEffectorJointID == foot }?.targetObjectID
                guard let goal = goals.first(where: { $0 == leading }) ?? goals.first(where: { snapshot.objects[$0] != nil }) ?? goals.first,
                      let above = rig.joints.first(where: { $0.id == foot })?.restLocalTransform.rotation, let below = rest.joints.first(where: { $0.id == foot })?.restLocalTransform.rotation else { continue }
                let parent = snapshot.objects[goal]?.parentID.map { snapshot.worldMatrix(objectID: $0) } ?? matrix_identity_double4x4, tilt = below.inverse * above
                let ways: [BlockHeel.Shift] = pairs(.objectTranslation(goal)).compactMap { on, off in
                    guard case .vec3(let a) = on.value, case .vec3(let b) = off.value else { return nil }
                    let way = place.transformDirection(parent.transformDirection(a - b))
                    return .init(key: on.id, tick: on.tick, change: [way.x, way.y, way.z])
                }
                let turns: [BlockHeel.Shift] = pairs(.jointRotation(id, foot)).compactMap { on, off in
                    guard case .quat(let a) = on.value, case .quat(let b) = off.value, let q = (a * (b * tilt).inverse).normalized() else { return nil }
                    return .init(key: on.id, tick: on.tick, change: [q.x, q.y, q.z, q.w])
                }
                heels.append(BlockHeel(rig: id, foot: foot, goal: goal, ways: ways, turns: turns))
            }
        }
        return heels
    }

    /// Takes the heels off an armature, its goals and the keys of these clips. Meshes stay as they are, since nothing here looks at them.
    private static func lower(_ rig: SkeletonID, in scene: inout DocumentSnapshot, clips: Set<ClipID>) -> Bool {
        for id in scene.objectOrder {
            guard scene.objects[id]?.garment == nil, scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID == rig, let height = try? scene.heelHeight(of: id).height, height > 0,
                  case .batch(let commands, _)? = try? scene.heelHeightCommand(0, on: id), !commands.isEmpty else { continue }
            var keys = [ClipID: [TrackTarget: [KeyID: Keyframe]]]()
            for command in commands {
                switch command {
                case .updateSkeleton(let skeleton): scene.skeletons[skeleton.id] = skeleton
                case .transformObjects(let places, _): for (id, place) in places { scene.objects[id]?.transform = place }
                case .insertKeyframe(let clip, let target, let key, _) where clips.contains(clip): keys[clip, default: [:]][target, default: [:]][key.id] = key
                default: break
                }
            }
            for id in clips {
                guard var clip = scene.clips[id] else { continue }
                clip.setBlockHeels((clip.blockHeels ?? []).filter { $0.rig != rig })
                for t in clip.tracks.indices {
                    guard let changed = keys[id]?[clip.tracks[t].target] else { continue }
                    clip.tracks[t].keyframes = clip.tracks[t].keyframes.map { changed[$0.id] ?? $0 }
                }
                scene.clips[id] = clip
            }
            return true
        }
        return false
    }

    private static func sampledAction(snapshot: DocumentSnapshot, clipID: ClipID, inWorld: Bool, includeHalfFrames: Bool = false) throws -> AnimationClip {
        guard let clip = snapshot.clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
        try snapshot.validateActions()
        let stop = clip.terminalKeyFrame ?? clip.endFrame
        let count = Int128(stop) - Int128(clip.startFrame) + 1
        guard count > 0, count <= 100_000 else {
            throw PolyCoreError.invalidAnimationParameter("Shorten the bake range to at most 100,000 frames.")
        }
        var baked = AnimationClip(name: clip.name + " · Baked", fps: clip.fps, startFrame: clip.startFrame,
                                  endFrame: clip.endFrame, terminalKeyFrame: clip.terminalKeyFrame)
        if let action = clip.action, action.frameRate != nil || !action.markers.isEmpty {
            baked.action = ActionSettings(frameRate: action.frameRate, markers: action.markers)
        }
        let requested = clip.actionTargets(in: snapshot)
        let objects = snapshot.objects.keys.sorted()
        let skeletons = snapshot.skeletons.keys.sorted().compactMap { snapshot.skeletons[$0] }
        var trackIndices = [TrackTarget: Int]()
        // Dynamics can reverse between integer frames. Sample the entire solved
        // hierarchy together, preserving the original time base and endpoint.
        let rate = includeHalfFrames ? 2 : 1
        let samples = (Int(count) - 1) * rate + 1
        func sampleTick(_ index: Int) -> Int64 {
            let frame = clip.startFrame + index / rate
            let first = clip.tick(atFrame: frame)
            return index % rate == 0 ? first : first + (clip.tick(atFrame: frame + 1) - first) / 2
        }
        for sample in 0..<samples {
            try Task.checkCancellation()
            let frame = clip.startFrame + sample / rate
            let tick = sampleTick(sample)
            let result = evaluateWithDiagnostics(snapshot: snapshot, clipID: clipID, tick: tick)
            guard !result.hasErrors else {
                throw PolyCoreError.invalidAnimationParameter(result.diagnostics.map(\.message).joined(separator: " "))
            }
            let worlds = try evaluatedWorldMatrices(snapshot: snapshot, pose: result.pose)
            let pose = try SkinningEvaluator.bakingRig(snapshot: snapshot, pose: result.pose, objectWorldMatrices: worlds, inWorld: inWorld)
            func append(_ target: TrackTarget, _ value: KeyframeValue) throws {
                guard value.isFinite else { throw PolyCoreError.invalidAnimationParameter("Non-finite bake at frame \(frame).") }
                let index: Int
                if let previous = trackIndices[target] { index = previous }
                else {
                    index = baked.tracks.count
                    guard Int128(index + 1) * Int128(samples) <= 2_000_000 else {
                        throw PolyCoreError.invalidAnimationParameter("Bake exceeds two million keys. Shorten the frame range.")
                    }
                    trackIndices[target] = index
                    baked.tracks.append(AnimationTrack(target: target))
                }
                var current = value
                if case .quat(let q) = value, case .quat(let previous) = baked.tracks[index].keyframes.last?.value {
                    current = .quat(q.ensuredSignContinuity(relativeTo: previous))
                }
                baked.tracks[index].keyframes.append(Keyframe(tick: tick, value: current))
            }

            for id in objects {
                guard let object = snapshot.objects[id], let world = worlds[id] else {
                    throw PolyCoreError.objectNotFound(id)
                }
                let driven = pose.propertyValues.keys.contains { $0.owner == id.rawValue }
                let constrained = object.constraints.contains { constraint in
                    let path = AnimatedPath(id.rawValue, .constraintInfluence, element: constraint.id)
                    return constraint.enabled && (pose.propertyValues[path] ?? constraint.influence) > 0
                }
                if constrained || driven || requested.contains(.objectTranslation(id)) ||
                    requested.contains(.objectScale(id)) || requested.contains(.objectRotation(id)) {
                    let parent = object.parentID.flatMap { worlds[$0] } ?? matrix_identity_double4x4
                    let tr = constrained ? try Transform.reparent(worldMatrix: world, newParentWorld: parent)
                                         : pose.objectTransforms[id] ?? object.transform
                    try tr.validate()
                    try append(.objectTranslation(id), .vec3(tr.translation))
                    try append(.objectRotation(id), .quat(tr.rotation))
                    try append(.objectScale(id), .vec3(tr.scale))
                }
                if let value = pose.cameraFocalLengths[id], driven || requested.contains(.cameraFocalLength(id)) {
                    try append(.cameraFocalLength(id), .scalar(value))
                }
                if let value = pose.lightIntensities[id], driven || requested.contains(.lightIntensity(id)) {
                    try append(.lightIntensity(id), .scalar(value))
                }
                for shape in object.kind.meshData?.shapeKeys ?? [] {
                    if let weight = pose.shapeKeyWeights[shape.id] {
                        try append(.shapeKeyWeight(id, shape.id), .scalar(weight))
                    }
                }
            }
            for skeleton in skeletons {
                for joint in skeleton.joints {
                    if let rotation = pose.jointRotations[joint.id] {
                        try append(.jointRotation(skeleton.id, joint.id), .quat(rotation))
                    }
                    if let position = pose.jointTranslations[joint.id] {
                        try append(.jointTranslation(skeleton.id, joint.id), .vec3(position))
                    }
                    // The size track starts when a size first differs from rest, with rest on the frames before.
                    let size = TrackTarget.jointScale(skeleton.id, joint.id), rest = joint.restLocalTransform.scale
                    let known = trackIndices[size] != nil
                    guard known || pose.jointScales[joint.id] != nil else { continue }
                    try append(size, .vec3(pose.jointScales[joint.id] ?? rest))
                    if !known, sample > 0, let index = trackIndices[size] {
                        let before = (0..<sample).map { Keyframe(tick: sampleTick($0), value: .vec3(rest)) }
                        baked.tracks[index].keyframes.insert(contentsOf: before, at: 0)
                    }
                }
            }
        }
        if let invalid = validateClip(baked).first(where: { $0.severity == .error }) {
            throw PolyCoreError.invalidAnimationParameter(invalid.message)
        }
        return baked
    }
}
