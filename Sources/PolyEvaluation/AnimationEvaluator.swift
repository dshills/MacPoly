import Foundation
import simd
import PolyCore

// MARK: - Evaluated Pose (ANIM-01 / ANIM-02)

/// Immutable, deterministic pose evaluated at a single tick for a document snapshot.
public struct EvaluatedPose: Sendable, Equatable {
    public var objectTransforms: [ObjectID: Transform]
    public var lightIntensities: [ObjectID: Double]
    public var cameraFocalLengths: [ObjectID: Double]
    public var jointTranslations: [JointID: SIMD3<Double>]
    public var jointRotations: [JointID: Quatd]
    public var jointScales: [JointID: SIMD3<Double>] = [:]
    public var shapeKeyWeights: [ShapeKeyID: Double]
    public var propertyValues: [AnimatedPath: Double] = [:]
    /// Weights before the face sliders were added, for the keys that sliders move now.
    public internal(set) var ownShapeWeights: [ShapeKeyID: Double] = [:]
    public var evaluatedTick: Int64
    public var clipID: ClipID?

    public init(
        objectTransforms: [ObjectID: Transform] = [:],
        lightIntensities: [ObjectID: Double] = [:],
        cameraFocalLengths: [ObjectID: Double] = [:],
        jointTranslations: [JointID: SIMD3<Double>] = [:],
        jointRotations: [JointID: Quatd] = [:],
        shapeKeyWeights: [ShapeKeyID: Double] = [:],
        evaluatedTick: Int64 = 0,
        clipID: ClipID? = nil
    ) {
        self.objectTransforms = objectTransforms
        self.lightIntensities = lightIntensities
        self.cameraFocalLengths = cameraFocalLengths
        self.jointTranslations = jointTranslations
        self.jointRotations = jointRotations
        self.shapeKeyWeights = shapeKeyWeights
        self.evaluatedTick = evaluatedTick
        self.clipID = clipID
    }
}

/// Pose evaluation output paired with any validation or runtime diagnostics.
public struct AnimationEvaluationResult: Sendable {
    public let pose: EvaluatedPose
    public let diagnostics: [DiagnosticItem]

    public var hasErrors: Bool {
        diagnostics.contains { $0.severity == .error }
    }

    public init(pose: EvaluatedPose, diagnostics: [DiagnosticItem] = []) {
        self.pose = pose
        self.diagnostics = diagnostics
    }
}

// MARK: - Stateless Functional Animation Evaluator

/// Completely stateless, pure functional pose evaluator (`ANIM-01`, `ANIM-02`, `SCN-01`).
/// Evaluating any tick or frame always yields the exact same `EvaluatedPose`, independent of scrubbing order.
public struct AnimationEvaluator: Sendable {
    public init() {}

    // MARK: - Instance Forwarding API

    public func evaluate(
        snapshot: DocumentSnapshot,
        clipID: ClipID?,
        tick: Int64
    ) -> EvaluatedPose {
        Self.evaluate(snapshot: snapshot, clipID: clipID, tick: tick)
    }

    public func evaluate(
        snapshot: DocumentSnapshot,
        clipID: ClipID?,
        frame: Int
    ) -> EvaluatedPose {
        Self.evaluate(snapshot: snapshot, clipID: clipID, frame: frame)
    }

    public func evaluateWithDiagnostics(
        snapshot: DocumentSnapshot,
        clipID: ClipID?,
        tick: Int64
    ) -> AnimationEvaluationResult {
        Self.evaluateWithDiagnostics(snapshot: snapshot, clipID: clipID, tick: tick)
    }

    public func evaluateWithDiagnostics(
        snapshot: DocumentSnapshot,
        clipID: ClipID?,
        frame: Int
    ) -> AnimationEvaluationResult {
        Self.evaluateWithDiagnostics(snapshot: snapshot, clipID: clipID, frame: frame)
    }

    public func playbackTick(
        forElapsedSeconds elapsedSeconds: Double,
        clip: AnimationClip
    ) -> Int64 {
        Self.playbackTick(forElapsedSeconds: elapsedSeconds, clip: clip)
    }

    public func worldMatrices(
        snapshot: DocumentSnapshot,
        pose: EvaluatedPose
    ) -> [ObjectID: simd_double4x4] {
        Self.worldMatrices(snapshot: snapshot, pose: pose)
    }

    // MARK: - Core Pose Evaluation

    /// Evaluates the pose at `frame` using the active clip's frame rate (or 24 fps when no clip is specified).
    public static func evaluate(
        snapshot: DocumentSnapshot,
        clipID: ClipID?,
        frame: Int
    ) -> EvaluatedPose {
        let tick = clipID.flatMap { snapshot.clips[$0]?.tick(atFrame: frame) } ?? TimeClock.frameToTicks(frame: frame, fps: 24)
        return evaluate(snapshot: snapshot, clipID: clipID, tick: tick)
    }

    /// Evaluates the pose at an exact rational `tick`.
    public static func evaluate(
        snapshot: DocumentSnapshot,
        clipID: ClipID?,
        tick: Int64
    ) -> EvaluatedPose {
        evaluateWithDiagnostics(snapshot: snapshot, clipID: clipID, tick: tick).pose
    }

    /// Evaluates the pose at `frame` and returns any animation diagnostics (e.g. zero-crossing scale curves).
    public static func evaluateWithDiagnostics(
        snapshot: DocumentSnapshot,
        clipID: ClipID?,
        frame: Int
    ) -> AnimationEvaluationResult {
        let tick = clipID.flatMap { snapshot.clips[$0]?.tick(atFrame: frame) } ?? TimeClock.frameToTicks(frame: frame, fps: 24)
        return evaluateWithDiagnostics(snapshot: snapshot, clipID: clipID, tick: tick)
    }

    /// Evaluates the pose at `tick` and returns any animation diagnostics.
    public static func evaluateWithDiagnostics(
        snapshot: DocumentSnapshot,
        clipID: ClipID?,
        tick: Int64
    ) -> AnimationEvaluationResult {
        let result = sampledActions(snapshot: snapshot, clipID: clipID, tick: tick)
        return PropertyDriverEvaluator.applying(result, snapshot: snapshot)
    }

