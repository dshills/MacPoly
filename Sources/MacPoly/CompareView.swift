import Foundation
import PolyCore
import PolyEvaluation
import simd

/// The view on screen, frozen for the pictures of the Compare window: same camera, same lens, same moment.
struct CompareView: Sendable {
    let snapshot: DocumentSnapshot
    let clip: ClipID?
    let frame: Int
    /// The scene camera the view looks through, if any. It brings its own focus and lens shift.
    let sceneCamera: ObjectID?
    private let camera: CameraOverride
    let target: SIMD3<Double>

    @MainActor init(editor: DocumentEditorState) {
        let scene = editor.shapes.stage == nil ? editor.snapshot : editor.committedSnapshot
        let view = editor.editorCamera
        snapshot = editor.inViewLight(scene)
        clip = editor.activeClip?.id
        frame = editor.currentFrame
        sceneCamera = view.activeSceneCameraID.flatMap { scene.objects[$0]?.kind.cameraData != nil ? $0 : nil }
        if sceneCamera != nil, let shown = editor.currentPacket?.activeCamera {
            camera = CameraOverride(position: shown.position, viewMatrix: shown.viewMatrix, projection: shown.projection, near: shown.near, far: shown.far)
            target = shown.position + shown.forward * max(1.5, view.distance)
        } else {
            camera = view.cameraOverride(aspectRatio: 1)
            target = view.target
        }
    }

    /// The scene exactly as the screen shows it. A wider or narrower picture shows more or less at the sides.
    func packet(_ evaluator: SceneEvaluator, aspect: Double, change: (inout DocumentSnapshot) -> Void = { _ in }) -> RenderPacket {
        var scene = snapshot, seen = camera
        change(&scene)
        seen.aspectRatio = aspect
        return evaluator.evaluate(snapshot: scene, clipID: clip, frame: frame, quality: .full, cameraOverride: sceneCamera == nil ? seen : nil,
                                  cameraObjectID: sceneCamera, aspectRatio: aspect)
    }

    /// Where the camera stands after walking around the target by `turn`, at the height angle `pitch`.
    func eye(turn: Double, pitch: Double) -> SIMD3<Double> {
        let away = camera.position - target, distance = max(1.5, simd_length(away)), yaw = atan2(away.x, away.z) + turn
        return target + SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance
    }

    /// The scene from another side, through the same lens.
    func packet(_ evaluator: SceneEvaluator, from eye: SIMD3<Double>, aspect: Double) -> RenderPacket {
        let seen = CameraOverride.lookAt(eye: eye, target: target, projection: camera.projection, near: camera.near, far: camera.far, aspectRatio: aspect)
        return evaluator.evaluate(snapshot: snapshot, clipID: clip, frame: frame, quality: .full, cameraOverride: seen, aspectRatio: aspect)
    }
}
