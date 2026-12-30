import Foundation
import ImageIO
import Metal
import os
import XCTest
import PolyCore
import PolyEvaluation
import PolyStorage
@testable import PolyMetal
@testable import PolyJobs

final class PathTracedFrameRecoveryTests: XCTestCase {
    private static let discarded = "Discarded (victim of GPU error/recovery) (00000005:kIOGPUCommandBufferCallbackErrorInnocentVictim)"

    /// The movie command stages one verified PNG per frame. Exercise the same
    /// recovery boundary with a deterministic image in place of GPU dispatch.
    private final class Backend: FrameRenderBackend {
        let rendererBuild: String
        let images = MockFrameRenderBackend()
        let calls = OSAllocatedUnfairLock(initialState: [Int]())
        let waits = OSAllocatedUnfairLock(initialState: 0.0)

        init(build: String) { rendererBuild = build }

        func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int,
                         transparentBackground: Bool) throws -> Data {
            try TraceRecovery(wait: { seconds in self.waits.withLock { $0 += seconds } }).run(cancelled: { false }) {
                let index = calls.withLock { state in state.append(TimeClock.nearestFrame(forTicks: packet.evaluatedTick, fps: 24)); return state.count }
                if index == 2 {
                    let error = NSError(domain: MTLCommandBufferErrorDomain, code: Int(MTLCommandBufferError.internal.rawValue),
                        userInfo: [NSLocalizedDescriptionKey: PathTracedFrameRecoveryTests.discarded])
                    try TraceBatchFailure.checkBuild(completed: false, error: error, stage: "TLAS")
                }
                return try images.renderFrame(packet: packet, width: width, height: height,
                    samplesPerPixel: samplesPerPixel, transparentBackground: transparentBackground)
            }
        }
    }

    func testSequenceRejectsEarlierLightingWithTheSameProductAndSettings() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = DocumentSnapshot.makeDefault()
        func check(_ name: String, previous: String, current: String) throws {
            XCTAssertLessThanOrEqual(current.count, 128)
            for (folder, build) in [("Previous", previous), ("Current", current)] {
                let target = RenderOutputTarget.sequence(startFrame: 0, endFrame: 1,
                    outputDirectory: root.appendingPathComponent(name + folder), filenamePrefix: "Frame")
                func request(_ identity: String, _ policy: RenderCollisionPolicy) -> RenderJobRequest {
                    RenderJobRequest(snapshot: snapshot, settings: .init(width: 64, height: 48),
                                     target: target, collisionPolicy: policy, rendererBuild: identity)
                }
                let seed = request(build, .refuseExisting)
                let result = RenderJobRunner.execute(jobID: RenderJobID(), request: seed,
                    preflight: try RenderJobRunner.preflight(request: seed), backend: MockFrameRenderBackend(rendererBuild: build))
                XCTAssertEqual(result.state, .completed)
                let files = [try XCTUnwrap(target.manifestURL), target.frameURL(for: 0), target.frameURL(for: 1)]
                let bytes = try files.map { try Data(contentsOf: $0) }
                if build == previous {
                    XCTAssertThrowsError(try RenderJobRunner.preflight(request: request(current, .resume))) { error in
                        guard case RenderJobError.staleResumeManifest(let detail) = error else {
                            return XCTFail("Unexpected error \(error)")
                        }
                        XCTAssertTrue(detail.contains("Renderer build changed"))
                    }
                }
                let matching = try RenderJobRunner.preflight(request: request(build, .resume))
                XCTAssertEqual(matching.verifiedFramesToSkip.count, 2)
                XCTAssertTrue(matching.framesToRender.isEmpty)
                XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, bytes)
            }
        }

        let product = "\(PolyCoreModule.version)+\(PolyCoreModule.build)"
        try check("Quick", previous: "MacPoly-\(product)-raster-v2", current: RenderJobRequest.defaultRendererBuild)
        try check("QuickUV", previous: "MacPoly-\(product)-raster-v3", current: RenderJobRequest.defaultRendererBuild)
        try check("QuickFog", previous: "MacPoly-\(product)-raster-v4", current: RenderJobRequest.defaultRendererBuild)
        try check("QuickFXAA", previous: "MacPoly-\(product)-raster-v5", current: RenderJobRequest.defaultRendererBuild)
        try check("QuickSheen", previous: "MacPoly-\(product)-raster-v6", current: RenderJobRequest.defaultRendererBuild)
        try check("QuickDepth", previous: "MacPoly-\(product)-raster-v7", current: RenderJobRequest.defaultRendererBuild)
        try check("QuickInk", previous: "MacPoly-\(product)-raster-v8", current: RenderJobRequest.defaultRendererBuild)
        try check("QuickContact", previous: "MacPoly-\(product)-raster-v9", current: RenderJobRequest.defaultRendererBuild)
        try check("QuickCombined", previous: "MacPoly-\(product)-raster-v10", current: RenderJobRequest.defaultRendererBuild)
        // Reconstruct the previous default independently of the current backend.
        let priorBase = "MacPoly-PathTracer-\(product)"
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for denoise in [false, true] {
            for shutter in [0.0, 0.5] {
                let settings = PathTracerSettings(enableDenoiser: denoise, motionBlurShutter: shutter)
                let digest = RenderSequenceManifest.sha256Hex(try encoder.encode(settings))
                let suffix = shutter > 0 ? "-shutter-v2" : ""
                let oldRevisions = denoise ? ["df", "dg", "dm", "dn", "do"] : ["vf", "vg", "vl", "vm", "vn"]
                let revision = denoise ? "dp" : "vo"
                let custom = String(repeating: "x", count: 32)
                for (name, oldBase, base) in [("Default", priorBase, PathTracedFrameRenderBackend.defaultRendererBuild),
                                             ("Custom", custom, custom)] {
                    let current = try PathTracedFrameRenderBackend.sequenceBuild(base, settings: settings)
                    XCTAssertEqual(current, "\(base)-metal-visibility-\(revision)-\(digest)\(suffix)")
                    for oldRevision in oldRevisions {
                        let previous = "\(oldBase)-metal-visibility-\(oldRevision)-\(digest)\(suffix)"
                        try check("\(name)-\(oldRevision)-\(denoise)-\(shutter)", previous: previous, current: current)
                    }
                }
            }
        }
    }

    func testCustomTracedBuildFitsTheManifestWithoutTruncation() throws {
        for (shutter, length) in [(0.0, 43), (0.5, 32)] {
            let settings = PathTracerSettings(motionBlurShutter: shutter)
            let base = String(repeating: "x", count: length)
            let build = try PathTracedFrameRenderBackend.sequenceBuild(base, settings: settings)
            XCTAssertEqual(build.count, 128)
            XCTAssertThrowsError(try PathTracedFrameRenderBackend.sequenceBuild(base + "y", settings: settings)) { error in
                XCTAssertTrue(error.localizedDescription.contains("128"))
            }
        }
    }

    func testStagingReplaysOnlyTheFailedFrameAndResumeChecksTheSettings() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = DocumentSnapshot.makeDefault()
        let settings = PathTracerSettings(samplesPerPixel: 24, maxBounces: 5)
        let base = PathTracedFrameRenderBackend.defaultRendererBuild
        let build = try PathTracedFrameRenderBackend.sequenceBuild(base, settings: settings)
        let backend = Backend(build: build)
        func request(_ folder: String, _ build: String, _ policy: RenderCollisionPolicy) -> RenderJobRequest {
            RenderJobRequest(snapshot: snapshot, settings: .init(width: 64, height: 48),
                target: .sequence(startFrame: 40, endFrame: 42, outputDirectory: root.appendingPathComponent(folder),
                                  filenamePrefix: "Frame"), collisionPolicy: policy, rendererBuild: build)
        }
        func run(_ request: RenderJobRequest, _ backend: any FrameRenderBackend) throws -> [Data] {
            let plan = try RenderJobRunner.preflight(request: request)
            let progress = RenderJobRunner.execute(jobID: RenderJobID(), request: request, preflight: plan, backend: backend)
            XCTAssertEqual(progress.state, .completed)
            XCTAssertEqual(progress.completedFrames, 3)
            return try (40...42).map { try Data(contentsOf: request.target.frameURL(for: $0)) }
        }
        let images = try run(request("Recovered",build,.refuseExisting),backend)
        let clean = try run(request("Clean",build,.refuseExisting),MockFrameRenderBackend(rendererBuild: build))
        XCTAssertEqual(images, clean)
        XCTAssertEqual(Set(images).count, 3)
        for data in images {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData,nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source,0,nil))
            let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
            XCTAssertGreaterThan(Set(bytes).count, 4)
        }
        XCTAssertEqual(backend.images.renderedFrames, [40,41,42])
        XCTAssertEqual(backend.calls.withLock { $0 }, [40,41,41,42])
        XCTAssertEqual(backend.waits.withLock { $0 }, 0.25, accuracy: 0.001)
        let resume = try RenderJobRunner.preflight(request: request("Recovered",build,.resume))
        XCTAssertTrue(resume.framesToRender.isEmpty)
        XCTAssertThrowsError(try RenderJobRunner.preflight(request: request("Recovered",base,.resume)))
        var variants = Array(repeating: settings, count: 7)
        variants[0].samplesPerPixel = 12
        variants[1].maxBounces = 6
        variants[2].enableDenoiser.toggle()
        variants[3].apertureFStop = 2.8
        variants[4].focusDistance = 8
        variants[5].motionBlurShutter = 0.5
        variants[6].enableAOVExport.toggle()
        for variant in variants {
            let changed = try PathTracedFrameRenderBackend.sequenceBuild(base, settings: variant)
            XCTAssertThrowsError(try RenderJobRunner.preflight(request: request("Recovered",changed,.resume)))
        }
    }

    /// The job says so while it repeats work, and keeps a note for people, agents and scripts.
    func testAJobTellsAboutAResetAndKeepsANote() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let request = RenderJobRequest(snapshot: .makeDefault(), settings: .init(width: 64, height: 48),
            target: .sequence(startFrame: 40, endFrame: 42, outputDirectory: root, filenamePrefix: "Frame"))
        let updates = OSAllocatedUnfairLock(initialState: [RenderJobProgress]()), outer = GraphicsResetCount()
        let done = try GraphicsResetReport.listening({ outer.hear($0) }) {
            RenderJobRunner.execute(jobID: RenderJobID(), request: request, preflight: try RenderJobRunner.preflight(request: request),
                                    backend: Backend(build: request.rendererBuild), onProgress: { update in updates.withLock { $0.append(update) } })
        }
        XCTAssertEqual(done.state, .completed)
        XCTAssertFalse(done.isRepeatingLostWork)
        let repeating = updates.withLock { $0.filter(\.isRepeatingLostWork) }
        XCTAssertEqual(repeating.map(\.currentFrame), [41])
        XCTAssertEqual(updates.withLock { $0.last { $0.currentFrame == 42 }?.isRepeatingLostWork }, false)
        XCTAssertEqual(updates.withLock { $0.map(\.elapsedSeconds) }, updates.withLock { $0.map(\.elapsedSeconds).sorted() })
        let notes = done.diagnostics.filter { $0.code == "RENDER_GRAPHICS_RESET" }
        XCTAssertEqual(notes.map(\.severity), [.warning])
        XCTAssertEqual(notes.first?.message, outer.summary(of: "frame 41"))
        XCTAssertEqual(outer.resets, 1, "Whoever started the job hears it too.")

        let queue = RenderJobQueue()
        let id = try await queue.submit(RenderJobRequest(snapshot: request.snapshot, settings: request.settings, target: request.target, collisionPolicy: .overwrite),
                                        backend: Backend(build: request.rendererBuild))
        let result = await queue.waitForJob(id)
        XCTAssertEqual(result.diagnostics.filter { $0.code == "RENDER_GRAPHICS_RESET" }.count, 1)
        XCTAssertFalse(result.isRepeatingLostWork)
    }

    func testAPictureThatWasGivenUpSaysWhatToDo() throws {
        struct Lost: FrameRenderBackend {
            let rendererBuild: String
            func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int, transparentBackground: Bool) throws -> Data {
                try TraceRecovery(wait: { _ in }).run(cancelled: { false }) {
                    try TraceBatchFailure.checkBuild(completed: false, error: NSError(domain: MTLCommandBufferErrorDomain,
                        code: Int(MTLCommandBufferError.timeout.rawValue)), stage: "TLAS")
                    return Data()
                }
            }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let request = RenderJobRequest(snapshot: .makeDefault(), settings: .init(width: 64, height: 48),
            target: .sequence(startFrame: 0, endFrame: 2, outputDirectory: root, filenamePrefix: "Frame"))
        let done = RenderJobRunner.execute(jobID: RenderJobID(), request: request, preflight: try RenderJobRunner.preflight(request: request),
                                           backend: Lost(rendererBuild: request.rendererBuild))
        XCTAssertEqual(done.failedFrame, 0)
        XCTAssertEqual(done.errorMessage, "The graphics chip was reset 6 times, so this picture could not be finished. "
            + "Try again later. If it keeps happening, restart this Mac.")
        XCTAssertTrue(done.diagnostics.first { $0.code == "RENDER_GRAPHICS_RESET" }?.message.contains("The last reset: TLAS build failed") == true)
        XCTAssertEqual(done.diagnostics.map(\.code).filter { $0.hasPrefix("RENDER_") }, ["RENDER_GRAPHICS_RESET", "RENDER_GPU_FAILURE"])
    }

    func testMovieFramesKeepTheListener() async throws {
        let count = GraphicsResetCount(), root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = Backend(build: "movie"), scene = DocumentSnapshot.makeDefault()
        let request = MovieExportRequest(outputURL: root.appendingPathComponent("m.mp4"), format: .mp4H264, width: 64, height: 48, fps: 24, overwrite: true)
        _ = try await GraphicsResetReport.listening({ count.hear($0) }) {
            try await MovieEncoder.encodeSequence(count: 3, request: request) { index in
                try backend.renderFrame(packet: SceneEvaluator().evaluate(snapshot: scene, frame: index), width: 64, height: 48, samplesPerPixel: 1,
                                        transparentBackground: false)
            }
        }
        XCTAssertEqual(count.resets, 1)
    }

    func testRetryBoundAndCancellationBeforePublication() {
        let limit = TraceRecovery.limitInARow + 1
        for (code,count) in [(MTLCommandBufferError.Code.timeout,limit),(.internal,limit),(.pageFault,1),(.outOfMemory,1),
                             (.invalidResource,1),(.accessRevoked,1),(.notPermitted,1)] {
            var attempts = 0
            var waited = 0.0
            var published = [Data]()
            let error = NSError(domain: MTLCommandBufferErrorDomain, code: Int(code.rawValue),
                                userInfo: [NSLocalizedDescriptionKey: Self.discarded])
            XCTAssertThrowsError(try published.append(TraceRecovery(wait: { waited += $0 }).run(cancelled: { false }) {
                    attempts += 1
                    try TraceBatchFailure.checkBuild(completed: false, error: error, stage: "BLAS")
                    return Data()
                }))
            XCTAssertEqual(attempts, count)
            XCTAssertEqual(waited, count == limit ? 7.75 : 0, accuracy: 0.001)
            XCTAssertTrue(published.isEmpty)
        }
        for when in 0...2 {
            var attempts = 0
            var stopped = when == 0
            let error = NSError(domain: MTLCommandBufferErrorDomain, code: Int(MTLCommandBufferError.internal.rawValue))
            XCTAssertThrowsError(try TraceRecovery(wait: { _ in stopped = when == 1 }).run(cancelled: { stopped }) {
                    attempts += 1
                    try TraceBatchFailure.checkBuild(completed: attempts == 2, error: error, stage: "TLAS")
                    stopped = true
                }) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertEqual(attempts, when)
        }
    }
}