    private static func sampledActions(
        snapshot: DocumentSnapshot, clipID: ClipID?, tick: Int64
    ) -> AnimationEvaluationResult {
        var objectTransforms: [ObjectID: Transform] = [:]
        objectTransforms.reserveCapacity(snapshot.objects.count)
        var lightIntensities: [ObjectID: Double] = [:]
        var cameraFocalLengths: [ObjectID: Double] = [:]

        // 1. Seed all channels from authored rest values.
        for (oid, obj) in snapshot.objects {
            objectTransforms[oid] = obj.transform
            switch obj.kind {
            case .light(let lightData):
                lightIntensities[oid] = lightData.intensity
            case .camera(let cameraData):
                if case .perspective(let focalLengthMM) = cameraData.projection {
                    cameraFocalLengths[oid] = focalLengthMM
                }
            case .mesh, .empty:
                break
            }
        }

        guard let clipID else {
            return AnimationEvaluationResult(
                pose: EvaluatedPose(
                    objectTransforms: objectTransforms,
                    lightIntensities: lightIntensities,
                    cameraFocalLengths: cameraFocalLengths,
                    evaluatedTick: tick,
                    clipID: nil
                ),
                diagnostics: []
            )
        }

        guard let clip = snapshot.clips[clipID] else {
            let diag = DiagnosticItem(
                code: "ANIM_CLIP_NOT_FOUND",
                severity: .warning,
                message: "Animation clip \(clipID.uuidString) was not found; using rest pose.",
                targetEntity: clipID.uuidString,
                suggestedAction: "Select an existing animation clip or clear the active clip."
            )
            return AnimationEvaluationResult(
                pose: EvaluatedPose(
                    objectTransforms: objectTransforms,
                    lightIntensities: lightIntensities,
                    cameraFocalLengths: cameraFocalLengths,
                    evaluatedTick: tick,
                    clipID: clipID
                ),
                diagnostics: [diag]
            )
        }

        var diagnostics: [DiagnosticItem] = []
        var jointTranslations: [JointID: SIMD3<Double>] = [:]
        var jointRotations: [JointID: Quatd] = [:]
        var jointScales: [JointID: SIMD3<Double>] = [:]
        var shapeKeyWeights: [ShapeKeyID: Double] = [:]

        // Resolve strip timing once, then blend in authored order over the previous layer.
        // Figures that this clip leaves alone go on with their own.
        // Pre-index skeleton joints once per call to avoid O(T * J) linear scans across joint tracks.
        var jointsBySkeleton: [SkeletonID: [JointID: JointNode]] = [:]
        jointsBySkeleton.reserveCapacity(snapshot.skeletons.count)
        for (sid, skel) in snapshot.skeletons {
            var map: [JointID: JointNode] = [:]
            map.reserveCapacity(skel.joints.count)
            for j in skel.joints { map[j.id] = j }
            jointsBySkeleton[sid] = map
        }

        let samples = Companion.samples(of: clip, at: tick, in: snapshot)
        for (sample, part) in samples {
            guard let source = snapshot.clips[sample.clipID] else {
                diagnostics.append(DiagnosticItem(code: "ANIM_ACTION_MISSING", severity: .error,
                    message: "Missing action in '\(clip.name)'.", targetEntity: sample.clipID.uuidString))
                continue
            }
            var channelsByTrack: [TrackID: ActionChannel] = [:]
            if let actionChannels = source.action?.channels, !actionChannels.isEmpty {
                channelsByTrack.reserveCapacity(actionChannels.count)
                for ch in actionChannels where channelsByTrack[ch.trackID] == nil {
                    channelsByTrack[ch.trackID] = ch
                }
            }
            for track in source.tracks {
                guard !track.keyframes.isEmpty else { continue }
                let sortedKeys = ensureSortedKeyframes(track.keyframes)
                let channel = channelsByTrack[track.id]
                let target: TrackTarget
                if let slot = sample.slot {
                    guard let remapped = slot.remap(track.target) else { continue }
                    target = remapped
                } else { target = track.target }
                if let part, !part.contains(target) { continue }
                switch target {
                case .objectTranslation(let oid):
                    guard let object = snapshot.objects[oid] else { continue }
                    let rest = objectTransforms[oid]?.translation ?? object.transform.translation
                    let sampled = sample.blend(sampleVec3(
                        keyframes: sortedKeys,
                        at: sample.tick,
                        defaultValue: rest,
                        trackID: track.id,
                        diagnostics: &diagnostics, channel: channel, extrapolation: track.extrapolation
                    ), over: rest)
                    if !sampled.isFinite {
                        diagnostics.append(DiagnosticItem(code: "ANIM_NONFINITE_VALUE", severity: .error,
                            message: "Invalid translation at tick \(tick).", targetEntity: track.id.uuidString))
                    } else {
                        objectTransforms[oid]?.translation = sampled
                    }

                case .objectRotation(let oid):
                    guard let object = snapshot.objects[oid] else { continue }
                    let rest = objectTransforms[oid]?.rotation ?? object.transform.rotation
                    let sampled = sample.blend(sampleQuaternion(
                        keyframes: sortedKeys,
                        at: sample.tick,
                        defaultValue: rest,
                        trackID: track.id,
                        diagnostics: &diagnostics, channel: channel, extrapolation: track.extrapolation
                    ), over: rest)
                    objectTransforms[oid]?.rotation = sampled

                case .objectScale(let oid):
                    guard let object = snapshot.objects[oid] else { continue }
                    let rest = objectTransforms[oid]?.scale ?? object.transform.scale
                    let scaleIssues = validateScaleTrack(track, channel: channel)
                    if !scaleIssues.isEmpty {
                        diagnostics.append(contentsOf: scaleIssues)
                    }
                    let sampled = sample.blend(sampleVec3(
                        keyframes: sortedKeys,
                        at: sample.tick,
                        defaultValue: rest,
                        trackID: track.id,
                        diagnostics: &diagnostics, channel: channel, extrapolation: track.extrapolation
                    ), over: rest)
                    let minMag = Transform.minScaleMagnitude
                    if !sampled.isFinite
                        || abs(sampled.x) < minMag
                        || abs(sampled.y) < minMag
                        || abs(sampled.z) < minMag {
                        // If not already reported by track validation, record runtime degenerate scale diagnostic.
                        if scaleIssues.isEmpty {
                            diagnostics.append(DiagnosticItem(
                                code: "ANIM_SCALE_ZERO_CROSSING",
                                severity: .error,
                                message: "Animated scale on '\(object.name)' reached zero or non-finite value at tick \(tick).",
                                targetEntity: track.id.uuidString,
                                suggestedAction: "Adjust scale keyframes or cubic tangents so all axes stay away from zero."
                            ))
                        }
                        // Keep rest scale to guarantee invertible transforms for downstream consumers.
                        objectTransforms[oid]?.scale = rest
                    } else {
                        objectTransforms[oid]?.scale = sampled
                    }

                case .lightIntensity(let oid):
                    guard let object = snapshot.objects[oid],
                          case .light(let lightData) = object.kind else { continue }
                    let rest = lightIntensities[oid] ?? lightData.intensity
                    let sampled = sample.blend(sampleScalar(
                        keyframes: sortedKeys,
                        at: sample.tick,
                        defaultValue: rest,
                        trackID: track.id,
                        diagnostics: &diagnostics, channel: channel, extrapolation: track.extrapolation
                    ), over: rest)
                    if !sampled.isFinite {
                        diagnostics.append(DiagnosticItem(
                            code: "ANIM_NONFINITE_VALUE",
                            severity: .error,
                            message: "Light intensity track on '\(object.name)' evaluated to a non-finite value.",
                            targetEntity: track.id.uuidString,
                            suggestedAction: "Fix invalid keyframe values or tangents on the light intensity track."
                        ))
                    } else if sampled < 0.0 {
                        diagnostics.append(DiagnosticItem(
                            code: "ANIM_NEGATIVE_LIGHT_INTENSITY",
                            severity: .warning,
                            message: "Light intensity on '\(object.name)' dipped below zero (\(sampled)); clamped to 0.",
                            targetEntity: track.id.uuidString,
                            suggestedAction: "Adjust cubic tangent handles on the light intensity curve."
                        ))
                        lightIntensities[oid] = 0.0
                    } else {
                        lightIntensities[oid] = sampled
                    }

                case .cameraFocalLength(let oid):
                    guard let object = snapshot.objects[oid],
                          case .camera(let cameraData) = object.kind,
                          case .perspective(let restFL) = cameraData.projection else { continue }
                    let rest = cameraFocalLengths[oid] ?? restFL
                    let sampled = sample.blend(sampleScalar(
                        keyframes: sortedKeys,
                        at: sample.tick,
                        defaultValue: rest,
                        trackID: track.id,
                        diagnostics: &diagnostics, channel: channel, extrapolation: track.extrapolation
                    ), over: rest)
                    if !sampled.isFinite || sampled <= 0.1 {
                        diagnostics.append(DiagnosticItem(
                            code: "ANIM_INVALID_FOCAL_LENGTH",
                            severity: .error,
                            message: "Camera focal length on '\(object.name)' evaluated to \(sampled) mm (must be > 0.1 mm).",
                            targetEntity: track.id.uuidString,
                            suggestedAction: "Adjust focal length keyframes or tangent handles above 0.1 mm."
                        ))
                        cameraFocalLengths[oid] = max(rest, 0.1)
                    } else {
                        cameraFocalLengths[oid] = sampled
                    }

                case .jointTranslation(let skeletonID, let jointID):
                    guard let skeleton = snapshot.skeletons[skeletonID],
                          let joint = jointsBySkeleton[skeletonID]?[jointID] else { continue }
                    let rest = jointTranslations[jointID] ?? skeleton.poseOverrides[jointID]?.translation ?? joint.restLocalTransform.translation
                    let sampled = sample.blend(sampleVec3(
                        keyframes: sortedKeys,
                        at: sample.tick,
                        defaultValue: rest,
                        trackID: track.id,
                        diagnostics: &diagnostics, channel: channel, extrapolation: track.extrapolation
                    ), over: rest)
                    if !sampled.isFinite {
                        diagnostics.append(DiagnosticItem(code: "ANIM_NONFINITE_VALUE", severity: .error,
                            message: "Invalid translation at tick \(tick).", targetEntity: track.id.uuidString))
                    } else {
                        jointTranslations[jointID] = sampled
                    }

                case .jointRotation(let skeletonID, let jointID):
                    guard let skeleton = snapshot.skeletons[skeletonID],
                          let joint = jointsBySkeleton[skeletonID]?[jointID] else { continue }
                    let rest = jointRotations[jointID] ?? skeleton.poseOverrides[jointID]?.rotation ?? joint.restLocalTransform.rotation
                    let sampled = sample.blend(sampleQuaternion(
                        keyframes: sortedKeys,
                        at: sample.tick,
                        defaultValue: rest,
                        trackID: track.id,
                        diagnostics: &diagnostics, channel: channel, extrapolation: track.extrapolation
                    ), over: rest)
                    jointRotations[jointID] = sampled

                case .jointScale(let skeletonID, let jointID):
                    guard let skeleton = snapshot.skeletons[skeletonID],
                          let joint = jointsBySkeleton[skeletonID]?[jointID] else { continue }
                    let rest = jointScales[jointID] ?? skeleton.poseOverrides[jointID]?.scale ?? joint.restLocalTransform.scale
                    let sampled = sample.blend(sampleVec3(keyframes: sortedKeys, at: sample.tick, defaultValue: rest, trackID: track.id,
                                                          diagnostics: &diagnostics, channel: channel, extrapolation: track.extrapolation), over: rest)
                    if sampled.isFinite, simd_reduce_min(simd_abs(sampled)) >= Transform.minScaleMagnitude {
                        jointScales[jointID] = sampled
                    } else {
                        diagnostics.append(DiagnosticItem(code: "ANIM_NONFINITE_VALUE", severity: .error,
                            message: "Bone '\(joint.name)' shrinks to nothing at tick \(tick).", targetEntity: track.id.uuidString,
                            suggestedAction: "Keep every scale key above zero and avoid curves that cross zero."))
                    }

                case .shapeKeyWeight(let oid, let shapeKeyID):
                    guard let object = snapshot.objects[oid],
                          case .mesh(let meshData) = object.kind else { continue }
                    let shape = meshData.shapeKeys.key(shapeKeyID)
                    let rest = shapeKeyWeights[shapeKeyID] ?? shape?.weight ?? 0.0
                    let sampled = sample.blend(sampleScalar(
                        keyframes: sortedKeys,
                        at: sample.tick,
                        defaultValue: rest,
                        trackID: track.id,
                        diagnostics: &diagnostics, channel: channel, extrapolation: track.extrapolation
                    ), over: rest)
                    if !sampled.isFinite {
                        diagnostics.append(DiagnosticItem(
                            code: "ANIM_NONFINITE_VALUE",
                            severity: .error,
                            message: "Shape key weight track on '\(object.name)' evaluated to a non-finite value.",
                            targetEntity: track.id.uuidString,
                            suggestedAction: "Fix invalid keyframe values or tangents on the shape key weight track."
                        ))
                    } else {
                        shapeKeyWeights[shapeKeyID] = shape?.limited(sampled) ?? max(0.0, min(1.0, sampled))
                    }
                }
            }
        }

        var pose = EvaluatedPose(
            objectTransforms: objectTransforms,
            lightIntensities: lightIntensities,
            cameraFocalLengths: cameraFocalLengths,
            jointTranslations: jointTranslations,
            jointRotations: jointRotations,
            shapeKeyWeights: shapeKeyWeights,
            evaluatedTick: tick,
            clipID: clipID
        )
        pose.jointScales = jointScales
        return AnimationEvaluationResult(pose: pose, diagnostics: diagnostics)
    }

