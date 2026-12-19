import Foundation
import simd

// MARK: - V2.3 One-Click 360° Turntable Animation Generator

public enum TurntableMode: String, CaseIterable, Codable, Sendable, Hashable {
    /// Orbits a dedicated 50mm turntable camera 360° smoothly around the visible scene subject.
    case orbitCamera
    /// Spins a target object 360° cleanly around the +Y axis in place.
    case spinObject
}

public struct TurntablePlan: Sendable {
    public let clip: AnimationClip
    public let cameraObject: SceneObject?
    public let subjectCenter: SIMD3<Double>
    public let orbitRadius: Double
    public let frameCount: Int
    public let fps: Int
}

public enum TurntableGenerator {
    public static func makeAtomicCommand(
        for snapshot: DocumentSnapshot,
        mode: TurntableMode = .orbitCamera,
        targetObjectID: ObjectID? = nil,
        frameCount: Int = 72,
        fps: Int = 24,
        elevationDegrees: Double = 18.0,
        focalLengthMM: Double = 50.0,
        clipName: String = "Turntable360"
    ) throws -> (command: DocumentCommand, plan: TurntablePlan) {
        let clampedFrames = max(12, min(600, frameCount))
        let clampedFPS = max(TimeClock.minFPS, min(TimeClock.maxFPS, fps))

        // Compute world bounds of visible subject meshes (excluding StudioStage_Cyclorama)
        var bMin = SIMD3<Double>(repeating: Double.greatestFiniteMagnitude)
        var bMax = SIMD3<Double>(repeating: -Double.greatestFiniteMagnitude)
        var found = false
        for oid in snapshot.objectOrder {
            guard let obj = snapshot.objects[oid],
                  obj.viewportVisible,
                  !obj.name.hasPrefix(StudioStageBuilder.objectNamePrefix),
                  case .mesh(let mData) = obj.kind,
                  let mesh = snapshot.meshes[mData.meshID],
                  mesh.bounds.isValid else { continue }
            let wm = snapshot.worldMatrix(objectID: oid)
            let lo = mesh.bounds.min, hi = mesh.bounds.max
            for cx in [lo.x, hi.x] {
                for cy in [lo.y, hi.y] {
                    for cz in [lo.z, hi.z] {
                        let wp4 = wm * SIMD4<Double>(cx, cy, cz, 1.0)
                        let wp = SIMD3<Double>(wp4.x, wp4.y, wp4.z)
                        bMin = simd_min(bMin, wp)
                        bMax = simd_max(bMax, wp)
                    }
                }
            }
            found = true
        }
        if !found {
            bMin = SIMD3<Double>(-1, 0, -1)
            bMax = SIMD3<Double>(1, 2, 1)
        }
        let center = (bMin + bMax) * 0.5
        let radius = max(0.75, simd_length(bMax - bMin) * 0.5)
        let orbitDist = radius * 3.35

        var cmds: [DocumentCommand] = []
        var tracks: [AnimationTrack] = []
        var createdCam: SceneObject? = nil

        switch mode {
        case .orbitCamera:
            let elevRad = max(-60.0, min(80.0, elevationDegrees)) * .pi / 180.0
            let horizDist = orbitDist * cos(elevRad)
            let heightOffset = orbitDist * sin(elevRad)

            func cameraTransformAt(fraction t: Double) -> Transform {
                let angle = t * 2.0 * .pi
                let eye = center + SIMD3<Double>(sin(angle) * horizDist, heightOffset, cos(angle) * horizDist)
                return CameraMath.cameraWorldTransform(eye: eye, target: center)
            }

            let camID = ObjectID()
            let initialXform = cameraTransformAt(fraction: 0.0)
            let camObj = SceneObject(
                id: camID,
                name: "TurntableCamera",
                collectionID: snapshot.rootCollectionID,
                transform: initialXform,
                kind: .camera(CameraData(
                    projection: .perspective(focalLengthMM: max(12.0, min(200.0, focalLengthMM))),
                    nearClip: max(0.02, radius * 0.01),
                    farClip: max(500.0, radius * 120.0)
                ))
            )
            createdCam = camObj
            cmds.append(.addObject(object: camObj, mesh: nil, meshName: nil))
            cmds.append(.setActiveCamera(camID))

            // Sample dense keyframes (every 3 frames + exact terminal frame) for smooth circular orbit without linear chord sag
            let step = max(1, min(3, clampedFrames / 12))
            var transKeys: [Keyframe] = []
            var rotKeys: [Keyframe] = []
            var prevQ: Quatd? = nil
            var f = 0
            while f <= clampedFrames {
                let frac = Double(f) / Double(clampedFrames)
                let xf = cameraTransformAt(fraction: frac)
                let tick = TimeClock.frameToTicks(frame: f, fps: clampedFPS)
                let qNorm = xf.rotation.normalized() ?? .identity
                let qCont = prevQ.map { qNorm.ensuredSignContinuity(relativeTo: $0) } ?? qNorm
                prevQ = qCont
                transKeys.append(Keyframe(tick: tick, value: .vec3(xf.translation), interpolation: .linear))
                rotKeys.append(Keyframe(tick: tick, value: .quat(qCont), interpolation: .linear))
                if f == clampedFrames { break }
                f = min(clampedFrames, f + step)
            }
            tracks.append(AnimationTrack(target: .objectTranslation(camID), keyframes: transKeys))
            tracks.append(AnimationTrack(target: .objectRotation(camID), keyframes: rotKeys))

        case .spinObject:
            let resolvedID: ObjectID?
            if let tid = targetObjectID, snapshot.objects[tid] != nil {
                resolvedID = tid
            } else {
                resolvedID = snapshot.objectOrder.first { oid in
                    guard let o = snapshot.objects[oid], o.viewportVisible else { return false }
                    return o.kind.meshData != nil && !o.name.hasPrefix(StudioStageBuilder.objectNamePrefix)
                }
            }
            guard let oid = resolvedID, let obj = snapshot.objects[oid] else {
                throw PolyCoreError.invalidOperation("No visible mesh object available for turntable spin.")
            }
            let baseRot = obj.transform.rotation.normalized() ?? .identity
            // 5 key points (0°, 90°, 180°, 270°, 360°) with quaternion sign continuity for exact linear 360° spin!
            let quarters = 8
            var rotKeys: [Keyframe] = []
            var prevQ: Quatd? = nil
            for qIdx in 0...quarters {
                let frameNum = Int((Double(qIdx) / Double(quarters) * Double(clampedFrames)).rounded())
                let angleRad = (Double(qIdx) / Double(quarters)) * 2.0 * .pi
                let spinQ = Quatd(axis: SIMD3<Double>(0, 1, 0), angleRadians: angleRad)
                let combined = (spinQ * baseRot).normalized() ?? .identity
                let qCont = prevQ.map { combined.ensuredSignContinuity(relativeTo: $0) } ?? combined
                prevQ = qCont
                let tick = TimeClock.frameToTicks(frame: frameNum, fps: clampedFPS)
                rotKeys.append(Keyframe(tick: tick, value: .quat(qCont), interpolation: .linear))
            }
            tracks.append(AnimationTrack(target: .objectRotation(oid), keyframes: rotKeys))
        }

        let clip = AnimationClip(
            name: clipName,
            fps: clampedFPS,
            startFrame: 0,
            endFrame: clampedFrames - 1,
            terminalKeyFrame: clampedFrames,
            tracks: tracks
        )
        cmds.append(.createClip(clip: clip))
        var rs = snapshot.renderSettings
        rs.activeClipID = clip.id
        if let cam = createdCam {
            rs.activeCameraID = cam.id
        }
        cmds.append(.updateRenderSettings(rs))

        let plan = TurntablePlan(
            clip: clip,
            cameraObject: createdCam,
            subjectCenter: center,
            orbitRadius: orbitDist,
            frameCount: clampedFrames,
            fps: clampedFPS
        )
        return (.batch(commands: cmds, label: "Create 360° Turntable (\(mode.rawValue))"), plan)
    }
}
