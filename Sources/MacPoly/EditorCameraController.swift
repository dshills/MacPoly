import Foundation
import simd
import PolyCore
import PolyEvaluation

// MARK: - Six Axis View Presets (UI-02)

public enum AxisViewPreset: String, CaseIterable, Sendable, Identifiable {
    case front = "Front"
    case back = "Back"
    case right = "Right"
    case left = "Left"
    case top = "Top"
    case bottom = "Bottom"

    public var id: String { rawValue }

    public var axisLabel: String {
        switch self {
        case .front: return "+Z"
        case .back: return "-Z"
        case .right: return "+X"
        case .left: return "-X"
        case .top: return "+Y"
        case .bottom: return "-Y"
        }
    }

    public var yawPitch: (yaw: Double, pitch: Double) {
        switch self {
        case .front: return (0.0, 0.0)
        case .back: return (.pi, 0.0)
        case .right: return (.pi * 0.5, 0.0)
        case .left: return (-.pi * 0.5, 0.0)
        case .top: return (0.0, .pi * 0.495)
        case .bottom: return (0.0, -.pi * 0.495)
        }
    }
}

// MARK: - Independent Editor Viewport Camera (UI-01 / UI-02 / SURF-03)

/// Tracks the viewport editor camera independently from authored scene cameras until explicitly linked.
public struct EditorCameraState: Sendable, Equatable {
    public var target: SIMD3<Double>
    /// Azimuth around +Y in radians (`0` places camera on `+Z` looking toward `-Z`).
    public var yaw: Double
    /// Elevation in radians clamped to `(-pi/2 + eps, pi/2 - eps)`.
    public var pitch: Double
    /// Orbit distance from `target` in meters.
    public var distance: Double
    public var isOrthographic: Bool
    /// Perspective focal length (36 mm horizontal sensor per `SURF-03`).
    public var focalLengthMM: Double
    /// Orthographic horizontal width in meters.
    public var orthoWidth: Double
    public var nearClip: Double
    public var farClip: Double
    /// When non-nil, the viewport renders through this authored scene camera.
    public var activeSceneCameraID: ObjectID?

    public static let minDistance: Double = 0.05
    public static let maxDistance: Double = 5000.0
    public static let maxPitch: Double = .pi * 0.495

    public init(
        target: SIMD3<Double> = .zero,
        yaw: Double = 0.62,
        pitch: Double = 0.42,
        distance: Double = 7.5,
        isOrthographic: Bool = false,
        focalLengthMM: Double = 36.0,
        orthoWidth: Double = 8.0,
        nearClip: Double = 0.05,
        farClip: Double = 1000.0,
        activeSceneCameraID: ObjectID? = nil
    ) {
        self.target = target
        self.yaw = yaw
        self.pitch = min(max(pitch, -Self.maxPitch), Self.maxPitch)
        self.distance = min(max(distance, Self.minDistance), Self.maxDistance)
        self.isOrthographic = isOrthographic
        self.focalLengthMM = focalLengthMM
        self.orthoWidth = orthoWidth
        self.nearClip = nearClip
        self.farClip = farClip
        self.activeSceneCameraID = activeSceneCameraID
    }

    public init(persisted: PersistedEditorCamera) {
        self.init(
            target: SIMD3<Double>(persisted.targetX, persisted.targetY, persisted.targetZ),
            yaw: persisted.yaw,
            pitch: persisted.pitch,
            distance: persisted.distance,
            isOrthographic: persisted.isOrthographic,
            focalLengthMM: persisted.focalLengthMM,
            orthoWidth: persisted.orthoWidth
        )
    }

