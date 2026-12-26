import Metal
import PolyGeometry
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

    /// Published fields of view of real cameras focused at infinity.
    func testRealCamerasSeeTheirPublishedFieldOfView() {
        func degrees(_ optics: CameraOptics, _ lens: Double, _ aspect: Double) -> SIMD2<Double> {
            let m = CameraMath.perspective(focalLengthMM: lens, aspectRatio: aspect, near: 0.1, far: 10, optics: optics)
            return SIMD2(atan(1 / m.columns.0.x), atan(1 / m.columns.1.y)) * 360 / .pi
        }
        let full = degrees(CameraOptics(sensorWidthMM: 36, sensorHeightMM: 24, fit: .automatic), 50, 1.5)
        XCTAssertEqual(full.x, 39.6, accuracy: 0.05)
        XCTAssertEqual(full.y, 27.0, accuracy: 0.05)
        let wide = degrees(CameraOptics(sensorWidthMM: 36, sensorHeightMM: 24, fit: .vertical), 24, 1.5)
        XCTAssertEqual(wide.x, 73.7, accuracy: 0.05)
        XCTAssertEqual(wide.y, 53.1, accuracy: 0.05)
        // Turned upright, the long side of the sensor still spans the long side of the picture.
        let upright = degrees(CameraOptics(sensorWidthMM: 36, sensorHeightMM: 24, fit: .automatic), 50, 1 / 1.5)
        XCTAssertEqual(upright.x, 27.0, accuracy: 0.05)
        XCTAssertEqual(upright.y, 39.6, accuracy: 0.05)
    }

    func testSensorFitAndShift() throws {
        let sensor = CameraOptics(sensorWidthMM: 20, sensorHeightMM: 10, fit: .automatic)
        XCTAssertEqual(sensor.horizontalSpanMM(aspectRatio: 2), 20)
        XCTAssertEqual(sensor.horizontalSpanMM(aspectRatio: 0.5), 10)
        var tall = sensor
        tall.fit = .vertical
        XCTAssertEqual(tall.horizontalSpanMM(aspectRatio: 2), 20)
        // A wide-screen lens fits twice the width on the same film. Where the height leads, nothing changes.
        let scope = CameraOptics(sensorWidthMM: 21.95, sensorHeightMM: 18.6, squeeze: 2)
        XCTAssertEqual(scope.horizontalSpanMM(aspectRatio: 2.39), 43.9, accuracy: 1e-12)
        XCTAssertEqual(scope.viewfinder(pictureAspect: 2.39, viewAspect: 1).optics.squeeze, 1)
        tall.squeeze = 2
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

    /// Two test charts have the same size in the image but sit at 1.5 and 6 meters.
    /// Focus should soften the distant seam without blurring the one at the focal plane.
    func testQuickRasterCameraFocusPreservesForegroundAndTransparentExports() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device), size = 192
        var doc = DocumentSnapshot.makeEmpty(name: "Focus charts")
        func add(_ object: SceneObject) {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        let camera = SceneObject(name: "Camera", collectionID: doc.rootCollectionID, kind: .camera(CameraData()))
        add(camera)
        doc.renderSettings.activeCameraID = camera.id
        for (center, distance) in [(-0.25, 1.5), (0.25, 6.0)] {
            for direction in [-1.0, 1.0] {
                let material = MaterialResource(name: "Chart", baseColorFactor: [0, 0, 0, 1],
                                                emissiveFactor: direction < 0 ? .zero : .one)
                let mesh = MeshHandle.cube(size: [0.09 * distance, 0.18 * distance, 0.004])
                let offset = SIMD3((center + direction * 0.045) * distance, 0, -distance - 0.002)
                doc.meshes[mesh.meshID] = mesh
                doc.materials[material.id] = material
                add(SceneObject(name: "Chart", collectionID: doc.rootCollectionID, transform: Transform(translation: offset),
                                kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id]))))
            }
        }
        func draw(_ focus: CameraFocus?, transparent: Bool = false) throws -> [UInt8] {
            let lens = CameraData(projection: .perspective(focalLengthMM: 50), optics: CameraOptics(sensorWidthMM: 50, focus: focus))
            doc.objects[camera.id]?.kind = .camera(lens)
            let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, aspectRatio: 1)
            return try renderer.renderRGBA8SRGB(packet: packet, width: size, height: size,
                                                samplesPerPixel: 4, transparentBackground: transparent)
        }
        func contrast(_ image: [UInt8], _ x: Int) -> Int {
            let i = (size / 2 * size + x) * 4
            return Int(image[i]) - Int(image[i - 4])
        }
        var focus = CameraFocus(distance: 1.5, fStop: 0.5)
        let sharp = try draw(nil), blurred = try draw(focus)
        for center in [48, 144] {
            print("Raster focus chart at x=\(center), edge contrast \(contrast(sharp, center)) to \(contrast(blurred, center))")
            XCTAssertGreaterThan(contrast(sharp, center), 110)
        }
        XCTAssertEqual(contrast(blurred, 48), contrast(sharp, 48), accuracy: 5)
        XCTAssertLessThan(contrast(blurred, 144), contrast(sharp, 144) / 2)
        XCTAssertEqual(try draw(nil, transparent: true), try draw(focus, transparent: true))
        focus.isEnabled = false
        XCTAssertEqual(try draw(focus), sharp)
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
        pinhole.overridesCameraFStop = true
        XCTAssertEqual(try picture(focused, pinhole), sharp)
        var nearer = base
        nearer.focusDistance = 0.8
        nearer.overridesCameraFocusDistance = true
        var expected = manual
        expected.focusDistance = 0.8
        XCTAssertEqual(try picture(focused, nearer), try picture(plain, expected), "The camera keeps its f-stop.")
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
