// Compile against testable Debug libraries. See docs/PRODUCTION_WORKFLOWS.md.
// Exercise the spatial cache with the actual edits saved by workflow_preview.
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
@testable import PolyMetal

@main private enum GeometryReplay {
    static func main() throws {
        guard CommandLine.arguments.count == 4 else {
            throw PolyCoreError.invalidOperation("Expected shots directory, panel directory and Mira source package")
        }
        let shots = CommandLine.arguments[1], panel = CommandLine.arguments[2]
        for name in ["CinematicWatchMacro", "MidCenturyLounge"] {
            try verify(name, "Examples/\(name).macpoly", shots, frame: 0, reuse: true)
        }
        try verify("Hypercar", "Examples/HypercarStudioReveal.macpoly", panel, frame: 0, reuse: false)
        try verify("Autumn", "docs/milestones/P06-AutumnIsland.macpoly", panel, frame: 10, reuse: false)
        try verify("Mira", CommandLine.arguments[3], panel, frame: 40, reuse: false)
    }

    static func verify(_ name: String, _ source: String, _ folder: String, frame: Int, reuse: Bool) throws {
        let scenes = try [source, "\(folder)/\(name)/Edited.macpoly"].map { path in
            let package = try PackageReader().read(at: URL(fileURLWithPath: path))
            guard !package.requiresRepair else { throw PolyCoreError.invalidOperation("Repair needed for \(path)") }
            var scene = package.snapshot
            scene.renderSettings.width = 768
            scene.renderSettings.height = 432
            scene.renderSettings.realistic = .init(samplesPerPixel: 4, maxBounces: 4, enableDenoiser: true)
            return scene
        }
        guard scenes[0].semanticHash() != scenes[1].semanticHash() else {
            throw PolyCoreError.invalidOperation("Missing edit for \(name)")
        }
        let tracer = try MetalPathTracer(), evaluator = SceneEvaluator()
        var times = [Double](), searches = [Int]()
        for step in 0..<6 {
            let scene = scenes[step % 2]
            let clip = scene.renderSettings.activeClipID
            let camera = scene.shotCamera(clipID: clip, frame: frame)
            let packet = evaluator.evaluate(snapshot: scene, clipID: clip, frame: frame, quality: .full,
                                            cameraObjectID: camera, aspectRatio: scene.renderSettings.aspectRatio)
            guard camera != nil, !packet.hasBlockingErrors, !packet.meshes.isEmpty else {
                throw PolyCoreError.invalidOperation("Invalid shot for \(name)")
            }
            let start = DispatchTime.now().uptimeNanoseconds
            _ = try tracer.prepareScene(packet: packet, forRender: true)
            times.append((Double(DispatchTime.now().uptimeNanoseconds - start) / 1e5).rounded() / 10)
            searches.append(tracer.overlapSearchCount)
            guard searches.last == (reuse ? 1 : step + 1) else {
                throw PolyCoreError.invalidOperation("Unexpected overlap searches for \(name) at step \(step): \(searches)")
            }
        }
        print(name, "searches", searches, "prepare ms", times)
    }
}
