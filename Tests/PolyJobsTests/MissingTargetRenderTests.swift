import PolyCore
import PolyEvaluation
import PolyJobs
import PolyMetal
import XCTest

/// Finished pictures with a link to a deleted object are made, and the job says what is missing.
final class MissingTargetRenderTests: XCTestCase {
    func testStillsAndSequencesAreFinishedAndReported() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MissingTarget-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var doc = DocumentSnapshot.makeDefault()
        let box = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        var clip = AnimationClip(name: "Shot", fps: 24, startFrame: 0, endFrame: 3)
        clip.tracks = []
        doc.clips[clip.id] = clip
        doc.renderSettings.width = 64
        doc.renderSettings.height = 48
        doc.renderSettings.activeClipID = clip.id
        let child = ObjectConstraint(kind: .childOf(targetObjectID: ObjectID()))
        doc.objects[box]?.constraints = [child]
        // The influence starts at frame 2, so the first frame has nothing to report yet.
        doc.propertyAnimation = PropertyAnimation(curves: [.init(clipID: clip.id, target: .init(box.rawValue, .constraintInfluence, element: child.id), keys: [
            .init(tick: 0, value: .scalar(0), interpolation: .step), .init(tick: clip.tick(atFrame: 2), value: .scalar(1), interpolation: .step)])])
        for (target, reports) in [(RenderOutputTarget.singleFrame(frame: 0, outputURL: folder.appendingPathComponent("a.png")), 0),
                                  (.singleFrame(frame: 3, outputURL: folder.appendingPathComponent("b.png")), 1),
                                  (.sequence(startFrame: 0, endFrame: 3, outputDirectory: folder.appendingPathComponent("s"), filenamePrefix: "F"), 1)] {
            let request = RenderJobRequest(snapshot: doc, target: target)
            let result = RenderJobRunner.execute(jobID: RenderJobID(), request: request, preflight: try RenderJobRunner.preflight(request: request),
                                                 backend: MockFrameRenderBackend())
            XCTAssertEqual(result.state, .completed, result.errorMessage ?? "")
            XCTAssertEqual(result.diagnostics.count { $0.message.contains("‘Carried By’") }, reports, "\(result.diagnostics.map(\.message))")
        }
    }
}