    // MARK: - Looping Playback Time Helper (ANIM-01 / ANIM-02)

    /// Maps monotonic elapsed seconds to a looped tick within `[startFrame, cycleEnd)` without duplicating
    /// the seamless boundary frame (e.g. for frames 0...47 with `terminalKeyFrame = 48`, elapsed 2.0s wraps to frame 0).
    public static func playbackTick(
        forElapsedSeconds elapsedSeconds: Double,
        clip: AnimationClip
    ) -> Int64 {
        playback(forElapsedSeconds: elapsedSeconds, clip: clip).tick
    }

    /// Where a repeating clip is, and how many ticks its earlier rounds took.
    public static func playback(forElapsedSeconds elapsedSeconds: Double, clip: AnimationClip) -> (tick: Int64, passed: Int64) {
        let startTick = clip.startTick
        guard elapsedSeconds.isFinite else { return (startTick, 0) }

        let boundaryFrame: Int
        if let terminal = clip.terminalKeyFrame, terminal > clip.startFrame {
            boundaryFrame = max(terminal, clip.endFrame + 1)
        } else {
            boundaryFrame = clip.endFrame + 1
        }

        let cycleEndTick = clip.tick(atFrame: boundaryFrame)
        let cycleTicks = cycleEndTick - startTick
        guard cycleTicks > 0 else { return (startTick, 0) }

        let cycleSeconds = TimeClock.ticksToSeconds(cycleTicks)
        // Guard against Int64 overflow for extraordinarily large elapsedSeconds by folding in seconds first only when needed.
        let maxSafeSeconds = Double(Int64.max / TimeClock.ticksPerSecond) * 0.5
        let boundedElapsed: Double
        if abs(elapsedSeconds) > maxSafeSeconds && cycleSeconds > 0 {
            boundedElapsed = elapsedSeconds.truncatingRemainder(dividingBy: cycleSeconds)
        } else {
            boundedElapsed = elapsedSeconds
        }

        let elapsedTicks = TimeClock.secondsToTicks(boundedElapsed)
        var remainder = elapsedTicks % cycleTicks
        if remainder < 0 {
            remainder += cycleTicks
        }
        return (startTick + remainder, max(0, elapsedTicks - remainder))
    }

    // MARK: - World Transform Hierarchy (SCN-01)

    /// Computes raw pre-constraint world matrices `world = parentWorld * T * R * S` for all objects in topological parent-before-child order.
    public static func worldMatrices(
        snapshot: DocumentSnapshot,
        pose: EvaluatedPose
    ) -> [ObjectID: simd_double4x4] {
        var resolved: [ObjectID: simd_double4x4] = [:]
        resolved.reserveCapacity(snapshot.objects.count)

        let orderedIDs = topologicalOrder(snapshot: snapshot)
        for oid in orderedIDs {
            guard let obj = snapshot.objects[oid] else { continue }
            let localTransform = pose.objectTransforms[oid] ?? obj.transform
            let localMatrix = localTransform.matrix
            if let parentID = obj.parentID, let parentWorld = resolved[parentID] {
                resolved[oid] = parentWorld * localMatrix
            } else {
                resolved[oid] = localMatrix
            }
        }
        return resolved
    }

    /// Returns all object IDs ordered strictly parent-before-child while preserving deterministic scene order.
    public static func topologicalOrder(snapshot: DocumentSnapshot) -> [ObjectID] {
        var allIDs: [ObjectID] = []
        allIDs.reserveCapacity(snapshot.objects.count)
        var seenInList = Set<ObjectID>()
        seenInList.reserveCapacity(snapshot.objects.count)

        for oid in snapshot.objectOrder where snapshot.objects[oid] != nil {
            if seenInList.insert(oid).inserted {
                allIDs.append(oid)
            }
        }
        if allIDs.count < snapshot.objects.count {
            for oid in snapshot.objects.keys.sorted() {
                if seenInList.insert(oid).inserted {
                    allIDs.append(oid)
                }
            }
        }

        var result: [ObjectID] = []
        result.reserveCapacity(allIDs.count)
        var emitted = Set<ObjectID>()
        emitted.reserveCapacity(allIDs.count)

        for startID in allIDs {
            if emitted.contains(startID) { continue }
            // Iterative ancestor chain walk with cycle protection.
            var chain: [ObjectID] = []
            var chainSet = Set<ObjectID>()
            var current: ObjectID? = startID
            while let cid = current, !emitted.contains(cid), chainSet.insert(cid).inserted {
                guard let obj = snapshot.objects[cid] else { break }
                chain.append(cid)
                if let pid = obj.parentID, snapshot.objects[pid] != nil {
                    current = pid
                } else {
                    current = nil
                }
            }
            for nodeID in chain.reversed() {
                if emitted.insert(nodeID).inserted {
                    result.append(nodeID)
                }
            }
        }

        return result
    }

    // MARK: - Track & Clip Validation (Zero-Crossing Scale Detection)

    /// Validates all tracks in a clip, including zero-crossing scale detection (sign flips and cubic Hermite overshoot).
    public static func validateClip(_ clip: AnimationClip) -> [DiagnosticItem] {
        var diagnostics: [DiagnosticItem] = []
        for track in clip.tracks {
            switch track.target {
            case .objectScale, .jointScale:
                diagnostics.append(contentsOf: validateScaleTrack(track, channel: clip.action?.channels.first { $0.trackID == track.id }))
            case .objectRotation, .jointRotation:
                if !track.extrapolation.worksOnRotation {
                    diagnostics.append(DiagnosticItem(
                        code: "ANIM_UNSUPPORTED_QUAT_EXTRAPOLATION",
                        severity: .error,
                        message: "A rotation track does not support \(track.extrapolation.displayName).",
                        targetEntity: track.id.uuidString,
                        suggestedAction: "Choose Constant, Cycle or Ping-Pong."
                    ))
                }
                for key in track.keyframes where key.interpolation == .cubicHermite {
                    diagnostics.append(DiagnosticItem(
                        code: "ANIM_UNSUPPORTED_QUAT_CUBIC",
                        severity: .error,
                        message: "Quaternion rotation track does not support cubic Hermite interpolation at tick \(key.tick).",
                        targetEntity: track.id.uuidString,
                        suggestedAction: "Switch rotation keyframes to Linear or Step interpolation."
                    ))
                }
            case .objectTranslation, .lightIntensity, .cameraFocalLength, .jointTranslation, .shapeKeyWeight:
                break
            }
        }
        return diagnostics
    }

    /// Analytically checks every segment of a scale track for degenerate scale (`|s| < 1e-6`),
    /// sign flips across keys, or cubic Hermite overshoot crossing zero between keys.
    public static func validateScaleTrack(_ track: AnimationTrack, channel: ActionChannel? = nil) -> [DiagnosticItem] {
        switch track.target {
        case .objectScale, .jointScale: break
        default: return []
        }
        let keys = ensureSortedKeyframes(track.keyframes)
        guard !keys.isEmpty else { return [] }

        let minScale = Transform.minScaleMagnitude
        var diagnostics: [DiagnosticItem] = []

        for key in keys {
            guard case .vec3(let s) = key.value else { continue }
            if !s.isFinite {
                diagnostics.append(DiagnosticItem(
                    code: "ANIM_SCALE_NONFINITE",
                    severity: .error,
                    message: "Scale keyframe at tick \(key.tick) contains non-finite values.",
                    targetEntity: track.id.uuidString,
                    suggestedAction: "Replace non-finite scale keyframe values."
                ))
            } else if abs(s.x) < minScale || abs(s.y) < minScale || abs(s.z) < minScale {
                diagnostics.append(DiagnosticItem(
                    code: "ANIM_SCALE_ZERO_CROSSING",
                    severity: .error,
                    message: "Scale keyframe at tick \(key.tick) has an axis magnitude below \(minScale).",
                    targetEntity: track.id.uuidString,
                    suggestedAction: "Set all scale axes away from zero (magnitude >= \(minScale))."
                ))
            }
        }

        guard keys.count >= 2 else { return diagnostics }

        let axisNames = ["X", "Y", "Z"]
        for i in 0..<(keys.count - 1) {
            let k0 = keys[i]
            let k1 = keys[i + 1]
            guard case .vec3(let s0) = k0.value, case .vec3(let s1) = k1.value else { continue }
            guard s0.isFinite && s1.isFinite else { continue }

            let dt = Double(Int128(k1.tick) - Int128(k0.tick)) / Double(TimeClock.ticksPerSecond)
            let p0Arr = [s0.x, s0.y, s0.z]
            let p1Arr = [s1.x, s1.y, s1.z]

            for axis in 0..<3 {
                let p0 = p0Arr[axis]
                let p1 = p1Arr[axis]
                // 1. Direct sign flip between endpoints
                if p0 * p1 <= 0.0 {
                    diagnostics.append(DiagnosticItem(
                        code: "ANIM_SCALE_ZERO_CROSSING",
                        severity: .error,
                        message: "Scale \(axisNames[axis]) crosses zero between ticks \(k0.tick) and \(k1.tick) (\(p0) to \(p1)).",
                        targetEntity: track.id.uuidString,
                        suggestedAction: "Keep scale keys on the same side of zero without crossing."
                    ))
                    continue
                }

                if k0.interpolation == .linear, let range = channel?.eases?.first(where: { $0.keyID == k0.id })?.curve.range {
                    let reach = [range.lowerBound, range.upperBound].map { p0 + (p1 - p0) * $0 }
                    if reach.contains(where: { abs($0) < minScale || $0 * p0 <= 0 }) {
                        diagnostics.append(DiagnosticItem(
                            code: "ANIM_SCALE_ZERO_CROSSING",
                            severity: .error,
                            message: "Easing takes scale \(axisNames[axis]) across zero between ticks \(k0.tick) and \(k1.tick).",
                            targetEntity: track.id.uuidString,
                            suggestedAction: "Choose Sine or Cubic easing, or bring the two keys closer together."
                        ))
                    }
                }

                // 2. Analytic cubic Hermite interior extrema check for overshoot across zero
                if k0.interpolation == .cubicHermite && dt > 0.0 {
                    let m0 = tangentComponent(k0.outTangent, index: axis) * (channel?.handles.first { $0.keyID == k0.id }.map { $0.outgoing * 3 } ?? 1)
                    let m1 = tangentComponent(k1.inTangent, index: axis) * (channel?.handles.first { $0.keyID == k1.id }.map { $0.incoming * 3 } ?? 1)
                    if cubicHermiteCrossesZero(p0: p0, p1: p1, m0: m0, m1: m1, dt: dt, minMagnitude: minScale) {
                        diagnostics.append(DiagnosticItem(
                            code: "ANIM_SCALE_ZERO_CROSSING",
                            severity: .error,
                            message: "Cubic Hermite scale \(axisNames[axis]) overshoots across zero between ticks \(k0.tick) and \(k1.tick).",
                            targetEntity: track.id.uuidString,
                            suggestedAction: "Reduce cubic tangent slope or switch segment to Linear interpolation."
                        ))
                    }
                }
            }
        }

        return diagnostics
    }

