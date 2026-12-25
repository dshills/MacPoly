import Foundation
import PolyCore
import PolyJobs
import PolyMetal

extension MCPToolRegistry {
    /// Pictures of more than 4,096 pixels a side go to a file through the same checks as a render from the app.
    func largePicture(snapshot: DocumentSnapshot, clipID: ClipID?, cameraID: ObjectID?, frame: Int, width: Int, height: Int, tracing: PathTracerSettings,
                      transparent: Bool, region: FilmRegion?, outputPath: String?, estimateOnly: Bool) throws -> MCPToolCallResult {
        var settings = snapshot.renderSettings
        (settings.width, settings.height, settings.transparentBackground) = (width, height, transparent)
        let path = outputPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard estimateOnly || !path.isEmpty else {
            throw MCPToolError(code: "OUTPUT_PATH_REQUIRED", message: "A picture of \(width) x \(height) is too large to send back, so it needs an outputPath.")
        }
        let url = path.isEmpty ? FileManager.default.temporaryDirectory.appendingPathComponent("Estimate.png") : resolvePathURL(path)
        var request = RenderJobRequest(snapshot: snapshot, cameraID: cameraID, clipID: clipID, settings: settings,
                                       target: .singleFrame(frame: frame, outputURL: url), collisionPolicy: .overwrite)
        request.region = region
        var reply: [String: JSONValue] = ["engine": .string("pathtracer"), "width": .int(Int64(width)), "height": .int(Int64(height)), "frame": .int(Int64(frame))]
        if let note = RenderNotice.leftOut(settings, tracing) { reply["note"] = .string(note) }
        if estimateOnly {
            let estimate = try RenderJobRunner.estimate(request, tracing: tracing)
            reply["estimatedSeconds"] = .double(estimate.seconds)
            reply["estimatedMemoryBytes"] = .int(Int64(LargePictureEstimate.memoryLimit))
            reply["summary"] = .string(estimate.summary)
            return .json(.object(reply))
        }
        let backend = try PathTracedFrameRenderBackend(settings: tracing)
        let plan = try RenderJobRunner.preflight(request: request, largestSide: backend.largestSide)
        let done = RenderJobRunner.execute(jobID: RenderJobID(), request: request, preflight: plan, backend: backend)
        guard done.state == .completed else {
            throw MCPToolError(code: "RENDER_FAILED", message: done.errorMessage ?? "The picture was not finished.")
        }
        reply["samplesRendered"] = .int(Int64(max(2, tracing.samplesPerPixel)))
        reply["camera"] = .string(plan.resolvedCameraName)
        reply["renderTimeMs"] = .double(done.elapsedSeconds * 1000)
        reply["outputPath"] = .string(url.path)
        return .json(.object(reply))
    }
}
