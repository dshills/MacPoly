import Foundation
import Metal
import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class PrimaryVisibilityTests: XCTestCase {
    func testCalibratedSigmaTracksSampleDeviationAndReplaysHalfGuides() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        options.mathMode = .safe
        let library = try device.makeLibrary(source: PathTracerShaderSources.pathTracerMSL + """

        kernel void probeCalibratedSigma(device const float* samples [[buffer(0)]],
                                         device float* results [[buffer(1)]],
                                         uint2 tid [[thread_position_in_grid]]) {
            uint2 pixel = uint2(tid.x % 64u, tid.x / 64u) + uint2(246u, 343u);
            uint base = tid.y * 1024u;
            uint index = (tid.y * 2048u + tid.x) * 3u;
            float mean = samples[base], sigma = 1.0f;
            for (uint n = 1u; n < 1024u; ++n) {
                float x = samples[base + n];
                float next = ptCalibratedSigma(sigma, abs(x - mean), n, pixel);
                sigma = float(half(next));
                if (sigma != next) {
                    results[index] = -1.0f;
                    return;
                }
                mean += (x - mean) / float(n + 1u);
                if (n == 1u || n == 255u || n == 1023u) results[index++] = sigma;
            }
        }
        """, options: options)
        let kernel = try XCTUnwrap(library.makeFunction(name: "probeCalibratedSigma"))
        let pipeline = try device.makeComputePipelineState(function: kernel)
        let streams: [[Float]] = [
            (0..<1024).map { $0.isMultiple(of: 2) ? 64 : 256 },
            [1] + Array(repeating: 0.05, count: 1023),
            Array(repeating: 0.25, count: 1024)
        ]
        let input = try streams.flatMap { $0 }.withUnsafeBytes { bytes in
            try XCTUnwrap(device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared))
        }
        let pixels = 2048, checkpoints = [2, 256, 1024]
        let count = streams.count * pixels * checkpoints.count
        let queue = try XCTUnwrap(device.makeCommandQueue())
        func run(groupWidth: Int) throws -> [Float] {
            let output = try XCTUnwrap(device.makeBuffer(length: count * MemoryLayout<Float>.stride, options: .storageModeShared))
            let values = output.contents().bindMemory(to: Float.self, capacity: count)
            values.initialize(repeating: -1, count: count)
            let command = try XCTUnwrap(queue.makeCommandBuffer())
            let encoder = try XCTUnwrap(command.makeComputeCommandEncoder())
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(input, offset: 0, index: 0)
            encoder.setBuffer(output, offset: 0, index: 1)
            encoder.dispatchThreads(MTLSize(width: pixels, height: streams.count, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: groupWidth, height: 1, depth: 1))
            encoder.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            XCTAssertEqual(command.status, .completed, String(describing: command.error))
            return Array(UnsafeBufferPointer(start: values, count: count))
        }

        let first = try run(groupWidth: 32)
        let replay = try run(groupWidth: 64)
        XCTAssertTrue(first.elementsEqual(replay) { $0.bitPattern == $1.bitPattern })
        XCTAssertTrue(first.allSatisfy { $0.isFinite && $0 >= 0 }, "Every step must fit the half guide exactly")
        for (stream, samples) in streams.enumerated() {
            for (slot, n) in checkpoints.enumerated() {
                // Two-pass Double reference, independent of the online recurrence and its rounding.
                let prefix = samples.prefix(n).map(Double.init)
                let mean = prefix.reduce(0, +) / Double(n)
                let sumSquares = prefix.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) }
                let reference = sqrt(sumSquares / Double(n - 1))
                let estimates = (0..<pixels).map { Double(first[(stream * pixels + $0) * checkpoints.count + slot]) }
                let label = "Stream \(stream), sample \(n)"
                XCTAssertEqual(estimates.reduce(0, +) / Double(pixels), reference, accuracy: reference * 0.002, label)
                XCTAssertLessThanOrEqual(estimates.map { abs($0 - reference) }.max()!, reference * 0.05, label)
                if stream == 1 && n == 1024 {
                    XCTAssertGreaterThan(Set(estimates).count, 1, "Sparse-path rounding must use the pixel address")
                }
            }
        }
    }

    func testCorruptDispatchIsReplayedOrRejectedBeforePublication() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        let marker = "if (bounce == 0u && visibilityMode != 0u) {"
        // Simulate a successful dispatch with primary hits missing from one
        // sample. The 128-wide tile recovers when split into 32-row commands.
        // The smaller tile has a persistent error, even on split dispatches.
        let injected = """
        if (visibilityMode != 2u && bounce == 0u && sample == 3u &&
            (params.width == 73u || (params.width == 128u && firstRow == 0u && gid.y >= 42u))) didHit = false;
        if (visibilityMode == 1u && params.width == 80u && bounce == 0u && sample == 3u && sIdx == 3u)
            didHit = !didHit;
        if (visibilityMode == 2u && params.width == 48u && localPixel.z == 31u && sample == 31u)
            didHit = !didHit;
        if ((params.width == 288u || (kReplayOnly && params.width == 256u)) &&
            visibilityMode == 2u && sample == 3u &&
            gid.x + 1u == params.width && gid.y + 1u == params.height) didHit = !didHit;
        \(marker)
        """
        let source = PathTracerShaderSources.pathTracerMSL.replacingOccurrences(of: marker, with: injected)
        XCTAssertNotEqual(source, PathTracerShaderSources.pathTracerMSL)
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        options.mathMode = .safe
        let broken = try MetalPathTracer(device: device, library: device.makeLibrary(source: source, options: options))
        let tracer = try MetalPathTracer(device: device)
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), frame: 0, quality: .full, aspectRatio: 1)
        for export in [false, true] {
            try checkPublication(broken: broken, tracer: tracer, packet: packet, export: export)
        }

        // A command reset followed by a successful visibility retry
        // affects one tile, even though the two failures are distinct.
        var reset = false
        broken.recoveryWait = { _ in }
        broken.simulatedFailure = { command in
            guard !reset, command.label?.hasPrefix("MacPoly.PT.Batch.") == true else { return nil }
            reset = true
            return NSError(domain: MTLCommandBufferErrorDomain, code: Int(MTLCommandBufferError.Code.timeout.rawValue))
        }
        let retryPlan = PathTraceTilePlan(width: 128, height: 128)
        let retrySettings = PathTracerSettings(samplesPerPixel: 4, maxBounces: 2, enableDenoiser: false)
        let counts = try broken.renderTiles(packet: packet, settings: retrySettings, plan: retryPlan) { _ in }
        broken.simulatedFailure = nil
        XCTAssertTrue(reset)
        XCTAssertEqual(counts.completedTiles, 1)
        XCTAssertEqual(counts.retriedTiles, 1)

        // Only the specialized replay sees the 256-wide fault. Even though
        // display conversion shares the last command, the writer must still
        // accept the first band from a clean render after the rejection.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let png = try TilePNG(url: file, width: 256, height: 256)
        let plan = PathTraceTilePlan(width: 256, height: 256, calibrated: true)
        let color = PathTracerSettings(samplesPerPixel: 4, maxBounces: 2, enableDenoiser: false, enableAOVExport: false)
        XCTAssertThrowsError(try broken.renderPNGTiles(packet: packet, settings: color, plan: plan, to: png)) {
            XCTAssertTrue($0 is PrimaryVisibilityMismatch, $0.localizedDescription)
            XCTAssertTrue($0.localizedDescription.contains("pixel (255, 255), sample 3."))
        }
        XCTAssertThrowsError(try png.finish())
        _ = try tracer.renderPNGTiles(packet: packet, settings: color, plan: plan, to: png)
        try png.finish()

        // The 48-wide tile flips bit 31 during replay. The 80-wide tile
        // flips the fourth hit inside a color batch with eight-layer replay.
        // Both must recover by restarting the full sample range.
        for side in [48, 80] {
            let small = PathTraceTilePlan(width: side, height: side, sampleStart: 23, calibrated: true)
            let settings = PathTracerSettings(samplesPerPixel: 35, maxBounces: 2, enableDenoiser: false)
            var expected: PathTraceTile?, result: PathTraceTile?
            _ = try tracer.renderTiles(packet: packet, settings: settings, plan: small) { expected = $0 }
            let metrics = try broken.renderTiles(packet: packet, settings: settings, plan: small) { result = $0 }
            XCTAssertEqual(metrics.retriedTiles, 1)
            let before = try XCTUnwrap(expected), after = try XCTUnwrap(result)
            XCTAssertTrue(before.beauty == after.beauty && before.rgba8 == after.rgba8)
            XCTAssertTrue(before.albedo == after.albedo && before.normal == after.normal && before.depth == after.depth)
        }
    }

    private func checkPublication(broken: MetalPathTracer, tracer: MetalPathTracer, packet: RenderPacket, export: Bool) throws {
        let settings = PathTracerSettings(samplesPerPixel: 4, maxBounces: 2, enableDenoiser: false, enableAOVExport: export)
        let plan = PathTraceTilePlan(width: 128, height: 128, transparentBackground: true)
        var reference: PathTraceTile?, received = 0
        _ = try tracer.renderTiles(packet: packet, settings: settings, plan: plan) { reference = $0 }
        let metrics = try broken.renderTiles(packet: packet, settings: settings, plan: plan) { corrected in
            received += 1
            let expected = try XCTUnwrap(reference)
            XCTAssertEqual(corrected.rgba8, expected.rgba8)
            XCTAssertEqual(corrected.beauty, expected.beauty)
            XCTAssertEqual(corrected.depth, expected.depth)
            XCTAssertEqual(corrected.normal, expected.normal)
            XCTAssertEqual(corrected.albedo, expected.albedo)
            XCTAssertEqual(corrected.passes, expected.passes)
        }
        XCTAssertEqual(metrics.retriedTiles, 1)
        XCTAssertEqual(received, 1)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let persistent = PathTraceTilePlan(width: 73, height: 73, transparentBackground: true)
        XCTAssertThrowsError(try broken.renderTiles(packet: packet, settings: settings, plan: persistent,
            checkpointDirectory: folder, consume: { _ in XCTFail("Unverified tile reached the consumer.") })) {
            XCTAssertTrue($0 is PrimaryVisibilityMismatch, $0.localizedDescription)
        }
        let fresh = try tracer.renderTiles(packet: packet, settings: settings, plan: persistent,
            checkpointDirectory: folder, consume: { _ in })
        XCTAssertEqual(fresh.resumedTiles, 0)

        // The last pixel of the last sample is in its own verifier command
        // on the calibrated path. Drain even this final buffer before reading
        // the status word or passing an apparently healthy tile downstream.
        let trailing = PathTraceTilePlan(width: 288, height: 269, tileSize: 288, calibrated: true)
        XCTAssertThrowsError(try broken.renderTiles(packet: packet, settings: settings, plan: trailing,
            consume: { _ in XCTFail("Late verification failure escaped.") })) {
            XCTAssertTrue($0 is PrimaryVisibilityMismatch, $0.localizedDescription)
            XCTAssertTrue($0.localizedDescription.contains("pixel (287, 268), sample 3."))
        }
    }

    func testDroppedAdaptiveTailMustNotPublishOrCreateACheckpoint() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        let marker = "if (bounce == 0u && visibilityMode != 0u) {"
        // Omit the last active dispatch after warmup, including the first
        // sample of a new verification window. An adaptive stop occurs
        // earlier in the kernel and cannot fire this injection.
        let fault = """
        if (visibilityMode == 1u && bounce == 0u &&
            ((params.width == 63u && sample == 16u) ||
             (params.width == 65u && sample == 32u) ||
             (params.width == 68u && sample == 16u && batchCount == 4u))) return;
        \(marker)
        """
        let source = PathTracerShaderSources.pathTracerMSL.replacingOccurrences(of: marker, with: fault)
            .replacingOccurrences(of: "if (wroteAny) {", with: """
                if (wroteAny && visibilityMode == 1u && params.width == 69u) return;
                if (wroteAny) {
                """)
        XCTAssertTrue(source.contains(fault) && source.contains("params.width == 69u"))
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        options.mathMode = .safe
        let broken = try MetalPathTracer(device: device, library: device.makeLibrary(source: source, options: options))
        let clean = try MetalPathTracer(device: device)
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), frame: 0, quality: .full, aspectRatio: 1)
        for (side, spp) in [(63, 17), (65, 33), (68, 20), (69, 1)] {
            let settings = PathTracerSettings(samplesPerPixel: spp, maxBounces: 3, enableDenoiser: false)
            let plan = PathTraceTilePlan(width: side, height: side, sampleStart: 23)
            var reference: PathTraceTile?
            _ = try clean.renderTiles(packet: packet, settings: settings, plan: plan) { reference = $0 }
            let expected = try XCTUnwrap(reference)
            if side == 68 {
                var result: PathTraceTile?
                let metrics = try broken.renderTiles(packet: packet, settings: settings, plan: plan) { result = $0 }
                XCTAssertEqual(metrics.retriedTiles, 1)
                let actual = try XCTUnwrap(result)
                XCTAssertTrue(actual.beauty == expected.beauty && actual.depth == expected.depth)
                XCTAssertTrue(actual.rgba8 == expected.rgba8 && actual.albedo == expected.albedo && actual.normal == expected.normal)
                continue
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            XCTAssertThrowsError(try broken.renderTiles(packet: packet, settings: settings, plan: plan,
                checkpointDirectory: folder) { tile in
                    let changed = zip(tile.beauty, expected.beauty).filter { $0 != $1 }.count
                    XCTFail("Published \(spp) spp with \(changed) incorrect linear pixels")
                }) { error in
                    XCTAssertTrue(error is PrimaryVisibilityMismatch)
                    XCTAssertTrue(error.localizedDescription.contains("Missing transport sample at pixel"))
                    XCTAssertTrue(error.localizedDescription.contains("sample \(23 + spp - 1)."))
                }
            let fresh = try clean.renderTiles(packet: packet, settings: settings, plan: plan,
                                               checkpointDirectory: folder) { tile in
                XCTAssertTrue(tile.beauty == expected.beauty)
            }
            XCTAssertEqual(fresh.resumedTiles, 0)
        }
    }

    func testStrideChecksLastAbsoluteSampleBeforeRendering() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        let tracer = try MetalPathTracer(device: device)
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), frame: 0, quality: .full, aspectRatio: 1)
        let settings = PathTracerSettings(samplesPerPixel: 2, maxBounces: 1, enableDenoiser: false)
        let plan = PathTraceTilePlan(width: 16, height: 16, sampleStart: 16_777_213)
        for step in [Int.min, -1, 0, 3, Int.max] {
            XCTAssertThrowsError(try tracer.renderTiles(packet: packet, settings: settings, plan: plan, sampleStride: step) { _ in
                XCTFail("Invalid sample stride reached the consumer")
            }) { XCTAssertTrue($0.localizedDescription.contains("stride")) }
        }
        let valid = try tracer.renderTiles(packet: packet, settings: settings, plan: plan, sampleStride: 2) { _ in }
        XCTAssertEqual(valid.completedTiles, 1)
    }

    func testEmptyWindowsRequireEveryPixelToStop() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        // An extra verifier dispatch after the first window is observable
        // even when all rays have stopped. Keep the last pixel active in
        // the second run by withholding just its stop decision.
        let marker = "const bool verifying = kHasAudit && (visibilityMode == 2u);"
        let probe = """
        if (params.width == 47u && gid.x == 46u && gid.y == 46u) minAdaptiveSamples = 128u;
        if (visibilityMode == 2u && params.sampleIndex >= 32u) return;
        \(marker)
        """
        let source = PathTracerShaderSources.pathTracerMSL.replacingOccurrences(of: marker, with: probe)
        XCTAssertTrue(source.contains(probe))
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        options.mathMode = .safe
        let tracer = try MetalPathTracer(device: device, library: device.makeLibrary(source: source, options: options))
        let reference = try MetalPathTracer(device: device)
        reference.usesQuickKernels = false
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), frame: 0, quality: .full, aspectRatio: 1)
        let settings = PathTracerSettings(samplesPerPixel: 97, maxBounces: 2, enableDenoiser: false)
        func plan(_ side: Int) -> PathTraceTilePlan {
            PathTraceTilePlan(width: 1024, height: 1024, cropX: 0, cropY: 0, cropWidth: side, cropHeight: side,
                              transparentBackground: true)
        }
        var a: PathTraceTile?, b: PathTraceTile?
        _ = try reference.renderTiles(packet: packet, settings: settings, plan: plan(48)) { a = $0 }
        let metrics = try tracer.renderTiles(packet: packet, settings: settings, plan: plan(48)) { b = $0 }
        XCTAssertEqual(metrics.retriedTiles, 0)
        let before = try XCTUnwrap(a), after = try XCTUnwrap(b)
        XCTAssertTrue(before.beauty == after.beauty && before.rgba8 == after.rgba8)
        XCTAssertTrue(before.albedo == after.albedo && before.normal == after.normal && before.depth == after.depth)
        XCTAssertThrowsError(try tracer.renderTiles(packet: packet, settings: settings, plan: plan(47)) { _ in
            XCTFail("Skipped verification with an active pixel.")
        }) { error in
            XCTAssertTrue(error is PrimaryVisibilityMismatch)
            XCTAssertTrue(error.localizedDescription.contains("Incomplete visibility replay"))
        }
    }

    func testColorBatchMatchesSingleDispatchGuidesAndAdaptiveTail() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        let tracer = try MetalPathTracer(device: device)
        var scene = DocumentSnapshot.makeDefault()
        let plan = PathTraceTilePlan(width: 107, height: 91, tileSize: 96, cropX: 9, cropY: 7,
                                     cropWidth: 85, cropHeight: 77, sampleStart: 23, transparentBackground: true)
        for blended in [false, true] {
            if blended {
                for id in Array(scene.materials.keys) {
                    scene.materials[id]?.alphaMode = .blend
                    scene.materials[id]?.baseColorFactor.w = 0.45
                }
            }
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 107.0 / 91)
            func render(_ quick: Bool) throws -> PathTraceTile {
                // Keep shader specialization and all outputs identical.
                tracer.usesQuickKernels = quick
                let settings = PathTracerSettings(samplesPerPixel: 35, maxBounces: 2,
                                                  enableDenoiser: false, enableAOVExport: false)
                var result: PathTraceTile?
                let metrics = try tracer.renderTiles(packet: packet, settings: settings, plan: plan) { result = $0 }
                XCTAssertEqual(metrics.retriedTiles, 0)
                return try XCTUnwrap(result)
            }
            let batched = try render(true), individual = try render(false)
            XCTAssertTrue(individual.depth.contains { $0 > 0 })
            XCTAssertTrue(batched.rgba8 == individual.rgba8)
            XCTAssertTrue(batched.beauty == individual.beauty)
            XCTAssertTrue(batched.albedo == individual.albedo)
            XCTAssertTrue(batched.normal == individual.normal)
            XCTAssertTrue(batched.depth == individual.depth)
        }
    }

    func testAdaptiveWarmupAndVisibilityWindowRollover() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        let tracer = try MetalPathTracer(device: device)
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), frame: 0, quality: .full, aspectRatio: 1)
        for export in [false, true] {
            let settings = PathTracerSettings(samplesPerPixel: 35, maxBounces: 1, enableDenoiser: false, enableAOVExport: export)
            for stride in [1, 2] {
                var depth: [Float]?
                for _ in 0..<2 {
                    let plan = PathTraceTilePlan(width: 67, height: 67, sampleStart: 19, transparentBackground: true)
                    let metrics = try tracer.renderTiles(packet: packet, settings: settings, plan: plan, sampleStride: stride) { tile in
                        if let depth { XCTAssertEqual(tile.depth, depth) }
                        depth = tile.depth
                    }
                    XCTAssertEqual(metrics.retriedTiles, 0)
                }
                XCTAssertTrue(try XCTUnwrap(depth).contains { $0 > 0 })
            }
        }
    }
}