    /// A free view from where a scene camera stands, orbiting whatever it looks at.
    init?(from world: simd_double4x4, camera: CameraData, subject: SIMD3<Double>, focus: Double? = nil, in packet: RenderPacket? = nil) {
        let eye = SIMD3(world.columns.3.x, world.columns.3.y, world.columns.3.z)
        let back = simd_normalize(SIMD3(world.columns.2.x, world.columns.2.y, world.columns.2.z))
        guard back.x.isFinite, back.y.isFinite, back.z.isFinite else { return nil }
        // A camera with depth blur knows what matters. Otherwise it is what stands in the middle of the picture, and
        // without anything there, the point on the line of sight that is level with the subject.
        var reach = simd_dot(eye - subject, back)
        if let focus {
            reach = focus
        } else if case .perspective(let focal) = camera.projection, let packet, let place = ViewSubject.Place(eye: eye, back: back, focalLengthMM: focal),
           let found = ViewSubject.find(from: place, in: packet) {
            reach = found.depth
        }
        let distance = min(max(reach > 0.1 ? reach : 5, Self.minDistance), Self.maxDistance)
        self.init(target: eye - back * distance, yaw: atan2(back.x, back.z), pitch: asin(min(max(back.y, -1), 1)), distance: distance)
        switch camera.projection {
        case .perspective(let focal): focalLengthMM = focal
        case .orthographic(let width):
            isOrthographic = true
            orthoWidth = width
        }
    }

    private var place: ViewSubject.Place? {
        let away = eyePosition - target
        guard !isOrthographic, activeSceneCameraID == nil, simd_length(away) > 0 else { return nil }
        return ViewSubject.Place(eye: eyePosition, back: simd_normalize(away), focalLengthMM: focalLengthMM)
    }

    /// The same view of a scene as when it was left. Views remembered before 2026-12-25 may turn around a point far behind
    /// or in front of what they show, so that point moves. Nil when such a view flew past everything and shows only the sky.
    func resumed(in packet: RenderPacket) -> EditorCameraState? {
        guard let place else { return self }
        guard !ViewSubject.isLost(at: place, in: packet) else { return nil }
        guard let found = ViewSubject.find(from: place, in: packet), !found.isBackdrop, !(0.5...2).contains(distance / found.depth) else { return self }
        var view = self
        view.distance = min(max(found.depth, Self.minDistance), Self.maxDistance)
        view.target = eyePosition - simd_normalize(eyePosition - target) * view.distance
        return view
    }

    public var persisted: PersistedEditorCamera {
        PersistedEditorCamera(
            targetX: target.x,
            targetY: target.y,
            targetZ: target.z,
            yaw: yaw,
            pitch: pitch,
            distance: distance,
            isOrthographic: isOrthographic,
            focalLengthMM: focalLengthMM,
            orthoWidth: orthoWidth
        )
    }

    public var eyePosition: SIMD3<Double> {
        let cosP = cos(pitch)
        let dirFromTarget = SIMD3<Double>(
            sin(yaw) * cosP,
            sin(pitch),
            cos(yaw) * cosP
        )
        return target + dirFromTarget * distance
    }

    public var forwardVector: SIMD3<Double> {
        (target - eyePosition).normalized() ?? SIMD3<Double>(0, 0, -1)
    }

    public var rightVector: SIMD3<Double> {
        let upRef = SIMD3<Double>(0, 1, 0)
        return simd_cross(forwardVector, upRef).normalized() ?? SIMD3<Double>(1, 0, 0)
    }

    public var upVector: SIMD3<Double> {
        simd_cross(rightVector, forwardVector).normalized() ?? SIMD3<Double>(0, 1, 0)
    }

    public var projection: CameraProjection {
        isOrthographic
            ? .orthographic(width: max(orthoWidth, 0.05))
            : .perspective(focalLengthMM: max(focalLengthMM, 1.0))
    }

    public var viewMatrix: simd_double4x4 {
        CameraMath.lookAt(eye: eyePosition, target: target, up: SIMD3<Double>(0, 1, 0))
    }

    // Fit All can place the eye beyond the default 1 km clip plane. Keep
    // the whole framed sphere visible, including after restoring a saved view.
    private var framingFarClip: Double { max(farClip, distance * 2.1) }

