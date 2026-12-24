import CryptoKit
import MetalKit
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

/// Speed of the live view at 480x270. It uses only calls that older versions have as well, so that both can be compared.
@MainActor
final class LiveSpeedTests: XCTestCase {
    /// Waits for all earlier work on the queue as well.
    private func sum(of texture: any MTLTexture, on queue: any MTLCommandQueue) throws -> String {
        let command = try XCTUnwrap(queue.makeCommandBuffer()), blit = try XCTUnwrap(command.makeBlitCommandEncoder())
        let row = 480 * 16, buffer = try XCTUnwrap(texture.device.makeBuffer(length: row * 270, options: .storageModeShared))
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: .init(), sourceSize: MTLSize(width: 480, height: 270, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * 270)
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        return SHA256.hash(data: Data(bytes: buffer.contents(), count: row * 270)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    func testSpeed() async throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_LIVE_SPEED"] == "1" else { throw XCTSkip("Set MACPOLY_LIVE_SPEED=1 to measure.") }
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice()), passes = 64
        for smoke in [false, true] {
            if smoke { _ = try SharedShaders.volumeTracer(device: device) }
            var scene = DocumentSnapshot.makeDefault()
            if smoke {
                var cloud = SceneObject(name: "Smoke", collectionID: scene.rootCollectionID, transform: .init(), kind: .empty)
                cloud.volume = SceneVolume(kind: .fog, size: [3, 3, 3], look: VolumeLook(density: 0.6, color: [0.6, 0.6, 0.6], anisotropy: 0), fog: FogShape(edge: 0))
                scene.objects[cloud.id] = cloud
                scene.objectOrder.append(cloud.id)
                scene.collections[scene.rootCollectionID]?.objectIDs.append(cloud.id)
            }
            let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: nil, tick: 0, quality: .full, aspectRatio: 16.0 / 9)
            for round in 0..<4 {
                let renderer = MetalViewportRenderer(device: device)
                let view = MTKView(frame: CGRect(x: 0, y: 0, width: 480, height: 270), device: device)
                renderer.attach(to: view)
                view.autoResizeDrawable = false
                view.drawableSize = CGSize(width: 480, height: 270)
                renderer.isShotPreview = true
                renderer.maxViewportPathTraceSamples = 1
                renderer.shadingMode = .pathTraced
                renderer.currentPacket = packet
                let state = renderer.pathTraceViewportState
                view.draw()
                var start = CACurrentMediaTime(), first = state.sampleCount, longest = 0.0
                while state.sampleCount < passes, CACurrentMediaTime() - start < 30 {
                    if first < 4, state.sampleCount >= 4 { (start, first, longest) = (CACurrentMediaTime(), state.sampleCount, 0) }
                    let before = CACurrentMediaTime()
                    view.draw()
                    longest = max(longest, CACurrentMediaTime() - before)
                    await Task.yield()
                }
                let hash = try sum(of: XCTUnwrap(state.accumBeauty), on: XCTUnwrap(renderer.commandQueue))
                // All earlier frames are on the same queue, so they are finished here too.
                let seconds = CACurrentMediaTime() - start
                print(String(format: "SPEED smoke %@ round %d: %.2f ms per pass, %.0f passes per second, longest draw %.1f ms, sum %@", "\(smoke)", round,
                             seconds * 1000 / Double(state.sampleCount - first), Double(state.sampleCount - first) / seconds, longest * 1000, hash))
            }
        }
    }
}
