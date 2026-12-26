import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest
import simd

/// A mesh that physics moved must look exactly like the same mesh modelled in that place.
final class MeshMotionRenderTests: XCTestCase {
    private func scene() throws -> (moved: DocumentSnapshot, placed: DocumentSnapshot, clip: ClipID) {
        var doc = DocumentSnapshot.makeEmpty(name: "Motion")
        let mesh = MeshHandle.uvSphere(radius: 0.8, segments: 24, rings: 12)
        defer { withExtendedLifetime(mesh) {} }
        let material = MaterialResource(name: "Paint", baseColorFactor: [0.6, 0.13, 0.03, 1], roughnessFactor: 0.45)
        let ball = SceneObject(name: "Ball", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        let key = SceneObject(name: "Key", collectionID: doc.rootCollectionID,
                              transform: Transform(translation: [4, 6, 4], rotation: .fromEulerXYZDegrees([-40, 35, 0]), scale: .one),
                              kind: .light(LightData(kind: .directional, intensity: 1.6)))
        doc.meshes[mesh.meshID] = mesh
        doc.materials[material.id] = material
        for object in [ball, key] {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        doc.environment.ambientIntensity = 0.45
        let rest = mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
        let squashed = rest.map { SIMD3($0.x * 1.4 + 0.3, $0.y * 0.5 - 0.2, $0.z + 0.2 * sin($0.x * 4)) }
        let motion = try MeshMotion(mesh: mesh, fps: 24, startFrame: 0, frames: [rest, squashed])
        let clip = AnimationClip(name: "Physics", startFrame: 0, endFrame: 1)
        let bake = PhysicsBake(clip: clip, inputs: "x", motions: [ball.id: motion])
        let moved = try DocumentReducer.apply(command: .setPhysicsResult(bake), to: doc, selection: SelectionState()).get().snapshot
        doc.meshes[mesh.meshID] = try mesh.rebuildingWithPositions(motion.positions(at: 1)).get()
        return (moved, doc, clip.id)
    }

    private func packet(_ doc: DocumentSnapshot, _ clip: ClipID?, _ frame: Int) -> RenderPacket {
        let eye = SIMD3<Double>(0, 0.4, 4), view = CameraMath.lookAt(eye: eye, target: .zero)
        let camera = CameraOverride(position: eye, viewMatrix: view, projection: .perspective(focalLengthMM: 40), near: 0.05, far: 100, aspectRatio: 1)
        return SceneEvaluator().evaluate(snapshot: doc, clipID: clip, frame: frame, quality: .full, cameraOverride: camera, aspectRatio: 1)
    }

    func testRasterRendererDrawsTheMovedMesh() throws {
        let scene = try scene(), renderer = try OffscreenRenderer()
        func draw(_ packet: RenderPacket) throws -> [UInt8] { try renderer.renderRGBA8SRGB(packet: packet, width: 96, height: 96) }
        // The same renderer draws the first frame before, so a stale buffer would show.
        let first = try draw(packet(scene.moved, scene.clip, 0)), moved = try draw(packet(scene.moved, scene.clip, 1))
        XCTAssertEqual(moved, try draw(packet(scene.placed, nil, 0)))
        XCTAssertGreaterThan(zip(first, moved).filter { abs(Int($0) - Int($1)) > 16 }.count, 500)
    }

    func testFigurePreviewUsesItsFrameAndViewWithOneArtist() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal unavailable") }
        let motion = try scene()
        var doc = motion.moved
        doc.renderSettings.activeClipID = motion.clip
        let source = doc, artist = PictureArtist()
        func render(_ frame: Int, _ angle: Double) async throws -> Data {
            let image = try await artist.draw(.filling({ source }, aspect: 0.75, frame: frame, azimuth: angle), side: 160)
            let view = try XCTUnwrap(image)
            XCTAssertEqual(view.width, 120)
            XCTAssertEqual(view.height, 160)
            return try XCTUnwrap(view.dataProvider?.data) as Data
        }
        let start = try await render(0, 0)
        let stride = try await render(1, 0)
        let side = try await render(1, 90)
        let again = try await render(0, 0)
        XCTAssertEqual(start, again)
        XCTAssertNotEqual(start, stride)
        XCTAssertNotEqual(stride, side)
    }

    func testPathTracersDrawTheMovedMesh() throws {
        let scene = try scene(), settings = PathTracerSettings(samplesPerPixel: 4, maxBounces: 2, enableDenoiser: false)
        let moved = packet(scene.moved, scene.clip, 1), placed = packet(scene.placed, nil, 0)
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Hardware ray tracing unavailable") }
        let tracer = try MetalPathTracer(device: device)
        let first = try tracer.renderFrame(packet: packet(scene.moved, scene.clip, 0), width: 48, height: 48, settings: settings).rgba8SRGBBytes
        let bytes = try tracer.renderFrame(packet: moved, width: 48, height: 48, settings: settings).rgba8SRGBBytes
        XCTAssertEqual(bytes, try tracer.renderFrame(packet: placed, width: 48, height: 48, settings: settings).rgba8SRGBBytes)
        XCTAssertGreaterThan(zip(first, bytes).filter { abs(Int($0) - Int($1)) > 16 }.count, 100)
    }
}