    public func projectionMatrix(aspectRatio: Double) -> simd_double4x4 {
        let safeAspect = max(aspectRatio, 1e-4)
        switch projection {
        case .perspective(let fl):
            return CameraMath.perspective(focalLengthMM: fl, aspectRatio: safeAspect, near: nearClip, far: framingFarClip)
        case .orthographic(let w):
            return CameraMath.orthographic(width: w, aspectRatio: safeAspect, near: nearClip, far: framingFarClip)
        }
    }

    public func cameraOverride(aspectRatio: Double) -> CameraOverride {
        CameraOverride(
            position: eyePosition,
            viewMatrix: viewMatrix,
            projection: projection,
            near: nearClip,
            far: framingFarClip,
            aspectRatio: max(aspectRatio, 1e-4),
            showSafeFrame: false,
            name: isOrthographic ? "Editor Ortho" : "Editor Perspective"
        )
    }

    /// World-space transform for creating a new scene camera matching this editor view (`SURF-03`).
    public func toWorldTransform() -> Transform {
        CameraMath.cameraWorldTransform(eye: eyePosition, target: target, up: SIMD3<Double>(0, 1, 0))
    }

    public var cameraData: CameraData {
        CameraData(
            projection: projection,
            nearClip: nearClip,
            farClip: framingFarClip,
            showSafeFrame: true,
            lockedToView: false
        )
    }

    // MARK: - Navigation Gestures (UI-02)

    public mutating func orbit(deltaX: Double, deltaY: Double, sensitivity: Double = 0.008) {
        activeSceneCameraID = nil
        yaw -= deltaX * sensitivity
        pitch = min(max(pitch + deltaY * sensitivity, -Self.maxPitch), Self.maxPitch)
    }

    public mutating func pan(deltaX: Double, deltaY: Double, viewportSize: CGSize) {
        activeSceneCameraID = nil
        let widthPts = max(Double(viewportSize.width), 1.0)
        let heightPts = max(Double(viewportSize.height), 1.0)
        let aspect = widthPts / heightPts

        let visibleWidth: Double
        if isOrthographic {
            visibleWidth = orthoWidth
        } else {
            let hfov = CameraMath.horizontalFOVRadians(focalLengthMM: focalLengthMM)
            visibleWidth = 2.0 * distance * tan(hfov * 0.5)
        }
        let visibleHeight = visibleWidth / max(aspect, 1e-4)

        let worldPerPtX = visibleWidth / widthPts
        let worldPerPtY = visibleHeight / heightPts

        target -= rightVector * (deltaX * worldPerPtX)
        target += upVector * (deltaY * worldPerPtY)
    }

    /// Zooms smoothly about the cursor point on the target plane (`UI-02`).
    public mutating func zoom(scaleFactor: Double, cursorTopLeft: SIMD2<Double>?, viewportSize: CGSize) {
        guard scaleFactor.isFinite && scaleFactor > 0.01 else { return }
        activeSceneCameraID = nil

        let clampedFactor = min(max(scaleFactor, 0.25), 4.0)
        let widthPts = max(Double(viewportSize.width), 1.0)
        let heightPts = max(Double(viewportSize.height), 1.0)
        let aspect = widthPts / heightPts

        // Shift target gently toward cursor ray intersection with the focus plane so zoom stays anchored under cursor.
        if let cursor = cursorTopLeft {
            let viewProj = projectionMatrix(aspectRatio: aspect) * viewMatrix
            if let ray = CameraMath.screenRay(
                screenPoint: cursor,
                inverseViewProjection: viewProj.inverse,
                viewportSize: SIMD2<Double>(widthPts, heightPts)
            ) {
                let planeNormal = forwardVector
                let denom = simd_dot(ray.direction, planeNormal)
                if abs(denom) > 1e-6 {
                    let t = simd_dot(target - ray.origin, planeNormal) / denom
                    if t > 0 && t.isFinite {
                        let cursorWorld = ray.origin + ray.direction * t
                        let blend = 1.0 - (1.0 / clampedFactor)
                        let nextTarget = target + (cursorWorld - target) * (blend * 0.5)
                        if nextTarget.isFinite {
                            target = nextTarget
                        }
                    }
                }
            }
        }

        if isOrthographic {
            orthoWidth = min(max(orthoWidth / clampedFactor, 0.05), Self.maxDistance)
            distance = min(max(distance / clampedFactor, Self.minDistance), Self.maxDistance)
        } else {
            distance = min(max(distance / clampedFactor, Self.minDistance), Self.maxDistance)
            orthoWidth = max(0.05, distance * 1.1)
        }
    }

