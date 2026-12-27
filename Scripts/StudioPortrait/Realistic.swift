import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal
import Metal
import simd
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let draft = try StudioCharacter.read(Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
var preview = StudioCharacter.Preview()
let source = try preview.prepare(draft, animated: true)
let enhanced = try source.portraitScene()
guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { fatalError("Metal ray tracing required") }
let tracer = try MetalPathTracer(device: device)
for f in [8, 21] {
    let rig = source.scene.skeletons[source.skeletonID]!
    let head = try HumanBones(rig).head
    let pose = AnimationEvaluator.evaluate(snapshot: source.scene, clipID: source.clipID!, frame: f)
    let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, inOwnSpace: true)
    let aim = (solved.jointWorldMatrices[head]! * rig.restWorldMatrices()[head]!.inverse)
        .transformPoint([0, draft.height * (1 - 0.54 * draft.head), 0.02])
    for (name, original) in [("original", source.scene), ("portrait", enhanced)] {
        var scene = original
        for (label, offset, w, h, power) in [
            ("Key", SIMD3(-0.47, 0.40, 0.55), 0.57, 0.69, 8.0),
            ("Fill", SIMD3(0.50, 0.12, 0.62), 0.60, 0.56, 2.0),
            ("Rim", SIMD3(0.25, 0.32, -0.52), 0.18, 0.54, 9.5)
        ] {
            let light = LightData(kind: .area(width: w, height: h), color: .one, intensity: power, castsShadows: true)
            let lamp = SceneObject(name: label, collectionID: scene.rootCollectionID,
                transform: CameraMath.cameraWorldTransform(eye: aim + offset, target: aim), kind: .light(light))
            scene.objects[lamp.id] = lamp
            scene.objectOrder.append(lamp.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(lamp.id)
        }
        scene.environment = .init(backgroundColor: [0.054, 0.072, 0.10], exposureStops: -0.55, ambientIntensity: 0.1)
        scene.realisticSurfaces = true
        scene.calibratedLighting = true
        let camera = CameraOverride.lookAt(eye: aim + [0.036, 0.018, 0.89], target: aim,
            projection: .perspective(focalLengthMM: 85), near: 0.01, far: 20, aspectRatio: 0.8)
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: f, quality: .full, cameraOverride: camera, aspectRatio: 0.8)
        let shot = try tracer.renderFrame(packet: packet, width: 384, height: 480,
            settings: .init(samplesPerPixel: 32, maxBounces: 4, enableDenoiser: true))
        try shot.pngData.write(to: dir.appending(path: "\(name)-\(f).png"))
        print(name, f)
        fflush(nil)
    }
}
