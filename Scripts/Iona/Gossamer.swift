import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

// An isolated hair pass on the saved eye study. Make no new Studio figure.
@main struct GossamerPortrait {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else {
            throw PolyCoreError.invalidOperation("Usage: gossamerpass <Eyes folder> <output folder>")
        }
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let dir = URL(fileURLWithPath: CommandLine.arguments[2])
        let env = ProcessInfo.processInfo.environment
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let before = try PackageReader().read(at: root.appendingPathComponent("Iona.macpoly")).snapshot
        guard let old = before.objects.values.first(where: { $0.name.hasSuffix("• Flax") }),
            let hair = old.kind.meshData, hair.skinBinding?.vertexWeights.count == 603104,
            let face = before.objects.values.first(where: { $0.figure != nil }),
            let body = face.kind.meshData, before.meshes[body.meshID]?.vertexCount == 39170,
            body.shapeKeys.contains(where: { $0.name == "Lid clearance" })
        else { throw PolyCoreError.invalidOperation("Expected the fitted Iona eye study.") }
        var scene = before
        if env["BASE"] == nil {
            var hairBuilder = Flax(unit: 0.2408, origin: V(0, 1.4792, 0), swept: true, fine: true)
            try hairBuilder.style(&scene)
        }
        if env["SAVE"] != nil {
            let package = dir.appendingPathComponent("Iona.macpoly")
            _ = try PackageWriter().write(snapshot: scene, to: package)
            let reopened = try PackageReader().read(at: package).snapshot
            precondition(reopened.semanticHash() == scene.semanticHash())
            scene = reopened
        }
        precondition(before.clips == scene.clips && before.skeletons == scene.skeletons)
        precondition(before.renderSettings == scene.renderSettings && before.environment == scene.environment)
        precondition(before.objectOrder == scene.objectOrder && before.meshes.keys == scene.meshes.keys)
        for (id, obj) in before.objects where id != old.id { precondition(scene.objects[id] == obj) }
        for (id, mesh) in before.meshes where id != hair.meshID {
            precondition(mesh.contentHashHex == scene.meshes[id]?.contentHashHex)
        }
        for (id, mat) in before.materials where !hair.materialSlots.contains(id) {
            precondition(scene.materials[id] == mat)
        }
        for id in body.materialSlots.compactMap({$0}) { precondition(before.materials[id] == scene.materials[id]) }
        print("Verified non-hair objects, meshes, materials, rig and animation")
        fflush(stdout)
        if env["SAVE_ONLY"] != nil { return }
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw PolyCoreError.invalidOperation("Metal required.")
        }
        let tracer = try MetalPathTracer(device: device)
        let evaluator = SceneEvaluator()
        let width = Int(env["WIDTH"] ?? "640")!
        let samples = Int(env["SAMPLES"] ?? "32")!
        let shots = env["SHOTS"]?.split(separator: ",")
        func take(_ tag: String, _ frame: Int, _ name: String) throws {
            if let shots, !shots.contains(Substring(name)) { return }
            guard let camera = scene.objects.values.first(where: {
                $0.name.hasPrefix(tag) && $0.kind.meshData == nil
            }) else { throw PolyCoreError.invalidOperation("Missing portrait camera " + tag) }
            var snap = scene
            snap.renderSettings.activeCameraID = camera.id
            let p = evaluator.evaluate(snapshot: snap, frame: frame, quality: .full, aspectRatio: 0.8)
            precondition(!p.hasBlockingErrors && p.activeCamera.objectID == camera.id)
            let film = try tracer.renderFrame(
                packet: p, width: width, height: width * 5 / 4,
                settings: .init(samplesPerPixel: samples, maxBounces: 3, enableDenoiser: true))
            try film.pngData.write(to: dir.appendingPathComponent(name + ".png"))
            print(name, p.diagnostics.map(\.code))
            fflush(stdout)
        }
        try take("01 ", 0, "Front")
        try take("02 ", 0, "Turn")
        try take("07 ", 0, "Side")
        try take("06 ", 0, "Portrait")
        try take("04 ", 0, "Detail")
        try take("05 ", 36, "Blink")
        try take("05 ", 78, "Smile")
    }
}
