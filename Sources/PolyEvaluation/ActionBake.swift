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
    /// `inWorld` is for files that keep bones apart from the object that carries them.
    static func bakedAction(snapshot: DocumentSnapshot, clipID: ClipID, inWorld: Bool = false) throws -> AnimationClip {
        let snapshot = snapshot.withoutCompanions()
        guard let clip = snapshot.clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
        try snapshot.validateActions()
        let stop = clip.terminalKeyFrame ?? clip.endFrame
        let count = Int128(stop) - Int128(clip.startFrame) + 1
        guard count > 0, count <= 100_000 else {
            throw PolyCoreError.invalidAnimationParameter("Shorten the bake range to at most 100,000 frames.")
        }
        var baked = AnimationClip(name: clip.name + " · Baked", fps: clip.fps, startFrame: clip.startFrame,
                                  endFrame: clip.endFrame, terminalKeyFrame: clip.terminalKeyFrame)
        baked.setBlockHeels(snapshot.standing(clip.blockHeels ?? []))
        if let action = clip.action, action.frameRate != nil || !action.markers.isEmpty {
            baked.action = ActionSettings(frameRate: action.frameRate, markers: action.markers)
        }
        let requested = clip.actionTargets(in: snapshot)
        let objects = snapshot.objects.keys.sorted()
        let skeletons = snapshot.skeletons.keys.sorted().compactMap { snapshot.skeletons[$0] }
        var trackIndices = [TrackTarget: Int]()
        for frame in clip.startFrame...stop {
            let tick = clip.tick(atFrame: frame)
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
                    guard Int128(index + 1) * count <= 2_000_000 else {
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
                    if !known, frame > clip.startFrame, let index = trackIndices[size] {
                        let before = (clip.startFrame..<frame).map { Keyframe(tick: clip.tick(atFrame: $0), value: .vec3(rest)) }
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
