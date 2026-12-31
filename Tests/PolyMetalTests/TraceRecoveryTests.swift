import Foundation
import Metal
import os
import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMetal

/// Resets are only simulated: a buffer does its work and is then reported as lost.
final class TraceRecoveryTests: XCTestCase {
    private static func error(_ code: MTLCommandBufferError.Code, _ text: String = "Caused GPU Hang Error") -> NSError {
        NSError(domain: MTLCommandBufferErrorDomain, code: Int(code.rawValue), userInfo: [NSLocalizedDescriptionKey: text])
    }
    private static let hang = error(.timeout)
    private static let victim = error(.internal, "Discarded (victim of GPU error/recovery) (00000005:kIOGPUCommandBufferCallbackErrorInnocentVictim)")
    private static let ignored = error(.accessRevoked,
        "Ignored (for causing prior/excessive GPU errors) (00000004:kIOGPUCommandBufferCallbackErrorSubmissionsIgnored)")

    /// Fails the given finished buffers, counted per kind of label from 1.
    private final class Faults {
        var plan: [String: [Int: NSError]]
        var always: [String: NSError] = [:]
        private(set) var seen: [String: Int] = [:]
        private(set) var hits = 0
        init(_ plan: [String: [Int: NSError]] = [:]) { self.plan = plan }

        /// Called for every finished buffer, before it is judged.
        var watch: (String, any MTLCommandBuffer) -> Void = { _, _ in }

        func judge(_ buffer: any MTLCommandBuffer) -> NSError? {
            let kind = String((buffer.label ?? "").split(separator: ".").prefix(3).last ?? "")
            seen[kind, default: 0] += 1
            watch(kind, buffer)
            let error = always[kind] ?? plan[kind]?[seen[kind]!]
            hits += error == nil ? 0 : 1
            return error
        }
    }