    // MARK: - Channel Sampling Primitives

    /// The tick inside the keys that plays at `tick`. `.constant` and `.continueSlope` return it unchanged.
    public static func remapTickForExtrapolation(
        _ tick: Int64,
        keyframes: [Keyframe],
        extrapolation: TrackExtrapolation
    ) -> Int64 {
        guard extrapolation != .constant, extrapolation != .continueSlope,
              let first = keyframes.first,
              let last = keyframes.last,
              last.tick > first.tick else {
            return tick
        }
        let span = Int128(last.tick) - Int128(first.tick)
        if tick >= first.tick && tick <= last.tick {
            return tick
        }
        let offset = Int128(tick) - Int128(first.tick)
        switch extrapolation {
        case .constant, .continueSlope:
            return tick
        case .cycle, .cycleOffset:
            var m = offset % span
            if m < 0 { m += span }
            return Int64(Int128(first.tick) + m)
        case .pingPong:
            let doubleSpan = span * 2
            var m = offset % doubleSpan
            if m < 0 { m += doubleSpan }
            if m <= span {
                return Int64(Int128(first.tick) + m)
            } else {
                return Int64(Int128(first.tick) + (doubleSpan - m))
            }
        }
    }

    /// Evaluates a scalar track at `tick` (applying extrapolation outside the keyframe range).
    public static func sampleScalar(
        track: AnimationTrack,
        at tick: Int64,
        defaultValue: Double,
        channel: ActionChannel? = nil
    ) -> Double {
        var ignored: [DiagnosticItem] = []
        let sorted = ensureSortedKeyframes(track.keyframes)
        return sampleScalar(
            keyframes: sorted,
            at: tick,
            defaultValue: defaultValue,
            trackID: track.id,
            diagnostics: &ignored, channel: channel, extrapolation: track.extrapolation
        )
    }

    /// Evaluates a vector3 track at `tick` (applying extrapolation outside the keyframe range).
    public static func sampleVec3(
        track: AnimationTrack,
        at tick: Int64,
        defaultValue: SIMD3<Double>,
        channel: ActionChannel? = nil
    ) -> SIMD3<Double> {
        var ignored: [DiagnosticItem] = []
        let sorted = ensureSortedKeyframes(track.keyframes)
        return sampleVec3(
            keyframes: sorted,
            at: tick,
            defaultValue: defaultValue,
            trackID: track.id,
            diagnostics: &ignored, channel: channel, extrapolation: track.extrapolation
        )
    }

    /// Evaluates a quaternion rotation track at `tick` (applying extrapolation outside the keyframe range).
    public static func sampleQuaternion(
        track: AnimationTrack,
        at tick: Int64,
        defaultValue: Quatd,
        channel: ActionChannel? = nil
    ) -> Quatd {
        var ignored: [DiagnosticItem] = []
        let sorted = ensureSortedKeyframes(track.keyframes)
        return sampleQuaternion(
            keyframes: sorted,
            at: tick,
            defaultValue: defaultValue,
            trackID: track.id,
            diagnostics: &ignored, channel: channel, extrapolation: track.extrapolation
        )
    }

    // MARK: - Internal Sampling Math

    // Invert the monotone cubic time coordinate before evaluating the value
    // polynomial. Rescale tangents to retain the authored slopes in units/second.
    private static func weightedSegment(t: Double, from: KeyID, to: KeyID, channel: ActionChannel?)
        -> (u: Double, left: Double, right: Double) {
        guard let channel, !channel.handles.isEmpty else { return (t, 1, 1) }
        let a = channel.handles.first { $0.keyID == from }?.outgoing ?? 1.0 / 3
        let b = channel.handles.first { $0.keyID == to }?.incoming ?? 1.0 / 3
        if a == 1.0 / 3 && b == 1.0 / 3 { return (t, 1, 1) }
        var lo = 0.0, hi = 1.0
        for _ in 0..<48 {
            let u = (lo + hi) * 0.5
            let x = evaluateCubicHermite(p0: 0, p1: 1, m0: 3 * a, m1: 3 * b, dt: 1, u: u)
            if x < t { lo = u } else { hi = u }
        }
        return ((lo + hi) * 0.5, 3 * a, 3 * b)
    }

    static func sampleScalar(
        keyframes: [Keyframe], at tick: Int64, defaultValue: Double,
        trackID: TrackID, diagnostics: inout [DiagnosticItem], channel: ActionChannel? = nil,
        extrapolation: TrackExtrapolation = .constant
    ) -> Double {
        let time = CurveTime(tick, keyframes: keyframes, extrapolation: extrapolation, channel: channel)
        var value = rawScalar(keyframes: keyframes, at: time.tick, defaultValue: defaultValue,
                              trackID: trackID, channel: channel, diagnostics: &diagnostics)
        if let extra = time.extra(keyframes, channel: channel) { value += extra[0] }
        for (modifier, tick) in time.modifiers { value = modifier.apply(value, at: tick) }
        return value
    }

    private static func rawScalar(
        keyframes: [Keyframe],
        at tick: Int64,
        defaultValue: Double,
        trackID: TrackID,
        channel: ActionChannel?,
        diagnostics: inout [DiagnosticItem]
    ) -> Double {
        guard let first = keyframes.first, let last = keyframes.last else {
            return defaultValue
        }
        if tick <= first.tick {
            if case .scalar(let v) = first.value { return v }
            return defaultValue
        }
        if tick >= last.tick {
            if case .scalar(let v) = last.value { return v }
            return defaultValue
        }

        let idx = findSegmentIndex(keyframes: keyframes, tick: tick)
        let k0 = keyframes[idx]
        let k1 = keyframes[idx + 1]
        guard case .scalar(let v0) = k0.value, case .scalar(let v1) = k1.value else {
            return defaultValue
        }
        if tick == k0.tick || k1.tick <= k0.tick {
            return v0
        }
        if tick == k1.tick {
            return v1
        }

        let spanTicks = Int128(k1.tick) - Int128(k0.tick)
        let u = Double(Int128(tick) - Int128(k0.tick)) / Double(spanTicks)

        switch k0.interpolation {
        case .step:
            return v0
        case .linear:
            return v0 + (v1 - v0) * eased(u, k0, channel)
        case .cubicHermite:
            let dt = Double(spanTicks) / Double(TimeClock.ticksPerSecond)
            let weights = weightedSegment(t: u, from: k0.id, to: k1.id, channel: channel)
            let m0 = tangentComponent(k0.outTangent, index: 0)
            let m1 = tangentComponent(k1.inTangent, index: 0)
            let value = evaluateCubicHermite(p0: v0, p1: v1, m0: m0 * weights.left, m1: m1 * weights.right, dt: dt, u: weights.u)
            if !value.isFinite {
                diagnostics.append(DiagnosticItem(
                    code: "ANIM_NONFINITE_VALUE",
                    severity: .error,
                    message: "Cubic Hermite scalar evaluation produced a non-finite value at tick \(tick).",
                    targetEntity: trackID.uuidString
                ))
                return defaultValue
            }
            return value
        }
    }

    static func sampleVec3(
        keyframes: [Keyframe], at tick: Int64, defaultValue: SIMD3<Double>,
        trackID: TrackID, diagnostics: inout [DiagnosticItem], channel: ActionChannel? = nil,
        extrapolation: TrackExtrapolation = .constant
    ) -> SIMD3<Double> {
        let time = CurveTime(tick, keyframes: keyframes, extrapolation: extrapolation, channel: channel)
        var value = rawVec3(keyframes: keyframes, at: time.tick, defaultValue: defaultValue,
                            trackID: trackID, channel: channel, diagnostics: &diagnostics)
        if let extra = time.extra(keyframes, channel: channel), extra.count == 3 { value += SIMD3(extra[0], extra[1], extra[2]) }
        for (modifier, tick) in time.modifiers {
            value = SIMD3(modifier.apply(value.x, at: tick, axis: 0),
                          modifier.apply(value.y, at: tick, axis: 1),
                          modifier.apply(value.z, at: tick, axis: 2))
        }
        return value
    }

