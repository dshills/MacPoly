import MetalKit
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

/// The first start after an update: the window is there before the shaders are.
@MainActor
final class GettingReadyTests: XCTestCase {
    private func renderer() throws -> (MetalViewportRenderer, RenderPacket) {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        SharedShaders.discard()
        let renderer = MetalViewportRenderer(device: device, waitsForShaders: false)
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), clipID: nil, tick: 0, quality: .viewport, aspectRatio: 1)
        renderer.currentPacket = packet
        return (renderer, packet)
    }

    func testTheViewFollowsWhenTheShadersAreThere() async throws {
        let (renderer, _) = try renderer()
        // Nothing can finish before this test waits for the first time, because it needs the main thread.
        XCTAssertTrue(renderer.isGettingReady)
        XCTAssertTrue(renderer.awaitsFirstPicture)
        XCTAssertFalse(renderer.isDeviceAvailable)
        XCTAssertNil(renderer.deviceFailureMessage, "Waiting is not a failure")
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: 64, height: 64), device: renderer.device)
        renderer.attach(to: view)
        renderer.draw(in: view)
        let ready = expectation(description: "ready")
        renderer.onDeviceStateChanged = { available, message in
            XCTAssertTrue(available, message ?? "")
            ready.fulfill()
        }
        await fulfillment(of: [ready], timeout: 60)
        XCTAssertFalse(renderer.isGettingReady)
        XCTAssertTrue(renderer.isDeviceAvailable)
        XCTAssertTrue(renderer.awaitsFirstPicture, "Clicks still wait for something to see")
#if DEBUG // `treatCurrentFrameAsDisplayed` is only in debug builds.
        var shown = 0
        renderer.onFirstPicture = { shown += 1 }
        renderer.treatCurrentFrameAsDisplayed()
        renderer.treatCurrentFrameAsDisplayed()
        XCTAssertEqual(shown, 1)
        XCTAssertFalse(renderer.awaitsFirstPicture)
#endif
    }

    func testAPictureThatCannotComeBackWaits() throws {
        let (renderer, packet) = try renderer()
        XCTAssertTrue(renderer.isGettingReady)
        let pixels = try renderer.renderCameraPreviewRGBA8(packet: packet, width: 32, height: 32)
        XCTAssertEqual(pixels.count, 32 * 32 * 4)
        XCTAssertGreaterThan(Set(pixels).count, 2, "Not an empty picture")
        XCTAssertFalse(renderer.isGettingReady)
    }

    func testLosingTheGraphicsChipEndsTheWait() throws {
        let (renderer, _) = try renderer()
        var ended = 0
        renderer.onFirstPicture = { ended += 1 }
        renderer.handleDeviceLoss()
        XCTAssertFalse(renderer.isGettingReady)
        XCTAssertFalse(renderer.awaitsFirstPicture)
        XCTAssertEqual(ended, 1)
        XCTAssertNotNil(renderer.deviceFailureMessage)
    }

    func testAViewWaitsUnlessAskedNotTo() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        SharedShaders.discard()
        XCTAssertTrue(MetalViewportRenderer(device: device).isDeviceAvailable)
        let second = MetalViewportRenderer(device: device, waitsForShaders: false)
        XCTAssertFalse(second.isGettingReady, "Shaders that are there need no wait")
        XCTAssertTrue(second.isDeviceAvailable)
    }
}
