import CryptoKit
import Foundation
import Metal
import os
import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMetal

func rampFilmProfile() throws -> FilmColorConfiguration {
    // A ramp in each LUT axis retains variation and exercises HDR shaping.
    var values = [Float]()
    for b in 0...16 {
        for g in 0...16 {
            for r in 0...16 { values += [Float(r)/16, Float(g)/16, Float(b)/16] }
        }
    }
    let cube = values.withUnsafeBytes { Data($0) }
    let digest = SHA256.hash(data:cube).map { String(format:"%02x",$0) }.joined()
    let profile = try JSONDecoder().decode(FilmColorConfiguration.self, from:JSONSerialization.data(withJSONObject:[
        "version":1, "workingSpace":"Linear Rec.709", "display":"sRGB", "view":"Ramp", "look":"",
        "configDigest":digest, "dependencyDigests":["cube":digest], "dimension":17, "exposure":1,
        "roles":["scene_linear":"Linear Rec.709", "data":"Non-Color"],
        "cubeDigest":digest, "cube":cube.base64EncodedString()] as [String:Any]))
    try profile.validate()
    return profile
}

final class PathTraceTileTests: XCTestCase {
    func testShadowQueueMustFitAWholeWavefrontRow() {
        func capacity(_ width: Int, lights: Int = 16, shaped: Bool = false) -> Int? {
            MetalPathTracer.WavefrontBuffers.stripCapacity(
                width: width, paths: 32_768, shadows: 131_072, lights: lights, shaped: shaped)
        }
        XCTAssertEqual(capacity(4096), 4096)
        XCTAssertNil(capacity(4097))
        XCTAssertNil(capacity(8192))
        XCTAssertEqual(capacity(8192, lights: 8), 8192)
        XCTAssertEqual(capacity(8192, lights: 1, shaped: true), 16_384)
        XCTAssertNil(capacity(32_769, lights: 1))
    }