    private func tracer(_ faults: Faults, waits: OSAllocatedUnfairLock<Double> = .init(initialState: 0)) throws -> MetalPathTracer {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a graphics processor with Metal ray tracing.")
        }
        let tracer = try MetalPathTracer(device: device)
        tracer.simulatedFailure = faults.judge
        tracer.recoveryWait = { seconds in waits.withLock { $0 += seconds } }
        return tracer
    }

    private func packet() -> RenderPacket {
        SceneEvaluator().evaluate(snapshot: .makeDefault(), frame: 0, quality: .full, aspectRatio: 97.0 / 73)
    }
    /// More samples than the adaptive limit of 16, so that a wrong running mean would also change which pixels stop.
    private let settings = PathTracerSettings(samplesPerPixel: 24, maxBounces: 3, enableDenoiser: true, enableAOVExport: true)

    private func render(_ tracer: MetalPathTracer, budget: Int = 97 * 13, cancelled: @escaping @Sendable () -> Bool = { false }) throws -> PathTraceOutput {
        try tracer.renderRows(packet: packet(), width: 97, height: 73, settings: settings, pixelBudget: budget, isCancelled: cancelled)
    }

    private func assertSame(_ a: PathTraceOutput, _ b: PathTraceOutput, _ name: String, line: UInt = #line) throws {
        XCTAssertTrue(a.rgba8SRGBBytes == b.rgba8SRGBBytes, name, line: line)
        let x = try XCTUnwrap(a.aovs), y = try XCTUnwrap(b.aovs)
        XCTAssertTrue(x.linearHDRTIFF == y.linearHDRTIFF && x.albedoPNG == y.albedoPNG && x.normalPNG == y.normalPNG && x.depthPNG == y.depthPNG,
                      name, line: line)
    }

    func testMeshUploadDenialDoesNotPoisonPackedGeometryOnRetry() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a graphics processor with Metal ray tracing.")
        }
        let scene = packet()
        XCTAssertEqual(scene.instances.filter { $0.renderVisible }.count, 1)
        XCTAssertTrue(scene.instanceBatches.isEmpty)
        let broker = ResourceBroker()
        let cache = try GPUResourceCache(device: device, resourceBroker: broker)
        let renderer = try MetalPathTracer(device: device, resourceCache: cache)

        // Warm the scene maps, then leave room for both instance buffers but
        // no mesh. Foreground admission uses the full local broker limit.
        _ = try XCTUnwrap(cache.maps(scene))
        _ = cache.hdriTexture(for: scene.environment, images: scene.images)
        let metadata = MemoryLayout<PTInstanceMeta>.stride
        let descriptor = MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride
        func residency(_ bytes: Int) -> Int {
            max(bytes, device.heapBufferSizeAndAlign(length: bytes, options: .storageModeShared).size)
        }
        let free = broker.limits.gpuResidencyBytes - broker.snapshot.usage.gpuResidencyBytes
        let pressure = try broker.acquire(.init(gpuResidencyBytes: free - residency(metadata) - residency(descriptor)))
        XCTAssertThrowsError(try renderer.prepareScene(packet: scene, forRender: true, priority: .foreground))
        pressure.release()
        let denied = cache.stats()
        XCTAssertEqual(denied.instanceUploadBytes, UInt64(metadata + descriptor))
        XCTAssertEqual(denied.meshCacheMisses, 1)
        XCTAssertEqual(denied.meshUploadBytes, 0)
        XCTAssertGreaterThan(broker.snapshot.refusals, 0)
        XCTAssertTrue(denied.lastUploadError?.contains("gpuResidencyBytes") == true)

        // A real BLAS can coexist with stale empty-scene buffers on retry.
        // Compare shared storage directly without sending rays through it.
        let retry = try renderer.prepareScene(packet: scene, forRender: true, priority: .foreground)
        let freshCache = try GPUResourceCache(device: device, resourceBroker: ResourceBroker())
        let fresh = try MetalPathTracer(device: device, resourceCache: freshCache)
        let expected = try fresh.prepareScene(packet: scene, forRender: true, priority: .foreground)
        XCTAssertTrue(retry.hasGeometry && expected.hasGeometry)
        XCTAssertGreaterThan(cache.stats().meshUploadBytes, 0)
        XCTAssertGreaterThan(expected.vertexBuffer.length, MemoryLayout<PTVertex>.stride)
        XCTAssertGreaterThan(expected.indexBuffer.length, 16)
        for (actual, reference) in [(retry.vertexBuffer, expected.vertexBuffer), (retry.indexBuffer, expected.indexBuffer)] {
            XCTAssertEqual(actual.length, reference.length, reference.label ?? "Packed geometry")
            if actual.length == reference.length {
                XCTAssertEqual(Data(bytes: actual.contents(), count: actual.length),
                               Data(bytes: reference.contents(), count: reference.length), reference.label ?? "Packed geometry")
            }
        }
    }

    func testDisplayReplaySharesLastSubmissionAndRestartsAfterReset() throws {
        let scene = packet()
        func renderPNG(_ faults: Faults, quick: Bool, earlyStop: Bool = false, retries: Int = 0) throws -> Data {
            let renderer = try tracer(faults)
            renderer.usesQuickKernels = quick
            let plan = earlyStop
                ? PathTraceTilePlan(width: 1024, height: 1024, cropX: 0, cropY: 0,
                                    cropWidth: 48, cropHeight: 48, transparentBackground: true)
                : PathTraceTilePlan(width: 256, height: 256)
            let settings = PathTracerSettings(samplesPerPixel: earlyStop ? 97 : 4, maxBounces: 2,
                                              enableDenoiser: false, enableAOVExport: false)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: file) }
            let png = try TilePNG(url: file, width: plan.cropWidth, height: plan.cropHeight)
            let result = try renderer.renderPNGTiles(packet: scene, settings: settings, plan: plan, to: png)
            XCTAssertEqual(result.retriedTiles, retries)
            XCTAssertEqual(result.completedTiles, 1)
            try png.finish()
            return try Data(contentsOf: file)
        }

        let reference = Faults(), clean = Faults()
        let expected = try renderPNG(reference, quick: false)
        XCTAssertEqual(try renderPNG(clean, quick: true), expected)
        XCTAssertEqual(reference.seen["DenoiseAndResolve"], 1)
        XCTAssertNil(clean.seen["DenoiseAndResolve"])
        let last = try XCTUnwrap(clean.seen["PrimaryVisibility"])
        let reset = Faults(["PrimaryVisibility": [last: Self.hang]])
        XCTAssertEqual(try renderPNG(reset, quick: true, retries: 1), expected)
        XCTAssertEqual(reset.hits, 1)

        // An all-stopped tile never reaches the final replay window.
        let stopped = Faults(), full = Faults()
        XCTAssertEqual(try renderPNG(stopped, quick: true, earlyStop: true),
                       try renderPNG(full, quick: false, earlyStop: true))
        XCTAssertEqual(stopped.seen["DenoiseAndResolve"], 1)
        XCTAssertLessThan(try XCTUnwrap(stopped.seen["PrimaryVisibility"]),
                          try XCTUnwrap(full.seen["PrimaryVisibility"]))
    }

    func testMissingPostEncoderCannotPublishOrCheckpointUnwrittenPixels() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a graphics processor with Metal ray tracing.")
        }
        let packet = packet()
        let plan = PathTraceTilePlan(width: 32, height: 24)
        let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 2, enableDenoiser: true, enableAOVExport: false)
        for failed in ["MacPoly.PT.AtrousDenoise.Step1", "MacPoly.PT.AtrousDenoise.Step16", "MacPoly.PT.ResolveSRGB"] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let broken = try MetalPathTracer(device: device, library: nil, makePostEncoder: { commands, label in
                label == failed ? nil : commands.makeComputeCommandEncoder()
            })
            XCTAssertThrowsError(try broken.renderTiles(packet: packet, settings: settings, plan: plan,
                                                        checkpointDirectory: folder) { _ in
                XCTFail("Delivered an unwritten tile")
            }) { error in
                guard case PolyMetalError.commandExecutionFailed(let detail) = error else { return XCTFail("Unexpected error: \(error)") }
                XCTAssertTrue(detail.contains(failed))
            }
            let healthy = try MetalPathTracer(device: device)
            let result = try healthy.renderTiles(packet: packet, settings: settings, plan: plan,
                                                 checkpointDirectory: folder) { tile in
                XCTAssertEqual(tile.rgba8.count, 32 * 24 * 4)
            }
            XCTAssertEqual(result.completedTiles, 1)
            XCTAssertEqual(result.resumedTiles, 0)
        }
    }

    func testAPictureIsTheSameAfterResetsInEveryStep() throws {
        let clean = Faults(), quiet = try tracer(clean)
        quiet.checkpointInterval = .infinity
        let expected = try render(quiet)
        XCTAssertEqual(clean.seen["Batch"], 24 * 6)
        XCTAssertNil(clean.seen["Checkpoint"])

        // The interval decides how much is traced again: everything, or only the samples since the last copy.
        for interval in [TimeInterval.infinity, 0] {
            for (name, plan) in [
                ("first batch", ["Batch": [1: Self.hang]]),
                ("middle of a sample", ["Batch": [64: Self.hang]]),
                ("two in a row", ["Batch": [64: Self.hang, 65: Self.hang]]),
                ("last batch", ["Batch": [144: Self.victim]]),
                ("again while repeating", ["Batch": [100: Self.hang, 101: Self.victim, 103: Self.ignored]]),
                ("structure builds", ["BuildBLAS": [1: Self.hang], "BuildTLAS": [1: Self.victim, 2: Self.hang]]),
                ("filter", ["DenoiseAndResolve": [1: Self.hang, 2: Self.victim]]),
            ] {
                let faults = Faults(plan), waits = OSAllocatedUnfairLock(initialState: 0.0)
                let tracer = try tracer(faults, waits: waits)
                tracer.checkpointInterval = interval
                try assertSame(render(tracer), expected, "\(name), \(interval)")
                XCTAssertEqual(faults.hits, plan.values.map(\.count).reduce(0, +), "Every planned reset happened: \(name)")
                XCTAssertGreaterThanOrEqual(waits.withLock { $0 }, 0.249)
                if interval == 0, name == "middle of a sample" {
                    XCTAssertLessThan(faults.seen["Batch"]!, 24 * 6 + 12, "Only the last sample is traced again.")
                }
            }
        }
        // Reset 1 hits the copy itself. Then a batch is lost, and the way back is lost too.
        let faults = Faults(["Checkpoint": [2: Self.hang, 7: Self.victim], "Batch": [33: Self.hang]])
        let copying = try tracer(faults)
        copying.checkpointInterval = 0
        try assertSame(render(copying), expected, "copies")
        XCTAssertEqual(faults.hits, 3)
    }

    func testHardwareRayCommandsStayBoundedAfterCheapRows() {
        // Side 45 (adaptive full frame), Slide 24 (two encoders per
        // command) and Side 43 (four samples in a single dispatch).
        for (width, height, samples, fixed) in [(640, 360, 8, false), (256, 256, 2, true), (128, 256, 4, true)] {
            let work = TraceWork(start: 384 * 384, fixed: fixed, hardwareRays: true)
            for _ in 0..<16 {
                work.measured(seconds: 0.001, amount: work.size)
            }
            var row = 0
            while row < height {
                let count = work.rows(width: width, samples: samples, left: height - row)
                XCTAssertGreaterThan(count, 0)
                guard count > 0 else { break }
                XCTAssertLessThanOrEqual(count * width * samples, 65_536)
                row += count
            }
            XCTAssertEqual(row, height)
            work.backOffAfterReset()
            work.measured(seconds: 0.001, amount: work.size)
            XCTAssertLessThanOrEqual(work.size, 32_768)
            XCTAssertEqual(work.rows(width: 16_384, samples: 8, left: 3), 1)
        }
        XCTAssertEqual(TraceWork(start: 4096, fixed: true, hardwareRays: true).size, 4096)
        XCTAssertEqual(TraceWork(start: 384 * 384).size, 384 * 384)
    }

    func testFullFrameAdaptiveBatchesKeepTheHardwareLimit() throws {
        let faults = Faults()
        let renderer = try tracer(faults)
        let labels = OSAllocatedUnfairLock(initialState: [String]())
        faults.watch = { kind, buffer in
            XCTAssertEqual(buffer.status, .completed, buffer.label ?? kind)
            if kind == "Batch", let label = buffer.label { labels.withLock { $0.append(label) } }
        }
        let settings = PathTracerSettings(samplesPerPixel: 24, maxBounces: 4, enableDenoiser: false, enableAOVExport: false)
        let picture = try renderer.renderFrame(packet: packet(), width: 640, height: 360, settings: settings)
        XCTAssertEqual(picture.rgba8SRGBBytes.count, 640 * 360 * 4)
        let prefix = "MacPoly.PT.Batch.16..24.Rows."
        let last = labels.withLock { $0.filter { $0.hasPrefix(prefix) } }
        XCTAssertFalse(last.isEmpty)
        if renderer.device.supportsFamily(.apple9) {
            var row = 0
            for label in last {
                let range = label.dropFirst(prefix.count).split(separator: ".").compactMap { Int($0) }
                guard range.count == 2 else { return XCTFail(label) }
                XCTAssertEqual(range[0], row)
                XCTAssertGreaterThan(range[1], row)
                XCTAssertLessThanOrEqual((range[1] - row) * 640 * 8, 65_536)
                row = range[1]
            }
            XCTAssertEqual(row, 360)
        }
    }

    func testTileResetCutsRowsWithoutChangingSampleGroupsOrFilm() throws {
        let scene = packet()
        let settings = PathTracerSettings(samplesPerPixel: 8, maxBounces: 4, enableDenoiser: false, enableAOVExport: false)
        for (width, samples) in [(256, 2), (128, 4)] {
            let plan = PathTraceTilePlan(width: width, height: 256)
            func draw(_ faults: Faults, retries: Int) throws -> PathTraceTile {
                var tiles = [PathTraceTile]()
                let metrics = try tracer(faults).renderTiles(packet: scene, settings: settings, plan: plan) { tiles.append($0) }
                XCTAssertEqual(metrics.retriedTiles, retries)
                XCTAssertEqual(tiles.count, 1)
                return try XCTUnwrap(tiles.first)
            }
            let reference = try draw(Faults(), retries: 0)
            let failures = Faults(["Batch": [1: Self.hang, 2: Self.hang]])
            let labels = OSAllocatedUnfairLock(initialState: [String]())
            failures.watch = { kind, buffer in
                if kind == "Batch", let label = buffer.label { labels.withLock { $0.append(label) } }
            }
            let resets = GraphicsResetCount()
            let actual = try GraphicsResetReport.listening({ resets.hear($0) }) {
                try draw(failures, retries: 1)
            }
            XCTAssertEqual(resets.resets, 2)
            XCTAssertEqual(failures.hits, 2)
            let rows = MTLCreateSystemDefaultDevice()?.supportsFamily(.apple9) == true ? 128 : 256
            let prefix = "MacPoly.PT.Batch.0..\(samples).Rows.0.."
            XCTAssertEqual(Array(labels.withLock { $0 }.prefix(3)), [rows, rows / 2, rows / 4].map { prefix + String($0) })
            XCTAssertTrue(reference.beauty == actual.beauty && reference.rgba8 == actual.rgba8 &&
                          reference.albedo == actual.albedo && reference.normal == actual.normal && reference.depth == actual.depth)
        }
    }

    func testLostBatchReplaysTheSameSamplesWithHalfAsManyRows() throws {
        func draw(_ faults: Faults) throws -> Data {
            let picture = try tracer(faults).renderRows(packet: packet(), width: 97, height: 73,
                settings: PathTracerSettings(samplesPerPixel: 8, maxBounces: 3, enableDenoiser: false, enableAOVExport: false),
                pixelBudget: 97 * 32, isCancelled: { false })
            return Data(picture.rgba8SRGBBytes)
        }
        let faults = Faults(["Batch": [1: Self.hang]])
        let labels = OSAllocatedUnfairLock(initialState: [String]())
        faults.watch = { kind, buffer in
            if kind == "Batch", let label = buffer.label { labels.withLock { $0.append(label) } }
        }
        let clean = try draw(Faults())
        XCTAssertEqual(try draw(faults), clean)
        XCTAssertEqual(faults.hits, 1)
        XCTAssertEqual(Array(labels.withLock { $0 }.prefix(2)),
                       ["MacPoly.PT.Batch.0..2.Rows.0..16", "MacPoly.PT.Batch.0..2.Rows.0..8"])
    }

    /// Whoever asked for the picture hears of the loss, and hears that it goes on long before the picture is finished.
    func testAPictureTellsWhenItRepeatsAndWhenItGoesOn() throws {
        for interval in [TimeInterval.infinity, 0] {
            let faults = Faults(["Batch": [40: Self.hang]]), tracer = try tracer(faults)
            tracer.checkpointInterval = interval
            let events = OSAllocatedUnfairLock(initialState: [(GraphicsResetReport.Event, Int)]())
            _ = try GraphicsResetReport.listening({ event in events.withLock { $0.append((event, 0)) } }) {
                faults.watch = { kind, _ in
                    if kind == "Batch" { events.withLock { if !$0.isEmpty { $0[$0.count - 1].1 += 1 } } }
                }
                return try render(tracer)
            }
            let heard = events.withLock { $0 }
            XCTAssertEqual(heard.map(\.0), [.repeating, .caughtUp], "\(interval)")
            XCTAssertGreaterThan(heard.first?.1 ?? 0, 0, "Some work is repeated first.")
            XCTAssertGreaterThan(heard.last?.1 ?? 0, 24 * 6 / 2, "The line goes away while most of the picture is still ahead.")
        }
        let events = OSAllocatedUnfairLock(initialState: 0)
        _ = try GraphicsResetReport.listening({ _ in events.withLock { $0 += 1 } }) { try render(tracer(Faults())) }
        XCTAssertEqual(events.withLock { $0 }, 0)
    }

    /// Smoke makes the command buffers smaller. Every repeat has to use the same ones, and the same baked frames.
    func testAPictureWithSmokeIsTheSameAfterResets() throws {
        var scene = DocumentSnapshot.makeDefault()
        let bake = try VolumeBake.synthetic(dimensions: [12, 12, 12], frameCount: 2) { frame, place in
            ((1 + place.x * place.y) / 2, 0.5, frame == 0 ? 0.2 : 0.8)
        }
        for (volume, bake) in [(SceneVolume(kind: .fire, size: [2, 2, 2], look: VolumeLook(density: 2, glow: 2)), bake),
                               (SceneVolume(kind: .fog, size: [6, 2, 6], look: VolumeLook(density: 0.2)), nil)] {
            var object = SceneObject(name: "Volume", collectionID: scene.rootCollectionID, kind: .empty)
            object.volume = volume
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
            scene.volumeBakes[object.id] = bake
        }
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 97.0 / 73)
        func picture(_ tracer: MetalPathTracer) throws -> PathTraceOutput {
            try tracer.renderRows(packet: packet, width: 97, height: 73, settings: settings, pixelBudget: 97 * 13)
        }
        /// The labels name the samples and rows of a buffer.
        func labels(_ faults: Faults) -> OSAllocatedUnfairLock<Set<String>> {
            let labels = OSAllocatedUnfairLock(initialState: Set<String>())
            faults.watch = { kind, buffer in if kind == "Batch", let label = buffer.label { labels.withLock { _ = $0.insert(label) } } }
            return labels
        }
        let clean = Faults(), planned = labels(clean), quiet = try tracer(clean)
        quiet.checkpointInterval = .infinity
        let expected = try picture(quiet), batches = try XCTUnwrap(clean.seen["Batch"])
        XCTAssertGreaterThan(batches, 24 * 6, "Smoke takes smaller steps.")
        XCTAssertFalse(try render(tracer(Faults())).rgba8SRGBBytes == expected.rgba8SRGBBytes, "The smoke shows.")

        for interval in [TimeInterval.infinity, 0] {
            for (name, plan) in [("first", [1: Self.hang]), ("middle", [batches / 2: Self.hang, batches / 2 + 1: Self.victim]),
                                 ("last", [batches: Self.hang])] {
                let faults = Faults(["Batch": plan]), used = labels(faults), tracer = try tracer(faults)
                tracer.checkpointInterval = interval
                try assertSame(picture(tracer), expected, "\(name), \(interval)")
                XCTAssertEqual(faults.hits, plan.count, name)
                XCTAssertEqual(used.withLock { $0 }, planned.withLock { $0 }, "The same buffers again: \(name), \(interval)")
            }
        }
    }

    func testAPictureThatAlwaysFailsEndsWithAClearMessage() throws {
        for kind in ["Batch", "BuildBLAS", "BuildTLAS", "DenoiseAndResolve"] {
            let faults = Faults(), waits = OSAllocatedUnfairLock(initialState: 0.0)
            faults.always[kind] = Self.hang
            let tracer = try tracer(faults, waits: waits)
            XCTAssertThrowsError(try render(tracer, budget: 97 * 73)) {
                XCTAssertTrue($0.localizedDescription.hasPrefix("The graphics chip was reset 6 times"), "\($0)")
                XCTAssertFalse($0.localizedDescription.contains("GPU"), "\($0)")
            }
            XCTAssertEqual(waits.withLock { $0 }, 7.75, accuracy: 0.01, kind)
            if kind != "Batch" { XCTAssertEqual(faults.seen[kind], TraceRecovery.limitInARow + 1) }
        }
        // Not a reset, so nothing is repeated.
        for code in [MTLCommandBufferError.Code.pageFault, .outOfMemory, .invalidResource, .accessRevoked, .notPermitted] {
            let faults = Faults(["BuildTLAS": [1: Self.error(code, "Denied")]]), waits = OSAllocatedUnfairLock(initialState: 0.0)
            XCTAssertThrowsError(try render(tracer(faults, waits: waits)))
            XCTAssertEqual(faults.seen["BuildTLAS"], 1)
            XCTAssertEqual(waits.withLock { $0 }, 0)
        }
    }

    func testWhatCountsAsAReset() {
        func isReset(_ error: NSError?) -> Bool { TraceBatchFailure(cause: error, message: "").isReset }
        XCTAssertTrue(isReset(Self.hang))
        XCTAssertTrue(isReset(Self.victim))
        XCTAssertTrue(isReset(Self.ignored))
        // The same code as a refusal, with another text.
        XCTAssertFalse(isReset(Self.error(.accessRevoked, "Insufficient Permission")))
        XCTAssertFalse(isReset(Self.error(.pageFault)))
        XCTAssertFalse(isReset(NSError(domain: "Other", code: Int(MTLCommandBufferError.timeout.rawValue))))
        XCTAssertFalse(isReset(nil))
    }

    func testTheTracerStartsAlthoughItsFirstBuildIsLost() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        guard device.supportsRaytracing else { throw XCTSkip("Requires a graphics processor with Metal ray tracing.") }
        var waited = 0.0
        let faults = Faults(["BuildDummy": [1: Self.hang, 2: Self.victim]])
        let tracer = try MetalPathTracer(device: device, library: nil, recovery: TraceRecovery(wait: { waited += $0 }), simulatedFailure: faults.judge)
        XCTAssertEqual(faults.seen["BuildDummy"], 3)
        XCTAssertEqual(waited, 0.75, accuracy: 0.001)
        // An empty scene is drawn with the placeholders.
        var scene = DocumentSnapshot.makeDefault()
        scene.objects = scene.objects.filter { if case .mesh = $0.value.kind { false } else { true } }
        scene.objectOrder = scene.objectOrder.filter { scene.objects[$0] != nil }
        let empty = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full)
        let expected = try MetalPathTracer(device: device).renderFrame(packet: empty, width: 64, height: 48, settings: settings)
        XCTAssertTrue(try tracer.renderFrame(packet: empty, width: 64, height: 48, settings: settings).rgba8SRGBBytes == expected.rgba8SRGBBytes)

        let lost = Faults()
        lost.always["BuildDummy"] = Self.hang
        XCTAssertThrowsError(try MetalPathTracer(device: device, library: nil, recovery: TraceRecovery(wait: { _ in }), simulatedFailure: lost.judge))
        XCTAssertEqual(lost.seen["BuildDummy"], TraceRecovery.limitInARow + 1)
    }

    func testProgressStartsANewRowButNotANewPicture() throws {
        let recovery = TraceRecovery(wait: { _ in }), lost = TraceBatchFailure(cause: Self.hang, message: "hang")
        for _ in 0..<TraceRecovery.limitPerPicture {
            try recovery.pause(after: lost, cancelled: { false })
            recovery.progress()
        }
        XCTAssertThrowsError(try recovery.pause(after: lost, cancelled: { false })) { XCTAssertTrue($0.localizedDescription.hasPrefix("The graphics chip was reset 21 times")) }
        let stuck = TraceRecovery(wait: { _ in })
        for _ in 0..<TraceRecovery.limitInARow { try stuck.pause(after: lost, cancelled: { false }) }
        XCTAssertThrowsError(try stuck.pause(after: lost, cancelled: { false }))
    }

    func testCancelDuringThePauseStartsNothingNew() throws {
        for kind in ["Batch", "BuildBLAS", "BuildTLAS", "DenoiseAndResolve"] {
            let stopped = OSAllocatedUnfairLock(initialState: false), slices = OSAllocatedUnfairLock(initialState: 0)
            let faults = Faults([kind: [1: Self.hang]])
            let tracer = try tracer(faults)
            tracer.recoveryWait = { _ in
                slices.withLock { $0 += 1 }
                stopped.withLock { $0 = true }
            }
            XCTAssertThrowsError(try render(tracer, cancelled: { stopped.withLock { $0 } })) { XCTAssertTrue($0 is CancellationError, "\($0)") }
            XCTAssertEqual(slices.withLock { $0 }, 1, "The pause ends at the cancel.")
            // Two batches may have been on their way when the first was lost.
            XCTAssertLessThanOrEqual(faults.seen[kind]!, kind == "Batch" ? 2 : 1)
        }
    }

    func testACancelEndsARealPauseWithinHalfASecond() throws {
        let faults = Faults(), stopped = OSAllocatedUnfairLock<Date?>(initialState: nil)
        faults.always["Batch"] = Self.hang
        let tracer = try tracer(faults)
        tracer.recoveryWait = { Thread.sleep(forTimeInterval: $0) }
        // The pauses of 0.25 and 0.5 s are over by then. The third one takes 1 s.
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.1) { stopped.withLock { $0 = Date() } }
        XCTAssertThrowsError(try render(tracer, cancelled: { stopped.withLock { $0 != nil } })) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        let late = Date().timeIntervalSince(try XCTUnwrap(stopped.withLock { $0 }))
        print("CANCEL returned after \(Int(late * 1000)) ms")
        XCTAssertLessThan(late, 0.5)
    }

    func testWithoutRoomForTheCopyThePictureIsStillRendered() throws {
        let expected = try render(tracer(Faults())), faults = Faults(["Batch": [100: Self.hang]])
        let tracer = try tracer(faults), asked = OSAllocatedUnfairLock(initialState: 0)
        tracer.checkpointInterval = 0
        tracer.hasRoom = { bytes in asked.withLock { $0 = max($0, bytes) }; return false }
        try assertSame(render(tracer), expected, "no room")
        XCTAssertGreaterThanOrEqual(asked.withLock { $0 }, 97 * 73 * 36)
        XCTAssertNil(faults.seen["Checkpoint"])
        XCTAssertGreaterThan(faults.seen["Batch"]!, 24 * 6 + 90, "Without a copy everything is traced again.")
    }

    /// Prints the cost of the copies at full size. Four samples only, so it takes a few seconds.
    func testCostOfTheCopies() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_COPY_COST"] == "1" else { throw XCTSkip("Set MACPOLY_COPY_COST=1 to measure.") }
        // Denoised pictures retry lost strips. Request separate passes without
        // denoising to exercise the checkpointed single-sample accumulator.
        let settings = PathTracerSettings(samplesPerPixel: 4, maxBounces: 3, enableDenoiser: false, enableAOVExport: true)
        for (width, height) in [(2560, 1600), (3840, 2160)] {
            var pictures = [[UInt8]]()
            for interval in [TimeInterval.infinity, 0] {
                let faults = Faults(), tracer = try tracer(faults), lost = TraceBatchFailure.reported.withLock { $0.count }
                tracer.checkpointInterval = interval
                var peak: [String: Int] = [:], copies = [Double]()
                faults.watch = { kind, buffer in
                    peak[kind] = max(peak[kind] ?? 0, buffer.device.currentAllocatedSize)
                    if kind == "Checkpoint" { copies.append((buffer.gpuEndTime - buffer.gpuStartTime) * 1000) }
                }
                let start = Date()
                pictures.append(try tracer.renderFrame(packet: packet(), width: width, height: height, settings: settings).rgba8SRGBBytes)
                let memory = peak.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value >> 20) MB" }.joined(separator: ", ")
                print("COST \(width)x\(height), copies \(copies.map { String(format: "%.2f ms", $0) }), allocated at most: \(memory), "
                      + "\(String(format: "%.2f", Date().timeIntervalSince(start))) s")
                // A real reset can happen here too, and going back is one more copy. It did on 2026-12-23, and the picture was the same.
                let resets = TraceBatchFailure.reported.withLock { $0.count } - lost
                if resets == 0 { XCTAssertEqual(copies.count, interval == 0 ? 3 : 0) } else { print("COST a real reset lost \(resets) buffers") }
            }
            XCTAssertTrue(pictures[0] == pictures[1], "\(width)x\(height)")
        }
    }

    func testTilesWithPassesAreTheSameAfterResets() throws {
        let plan = PathTraceTilePlan(width: 61, height: 33, tileSize: 40, overscan: 3)
        func tiles(_ faults: Faults) throws -> ([PathTraceTile], Int) {
            var tiles = [PathTraceTile]()
            let metrics = try tracer(faults).renderTiles(packet: packet(), settings: settings, plan: plan) { tiles.append($0) }
            return (tiles, metrics.retriedTiles)
        }
        let clean = Faults(), (expected, none) = try tiles(clean)
        XCTAssertEqual(none, 0)
        XCTAssertGreaterThan(expected.count, 1)
        let checks = try XCTUnwrap(clean.seen["PrimaryVisibility"], "The visibility check must run.")
        for (name, faults, retried) in [
            // The status word of the check counts its buffers, so one that ran twice would show as a mismatch.
            ("batch and check", Faults(["Batch": [3: Self.hang], "PrimaryVisibility": [1: Self.victim, checks + 1: Self.hang]]), 2),
            ("filter", Faults(["DenoiseAndResolve": [2: Self.ignored]]), 0),
            ("structures", Faults(["BuildBLAS": [1: Self.hang], "BuildTLAS": [1: Self.hang]]), 0),
        ] {
            let planned = faults.plan.values.map(\.count).reduce(0, +)
            let (actual, count) = try tiles(faults)
            XCTAssertEqual(faults.hits, planned, name)
            XCTAssertEqual(actual.count, expected.count, name)
            if retried > 0 { XCTAssertGreaterThan(count, 0, name) }
            for (a, b) in zip(actual, expected) {
                XCTAssertTrue(a.x == b.x && a.y == b.y && a.beauty == b.beauty && a.albedo == b.albedo && a.normal == b.normal
                              && a.depth == b.depth && a.rgba8 == b.rgba8 && a.passes == b.passes, "\(name) at \(a.x), \(a.y)")
            }
        }
    }
}
