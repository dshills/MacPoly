import XCTest
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

final class TemporalTransportTests: XCTestCase {
    func testCPUCheckpointFollowsResolvedShutterCamera() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        let mesh = MeshHandle.cube(size: SIMD3(repeating: 0.6))
        let material = MaterialResource(emissiveFactor: [1.1, 0.2, 0.1])
        let subject = SceneObject(name: "Cube", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        let a = SceneObject(name: "A", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: [0, 0, 3], target: .zero),
                            kind: .camera(.init(projection: .orthographic(width: 3))))
        let b = SceneObject(name: "B", collectionID: root, transform: a.transform, kind: a.kind)
        scene.objects = [subject.id: subject, a.id: a, b.id: b]
        scene.objectOrder = [subject.id, a.id, b.id]
        scene.collections[root]?.objectIDs = scene.objectOrder
        scene.materials[material.id] = material
        scene.meshes[mesh.meshID] = mesh
        scene.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
        let clip = AnimationClip(name: "Shutter", fps: 24, endFrame: 10, tracks: [
            .init(target: .objectTranslation(b.id), keyframes: [
                .init(tick: TimeClock.frameToTicks(frame: 5, fps: 24), value: .vec3([0, 0, 3])),
                .init(tick: TimeClock.frameToTicks(frame: 6, fps: 24), value: .vec3([-0.95, 0, 3]))])])
        scene.clips[clip.id] = clip
        scene.renderSettings.activeCameraID = a.id
        let evaluator = SceneEvaluator()
        func opening(_ id: ObjectID) -> RenderPacket {
            evaluator.evaluate(snapshot: scene, clipID: clip.id, frame: 5, quality: .full,
                               cameraObjectID: id, aspectRatio: 23.0 / 19)
        }
        let left = opening(a.id).activeCamera, right = opening(b.id).activeCamera
        XCTAssertEqual(left.viewMatrix, right.viewMatrix)
        XCTAssertEqual(left.projMatrix, right.projMatrix)
        XCTAssertNotEqual(left.objectID, right.objectID)