extension PathTracedFrameRecoveryTests {
    /// Exercise both renderer identities without creating a Metal device.
    private struct SequenceBackend: FrameRenderBackend {
        let engineKind: RenderEngineKind
        let tracing: PathTracerSettings
        let images: MockFrameRenderBackend
        var rendererBuild: String { images.rendererBuild }

        init(_ kind: RenderEngineKind, previous: Bool) throws {
            engineKind = kind
            let settings = PathTracerSettings(samplesPerPixel: 4, enableDenoiser: true, motionBlurShutter: 0.5)
            tracing = settings
            let build: String
            switch kind {
            case .raster:
                build = previous ? "MacPoly-\(PolyCoreModule.version)+\(PolyCoreModule.build)" : RenderJobRequest.defaultRendererBuild
            case .pathTracer:
                if previous {
                    let base = "MacPoly-PathTracer-\(PolyCoreModule.version)+\(PolyCoreModule.build)"
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.sortedKeys]
                    let digest = RenderSequenceManifest.sha256Hex(try encoder.encode(settings))
                    build = "\(base)-metal-visibility-v4-\(digest)-shutter-v2"
                } else {
                    build = try PathTracedFrameRenderBackend.sequenceBuild(
                        PathTracedFrameRenderBackend.defaultRendererBuild, settings: settings)
                }
            }
            images = MockFrameRenderBackend(rendererBuild: build)
        }

