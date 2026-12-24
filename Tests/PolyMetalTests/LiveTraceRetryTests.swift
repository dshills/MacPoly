import MetalKit
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

/// The live view traces again by itself after a reset, and never waits on the main thread.
@MainActor
final class LiveTraceRetryTests: XCTestCase {
    private static let hang = NSError(domain: MTLCommandBufferErrorDomain, code: Int(MTLCommandBufferError.timeout.rawValue),
                                      userInfo: [NSLocalizedDescriptionKey: "Caused GPU Hang Error"])
    private static let broken = NSError(domain: MTLCommandBufferErrorDomain, code: Int(MTLCommandBufferError.pageFault.rawValue))

    func testPausesGrowAndEndAndOldLossesAreForgotten() throws {
        var retry = LiveTraceRetry(), now = 100.0, pauses: [Double] = []
        XCTAssertTrue(retry.mayTrace(at: now))
        while let pause = retry.lost(at: now, reset: true) {
            pauses.append(pause)
            XCTAssertFalse(retry.mayTrace(at: now + pause - 0.01))
            XCTAssertTrue(retry.mayTrace(at: now + pause))
            now += pause
        }
        XCTAssertEqual(pauses, [0.25, 0.5, 1, 2, 4])
        XCTAssertTrue(retry.gaveUp)
        retry.sceneChanged()
        XCTAssertFalse(retry.mayTrace(at: now + 1e6), "An edit must not start the resets again.")

        retry = LiveTraceRetry()
        for minute in 0..<30 { XCTAssertEqual(retry.lost(at: Double(minute) * 60, reset: true), 0.25) }

        retry = LiveTraceRetry()
        while retry.lost(at: 0, reset: false) != nil {}
        XCTAssertFalse(retry.mayTrace(at: 1e6))
        retry.sceneChanged()
        XCTAssertTrue(retry.mayTrace(at: 0), "Another scene may work.")
    }

    /// Fails finished buffers whose label contains `part`: the first `count` of them.
    private func view(failing part: String, _ count: Int, with error: NSError) throws -> (MTKView, MetalViewportRenderer, () -> Int) {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a graphics processor with Metal ray tracing.")
        }
        let renderer = MetalViewportRenderer(device: device)
        var seen = 0
        renderer.simulatedTraceFailure = { buffer in
            guard buffer.label?.contains(part) == true else { return nil }
            seen += 1
            return seen <= count ? error : nil
        }
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: 64, height: 48), device: device)
        renderer.attach(to: view)
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: 64, height: 48)
        renderer.isShotPreview = true
        renderer.shadingMode = .pathTraced
        renderer.currentPacket = SceneEvaluator().evaluate(snapshot: .makeDefault(), frame: 0, quality: .full)
        return (view, renderer, { seen })
    }

    /// Draws for up to `seconds` and returns the longest time that one draw kept the main thread.
    private func draw(_ view: MTKView, for seconds: Double, until done: () -> Bool) async throws -> Double {
        let start = CACurrentMediaTime()
        var longest = 0.0
        while !done(), CACurrentMediaTime() - start < seconds {
            let before = CACurrentMediaTime()
            view.draw()
            longest = max(longest, CACurrentMediaTime() - before)
            try await Task.sleep(for: .milliseconds(5))
        }
        return longest
    }

    func testTheViewGoesOnAfterTheTracerOrTheSceneWasLost() async throws {
        for part in ["BuildDummy", "BuildBLAS", "BuildTLAS"] {
            let (view, renderer, seen) = try view(failing: part, 2, with: Self.hang)
            let start = CACurrentMediaTime()
            let longest = try await draw(view, for: 20) { renderer.pathTraceSampleCount >= 2 }
            print("LIVE \(part): traced after \(Int((CACurrentMediaTime() - start) * 1000)) ms, longest draw \(Int(longest * 1000)) ms")
            XCTAssertGreaterThanOrEqual(renderer.pathTraceSampleCount, 2, part)
            XCTAssertGreaterThanOrEqual(seen(), 3, part)
            XCTAssertEqual(renderer.traceRetry.losses, 2, part)
            XCTAssertGreaterThanOrEqual(CACurrentMediaTime() - start, 0.75, "\(part): the pauses are kept")
        }
    }

    /// Attempts are counted, not frames: a scene that cannot be built must not be tried with every frame.
    func testABuildThatKeepsFailingIsNotTriedWithEveryFrame() async throws {
        let (view, renderer, seen) = try view(failing: "BuildTLAS", .max, with: Self.broken)
        _ = try await draw(view, for: 1) { false }
        XCTAssertGreaterThan(renderer.diagnostics().renderedFrameCount, 5, "The other picture is drawn meanwhile.")
        XCTAssertLessThanOrEqual(seen(), 3)
        XCTAssertEqual(renderer.pathTraceSampleCount, 0)
        XCTAssertFalse(renderer.traceRetry.mayTrace(at: CACurrentMediaTime()))
    }

    func testChoosingTheModeAgainStartsOver() async throws {
        let (view, renderer, seen) = try view(failing: "BuildDummy", 6, with: Self.hang)
        _ = try await draw(view, for: 20) { renderer.traceRetry.gaveUp }
        XCTAssertTrue(renderer.traceRetry.gaveUp)
        XCTAssertEqual(seen(), 6)
        _ = try await draw(view, for: 0.3) { false }
        XCTAssertEqual(seen(), 6, "Nothing is tried after the last attempt.")
        renderer.shadingMode = .solid
        renderer.shadingMode = .pathTraced
        _ = try await draw(view, for: 10) { renderer.pathTraceSampleCount >= 1 }
        XCTAssertGreaterThanOrEqual(renderer.pathTraceSampleCount, 1)
    }
}