        let cpu = CPUPathTracer()
        let settings = PathTracerSettings(samplesPerPixel: 5, maxBounces: 1, enableDenoiser: false,
                                          enableAOVExport: true, motionBlurShutter: 0.75)
        func plan(_ doc: DocumentSnapshot) -> PathTraceTilePlan {
            PathTraceTilePlan(width: 23, height: 19, tileSize: 32, transparentBackground: true,
                              calibrated: true, sourceIdentity: doc.semanticHash())
        }
        func render(_ doc: DocumentSnapshot, _ camera: ObjectID?, in folder: URL? = nil, hit: Bool = false) throws -> PathTraceTile {
            var output: PathTraceTile?, traces = 0
            let metrics = try TemporalTransport.render(snapshot: doc, clipID: clip.id, frame: 5, cameraObjectID: camera,
                settings: settings, plan: plan(doc), backend: "cpu", evaluator: evaluator, strata: 5,
                checkpointDirectory: folder, consume: { output = $0 }) { packet, batch, crop, deliver in
                traces += 1
                _ = try cpu.renderTiles(packet: packet, settings: batch, plan: crop, consume: deliver)
            }
            XCTAssertEqual(metrics.resumedTiles, hit ? 1 : 0)
            XCTAssertEqual(traces, hit ? 0 : 5)
            return try XCTUnwrap(output)
        }
        func compare(_ actual: PathTraceTile, _ cold: PathTraceTile) throws {
            for (name, pixels, expected) in [("Beauty", actual.beauty, cold.beauty),
                                            ("Vector", try XCTUnwrap(actual.passes["Vector"]), try XCTUnwrap(cold.passes["Vector"]))] {
                XCTAssertEqual(pixels.count, expected.count)
                let errors = zip(pixels, expected).compactMap { p, q in p == q ? nil : simd_reduce_max(simd_abs(p - q)) }
                XCTAssertTrue(errors.isEmpty, "\(name): \(errors.count) different pixels, maximum error \(errors.max() ?? 0)")
            }
        }
        let coldA = try render(scene, a.id), coldB = try render(scene, b.id)
        XCTAssertNotEqual(coldA.beauty, coldB.beauty)
        XCTAssertNotEqual(coldA.passes["Vector"], coldB.passes["Vector"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        for (first, second, coldFirst, coldSecond) in [(a.id, b.id, coldA, coldB), (b.id, a.id, coldB, coldA)] {
            let folder = directory.appendingPathComponent(first.uuidString)
            try compare(render(scene, first, in: folder), coldFirst)
            try compare(render(scene, first, in: folder, hit: true), coldFirst)
            try compare(render(scene, second, in: folder), coldSecond)
            try compare(render(scene, second, in: folder, hit: true), coldSecond)
            // The default and an explicit choice of A resolve to the same camera.
            try compare(render(scene, nil, in: folder, hit: true), coldA)
        }

        // The previous identity could hold either camera's tile, even when the requested one is explicit.
        let legacy = directory.appendingPathComponent("legacy")
        _ = try plan(scene).render(packet: opening(a.id), settings: settings, engine: "temporal-v8-cpu-5-false",
                                   checkpointDirectory: legacy, consume: { _ in }, trace: { _ in coldA })
        try compare(render(scene, b.id, in: legacy), coldB)

        // Even a matching camera with a pre-correction calibrated tile must retrace once.
        let oldPower = directory.appendingPathComponent("old-power")
        _ = try plan(scene).render(packet: opening(b.id), settings: settings,
                                   engine: "temporal-camera-v1-\(b.id.uuidString)-v8-cpu-5-\(opening(b.id).calibratedLighting)",
                                   checkpointDirectory: oldPower, consume: { _ in }, trace: { _ in coldA })
        try compare(render(scene, b.id, in: oldPower), coldB)
        try compare(render(scene, b.id, in: oldPower, hit: true), coldB)

        var edited = scene
        edited.clips[clip.id]?.tracks[0].keyframes[1].value = .vec3([0.5, 0, 3])
        XCTAssertNotEqual(edited.semanticHash(), scene.semanticHash())
        try compare(render(edited, b.id, in: legacy), render(edited, b.id))
    }

    func testMovingMeshDeformationCameraAndTemporalCancellation() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Hardware ray tracing is unavailable.")
        }
        let renderer = try MetalPathTracer(device: device)
        let mesh = try MeshHandle.buildFromRaw(
            positions: [[-0.75,-1,0],[0.75,-1,0],[0.75,1,0],[-0.75,1,0]],
            faceCornerCounts: [4],faceVertexIndices: [0,1,2,3],cornerUVs: [[0,0],[1,0],[1,1],[0,1]]).get().mesh
        let shape = ShapeKey(name: "Translate vertices",
            vertexDeltas: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id,SIMD3<Double>(0.2,0,0)) }))
        var snapshot = DocumentSnapshot.makeEmpty()
        let root = snapshot.rootCollectionID
        let material = MaterialResource(emissiveFactor: [2,0,0])
        let panel = SceneObject(name: "Panel", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID,
            materialSlots: [material.id], shapeKeys: [shape])))
        let camera = SceneObject(name: "Camera", collectionID: root,
            transform: CameraMath.cameraWorldTransform(eye: [0,0,3], target: .zero),
            kind: .camera(.init(projection: .orthographic(width: 2))))
        snapshot.objects = [panel.id: panel,camera.id: camera]
        snapshot.objectOrder = [panel.id,camera.id]
        snapshot.collections[root]?.objectIDs = [panel.id,camera.id]
        snapshot.renderSettings.activeCameraID = camera.id
        snapshot.materials[material.id] = material
        snapshot.meshes[mesh.meshID] = mesh
        snapshot.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
        let end = TimeClock.frameToTicks(frame: 1, fps: 24)
        let clip = AnimationClip(name: "Shutter", fps: 24, startFrame: 0, endFrame: 1, tracks: [
            .init(target: .objectTranslation(panel.id), keyframes: [
                .init(tick: 0,value: .vec3(.zero)), .init(tick: end,value: .vec3([0.3,0,0]))]),
            .init(target: .objectTranslation(camera.id), keyframes: [
                .init(tick: 0,value: .vec3([0,0,3])), .init(tick: end,value: .vec3([-0.1,0,3]))]),
            .init(target: .shapeKeyWeight(panel.id,shape.id),keyframes: [
                .init(tick: 0,value: .scalar(0)), .init(tick: end,value: .scalar(1))])])
        snapshot.clips[clip.id] = clip
        let plan = PathTraceTilePlan(width: 33, height: 33, tileSize: 40, transparentBackground: true, calibrated: true)
        let settings = PathTracerSettings(samplesPerPixel: 3, maxBounces: 2, enableDenoiser: false,
                                          enableAOVExport: true, motionBlurShutter: 1)
        var output: PathTraceTile?
        _ = try renderer.renderTemporalTiles(snapshot: snapshot, clipID: clip.id, frame: 0, settings: settings,
                                              plan: plan, strata: 3) { output = $0 }
        let tile = try XCTUnwrap(output)
        let center = 33 * 16 + 16
        let vector = try XCTUnwrap(tile.passes["Vector"]?[center])
        // Object 0.3 m + shape 0.2 m - camera (-0.1 m), halfway through the shutter.
        XCTAssertEqual(vector.x,4.95,accuracy: 0.001)
        XCTAssertEqual(vector.z,-4.95,accuracy: 0.001)
        XCTAssertEqual(vector.y,0,accuracy: 0.001)
        XCTAssertTrue(tile.beauty.contains { $0.w > 0 && $0.w < 1 })
        XCTAssertEqual(tile.beauty[center].x, 2, accuracy: 0.001)
        XCTAssertThrowsError(try renderer.renderTemporalTiles(snapshot: snapshot, clipID: clip.id,
            frame: 0, settings: settings, plan: plan, isCancelled: { true }) { _ in XCTFail("Cancelled tile") })
    }
}
