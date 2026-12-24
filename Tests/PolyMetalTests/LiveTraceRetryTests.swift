import MetalKit
import os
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
    private func view(failing part: String, _ count: Int, with error: NSError, then later: NSError? = nil) throws -> (MTKView, MetalViewportRenderer, () -> Int) {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a graphics processor with Metal ray tracing.")
        }
        _ = try SharedShaders.tracer(device: device) // Compiling them takes its own time once.
        let renderer = MetalViewportRenderer(device: device)
        let seen = OSAllocatedUnfairLock(initialState: 0)
        renderer.simulatedTraceFailure = { buffer in
            guard buffer.label?.contains(part) == true else { return nil }
            let turn = seen.withLock { $0 += 1; return $0 }
            return turn > count ? nil : turn == 1 ? error : later ?? error
        }
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: 64, height: 48), device: device)
        renderer.attach(to: view)
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: 64, height: 48)
        renderer.isShotPreview = true
        renderer.shadingMode = .pathTraced
        renderer.currentPacket = SceneEvaluator().evaluate(snapshot: .makeDefault(), frame: 0, quality: .full)
        return (view, renderer, { seen.withLock { $0 } })
    }

    /// Draws for up to `seconds` and returns the longest time that one draw kept the main thread.
    private func draw(_ view: MTKView, for seconds: Double, until done: () -> Bool) async throws -> Double {
        let start = CACurrentMediaTime()
        var longest = 0.0
        while !done(), CACurrentMediaTime() - start < seconds {
            let before = CACurrentMediaTime()
            view.draw()
            longest = max(longest, CACurrentMediaTime() - before)
            // Before the wait, because a busy Mac can make that longer than the pause a test wants to look at.
            if done() { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        return longest
    }

    func testTheViewGoesOnAfterTheTracerOrTheSceneWasLost() async throws {
        for part in ["BuildDummy", "BuildBLAS", "BuildTLAS"] {
            let (view, renderer, seen) = try view(failing: part, 2, with: Self.hang)
            var told: [Bool] = []
            renderer.onRecovery = { told.append($0) }
            let start = CACurrentMediaTime()
            let longest = try await draw(view, for: 20) { renderer.pathTraceSampleCount >= 2 }
            // Longer than any of the pauses would mean that the main thread waited for one.
            XCTAssertLessThan(longest, 0.25, "\(part): one draw kept the main thread")
            print("LIVE \(part): traced after \(Int((CACurrentMediaTime() - start) * 1000)) ms, longest draw \(Int(longest * 1000)) ms")
            XCTAssertGreaterThanOrEqual(renderer.pathTraceSampleCount, 2, part)
            XCTAssertGreaterThanOrEqual(seen(), 3, part)
            XCTAssertEqual(renderer.traceRetry.losses, 2, part)
            XCTAssertEqual(told, [true, false], "\(part): the view says once that it goes on, until it did")
            XCTAssertGreaterThanOrEqual(CACurrentMediaTime() - start, 0.75, "\(part): the pauses are kept")
        }
    }

    func testALossOfAnotherKindDoesNotEndTheLineBeforeThePictureIsBack() async throws {
        let (view, renderer, seen) = try view(failing: "BuildTLAS", 2, with: Self.hang, then: Self.broken)
        var told: [Bool] = []
        renderer.onRecovery = { told.append($0) }
        _ = try await draw(view, for: 20) { renderer.traceRetry.losses == 2 }
        XCTAssertEqual(seen(), 2)
        XCTAssertTrue(renderer.recoversFromReset, "No good picture has come since the reset.")
        XCTAssertEqual(told, [true])
        _ = try await draw(view, for: 20) { renderer.pathTraceSampleCount >= 1 }
        XCTAssertFalse(renderer.recoversFromReset)
        XCTAssertEqual(told, [true, false])
    }

    /// Attempts are counted, not frames: a scene that cannot be built must not be tried with every frame.
    func testABuildThatKeepsFailingIsNotTriedWithEveryFrame() async throws {
        let (view, renderer, seen) = try view(failing: "BuildTLAS", .max, with: Self.broken)
        _ = try await draw(view, for: 1) { false }
        XCTAssertGreaterThan(renderer.diagnostics().renderedFrameCount, 5, "The other picture is drawn meanwhile.")
        XCTAssertLessThanOrEqual(seen(), 3)
        XCTAssertEqual(renderer.pathTraceSampleCount, 0)
        XCTAssertFalse(renderer.recoversFromReset, "This scene is broken. The graphics chip was not reset.")
        XCTAssertFalse(renderer.traceRetry.mayTrace(at: CACurrentMediaTime()))
    }

    func testChoosingTheModeAgainStartsOver() async throws {
        let (view, renderer, seen) = try view(failing: "BuildDummy", 13, with: Self.hang)
        var told: [Bool] = []
        renderer.onTracingStopped = { told.append($0) }
        _ = try await draw(view, for: 20) { renderer.traceRetry.gaveUp }
        XCTAssertTrue(renderer.traceRetry.gaveUp)
        XCTAssertTrue(renderer.tracingStopped)
        XCTAssertEqual(told, [true])
        XCTAssertTrue(renderer.stoppedByResets)
        XCTAssertFalse(renderer.recoversFromReset)
        XCTAssertEqual(seen(), 6)
        _ = try await draw(view, for: 0.3) { false }
        XCTAssertEqual(seen(), 6, "Nothing is tried after the last attempt.")
        renderer.retryTracing()
        XCTAssertEqual(told, [true, false])
        _ = try await draw(view, for: 20) { renderer.traceRetry.gaveUp }
        XCTAssertEqual(seen(), 12, "A click gives it the same attempts once more.")
        XCTAssertEqual(told, [true, false, true])
        renderer.shadingMode = .solid
        XCTAssertFalse(renderer.tracingStopped)
        XCTAssertFalse(renderer.stoppedByResets)
        renderer.shadingMode = .pathTraced
        _ = try await draw(view, for: 10) { renderer.pathTraceSampleCount >= 1 }
        XCTAssertGreaterThanOrEqual(renderer.pathTraceSampleCount, 1)
        XCTAssertEqual(told, [true, false, true, false])
    }

    func testLeavingRayTracedDuringAPauseCancelsTheRetry() async throws {
        let (view, renderer, seen) = try view(failing: "BuildDummy", .max, with: Self.hang)
        _ = try await draw(view, for: 10) { renderer.traceRetry.losses == 2 }
        let retry = try XCTUnwrap(renderer.nextAttempt)
        renderer.shadingMode = .solid
        XCTAssertTrue(retry.isCancelled)
        XCTAssertNil(renderer.nextAttempt)
        _ = try await draw(view, for: 0.8) { false }
        XCTAssertEqual(seen(), 2, "Nothing is tried in another mode.")
        XCTAssertEqual(renderer.traceRetry.losses, 0)
    }
}