    private static func rawVec3(
        keyframes: [Keyframe],
        at tick: Int64,
        defaultValue: SIMD3<Double>,
        trackID: TrackID,
        channel: ActionChannel?,
        diagnostics: inout [DiagnosticItem]
    ) -> SIMD3<Double> {
        guard let first = keyframes.first, let last = keyframes.last else {
            return defaultValue
        }
        if tick <= first.tick {
            if case .vec3(let v) = first.value { return v }
            return defaultValue
        }
        if tick >= last.tick {
            if case .vec3(let v) = last.value { return v }
            return defaultValue
        }

        let idx = findSegmentIndex(keyframes: keyframes, tick: tick)
        let k0 = keyframes[idx]
        let k1 = keyframes[idx + 1]
        guard case .vec3(let v0) = k0.value, case .vec3(let v1) = k1.value else {
            return defaultValue
        }
        if tick == k0.tick || k1.tick <= k0.tick {
            return v0
        }
        if tick == k1.tick {
            return v1
        }

        let spanTicks = Int128(k1.tick) - Int128(k0.tick)
        let u = Double(Int128(tick) - Int128(k0.tick)) / Double(spanTicks)

        switch k0.interpolation {
        case .step:
            return v0
        case .linear:
            return v0 + (v1 - v0) * eased(u, k0, channel)
        case .cubicHermite:
            let dt = Double(spanTicks) / Double(TimeClock.ticksPerSecond)
            let weights = weightedSegment(t: u, from: k0.id, to: k1.id, channel: channel)
            let x = evaluateCubicHermite(
                p0: v0.x,
                p1: v1.x,
                m0: tangentComponent(k0.outTangent, index: 0) * weights.left,
                m1: tangentComponent(k1.inTangent, index: 0) * weights.right,
                dt: dt,
                u: weights.u
            )
            let y = evaluateCubicHermite(
                p0: v0.y,
                p1: v1.y,
                m0: tangentComponent(k0.outTangent, index: 1) * weights.left,
                m1: tangentComponent(k1.inTangent, index: 1) * weights.right,
                dt: dt,
                u: weights.u
            )
            let z = evaluateCubicHermite(
                p0: v0.z,
                p1: v1.z,
                m0: tangentComponent(k0.outTangent, index: 2) * weights.left,
                m1: tangentComponent(k1.inTangent, index: 2) * weights.right,
                dt: dt,
                u: weights.u
            )
            let result = SIMD3<Double>(x, y, z)
            if !result.isFinite {
                diagnostics.append(DiagnosticItem(
                    code: "ANIM_NONFINITE_VALUE",
                    severity: .error,
                    message: "Cubic Hermite vector evaluation produced a non-finite value at tick \(tick).",
                    targetEntity: trackID.uuidString
                ))
                return defaultValue
            }
            return result
        }
    }

    private static func sampleQuaternion(
        keyframes: [Keyframe],
        at tick: Int64,
        defaultValue: Quatd,
        trackID: TrackID,
        diagnostics: inout [DiagnosticItem],
        channel: ActionChannel?,
        extrapolation: TrackExtrapolation
    ) -> Quatd {
        let tick = CurveTime(tick, keyframes: keyframes, extrapolation: extrapolation, channel: channel).tick
        let fallback = defaultValue.normalized() ?? .identity
        guard let first = keyframes.first, let last = keyframes.last else {
            return fallback
        }
        if tick <= first.tick {
            if case .quat(let q) = first.value { return q.normalized() ?? fallback }
            return fallback
        }
        if tick >= last.tick {
            if case .quat(let q) = last.value { return q.normalized() ?? fallback }
            return fallback
        }

        let idx = findSegmentIndex(keyframes: keyframes, tick: tick)
        let k0 = keyframes[idx]
        let k1 = keyframes[idx + 1]
        guard case .quat(let rawQ0) = k0.value, case .quat(let rawQ1) = k1.value else {
            return fallback
        }
        let q0 = rawQ0.normalized() ?? fallback
        let q1 = rawQ1.normalized() ?? fallback

        if tick == k0.tick || k1.tick <= k0.tick {
            return q0
        }
        if tick == k1.tick {
            return q1
        }

        let spanTicks = Int128(k1.tick) - Int128(k0.tick)
        let u = Double(Int128(tick) - Int128(k0.tick)) / Double(spanTicks)

        switch k0.interpolation {
        case .step:
            return q0
        case .linear:
            if channel?.eases?.contains(where: { $0.keyID == k0.id }) == true {
                return .turning(q0, q1, share: eased(u, k0, channel))
            }
            // Honor sign-continuous hemisphere and normalized shortest-arc spherical linear interpolation.
            let q1Continuous = q1.ensuredSignContinuity(relativeTo: q0)
            return Quatd.slerp(q0, q1Continuous, t: u)
        case .cubicHermite:
            diagnostics.append(DiagnosticItem(
                code: "ANIM_UNSUPPORTED_QUAT_CUBIC",
                severity: .error,
                message: "Quaternion rotation track does not support cubic Hermite interpolation; falling back to linear slerp.",
                targetEntity: trackID.uuidString,
                suggestedAction: "Set rotation keyframe interpolation to Linear or Step."
            ))
            let q1Continuous = q1.ensuredSignContinuity(relativeTo: q0)
            return Quatd.slerp(q0, q1Continuous, t: u)
        }
    }

    private static func evaluateCubicHermite(
        p0: Double,
        p1: Double,
        m0: Double,
        m1: Double,
        dt: Double,
        u: Double
    ) -> Double {
        let u2 = u * u
        let u3 = u2 * u
        let h00 = 2.0 * u3 - 3.0 * u2 + 1.0
        let h10 = u3 - 2.0 * u2 + u
        let h01 = -2.0 * u3 + 3.0 * u2
        let h11 = u3 - u2
        return h00 * p0 + h10 * (dt * m0) + h01 * p1 + h11 * (dt * m1)
    }

    /// Analytically tests whether `p(u)` on `u in (0, 1)` drops within `minMagnitude` of zero or changes sign.
    private static func cubicHermiteCrossesZero(
        p0: Double,
        p1: Double,
        m0: Double,
        m1: Double,
        dt: Double,
        minMagnitude: Double
    ) -> Bool {
        if !p0.isFinite || !p1.isFinite || !m0.isFinite || !m1.isFinite || !dt.isFinite {
            return true
        }
        if abs(p0) < minMagnitude || abs(p1) < minMagnitude || (p0 * p1) <= 0.0 {
            return true
        }

        let dm0 = dt * m0
        let dm1 = dt * m1
        // p(u) = a*u^3 + b*u^2 + c*u + d
        let a = 2.0 * p0 - 2.0 * p1 + dm0 + dm1
        let b = -3.0 * p0 + 3.0 * p1 - 2.0 * dm0 - dm1
        let c = dm0
        let d = p0

        func checkCandidate(_ u: Double) -> Bool {
            guard u.isFinite && u > 0.0 && u < 1.0 else { return false }
            let val = ((a * u + b) * u + c) * u + d
            return !val.isFinite || abs(val) < minMagnitude || (val * p0) <= 0.0
        }

        // p'(u) = 3*a*u^2 + 2*b*u + c = 0
        if abs(a) > 1e-12 {
            let disc = b * b - 3.0 * a * c
            if disc >= 0.0 {
                let sqrtDisc = sqrt(disc)
                let denom = 3.0 * a
                if checkCandidate((-b - sqrtDisc) / denom) { return true }
                if checkCandidate((-b + sqrtDisc) / denom) { return true }
            }
        } else if abs(b) > 1e-12 {
            if checkCandidate(-c / (2.0 * b)) { return true }
        }
        return false
    }

    private static func tangentComponent(_ tangent: [Double]?, index: Int) -> Double {
        guard let tangent, index < tangent.count else { return 0.0 }
        let value = tangent[index]
        return value.isFinite ? value : 0.0
    }

    /// Binary search returning `i` in `0..<(count - 1)` such that `keyframes[i].tick <= tick <= keyframes[i + 1].tick`.
    private static func findSegmentIndex(keyframes: [Keyframe], tick: Int64) -> Int {
        var low = 0
        var high = keyframes.count - 1
        while low + 1 < high {
            let mid = low + (high - low) / 2
            if keyframes[mid].tick <= tick {
                low = mid
            } else {
                high = mid
            }
        }
        return low
    }

    private static func ensureSortedKeyframes(_ keyframes: [Keyframe]) -> [Keyframe] {
        guard keyframes.count > 1 else { return keyframes }
        for i in 1..<keyframes.count {
            if keyframes[i].tick < keyframes[i - 1].tick {
                return keyframes.sorted { $0.tick < $1.tick }
            }
        }
        return keyframes
    }
}

// MARK: - Evaluated object transforms

public struct WorldEvaluationError: LocalizedError, Sendable {
    public let diagnostic: DiagnosticItem
    public var errorDescription: String? { diagnostic.message }

    init(_ code: String, _ id: some EntityID, _ message: String) {
        diagnostic = DiagnosticItem(code: code, severity: .error, message: message,
            targetEntity: id.uuidString, suggestedAction: "Check the parent hierarchy, constraints and target transforms.")
    }
}

public extension AnimationEvaluator {
    /// Evaluate the entire graph or fail without publishing a partial set of transforms.
    static func evaluatedWorldMatrices(
        snapshot: DocumentSnapshot, pose: EvaluatedPose
    ) throws -> [ObjectID: simd_double4x4] {
        try ConstraintEvaluator.resolve(snapshot: snapshot, pose: pose, previous: nil).matrices
    }
}

/// In-memory only. A revision is not a content identity: two windows can preview different
/// values at the same revision. Always compare actual sampled inputs before reusing a node.
struct TransformPlan: Sendable {
    struct Input: Equatable, Sendable {
        let local: Transform
        let parent: ObjectID?
        let constraints: [ObjectConstraint]
        let curve: CurveSource?
        let placement: Transform?
        let time: Int64?
        /// The shapes of the grounds it stands on, and its own when it stands on something.
        let grounds: [String]
    }

    let documentID: DocumentID
    var inputs: [ObjectID: Input] = [:]
    var matrices: [ObjectID: simd_double4x4] = [:]
    var signs: [ObjectID: SIMD3<Double>] = [:]
    /// Where the bones that hold an object stand, in stack order. Objects without a bone cost nothing here.
    var bones: [ObjectID: [simd_double4x4]] = [:]
    /// Skeletons that carry objects had to be solved on the way. Nobody needs to solve them again.
    var skeletons: [SkeletonID: EvaluatedSkeleton] = [:]
    var recomputed = 0
    var estimatedBytes = 0
    /// Links to deleted objects that were left out.
    var missing: [DiagnosticItem] = []
    /// What rules between objects have to say at this moment, such as two distances that cannot both be right.
    var ruleNotes: [ObjectID: [DiagnosticItem]] = [:]
}