    func testPNGReadbackMatchesCompleteTilesAndRestoresAllPlanes() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires hardware Metal ray tracing.")
        }
        let tracer = try MetalPathTracer(device: device)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let plan = PathTraceTilePlan(width: 83, height: 59, tileSize: 31, cropX: 5, cropY: 7,
                                     cropWidth: 71, cropHeight: 45, sampleStart: 3, transparentBackground: true)
        var scene = DocumentSnapshot.makeDefault()
        for profile in [nil, try rampFilmProfile()] {
            scene.filmColor = profile
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 83.0 / 59)
            for clean in [false, true] {
                let settings = PathTracerSettings(samplesPerPixel: 3, maxBounces: 2, enableDenoiser: clean, enableAOVExport: false)
                func write(_ body: (TilePNG) throws -> Void) throws -> Data {
                    let file = folder.appendingPathComponent(UUID().uuidString)
                    let png = try TilePNG(url: file, width: plan.cropWidth, height: plan.cropHeight)
                    try body(png)
                    try png.finish()
                    return try Data(contentsOf: file)
                }
                let passes = PathTracerSettings(samplesPerPixel: 3, maxBounces: 2, enableDenoiser: clean, enableAOVExport: true)
                let invalid = try TilePNG(url: folder.appendingPathComponent(UUID().uuidString),
                                          width: plan.cropWidth, height: plan.cropHeight)
                XCTAssertThrowsError(try tracer.renderPNGTiles(packet: packet, settings: passes, plan: plan, to: invalid)) {
                    guard case PolyCoreError.invalidOperation = $0 else { return XCTFail("Expected PNG pass refusal") }
                }
                let expected = try write { png in
                    _ = try tracer.renderTiles(packet: packet, settings: settings, plan: plan) { tile in
                        try png.append(tile, rgba: tile.displayRGBA8(using: profile))
                    }
                }
                for checkpoint in [nil, folder.appendingPathComponent(UUID().uuidString)] {
                    let actual = try write { png in
                        let result = try tracer.renderPNGTiles(packet: packet, settings: settings, plan: plan, to: png,
                                                               checkpointDirectory: checkpoint)
                        XCTAssertEqual(result.completedTiles, 6)
                        XCTAssertEqual(result.resumedTiles, 0)
                    }
                    XCTAssertTrue(actual == expected)
                    if let checkpoint {
                        let result = try tracer.renderTiles(packet: packet, settings: settings, plan: plan,
                                                            checkpointDirectory: checkpoint) { tile in
                            let n = tile.width * tile.height
                            XCTAssertEqual([tile.beauty.count, tile.albedo.count, tile.normal.count, tile.depth.count,
                                            tile.rgba8.count], [n, n, n, n, n * 4])
                        }
                        XCTAssertEqual(result.resumedTiles, 6)
                    }
                }
            }
        }
    }

    func testDisplayMatchesFullGuidesAcrossAdaptiveThreshold() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires hardware Metal ray tracing.")
        }
        let tracer = try MetalPathTracer(device: device)
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), frame: 0, quality: .full, aspectRatio: 1)
        // A batched tile and one split into rows. Adaptation uses the
        // local sample index even when the sampling sequence starts later.
        for side in [87, 256] {
            let plan = PathTraceTilePlan(width: side, height: side, sampleStart: 37,
                                         transparentBackground: true, calibrated: side == 256)
            for count in [15, 16, 17] {
                let settings = PathTracerSettings(samplesPerPixel: count, maxBounces: 2,
                                                  enableDenoiser: false, enableAOVExport: false)
                func capture(full: Bool) throws -> Data {
                    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    defer { try? FileManager.default.removeItem(at: file) }
                    let png = try TilePNG(url: file, width: side, height: side)
                    let metrics: PathTraceTileMetrics
                    if full {
                        metrics = try tracer.renderTiles(packet: packet, settings: settings, plan: plan) { tile in
                            try png.append(tile, rgba: tile.rgba8)
                        }
                    } else {
                        metrics = try tracer.renderPNGTiles(packet: packet, settings: settings, plan: plan, to: png)
                    }
                    XCTAssertEqual(metrics.completedTiles, 1)
                    XCTAssertEqual(metrics.retriedTiles, 0)
                    try png.finish()
                    return try Data(contentsOf: file)
                }
                XCTAssertEqual(try capture(full: false), try capture(full: true), "\(side) px, \(count) samples")
            }
        }
    }

    func testParallelPassOrderAndEmptyInput() {
        let empty: [Data] = ParallelWork.map(count: 0) { _ in
            XCTFail("An empty map must not invoke the encoder.")
            return Data()
        }
        XCTAssertTrue(empty.isEmpty)
        for count in [1, 4, 257] {
            let actual = ParallelWork.map(count: count) { Data(repeating: UInt8(truncatingIfNeeded: $0), count: $0 + 1) }
            XCTAssertEqual(actual, (0..<count).map { Data(repeating: UInt8(truncatingIfNeeded: $0), count: $0 + 1) })
        }
    }

    func testThreadgroupsRespectPerPipelineLimits() {
        for limit in [1, 7, 16, 31, 32, 48, 63, 64, 96, 127, 128, 1024] {
            for width in [8, 16, 32, 64] {
                let group = MetalPathTracer.tileThreadgroupSize(maxThreads: limit, executionWidth: width)
                XCTAssertGreaterThan(group.width, 0)
                XCTAssertGreaterThan(group.height, 0)
                XCTAssertEqual(group.depth, 1)
                XCTAssertLessThanOrEqual(group.width * group.height, limit)
                if limit >= 128 {
                    XCTAssertEqual(group.width, 16)
                    XCTAssertEqual(group.height, 8)
                }
            }
        }
    }

    func testFogBatchesMatchSingleSampleRowsAndParallelPasses() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires hardware Metal ray tracing.")
        }
        let tracer = try MetalPathTracer(device: device)
        var scene = DocumentSnapshot.makeDefault()
        scene.environment.atmosphere = .goldenMist
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 97.0 / 73)
        // Only the tracing is compared. The filter for whole pictures works on two halves of the samples.
        let settings = PathTracerSettings(samplesPerPixel: 7, maxBounces: 3, enableDenoiser: false, enableAOVExport: true)
        // Four samples plus a three-sample tail versus single-sample 13-row strips.
        let batched = try tracer.renderFrame(packet: packet, width: 97, height: 73, settings: settings)
        let rows = try tracer.renderRows(packet: packet, width: 97, height: 73, settings: settings, pixelBudget: 97 * 13)
        XCTAssertTrue(batched.rgba8SRGBBytes == rows.rgba8SRGBBytes)
        let actual = try XCTUnwrap(batched.aovs)
        let expected = try XCTUnwrap(rows.aovs)
        XCTAssertEqual(actual.albedoPNG, expected.albedoPNG)
        XCTAssertEqual(actual.normalPNG, expected.normalPNG)
        XCTAssertEqual(actual.depthPNG, expected.depthPNG)
        XCTAssertEqual(actual.linearHDRTIFF, expected.linearHDRTIFF)
        XCTAssertEqual(Set([actual.albedoPNG, actual.normalPNG, actual.depthPNG]).count, 3)
    }

    func testRepeatsAreBoundedAndOnlyForResetsAndMismatches() throws {
        let timeout = TraceBatchFailure(cause: NSError(domain: MTLCommandBufferErrorDomain,
            code: Int(MTLCommandBufferError.timeout.rawValue)), message: "timeout")
        let fault = TraceBatchFailure(cause: NSError(domain: MTLCommandBufferErrorDomain,
            code: Int(MTLCommandBufferError.pageFault.rawValue)), message: "fault")
        var attempts: [Int] = []
        var retries = 0
        func run(_ error: any Error, cancel: Bool = false, persist: Bool = false) throws -> Int {
            attempts = []
            retries = 0
            let recovery = TraceRecovery(wait: { _ in })
            return try PrimaryVisibilityMismatch.checkAgain(budget: 192 * 192, cancelled: { cancel }, retry: { retries += 1 }) { size in
                try recovery.run(cancelled: { cancel && !attempts.isEmpty }) {
                    attempts.append(size)
                    if persist || attempts.count == 1 { throw error }
                    return 42
                }
            }
        }
        // A lost hit: once more, in smaller steps.
        XCTAssertEqual(try run(PrimaryVisibilityMismatch()), 42)
        XCTAssertEqual(attempts, [192 * 192, 64 * 64])
        XCTAssertEqual(retries, 1)
        XCTAssertThrowsError(try run(PrimaryVisibilityMismatch(), persist: true)) { XCTAssertTrue($0 is PrimaryVisibilityMismatch) }
        XCTAssertEqual(attempts.count, 2)
        XCTAssertThrowsError(try run(PrimaryVisibilityMismatch(), cancel: true)) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(retries, 0)
        // A reset: the same steps again, up to the limit.
        XCTAssertEqual(try run(timeout), 42)
        XCTAssertEqual(attempts, [192 * 192, 192 * 192])
        XCTAssertThrowsError(try run(timeout, persist: true))
        XCTAssertEqual(attempts.count, TraceRecovery.limitInARow + 1)
        XCTAssertEqual(retries, 0, "The limit must not start a second row.")
        XCTAssertThrowsError(try run(timeout, cancel: true)) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(attempts.count, 1)
        XCTAssertThrowsError(try run(fault))
        XCTAssertEqual(attempts.count, 1)
    }

    func testCancelledTraceReportsTheBatchThatFailed() throws {
        let hang = NSError(domain: MTLCommandBufferErrorDomain, code: Int(MTLCommandBufferError.timeout.rawValue))
        for serial in [false, true] {
            var committed = [Int](), checked = [Int](), stopped = false
            let name = UUID().uuidString
            func reports() -> Int { TraceBatchFailure.reported.withLock { $0.filter { $0.contains(name) }.count } }
            func trace(failing: Int?) throws {
                var flight = TraceFlight<Int>(serial: serial, commit: { committed.append($0) }) { batch in
                    checked.append(batch)
                    try TraceBatchFailure.checkBuild(completed: batch != failing, error: hang, stage: name)
                }
                defer { flight.close() }
                for batch in 0..<4 {
                    try flight.submit(batch, cancelled: { stopped })
                    if batch == 1 { stopped = true }
                }
                try flight.drain()
            }
            // Batch 1 hangs and the render is cancelled while it runs. One after the other, the failure is seen before the cancel.
            XCTAssertThrowsError(try trace(failing: 1)) { XCTAssertEqual($0 is CancellationError, !serial, "\($0)") }
            XCTAssertEqual(committed, [0, 1], "Nothing new starts after a cancel.")
            XCTAssertEqual(checked, [0, 1], "Every batch is waited for once.")
            XCTAssertEqual(reports(), 1, "The hidden failure is reported.")

            committed = []; checked = []; stopped = false
            XCTAssertThrowsError(try trace(failing: nil)) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertEqual(checked, [0, 1])
            XCTAssertEqual(reports(), 1, "A plain cancel is no failure.")
        }
    }

    func testPrimaryCameraDirectionAtWheelSilhouette() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires Metal ray tracing.")
        }
        let source = PathTracerShaderSources.pathTracerMSL
        XCTAssertEqual(source.components(separatedBy: "ptCameraDirection(pFar - pNear)").count - 1, 3)
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        let library = try device.makeLibrary(source: source + """

        kernel void checkCameraDirection(device float3* rays [[buffer(0)]], uint i [[thread_position_in_grid]]) {
            rays[i] = ptCameraDirection(rays[i]);
        }
        """, options: options)
        let pipeline = try device.makeComputePipelineState(function: XCTUnwrap(library.makeFunction(name: "checkCameraDirection")))
        // Supply the captured vector at runtime to avoid constant folding.
        let rays: [SIMD3<Float>] = [[-622.5999145507812, -211.71287536621094, -758.5481567382812],
                                    .zero, [0, 1e-8, 0], [0, 3, 4]]
        let buffer = try XCTUnwrap(device.makeBuffer(bytes: rays, length: rays.count * MemoryLayout<SIMD3<Float>>.stride,
                                                      options: .storageModeShared))
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let command = try XCTUnwrap(queue.makeCommandBuffer())
        let encoder = try XCTUnwrap(command.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(buffer, offset: 0, index: 0)
        encoder.dispatchThreads(.init(width: rays.count, height: 1, depth: 1),
                                threadsPerThreadgroup: .init(width: 1, height: 1, depth: 1))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        let result = buffer.contents().bindMemory(to: SIMD3<Float>.self, capacity: rays.count)
        let v = SIMD3<Double>(rays[0])
        let normSquared = v.x * v.x + v.y * v.y + v.z * v.z
        let inverse = Float(1 / sqrt(Double(Float(normSquared))))
        XCTAssertEqual(result[0], rays[0] * inverse)
        XCTAssertEqual(result[1], [0, 0, -1])
        XCTAssertEqual(result[2], [0, 0, -1])
        XCTAssertEqual(result[3].y, 0.6, accuracy: 1e-7)
        XCTAssertEqual(result[3].z, 0.8, accuracy: 1e-7)
    }

    func testHairDirectionAndLightResponse() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires hardware Metal ray tracing.")
        }
        let source = PathTracerShaderSources.pathTracerMSL
        XCTAssertEqual(source.components(separatedBy: "brdfNdotL = ptFiberDirect(").count - 1, 3)
        XCTAssertEqual(source.components(separatedBy: "fiberAxis = ptFiberAxis(").count - 1, 3)
        let probe = """

        kernel void checkHair(device float4* samples [[buffer(0)]], uint i [[thread_position_in_grid]]) {
            float3 N = float3(0,0,1), V = N, X = float3(1,0,0), Y = float3(0,1,0);
            PTVertex a = {}, b = {}, c = {};
            b.positionAndU.w = 1;
            c.positionAndU.w = 1;
            c.normalAndV.w = 1;
            float3 axis = ptFiberAxis(a,b,c,X,X+Y,N,X);
            if (i == 0) { samples[i] = float4(axis,0); return; }
            // The second segment bends toward +X. Use the other half
            // of its quad with U mirrored and V still increasing.
            if (i == 1) {
                b.positionAndU.w = -1;
                b.normalAndV.w = 1;
                c.positionAndU.w = 0;
                samples[i] = float4(ptFiberAxis(a,b,c,Y+X,X,N,Y),0);
                return;
            }
            float3 light = i == 2 ? float3(0.8f,0,0.6f) : float3(0,0.8f,0.6f);
            if (i == 5) light = -N;
            float3 diffuse = 0.0f;
            float3 lit = ptFiberDirect(float3(1),N,V,light,axis,i == 4 ? 0.85f : 0.14f,
                                      float3(0),diffuse);
            samples[i] = float4(lit,diffuse.x);
        }
        """
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        let library = try device.makeLibrary(source: source + probe, options: options)
        let pipeline = try device.makeComputePipelineState(function: XCTUnwrap(library.makeFunction(name: "checkHair")))
        let output = try XCTUnwrap(device.makeBuffer(length: 6 * 16, options: .storageModeShared))
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let command = try XCTUnwrap(queue.makeCommandBuffer())
        let encoder = try XCTUnwrap(command.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(output, offset: 0, index: 0)
        encoder.dispatchThreads(.init(width: 6, height: 1, depth: 1), threadsPerThreadgroup: .init(width: 1, height: 1, depth: 1))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        let samples = output.contents().bindMemory(to: SIMD4<Float>.self, capacity: 6)
        XCTAssertEqual(samples[0], [0,1,0,0])
        XCTAssertEqual(samples[1], [1,0,0,0])
        XCTAssertGreaterThan(samples[2].x, samples[3].x)
        XCTAssertGreaterThan(samples[4].x, samples[3].x)
        XCTAssertEqual(samples[5], .zero)
        for i in 2...4 {
            XCTAssertGreaterThan(samples[i].w, 0)
            XCTAssertLessThanOrEqual(samples[i].w, samples[i].x)
            XCTAssertLessThanOrEqual(samples[i].x, 0.68 * 0.6 / Float.pi)
        }
    }

    func testMaterialChangesInvalidateTilesEvenWithSharedSourceIdentity() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.materials.keys.first)
        let plan = PathTraceTilePlan(width: 16, height: 16, tileSize: 16, sourceIdentity: scene.semanticHash())
        let settings = PathTracerSettings(samplesPerPixel: 2, maxBounces: 1, enableDenoiser: false)
        func probe(_ edit: (inout MaterialResource) -> Void, _ marker: Float, _ reused: Int) throws {
            var changed = scene
            var material = try XCTUnwrap(scene.materials[id])
            edit(&material)
            changed.materials[id] = material
            let packet = SceneEvaluator().evaluate(snapshot: changed, frame: 0, quality: .full, aspectRatio: 1)
            let tile = checkpointTile(plan, color: [marker, 0, 0, 1])
            var calls = 0
            let metrics = try plan.render(packet: packet, settings: settings, engine: "material-test",
                checkpointDirectory: folder, consume: { XCTAssertTrue($0.beauty == tile.beauty) },
                trace: { _ in calls += 1; return tile })
            XCTAssertEqual(metrics.resumedTiles, reused)
            XCTAssertEqual(calls, 1 - reused)
        }
        try probe({ _ in }, 1, 0)
        try probe({ $0.transmissionFactor = 1 }, 2, 0)
        try probe({ $0.transmissionFactor = 1 }, 2, 1)
        try probe({ $0.clearcoatFactor = 1 }, 3, 0)
        try probe({ $0.clearcoatRoughness = 0.8 }, 4, 0)
        try probe({ $0.sheenColor = [0.1, 0.2, 0.3] }, 5, 0)
        try probe({ $0.sheenRoughness = 0.7 }, 6, 0)
        try probe({ $0.ior = 1.333 }, 7, 0)
        try probe({ $0.dispersion = 0.5 }, 8, 0)
        try probe({ $0.iridescenceFactor = 0.25 }, 9, 0)
        try probe({ $0.iridescenceThicknessNM = 510 }, 10, 0)
        try probe({ $0.surfacePattern = .checker }, 11, 0)
        try probe({ $0.patternScale = 5 }, 12, 0)
        try probe({ $0.subsurfaceFactor = 0.4 }, 13, 0)
        try probe({ _ in }, 1, 1)
    }

    func testCPULightingCheckpointRevisions() throws {
        let cpu = CPUPathTracer()
        try checkLightingCheckpoints(backend: "cpu", temporal: false) { _, packet, settings, plan, folder, consume in
            try cpu.renderTiles(packet: packet, settings: settings, plan: plan, checkpointDirectory: folder, consume: consume)
        }
    }

    func testMetalLightingCheckpointRevisions() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires hardware Metal ray tracing.")
        }
        let tracer = try MetalPathTracer(device: device)
        try checkLightingCheckpoints(backend: "metal-\(device.registryID)", temporal: false) { _, packet, settings, plan, folder, consume in
            try tracer.renderTiles(packet: packet, settings: settings, plan: plan, checkpointDirectory: folder, consume: consume)
        }
    }

    func testTemporalLightingCheckpointRevisions() throws {
        // Exercise both shutter identities without a device. Only the subframe colors are synthetic.
        for backend in ["cpu", "metal-42"] {
            var traces = 0
            try checkLightingCheckpoints(backend: backend, temporal: true) { scene, _, settings, plan, folder, consume in
                let before = traces
                let metrics = try TemporalTransport.render(snapshot: scene, frame: 0, settings: settings, plan: plan,
                    backend: backend, strata: 2, checkpointDirectory: folder, consume: consume) { _, _, crop, deliver in
                    traces += 1
                    try deliver(self.checkpointTile(crop, color: [0.5, 0, 0, 1]))
                }
                XCTAssertEqual(traces - before, metrics.resumedTiles == 0 ? 2 : 0, backend)
                return metrics
            }
        }
    }

    private func checkpointTile(_ plan: PathTraceTilePlan, color: SIMD4<Float>) -> PathTraceTile {
        let count = plan.cropWidth * plan.cropHeight
        let plane = [SIMD4<Float>](repeating: color, count: count)
        return PathTraceTile(x: 0, y: 0, width: plan.cropWidth, height: plan.cropHeight, beauty: plane,
            albedo: plane, normal: plane, depth: .init(repeating: 1, count: count), rgba8: .init(repeating: 0, count: count * 4))
    }

    private func checkLightingCheckpoints(backend: String, temporal: Bool,
        render: (DocumentSnapshot, RenderPacket, PathTracerSettings, PathTraceTilePlan, URL,
                 (PathTraceTile) throws -> Void) throws -> PathTraceTileMetrics) throws {
        let cpu = backend == "cpu"
        // Seed stale Metal tiles from before the coincident shadow and embedded panel corrections.
        let (old, new) = cpu ? ("v5", "v6") : ("v19", "v20")
        let (oldLit, newLit) = cpu ? (temporal ? ("v12", "v13") : ("v11", "v12")) : ("v27", "v28")
        let settings = PathTracerSettings(samplesPerPixel: 2, maxBounces: 1, enableDenoiser: false,
                                          motionBlurShutter: temporal ? 0.5 : 0)
        var cases = [
            (false, false, false, old, new),
            (true, false, false, oldLit + "-surfaces", newLit + "-surfaces"),
            (true, true, false, oldLit, newLit),
            (true, false, true, oldLit, newLit)
        ]
        if cpu && temporal {
            cases.append((true, true, false, newLit, newLit + "-window-v1"))
        }
        if cpu && !temporal {
            cases.append((false, false, false, "v6-hdri-v1", "v6-hdri-v2"))
        }
        if !cpu {
            cases.append((false, false, false, temporal ? new : new + "-film-v1", new + "-film-v3"))
            cases.append((false, false, false, new + "-film-v2", new + "-film-v3"))
            cases.append((false, false, false, "v11-tail-v1", new))
            cases.append((false, false, false, new, new + "-fiber-v1"))
            cases.append((false, false, false, new, new + "-height-fog-v1"))
            let realistic = newLit + "-surfaces"
            cases.append((false, false, false, new, new + "-panel-v1"))
            cases.append((true, false, false, realistic, realistic + "-panel-v1"))
            cases.append((true, false, false, realistic, realistic + "-sheen-v1"))
            cases.append((false, true, false, newLit, newLit + "-sheen-v1"))
            cases.append((false, false, true, newLit, newLit + "-sheen-v1"))
        }
        for (surfaces, sceneUnits, planUnits, previous, current) in cases {
            var settings = settings
            if current.hasSuffix("-film-v3") {
                settings.enableDenoiser = true
                settings.enableAOVExport = false
                settings.samplesPerPixel = temporal ? 3 : 2
            }
            if previous.hasSuffix("-tail-v1") { settings.samplesPerPixel = temporal ? 33 : 17 }
            var scene = DocumentSnapshot.makeDefault()
            if current.hasSuffix("-hdri-v2") {
                let bytes = try HDRILoader.encodeRadianceHDR(width: 16, height: 8, float32RGBA: Array(repeating: 1, count: 16 * 8 * 4))
                let sky = PolyCore.ImageResource(name: "sky.hdr", format: .hdr, width: 16, height: 8, encodedBytes: bytes)
                scene.images[sky.id] = sky
                scene.environment.hdriImageID = sky.id
            }
            if current.hasSuffix("-fiber-v1") {
                let id = try XCTUnwrap(scene.materials.keys.first)
                scene.materials[id]?.hairRoughness = 0.33
            }
            if current.hasSuffix("-height-fog-v1") {
                scene.environment.atmosphere = .goldenMist
            }
            if current.hasSuffix("-sheen-v1") {
                let id = try XCTUnwrap(scene.materials.keys.first)
                scene.materials[id]?.sheenColor = [0.15, 0.5, 0.35]
            }
            // Physical units and CPU tiles retain their keys even for a narrow panel.
            if current.hasSuffix("-panel-v1") || cpu || sceneUnits || planUnits {
                let size = LightKind.area(width: 0.0016, height: 0.0002)
                let lamp = SceneObject(name: "Panel", collectionID: scene.rootCollectionID, kind: .light(.init(kind: size, intensity: 1)))
                scene = try DocumentReducer.apply(command: .addObject(object: lamp), to: scene, selection: SelectionState()).get().snapshot
            }
            scene.realisticSurfaces = surfaces
            scene.calibratedLighting = sceneUnits
            scene.environment.fullSkyLight = current.hasSuffix("-window-v1")
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
            let plan = PathTraceTilePlan(width: 16, height: 16, tileSize: 16, calibrated: planUnits, sourceIdentity: scene.semanticHash())
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let camera = try XCTUnwrap(packet.activeCamera.objectID).uuidString
            func engine(_ revision: String) -> String {
                if temporal { return "temporal-camera-v1-\(camera)-\(revision)-\(backend)-2-\(sceneUnits)" }
                if cpu { return "cpu-\(revision)" }
                let registryID = backend.dropFirst("metal-".count)
                let suffix = ["-fiber-v1", "-height-fog-v1", "-sheen-v1", "-panel-v1", "-tail-v1", "-film-v1", "-film-v2", "-film-v3"].first { revision.hasSuffix($0) } ?? ""
                return "metal-visibility-\(revision.dropLast(suffix.count))-\(registryID)-\(sceneUnits)-stationary\(suffix)"
            }

            // Seed a valid but unmistakably stale tile, then verify the exact replacement key independently.
            let stale = checkpointTile(plan, color: [42, 0, 42, 1])
            func probe(_ revision: String) throws -> Int {
                try plan.render(packet: packet, settings: settings, engine: engine(revision),
                    checkpointDirectory: folder, consume: { _ in }, trace: { _ in stale }).resumedTiles
            }
            XCTAssertEqual(try probe(previous), 0)
            XCTAssertEqual(try probe(previous), 1, engine(previous))
            var first: PathTraceTile?
            let fresh = try render(scene, packet, settings, plan, folder) { first = $0 }
            XCTAssertEqual(fresh.resumedTiles, 0, engine(previous))
            let beauty = try XCTUnwrap(first).beauty
            XCTAssertFalse(beauty == stale.beauty, engine(previous))
            let repeatRun = try render(scene, packet, settings, plan, folder) { XCTAssertTrue($0.beauty == beauty, engine(current)) }
            XCTAssertEqual(repeatRun.resumedTiles, 1, engine(current))
            XCTAssertEqual(try probe(current), 1, engine(current))
        }
    }

    private func matchedCameras(z: Double, _ cameraA: CameraData, _ cameraB: CameraData) throws
        -> (RenderPacket, RenderPacket, String) {
        var scene = DocumentSnapshot.makeDefault()
        let a = try XCTUnwrap(scene.renderSettings.activeCameraID)
        let b = ObjectID()
        for (id, data) in [(a, cameraA), (b, cameraB)] {
            scene.objects[id] = SceneObject(id: id, name: id == a ? "A" : "B", collectionID: scene.rootCollectionID,
                childOrder: id == a ? 1 : 3, transform: Transform(translation: [0, 0, z]), kind: .camera(data))
        }
        scene.objectOrder.append(b)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(b)
        let evaluator = SceneEvaluator()
        func packet(_ camera: ObjectID) -> RenderPacket {
            evaluator.evaluate(snapshot: scene, frame: 0, quality: .full, cameraObjectID: camera, aspectRatio: 1)
        }
        let first = packet(a), second = packet(b)
        XCTAssertEqual(first.activeCamera.viewMatrix, second.activeCamera.viewMatrix)
        XCTAssertEqual(first.activeCamera.projMatrix, second.activeCamera.projMatrix)
        return (first, second, scene.semanticHash())
    }

    func testCPUCheckpointDistinguishesPhysicalLensesWithEqualFraming() throws {
        func lens(_ mm: Double) -> CameraData {
            CameraData(projection: .perspective(focalLengthMM: mm),
                       optics: CameraOptics(sensorWidthMM: mm, focus: CameraFocus(distance: 1, fStop: 1)))
        }
        let (first, second, source) = try matchedCameras(z: 4, lens(36), lens(72))
        let plan = PathTraceTilePlan(width: 32, height: 32, tileSize: 16, sourceIdentity: source)
        var settings = PathTracerSettings(samplesPerPixel: 4, maxBounces: 1, enableDenoiser: false)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cpu = CPUPathTracer()
        func render(_ shot: RenderPacket, cached: Bool, resumed: Int) throws -> [[SIMD4<Float>]] {
            var tiles = [[SIMD4<Float>]]()
            let metrics = try cpu.renderTiles(packet: shot, settings: settings, plan: plan,
                checkpointDirectory: cached ? folder : nil) { tiles.append($0.beauty) }
            XCTAssertEqual(metrics.resumedTiles, resumed)
            XCTAssertEqual(tiles.count, 4)
            return tiles
        }

        // The cube is behind the plane of focus. Both lenses have the
        // same field of view, but B's entrance pupil is twice as wide.
        let freshA = try render(first, cached: false, resumed: 0)
        let freshB = try render(second, cached: false, resumed: 0)
        XCTAssertFalse(freshA.first == freshB.first, "The first tile must distinguish the two lenses")
        let stop = OSAllocatedUnfairLock(initialState: false)
        XCTAssertThrowsError(try cpu.renderTiles(packet: first, settings: settings, plan: plan,
            checkpointDirectory: folder, isCancelled: { stop.withLock { $0 } },
            progress: { if $0.completedTiles == 1 { stop.withLock { $0 = true } } },
            consume: { _ in })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertTrue(try render(second, cached: true, resumed: 0) == freshB)
        XCTAssertTrue(try render(first, cached: true, resumed: 1) == freshA)
        XCTAssertTrue(try render(second, cached: true, resumed: 4) == freshB)

        // Turning off the lens makes these two pinhole projections interchangeable.
        settings.overridesCameraFStop = true
        settings.apertureFStop = 0
        let sharp = try render(first, cached: true, resumed: 0)
        XCTAssertTrue(try render(second, cached: false, resumed: 0) == sharp)
        XCTAssertTrue(try render(second, cached: true, resumed: 4) == sharp)
    }

    func testCPUCheckpointDistinguishesClippedRaysWithEqualProjections() throws {
        // The projection clamps both far planes to 1.0001. The cube's front
        // face is 1.00005 m away, inside the ray interval for B alone.
        func lens(_ far: Double) -> CameraData {
            CameraData(projection: .perspective(focalLengthMM: 50), nearClip: 1, farClip: far)
        }
        let (first, second, source) = try matchedCameras(z: 2.00005, lens(1.00002), lens(1.00008))
        let plan = PathTraceTilePlan(width: 256, height: 256, cropX: 128, cropY: 128, cropWidth: 1, cropHeight: 1,
                                     transparentBackground: true, sourceIdentity: source)
        let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cpu = CPUPathTracer()
        func alpha(_ shot: RenderPacket, cached: Bool, resumed: Int) throws -> Float {
            var pixel: SIMD4<Float>?
            let metrics = try cpu.renderTiles(packet: shot, settings: settings, plan: plan,
                checkpointDirectory: cached ? folder : nil) { pixel = $0.beauty.first }
            XCTAssertEqual(metrics.resumedTiles, resumed)
            return try XCTUnwrap(pixel).w
        }
        XCTAssertEqual(try alpha(first, cached: true, resumed: 0), 0)
        XCTAssertEqual(try alpha(second, cached: false, resumed: 0), 1)
        XCTAssertEqual(try alpha(second, cached: true, resumed: 0), 1)
        XCTAssertEqual(try alpha(second, cached: true, resumed: 1), 1)
        XCTAssertEqual(try alpha(first, cached: true, resumed: 1), 0)
    }

    func testCheckpointRestoresAllPassBytesAndRejectsShortPayload() throws {
        let packet = SceneEvaluator().evaluate(snapshot: DocumentSnapshot.makeDefault(), frame: 0, quality: .full)
        let plan = PathTraceTilePlan(width: 17, height: 13, tileSize: 32)
        let settings = PathTracerSettings(samplesPerPixel: 1024, enableAOVExport: true)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let n = plan.width * plan.height
        func plane(_ id: Int) -> [SIMD4<Float>] {
            (0..<n).map { SIMD4(Float(id), Float($0), -Float($0), 1) }
        }
        let passes = Dictionary(uniqueKeysWithValues: (1...12).map { ("pass\($0)", plane($0)) })
        var expected = PathTraceTile(x: 0, y: 0, width: plan.width, height: plan.height,
            beauty: plane(13), albedo: plane(14), normal: plane(15), depth: (0..<n).map(Float.init),
            rgba8: (0..<(4*n)).map { UInt8(truncatingIfNeeded: $0) }, passes: passes)
        expected.filteredDisplay = plane(16)
        func restore() throws -> Int {
            let result = try plan.render(packet: packet, settings: settings, engine: "test",
                checkpointDirectory: folder, consume: { tile in
                    XCTAssertEqual(tile.beauty, expected.beauty)
                    XCTAssertEqual(tile.albedo, expected.albedo)
                    XCTAssertEqual(tile.normal, expected.normal)
                    XCTAssertEqual(tile.depth, expected.depth)
                    XCTAssertEqual(tile.rgba8, expected.rgba8)
                    XCTAssertEqual(tile.filteredDisplay, expected.filteredDisplay)
                    XCTAssertEqual(tile.passes, expected.passes)
                }, trace: { _ in expected })
            return result.resumedTiles
        }
        XCTAssertEqual(try restore(), 0)
        XCTAssertEqual(try restore(), 1)
        // The digest matches, but the final pass is short by one byte.
        let fm = FileManager.default
        let cache = try XCTUnwrap(fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        let file = cache.appendingPathComponent("0-0.mptile")
        var payload = try Data(contentsOf: file)
        payload.removeLast(33)
        payload.append(contentsOf: SHA256.hash(data: payload))
        try payload.write(to: file, options: .atomic)
        XCTAssertEqual(try restore(), 0)
        XCTAssertEqual(try restore(), 1)
    }

    func testCancellationAtLastTilePreservesCheckpoint() throws {
        let packet = SceneEvaluator().evaluate(snapshot: DocumentSnapshot.makeDefault(), frame: 0, quality: .full)
        let plan = PathTraceTilePlan(width: 16, height: 16, tileSize: 16)
        let settings = PathTracerSettings(samplesPerPixel: 2)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let color = SIMD4<Float>(1, 0, 0, 1)
        var traces = 0
        func generate(_ work: PathTraceTileWork) -> PathTraceTile {
            traces += 1
            return checkpointTile(plan, color: color)
        }

        // Cancel in the sink on the cold render, then in progress on a warm restart.
        for inSink in [true, false] {
            let stop = OSAllocatedUnfairLock(initialState: false)
            var consumed = 0, reported = 0
            XCTAssertThrowsError(try plan.render(packet: packet, settings: settings, engine: "test",
                checkpointDirectory: folder, isCancelled: { stop.withLock { $0 } },
                progress: { _ in
                    reported += 1
                    if !inSink { stop.withLock { $0 = true } }
                }, consume: { tile in
                    consumed += 1
                    XCTAssertEqual(tile.beauty.first, color)
                    if inSink { stop.withLock { $0 = true } }
                }, trace: generate)) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertEqual(consumed, 1)
            XCTAssertEqual(reported, inSink ? 0 : 1)
        }
        let resumed = try plan.render(packet: packet, settings: settings, engine: "test",
            checkpointDirectory: folder, consume: { XCTAssertEqual($0.beauty.first, color) }, trace: generate)
        XCTAssertEqual(resumed.resumedTiles, 1)
        XCTAssertEqual(traces, 1)
    }

    func testRestartVerifiesPayloadAndIdentity() throws {
        let scene = DocumentSnapshot.makeDefault()
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full)
        let plan = PathTraceTilePlan(width: 61, height: 33, tileSize: 23, overscan: 3)
        let settings = PathTracerSettings(samplesPerPixel: 2)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let stop = OSAllocatedUnfairLock(initialState: false)
        func generate(_ work: PathTraceTileWork) throws -> PathTraceTile {
            let n = work.width * work.height
            let plane = [SIMD4<Float>](repeating: SIMD4(Float(work.filmX), Float(work.filmY), 0, 1), count: n)
            return PathTraceTile(x: work.x, y: work.y, width: work.width, height: work.height,
                beauty: plane, albedo: plane, normal: plane, depth: .init(repeating: 1, count: n),
                rgba8: .init(repeating: 80, count: n * 4))
        }
        XCTAssertThrowsError(try plan.render(packet: packet, settings: settings, engine: "test",
            checkpointDirectory: folder, isCancelled: { stop.withLock { $0 } },
            progress: { if $0.completedTiles == 2 { stop.withLock { $0 = true } } },
            consume: { _ in }, trace: generate)) { XCTAssertTrue($0 is CancellationError) }
        let fm = FileManager.default
        let cache = try XCTUnwrap(fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        let file = try XCTUnwrap(fm.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil).first)
        var data = try Data(contentsOf: file)
        data[data.count / 2] ^= 1
        try data.write(to: file, options: .atomic)
        var count = 0
        let restarted = try plan.render(packet: packet, settings: settings, engine: "test",
            checkpointDirectory: folder, consume: { tile in
                count += tile.beauty.count
                XCTAssertEqual(tile.beauty[0].x, Float(tile.x - 3))
                XCTAssertEqual(tile.beauty[0].y, Float(tile.y - 3))
            }, trace: generate)
        XCTAssertEqual(restarted.resumedTiles, 1)
        XCTAssertEqual(count, 67 * 39)
        let changed = try plan.render(packet: packet, settings: settings, engine: "other",
            checkpointDirectory: folder, consume: { _ in }, trace: generate)
        XCTAssertEqual(changed.resumedTiles, 0)
        let warm = try plan.render(packet: packet, settings: settings, engine: "test",
            checkpointDirectory: folder, consume: { _ in }, trace: { _ in
                throw PolyCoreError.invalidOperation("A complete checkpoint should not trace any tiles.")
            })
        XCTAssertEqual(warm.completedTiles, warm.resumedTiles)
        for (index, limit) in ([nil, 10, 1, 10, 0] as [Float?]).enumerated() {
            let variant = PathTraceTilePlan(width: 61, height: 33, tileSize: 23, overscan: 3,
                                            calibrated: true, indirectClamp: limit)
            let result = try variant.render(packet: packet, settings: settings, engine: "test",
                checkpointDirectory: folder, consume: { _ in }, trace: generate)
            if index >= 3 {
                XCTAssertEqual(result.resumedTiles, result.totalTiles)
            } else {
                XCTAssertEqual(result.resumedTiles, 0)
            }
        }
    }

    func testRejectsOversizedCropAndSampleRangeBeforeTracing() throws {
        let settings = PathTracerSettings(samplesPerPixel: 2)
        for plan in [PathTraceTilePlan(width: 64, height: 64, indirectClamp: -.infinity),
                     .init(width: 64, height: 64, indirectClamp: .nan),
                     .init(width: 64, height: 64, indirectClamp: -1),
                     .init(width: 8000, height: 4300, cropX: Int.max),
                     .init(width: Int.max, height: 1),
                     .init(width: 8000, height: 4300, sampleStart: 16_777_215),
                     .init(width: 8000, height: 4300, tileSize: 0)] {
            XCTAssertThrowsError(try plan.validate(settings: settings))
        }
        XCTAssertNoThrow(try PathTraceTilePlan(width: 7680, height: 4320).validate(settings: settings))
    }

    func testOddCropMatchesUntiledAndCancelledRestart() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires hardware Metal ray tracing.")
        }
        let tracer = try MetalPathTracer(device: device)
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), frame: 0, quality: .full, aspectRatio: 157.0 / 121)
        let plan = PathTraceTilePlan(width: 157, height: 121, tileSize: 61, cropX: 5, cropY: 7, cropWidth: 145, cropHeight: 111)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        for denoise in [false, true] {
            let settings = PathTracerSettings(samplesPerPixel: 2, maxBounces: 2, enableDenoiser: denoise, enableAOVExport: true)
            let frame = try tracer.renderFrame(packet: packet, width: 157, height: 121, settings: settings)
            let stop = OSAllocatedUnfairLock(initialState: false)
            XCTAssertThrowsError(try tracer.renderTiles(packet: packet, settings: settings, plan: plan,
                checkpointDirectory: folder, isCancelled: { stop.withLock { $0 } },
                progress: { if $0.completedTiles == 2 { stop.withLock { $0 = true } } },
                consume: { _ in })) { XCTAssertTrue($0 is CancellationError) }
            var seen = 0
            let restart = try tracer.renderTiles(packet: packet, settings: settings, plan: plan,
                checkpointDirectory: folder) { tile in
                XCTAssertEqual(tile.passes.count, 12)
                // A filtered picture is measured whole, tiles on a small version. So those are close, see testCleanedTilesFitTogether.
                if !denoise { for row in 0..<tile.height {
                    let input = ((tile.y + row + plan.cropY) * plan.width + tile.x + plan.cropX) * 4
                    let output = row * tile.width * 4
                    let length = tile.width * 4
                    XCTAssertTrue(frame.rgba8SRGBBytes[input..<(input + length)]
                        .elementsEqual(tile.rgba8[output..<(output + length)]))
                } }
                seen += tile.width * tile.height
            }
            XCTAssertEqual(seen, 145 * 111)
            XCTAssertEqual(restart.resumedTiles, 2)
            XCTAssertEqual(restart.completedTiles, 6)
            if denoise { XCTAssertGreaterThan(restart.denoiseMilliseconds, 0) }
            else { XCTAssertEqual(restart.denoiseMilliseconds, 0) }
            XCTAssertEqual(restart.blasBuilds, 0)
            XCTAssertLessThanOrEqual(restart.peakTileBytes, plan.memoryLimitBytes)
        }
    }

    /// Tiles use the filter of whole pictures, show no seams and need not agree on the size of the tiles.
    func testCleanedTilesFitTogether() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires hardware Metal ray tracing.")
        }
        let tracer = try MetalPathTracer(device: device), width = 157, height = 121
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), frame: 0, quality: .full, aspectRatio: Double(width) / Double(height))
        func settings(_ samples: Int, _ clean: Bool, passes: Bool = false) -> PathTracerSettings {
            PathTracerSettings(samplesPerPixel: samples, maxBounces: 3, enableDenoiser: clean, enableAOVExport: passes)
        }
        func joined(_ size: Int, _ settings: PathTracerSettings) throws -> [UInt8] {
            var picture = [UInt8](repeating: 0, count: width * height * 4)
            _ = try tracer.renderTiles(packet: packet, settings: settings, plan: PathTraceTilePlan(width: width, height: height, tileSize: size)) { tile in
                for row in 0..<tile.height {
                    let from = row * tile.width * 4, to = ((tile.y + row) * width + tile.x) * 4
                    picture.replaceSubrange(to..<(to + tile.width * 4), with: tile.rgba8[from..<(from + tile.width * 4)])
                }
            }
            return picture
        }
        func apart(_ a: [UInt8], _ b: [UInt8]) -> Double { zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count) }
        for samples in [16, 7] {
            let small = try joined(48, settings(samples, true)), large = try joined(256, settings(samples, true))
            let worst = zip(small, large).map { abs(Int($0) - Int($1)) }.max() ?? 0
            XCTAssertLessThanOrEqual(worst, 2, "Borders of small tiles, \(samples) samples")
            let whole = try tracer.renderFrame(packet: packet, width: width, height: height, settings: settings(samples, true)).rgba8SRGBBytes
            let noisy = try joined(256, settings(samples, false)), truth = try joined(256, settings(512, false))
            XCTAssertLessThan(apart(large, whole), apart(noisy, whole) * 0.5, "Like a whole picture, \(samples) samples")
            XCTAssertLessThan(apart(large, truth), apart(noisy, truth), "Less noise, \(samples) samples")
            XCTAssertEqual(try joined(48, settings(samples, true, passes: true)), small, "Passes change nothing, \(samples) samples")
        }
    }
}
