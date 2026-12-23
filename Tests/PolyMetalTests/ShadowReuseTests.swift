import MetalKit
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

final class ShadowReuseTests: XCTestCase {
    private func shadowScene() throws -> (SceneEvaluator, RenderPacket) {
        let evaluator = SceneEvaluator()
        return (evaluator, evaluator.evaluate(snapshot: .makeDefault(), aspectRatio: 1))
    }

    private func moved(_ evaluator: SceneEvaluator, _ packet: RenderPacket) -> RenderPacket {
        evaluator.reproject(packet, cameraOverride: .lookAt(
            eye: packet.cameraPositionWorld + SIMD3(3, 1.5, -2), target: packet.sceneBounds.center))
    }

    /// The viewport keeps its shadow map while only the camera moves, so the map must not depend on the camera.
    func testShadowMapDoesNotDependOnTheCamera() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        let (evaluator, packet) = try shadowScene()
        let size = 512
        func depths(_ packet: RenderPacket) throws -> [Float] {
            let setup = renderer.sceneEncoder.buildLightingAndFrame(packet: packet, width: 64, height: 64, shadingMode: .sceneLit)
            try XCTSkipUnless(setup.hasShadowLight, "The default scene has no shadow light")
            let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: size,
                                                                       height: size, mipmapped: false)
            description.usage = .renderTarget
            description.storageMode = .private
            let map = try XCTUnwrap(device.makeTexture(descriptor: description))
            let bytes = size * size * 4
            let buffer = try XCTUnwrap(device.makeBuffer(length: bytes, options: .storageModeShared))
            let commands = try XCTUnwrap(renderer.commandQueue.makeCommandBuffer())
            XCTAssertTrue(renderer.sceneEncoder.encodeShadowPass(commandBuffer: commands, packet: packet,
                frameUniforms: setup.frame, shadowMap: map, forRender: false))
            let copy = try XCTUnwrap(commands.makeBlitCommandEncoder())
            copy.copy(from: map, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                      sourceSize: MTLSize(width: size, height: size, depth: 1), to: buffer, destinationOffset: 0,
                      destinationBytesPerRow: size * 4, destinationBytesPerImage: bytes)
            copy.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            XCTAssertEqual(commands.status, .completed)
            return Array(UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: Float.self), count: size * size))
        }
        let first = try depths(packet), second = try depths(moved(evaluator, packet))
        XCTAssertTrue(first.contains { $0 < 1 }, "Something must cast a shadow")
        // Rounding may move an edge texel. Surfaces must keep their depth.
        let changed = zip(first, second).filter { abs($0 - $1) > 1e-4 }.count
        XCTAssertLessThan(changed, size * size / 1000)
    }

    @MainActor
    func testViewportDrawsShadowsAgainOnlyWhenTheSceneChanges() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device)
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: 160, height: 120), device: device)
        renderer.attach(to: view)
        renderer.shadingMode = .sceneLit
        let (evaluator, packet) = try shadowScene()
        renderer.currentPacket = packet
        view.draw()
        XCTAssertEqual(renderer.shadowPassCount, 1)
        renderer.currentPacket = moved(evaluator, packet)
        view.draw()
        XCTAssertEqual(renderer.diagnostics().renderedFrameCount, 2)
        XCTAssertEqual(renderer.shadowPassCount, 1, "Moving only the camera reuses the map")
        renderer.currentPacket = evaluator.evaluate(snapshot: .makeDefault(), aspectRatio: 1)
        view.draw()
        XCTAssertEqual(renderer.shadowPassCount, 2, "A new scene draws a new map")
    }
}
