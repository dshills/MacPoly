import Foundation
import PolyCore
import PolyStorage
import PolyEvaluation
import PolyMetal

// Render the saved project directly. No changes to fitted meshes or poses here.
// Arguments: <project> <folder> <width> <samples> <stride or 0 for stills>.
@main struct Proof {
    static func main() throws {
        let args = CommandLine.arguments
        let model = try PackageReader().read(at: URL(fileURLWithPath: args[1]))
        let directory = URL(fileURLWithPath: args[2], isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let width = Int(args[3])!, samples = Int(args[4])!, step = Int(args[5])!
        let scene = model.snapshot
        precondition(!model.requiresRepair && !scene.isReadOnly && step >= 0)
        let take = scene.clips[scene.renderSettings.activeClipID!]!
        let projection = scene.objects.values.filter { $0.kind.cameraData != nil }
        let evaluator = SceneEvaluator(), tracer = try MetalPathTracer()
        let end = take.endFrame, frames = step == 0 ? [min(30,end)] : Array(stride(from: 0, through: end, by: step))
        print(scene.name, take.name, take.fps, end, frames.count, Date()); fflush(stdout)
        for (i, frame) in frames.enumerated() {
            for camera in step == 0 ? ["Full length", "Portrait • motion"] : [args.count > 6 ? args[6] : "Full length"] {
                try autoreleasepool {
                    let id = projection.first { $0.name == camera }!.id
                    let packet = evaluator.evaluate(snapshot: scene, clipID: take.id, frame: frame, quality: .full,
                                                    cameraObjectID: id, aspectRatio: 0.8)
                    let warnings = Set(packet.diagnostics.map(\.code))
                    guard warnings.subtracting(["MATERIAL_APPROXIMATION"]).isEmpty else {
                        throw PolyCoreError.invalidOperation("Review evaluation \(warnings)")
                    }
                    let result = try tracer.renderPortrait(packet: packet, width: width, height: width * 5 / 4,
                        settings: .init(samplesPerPixel: samples, maxBounces: 3, enableDenoiser: true), finish: .oidnAgx)
                    let file = step == 0 ? (camera == "Full length" ? "Full" : "Portrait") : String(format: "%03d", i)
                    try result.pngData.write(to: directory.appendingPathComponent(file + ".png"))
                    print(camera, frame, packet.stats.visibleTriangleCount, warnings, Date()); fflush(stdout)
                }
            }
        }
    }
}
