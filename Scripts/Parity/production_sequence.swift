// Build against the chosen Release libraries. No app or GPU required.
import Foundation
import os
import PolyCore
import PolyEvaluation
import PolyJobs
import PolyMetal
import PolyStorage

// Measure the job runner independently of ray cost, then deliver actual
// animated frames using the same queue-facing interface and PNG encoder.
private struct Preview: FrameRenderBackend {
    let mock = MockFrameRenderBackend()
    let synthetic: Bool
    var rendererBuild: String { synthetic ? mock.rendererBuild : "WindmillCPU-1" }

    func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int,
                     transparentBackground: Bool) throws -> Data {
        try renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                        transparentBackground: transparentBackground, cancellationToken: .init(), progress: { _ in })
    }

    func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int,
                     transparentBackground: Bool, cancellationToken: RenderCancellationToken,
                     progress: (Double) -> Void) throws -> Data {
        if synthetic {
            for i in 1...50 { progress(Double(i) / 50) }
            return try mock.renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                                        transparentBackground: transparentBackground)
        }
        let plan = PathTraceTilePlan(width: width, height: height, tileSize: 64, transparentBackground: transparentBackground)
        let settings = PathTracerSettings(samplesPerPixel: samplesPerPixel, maxBounces: 2, enableDenoiser: false)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        _ = try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan,
            isCancelled: { cancellationToken.isCancelled },
            progress: { progress(Double($0.completedTiles) / Double($0.totalTiles)) }) { tile in
                let row = tile.width * 4
                for y in 0..<tile.height {
                    let start = ((tile.y + y) * width + tile.x) * 4
                    pixels.replaceSubrange(start..<(start + row), with: tile.rgba8[(y * row)..<((y + 1) * row)])
                }
            }
        return try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: pixels, width: width, height: height,
                                                   transparentBackground: transparentBackground)
    }
}

@main private enum SequenceProbe {
    enum Failure: Error { case arguments, output, verification }
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3, ["progress", "windmill"].contains(args[1]) else { throw Failure.arguments }
        let base = URL(fileURLWithPath: args[2], isDirectory: true)
        guard !FileManager.default.fileExists(atPath: base.path) else { throw Failure.output }
        let synthetic = args[1] == "progress"
        let source = URL(fileURLWithPath: "Examples/Windmill.macpoly")
        var scene = try PackageReader().read(at: source).snapshot
        scene.renderSettings.width = synthetic ? 128 : 256
        scene.renderSettings.height = synthetic ? 72 : 144
        scene.renderSettings.samplesPerPixel = 1
        let frames = synthetic ? 120 : 48
        let target = RenderOutputTarget.sequence(startFrame: 0, endFrame: frames - 1, outputDirectory: base, filenamePrefix: "Take")
        let backend = Preview(synthetic: synthetic)
        let request = RenderJobRequest(snapshot: scene, target: target, rendererBuild: backend.rendererBuild)
        let plan = try RenderJobRunner.preflight(request: request)
        let callbacks = OSAllocatedUnfairLock(initialState: 0)
        let start = ProcessInfo.processInfo.systemUptime
        let done = RenderJobRunner.execute(jobID: .init(), request: request, preflight: plan, backend: backend) { update in
            precondition(update.writtenFiles.count == update.completedFrames)
            callbacks.withLock { $0 += 1 }
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        guard done.state == .completed, done.writtenFiles == (0..<frames).map({ target.frameURL(for: $0) }) else {
            throw Failure.output
        }
        let repeatJob = RenderJobRequest(snapshot: scene, target: target, collisionPolicy: .resume, rendererBuild: backend.rendererBuild)
        let again = try RenderJobRunner.preflight(request: repeatJob)
        guard again.verifiedFramesToSkip.count == frames,
              synthetic || Set(again.verifiedFramesToSkip.values.map(\.sha256)).count > 1 else { throw Failure.verification }
        print(args[1], frames, callbacks.withLock { $0 }, elapsed)
    }
}
