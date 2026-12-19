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
    public var shapeKeyWeights: [ShapeKeyID: Double]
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
        let fps = clipID.flatMap { snapshot.clips[$0]?.fps } ?? 24
        let tick = TimeClock.frameToTicks(frame: frame, fps: fps)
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
        let fps = clipID.flatMap { snapshot.clips[$0]?.fps } ?? 24
        let tick = TimeClock.frameToTicks(frame: frame, fps: fps)
        return evaluateWithDiagnostics(snapshot: snapshot, clipID: clipID, tick: tick)
    }

    /// Evaluates the pose at `tick` and returns any animation diagnostics.
    public static func evaluateWithDiagnostics(
        snapshot: DocumentSnapshot,
        clipID: ClipID?,
        tick: Int64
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
        var shapeKeyWeights: [ShapeKeyID: Double] = [:]

        // 2. Apply keyed tracks deterministically.
        for track in clip.tracks {
            guard !track.keyframes.isEmpty else { continue }
            let sortedKeys = ensureSortedKeyframes(track.keyframes)

            switch track.target {
            case .objectTranslation(let oid):
                guard let object = snapshot.objects[oid] else { continue }
                let rest = objectTransforms[oid]?.translation ?? object.transform.translation
                let sampled = sampleVec3(
                    keyframes: sortedKeys,
                    at: tick,
                    defaultValue: rest,
                    trackID: track.id,
                    diagnostics: &diagnostics
                )
                if sampled.isFinite {
                    objectTransforms[oid]?.translation = sampled
                }

            case .objectRotation(let oid):
                guard let object = snapshot.objects[oid] else { continue }
                let rest = objectTransforms[oid]?.rotation ?? object.transform.rotation
                let sampled = sampleQuaternion(
                    keyframes: sortedKeys,
                    at: tick,
                    defaultValue: rest,
                    trackID: track.id,
                    diagnostics: &diagnostics
                )
                objectTransforms[oid]?.rotation = sampled

            case .objectScale(let oid):
                guard let object = snapshot.objects[oid] else { continue }
                let rest = objectTransforms[oid]?.scale ?? object.transform.scale
                let scaleIssues = validateScaleTrack(track)
                if !scaleIssues.isEmpty {
                    diagnostics.append(contentsOf: scaleIssues)
                }
                let sampled = sampleVec3(
                    keyframes: sortedKeys,
                    at: tick,
                    defaultValue: rest,
                    trackID: track.id,
                    diagnostics: &diagnostics
                )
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
                let sampled = sampleScalar(
                    keyframes: sortedKeys,
                    at: tick,
                    defaultValue: rest,
                    trackID: track.id,
                    diagnostics: &diagnostics
                )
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
                let sampled = sampleScalar(
                    keyframes: sortedKeys,
                    at: tick,
                    defaultValue: rest,
                    trackID: track.id,
                    diagnostics: &diagnostics
                )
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
                      let joint = skeleton.joints.first(where: { $0.id == jointID }) else { continue }
                let rest = skeleton.poseOverrides[jointID]?.translation ?? joint.restLocalTransform.translation
                let sampled = sampleVec3(
                    keyframes: sortedKeys,
                    at: tick,
                    defaultValue: rest,
                    trackID: track.id,
                    diagnostics: &diagnostics
                )
                if sampled.isFinite {
                    jointTranslations[jointID] = sampled
                }

            case .jointRotation(let skeletonID, let jointID):
                guard let skeleton = snapshot.skeletons[skeletonID],
                      let joint = skeleton.joints.first(where: { $0.id == jointID }) else { continue }
                let rest = skeleton.poseOverrides[jointID]?.rotation ?? joint.restLocalTransform.rotation
                let sampled = sampleQuaternion(
                    keyframes: sortedKeys,
                    at: tick,
                    defaultValue: rest,
                    trackID: track.id,
                    diagnostics: &diagnostics
                )
                jointRotations[jointID] = sampled

            case .shapeKeyWeight(let oid, let shapeKeyID):
                guard let object = snapshot.objects[oid],
                      case .mesh(let meshData) = object.kind else { continue }
                let rest = meshData.shapeKeys.first(where: { $0.id == shapeKeyID })?.weight ?? 0.0
                let sampled = sampleScalar(
                    keyframes: sortedKeys,
                    at: tick,
                    defaultValue: rest,
                    trackID: track.id,
                    diagnostics: &diagnostics
                )
                if !sampled.isFinite {
                    diagnostics.append(DiagnosticItem(
                        code: "ANIM_NONFINITE_VALUE",
                        severity: .error,
                        message: "Shape key weight track on '\(object.name)' evaluated to a non-finite value.",
                        targetEntity: track.id.uuidString,
                        suggestedAction: "Fix invalid keyframe values or tangents on the shape key weight track."
                    ))
                } else {
                    shapeKeyWeights[shapeKeyID] = max(0.0, min(1.0, sampled))
                }
            }
        }

        let pose = EvaluatedPose(
            objectTransforms: objectTransforms,
            lightIntensities: lightIntensities,
            cameraFocalLengths: cameraFocalLengths,
            jointTranslations: jointTranslations,
            jointRotations: jointRotations,
            shapeKeyWeights: shapeKeyWeights,
            evaluatedTick: tick,
            clipID: clipID
        )
        return AnimationEvaluationResult(pose: pose, diagnostics: diagnostics)
    }

    // MARK: - Looping Playback Time Helper (ANIM-01 / ANIM-02)

    /// Maps monotonic elapsed seconds to a looped tick within `[startFrame, cycleEnd)` without duplicating
    /// the seamless boundary frame (e.g. for frames 0...47 with `terminalKeyFrame = 48`, elapsed 2.0s wraps to frame 0).
    public static func playbackTick(
        forElapsedSeconds elapsedSeconds: Double,
        clip: AnimationClip
    ) -> Int64 {
        let startTick = clip.startTick
        guard elapsedSeconds.isFinite else { return startTick }

        let boundaryFrame: Int
        if let terminal = clip.terminalKeyFrame, terminal > clip.startFrame {
            boundaryFrame = max(terminal, clip.endFrame + 1)
        } else {
            boundaryFrame = clip.endFrame + 1
        }

        let cycleEndTick = TimeClock.frameToTicks(frame: boundaryFrame, fps: clip.fps)
        let cycleTicks = cycleEndTick - startTick
        guard cycleTicks > 0 else { return startTick }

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
        return startTick + remainder
    }

    // MARK: - World Transform Hierarchy (SCN-01)

    /// Computes world matrices `world = parentWorld * T * R * S` for all objects in topological parent-before-child order.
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
            case .objectScale:
                diagnostics.append(contentsOf: validateScaleTrack(track))
            case .objectRotation, .jointRotation:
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
    public static func validateScaleTrack(_ track: AnimationTrack) -> [DiagnosticItem] {
        guard case .objectScale = track.target else { return [] }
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

            let dt = TimeClock.ticksToSeconds(k1.tick - k0.tick)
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

                // 2. Analytic cubic Hermite interior extrema check for overshoot across zero
                if k0.interpolation == .cubicHermite && dt > 0.0 {
                    let m0 = tangentComponent(k0.outTangent, index: axis)
                    let m1 = tangentComponent(k1.inTangent, index: axis)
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

    /// Evaluates a scalar track at `tick` (holding endpoints outside the keyframe range).
    public static func sampleScalar(
        track: AnimationTrack,
        at tick: Int64,
        defaultValue: Double
    ) -> Double {
        var ignored: [DiagnosticItem] = []
        return sampleScalar(
            keyframes: ensureSortedKeyframes(track.keyframes),
            at: tick,
            defaultValue: defaultValue,
            trackID: track.id,
            diagnostics: &ignored
        )
    }

    /// Evaluates a vector3 track at `tick` (holding endpoints outside the keyframe range).
    public static func sampleVec3(
        track: AnimationTrack,
        at tick: Int64,
        defaultValue: SIMD3<Double>
    ) -> SIMD3<Double> {
        var ignored: [DiagnosticItem] = []
        return sampleVec3(
            keyframes: ensureSortedKeyframes(track.keyframes),
            at: tick,
            defaultValue: defaultValue,
            trackID: track.id,
            diagnostics: &ignored
        )
    }

    /// Evaluates a quaternion rotation track at `tick` (holding endpoints outside the keyframe range).
    public static func sampleQuaternion(
        track: AnimationTrack,
        at tick: Int64,
        defaultValue: Quatd
    ) -> Quatd {
        var ignored: [DiagnosticItem] = []
        return sampleQuaternion(
            keyframes: ensureSortedKeyframes(track.keyframes),
            at: tick,
            defaultValue: defaultValue,
            trackID: track.id,
            diagnostics: &ignored
        )
    }

    // MARK: - Internal Sampling Math

    private static func sampleScalar(
        keyframes: [Keyframe],
        at tick: Int64,
        defaultValue: Double,
        trackID: TrackID,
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

        let spanTicks = k1.tick - k0.tick
        let u = Double(tick - k0.tick) / Double(spanTicks)

        switch k0.interpolation {
        case .step:
            return v0
        case .linear:
            return v0 + (v1 - v0) * u
        case .cubicHermite:
            let dt = TimeClock.ticksToSeconds(spanTicks)
            let m0 = tangentComponent(k0.outTangent, index: 0)
            let m1 = tangentComponent(k1.inTangent, index: 0)
            let value = evaluateCubicHermite(p0: v0, p1: v1, m0: m0, m1: m1, dt: dt, u: u)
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

    private static func sampleVec3(
        keyframes: [Keyframe],
        at tick: Int64,
        defaultValue: SIMD3<Double>,
        trackID: TrackID,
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

        let spanTicks = k1.tick - k0.tick
        let u = Double(tick - k0.tick) / Double(spanTicks)

        switch k0.interpolation {
        case .step:
            return v0
        case .linear:
            return v0 + (v1 - v0) * u
        case .cubicHermite:
            let dt = TimeClock.ticksToSeconds(spanTicks)
            let x = evaluateCubicHermite(
                p0: v0.x,
                p1: v1.x,
                m0: tangentComponent(k0.outTangent, index: 0),
                m1: tangentComponent(k1.inTangent, index: 0),
                dt: dt,
                u: u
            )
            let y = evaluateCubicHermite(
                p0: v0.y,
                p1: v1.y,
                m0: tangentComponent(k0.outTangent, index: 1),
                m1: tangentComponent(k1.inTangent, index: 1),
                dt: dt,
                u: u
            )
            let z = evaluateCubicHermite(
                p0: v0.z,
                p1: v1.z,
                m0: tangentComponent(k0.outTangent, index: 2),
                m1: tangentComponent(k1.inTangent, index: 2),
                dt: dt,
                u: u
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
        diagnostics: inout [DiagnosticItem]
    ) -> Quatd {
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

        let u = Double(tick - k0.tick) / Double(k1.tick - k0.tick)

        switch k0.interpolation {
        case .step:
            return q0
        case .linear:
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