enum ConstraintEvaluator {
    private enum Step {
        case visit(ObjectID)
        case solve(ObjectID, dependencies: [ObjectID], temporal: Bool)
        case visitRig(SkeletonID)
        case solveRig(SkeletonID)
    }

    /// Parent first, then targets in stack order, then the object. An explicit stack
    /// permits deep chains without growing the process call stack.
    static func resolve(
        snapshot: DocumentSnapshot, pose: EvaluatedPose, previous: TransformPlan?
    ) throws -> TransformPlan {
        let reusable = previous?.documentID == snapshot.documentID ? previous : nil
        var plan = TransformPlan(documentID: snapshot.documentID)
        plan.matrices.reserveCapacity(snapshot.objects.count)
        var changed: Set<ObjectID> = []
        var path: [FollowNode] = []
        var visiting: [ObjectID: Int] = [:]
        var visitingRigs: [SkeletonID: Int] = [:]
        var rigCurves: [ObjectID: CurveSource]?
        var held: Set<ObjectID> = []
        var known: [ObjectID: GroundSurface?] = [:]
        var joints: [SkeletonID: Set<JointID>] = [:]
        var pending: [Step] = []
        let seconds = TimeClock.ticksToSeconds(pose.evaluatedTick)

        /// Many props can hang on one figure, so its bones are listed once.
        func hasBone(_ link: BoneLink) -> Bool {
            if joints[link.skeletonID] == nil { joints[link.skeletonID] = Set(snapshot.skeletons[link.skeletonID]?.joints.map(\.id) ?? []) }
            return joints[link.skeletonID]!.contains(link.jointID)
        }

        // Resolve the effective stack before building edges, cache inputs or
        // solving. A keyed zero can mute a dependency for just one pose. Links
        // to deleted objects go here too, so a cached input never matches once
        // the target is back.
        func effective(_ object: SceneObject, reporting: Bool = false) -> SceneObject {
            var result = object
            if let parent = object.parentID, snapshot.objects[parent] == nil {
                result.parentID = nil
                if reporting { plan.missing.append(MissingTargets.parent(of: object)) }
            }
            guard !object.constraints.isEmpty else { return result }
            if !pose.propertyValues.isEmpty { for (index, constraint) in object.constraints.enumerated() {
                guard constraint.kind.influenceTakesKeys,
                      let value = pose.propertyValues[AnimatedPath(object.id.rawValue, .constraintInfluence, element: constraint.id)]
                else { continue }
                result.constraints[index].influence = value
            } }
            result.constraints.removeAll { constraint in
                guard constraint.enabled, constraint.influence != 0 else { return false }
                if constraint.awaitsTarget {
                    if reporting { plan.missing.append(MissingTargets.choice(constraint, on: object)) }
                    return true
                }
                guard let problem = constraint.missingTarget(in: snapshot, hasBone: hasBone) else { return false }
                if reporting { plan.missing.append(MissingTargets.constraint(constraint, on: object, problem: problem)) }
                return true
            }
            for index in result.constraints.indices where result.constraints[index].kind.rule?.members.isEmpty == false {
                if let left = result.constraints[index].withoutMissingMembers(in: snapshot, hasBone: hasBone) { result.constraints[index] = left }
            }
            return result
        }

        /// A circle of objects keeps the form that logs know. One through a skeleton is said in words.
        func circle(from first: Int, back node: FollowNode) -> String {
            let nodes = Array(path[first...]) + [node]
            var ids = [ObjectID]()
            for case .object(let id) in nodes { ids.append(id) }
            guard ids.count == nodes.count else { return snapshot.followCycleMessage(nodes) }
            return "Dependency cycle: " + ids.map { "\(snapshot.objects[$0]?.name ?? "?") [\($0.uuidString)]" }.joined(separator: " → ")
        }

        /// A moved bone is found by comparing where it stands, so neither the character nor the skeleton counts as changed input.
        @inline(never) func followBones(of object: SceneObject) {
            held.insert(object.id)
            for constraint in object.constraints.reversed() where constraint.enabled && constraint.influence != 0 {
                for link in constraint.links.reversed() {
                    if let character = link.characterID { pending.append(.visit(character)) }
                    pending.append(.visitRig(link.skeletonID))
                }
            }
        }

        func visit(_ start: ObjectID) throws {
            pending.append(.visit(start))
            while let step = pending.popLast() {
                switch step {
                case .visit(let id):
                    if plan.matrices[id] != nil { continue }
                    if let first = visiting[id] {
                        throw WorldEvaluationError("EVAL_CONSTRAINT_CYCLE", id, circle(from: first, back: .object(id)))
                    }
                    guard let object = snapshot.objects[id] else {
                        var owner = id
                        if case .object(let last) = path.last { owner = last }
                        throw WorldEvaluationError("EVAL_MISSING_DEPENDENCY", owner,
                            "Missing parent or constraint target \(id.uuidString).")
                    }
                    let obj = effective(object, reporting: true)
                    visiting[id] = path.count
                    path.append(.object(id))
                    var dependencies: [ObjectID] = []
                    var hasBone = false
                    var temporal = false
                    if let parent = obj.parentID { dependencies.append(parent) }
                    for c in obj.constraints where c.enabled && c.influence != 0 {
                        guard c.influence.isFinite && (0...1).contains(c.influence) else {
                            throw WorldEvaluationError("EVAL_INVALID_CONSTRAINT", id, "Invalid influence on '\(c.name)'.")
                        }
                        switch c.kind {
                        case .trackTo(let target, _, _), .copyLocation(let target, _, _, _, _),
                             .copyRotation(let target, _, _, _), .copyScale(let target, _, _, _):
                            if c.targetBone != nil { hasBone = true; continue }
                            guard let target else {
                                throw WorldEvaluationError("EVAL_MISSING_DEPENDENCY", id,
                                    "Constraint '\(c.name)' on '\(obj.name)' requires a target.")
                            }
                            dependencies.append(target)
                        case .childOf(let target, _):
                            dependencies.append(target)
                        case .attachToBone:
                            hasBone = true
                        case .orbitAround(let target, _, _, _, _):
                            temporal = true
                            if c.targetBone != nil { hasBone = true }
                            if let target { dependencies.append(target) }
                        case .rule(let rule):
                            if !c.links.isEmpty { hasBone = true }
                            if let target = rule.target { dependencies.append(target) }
                            dependencies += rule.members.compactMap(\.objectID)
                        case .followCurve(let target, _, _, _):
                            temporal = true
                            dependencies.append(target)
                        case .followPath:
                            temporal = true
                        case .limitLocation, .limitRotation:
                            break
                        }
                    }
                    pending.append(.solve(id, dependencies: dependencies, temporal: temporal))
                    if hasBone { followBones(of: obj) }
                    for dependency in dependencies.reversed() { pending.append(.visit(dependency)) }

                case .visitRig(let id):
                    if plan.skeletons[id] != nil { continue }
                    if let first = visitingRigs[id] {
                        throw WorldEvaluationError("EVAL_CONSTRAINT_CYCLE", id, circle(from: first, back: .skeleton(id)))
                    }
                    guard let skeleton = snapshot.skeletons[id] else {
                        throw WorldEvaluationError("EVAL_MISSING_DEPENDENCY", id, "Missing skeleton of an attached object.")
                    }
                    visitingRigs[id] = path.count
                    path.append(.skeleton(id))
                    pending.append(.solveRig(id))
                    for target in skeleton.followedObjects.reversed() where snapshot.objects[target] != nil { pending.append(.visit(target)) }

                case .solveRig(let id):
                    visitingRigs[id] = nil
                    path.removeLast()
                    if rigCurves == nil { rigCurves = snapshot.rigCurves }
                    plan.skeletons[id] = try SkinningEvaluator.checkedSkeleton(snapshot.skeletons[id]!, pose: pose,
                        objectWorldMatrices: plan.matrices, curves: rigCurves ?? [:])

                case .solve(let id, let dependencies, let temporal):
                    visiting[id] = nil
                    path.removeLast()
                    let obj = effective(snapshot.objects[id]!)
                    let local = pose.objectTransforms[id] ?? obj.transform
                    let placement = obj.parentID == nil ? snapshot.placementTransform(for: obj.collectionID) : nil
                    let bones = held.isEmpty || !held.contains(id) ? [] : try BoneFrame.active(of: obj, in: plan, rigs: snapshot.skeletons)
                    if !bones.isEmpty { plan.bones[id] = bones }
                    var grounds: [ObjectID: GroundSurface] = [:]
                    for ground in obj.constraints.lazy.compactMap(ObjectRuleEvaluation.ground) where grounds[ground] == nil {
                        if known[ground] == nil { known[ground] = .some(GroundSurface.of(ground, in: snapshot, world: plan.matrices[ground]!, seconds: seconds)) }
                        grounds[ground] = known[ground] ?? nil
                    }
                    // Only the shape in its own space. Its height is measured later, with the whole place in the scene.
                    let underside = obj.hasRules && ObjectRuleEvaluation.stands(obj) ? Underside.of(id, in: snapshot, world: local.matrix, seconds: seconds) : nil
                    if previous != nil {
                        let input = TransformPlan.Input(local: local, parent: obj.parentID,
                            constraints: obj.constraints, curve: snapshot.curveSource(for: id), placement: placement, time: temporal ? pose.evaluatedTick : nil,
                            grounds: grounds.isEmpty && underside == nil ? [] : grounds.values.map(\.key).sorted() + [underside?.key ?? ""])
                        plan.inputs[id] = input
                        if let curve = input.curve {
                            plan.estimatedBytes += curve.points.count * MemoryLayout<CurvePoint>.stride
                        }
                        plan.estimatedBytes += 512 + obj.constraints.count * MemoryLayout<ObjectConstraint>.stride
                        for constraint in obj.constraints {
                            if case .childOf(_, let inverse) = constraint.kind {
                                plan.estimatedBytes += inverse.values.count * MemoryLayout<Double>.stride
                            }
                            if !bones.isEmpty, let attachment = constraint.kind.attachment {
                                plan.estimatedBytes += (attachment.offset.values.count + 16) * MemoryLayout<Double>.stride
                            }
                            if case .followPath(let points, _, _, _, _) = constraint.kind {
                                plan.estimatedBytes += points.count * MemoryLayout<SIMD3<Double>>.stride
                            }
                        }
                        if let reusable, reusable.inputs[id] == input, bones.isEmpty && reusable.bones.isEmpty || reusable.bones[id] ?? [] == bones,
                           !dependencies.contains(where: changed.contains),
                           let matrix = reusable.matrices[id], let signs = reusable.signs[id] {
                            plan.matrices[id] = matrix
                            plan.signs[id] = signs
                            if let notes = reusable.ruleNotes[id] { plan.ruleNotes[id] = notes }
                            continue
                        }
                        changed.insert(id)
                    }
                    plan.recomputed += 1
                    var matrix = local.matrix
                    var signs = axisSigns(local.scale)
                    if let parent = obj.parentID {
                        matrix = plan.matrices[parent]! * matrix
                        signs *= plan.signs[parent]!
                    } else if let placement {
                        matrix = placement.matrix * matrix
                        signs *= axisSigns(placement.scale)
                    }
                    if !obj.constraints.isEmpty {
                        do {
                            let parent = obj.parentID.flatMap { plan.matrices[$0] } ?? placement?.matrix
                            let roles = bones.isEmpty ? BoneFrame.Roles() : BoneFrame.roles(bones, of: obj, parent: parent)
                            var rules = obj.hasRules ? ObjectRuleEvaluation(obj, snapshot: snapshot, worlds: plan.matrices, signs: plan.signs, bones: roles,
                                                                            parent: parent ?? matrix_identity_double4x4, grounds: grounds, underside: underside) : nil
                            matrix = try apply(obj, snapshot: snapshot, currentWorld: matrix, worldMatrices: plan.matrices,
                                bones: roles, timeSeconds: seconds, scaleSigns: plan.signs, signs: &signs, rules: &rules)
                            if let notes = rules?.notes, !notes.isEmpty { plan.ruleNotes[id] = notes }
                        } catch {
                            throw WorldEvaluationError("EVAL_INVALID_CONSTRAINT", id,
                                "Cannot solve constraints on '\(obj.name)': \(error.localizedDescription)")
                        }
                    }
                    guard matrix.isFinite, local.isValid else {
                        throw WorldEvaluationError("EVAL_INVALID_CONSTRAINT", id, "Invalid transform on '\(obj.name)'.")
                    }
                    plan.matrices[id] = matrix
                    plan.signs[id] = signs
                }
            }
        }

        for id in snapshot.objectOrder where snapshot.objects[id] != nil && plan.matrices[id] == nil {
            try visit(id)
        }
        if plan.matrices.count < snapshot.objects.count {
            for id in snapshot.objects.keys.sorted() where plan.matrices[id] == nil { try visit(id) }
        }
        for id in plan.ruleNotes.keys.sorted() { plan.missing += plan.ruleNotes[id]! }
        return plan
    }

