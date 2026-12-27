import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

@main struct SilkStudy {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else {
            throw PolyCoreError.invalidOperation("Usage: silkpass <study folder> <output folder>")
        }
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let dir = URL(fileURLWithPath: CommandLine.arguments[2])
        let env = ProcessInfo.processInfo.environment
        let draft = try StudioCharacter.read(Data(contentsOf: root.appendingPathComponent("Iona.mpcharacter")))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var scene = try PackageReader().read(at: root.appendingPathComponent("Chin/Iona.macpoly")).snapshot
        let baseline = scene
        guard let body = scene.objects.values.first(where: { $0.figure != nil })?.id else {
            throw PolyCoreError.invalidOperation("No figure in the portrait.")
        }
        func camera(_ tag: String) throws -> ObjectID {
            guard
                let shot = scene.objects.values.first(where: { $0.name.hasPrefix(tag) && $0.kind.meshData == nil })
            else {
                throw PolyCoreError.invalidOperation("Missing Iona camera " + tag)
            }
            return shot.id
        }
        let side = try camera("03 ")
        let front = try camera("01 ")
        let turn = try camera("02 ")
        let hero = try camera("06 ")
        let detail = try camera("04 ")
        let arc = try camera("05 ")
        let unit = draft.height * draft.head
        let origin = V(0, draft.height - unit, 0)
        if env["BASE"] == nil {
            try NasalStudy(unit: unit, origin: origin).sculpt(&scene, scene.objects[body]!.kind.meshData!)
        }
        if env["BASE"] == nil {
            var flax = Flax(unit: unit, origin: origin)
            try flax.style(&scene)
        }
        if env["SAVE"] != nil {
            let url = dir.appendingPathComponent("Iona.macpoly")
            _ = try PackageWriter().write(snapshot: scene, to: url)
            let restored = try PackageReader().read(at: url).snapshot
            precondition(restored.semanticHash() == scene.semanticHash())
            precondition(
                restored.clips == baseline.clips && restored.skeletons == baseline.skeletons
                    && restored.objects == scene.objects && restored.objects[body] == baseline.objects[body])
            scene = restored
            print("Reopened with unchanged figure, rig, shapes and clip")
        }
        let evaluator = SceneEvaluator()
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw PolyCoreError.invalidOperation("Metal required.")
        }
        let tracer = try MetalPathTracer(device: device)
        let width = Int(env["WIDTH"] ?? "896")!
        let n = Int(env["SAMPLES"] ?? "28")!
        func take(_ id: ObjectID, _ frame: Int, _ name: String) throws {
            var snap = scene
            snap.renderSettings.activeCameraID = id
            if id == side {
                // Hair would occlude the cheek in the profile diagnostic.
                if let hair = snap.objects.values.first(where: { $0.name.hasSuffix("• Flax") })?.id {
                    snap.objects[hair]!.renderVisible = false
                    snap.objects[hair]!.viewportVisible = false
                }
                let rig = snap.skeletons[snap.objects[body]!.kind.meshData!.skinBinding!.skeletonID]!
                let skull = try HumanBones(rig).head
                let pose = AnimationEvaluator.evaluate(
                    snapshot: snap, clipID: snap.renderSettings.activeClipID!, frame: frame)
                let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: snap, pose: pose)
                let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds)
                let axis = solved.jointWorldMatrices[skull]! * rig.restWorldMatrices()[skull]!.inverse
                let center = axis.transformPoint(origin + V(0, 0.365, 0.384) * unit)
                snap.objects[id]!.transform = CameraMath.cameraWorldTransform(
                    eye: center + axis.transformDirection([0.347, 0.004, 0.016]), target: center,
                    up: axis.transformDirection([0, 1, 0]))
            }
            let p = evaluator.evaluate(snapshot: snap, frame: frame, quality: .full, aspectRatio: 0.8)
            precondition(!p.hasBlockingErrors && p.activeCamera.objectID == id)
            let f = try tracer.renderFrame(
                packet: p, width: width, height: width * 5 / 4,
                settings: .init(samplesPerPixel: n, maxBounces: 3, enableDenoiser: true))
            try f.pngData.write(to: dir.appendingPathComponent(name + ".png"))
            print(name, p.diagnostics.map(\.code))
            fflush(stdout)
        }
        if env["BASE"] == nil {
            try take(front, 0, "Front")
            try take(turn, 0, "Turn")
        }
        if env["SAVE"] != nil || env["BASE"] != nil { try take(side, 0, "Profile") }
        if env["SAVE"] != nil {
            try take(hero, 0, "Portrait")
            try take(detail, 0, "Detail")
            try take(arc, 78, "Smile")
        }
    }
}
