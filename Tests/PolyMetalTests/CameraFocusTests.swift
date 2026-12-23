import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest
import simd

final class CameraFocusTests: XCTestCase {
    private func scene(_ optics: CameraOptics) throws -> (DocumentSnapshot, ObjectID) {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.cameraData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.cameraData)
        data.optics = optics
        scene.objects[id]?.kind = .camera(data)
        scene.renderSettings.activeCameraID = id
        return (scene, id)
    }

    private func picture(_ scene: DocumentSnapshot, clip: ClipID? = nil, tick: Int64 = 0,
                         _ settings: PathTracerSettings) throws -> [SIMD4<Float>] {
        let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: clip, tick: tick, quality: .full)
        var pixels: [SIMD4<Float>] = []
        try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: .init(width: 48, height: 32, tileSize: 64)) {
            pixels = $0.beauty
        }
        return pixels
    }

    func testStandardLensKeepsTheOriginalProjection() {
        for aspect in [16.0 / 9, 1, 0.5] {
            let old = simd_double4x4(columns: (
                SIMD4(1 / (18.0 / 50), 0, 0, 0), SIMD4(0, 1 / (18.0 / 50) * aspect, 0, 0),
                SIMD4(0, 0, 100 / (0.1 - 100), -1), SIMD4(0, 0, (0.1 * 100) / (0.1 - 100), 0)))
            XCTAssertEqual(CameraMath.perspective(focalLengthMM: 50, aspectRatio: aspect, near: 0.1, far: 100), old)
        }
    }

    func testSensorFitAndShift() throws {
        let sensor = CameraOptics(sensorWidthMM: 20, sensorHeightMM: 10, fit: .automatic)
        XCTAssertEqual(sensor.horizontalSpanMM(aspectRatio: 2), 20)
        XCTAssertEqual(sensor.horizontalSpanMM(aspectRatio: 0.5), 10)
        var tall = sensor
        tall.fit = .vertical
        XCTAssertEqual(tall.horizontalSpanMM(aspectRatio: 2), 20)
        // A shift of half the picture width moves the straight-ahead point to the left edge.
        let shifted = CameraOptics(shiftX: 0.5, shiftY: 0.25)
        for ortho in [false, true] {
            let m = ortho ? CameraMath.orthographic(width: 4, aspectRatio: 2, near: 0.1, far: 10, optics: shifted)
                : CameraMath.perspective(focalLengthMM: 36, aspectRatio: 2, near: 0.1, far: 10, optics: shifted)
            let p = m * SIMD4<Double>(0, 0, -3, 1)
            XCTAssertEqual(p.x / p.w, -1, accuracy: 1e-12)
            XCTAssertEqual(p.y / p.w, -1, accuracy: 1e-12)
        }
    }

    func testCameraFocusMatchesTheSameRenderSettingsAndCanBeOverridden() throws {
        let base = PathTracerSettings(samplesPerPixel: 2, maxBounces: 2, enableDenoiser: false)
        var manual = base
        manual.apertureFStop = 0.5
        manual.focusDistance = 1.5
        let (plain, _) = try scene(.standard)
        let (focused, _) = try scene(CameraOptics(focus: CameraFocus(distance: 1.5, fStop: 0.5)))
        let sharp = try picture(plain, base), blurred = try picture(plain, manual)
        XCTAssertNotEqual(sharp, blurred)
        XCTAssertEqual(try picture(focused, base), blurred)
        var pinhole = base
        pinhole.overridesCameraFocus = true
        XCTAssertEqual(try picture(focused, pinhole), sharp)
        let (off, _) = try scene(CameraOptics(focus: CameraFocus(isEnabled: false, distance: 1.5, fStop: 0.5)))
        XCTAssertEqual(try picture(off, manual), sharp)
    }

    func testFocusFollowsItsObjectAlongTheViewDirection() throws {
        var (scene, id) = try scene(CameraOptics(focus: CameraFocus(distance: 1)))
        let target = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.cameraData)
        data.optics.focus?.objectID = target
        scene.objects[id]?.kind = .camera(data)
        let packet = SceneEvaluator().evaluate(snapshot: scene, quality: .full)
        let world = try XCTUnwrap(packet.worldMatrices[target]).columns.3
        let depth = simd_dot(SIMD3(world.x, world.y, world.z) - packet.activeCamera.position, packet.activeCamera.forward)
        XCTAssertEqual(try XCTUnwrap(packet.activeCamera.optics.focus?.distance), depth, accuracy: 1e-9)
        let deleted = try DocumentReducer.apply(command: .deleteObjects(objectIDs: [target], keepChildren: false), to: scene, selection: SelectionState()).get().snapshot
        XCTAssertEqual(deleted.objects[id]?.kind.cameraData?.optics.focus, CameraFocus(distance: 1))
    }

    func testFocusPullMovesBetweenKeys() throws {
        var (scene, id) = try scene(CameraOptics(focus: CameraFocus(distance: 1, fStop: 0.5)))
        let clip = AnimationClip(name: "Pull", startFrame: 0, endFrame: 24)
        scene.clips[clip.id] = clip
        let end = TimeClock.frameToTicks(frame: 24, fps: 24)
        scene.propertyAnimation = PropertyAnimation(curves: [PropertyCurve(clipID: clip.id,
            target: AnimatedPath(id.rawValue, .cameraFocusDistance),
            keys: [Keyframe(tick: 0, value: .scalar(1), interpolation: .linear),
                   Keyframe(tick: end, value: .scalar(9), interpolation: .linear)])])
        func distance(_ tick: Int64) -> Double? {
            SceneEvaluator().evaluate(snapshot: scene, clipID: clip.id, tick: tick, quality: .full).activeCamera.optics.focus?.distance
        }
        XCTAssertEqual(try XCTUnwrap(distance(0)), 1, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(distance(end / 2)), 5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(distance(end)), 9, accuracy: 1e-9)
        let settings = PathTracerSettings(samplesPerPixel: 2, maxBounces: 2, enableDenoiser: false)
        XCTAssertNotEqual(try picture(scene, clip: clip.id, tick: 0, settings), try picture(scene, clip: clip.id, tick: end, settings))
    }
}