        func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int,
                         transparentBackground: Bool) throws -> Data {
            try images.renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                                   transparentBackground: transparentBackground)
        }
    }

    func testSequenceRequiresByteExactRendererBuild() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let scene = DocumentSnapshot.makeDefault()
        let target = RenderOutputTarget.sequence(startFrame: 0, endFrame: 1, outputDirectory: root, filenamePrefix: "Frame")
        let original = MockFrameRenderBackend(rendererBuild: "Caf\u{e9}")
        let other = MockFrameRenderBackend(rendererBuild: "Cafe\u{301}")
        func request(_ backend: MockFrameRenderBackend, _ policy: RenderCollisionPolicy) -> RenderJobRequest {
            RenderJobRequest(snapshot: scene, settings: .init(width: 64, height: 48), target: target,
                             collisionPolicy: policy, rendererBuild: backend.rendererBuild)
        }

        // A different backend must not be able to use the original request or its preflight.
        let start = request(original, .refuseExisting)
        let plan = try RenderJobRunner.preflight(request: start)
        XCTAssertNotNil(RenderJobRunner.sequenceMismatch(start, backend: other))
        XCTAssertNotNil(RenderJobRunner.sequenceMismatch(request(other, .refuseExisting), backend: other, preflight: plan))

        let token = RenderCancellationToken()
        let stopped = RenderJobRunner.execute(jobID: RenderJobID(), request: start, preflight: plan,
            backend: original, cancellationToken: token, onProgress: { if $0.completedFrames == 1 { token.cancel() } })
        XCTAssertEqual(stopped.state, .cancelled)
        let files = [try XCTUnwrap(target.manifestURL), target.frameURL(for: 0)]
        let bytes = try files.map { try Data(contentsOf: $0) }
        XCTAssertThrowsError(try RenderJobRunner.preflight(request: request(other, .resume))) { error in
            guard case RenderJobError.staleResumeManifest = error else { return XCTFail("Unexpected error \(error)") }
        }
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, bytes)
        let resume = request(original, .resume)
        let completed = RenderJobRunner.execute(jobID: RenderJobID(), request: resume,
            preflight: try RenderJobRunner.preflight(request: resume), backend: original)
        XCTAssertEqual(completed.state, .completed)
        XCTAssertEqual(completed.skippedVerifiedFrames, 1)
        XCTAssertEqual(original.renderedFrames, [0, 1])
    }

    func testInterruptedSequenceRejectsDifferentBackendBeforeAnyWrite() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = DocumentSnapshot.makeDefault()
        for kind in [RenderEngineKind.raster, .pathTracer] {
            let old = try SequenceBackend(kind, previous: true)
            let current = try SequenceBackend(kind, previous: false)
            XCTAssertNotEqual(old.rendererBuild, current.rendererBuild)
            let folder = root.appendingPathComponent(kind.rawValue)
            let target = RenderOutputTarget.sequence(startFrame: 0, endFrame: 1, outputDirectory: folder, filenamePrefix: "Frame")
            func request(_ backend: SequenceBackend, _ policy: RenderCollisionPolicy) -> RenderJobRequest {
                RenderJobRequest(snapshot: snapshot, settings: .init(width: 64, height: 48), target: target,
                                 collisionPolicy: policy, rendererBuild: backend.rendererBuild)
            }
            func contents() throws -> [String: Data] {
                let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                return try Dictionary(uniqueKeysWithValues: files.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
            }

            // Stop after frame zero and its verified entry have been published.
            let token = RenderCancellationToken()
            let seed = request(old, .refuseExisting)
            let stopped = RenderJobRunner.execute(jobID: RenderJobID(), request: seed,
                preflight: try RenderJobRunner.preflight(request: seed), backend: old, cancellationToken: token,
                onProgress: { if $0.completedFrames == 1 { token.cancel() } })
            XCTAssertEqual(stopped.state, .cancelled)
            XCTAssertEqual(old.images.renderedFrames, [0])
            let partial = try contents()
            let manifest = try XCTUnwrap(target.manifestURL)
            XCTAssertEqual(Set(partial.keys), Set([target.frameFilename(for: 0), manifest.lastPathComponent]))
            let first = try XCTUnwrap(partial[target.frameFilename(for: 0)])
            let resume = request(old, .resume)
            let plan = try RenderJobRunner.preflight(request: resume)
            XCTAssertEqual(plan.existingManifest?.status, "cancelled")
            XCTAssertEqual(plan.verifiedFramesToSkip.count, 1)
            XCTAssertEqual(plan.framesToRender, [1])

            func refuse(_ submitted: RenderJobRequest, _ summary: RenderPreflightSummary, cancelled: Bool = false) throws {
                let original = try contents()
                // Zero delay records even a byte-identical rewrite without preventing it.
                let writes = FaultInjectingFileSystem(faults: [.delayWrite(milliseconds: 0)])
                let stop = RenderCancellationToken()
                if cancelled { stop.cancel() }
                let result = RenderJobRunner.execute(jobID: RenderJobID(), request: submitted, preflight: summary,
                    backend: current, fileSystem: writes, cancellationToken: stop)
                XCTAssertEqual(current.images.renderedCallCount, 0)
                XCTAssertTrue(writes.recordedTriggeredFaults.isEmpty)
                XCTAssertEqual(try contents(), original)
                guard case .failed(let reason) = result.state else {
                    return XCTFail("Expected renderer refusal for \(kind), got \(result.state)")
                }
                XCTAssertTrue(reason.localizedCaseInsensitiveContains("render"), reason)
            }
            try refuse(resume, plan, cancelled: true)
            try refuse(resume, plan)
            try refuse(resume, plan)
            // Even if request and backend now agree, the supplied preflight belongs to the old renderer.
            try refuse(request(current, .resume), plan)
            XCTAssertEqual(try contents(), partial)

            let completed = RenderJobRunner.execute(jobID: RenderJobID(), request: resume, preflight: plan, backend: old)
            XCTAssertEqual(completed.state, .completed)
            XCTAssertEqual(completed.skippedVerifiedFrames, 1)
            XCTAssertEqual(old.images.renderedFrames, [0, 1])
            XCTAssertEqual(try Data(contentsOf: target.frameURL(for: 0)), first)
            let full = try RenderJobRunner.preflight(request: resume)
            XCTAssertTrue(full.framesToRender.isEmpty)
            try refuse(resume, full)
            let repeated = RenderJobRunner.execute(jobID: RenderJobID(), request: resume, preflight: full, backend: old)
            XCTAssertEqual(repeated.state, .completed)
            XCTAssertEqual(repeated.skippedVerifiedFrames, 2)
            XCTAssertEqual(old.images.renderedCallCount, 2)
        }
    }

    func testQueueRejectsSequenceMismatchBeforeCreatingOutputDirectory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for kind in [RenderEngineKind.raster, .pathTracer] {
            let old = try SequenceBackend(kind, previous: true)
            let current = try SequenceBackend(kind, previous: false)
            let folder = root.appendingPathComponent(kind.rawValue)
            let request = RenderJobRequest(snapshot: .makeDefault(), settings: .init(width: 64, height: 48),
                target: .sequence(startFrame: 0, endFrame: 1, outputDirectory: folder, filenamePrefix: "Frame"),
                collisionPolicy: .resume, rendererBuild: old.rendererBuild)
            for useOverride in [false, true] {
                let queue = RenderJobQueue(backend: useOverride ? old : current)
                do {
                    let id = try await queue.submit(request, backend: useOverride ? current : nil)
                    _ = await queue.waitForJob(id)
                    XCTFail("Accepted a mismatched \(kind) sequence")
                } catch RenderJobError.staleResumeManifest(_) {
                    // Same explicit refusal as a stale manifest on disk.
                }
                let jobs = await queue.allJobs()
                XCTAssertTrue(jobs.isEmpty)
                XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
                XCTAssertEqual(current.images.renderedCallCount, 0)
                XCTAssertEqual(old.images.renderedCallCount, 0)
            }
        }
    }

    func testMatchedOverwriteReplacesEarlierSequenceAndResumes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = DocumentSnapshot.makeDefault()
        for kind in [RenderEngineKind.raster, .pathTracer] {
            let old = try SequenceBackend(kind, previous: true)
            let current = try SequenceBackend(kind, previous: false)
            let queue = RenderJobQueue(backend: old)
            let target = RenderOutputTarget.sequence(startFrame: 0, endFrame: 1,
                outputDirectory: root.appendingPathComponent(kind.rawValue), filenamePrefix: "Frame")
            func request(_ backend: SequenceBackend, _ policy: RenderCollisionPolicy) -> RenderJobRequest {
                RenderJobRequest(snapshot: snapshot, settings: .init(width: 64, height: 48), target: target,
                                 collisionPolicy: policy, rendererBuild: backend.rendererBuild)
            }
            let seedID = try await queue.submit(request(old, .refuseExisting))
            let seed = await queue.waitForJob(seedID)
            XCTAssertEqual(seed.state, .completed)
            let manifest = try XCTUnwrap(target.manifestURL)
            let files = [manifest, target.frameURL(for: 0), target.frameURL(for: 1)]
            let original = try files.map { try Data(contentsOf: $0) }
            do {
                let id = try await queue.submit(request(old, .overwrite), backend: current)
                _ = await queue.waitForJob(id)
                XCTFail("Overwrite accepted a mismatched renderer")
            } catch PolyCoreError.invalidOperation(let reason) {
                XCTAssertTrue(reason.contains("renderer"), reason)
            }
            XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, original)
            XCTAssertEqual(current.images.renderedCallCount, 0)

            // A matching override must win over the cached renderer and replace every frame.
            for policy in [RenderCollisionPolicy.overwrite, .resume] {
                let id = try await queue.submit(request(current, policy), backend: current)
                let result = await queue.waitForJob(id)
                XCTAssertEqual(result.state, .completed)
                XCTAssertEqual(result.skippedVerifiedFrames, policy == .overwrite ? 0 : 2)
                XCTAssertEqual(current.images.renderedFrames, [0, 1])
                XCTAssertEqual(old.images.renderedFrames, [0, 1])
                let saved = try RenderSequenceManifest.parseCanonicalJSON(from: Data(contentsOf: manifest))
                XCTAssertEqual(saved.rendererBuild, current.rendererBuild)
                XCTAssertEqual(saved.status, "completed")
            }
        }
    }
}
