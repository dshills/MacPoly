import MetalKit
import os
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

/// Fails chosen finished command buffers, counted from 1 per kind of label. Called from Metal's own threads.
final class LiveFaults: Sendable {
    private struct State { var seen: [String: Int] = [:] }
    private let plan: [String: Set<Int>]
    private let always: Set<String>
    private let state = OSAllocatedUnfairLock(initialState: State())
    init(_ plan: [String: Set<Int>] = [:], always: Set<String> = []) { (self.plan, self.always) = (plan, always) }

    func seen(_ kind: String) -> Int { state.withLock { $0.seen[kind] ?? 0 } }

    func judge(_ buffer: any MTLCommandBuffer) -> NSError? {
        let kind = (buffer.label ?? "").split(separator: ".").last.map(String.init) ?? ""
        let count = state.withLock { state in
            state.seen[kind, default: 0] += 1
            return state.seen[kind]!
        }
        guard always.contains(kind) || plan[kind]?.contains(count) == true else { return nil }
        return NSError(domain: MTLCommandBufferErrorDomain, code: Int(MTLCommandBufferError.timeout.rawValue),
                       userInfo: [NSLocalizedDescriptionKey: "Caused GPU Hang Error"])
    }
}

/// The live view counts and shows only passes that really finished, and starts afresh after a loss.
@MainActor
final class LivePassTests: XCTestCase {
    private static let side = 48, passes = 12

    private static func packet(smoke: Bool) -> RenderPacket {
        var scene = DocumentSnapshot.makeDefault()
        if smoke {
            var cloud = SceneObject(name: "Smoke", collectionID: scene.rootCollectionID, transform: .init(), kind: .empty)
            cloud.volume = SceneVolume(kind: .fog, size: [3, 3, 3], look: VolumeLook(density: 0.6, color: [0.6, 0.6, 0.6], anisotropy: 0), fog: FogShape(edge: 0))
            scene.objects[cloud.id] = cloud
            scene.objectOrder.append(cloud.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(cloud.id)
        }
        return SceneEvaluator().evaluate(snapshot: scene, clipID: nil, tick: 0, quality: .full, aspectRatio: 1)
    }

    private func open(_ packet: RenderPacket, _ faults: LiveFaults = LiveFaults(), size: CGSize = .init(width: side, height: side))
        throws -> (view: MTKView, renderer: MetalViewportRenderer) {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a graphics processor with Metal ray tracing.")
        }
        _ = try SharedShaders.tracer(device: device)
        if !packet.volumes.isEmpty { _ = try SharedShaders.volumeTracer(device: device) } // Otherwise it compiles on the side first.
        let renderer = MetalViewportRenderer(device: device)
        renderer.simulatedTraceFailure = faults.judge
        let view = MTKView(frame: CGRect(origin: .zero, size: size), device: device)
        renderer.attach(to: view)
        view.autoResizeDrawable = false
        view.drawableSize = size
        renderer.isShotPreview = true
        renderer.maxViewportPathTraceSamples = 1
        renderer.shadingMode = .pathTraced
        renderer.pathTraceViewportState.adaptsBands = false
        renderer.pathTraceViewportState.bandPixels = 16 * Self.side
        renderer.currentPacket = packet
        return (view, renderer)
    }

    /// Traces until `passes` are complete and returns their sum, and the longest time that a draw kept the main thread.
    private func trace(_ view: MTKView, _ renderer: MetalViewportRenderer, passes: Int = LivePassTests.passes) async throws -> (sum: Data, longest: Double) {
        let state = renderer.pathTraceViewportState, start = CACurrentMediaTime()
        var longest = 0.0
        while state.completed < passes, CACurrentMediaTime() - start < 30 {
            if state.sampleCount < passes {
                let before = CACurrentMediaTime()
                view.draw()
                longest = max(longest, CACurrentMediaTime() - before)
            }
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTAssertEqual(state.completed, passes)
        XCTAssertEqual(state.sampleCount, passes)
        return (try bytes(XCTUnwrap(state.accumBeauty)), longest)
    }

    private func bytes(_ texture: any MTLTexture) throws -> Data {
        let row = texture.width * 16, length = row * texture.height
        let queue = try XCTUnwrap(texture.device.makeCommandQueue()), command = try XCTUnwrap(queue.makeCommandBuffer())
        let buffer = try XCTUnwrap(texture.device.makeBuffer(length: length, options: .storageModeShared)), blit = try XCTUnwrap(command.makeBlitCommandEncoder())
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: .init(), sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: length)
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        return Data(bytes: buffer.contents(), count: length)
    }

