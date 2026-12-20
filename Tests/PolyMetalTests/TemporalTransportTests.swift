import XCTest
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

final class TemporalTransportTests: XCTestCase {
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
