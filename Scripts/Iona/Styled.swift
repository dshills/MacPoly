import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

@main struct Styled {
    static func main() throws {
        let env = ProcessInfo.processInfo.environment
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let dir = URL(fileURLWithPath: CommandLine.arguments[2])
        let plate = try Plate(URL(fileURLWithPath: CommandLine.arguments[3]))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func file(_ name: String) -> URL { dir.appendingPathComponent(name) }
        let recipe = try StudioCharacter.read(Data(contentsOf: root.appendingPathComponent("Iona.mpcharacter")))
        var scene = try PackageReader().read(at: root.appendingPathComponent("Iona.macpoly")).snapshot
        let bodyID = scene.objects.values.first { $0.figure != nil }!.id
        let body = scene.objects[bodyID]!.kind.meshData!
        let binding = body.skinBinding!
        let rig = scene.skeletons[binding.skeletonID]!
        let skull = try HumanBones(rig).head
        let cid = scene.renderSettings.activeClipID!
        var clip = scene.clips[cid]!
        let u = recipe.height * recipe.head
        let origin = V(0, recipe.height - u, 0)
        try plate.complexion(&scene, body)
        try plate.details(&scene, body, origin, u)
        var sweep = Sweep()
        try sweep.build(
            scene: &scene, head: UInt16(rig.joints.firstIndex(where: { $0.id == skull })!),
            binding: binding, unit: u, origin: origin, count: Int(env["LOCKS"] ?? "975")!)
        for (id, var obj) in scene.objects {
            if case .light(var lamp) = obj.kind {
                lamp.intensity *= obj.name == "Bounce" ? 1.53 : 1.39
                obj.kind = .light(lamp)
                scene.objects[id] = obj
            }
        }
        scene.environment = .init(backgroundColor: [0.053, 0.058, 0.072], ambientIntensity: 0.23)
        func camera(_ tag: String) -> ObjectID {
            scene.objects.values.first { $0.name.hasPrefix(tag) && $0.kind.meshData == nil }!.id
        }
        func head(_ f: Int) throws -> simd_double4x4 {
            let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: cid, frame: f)
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds)
            return solved.jointWorldMatrices[skull]! * rig.restWorldMatrices()[skull]!.inverse
        }
        let zero = try head(0)
        func view(_ f: Int, _ angle: Double, _ distance: Double, _ cy: Double) throws -> Transform {
            let axis = try head(f)
            let p = axis.transformPoint(origin + V(0, cy, 0.27) * u)
            let a = angle * Double.pi / 180
            return CameraMath.cameraWorldTransform(
                eye: p + axis.transformDirection([sin(a) * distance, 0.06, cos(a) * distance]), target: p,
                up: zero.transformDirection([0, 1, 0]))
        }
        let threeQuarter = camera("06 ")
        let hero = try view(0, -16, 0.481, 0.387)
        scene.objects[threeQuarter]!.transform = hero
        let front = camera("01 ")
        let turn = camera("02 ")
        let side = camera("03 ")
        let detail = camera("04 ")
        let orbit = camera("05 ")
        let v0 = try view(0, 0, 0.616, 0.248)
        let v1 = try view(0, 32, 0.64, 0.312)
        scene.objects[front]!.transform = v0
        scene.objects[turn]!.transform = v1
        var angles = [Transform]()
        for f in 0...119 {
            let t = Double(f) / 119
            let a = -31 + 60 * t * t * (3 - 2 * t)
            let blend = pow(sin(.pi * t), 2)
            angles.append(try view(f, a, 0.57 - 0.156 * blend, 0.348 + 0.049 * blend))
        }
        scene.objects[orbit]!.transform = angles[0]
        clip.tracks.removeAll { $0.target == .objectTranslation(orbit) || $0.target == .objectRotation(orbit) }
        let translate = angles.enumerated().map {
            Keyframe(
                tick: TimeClock.frameToTicks(frame: $0.offset, fps: clip.fps), value: .vec3($0.element.translation)
            )
        }
        let rotate = angles.enumerated().map {
            Keyframe(
                tick: TimeClock.frameToTicks(frame: $0.offset, fps: clip.fps), value: .quat($0.element.rotation))
        }
        clip.tracks.append(AnimationTrack(target: .objectTranslation(orbit), keyframes: translate))
        clip.tracks.append(AnimationTrack(target: .objectRotation(orbit), keyframes: rotate))
        scene.clips[cid] = clip
        scene.renderSettings.activeCameraID = orbit
        scene.renderSettings.width = 1024
        scene.renderSettings.height = 1280
        scene.renderSettings.samplesPerPixel = 4
        if env["SAVE"] != nil {
            let url = file("Iona.macpoly")
            _ = try PackageWriter().write(snapshot: scene, to: url)
            let loaded = try PackageReader().read(at: url).snapshot
            precondition(loaded.semanticHash() == scene.semanticHash() && loaded.clips[cid] == clip)
            scene = loaded
            print("Reopened, data matched", scene.meshes.values.map { $0.vertexCount }, rig.joints.count)
            fflush(stdout)
        }
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
        let eval = SceneEvaluator()
        let tracer = try MetalPathTracer(device: device)
        let w = Int(env["WIDTH"] ?? "448")!
        let samples = Int(env["SAMPLES"] ?? "18")!
        func shot(_ cam: ObjectID, _ f: Int, _ name: String) throws {
            let t = Date()
            var d = scene
            d.renderSettings.activeCameraID = cam
            let packet = eval.evaluate(snapshot: d, frame: f, quality: .full, aspectRatio: 0.8)
            guard !packet.hasBlockingErrors, packet.activeCamera.objectID == cam else {
                fatalError("\(packet.diagnostics)")
            }
            let frame = try tracer.renderFrame(
                packet: packet, width: w, height: w * 5 / 4,
                settings: .init(samplesPerPixel: samples, maxBounces: 3, enableDenoiser: true))
            try frame.pngData.write(to: file("\(name).png"))
            print(name, Date().timeIntervalSince(t), packet.diagnostics.map(\.code))
            fflush(stdout)
        }
        try shot(front, 0, "Front")
        try shot(threeQuarter, 0, "Portrait")
        try shot(turn, 0, "Turn")
        try shot(detail, 0, "Detail")
        if env["SAVE"] != nil || env["POSE"] != nil {
            try shot(side, 0, "Side")
            for f in [36, 78] { try shot(orbit, f, "Moment-\(f)") }
        }
    }
}