    private static func axisSigns(_ scale: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(scale.x < 0 ? -1 : 1, scale.y < 0 ? -1 : 1, scale.z < 0 ? -1 : 1)
    }

    // A reflected TRS has multiple decompositions. Retain authored axis signs
    // instead of moving the reflection to X when copying rotation or scale.
    static func decompose(_ matrix: simd_double4x4, signs: SIMD3<Double>) throws -> Transform {
        var corrected = matrix
        corrected.columns.0 *= signs.x
        corrected.columns.1 *= signs.y
        corrected.columns.2 *= signs.z
        var result = try Transform.decompose(matrix: corrected)
        result.scale *= signs
        return result
    }

    private static func apply(
        _ obj: SceneObject, snapshot: DocumentSnapshot, currentWorld: simd_double4x4,
        worldMatrices: [ObjectID: simd_double4x4], bones: BoneFrame.Roles, timeSeconds: Double,
        scaleSigns: [ObjectID: SIMD3<Double>], signs: inout SIMD3<Double>,
        rules: inout ObjectRuleEvaluation?
    ) throws -> simd_double4x4 {
        // Preserve full affine transforms at each Child Of boundary. Ordinary
        // constraints between them keep their existing axis-sign convention.
        let active = obj.constraints.filter { $0.enabled && $0.influence > 0 }
        var world = currentWorld
        var start = 0
        var nextBone = 0
        for i in active.indices {
            let carrier: simd_double4x4
            switch active[i].kind {
            case .childOf(let target, let inverse):
                guard let parent = worldMatrices[target] else {
                    throw PolyCoreError.invalidOperation("Unresolved Carried By target.")
                }
                carrier = parent * inverse.matrix
            case .attachToBone:
                guard nextBone < bones.carriers.count else { throw PolyCoreError.invalidOperation("Unresolved bone.") }
                carrier = bones.carriers[nextBone]
                nextBone += 1
            default: continue
            }
            world = try applyChannels(active[start..<i], snapshot: snapshot, currentWorld: world,
                worldMatrices: worldMatrices, bones: bones.targets, timeSeconds: timeSeconds, scaleSigns: scaleSigns, signs: &signs, rules: &rules)
            let previous = world
            world = try ChildOfMotion.blend(from: previous, to: carrier * previous,
                                            influence: active[i].influence)
            if (previous.determinant < 0) != (world.determinant < 0) { signs = -signs }
            start = i + 1
        }
        return try applyChannels(active[start...], snapshot: snapshot, currentWorld: world,
            worldMatrices: worldMatrices, bones: bones.targets, timeSeconds: timeSeconds, scaleSigns: scaleSigns, signs: &signs, rules: &rules)
    }

    private static func applyChannels(
        _ constraints: ArraySlice<ObjectConstraint>, snapshot: DocumentSnapshot, currentWorld: simd_double4x4,
        worldMatrices: [ObjectID: simd_double4x4], bones: [UUID: simd_double4x4], timeSeconds: Double,
        scaleSigns: [ObjectID: SIMD3<Double>], signs: inout SIMD3<Double>,
        rules: inout ObjectRuleEvaluation?
    ) throws -> simd_double4x4 {
        func target(_ id: ObjectID?, _ constraint: ObjectConstraint) throws -> (matrix: simd_double4x4, signs: SIMD3<Double>) {
            if constraint.targetBone != nil {
                guard let bone = bones[constraint.id] else { throw PolyCoreError.invalidOperation("Unresolved bone.") }
                return (bone, bone.determinant < 0 ? SIMD3(-1, 1, 1) : .one)
            }
            guard let id, let matrix = worldMatrices[id], let signs = scaleSigns[id] else {
                throw PolyCoreError.invalidOperation("Unresolved constraint target.")
            }
            return (matrix, signs)
        }

        guard !constraints.isEmpty else { return currentWorld }
        defer { rules?.unturned = nil }
        let editsBasis = constraints.contains { c in
            switch c.kind {
            case .trackTo, .copyRotation, .copyScale, .limitRotation: return true
            case .rule(let rule): return ObjectRuleEvaluation.turns(rule)
            case .followCurve(_, _, _, let align), .followPath(_, _, _, _, let align): return align
            default: return false
            }
        }
        var pos = currentWorld.transformPoint(.zero)
        let basis = editsBasis ? try decompose(currentWorld, signs: signs) : Transform.identity
        var rot = basis.rotation
        var scl = basis.scale
        if !editsBasis { rules?.unturned = currentWorld }
        var solved = constraints.startIndex
        for (index, c) in zip(constraints.indices, constraints) where index >= solved {
            let w = c.influence
            switch c.kind {
            case .rule:
                let run = ObjectRuleEvaluation.run(constraints, from: index)
                solved = run.endIndex
                if let made = try rules?.apply(run, to: Transform(translation: pos, rotation: rot, scale: scl)) { (pos, rot, scl) = (made.translation, made.rotation, made.scale) }
            case .childOf, .attachToBone:
                throw PolyCoreError.invalidOperation("\(c.kind.displayName) must be evaluated as a matrix constraint.")
            case .orbitAround(let targetID, let radius, let speedDeg, let axis, let phaseDeg):
                let center = targetID == nil && c.targetBone == nil ? .zero : try target(targetID, c).matrix.transformPoint(.zero)
                let angleRad = (phaseDeg + speedDeg * timeSeconds) * .pi / 180.0
                guard angleRad.isFinite, radius.isFinite else {
                    throw PolyCoreError.invalidOperation("Invalid orbit angle or radius.")
                }
                let r = max(0.0, radius)
                let offset: SIMD3<Double>
                switch axis {
                case .y: offset = SIMD3<Double>(cos(angleRad) * r, 0.0, sin(angleRad) * r)
                case .x: offset = SIMD3<Double>(0.0, cos(angleRad) * r, sin(angleRad) * r)
                case .z: offset = SIMD3<Double>(cos(angleRad) * r, sin(angleRad) * r, 0.0)
                }
                let targetPos = center + offset
                pos = pos + (targetPos - pos) * w

            case .copyLocation(let targetID, let ux, let uy, let uz, let offset):
                let tp = try target(targetID, c).matrix.transformPoint(.zero) + offset
                var desired = pos
                if ux { desired.x = tp.x }
                if uy { desired.y = tp.y }
                if uz { desired.z = tp.z }
                pos = pos + (desired - pos) * w

            case .copyRotation(let targetID, let ux, let uy, let uz):
                let source = try target(targetID, c)
                let tRot = try decompose(source.matrix, signs: source.signs).rotation
                let desiredRot: Quatd
                if ux && uy && uz {
                    desiredRot = tRot
                } else {
                    let curE = rot.toEulerXYZDegrees()
                    let tE = tRot.toEulerXYZDegrees()
                    let blended = SIMD3<Double>(ux ? tE.x : curE.x, uy ? tE.y : curE.y, uz ? tE.z : curE.z)
                    desiredRot = eulerXYZToQuat(blended)
                }
                rot = Quatd.slerp(rot, desiredRot, t: w)

            case .copyScale(let targetID, let ux, let uy, let uz):
                let source = try target(targetID, c)
                let tScl = try decompose(source.matrix, signs: source.signs).scale
                var desired = scl
                if ux { desired.x = tScl.x }
                if uy { desired.y = tScl.y }
                if uz { desired.z = tScl.z }
                scl = scl + (desired - scl) * w

            case .limitLocation(let minV, let maxV):
                var desired = pos
                if let mn = minV {
                    desired = SIMD3<Double>(max(desired.x, mn.x), max(desired.y, mn.y), max(desired.z, mn.z))
                }
                if let mx = maxV {
                    desired = SIMD3<Double>(min(desired.x, mx.x), min(desired.y, mx.y), min(desired.z, mx.z))
                }
                pos = pos + (desired - pos) * w

            case .limitRotation(let minD, let maxD):
                var e = rot.toEulerXYZDegrees()
                if let mn = minD {
                    e = SIMD3<Double>(max(e.x, mn.x), max(e.y, mn.y), max(e.z, mn.z))
                }
                if let mx = maxD {
                    e = SIMD3<Double>(min(e.x, mx.x), min(e.y, mx.y), min(e.z, mx.z))
                }
                let desiredRot = eulerXYZToQuat(e)
                rot = Quatd.slerp(rot, desiredRot, t: w)

            case .trackTo(let targetID, let trackAxis, let upAxis):
                let targetPos = try target(targetID, c).matrix.transformPoint(.zero)
                let dir = targetPos - pos
                let len = simd_length(dir)
                guard len > 1e-8 else { continue }
                let aimDir = dir / len
                let upRef = upAxis.unitVector
                let lookRot = buildTrackToQuaternion(aimDir: aimDir, trackAxis: trackAxis, upRef: upRef)
                rot = Quatd.slerp(rot, lookRot, t: w)

            case .followCurve(let id, let speed, let phase, let align):
                guard let path = snapshot.curveSource(for: id) else {
                    throw PolyCoreError.invalidOperation("Follow a Curve requires an editable curve target.")
                }
                let world = try target(id, c).matrix
                let frame = try path.pointAndTangent(at: phase + speed * timeSeconds)
                pos += (world.transformPoint(frame.point) - pos) * w
                if align {
                    let direction = simd_normalize(world.transformDirection(frame.tangent))
                    let pathRot = buildTrackToQuaternion(aimDir: direction, trackAxis: .negZ, upRef: SIMD3(0, 1, 0))
                    rot = Quatd.slerp(rot, pathRot, t: w)
                }

            case .followPath(let controlPoints, let cyclic, let speed, let phase, let alignToTangent):
                let t = phase + speed * timeSeconds
                guard t.isFinite, controlPoints.count >= 2, controlPoints.allSatisfy({ $0.isFinite }) else {
                    throw PolyCoreError.invalidOperation("Invalid follow path controls or time.")
                }
                let (pt, tan) = SplineCurveBuilder.samplePointAndTangent(controlPoints: controlPoints, cyclic: cyclic, t: t)
                pos = pos + (pt - pos) * w
                if alignToTangent {
                    let pathRot = buildTrackToQuaternion(aimDir: tan, trackAxis: .negZ, upRef: SIMD3<Double>(0, 1, 0))
                    rot = Quatd.slerp(rot, pathRot, t: w)
                }
            }
        }
        guard pos.isFinite else { throw TransformError.nonFiniteValues("constraint position") }
        if editsBasis {
            let transform = Transform(translation: pos, rotation: rot, scale: scl)
            try transform.validate()
            signs = axisSigns(scl)
            return transform.matrix
        }
        // Position-only constraints must not discard shear introduced by parents.
        var result = currentWorld
        result.columns.3 = SIMD4(pos, 1)
        return result
    }

