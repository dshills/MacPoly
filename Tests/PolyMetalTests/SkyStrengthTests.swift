import Metal
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

/// How strongly a visible sky lights matte ground, in the live view and in final pictures.
final class SkyStrengthTests: XCTestCase {
    private func ground(_ preset: EnvironmentPreset, strength: Double, realistic: Bool,
                        metallic: Double = 0, roughness: Double = 1) -> RenderPacket {
        var scene = DocumentSnapshot.makeEmpty(name: "Ground")
        scene.realisticSurfaces = realistic
        scene.environment.preset = preset
        scene.environment.hdriVisibleInBackground = true
        scene.environment.ambientIntensity = strength
        let paint = MaterialResource(name: "Matte", baseColorFactor: SIMD4(0.5, 0.5, 0.5, 1), metallicFactor: metallic, roughnessFactor: roughness)
        scene.materials[paint.id] = paint
        let mesh = MeshHandle.plane(id: MeshID(), width: 40, depth: 40)
        scene.meshes[mesh.meshID] = mesh
        let camera = SceneObject(name: "Camera", collectionID: scene.rootCollectionID,
                                 transform: CameraMath.cameraWorldTransform(eye: SIMD3(0, 4, 0.5), target: .zero), kind: .camera(CameraData()))
        for object in [camera, SceneObject(name: "Ground", collectionID: scene.rootCollectionID,
                                           kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [paint.id])))] {
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        scene.renderSettings.activeCameraID = camera.id
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
    }

    /// Mean linear light of the picture.
    private func traced(_ packet: RenderPacket, _ device: any MTLDevice) throws -> Double {
        var beauty: [SIMD4<Float>] = []
        _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: PathTracerSettings(samplesPerPixel: 256, enableDenoiser: false),
                                                            plan: PathTraceTilePlan(width: 48, height: 48)) { beauty += $0.beauty }
        return beauty.reduce(0) { $0 + Double($1.x + $1.y + $1.z) / 3 } / Double(beauty.count)
    }

    func testMatteGroundFollowsTheStrengthOfTheSky() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing") }
        for preset in [EnvironmentPreset.auroraNight, .sunset] {
            let full = try traced(ground(preset, strength: 1, realistic: true), device)
            let faint = try traced(ground(preset, strength: 0.12, realistic: true), device)
            XCTAssertGreaterThan(full, 0.005)
            XCTAssertEqual(faint / full, 0.12, accuracy: 0.01, "\(preset)")
            // Projects from before keep their brightness.
            let before = try traced(ground(preset, strength: 0.12, realistic: false), device)
            let beforeFull = try traced(ground(preset, strength: 1, realistic: false), device)
            XCTAssertEqual(before / beforeFull, 1, accuracy: 0.1, "\(preset)")
        }
    }

    func testRoughMetalFollowsTheSkyAndMirrorsShowIt() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing") }
        for (roughness, share) in [(1.0, 0.12), (0.1, 1.0)] {
            let full = try traced(ground(.sunset, strength: 1, realistic: true, metallic: 1, roughness: roughness), device)
            let faint = try traced(ground(.sunset, strength: 0.12, realistic: true, metallic: 1, roughness: roughness), device)
            XCTAssertGreaterThan(full, 0.005)
            XCTAssertEqual(faint / full, share, accuracy: 0.01, "roughness \(roughness)")
        }
    }

    func testTheLiveViewAgreesWithFinalPictures() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing") }
        for preset in [EnvironmentPreset.auroraNight, .sunset] {
            let packet = ground(preset, strength: 0.35, realistic: true)
            let live = try OffscreenRenderer(device: device).renderDiagnosticLinear(packet: packet, width: 48, height: 48, mode: .none)
            let quick = live.reduce(0) { $0 + Double($1.x + $1.y + $1.z) / 3 } / Double(live.count)
            let final = try traced(packet, device)
            print(String(format: "SKYSTRENGTH \(preset): live %.4f, final %.4f", quick, final))
            XCTAssertEqual(quick / final, 1, accuracy: 0.35, "\(preset)")
        }
    }
}