    /// Frames `bounds` with a 10% margin (`UI-02`: F and Shift-F).
    public mutating func frame(bounds: BoundingBox3d, marginFraction: Double = 0.10, aspectRatio: Double = 16.0 / 9.0) {
        activeSceneCameraID = nil
        guard bounds.isValid else {
            target = .zero
            distance = 6.0
            orthoWidth = 6.0
            return
        }

        target = bounds.center
        let radius = max(bounds.diagonal * 0.5, 0.25)
        let safeAspect = max(aspectRatio, 0.2)
        let paddedRadius = radius * (1.0 + max(0.0, marginFraction))

        if isOrthographic {
            let reqWidth = max(paddedRadius * 2.0, paddedRadius * 2.0 * safeAspect)
            orthoWidth = min(max(reqWidth, 0.2), Self.maxDistance)
            distance = min(max(paddedRadius * 2.5, Self.minDistance), Self.maxDistance)
        } else {
            let hfov = CameraMath.horizontalFOVRadians(focalLengthMM: focalLengthMM)
            let vfov = CameraMath.verticalFOVRadians(focalLengthMM: focalLengthMM, aspectRatio: safeAspect)
            let minHalfFOV = max(min(hfov, vfov) * 0.5, 0.05)
            let reqDist = paddedRadius / sin(minHalfFOV)
            distance = min(max(reqDist, Self.minDistance), Self.maxDistance)
            orthoWidth = max(0.2, paddedRadius * 2.2)
        }
    }

    public mutating func align(to preset: AxisViewPreset) {
        activeSceneCameraID = nil
        let (y, p) = preset.yawPitch
        yaw = y
        pitch = p
    }

    public mutating func toggleProjection() {
        activeSceneCameraID = nil
        isOrthographic.toggle()
        if isOrthographic {
            let hfov = CameraMath.horizontalFOVRadians(focalLengthMM: focalLengthMM)
            orthoWidth = max(0.1, 2.0 * distance * tan(hfov * 0.5))
        }
    }
}

extension PersistedEditorCamera {
    var isValidSavedView: Bool {
        // Allow large scene framing, but reject invalid optics or coordinates
        // that would overflow camera matrices or lose navigation precision.
        [targetX, targetY, targetZ, yaw].allSatisfy { abs($0) <= 1e12 } &&
            abs(pitch) <= EditorCameraState.maxPitch &&
            (EditorCameraState.minDistance...EditorCameraState.maxDistance).contains(distance) &&
            (1...10_000).contains(focalLengthMM) && (0.05...1e12).contains(orthoWidth)
    }
}

extension EditorCameraState {
    func savedView() throws -> PersistedEditorCamera {
        // An active scene camera overrides the editor pose without updating
        // it. Saving here would silently bookmark a different view.
        guard activeSceneCameraID == nil else {
            throw SavedEditorViews.InvalidView("Leave camera view before saving the editor view.")
        }
        return persisted
    }
}

extension DocumentEditorState {
    var savedViews: SavedEditorViews { preferences.savedViews(for: snapshot.documentID) }

    func recallSavedView(_ id: UUID) throws {
        let restored = try savedViews.camera(for: id)
        stopTurntable()
        editorCamera = restored
        persistEditorCamera()
        reevaluateScene()
    }
}