    private static func eulerXYZToQuat(_ deg: SIMD3<Double>) -> Quatd {
        let qx = Quatd(axis: SIMD3<Double>(1, 0, 0), angleDegrees: deg.x)
        let qy = Quatd(axis: SIMD3<Double>(0, 1, 0), angleDegrees: deg.y)
        let qz = Quatd(axis: SIMD3<Double>(0, 0, 1), angleDegrees: deg.z)
        return (qz * qy * qx).normalized() ?? .identity
    }

    private static func buildTrackToQuaternion(aimDir: SIMD3<Double>, trackAxis: TrackAimAxis, upRef: SIMD3<Double>) -> Quatd {
        // Compute standard camera basis where -Z points along aimDir (standard for cameras & lights in MacPoly!)
        let worldUp = abs(simd_dot(aimDir, upRef)) > 0.995
            ? (abs(aimDir.z) < 0.9 ? SIMD3<Double>(0, 0, 1) : SIMD3<Double>(1, 0, 0))
            : upRef
        let zAxisNeg = -aimDir
        let xAxis = simd_normalize(simd_cross(worldUp, zAxisNeg))
        let yAxis = simd_normalize(simd_cross(zAxisNeg, xAxis))
        let baseRotMat = simd_double3x3(xAxis, yAxis, zAxisNeg)
        let baseQ = simd_quatd(baseRotMat)
        let camQuat = Quatd(x: baseQ.imag.x, y: baseQ.imag.y, z: baseQ.imag.z, w: baseQ.real).normalized() ?? .identity

        // Adjust local axis mapping if trackAxis != .negZ
        let axisCorrection: Quatd
        switch trackAxis {
        case .negZ: axisCorrection = .identity
        case .posZ: axisCorrection = Quatd(axis: SIMD3<Double>(0, 1, 0), angleDegrees: 180.0)
        case .posX: axisCorrection = Quatd(axis: SIMD3<Double>(0, 1, 0), angleDegrees: 90.0)
        case .negX: axisCorrection = Quatd(axis: SIMD3<Double>(0, 1, 0), angleDegrees: -90.0)
        case .posY: axisCorrection = Quatd(axis: SIMD3<Double>(1, 0, 0), angleDegrees: -90.0)
        case .negY: axisCorrection = Quatd(axis: SIMD3<Double>(1, 0, 0), angleDegrees: 90.0)
        }
        return (camQuat * axisCorrection).normalized() ?? camQuat
    }
}

/// What a figure moves by itself: its bones, its goals, its shapes and what its bones hold, but not its way through the scene.
struct Companion {
    let rig: SkeletonID, figure: ObjectID?
    /// Objects whose keys belong to the figure: goals, and what hangs on its bones. Below a bone, their keys go along with it.
    private(set) var things: Set<ObjectID>
    /// The rules that hold them. Picking up and letting go are keys of these.
    private(set) var holds = Set<UUID>()

    private init(_ rig: SkeletonResource, held: [SkeletonID: [ObjectID]], in scene: DocumentSnapshot) {
        self.rig = rig.id
        let owner = rig.carrier?.objectID
        figure = owner
        things = Set(rig.ikConstraints.flatMap(\.objectIDs).filter { scene.objects[$0]?.parentID == owner })
        for id in held[rig.id] ?? [] {
            things.insert(id)
            holds.formUnion(scene.objects[id]?.constraints.filter { $0.kind.attachment?.bone.skeletonID == rig.id }.map(\.id) ?? [])
        }
        // A rider's own clip can say where the rider gets on and off.
        if let owner, let object = scene.objects[owner], object.isAttachedToBone {
            things.insert(owner)
            holds.formUnion(object.constraints.filter { $0.kind.attachment != nil }.map(\.id))
        }
    }

    /// All that plays at a tick of the shown clip. Figures that it leaves alone come first, each repeating its own clip at that
    /// clip's length, so the shown clip has the last word on everything it has keys for.
    static func samples(of clip: AnimationClip, at tick: Int64, in scene: DocumentSnapshot) -> [(sample: ActionSample, part: Companion?)] {
        all(beside: clip, in: scene).flatMap { part, own, ahead in own.actionSamples(at: own.repeated(tick - clip.startTick + ahead)).map { ($0, part) } }
            + clip.actionSamples(at: tick).map { ($0, nil) }
    }

    static func all(beside clip: AnimationClip, in scene: DocumentSnapshot) -> [(part: Companion, clip: AnimationClip, ahead: Int64)] {
        let found = scene.companions(of: clip)
        guard !found.isEmpty else { return [] }
        var held = [SkeletonID: [ObjectID]]()
        for (id, object) in scene.objects where object.isAttachedToBone {
            for rig in Set(object.constraints.compactMap { $0.kind.attachment?.bone.skeletonID }) { held[rig, default: []].append(id) }
        }
        return found.map { (Companion($0.rig, held: held, in: scene), $0.clip, $0.ahead) }
    }

    func contains(_ target: TrackTarget) -> Bool {
        switch target {
        case .jointTranslation(rig, _), .jointRotation(rig, _), .jointScale(rig, _): true
        case .shapeKeyWeight(let id, _): id == figure
        case .objectTranslation(let id), .objectRotation(let id), .objectScale(let id): things.contains(id)
        default: false
        }
    }

    func contains(_ path: AnimatedPath) -> Bool {
        switch path.channel {
        case .constraintInfluence: path.element.map(holds.contains) == true
        case .jointX, .jointY, .jointZ: path.owner == rig.rawValue
        case .shapeWeight, .faceControlX, .faceControlY: path.owner == figure?.rawValue
        case .locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ: things.contains(ObjectID(rawValue: path.owner))
        default: false
        }
    }
}

private extension AnimationClip {
    /// The tick of this clip after `time` has passed, when it plays over and over.
    func repeated(_ time: Int64) -> Int64 {
        let length = (terminalKeyTick ?? tick(atFrame: endFrame + 1)) - startTick
        guard length > 0 else { return startTick }
        let rest = time % length
        return startTick + (rest < 0 ? rest + length : rest)
    }
}
