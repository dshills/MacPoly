import Foundation
import ImageIO
import Metal
import os
import XCTest
import PolyCore
import PolyEvaluation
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
        let invalidations = OSAllocatedUnfairLock(initialState: 0)

        init(build: String) { rendererBuild = build }

        func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int,
                         transparentBackground: Bool) throws -> Data {
            try TraceBatchFailure.replayFrame(budget: 384*384, cancelled: { false }, invalidate: {
                self.invalidations.withLock { $0 += 1 }
            }) { limit in
                let index = calls.withLock { state in state.append(limit); return state.count }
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
        XCTAssertEqual(backend.calls.withLock { $0 }, [384*384,384*384,64*64,384*384])
        XCTAssertEqual(backend.invalidations.withLock { $0 }, 1)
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

    func testRetryBoundAndCancellationBeforePublication() {
        for (code,count) in [(MTLCommandBufferError.Code.timeout,2),(.internal,2),(.pageFault,1),(.outOfMemory,1),
                             (.invalidResource,1),(.accessRevoked,1),(.notPermitted,1)] {
            var attempts = 0
            var invalidations = 0
            var published = [Data]()
            let error = NSError(domain: MTLCommandBufferErrorDomain, code: Int(code.rawValue),
                                userInfo: [NSLocalizedDescriptionKey: Self.discarded])
            XCTAssertThrowsError(try published.append(TraceBatchFailure.replayFrame(budget: 8192,
                cancelled: { false }, invalidate: { invalidations += 1 }) { _ in
                    attempts += 1
                    try TraceBatchFailure.checkBuild(completed: false, error: error, stage: "BLAS")
                    return Data()
                }))
            XCTAssertEqual(attempts, count)
            XCTAssertEqual(invalidations, count == 2 ? 2 : 0)
            XCTAssertTrue(published.isEmpty)
        }
        for when in 0...2 {
            var attempts = 0
            var stopped = when == 0
            let error = NSError(domain: MTLCommandBufferErrorDomain, code: Int(MTLCommandBufferError.internal.rawValue))
            XCTAssertThrowsError(try TraceBatchFailure.replayFrame(budget: 8192, cancelled: { stopped },
                invalidate: { stopped = when == 1 }) { _ in
                    attempts += 1
                    try TraceBatchFailure.checkBuild(completed: attempts == 2, error: error, stage: "TLAS")
                    stopped = true
                }) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertEqual(attempts, when)
        }
    }
}