    func testThePictureIsTheSameAfterAnyLostPass() async throws {
        for smoke in [false, true] {
            let packet = Self.packet(smoke: smoke)
            let calm = try open(packet)
            let expected = try await trace(calm.view, calm.renderer).sum
            XCTAssertEqual(Set(expected).count > 8, true, "There is a picture.")
            let undivided = try open(packet)
            undivided.renderer.pathTraceViewportState.bandPixels = Self.side * Self.side
            let whole = try await trace(undivided.view, undivided.renderer).sum
            XCTAssertTrue(whole == expected, "smoke \(smoke): bands change the picture")
            let plans: [(String, [String: Set<Int>], Int)] = [
                ("first", ["ViewportFrame": [1]], 1), ("middle", ["ViewportFrame": [6]], 1), ("last", ["ViewportFrame": [Self.passes]], 1),
                ("one band", ["ViewportBand": [8]], 1)]
            for (name, plan, losses) in plans {
                let faults = LiveFaults(plan), (view, renderer) = try open(packet, faults)
                let found = try await trace(view, renderer)
                XCTAssertTrue(found.sum == expected, "\(name), smoke \(smoke)")
                XCTAssertEqual(renderer.traceRetry.losses, losses, "\(name), smoke \(smoke)")
                XCTAssertLessThan(found.longest, 0.25, "\(name), smoke \(smoke): the main thread waited")
                XCTAssertGreaterThanOrEqual(faults.seen("ViewportBand"), 3 * Self.passes, "\(name), smoke \(smoke): each band has its own buffer.")
            }
        }
    }

    func testFramesLostTogetherAreOneLoss() async throws {
        let packet = Self.packet(smoke: false), calm = try open(packet)
        let expected = try await trace(calm.view, calm.renderer).sum
        let (view, renderer) = try open(packet, LiveFaults(["ViewportFrame": [1, 2, 3]]))
        // Without a pause between them the main thread hears of the first loss only after the third frame.
        for _ in 0..<3 { view.draw() }
        XCTAssertGreaterThanOrEqual(renderer.pathTraceViewportState.sampleCount, 2)
        let found = try await trace(view, renderer)
        XCTAssertEqual(renderer.traceRetry.losses, 1)
        XCTAssertTrue(found.sum == expected)
    }

