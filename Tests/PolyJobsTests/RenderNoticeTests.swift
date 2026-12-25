import Foundation
import PolyCore
import PolyEvaluation
@testable import PolyJobs
import PolyMetal
import XCTest

/// The line above the Render button must follow its render to the end.
final class RenderNoticeTests: XCTestCase {
    private struct Failure: LocalizedError { var errorDescription: String? { "The disk is full." } }

    /// Finishes, fails, or works until it is cancelled.
    private struct Backend: FrameRenderBackend {
        enum Kind { case finishes, fails, waits }
        let kind: Kind
        let rendererBuild = "Test"

        func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int, transparentBackground: Bool) throws -> Data {
            if kind == .fails { throw Failure() }
            return try MockFrameRenderBackend().renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                                                            transparentBackground: transparentBackground)
        }

        func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int, transparentBackground: Bool,
                         cancellationToken: RenderCancellationToken) throws -> Data {
            let end = Date().addingTimeInterval(20)
            while kind == .waits, !cancellationToken.isCancelled, Date() < end { Thread.sleep(forTimeInterval: 0.01) }
            if cancellationToken.isCancelled { throw CancellationError() }
            return try renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                                   transparentBackground: transparentBackground)
        }
    }

    func testTheLineFollowsTheRender() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RenderNotice-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let line = RenderNotice(file: "Vase.png", working: "Rendering frame 0 to Vase.png (Realistic).")

        for kind in [Backend.Kind.finishes, .waits, .fails] {
            let queue = RenderJobQueue(backend: Backend(kind: kind))
            let id = try await queue.submit(RenderJobRequest(
                snapshot: .makeDefault(), settings: RenderSettings(width: 32, height: 32),
                target: .singleFrame(frame: 0, outputURL: root.appendingPathComponent("\(kind).png"))))
            if kind == .waits {
                let now = await queue.progress(for: id)
                XCTAssertEqual(line.text(try XCTUnwrap(now).state.noticeStage), line.working)
                await queue.cancel(jobID: id)
            }
            let end = line.text(await queue.waitForJob(id).state.noticeStage)
            switch kind {
            case .finishes: XCTAssertEqual(end, "“Vase.png” is done.")
            case .waits: XCTAssertEqual(end, "“Vase.png” was cancelled.")
            case .fails:
                XCTAssertTrue(end.hasPrefix("“Vase.png” could not be rendered"), end)
                XCTAssertTrue(end.contains("The disk is full."), end)
            }
        }
        for state in [RenderJobState.queued, .preflighting, .running] { XCTAssertEqual(line.text(state.noticeStage), line.working) }
        XCTAssertEqual(line.text(RenderJobState.cancelling.noticeStage), "Cancelling “Vase.png”…")
        XCTAssertEqual(line.text(.failed("")), "“Vase.png” could not be rendered.")
    }
}