    /// Frames in flight behind a lost one add to a broken sum. They completed, and still must not be shown or counted.
    func testNothingAfterALossIsGood() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice()), queue = try XCTUnwrap(device.makeCommandQueue())
        let accumulation = LiveAccumulation(), faults = LiveFaults(["Band": [2]])
        let outcomes = OSAllocatedUnfairLock(initialState: [LivePass.Outcome]())
        var buffers: [any MTLCommandBuffer] = []
        for _ in 0..<3 {
            let pass = LivePass(accumulation: accumulation, bandPixels: 1, simulatedFailure: faults.judge)
            for label in ["Band", "Frame"] {
                let buffer = try XCTUnwrap(queue.makeCommandBuffer())
                buffer.label = label
                if label == "Band" { pass.track(band: buffer) } else { pass.track(frame: buffer) { outcome in outcomes.withLock { $0.append(outcome) } } }
                buffers.append(buffer)
            }
        }
        for buffer in buffers { buffer.commit() }
        for buffer in buffers { buffer.waitUntilCompleted() }
        let found = outcomes.withLock { $0 }
        XCTAssertEqual(found.map(\.isGood), [true, false, false])
        XCTAssertEqual(found.map { $0.failure == nil }, [true, false, true])
    }

    /// The caller's `done` holds the pass, as the live view's does. A finished pass must still go, or each one keeps its drawable.
    func testAFinishedPassIsReleased() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice()), queue = try XCTUnwrap(device.makeCommandQueue())
        weak var kept: LivePass?
        let ran = OSAllocatedUnfairLock(initialState: 0)
        try autoreleasepool {
            let pass = LivePass(accumulation: LiveAccumulation(), bandPixels: 1, simulatedFailure: nil)
            kept = pass
            let band = try XCTUnwrap(queue.makeCommandBuffer()), frame = try XCTUnwrap(queue.makeCommandBuffer())
            pass.track(band: band)
            pass.track(frame: frame) { _ in withExtendedLifetime(pass) { ran.withLock { $0 += 1 } } }
            band.commit()
            frame.commit()
            frame.waitUntilCompleted()
        }
        for _ in 0..<200 where kept != nil { Thread.sleep(forTimeInterval: 0.005) }
        XCTAssertEqual(ran.withLock { $0 }, 1)
        XCTAssertNil(kept)
    }

    func testTheLastPictureStaysInAShortPauseAndTheViewGoesOnAfterAMove() async throws {
        let (view, renderer) = try open(Self.packet(smoke: false), LiveFaults(["ViewportFrame": [4]]))
        let deadline = CACurrentMediaTime() + 30
        while renderer.traceRetry.losses == 0, CACurrentMediaTime() < deadline { view.draw(); try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(renderer.traceRetry.losses, 1)
        let frames = renderer.diagnostics().renderedFrameCount
        for _ in 0..<5 { view.draw() }
        XCTAssertEqual(renderer.diagnostics().renderedFrameCount, frames, "The last good picture stays.")
        XCTAssertFalse(renderer.traceRetry.mayTrace(at: CACurrentMediaTime()))
        renderer.currentPacket = Self.packet(smoke: true)
        view.draw()
        XCTAssertEqual(renderer.diagnostics().renderedFrameCount, frames + 1, "Another scene is drawn at once, without tracing.")
        XCTAssertEqual(renderer.pathTraceViewportState.sampleCount, 0)
        _ = try await trace(view, renderer)
    }

    func testPassesThatAlwaysFailEndWithTheNormalView() async throws {
        let faults = LiveFaults(always: ["ViewportFrame"]), (view, renderer) = try open(Self.packet(smoke: false), faults)
        let start = CACurrentMediaTime()
        var longest = 0.0
        while !renderer.tracingStopped, CACurrentMediaTime() - start < 30 {
            let before = CACurrentMediaTime()
            view.draw()
            longest = max(longest, CACurrentMediaTime() - before)
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(renderer.tracingStopped)
        XCTAssertLessThan(longest, 0.25)
        XCTAssertGreaterThan(CACurrentMediaTime() - start, 7.5, "All pauses were kept.")
        try await Task.sleep(for: .milliseconds(100))
        let attempts = faults.seen("ViewportFrame"), frames = renderer.diagnostics().renderedFrameCount
        XCTAssertLessThanOrEqual(attempts, 18, "At most three frames for each of six attempts.")
        for _ in 0..<20 { view.draw(); try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(faults.seen("ViewportFrame"), attempts, "Nothing is traced any more.")
        XCTAssertGreaterThan(renderer.diagnostics().renderedFrameCount, frames, "The normal picture is drawn.")
        XCTAssertEqual(renderer.pathTraceSampleCount, 0)
    }

    func testBandsFollowTheirTime() {
        let state = MetalPathTracer.ProgressiveViewportState()
        state.tracesSmoke = true
        state.adaptBands(from: 200_000, slowest: 0.015)
        XCTAssertEqual(state.bandPixels, 256 * 1024, "In the range nothing changes.")
        state.adaptBands(from: 200_000, slowest: 0.060)
        state.adaptBands(from: 200_000, slowest: 0.060)
        XCTAssertEqual(state.bandPixels, 50_000, "Several passes of the same size shrink it once.")
        state.adaptBands(from: 200_000, slowest: 0.001)
        XCTAssertEqual(state.bandPixels, 400_000, "It grows at most twofold.")
        state.adaptBands(from: 400_000, slowest: 0.001)
        XCTAssertEqual(state.bandPixels, 512 * 1024, "It has a limit.")
        state.adaptBands(from: 5_000, slowest: 5)
        XCTAssertEqual(state.bandPixels, 4 * 1024)
        XCTAssertEqual(state.rowsPerBand(width: 3840, height: 2160), 45, "At most 48 bands.")
        XCTAssertEqual(state.rowsPerBand(width: 480, height: 270), 16)
    }

    func testBandsWithoutSmokeAreLonger() {
        let state = MetalPathTracer.ProgressiveViewportState()
        state.adaptBands(from: 200_000, slowest: 0.060)
        XCTAssertEqual(state.bandPixels, 256 * 1024, "In the range nothing changes.")
        state.adaptBands(from: 200_000, slowest: 0.240)
        XCTAssertEqual(state.bandPixels, 50_000)
        for _ in 0..<12 { state.adaptBands(from: state.bandPixels, slowest: 0.001) }
        XCTAssertGreaterThanOrEqual(state.rowsPerBand(width: 3840, height: 2160), 2160, "A fast scene goes in one piece.")
        state.tracesSmoke = true
        XCTAssertEqual(state.rowsPerBand(width: 3840, height: 2160), 136, "Smoke that appears starts with short bands.")
    }
}
